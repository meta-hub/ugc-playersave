-- The game's half against a fake game with a clock: lua tests/client.lua .
-- (any Lua 5.4). Payments are booked late and in steps, as the game does.
local dir = arg[1]
local function check(cond, msg) if not cond then error("FAIL: " .. msg, 2) end print("ok  " .. msg) end
local PISTOL, SMG, KNIFE = 0x5875B5DC, 0x42A2194A, 0x8D6185FC

local function boot()
    local w = { now = 0, saves = {}, player = 1, peds = {}, handlers = {}, sleepers = {}, refuse = {}, paid = 0, late = {} }
    function w.ped(id) w.peds[id] = { guns = {}, ammo = {}, cash = 0, health = 200, account = 0 } w.player = id end
    w.ped(1)
    local function P() return w.peds[w.player] end
    local env = setmetatable({}, { __index = _G })
    local function start(fn, ...)
        local co = coroutine.create(fn)
        local function go(...)
            local ok, ms = coroutine.resume(co, ...)
            assert(ok, ms)
            if coroutine.status(co) ~= "dead" then w.sleepers[#w.sleepers + 1] = { at = w.now + math.max(ms, 1), go = go } end
        end
        go(...)
    end
    function w.run(ms)
        local till = w.now + ms
        while true do
            local best
            for i, s in ipairs(w.sleepers) do if s.at <= till and (not best or s.at < w.sleepers[best].at) then best = i end end
            if not best then break end
            local s = table.remove(w.sleepers, best)
            w.now = s.at
            s.go()
        end
        w.now = till
    end
    function w.after(ms, fn) w.sleepers[#w.sleepers + 1] = { at = w.now + ms, go = fn } end
    env.Thread = { sleep = function(ms) coroutine.yield(ms) end, spawn = function(fn) start(fn) end }
    env.Events = { on = function(n, fn) w.handlers[n] = fn end }
    env.Net = { toServer = function(n, r) if n == "playersave:save" then w.saves[#w.saves + 1] = r end end }
    env.Log = { warn = function() end, info = function() end }
    env.PLAYER = { PlayerPedId = function() return w.player end }
    env.ENTITY = {
        IsEntityDead = function(p) return w.peds[p].dead == true end,
        IsEntityFrozen = function(p) return w.peds[p].frozen == true end,
        GetEntityHealth = function(p) return w.peds[p].health end,
        GetEntityMaxHealth = function() return 200 end,
        SetEntityHealth = function(p, h) w.peds[p].health = h end,
    }
    env.WEAPON = {
        HasPedGotWeapon = function(p, h) if w.broken then error("native") end return w.peds[p].guns[h] == true end,
        -- Pistols and SMGs share a kind here; it comes back signed.
        GetPedAmmoTypeFromWeapon = function(_, h) return h == KNIFE and 0 or -77 end,
        GetPedAmmoByType = function(p, k) return w.peds[p].ammo[k] or 0 end,
        SetPedAmmoByType = function(p, k, n) w.peds[p].ammo[k] = n end,
        GetDefaultUnarmedWeaponHash = function() return 9 end,
        SetCurrentPedWeapon = function(p, h) w.peds[p].held = h end,
    }
    env.Peds = { giveWeapon = function(p, h)
        coroutine.yield(100)
        if w.refuse[h] then error("refused") end
        w.peds[p].guns[h], w.peds[p].ammo[-77], w.peds[p].held = true, 12, h
    end }
    local function pay(field, target)
        local ped = P()
        local n = target - ped[field]
        w.paid = w.paid + 1
        w.after(800, function() ped[field] = ped[field] + n // 2 end)
        w.after(1600, function() ped[field] = ped[field] + (n - n // 2) end)
    end
    env.LocalPlayer = {
        money = function() return { cash = P().cash, bank = P().account == 2 and P().bank or nil } end,
        setCash = function(n) if w.noCash then error("refused") end pay("cash", n) end,
        setBank = function(n) assert(P().account == 2, "no account") pay("bank", n) end,
        openBank = function() local p = P() p.account = math.min(2, p.account + 1) p.bank = p.bank or 0 return p.account == 2 end,
    }
    assert(loadfile(dir .. "/weapons.lua", "t", env))()
    assert(loadfile(dir .. "/client.lua", "t", env))()
    function w.restore(r) start(w.handlers["playersave:restore"], {}, r) end
    function w.last() return w.saves[#w.saves] end
    return w, P
end
local function gun(r, h) for _, g in ipairs(r.weapons) do if g.hash == h then return g end end end
local function record() return { cash = 900, bank = 5000, health = 150, weapons = { { hash = PISTOL, ammo = 60 }, { hash = SMG, ammo = 60 }, { hash = KNIFE } } } end

local w, P = boot()
w.run(10000)
check(#w.saves == 0, "nothing is saved until the server answers")
w.restore(record())
w.run(20000)
check(P().cash == 900 and P().bank == 5000 and w.paid == 2, "cash and bank are back, each paid once")
check(P().guns[PISTOL] and P().guns[SMG] and P().guns[KNIFE] and P().ammo[-77] == 60, "weapons are back, with their ammo")
check(P().health == 150 and P().held == 9, "health is back, and the weapons are put away")
for _, s in ipairs(w.saves) do
    if s.cash ~= 900 or s.bank ~= 5000 or #s.weapons ~= 3 then error("FAIL: a half-restored player was saved") end
end
check(true, "no half-restored player was ever saved")

P().cash, P().ammo[-77], P().guns[KNIFE] = 750, 31, nil
w.run(6000)
check(w.last().cash == 750 and gun(w.last(), PISTOL).ammo == 31 and not gun(w.last(), KNIFE), "spending, shooting and dropping are saved")
local n = #w.saves
w.run(20000)
check(#w.saves == n, "nothing is sent while nothing changes")

w.ped(2)
P().frozen = true
w.run(30000)
check(#w.saves == n and not P().guns[PISTOL], "while they choose another character, nothing is given or saved")
P().frozen = false
w.run(20000)
check(P().cash == 750 and P().bank == 5000 and P().guns[SMG] and P().ammo[-77] == 31, "the new character has it all")
check(w.last().cash == 750 and #w.last().weapons == 2, "and the record is as it was")

P().dead = true
P().cash = 0
n = #w.saves
w.run(15000)
check(#w.saves == n, "nothing is saved while dead")
P().dead = false
w.run(15000)
check(w.last().cash == 0, "after it, what the game left them is")

w, P = boot()
w.refuse[SMG], w.noCash = true, true
w.restore(record())
w.run(40000)
check(w.last() and w.last().cash == 900 and gun(w.last(), SMG).ammo == 60, "what the game refuses stays in the record")
w.noCash = false
w.run(10000)
P().cash = 950
w.run(8000)
check(w.last().cash == 950, "and cash is followed once it is back")

w, P = boot()
w.broken = true
w.restore(record())
w.run(20000)
check(#w.saves == 0 and w.paid == 0, "a failing native saves and pays nothing")
w.broken = false
w.run(20000)
check(P().guns[PISTOL] and P().cash == 900 and w.paid == 2, "then all of it is given, once")

w, P = boot()
w.restore(false)
P().cash = 40
w.run(10000)
check(w.last().cash == 40 and w.last().bank == nil and #w.last().weapons == 0, "a first visit saves what they have")
print("client: all passed")
