-- profile_switcher.lua
--
-- Single concern: swap the active profile from "setup" to "main" exactly
-- once. Triggered when the user clicks "Complete Setup" on the in-hub
-- demo page (POST /complete-setup -- see setup_server.lua).
--
-- The "back to setup" direction is intentionally not supported. If a user
-- wants to redo setup, deleting and re-adding the device is the cleanest
-- path -- and it keeps this module trivial.

local log = require "log"

local M = {}

-- Swap to main profile. Idempotent via the device's actual profile name --
-- if the device is already on main, the call is a no-op. Don't gate on a
-- persisted field: that would block legitimate re-swaps after a driver
-- redeploy or any state where the device is back on setup.
-- Returns true on success (or already on main), false on error.
function M.switch_to_main(device)
  local current = (device.profile and device.profile.name) or ""
  if current == "main" then
    log.info("[edgebridge][switch] already on main, ignoring")
    return true
  end
  log.info("[edgebridge][switch] complete-setup -> main profile (from " .. current .. ")")
  local ok, err = pcall(function()
    device:try_update_metadata({ profile = "main" })
  end)
  if not ok then
    log.warn("[edgebridge][switch] failed: " .. tostring(err))
    return false
  end
  return true
end

return M
