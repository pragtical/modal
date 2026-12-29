---Translate the common Vim search atoms shared by /, ? and :substitute.
---Pragtical compiles the result with PCRE2. Keep bracket expressions intact.
local atoms = {
  ["<"] = [[(?<!\w)(?=\w)]], [">"] = [[(?<=\w)(?!\w)]],
  a = "[A-Za-z]", A = "[^A-Za-z]", h = "[A-Za-z_]", H = "[^A-Za-z_]",
  l = "[a-z]", L = "[^a-z]", u = "[A-Z]", U = "[^A-Z]",
  x = "[A-Fa-f0-9]", X = "[^A-Fa-f0-9]", o = "[0-7]", O = "[^0-7]",
  k = [[\w]], K = "[A-Za-z_]",
}

---Escape a literal character that has special meaning to PCRE.
---@param ch string
---@return string
local function literal(ch)
  if ch:find("[%^%$%(%)%%%.%[%]%*%+%-%?{}|\\]") then return "\\" .. ch end
  return ch
end

---Convert the default magic level and the inline switches v, V, m and M.
---@param text string
---@return string
local function convert(text)
  local output, level, case, class = {}, "m", "", false
  local i = 1
  while i <= #text do
    local ch = text:sub(i, i)
    local escaped = ch == "\\" and i < #text
    if escaped then
      i = i + 1
      ch = text:sub(i, i)
    end
    local value = ch
    if class then
      if escaped then value = "\\" .. ch
      elseif ch == "]" then class = false end
    elseif escaped and ch:find("[vVmM]") then
      level, value = ch, ""
    elseif escaped and (ch == "c" or ch == "C") then
      case, value = ch == "c" and "(?i)" or "(?-i)", ""
    elseif (ch == "<" or ch == ">") and escaped ~= (level == "v") then
      value = atoms[ch]
    elseif ch == "\\" then
      value = "\\\\"
    elseif escaped and ch:find("%w") then
      value = atoms[ch] or ("\\" .. ch)
    elseif escaped and ch == "=" and level ~= "v" then
      value = "?"
    else
      local magic = level == "v"
        or level ~= "V" and ch:find("[%^%$]") ~= nil
        or level == "m" and ch:find("[.*%[]") ~= nil
      if ch == "[" and magic ~= escaped then
        class = true
      elseif ch == "}" and not escaped and level ~= "V" then
        value = ch
      elseif magic == escaped then
        value = literal(ch)
      end
    end
    output[#output + 1] = value
    i = i + 1
  end
  return case .. table.concat(output)
end

return convert
