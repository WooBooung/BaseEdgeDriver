-- setup_server.lua
--
-- Driver-local HTTP server that serves the onboarding/demo page.
--
-- Why a server inside the driver?
--   The setup card needs to give the user a clickable link. Telling them
--   "open the SmartThings app, edit preferences, paste a token" is awful
--   UX. Instead we serve a tiny page on the hub's LAN IP and let the
--   user interact with it from any browser on the same network.
--
-- Two routes only:
--   GET  /?slot=<N>                -> setup_html.render(...) for slot N
--   POST /complete-setup?slot=<N>  -> persist token + swap slot N to main
--
-- Each device on the hub has a distinct slot (DNI suffix). The bridge-side
-- redirect for that device targets http://<hub>/?slot=<N>, and every form
-- POST echoes the same slot so we never confuse devices.
--
-- Charset:
--   The token input accepts free-form UTF-8 (Korean, emoji, etc.). Lua
--   strings are byte arrays, so urldecode + set_field round-trips raw
--   UTF-8 bytes without any codepoint analysis.

local cosock           = require "cosock"
local socket           = require "cosock.socket"
local log              = require "log"
local json             = require "dkjson"
local setup_html       = require "setup_html"
local profile_switcher = require "profile_switcher"

local M = {}

-- One server per driver. Bind to the hub's LAN IP, ephemeral port.
local state = {
  sock    = nil,
  host    = nil,
  port    = nil,
  running = false,
  driver  = nil,
}

local MAX_TOKEN_BYTES = 1024  -- byte length, safe for UTF-8

----------------------------------------------------------------------------
-- HTTP utilities
----------------------------------------------------------------------------

local function make_response(code, status, content_type, body)
  body = body or ""
  return table.concat({
    string.format("HTTP/1.1 %d %s", code, status),
    "Content-Type: " .. content_type,
    "Content-Length: " .. #body,
    "Connection: close",
    "Cache-Control: no-store",
    "",
    body,
  }, "\r\n")
end

local function reply(client, code, status, ctype, body)
  client:send(make_response(code, status, ctype, body))
end

local function reply_html(client, code, status, body)
  reply(client, code, status, "text/html; charset=utf-8", body)
end

local function reply_json(client, code, status, tbl)
  reply(client, code, status, "application/json; charset=utf-8", json.encode(tbl))
end

local function reply_plain(client, code, status, text)
  reply(client, code, status, "text/plain; charset=utf-8", text)
end

----------------------------------------------------------------------------
-- Request parsing
----------------------------------------------------------------------------

local function read_request(client)
  client:settimeout(10)
  local lines = {}
  while true do
    local line, err = client:receive("*l")
    if not line then return nil, "header: " .. tostring(err) end
    if line == "" then break end
    lines[#lines + 1] = line
    if #lines > 64 then return nil, "too_many_headers" end
  end
  if #lines == 0 then return nil, "empty" end

  local method, path = lines[1]:match("^(%S+)%s+(%S+)%s+%S+$")
  if not method then return nil, "bad_request_line" end

  local headers = {}
  for i = 2, #lines do
    local k, v = lines[i]:match("^([^:]+):%s*(.*)$")
    if k then headers[k:lower()] = v end
  end

  local body = ""
  local clen = tonumber(headers["content-length"] or "0") or 0
  if clen > 0 then
    if clen > 65536 then return nil, "body_too_large" end
    local data, err = client:receive(clen)
    if not data then return nil, "body: " .. tostring(err) end
    body = data
  end

  return { method = method, path = path, headers = headers, body = body }
end

-- application/x-www-form-urlencoded decoder.
-- Lua strings are byte arrays; %xx -> raw byte preserves UTF-8 sequences.
local function urldecode(s)
  s = s:gsub("+", " ")
  return (s:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

local function form_value(body, key)
  for pair in body:gmatch("[^&]+") do
    local k, v = pair:match("^([^=]+)=(.*)$")
    if k and urldecode(k) == key then
      return urldecode(v or "")
    end
  end
  return nil
end

----------------------------------------------------------------------------
-- Device context
----------------------------------------------------------------------------

-- Inbound requests carry ?slot=<N> (set by init.lua's redirect target). We
-- look up the device by matching the slot suffix in the DNI. Falling back
-- to the first device only happens when the URL is hit without a slot --
-- that's a developer-tools / curl case, not the normal user flow.
local function find_device_by_slot(slot)
  if not state.driver or not slot then return nil end
  local want = "edgebridge-base:" .. tostring(slot)
  for _, d in ipairs(state.driver:get_devices()) do
    if d.device_network_id == want then return d end
  end
  return nil
end

local function parse_query(path)
  local out = {}
  local qs = path:match("%?(.*)$")
  if not qs then return out end
  for pair in qs:gmatch("[^&]+") do
    local k, v = pair:match("^([^=]+)=(.*)$")
    if k then out[k] = v end
  end
  return out
end

local function device_for(req)
  local slot = parse_query(req.path or "").slot
  if not slot then
    -- Fallback: form body may carry slot for POSTs (form_value handles decode)
    slot = req.body and req.body:match("slot=([^&]+)")
  end
  return find_device_by_slot(slot), slot
end

-- Bridge ip/port from a specific device (for header rendering).
local function bridge_of(device)
  if not device then return "", "8088" end
  local ip = device:get_field("bridge_ip") or ""
  local port = tostring(device:get_field("bridge_port") or "8088")
  return ip, port
end

local function masked(token)
  if not token or token == "" then return "(none)" end
  local n = #token
  if n <= 4 then return string.rep("*", n) end
  return string.rep("*", n - 4) .. token:sub(-4)
end

----------------------------------------------------------------------------
-- Routes
----------------------------------------------------------------------------

local function route_root(client, req)
  local device, slot = device_for(req)
  if not device then
    return reply_html(client, 404, "Not Found",
      "<center><p>Device not found. Open this page from the device's setup card.</p></center>")
  end
  local bip, bport = bridge_of(device)
  local stored = device:get_field("api_token") or ""
  local html = setup_html.render({
    slot         = slot,
    bridge_ip    = bip,
    bridge_port  = bport,
    masked_token = masked(stored),
  })
  reply_html(client, 200, "OK", html)
end

local function save_token(device, token)
  if #token > MAX_TOKEN_BYTES then return false, "token_too_long" end
  device:set_field("api_token", token, { persist = true })
  log.info(string.format("[edgebridge][server] saved token (%d bytes)", #token))
  return true
end

-- Save the (optional) token in the form body, then swap the device to the
-- main profile. Single onboarding action -- the user never leaves the page.
local function route_complete_setup(client, req)
  local device, slot = device_for(req)
  if not device then
    return reply_json(client, 404, "Not Found", { ok = false, error = "device_not_found", slot = slot })
  end
  local token = form_value(req.body or "", "token")
  if token then
    local ok, err = save_token(device, token)
    if not ok then
      return reply_json(client, 413, "Payload Too Large", { ok = false, error = err })
    end
  end
  local switched = profile_switcher.switch_to_main(device)
  reply_json(client, 200, "OK", {
    ok = switched,
    slot = slot,
    masked = masked(device:get_field("api_token") or ""),
    message = switched
      and "Profile switched to main. Reopen the device in the SmartThings app."
      or  "Profile switch failed -- check driver logs.",
  })
end

local function handle_client(client)
  local ok, err = pcall(function()
    local req, rerr = read_request(client)
    if not req then
      reply_plain(client, 400, "Bad Request", tostring(rerr))
      return
    end
    local only_path = req.path:match("^([^?]+)") or req.path
    if req.method == "GET" and (only_path == "/" or only_path == "") then
      route_root(client, req)
    elseif req.method == "POST" and only_path == "/complete-setup" then
      route_complete_setup(client, req)
    elseif req.method == "OPTIONS" then
      reply(client, 204, "No Content", "text/plain", "")
    else
      reply_plain(client, 404, "Not Found", "not found")
    end
  end)
  if not ok then
    log.warn("[edgebridge][server] handler error: " .. tostring(err))
    pcall(function() reply_plain(client, 500, "Server Error", "internal error") end)
  end
  pcall(function() client:close() end)
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------

local function hub_ip_from_driver(driver)
  local env = (driver and driver.environment_info) or {}
  return env.hub_ipv4
end

function M.is_running()
  return state.running and state.sock ~= nil
end

function M.start(driver)
  if state.running then return true end
  state.driver = driver

  local host = hub_ip_from_driver(driver) or "0.0.0.0"
  local sock = socket.tcp()
  pcall(function() sock:setoption("reuseaddr", true) end)
  local ok, berr = sock:bind(host, 0)
  if not ok then
    pcall(function() sock:close() end)
    sock = socket.tcp()
    pcall(function() sock:setoption("reuseaddr", true) end)
    ok, berr = sock:bind("*", 0)
    if not ok then
      log.warn("[edgebridge][server] bind failed: " .. tostring(berr))
      return false
    end
  end
  local lok, lerr = sock:listen(8)
  if not lok then
    log.warn("[edgebridge][server] listen failed: " .. tostring(lerr))
    pcall(function() sock:close() end)
    return false
  end
  local bound_ip, bound_port = sock:getsockname()
  state.sock    = sock
  state.host    = hub_ip_from_driver(driver) or bound_ip
  state.port    = bound_port
  state.running = true
  log.info(string.format("[edgebridge][server] listening on %s:%d",
    state.host, state.port))

  cosock.spawn(function()
    while state.running and state.sock do
      local client, aerr = state.sock:accept()
      if client then
        cosock.spawn(function() handle_client(client) end, "edgebridge-server-conn")
      elseif aerr and aerr ~= "timeout" then
        log.warn("[edgebridge][server] accept: " .. tostring(aerr))
        socket.sleep(1)
      end
    end
  end, "edgebridge-server-accept")
  return true
end

function M.stop()
  state.running = false
  if state.sock then
    pcall(function() state.sock:close() end)
    state.sock = nil
  end
  log.info("[edgebridge][server] stopped")
end

-- Returns the hub-side URL ("http://<hub_ip>:<port>/"). The driver registers
-- a redirect on the bridge so users get a stable URL even when this port
-- changes after a hub restart.
function M.get_hub_url()
  if not state.running then return nil end
  return string.format("http://%s:%d/", state.host or "0.0.0.0", state.port or 0)
end

return M
