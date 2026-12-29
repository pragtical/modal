local core = require "core"
local common = require "core.common"
local translate = require "core.doc.translate"
local block = require "plugins.modal.block"
local modal = require "plugins.modal"
local changes = require "plugins.modal.defaults.modal_vi.changes"

---A Replace session keeps the overwritten graphemes for Backspace.
---@class modal.vi_replacement
---@field count integer
---@field typed string[]
---@field virtual? boolean
---@field originals table[][] Saved text, padding and start for each cursor.
---@field revision? integer
---@field positions? integer[]

---@class (partial) modal.state
---@field replacement? modal.vi_replacement

---Replace mode uses per-view input, leaving native overwrite mode untouched.
---@class plugins.modal.vi.replace
local replace = {}

---Only restore text while the document and all insertion points still match.
---@param doc core.doc
---@param s modal.vi_replacement
local function check(doc, s)
  if s.revision == doc:get_change_id() and s.positions
    and #s.positions == #doc.selections then
    local same = true
    for i, pos in ipairs(doc.selections) do
      if s.positions[i] ~= pos then same = false break end
    end
    if same then return end
  end
  s.originals, s.typed = {}, {}
end

---Save the end positions for the next replacement or correction.
---@param doc core.doc
---@param s modal.vi_replacement
local function snapshot(doc, s)
  s.revision = doc:get_change_id()
  s.positions = common.merge(doc.selections)
end

---Overwrite one grapheme per cursor, appending at end of line.
---@param doc core.doc
---@param ch string
---@param virtual? boolean
---@param originals? table[]
local function overwrite(doc, ch, virtual, originals)
  for idx, line, col in doc:get_selections(false, true) do
    local last, padding = col, 0
    local newline = virtual and ch == "\n" and line < #doc.lines
    if newline then
      last = #doc.lines[line]
    elseif ch ~= "\n" and col < #doc.lines[line] then
      if virtual then
        local start = block.cells(doc, line, col)
        local _, size = doc:get_indent_info()
        local target = start + block.cell_width(ch, start, size)
        local left, right, after
        last, left, right, after = block.at(doc, line, target)
        if left < target and right > target
          and doc.lines[line]:sub(last, last) ~= "\t" then
          last, padding = after, right - target
        end
      else
        last = select(2, translate.next_char(doc, line, col))
      end
    end
    if originals then
      originals[idx] = {
        text = doc:get_text(line, col, line, last), padding = padding,
        newline = newline, start = col,
      }
    end
    doc:remove(line, col, line, last)
    if newline then
      doc:set_selections(idx, line + 1, 1)
    else
      doc:insert(line, col, ch .. (" "):rep(padding))
      doc:set_selections(idx, doc:position_offset(line, col, #ch))
    end
  end
end

---Accept committed text, recording a correction for each typed grapheme.
---@param doc core.doc
---@param text string
local function input(doc, text)
  local s = core.active_view.modal.replacement
  if not s then return end
  check(doc, s)
  for ch in common.utf8_graphemes(text) do
    local originals = {}
    overwrite(doc, ch, s.virtual, originals)
    table.insert(s.typed, ch)
    table.insert(s.originals, originals)
  end
  snapshot(doc, s)
end

---Begin a fresh overwrite session at the current cursor positions.
---@param count integer
function replace.start(count)
  local view = core.active_view
  modal.set_mode("REP")
  view.doc.undo_stack.force_group = true
  view.modal.replacement = { count = count, typed = {}, originals = {} }
  view.modal.insert_text = input
end

---Overwrite by display width, retaining partially covered tabs.
---@param count integer
function replace.virtual(count)
  replace.start(count)
  core.active_view.modal.replacement.virtual = true
end

---Replace a counted run with one literal character.
---@param count integer
function replace.single(count)
  local ch = core.active_view.modal.current_command.input
  if not ch then return end
  replace.virtual(count)
  input(core.active_view.doc, ch)
  replace.finish()
end

---Undo the last replacement, or move left before the start of the session.
function replace.backspace()
  local view = core.active_view
  local doc, s = view.doc, view.modal.replacement
  if not s then return end
  check(doc, s)
  local originals = table.remove(s.originals)
  local ch = table.remove(s.typed)
  for idx, line, col in doc:get_selections(false, true) do
    if originals then
      local l, c = doc:position_offset(line, col, -#ch)
      local saved = originals[idx]
      if saved.newline then l, c = line - 1, saved.start
      else doc:remove(l, c, line, col + saved.padding) end
      doc:insert(l, c, saved.text)
      doc:set_selections(idx, l, c)
    elseif col > 1 then
      doc:set_selections(idx, translate.previous_char(doc, line, col))
    end
  end
  snapshot(doc, s)
end

---Split the line without overwriting its next character.
function replace.newline()
  input(core.active_view.doc, "\n")
end

---Finish a counted overwrite and make its committed characters repeatable.
function replace.finish()
  local view = core.active_view
  local s = view.modal.replacement
  if not s then return modal.set_mode("NOR") end
  check(view.doc, s)
  view.modal.replacement = nil
  local typed = s.typed
  ---Overwrite again, limiting each replacement to the current line.
  ---@param count integer
  local function replay(count)
    local doc = core.active_view.doc
    for _ = 1, count do
      for _, ch in ipairs(typed) do overwrite(doc, ch, s.virtual) end
    end
    changes.finish()
  end
  if #typed == 0 then return changes.finish() end
  replay(s.count - 1)
  changes.remember(modal.with_count(replay), s.count)
end

return replace
