local core = require "core"
local command = require "core.command"
local keymap = require "core.keymap"
local files = require "plugins.modal.defaults.modal_vi.files"
local options = require "plugins.modal.defaults.modal_vi.options"

---Command names and their shortest unambiguous Vim spellings.
local commands = {}
local short = {
  delete = "d", edit = "e", exit = "exi", global = "g", join = "j",
  normal = "norm", print = "p", quit = "q", redo = "red", set = "se",
  split = "sp", substitute = "s", undo = "u", vglobal = "v",
  tab = "tab", tabedit = "tabe", tabnew = "tabnew", tabfind = "tabf",
  tabclose = "tabc", tabonly = "tabo", tabmove = "tabm", tabs = "tabs",
  tabnext = "tabn", tabprevious = "tabp", tabNext = "tabN",
  tabfirst = "tabfir", tabrewind = "tabr", tablast = "tabl", tabdo = "tabd",
  vsplit = "vs", wq = "wq", write = "w", yank = "y",
}
local filenames = {
  edit = true, exit = true, split = true, vsplit = true, wq = true,
  write = true, tabedit = true, tabnew = true, tabfind = true,
}
---Check the commands that operate on files and editor views.
---@param name string
---@return boolean
function commands.file(name)
  return name == "quit" or filenames[name] or false
end

local names, aliases = {}, {}
for name, prefix in pairs(short) do
  names[#names + 1] = name
  aliases[prefix] = name
  for n = #prefix + 1, #name do aliases[name:sub(1, n)] = name end
end
aliases.x, aliases.xi, aliases.xit = "exit", "exit", "exit"
table.sort(names)

---Expand a command abbreviation while keeping the argument text intact.
---@param text string
---@return string? name
---@return string args
function commands.resolve(text)
  local word, args = text:match("^(%a+)(.*)$")
  return aliases[word], args or text
end

---Suggest a command after an address, a filename or the last :set option.
---@param text string
---@return table[]
function commands.suggest(text)
  local prefix, word, rest = text:match("^([%d%s.,$%%+#'<>%-]*)(%a*)(.*)$")
  local choices = names
  if rest ~= "" then
    local name = aliases[word]
    local space, args = rest:match("^(!?%s+)(.*)$")
    if not space then return {} end
    prefix = prefix .. word .. space
    if filenames[name] then
      choices, word = files.suggest(args), ""
    elseif name == "set" then
      local previous
      previous, word = args:match("^(.-)(%a*)$")
      prefix = prefix .. previous
      choices = options.names
    else
      return {}
    end
  end
  local items = {}
  for _, name in ipairs(choices) do
    if name:sub(1, #word) == word then
      items[#items + 1] = { text = prefix .. name }
    end
  end
  return items
end

---Cycle the existing results even across frames. Editing the completed input
---starts a new query, as does entering a uniquely completed directory.
---@param step integer
local function cycle(step)
  local cmd = core.command_view
  local text = cmd:get_text()
  if cmd.suggestions_change_id ~= cmd.doc:get_change_id()
    or #cmd.suggestions == 1 and text:sub(-1) == PATHSEP then
    cmd:update_suggestions()
  end
  local size = #cmd.suggestions
  if size == 0 then return end
  require("plugins.modal.defaults.modal_vi.cmdline").completing(text)
  local i = cmd.suggestion_idx
  if text == cmd.suggestions[i].text then
    i = (i - 1 + step) % size + 1
  elseif step < 0 then
    i = size
  end
  cmd.suggestion_idx = i
  cmd:complete()
  cmd.reveal_suggestion = true
  cmd.last_change_id = cmd.doc:get_change_id()
end

command.add(function()
  local cmd = core.command_view
  return core.active_view == cmd and cmd.state.suggest == commands.suggest
end, {
  ["modal:ex-next-completion"] = function() cycle(1) end,
  ["modal:ex-previous-completion"] = function() cycle(-1) end,
})
keymap.add {
  ["tab"] = "modal:ex-next-completion",
  ["shift+tab"] = "modal:ex-previous-completion",
}

return commands
