local core = require "core"
local command = require "core.command"
local options = require "plugins.modal.defaults.modal_vi.options"
local modal = require "plugins.modal"
local translate = require "core.doc.translate"
local convert = require "plugins.modal.defaults.modal_vi.pattern"
local input = require "plugins.modal.defaults.modal_vi.prompt"
local search = require "core.doc.search"

---Marks, jump history and repeatable searches for the Vi preset.
---@class plugins.modal.vi.navigation
local navigation = {}

---@class modal.vi_locations
---@field marks table<string, integer[]>
---@field jumps integer[][]
---@field index? integer
---@field edits? integer[][]
---@field edit_index? integer
---@field insertion? integer[]

---@type table<core.doc, modal.vi_locations>
local documents = setmetatable({}, { __mode = "k" })

---Keep document-local marks shared across split views.
---@param doc core.doc
---@return modal.vi_locations
local function locations(doc)
  if not documents[doc] then
    documents[doc] = { marks = { ["'"] = { 1, 1 } }, jumps = { { 1, 1 } } }
  end
  return documents[doc]
end

---Check for saved positions before scanning inserted text.
---@param doc core.doc
---@return boolean
function navigation.tracked(doc)
  return documents[doc] ~= nil
end

---Translate saved positions using the same mapping as insertion replay.
---@param doc core.doc
---@param map function
---@param ... integer
function navigation.adjust(doc, map, ...)
  local state = documents[doc]
  if not state then return end
  for _, points in ipairs({ state.marks, state.jumps, state.edits }) do
    for _, p in pairs(points) do
      p[1], p[2] = map(p[1], p[2], ...)
    end
  end
end

---Record the insertion caret before Escape retracts it.
---@param doc core.doc
function navigation.inserted(doc)
  local l, c = doc:get_selection()
  locations(doc).marks["^"] = { l, c }
end

---Save edit positions for g; and g, and update the change marks.
---@param doc core.doc
---@param l integer
---@param c integer
function navigation.changed(doc, l, c)
  local state = locations(doc)
  local list = state.edits or {}
  state.edits = list
  if #list == 0 or list[#list][1] ~= l then
    list[#list+1] = { l, c }
    if #list > 100 then table.remove(list, 1) end
  end
  state.edit_index = nil
  state.marks["["], state.marks["]"] = { l, c }, { l, c }
end

---Return the last insertion point, retaining the insertion slot at EOL.
---@param doc core.doc
function navigation.resume(doc)
  local p = locations(doc).marks["^"]
  if p then doc:set_selection(p[1], p[2]) end
end

---Follow the document's edit list.
---@param offset integer
function navigation.edit(offset)
  local doc = core.active_view.doc
  local state = locations(doc)
  local list = state.edits
  if not list or #list == 0 then return end
  local i = state.edit_index or #list + 1
  i = math.max(1, math.min(#list, i + offset))
  state.edit_index = i
  doc:set_selection(list[i][1], list[i][2])
end

---Keep the first and last positions of an insertion or yank.
---@param doc core.doc
---@param l integer
---@param c integer
---@param last integer
---@param stop integer
function navigation.range(doc, l, c, last, stop)
  local marks = locations(doc).marks
  marks["["], marks["]"] = { l, c }, { last, stop }
end

---Find the nearest lowercase mark on the requested side of the cursor.
---@param doc core.doc
---@param line integer
---@param col integer
---@param dir integer
---@param linewise boolean
---@return integer? line
---@return integer? col
local function nearby(doc, line, col, dir, linewise)
  local l, c
  for name, p in pairs(locations(doc).marks) do
    local row, byte = p[1], p[2]
    if name:match("^%l$") and ((row - line) * dir > 0
      or row == line and (byte - col) * dir > 0)
      and (not l or (row - l) * dir < 0 or row == l and (byte - c) * dir < 0)
    then
      l, c = row, byte
    end
  end
  if l and linewise then c = doc.lines[l]:find("%S") or 1 end
  return l, c
end

---Scan for the next section, comment, method or unmatched conditional.
---@param doc core.doc
---@param line integer
---@param col integer
---@param key string
---@param count integer
---@return integer? line
---@return integer? col
function navigation.bracket(doc, line, col, key, count)
  local prefix, kind = key:sub(1, 1), key:sub(2)
  local dir = prefix == "[" and -1 or 1
  if kind == "'" or kind == "`" then
    for _ = 1, count do
      local a, b = nearby(doc, line, col, dir, kind == "'")
      if not a or not b then return end
      line, col = a, b
    end
    return line, col
  end
  local level = 0
  for l = line, dir == 1 and #doc.lines or 1, dir do
    local text, pos = doc.lines[l], nil
    if kind == "/" or kind == "m" then
      local pattern = kind == "m" and "(){"
        or dir < 0 and "()/%*" or "%*()/"
      for c in text:gmatch(pattern) do
        if l ~= line or (c - col) * dir > 0 then
          pos = tonumber(c)
          if dir > 0 then break end
        end
      end
    elseif l ~= line and kind == "#" then
      local word = text:match("^%s*#%s*(%a+)")
      if word and (word:match("^if") or word == "endif") then
        local change = word == "endif" and -dir or dir
        if level == 0 and change < 0 then pos = text:find("#")
        else level = level + change end
      elseif level == 0 and (word == "else" or word == "elif") then
        pos = text:find("#")
      end
    elseif l ~= line and kind ~= "#" then
      local brace = prefix == kind and "{" or "}"
      if text:sub(1, 1) == brace or text:match("^\f") then pos = 1 end
    end
    if pos then
      count = count - 1
      if count == 0 then return l, pos end
    end
  end
  if kind == "[" or kind == "]" then
    if dir < 0 then return 1, 1 end
    return #doc.lines, 1
  end
end

---Save the current location under a letter.
local function mark()
  local view = core.active_view
  local name = view.modal.current_command.input
  if not name or not name:match("^[a-zA-Z]$") then return end
  local l, c = view.doc:get_selection()
  locations(view.doc).marks[name] = { l, c }
end

---Save the source of a jump, discarding any abandoned forward history.
---@param doc core.doc
---@param line integer
---@param col integer
function navigation.push(doc, line, col)
  local state = locations(doc)
  local jumps = state.jumps
  state.marks["'"] = { line, col }
  if state.index then
    for i = #jumps, state.index, -1 do jumps[i] = nil end
    state.index = nil
  end
  if #jumps > 0 and jumps[#jumps][1] == line then table.remove(jumps) end
  jumps[#jumps + 1] = { line, col }
  if #jumps > 100 then table.remove(jumps, 1) end
end

---Move backwards or forwards in the current document's jump list.
---@param direction integer
---@return modal.counted_action
local function history(direction)
  local function go(count)
    local doc = core.active_view.doc
    local state = locations(doc)
    local jumps = state.jumps
    if not state.index then
      if direction > 0 or #jumps == 0 then return end
      local l, c = doc:get_selection()
      jumps[#jumps + 1] = { l, c }
      state.index = #jumps
    end
    local i = math.max(1, math.min(#jumps, state.index + direction * count))
    state.index = i
    doc:set_selection(jumps[i][1], jumps[i][2])
  end
  modal.fns[go] = direction < 0 and "Older jump" or "Newer jump"
  return modal.with_count(go)
end

---Resolve a letter or the previous jump position as a motion.
---@param view modal.docview
---@param linewise boolean
---@return integer? line
---@return integer? col
function navigation.mark(view, linewise)
  local name = view.modal.current_command.input
  if name and name:match("^[(){}]$") then
    local objects = require "plugins.modal.defaults.modal_vi.objects"
    local doc = view.doc
    local l, c = doc:get_selection()
    if name == "(" or name == ")" then
      l, c = objects.sentence(doc, l, c, 1, name == ")")
    else
      l, c = objects.boundary(doc, l, 1, name == "{" and -1 or 1)
    end
    if l and linewise then c = doc.lines[l]:find("%S") or 1 end
    return l, c
  end
  local point = locations(view.doc).marks[name == "`" and "'" or name]
  local v = view.modal.last_visual
  if v and (name == "<" or name == ">") then
    local l, c, a, b = v.line, v.col, v.anchor_line, v.anchor_col
    if a < l or a == l and b < c then l, c, a, b = a, b, l, c end
    point = name == "<" and { l, c } or { a, b }
  end
  if not point then return end
  local l, c = view.doc:sanitize_position(point[1], point[2])
  if linewise then c = view.doc.lines[l]:find("%S") or 1 end
  return l, c
end

---@class modal.vi_query
---@field preview? integer[]
---@field text string
---@field reverse boolean
---@field whole? boolean
---@field regex? boolean

---@type modal.vi_query?
local query
local native_search = true

---Open Pragtical Find and route subsequent Normal n/N to its search history.
local function find_native()
  native_search = true
  command.perform("find-replace:find")
end

---Preserve Vim search motions for operators and for Vim-initiated searches.
---@param action modal.action
---@param id string
---@return modal.counted_action
local function repeat_search(action, id)
  local function repeat_find(count)
    modal.eval_cmd(native_search and id or action, count)
  end
  modal.fns[repeat_find] = id == "find-replace:repeat-find"
    and "Next search match" or "Previous search match"
  return modal.with_count(repeat_find)
end

---Remember a word or substring search without changing the clipboard.
---@param text string
---@param reverse boolean
---@param whole boolean
function navigation.word(text, reverse, whole)
  native_search = false
  query = { text = text, reverse = reverse, whole = whole }
end

---Share the last search pattern between searches and substitutions.
---@param text string
---@param reverse boolean
function navigation.pattern(text, reverse)
  native_search = false
  if text ~= "" then
    query = { text = text, reverse = reverse, regex = true }
  elseif query then
    query.reverse = reverse
  end
end

---Resolve an empty substitute pattern against the last search.
---@param text string
---@return string?
function navigation.substitute_pattern(text)
  if text ~= "" then return convert(text) end
  if query then
    if query.regex then return query.text end
    local literal = query.text:gsub("(%p)", "\\%1")
    return query.whole and ("\\b" .. literal .. "\\b") or literal
  end
end

---Repeat the previous search, skipping the current match and wrapping once
---per occurrence. N reverses the direction without changing the query.
---@param doc core.doc
---@param l integer
---@param c integer
---@param count integer
---@param opposite boolean
---@return integer? line
---@return integer? col
function navigation.find(doc, l, c, count, opposite)
  if not query then return end
  local reverse = query.reverse ~= opposite
  doc:clear_search_selections()
  if query.preview then
    l, c = query.preview[1], query.preview[2]
    count = count - 1
  end
  for _ = 1, count do
    if not reverse then l, c = translate.next_char(doc, l, c) end
    local ok, line, col = pcall(search.find, doc, l, c, query.text, {
      wrap = true, reverse = reverse, whole_word = query.whole,
      regex = query.regex, no_case = options.insensitive(query.text),
    })
    if not ok or not line or not col then return end
    l, c = line, col
  end
  return l, c
end

---Locate a complete match, including one containing the caret.
---@param doc core.doc
---@param l integer
---@param c integer
---@param reverse boolean
---@param count integer
---@param extend? boolean Skip a match already covered by a Visual selection.
---@return modal.vi_range?
function navigation.match(doc, l, c, reverse, count, extend)
  if not query then return end
  local opts = {
    whole_word = query.whole, regex = query.regex,
    no_case = options.insensitive(query.text),
  }
  local function find(line, col)
    local ok, a, b, z, e = pcall(search.find, doc, line, col, query.text, opts)
    if ok and a and e and (a ~= z or e > b) then return a, b, z, e end
  end
  local a, b, z, e = find(l, 1)
  while a == l and e <= c do a, b, z, e = find(l, e) end
  if a == l and b <= c and e > c then
    if not extend then count = count - 1 end
    c = reverse and b or e
  end
  opts.wrap, opts.reverse = true, reverse
  for _ = 1, count do
    a, b, z, e = find(l, c)
    if not a or not b or not z or not e then return end
    if reverse then l, c = a, b else l, c = z, e end
  end
  if not a or not b or not z or not e then return end
  return { a, b, z, e, inclusive = true }
end

---Select the current match or extend an existing Visual selection.
---@param reverse boolean
---@param count integer
local function select_match(reverse, count)
  local view = core.active_view
  local doc = view.doc
  local extend = view.modal.mode == "VIS"
  local l, c, anchor, col = doc:get_selection()
  if extend then
    l, c, anchor, col = modal.selection.characters(doc, doc.last_selection)
  end
  local r = navigation.match(doc, l, c, reverse, count, extend)
  if not r then return end
  local a, b = r[1], r[2]
  local z, e = translate.previous_char(doc, r[3], r[4])
  if not z or not e then return end
  if reverse then a, b, z, e = z, e, a, b end
  if extend then a, b = anchor, col end
  modal.set_mode("VIS")
  modal.selection.set_characters(doc, 1, z, e, a, b)
end

---Read a search through the host prompt, then apply the supplied motion.
---@param reverse boolean
---@param action modal.action
---@return modal.counted_action
local function prompt(reverse, action)
  local function enter(count)
    input.enter(reverse and "?" or "/", "", function(text, preview)
      navigation.pattern(convert(text), reverse)
      if preview and query then query.preview = preview end
      modal.eval_cmd(action, count)
      if query then query.preview = nil end
    end)
  end
  modal.fns[enter] = reverse and "Search backwards" or "Search forwards"
  return modal.with_count(enter)
end

---Connect mark, jump-list and search bindings, including operator searches.
---@param maps table<string, modal.keymap>
---@param prefixes modal.operator_modes
function navigation.bind(maps, prefixes)
  modal.fns[mark] = "Set mark"
  local normal = maps.NOR
  normal["m $"] = mark
  for _, key in ipairs({ "n", "S+n" }) do
    local function apply(count) select_match(key == "S+n", count) end
    modal.fns[apply] = "Select search match"
    normal["g " .. key] = modal.with_count(apply)
    maps.VIS["g " .. key] = apply
  end
  normal["g ' $"], normal["g ` $"] = normal["' $"], normal["` $"]
  normal["C+o"], normal["C+i"] = history(-1), history(1)
  normal.tab = normal["C+i"]
  for _, mode in ipairs({ "NOR", "VIS", "VLINE", "VBLOCK" }) do
    local map = maps[mode]
    map["/"], map["S+/"] = prompt(false, map.n), prompt(true, map.n)
  end
  modal.fns[find_native] = "find-replace:find"
  normal["g /"], normal["/"] = normal["/"], modal.with_count(find_native)
  normal.n = repeat_search(normal.n, "find-replace:repeat-find")
  normal["S+n"] = repeat_search(normal["S+n"], "find-replace:previous-find")
  for operator in pairs(prefixes.NOR) do
    local action = normal[operator .. " n"]
    normal[operator .. " /"] = prompt(false, action)
    local reverse = operator .. " S+/"
    normal[reverse] = normal[reverse] or prompt(true, action)
  end
end

return navigation
