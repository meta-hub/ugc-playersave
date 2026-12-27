-- The server half against a fake host: lua tests/server.lua .   (any Lua 5.4)
local dir = arg[1]
local store = {}
local function check(cond, msg) if not cond then error("FAIL: " .. msg, 2) end print("ok  " .. msg) end

local function boot()
    local handlers, sent, saved = {}, {}, {}
    local env = setmetatable({}, { __index = _G })
    env.Storage = { get = function(k) return store[k] end, set = function(k, v) store[k] = v end }
    -- Records by reference: the real Json is the engine's business.
    env.Json = { encode = function(v) return v end, decode = function(v) return v ~= "junk" and v or error("bad json") end }
    env.Net = { expose = function() end, toClient = function(p, name, r) sent[#sent + 1] = { p = p, name = name, r = r } end }
    env.Events = { on = function(name, fn) handlers[name] = fn end }
    env.Players = { identity = function(p) return "ID" .. p end }
    env.Log = { warn = function() end, error = function() end }
    assert(loadfile(dir .. "/server.lua", "t", env))()
    return function(name, source, ...) handlers[name]({ source = source }, ...) end, sent
end

local mine = { cash = 120, bank = 5000, health = 180, weapons = { { hash = 0x5875B5DC, ammo = 40 }, { hash = 0x8D6185FC } } }

local fire, sent = boot()
fire("player:joining", 0, 1)
fire("playersave:ready", 1)
check(#sent == 0, "nothing before the character is chosen")
fire("playersave:save", 1, mine)
check(store.ID1 == nil, "nothing is saved before it either")
fire("spawn:playerSpawned", 0, 1, "cs_x")
check(#sent == 1 and sent[1].r == false, "a first visit has nothing to give back")
fire("playersave:save", 1, mine)
check(store.ID1.cash == 120 and store.ID1.weapons[1].ammo == 40, "then what they carry is saved")
fire("spawn:playerSpawned", 0, 1, "cs_x")
check(#sent == 1, "the same visit gets it once")

for name, bad in pairs({
    negative = { cash = -5, weapons = {} },
    fraction = { cash = 1.5, weapons = {} },
    huge = { cash = 1, bank = 1e15 // 1 | 0, weapons = {} },
    dead = { cash = 1, health = 0, weapons = {} },
    noweapons = { cash = 1 },
    badweapon = { cash = 1, weapons = { { hash = "x" } } },
    badammo = { cash = 1, weapons = { { hash = 5, ammo = -1 } } },
}) do
    fire("playersave:save", 1, bad)
    check(store.ID1.cash == 120, "refused: " .. name)
end

fire("player:dropped", 0, 1)
fire("playersave:save", 1, { cash = 0, weapons = {} })
check(store.ID1.cash == 120, "nothing is saved after they left")

fire, sent = boot()
fire("player:joining", 0, 1)
fire("spawn:playerSpawned", 0, 1, "cs_x")
check(#sent == 0, "chosen, but this resource isn't up in their game yet")
fire("playersave:ready", 1)
check(#sent == 1 and sent[1].r.bank == 5000 and #sent[1].r.weapons == 2, "given back after a server restart")

fire, sent = boot()
fire("playersave:ready", 1)
check(#sent == 1 and sent[1].r.cash == 120, "restarted while they play: given back at once")

store.ID2 = "junk"
fire("player:joining", 0, 2)
fire("playersave:ready", 2)
fire("spawn:playerSpawned", 0, 2, "cs_x")
fire("playersave:save", 2, mine)
check(#sent == 1 and store.ID2 == "junk", "an unreadable record is never written over")
print("server: all passed")
