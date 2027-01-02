--[[
    The rules every behavior shares, so none re-implements them:
      can.use(a, g)            is action `a` usable right now (cost, recast, ailments, gates)
      can.reach(a, u)          can `a` land on unit `u` (target kind, alive, in range)
      can.in_party(u)          is `u` in your party: area effects from you land on no one else
      can.charmed(u)           is `u` charmed: the enemy's, left out of support until it wears off
      can.together(c, u)       does an area effect aimed at `c` land on `u` (the same party)
      can.command(a, u, j, bt, at) the chat command that does it
      can.spare_hp(a, g, cfg)  can you pay what `a` costs in HP
      can.tp(a, g)             the TP `a` needs from you now
      can.tp_kept(h, use)      the TP to leave when spending it on `use` (heal.tp_reserve)
      can.spare_tp(a, g, h, use) can `a` spend its TP on `use` and leave that
      can.tools(a, g)          how many casts of `a` the tools you carry pay for
      can.gate(a, g)           'combat' | 'idle' | nil: when `a` may go, built in or set on its row
    `a` is a catalog record, `u` a unit and `g` the snapshot from core/game.lua.
]]--

local settings = require('core.settings')
local CHARM = require('core.status').CHARM
local util = require('core.util')

local can = {}

can.THROTTLE = 1.1        -- seconds from one send to the next: long enough for the server's answer to the first
-- Seconds after your action resolves before the next: as long as the server turns one down (CatsEyeXI's src/map/ai:
-- controllers/player_controller.cpp's canAct, and each state's CanChangeState), and 0.1 for lag. The server sees an
-- animation end only at an update, one every TICK, and resolves the action at one too: a cast's 2.0 or 4.0, counted
-- from its cast time's end, is over exactly 5 or 10 updates after it resolves.
local TICK, LAG = 0.4, 0.1
can.SPELL_THROTTLE = 2.5 + LAG  -- a spell that landed: canAct's 2.5, past its animation's 2.0
can.WAITS = {
    slow = 4.0 + LAG,             -- one of can.SLOW_SPELLS, landed or cut short
    cut = 2.0 + LAG,              -- any other cast cut short: its animation still runs, though canAct doesn't count it
    ws = 2.0 + TICK + LAG,        -- a weapon skill: its 2.0 counts from the update it resolves at, so the 6th ends it
    ws_start = 2.0 + 2 * TICK + LAG,  -- ...from its start, up to an update before: one out of range, or whose target died,
                                  -- holds you as long and sends no finish
    ranged = 3 * TICK + LAG,      -- a ranged attack: the weapon put away, 1.0, over by the third update
    lost = TICK + LAG,            -- a cast whose target died: past the end of its cast time and animation (core/packets.lua)
    other = TICK + LAG,           -- an ability or an item: nothing held, but what it did is seen by the next update
}
-- The spells whose animation is 4.0 s, not 2.0 (sql/spell_list.sql's animationTime), those no job has yet too: blue
-- magic from Tempestuous Upheaval to Sinker Drill and from Droning Whirlwind to Blistering Roar, Blizzara, Distract II,
-- Frazzle and II, Reraise IV to the storms II (the tier VI nukes, Enlight II and Endark II between), the Threnodies II
-- and Drain III.
can.SLOW_SPELLS = {}
for _, r in ipairs({ { 701, 714 }, { 744, 746 }, { 830, 830 }, { 842, 844 }, { 848, 864 }, { 871, 878 }, { 880, 880 } }) do
    for id = r[1], r[2] do can.SLOW_SPELLS[id] = true end
end

-- Valid-target flags (spell/ability Targets). ALLY is a player outside your
-- party, in your alliance or not: Cure, Protect, Haste, the -na spells and
-- Raise have it; Regen, Erase, Curaga don't.
local SELF, PARTY, ALLY, ENEMY, CORPSE = 1, 4, 8, 32, 128
local ENGAGED = 1  -- entity status, your pet's

-- Range index -> yalms: index * multiplier (the client's lookup); 13+ are self-range.
local RANGE_MULT = { [2] = 1.70, [3] = 1.490909, [4] = 1.44, [5] = 1.377778, [6] = 1.30, [7] = 1.20,
    [8] = 1.30, [9] = 1.377778, [10] = 1.45, [11] = 1.490909, [12] = 1.70 }
function can.yalms(index)
    return index * (RANGE_MULT[index] or 1)
end

local function has(flags, bit_) return bit.band(flags, bit_) ~= 0 end

-- Whether `set` (status id -> true) holds any of `ids`.
function can.any(set, ids)
    for _, id in ipairs(ids or {}) do if set[id] then return true end end
    return false
end
local any = can.any

-- Whether `u` shows none of `a`'s statuses (`status`, a list, stands in for them
-- when given); true for one with no status that can be read (Boost).
function can.lacks(a, u, status)
    return not (a.status and any(u.buffs, status or a.status))
end

-- Whether `u` is charmed: the enemy's until it wears off. Nothing of yours goes on them
-- then (core/engine.lua leaves them out of support).
function can.charmed(u) return any(u.buffs or {}, CHARM) end

-- Yalms between two units (or a unit and the pet); unknown positions are far apart.
function can.dist(a, b)
    if a == b then return 0 end
    if not (a.pos and b.pos) then return math.huge end
    local dx, dy, dz = a.pos[1] - b.pos[1], a.pos[2] - b.pos[2], a.pos[3] - b.pos[3]
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Whether `u` is within the area of your pet's move `a`, which goes off around the pet (a ward, Spring Water).
function can.near_pet(a, g, u) return g.pet ~= nil and can.dist(g.pet, u) <= can.yalms(a.area) end

-- Whether `u` is within `radius` yalms of you: you always are, one not drawn never.
function can.near(u, radius) return u.kind == 'self' or (u.dist or math.huge) <= radius end

-- Whether you can pay `a`'s HP price: one that costs HP (Devotion, Spirit Link)
-- only over your danger line, one that trades HP for MP (Convert) only while it gains.
function can.spare_hp(a, g, cfg)
    if a.costs_hp and g.me.hpp < cfg.heal.danger then return false end
    return not a.swaps or g.me.hp > g.me.mp
end

-- Aimed at your battle target (Drain, Aspir, Absorb-): the effect lands on you.
function can.at_enemy(a) return a.targets == ENEMY end
-- Only ever on you (Protectra, Esuna, most job abilities).
function can.self_only(a) return a.targets == SELF end
-- Lands on no player but you, whatever else its flags allow (Spur and Spirit Bond: you and your pet).
function can.only_you(a) return has(a.targets, SELF) and not has(a.targets, PARTY + ALLY) end
-- Can go on a player outside your party (the alliance's other parties, a tracked player).
function can.outside(a) return has(a.targets, ALLY) end
-- A heal that wakes a sleeper it lands on (behaviors/wake.lua): not a pet's, nor one aimed at the enemy (Drain).
function can.wakes(a) return a.wakes == true and not a.pet and not can.at_enemy(a) end

-- Which party of the alliance `u` is in: 1 yours (you, members, trusts, your
-- pet), 2 for slots 6-11, 3 for 12-17; nil for a tracked player, whose party
-- is unknown.
function can.party(u)
    if u.kind == 'tracked' then return nil end
    return u.kind == 'alliance' and (u.slot < 12 and 2 or 3) or 1
end

function can.in_party(u) return can.party(u) == 1 end

-- An area effect lands on the target's party: one from you or a member
-- (Curaga, Esuna, Protectra) never reaches the alliance's other parties or a
-- tracked player; one aimed at someone else (a Cure spread by Majesty or
-- Accession, a -na by Divine Veil) lands on their party alone.
function can.together(centre, u)
    local p = can.party(centre)
    return p ~= nil and p == can.party(u)
end

-- core.jobs is required on first use, not above: the job modules require this file.
local jobs
local function hook(field, ...)
    jobs = jobs or require('core.jobs')
    return jobs.first(field, ...)
end

-- The TP `a` needs from you now: its own, unless a job module waives some
-- (core/jobs.lua: `tp`, Trance's).
function can.tp(a, g) return hook('tp', a, g) or math.max(a.tp or 0, 0) end

-- The TP to leave when spending it on `use` (a healing band, or 'remove'): heal.tp_reserve while its chip
-- is on (heal.tp_keep, core/settings.lua), else none. Waking has no chip: it keeps none.
function can.tp_kept(h, use)
    return h.tp_keep[use] and h.tp_reserve or 0
end

-- Whether `a` can spend its TP on `use` now and leave what that keeps. A free one (Trance) always can.
function can.spare_tp(a, g, h, use)
    local tp = can.tp(a, g)
    return tp == 0 or g.me.tp - tp >= can.tp_kept(h, use)
end

-- How many casts of `a` (one with a `tool`) the tools you carry pay for
-- (core/jobs.lua: `tools`); else the tool itself, counted in your inventory.
function can.tools(a, g) return hook('tools', a, g) or (g.items or {})[a.tool] or 0 end

-- The gate `a` has built in, which no setting changes: its own (core/knowledge.lua: Berserk in combat, Spectral Jig
-- out of it), or combat for one aimed at the enemy, which needs a battle target anyway. nil when it has none.
function can.built_gate(a)
    return a.gate or can.at_enemy(a) and 'combat' or nil
end

-- When `a` may go: 'combat' (only in combat), 'idle' (only out of it) or nil (any time). Its own gate, else the one
-- its row is set to (cfg.gates by row key, core/settings.lua), which engine.decide and model.build lay on the snapshot
-- as `g.gates`. One aimed at the enemy takes none: its battle target already says. Nor does a modifier (a chip on a
-- buff row, not a row): SCH's Accession shares its key with Heal's Accession row, whose gate isn't the buff's.
function can.gate(a, g)
    if a.gate or can.at_enemy(a) or a.role == 'modifier' then return a.gate end
    return g.gates and g.gates[settings.key(a)] or nil
end

-- Whether `a` can be used now, else false and why.
function can.use(a, g)
    if a.kind == 'ma' and g.silenced then return false, 'silenced' end
    if (a.kind == 'ja' or a.kind == 'pet') and g.amnesia then return false, 'amnesia' end
    if (a.mp or 0) > g.me.mp or a.mpp and (g.me.mpp or 0) < a.mpp then return false, 'MP' end
    if can.tp(a, g) > g.me.tp then return false, 'TP' end
    if a.ammo and not util.contains(a.ammo, g.ammo) then return false, 'no ammo' end
    if a.tool and can.tools(a, g) == 0 then return false, 'no tools' end
    if a.kind == 'item' and not (g.items and g.items[a.id]) then return false, 'none left' end
    -- An Addendum spell can go through Enlightenment instead (core/catalog.lua), fired first by the engine.
    if a.requires and not any(g.me.buffs, a.requires) and not (a.via and can.use(a.via, g)) then
        return false, 'needs ' .. (a.names and a.names[a.requires[1]] or 'a status')
    end
    for _, id in ipairs(a.blocked_by or {}) do
        if g.me.buffs[id] then return false, 'blocked by ' .. (a.names and a.names[id] or 'a status') end
    end
    local gate = can.gate(a, g)
    if gate == 'combat' and not g.combat then return false, 'combat only' end
    if gate == 'idle' and g.combat then return false, 'idle only' end
    if a.pet then
        if not g.pet then return false, 'no pet' end
        if a.pet_range and (g.pet.dist or math.huge) > a.pet_range then return false, 'pet too far' end
        if type(a.pet) == 'table' and not util.contains(a.pet, g.pet.name) then return false, 'wrong pet' end
        if a.pet_fights and g.pet.status ~= ENGAGED then return false, 'pet not fighting' end
    end
    -- Catalogued by level though the server lists it only at times (core/catalog.lua):
    -- goes only once the client lists it (a jug's Ready move it lacks, a merit not taken).
    if a.hidden and g.listed and not g.listed(a) then return false, 'not listed' end
    if can.at_enemy(a) then
        if not (g.bt and g.bt.mob) then return false, 'no battle target' end
        if g.bt.dist > can.yalms(a.range) then return false, 'target out of range' end
    end
    local wait = g.recast(a)
    if wait > 0 then return false, ('recast %.1fs'):format(wait), wait end
    return true
end

can.HOLD_MAX = 15  -- seconds: a heal this close to ready is worth waiting for (behaviors/heal.lua, wake.lua)

-- A Curaga or Cura: healing magic with an area of its own.
local HEALING = 33  -- spell skill
function can.curaga(a) return a.kind == 'ma' and a.skill == HEALING and a.area > 0 end

-- Whether `a` can land on unit `u`. Revives want a corpse; everything else the living.
function can.reach(a, u)
    if not u.in_zone then return false end
    if can.at_enemy(a) then return u.kind == 'self' end  -- Drain heals the caster
    if a.role == 'revive' then
        if u.alive or not has(a.targets, CORPSE) then return false end
    elseif not u.alive then
        return false
    end
    if u.kind == 'self' then return has(a.targets, SELF) end
    return has(a.targets, can.in_party(u) and PARTY or ALLY) and can.near(u, can.yalms(a.range))
end

-- A member of your party (slots 1-5) or of the alliance's other parties (6-17) as the client's placeholder:
-- <p1>-<p5>, <a10>-<a15>, <a20>-<a25>.
local function slot_tag(slot)
    if slot <= 5 then return '<p' .. slot .. '>' end
    return ('<a%d%d>'):format(1 + math.floor((slot - 6) / 6), (slot - 6) % 6)
end

-- '/ma "Cure IV" 12345678': everyone by server id, you included, as v2 aims its
-- single-target heals and buffs (a trust's name isn't its own: another player's
-- Kupipi, the NPC Kupipi); an action only ever on you (Divine Seal) as <me>,
-- enemies as <bt>. One whose id the client hasn't filled in yet (just joined,
-- zoning) goes as their party slot, you as <me>. A mob another
-- party of the alliance claimed (`bt.claimed`, core/game.lua) has no <bt> and
-- goes by server id too. In Japanese, the name is the DAT's Japanese one; the
-- second result is true when there is none, so the English one went instead
-- (the Japanese client won't take it). `at` names the enemy instead (<t>: the
-- pet sent at your own target, behaviors/pet.lua).
-- ponytail: in game on 2026-11-02 under VanaCore the client refused every numeric target with "...A command error occurred.", a player's (/ma "Cure V" 2) and an NPC's long id alike (6561657); v2 aims by id under Ashita. Confirm ids land under VanaCore, judging by a command's first send (tools/gm.lua: the chat box refuses a line within ~1.5 s of the last, and a refused one is resent every 1.1 s).
function can.command(a, u, japanese, bt, at)
    local name, english = util.spelled(a.name, a.jp, japanese)
    local target
    if can.at_enemy(a) then
        target = at or bt and bt.claimed and tostring(bt.sid) or '<bt>'
    elseif u == nil or u.kind == 'self' and can.self_only(a) then
        target = '<me>'
    elseif (u.sid or 0) > 0 then
        target = tostring(u.sid)
    elseif u.kind == 'self' then
        target = '<me>'
    else
        target = (u.slot or 0) > 0 and slot_tag(u.slot) or u.name or ''
    end
    return ('/%s "%s" %s'):format(a.kind, name, target), english
end

return can
