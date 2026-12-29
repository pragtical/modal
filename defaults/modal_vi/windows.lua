local core = require "core"
local modal = require "plugins.modal"
local command = require "core.command"
local files = require "plugins.modal.defaults.modal_vi.files"
local DocView = require "core.docview"
local common = require "core.common"

---Collect editor panes in the same order as the native split tree.
---@return core.node[]
local function panes()
  local result = {}
  local function visit(node)
    if node.type ~= "leaf" then
      visit(node.a)
      visit(node.b)
    elseif not node.locked and node.active_view:extends(DocView) then
      result[#result + 1] = node
    end
  end
  visit(core.root_view.root_node)
  return result
end

---Locate the nearest divider between editable panes on the chosen axis.
---@param axis string
---@param amount number
---@param absolute? boolean
local function resize(axis, amount, absolute)
  local root = core.root_view.root_node
  local node = core.root_view:get_active_node()
  while node do
    local parent = node:get_parent_node(root)
    if not parent then break end
    local other = parent.a == node and parent.b or parent.a
    local x, y = other:get_locked_size()
    if parent.type == axis and not (x or y) then
      local size = parent.a == node and parent.divider or 1 - parent.divider
      size = common.clamp(absolute and amount or size + amount, 0.05, 0.95)
      parent.divider = parent.a == node and size or 1 - size
      core.redraw = true
      return
    end
    node = parent
  end
end

---Exchange native tab strips without destroying their documents.
---@param a core.node
---@param b core.node
local function swap(a, b)
  for _, field in ipairs({ "views", "active_view", "tab_offset",
    "tab_shift" }) do
    a[field], b[field] = b[field], a[field]
  end
  core.redraw = true
end

---Move an active editor view into another pane, retaining its modal state.
---@param view core.view
---@param target core.view
---@param direction? string
local function transfer(view, target, direction)
  local root = core.root_view.root_node
  local origin = root:get_node_for_view(view)
  if not origin or view == target then return end
  origin:remove_view(root, view)
  local node = root:get_node_for_view(target)
  if direction then node = node:split(direction) end
  node:add_view(view)
  root:update_layout()
end

---Keep all the tabs from other panes accessible after :only.
local function only()
  local active = core.active_view
  local views = {}
  for _, node in ipairs(panes()) do
    if node.active_view ~= active then
      for _, view in ipairs(node.views) do views[#views + 1] = view end
    end
  end
  for _, view in ipairs(views) do transfer(view, active) end
  local root = core.root_view.root_node
  root:get_node_for_view(active):set_active_view(active)
end

---Find a file under the cursor, optionally following a trailing line number.
---@param split boolean
---@param numbered boolean
---@return function
local function file(split, numbered)
  local function open()
    local view = core.active_view
    local l, c = view.doc:get_selection()
    local text = view.doc.lines[l]
    for _, path, stop in text:gmatch("()([^%s<>%[%]()\"',;`{}]+)()") do
      if stop > c then
        local name, n = path:match("^(.-):(%d+)$")
        local doc = files.open(name or path, true)
        if not doc then return end
        if split then core.root_view:get_active_node():split("up") end
        core.root_view:open_doc(doc)
        if numbered and n then doc:set_selection(tonumber(n), 1) end
        return
      end
    end
    modal.notify("No file under cursor")
  end
  modal.fns[open] = "Open file under cursor"
  return open
end

---Install Normal mode window commands and their control-key aliases.
---@param map modal.keymap
return function(map)
  local function bind(keys, label, action)
    if type(action) == "function" and not modal.fns[action] then
      modal.fns[action] = label
      modal.with_count(action)
    end
    if keys == "S+," then map["C+w S+,"] = action return end
    for key in keys:gmatch("[^,]+") do map["C+w " .. key] = action end
  end
  local function visit(key)
    return function(count)
      local nodes = panes()
      local i, current
      for n, node in ipairs(nodes) do
        if node.active_view == core.active_view then current = n end
      end
      if not current then return end
      local explicit = core.active_view.modal.current_command.n_repeat ~= ""
      if key == "t" then i = 1
      elseif key == "b" then i = #nodes
      elseif key == "p" then
        local previous = core.last_active_view
        if previous then
          local root = core.root_view.root_node
          local node = root:get_node_for_view(previous)
          if node then node:set_active_view(previous) end
        end
        return
      elseif explicit then i = count
      else i = (current - 1 + (key == "w" and 1 or -1)) % #nodes + 1 end
      if nodes[i] then nodes[i]:set_active_view(nodes[i].active_view) end
    end
  end
  bind("w,C+w", "Next window", visit("w"))
  bind("S+w", "Previous window", visit("W"))
  bind("p,C+p", "Last accessed window", visit("p"))
  bind("t,C+t", "First window", visit("t"))
  bind("b,C+b", "Last window", visit("b"))
  bind("s,S+s,C+s", "Split above", "root:split-up")
  bind("v,C+v", "Split left", "root:split-left")
  bind("c,q,C+q", "Close window", "root:close")
  bind("o,C+o", "Keep one pane", only)
  bind("C+c", "Cancel window command", function() modal.clean() end)
  bind("n,C+n", "New document in a split", function()
    core.root_view:get_active_node():split("up")
    command.perform("core:new-doc")
  end)
  for key, dir in pairs({ h="left", j="down", k="up", l="right" }) do
    bind(key .. ",C+" .. key .. "," .. dir, dir, "root:switch-to-" .. dir)
    bind("S+" .. key, "Move pane " .. dir, function()
      local nodes = panes()
      if #nodes < 2 then return end
      local target = nodes[(dir=="up" or dir=="left") and 1 or #nodes]
      if target.active_view == core.active_view then
        target = nodes[target == nodes[1] and 2 or #nodes - 1]
      end
      transfer(core.active_view, target.active_view, dir)
    end)
  end
  bind("S+t", "Move window to tab", function()
    for _, node in ipairs(panes()) do
      if node.active_view ~= core.active_view then
        return transfer(core.active_view, node.active_view)
      end
    end
  end)
  bind("x,C+x", "Exchange windows", function(count)
    local nodes = panes()
    local node = core.root_view:get_active_node()
    for i, other in ipairs(nodes) do
      if node == other then
        local explicit = core.active_view.modal.current_command.n_repeat ~= ""
        local at = explicit and count or (i == #nodes and i - 1 or i + 1)
        if nodes[at] then swap(node, nodes[at]) end
        return
      end
    end
  end)
  for _, key in ipairs({ "r,C+r", "S+r" }) do
    bind(key, "Rotate windows", function(count)
      local nodes = panes()
      if #nodes < 2 then return end
      for _ = 1, count % #nodes do
        for i = 1, #nodes - 1 do
          local n = key == "S+r" and i or #nodes - i
          swap(nodes[n], nodes[n+1])
        end
      end
    end)
  end
  for key, data in pairs({
    ["S+="] = { "vsplit", 1 }, ["-"] = { "vsplit", -1 },
    ["S+,"] = { "hsplit", -1 }, ["S+."] = { "hsplit", 1 },
    ["S+-,C+S+-"] = { "vsplit", 0 }, ["S+\\"] = { "hsplit", 0 },
  }) do
    bind(key, "Resize pane", function(count)
      local view = core.active_view
      local vertical = data[1] == "vsplit"
      local unit = vertical and view:get_line_height() / view.size.y
        or view:get_font():get_width(" ") / view.size.x
      if data[2] == 0 then
        local explicit = view.modal.current_command.n_repeat ~= ""
        resize(data[1], explicit and count * unit or 1, true)
      else
        resize(data[1], count * unit * data[2])
      end
    end)
  end
  local align = map["z return"]
  local function height(count)
    local view = core.active_view
    local cmd = view.modal.current_command
    if cmd.n_repeat ~= "" then
      resize("vsplit", count * view:get_line_height() / view.size.y, true)
    end
    modal.eval_cmd(align)
  end
  modal.fns[height] = "Set pane height and align at top"
  map["z return"] = modal.with_count(height)
  bind("=", "Equalize panes", function()
    local root = core.root_view.root_node
    for _, node in ipairs(panes()) do
      local parent = node:get_parent_node(root)
      if parent and not parent.a:get_locked_size()
        and not parent.b:get_locked_size() then parent.divider = 0.5 end
    end
    core.redraw = true
  end)
  bind("g t", "Next tab", map["g t"])
  bind("g S+t", "Previous tab", map["g S+t"])
  bind("g tab", "Alternate tab", map["g tab"])
  bind("S+;", "Ex command", map["space S+;"])
  bind("f,C+f", "Split file under cursor", file(true, false))
  bind("S+f", "Split file at line", file(true, true))
  bind("g f", "Open file in tab", file(false, false))
  bind("g S+f", "Open file at line in tab", file(false, true))
  bind("S+6,C+S+6", "Alternate file", map["g tab"])
  bind("],C+],g ],g C+],C+d,C+i,d,i", "Split and go to definition", function()
    if command.is_valid("lsp:goto-definition") then
      command.perform("root:split-up")
      command.perform("lsp:goto-definition")
    else modal.notify("Definition requires the LSP plugin") end
  end)
  local aliases = {}
  for stroke, action in pairs(map) do
    if stroke:match("^C%+w g ") then
      aliases[stroke:gsub(" g ", " C+g ")] = action
    end
  end
  for stroke, action in pairs(aliases) do map[stroke] = action end
  map["g f"], map["g S+f"] = file(false, false), file(false, true)
  map["[ f"], map["] f"] = map["g f"], map["g f"]
end
