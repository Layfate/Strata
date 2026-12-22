--!strict
-- Must type check with no errors: the types of tagged unions, tuples, codecs
-- and the Roblox types are inferred from their schemas.
local Strata = require("../../../src")

local Item = Strata.tagged({
	kind = {
		sword = Strata.struct({ damage = Strata.integer() }),
		potion = Strata.struct({ heals = Strata.integer(), label = Strata.optional(Strata.string()) }),
	},
})
type Item = typeof(Item.Type)

local sword: Item = { kind = "sword", damage = 5 }
local potion: Item = { kind = "potion", heals = 2 }

local function describe(item: Item): string
	if item.kind == "sword" then
		local damage: number = item.damage
		return "sword " .. damage
	else
		local heals: number = item.heals
		return "potion " .. heals
	end
end

-- selene: allow(unused_variable)
local Position = Strata.tuple({ Strata.number(), Strata.number(), Strata.number() })
local position: typeof(Position.Type) = { 1, 2, 3 }
local x: number = position[1]

local Point = {}
Point.__index = Point
type Point = { x: number, y: number }
local point = Strata.codec({
	name = "Point",
	stored = Strata.tuple({ Strata.number(), Strata.number() }),
	is = function(value: unknown): boolean
		return type(value) == "table"
	end,
	encode = function(value: Point): any
		return { value.x, value.y }
	end,
	decode = function(stored: any): Point
		return { x = stored[1], y = stored[2] }
	end,
})

local PlayerData = Strata.versioned({
	version = 1,
	maxSize = 1_000_000,
	schema = Strata.struct({
		spawn = Strata.vector3(),
		tint = Strata.color3(),
		camera = Strata.cframe(),
		marker = point,
		equipped = Item,
	}),
})

local data = PlayerData:load(nil)
if data then
	local spawn: Vector3 = data.spawn
	local tint: Color3 = data.tint
	local camera: CFrame = data.camera
	local markerX: number = data.marker.x
	local errors: { string } = PlayerData:checkAll(data)
	local stored = PlayerData:encode(data)
	local bytes: number = PlayerData:size(data) + Strata.size(stored)
	print(spawn, tint, camera, markerX, errors, bytes, describe(data.equipped))
end

print(sword, potion, x, Strata.DATASTORE_LIMIT)
return nil
