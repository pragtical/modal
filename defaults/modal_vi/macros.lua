local core = require "core"
local modal = require "plugins.modal"
local common = require "core.common"
local register = require "plugins.modal.defaults.modal_vi.register"
local prompt = require "plugins.modal.defaults.modal_vi.prompt"
local notation = require "plugins.modal.bindings_models.modal"

---@class (partial) modal.state
---@field playback_start? integer First undo record in the outermost macro.

---@class modal.vi_event
---@field stroke string
---@field text? string
---@field value string Text form of the recorded key for puts.

local controls = {
  escape = "\27", ["return"] = "\r", backspace = "\8", tab = "\t",
}
local physical = { [" "] = "space" }
for key, ch in pairs(notation.shifted_symbols) do
  physical[ch] = "shift+" .. key
end
for key, ch in pairs(controls) do physical[ch] = key end

local previous, depth, remaining = nil, 0, 0

---Translate literal register text into events for playback.
---@param text string
---@return modal.vi_event[]
local function parse(text)
  local events = {}
  for ch in common.utf8_graphemes(text) do
    local stroke = physical[ch]
    ---@type string?
    local input = ch
    if ch:byte() < 32 then
      stroke = stroke or ("ctrl+" .. string.char(96 + ch:byte()))
      input = nil
    elseif ch:match("^[A-Z]$") then
      stroke = "shift+" .. ch:lower()
    end
    events[#events + 1] = { stroke = stroke or ch, text = input, value = ch }
  end
  return events
end

---Capture input in this document until a standalone q in Normal mode.
local function record()
  local view = core.active_view
  local state = view.modal
  local name = state.current_command.input
  if depth > 0 or not name or not name:match("^[a-zA-Z0-9]$") then return end
  local events = {}
  state.capture_input = function(stroke, text)
    if depth > 0 then return end
    if state.mode == "NOR" and stroke == "q" and #state.keystrokes == 1 then
      state.capture_input = nil
      register.record(name, events)
      modal.notify("Recorded @" .. name:lower(), false)
      return true
    end
    if not stroke and text then
      for _, event in ipairs(parse(text)) do events[#events + 1] = event end
      return
    end
    local value = text or controls[stroke]
    if stroke == "prompt" then
      value = text and (text .. "\r") or "\27"
    end
    if not value and stroke:match("^ctrl+[a-z]$") then
      value = string.char(stroke:byte(-1) - 96)
    end
    events[#events + 1] = {
      stroke = stroke, text = text, value = value or ("<" .. stroke .. ">"),
    }
  end
  modal.notify("Recording @" .. name:lower(), false)
end

---Execute a counted register, stopping on an invalid command or focus change.
---Bound nested playback even if a macro indirectly calls itself.
---@param count integer
local function play(count)
  local view = core.active_view
  local state, doc = view.modal, view.doc
  local name = state.current_command.input
  if name == "@" then name = previous end
  if not name then return end
  local entry = register.get(name)
  if not entry or entry.text == "" then return end
  if depth == 0 then
    remaining = 100000
    state.playback_start = doc.undo_stack.idx
    doc.undo_stack.force_group = true
  end
  if depth >= 32 then remaining = 0 return end
  previous = name
  local events = entry.events or parse(entry.text)
  local cmd, input = state.current_command, state.last_input
  depth = depth + 1
  local ok, err = pcall(function()
    for _ = 1, count do
      for _, event in ipairs(events) do
        remaining = remaining - 1
        if remaining < 0 or state ~= view.modal then return end
        if event.stroke == "prompt" then
          if not prompt.replay(view, event.text) then return end
        elseif core.active_view ~= view
          or not modal.feed(event.stroke, event.text) then
          return
        end
      end
    end
  end)
  depth = depth - 1
  if depth == 0 then state.playback_start = nil end
  state.current_command, state.last_input = cmd, input
  if not ok then error(err, 0) end
end

modal.fns[record] = "Record a macro"
modal.fns[play] = "Play a macro"
return {
  parse = parse,
  bindings = {
    ["q $"] = modal.with_count(record), ["S+2 $"] = modal.with_count(play),
  },
}
