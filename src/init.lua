-- init.lua
--
-- Glue: lifecycle handlers, capability handlers, and the setup -> main
-- profile switch trigger. Per-concern logic lives in sibling modules:
--   * mdns.lua / bridge_api.lua  -> bridge discovery + API wrappers
--   * setup_server.lua / setup_html.lua  -> in-hub HTTP demo page
--   * discovery.lua  -> create new setup-profile devices on demand
--   * emitters.lua  -> setupCard HTML rendering
--   * profile_switcher.lua  -> the one-shot setup -> main swap

local Driver       = require "st.driver"
local capabilities = require "st.capabilities"
local cosock       = require "cosock"
local log          = require "log"

local mdns             = require "mdns"
local bridge_api       = require "bridge_api"
local discovery        = require "discovery"
local emitters         = require "emitters"
local setup_server     = require "setup_server"

local DEFAULT_PORT     = 8088
local SETUPCARD_ID     = "samplecircle50208.setupCard"

-- Each device gets its own bridge-side redirect path so multiple devices
-- on the same bridge don't trample each other's setup pages. Slot 1 keeps
-- the short "/sample" path; slot N>1 becomes "/sampleN".
local function slot_of(device)
  local dni = device.device_network_id or ""
  return dni:match("^edgebridge%-base:(%d+)$")
end

local function redirect_path_for(device)
  local slot = slot_of(device)
  if not slot then return nil end
  return (slot == "1") and "/sample" or ("/sample" .. slot)
end

----------------------------------------------------------------------------
-- Profile detection
----------------------------------------------------------------------------

local function profile_name(device)
  return (device.profile and device.profile.name) or ""
end

local function is_setup_profile(device)
  if not device.profile or not device.profile.components then return false end
  for _, comp in pairs(device.profile.components) do
    if comp.capabilities and comp.capabilities[SETUPCARD_ID] then return true end
  end
  return false
end

----------------------------------------------------------------------------
-- Stable redirect: /sample -> hub HTTP server URL
----------------------------------------------------------------------------

-- The hub HTTP server binds to an ephemeral port that can change across
-- restarts. We register a stable path on the bridge so the user-visible
-- URL stays constant. session_key dedup avoids re-registering on every
-- lifecycle callback.
local function try_register_redirect(device)
  local ip   = device:get_field("bridge_ip") or ""
  local port = tonumber(device:get_field("bridge_port")) or DEFAULT_PORT
  if ip == "" then return end

  local path = redirect_path_for(device)
  if not path then
    log.warn("[edgebridge][redirect] cannot derive slot from DNI: " .. (device.device_network_id or ""))
    return
  end

  -- Target URL embeds the slot so the hub server knows which device the
  -- inbound request belongs to. Without this, all clicks land on the same
  -- arbitrary "first" device and Currently stored / Complete Setup affect
  -- the wrong slot.
  local hub = setup_server.get_hub_url()
  if not hub or hub == "" then return end
  local target = hub .. "?slot=" .. tostring(slot_of(device))

  local session_key = string.format("%s:%d%s->%s", ip, port, path, target)
  if device:get_field("redirect_session") == session_key then return end

  local ok = bridge_api.register_redirect(ip, port, path, target)
  if ok then
    local stable = string.format("http://%s:%d%s", ip, port, path)
    device:set_field("redirect_url",     stable,      { persist = true })
    device:set_field("redirect_session", session_key, { persist = false })
  else
    device:set_field("redirect_url",     nil, { persist = true })
    device:set_field("redirect_session", nil, { persist = false })
  end
end

----------------------------------------------------------------------------
-- Setup card refresh
----------------------------------------------------------------------------

local function refresh_setup_card(device)
  if not is_setup_profile(device) then return end
  local ip   = device:get_field("bridge_ip") or ""
  local port = tostring(device:get_field("bridge_port") or "")
  if ip == "" then
    emitters.emit_setup(device, "not_found", "", "", nil, nil)
    return
  end
  local stable = device:get_field("redirect_url") or ""
  local link = (stable ~= "") and stable or setup_server.get_hub_url() or ""
  emitters.emit_setup(device, "ready", ip, port, link, nil)
end

----------------------------------------------------------------------------
-- Bridge discovery (manual prefs > mDNS)
----------------------------------------------------------------------------

local function start_bridge_discovery(device)
  local raw         = device.preferences or {}
  local manual_ip   = (raw.bridgeIp   and raw.bridgeIp   ~= "") and raw.bridgeIp or nil
  local manual_port = tonumber(raw.bridgePort) or DEFAULT_PORT

  if manual_ip then
    log.info("[edgebridge] manual bridge: " .. manual_ip .. ":" .. tostring(manual_port))
    device:set_field("bridge_ip",   manual_ip,   { persist = true })
    device:set_field("bridge_port", manual_port, { persist = true })
    try_register_redirect(device)
    refresh_setup_card(device)
    return
  end

  emitters.emit_setup(device, "searching", "", "", nil, nil)
  log.info("[edgebridge] mDNS discovery starting")
  mdns.find_bridge_async(function(ip, port)
    if ip then
      log.info(string.format("[edgebridge] mDNS found %s:%d", ip, port))
      device:set_field("bridge_ip",   ip,   { persist = true })
      device:set_field("bridge_port", port, { persist = true })
      try_register_redirect(device)
      refresh_setup_card(device)
    else
      log.warn("[edgebridge] mDNS no result; user must set Bridge IP manually")
      emitters.emit_setup(device, "not_found", "", "", nil, nil)
    end
  end)
end

----------------------------------------------------------------------------
-- Main-profile health check (ping -> switch on/off + healthCheck)
----------------------------------------------------------------------------

local function emit_main_status(device, alive, reason)
  local sw = capabilities.switch
  local hc = capabilities.healthCheck
  if alive then
    pcall(device.emit_event, device, sw.switch.on())
    pcall(device.emit_event, device, hc.healthStatus("online"))
  else
    pcall(device.emit_event, device, sw.switch.off())
    pcall(device.emit_event, device, hc.healthStatus("offline"))
    if reason then log.warn("[edgebridge] bridge unreachable: " .. reason) end
  end
end

-- Read the user-toggleable debug preference. Per-call read keeps it cheap
-- and always reflects the latest preference value without lifecycle plumbing.
local function debug_on(device)
  local prefs = device.preferences or {}
  return prefs.enableDebugLog == true
end

local function ping_and_emit(device)
  local ip   = device:get_field("bridge_ip") or ""
  local port = tonumber(device:get_field("bridge_port")) or DEFAULT_PORT
  if ip == "" then
    emit_main_status(device, false, "no_bridge_cached")
    return
  end
  cosock.spawn(function()
    if debug_on(device) then
      log.info(string.format("[edgebridge][debug] ping %s:%d", ip, port))
    end
    local resp, err = bridge_api.ping(ip, port)
    if debug_on(device) then
      log.info(string.format("[edgebridge][debug] ping result: alive=%s err=%s",
        tostring(resp ~= nil), tostring(err)))
    end
    emit_main_status(device, resp ~= nil, err)
  end, "edgebridge-ping")
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------

local function device_init(driver, device)
  log.info("[edgebridge] device_init: " .. device.device_network_id
    .. " profile=" .. profile_name(device))

  -- The HTTP server is shared across all devices (one per driver).
  setup_server.start(driver)

  if is_setup_profile(device) then
    if (device:get_field("bridge_ip") or "") == "" then
      start_bridge_discovery(device)
    else
      try_register_redirect(device)
      refresh_setup_card(device)
    end
  else
    -- main profile: default switch to off until a ping confirms alive.
    -- Without this seed the UI shows "--" before the async ping resolves.
    emit_main_status(device, false, nil)
    if (device:get_field("bridge_ip") or "") == "" then
      start_bridge_discovery(device)
    else
      try_register_redirect(device)
    end
    ping_and_emit(device)
  end
end

local function device_removed(driver, device)
  log.info("[edgebridge] device_removed: " .. device.device_network_id)
  if #driver:get_devices() == 0 then
    setup_server.stop()
  end
end

local function info_changed(driver, device, event, args)
  local raw      = device.preferences or {}
  local old      = (args and args.old_st_store and args.old_st_store.preferences) or {}

  -- Manual bridge override (both profiles share these prefs)
  local manual_ip   = (raw.bridgeIp   and raw.bridgeIp   ~= "") and raw.bridgeIp or nil
  local manual_port = tonumber(raw.bridgePort) or DEFAULT_PORT
  local ip_changed  = manual_ip and (manual_ip ~= old.bridgeIp or manual_port ~= tonumber(old.bridgePort or DEFAULT_PORT))
  if manual_ip and ip_changed then
    device:set_field("bridge_ip",        manual_ip,   { persist = true })
    device:set_field("bridge_port",      manual_port, { persist = true })
    device:set_field("redirect_session", nil,         { persist = false })
    try_register_redirect(device)
  end

  if is_setup_profile(device) then
    -- The profile swap is now triggered by the "Complete Setup" button on
    -- the in-hub demo page (POST /complete-setup -> profile_switcher).
    -- Nothing to do here for setup profiles besides refreshing the card.
    refresh_setup_card(device)
  else
    -- addNewDevice edge-detection: false -> true spawns a new setup device
    local prev_add_pref  = old.addNewDevice == true
    local prev_add_field = device:get_field("prev_add_new_device") == true
    local curr_add       = raw.addNewDevice == true
    if curr_add and not prev_add_pref and not prev_add_field then
      discovery.add_setup_device(driver)
    end
    device:set_field("prev_add_new_device", curr_add, { persist = true })
    if ip_changed then ping_and_emit(device) end
  end
end

----------------------------------------------------------------------------
-- LAN info change: hub HTTP server port may shift, so re-register redirect
----------------------------------------------------------------------------

local function on_lan_info_changed(driver, hub_ipv4)
  log.info("[edgebridge] lan_info_changed: " .. tostring(hub_ipv4))
  setup_server.stop()
  setup_server.start(driver)
  for _, device in ipairs(driver:get_devices()) do
    device:set_field("redirect_session", nil, { persist = false })
    try_register_redirect(device)
    if is_setup_profile(device) then refresh_setup_card(device) end
  end
end

----------------------------------------------------------------------------
-- Capability handlers
----------------------------------------------------------------------------

local function handle_refresh(driver, device, cmd)
  if is_setup_profile(device) then
    refresh_setup_card(device)
  else
    ping_and_emit(device)
  end
end

-- Momentary push: trigger a ping. Switch state reflects the result.
local function handle_push(driver, device, cmd)
  log.info("[edgebridge] push -> ping")
  ping_and_emit(device)
end

-- Echo the on/off command back so the UI updates immediately. In a real
-- driver this is where you'd call your device's on/off API via the bridge;
-- here we just reflect the user's tap.
local function handle_switch(driver, device, cmd)
  log.info("[edgebridge] switch -> " .. tostring(cmd.command))
  if cmd.command == "on" then
    device:emit_event(capabilities.switch.switch.on())
  else
    device:emit_event(capabilities.switch.switch.off())
  end
end

----------------------------------------------------------------------------
-- Driver
----------------------------------------------------------------------------

local driver = Driver("EdgeBridge Base", {
  discovery = discovery.handle_discovery,

  lifecycle_handlers = {
    init        = device_init,
    removed     = device_removed,
    infoChanged = info_changed,
  },

  lan_info_changed_handler = on_lan_info_changed,

  capability_handlers = {
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = handle_refresh,
    },
    [capabilities.momentary.ID] = {
      [capabilities.momentary.commands.push.NAME] = handle_push,
    },
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME]  = handle_switch,
      [capabilities.switch.commands.off.NAME] = handle_switch,
    },
  },
})

log.info("[edgebridge] EdgeBridge Base driver starting")
driver:run()
