local core = require "core"
local config = require "core.config"
local command = require "core.command"
local modal = require "plugins.modal"
local utils = require "plugins.modal.utils"
local block = require "plugins.modal.block"
local translate = require "core.doc.translate"

---@class (partial) modal.docview
---@field cf_regions? {start: integer, stop: integer}[]
---@field cf_folded_region_set? table<integer, boolean>
---@field cf_invalidated? boolean

---Find the innermost region at the caret in Pragtical's folding model.
---@param view modal.docview
---@return table? region
---@return boolean? closed
local function region(view)
  local line = view.doc:get_selection()
  local best, closed
  for i, r in ipairs(view.cf_regions or {}) do
    if r.start <= line and r.stop >= line
      and (not best or r.start > best.start) then
      best, closed = r, (view.cf_folded_region_set or {})[i] == true
    end
  end
  return best, closed
end

---Set a fold state without toggling a region in the requested state.
---@param close boolean
---@param recursive boolean
---@return function
local function fold(close, recursive)
  return function()
    local view = core.active_view
    local r, closed = region(view)
    if not r then return end
    local line, col = view.doc:get_selection()
    if recursive then
      for i = #view.cf_regions, 1, -1 do
        local child = view.cf_regions[i]
        if child.start > r.start and child.stop <= r.stop
          and (view.cf_folded_region_set[i] == true) ~= close then
          view.doc:set_selection(child.start, 1)
          command.perform("code-folding:toggle-fold")
        end
      end
      view.doc:set_selection(line, col)
    end
    if closed ~= close then command.perform("code-folding:toggle-fold") end
  end
end

---Resolve a position in a composed screen row, including soft wraps.
---@param key string
---@return modal.counted_action
local function screen_motion(key)
  local function move(count)
    local view = core.active_view
    local doc = view.doc
    local line, col = doc:get_selection()
    local row = view:visual_row_from_position(line, col)
    if key == "$" then
      row = math.min(view:visual_line_count(), row + count - 1)
    end
    line, col = view:visual_position_from_row(row)
    local width = view.size.x - view:get_gutter_width()
    if key == "^" then
      col = doc.lines[line]:find("%S", col) or col
    elseif key == "m" then
      col = view:get_visual_line_col_from_x(row, width / 2 + view.scroll.to.x)
    elseif key == "$" then
      local next_line, next_col = view:visual_position_from_row(row + 1)
      local stop = next_line == line and next_col > col and next_col
        or #doc.lines[line]
      if stop > col then
        col = select(2, translate.previous_char(doc, line, stop))
      end
    elseif key == "M" then
      local fraction = view.modal.current_command.n_repeat == "" and 50 or count
      local length = block.cells(doc, line, #doc.lines[line])
      col = block.at(doc, line, math.floor(length * fraction / 100))
    end
    if col == #doc.lines[line] and col > 1 then
      line, col = translate.previous_char(doc, line, col)
    end
    doc:set_selection(line, col)
  end
  modal.fns[move] = "Screen position g" .. key
  return modal.with_count(move)
end

---Scroll horizontally by cells or align the cursor to a window edge.
---@param key string
---@return modal.counted_action
local function horizontal(key)
  local function move(count)
    local view = core.active_view
    local width = view.size.x - view:get_gutter_width()
    local cell = view:get_font():get_width(" ")
    local x = view.scroll.to.x
    if key == "s" or key == "e" then
      local line, col = view.doc:get_selection()
      x = view:get_col_x_offset(line, col)
      if key == "e" then x = x - width + cell end
    else
      local step = key:match("%u") and width / 2 or cell
      x = x + step * count * (key:lower() == "h" and -1 or 1)
    end
    view.scroll.to.x = math.max(0, x)
  end
  modal.fns[move] = "Scroll horizontally z" .. key
  return modal.with_count(move)
end

---Install screen and fold commands on the Vi Normal map.
---@param map modal.keymap
return function(map)
  for key, suffix in pairs({
    ["0"]="0", ["S+6"]="^", ["S+4"]="$", m="m", ["S+m"]="M"
  }) do map["g " .. key] = screen_motion(suffix) end
  map["g home"], map["g end"] = map["g 0"], map["g S+4"]
  for key, suffix in pairs({
    l="l", right="l", h="h", left="h", ["S+h"]="H", ["S+l"]="L",
    s="s", e="e",
  }) do map["z " .. key] = horizontal(suffix) end
  for key, suffix in pairs({
    a="toggle-fold", j="next-fold", k="previous-fold", i="toggle",
    ["S+m"]="fold-all", ["S+r"]="unfold-all", m="fold-all", r="unfold-all",
  }) do map["z " .. key] = "code-folding:" .. suffix end
  local function add(key, label, fn)
    map[key], modal.fns[fn] = fn, label
  end
  add("z o", "Open fold", fold(false, false))
  add("z c", "Close fold", fold(true, false))
  add("z S+o", "Open nested folds", fold(false, true))
  add("z S+c", "Close nested folds", fold(true, true))
  add("z S+a", "Toggle nested folds", function()
    local _, closed = region(core.active_view)
    fold(not closed, true)()
  end)
  for _, key in ipairs({ "[", "]" }) do
    add(key .. " z", "Fold boundary", function()
      local view = core.active_view
      local r = region(view)
      if r then view.doc:set_selection(key == "[" and r.start or r.stop, 1) end
    end)
  end
  for _, key in ipairs({ "n", "S+n" }) do
    add("z " .. key, "Set fold visibility", function()
      local cfg = config.plugins.codefold
      if cfg and cfg.enabled ~= (key == "S+n") then
        command.perform("code-folding:toggle")
      end
    end)
  end
  add("z v", "Reveal line", function()
    local view = core.active_view
    view:ensure_line_visible(view.doc:get_selection())
  end)
  for _, key in ipairs({ "x", "S+x" }) do
    add("z " .. key, "Recalculate folds", function()
      local view = core.active_view
      if not view.cf_regions then return end
      view.cf_invalidated = true
      view:update()
      if key == "x" then modal.eval_cmd(map["z v"]) end
    end)
  end
  for _, key in ipairs({ "S+=", "S+6" }) do
    add("z " .. key, "Scroll to adjacent screen", function()
      local view = core.active_view
      local top, rows, total = utils.viewport(view)
      local row = key == "S+=" and top + rows or top - 1
      local cmd = view.modal.current_command
      row = math.max(1, math.min(row, total))
      local line = view:visual_position_from_row(row)
      if cmd.n_repeat ~= "" then line = math.min(cmd.num, #view.doc.lines) end
      view.doc:set_selection(line, view.doc.lines[line]:find("%S") or 1)
      local target = view:visual_row_from_position(line, 1)
      utils.scroll_to_row(view, key == "S+=" and target or target - rows + 1)
    end)
  end
end
