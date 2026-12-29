local core = require "core"
local Node = require "core.node"
local DocView = require "core.docview"
local modal = require "plugins.modal"
local files = require "plugins.modal.defaults.modal_vi.files"

---Use the native tab strip belonging to the focused split.
local tabs = {}

---@type table<core.node, core.view>
local previous_tabs = setmetatable({}, { __mode = "kv" })
local activate = Node.set_active_view

---Remember tab switches from the keyboard and mouse. Prompts and switching
---between splits do not change the active tab of a leaf.
---@param view core.view
function Node:set_active_view(view)
  local old = self.active_view
  activate(self, view)
  if modal.active_preset == "vi" and old and old ~= view
    and self:get_view_idx(old) then
    previous_tabs[self] = old
  end
end

---Resolve one-based tab numbers, relative offsets and the alternate tab.
---@param node core.node
---@param value string
---@param current integer
---@return integer?
local function index(node, value, current)
  if value == "." then return current end
  if value == "$" then return #node.views end
  if value == "#" then
    local previous = previous_tabs[node]
    if previous then return node:get_view_idx(previous) end
  elseif value:match("^[+-]%d*$") then
    local n = tonumber(value:sub(2)) or 1
    return current + (value:sub(1, 1) == "+" and n or -n)
  elseif value:match("^%d+$") then
    return tonumber(value)
  end
end

---List native tabs by number, retaining the view identity while filtering.
---@param node core.node
local function list(node)
  local items = {}
  for i, view in ipairs(node.views) do
    items[i] = {
      text = i .. "  " .. view:get_name(),
      info = view == node.active_view and "Current" or "",
      view = view,
    }
  end
  core.command_view:enter("Tabs", {
    typeahead = false,
    suggest = function(text)
      local result = {}
      for _, item in ipairs(items) do
        if item.text:lower():find(text:lower(), 1, true) then
          result[#result + 1] = item
        end
      end
      return result
    end,
    submit = function(_, item)
      if item and node:get_view_idx(item.view) then
        node:set_active_view(item.view)
      end
    end,
  })
end

---Preflight all targeted views before closing any. A dirty document is safe
---when another view of it remains, including a view in another split.
---@param node core.node
---@param target core.view
---@param others boolean
---@param force boolean
local function close(node, target, others, force)
  if #node.views == 1 then return modal.notify("Only one tab") end
  local remove, counts = {}, {}
  for _, view in ipairs(node.views) do
    if (view ~= target) == others then
      remove[#remove + 1] = view
      if view:extends(DocView) then
        ---@cast view core.docview
        if view.doc:is_dirty() then
          counts[view.doc] = (counts[view.doc] or 0) + 1
        end
      end
    end
  end
  if not force then
    for doc, n in pairs(counts) do
      if #core.get_views_referencing_doc(doc) <= n then
        return modal.notify("Unsaved changes in " .. doc:get_name())
      end
    end
  end
  if others then node:set_active_view(target) end
  for _, view in ipairs(remove) do
    if force and view:is(DocView) then
      node:remove_view(core.root_view.root_node, view)
    else
      core.root_view:close_view(view)
      if node:get_view_idx(view) then break end
    end
  end
end

---Create a fresh view even when the requested file already has a tab.
---@param node core.node
---@param name string
---@param args string
---@param after integer?
local function open(node, name, args, after)
  if not after or after < 0 or after > #node.views then
    return modal.notify("Invalid tab position")
  end
  if name == "tab" then
    local cmd, path = args:match("^(%a+)%s*(.*)$")
    if cmd == "split" or cmd == "sp" then
      args = path ~= "" and path or "%"
    elseif cmd == "edit" or cmd == "e" or cmd == "new" then
      args = path
    else
      return modal.notify("Expected tab split, tab edit or tab new")
    end
  end
  if name == "tabfind" and args == "" then
    return modal.notify("Missing file name")
  end
  local doc = args == "%" and core.active_view.doc
    or files.open(args, name == "tabfind")
  if not doc then return end
  local view = DocView(doc)
  node:add_view(view, after + 1)
  core.root_view.root_node:update_layout()
  view:scroll_to_line(doc:get_selection(), true, true)
end

---Apply a supported edit to the addressed document tabs in order.
---@param node core.node
---@param range string
---@param current integer
---@param action fun(view: modal.docview)
local function each(node, range, current, action)
  ---@type integer?, integer?
  local first, last = 1, #node.views
  if range ~= "" and range ~= "%" then
    local a, b = range:match("^([^,]+),([^,]+)$")
    first = index(node, a or range, current)
    last = index(node, b or range, current)
  end
  if not first or not last or first < 1 or last > #node.views or first > last
  then
    return modal.notify("Invalid tab range")
  end
  for i = first, last do
    local view = node.views[i]
    if view:is(DocView) then
      ---@cast view modal.docview
      node:set_active_view(view)
      if not view.modal then modal.set_mode("NOR") end
      if not view.modal or view.modal.mode ~= "NOR" then
        return modal.notify("Tab is not in Normal mode")
      end
      action(view)
      if core.active_view ~= view or view.modal.mode ~= "NOR" then break end
    end
  end
end

---Dispatch a tab command before the Ex parser interprets numbers as lines.
---@param name string
---@param range string
---@param args string
---@param action? fun(view: modal.docview)
function tabs.execute(name, range, args, action)
  local node = core.root_view:get_active_node()
  local current = node:get_view_idx(core.active_view)
  if not current or node.locked then return end
  local total = #node.views
  local force = args:sub(1, 1) == "!"
  if force and name ~= "tabonly" and name ~= "tabclose"
    and name ~= "tabedit" and name ~= "tabnew" then
    return modal.notify("Unexpected !")
  end
  args = args:gsub("^!?%s*", ""):gsub("%s+$", "")
  if name == "tabedit" or name == "tabnew" or name == "tabfind"
    or name == "tab" then
    local after = range == "" and current or index(node, range, current)
    return open(node, name, args, after)
  elseif name == "tabdo" and action then
    return each(node, range, current, action)
  end
  if range ~= "" and args ~= "" then
    return modal.notify("Specify only one tab number")
  end
  local value = range ~= "" and range or args
  local i = index(node, value, current)
  if name == "tabmove" then
    if value == "" then
      i = total
    elseif i and not value:match("^[+-]") then
      if i < current then i = i + 1 end
    end
    if not i or i < 1 or i > total then
      return modal.notify("Invalid tab position")
    end
    table.insert(node.views, i, table.remove(node.views, current))
    core.redraw = true
    return
  elseif name == "tabs" and value == "" then
    return list(node)
  elseif name == "tabnext" then
    if value == "" then i = current % total + 1 end
  elseif name == "tabprevious" or name == "tabNext" then
    local count = value == "" and 1 or tonumber(value)
    if not count or not value:match("^%d*$") or count < 1 then
      return modal.notify("Invalid tab count")
    end
    i = (current - count - 1) % total + 1
  elseif name == "tabclose" or name == "tabonly" then
    if value == "" then i = current end
    if i and node.views[i] then
      return close(node, node.views[i], name == "tabonly", force)
    end
  elseif value == "" and name == "tablast" then
    i = total
  elseif value == "" and (name == "tabfirst" or name == "tabrewind") then
    i = 1
  else
    return modal.notify("Invalid tab arguments")
  end
  if not i or not node.views[i] then return modal.notify("Invalid tab") end
  node:set_active_view(node.views[i])
end

---Install Normal mode tab navigation with Vim's asymmetric count behavior.
---@param map modal.keymap
function tabs.bind(map)
  local function next_tab()
    tabs.execute("tabnext", "", core.active_view.modal.current_command.n_repeat)
  end
  local function previous(count)
    tabs.execute("tabprevious", "", tostring(count))
  end
  local function alternate() tabs.execute("tabnext", "", "#") end
  modal.fns[next_tab] = "Next or numbered tab"
  modal.fns[previous] = "Previous tab"
  modal.fns[alternate] = "Last accessed tab"
  map["g t"], map["g S+t"] = modal.with_count(next_tab),
    modal.with_count(previous)
  map["g tab"] = alternate
  map["C+pageup"], map["C+pagedown"] = map["g S+t"], map["g t"]
end

return tabs
