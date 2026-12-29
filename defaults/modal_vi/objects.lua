---Vi text objects and matching delimiter motions.
---@class plugins.modal.vi.objects
local objects = {}

objects.keys = {
  ["S+9"] = "(", ["S+0"] = ")", b = "(", ["S+b"] = "{",
  ["["] = "[", ["]"] = "]", ["S+["] = "{", ["S+]"] = "}",
  ["S+,"] = "<", ["S+."] = ">", ["'"] = "'", ["S+'"] = '"', ["`"] = "`",
}

local closing = { ["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">" }
local opening = {}
for left, right in pairs(closing) do opening[right] = left end

---Collect balanced string spans on a line. Ignore unmatched quote marks.
---@param text string
---@return table<integer, integer>
local function strings(text)
  local ranges = {}
  local first, escaped
  for i = 1, #text do
    local ch = text:sub(i, i)
    if ch == '"' and not escaped then
      if first then
        ranges[first] = i
        first = nil
      else
        first = i
      end
    end
    escaped = ch == "\\" and not escaped
  end
  return ranges
end

---Find an enclosing quoted span, so brackets in literals do not affect depth.
---@param ranges table<integer, integer>
---@param col integer
---@return integer?
local function quoted_at(ranges, col)
  for first, last in pairs(ranges) do
    if first < col and col < last then return first end
  end
end

---Walk over nested pairs, starting just beyond the given byte position.
---@param doc core.doc
---@param line integer
---@param col integer
---@param left string
---@param direction integer
---@param depth integer
---@return integer? line
---@return integer? col
local function scan(doc, line, col, left, direction, depth)
  local right = closing[left]
  while doc.lines[line] do
    local text = doc.lines[line]
    local quotes = strings(text)
    local inside = quoted_at(quotes, col)
    for i = col + direction, direction > 0 and #text or 1, direction do
      local ch = text:sub(i, i)
      if (ch == left or ch == right) and quoted_at(quotes, i) == inside then
        depth = depth + (ch == left and direction or -direction)
      end
      if depth == 0 then return line, i end
    end
    line = line + direction
    col = direction > 0 and 0 or #(doc.lines[line] or "") + 1
  end
end

---Jump over balanced pairs to an unmatched opening or closing delimiter.
---@param doc core.doc
---@param line integer
---@param col integer
---@param motion string
---@param count integer
---@return integer? line
---@return integer? col
function objects.unmatched(doc, line, col, motion, count)
  local ch = motion:sub(2)
  return scan(doc, line, col, opening[ch] or ch, opening[ch] and 1 or -1, count)
end

---Match the first bracket at or after the cursor on this line.
---@param doc core.doc
---@param line integer
---@param col integer
---@return integer? line
---@return integer? col
function objects.match(doc, line, col)
  local text = doc.lines[line]
  local at = text:find("[(){}%[%]]", col)
  if not at then return end
  local ch = text:sub(at, at)
  if closing[ch] then return scan(doc, line, at, ch, 1, 1) end
  return scan(doc, line, at, opening[ch], -1, 1)
end

---Select the enclosing or next unescaped quote pair on the current line.
---@param text string
---@param line integer
---@param col integer
---@param quote string
---@param around boolean
---@param count integer
---@return modal.vi_range?
local function quoted(text, line, col, quote, around, count)
  local start, escaped
  for i = 1, #text - 1 do
    local ch = text:sub(i, i)
    if not escaped and ch == quote then
      if not start then
        start = i
      elseif i < col then
        start = nil
      elseif around then
        local stop = text:match("^[ \t]*()", i + 1)
        if stop == i + 1 then
          start = text:sub(1, start - 1):match("()[ \t]*$")
        end
        return { line, start, line, stop }
      elseif count > 1 then
        return { line, start, line, i + 1 }
      else
        return { line, start + 1, line, i }
      end
    end
    escaped = not escaped and ch == "\\"
  end
end

---Find a blank line separating paragraphs, or the document boundary.
---@param doc core.doc
---@param line integer
---@param count integer
---@param direction integer
---@return integer line
---@return integer col
function objects.boundary(doc, line, count, direction)
  local lines = doc.lines
  for _ = 1, count do
    while lines[line] == "\n" do line = line + direction end
    while lines[line] and lines[line] ~= "\n" do line = line + direction end
    if line < 1 then return 1, 1 end
    if line > #lines then return #lines, #lines[#lines] end
  end
  return line, 1
end

---Select runs of blank or nonblank lines as a linewise paragraph object.
---@param doc core.doc
---@param line integer
---@param around boolean
---@param count integer
---@return modal.vi_range?
local function paragraph(doc, line, around, count)
  local lines = doc.lines
  local first, last = line, line
  local blank = lines[line]:match("^%s*$") ~= nil
  local function same(index)
    return lines[index] and (lines[index]:match("^%s*$") ~= nil) == blank
  end
  while same(first - 1) do first = first - 1 end
  for _ = 1, count do
    if not lines[last] then return end
    if around and blank then
      while same(last) do last = last + 1 end
      blank = false
    end
    while same(last) do last = last + 1 end
    blank = not blank
  end
  if around and not lines[line]:match("^%s*$") then
    if last <= #lines then
      while same(last) do last = last + 1 end
    else
      while same(first - 1) do first = first - 1 end
    end
  end
  return { first, 1, last - 1, #lines[last - 1], linewise = true }
end

---Collect sentences as half-open ranges with an optional whitespace suffix.
---@param doc core.doc
---@return modal.vi_range[]
local function sentences(doc)
  local spans = {}
  local active
  for line, text in ipairs(doc.lines) do
    local col = text:find("%S")
    if not col then active = nil end
    while col do
      if not active then
        active = { line, col }
        spans[#spans + 1] = active
      end
      local _, stop = text:find("[.!?][%]%)\"']*%s", col)
      active[3], active[4] = line, stop or #text
      if not stop then break end
      active = nil
      col = text:find("%S", stop + 1)
    end
  end
  return spans
end

---Find the index of the sentence at or before a document position.
---@param spans modal.vi_range[]
---@param line integer
---@param col integer
---@return integer
local function preceding(spans, line, col)
  for i, r in ipairs(spans) do
    if r[1] > line or r[1] == line and r[2] > col then return i - 1 end
  end
  return #spans
end

---Move to a sentence boundary in either direction.
---@param doc core.doc
---@param line integer
---@param col integer
---@param count integer
---@param forward boolean
---@return integer line
---@return integer col
function objects.sentence(doc, line, col, count, forward)
  local spans = sentences(doc)
  local i = preceding(spans, line, col)
  if not forward then
    if i > 0 and (spans[i][1] ~= line or spans[i][2] ~= col) then i = i + 1 end
    count = -count
  end
  local target = spans[i + count]
  if target then return target[1], target[2] end
  if forward then return #doc.lines, #doc.lines[#doc.lines] end
  return 1, 1
end

---Resolve an inner sentence or include its trailing gap.
---@param doc core.doc
---@param line integer
---@param col integer
---@param count integer
---@param around boolean
---@return modal.vi_range?
local function sentence_range(doc, line, col, count, around)
  local spans = sentences(doc)
  local i = math.max(1, preceding(spans, line, col))
  local first, last = spans[i], spans[i + count - 1]
  if not first or not last then return end
  local finish, stop = last[3], last[4]
  if around then
    stop = doc.lines[finish]:match("^[ \t]*()", stop) or stop
    if stop == last[4] and i > 1 and spans[i - 1][3] == first[1] then
      first[2] = spans[i - 1][4]
    end
  end
  return { first[1], first[2], finish, stop }
end

---Find the requested enclosing tag, respecting nested and self-closing tags.
---@param doc core.doc
---@param line integer
---@param col integer
---@param count integer
---@param around boolean
---@return modal.vi_range?
local function tag_range(doc, line, col, count, around)
  local stack = {}
  for l, text in ipairs(doc.lines) do
    for at, slash, name, attrs, stop in
      text:gmatch("()<(/?)([%w_:.-]+)([^<>]*)>()") do
      if slash == "/" then
        local tag = stack[#stack]
        if tag and tag.name == name then
          table.remove(stack)
          if (tag.line < line or tag.line == line and tag.start <= col)
            and (l > line or l == line and col < stop) then
            count = count - 1
            if count == 0 then
              if around then return { tag.line, tag.start, l, stop } end
              return { tag.line, tag.after, l, at }
            end
          end
        end
      elseif not attrs:match("/%s*$") then
        stack[#stack + 1] = { name = name, line = l, start = at, after = stop }
      end
    end
  end
end

---Find the requested inner or surrounding range, counting outwards.
---@param doc core.doc
---@param line integer
---@param col integer
---@param key string
---@param count integer
---@return modal.vi_range?
function objects.range(doc, line, col, key, count)
  local around, ch = key:sub(1, 1) == "a", key:sub(2)
  if ch == "s" then return sentence_range(doc, line, col, count, around) end
  if ch == "t" then return tag_range(doc, line, col, count, around) end
  if ch == "p" then return paragraph(doc, line, around, count) end
  local left = opening[ch] or ch
  if not closing[left] then
    return quoted(doc.lines[line], line, col, ch, around, count)
  end
  if doc.lines[line]:sub(col, col) == left then col = col + 1 end
  local l, c = scan(doc, line, col, left, -1, count)
  if not l and count == 1 then
    -- With no enclosing pair, Vim seeks the next opening delimiter.
    for row = line, #doc.lines do
      local at = doc.lines[row]:find(left, row == line and col or 1, true)
      if at then l, c = row, at break end
    end
  end
  if not l or not c then return end
  local last, stop = scan(doc, l, c, left, 1, 1)
  if not last or not stop then return end
  if around then return { l, c, last, stop + 1 } end
  if last > l + 1 and c + 1 == #doc.lines[l]
    and not doc.lines[last]:sub(1, stop - 1):find("%S") then
    -- Keep both delimiter lines intact when the contents occupy whole lines.
    return { l + 1, 1, last - 1, #doc.lines[last - 1], linewise = true }
  end
  return { l, c + 1, last, stop }
end

return objects
