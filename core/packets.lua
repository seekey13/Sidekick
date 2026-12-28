--[[
    What the game tells us only through packets:
      - when your own cast or item use starts, finishes or is interrupted (the cast lock and
        the post-action throttle in core/engine.lua),
      - statuses gained and lost by units with no readable status list
        (core/buffs.lua), and a player's charm by their update (0x00D),
      - what your own heals restored and where your Regens landed (core/observed.lua),
      - a /check's answer: a tracked player's jobs and levels (core/tracked.lua),
      - for the job modules (core/jobs.lua): your own job abilities' results on you
        (`ability`: Phantom Rolls), who your spells landed on and for how long
        (`spell`, `lasts`: songs), and your jobs' extended data (`extended`: your
        automaton's name, your Blue Mage's set spells),
      - that you engaged or switched target and haven't swung at it yet (packets.opening), from your client's
        0x01A, the server's 0x058 and your own auto-attacks,
      - that something automation should answer at once has just changed (packets.news): Sidekick.lua reads the game
        again on the next frame for it.
    Message ids and bit layouts verified against the CatsEyeXI server
    (src/map/packets/s2c/0x028_battle2.cpp, 0x058_assist.h, 0x0c9_equip_inspect_general.h, 0x044_extended_job_pup.h, 0x044_extended_job_blu.h,
    msg_std.h / msg_basic.h).
]]--

local buffs = require('core.buffs')
local can = require('core.can')
local jobs = require('core.jobs')
local observed = require('core.observed')
local players = require('core.tracked')  -- the players you track
local removal = require('core.removal')
local status = require('core.status')

local packets = {}

local band, rshift, byte = bit.band, bit.rshift, string.byte
local NONE = {}  -- never written to

-- Param carried by a cancelled action instead of a finish (no spell id is 28787).
local INTERRUPT = 28787
-- ...and by your weapon skill's start (category 7). No ability of yours has one.
local WS_BEGIN, WS_USE = 7, 24931
-- 0x028 categories: 2 ranged, 3 ws, 4 spell, 5 item, 6/14/15 job ability.
local FINISH = { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [14] = true, [15] = true }
local CAST_BEGIN, ITEM_BEGIN, SPELL_FINISH, WS_FINISH = 8, 9, 4, 3
-- A cast whose finish packet never arrived (zoning, lost packet) unlocks after this.
local CAST_TIMEOUT = 16
-- Zoning: from the zone-out 0x00B until ZONE_SETTLE seconds after the zone-in 0x00A
-- (the client is still building the zone), ZONE_TIMEOUT at most if 0x00A goes missing.
local ZONE_SETTLE, ZONE_TIMEOUT = 3, 60

-- 0x028 per-target messages. Gains (param = the status): buffs and enfeebles from
-- spells, abilities and TP moves, and the variants an area one shows its other targets.
local GAINS_028 = { [186] = true, [230] = true, [236] = true, [237] = true, [242] = true, [243] = true,
                    [266] = true, [277] = true, [278] = true }
-- Effect removed, param = the status: a -na spell (83), an ability's removal (123: a waltz,
-- a pet's Remove), a TP move's erase (159), Erase, Dispel or Finale (341), Cursna's Doom (359).
local LOSES_028 = { [83] = true, [123] = true, [159] = true, [341] = true, [359] = true }
-- Cursna's 83 names one curse, but it takes every one there.
local CURSES = { [9] = true, [20] = true, [30] = true }  -- Curse, Curse II, Bane
-- No effect: a spell's (75), an ability's (156, 283).
local NO_EFFECT = { [75] = true, [156] = true, [283] = true }
local ESUNA = 95  -- spell id: its success names the status in a message 0, whoever casts it
-- Recovers HP, param = HP: cures, waltzes, Chakra, blood pacts and their area variants.
local HEALS_028 = { [7] = true, [24] = true, [102] = true, [238] = true, [263] = true, [318] = true, [367] = true }
-- Categories whose heals are yours: 4 spell, 6/14/15 job ability; 11/13 your pet's moves.
local KIND = { [4] = 'ma', [6] = 'ja', [14] = 'ja', [15] = 'ja', [11] = 'pet', [13] = 'pet' }
local ABILITY_BASE = 512  -- catalog ability id = packet param (ability or pet skill id) + 512; see observed.key

-- 0x029 messages whose param IS a status id; every other 0x029 (damage, misses,
-- synth results...) carries an unrelated param and must not be read as a status.
local GAINS_029 = {
    [186] = true, [203] = true, [205] = true, [230] = true, [236] = true, [237] = true,
    [242] = true, [243] = true, [266] = true, [277] = true, [278] = true,
    [280] = true,  -- CatsEyeXI "is afflicted with" variant
}
local LOSES_029 = { [204] = true, [206] = true, [343] = true }  -- wears off / disappears
-- Doom's own 0x029s, sent to all in range (scripts/effects/doom.lua, mixins/remove_doom.lua): "<target>'s doom
-- counter is now down to <param>" each tick while it's on them (param = the count, not a status), and "<target>
-- narrowly escapes impending doom" as it's taken off. Cursna's 359 comes in its 0x028 (LOSES_028).
local DOOM_COUNT, DOOM_ESCAPE = 112, 359

local cast = { active = false, since = 0, finished = -math.huge, wait = can.WAITS.other, ws = false }
-- Counts the server's spell (0x0AA) and ability (0x0AC) lists. A job change sends the new job's abilities after
-- the job itself, so a catalog built on the job alone keeps the old job's: it is rebuilt on each list too.
local lists = 0
local items_at = -math.huge  -- when the server last sent an inventory packet
-- Counts what automation should answer at once: a status the server says was gained or lost, by you, your party or
-- anyone in ctx.tracks (not one only worked out: your remover's no effect, Esuna's, a charm by 0x00D), and
-- an HP drop of HP_DROP points of HP% or more in one packet (or to 0). Not your own casts: the server takes nothing
-- for over a second after one. Not the small changes a fight is full of: the usual read has those soon enough.
local HP_DROP = 5
local news = 0
local hpp_of = {}   -- [server id] = the HP% last sent for them
local icons = {}    -- [packet id] = the statuses it last listed: yours (0x063), your party's (0x076)
-- How long the server takes nothing after your action of 0x028 `category` (core/can.lua): 8 and 12, a cast's
-- and a shot's start, come here only cut short.
local WAIT_OF = { [2] = can.WAITS.ranged, [12] = can.WAITS.ranged }
local function wait_after(p)
    if p.category == SPELL_FINISH then
        return can.SLOW_SPELLS[p.param] and can.WAITS.slow or can.SPELL_THROTTLE
    elseif p.category == CAST_BEGIN then  -- cut short: its result still names the spell
        local r = p.targets[1] and p.targets[1].results[1]
        return r and can.SLOW_SPELLS[r.param] and can.WAITS.slow or can.WAITS.cut
    elseif p.category == WS_FINISH then  -- a Jump or a Bash too, which holds nothing and had no start
        return cast.ws and can.WAITS.ws or can.WAITS.other
    end
    return WAIT_OF[p.category] or can.WAITS.other
end
-- Your cast's target died, or can't be aimed at any more: the server cuts the cast there and then, but holds you until its
-- cast time and animation would have ended. It says so with one of these 0x029s to you, right behind the cut: "you
-- cannot attack that target", "you cannot perform that action on the specified target", already claimed. Your Fast Cast
-- isn't known, so the hold goes by the spell's own cast time, at worst longer than it need be.
local TARGET_LOST = { [446] = true, [155] = true, [12] = true }
local CUT_WITHIN = 1  -- seconds after the cut that its message counts as its own
local function target_lost(ctx, now)
    local spell = cast.cut
    cast.cut = nil
    local time = spell and now - cast.finished <= CUT_WITHIN and ctx.cast_time and ctx.cast_time(spell)
    if not time then return end
    local animation = can.SLOW_SPELLS[spell] and 4.0 or 2.0
    cast.wait = math.max(cast.wait, cast.since + time + animation + can.WAITS.lost - cast.finished)
end
-- The target you last engaged or switched to (`target`, a server id; nil for none), since when, and whether it's still to
-- take a swing of yours (`waiting`).
local opening = { target = nil, at = -math.huge, waiting = false }
-- Seconds in which a swing at another mob is one from before the switch, still on its way here.
local LATE_SWING = 2
local function open_on(sid, now)
    opening.target, opening.at, opening.waiting = sid ~= 0 and sid or nil, now or os.clock(), sid ~= 0
end
local zone = { out = nil, settle = -math.huge }  -- when you zoned out (nil once back); when that settles

-- Packets are read from e.data, the packet as a string, a few bytes at a time: LuaJIT compiles string.byte, but neither
-- ashita.bits.unpack_be, a call out of Lua for each field, nor a cast of e.data_raw. Fields are packed from a byte's low
-- bit up, and need not start on a byte.

-- The field at bit `at` of `d` (17 bits at most), `mask` its bits set.
local function field(d, at, mask)
    local i = rshift(at, 3) + 1
    local b1, b2, b3 = byte(d, i, i + 2)  -- the last two nil past the end
    return band(rshift(b1 + (b2 or 0) * 0x100 + (b3 or 0) * 0x10000, band(at, 7)), mask)
end

-- A 0x028 before its first target: the header (40), actor (32), target count (6), unused (4), category (4), param (16),
-- recast (48).
local CATEGORY_AT = 40 + 32 + 6 + 4
local PARAM_AT = CATEGORY_AT + 4
local HEAD_BITS = PARAM_AT + 16 + 48
-- A target: its server id (32) and how many results it has (4).
local TARGET_BITS = 32 + 4
-- A result up to its two optional parts: resolution (3), kind (2), animation (12), info (5), scale (2), knockback (3),
-- param (17), message (10), flags (31). Then an additional effect and spikes, each a bit saying whether it's there and,
-- when it is, its own fields.
local R_INFO = 3 + 2 + 12
local R_PARAM = R_INFO + 5 + 2 + 3
local R_MESSAGE = R_PARAM + 17
local RESULT_BITS = R_MESSAGE + 10 + 31
local EFFECT_BITS, SPIKES_BITS = 10 + 17 + 10, 10 + 14 + 10
-- Auto-attack. The server builds it only in its attack round (entities/battleentity.cpp), with
-- main messages 0, 1, 15, 30-32, 67, 70, 352, 353 and 373: none packets.action reads. Enspells,
-- spikes and status procs come in the additional effect and spikes parts, never read.
local MELEE = 1
local NPC = 0x1000000  -- server ids from here up are NPCs (a trust, your pet); below, players

-- The target at bit `at` of `d`: its server id and how many results it has.
local function target_at(d, at)
    local i, shift = rshift(at, 3) + 1, band(at, 7)
    local b1, b2, b3, b4, b5, b6 = byte(d, i, i + 5)  -- the last nil past the end
    local low = band(rshift(b1 + b2 * 0x100 + b3 * 0x10000, shift), 0xFFFF)
    local high = band(rshift(b3 + b4 * 0x100 + b5 * 0x10000, shift), 0xFFFF)
    return low + high * 0x10000, band(rshift(b5 + (b6 or 0) * 0x100, shift), 0x0F)
end

-- 0x028 action packet: header plus each target's results (bit-packed), or nil when it's
-- malformed or can't matter to packets.action: an auto-attack, or another's action with no
-- status gained or lost on a unit in ctx.tracks or ctx.timed. Of another's action, only those
-- results are kept: packets.action does nothing with the rest.
local function parse_action(e, ctx, now)
    local d = e.data
    local limit = #d * 8
    if limit < HEAD_BITS then return nil end
    local category = field(d, CATEGORY_AT, 0x0F)
    if category == MELEE and not opening.waiting then return nil end
    local a1, a2, a3, a4, count = byte(d, 0x05 + 1, 0x09 + 1)
    local actor = a1 + a2 * 0x100 + a3 * 0x10000 + a4 * 0x1000000
    if category == MELEE then
        -- Hit or miss: Trusts go by the swing (trust_controller.cpp). At another mob, one from before the switch; later
        -- than that, you never left that mob (an /assist's 0x058, a switch the server refused).
        if actor == ctx.me and band(count, 0x3F) > 0 and limit >= HEAD_BITS + TARGET_BITS then
            local id = target_at(d, HEAD_BITS)
            if id == opening.target or (now or os.clock()) - opening.at > LATE_SWING then
                opening.target, opening.waiting = id, false
            end
        end
        return nil
    end
    local tracks, timed = ctx.tracks, ctx.timed or NONE
    local all = actor == ctx.me or actor == ctx.pet  -- your own and your pet's: every target
    if not all and next(tracks) == nil and next(timed) == nil then return nil end
    local param = field(d, PARAM_AT, 0xFFFF)
    local esuna = category == SPELL_FINISH and param == ESUNA
    local targets
    local at = HEAD_BITS  -- the next bit
    for _ = 1, band(count, 0x3F) do
        if at + TARGET_BITS > limit then return nil end
        local id, n = target_at(d, at)
        at = at + TARGET_BITS
        if n == 0 then break end
        local wanted = all or tracks[id] or timed[id]
        local results
        for _ = 1, n do
            local ends = at + RESULT_BITS
            if ends + 2 > limit then return nil end
            if wanted then
                local message = field(d, at + R_MESSAGE, 0x3FF)
                if all or GAINS_028[message] or LOSES_028[message] or esuna then
                    if not results then
                        results = {}
                        targets = targets or {}
                        targets[#targets + 1] = { id = id, results = results }
                    end
                    results[#results + 1] = { info = field(d, at + R_INFO, 0x1F),  -- COR: the die
                                              param = field(d, at + R_PARAM, 0x1FFFF), message = message }
                end
            end
            -- The two optional parts: both bits at once, as most often neither is there.
            local parts = field(d, ends, 3)
            at = ends + 2
            if parts ~= 0 then
                if parts % 2 == 1 then  -- an additional effect: the spikes' bit comes after it
                    at = at + EFFECT_BITS
                    if at > limit then return nil end
                    parts = field(d, at - 1, 1) * 2
                end
                if parts >= 2 then
                    at = at + SPIKES_BITS
                    if at > limit then return nil end
                end
            end
        end
    end
    if not (all or targets) then return nil end  -- another's, with nothing for anyone tracked
    return { actor = actor, category = category, param = param, targets = targets or {} }
end

-- How long the statuses action `p` lands last, and whether they're a song's: `lasts`, `base`, `song`. `mine` is your
-- spell's catalog record, nil for anything else.
-- Only a spell's id names a catalog duration; an ability's or TP move's doesn't. `lasts` is yours as a job module knows
-- it (core/jobs.lua: `lasts`: a song twice as long under Troubadour, jobs/brd.lua), else as your catalog has it; `base`,
-- with no `lasts`, its base duration whoever cast it (a trust's Protectra: core/catalog.lua's durations). Neither is
-- known otherwise (buffs.DEFAULT_SECONDS for automation, and no time on the HUD). By that base duration, automation
-- holds it on a player no longer than buffs.DEFAULT_SECONDS: their wear-off goes to them alone, so one ended out of
-- sight (dead out of range, dispelled) is held no longer than an unknown one.
-- A song stacks whoever sings it: two of a kind from two bards both stand, so another's never cuts yours short (a
-- Minuet of 120s over yours of 240 under Troubadour).
local function gain_time(p, mine, ctx)
    if p.category ~= SPELL_FINISH then return nil, nil, false end
    local lasts = mine and jobs.first('lasts', mine, ctx) or ctx.duration(p.param) or nil
    local base = not lasts and ctx.known and ctx.known(p.param) or nil
    return lasts, base, mine and mine.role == 'song' or ctx.song and ctx.song(p.param) or false
end

-- A parsed 0x028 (tests hand one in directly).
-- ctx: { me = your server id, pet = your pet's or nil, tracks = { [server id] = true }
-- for units whose statuses come from packets, timed = { [server id] = true } for your party's players, whose
-- statuses the client lists but doesn't time, duration = function(spell id) -> seconds or nil (your spell's, by the
-- catalog: what automation goes by), known = function(spell id) -> seconds or nil (anyone's: for the HUD's timers),
-- song = function(spell id) -> whether it's a song, whoever sings it, cast_time = function(spell id) -> its own cast
-- time in seconds, or nil (without your Fast Cast),
-- spell = function(spell id) -> your spell's catalog record or nil, buffs = yours, slots = your songs per target
-- (jobs/brd.lua), removes = function(observed.key) -> the status ids your remover clears and whether it's Esuna's
-- kind (cast on you, clearing on those near only what you have too), or nil, missing = function(server id) -> HP a
-- party or alliance member is missing now, or nil (core/observed.lua) }
function packets.action(p, ctx, now)
    if p.actor == ctx.me and p.category ~= MELEE then
        if (p.category == CAST_BEGIN or p.category == ITEM_BEGIN) and p.param ~= INTERRUPT then
            cast.active, cast.since = true, now
        else
            cast.active = false
        end
        if p.category == WS_BEGIN and p.param == WS_USE then
            cast.finished, cast.wait, cast.ws = now, can.WAITS.ws_start, true
        elseif p.category == SPELL_FINISH and p.param == 0 then
            -- No spell: only the line for what stopped you, a swing, an ability, a shot or an item paralyzed or
            -- intimidated, or a weapon skill out of range. It holds nothing itself, so the wait stays as it was.
        elseif FINISH[p.category] or p.param == INTERRUPT then
            cast.finished, cast.wait, cast.ws = now, wait_after(p), false
            local r = p.category == CAST_BEGIN and p.targets[1] and p.targets[1].results[1]
            cast.cut = r and r.param or nil  -- the spell cut short
        end
    end
    if p.param == INTERRUPT then return end
    local kind = KIND[p.category]
    local key = kind and p.actor == (kind == 'pet' and ctx.pet or ctx.me)
        and kind .. (kind == 'ma' and p.param or p.param + ABILITY_BASE)
    local mine = p.actor == ctx.me and p.category == SPELL_FINISH and ctx.spell and ctx.spell(p.param)
    local clears, shared
    if key and kind ~= 'pet' and ctx.removes then clears, shared = ctx.removes(key) end  -- your remover's
    local landed = {}  -- who your spell landed on
    local timing, lasts, base, song  -- gain_time's, asked for at the first status gained: the same for every target
    local esuna = p.category == SPELL_FINISH and p.param == ESUNA
    for _, t in ipairs(p.targets) do
        local tracked = ctx.tracks[t.id]
        for _, r in ipairs(t.results) do
            if kind == 'ja' and p.actor == ctx.me and t.id == ctx.me then
                for _, f in jobs.each('ability') do f(p.param + ABILITY_BASE, r.param, r.message, now, r.info) end
            end
            if HEALS_028[r.message] then
                if key then
                    observed.healed(key, t.id, r.param, now, ctx.missing and ctx.missing(t.id))
                    if tracked then for _, s in ipairs(status.SLEEP) do buffs.lose(t.id, s) end end
                end
            elseif GAINS_028[r.message] then
                if not timing then timing, lasts, base, song = true, gain_time(p, mine, ctx) end
                local held = lasts or base and (t.id >= NPC and base or math.min(base, buffs.DEFAULT_SECONDS))
                if tracked then
                    buffs.gain(t.id, r.param, now, held, song)
                    news = news + 1
                end
                local timer = lasts or base
                if timer and (tracked or (ctx.timed or NONE)[t.id]) then buffs.timed(t.id, r.param, now, timer, song) end
                if key and kind == 'ma' then observed.landed(key, t.id, now) end
                if mine then landed[#landed + 1] = t.id end
            elseif LOSES_028[r.message] and tracked then
                buffs.lose(t.id, r.param)
                news = news + 1
                if r.message == 83 and CURSES[r.param] then
                    for id in pairs(CURSES) do buffs.lose(t.id, id) end
                end
            elseif (shared or esuna) and tracked then
                -- Esuna's success (yours or another's) has no message, param = the status; its
                -- no effect says the caster had nothing to share, not what's on them.
                if r.message == 0 and r.param > 0 then buffs.lose(t.id, r.param) end
            elseif clears and tracked then
                -- Your remover landed without naming a status (no effect: someone else took it
                -- off, or it wore off unseen), so what it removes is gone. Not Doom: Cursna can fail on it, and
                -- its counter says whether it stayed.
                for _, id in ipairs(clears) do
                    if id ~= status.DOOM then buffs.lose(t.id, id) end
                end
            elseif clears and not shared and NO_EFFECT[r.message] then
                -- The same on you or your party: the client may show it a while yet, or show one
                -- your remover can't take; that remover leaves it be while it shows (core/removal.lua). Not
                -- Esuna: its no effect says you had nothing to share.
                removal.no_effect(t.id, key, clears, now)
            end
        end
    end
    if key then observed.done(key) end
    if landed[1] then
        for _, f in jobs.each('spell') do f(mine, landed, now, ctx) end
    end
end

-- The signed 32-bit number at `offset` in `d`.
local function int32(d, offset)
    local b1, b2, b3, b4 = byte(d, offset + 1, offset + 4)
    local v = b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000
    return v < 0x80000000 and v or v - 0x100000000
end

local function on_message(e, ctx, now)
    local d = e.data
    if #d < 0x1A then return end
    local target = int32(d, 0x08)
    local tracked = ctx.tracks[target]
    if not tracked and target ~= ctx.me then return end
    local id = int32(d, 0x0C)
    local m1, m2 = byte(d, 0x18 + 1, 0x19 + 1)
    local message = (m1 + m2 * 0x100) % 0x8000
    now = now or os.clock()
    if target == ctx.me and TARGET_LOST[message] then target_lost(ctx, now) end
    if not tracked then return end
    if message == DOOM_COUNT then
        if not buffs.of(target, now)[status.DOOM] then news = news + 1 end  -- its landing was missed
        buffs.gain(target, status.DOOM, now)  -- still on them: held DOOM_HOLD more
    elseif message == DOOM_ESCAPE then buffs.lose(target, status.DOOM)
    elseif id <= 0 or id == 255 then return
    elseif GAINS_029[message] then
        buffs.gain(target, id, now)
        news = news + 1
    elseif LOSES_029[message] then
        buffs.lose(target, id)
        news = news + 1
    end
end

-- A member's HP, MP and TP: 0x0DF as they change (TP too, so only a real drop is news), 0x0DD as the party list is
-- sent; the server id at 0x04 and their HP% at `at` (0x0df_group_attr.h, 0x0dd_group_list.h).
local function on_vitals(e, at)
    local d = e.data
    if #d < at + 1 then return end
    local b1, b2, b3, b4 = d:byte(0x04 + 1, 0x04 + 4)
    local sid, hpp = b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000, d:byte(at + 1)
    local was = hpp_of[sid]
    hpp_of[sid] = hpp
    if was and hpp < was and (was - hpp >= HP_DROP or hpp == 0) then news = news + 1 end
end

-- Statuses the client keeps a list of, `list` as the packet has it: news when it isn't the one sent before.
local function on_icons(id, list)
    if icons[id] == list then return end
    icons[id] = list
    news = news + 1
end

-- 0x0C9 comes twice per /check: equipment (flag 3), then the general part
-- (flag 1) with the checked player's server id and their jobs and levels.
local CHECK_GENERAL = 1
local function on_check(e)
    local d = e.data
    if #d < 0x26 or d:byte(0x0A + 1) ~= CHECK_GENERAL then return end
    local b1, b2, b3, b4 = d:byte(0x04 + 1, 0x04 + 4)
    players.checked(b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000,
        d:byte(0x22 + 1), d:byte(0x24 + 1), d:byte(0x23 + 1), d:byte(0x25 + 1))
end

-- 0x044, the extended job data, one per job (main, then sub), the job at 0x04:
-- its module reads the rest (core/jobs.lua: `extended`).
local function on_extended_job(e)
    local d = e.data
    if #d < 0x04 + 1 then return end
    for _, f in jobs.each('extended', d:byte(0x04 + 1)) do f(d) end
end

-- 0x00D, a player's update (char_update.cpp: GP_SERV_CHAR_PC), sent to all in range as they
-- come into view and as their charm ends; their wear-off goes to them alone. With its general
-- section (SendFlg 0x04, at 0x0A) it carries CharmFlag (0x08 of the byte at 0x27).
local GENERAL, CHARMED = 0x04, 0x08
local function on_player(e, ctx, now)
    local d = e.data
    if #d < 0x27 + 1 then return end
    local sid = int32(d, 0x04)
    if not ctx.tracks[sid] or band(byte(d, 0x0A + 1), GENERAL) == 0 then return end
    if band(byte(d, 0x27 + 1), CHARMED) ~= 0 then
        buffs.gain(sid, status.CHARM[1], now or os.clock())
    else
        for _, id in ipairs(status.CHARM) do buffs.lose(sid, id) end
    end
end

-- 0x058, the server naming your target: as you engage, switch target or auto-target the next mob (AssistNo at 0x08, 0
-- for none), the same one engaged again too, as Trusts wait for a swing then as well. It answers your /assist too,
-- which switches nothing: your swings at the mob you're on end that wait.
local function on_target(e, _, now)
    local d = e.data
    if #d < 0x08 + 4 then return end
    open_on(int32(d, 0x08), now)
end

-- An outgoing packet. 0x01A, your client asking to disengage (ActionID 0x04, at 0x0A), which leaves no target, so the same
-- mob engaged again is a new one; or to engage (0x02) or switch target (0x0F), the target at 0x04: known here at
-- once, as the server says a switch (0x058) only at its next attack round, which waits out a cast. The mob you're on
-- already is left to 0x058: asked for again while engaged, the server does nothing.
local ATTACK, ATTACK_OFF, CHANGE_TARGET = 0x02, 0x04, 0x0F
function packets.sent(e, now)
    local d = e.data
    if e.id ~= 0x01A or e.blocked or #d < 0x0A + 2 then return end
    local b1, b2 = byte(d, 0x0A + 1, 0x0A + 2)
    local action = b1 + b2 * 0x100
    if action == ATTACK_OFF then return open_on(0, now) end
    if action ~= ATTACK and action ~= CHANGE_TARGET then return end
    local sid = int32(d, 0x04)
    if sid ~= 0 and sid ~= opening.target then open_on(sid, now) end
end

local function on_list() lists = lists + 1 end  -- your spells or abilities: the client's copy changes after this

local function on_items(_, _, now) items_at = now or os.clock() end

-- What each packet Sidekick reads does: (e, ctx, now), `now` maybe nil (packets.handle).
local READ = {
    [0x028] = function (e, ctx, now)
        local p = parse_action(e, ctx, now)
        if p then packets.action(p, ctx, now or os.clock()) end
    end,
    [0x029] = on_message,
    [0x00D] = on_player,
    [0x058] = on_target,
    [0x0DF] = function (e) on_vitals(e, 0x16) end,
    [0x0DD] = function (e)
        -- ZoneNo (0x20) is 0 in your zone; one elsewhere comes with no HP, which isn't a drop.
        if e.data:sub(0x20 + 1, 0x20 + 2) == '\0\0' then on_vitals(e, 0x1D) end
    end,
    [0x076] = function (e)  -- your party's players' statuses (0x076_group_effects.h)
        on_icons(e.id, e.data:sub(0x04 + 1))  -- past the header: its sequence number is new each time
    end,
    [0x063] = function (e)  -- type 9: your statuses, 32 ids at 0x08, then their timers (0x063_miscdata_status_icons.h)
        if e.data:byte(0x04 + 1) == 9 then on_icons(e.id, e.data:sub(0x08 + 1, 0x48)) end
    end,
    [0x0C9] = on_check,
    [0x044] = on_extended_job,
    [0x0AA] = on_list,
    [0x0AC] = on_list,
    [0x01C] = on_items,  -- your bags' sizes
    [0x01D] = on_items,  -- a bag sent whole
    [0x01E] = on_items,  -- an item's count
    [0x01F] = on_items,  -- an item
    [0x020] = on_items,  -- an item with its details
    [0x00B] = function (_, _, now) zone.out = now or os.clock() end,  -- zoning out: the client tears the zone down
    [0x00A] = function (_, _, now)  -- zoning: a cast in flight is cancelled with no packet
        zone.out, zone.settle = nil, (now or os.clock()) + ZONE_SETTLE
        cast.active = false
        open_on(0, now)
        hpp_of, icons = {}, {}
        buffs.zoned()
        observed.clear()
        removal.clear()
        for _, f in jobs.each('zone') do f() end
    end,
}

-- An incoming packet. `now` is the clock's, or nil in game: each reader asks for it once it has something to time, as
-- most packets end before that.
function packets.handle(e, ctx, now)
    local read = READ[e.id]
    if read then read(e, ctx, now) end
end

-- True while your own spell is casting or your item is in use, and when it began.
function packets.casting(now)
    if cast.active and now - cast.since > CAST_TIMEOUT then cast.active = false end
    return cast.active, cast.active and cast.since or nil
end

-- True from engaging or switching to a target until your first auto-attack at it, hit or miss; and that target's
-- server id, nil for none. It says nothing of whether you're still engaged (core/game.lua: `opening`).
function packets.opening() return opening.waiting, opening.target end

-- True while you zone: the client's actors are being torn down or rebuilt, and
-- calling into it then crashes the game (core/game.lua's battle target).
function packets.zoning(now)
    if zone.out and now - zone.out > ZONE_TIMEOUT then zone.out = nil end
    return zone.out ~= nil or now < zone.settle
end

-- How many spell and ability lists the server has sent: a new one changes what HasSpell and HasAbility say.
function packets.lists()
    return lists
end

-- When the server last sent an inventory packet: what your bag holds may change after it.
function packets.items_at()
    return items_at
end

-- How many changes automation should answer at once the server has sent: a new one is worth reading the game for now.
function packets.news()
    return news
end

-- When your last action resolved, and how many seconds after it the server takes the next.
function packets.last_finish()
    return cast.finished, cast.wait
end

return packets
