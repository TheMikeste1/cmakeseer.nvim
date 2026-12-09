local Configuration = require("cmakeseer.config").Configuration
local autolink_compile_commands = require("cmakeseer.autolink_compile_commands")
local Callbacks = require("cmakeseer.callbacks")
local cmake_reply = require("cmakeseer.cmake.file_api.reply")
local cmakeseer = require("cmakeseer")

describe("callbacks module", function()
  local original_get_client_stateless_reply = cmake_reply.get_client_stateless_reply
  local original_link_build_directory_compile_commands = autolink_compile_commands.link_build_directory_compile_commands
  local original_get_config = cmakeseer.get_config
  local original_resolve_build_directory = cmakeseer.resolve_build_directory

  ---The observable events of the post-configure hook, in order.
  ---@type string[]
  local events

  ---The arguments the link step received, as { project_root = string, build_dir = string }.
  ---@type table[]
  local link_calls

  before_each(function()
    events = {}
    link_calls = {}
    -- Target loading always fails here, so the tests also pin that linking happens
    -- regardless of the target loading outcome.
    ---@diagnostic disable-next-line: duplicate-set-field
    cmake_reply.get_client_stateless_reply = function()
      table.insert(events, "load_targets")
      return nil, "stubbed reply"
    end
    autolink_compile_commands.link_build_directory_compile_commands = function(project_root, build_dir)
      table.insert(events, "link")
      table.insert(link_calls, { project_root = project_root, build_dir = build_dir })
    end
    cmakeseer.get_config = function()
      return Configuration.new({
        project_root = function()
          return "/project/root"
        end,
      })
    end
  end)

  after_each(function()
    cmake_reply.get_client_stateless_reply = original_get_client_stateless_reply
    autolink_compile_commands.link_build_directory_compile_commands = original_link_build_directory_compile_commands
    cmakeseer.get_config = original_get_config
    cmakeseer.resolve_build_directory = original_resolve_build_directory
  end)

  describe("on_post_configure_success", function()
    it("links compile commands after attempting to load targets", function()
      Callbacks.on_post_configure_success("/project/build-dir")

      assert.are.same({ "load_targets", "link" }, events)
      assert.are.same({ { project_root = "/project/root", build_dir = "/project/build-dir" } }, link_calls)
    end)

    it("resolves the build directory when none is given", function()
      cmakeseer.resolve_build_directory = function()
        return "/project/resolved-build"
      end

      Callbacks.on_post_configure_success(nil)

      assert.are.same({ { project_root = "/project/root", build_dir = "/project/resolved-build" } }, link_calls)
    end)
  end)
end)
