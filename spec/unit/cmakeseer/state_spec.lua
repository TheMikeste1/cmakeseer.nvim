local Settings = require("cmakeseer.settings")
local Persistence = require("cmakeseer.persistence")
local NeoconfWorkspace = require("neoconf.workspace")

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

  tmp = require("spec.fixtures.tmpdir")()

  setup(function()
    original_find_root = NeoconfWorkspace.find_root
    original_save_selection = Persistence.save_selection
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
end)
