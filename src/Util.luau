--!strict
-- Internal helpers shared by Strata's modules. Not part of the public API.

local Util = {}

local IDENTIFIER = "^[%a_][%w_]*$"

-- Appends a struct or map key to a path: `stats.coins`, `pets["Mr. Fluff"]`.
function Util.keyPath(path: string, key: any): string
	if type(key) == "string" and string.find(key, IDENTIFIER) then
		return if path == "" then key else path .. "." .. key
	end
	local shown = if type(key) == "string" then string.format("%q", key) else tostring(key)
	return path .. "[" .. shown .. "]"
end

-- Appends an array index to a path: `items[3]`.
function Util.indexPath(path: string, index: number): string
	return path .. "[" .. tostring(index) .. "]"
end

-- Formats an error found at `path`.
function Util.fail(path: string, message: string): string
	return (if path == "" then "(root)" else path) .. ": " .. message
end

-- A short description of a value for error messages: `number 1.5`, `string "abc"`, `table`.
function Util.describe(value: any): string
	local kind = typeof(value)
	if kind == "string" then
		local text = value :: string
		if #text > 24 then
			text = string.sub(text, 1, 21) .. "..."
		end
		return "string " .. string.format("%q", text)
	elseif kind == "number" or kind == "boolean" then
		return kind .. " " .. tostring(value)
	end
	return kind
end

function Util.isFinite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

-- Copies plain tables deeply. Errors on a cycle, since a cyclic table can't be
-- stored in a DataStore anyway.
function Util.deepCopy(value: any, seen: { [any]: boolean? }?): any
	if type(value) ~= "table" then
		return value
	end
	local visiting = seen or {}
	if visiting[value] then
		error("table contains a cycle", 0)
	end
	visiting[value] = true
	local copy = {}
	for key, child in value do
		copy[Util.deepCopy(key, visiting)] = Util.deepCopy(child, visiting)
	end
	visiting[value] = nil
	return copy
end

-- Returns the length of `value` if it is a sequential array (keys 1..n with
-- no holes), otherwise nil. An empty table counts as an empty array.
function Util.arrayLength(value: { [any]: any }): number?
	local count = 0
	for key in value do
		if type(key) ~= "number" then
			return nil
		end
		count += 1
	end
	if count ~= #value then
		return nil
	end
	return count
end

-- Checks that `key` can be a dictionary key in a DataStore: a valid UTF-8
-- string. `path` is the table's. Returns an error message or nil.
function Util.checkKey(key: any, path: string): string?
	if type(key) ~= "string" then
		return Util.fail(
			path,
			"tables must be arrays or have only string keys to be stored, found key " .. Util.describe(key)
		)
	end
	if utf8.len(key) == nil then
		return Util.fail(path, "keys must be valid UTF-8 to be stored, found key " .. Util.describe(key))
	end
	return nil
end

-- Checks that `value` can be stored in a DataStore: finite numbers, valid
-- UTF-8 strings, booleans, and tables that are either sequential arrays or
-- string-keyed dictionaries, with no cycles. Returns an error message or nil.
function Util.checkStorable(value: any, path: string, seen: { [any]: boolean? }?): string?
	local kind = type(value)
	if kind == "nil" or kind == "boolean" then
		return nil
	elseif kind == "number" then
		if not Util.isFinite(value) then
			return Util.fail(path, "numbers must be finite to be stored, got " .. tostring(value))
		end
		return nil
	elseif kind == "string" then
		if utf8.len(value) == nil then
			return Util.fail(path, "strings must be valid UTF-8 to be stored")
		end
		return nil
	elseif kind == "table" then
		local visiting = seen or {}
		if visiting[value] then
			return Util.fail(path, "table contains a cycle")
		end
		visiting[value] = true
		local length = Util.arrayLength(value)
		if length ~= nil then
			for index = 1, length do
				local err = Util.checkStorable(value[index], Util.indexPath(path, index), visiting)
				if err then
					return err
				end
			end
		else
			for key, child in value do
				local err = Util.checkKey(key, path) or Util.checkStorable(child, Util.keyPath(path, key), visiting)
				if err then
					return err
				end
			end
		end
		visiting[value] = nil
		return nil
	end
	return Util.fail(path, typeof(value) .. " can't be stored in a DataStore")
end

-- Characters JSON escapes as two characters (\" \\ \b \f \n \r \t), and the
-- other control characters, which it escapes as six (\u001f).
local SHORT_ESCAPES = '["\\\b\f\n\r\t]'
local LONG_ESCAPES = "[\0-\7\11\14-\31]"

local function stringSize(text: string): number
	-- Most strings need no escapes: one scan, no counting.
	if not string.find(text, '[%c"\\]') then
		return #text + 2
	end
	local _, short = string.gsub(text, SHORT_ESCAPES, "")
	local _, long = string.gsub(text, LONG_ESCAPES, "")
	return #text + 2 + short + long * 5
end

local function numberSize(value: number): number
	if value == 0 and 1 / value < 0 then
		return 4 -- -0, which encoders write as "-0.0" or "-0"
	end
	if value % 1 == 0 and math.abs(value) < 1e21 then
		-- tostring writes integers this small without an exponent.
		return if math.abs(value) < 1e15 then #tostring(value) else #string.format("%.0f", value)
	end
	return #tostring(value)
end

-- An estimate, in bytes, of `value` encoded as JSON, the way a DataStore
-- stores it. Strings count their UTF-8 bytes, so the estimate errs on the
-- large side. `value` must be storable; anything else errors.
function Util.encodedSize(value: any, seen: { [any]: boolean? }?): number
	local kind = type(value)
	if kind == "nil" then
		return 4 -- null
	elseif kind == "boolean" then
		return if value then 4 else 5
	elseif kind == "number" then
		return numberSize(value)
	elseif kind == "string" then
		return stringSize(value)
	elseif kind == "table" then
		local visiting = seen or {}
		if visiting[value] then
			error("table contains a cycle", 0)
		end
		visiting[value] = true
		local size = 2 -- the brackets
		local count = 0
		local length = Util.arrayLength(value)
		if length ~= nil then
			for index = 1, length do
				size += Util.encodedSize(value[index], visiting)
			end
			count = length
		else
			for key, child in value do
				size += stringSize(tostring(key)) + 1 + Util.encodedSize(child, visiting)
				count += 1
			end
		end
		visiting[value] = nil
		if count > 1 then
			size += count - 1 -- the commas
		end
		return size
	end
	error(typeof(value) .. " can't be stored in a DataStore", 0)
end

-- The first difference between `actual` and `expected`, as a message naming
-- its path, or nil when they're equal. Tables are compared deeply, anything
-- else with ==. At the top level, `ignoreKey` is skipped unless `expected`
-- has it.
function Util.diff(actual: any, expected: any, path: string, ignoreKey: string?): string?
	if rawequal(actual, expected) then
		return nil
	end
	if type(actual) ~= "table" or type(expected) ~= "table" then
		if actual == expected or (actual ~= actual and expected ~= expected) then
			return nil
		end
		return Util.fail(path, "expected " .. Util.describe(expected) .. ", got " .. Util.describe(actual))
	end
	local skip = if ignoreKey ~= nil and expected[ignoreKey] == nil then ignoreKey else nil
	local keys = {}
	for key in expected do
		table.insert(keys, key)
	end
	for key in actual do
		if expected[key] == nil and key ~= skip then
			table.insert(keys, key)
		end
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	for _, key in keys do
		local childPath = if type(key) == "number" then Util.indexPath(path, key) else Util.keyPath(path, key)
		if expected[key] == nil then
			return Util.fail(childPath, "unexpected " .. Util.describe(actual[key]))
		end
		local err = Util.diff(actual[key], expected[key], childPath, nil)
		if err then
			return err
		end
	end
	return nil
end

-- Sorted keys, so error messages and iteration are deterministic.
function Util.sortedKeys(shape: { [string]: any }): { string }
	local keys = {}
	for key in shape do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

return Util
