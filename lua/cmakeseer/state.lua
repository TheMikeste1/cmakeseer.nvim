--- A variant is the name of the CMake configuration to build, e.g. `Debug` or `Release`.
--- Variants are not limited to any fixed set: the CMake file API reports the configurations available for the project, and those (or any other string) may be used.
---@alias cmakeseer.Variant string

--- The well-known variants, always available.
local Variant = {
  Debug = "Debug",
  Release = "Release",
  RelWithDebInfo = "RelWithDebInfo",
  MinSizeRel = "MinSizeRel",
  Unspecified = "Unspecified",
}

--- Maps state keys to settings keys
---@param state_key string The key in state.selections (e.g., "kit")
---@return string settings_key The key in settings (e.g., "kit_name")
local function get_persist_key(state_key)
  local key_map = {
    kit = "kit_name",
    configure_preset = "configure_preset",
    build_preset = "build_preset",
    variant = "variant",
  }
  return key_map[state_key] or state_key
end

--- Converts state values to settings values
---@param state_key string The key in state.selections
---@param value any The state value
---@return any settings_value The value to persist
local function get_persist_value(state_key, value)
  if state_key == "kit" then
    -- Convert kit object to kit name
    return value and value.name or nil
  end
  return value
end

--- @type cmakeseer.Kit[]
local __discovered_kits = {}
--- @type cmakeseer.cmake.file_api.object_kind.Codemodel.Target[]
local __targets = {}
--- @type string[] The names of the configurations reported by the CMake codemodel.
local __configuration_names = {}

---@class cmakeseer.State.Selections
local __selections = {
  --- @type cmakeseer.Kit? The selected kit. Might be `nil` if one has not been selected.
  kit = nil,
  ---@type cmakeseer.Variant? The variant to use, e.g. Debug or Release.
  variant = nil,
  ---@type string? The preset to use when configuring.
  configure_preset = nil,
  ---@type string? The preset to use when building.
  build_preset = nil,
}

---@return cmakeseer.Kit? selected_kit The currently selected kit, if one exists.
local function selected_kit()
  if __selections.kit ~= nil then
    return __selections.kit
  end

  local maybe_kit_name = require("cmakeseer.settings").get_settings().kit_name
  if maybe_kit_name then
    local kits = require("cmakeseer").get_all_kits()
    for _, kit in ipairs(kits) do
      if kit.name == maybe_kit_name then
        __selections.kit = kit
        return __selections.kit
      end
    end

    vim.notify_once("Unable to find selected kit: " .. maybe_kit_name, vim.log.levels.ERROR)
  end

  return nil
end

---@return string? selected_configure_preset The loaded preset or nil
local function selected_configure_preset()
  if __selections.configure_preset ~= nil then
    return __selections.configure_preset
  end

  local settings = require("cmakeseer.settings").get_settings()
  if settings.configure_preset ~= nil then
    __selections.configure_preset = settings.configure_preset
    return __selections.configure_preset
  end

  -- Auto-default from config.default_preset.
  local config = require("cmakeseer").get_config()
  local default_preset = config.default_preset

  local CMakePreset = require("cmakeseer.cmake.preset")
  ---@return string[] known_presets The configure presets reported by CMake.
  local function fetch_known_presets()
    return CMakePreset.fetch_presets(config:get_project_root(), CMakePreset.Types.Configure)
  end

  local candidate = nil
  local known_presets = nil
  if type(default_preset) == "string" then
    candidate = default_preset
  elseif type(default_preset) == "function" then
    known_presets = fetch_known_presets()
    local ok, result = pcall(default_preset, known_presets)
    if not ok then
      vim.notify_once("cmakeseer: default_preset function errored: " .. tostring(result), vim.log.levels.ERROR)
      candidate = nil
    else
      candidate = result
    end
  end

  if candidate ~= nil and candidate ~= "" then
    if known_presets == nil then
      known_presets = fetch_known_presets()
    end
    if vim.list_contains(known_presets, candidate) then
      __selections.configure_preset = candidate
      return __selections.configure_preset
    end
  end

  return nil
end

---@return string? selected_build_preset The loaded preset or nil
local function selected_build_preset()
  if __selections.build_preset ~= nil then
    return __selections.build_preset
  end

  local settings = require("cmakeseer.settings").get_settings()
  __selections.build_preset = settings.build_preset
  return __selections.build_preset
end

---@return cmakeseer.Variant selected_variant The loaded variant
local function selected_variant()
  if __selections.variant ~= nil then
    return __selections.variant
  end

  local settings = require("cmakeseer.settings").get_settings()
  __selections.variant = settings.variant or Variant.Debug
  return __selections.variant
end

--- Resolves the effective value of a selection, lazily loading it from the settings when it hasn't been loaded yet.
---@param key string The selection key (e.g., "kit")
---@return any value The effective value of the selection, or the raw value when the key has no lazy loader.
local function resolve_selection(key)
  if key == "kit" then
    return selected_kit()
  elseif key == "configure_preset" then
    return selected_configure_preset()
  elseif key == "build_preset" then
    return selected_build_preset()
  elseif key == "variant" then
    return selected_variant()
  end

  return __selections[key]
end

---@type cmakeseer.State.Selections
local selections_proxy = {}
setmetatable(selections_proxy, {
  --- Handles reads
  __index = function(_, key)
    return resolve_selection(key)
  end,
  --- Handles writes.
  --- Will handle all writes since the proxy doesn't actually have any contents.
  __newindex = function(_, key, value)
    local old_value = resolve_selection(key)
    if old_value == value then
      return
    end

    -- TODO: Handle validation
    __selections[key] = value

    local persist_key = get_persist_key(key)
    local persist_value = get_persist_value(key, value)

    -- Keep the settings in sync, so lazy loads observe the change immediately instead of
    -- resurrecting the previous value.
    require("cmakeseer.settings").get_settings()[persist_key] = persist_value

    -- Persist the selection
    local Persistence = require("cmakeseer.persistence")
    Persistence.save_selection(persist_key, persist_value)

    if key == "configure_preset" or key == "build_preset" or key == "variant" then
      require("cmakeseer").load_if_configured()
    end
  end,
})

local M = {
  Variant = Variant,
  selections = selections_proxy,
}

---@return string settings_key The key in settings (e.g., "kit_name")
---@param state_key string The key in state.selections (e.g., "kit")
function M.get_persist_key(state_key)
  return get_persist_key(state_key)
end

---@return cmakeseer.Kit[] kits The list of discovered kits.
function M.discovered_kits()
  return vim.deepcopy(__discovered_kits, true)
end

---@param kits cmakeseer.Kit[] The kits to be set.
function M.set_discovered_kits(kits)
  -- TODO: Validate kits
  __discovered_kits = kits
end

---@return cmakeseer.cmake.file_api.object_kind.Codemodel.Target[] targets The list of CMake targets.
function M.targets()
  return __targets
end
M.get_targets = M.targets

---@param targets cmakeseer.cmake.file_api.object_kind.Codemodel.Target[] The new list of CMake targets.
function M.set_targets(targets)
  vim.validate("targets", targets, vim.islist, false, "a list")
  local Target = require("cmakeseer.cmake.file_api.object_kind.codemodel.target")
  for i, target in ipairs(targets) do
    local key = ("targets[%d]"):format(i)
    vim.validate(key, target, "table")
    vim.validate(key .. ".name", target.name, "string")
    vim.validate(key .. ".id", target.id, "string")
    assert(vim.tbl_contains(Target.Type, target.type), key .. ".type is invalid")
    vim.validate(key .. ".source", target.source, "string")
    vim.validate(key .. ".build", target.build, "string")
    vim.validate(key .. ".imported", target.imported, "boolean")
    vim.validate(key .. ".local", target["local"], "boolean")
    vim.validate(key .. ".abstract", target.abstract, "boolean")
    vim.validate(key .. ".symbolic", target.symbolic, "boolean")
    vim.validate(key .. ".generator_provided", target.generator_provided, "boolean")
    vim.validate(key .. ".backtrace_graph", target.backtrace_graph, "table")
    vim.validate(key .. ".backtrace_graph.nodes", target.backtrace_graph.nodes, vim.islist, false, "a list")
  end

  __targets = targets
end

---@return string[] configuration_names The names of the configurations reported by the CMake codemodel.
function M.configuration_names()
  return vim.deepcopy(__configuration_names)
end

---@param configuration_names string[] The names of the configurations reported by the CMake codemodel.
function M.set_configuration_names(configuration_names)
  __configuration_names = configuration_names
end

---@return cmakeseer.cmake.file_api.object_kind.Codemodel.Target[] targets The list of CMake targets.
function M.reload_targets()
  if require("cmakeseer").project_is_configured() then
    require("cmakeseer.callbacks").on_post_configure_success()
  end

  return __targets
end

return M
