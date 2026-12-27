-- The default_preset tests stub vim.notify_once; W122 flags writes to
-- fields of the read-only `vim` global declared in .luacheckrc.
-- luacheck: ignore 122

local Settings = require("cmakeseer.settings")
local Persistence = require("cmakeseer.persistence")
local NeoconfWorkspace = require("neoconf.workspace")
local CMakeSeer = require("cmakeseer")

---Records calls to `Persistence.save_selection` while spied upon.
---@type table[]
local save_selection_calls = {}

---Replaces `Persistence.save_selection` with a spy that records its arguments.
---@return fun(key: string, value: any): boolean spy
local function spy_save_selection()
  return function(key, value)
    table.insert(save_selection_calls, { key = key, value = value })
    return true
  end
end

describe("state module", function()
  ---@type table
  local tmp
  ---@type table
  local State
  local original_find_root
  local original_save_selection
  local original_cmake_preset

  tmp = require("spec.fixtures.tmpdir")()

  setup(function()
    original_find_root = NeoconfWorkspace.find_root
    original_save_selection = Persistence.save_selection
    original_cmake_preset = package.loaded["cmakeseer.cmake.preset"]
  end)

  before_each(function()
    save_selection_calls = {}
    NeoconfWorkspace.find_root = function()
      return tmp.path
    end
    -- Seed an empty settings table, so the settings snapshot is a private copy that writes may sync into.
    Settings.set_settings({ configureArgs = {}, configureSettings = {} })
    -- Use a fresh state module, since the selections live in module-level state.
    package.loaded["cmakeseer.state"] = nil
    State = require("cmakeseer.state")
  end)

  after_each(function()
    NeoconfWorkspace.find_root = original_find_root
    Persistence.save_selection = original_save_selection
    Settings.reset_settings()
  end)

  describe("set_targets", function()
    local Target = require("cmakeseer.cmake.file_api.object_kind.codemodel.target")

    local function make_target()
      local target, err = Target.try_from_json({
        name = "app",
        id = "app::@1",
        type = Target.Type.Executable,
        paths = { source = ".", build = "." },
        backtraceGraph = { nodes = {}, commands = {}, files = {} },
      })
      assert(target, err)
      return target
    end

    it("stores codemodel targets and accepts an empty list to clear them", function()
      local targets = { make_target() }
      State.set_targets(targets)
      assert.are.equal(targets, State.targets())
      State.set_targets({})
      assert.are.equal(0, #State.targets())
    end)

    it("rejects non-lists and sparse lists", function()
      assert.has_error(function()
        State.set_targets(nil)
      end)
      assert.has_error(function()
        State.set_targets({ app = make_target() })
      end)
      assert.has_error(function()
        State.set_targets({ [2] = make_target() })
      end)
    end)

    it("rejects invalid entries without replacing the previous targets", function()
      local valid = make_target()
      local previous = { valid }
      State.set_targets(previous)

      local function reject(target)
        assert.has_error(function()
          State.set_targets({ valid, target })
        end)
        assert.are.equal(previous, State.targets())
      end

      reject(false)
      reject({})
      reject(vim.tbl_extend("force", valid, { name = 1 }))
      reject(vim.tbl_extend("force", valid, { id = false }))
      reject(vim.tbl_extend("force", valid, { type = "UNKNOWN" }))
      reject(vim.tbl_extend("force", valid, { imported = "false" }))
      reject(vim.tbl_extend("force", valid, { build = false }))
      reject(vim.tbl_extend("force", valid, { backtrace_graph = {} }))
    end)
  end)

  describe("selections", function()
    it("lazily loads a persisted configure preset on first read", function()
      Settings.set_settings({ configureArgs = {}, configureSettings = {}, configure_preset = "linux-debug" })

      assert.are.equal("linux-debug", State.selections.configure_preset)
    end)

    it("defaults the variant to Debug when nothing is persisted", function()
      assert.are.equal(State.Variant.Debug, State.selections.variant)
    end)

    it("clears a persisted configure preset even when it was never lazily loaded", function()
      Settings.set_settings({ configureArgs = {}, configureSettings = {}, configure_preset = "linux-debug" })
      assert.is_true(Persistence.save_selection("configure_preset", "linux-debug", tmp.path))

      -- The selection has not been read yet, so the raw value is still nil.
      State.selections.configure_preset = nil

      assert.is_nil(Persistence.load_selection("configure_preset", nil, tmp.path))
      assert.is_nil(State.selections.configure_preset)
    end)

    it("clears a persisted build preset even when it was never lazily loaded", function()
      Settings.set_settings({ configureArgs = {}, configureSettings = {}, build_preset = "linux-release" })
      assert.is_true(Persistence.save_selection("build_preset", "linux-release", tmp.path))

      State.selections.build_preset = nil

      assert.is_nil(Persistence.load_selection("build_preset", nil, tmp.path))
    end)

    it("clears the persisted value when the preset was lazily loaded first", function()
      Settings.set_settings({ configureArgs = {}, configureSettings = {}, configure_preset = "linux-debug" })
      assert.is_true(Persistence.save_selection("configure_preset", "linux-debug", tmp.path))

      assert.are.equal("linux-debug", State.selections.configure_preset)

      State.selections.configure_preset = nil

      assert.is_nil(Persistence.load_selection("configure_preset", nil, tmp.path))
    end)

    it("does not persist again when the value equals the lazily loaded one", function()
      Settings.set_settings({ configureArgs = {}, configureSettings = {}, configure_preset = "linux-debug" })
      Persistence.save_selection = spy_save_selection()

      State.selections.configure_preset = "linux-debug"

      assert.are.same({}, save_selection_calls)
    end)

    it("persists the kit name when selecting a kit", function()
      Persistence.save_selection = spy_save_selection()

      ---@type cmakeseer.Kit
      local kit = { name = "gcc-13", compilers = { C = "/usr/bin/cc" } }
      State.selections.kit = kit

      assert.are.same({ { key = "kit_name", value = "gcc-13" } }, save_selection_calls)
    end)

    it("persists variant changes and keeps the settings in sync", function()
      Persistence.save_selection = spy_save_selection()

      State.selections.variant = "Release"

      assert.are.same({ { key = "variant", value = "Release" } }, save_selection_calls)
      assert.are.equal("Release", Settings.get_settings().variant)
    end)
  end)

  describe("default_preset", function()
    local original_notify_once = vim.notify_once
    local known_configure_presets
    local fetch_presets_calls

    ---Every vim.notify_once call, as { message = string, level = integer }.
    ---@type table[]
    local notify_once_calls

    before_each(function()
      known_configure_presets = { "linux-debug", "linux-release" }
      fetch_presets_calls = {}
      notify_once_calls = {}
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.notify_once = function(message, level)
        table.insert(notify_once_calls, { message = message, level = level })
      end
      package.loaded["cmakeseer.cmake.preset"] = {
        Types = {
          Configure = "configure",
          Build = "build",
          Test = "test",
          Package = "package",
          Workflow = "workflow",
        },
        fetch_presets = function(dir, preset_type)
          table.insert(fetch_presets_calls, { dir = dir, preset_type = preset_type })
          return vim.deepcopy(known_configure_presets)
        end,
        -- `resolve_build_directory` in init.lua calls this; return nil so it
        -- falls through to the default build directory instead of reading
        -- preset files from disk.
        try_determine_binary_dir = function()
          return nil
        end,
      }
      -- Start each test with no default preset configured.
      CMakeSeer.get_config().default_preset = nil
    end)

    after_each(function()
      package.loaded["cmakeseer.cmake.preset"] = original_cmake_preset
      vim.notify_once = original_notify_once
      CMakeSeer.get_config().default_preset = nil
    end)

    it("selects no preset when the option is disabled", function()
      assert.is_nil(State.selections.configure_preset)
      assert.are.same({}, fetch_presets_calls)
    end)

    it("selects the known preset from the string form", function()
      CMakeSeer.get_config().default_preset = "linux-debug"

      assert.are.equal("linux-debug", State.selections.configure_preset)

      local CMakePreset = require("cmakeseer.cmake.preset")
      assert.are.same({
        { dir = CMakeSeer.get_config():get_project_root(), preset_type = CMakePreset.Types.Configure },
      }, fetch_presets_calls)
    end)

    it("selects nil for an empty string default", function()
      CMakeSeer.get_config().default_preset = ""

      assert.is_nil(State.selections.configure_preset)
      assert.are.same({}, fetch_presets_calls)
    end)

    it("selects nil for an unknown preset name", function()
      CMakeSeer.get_config().default_preset = "does-not-exist"

      assert.is_nil(State.selections.configure_preset)
    end)

    it("selects the preset returned by the function form", function()
      CMakeSeer.get_config().default_preset = function()
        return "linux-release"
      end

      assert.are.equal("linux-release", State.selections.configure_preset)

      local CMakePreset = require("cmakeseer.cmake.preset")
      assert.are.same({
        { dir = CMakeSeer.get_config():get_project_root(), preset_type = CMakePreset.Types.Configure },
      }, fetch_presets_calls)
    end)

    it("selects nil when the function returns nil", function()
      CMakeSeer.get_config().default_preset = function()
        return nil
      end

      assert.is_nil(State.selections.configure_preset)

      -- The function form fetches eagerly, before invoking the callback.
      local CMakePreset = require("cmakeseer.cmake.preset")
      assert.are.same({
        { dir = CMakeSeer.get_config():get_project_root(), preset_type = CMakePreset.Types.Configure },
      }, fetch_presets_calls)
    end)

    it("selects nil when the function returns an empty string", function()
      CMakeSeer.get_config().default_preset = function()
        return ""
      end

      assert.is_nil(State.selections.configure_preset)

      -- The function form fetches eagerly, before invoking the callback.
      local CMakePreset = require("cmakeseer.cmake.preset")
      assert.are.same({
        { dir = CMakeSeer.get_config():get_project_root(), preset_type = CMakePreset.Types.Configure },
      }, fetch_presets_calls)
    end)

    it("selects nil when the function returns an unknown preset", function()
      CMakeSeer.get_config().default_preset = function()
        return "does-not-exist"
      end

      assert.is_nil(State.selections.configure_preset)
    end)

    it("selects nil when the function returns a non-string value", function()
      -- Deliberately violates the declared `string?` return type: the read must tolerate it.
      ---@return any
      local function returning_non_string()
        return { "linux-debug" }
      end

      CMakeSeer.get_config().default_preset = returning_non_string

      assert.is_nil(State.selections.configure_preset)
    end)

    it("selects no preset and notifies when the function errors", function()
      CMakeSeer.get_config().default_preset = function()
        error("boom")
      end

      assert.is_nil(State.selections.configure_preset)
      assert.are.equal(1, #notify_once_calls)
      assert.are.equal(vim.log.levels.ERROR, notify_once_calls[1].level)
      assert.matches("boom", notify_once_calls[1].message)
    end)

    it("selects no preset when default_preset is neither a string nor a function", function()
      for _, value in ipairs({ 42, { "linux-debug" }, true, false }) do
        -- The assignment is deliberately type-invalid: that is what the test exercises.
        ---@diagnostic disable-next-line: assign-type-mismatch
        CMakeSeer.get_config().default_preset = value

        assert.is_nil(State.selections.configure_preset)
        assert.are.same({}, fetch_presets_calls)
      end
    end)

    it("does not fetch while the option is disabled and selects a default configured later", function()
      -- Repeated reads while disabled must not query CMake.
      assert.is_nil(State.selections.configure_preset)
      assert.is_nil(State.selections.configure_preset)
      assert.is_nil(State.selections.configure_preset)
      assert.are.same({}, fetch_presets_calls)

      CMakeSeer.get_config().default_preset = "linux-debug"

      assert.are.equal("linux-debug", State.selections.configure_preset)
      assert.are.equal(1, #fetch_presets_calls)
    end)

    it("selects a preset added to the project after a failed resolution", function()
      CMakeSeer.get_config().default_preset = "windows-release"

      assert.is_nil(State.selections.configure_preset)
      assert.are.equal(1, #fetch_presets_calls)

      -- The user adds the preset to the project later; the next read must see it.
      known_configure_presets = { "linux-debug", "linux-release", "windows-release" }

      assert.are.equal("windows-release", State.selections.configure_preset)
      assert.are.equal(2, #fetch_presets_calls)
    end)

    it("selects a default introduced by setup() after a failed resolution", function()
      CMakeSeer.get_config().default_preset = "does-not-exist"

      assert.is_nil(State.selections.configure_preset)
      assert.are.equal(1, #fetch_presets_calls)

      CMakeSeer.setup({ default_preset = "linux-release" })

      assert.are.equal("linux-release", State.selections.configure_preset)
      assert.are.equal(2, #fetch_presets_calls)
    end)

    it("keeps a persisted configure preset over the default", function()
      Settings.set_settings({
        configureArgs = {},
        configureSettings = {},
        configure_preset = "linux-release",
      })
      CMakeSeer.get_config().default_preset = "linux-debug"

      assert.are.equal("linux-release", State.selections.configure_preset)
    end)

    it("keeps a session-selected configure preset over the default", function()
      Persistence.save_selection = spy_save_selection()
      CMakeSeer.get_config().default_preset = "linux-debug"

      State.selections.configure_preset = "linux-release"

      assert.are.equal("linux-release", State.selections.configure_preset)
    end)
  end)
end)
