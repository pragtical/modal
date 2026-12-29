local core = require "core"
local command = require "core.command"
local options = require "plugins.modal.defaults.modal_vi.options"
local modal = require "plugins.modal"
local translate = require "core.doc.translate"
local motion = require "plugins.modal.motion"
local block = require "plugins.modal.block"
local register = require "plugins.modal.defaults.modal_vi.register"
local changes = require "plugins.modal.defaults.modal_vi.changes"

---Open an empty line without invoking the editor's automatic indentation.
---@param above boolean
---@return fun()
local function open(above)
  local function edit()
    local doc = core.active_view.doc
    for idx, line in doc:get_selections(false, true) do
      local col = above and 1 or #doc.lines[line]
      local indent = options.indent(doc, line)
      local text = above and indent .. "\n" or "\n" .. indent
      doc:insert(line, col, text)
      doc:set_selections(idx, above and line or line + 1, #indent + 1)
    end
    modal.set_mode("INS")
  end
  modal.fns[edit] = above and "Open line above" or "Open line below"
  return edit
end

---Erase to the insertion start, line start, or previous word boundary.
---@param word boolean
local function erase(word)
  local view = core.active_view
  local doc, s = view.doc, view.modal.pending_change
  for idx, line, col in doc:get_selections(false, true) do
    local l, c = line, 1
    if col == 1 then
      l, c = translate.previous_char(doc, line, col)
    else
      local start = s and line == s.l1 and col > s.c1 and s.c1 or 1
      c = start
      if word then
        local kind
        c = col
        while c > start do
          local _, prev = translate.previous_char(doc, line, c)
          local next_kind = motion.class(motion.char(doc, line, prev), false)
          if kind and kind ~= next_kind then break end
          if next_kind ~= "space" then kind = next_kind end
          c = prev
        end
      end
    end
    doc:remove(l, c, line, col)
    doc:set_selections(idx, l, c)
  end
end

---@class (partial) modal.state
---@field completing? boolean Explicitly requested completion in Insert.
---@field next_indent? string Indentation to restore following ^ Ctrl+D.

---Move the leading indentation to the next or previous shift width.
---@param direction integer
local function shift(direction)
  local doc = core.active_view.doc
  local kind, size = doc:get_indent_info()
  local previous
  for idx, line, col in doc:get_selections(false, true) do
    if previous ~= line then
      local start = doc.lines[line]:find("%S") or #doc.lines[line]
      local marker = doc.lines[line]:sub(col - 1, col - 1)
      if direction < 0 and start == col - 1 and marker:match("[0%^]") then
        if marker == "^" then
          core.active_view.modal.next_indent = doc.lines[line]:sub(1, start - 1)
        end
        doc:remove(line, 1, line, col)
        doc:set_selections(idx, line, 1)
        return
      end
      local width = block.cells(doc, line, start)
      local n = direction > 0 and math.floor(width / size) + 1
        or math.max(0, math.ceil(width / size) - 1)
      local text = kind == "hard" and ("\t"):rep(n) or (" "):rep(n * size)
      doc:remove(line, 1, line, start)
      doc:insert(line, 1, text)
      doc:set_selections(idx, line, math.max(0, col - start) + #text + 1)
      previous = line
    end
  end
end

---Insert a register without leaving Insert mode.
local function put()
  local view = core.active_view
  local name = view.modal.current_command.input
  if not name then return end
  local text = register.read(name)
  if text then view.doc:text_input(text) end
end

---Install Vi insertion keys, preserving native input for ordinary text.
---@param maps table<string,modal.keymap>
return function(maps)
  maps.NOR.o, maps.NOR["S+o"] = open(false), open(true)
  local insert = maps.INS
  insert["return"] = function()
    local doc = core.active_view.doc
    local state = core.active_view.modal
    if state.completing then
      state.completing = nil
      if command.perform("autocomplete:complete") then return end
    end
    local restore = state.next_indent
    state.next_indent = nil
    if not restore and not doc.vi_autoindent then
      return doc:text_input("\n")
    end
    for idx, line, col in doc:get_selections(false, true) do
      local indent = restore or options.indent(doc, line):sub(1, col - 1)
      doc:insert(line, col, "\n" .. indent)
      doc:set_selections(idx, line + 1, #indent + 1)
    end
  end
  insert["C+j"], insert["C+m"] = insert["return"], insert["return"]
  insert["C+r $"] = put
  modal.fns[put] = "Insert register"
  insert["C+h"] = "doc:backspace"
  insert["C+u"] = function() erase(false) end
  insert["C+w"] = function() erase(true) end
  insert["C+t"] = function() shift(1) end
  insert["C+d"] = function() shift(-1) end
  insert["C+c"], insert["C+["] = changes.finish, changes.finish
end
