---
sidebar_position: 4
---

# ProfileStore

[ProfileStore](https://github.com/MadStudioRoblox/ProfileStore) does the session locking and saving. Strata upgrades and checks the data. Together they cover the whole lifecycle.

## Give ProfileStore an empty template

Strata owns the defaults, so ProfileStore shouldn't fill any in. An empty profile then counts as a new player:

```lua
local store = ProfileStore.New("PlayerData", {})
```

## Load

```lua
local profile = store:StartSessionAsync(tostring(player.UserId), {
	Cancel = function() return player.Parent ~= Players end,
})
if profile == nil then
	player:Kick("Your data couldn't be loaded. Please rejoin.")
	return
end

local data, err = PlayerData:load(profile.Data)
if data == nil then
	-- load() never changed profile.Data, so ending the session saves it
	-- exactly as it was. A newer server's data (NewerVersion) is never
	-- overwritten.
	warn(err.code, err.message)
	profile:EndSession()
	player:Kick("Your data couldn't be loaded. Please rejoin.")
	return
end
profile.Data = data
```

## Check before the last save

ProfileStore saves `profile.Data` on its own. Checking it before the session ends turns a silent bad save into a log line you'll see:

```lua
Players.PlayerRemoving:Connect(function(player)
	local profile = profiles[player]
	if profile then
		local ok, problem = PlayerData:check(profile.Data)
		if not ok then
			warn("saving invalid data for", player.UserId, problem)
		end
		profile:EndSession()
	end
end)
```

## Leave room for ProfileStore's metadata

ProfileStore saves its own metadata in the same key as your data. Set `maxSize` a little under the limit so `check` warns you first:

```lua
Strata.versioned({ ..., maxSize = 4_000_000 })
```

## With Roblox types (codecs)

If your schema holds a `Vector3` or another [codec](roblox-types.md), the data you work with isn't the form to save. Keep the decoded data in your own table, and hand ProfileStore the encoded form before every save. `OnSave` fires right before each save, including the last one. Don't yield in the handler, or the save may go out first:

```lua
local data = PlayerData:load(profile.Data)
playerData[player] = data -- read and change this, not profile.Data

profile.OnSave:Connect(function()
	profile.Data = PlayerData:encode(data)
end)
```

There's a complete script in [`examples/ProfileStore.server.luau`](https://github.com/Layfate/Strata/blob/main/examples/ProfileStore.server.luau).
