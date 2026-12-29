local core = require "core"
local command = require "core.command"
local options = require "plugins.modal.defaults.modal_vi.options"
local modal = require "plugins.modal"
local navigation = require "plugins.modal.defaults.modal_vi.navigation"
local operators = require "plugins.modal.defaults.modal_vi.operators"
local changes = require "plugins.modal.defaults.modal_vi.changes"
local config = require "core.config"
local commands = require "plugins.modal.defaults.modal_vi.excommands"
local tabs = require "plugins.modal.defaults.modal_vi.tabs"
local files = require "plugins.modal.defaults.modal_vi.files"
local macros = require "plugins.modal.defaults.modal_vi.macros"
local prompt = require "plugins.modal.defaults.modal_vi.prompt"

---Resolve a single line address and any relative offsets.
---@param text string
---@param current integer
---@param total integer
---@return integer line
---@return string rest
local function address(text, current, total)
  local token = text:match("^%d+") or text:match("^[.$]") or ""
  local line = tonumber(token) or (token == "$" and total or current)
  text = text:sub(#token + 1)
  while text:match("^[+-]") do
    local sign, digits, rest = text:match("^([+-])(%d*)(.*)$")
    line = line + (sign == "+" and 1 or -1) * (tonumber(digits) or 1)
    text = rest
  end
  return line, text
end

---Read a substitution field, respecting escaped separators.
---@param text string
---@param sep string
---@return string field
---@return string? rest
local function field(text, sep)
  local parts, i = {}, 1
  while i <= #text do
    local ch = text:sub(i, i)
    if ch == sep then return table.concat(parts), text:sub(i + 1) end
    if ch == "\\" then
      i = i + 1
      local next_ch = text:sub(i, i)
      ch = next_ch == sep and sep or ch .. next_ch
    end
    parts[#parts + 1] = ch
    i = i + 1
  end
  return table.concat(parts)
end

---Translate Vim's whole-match and capture references to PCRE replacements.
---@param text string
---@return string
local function replacement(text)
  return (text:gsub("(\\?)(.)", function(escape, ch)
    if escape == "\\" then
      if ch:match("%d") then return "${" .. ch .. "}" end
      if ch == "t" then return "\t" end
      if ch == "r" then return "\n" end
    elseif ch == "&" then
      return "${0}"
    end
    return ch == "$" and "$$" or ch
  end))
end

---@class modal.substitution
---@field pattern string
---@field value string
---@field flags string

---@type modal.substitution?
local previous

---Resolve a new substitution or recall the previous replacement and flags.
---@param args string
---@return modal.substitution?
local function parse(args)
  if args == "&" or args == "&&" or args == "~" then
    if not previous then return end
    ---@type string?
    local pattern = previous.pattern
    if args == "~" then pattern = navigation.substitute_pattern("") end
    if not pattern then return end
    return { pattern = pattern, value = previous.value,
      flags = args == "&&" and previous.flags or "" }
  end
  local sep = args:sub(1, 1)
  local raw, rest = field(args:sub(2), sep)
  if not rest then return end
  local pattern = navigation.substitute_pattern(raw)
  if not pattern then return end
  local value, flags = field(rest, sep)
  if flags and flags:find("[^giI]") then return end
  return { pattern = pattern, value = replacement(value), flags = flags or "" }
end

---Compile a pattern using the active case options.
---@param pattern string
---@param flags? string
---@return regex?
---@return string?
local function compile(pattern, flags)
  if options.insensitive(pattern, flags) then
    return regex.compile(pattern, "i")
  end
  return regex.compile(pattern)
end

---Compute all replacements before editing so bad patterns leave no changes.
---@param doc core.doc
---@param first integer
---@param last integer
---@param args string
local function substitute(doc, first, last, args)
  local spec = parse(args)
  if not spec then return modal.notify("Invalid substitution") end
  local pattern, flags = spec.pattern, spec.flags
  local re, err = compile(pattern, flags)
  if not re then return modal.notify(err or "Invalid pattern") end
  previous = spec
  navigation.pattern(pattern, false)
  local limit = flags:find("g") and 0 or 1
  local updates = {}
  local value = spec.value
  for l = first, last do
    local text = doc.lines[l]:sub(1, -2)
    local ok, result, count = pcall(regex.gsub, re, text, value, limit)
    if not ok or not result then return modal.notify("Invalid replacement") end
    if count and count > 0 then
      updates[#updates + 1] = { line = l, text = result }
    end
  end
  if #updates == 0 then return modal.notify("Pattern not found") end
  doc.undo_stack.force_group = true
  doc:set_selection(updates[1].line, 1)
  local cursor = updates[#updates].line
  for i = #updates, 1, -1 do
    local l, text = updates[i].line, updates[i].text
    doc:remove(l, 1, l, #doc.lines[l])
    doc:insert(l, 1, text)
    cursor = cursor + select(2, text:gsub("\n", ""))
  end
  doc:set_selection(cursor, doc.lines[cursor]:find("%S") or 1)
end

---Group a range or global edit, restoring replay state even on failure.
---@param view modal.docview
---@param action fun()
local function batch(view, action)
  local state, stack = view.modal, view.doc.undo_stack
  local start, capture = state.playback_start, state.capture_input
  local marks = view.doc.vi_global
  if not start then
    state.playback_start = stack.idx
    stack.force_group = true
  end
  state.capture_input = nil
  local ok, err = pcall(action)
  view.doc.vi_global = marks
  state.playback_start, state.capture_input = start, capture
  if not ok then error(err, 0) end
end

---Play literal Normal keys. With an explicit range each line starts at
---column one. Unfinished insertions end as if Escape had been pressed.
---@param view modal.docview
---@param args string
---@param first integer
---@param last integer
---@param ranged boolean
local function normal(view, args, first, last, ranged)
  local keys = args:match("^!?%s+(.+)$")
  if not keys then return modal.notify("Missing Normal keys") end
  local events = macros.parse(keys)
  batch(view, function()
    for line = first, last do
      if ranged then
        view.doc:set_selection(math.min(line, #view.doc.lines), 1)
      end
      for _, event in ipairs(events) do
        local handled = modal.feed(event.stroke, event.text)
        if core.active_view ~= view then return end
        if not handled then break end
      end
      modal.clean()
      local mode = view.modal.mode
      if mode == "INS" or mode == "REP" or mode ~= "NOR" and line < last then
        modal.feed("escape")
      end
    end
  end)
end

---Send printed lines to the editor log and show the last one in the view.
---@param doc core.doc
---@param first integer
---@param last integer
local function print_lines(doc, first, last)
  for line = first, last do
    core.log_quiet("%s", doc.lines[line]:sub(1, -2))
  end
  doc:set_selection(last, doc.lines[last]:find("%S") or 1)
  modal.notify(doc.lines[last]:sub(1, -2))
end

---Select the matching lines before editing. Account for lines added and
---removed by earlier actions without visiting inserted lines a second time.
---@param view modal.docview
---@param args string
---@param inverse boolean
---@param first integer
---@param last integer
---@param run fun(view: modal.docview, text: string, first: integer,
---last: integer, nested: boolean)
local function global(view, args, inverse, first, last, run)
  if args:sub(1, 1) == "!" then inverse, args = true, args:sub(2) end
  args = args:gsub("^%s+", "")
  local sep = args:sub(1, 1)
  if not sep:match("%p") then return modal.notify("Missing pattern") end
  local raw, action = field(args:sub(2), sep)
  local pattern = navigation.substitute_pattern(raw)
  if not pattern then return modal.notify("No previous pattern") end
  local re, err = compile(pattern)
  if not re then return modal.notify(err or "Invalid pattern") end
  navigation.pattern(pattern, false)
  action = (action or ""):gsub("^%s*", "")
  if action == "" then action = "print" end
  local doc, marks, found = view.doc, {}, false
  for line = 1, #doc.lines do
    local match = false
    if line >= first and line <= last then
      match = (re:find(doc.lines[line]:sub(1, -2)) ~= nil) ~= inverse
    end
    marks[line] = match
    found = found or match
  end
  if not found then return modal.notify("Pattern not found") end
  batch(view, function()
    doc.vi_global = marks
    local line = first
    while line <= #marks do
      if marks[line] then
        marks[line] = false
        local before = #marks
        doc:set_selection(line, 1)
        run(view, action, line, line, true)
        if core.active_view ~= view or view.modal.mode ~= "NOR" then break end
        line = math.max(1, line + math.min(0, #marks - before))
      else
        line = line + 1
      end
    end
  end)
end

---Execute supported editing commands only. Never pass input to a shell or
---interpret unknown command names as Pragtical commands.
---@param view modal.docview
---@param text string
---@param first integer
---@param last integer
---@param nested? boolean True within a global command.
---@param tabdo? boolean True when visiting a tab from :tabdo.
local function execute(view, text, first, last, nested, tabdo)
  local doc = view.doc
  local l, c = doc:get_selection()
  local total = #doc.lines
  text = text:gsub("^%s+", "")
  if text == "" then return end
  if not nested and not tabdo then
    local prefix, rest = text:match("^([%d.,$%%+#%-]*)%s*(tab.*)$")
    if rest then
      local name, args = commands.resolve(rest)
      if not name then return modal.notify("Unknown tab command") end
      if name == "tabdo" then
        local edit = args:match("^%s+(.+)$")
        if not edit then return modal.notify("Missing tab command") end
        return tabs.execute(name, prefix, args, function(target)
          local line = target.doc:get_selection()
          execute(target, edit, line, line, false, true)
        end)
      end
      return tabs.execute(name, prefix, args)
    end
  end
  local ranged = text:match("^[%d.$%%'+%-]") ~= nil
  if text:sub(1, 5) == "'<,'>" then
    text = text:sub(6)
  elseif text:sub(1, 1) == "%" then
    first, last, text = 1, total, text:sub(2)
  else
    first, text = address(text, l, total)
    last = first
    if text:sub(1, 1) == "," then
      last, text = address(text:sub(2), l, total)
    end
  end
  text = text:gsub("^%s+", "")
  if first < 1 or last < first or last > total then
    return modal.notify("Invalid line range")
  end
  local col = doc.lines[first]:find("%S") or 1
  local range = { first, 1, last, #doc.lines[last], linewise = true }
  local name, args = commands.resolve(text)
  if name ~= "normal" and name ~= "substitute"
    and name ~= "global" and name ~= "vglobal" then
    args = args:gsub("%s+$", "")
  end
  if text == "" then
    doc:set_selection(last, doc.lines[last]:find("%S") or 1)
  elseif name == "global" or name == "vglobal" then
    if nested then return modal.notify("Recursive global command") end
    if not ranged then first, last = 1, total end
    global(view, args, name == "vglobal", first, last, execute)
  elseif name == "normal" then
    normal(view, args, first, last, ranged)
  elseif name == "print" and args == "" then
    print_lines(doc, first, last)
  elseif name == "set" and not ranged then
    options.apply(args:gsub("^%s+", ""))
  elseif name == "undo" and args == "" then
    changes.undo()
  elseif name == "redo" and args == "" then
    changes.redo()
  elseif name == "delete" and args == "" then
    doc:set_selection(first, col)
    operators.apply_ranges(view, "d", { range })
  elseif name == "yank" and args == "" then
    operators.apply_ranges(view, "y", { range })
    doc:set_selection(l, c)
  elseif text == ">" or text == "<" then
    operators.apply_ranges(view, text, { range })
    doc:set_selection(last, doc.lines[last]:find("%S") or 1)
  elseif name == "join" and args:match("^!?$") then
    doc:set_selection(first, col)
    local key = text:sub(-1) == "!" and "g S+j" or "S+j"
    modal.eval_cmd(config.plugins.modal.keymaps.NOR[key],
      last - first + 1)
    doc:set_selection(first, doc.lines[first]:find("%S") or 1)
  elseif text == "&" or text == "&&" or text == "~" then
    substitute(doc, first, last, text)
  elseif name == "substitute" and args == "" then
    substitute(doc, first, last, "&")
  elseif name == "substitute" and args:match("^%p") then
    substitute(doc, first, last, args)
  elseif tabdo and name == "write" and args == "" and not ranged then
    if not doc.filename then return modal.notify("No file name") end
    files.execute(view, name, "", false)
  elseif name and commands.file(name) and not ranged and not nested
    and not tabdo
    and (args:match("^!?%s") or args:match("^!?$")) then
    local force = args:sub(1, 1) == "!"
    files.execute(view, name, args:gsub("^!?%s*", ""), force)
  else
    modal.notify("Unsupported command")
  end
end

local previous
---Repeat the last Ex edit from the current cursor.
local function repeat_ex()
  local view = core.active_view
  if previous then
    local l = view.doc:get_selection()
    execute(view, previous, l, l)
  end
end

---Open the command line with the selected line range in Visual modes.
---@param count integer
local function enter(count)
  local view = core.active_view
  local doc = view.doc
  local initial = ""
  modal.selection.release(view)
  local first, c, last = doc:get_selection(true)
  if view.modal.mode ~= "NOR" then
    initial = "'<,'>"
    doc:set_selection(first, c)
    modal.set_mode("NOR")
  elseif count > 1 then
    initial = ".,.+" .. (count - 1)
  end
  prompt.enter("Ex", initial, function(text)
    if text ~= "" then previous = text end
    execute(view, text, first, last)
  end, commands.suggest)
end

modal.fns[enter] = "Enter an Ex command"
command.add(function()
  local mode = modal.get_mode()
  return modal.active_preset == "vi" and (mode == "NOR" or mode == "VIS"
    or mode == "VLINE" or mode == "VBLOCK")
end, {
  ["modal:open-ex-command"] = function() enter(1) end,
})

---Repeat substitution on the current line without flags.
local function again()
  local doc = core.active_view.doc
  local l = doc:get_selection()
  substitute(doc, l, l, "&")
end

---Repeat substitution across all lines with the original flags.
local function all()
  local doc = core.active_view.doc
  substitute(doc, 1, #doc.lines, "&&")
end

modal.fns[again] = "Repeat substitution"
modal.fns[all] = "Repeat substitution on all lines"
return {
  enter = modal.with_count(enter), again = again, all = all,
  repeat_ex = repeat_ex,
}
