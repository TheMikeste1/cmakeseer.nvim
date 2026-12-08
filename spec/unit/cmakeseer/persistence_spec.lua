local Persistence = require("cmakeseer.persistence")
local NeoconfConfig = require("neoconf.config")
local NeoconfWorkspace = require("neoconf.workspace")
---Creates a temporary directory with a mock project root.
---@param test_dir string The test directory to create
---@param subdir_name string? Optional subdirectory name, defaults to a unique name
---@return string project_root The mock project root path
local function create_test_project(test_dir, subdir_name)
  subdir_name = (subdir_name or "test-project-") .. vim.fn.strftime("%Y%m%d%H%M%S") .. "-" .. math.random(10000)
  local project_root = vim.fs.joinpath(test_dir, subdir_name)
  vim.fn.mkdir(project_root, "p")
  return project_root
end

describe("persistence module", function()
  local tmp_dir
  local original_cwd
  local original_local_settings
  local original_find_root

  setup(function()
    tmp_dir = assert(vim.uv.fs_mkdtemp("nvim_test_XXXXXX"))
    original_cwd = vim.fn.getcwd()
    original_local_settings = NeoconfConfig.options.local_settings
    original_find_root = NeoconfWorkspace.find_root
  end)

  before_each(function()
    NeoconfConfig.options.local_settings = original_local_settings
    NeoconfWorkspace.find_root = original_find_root
  end)

  after_each(function()
    NeoconfConfig.options.local_settings = original_local_settings
    NeoconfWorkspace.find_root = original_find_root
  end)

  teardown(function()
    if tmp_dir and vim.uv.fs_stat(tmp_dir) then
      vim.fn.delete(tmp_dir, "rf")
    end
    if original_cwd then
      vim.fn.chdir(original_cwd)
    end
  end)

  describe("get_config_file_path", function()
    it("uses Neoconf's workspace root when no project root is passed", function()
      local project_root = create_test_project(tmp_dir)
      NeoconfWorkspace.find_root = function()
        return project_root
      end

      local path = Persistence.get_config_file_path()
      local expected = vim.fs.joinpath(project_root, ".neoconf.json")
      assert.are.equal(expected, path)

      local success = Persistence.save_selection("variant", "Release")

      assert.is_true(success)
      assert.are.equal("Release", Persistence.load_selection("variant", "Debug"))
      assert.are.equal("Release", vim.json.decode(table.concat(vim.fn.readfile(expected), "\n")).cmake.variant)
    end)

    it("uses Neoconf's configured local settings filename", function()
      local project_root = create_test_project(tmp_dir)
      NeoconfConfig.options.local_settings = "settings/cmake.jsonc"

      local expected = vim.fs.joinpath(project_root, "settings/cmake.jsonc")
      assert.are.equal(expected, Persistence.get_config_file_path(project_root))

      local success = Persistence.save_selection("variant", "Release", project_root)

      assert.is_true(success)
      local settings = vim.json.decode(table.concat(vim.fn.readfile(expected), "\n"))
      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("accepts optional project_root parameter", function()
      local project_root = create_test_project(tmp_dir)

      local path = Persistence.get_config_file_path(project_root)
      local expected = vim.fs.joinpath(project_root, ".neoconf.json")
      assert.are.equal(expected, path)
    end)
  end)

  describe("load_selection", function()
    it("returns saved value", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Write a test .neoconf.json
      local content = {
        "{",
        "  // Comments are valid in Neoconf settings.",
        '  "cmake": {',
        '    "kit_name": "gcc-13",',
        '    "configure_preset": "linux-debug"',
        "  }",
        "}",
      }
      vim.fn.writefile(content, config_file)

      local value = Persistence.load_selection("kit_name", nil, project_root)
      assert.are.equal("gcc-13", value)
    end)

    it("returns default when key missing", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Write a test .neoconf.json without the key
      local content = {
        "{",
        '  "cmake": {',
        '    "kit_name": "gcc-13"',
        "  }",
        "}",
      }
      vim.fn.writefile(content, config_file)

      local value = Persistence.load_selection("variant", "Debug", project_root)
      assert.are.equal("Debug", value)
    end)

    it("returns default when file doesn't exist", function()
      local project_root = create_test_project(tmp_dir)

      local value = Persistence.load_selection("kit_name", "default-kit", project_root)
      assert.are.equal("default-kit", value)
    end)

    it("returns default when JSON is corrupted", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Write corrupted JSON
      local content = {
        "{",
        '  "cmake": {',
        '    "kit_name": "gcc-13",',
        "    invalid json here",
        "  }",
        "}",
      }
      vim.fn.writefile(content, config_file)

      local value = Persistence.load_selection("kit_name", "default-kit", project_root)
      assert.are.equal("default-kit", value)
    end)

    it("returns default when file can't be read", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Create a directory instead of a file to simulate read error
      vim.fn.mkdir(config_file, "p")

      local value = Persistence.load_selection("kit_name", "default-kit", project_root)
      assert.are.equal("default-kit", value)
    end)
  end)

  describe("save_selection", function()
    it("saves kit_name correctly", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      local success, err = Persistence.save_selection("kit_name", "gcc-13", project_root)
      assert.is_true(success)
      assert.is_nil(err)

      local lines = vim.fn.readfile(config_file)
      local json_str = table.concat(lines, "\n")
      local settings = vim.json.decode(json_str)

      assert.are.equal("gcc-13", settings.cmake.kit_name)
    end)

    it("saves configure_preset correctly", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      local success = Persistence.save_selection("configure_preset", "linux-debug", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal("linux-debug", settings.cmake.configure_preset)
    end)

    it("saves build_preset correctly", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      local success = Persistence.save_selection("build_preset", "linux-release", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal("linux-release", settings.cmake.build_preset)
    end)

    it("saves variant correctly", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      local success = Persistence.save_selection("variant", "Release", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("saves into an existing JSONC Neoconf file", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")
      vim.fn.writefile({
        "{",
        "  // Keep settings from other plugins while updating CMakeSeer.",
        '  "other_plugin": { "enabled": true },',
        '  "cmake": { "kit_name": "gcc-13" }',
        "}",
      }, config_file)

      local success = Persistence.save_selection("variant", "Release", project_root)

      assert.is_true(success)
      local settings = vim.json.decode(table.concat(vim.fn.readfile(config_file), "\n"))
      assert.is_true(settings.other_plugin.enabled)
      assert.are.equal("gcc-13", settings.cmake.kit_name)
      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("handles nil values correctly", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- First save a value
      local success = Persistence.save_selection("kit_name", "gcc-13", project_root)
      assert.is_true(success)

      -- Then save nil
      success = Persistence.save_selection("kit_name", nil, project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.is_nil(settings.cmake.kit_name)
    end)

    it("merges with existing settings", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Save initial values
      Persistence.save_selection("kit_name", "gcc-13", project_root)
      Persistence.save_selection("configure_preset", "linux-debug", project_root)

      -- Save a new value
      local success = Persistence.save_selection("variant", "Release", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal("gcc-13", settings.cmake.kit_name)
      assert.are.equal("linux-debug", settings.cmake.configure_preset)
      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("preserves non-cmake settings", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Create a .neoconf.json with non-cmake settings
      local content = {
        "{",
        '  "other_plugin": {',
        '    "setting": true',
        "  },",
        '  "cmake": {',
        '    "kit_name": "gcc-13"',
        "  }",
        "}",
      }
      vim.fn.writefile(content, config_file)

      -- Save a new cmake setting
      local success = Persistence.save_selection("variant", "Release", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal(true, settings.other_plugin.setting)
      assert.are.equal("gcc-13", settings.cmake.kit_name)
      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("preserves other cmake settings", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Create a .neoconf.json with multiple cmake settings
      local content = {
        "{",
        '  "cmake": {',
        '    "kit_name": "gcc-13",',
        '    "configureArgs": [],',
        '    "configureSettings": {}',
        "  }",
        "}",
      }
      vim.fn.writefile(content, config_file)

      -- Save a new cmake setting
      local success = Persistence.save_selection("variant", "Release", project_root)
      assert.is_true(success)

      local lines = vim.fn.readfile(config_file)
      local settings = vim.json.decode(table.concat(lines, "\n"))

      assert.are.equal("gcc-13", settings.cmake.kit_name)
      assert.are.same({}, settings.cmake.configureArgs)
      assert.are.same({}, settings.cmake.configureSettings)
      assert.are.equal("Release", settings.cmake.variant)
    end)

    it("handles file system errors gracefully", function()
      local project_root = create_test_project(tmp_dir)
      local config_file = vim.fs.joinpath(project_root, ".neoconf.json")

      -- Create a directory with the same name as the config file
      -- This will cause writefile to fail
      vim.fn.mkdir(config_file, "p")

      local success, err = Persistence.save_selection("kit_name", "gcc-13", project_root)
      assert.is_false(success)
      assert.is_not_nil(err)
    end)
  end)

  describe("end-to-end integration", function()
    it("save and load roundtrip works", function()
      local project_root = create_test_project(tmp_dir)

      -- Save a value
      local success = Persistence.save_selection("kit_name", "gcc-13", project_root)
      assert.is_true(success)

      -- Load the value
      local loaded = Persistence.load_selection("kit_name", nil, project_root)
      assert.are.equal("gcc-13", loaded)
    end)

    it("multiple selections persist correctly", function()
      local project_root = create_test_project(tmp_dir)

      -- Save multiple values
      Persistence.save_selection("kit_name", "gcc-13", project_root)
      Persistence.save_selection("configure_preset", "linux-debug", project_root)
      Persistence.save_selection("build_preset", "linux-release", project_root)
      Persistence.save_selection("variant", "Release", project_root)

      -- Load all values
      assert.are.equal("gcc-13", Persistence.load_selection("kit_name", nil, project_root))
      assert.are.equal("linux-debug", Persistence.load_selection("configure_preset", nil, project_root))
      assert.are.equal("linux-release", Persistence.load_selection("build_preset", nil, project_root))
      assert.are.equal("Release", Persistence.load_selection("variant", nil, project_root))
    end)
  end)

  describe("when Neoconf is unavailable", function()
    local original_neoconf_loaded
    local original_neoconf_preload
    local saved_cwd

    before_each(function()
      -- Simulate Neoconf not being installed, so requiring the module fails.
      original_neoconf_loaded = package.loaded["neoconf"]
      original_neoconf_preload = package.preload["neoconf"]
      package.loaded["neoconf"] = nil
      package.preload["neoconf"] = function()
        error("module 'neoconf' not found", 0)
      end
      -- Persisting must never fall back to writing into the editor's working directory.
      saved_cwd = vim.fn.getcwd()
      vim.fn.chdir(tmp_dir)
    end)

    after_each(function()
      package.loaded["neoconf"] = original_neoconf_loaded
      package.preload["neoconf"] = original_neoconf_preload
      vim.fn.chdir(saved_cwd)
    end)

    it("get_config_file_path returns nil", function()
      assert.is_nil(Persistence.get_config_file_path())
    end)

    it("load_selection returns the default", function()
      assert.are.equal("Debug", Persistence.load_selection("variant", "Debug"))
    end)

    it("save_selection silently does nothing", function()
      assert.is_false(Persistence.save_selection("variant", "Release"))
      assert.are.same({}, vim.fn.glob(vim.fs.joinpath(tmp_dir, ".neoconf.json"), true, true))
    end)
  end)
end)
