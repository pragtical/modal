local block = require "plugins.modal.block"
local translate = require "core.doc.translate"
local core = require "core"
local common = require "core.common"
local utils = require "plugins.modal.utils"
local modal = require "plugins.modal"
local selection = modal.selection

---@class (partial) modal.state
---@field scroll_rows? integer Explicit Ctrl+D/U distance for this view.

---@alias modal.scroll_kind "page"|"half"|"row"|"align"|"first"

---Resolve the target viewport and cursor in Pragtical's composed visual rows.
---@param view modal.docview
---@param row integer
---@param direction integer
---@param kind modal.scroll_kind
---@param count integer
---@return integer? target
---@return integer? top
---@return boolean? preserve_column
local function page(view, row, direction, kind, count)
  local top, rows, total = utils.viewport(view)
  local state = view.modal
  local cmd = state.current_command
  local explicit = cmd and cmd.n_repeat ~= ""
  local target, preserve
  if kind == "align" or kind == "first" then
    target = explicit and view:visual_row_from_position(
      math.min(count, #view.doc.lines), 1) or row
    local above = math.floor((rows - 1) * (direction + 1) / 2)
    top = math.max(1, target - above)
    preserve = kind == "align"
  elseif kind == "row" then
    top = common.clamp(top + count * direction, 1, total)
    target = common.clamp(row, top, top + rows - 1)
    preserve = true
  elseif kind == "half" then
    if explicit then
      state.scroll_rows = math.min(count, rows)
    end
    local step = state.scroll_rows or math.max(1, math.floor(rows / 2))
    local delta = direction * math.min(step, rows)
    target = common.clamp(row + delta, 1, total)
    if target == row then return end
    -- Once the last screen is visible, move only the cursor.
    top = common.clamp(top + delta, 1, math.max(top, total - rows + 1))
  else
    local distance = count * math.max(1, rows - 2)
    if direction > 0 then
      if top >= total then return end
      top = top + rows > total and total or math.min(total, top + distance)
      target = top
    else
      if top == 1 then return end
      top = math.max(1, top - distance)
      target = math.min(total, top + rows - 1)
    end
  end
  return target, top, preserve
end

---Find the first nonblank within the target row, including wrapped text.
---@param view modal.docview
---@param row integer
---@param cell? integer Keep the original display column for screen alignment.
---@return integer line
---@return integer col
local function destination(view, row, cell)
  row = common.clamp(row, 1, view:visual_line_count())
  local line, start = view:visual_position_from_row(row)
  if cell then
    local doc = view.doc
    local col = block.at(doc, line, cell)
    if col == #doc.lines[line] and col > 1 then
      col = select(2, translate.previous_char(doc, line, col))
    end
    if view:visual_row_from_position(line, col) == row then return line, col end
  end
  local col = view.doc.lines[line]:find("%S", start)
  if col and view:visual_row_from_position(line, col) == row then
    return line, col
  end
  return line, start
end

---Build a counted page motion shared by Normal and the three Visual modes.
---@param direction integer
---@param kind modal.scroll_kind
---@param label string
---@return modal.counted_action
local function scroll(direction, kind, label)
  ---Scroll from the logical head and preserve each Visual anchor.
  ---@param count integer
  local function move(count)
    local view = core.active_view
    local doc = view.doc
    local shape = selection.get(view)
    local visual = view.modal.mode == "VIS"
    local line, col = doc:get_selection()
    if shape then
      line, col = shape.line, shape.col
    elseif visual then
      line, col = selection.characters(doc, doc.last_selection)
    end
    local row = view:visual_row_from_position(line, col)
    local target, top, preserve = page(view, row, direction, kind, count)
    if not target or not top then return end
    local cell = preserve and block.cells(doc, line, col) or nil
    line, col = destination(view, target, cell)
    if shape then
      shape.line, shape.col = line, col
      shape.goal, shape.to_eol = nil, nil
      selection.set(view, shape.kind, shape)
    else
      for idx, l, c, a, b in doc:get_selections() do
        if visual then l, c, a, b = selection.characters(doc, idx) end
        local current = view:visual_row_from_position(l, c)
        local goal = preserve and block.cells(doc, l, c) or nil
        l, c = destination(view, current + target - row, goal)
        if visual then
          selection.set_characters(doc, idx, l, c, a, b)
        else
          doc:set_selections(idx, l, c)
        end
      end
      doc:merge_cursors()
      view:scroll_to_make_visible(line, col)
    end
    utils.scroll_to_row(view, top)
  end
  modal.fns[move] = label
  return modal.with_count(move)
end

return {
  ["C+b"] = scroll(-1, "page", "Scroll a page up"),
  ["C+f"] = scroll(1, "page", "Scroll a page down"),
  ["C+u"] = scroll(-1, "half", "Scroll half a page up"),
  ["C+d"] = scroll(1, "half", "Scroll half a page down"),
  ["C+y"] = scroll(-1, "row", "Scroll up one row"),
  ["C+e"] = scroll(1, "row", "Scroll down one row"),
  ["z t"] = scroll(-1, "align", "Position line at top"),
  ["z z"] = scroll(0, "align", "Center line"),
  ["z b"] = scroll(1, "align", "Position line at bottom"),
  ["z return"] = scroll(-1, "first", "First nonblank at top"),
  ["z ."] = scroll(0, "first", "First nonblank at center"),
  ["z -"] = scroll(1, "first", "First nonblank at bottom"),
}
