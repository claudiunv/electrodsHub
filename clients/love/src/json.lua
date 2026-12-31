-- Minimal JSON encoder/decoder for the biomonitoring LÖVE client.
-- Supports objects, arrays, strings (with escapes and \uXXXX), numbers, booleans and null.
local json = {}

local function escape_char(c)
  if c == '"' then return '\\"' end
  if c == '\\' then return '\\\\' end
  if c == '\n' then return '\\n' end
  if c == '\r' then return '\\r' end
  if c == '\t' then return '\\t' end
  return string.format('\\u%04x', string.byte(c))
end

local function encode_string(s)
  return '"' .. s:gsub('[%c"\\]', escape_char) .. '"'
end

local function is_array(t)
  local n = 0
  for k in pairs(t) do
    n = n + 1
    if type(k) ~= 'number' then return false end
  end
  return n > 0 and n == #t
end

function json.encode(v)
  local t = type(v)
  if v == nil then
    return 'null'
  elseif t == 'boolean' then
    return v and 'true' or 'false'
  elseif t == 'number' then
    if v == math.floor(v) and math.abs(v) < 1e15 then
      return string.format('%d', v)
    end
    return string.format('%.14g', v)
  elseif t == 'string' then
    return encode_string(v)
  elseif t == 'table' then
    local parts = {}
    if is_array(v) then
      for i = 1, #v do
        parts[#parts + 1] = json.encode(v[i])
      end
      return '[' .. table.concat(parts, ',') .. ']'
    end
    local keys = {}
    for k in pairs(v) do
      keys[#keys + 1] = tostring(k)
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
      parts[#parts + 1] = encode_string(k) .. ':' .. json.encode(v[k])
    end
    return '{' .. table.concat(parts, ',') .. '}'
  end
  error("json.encode: cannot encode " .. t)
end

local function fail(msg)
  error({ json_error = msg })
end

local function skip_ws(s, i)
  local _, e = s:find('[ \t\r\n]*', i)
  return (e or (i - 1)) + 1
end

local function codepoint_to_utf8(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + (cp % 0x40))
  elseif cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + (math.floor(cp / 0x40) % 0x40), 0x80 + (cp % 0x40))
  else
    return string.char(
      0xF0 + math.floor(cp / 0x40000),
      0x80 + (math.floor(cp / 0x1000) % 0x40),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40)
    )
  end
end

local function parse_string(s, i)
  -- s:sub(i, i) == '"'
  i = i + 1
  local out = {}
  while true do
    local c = s:byte(i)
    if not c then fail("unterminated string") end
    if c == 34 then
      return table.concat(out), i + 1
    elseif c == 92 then
      local n = s:sub(i + 1, i + 1)
      if n == '"' or n == '\\' or n == '/' then
        out[#out + 1] = n
        i = i + 2
      elseif n == 'b' then
        out[#out + 1] = '\b'
        i = i + 2
      elseif n == 'f' then
        out[#out + 1] = '\f'
        i = i + 2
      elseif n == 'n' then
        out[#out + 1] = '\n'
        i = i + 2
      elseif n == 'r' then
        out[#out + 1] = '\r'
        i = i + 2
      elseif n == 't' then
        out[#out + 1] = '\t'
        i = i + 2
      elseif n == 'u' then
        local hex = s:sub(i + 2, i + 5)
        local cp = tonumber(hex, 16)
        if not cp then fail("invalid \\u escape") end
        i = i + 6
        if cp >= 0xD800 and cp <= 0xDBFF and s:sub(i, i + 1) == '\\u' then
          local low = tonumber(s:sub(i + 2, i + 5), 16)
          if low and low >= 0xDC00 and low <= 0xDFFF then
            cp = 0x10000 + ((cp - 0xD800) * 0x400) + (low - 0xDC00)
            i = i + 6
          end
        end
        out[#out + 1] = codepoint_to_utf8(cp)
      else
        fail("invalid escape sequence")
      end
    else
      local j = s:find('["\\]', i)
      if not j then fail("unterminated string") end
      out[#out + 1] = s:sub(i, j - 1)
      i = j
    end
  end
end

local parse_value

local function parse_array(s, i)
  local arr = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == ']' then
    return arr, i + 1
  end
  while true do
    local v, ni = parse_value(s, i)
    arr[#arr + 1] = v
    i = skip_ws(s, ni)
    local c = s:sub(i, i)
    if c == ',' then
      i = i + 1
    elseif c == ']' then
      return arr, i + 1
    else
      fail("expected ',' or ']'")
    end
  end
end

local function parse_object(s, i)
  local obj = {}
  i = skip_ws(s, i + 1)
  if s:sub(i, i) == '}' then
    return obj, i + 1
  end
  while true do
    i = skip_ws(s, i)
    if s:sub(i, i) ~= '"' then fail("expected object key") end
    local key, ni = parse_string(s, i)
    i = skip_ws(s, ni)
    if s:sub(i, i) ~= ':' then fail("expected ':'") end
    local v, vi = parse_value(s, i + 1)
    obj[key] = v
    i = skip_ws(s, vi)
    local c = s:sub(i, i)
    if c == ',' then
      i = i + 1
    elseif c == '}' then
      return obj, i + 1
    else
      fail("expected ',' or '}'")
    end
  end
end

local function parse_number(s, i)
  local pattern = '^-?%d+%.?%d*[eE]?[+-]?%d*'
  local num = s:match(pattern, i)
  if not num or num == "" then fail("invalid number") end
  local v = tonumber(num)
  if not v then fail("invalid number") end
  return v, i + #num
end

parse_value = function(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == '"' then
    return parse_string(s, i)
  elseif c == '{' then
    return parse_object(s, i)
  elseif c == '[' then
    return parse_array(s, i)
  elseif c == 't' then
    if s:sub(i, i + 3) == 'true' then return true, i + 4 end
    fail("invalid literal")
  elseif c == 'f' then
    if s:sub(i, i + 4) == 'false' then return false, i + 5 end
    fail("invalid literal")
  elseif c == 'n' then
    if s:sub(i, i + 3) == 'null' then return nil, i + 4 end
    fail("invalid literal")
  elseif c == '-' or (c >= '0' and c <= '9') then
    return parse_number(s, i)
  end
  fail("unexpected character at position " .. i)
end

function json.decode(s)
  if type(s) ~= 'string' then
    return nil, "input is not a string"
  end
  local ok, value, next_i = pcall(parse_value, s, 1)
  if not ok then
    if type(value) == 'table' and value.json_error then
      return nil, value.json_error
    end
    return nil, tostring(value)
  end
  local tail = skip_ws(s, next_i or 1)
  if tail <= #s then
    return nil, "trailing characters at position " .. tail
  end
  return value
end

return json
