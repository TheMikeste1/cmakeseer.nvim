--- A persistence module for saving and loading CMakeSeer selections to Neoconf's settings files.
--- Neoconf is an optional dependency: when it is unavailable, every operation is a silent no-op,
--- since there would be no settings file for Neoconf to read.
local M = {}

---@param json_string string JSONC string to decode.
---@return table settings Decoded settings object.
local function jsonc_decode(json_string)
  return require("neoconf.util").json_decode(json_string)
end

--- Persistence targets Neoconf's settings files, so Neoconf must be loadable.
---@return boolean available True when the Neoconf plugin can be required.
local function neoconf_is_available()
  return pcall(require, "neoconf")
end

--- Returns the absolute path to a project-local Neoconf settings file.
--- Uses the configured local settings pattern, or Neoconf's default when unset.
--- Returns nil when Neoconf is unavailable, meaning there is no file to persist to.
---@param project_root string? Optional project root path
---@return string? path Absolute path to the local Neoconf settings file, or nil
function M.get_config_file_path(project_root)
  if not neoconf_is_available() then
    return nil
  end

  local root = project_root or require("neoconf.workspace").find_root({})
  local NeoconfConfig = require("neoconf.config")
  local local_settings = NeoconfConfig.options.local_settings or NeoconfConfig.defaults.local_settings

  ---@type string[]
  local patterns = {}
  if type(local_settings) == "table" then
    vim.list_extend(patterns, local_settings)
  else
    table.insert(patterns, local_settings)
  end

  ---@type string?
  local fallback_path
  for _, pattern in ipairs(patterns) do
    local candidate = vim.fs.joinpath(root, pattern)
    local expanded = vim.fn.expand(candidate, false, true)
    assert(type(expanded) == "table")
    for _, match in ipairs(expanded) do
      local stat = vim.uv.fs_stat(match)
      if stat ~= nil and stat.type == "file" then
        return match
      end
    end

    if not pattern:find("[*?%[%]{}]") then
      fallback_path = candidate
      break
    end
  end

  return fallback_path
end

--- Loads a selection value from Neoconf settings.
--- Uses vim.json.decode() for parsing and handles corrupted JSON and missing files.
--- Returns the default when Neoconf is unavailable.
---@param key string The settings key to load
---@param default any The default value if key doesn't exist
---@param project_root string? Optional project root path
---@return any value The loaded value or default
function M.load_selection(key, default, project_root)
  local config_file_path = M.get_config_file_path(project_root)
  if config_file_path == nil then
    return default
  end

  -- Check if file exists and is a regular file
  local stat_ok, stat = pcall(vim.uv.fs_stat, config_file_path)
  if not stat_ok or not stat or stat.type ~= "file" then
    return default
  end

  -- Read file contents
  local lines = vim.fn.readfile(config_file_path)
  if not lines then
    return default
  end

  -- Parse JSON
  local json_str = table.concat(lines, "\n")
  local decode_ok, settings = pcall(jsonc_decode, json_str)
  if not decode_ok or type(settings) ~= "table" then
    return default
  end

  local cmake = settings.cmake
  if type(cmake) ~= "table" then
    return default
  end
  return cmake[key] ~= nil and cmake[key] or default
end

--- Saves a selection value to the project's Neoconf settings file.
--- Performs deep merge into existing cmake settings, preserving other settings.
--- Does nothing when Neoconf is unavailable.
---@param key string The settings key (e.g., "kit_name", "configure_preset")
---@param value any The value to save (string, nil, etc.)
---@param project_root string? Optional project root path
---@return boolean success True if the save succeeded
---@return string? error_message Error message if save failed
function M.save_selection(key, value, project_root)
  local config_file_path = M.get_config_file_path(project_root)
  if config_file_path == nil then
    -- Neoconf is unavailable: there is no settings file to persist to.
    return false
  end

  -- Read existing settings
  local existing_settings = {}
  -- Use pcall to handle errors like "is a directory"
  local stat_ok, stat = pcall(vim.uv.fs_stat, config_file_path)
  if stat_ok and stat and stat.type == "file" then
    -- File exists, read it
    local lines = vim.fn.readfile(config_file_path)
    if lines then
      local json_str = table.concat(lines, "\n")
      local decode_ok, decoded = pcall(jsonc_decode, json_str)
      if not decode_ok or type(decoded) ~= "table" then
        return false, "Failed to decode existing Neoconf settings"
      end
      existing_settings = decoded
    end
  end

  -- Deep merge into cmake settings
  local cmake = existing_settings.cmake or {}
  if type(cmake) ~= "table" then
    return false, "Invalid cmake settings in Neoconf file"
  end

  -- If value is nil, remove the key; otherwise set it
  if value == nil then
    cmake[key] = nil
  else
    cmake[key] = value
  end

  existing_settings.cmake = cmake

  -- Write updated settings
  local encode_ok, json_str = pcall(vim.json.encode, existing_settings, { indent = "  " })
  if not encode_ok then
    return false, "Failed to encode settings"
  end

  local lines = vim.split(json_str, "\n")
  vim.fn.mkdir(vim.fs.dirname(config_file_path), "p")
  -- Use pcall because writefile throws on directories
  local write_ok, write_err = pcall(vim.fn.writefile, lines, config_file_path)
  if not write_ok or write_err ~= 0 then
    return false, "Failed to write file"
  end

  return true
end

return M
