local cmdline = require "plugins.modal.defaults.modal_vi.cmdline"
local core = require "core"
local config = require "core.config"

---Keep prompt playback confined to prompts opened by the Vi preset.
local prompt = {}
local owner

---Record the final query, including edits made with the host's prompt keys.
---@param label string
---@param initial string
---@param action fun(text: string, preview?: integer[])
---@param suggest? fun(text: string): table[]
function prompt.enter(label, initial, action, suggest)
  local view = core.active_view
  local state = view.modal
  owner = view
  cmdline.start(view, label)
  local function finish(text)
    owner = nil
    local preview = cmdline.finish(text)
    if state ~= view.modal or not config.plugins.modal.enabled then return end
    if state.capture_input then state.capture_input("prompt", text) end
    if text and core.active_view == view then action(text, preview) end
  end
  core.command_view:enter(label, {
    text = initial, show_suggestions = suggest ~= nil,
    suggest = suggest, typeahead = false,
    submit = finish,
    cancel = function() finish(nil) end,
  })
end

---Submit or cancel a recorded prompt without sending keys to other views.
---@param view modal.docview
---@param text? string
---@return boolean
function prompt.replay(view, text)
  local cmd = core.command_view
  if view ~= owner or core.active_view ~= cmd then return false end
  if text then
    cmd:set_text(text)
    cmd:submit()
  else
    cmd:exit()
  end
  return true
end

return prompt
