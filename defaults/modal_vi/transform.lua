local core = require "core"
local modal = require "plugins.modal"
local changes = require "plugins.modal.defaults.modal_vi.changes"
local block = require "plugins.modal.block"
local common = require "core.common"
local translate = require "core.doc.translate"

---Vi operators which leave the clipboard unchanged.
---@class plugins.modal.vi.transform
local transform = {}

---Toggle Unicode case without splitting combining character sequences.
---@param text string
---@return string
local function swap(text)
  local result = {}
  for ch in common.utf8_graphemes(text) do
    local lower = ch:ulower()
    result[#result + 1] = lower == ch and ch:uupper() or lower
  end
  return table.concat(result)
end

---Rotate ASCII letters, keeping punctuation and UTF-8 sequences intact.
---@param text string
---@return string
local function rot13(text)
  return (text:gsub("[a-zA-Z]", function(letter)
    local byte = letter:byte()
    local first = byte < 97 and 65 or 97
    return string.char(first + (byte - first + 13) % 26)
  end))
end

---Infer indentation from the preceding nonblank line and brace depth.
---@param doc core.doc
---@param first integer
---@param last integer
local function reindent(doc, first, last)
  local kind, size = doc:get_indent_info()
  local previous = first - 1
  while previous > 0 and not doc.lines[previous]:find("%S") do
    previous = previous - 1
  end
  local width = 0
  if previous > 0 then
    width = block.cells(doc, previous, doc.lines[previous]:find("%S") or 1)
  end
  for l = first, last do
    local line = doc.lines[l]
    local start = line:find("%S")
    local indent = ""
    if start then
      if previous > 0 and doc.lines[previous]:match("{%s*$") then
        width = width + size
      end
      if line:sub(start, start) == "}" then
        width = math.max(0, width - size)
      end
      indent = kind == "hard" and ("\t"):rep(math.floor(width / size))
        .. (" "):rep(width % size) or (" "):rep(width)
      previous = l
    end
    start = start or #line
    if line:sub(1, start - 1) ~= indent then
      doc:remove(l, 1, l, start)
      doc:insert(l, 1, indent)
    end
  end
end

---Reflow nonblank paragraphs to Vim's default 79-column format width.
---@param doc core.doc
---@param first integer
---@param last integer
---@return integer last_line
local function format(doc, first, last)
  local rows, row, indent = {}, nil, nil
  for l = first, last do
    local line = doc.lines[l]
    if not line:find("%S") then
      if row then rows[#rows + 1], row = row, nil end
      rows[#rows + 1] = ""
    else
      if not row then indent = line:match("^[ \t]*") end
      local first_word = true
      for gap, word in line:gmatch("([ \t]*)(%S+)") do
        if not row then
          row = indent .. word
        else
          local space = first_word
            and (row:match("[.!?]$") and "  " or " ") or gap
          local candidate = row .. space .. word
          if utf8extra.width(candidate) > 79 then
            rows[#rows + 1] = row
            row = indent .. word
          else
            row = candidate
          end
        end
        first_word = false
      end
    end
  end
  if row then rows[#rows + 1] = row end
  local text = table.concat(rows, "\n")
  if text ~= doc:get_text(first, 1, last, #doc.lines[last]) then
    doc:remove(first, 1, last, #doc.lines[last])
    doc:insert(first, 1, text)
  end
  return first + #rows - 1
end

local convert = {
  ["g?"] = rot13,
  gu = string.ulower, gU = string.uupper, ["g~"] = swap, ["~"] = swap,
}

---Change case in one range, preserving line breaks and register contents.
---@param doc core.doc
---@param op string
---@param r modal.vi_range
---@return string replacement
function transform.case(doc, op, r)
  local old = doc:get_text(r[1], r[2], r[3], r[4])
  local text = convert[op](old)
  if text ~= old then
    doc:remove(r[1], r[2], r[3], r[4])
    doc:insert(r[1], r[2], text)
  end
  return text
end

---Shift a range by whole indentation units, preserving partial indents.
---@param doc core.doc
---@param op string
---@param first integer
---@param last integer
---@param count integer
function transform.shift(doc, op, first, last, count)
  local kind, size = doc:get_indent_info()
  for line = first, last do
    local text = doc.lines[line]
    if #text > 1 then
      local indent = text:match("^[ \t]*")
      local cells = 0
      for ch in indent:gmatch(".") do
        cells = cells + (ch == "\t" and size - cells % size or 1)
      end
      cells = math.max(0, cells + (op == ">" and count or -count) * size)
      local new = kind == "hard"
        and ("\t"):rep(math.floor(cells / size)) .. (" "):rep(cells % size)
        or (" "):rep(cells)
      if new ~= indent then
        doc:remove(line, 1, line, #indent + 1)
        doc:insert(line, 1, new)
      end
    end
  end
end

---Apply case or indentation changes to sorted, disjoint ranges.
---@param doc core.doc
---@param op string
---@param ranges modal.vi_range[]
function transform.apply(doc, op, ranges)
  doc.undo_stack.force_group = true
  local limit = #doc.lines
  for i = #ranges, 1, -1 do
    local r = ranges[i]
    local l, c = r[1], r[2]
    if op == "gq" then
      l = format(doc, l, r[3])
      c = doc.lines[l]:find("%S") or 1
    elseif op == "=" then
      reindent(doc, l, r[3])
      c = doc.lines[l]:find("%S") or 1
    elseif op == ">" or op == "<" then
      transform.shift(doc, op, l, math.min(limit, r[3]), r.levels or 1)
      limit = l - 1
      c = doc.lines[l]:find("%S") or 1
    else
      local text = transform.case(doc, op, r)
      if op == "~" then
        c = c + #text
        if c >= #doc.lines[l] and c > 1 then
          l, c = translate.previous_char(doc, l, c)
        end
      elseif r.linewise then
        c = r.yank_col or 1
      end
    end
    if i == #ranges then doc:set_selection(l, c)
    else doc:add_selection(l, c) end
  end
  doc:merge_cursors()
end

---Build a join command with Vim spacing or a literal newline removal.
---@param raw boolean
---@return modal.counted_action
function transform.join(raw)
  ---Join the requested number of lines, leaving the cursor at the last join.
  ---@param count integer
  local function join(count)
    local doc = core.active_view.doc
    count = math.max(2, count)
    doc.undo_stack.force_group = true
    for idx, line in doc:get_selections(false, true) do
      if line + count - 1 <= #doc.lines then
        local col
        for _ = 2, count do
          local first, next_line = doc.lines[line], doc.lines[line + 1]
          col = #first
          local start = raw and 1 or next_line:find("%S") or #next_line
          local space = ""
          if not raw and col > 1 and start < #next_line
            and next_line:sub(start, start) ~= ")" then
            if first:match("[.!?] ?\n$") then
              space = first:sub(-2, -2) == " " and " " or "  "
            elseif not first:match("%s\n$") then
              space = " "
            end
          end
          doc:remove(line, col, line + 1, start)
          doc:insert(line, col, space)
        end
        if col > 1 and col == #doc.lines[line] then
          col = select(2, translate.previous_char(doc, line, col))
        end
        doc:set_selections(idx, line, col)
      end
    end
  end
  modal.fns[join] = raw and "Join without spaces" or "Join lines"
  modal.with_count(join)
  ---Use the Visual selection's line span in place of a numeric prefix.
  ---@param count integer
  local function perform(count)
    local view = core.active_view
    if view.modal.mode ~= "NOR" then
      modal.selection.release(view)
      local l, c, a = view.doc:get_selection(true)
      view.doc:set_selection(l, c)
      count = a - l + 1
      modal.set_mode("NOR")
    end
    changes.perform(join, count)
  end
  modal.fns[perform] = modal.fns[join]
  return modal.with_count(perform)
end

return transform
