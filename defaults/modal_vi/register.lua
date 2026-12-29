local core = require "core"
local translate = require "core.doc.translate"
local block = require "plugins.modal.block"

---Clipboard fragments in caret order, or row order for a rectangular yank.
---@class modal.clipboard_parts
---@field [integer] string
---@field full? string System clipboard text that identifies these fragments.
---@field widths? integer[] Display widths of rectangular rows.
---@field block_width? integer Width of the yanked rectangle in display cells.

---Clipboard contents captured before replacing a visual selection.
---@class modal.paste
---@field text string
---@field parts? modal.clipboard_parts
---@field linewise? boolean

---Read and write Vi register data using Pragtical's native clipboard.
---@class plugins.modal.vi.register
local register = {}

---A register keeps the placement metadata used by native paste.
---@class modal.vi_register
---@field text string
---@field parts modal.clipboard_parts
---@field whole boolean[]
---@field events? modal.vi_event[]

---@type table<string, modal.vi_register>
local saved = {}

---Store a recorded macro as both register text and physical key events.
---@param name string
---@param events modal.vi_event[]
function register.record(name, events)
  local key = name:lower()
  local old = name ~= key and saved[key]
  ---@type modal.vi_event[]?
  local recorded = events
  local parts = {}
  if old then parts[1] = old.text end
  for _, event in ipairs(events) do parts[#parts + 1] = event.value end
  local text = table.concat(parts)
  if old and old.events then
    for _, event in ipairs(events) do table.insert(old.events, event) end
    recorded = old.events
  elseif old then
    recorded = nil
  end
  saved[key] = { text = text, parts = { text }, whole = { false },
    events = recorded }
end

---Read a named register without selecting it for the next edit.
---@param name string
---@return modal.vi_register?
function register.get(name)
  return saved[name:lower()]
end

---Apply a register name to the next complete command in this view.
function register.select()
  local state = core.active_view.modal
  local cmd = state.current_command
  if cmd.input and cmd.input:match('^[a-zA-Z0-9_*+"%-]$') then
    state.pending_modifier = cmd
  end
end

---Get the register selected for this edit, including on dot repeat.
---@return string?
local function selected()
  local state = core.active_view.modal
  local name = state.current_command and state.current_command.modifier
  if name ~= '"' and name ~= "*" and name ~= "+" then return name end
end

---Publish the unnamed register and remember named or numbered copies.
---@param text string
---@param parts modal.clipboard_parts
---@param whole_lines boolean[]
---@param op? string A Visual put replaces only the unnamed register.
function register.write(text, parts, whole_lines, op)
  local name = op and selected()
  if name == "_" then return end
  if name and name:match("%u") and saved[name:lower()] then
    local previous = saved[name:lower()]
    text = previous.text .. text
    local lines = previous.whole[1] or whole_lines[1]
    if lines and text:sub(-1) ~= "\n" then text = text .. "\n" end
    parts = { lines and text:sub(1, -2) or text }
    whole_lines = { lines }
  end
  parts.full = text
  local entry = { text = text, parts = parts, whole = whole_lines }
  if name then saved[name:lower()] = entry end
  if op == "y" then
    if not name then saved["0"] = entry end
  elseif op and (whole_lines[1] or text:find("\n", 1, true)) then
    for i = 9, 2, -1 do saved[tostring(i)] = saved[tostring(i - 1)] end
    saved["1"] = entry
  elseif op and not name then
    saved["-"] = entry
  end
  core.cursor_clipboard = parts
  core.cursor_clipboard_whole_line = whole_lines
  system.set_clipboard(text)
end

---Read the clipboard and recover its shape when the text still matches
---Pragtical's saved fragments.
---@param name? string Explicit name for Insert mode register input.
---@return string? text
---@return modal.clipboard_parts? parts
---@return boolean[]? whole_lines
---@return boolean? linewise
function register.read(name)
  name = name or selected()
  if name == '"' or name == "*" or name == "+" then name = nil end
  if name then
    local entry = saved[name:lower()]
    if not entry then return end
    return entry.text, entry.parts, entry.whole, entry.whole[1]
  end
  local text = system.get_clipboard()
  local parts = core.cursor_clipboard
  if text and parts and parts.full == text
    and (parts.block_width or text ~= "") then
    local whole = core.cursor_clipboard_whole_line
    local linewise = #parts > 0
    for i = 1, #parts do linewise = linewise and whole[i] end
    return text, parts, whole, linewise
  end
  if not text or text == "" then return end
  return text:gsub("\r\n", "\n"), nil, nil, text:sub(-1) == "\n"
end

---Insert rectangular fragments at a display cell, extending the document and
---repeating rows horizontally as needed.
---@param doc core.doc
---@param line integer
---@param cell integer
---@param parts modal.clipboard_parts
---@param count integer
---@return integer? first_col Byte column of the first inserted row.
---@param trim? boolean Omit trailing padding for zp and zP.
function register.put_block(doc, line, cell, parts, count, trim)
  local missing = line + #parts - 1 - #doc.lines
  if missing > 0 then
    doc:insert(#doc.lines, #doc.lines[#doc.lines], ("\n"):rep(missing))
  end
  local first_col
  for i, text in ipairs(parts) do
    local l = line + i - 1
    local col = block.insertion_col(doc, l, cell)
    first_col = first_col or col
    local gap = (" "):rep(math.max(0, parts.block_width - parts.widths[i]))
    local repeated = (text .. gap):rep(count - 1) .. text
    if not trim and col < #doc.lines[l] then repeated = repeated .. gap end
    doc:insert(l, col, repeated)
  end
  return first_col
end

---Put a counted register value at each caret, honoring characterwise, linewise
---and blockwise placement.
---@param before boolean Put before the caret or above its line.
---@param count integer
---@param after? boolean Leave the caret after the inserted text.
---@param adjust? boolean Match the indentation of the destination line.
---@param trim? boolean Avoid padding short block rows.
function register.put(before, count, after, adjust, trim)
  local doc = core.active_view.doc
  local text, parts, whole, linewise = register.read()
  if not text then return end
  if parts and parts.block_width then
    doc.undo_stack.force_group = true
    for idx, line, col in doc:get_selections(false, true) do
      local left, right = block.cells(doc, line, col)
      local cell = before and left or right
      col = register.put_block(doc, line, cell, parts, count, trim)
      if after then
        col = block.at(doc, line, cell + count * parts.block_width)
      end
      doc:set_selections(idx, line, col)
    end
    doc:merge_cursors()
    return
  end
  for idx, line, col in doc:get_selections(false, true) do
    local value, lines = text, linewise
    if parts and whole and #parts == #doc.selections / 4 then
      value, lines = parts[idx], whole[idx]
    elseif lines then
      value = value:sub(1, -2)
    end
    if lines then
      if adjust then
        local indent = doc.lines[line]:match("^[ \t]*")
        local base = value:match("^[ \t]*")
        value = ("\n" .. value):gsub("\n([ \t]*)([^\n]*)", function(ws, body)
          if body == "" then return "\n" end
          local n = #ws - #base
          return "\n" .. indent:sub(1, math.max(0, #indent + n))
            .. ws:sub(#base + 1) .. body
        end):sub(2)
      end
      if before then
        doc:insert(line, 1, (value .. "\n"):rep(count))
      else
        doc:insert(line, #doc.lines[line], ("\n" .. value):rep(count))
        line = line + 1
      end
      col = doc.lines[line]:find("%S") or 1
      if after then
        local _, extra = value:gsub("\n", "")
        line, col = math.min(#doc.lines, line + (extra + 1) * count), 1
      end
    elseif value ~= "" then
      if not before and col < #doc.lines[line] then
        line, col = translate.next_char(doc, line, col)
      end
      value = value:rep(count)
      doc:insert(line, col, value)
      if after then
        line, col = doc:position_offset(line, col, #value)
        if col == #doc.lines[line] and col > 1 then
          line, col = translate.previous_char(doc, line, col)
        end
      elseif not value:find("\n", 1, true) then
        line, col = translate.previous_char(doc, line, col + #value)
      end
    end
    doc:set_selections(idx, line, col)
  end
  doc:merge_cursors()
end

return register
