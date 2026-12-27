-- The game's half: says what the player carries, and gives it back.
--
-- Becoming another character makes a new ped, with no weapons, cash or bank
-- account. So everything is given back to each new ped, at login and after
-- /character alike, and nothing is saved from a ped until it has been.
-- Whatever isn't back yet is still owed, and is saved as it was.

local EVERY_MS = 2000      -- between looks at what they carry
local STEP_MS = 250
local SETTLE_MS = 1500     -- a ped must stay this long before it is given anything
local FROZEN_MS = 60000    -- longest to wait for a ped that is held still
local RESPAWN_MS = 5000    -- after a death, for the game to do what it does
local BOOKED_MS = 3000     -- a balance still for this long has been booked
local WEAPON_TRIES = 3

local kept             -- the record: nil until the server answers, false on a first visit
local run              -- { ped, owed = { cash, bank, weapons } }: the ped being looked after
local sent             -- the last record sent, as text
local seen             -- the last look's weapons and money, as text

local function me()
    local ok, ped = pcall(PLAYER.PlayerPedId)
    return ok and ped ~= 0 and ped or nil
end

local function dead(ped)
    local ok, yes = pcall(ENTITY.IsEntityDead, ped)
    return not ok or yes
end

-- The Spawn mod holds the player still while they choose.
local function frozen(ped)
    local ok, yes = pcall(ENTITY.IsEntityFrozen, ped)
    return ok and yes
end

local function has(ped, weapon)
    return WEAPON.HasPedGotWeapon(ped, weapon, -1, false)
end

-- The kind of ammo a weapon takes, or nil for none.
local function ammoKind(ped, weapon)
    local kind = WEAPON.GetPedAmmoTypeFromWeapon(ped, weapon)
    return kind and kind & 0xFFFFFFFF ~= 0 and kind or nil
end

-- Giving back ------------------------------------------------------------------

-- Whether `ped` stays the player, alive and free to move, for a moment.
local function settled(ped)
    local calm, waited = 0, 0
    while calm < SETTLE_MS do
        Thread.sleep(STEP_MS)
        waited = waited + STEP_MS
        if me() ~= ped or dead(ped) then
            return false
        end
        calm = (waited < FROZEN_MS and frozen(ped)) and 0 or calm + STEP_MS
    end
    return true
end

local function balance(kind)
    local ok, money = pcall(LocalPlayer.money)
    return ok and money[kind] or nil
end

-- Waits for a payment the game took: it books it a moment later, sometimes in
-- steps. It is never paid twice, so this waits as long as it takes.
local function booked(r, kind, before, target)
    local last, still = before, 0
    while run == r do
        Thread.sleep(STEP_MS)
        local now = balance(kind)
        if now == target then
            return
        end
        still = now == last and still + STEP_MS or 0
        last = now
        -- Not the target, but no longer moving: they spent or earned some.
        if now and now ~= before and still >= BOOKED_MS then
            return
        end
    end
end

local function repay(r, kind, set)
    local target, warned = r.owed[kind], false
    while run == r do
        local now = balance(kind)
        if now == target then
            break
        end
        local ok, err
        if now then
            ok, err = pcall(set, target)
            if ok then
                booked(r, kind, now, target)
                break
            end
        else
            err = "there is none yet"
        end
        if kind == "bank" then
            pcall(LocalPlayer.openBank) -- in steps: again each second
        end
        if not warned and now then
            Log.warn(("giving back their %s: %s"):format(kind, tostring(err)))
            warned = true
        end
        Thread.sleep(1000)
    end
    if run == r then
        r.owed[kind] = nil
    end
end

local function giveWeapon(r, w)
    for _ = 1, WEAPON_TRIES do
        if run ~= r or me() ~= r.ped then
            return false
        end
        if has(r.ped, w.hash) or pcall(Peds.giveWeapon, r.ped, w.hash) then
            return true
        end
        Thread.sleep(1000)
    end
    return false
end

local function giveBack(r)
    if kept.health then
        pcall(function()
            local most = ENTITY.GetEntityMaxHealth(r.ped, false)
            ENTITY.SetEntityHealth(r.ped, math.min(kept.health, most), 0, false, false)
        end)
    end
    for _, w in ipairs(kept.weapons) do
        giveWeapon(r, w)
        if run ~= r or me() ~= r.ped then
            return
        end
    end
    -- Ammo after all the weapons, since some share a kind and each new one
    -- brings some. What isn't there now, refused or pushed out, stays owed.
    for _, w in ipairs(kept.weapons) do
        if not has(r.ped, w.hash) then
            r.owed.weapons[#r.owed.weapons + 1] = w
            Log.warn(("couldn't give back weapon 0x%08X: it stays saved for next time"):format(w.hash))
        elseif w.ammo then
            local kind = ammoKind(r.ped, w.hash)
            if kind then
                WEAPON.SetPedAmmoByType(r.ped, kind, w.ammo, 0)
            end
        end
    end
    if #kept.weapons > 0 then
        local fists = WEAPON.GetDefaultUnarmedWeaponHash(r.ped)
        WEAPON.SetCurrentPedWeapon(r.ped, fists, true, 0, false, false, 0)
    end
    -- Money last: if anything above fails, all of it is tried again, and money
    -- on its way must not be paid twice.
    for _, kind in ipairs({ "cash", "bank" }) do
        if kept[kind] then
            r.owed[kind] = kept[kind]
            local set = kind == "cash" and LocalPlayer.setCash or LocalPlayer.setBank
            Thread.spawn(function() repay(r, kind, set) end)
        end
    end
end

-- Saving -----------------------------------------------------------------------

-- What they carry, with what they are still owed, and two texts to compare it
-- by: all of it, and only the weapons and money.
local function look(r)
    local ped, owed, before = r.ped, r.owed, kept or {}
    local record = { weapons = {} }
    local ok, money = pcall(LocalPlayer.money)
    -- A game that can't read money keeps what was saved.
    if ok then
        record.cash = owed.cash or money.cash
        record.bank = owed.bank or money.bank or before.bank
    else
        record.cash, record.bank = before.cash, before.bank
    end
    record.health = ENTITY.GetEntityHealth(ped)
    if record.health <= 0 then
        return nil
    end
    for _, known in ipairs(WEAPONS) do
        local hash = known[1]
        if has(ped, hash) then
            local kind = ammoKind(ped, hash)
            record.weapons[#record.weapons + 1] = {
                hash = hash,
                ammo = kind and math.max(0, WEAPON.GetPedAmmoByType(ped, kind)) or nil,
            }
        end
    end
    for _, w in ipairs(owed.weapons) do
        if not has(ped, w.hash) then
            record.weapons[#record.weapons + 1] = w
        end
    end
    local things = { tostring(record.cash), tostring(record.bank) }
    local all = { tostring(record.health) }
    for _, w in ipairs(record.weapons) do
        things[#things + 1] = tostring(w.hash)
        all[#all + 1] = tostring(w.ammo)
    end
    things = table.concat(things, " ")
    return record, things .. "|" .. table.concat(all, " "), things
end

local function save(r)
    local record, all, things = look(r)
    if not record or me() ~= r.ped or dead(r.ped) then
        return
    end
    -- Weapons and money must be the same twice running, so that a moment when
    -- the game has them nowhere isn't saved as having lost them.
    local steady = things == seen
    seen = things
    if steady and all ~= sent then
        Net.toServer("playersave:save", record)
        kept, sent = record, all
    end
end

local function step()
    local ped = me()
    if not ped then
        return
    end
    if dead(ped) then
        seen = nil
        Thread.sleep(RESPAWN_MS)
        return
    end
    if not run or run.ped ~= ped then
        run, seen = nil, nil
        if not settled(ped) then
            return
        end
        local r = { ped = ped, owed = { weapons = {} } }
        run = r
        if kept then
            local ok, err = pcall(giveBack, r)
            if not ok then
                run = nil -- from the start again at the next look
                error(err, 0)
            end
        end
        return
    end
    save(run)
end

Events.on("playersave:restore", function(_, record)
    kept = record
end)

Thread.spawn(function()
    Net.toServer("playersave:ready")
    while true do
        if kept ~= nil then
            local ok, err = pcall(step)
            if not ok then
                Log.warn(tostring(err))
            end
        end
        Thread.sleep(EVERY_MS)
    end
end)
