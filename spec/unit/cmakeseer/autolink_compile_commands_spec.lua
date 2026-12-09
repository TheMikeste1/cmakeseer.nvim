-- The tests stub Neovim runtime globals (vim.uv, vim.notify); W122 flags writes to
-- fields of the read-only `vim` global declared in .luacheckrc.
-- luacheck: ignore 122

local Configuration = require("cmakeseer.config").Configuration
local cmakeseer = require("cmakeseer")
local autolink_compile_commands = require("cmakeseer.autolink_compile_commands")

describe("autolink_compile_commands module", function()
  local original_notify = vim.notify
  local original_get_config = cmakeseer.get_config
  local original_fs_lstat = vim.uv.fs_lstat
  local original_fs_readlink = vim.uv.fs_readlink
  local original_fs_unlink = vim.uv.fs_unlink
  local original_fs_symlink = vim.uv.fs_symlink

  ---The fake filesystem's state: entry types for non-link paths, link targets, and programmed failures.
  ---@type table
  local fake_fs

  ---Every vim.uv call the link step made, as { name, ...args }.
  ---@type table[]
  local uv_calls

  ---Every vim.notify call the link step made, as { message = string, level = integer }.
  ---@type table[]
  local notifications

  local project_root = "/home/user/project"
  local build_dir = "/home/user/project/preset-build"
  local source = vim.fs.joinpath(build_dir, "compile_commands.json")
  local target = vim.fs.joinpath(project_root, "compile_commands.json")

  ---@param option boolean|fun(): boolean
  local function stub_config(option)
    cmakeseer.get_config = function()
      return Configuration.new({ auto_link_compile_commands = option })
    end
  end

  before_each(function()
    fake_fs = {
      entries = {},
      links = {},
      unlink_ok = true,
      unlink_err = nil,
      symlink_ok = true,
      symlink_err = nil,
    }
    uv_calls = {}
    notifications = {}

    -- The doubles mirror the Neovim runtime's actual return conventions:
    -- fs_symlink/fs_unlink return (ok, err), fs_readlink returns (linktext, err),
    -- fs_lstat returns (stat, err) or (nil, err).
    vim.uv.fs_lstat = function(path)
      table.insert(uv_calls, { "lstat", path })
      if fake_fs.links[path] ~= nil then
        return { type = "link" }
      end
      local entry_type = fake_fs.entries[path]
      if entry_type ~= nil then
        return { type = entry_type }
      end
      return nil
    end

    vim.uv.fs_readlink = function(path)
      table.insert(uv_calls, { "readlink", path })
      return fake_fs.links[path]
    end

    vim.uv.fs_unlink = function(path)
      table.insert(uv_calls, { "unlink", path })
      if not fake_fs.unlink_ok then
        return false, fake_fs.unlink_err
      end
      return true
    end

    vim.uv.fs_symlink = function(link_source, link_target)
      table.insert(uv_calls, { "symlink", link_source, link_target })
      if not fake_fs.symlink_ok then
        return false, fake_fs.symlink_err
      end
      return true
    end

    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(message, level)
      table.insert(notifications, { message = message, level = level })
    end
  end)

  after_each(function()
    vim.notify = original_notify
    cmakeseer.get_config = original_get_config
    vim.uv.fs_lstat = original_fs_lstat
    vim.uv.fs_readlink = original_fs_readlink
    vim.uv.fs_unlink = original_fs_unlink
    vim.uv.fs_symlink = original_fs_symlink
  end)

  describe("link_build_directory_compile_commands", function()
    it("stays silent when the option is disabled", function()
      stub_config(false)
      fake_fs.entries[source] = "file"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({}, uv_calls)
      assert.are.same({}, notifications)
    end)

    it("stays silent when the build directory is the project root", function()
      stub_config(true)
      fake_fs.entries[source] = "file"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, project_root)

      assert.are.same({}, uv_calls)
      assert.are.same({}, notifications)
    end)

    it("stays silent when the build directory has no compile_commands.json", function()
      stub_config(true)

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({ { "lstat", source } }, uv_calls)
      assert.are.same({}, notifications)
    end)

    it("leaves a symlink that already points at the source untouched", function()
      stub_config(true)
      fake_fs.entries[source] = "file"
      fake_fs.links[target] = source

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({ { "lstat", source }, { "lstat", target }, { "readlink", target } }, uv_calls)
      assert.are.same({}, notifications)
    end)

    it("replaces a stale symlink and informs the user", function()
      stub_config(true)
      fake_fs.entries[source] = "file"
      fake_fs.links[target] = "/some/other/place/compile_commands.json"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({
        { "lstat", source },
        { "lstat", target },
        { "readlink", target },
        { "unlink", target },
        { "symlink", source, target },
      }, uv_calls)
      assert.are.equal(1, #notifications)
      assert.are.equal(vim.log.levels.INFO, notifications[1].level)
      assert.is_truthy(notifications[1].message:find("stale", 1, true))
    end)

    it("warns and gives up when the stale symlink cannot be removed", function()
      stub_config(true)
      fake_fs.entries[source] = "file"
      fake_fs.links[target] = "/some/other/place/compile_commands.json"
      fake_fs.unlink_ok = false
      fake_fs.unlink_err = "EPERM: operation not permitted"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      -- No symlink is attempted after the failed removal.
      assert.are.same({
        { "lstat", source },
        { "lstat", target },
        { "readlink", target },
        { "unlink", target },
      }, uv_calls)
      assert.are.equal(1, #notifications)
      assert.are.equal(vim.log.levels.WARN, notifications[1].level)
      assert.is_truthy(notifications[1].message:find("EPERM", 1, true))
    end)

    for _, kind in ipairs({ "file", "directory" }) do
      it(("never touches the pre-existing %s at the target"):format(kind), function()
        stub_config(true)
        fake_fs.entries[source] = "file"
        fake_fs.entries[target] = kind

        autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

        -- The exact call list proves neither fs_unlink nor fs_symlink was reached.
        assert.are.same({ { "lstat", source }, { "lstat", target } }, uv_calls)
        assert.are.equal(1, #notifications)
        assert.are.equal(vim.log.levels.WARN, notifications[1].level)
        assert.is_truthy(notifications[1].message:find("untouched", 1, true))
      end)
    end

    it("warns with the error when the symlink cannot be created", function()
      stub_config(true)
      fake_fs.entries[source] = "file"
      fake_fs.symlink_ok = false
      fake_fs.symlink_err = "EPERM: operation not permitted"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({ { "lstat", source }, { "lstat", target }, { "symlink", source, target } }, uv_calls)
      assert.are.equal(1, #notifications)
      assert.are.equal(vim.log.levels.WARN, notifications[1].level)
      assert.is_truthy(notifications[1].message:find("EPERM", 1, true))
    end)

    it("creates the link when the project root has no compile_commands.json", function()
      stub_config(true)
      fake_fs.entries[source] = "file"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, build_dir)

      assert.are.same({ { "lstat", source }, { "lstat", target }, { "symlink", source, target } }, uv_calls)
      assert.are.same({}, notifications)
    end)

    it("links even when the build directory is the conventional build folder", function()
      stub_config(true)
      local conventional_build = vim.fs.joinpath(project_root, "build")
      local conventional_source = vim.fs.joinpath(conventional_build, "compile_commands.json")
      fake_fs.entries[conventional_source] = "file"

      autolink_compile_commands.link_build_directory_compile_commands(project_root, conventional_build)

      assert.are.same({ { "lstat", conventional_source }, { "lstat", target }, { "symlink", conventional_source, target } }, uv_calls)
      assert.are.same({}, notifications)
    end)
  end)
end)
