--!strict
--[=[
	Versioned data: a struct schema plus the migrations that bring old saves
	up to date.

	  local PlayerData = Strata.versioned({
	      version = 3,
	      schema = Strata.struct({ ... }),
	      migrations = {
	          [1] = function(data) ... return data end, -- version 1 -> 2
	          [2] = function(data) ... return data end, -- version 2 -> 3
	      },
	  })

	  local data, err = PlayerData:load(profile.Data)

	load() never changes the table it's given. It works on a copy:
	  1. nil or {} is a new player and gets the default.
	  2. Read the version. Data from a NEWER version than this server knows
	     is refused, so an old server mid-deploy can't overwrite it.
	  3. Run each migration in order. Migrations see the stored form.
	  4. Decode codec fields (Vector3 and the like).
	  5. Reconcile: fill in fields that are missing with their defaults.
	  6. Check the result against the schema.
	  7. Stamp the current version and return it.
	Any failure returns nil and a LoadError, and you should not save.

	Before saving: PlayerData:check(data) checks it, including that it fits
	in a DataStore, and PlayerData:encode(data) gives the form to save (only
	needed when the schema has codecs).
]=]

local Schema = require("./Schema")
local Util = require("./Util")

type Schema<T> = Schema.Schema<T>

-- Maps `Schema<T>` to `T` (the same as in Schema.luau; type functions can't
-- be imported).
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

export type Migration = (data: any) -> any

--- `S` is the schema's own type, so `T` can be inferred from it.
export type VersionedConfig<S> = {
	--- The current shape of the data. Must be a Strata.struct.
	schema: S,
	--- The current version, an integer from 1.
	version: number,
	--- migrations[n] upgrades version n to n + 1. It may change `data` in
	--- place or return a new table.
	migrations: { [number]: Migration }?,
	--- The oldest version you still accept. Defaults to 1.
	firstVersion: number?,
	--- Treat data that has no version as this version. Useful when you add
	--- Strata to a game whose saves have no version yet (pass 0 and write
	--- migrations[0]). Without it, unversioned data is refused.
	unversionedAs: number?,
	--- The field the version is stored in. Defaults to "_version".
	versionKey: string?,
	--- The most bytes the encoded data may take, which `check` enforces.
	--- Defaults to the DataStore limit, 4,194,304. Set it lower to leave room
	--- for what a library such as ProfileStore saves alongside your data.
	maxSize: number?,
}

export type LoadErrorCode =
	"NotATable"
	| "MissingVersion"
	| "BadVersion"
	| "NewerVersion"
	| "MigrationFailed"
	| "InvalidData"

export type LoadError = {
	code: LoadErrorCode,
	message: string,
	--- The version the data was saved at, when known.
	version: number?,
	--- For "InvalidData": every error, not just the first.
	errors: { string }?,
}

export type Versioned<T> = {
	--- Type-only. Always nil at runtime; use `typeof(PlayerData.Type)`.
	Type: T,
	schema: Schema<T>,
	version: number,
	versionKey: string,
	maxSize: number,
	--- Upgrades and checks saved data. On failure returns nil and the reason.
	load: (self: Versioned<T>, raw: unknown) -> (T?, LoadError?),
	--- Fresh default data, stamped with the current version.
	new: (self: Versioned<T>) -> T,
	--- Checks data before you save it: the current version, a valid shape
	--- and a size that fits in `maxSize`.
	check: (self: Versioned<T>, value: unknown) -> (boolean, string?),
	--- Like `check`, but returns every error. Empty when the data is valid.
	checkAll: (self: Versioned<T>, value: unknown) -> { string },
	--- A new table with the data as it should be saved: codecs encoded and
	--- the current version stamped. Check the data first.
	encode: (self: Versioned<T>, data: T) -> { [string]: any },
	--- An estimate of the data's size in bytes once saved, to compare with
	--- `maxSize`. Check the data first.
	size: (self: Versioned<T>, data: T) -> number,
	--- For tests: loads `raw` and returns the data, or errors with the
	--- LoadError. With `expected`, also errors naming the first field that
	--- differs from it. The version field is compared only if `expected` has it.
	assertLoads: (self: Versioned<T>, raw: unknown, expected: unknown?) -> T,
}

local PREFIX = "[Strata] "

--- The most a DataStore key can hold.
local DATASTORE_LIMIT = 4_194_304

local function isVersion(value: any): boolean
	return type(value) == "number" and value % 1 == 0 and value >= 0 and value < 2 ^ 31
end

local function loadError(code: LoadErrorCode, message: string, version: number?, errors: { string }?): LoadError
	return { code = code, message = message, version = version, errors = errors }
end

local function formatBytes(bytes: number): string
	local text = tostring(math.floor(bytes))
	local grouped = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1,")))
	return (string.gsub(grouped, "^,", "")) .. " bytes"
end

local Versioned = {}

function Versioned.new<S>(config: VersionedConfig<S>): Versioned<TypeOf<S>>
	if type(config) ~= "table" then
		error(PREFIX .. "versioned: expected a config table", 2)
	end
	local schema = config.schema
	if not Schema.isSchema(schema) or (schema :: any).kind ~= "struct" then
		error(PREFIX .. "versioned: `schema` must be a Strata.struct", 2)
	end
	local version = config.version
	if not isVersion(version) or version < 1 then
		error(PREFIX .. "versioned: `version` must be an integer of 1 or more", 2)
	end
	local firstVersion = config.firstVersion or 1
	if not isVersion(firstVersion) or firstVersion > version then
		error(PREFIX .. "versioned: `firstVersion` must be an integer from 0 to `version`", 2)
	end
	local unversionedAs = config.unversionedAs
	if unversionedAs ~= nil and (not isVersion(unversionedAs) or unversionedAs > version) then
		error(PREFIX .. "versioned: `unversionedAs` must be an integer from 0 to `version`", 2)
	end
	local versionKey = config.versionKey or "_version"
	if type(versionKey) ~= "string" or versionKey == "" then
		error(PREFIX .. "versioned: `versionKey` must be a non-empty string", 2)
	end
	local maxSize = config.maxSize or DATASTORE_LIMIT
	if type(maxSize) ~= "number" or maxSize <= 0 or maxSize > DATASTORE_LIMIT then
		error(PREFIX .. ("versioned: `maxSize` must be a number from 1 to %d"):format(DATASTORE_LIMIT), 2)
	end

	-- Every version from the oldest accepted one must have a way forward, so
	-- a forgotten migration fails when the server starts, not when a player joins.
	local oldest = math.min(firstVersion, unversionedAs or firstVersion)
	local migrations: { [number]: Migration } = config.migrations or {}
	if type(migrations) ~= "table" then
		error(PREFIX .. "versioned: `migrations` must be a table", 2)
	end
	for from, migrate in migrations :: { [any]: any } do
		if not isVersion(from) or from < oldest or from >= version then
			error(
				PREFIX
					.. ("versioned: migrations[%s] is out of range; expected keys %d to %d"):format(
						tostring(from),
						oldest,
						version - 1
					),
				2
			)
		end
		if type(migrate) ~= "function" then
			error(PREFIX .. ("versioned: migrations[%d] must be a function"):format(from), 2)
		end
	end
	for from = oldest, version - 1 do
		if migrations[from] == nil then
			error(PREFIX .. ("versioned: missing migrations[%d] (version %d -> %d)"):format(from, from, from + 1), 2)
		end
	end
	local steps = table.clone(migrations)
	local node = schema :: any
	-- Set only when the schema holds a codec (see Schema.luau).
	local nodeEncode: ((value: any, path: string) -> any)? = node._encode
	local nodeDecode: ((value: any) -> any)? = node._decode

	local self = {}
	self.schema = schema
	self.version = version
	self.versionKey = versionKey
	self.maxSize = maxSize

	local function encode(data: any): any
		local stored = if nodeEncode then nodeEncode(data, "") else Util.deepCopy(data)
		stored[versionKey] = version
		return stored
	end

	-- Checks data about to be saved. Returns the first error; with `out`,
	-- appends every error to it.
	local function checkData(value: any, out: { string }?): string?
		local function add(err: string): string
			if out then
				table.insert(out, err)
			end
			return err
		end
		if type(value) ~= "table" then
			return add(Util.fail("", "expected table, got " .. Util.describe(value)))
		end
		local first: string? = nil
		local saved = value[versionKey]
		if saved ~= version then
			first = add(Util.fail(versionKey, ("expected version %d, got %s"):format(version, Util.describe(saved))))
			if not out then
				return first
			end
		end
		local err = node._check(value, "", versionKey, out)
		first = first or err
		if first then
			return first
		end
		-- Only valid data can be measured.
		local measured, size = pcall(function()
			return Util.encodedSize(if nodeEncode then nodeEncode(value, "") else value)
		end)
		if not measured then
			return add(Util.fail("", "can't measure the encoded data: " .. tostring(size)))
		end
		if size > maxSize then
			return add(
				Util.fail(
					"",
					("the data takes about %s when saved, over the limit of %s"):format(
						formatBytes(size),
						formatBytes(maxSize)
					)
				)
			)
		end
		return nil
	end

	function self.new(_: any): any
		local data = node:default()
		data[versionKey] = version
		return data
	end

	function self.check(_: any, value: unknown): (boolean, string?)
		local err = checkData(value, nil)
		if err then
			return false, err
		end
		return true, nil
	end

	function self.checkAll(_: any, value: unknown): { string }
		local errors = {}
		checkData(value, errors)
		return errors
	end

	function self.encode(_: any, data: any): any
		return encode(data)
	end

	function self.size(_: any, data: any): number
		return Util.encodedSize(encode(data))
	end

	function self.assertLoads(this: any, raw: unknown, expected: unknown?): any
		local data, err = this:load(raw)
		if data == nil then
			local failure = err :: LoadError
			error(PREFIX .. ("assertLoads: load failed with %s: %s"):format(failure.code, failure.message), 2)
		end
		if expected ~= nil then
			local difference = Util.diff(data, expected, "", versionKey)
			if difference then
				error(PREFIX .. "assertLoads: the loaded data differs from `expected` at " .. difference, 2)
			end
		end
		return data
	end

	function self.load(this: any, raw: unknown): (any, LoadError?)
		if raw == nil or (type(raw) == "table" and next(raw :: any) == nil) then
			return this:new(), nil
		end
		if type(raw) ~= "table" then
			return nil, loadError("NotATable", "expected saved data to be a table, got " .. Util.describe(raw))
		end

		local copied, copy = pcall(Util.deepCopy, raw)
		if not copied then
			local message = "can't copy the saved data: " .. tostring(copy)
			return nil, loadError("InvalidData", message, nil, { message })
		end
		local data: any = copy

		local current = data[versionKey]
		if current == nil then
			if unversionedAs == nil then
				return nil,
					loadError(
						"MissingVersion",
						("saved data has no '%s' field; set `unversionedAs` to accept it"):format(versionKey)
					)
			end
			current = unversionedAs
		end
		if not isVersion(current) then
			return nil,
				loadError("BadVersion", ("'%s' is %s, not a version number"):format(versionKey, Util.describe(current)))
		end
		if current > version then
			return nil,
				loadError(
					"NewerVersion",
					("saved data is version %d but this server only knows up to %d; don't save over it"):format(
						current,
						version
					),
					current
				)
		end
		if current < oldest then
			return nil,
				loadError(
					"BadVersion",
					("saved data is version %d, older than the oldest accepted version %d"):format(current, oldest),
					current
				)
		end
		local savedVersion = current

		data[versionKey] = nil
		while current < version do
			local migrate = steps[current]
			local ok, result = xpcall(migrate, function(err: any): string
				return debug.traceback(tostring(err), 2)
			end, data)
			if not ok then
				return nil,
					loadError(
						"MigrationFailed",
						("migration %d -> %d errored: %s"):format(current, current + 1, tostring(result)),
						savedVersion
					)
			end
			if result ~= nil then
				if type(result) ~= "table" then
					return nil,
						loadError(
							"MigrationFailed",
							("migration %d -> %d returned a %s, not a table"):format(
								current,
								current + 1,
								typeof(result)
							),
							savedVersion
						)
				end
				data = result
			end
			-- A migration may hand out a table it shares between players
			-- (`data.settings = DEFAULT_SETTINGS`). Copy, so nobody's data is
			-- changed through anybody else's.
			local isolated, own = pcall(Util.deepCopy, data)
			if not isolated then
				return nil,
					loadError(
						"MigrationFailed",
						("migration %d -> %d produced data that can't be copied: %s"):format(
							current,
							current + 1,
							tostring(own)
						),
						savedVersion
					)
			end
			data = own
			data[versionKey] = nil
			current += 1
		end

		if nodeDecode then
			data = nodeDecode(data)
		end
		data = node:reconcile(data)
		local err = node._check(data, "", nil, nil)
		if err then
			local errors = {}
			node._check(data, "", nil, errors)
			return nil, loadError("InvalidData", err, savedVersion, errors)
		end
		data[versionKey] = version
		return data, nil
	end

	return self :: any
end

return Versioned
