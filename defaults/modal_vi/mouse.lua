local core = require "core"
local config = require "core.config"
local keymap = require "core.keymap"
local modal = require "plugins.modal"

---Mouse bindings are resolved by the host after widgets and the gutter.
local buttons = {
  ["1mclick"] = "g shift+p", ["1rclick"] = "v",
  ["shift+1lclick"] = "shift+8", ["shift+1rclick"] = "shift+3",
}

---Consume a click only over the active Normal document. Prefixes before a
---middle click select the corresponding indent-adjusted put.
---@param key string
---@param x number
---@param y number
---@return boolean?
local function click(key, x, y)
  local view = core.active_view
  if not config.plugins.modal.enabled or modal.active_preset ~= "vi"
    or not view or not view.modal or view.modal.mode ~= "NOR"
    or view.hovering_gutter then return false end
  local state, doc = view.modal, view.doc
  local prefix = table.concat(state.keystrokes, " ")
  local action = buttons[key]
  if prefix == "g" and key == "1lclick" then
    action = "ctrl+]"
  elseif prefix == "g" and key == "1rclick" then
    action = "ctrl+o"
  elseif key == "1mclick" and (prefix == "[" or prefix == "]") then
    action = prefix .. " p"
  elseif prefix ~= "" then return false end
  if not action then return false end
  local line, col = view:resolve_screen_position(x, y)
  if not line or not col then return false end
  local l, c = doc:get_selection()
  modal.clean()
  if action == "v" then
    modal.set_mode("VIS")
    modal.selection.set_characters(doc, 1, line, col, l, c)
  else
    if action ~= "ctrl+o" then doc:set_selection(line, col) end
    state.current_command = {
      seq = action, cmd = state.keymap[action], num = 1, n_repeat = "",
    }
    modal.eval_cmd(state.keymap[action])
  end
  return true
end

for _, key in ipairs({
  "1lclick", "1rclick", "1mclick", "shift+1lclick", "shift+1rclick"
}) do
  local bindings = { [key] = function(x, y) return click(key, x, y) end }
  ---@cast bindings keymap.map
  keymap.add(bindings)
end

return buttons
