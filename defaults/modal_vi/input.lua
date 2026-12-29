local core = require "core"
local command = require "core.command"
local modal = require "plugins.modal"
local changes = require "plugins.modal.defaults.modal_vi.changes"
local register = require "plugins.modal.defaults.modal_vi.register"
local replace = require "plugins.modal.defaults.modal_vi.replace"
local block = require "plugins.modal.block"

---Insert the character displayed immediately above or below each cursor.
---@param delta integer
---@return function
local function adjacent(delta)
  return function()
    local popup = delta < 0 and "autocomplete:complete" or "autocomplete:cancel"
    if command.perform(popup) then
      core.active_view.modal.completing = nil
      return
    end
    local doc = core.active_view.doc
    for idx, line, col in doc:get_selections(false, true) do
      local other = line + delta
      if doc.lines[other] then
        local cell = block.cells(doc, line, col)
        local start, _, _, finish = block.at(doc, other, cell)
        if start < finish then
          doc:text_input(doc.lines[other]:sub(start, finish - 1), idx)
        end
      end
    end
  end
end

---Return to the insertion column on an adjacent line.
---@param offset integer
---@return function
local function move(offset)
  return function()
    local view = core.active_view
    local s, doc = view.modal.pending_change, view.doc
    local l, c = doc:get_selection()
    if not doc.lines[l + offset] then return end
    if s then l, c = s.l1, s.c1 end
    local col = block.cells(doc, l, c)
    local target = doc:get_selection() + offset
    doc:set_selection(target, (block.at(doc, target, col)))
  end
end

---Finish the current insertion but keep the caret at the insertion slot.
local function pause()
  local doc = core.active_view.doc
  local positions = { table.unpack(doc.selections) }
  changes.finish()
  doc.selections = positions
end

---Complete one Normal command and resume typing in the same document.
---@param start modal.action
local function once(start)
  local view = core.active_view
  pause()
  view.modal.after_command = function(cmd)
    if core.active_view ~= view or view.modal.mode ~= "NOR" then return end
    if cmd.seq == "shift+4" or cmd.seq == "end" then
      local l = view.doc:get_selection()
      view.doc:set_selection(l, #view.doc.lines[l])
    end
    modal.eval_cmd(start)
  end
end

---Insert one quoted character or a three-digit decimal byte.
local function literal()
  local view = core.active_view
  local cmd = view.modal.current_command
  local n = cmd.seq:match(" (%d) %d %d$")
  local text = cmd.input
  if n then
    local value = tonumber(cmd.seq:match(" (%d %d %d)$"):gsub(" ", ""), 10)
    text = value and string.char(value % 256)
  elseif not text then
    local key = cmd.seq:match(" (%S+)$")
    local ch = key:match("^ctrl%+(%a)$")
    text = ch and string.char(ch:byte() - 96) or ({
      tab = "\t", ["return"] = "\r", escape = "\27", backspace = "\8"
    })[key]
  end
  if text then view.doc:text_input(text) end
end

---Offer document lines, registers, files or Ex names through autocomplete.
---@param kind string
---@return function
local function complete(kind)
  return function()
    local ac = package.loaded["plugins.autocomplete"]
    if type(ac) ~= "table" or not ac.complete then return end
    local items, doc = {}, core.active_view.doc
    if kind == "l" then
      for _, line in ipairs(doc.lines) do
        local text = line:match("^%s*(.-)%s*$")
        if text ~= "" then items[text] = false end
      end
    elseif kind == "r" then
      for name in ('"0123456789abcdefghijklmnopqrstuvwxyz'):gmatch(".") do
        local text = register.read(name)
        if text and text ~= "" then items[text] = false end
      end
    elseif kind == "v" then
      local ex = require "plugins.modal.defaults.modal_vi.excommands"
      for _, item in ipairs(ex.suggest("")) do items[item.text] = false end
    else
      local line, col = doc:get_selection()
      local path = doc.lines[line]:sub(1, col - 1):match("(%S*/)[^/]*$")
      local dir = path or "."
      if not system.absolute_path(dir) then return end
      for _, file in ipairs(system.list_dir(dir) or {}) do
        items[file] = false
      end
    end
    core.active_view.modal.completing = true
    ac.complete { name = "Vi", files = ".*", items = items }
  end
end

---Install extra insertion, completion and virtual replacement bindings.
---@param maps table<string,modal.keymap>
return function(maps)
  local map, normal = maps.INS, maps.NOR
  local function add(key, label, fn)
    map[key], modal.fns[fn] = fn, label
  end
  map["S+left"], map["C+left"] = normal.b, normal.b
  map["S+right"], map["C+right"] = normal.w, normal.w
  map.home = "doc:move-to-start-of-line"
  map["S+up"], map["S+down"] =
    "doc:move-to-previous-page", "doc:move-to-next-page"
  for _, key in ipairs({ "pageup", "pagedown" }) do
    local up = key == "pageup"
    local dir = up and "previous" or "next"
    add(key, "Page through text or completions", function()
      local name = "autocomplete:" .. dir
      if command.is_valid(name) then
        for _ = 1, 5 do command.perform(name) end
      else command.perform("doc:move-to-" .. dir .. "-page") end
    end)
  end
  normal["g S+r"] = modal.with_count(replace.virtual)
  normal["g r $"] = modal.with_count(replace.single)
  modal.fns[replace.virtual] = "Virtual Replace"
  modal.fns[replace.single] = "Replace by screen width"
  add("C+o", "One Normal command", function() once(normal.i) end)
  add("insert", "Start replacing", function() pause() replace.start(1) end)
  maps.REP.insert = function()
    local doc = core.active_view.doc
    local positions = { table.unpack(doc.selections) }
    replace.finish()
    doc.selections = positions
    modal.eval_cmd(normal.i)
  end
  add("C+a", "Insert last text", function()
    core.active_view.doc:text_input(changes.last_insert)
  end)
  map["C+S+2"] = { map["C+a"], changes.finish }
  map.f1 = { changes.finish, "modal:help" }
  map.help = map.f1
  map["C+\\ C+n"] = changes.finish
  add("C+e", "Copy below or cancel completion", adjacent(1))
  add("C+y", "Copy above or accept completion", adjacent(-1))
  add("C+l", "Accept completion or leave Insert", function()
    if not command.perform("autocomplete:complete") then changes.finish() end
  end)
  add("C+i", "Insert tab", function()
    local doc = core.active_view.doc
    local kind, size = doc:get_indent_info()
    local line, col = doc:get_selection()
    local cell = block.cells(doc, line, col)
    doc:text_input(kind == "hard" and "\t" or (" "):rep(size - cell % size))
  end)
  for _, key in ipairs({ "j", "k" }) do
    local down = key == "j"
    local action = move(down and 1 or -1)
    add("C+g " .. key, "Move to insertion column", action)
    map["C+g C+" .. key] = action
    map[down and "C+g down" or "C+g up"] = action
  end
  add("C+g u", "Start new undo block", function()
    pause()
    modal.eval_cmd(normal.i)
  end)
  add("C+g S+u", "Continue undo block", function()
    core.active_view.doc.undo_stack.force_group = true
  end)
  for _, key in ipairs({ "r", "o", "p" }) do
    map["C+r C+" .. key .. " $"] = map["C+r $"]
  end
  for _, prefix in ipairs({ "C+v", "C+q", "C+S+v", "C+S+q" }) do
    add(prefix .. " $", "Insert literal character", literal)
    map[prefix .. " escape"] = literal
    for n = 0, 9 do map[prefix .. " " .. n .. " $ $"] = literal end
  end
  for _, key in ipairs({ "n", "p" }) do
    local name = key == "n" and "autocomplete:next" or "autocomplete:previous"
    add("C+" .. key, "Cycle completions", function()
      core.active_view.modal.completing = command.perform(name)
        or command.perform("autocomplete:open")
    end)
    map["C+x C+" .. key] = map["C+" .. key]
  end
  for _, key in ipairs({ "l", "f", "r", "v" }) do
    add("C+x C+" .. key, "Complete from source", complete(key))
  end
  map["C+x C+d"], map["C+x C+i"] = map["C+n"], map["C+n"]
  add("C+x C+o", "Complete with LSP", function()
    core.active_view.modal.completing = command.perform("lsp:complete")
  end)
  add("C+x C+z", "Stop completion", function()
    core.active_view.modal.completing = nil
    command.perform("autocomplete:cancel")
  end)
  map["C+x C+e"], map["C+x C+y"] = normal["C+e"], normal["C+y"]
end
