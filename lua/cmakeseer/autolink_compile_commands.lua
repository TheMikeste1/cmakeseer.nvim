---@class cmakeseer.AutolinkCompileCommands
local M = {}

local COMPILE_COMMANDS_FILE = "compile_commands.json"

---Links <build_dir>/compile_commands.json into the project root so clangd (and other tools)
---discover compile commands regardless of where the preset puts the build directory.
---@param project_root string Absolute path to the project root.
---@param build_dir string Absolute path to the configured build directory.
---@return nil
function M.link_build_directory_compile_commands(project_root, build_dir)
  local config = require("cmakeseer").get_config()
  if not config:should_auto_link_compile_commands() then
    return
  end

  -- Never link onto the source tree: the build directory is the project root itself.
  if build_dir == project_root then
    return
  end

  local source = vim.fs.joinpath(build_dir, COMPILE_COMMANDS_FILE)
  local target = vim.fs.joinpath(project_root, COMPILE_COMMANDS_FILE)
  if vim.uv.fs_lstat(source) == nil then
    -- The build directory has no compile commands to link.
    return
  end

  local target_stat = vim.uv.fs_lstat(target)
  local replaces_stale_link = false
  if target_stat ~= nil then
    if target_stat.type ~= "link" then
      -- Never touch user data (a regular file or directory) at the target location.
      vim.notify("Existing " .. COMPILE_COMMANDS_FILE .. " at " .. target .. " is not a symlink; leaving it untouched.", vim.log.levels.WARN)
      return
    end

    if vim.uv.fs_readlink(target) == source then
      -- The link already points at the current build directory's compile commands.
      return
    end

    local removed, remove_err = vim.uv.fs_unlink(target)
    if not removed then
      vim.notify("Failed to remove stale " .. COMPILE_COMMANDS_FILE .. " symlink at " .. target .. ": " .. (remove_err or "unknown error"), vim.log.levels.WARN)
      return
    end
    replaces_stale_link = true
  end

  local linked, link_err = vim.uv.fs_symlink(source, target)
  if not linked then
    -- E.g. Windows without developer mode or privileges; the configure flow continues.
    vim.notify("Failed to symlink " .. source .. " to " .. target .. ": " .. (link_err or "unknown error"), vim.log.levels.WARN)
    return
  end

  if replaces_stale_link then
    vim.notify("Updated stale " .. COMPILE_COMMANDS_FILE .. " symlink to point at " .. source, vim.log.levels.INFO)
  end
end

return M
