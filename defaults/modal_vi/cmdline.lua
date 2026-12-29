local core = require "core"
local config = require "core.config"
local command = require "core.command"
local keymap = require "core.keymap"
local translate = require "core.doc.translate"
local search = require "core.doc.search"
local modal = require "plugins.modal"
local register = require "plugins.modal.defaults.modal_vi.register"
local pattern = require "plugins.modal.defaults.modal_vi.pattern"

---Only Vi-owned prompt sessions may use the editing shortcuts below.
local cmdline = { bindings = {} }
local history = { Ex = {}, search = {} }
local session

---Start a prompt with its own completion, history and quoted-input state.
---@param view modal.docview
---@param label string
function cmdline.start(view, label)
  local list = label == "Ex" and history.Ex or history.search
  local doc = view.doc
  local line, col = doc:get_selection()
  session = {
    owner = view, list = list, index = #list + 1, ex = label == "Ex",
    line = line, col = col,
  }
end

---Remember submitted prompts only. Never write command history to disk.
---@param text? string
---@return integer[]? preview
function cmdline.finish(text)
  if not session then return end
  local list = session.list
  if text and text ~= "" and list[#list] ~= text then
    list[#list + 1] = text
    if #list > 100 then table.remove(list, 1) end
  end
  local position
  if text and text == session.preview then
    position = { session.line, session.col }
  end
  session = nil
  return position
end

---Check the active prompt before consuming native command-view keys.
---@return boolean
local function active()
  return session ~= nil and core.active_view == core.command_view
    and modal.active_preset == "vi" and config.plugins.modal.enabled
end

---Read a register or literal without changing other command prompts.
local CommandView = require "core.commandview"
local text_input = CommandView.on_text_input
function CommandView:on_text_input(text)
  if self == core.command_view and active() then
    session.control, session.original = nil, nil
  end
  if self == core.command_view and active() and session.quote then
    local quote = session.quote
    session.quote = nil
    if quote == "register" then
      text = register.read(text)
      if not text then return true end
    elseif text:match("^%d$") then
      local digits = quote .. text
      if #digits < 3 then session.quote = digits return true end
      text = string.char(tonumber(digits) % 256)
    end
    self.doc:text_input(text)
    return true
  end
  return text_input(self, text)
end

---Register a prompt-only handler with native fallback in every other view.
---@param keys string Space-separated alternatives.
---@param label string
---@param fn function
local function add(keys, label, fn)
  for key in keys:gmatch("%S+") do
    cmdline.bindings[key] = label
    -- The runtime accepts callbacks as well as named commands.
    local bindings = { [key] = function()
      if not active() then return false end
      if session.control then
        session.control = nil
        if key == "ctrl+n" then core.command_view:exit() return end
      end
      return fn(core.command_view, key)
    end }
    ---@cast bindings keymap.map
    keymap.add(bindings)
  end
end

---Recall the next or previous entry, filtering by the typed prefix for Up.
---@param delta integer
---@return function
local function recall(delta)
  return function(cmd, key)
    local s = session
    if s.ex and s.original then
      local direction = delta > 0 and "next" or "previous"
      return command.perform("modal:ex-" .. direction .. "-completion")
    end
    if not s.draft or s.result ~= cmd:get_text() then
      s.draft, s.index = cmd:get_text(), #s.list + 1
    end
    local prefix = (key == "up" or key == "down") and s.draft or ""
    local i = s.index + delta
    while i >= 1 and i <= #s.list + 1 do
      local text = s.list[i] or s.draft
      if text:sub(1, #prefix) == prefix then
        s.index, s.result = i, text
        cmd:set_text(text)
        break
      end
      i = i + delta
    end
  end
end

---Move the search origin to the next or previous match while editing.
---@param cmd core.commandview
---@param key string
local function preview(cmd, key)
  if session.ex or cmd:get_text() == "" then return end
  local doc, reverse = session.owner.doc, key == "ctrl+t"
  local l, c = session.line, session.col
  if not reverse then l, c = translate.next_char(doc, l, c) end
  local ok, a, b = pcall(search.find, doc, l, c, pattern(cmd:get_text()),
    { wrap = true, reverse = reverse, regex = true })
  if ok and a then
    session.line, session.col, session.preview = a, b, cmd:get_text()
    session.owner:scroll_to_make_visible(a, b)
  end
end

add("ctrl+\\", "Cancel prefix", function() session.control = true end)
add("left right", "Cycle current completions", function(_, key)
  if not session.original then return false end
  local step = key == "right" and "next" or "previous"
  return command.perform("modal:ex-" .. step .. "-completion")
end)
add("shift+left ctrl+left", "Previous word", function()
  command.perform("doc:move-to-previous-word-start")
end)
add("shift+right ctrl+right", "Next word", function()
  command.perform("doc:move-to-next-word-end")
end)
add("ctrl+g ctrl+t", "Preview search match", preview)
add("ctrl+p up shift+up pageup", "Previous input", recall(-1))
add("ctrl+n down shift+down pagedown", "Next input", recall(1))
add("ctrl+b", "Start of command", function(cmd) cmd.doc:set_selection(1, 1) end)
add("ctrl+e", "End of command or cancel completion", function(cmd)
  if session.original then
    cmd:set_text(session.original)
    session.original = nil
  else cmd.doc:set_selection(1, #cmd:get_text() + 1) end
end)
add("ctrl+c ctrl+[", "Cancel", function(cmd) cmd:exit() end)
add("ctrl+m ctrl+j", "Submit", function(cmd) cmd:submit() end)
add("ctrl+h", "Backspace", function() command.perform("doc:backspace") end)
add("ctrl+u ctrl+w", "Delete to start or previous word", function(cmd, key)
  local doc = cmd.doc
  local _, col = doc:get_selection()
  local start = 1
  if key == "ctrl+w" then
    start = select(2, translate.previous_word_start(doc, 1, col))
  end
  doc:remove(1, start, 1, col)
  doc:set_selection(1, start)
end)
add("ctrl+v ctrl+q", "Quote character", function() session.quote = "" end)
add("ctrl+r ctrl+o", "Insert register", function(_, key)
  if key == "ctrl+o" and session.quote ~= "register" then return false end
  session.quote = "register"
end)
add("ctrl+y", "Accept completion or paste selection", function(cmd)
  if session.original then session.original = nil
  elseif system.get_primary_selection then
    cmd.doc:text_input(system.get_primary_selection() or "")
  else command.perform("doc:paste") end
end)
add("ctrl+i", "Complete", function()
  return command.perform("modal:ex-next-completion")
end)
add("ctrl+a ctrl+d ctrl+l", "Insert all, list or extend matches",
  function(cmd, key)
    if not session.ex then return false end
    cmd:update_suggestions()
    local choices = cmd.suggestions
    if key == "ctrl+d" or #choices == 0 then return end
    local text = choices[1].text
    for i = 2, #choices do
      if key == "ctrl+a" then text = text .. " " .. choices[i].text
      else
        while choices[i].text:sub(1, #text) ~= text do
          text = text:sub(1, -2)
        end
      end
    end
    cmd:set_text(text)
  end)

---Remember the pre-completion input for Ctrl+E.
---@param text string
function cmdline.completing(text)
  if active() and not session.original then session.original = text end
end

return cmdline
