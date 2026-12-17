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
	  3. Run each migration in order.
	  4. Reconcile: fill in fields that are missing with their defaults.
	  5. Check the result against the schema.
	  6. Stamp the current version and return it.
	Any failure returns nil and a LoadError, and you should not save.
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
}

export type Versioned<T> = {
	--- Type-only. Always nil at runtime; use `typeof(PlayerData.Type)`.
	Type: T,
	schema: Schema<T>,
	version: number,
	versionKey: string,
	--- Upgrades and checks saved data. On failure returns nil and the reason.
	load: (self: Versioned<T>, raw: unknown) -> (T?, LoadError?),
	--- Fresh default data, stamped with the current version.
	new: (self: Versioned<T>) -> T,
	--- Checks data before you save it: the current version and a valid shape.
	check: (self: Versioned<T>, value: unknown) -> (boolean, string?),
}

local PREFIX = "[Strata] "

local function isVersion(value: any): boolean
	return type(value) == "number" and value % 1 == 0 and value >= 0 and value < 2 ^ 31
end

local function loadError(code: LoadErrorCode, message: string, version: number?): LoadError
	return { code = code, message = message, version = version }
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

	local self = {}
	self.schema = schema
	self.version = version
	self.versionKey = versionKey

	function self.new(_: any): any
		local data = node:default()
		data[versionKey] = version
		return data
	end

	function self.check(_: any, value: unknown): (boolean, string?)
		if type(value) ~= "table" then
			return false, Util.fail("", "expected table, got " .. Util.describe(value))
		end
		local saved = (value :: any)[versionKey]
		if saved ~= version then
			return false, Util.fail(versionKey, ("expected version %d, got %s"):format(version, Util.describe(saved)))
		end
		local err = node._check(value, "", versionKey)
		if err then
			return false, err
		end
		return true, nil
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
			return nil, loadError("InvalidData", "can't copy the saved data: " .. tostring(copy))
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

		data = node:reconcile(data)
		local err = node._check(data, "", nil)
		if err then
			return nil, loadError("InvalidData", err, savedVersion)
		end
		data[versionKey] = version
		return data, nil
	end

	return self :: any
end

return Versioned
