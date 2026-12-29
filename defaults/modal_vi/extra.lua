local core = require "core"
local modal = require "plugins.modal"
local motion = require "plugins.modal.motion"
local files = require "plugins.modal.defaults.modal_vi.files"
local changes = require "plugins.modal.defaults.modal_vi.changes"
local register = require "plugins.modal.defaults.modal_vi.register"
local navigation = require "plugins.modal.defaults.modal_vi.navigation"
local ex = require "plugins.modal.defaults.modal_vi.ex"

---Report the character at the caret as code points or UTF-8 bytes.
---@param bytes boolean
---@return function
local function character(bytes)
  return function()
    local doc = core.active_view.doc
    local l, c = doc:get_selection()
    local ch = motion.char(doc, l, c)
    if not ch or ch == "" then return modal.notify("NUL") end
    if bytes then
      local hex = {}
      for i = 1, #ch do hex[i] = ("%02x"):format(ch:byte(i)) end
      modal.notify(table.concat(hex, " "))
    else
      local n = ch:ucodepoint(1, 1)
      modal.notify(("<%s> %d, Hex %04x, Octal %o"):format(ch, n, n, n))
    end
  end
end

---Report file position or document statistics without moving the cursor.
---@param stats boolean
---@return function
local function info(stats)
  return function()
    local doc = core.active_view.doc
    local l, c = doc:get_selection()
    if stats then
      local text = table.concat(doc.lines)
      local _, words = text:gsub("%S+", "")
      modal.notify(("%d lines, %d words, %d bytes"):format(
        #doc.lines, words, #text))
    else
      modal.notify(("%s  %d/%d  col %d"):format(
        doc.filename or "[No Name]", l, #doc.lines, c))
    end
  end
end

---Bind shortcuts shared by Normal and the three Visual modes.
---@param maps table<string,modal.keymap>
---@param prefixes table<string,string>
return function(maps, prefixes)
  local normal = maps.NOR
  for _, mode in ipairs({ "NOR", "VIS", "VLINE", "VBLOCK" }) do
    local map = maps[mode]
    for key, target in pairs({
      ["C+h"]="h", ["C+j"]="j", ["C+m"]="return", ["C+n"]="j",
      ["C+p"]="k", ["S+return"]="C+f", ["S+down"]="C+f", ["S+up"]="C+b",
      ["C+home"]="g g", ["C+end"]="S+g", ["C+left"]="b", ["C+right"]="w",
      ["S+left"]="b", ["S+right"]="w", home="0", ["end"]="S+4",
      ["g up"]="g k", ["g down"]="g j",
    }) do map[key] = map[target] end
    map["C+\\ C+n"] = map.escape
    if mode ~= "NOR" then map["C+c"] = map.escape end
    map.f1, map.help = "modal:help", "modal:help"
    map["S+k"] = "lsp:show-symbol-info"
    map["C+]"] = "lsp:goto-definition"
    if mode ~= "NOR" then
      map["g w"], map["z y"] = map["g q"], map.y
    end
  end
  local function add(key, label, fn)
    normal[key], modal.fns[fn] = fn, label
  end
  normal["g d"], normal["g S+d"] = normal["C+]"], normal["C+]"]
  normal["g ]"], normal["g C+]"] = normal["C+]"], normal["C+]"]
  normal["C+S+6"], normal["C+tab"] = normal["g tab"], normal["g tab"]
  normal["S+kpplus"], normal["S+kpminus"] = normal["C+f"], normal["C+b"]
  normal["C+S+j"] = normal["C+f"]
  normal.insert, normal.undo = normal.i, normal.u
  normal["g S+="], normal["g -"] = normal["C+r"], normal.u
  normal["g S+,"] = "core:open-log"
  add("g a", "Character code", character(false))
  add("g 8", "Character bytes", character(true))
  add("C+g", "File position", info(false))
  add("g C+g", "Document statistics", info(true))
  add("g s", "Pause", modal.with_count(function(seconds)
    local view = core.active_view
    local cmd = view.modal.current_command
    modal.notify("Sleeping")
    core.add_thread(function()
      coroutine.yield(seconds)
      if core.active_view == view and view.modal
        and view.modal.current_command == cmd then modal.notify("Awake") end
    end)
  end))
  add("C+l", "Redraw", function() core.redraw = true end)
  add("S+z S+z", "Save if changed and close", function()
    files.execute(core.active_view, "exit", "", false)
  end)
  add("S+z S+q", "Close without saving", function()
    files.execute(core.active_view, "quit", "", true)
  end)
  add("S+u", "Undo changes on this line", changes.restore_line)
  add("S+2 S+;", "Repeat Ex command", ex.repeat_ex)
  add("g ;", "Older change", function() navigation.edit(-1) end)
  add("g ,", "Newer change", function() navigation.edit(1) end)
  add("g o", "Go to byte", modal.with_count(function(n)
    local doc = core.active_view.doc
    local l, c = doc:position_offset(1, 1, n - 1)
    while c > 1 and (doc.lines[l]:byte(c) or 0) >= 128
      and doc.lines[l]:byte(c) < 192 do c = c - 1 end
    doc:set_selection(l, c)
  end))
  add("g S+i", "Insert in column one", changes.track({
    "doc:move-to-start-of-line", modal.go_to_mode("INS")
  }, "insert"))
  add("g i", "Resume insertion", changes.track(function()
    navigation.resume(core.active_view.doc)
    modal.set_mode("INS")
  end, "insert"))
  for _, key in ipairs({ "g", "[", "]", "z" }) do
    for _, p in ipairs({ "p", "S+p" }) do
      local before = key == "[" or key ~= "]" and p == "S+p"
      add(key .. " " .. p, "Put register", changes.track(
        modal.with_count(function(count)
          local adjust = key == "[" or key == "]"
          register.put(before, count, key == "g", adjust, key == "z")
        end)))
    end
  end
  prefixes["z y"] = "Yank without padding"
  prefixes["g w"] = "Format and keep cursor"
  local formats = {}
  for key, action in pairs(normal) do
    if key:sub(1, 2) == "y " then formats["z " .. key] = action end
    if key:sub(1, 4) == "g q " then
      local suffix = key:sub(5):gsub("q$", "w")
      local function format(count)
        local doc = core.active_view.doc
        local l, c = doc:get_selection()
        modal.eval_cmd(action, count)
        doc:set_selection(l, c)
      end
      modal.fns[format] = "Format and keep cursor"
      formats["g w " .. suffix] = modal.with_count(format)
    end
  end
  for key, fn in pairs(formats) do normal[key] = fn end
end
