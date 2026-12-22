--!strict
--[=[
	Codecs for the Roblox types players' data most often holds. Each is
	stored as a short array of numbers:

	  Strata.vector3()  Vector3  { x, y, z }
	  Strata.vector2()  Vector2  { x, y }
	  Strata.color3()   Color3   { r, g, b }
	  Strata.udim2()    UDim2    { xScale, xOffset, yScale, yOffset }
	  Strata.cframe()   CFrame   its 12 components (position, then rotation)

	Data holding one must be encoded before it's saved; see Strata.codec.
]=]

local Schema = require("./Schema")

type Schema<T> = Schema.Schema<T>
type Validator<T> = Schema.Validator<T>

export type CodecOptions<T> = {
	--- Defaults to the type's zero: Vector3.zero, black, CFrame.identity...
	default: T?,
	validate: Validator<T>?,
}

local PREFIX = "[Strata] "

-- Roblox's datatypes, looked up when a schema is built rather than when this
-- module loads, so Strata still loads outside Roblox. The tests put Lune's
-- in here.
local datatypes: { [string]: any } = {
	Vector3 = Vector3 :: any,
	Vector2 = Vector2 :: any,
	Color3 = Color3 :: any,
	UDim2 = UDim2 :: any,
	CFrame = CFrame :: any,
}

local function need(typeName: string, builder: string): any
	local datatype = datatypes[typeName]
	if datatype == nil then
		error(PREFIX .. ("%s: Roblox's %s type isn't available here"):format(builder, typeName), 3)
	end
	return datatype
end

local function numbers(count: number): Schema<any>
	local items = {}
	for index = 1, count do
		items[index] = Schema.number()
	end
	return Schema.tuple(items) :: any
end

local function options<T>(builder: string, opts: CodecOptions<T>?): CodecOptions<T>
	if opts ~= nil and type(opts) ~= "table" then
		error(PREFIX .. builder .. ": expected an options table", 3)
	end
	return opts or {}
end

local Roblox = {}

--- A Vector3, stored as { x, y, z }. Defaults to Vector3.zero.
function Roblox.vector3(opts: CodecOptions<Vector3>?): Schema<Vector3>
	local lib = need("Vector3", "vector3")
	local o = options("vector3", opts)
	return Schema.codec({
		name = "Vector3",
		stored = numbers(3),
		is = function(value: unknown): boolean
			return typeof(value) == "Vector3"
		end,
		encode = function(value: Vector3): any
			return { value.X, value.Y, value.Z }
		end,
		decode = function(stored: any): Vector3
			return lib.new(stored[1], stored[2], stored[3])
		end,
		default = if o.default ~= nil then o.default else lib.zero,
		validate = o.validate,
	})
end

--- A Vector2, stored as { x, y }. Defaults to Vector2.zero.
function Roblox.vector2(opts: CodecOptions<Vector2>?): Schema<Vector2>
	local lib = need("Vector2", "vector2")
	local o = options("vector2", opts)
	return Schema.codec({
		name = "Vector2",
		stored = numbers(2),
		is = function(value: unknown): boolean
			return typeof(value) == "Vector2"
		end,
		encode = function(value: Vector2): any
			return { value.X, value.Y }
		end,
		decode = function(stored: any): Vector2
			return lib.new(stored[1], stored[2])
		end,
		default = if o.default ~= nil then o.default else lib.zero,
		validate = o.validate,
	})
end

--- A Color3, stored as { r, g, b } (0 to 1). Defaults to black.
function Roblox.color3(opts: CodecOptions<Color3>?): Schema<Color3>
	local lib = need("Color3", "color3")
	local o = options("color3", opts)
	return Schema.codec({
		name = "Color3",
		stored = numbers(3),
		is = function(value: unknown): boolean
			return typeof(value) == "Color3"
		end,
		encode = function(value: Color3): any
			return { value.R, value.G, value.B }
		end,
		decode = function(stored: any): Color3
			return lib.new(stored[1], stored[2], stored[3])
		end,
		default = if o.default ~= nil then o.default else lib.new(0, 0, 0),
		validate = o.validate,
	})
end

--- A UDim2, stored as { xScale, xOffset, yScale, yOffset }. Defaults to
--- UDim2.new(0, 0, 0, 0).
function Roblox.udim2(opts: CodecOptions<UDim2>?): Schema<UDim2>
	local lib = need("UDim2", "udim2")
	local o = options("udim2", opts)
	return Schema.codec({
		name = "UDim2",
		stored = numbers(4),
		is = function(value: unknown): boolean
			return typeof(value) == "UDim2"
		end,
		encode = function(value: UDim2): any
			return { value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset }
		end,
		decode = function(stored: any): UDim2
			return lib.new(stored[1], stored[2], stored[3], stored[4])
		end,
		default = if o.default ~= nil then o.default else lib.new(0, 0, 0, 0),
		validate = o.validate,
	})
end

--- A CFrame, stored as its 12 components (x, y, z, then the rotation
--- matrix), so it comes back exactly. Defaults to CFrame.identity.
function Roblox.cframe(opts: CodecOptions<CFrame>?): Schema<CFrame>
	local lib = need("CFrame", "cframe")
	local o = options("cframe", opts)
	return Schema.codec({
		name = "CFrame",
		stored = numbers(12),
		is = function(value: unknown): boolean
			return typeof(value) == "CFrame"
		end,
		encode = function(value: CFrame): any
			return { value:GetComponents() }
		end,
		decode = function(stored: any): CFrame
			return lib.new(table.unpack(stored, 1, 12))
		end,
		default = if o.default ~= nil then o.default else lib.identity,
		validate = o.validate,
	})
end

-- For tests outside Roblox: use these datatypes (Lune's `@lune/roblox`).
function Roblox._useDatatypes(lib: { [string]: any })
	for _, typeName in { "Vector3", "Vector2", "Color3", "UDim2", "CFrame" } do
		datatypes[typeName] = lib[typeName]
	end
end

return Roblox
