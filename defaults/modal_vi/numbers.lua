local core = require "core"
local modal = require "plugins.modal"
local changes = require "plugins.modal.defaults.modal_vi.changes"

---Add a signed count without rounding long literals through Lua doubles.
---Nondecimal Vim numbers wrap as unsigned 64-bit integers.
---@param digits string
---@param radix integer
---@param delta integer
---@return string
local function add(digits, radix, delta)
  local alphabet = digits:find("%u")
    and "0123456789ABCDEF" or "0123456789abcdef"
  local max = ({ [2] = 64, [8] = 22, [16] = 16 })[radix]
  local result = {}
  local i = #digits
  while i > 0 or delta ~= 0 do
    local digit = i > 0 and tonumber(digits:sub(i, i), radix) or 0
    if radix == 10 and i <= 0 and delta < 0 then
      -- A small positive operand crossed zero during subtraction.
      local value = tonumber(table.concat(result):reverse()) or 0
      return "-" .. ("%.0f"):format(-delta * 10 ^ #result - value)
    end
    local value = digit + delta
    local index = value % radix + 1
    if radix == 8 and #result == 21 then index = value % 2 + 1 end
    result[#result + 1] = alphabet:sub(index, index)
    if #result == max then break end
    delta, i = math.floor(value / radix), i - 1
  end
  local text = table.concat(result):reverse()
  if digits:sub(1, 1) ~= "0" then text = text:gsub("^0+", "") end
  return text ~= "" and text or "0"
end

---Locate the first number under or following the cursor, within a byte range.
---@param text string
---@param first integer
---@param last integer Exclusive end.
---@param cursor integer
---@param delta integer
---@return integer? start
---@return integer? stop
---@return string? replacement
local function number(text, first, last, cursor, delta)
  text = text:sub(1, last - 1)
  while first <= #text do
    local start = text:find("%d", first)
    if not start then return end
    local digits = text:match("^0[xX]%x+", start)
      or text:match("^0[bB][01]+", start) or text:match("^%d+", start)
    local stop = start + #digits
    if stop > cursor then
      local radix, prefix = 10, ""
      if digits:match("^0[xX]") or digits:match("^0[bB]") then
        radix = digits:sub(2, 2):lower() == "x" and 16 or 2
        prefix, digits = digits:sub(1, 2), digits:sub(3)
      elseif digits:match("^0[0-7]+$") then
        radix, prefix, digits = 8, "0", digits:sub(2)
      elseif start > first and text:sub(start - 1, start - 1) == "-" then
        start, prefix, delta = start - 1, "-", -delta
      end
      local value = add(digits, radix, delta)
      if prefix == "-" then
        if value == "0" then prefix = ""
        elseif value:sub(1, 1) == "-" then
          prefix, value = "", value:sub(2)
        end
      end
      return start, stop, prefix .. value
    end
    first = stop
  end
end

---Change the first eligible number on each selected line.
---@param sign integer
---@param progressive? boolean Increase the step after each changed line.
---@return modal.counted_action
local function binding(sign, progressive)
  ---Compute replacements before applying them in reverse document order.
  ---@param count integer
  local function change(count)
    local view = core.active_view
    local doc, edits = view.doc, {}
    local visual = view.modal.mode ~= "NOR"
    local delta = count * sign
    local top, left = doc:get_selection(true)
    for idx, l, c, a, b in doc:get_selections(true) do
      if not visual then a, b = l, #doc.lines[l] end
      for line = l, a do
        local first = visual and line == l and c or 1
        local last = line == a and b or #doc.lines[line]
        local start, stop, value = number(doc.lines[line], first, last,
          visual and first or c, delta)
        if start then
          edits[#edits + 1] = { idx, line, start, stop, value }
          if progressive then delta = delta + count * sign end
        end
      end
    end
    if visual then
      modal.selection.release(view)
      modal.set_mode("NOR")
      doc:set_selection(top, left)
    end
    doc.undo_stack.force_group = true
    for i = #edits, 1, -1 do
      local idx, line, start, stop, value = table.unpack(edits[i])
      doc:remove(line, start, line, stop)
      doc:insert(line, start, value)
      if not visual then doc:set_selections(idx, line, start + #value - 1) end
    end
    doc:merge_cursors()
  end
  modal.fns[change] = (sign > 0 and "Increment" or "Decrement")
    .. (progressive and " successive numbers" or " number")
  return changes.track(modal.with_count(change))
end

return binding
