---@class cmakeseer.CMakeSettings
---@field configureArgs table<string> Contains arguments to be appended to the configure command.
---@field configureSettings table<string, string|boolean|number> Contains the definition:value pairs to be used when configuring the CMake project.
---@field kit_name string? The name of the kit to use.
---@field configure_preset string? The name of the configure preset to use.
---@field build_preset string? The name of the build preset to use.
---@field variant cmakeseer.Variant? The variant to use (e.g., Debug, Release).
---@field parallel (integer|fun(): integer?)? The value to pass to CMake with the parallel flag. Negative or `nil` means don't pass the parallel flag. `0` means to pass the parallel flag without arguments.

---@type cmakeseer.CMakeSettings? The settings actually used.
local _settings = nil

local M = {}

---@return cmakeseer.CMakeSettings default_settings The default settings to use.
function M.get_default_settings()
  local config = require("cmakeseer").get_config()
  local defaults = config.default_cmake_settings or {}

  -- Ensure new fields have sensible defaults
  defaults.variant = defaults.variant or require("cmakeseer.state").Variant.Debug

  return defaults
end

---@return cmakeseer.CMakeSettings settings The current CMake settings.
function M.get_settings()
  _settings = _settings or M.get_default_settings()
  return _settings
end

---@param settings cmakeseer.CMakeSettings? The new settings to use. `nil` will reset to default. Will be taken by-copy.
function M.set_settings(settings)
  ---@diagnostic disable-next-line: param-type-mismatch
  _settings = vim.deepcopy(settings)
end

--- Resets the settings to defaults.
function M.reset_settings()
  _settings = nil
end

return M
