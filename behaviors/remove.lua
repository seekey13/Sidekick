--[[
    Debuff removal. For each member carrying something a removal clears, the most
    specific remover first: a targeted -na spell, then Erase, then an area cast on
    you (Esuna, clearing on those near you only what you have too: knowledge's
    `shared`; Winds of Promyvion; an avatar's, around the avatar: Spring Water,
    Soothing Ruby), then an item on you (opt-in: they cost gil). A remover only ever
    on you with no area (Chakra, Exuviation, items) clears only your own; an area one
    reaches your party only. A player
    named in cfg.remove.off is left alone, Doom too (someone else may see to them).
    Debuffs are switched by name (cfg.remove.skip: those left on everyone, unless that
    player has cfg.remove.own[name]). Items go by what they'd clear on you now: Doom first, then Silence if you cast,
    then the most of your statuses in one use; then cheap and specific first. An
    /item the server never answers (a locked or bazaar stack) holds items back
    ITEM_WAIT seconds. A remover that just had no effect on a status (someone else took
    it off, or it can't) leaves it be while the client still shows it (unit.futile,
    core/removal.lua); another remover may still try it.
    Divine Caress (a remove_mod row, opt-in) goes just before a -na spell when it can, fired
    first by the engine as a buff's modifiers are; never for someone Doomed, whose Cursna
    can't wait for it. A remover that costs TP (Healing Waltz) leaves heal.tp_reserve while
    its chip is on (can.spare_tp), and is named in mem.tp_held when that alone holds it back.
    While your first swing is waited for (g.opening, core/engine.lua) only Doom, on anyone, and your own Bind, which can
    keep you from that swing, are cleared, with no Divine Caress first.
]]--

local can = require('core.can')
local observed = require('core.observed')
local settings = require('core.settings')
local status = require('core.status')

local ESUNA_RADIUS = 10  -- yalms around you
local ITEM_WAIT = 4      -- seconds, as v2's item cooldown
local BIND, DOOM, SILENCE = status.BIND, status.DOOM, 6

-- Removal runs on a unit until they're switched off, by name as healing's skips:
-- it follows them from slot to slot.
local function served(rm, u)
    return (rm.off or {})[u.name] ~= true
end

-- The statuses left on `u`: their own set when they have one, else everyone's.
local function skip_of(rm, u)
    local mine = (rm.own or {})[u.name]
    if type(mine) == 'table' and mine.set then return mine.skip or {} end
    return rm.skip or {}
end

local function rank(a)
    if a.kind == 'item' then return 3 end
    if can.self_only(a) then return 2 end
    return #a.removes > 6 and 1 or 0
end

-- Whether `a` clears status `id` and it's one to remove on `u`: not one `a` just had
-- no effect on there (u.futile: the client still shows it, core/removal.lua).
local function wanted(a, id, u, skip)
    local futile = u.futile and u.futile[observed.key(a)]
    return u.buffs[id] and not skip[a.debuffs[id]] and not (futile and futile[id])
end

-- Whether `a` clears something on `u` that's to be removed. Esuna clears on those
-- near you only what you have too (server esuna.lua), so it's for those alone.
-- `opening`: only what can't wait for your first swing counts.
local function clears(a, u, skip, me, opening)
    for _, id in ipairs(a.removes) do
        local now = not opening or id == DOOM or id == BIND and u.kind == 'self'
        if now and wanted(a, id, u, skip) and not (a.shared and not me.buffs[id]) then return true end
    end
    return false
end

-- Whether area removal `a`, cast on you, reaches `u` of your party: near you, or for a pet's
-- (Spring Water, Soothing Ruby) within its area of the pet, as a pet's area heal (behaviors/heal.lua).
local function around(a, u, g)
    if not can.in_party(u) then return false end
    if a.pet then return can.near_pet(a, g, u) end
    return can.near(u, ESUNA_RADIUS)
end

-- What item `a` would do for you now: Doom weighs most, then Silence if you cast,
-- then one per status it clears. One that clears a single status at random
-- (Remedy Ointment) is sure only when you have just one of its; with more, it's
-- worth the share of them that are to be removed (one left on may be what it takes).
local function worth(a, me, skip)
    local w, n, m = 0, 0, 0
    for _, id in ipairs(a.removes) do
        if me.buffs[id] then n = n + 1 end
        if wanted(a, id, me, skip) then
            m = m + 1
            w = w + (id == DOOM and 1000 or id == SILENCE and me.uses_mp and 100 or 1)
        end
    end
    return a.one_of and n > 1 and m / n or w
end

-- The remove_mod rows that are on and go before `a` on `u`, or nil.
local function mods_for(a, u, mods)
    if u.buffs[DOOM] then return nil end
    local out
    for _, m in ipairs(mods) do
        if m.applies(a) then out = out or {}; out[#out + 1] = m end
    end
    return out
end

return function (g, cat, cfg, mem)
    local rm = cfg.remove or {}
    local mods = g.opening and {} or settings.enabled(cat, cfg, 'remove_mod')
    local removers, worths = settings.enabled(cat, cfg, 'remove'), {}
    local mine = skip_of(rm, g.me)
    for _, a in ipairs(removers) do worths[a] = a.kind == 'item' and worth(a, g.me, mine) or 0 end
    table.sort(removers, function (a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        if worths[a] ~= worths[b] then return worths[a] > worths[b] end
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.id < b.id
    end)
    -- The last /item, while nothing has come back from it (a finish or an interrupt).
    local unanswered = mem.item_at and (g.finished or -math.huge) < mem.item_at and g.now - mem.item_at < ITEM_WAIT
    for _, u in ipairs(g.units) do
        if u.alive and u.in_zone and served(rm, u) then
            local skip = skip_of(rm, u)
            for _, a in ipairs(removers) do
                if clears(a, u, skip, g.me, g.opening) and not (unanswered and a.kind == 'item') and can.use(a, g) then
                    local intent
                    if can.self_only(a) then
                        if u.kind == 'self' and a.area == 0 then
                            intent = { action = a, why = u.name }
                            if a.kind == 'item' then intent.sent = function (now) mem.item_at = now end end
                        elseif a.area > 0 and around(a, u, g) then
                            intent = { action = a, why = ('%s near you'):format(u.name) }
                        end
                    elseif can.reach(a, u) then
                        intent = { action = a, target = u, mods = mods_for(a, u, mods), why = u.name }
                    end
                    -- Healing Waltz leaves heal.tp_reserve while its chip is on; /sk plan names it (core/engine.lua).
                    if intent and can.spare_tp(a, g, cfg.heal, 'remove') then return intent end
                    if intent then mem.tp_held = mem.tp_held or { action = a } end
                end
            end
        end
    end
end
