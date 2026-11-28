--!strict
--[=[
	Strata with ProfileStore (https://github.com/MadStudioRoblox/ProfileStore).

	ProfileStore does the session locking and saving. Strata upgrades and
	checks the data when the profile loads. Give ProfileStore an empty
	template: Strata fills in defaults, and an empty profile counts as a new
	player.

	Install ProfileStore as a ModuleScript named "ProfileStore" in
	ServerScriptService to run this.
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Strata = require(ReplicatedStorage.Packages.Strata)
local ProfileStore = require(ServerScriptService:WaitForChild("ProfileStore") :: ModuleScript) :: any

local Pet = Strata.struct({
	name = Strata.string({ maxLength = 20, default = "Pet" }),
	level = Strata.integer({ min = 1, max = 100, default = 1 }),
})

local PlayerData = Strata.versioned({
	version = 2,
	schema = Strata.struct({
		coins = Strata.integer({ min = 0 }),
		pets = Strata.array(Pet, { maxItems = 100 }),
		settings = Strata.struct({
			-- A broken setting resets to its default instead of failing the load.
			music = Strata.fallback(Strata.boolean({ default = true })),
			volume = Strata.fallback(Strata.number({ min = 0, max = 1, default = 0.5 })),
		}),
	}),
	migrations = {
		-- Version 1 stored coins as "Cash".
		[1] = function(data)
			data.coins = data.Cash
			data.Cash = nil
			return data
		end,
	},
})
export type PlayerData = typeof(PlayerData.Type)

local store = ProfileStore.New("PlayerData", {})
local profiles: { [Player]: any } = {}

local function onPlayerAdded(player: Player)
	local profile = store:StartSessionAsync(tostring(player.UserId), {
		Cancel = function()
			return player.Parent ~= Players
		end,
	})
	if profile == nil then
		player:Kick("Your data couldn't be loaded. Please rejoin.")
		return
	end

	local data, err = PlayerData:load(profile.Data)
	if data == nil then
		-- load() never changed profile.Data, so ending the session saves the
		-- data exactly as it was. Nothing is lost, and a newer server's data
		-- (err.code == "NewerVersion") is never overwritten.
		warn(("[PlayerData] %s for %d: %s"):format(err and err.code or "?", player.UserId, err and err.message or "?"))
		profile:EndSession()
		player:Kick("Your data couldn't be loaded. Please rejoin.")
		return
	end

	profile.Data = data
	profile:AddUserId(player.UserId)
	profile.OnSessionEnd:Connect(function()
		profiles[player] = nil
		player:Kick("Your data was loaded on another server.")
	end)

	if player.Parent ~= Players then
		profile:EndSession()
		return
	end
	profiles[player] = profile
end

-- Typed access to a player's data.
local function getData(player: Player): PlayerData?
	local profile = profiles[player]
	return if profile then profile.Data else nil
end

-- A playtime reward, to show typed access: `data.coins` is a number here.
task.spawn(function()
	while true do
		task.wait(60)
		for _, player in Players:GetPlayers() do
			local data = getData(player)
			if data then
				data.coins += 10
			end
		end
	end
end)

for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player)
	local profile = profiles[player]
	if profile then
		-- Catch bugs that would save bad data: log them before the last save.
		local ok, err = PlayerData:check(profile.Data)
		if not ok then
			warn(("[PlayerData] saving invalid data for %d: %s"):format(player.UserId, err or "?"))
		end
		profile:EndSession()
	end
end)
