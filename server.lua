-- Keeps one record per player identity: cash, bank, health and weapons with
-- their ammo. The player's game says what they carry, and gets it back once
-- the Spawn mod says they have chosen a character and arrived.

local MOST_MONEY = 2000000000 -- the most the game's own functions take
local MOST_WEAPONS = 40       -- far more than a ped carries; fits a record
local MOST_AMMO = 100000
local MOST_HEALTH = 100000

-- player id -> { chosen, ready, open }. `chosen` once they are who and where
-- they chose to be, `ready` once this resource runs in their game. Both make
-- it `open`: they have their record, and what they send is saved.
local sessions = {}

local function within(v, least, most)
    return math.type(v) == "integer" and v >= least and v <= most
end

-- A clean copy of what a player's game sent, or nil if it can't be right.
local function checked(r)
    if type(r) ~= "table" or type(r.weapons) ~= "table" then
        return nil
    end
    if (r.cash ~= nil and not within(r.cash, 0, MOST_MONEY))
        or (r.bank ~= nil and not within(r.bank, 0, MOST_MONEY))
        or (r.health ~= nil and not within(r.health, 1, MOST_HEALTH))
        or #r.weapons > MOST_WEAPONS then
        return nil
    end
    local weapons = {}
    for i, w in ipairs(r.weapons) do
        if type(w) ~= "table" or not within(w.hash, 1, 0xFFFFFFFF)
            or (w.ammo ~= nil and not within(w.ammo, 0, MOST_AMMO)) then
            return nil
        end
        weapons[i] = { hash = w.hash, ammo = w.ammo }
    end
    return { cash = r.cash, bank = r.bank, health = r.health, weapons = weapons }
end

local function open(player)
    local session = sessions[player]
    if not session or session.open or not (session.chosen and session.ready) then
        return
    end
    local identity = Players.identity(player)
    if not identity then
        return
    end
    local ok, record = pcall(function()
        local text = Storage.get(identity)
        if not text then
            return false -- their first visit
        end
        return checked(Json.decode(text)) or error("it isn't a record")
    end)
    if not ok then
        -- Not opened, so an unreadable record isn't written over.
        Log.error(("what %s carried can't be read, so nothing is saved this visit: %s"):format(identity, tostring(record)))
        return
    end
    session.open = true
    Net.toClient(player, "playersave:restore", record)
end

Net.expose("playersave:ready", { args = {}, rate = "1/s" })
Net.expose("playersave:save", { args = { "table" }, rate = "2/s" })

Events.on("player:joining", function(_, player)
    sessions[player] = sessions[player] or {}
end)

Events.on("playersave:ready", function(ctx)
    local session = sessions[ctx.source]
    if not session then
        -- Here before this resource started: they chose long ago. If they are
        -- choosing right now, their things follow them to the new character.
        session = { chosen = true }
        sessions[ctx.source] = session
    end
    session.ready = true
    open(ctx.source)
end)

Events.on("spawn:playerSpawned", function(_, player)
    local session = sessions[player] or {}
    sessions[player] = session
    session.chosen = true
    open(player)
end)

Events.on("playersave:save", function(ctx, sent)
    local session = sessions[ctx.source]
    local identity = session and session.open and Players.identity(ctx.source)
    if not identity then
        return
    end
    local record = checked(sent)
    if not record then
        return Log.warn(("player %d sent a record that can't be right: not saved"):format(ctx.source))
    end
    local ok, err = pcall(function()
        Storage.set(identity, Json.encode(record))
    end)
    if not ok then
        Log.error(("what %s carries can't be saved: %s"):format(identity, tostring(err)))
    end
end)

Events.on("player:dropped", function(_, player)
    sessions[player] = nil
end)
