--!strict
--[=[
	Schema builders. Every builder returns a Schema<T>:

	  schema:check(value)      -> (ok, err?)  err names the path: "pets[2].name: ..."
	  schema:checkAll(value)   -> { string }  every error, not just the first
	  schema:assert(value)     -> value       errors instead of returning false
	  schema:default()         -> T           a fresh default value every call
	  schema:reconcile(value)  -> T           fills missing fields with defaults
	  schema:encode(value)     -> stored      the form to save (codecs encoded)
	  schema:decode(stored)    -> T           the saved form back (codecs decoded)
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
	checkAll: (self: any, value: unknown) -> { string },
	assert: (self: any, value: unknown) -> T,
	default: (self: any) -> T,
	reconcile: (self: any, value: unknown) -> T,
	encode: (self: any, value: T) -> any,
	decode: (self: any, stored: unknown) -> T,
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
	---   "strip"  allow them if they're storable, and remove them in reconcile
	---            (and so on load)
	---   "reject" fail the check
	extra: ("keep" | "strip" | "reject")?,
	validate: Validator<any>?,
}

export type TaggedOptions = {
	--- The variant `default()` builds. Defaults to the first variant by name.
	default: string?,
}

--- Teaches Strata a type that DataStores can't store, such as Vector3.
export type CodecDefinition<T> = {
	--- The type's name, for error messages: "expected Vector3, got table".
	name: string,
	--- The schema of the stored form, e.g. a tuple of three numbers.
	stored: Schema<any>,
	--- Whether a value is of the type.
	is: (value: unknown) -> boolean,
	--- Turns a value into its stored form.
	encode: (value: T) -> any,
	--- Turns a stored form, already checked against `stored`, back into a value.
	decode: (stored: any) -> T,
	--- Defaults to `decode(stored:default())`.
	default: T?,
	validate: Validator<T>?,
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

-- Maps `{ kind: { sword: Schema<A>, potion: Schema<B> } }` to
-- `A & { kind: "sword" } | B & { kind: "potion" }`, as flat tables, so that
-- checking `kind` narrows the type.
-- selene: allow(undefined_variable)
type function TaggedOf(spec: type): type
	if not spec:is("table") then
		return types.unknown
	end
	for tagKey, tagProp in spec:properties() do
		local variants = tagProp.read
		if not variants or not variants:is("table") then
			return types.unknown
		end
		local parts = {}
		for name, variantProp in variants:properties() do
			local out = types.newtable()
			local schema = variantProp.read
			if schema and schema:is("table") then
				local inner = schema:readproperty(types.singleton("Type"))
				if inner and inner:is("table") then
					for key, prop in inner:properties() do
						if prop.read then
							out:setproperty(key, prop.read)
						end
					end
				end
			end
			out:setproperty(tagKey, name)
			table.insert(parts, out)
		end
		if #parts == 0 then
			return types.unknown
		elseif #parts == 1 then
			return parts[1]
		end
		return types.unionof(table.unpack(parts))
	end
	return types.unknown
end

-- Maps `{ Schema<A> | Schema<B> }` (a list of schemas) to `{ A | B }`.
-- selene: allow(undefined_variable)
type function TupleOf(items: type): type
	local element = types.unknown
	if items:is("table") then
		local indexer = items:indexer()
		if indexer then
			local result = indexer.readresult
			local members = if result:is("union") then result:components() else { result }
			local inner = {}
			for _, member in members do
				if member:is("table") then
					local value = member:readproperty(types.singleton("Type"))
					if value then
						table.insert(inner, value)
					end
				end
			end
			if #inner == 1 then
				element = inner[1]
			elseif #inner > 1 then
				element = types.unionof(table.unpack(inner))
			end
		end
	end
	local out = types.newtable()
	out:setindexer(types.number, element)
	return out
end

-- Checks a value at `path`. Returns the first error, or nil. With `out`, it
-- doesn't stop at the first error: every error is appended to `out` (each
-- schema appends its own), and the first is still returned. `ignoreKey` is a
-- field a struct skips (the version key, at the top level).
type Check = (value: any, path: string, ignoreKey: string?, out: { string }?) -> string?

type Node = {
	kind: string,
	_check: Check,
	_default: () -> any,
	_reconcile: (value: any) -> any,
	-- Set only when the schema contains a codec; otherwise the stored form is
	-- the value itself.
	_encode: ((value: any, path: string) -> any)?,
	_decode: ((value: any) -> any)?,
	_stringKeys: boolean?,
	-- Structs only, so `tagged` can build its variants.
	_fields: { [string]: Node }?,
	_options: { [string]: any }?,
}

local PREFIX = "[Strata] "

-- Appends `err` to `out` in collect mode. Returns `err`.
local function report(out: { string }?, err: string?): string?
	if err ~= nil and out ~= nil then
		table.insert(out, err)
	end
	return err
end

-- A Check for a schema that finds at most one error in a value.
local function leaf(check: (value: any, path: string) -> string?): Check
	return function(value: any, path: string, _ignoreKey: string?, out: { string }?): string?
		return report(out, check(value, path))
	end
end

local function encodeWith(node: Node, value: any, path: string): any
	if node._encode then
		return node._encode(value, path)
	end
	return Util.deepCopy(value)
end

local function decodeWith(node: Node, value: any): any
	if node._decode then
		return node._decode(value)
	end
	return value
end

local function notEncodable(path: string, value: any, expected: string)
	error(
		PREFIX .. Util.fail(path, ("can't encode %s as %s; check it first"):format(Util.describe(value), expected)),
		0
	)
end

local Methods = {}

function Methods.check(self: Node, value: unknown): (boolean, string?)
	local err = self._check(value, "", nil, nil)
	if err then
		return false, err
	end
	return true, nil
end

function Methods.checkAll(self: Node, value: unknown): { string }
	local errors = {}
	self._check(value, "", nil, errors)
	return errors
end

function Methods.assert(self: Node, value: unknown): any
	local err = self._check(value, "", nil, nil)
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

function Methods.encode(self: Node, value: unknown): any
	return encodeWith(self, value, "")
end

function Methods.decode(self: Node, stored: unknown): any
	return decodeWith(self, Util.deepCopy(stored))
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
	local err = node._check(node._default(), "", nil, nil)
	if err then
		error(PREFIX .. ("%s: the default value fails the schema (%s); pass a valid `default`"):format(name, err), 3)
	end
	return schema
end

-- The encode and decode of a schema that holds `nodes`: nil when none of
-- them contains a codec, so the schema is stored as it is.
local function anyCodec(nodes: { [any]: Node }): boolean
	for _, node in nodes do
		if node._encode then
			return true
		end
	end
	return false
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
		_check = leaf(check),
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
		_check = leaf(check),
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
		_check = leaf(check),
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
		_check = leaf(check),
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
		_check = leaf(check),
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
	local innerEncode, innerDecode = node._encode, node._decode

	local function check(value: any, path: string, _ignoreKey: string?, out: { string }?): string?
		if value == nil then
			return nil
		end
		return node._check(value, path, nil, out)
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
		_encode = if innerEncode
			then function(value: any, path: string): any
				if value == nil then
					return nil
				end
				return innerEncode(value, path)
			end
			else nil,
		_decode = if innerDecode
			then function(value: any): any
				if value == nil then
					return nil
				end
				return innerDecode(value)
			end
			else nil,
	})
end

--- Any value a DataStore can store, including nil. Use it sparingly: nothing
--- about the value's shape is checked.
function Schema.any(): Schema<any>
	return make("any", {
		kind = "any",
		_check = leaf(function(value: any, path: string): string?
			return Util.checkStorable(value, path)
		end),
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

	local function check(value: any, path: string, _ignoreKey: string?, out: { string }?): string?
		if type(value) ~= "table" then
			return report(out, Util.fail(path, "expected array, got " .. Util.describe(value)))
		end
		local length = Util.arrayLength(value)
		if length == nil then
			return report(out, Util.fail(path, "expected an array (keys 1 to n with no gaps)"))
		end
		local first: string? = nil
		if minItems and length < minItems then
			first = report(out, Util.fail(path, ("must have at least %d items, got %d"):format(minItems, length)))
		elseif maxItems and length > maxItems then
			first = report(out, Util.fail(path, ("must have at most %d items, got %d"):format(maxItems, length)))
		end
		if first and not out then
			return first
		end
		for index = 1, length do
			local err = itemNode._check(value[index], Util.indexPath(path, index), nil, out)
			if first == nil then
				first = err
			end
			if first and not out then
				return first
			end
		end
		if first then
			return first
		end
		return report(out, runValidate(validate, value, path))
	end

	local itemEncode, itemDecode = itemNode._encode, itemNode._decode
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
		_encode = if itemEncode
			then function(value: any, path: string): any
				if type(value) ~= "table" then
					notEncodable(path, value, "an array")
				end
				local stored = {}
				for index, child in value do
					stored[index] = itemEncode(child, Util.indexPath(path, index))
				end
				return stored
			end
			else nil,
		_decode = if itemDecode
			then function(value: any): any
				if type(value) == "table" and Util.arrayLength(value) then
					for index, child in value do
						value[index] = itemDecode(child)
					end
				end
				return value
			end
			else nil,
	})
end

--- A fixed-length array whose items each have their own schema, such as a
--- position stored as `{ x, y, z }`. Its items can't be nil, since that
--- would leave a gap. Defaults to each item's default.
function Schema.tuple<S>(items: S): Schema<TupleOf<S>>
	local list = items :: any
	if type(list) ~= "table" or #list == 0 or Util.arrayLength(list) == nil then
		error(PREFIX .. "tuple: expected a non-empty list of schemas", 2)
	end
	local nodes: { Node } = {}
	for index, item in list do
		if not isSchema(item) then
			error(PREFIX .. ("tuple: item %d is not a schema"):format(index), 2)
		end
		if item._default() == nil then
			error(PREFIX .. ("tuple: item %d defaults to nil, which would leave a gap in the array"):format(index), 2)
		end
		nodes[index] = item
	end
	local count = #nodes

	local function check(value: any, path: string, _ignoreKey: string?, out: { string }?): string?
		if type(value) ~= "table" then
			return report(out, Util.fail(path, "expected array, got " .. Util.describe(value)))
		end
		local length = Util.arrayLength(value)
		if length == nil then
			return report(
				out,
				Util.fail(path, ("expected an array of %d items (keys 1 to n with no gaps)"):format(count))
			)
		end
		if length ~= count then
			return report(out, Util.fail(path, ("expected exactly %d items, got %d"):format(count, length)))
		end
		local first: string? = nil
		for index, node in nodes do
			local err = node._check(value[index], Util.indexPath(path, index), nil, out)
			if first == nil then
				first = err
			end
			if first and not out then
				return first
			end
		end
		return first
	end

	local function default(): any
		local value = {}
		for index, node in nodes do
			value[index] = node._default()
		end
		return value
	end

	local codec = anyCodec(nodes)
	return make("tuple", {
		kind = "tuple",
		_check = check,
		_default = default,
		_reconcile = function(value)
			if value == nil then
				return default()
			end
			-- Fill in missing trailing items, the way a struct fills in fields.
			if type(value) == "table" then
				local length = Util.arrayLength(value)
				if length and length <= count then
					for index, node in nodes do
						value[index] = node._reconcile(value[index])
					end
				end
			end
			return value
		end,
		_encode = if codec
			then function(value: any, path: string): any
				if type(value) ~= "table" then
					notEncodable(path, value, "a tuple")
				end
				local stored = {}
				for index, node in nodes do
					stored[index] = encodeWith(node, value[index], Util.indexPath(path, index))
				end
				return stored
			end
			else nil,
		_decode = if codec
			then function(value: any): any
				if type(value) == "table" and Util.arrayLength(value) == count then
					for index, node in nodes do
						value[index] = decodeWith(node, value[index])
					end
				end
				return value
			end
			else nil,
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

	local function check(candidate: any, path: string, _ignoreKey: string?, out: { string }?): string?
		if type(candidate) ~= "table" then
			return report(out, Util.fail(path, "expected map, got " .. Util.describe(candidate)))
		end
		local first: string? = nil
		local count = 0
		for entryKey, entryValue in candidate do
			count += 1
			local err
			local keyErr = keyNode._check(entryKey, "", nil, nil)
			if keyErr then
				err = report(out, Util.fail(path, "bad key " .. Util.describe(entryKey) .. " (" .. keyErr .. ")"))
			else
				err = valueNode._check(entryValue, Util.keyPath(path, entryKey), nil, out)
			end
			if first == nil then
				first = err
			end
			if first and not out then
				return first
			end
		end
		if maxEntries and count > maxEntries then
			local err = report(out, Util.fail(path, ("must have at most %d entries, got %d"):format(maxEntries, count)))
			if first == nil then
				first = err
			end
		end
		if first then
			return first
		end
		return report(out, runValidate(validate, candidate, path))
	end

	local valueEncode, valueDecode = valueNode._encode, valueNode._decode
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
		_encode = if valueEncode
			then function(candidate: any, path: string): any
				if type(candidate) ~= "table" then
					notEncodable(path, candidate, "a map")
				end
				local stored = {}
				for entryKey, entryValue in candidate do
					stored[entryKey] = valueEncode(entryValue, Util.keyPath(path, entryKey))
				end
				return stored
			end
			else nil,
		_decode = if valueDecode
			then function(candidate: any): any
				if type(candidate) == "table" then
					for entryKey, entryValue in candidate do
						candidate[entryKey] = valueDecode(entryValue)
					end
				end
				return candidate
			end
			else nil,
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

	local function check(value: any, path: string, ignoreKey: string?, out: { string }?): string?
		if type(value) ~= "table" then
			return report(out, Util.fail(path, "expected table, got " .. Util.describe(value)))
		end
		local first: string? = nil
		for _, fieldName in names do
			local err = fields[fieldName]._check(value[fieldName], Util.keyPath(path, fieldName), nil, out)
			if first == nil then
				first = err
			end
			if first and not out then
				return first
			end
		end
		-- Extra fields are saved too, so even "strip" must check them: data
		-- checked before a save hasn't been through reconcile.
		for key, child in value do
			if fields[key] == nil and key ~= ignoreKey then
				local err
				if extra == "reject" then
					err = Util.fail(Util.keyPath(path, key), "unknown field")
				elseif type(key) ~= "string" then
					err = Util.fail(path, "found non-string key " .. Util.describe(key) .. ", which can't be stored")
				else
					err = Util.checkKey(key, path) or Util.checkStorable(child, Util.keyPath(path, key))
				end
				local reported = report(out, err)
				if first == nil then
					first = reported
				end
				if first and not out then
					return first
				end
			end
		end
		if first then
			return first
		end
		return report(out, runValidate(validate, value, path))
	end

	local function default(): any
		local value = {}
		for _, fieldName in names do
			value[fieldName] = fields[fieldName]._default()
		end
		return value
	end

	local codecNames = {}
	for _, fieldName in names do
		if fields[fieldName]._encode then
			table.insert(codecNames, fieldName)
		end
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
		_encode = if #codecNames > 0
			then function(value: any, path: string): any
				if type(value) ~= "table" then
					notEncodable(path, value, "a table")
				end
				local stored = {}
				for key, child in value do
					local field = fields[key]
					stored[key] = if field
						then encodeWith(field, child, Util.keyPath(path, key))
						else Util.deepCopy(child)
				end
				return stored
			end
			else nil,
		_decode = if #codecNames > 0
			then function(value: any): any
				if type(value) == "table" then
					for _, fieldName in codecNames do
						value[fieldName] = decodeWith(fields[fieldName], value[fieldName])
					end
				end
				return value
			end
			else nil,
		_fields = fields,
		_options = options,
	})
end

--- One of several structs, told apart by a tag field. Pass the tag field's
--- name and, under it, a struct for each variant:
---   local Item = Strata.tagged({
---       kind = {
---           sword = Strata.struct({ damage = Strata.integer({ min = 1 }) }),
---           potion = Strata.struct({ heals = Strata.integer() }),
---       },
---   })
---   -- { kind: "sword", damage: number } | { kind: "potion", heals: number }
--- Strata adds the tag field to each variant; the variants don't declare it.
function Schema.tagged<S>(spec: S, opts: TaggedOptions?): Schema<TaggedOf<S>>
	local usage = "tagged: pass the tag field and its variants, e.g. { kind = { sword = Strata.struct({ ... }) } }"
	if type(spec) ~= "table" then
		error(PREFIX .. usage, 2)
	end
	local tagKey, variantSchemas = next(spec :: any)
	if type(tagKey) ~= "string" or next(spec :: any, tagKey) ~= nil or type(variantSchemas) ~= "table" then
		error(PREFIX .. usage, 2)
	end
	local variants: { [string]: Node } = {}
	for name, variant in variantSchemas do
		if type(name) ~= "string" then
			error(PREFIX .. ("tagged: variant names must be strings, got %s"):format(Util.describe(name)), 2)
		end
		if not isSchema(variant) or variant.kind ~= "struct" then
			error(PREFIX .. ("tagged: variant '%s' must be a Strata.struct"):format(name), 2)
		end
		local fields = variant._fields :: { [string]: Node }
		if fields[tagKey] ~= nil then
			error(
				PREFIX
					.. ("tagged: variant '%s' declares the tag field '%s'; Strata adds it, so remove it"):format(
						name,
						tagKey
					),
				2
			)
		end
		local shape: { [string]: any } = table.clone(fields)
		shape[tagKey] = Schema.literal(name)
		variants[name] = (Schema.struct(shape, variant._options) :: any) :: Node
	end
	local names = Util.sortedKeys(variants)
	if #names == 0 then
		error(PREFIX .. "tagged: pass at least one variant", 2)
	end
	local options: { [string]: any } = (opts or {}) :: any
	optionType("tagged", options, "default", "string")
	local defaultName = options.default or names[1]
	if variants[defaultName] == nil then
		error(PREFIX .. ("tagged: the default '%s' isn't one of the variants"):format(defaultName), 2)
	end
	local shown = {}
	for _, name in names do
		table.insert(shown, string.format("%q", name))
	end
	local expected = "one of " .. table.concat(shown, ", ")

	local function variantOf(value: any): Node?
		local tag = value[tagKey]
		return if type(tag) == "string" then variants[tag] else nil
	end

	local function check(value: any, path: string, ignoreKey: string?, out: { string }?): string?
		if type(value) ~= "table" then
			return report(out, Util.fail(path, "expected table, got " .. Util.describe(value)))
		end
		local variant = variantOf(value)
		if variant == nil then
			return report(
				out,
				Util.fail(
					Util.keyPath(path, tagKey),
					"expected " .. expected .. ", got " .. Util.describe(value[tagKey])
				)
			)
		end
		return variant._check(value, path, ignoreKey, out)
	end

	local function default(): any
		return variants[defaultName]._default()
	end

	local codec = anyCodec(variants)
	return make("tagged", {
		kind = "tagged",
		_check = check,
		_default = default,
		_reconcile = function(value)
			if value == nil then
				return default()
			end
			if type(value) == "table" then
				local variant = variantOf(value)
				if variant then
					return variant._reconcile(value)
				end
			end
			return value
		end,
		_encode = if codec
			then function(value: any, path: string): any
				local variant = if type(value) == "table" then variantOf(value) else nil
				if variant == nil then
					notEncodable(path, value, expected)
				end
				return encodeWith(variant :: Node, value, path)
			end
			else nil,
		_decode = if codec
			then function(value: any): any
				local variant = if type(value) == "table" then variantOf(value) else nil
				if variant then
					return decodeWith(variant, value)
				end
				return value
			end
			else nil,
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
			if node._check(reconciled, "", nil, nil) then
				return node._default()
			end
			return reconciled
		end,
		_encode = node._encode,
		_decode = node._decode,
		_stringKeys = node._stringKeys,
	})
end

--- A type DataStores can't store, such as Vector3, kept as a value they can.
--- Strata's Roblox types (Strata.vector3 and the rest) are codecs; use this
--- for your own. Data holding a codec must be encoded before it's saved:
--- `schema:encode(value)` or `PlayerData:encode(data)`.
function Schema.codec<T>(definition: CodecDefinition<T>): Schema<T>
	if type(definition) ~= "table" then
		error(PREFIX .. "codec: expected a definition table", 2)
	end
	local def: { [string]: any } = definition :: any
	if type(def.name) ~= "string" or def.name == "" then
		error(PREFIX .. "codec: `name` must be a non-empty string", 2)
	end
	local name: string = def.name
	if not isSchema(def.stored) then
		error(PREFIX .. ("codec %s: `stored` must be a schema"):format(name), 2)
	end
	local storedNode = def.stored :: Node
	if storedNode._encode then
		error(PREFIX .. ("codec %s: `stored` can't contain a codec"):format(name), 2)
	end
	for _, key in { "is", "encode", "decode" } do
		if type(def[key]) ~= "function" then
			error(PREFIX .. ("codec %s: `%s` must be a function"):format(name, key), 2)
		end
	end
	if def.validate ~= nil and type(def.validate) ~= "function" then
		error(PREFIX .. ("codec %s: `validate` must be a function"):format(name), 2)
	end
	local is: (unknown) -> boolean = def.is
	local encode: (any) -> any = def.encode
	local decode: (any) -> any = def.decode
	local validate = def.validate

	local function isType(value: any): boolean
		local ok, result = pcall(is, value)
		return ok and result == true
	end

	local function check(value: any, path: string): string?
		if not isType(value) then
			local message = "expected " .. name .. ", got " .. Util.describe(value)
			if type(value) == "table" then
				local storedErr = storedNode._check(value, "", nil, nil)
				message ..= if storedErr
					then " (it can't be decoded: " .. storedErr .. ")"
					else " (its stored form; decode it first)"
			end
			return Util.fail(path, message)
		end
		local ok, stored = pcall(encode, value)
		if not ok then
			return Util.fail(path, ("encoding the %s errored: %s"):format(name, tostring(stored)))
		end
		local storedErr = storedNode._check(stored, "", nil, nil)
		if storedErr then
			return Util.fail(path, ("the %s can't be stored (encoded, %s)"):format(name, storedErr))
		end
		return runValidate(validate, value, path)
	end

	local default: () -> any
	if def.default ~= nil then
		local value = def.default
		-- A table value (an object with a metatable, say) is rebuilt every
		-- call, so callers never share it.
		default = if type(value) == "table"
			then function()
				return decode(encode(value))
			end
			else constant(value)
	else
		default = function()
			return decode(storedNode._default())
		end
	end

	return make("codec " .. name, {
		kind = "codec",
		_check = leaf(check),
		_default = default,
		_reconcile = defaultReconcile(default),
		_encode = function(value: any, path: string): any
			local ok, stored = pcall(encode, value)
			if not ok or not isType(value) then
				notEncodable(path, value, name)
			end
			return stored
		end,
		_decode = function(value: any): any
			-- What can't be decoded is left as it is, for the check to report
			-- (or for a fallback to reset).
			if storedNode._check(value, "", nil, nil) == nil then
				local ok, result = pcall(decode, value)
				if ok and isType(result) then
					return result
				end
			end
			return value
		end,
	})
end

--- Whether `value` is a Strata schema.
Schema.isSchema = isSchema

return Schema
