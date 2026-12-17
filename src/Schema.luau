--!strict
--[=[
	Schema builders. Every builder returns a Schema<T>:

	  schema:check(value)      -> (ok, err?)  err names the path: "pets[2].name: ..."
	  schema:assert(value)     -> value       errors instead of returning false
	  schema:default()         -> T           a fresh default value every call
	  schema:reconcile(value)  -> T           fills missing fields with defaults
	  schema.Type                             type-only: `typeof(schema.Type)` is T

	Checks are DataStore-aware: numbers must be finite, strings valid UTF-8,
	and tables arrays or string-keyed dictionaries.
]=]

local Util = require("./Util")

export type Schema<T> = {
	--- Type-only. Always nil at runtime; use `typeof(schema.Type)`.
	Type: T,
	kind: string,
	check: (self: any, value: unknown) -> (boolean, string?),
	assert: (self: any, value: unknown) -> T,
	default: (self: any) -> T,
	reconcile: (self: any, value: unknown) -> T,
}

--- Returns `true` to accept the value, or `false` and a reason to reject it.
export type Validator<T> = (value: T) -> (boolean, string?)

export type NumberOptions = {
	min: number?,
	max: number?,
	default: number?,
	validate: Validator<number>?,
}

export type StringOptions = {
	--- In characters (UTF-8 code points), not bytes.
	minLength: number?,
	maxLength: number?,
	--- A Luau string pattern the whole value must match, e.g. "^%w+$".
	pattern: string?,
	default: string?,
	validate: Validator<string>?,
}

export type BooleanOptions = {
	default: boolean?,
}

export type EnumOptions<T> = {
	--- Defaults to the first value.
	default: T?,
}

export type ArrayOptions<T> = {
	minItems: number?,
	maxItems: number?,
	default: { T }?,
	validate: Validator<{ T }>?,
}

export type MapOptions<K, V> = {
	maxEntries: number?,
	default: { [K]: V }?,
	validate: Validator<{ [K]: V }>?,
}

export type StructOptions = {
	--- What to do with fields the schema doesn't declare:
	---   "keep"   (default) allow them if they're storable, and leave them alone
	---   "strip"  remove them in reconcile (and so on load)
	---   "reject" fail the check
	extra: ("keep" | "strip" | "reject")?,
	validate: Validator<any>?,
}

-- Type functions need Luau's new type solver; with the old one the inferred
-- types are unknown. The composite builders are generic over the schema
-- itself (not Schema<T>) because a generic T can't be inferred through a
-- type function's result.

-- Maps `Schema<T>` to `T`.
-- selene: allow(undefined_variable)
type function TypeOf(schema: type): type
	if schema:is("table") then
		local inner = schema:readproperty(types.singleton("Type"))
		if inner then
			return inner
		end
	end
	return types.unknown
end

-- Maps `{ coins: Schema<number>, name: Schema<string> }` to `{ coins: number, name: string }`.
-- selene: allow(undefined_variable)
type function StructOf(shape: type): type
	local out = types.newtable()
	for key, prop in shape:properties() do
		local schema = prop.read
		if schema and schema:is("table") then
			local inner = schema:readproperty(types.singleton("Type"))
			if inner then
				out:setproperty(key, inner)
			end
		end
	end
	return out
end

type Node = {
	kind: string,
	_check: (value: any, path: string, ignoreKey: string?) -> string?,
	_default: () -> any,
	_reconcile: (value: any) -> any,
	_stringKeys: boolean?,
}

local PREFIX = "[Strata] "

local Methods = {}

function Methods.check(self: Node, value: unknown): (boolean, string?)
	local err = self._check(value, "", nil)
	if err then
		return false, err
	end
	return true, nil
end

function Methods.assert(self: Node, value: unknown): any
	local err = self._check(value, "", nil)
	if err then
		error(PREFIX .. err, 2)
	end
	return value
end

function Methods.default(self: Node): any
	return self._default()
end

function Methods.reconcile(self: Node, value: unknown): any
	return self._reconcile(value)
end

local SchemaMeta = {
	__index = Methods,
	__tostring = function(self: Node)
		return "Strata." .. self.kind
	end,
}

local function isSchema(value: any): boolean
	return type(value) == "table" and getmetatable(value) == SchemaMeta
end

local function runValidate(validate: Validator<any>?, value: any, path: string): string?
	if validate == nil then
		return nil
	end
	-- A validator that errors fails the value: a check reports, it never throws.
	local ran, ok, reason = pcall(validate, value)
	if not ran then
		return Util.fail(path, "validate errored: " .. tostring(ok))
	end
	if ok then
		return nil
	end
	return Util.fail(path, reason or "failed validation")
end

local function defaultReconcile(default: () -> any): (any) -> any
	return function(value)
		if value == nil then
			return default()
		end
		return value
	end
end

local function constant(value: any): () -> any
	if type(value) == "table" then
		return function()
			return Util.deepCopy(value)
		end
	end
	return function()
		return value
	end
end

local function optionType(name: string, opts: { [string]: any }, key: string, expected: string)
	local value = opts[key]
	if value ~= nil and type(value) ~= expected then
		error(PREFIX .. ("%s: option '%s' must be a %s"):format(name, key, expected), 3)
	end
end

-- Builds a schema and checks its default against itself, so a bad default
-- fails when the schema is defined instead of when a player joins.
local function make(name: string, node: Node): any
	local schema = setmetatable(node :: any, SchemaMeta)
	local err = node._check(node._default(), "", nil)
	if err then
		error(PREFIX .. ("%s: the default value fails the schema (%s); pass a valid `default`"):format(name, err), 3)
	end
	return schema
end

local function numberSchema(name: string, opts: NumberOptions?, integer: boolean): any
	local options: { [string]: any } = (opts or {}) :: any
	optionType(name, options, "min", "number")
	optionType(name, options, "max", "number")
	optionType(name, options, "default", "number")
	optionType(name, options, "validate", "function")
	local min: number?, max: number? = options.min, options.max
	if min and max and min > max then
		error(PREFIX .. ("%s: min (%s) is greater than max (%s)"):format(name, tostring(min), tostring(max)), 3)
	end
	local validate = options.validate

	local function check(value: any, path: string): string?
		if type(value) ~= "number" then
			return Util.fail(path, "expected " .. name .. ", got " .. Util.describe(value))
		end
		if not Util.isFinite(value) then
			return Util.fail(path, "expected a finite number, got " .. tostring(value))
		end
		if integer then
			if value % 1 ~= 0 then
				return Util.fail(path, "expected an integer, got " .. Util.describe(value))
			end
			if math.abs(value) > 2 ^ 53 then
				return Util.fail(path, "integers beyond 2^53 lose precision, got " .. tostring(value))
			end
		end
		if min and value < min then
			return Util.fail(path, ("must be at least %s, got %s"):format(tostring(min), tostring(value)))
		end
		if max and value > max then
			return Util.fail(path, ("must be at most %s, got %s"):format(tostring(max), tostring(value)))
		end
		return runValidate(validate, value, path)
	end

	local fallback = 0
	if min and fallback < min then
		fallback = if integer then math.ceil(min) else min
	elseif max and fallback > max then
		fallback = if integer then math.floor(max) else max
	end
	local default = constant(if options.default ~= nil then options.default else fallback)

	return make(name, {
		kind = name,
		_check = check,
		_default = default,
		_reconcile = defaultReconcile(default),
	})
end

local Schema = {}

--- Any finite number.
function Schema.number(opts: NumberOptions?): Schema<number>
	return numberSchema("number", opts, false)
end

--- A whole number. Defaults to 0, or to `min`/`max` if 0 is out of range.
function Schema.integer(opts: NumberOptions?): Schema<number>
	return numberSchema("integer", opts, true)
end

--- A valid UTF-8 string. Defaults to "".
function Schema.string(opts: StringOptions?): Schema<string>
	local options: { [string]: any } = (opts or {}) :: any
	optionType("string", options, "minLength", "number")
	optionType("string", options, "maxLength", "number")
	optionType("string", options, "pattern", "string")
	optionType("string", options, "default", "string")
	optionType("string", options, "validate", "function")
	local minLength: number?, maxLength: number? = options.minLength, options.maxLength
	local pattern: string? = options.pattern
	local validate = options.validate

	local function check(value: any, path: string): string?
		if type(value) ~= "string" then
			return Util.fail(path, "expected string, got " .. Util.describe(value))
		end
		local length = utf8.len(value)
		if length == nil then
			return Util.fail(path, "expected valid UTF-8")
		end
		if minLength and length < minLength then
			return Util.fail(path, ("must be at least %d characters, got %d"):format(minLength, length))
		end
		if maxLength and length > maxLength then
			return Util.fail(path, ("must be at most %d characters, got %d"):format(maxLength, length))
		end
		if pattern and not string.find(value, pattern) then
			return Util.fail(path, ("must match the pattern %q"):format(pattern))
		end
		return runValidate(validate, value, path)
	end

	local default = constant(if options.default ~= nil then options.default else "")
	return make("string", {
		kind = "string",
		_check = check,
		_default = default,
		_reconcile = defaultReconcile(default),
		_stringKeys = true,
	})
end

--- true or false. Defaults to false.
function Schema.boolean(opts: BooleanOptions?): Schema<boolean>
	local options: { [string]: any } = (opts or {}) :: any
	optionType("boolean", options, "default", "boolean")

	local function check(value: any, path: string): string?
		if type(value) ~= "boolean" then
			return Util.fail(path, "expected boolean, got " .. Util.describe(value))
		end
		return nil
	end

	local default = constant(if options.default ~= nil then options.default else false)
	return make("boolean", {
		kind = "boolean",
		_check = check,
		_default = default,
		_reconcile = defaultReconcile(default),
	})
end

--- Exactly `value` (a string, number or boolean).
function Schema.literal<T>(value: T): Schema<T>
	local kind = type(value)
	if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
		error(PREFIX .. "literal: the value must be a string, number or boolean", 2)
	end

	local function check(candidate: any, path: string): string?
		if not rawequal(candidate, value) then
			return Util.fail(path, "expected " .. Util.describe(value) .. ", got " .. Util.describe(candidate))
		end
		return nil
	end

	local default = constant(value)
	return make("literal", {
		kind = "literal",
		_check = check,
		_default = default,
		_reconcile = defaultReconcile(default),
		_stringKeys = kind == "string",
	})
end

--- One of `values` (strings, numbers or booleans).
function Schema.enum<T>(values: { T }, opts: EnumOptions<T>?): Schema<T>
	if type(values) ~= "table" or #values == 0 then
		error(PREFIX .. "enum: pass a non-empty list of values", 2)
	end
	local allStrings = true
	local seen = {}
	for _, value in values do
		local kind = type(value)
		if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
			error(PREFIX .. "enum: values must be strings, numbers or booleans", 2)
		end
		if seen[value] then
			error(PREFIX .. ("enum: %s is listed twice"):format(Util.describe(value)), 2)
		end
		seen[value] = true
		allStrings = allStrings and kind == "string"
	end
	local list = table.clone(values)
	local shown = {}
	for _, value in list do
		table.insert(shown, if type(value) == "string" then string.format("%q", value) else tostring(value))
	end
	local expected = "one of " .. table.concat(shown, ", ")

	local function check(value: any, path: string): string?
		if value == nil or seen[value] == nil then
			return Util.fail(path, "expected " .. expected .. ", got " .. Util.describe(value))
		end
		return nil
	end

	local options: { [string]: any } = (opts or {}) :: any
	local default = constant(if options.default ~= nil then options.default else list[1])
	return make("enum", {
		kind = "enum",
		_check = check,
		_default = default,
		_reconcile = defaultReconcile(default),
		_stringKeys = allStrings,
	})
end

--- `inner`, or nil. Defaults to nil.
function Schema.optional<S>(inner: S): Schema<TypeOf<S>?>
	if not isSchema(inner) then
		error(PREFIX .. "optional: expected a schema", 2)
	end
	local node = (inner :: any) :: Node

	local function check(value: any, path: string): string?
		if value == nil then
			return nil
		end
		return node._check(value, path, nil)
	end

	return make("optional", {
		kind = "optional",
		_check = check,
		_default = function()
			return nil
		end,
		_reconcile = function(value)
			if value == nil then
				return nil
			end
			return node._reconcile(value)
		end,
	})
end

--- Any value a DataStore can store, including nil. Use it sparingly: nothing
--- about the value's shape is checked.
function Schema.any(): Schema<any>
	return make("any", {
		kind = "any",
		_check = function(value: any, path: string): string?
			return Util.checkStorable(value, path)
		end,
		_default = function()
			return nil
		end,
		_reconcile = function(value)
			return value
		end,
	})
end

--- A sequential array of `item` (keys 1..n, no gaps). Defaults to {}.
function Schema.array<S>(item: S, opts: ArrayOptions<TypeOf<S>>?): Schema<{ TypeOf<S> }>
	if not isSchema(item) then
		error(PREFIX .. "array: expected a schema for the items", 2)
	end
	local itemNode = (item :: any) :: Node
	local options: { [string]: any } = (opts or {}) :: any
	optionType("array", options, "minItems", "number")
	optionType("array", options, "maxItems", "number")
	optionType("array", options, "default", "table")
	optionType("array", options, "validate", "function")
	local minItems: number?, maxItems: number? = options.minItems, options.maxItems
	local validate = options.validate

	local function check(value: any, path: string): string?
		if type(value) ~= "table" then
			return Util.fail(path, "expected array, got " .. Util.describe(value))
		end
		local length = Util.arrayLength(value)
		if length == nil then
			return Util.fail(path, "expected an array (keys 1 to n with no gaps)")
		end
		if minItems and length < minItems then
			return Util.fail(path, ("must have at least %d items, got %d"):format(minItems, length))
		end
		if maxItems and length > maxItems then
			return Util.fail(path, ("must have at most %d items, got %d"):format(maxItems, length))
		end
		for index = 1, length do
			local err = itemNode._check(value[index], Util.indexPath(path, index), nil)
			if err then
				return err
			end
		end
		return runValidate(validate, value, path)
	end

	local default = constant(if options.default ~= nil then options.default else {})
	return make("array", {
		kind = "array",
		_check = check,
		_default = default,
		_reconcile = function(value)
			if value == nil then
				return default()
			end
			if type(value) == "table" and Util.arrayLength(value) then
				for index, child in value do
					value[index] = itemNode._reconcile(child)
				end
			end
			return value
		end,
	})
end

--- A dictionary from `key` to `value`. DataStores only keep string keys, so
--- `key` must be a string, string literal or string enum schema. Defaults to {}.
function Schema.map<K, V>(key: K, value: V, opts: MapOptions<TypeOf<K>, TypeOf<V>>?): Schema<{ [TypeOf<K>]: TypeOf<V> }>
	if not isSchema(key) or not isSchema(value) then
		error(PREFIX .. "map: expected a schema for the keys and one for the values", 2)
	end
	local keyNode = (key :: any) :: Node
	local valueNode = (value :: any) :: Node
	if not keyNode._stringKeys then
		error(PREFIX .. "map: keys must be strings to be stored in a DataStore (use Strata.string or a string enum)", 2)
	end
	local options: { [string]: any } = (opts or {}) :: any
	optionType("map", options, "maxEntries", "number")
	optionType("map", options, "default", "table")
	optionType("map", options, "validate", "function")
	local maxEntries: number? = options.maxEntries
	local validate = options.validate

	local function check(candidate: any, path: string): string?
		if type(candidate) ~= "table" then
			return Util.fail(path, "expected map, got " .. Util.describe(candidate))
		end
		local count = 0
		for entryKey, entryValue in candidate do
			count += 1
			local keyErr = keyNode._check(entryKey, "", nil)
			if keyErr then
				return Util.fail(path, "bad key " .. Util.describe(entryKey) .. " (" .. keyErr .. ")")
			end
			local err = valueNode._check(entryValue, Util.keyPath(path, entryKey), nil)
			if err then
				return err
			end
		end
		if maxEntries and count > maxEntries then
			return Util.fail(path, ("must have at most %d entries, got %d"):format(maxEntries, count))
		end
		return runValidate(validate, candidate, path)
	end

	local default = constant(if options.default ~= nil then options.default else {})
	return make("map", {
		kind = "map",
		_check = check,
		_default = default,
		_reconcile = function(candidate)
			if candidate == nil then
				return default()
			end
			if type(candidate) == "table" then
				for entryKey, entryValue in candidate do
					candidate[entryKey] = valueNode._reconcile(entryValue)
				end
			end
			return candidate
		end,
	})
end

--- A table with named fields. Its type is inferred from the fields:
---   local Pet = Strata.struct({ name = Strata.string(), level = Strata.integer({ min = 1 }) })
---   type Pet = typeof(Pet.Type) -- { name: string, level: number }
function Schema.struct<S>(shape: S, opts: StructOptions?): Schema<StructOf<S>>
	if type(shape) ~= "table" then
		error(PREFIX .. "struct: expected a table of field schemas", 2)
	end
	local fields: { [string]: Node } = {}
	for fieldName, field in shape :: any do
		if type(fieldName) ~= "string" then
			error(PREFIX .. ("struct: field names must be strings, got %s"):format(Util.describe(fieldName)), 2)
		end
		if not isSchema(field) then
			error(PREFIX .. ("struct: field '%s' is not a schema"):format(fieldName), 2)
		end
		fields[fieldName] = field
	end
	local names = Util.sortedKeys(fields)
	local options: { [string]: any } = (opts or {}) :: any
	local extra = options.extra or "keep"
	if extra ~= "keep" and extra ~= "strip" and extra ~= "reject" then
		error(PREFIX .. 'struct: option \'extra\' must be "keep", "strip" or "reject"', 2)
	end
	optionType("struct", options, "validate", "function")
	local validate = options.validate

	local function check(value: any, path: string, ignoreKey: string?): string?
		if type(value) ~= "table" then
			return Util.fail(path, "expected table, got " .. Util.describe(value))
		end
		for _, fieldName in names do
			local err = fields[fieldName]._check(value[fieldName], Util.keyPath(path, fieldName), nil)
			if err then
				return err
			end
		end
		if extra ~= "strip" then
			for key, child in value do
				if fields[key] == nil and key ~= ignoreKey then
					if extra == "reject" then
						return Util.fail(Util.keyPath(path, key), "unknown field")
					end
					if type(key) ~= "string" then
						return Util.fail(
							path,
							"found non-string key " .. Util.describe(key) .. ", which can't be stored"
						)
					end
					local err = Util.checkKey(key, path) or Util.checkStorable(child, Util.keyPath(path, key))
					if err then
						return err
					end
				end
			end
		end
		return runValidate(validate, value, path)
	end

	local function default(): any
		local value = {}
		for _, fieldName in names do
			value[fieldName] = fields[fieldName]._default()
		end
		return value
	end

	return make("struct", {
		kind = "struct",
		_check = check,
		_default = default,
		_reconcile = function(value)
			if value == nil then
				return default()
			end
			if type(value) ~= "table" then
				return value
			end
			for _, fieldName in names do
				value[fieldName] = fields[fieldName]._reconcile(value[fieldName])
			end
			if extra == "strip" then
				local unknown = {}
				for key in value do
					if fields[key] == nil then
						table.insert(unknown, key)
					end
				end
				for _, key in unknown do
					value[key] = nil
				end
			end
			return value
		end,
	})
end

--- Like `inner`, but reconcile replaces an invalid value with the default
--- instead of leaving it for the check to reject. For data you'd rather reset
--- than lose a player over, such as settings.
function Schema.fallback<S>(inner: S): Schema<TypeOf<S>>
	if not isSchema(inner) then
		error(PREFIX .. "fallback: expected a schema", 2)
	end
	local node = (inner :: any) :: Node
	return make("fallback", {
		kind = "fallback",
		_check = node._check,
		_default = node._default,
		_reconcile = function(value)
			local reconciled = node._reconcile(value)
			if node._check(reconciled, "", nil) then
				return node._default()
			end
			return reconciled
		end,
		_stringKeys = node._stringKeys,
	})
end

--- Whether `value` is a Strata schema.
Schema.isSchema = isSchema

return Schema
