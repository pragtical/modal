local core = require "core"
local config = require "core.config"
local command = require "core.command"
local modal = require "plugins.modal"

---@class (partial) core.doc
---@field vi_autoindent? boolean Copy indentation in Vi Insert mode.

---Session options used by the Vi preset. Pragtical owns the display settings.
local options = { ignorecase = false, smartcase = false }

local aliases = {
  nu = "number", cul = "cursorline", so = "scrolloff", ai = "autoindent",
  et = "expandtab", ts = "tabstop", sw = "shiftwidth", ic = "ignorecase",
  scs = "smartcase", wrap = "wrap",
}
local numbers = { tabstop = true, shiftwidth = true, scrolloff = true }
local names = {}
options.names = {}
for short, name in pairs(aliases) do
  names[short], names[name] = name, name
  table.insert(options.names, name)
  if not numbers[name] then table.insert(options.names, "no" .. name) end
end
table.sort(options.names)

---Get the leading whitespace to copy when opening a new line.
---@param doc core.doc
---@param line integer
---@return string
function options.indent(doc, line)
  if doc.vi_autoindent then return doc.lines[line]:match("^[ \t]*") end
  return ""
end

---Select the case sensitivity shared by search, global and substitute.
---@param pattern string
---@param flags? string
---@return boolean
function options.insensitive(pattern, flags)
  if flags and flags:find("I") then return false end
  if flags and flags:find("i") then return true end
  return options.ignorecase and not (options.smartcase and pattern:find("%u"))
end

---Read a supported option from the active editor, document or view.
---@param name string
---@return boolean|integer
local function get(name)
  local view = core.active_view
  local kind, width = view.doc:get_indent_info()
  if name == "number" then return config.show_line_numbers end
  if name == "cursorline" then return not not config.highlight_current_line end
  if name == "scrolloff" then return config.scroll_context_lines end
  if name == "wrap" then return not not view.wrapping_enabled end
  if name == "autoindent" then return not not view.doc.vi_autoindent end
  if name == "expandtab" then return kind == "soft" end
  if numbers[name] then return width end
  return options[name]
end

---Keep indentation changes local to this file using the host's indent info.
---@param name string
---@param value boolean|integer
local function set(name, value)
  local doc = core.active_view.doc
  if name == "number" then config.show_line_numbers = value == true
  elseif name == "cursorline" then config.highlight_current_line = value == true
  elseif name == "scrolloff" and type(value) == "number" then
    config.scroll_context_lines = value
  elseif name == "autoindent" then doc.vi_autoindent = value
  elseif name == "wrap" then
    local action = value and "line-wrapping:enable" or "line-wrapping:disable"
    if not command.perform(action) then
      modal.notify("Line wrapping plugin unavailable")
    end
  elseif name == "expandtab" or numbers[name] then
    local kind, width = doc:get_indent_info()
    if name == "expandtab" then
      kind = value and "soft" or "hard"
    else
      width = value
    end
    doc.indent_info = { type = kind, size = width, confirmed = true }
  else
    options[name] = value == true
  end
  core.redraw = true
end

---Describe an option using the same spelling accepted by :set.
---@param name string
---@return string
local function describe(name)
  local value = get(name)
  if numbers[name] then return name .. "=" .. tostring(value) end
  return (value and "" or "no") .. name
end

---Apply :set arguments, including no prefixes, toggles and queries.
---@param args string
function options.apply(args)
  local output = {}
  if args == "" or args == "all" then
    for _, name in ipairs(options.names) do
      if names[name] then table.insert(output, describe(name)) end
    end
  end
  for token in args:gmatch("%S+") do
    if token == "all" then break end
    local key, tail = token:match("^(%a*)(.*)$")
    local off = key:sub(1, 2) == "no"
    local name = names[off and key:sub(3) or key]
    if not name then return modal.notify("Unknown option " .. key) end
    if tail == "?" or numbers[name] and tail == "" then
      table.insert(output, describe(name))
    elseif numbers[name] then
      local n = tonumber(tail:match("^=(%d+)$") or "")
      if off or not n or n > 9999 or n == 0 and name ~= "scrolloff" then
        return modal.notify("Invalid value for " .. name)
      end
      set(name, n)
    elseif tail == "!" and not off then
      set(name, not get(name))
    elseif tail == "" then
      set(name, not off)
    else
      return modal.notify("Invalid option " .. token)
    end
  end
  if #output > 0 then modal.notify(table.concat(output, "  ")) end
end

return options
