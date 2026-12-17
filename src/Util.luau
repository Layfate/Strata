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
