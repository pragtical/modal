local core = require "core"
local common = require "core.common"
local command = require "core.command"
local Doc = require "core.doc"
local modal = require "plugins.modal"

---File arguments use the active project as their working directory.
local files = {}

---Expand home and escaped spaces, preserving native path separators.
---@param text string
---@return string
local function expand(text)
  return common.home_expand((text:gsub("\\ ", " ")))
end

---Return full argument replacements for the native command view.
---@param text string
---@return string[]
function files.suggest(text)
  local path = expand(text)
  local root
  if not common.is_absolute_path(path) then root = core.root_project().path end
  local matches = common.path_suggest(path, root)
  if text:sub(1, 1) == "~" then matches = common.home_encode_list(matches) end
  for i, name in ipairs(matches) do
    matches[i] = name:gsub(" ", "\\ ")
  end
  table.sort(matches)
  return matches
end

---Close this view only. The force form discards the last view's changes.
---@param view modal.docview
---@param force boolean
local function close(view, force)
  if force then
    local root = core.root_view.root_node
    local node = root:get_node_for_view(view)
    if node then node:remove_view(root, view) end
  elseif view.doc:is_dirty() and #core.get_views_referencing_doc(view.doc) == 1
  then
    modal.notify("Unsaved changes. Use :w or :q!")
  else
    command.perform("root:close")
  end
end

---Writing a copy of a named file must preserve its original name and status.
---An unnamed document acquires its first name on a successful write.
---@param view modal.docview
---@param path string
---@param force boolean
---@param quit boolean
local function write(view, path, force, quit)
  local doc = view.doc
  if path == "" and not doc.filename then
    core.command_view:enter("Save As", {
      suggest = files.suggest, typeahead = false,
      submit = function(text)
        if core.active_view == view and text ~= "" then
          write(view, expand(text), force, quit)
        end
      end,
    })
    return
  end
  local target = doc
  local name, absolute
  if path ~= "" then
    name = core.normalize_to_project_dir(path)
    absolute = core.project_absolute_path(name)
    if absolute ~= doc.abs_filename then
      if system.get_file_info(absolute) and not force then
        return modal.notify("File exists. Use :w! to overwrite")
      end
      if doc.filename then
        target = Doc(nil, nil, true)
        for i, line in ipairs(doc.lines) do target.lines[i] = line end
        target.crlf, target.bom = doc.crlf, doc.bom
        target.encoding = doc.encoding
        target.binary = doc.binary
      end
    end
  end
  local ok, err = pcall(target.save, target, name, absolute)
  if not ok or target:is_dirty() or target.new_file then
    return modal.notify("Write failed " .. tostring(err or path))
  end
  core.log("Saved %q", target.filename)
  if quit and core.active_view == view then close(view, true) end
end

---Resolve a file for :edit, a split or a new tab before changing the layout.
---@param path string
---@param find? boolean Require a file in the document or project directory.
---@return core.doc?
function files.open(path, find)
  path = expand(path)
  if path == "" and not find then return core.open_doc() end
  local absolute = core.project_absolute_path(path)
  if find and not common.is_absolute_path(path) then
    local current = core.active_view.doc.abs_filename
    if current then
      local candidate = common.dirname(current) .. PATHSEP .. path
      if system.get_file_info(candidate) then
        path, absolute = candidate, candidate
      end
    end
  end
  local info = system.get_file_info(absolute)
  if find and not info then
    modal.notify("File not found")
  elseif info and info.type == "dir" then
    modal.notify("Is a directory")
  else
    local ok, result = pcall(core.open_doc, path)
    if not ok then modal.notify(tostring(result))
    elseif result.filename then return result
    else modal.notify("Cannot open file") end
  end
end

---Dispatch file and window commands without interpreting shell arguments.
---@param view modal.docview
---@param name string
---@param args string
---@param force boolean
function files.execute(view, name, args, force)
  local doc = view.doc
  local path = expand(args)
  if path:match("^!") or path:match("^>>") then
    return modal.notify("Unsupported file argument")
  end
  if name == "quit" then
    if path ~= "" then return modal.notify("Unexpected argument") end
    return close(view, force)
  end
  if name == "exit" and path == "" and not doc:is_dirty() then
    return close(view, false)
  end
  if name == "write" or name == "wq" or name == "exit" then
    return write(view, path, force, name ~= "write")
  end
  if name == "edit" then
    if doc:is_dirty() and not force then
      return modal.notify("Unsaved changes. Use :w or :e!")
    end
    if path == "" or core.project_absolute_path(
      core.normalize_to_project_dir(path)) == doc.abs_filename then
      if not doc.filename then return modal.notify("No file name") end
      local ok, err = pcall(doc.reload, doc)
      if not ok then modal.notify(tostring(err)) end
      return
    end
  end
  local target = path == "" and doc or files.open(args)
  if not target then return end
  if name == "edit" then
    core.root_view:open_doc(target)
    if force and doc:is_dirty() then close(view, true) end
  else
    local dir = name == "split" and "up" or "left"
    if target == doc then
      command.perform("root:split-" .. dir)
    else
      core.root_view:get_active_node():split(dir)
      core.root_view:open_doc(target)
    end
  end
end

return files
