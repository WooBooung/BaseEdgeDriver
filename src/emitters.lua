-- emitters.lua
--
-- Single helper for the setupCard HTML attribute. The setup profile shows
-- a small card on the device detail screen; main profile doesn't include
-- the capability so emit calls are no-ops there.

local capabilities = require "st.capabilities"
local log          = require "log"

local SETUPCARD_ID = "samplecircle50208.setupCard"
local setupcard    = capabilities[SETUPCARD_ID]

local M = {}

local function profile_has_setupcard(device)
  local prof = device.profile
  if not prof or not prof.components then return false end
  for _, comp in pairs(prof.components) do
    if comp.capabilities and comp.capabilities[SETUPCARD_ID] then
      return true
    end
  end
  return false
end

-- status: "searching" | "not_found" | "ready" | "error"
-- For "ready", pass open_url (the stable bridge redirect URL preferred,
-- falling back to the raw hub URL) so the card can show a clickable link.
function M.emit_setup(device, status, bridge_ip, bridge_port, open_url, message)
  if not profile_has_setupcard(device) then return end
  if not (setupcard and setupcard.info) then
    log.warn("[edgebridge][emit] setupCard capability not registered")
    return
  end

  -- Card text size: `<small>` alone renders too large on the device card,
  -- so we set an explicit relative size (em) that scales with the user's
  -- font-size accessibility setting instead of hard-coding pixels.
  local FS = "font-size:0.75em"

  local html
  if status == "searching" then
    html = string.format(
      "<center><small style='%s'>Looking for EdgeBridge on your LAN...</small></center>", FS)
  elseif status == "not_found" then
    html = string.format(
      "<center><small style='%s;color:#ef6c00'>"
      .. "Bridge not found<br>"
      .. "Set IP/Port in settings."
      .. "</small></center>", FS)
  elseif status == "ready" then
    -- Line 1: gear icon + short link label (host:port/path), without the
    --         http:// scheme to save horizontal space on small device cards.
    -- Line 2: bridge confirmation, kept for parity with thingsla-free's card.
    local url = (open_url and open_url ~= "") and open_url or ""
    local short = url:gsub("^https?://", "")
    local link = ""
    if url ~= "" then
      link = string.format(
        "<a href='%s' target='_blank' "
        .. "style='%s;color:#1e88e5;text-decoration:none;word-break:break-all'>"
        .. "&#9881; %s</a><br>",
        url, FS, short)
    end
    html = string.format(
      "<center>%s<small style='%s;color:#43a047'>Bridge: %s:%s</small></center>",
      link, FS, tostring(bridge_ip or ""), tostring(bridge_port or ""))
  elseif status == "error" then
    html = string.format(
      "<center><small style='%s;color:#e53935'>%s</small></center>",
      FS, tostring(message or "error"))
  else
    html = string.format(
      "<center><small style='%s'>%s</small></center>", FS, tostring(status))
  end

  -- Dedup: skip if the rendered html matches what we last emitted. The
  -- attribute value is an object (`{ html: "..." }`) so every emit shows
  -- up in device history as the full JSON; suppressing duplicates keeps
  -- the history readable.
  if device:get_field("last_setup_html") == html then return end

  local ok, err = pcall(device.emit_event, device, setupcard.info({ value = { html = html } }))
  if not ok then
    log.warn("[edgebridge][emit] failed: " .. tostring(err))
  else
    device:set_field("last_setup_html", html, { persist = false })
  end
end

return M
