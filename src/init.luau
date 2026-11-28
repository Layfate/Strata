--!strict
--[=[
	Strata: typed, versioned schemas for Roblox player data.

	Declare the shape of your data once. From that one declaration you get
	the Luau type, the default value, DataStore-safe validation with the path
	to the bad field, and versioned migrations.

	  local Strata = require(path.to.Strata)

	  local PlayerData = Strata.versioned({
	      version = 1,
	      schema = Strata.struct({
	          coins = Strata.integer({ min = 0 }),
	          pets = Strata.array(Strata.struct({
	              name = Strata.string({ maxLength = 20 }),
	              level = Strata.integer({ min = 1, default = 1 }),
	          }), { maxItems = 100 }),
	      }),
	  })
	  export type PlayerData = typeof(PlayerData.Type)

	Strata doesn't touch DataStores. Use it with ProfileStore, your own
	DataStore code or anything else that hands you a table.
]=]

local Schema = require("@self/Schema")
local Versioned = require("@self/Versioned")

local VERSION = "0.1.0"

export type Schema<T> = Schema.Schema<T>
export type Validator<T> = Schema.Validator<T>
export type NumberOptions = Schema.NumberOptions
export type StringOptions = Schema.StringOptions
export type BooleanOptions = Schema.BooleanOptions
export type EnumOptions<T> = Schema.EnumOptions<T>
export type ArrayOptions<T> = Schema.ArrayOptions<T>
export type MapOptions<K, V> = Schema.MapOptions<K, V>
export type StructOptions = Schema.StructOptions
export type Migration = Versioned.Migration
export type VersionedConfig<S> = Versioned.VersionedConfig<S>
export type Versioned<T> = Versioned.Versioned<T>
export type LoadError = Versioned.LoadError
export type LoadErrorCode = Versioned.LoadErrorCode

local Strata = {
	VERSION = VERSION,

	number = Schema.number,
	integer = Schema.integer,
	string = Schema.string,
	boolean = Schema.boolean,
	literal = Schema.literal,
	enum = Schema.enum,
	optional = Schema.optional,
	any = Schema.any,
	array = Schema.array,
	map = Schema.map,
	struct = Schema.struct,
	fallback = Schema.fallback,
	isSchema = Schema.isSchema,

	versioned = Versioned.new,
}

return table.freeze(Strata)
