-- core/packets.lua on parsed 0x028s: statuses landing on trusts and your pet.
local buffs = require('core.buffs')
local packets = require('core.packets')
local observed = require('core.observed')

local ME, TRUST, PET, MOB, STRANGER = 1, 0x1000001, 0x1000002, 0x1000100, 0x1000200
local SLEEP, POISON, PROTECT = 2, 3, 40
local SPELL, MOB_SKILL = 4, 11
local ECHO = 4151  -- Echo Drops

local function ctx(durations)
    return { me = ME, pet = PET, tracks = { [TRUST] = true, [PET] = true },
             duration = function (spell) return (durations or {})[spell] end }
end

-- One action; results = { { target sid, message, param }, ... }.
local function action(actor, category, param, results)
    local p = { actor = actor, category = category, param = param, targets = {} }
    for _, r in ipairs(results) do
        p.targets[#p.targets + 1] = { id = r[1], results = { { message = r[2], param = r[3] } } }
    end
    return p
end

test('a mob\'s Sleepga: its main target and the others it lands on', function ()
    buffs.clear()
    packets.action(action(MOB, SPELL, 273, { { TRUST, 236, SLEEP }, { PET, 277, SLEEP } }), ctx(), 0)
    eq({ buffs.of(TRUST, 1), buffs.of(PET, 1) }, { { [SLEEP] = true }, { [SLEEP] = true } })
end)

test('a TP move\'s poison, on tracked units only', function ()
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, POISON }, { STRANGER, 243, POISON } }), ctx(), 0)
    eq({ buffs.of(TRUST, 1), buffs.of(STRANGER, 1) }, { { [POISON] = true }, {} })
end)

test('a removal clears what it names; your remover with no effect clears all it removes but Doom', function ()
    local PETRIFY, DOOM, CURSE, SLOW = 7, 15, 9, 13
    local c = ctx()
    c.removes = function (key)
        return ({ ma18 = { PETRIFY }, ma20 = { CURSE, DOOM }, ja706 = { POISON, SLOW } })[key]
    end
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, PETRIFY }, { PET, 242, PETRIFY } }), c, 0)
    packets.action(action(ME, SPELL, 18, { { TRUST, 83, PETRIFY } }), c, 1)  -- Stona: removed
    packets.action(action(ME, SPELL, 18, { { PET, 75, 0 } }), c, 1)          -- no effect: it wore off unseen
    eq({ buffs.of(TRUST, 2), buffs.of(PET, 2) }, { {}, {} })
    -- Cursna with no effect may have failed on Doom: only the curse goes.
    buffs.gain(TRUST, CURSE, 2); buffs.gain(TRUST, DOOM, 2)
    packets.action(action(ME, SPELL, 20, { { TRUST, 75, 0 } }), c, 3)
    eq(buffs.of(TRUST, 4), { [DOOM] = true })
    packets.action(action(ME, SPELL, 20, { { TRUST, 359, DOOM } }), c, 4)    -- narrowly escapes
    eq(buffs.of(TRUST, 5), {})
    -- Erase and a waltz name the one status they took: the rest stays.
    buffs.gain(TRUST, POISON, 5); buffs.gain(TRUST, SLOW, 5)
    packets.action(action(ME, 14, 194, { { TRUST, 123, SLOW } }), c, 6)
    eq(buffs.of(TRUST, 7), { [POISON] = true })
    packets.action(action(STRANGER, SPELL, 143, { { TRUST, 341, POISON } }), c, 7)
    eq(buffs.of(TRUST, 8), {})
    -- Another's spell with no effect says nothing of what's on them.
    buffs.gain(TRUST, PETRIFY, 8)
    packets.action(action(STRANGER, SPELL, 18, { { TRUST, 75, 0 } }), c, 9)
    eq(buffs.of(TRUST, 10), { [PETRIFY] = true })
end)

test('Cursna takes every curse though it names one; Esuna clears only what it names', function ()
    local PETRIFY, CURSE, CURSE2, BANE, PARALYSIS = 7, 9, 20, 30, 4
    local c = ctx()
    c.removes = function (key)
        if key == 'ma20' then return { CURSE, 15, CURSE2, BANE }, false end
        if key == 'ma95' then return { POISON, PARALYSIS, PETRIFY }, true end
    end
    buffs.clear()
    for _, id in ipairs({ CURSE, BANE }) do buffs.gain(TRUST, id, 0) end
    packets.action(action(ME, SPELL, 20, { { TRUST, 83, CURSE } }), c, 1)
    eq(buffs.of(TRUST, 2), {})
    -- Esuna: a success (message 0) names the one it took; no effect says nothing of them.
    for _, id in ipairs({ POISON, PARALYSIS, PETRIFY }) do buffs.gain(TRUST, id, 2); buffs.gain(PET, id, 2) end
    packets.action(action(ME, SPELL, 95, { { ME, 0, POISON }, { TRUST, 0, POISON }, { PET, 75, 0 } }), c, 3)
    eq({ buffs.of(TRUST, 4), buffs.of(PET, 4) },
       { { [PARALYSIS] = true, [PETRIFY] = true }, { [POISON] = true, [PARALYSIS] = true, [PETRIFY] = true } })
end)

test('another\'s Esuna clears on a trust the status it names', function ()
    buffs.clear()
    buffs.gain(TRUST, POISON, 0)
    packets.action(action(STRANGER, SPELL, 95, { { STRANGER, 0, POISON }, { TRUST, 0, POISON } }), ctx(), 1)
    eq(buffs.of(TRUST, 2), {})
end)

-- A 0x029 as the server builds it (0x029_battle_message.h): actor at 0x04, target at 0x08, param at 0x0C,
-- message at 0x18. The actor here is always the mob, so a read of it for the target shows.
local function message_packet(target, param, message)
    local b = {}
    for i = 1, 0x1C do b[i] = 0 end
    local function put(at, v, n) for i = 0, n - 1 do b[at + i + 1] = math.floor(v / 0x100 ^ i) % 0x100 end end
    put(0x04, MOB, 4); put(0x08, target, 4); put(0x0C, param, 4); put(0x18, message, 2)
    return { id = 0x029, data = string.char(unpack(b)) }
end

test('Doom on a trust: on while its counter runs, Cursnas that miss and all; off as it\'s taken off', function ()
    local CURSE, DOOM, PARALYSIS = 9, 15, 4
    local COUNT, ESCAPE = 112, 359
    local c = ctx()
    c.removes = function (key) if key == 'ma20' then return { CURSE, DOOM } end end
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, DOOM } }), c, 0)
    -- The count every 3 s from 5 s, and a Cursna with no effect after each: the Doom stays, read right after
    -- the Cursna, before the next count could put it back.
    for k = 0, 9 do
        local s = 5 + 3 * k
        packets.handle(message_packet(TRUST, 20 - k, COUNT), c, s)
        packets.action(action(ME, SPELL, 20, { { TRUST, 75, 0 } }), c, s + 1)
        eq(buffs.of(TRUST, s + 1), { [DOOM] = true })
    end
    -- One that took a curse (83): the curse goes, the Doom stays.
    packets.handle(message_packet(TRUST, 10, COUNT), c, 35)
    buffs.gain(TRUST, CURSE, 35)
    packets.action(action(ME, SPELL, 20, { { TRUST, 83, CURSE } }), c, 36)
    eq(buffs.of(TRUST, 36), { [DOOM] = true })
    -- The count is a number, not a status: 4 is not Paralysis.
    packets.handle(message_packet(TRUST, PARALYSIS, COUNT), c, 38)
    eq(buffs.of(TRUST, 38), { [DOOM] = true })
    -- "Narrowly escapes impending doom" as a 0x029 (an NM's death, Mix: Holy Water on a trust): off. A
    -- player's own Holy Water tells only them.
    packets.handle(message_packet(TRUST, 0, ESCAPE), c, 43)
    eq(buffs.of(TRUST, 43), {})
    -- As Cursna's own result (0x028): off too.
    packets.handle(message_packet(TRUST, 19, COUNT), c, 50)
    packets.action(action(ME, SPELL, 20, { { TRUST, ESCAPE, DOOM } }), c, 51)
    eq(buffs.of(TRUST, 51), {})
    -- The count of a unit not tracked: nothing.
    packets.handle(message_packet(STRANGER, 19, COUNT), c, 52)
    eq(buffs.of(STRANGER, 52), {})
end)

test('a Doom read from packets lasts DOOM_HOLD past its gain or its last count: one that ended unseen draws Cursna no longer',
    function ()
    local DOOM, COUNT = 15, 112
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, DOOM } }), ctx(), 0)
    eq(buffs.of(TRUST, buffs.DOOM_HOLD - 0.1), { [DOOM] = true })  -- the first count comes within 6 s
    eq(buffs.of(TRUST, buffs.DOOM_HOLD), {})
    -- The counts stop (out of range, taken off where no one saw): gone DOOM_HOLD after the last.
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, DOOM } }), ctx(), 10)
    packets.handle(message_packet(TRUST, 19, COUNT), ctx(), 15)
    packets.handle(message_packet(TRUST, 18, COUNT), ctx(), 18)
    eq(buffs.of(TRUST, 18 + buffs.DOOM_HOLD - 0.1), { [DOOM] = true })
    eq(buffs.of(TRUST, 18 + buffs.DOOM_HOLD), {})
    -- A count with no gain seen (they came into range doomed): Doom.
    packets.handle(message_packet(PET, 7, COUNT), ctx(), 40)
    eq(buffs.of(PET, 40), { [DOOM] = true })
    -- A catalog duration doesn't stretch it.
    buffs.gain(TRUST, DOOM, 50, 600)
    eq(buffs.of(TRUST, 50 + buffs.DOOM_HOLD), {})
end)

test('your remover with no effect on you or your party: what it clears is futile there for it while shown, but Doom', function ()
    local removal = require('core.removal')
    local PARTY, PARALYSIS, SLOW, DOOM, CURSE = 0x100, 4, 13, 15, 9
    local c = ctx()
    c.removes = function (key)
        if key == 'ma143' then return { SLOW, PARALYSIS } end
        if key == 'ma20' then return { CURSE, DOOM } end
        if key == 'ma95' then return { PARALYSIS }, true end
    end
    removal.clear()
    local shown = { [SLOW] = true, [DOOM] = true, [CURSE] = true }
    removal.futile(PARTY, shown, 0)  -- the read before: what it showed
    packets.action(action(ME, SPELL, 143, { { PARTY, 75, 0 } }), c, 1)  -- Erase: no effect
    packets.action(action(ME, SPELL, 20, { { PARTY, 75, 0 } }), c, 1)   -- Cursna: no effect
    -- Each remover's marks are its own: another that clears SLOW may still try it.
    eq(removal.futile(PARTY, shown, 2), { ma143 = { [SLOW] = true }, ma20 = { [CURSE] = true } })
    -- Seen gone, a mark goes: one put back is cleared again.
    eq(removal.futile(PARTY, { [CURSE] = true }, 3), { ma20 = { [CURSE] = true } })
    eq(removal.futile(PARTY, shown, 4), { ma20 = { [CURSE] = true } })
    -- And it holds no longer than HOLD while shown.
    eq(removal.futile(PARTY, shown, 1 + removal.HOLD + 1), {})
    -- Your Esuna's no effect says you had nothing to share: nothing is marked.
    removal.futile(PARTY, { [PARALYSIS] = true }, 99)
    packets.action(action(ME, SPELL, 95, { { PARTY, 75, 0 } }), c, 100)
    eq(removal.futile(PARTY, { [PARALYSIS] = true }, 101), {})
    -- A status that lands with the no effect, not shown at the read before, is new: not marked.
    removal.clear()
    removal.futile(PARTY, {}, 200)
    packets.action(action(ME, SPELL, 143, { { PARTY, 75, 0 } }), c, 201)
    eq(removal.futile(PARTY, { [SLOW] = true }, 202), {})
    -- One never read yet: nothing is marked.
    removal.clear()
    packets.action(action(ME, SPELL, 143, { { PARTY, 75, 0 } }), c, 300)
    eq(removal.futile(PARTY, shown, 301), {})
end)

test('your item in use locks like a cast, until it finishes or is cut off', function ()
    packets.action(action(ME, 9, 24931, {}), ctx(), 10)  -- 24931: an item's start
    eq({ packets.casting(10.5) }, { true, 10 })  -- and when it began
    packets.action(action(ME, 5, ECHO, {}), ctx(), 11)
    eq({ packets.casting(11), packets.last_finish() }, { false, 11, 0.5 })
    packets.action(action(ME, 9, 24931, {}), ctx(), 12)
    packets.action(action(ME, 9, 28787, {}), ctx(), 13)  -- interrupted
    eq(packets.casting(13), false)
end)

test('a paralyzed item use: a spell-style finish, then the interrupt, so the short wait', function ()
    packets.action(action(ME, 9, 24931, {}), ctx(), 20)
    packets.action(action(ME, SPELL, 0, {}), ctx(), 21)      -- "is paralyzed", sent as a MagicFinish
    packets.action(action(ME, 9, 28787, {}), ctx(), 21)
    eq({ packets.casting(21), packets.last_finish() }, { false, 21, 0.5 })
end)

-- A 0x00D as the server builds it (char_update.cpp): the player at 0x04, SendFlg at 0x0A
-- (0x04: the general section), CharmFlag 0x08 of the byte at 0x27.
local function player_update(sid, general, charmed)
    local b = {}
    for i = 1, 0x30 do b[i] = 0 end
    for i = 0, 3 do b[0x04 + i + 1] = math.floor(sid / 0x100 ^ i) % 0x100 end
    b[0x0A + 1] = general and 0x04 or 0x01
    b[0x27 + 1] = charmed and 0x08 or 0
    return { id = 0x00D, data = string.char(unpack(b)) }
end

test('a player\'s Charm from packets: off by their update (their wear-off is theirs alone), else after CHARM_HOLD',
    function ()
    local PLAYER, CHARM, CHARM_II = 0x0001234, 14, 17
    local c = ctx()
    c.tracks[PLAYER] = true
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { PLAYER, 242, CHARM } }), c, 0)
    eq(buffs.of(PLAYER, 30), { [CHARM] = true })
    packets.handle(player_update(PLAYER, false, false), c, 31)  -- position only: says nothing
    eq(buffs.of(PLAYER, 31), { [CHARM] = true })
    packets.handle(player_update(PLAYER, true, true), c, 32)    -- still charmed
    eq(buffs.of(PLAYER, 32), { [CHARM] = true })
    packets.handle(player_update(PLAYER, true, false), c, 40)   -- worn off
    eq(buffs.of(PLAYER, 40), {})
    -- Charm II goes the same way.
    buffs.gain(PLAYER, CHARM_II, 50)
    packets.handle(player_update(PLAYER, true, false), c, 51)
    eq(buffs.of(PLAYER, 51), {})
    -- Into view charmed, with no gain seen: charmed.
    packets.handle(player_update(PLAYER, true, true), c, 60)
    eq(buffs.of(PLAYER, 60), { [CHARM] = true })
    -- One not tracked: nothing.
    packets.handle(player_update(STRANGER, true, true), c, 61)
    eq(buffs.of(STRANGER, 61), {})
    -- Ended out of sight: gone CHARM_HOLD after it was last seen, a catalog duration or not.
    eq(buffs.of(PLAYER, 60 + buffs.CHARM_HOLD - 0.1), { [CHARM] = true })
    eq(buffs.of(PLAYER, 60 + buffs.CHARM_HOLD), {})
    buffs.gain(PLAYER, CHARM_II, 300, 600)
    eq(buffs.of(PLAYER, 300 + buffs.CHARM_HOLD), {})
end)

test('only a spell\'s id names a duration', function ()
    buffs.clear()
    local c = ctx({ [1234] = 10 })
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, POISON } }), c, 0)
    packets.action(action(STRANGER, SPELL, 1234, { { TRUST, 230, PROTECT } }), c, 0)
    eq(buffs.of(TRUST, 50), { [POISON] = true })
end)

test('a spell landing with a known duration times it for the HUD, on a party player too, and a trust\'s for automation', function ()
    local PARTY = 0x2000
    buffs.clear()
    local c = ctx({ [43] = 1800 })  -- Protect: a spell of yours
    c.timed = { [PARTY] = true }
    c.known = function (spell) return ({ [43] = 1800, [57] = 180 })[spell] end  -- Haste: anyone's
    packets.action(action(STRANGER, SPELL, 43, { { PARTY, 230, PROTECT }, { TRUST, 230, PROTECT } }), c, 10)
    packets.action(action(STRANGER, SPELL, 57, { { PARTY, 230, 33 }, { TRUST, 230, 33 }, { MOB, 230, 33 } }), c, 10)
    eq({ buffs.left(PARTY, PROTECT, 20), buffs.left(TRUST, PROTECT, 20), buffs.left(PARTY, 33, 20),
         buffs.left(TRUST, 33, 20), buffs.left(MOB, 33, 20) }, { 1790, 1790, 170, 170, nil })
    -- The party player's statuses come from the client, not here. The trust's Haste, not a spell of yours, lasts its
    -- base duration for automation too, not buffs.DEFAULT_SECONDS; its Protect, yours, as your catalog has it.
    eq({ buffs.of(PARTY, 20), buffs.of(TRUST, 10 + 179), buffs.of(TRUST, 10 + 181) },
       { {}, { [PROTECT] = true, [33] = true }, { [PROTECT] = true } })
    -- A TP move's, or a spell with no known duration: none.
    packets.action(action(MOB, MOB_SKILL, 57, { { PARTY, 242, 34 } }), c, 10)
    packets.action(action(STRANGER, SPELL, 99, { { PARTY, 230, 35 } }), c, 10)
    eq({ buffs.left(PARTY, 34, 20), buffs.left(PARTY, 35, 20) }, { nil, nil })
end)

test('your song is stamped on who its finish says it landed on, doubled under Troubadour', function ()
    local brd = require('jobs.brd')
    brd.clear()
    local minuet = { name = 'Valor Minuet IV', role = 'song', status = { 198 }, duration = 120 }
    local protect = { name = 'Protect', role = 'buff', status = { 40 } }
    buffs.clear()
    local c = ctx()
    c.spell = function (id) return id == 397 and minuet or id == 43 and protect or nil end
    c.buffs, c.slots = { [348] = true }, 2
    -- On you and a trust; a stranger it had no effect on (75) isn't stamped.
    packets.action(action(ME, SPELL, 397, { { ME, 230, 198 }, { TRUST, 266, 198 }, { STRANGER, 75, 198 } }), c, 5)
    eq({ brd.stamps()[ME], brd.stamps()[TRUST], brd.stamps()[STRANGER] },
       { { ['Valor Minuet IV'] = { at = 5, id = 198, double = true, ends = 245 } },
         { ['Valor Minuet IV'] = { at = 5, id = 198, double = true, ends = 245 } }, nil })
    -- The trust's status, read from packets, lasts twice its 120s too.
    eq({ buffs.of(TRUST, 5 + 239)[198], buffs.of(TRUST, 5 + 241)[198] }, { true, nil })
    -- Two of one kind are one status: it lasts as long as the one that wears last, so
    -- a second without Troubadour (ends 450) leaves the first's 540.
    packets.action(action(ME, SPELL, 397, { { TRUST, 266, 198 } }), c, 300)
    c.buffs = {}
    packets.action(action(ME, SPELL, 397, { { TRUST, 266, 198 } }), c, 330)
    eq({ buffs.of(TRUST, 539)[198], buffs.of(TRUST, 541)[198] }, { true, nil })
    -- Another's song, or your other spells, stamp nothing.
    brd.clear()
    packets.action(action(MOB, SPELL, 397, { { ME, 230, 198 } }), c, 6)
    packets.action(action(ME, SPELL, 43, { { ME, 230, 40 } }), c, 6)
    eq(next(brd.stamps()), nil)
end)

test('on a player, a spell outside your catalog lasts its base duration for automation up to buffs.DEFAULT_SECONDS', function ()
    local ALLY = 0x2001  -- an alliance member's or tracked player's: a player, whose wear-off goes to them alone
    buffs.clear()
    local c = ctx({ [44] = 1800 })  -- Protect II: a spell of yours
    c.tracks[ALLY] = true
    c.known = function (spell) return ({ [43] = 1800, [44] = 1800, [57] = 180 })[spell] end
    packets.action(action(STRANGER, SPELL, 43, { { ALLY, 230, PROTECT }, { TRUST, 230, PROTECT } }), c, 0)
    packets.action(action(STRANGER, SPELL, 57, { { ALLY, 230, 33 } }), c, 0)
    -- Another's Protect: the player's held 300s, the trust's its 1800; their Haste its 180, under the cap.
    eq({ buffs.of(ALLY, 179), buffs.of(ALLY, 299), buffs.of(ALLY, 301), buffs.of(TRUST, 1799)[PROTECT] },
       { { [PROTECT] = true, [33] = true }, { [PROTECT] = true }, {}, true })
    -- Yours lasts as your catalog has it, on a player too.
    packets.action(action(STRANGER, SPELL, 44, { { ALLY, 230, PROTECT } }), c, 0)
    eq(buffs.of(ALLY, 1799)[PROTECT], true)
end)

test('another\'s song doesn\'t cut yours short on a trust: two of a kind from two bards both stand', function ()
    local brd = require('jobs.brd')
    brd.clear()
    local minuet = { name = 'Valor Minuet IV', role = 'song', status = { 198 }, duration = 120 }
    buffs.clear()
    local c = ctx()
    c.spell = function (id) return id == 397 and minuet or nil end
    c.known = function (spell) return ({ [397] = 120, [398] = 120, [57] = 180 })[spell] end
    c.song = function (spell) return spell == 397 or spell == 398 end
    c.buffs, c.slots = { [348] = true }, 2  -- Troubadour: yours lasts 240
    packets.action(action(ME, SPELL, 397, { { TRUST, 266, 198 } }), c, 0)
    -- Another bard's Minuet V 10s later, a song not in your catalog (its 120s by the knowledge): yours still stands.
    packets.action(action(STRANGER, SPELL, 398, { { TRUST, 266, 198 } }), c, 10)
    eq({ buffs.of(TRUST, 239)[198], buffs.of(TRUST, 241)[198], buffs.left(TRUST, 198, 200) }, { true, nil, 40 })
    -- Not a song: the later cast's time, as before.
    packets.action(action(STRANGER, SPELL, 57, { { TRUST, 230, 33 } }), c, 0)
    packets.action(action(STRANGER, SPELL, 57, { { TRUST, 230, 33 } }), c, 100)
    eq(buffs.left(TRUST, 33, 200), 80)
end)

test('zoning: from the zone-out until the zone-in settles, or a minute without it', function ()
    local function at(id, now) packets.handle({ id = id, data = '' }, ctx(), now) end
    at(0x00B, 100)
    eq({ packets.zoning(101), packets.zoning(110) }, { true, true })
    at(0x00A, 110)
    eq({ packets.zoning(112), packets.zoning(113.5) }, { true, false })
    at(0x00B, 200)
    eq({ packets.zoning(259), packets.zoning(261), packets.zoning(262) }, { true, false, false })
end)

test('zoning drops the statuses pieced together from packets, but not the HUD\'s known durations', function ()
    local PARTY = 0x2000
    buffs.clear()
    buffs.gain(TRUST, PROTECT, 100, 1800)
    buffs.timed(PARTY, PROTECT, 100, 1800)
    packets.handle({ id = 0x00A, data = '' }, ctx(), 110)
    eq({ buffs.of(TRUST, 120), buffs.left(PARTY, PROTECT, 120) }, { {}, 1780 })
end)

test('the spell and ability lists are counted, and no other packet', function ()
    local before = packets.lists()
    for _, id in ipairs({ 0x0AC, 0x0AA, 0x0AB, 0x0AC }) do packets.handle({ id = id, data = '' }, ctx(), 0) end
    eq(packets.lists() - before, 3)
end)

-- A raw 0x028 with the server's field widths, each field packed from a byte's low bit up, as the server packs it.
-- targets = { { sid, { { message, param, spikes, info, plain }, ... } } }; every result has an additional effect but a
-- `plain` one, a result with `spikes` spikes too. The fields not read are all ones: one read astray shows.
local function raw_action(actor, category, param, targets)
    local d = {}
    local function put(n, v) for i = 0, n - 1 do d[#d + 1] = math.floor(v / 2 ^ i) % 2 end end
    local function ones(n) put(n, 2 ^ n - 1) end
    put(40, 0); put(32, actor); put(6, #targets); ones(4); put(4, category); put(16, param); ones(48)
    for _, t in ipairs(targets) do
        put(32, t[1]); put(4, #t[2])
        for _, r in ipairs(t[2]) do
            ones(17); put(5, r[4] or 0); ones(5); put(17, r[2]); put(10, r[1]); ones(31)
            if r[5] then put(1, 0) else put(1, 1); ones(37) end  -- an additional effect: skipped
            if r[3] then put(1, 1); ones(34) else put(1, 0) end
        end
    end
    local b = {}
    for i = 1, #d, 8 do
        local v = 0
        for k = 0, 7 do v = v + (d[i + k] or 0) * 2 ^ k end
        b[#b + 1] = string.char(v)
    end
    return { id = 0x028, data = table.concat(b) }
end

test('a raw 0x028: tracked targets read past untracked ones, an auto-attack left alone', function ()
    buffs.clear()
    packets.handle(raw_action(MOB, MOB_SKILL, 1234, { { STRANGER, { { 242, POISON, true } } }, { TRUST, { { 242, POISON } } },
                                                      { PET, { { 242, SLEEP }, { 242, POISON } } } }), ctx(), 0)
    eq({ buffs.of(TRUST, 1), buffs.of(PET, 1), buffs.of(STRANGER, 1) },
       { { [POISON] = true }, { [SLEEP] = true, [POISON] = true }, {} })
    -- An auto-attack is never read, whatever its result says; nor another's action with nothing tracked.
    buffs.clear()
    local none = ctx(); none.tracks = {}
    packets.handle(raw_action(MOB, MOB_SKILL, 1234, { { STRANGER, { { 242, POISON } } } }), none, 0)
    packets.handle(raw_action(MOB, 1, 0, { { TRUST, { { 242, POISON } } } }), ctx(), 0)
    eq({ buffs.of(TRUST, 1), buffs.of(STRANGER, 1) }, { {}, {} })
    -- Your own: the cast lock, with nothing tracked too.
    packets.handle(raw_action(ME, 8, 0, { { MOB, { { 0, 0 } } } }), none, 10)
    eq(packets.casting(11), true)
    packets.handle(raw_action(ME, SPELL, 1, { { MOB, { { 0, 0 } } } }), none, 12)
    eq({ packets.casting(13), packets.last_finish() }, { false, 12, 2.6 })
end)

test('a raw 0x028: another\'s spell on a party player is read with nothing tracked, for the HUD\'s timers', function ()
    local PARTY = 0x2000
    buffs.clear()
    local c = ctx()
    c.tracks, c.timed = {}, { [PARTY] = true }
    c.known = function (spell) return ({ [57] = 180 })[spell] end  -- Haste
    packets.handle(raw_action(STRANGER, SPELL, 57, { { MOB, { { 230, 33 } } }, { PARTY, { { 230, 33 } } } }), c, 10)
    eq({ buffs.left(PARTY, 33, 20), buffs.left(MOB, 33, 20), buffs.of(PARTY, 20) }, { 170, nil, {} })
end)

test('a raw 0x028: your own and your pet\'s heals are read on untracked targets too', function ()
    local none = ctx(); none.tracks = {}
    observed.clear()
    local cure, ruby = 'ma1', 'pet' .. (595 + 512)  -- Cure; a pet's move, its id + 512 (observed.key)
    observed.sent(cure, { need = { [STRANGER] = 500 }, mult = 1, at = 0 })
    observed.sent(ruby, { need = { [STRANGER] = 500 }, mult = 1, at = 0 })
    packets.handle(raw_action(ME, SPELL, 1, { { STRANGER, { { 7, 100, true } } } }), none, 1)
    packets.handle(raw_action(PET, 13, 595, { { STRANGER, { { 7, 80 } } } }), none, 1)
    eq({ observed.learned[cure], observed.learned[ruby] }, { 100, 80 })
    observed.learned[cure], observed.learned[ruby] = nil, nil
end)

test('a raw 0x028: every field at every bit it can start on, whatever parts the results before it have', function ()
    local MOST = 0x1FFFF  -- the widest param
    local rolls = {}
    local jobs = require('core.jobs')
    local each = jobs.each
    jobs.each = function (field, job)
        if field == 'ability' then
            return ipairs({ function (id, total, message, _, info) rolls[#rolls + 1] = { id, total, message, info } end })
        end
        return each(field, job)
    end
    local ok, err = pcall(function ()
        -- Up to 8 results ahead, each with an additional effect (+37 bits), spikes (+34), both or neither.
        for ahead = 0, 8 do
            for parts = 0, 3 do
                local results = {}
                for k = 1, ahead do results[k] = { 0, 0, parts >= 2, 0, parts % 2 == 0 } end
                results[ahead + 1] = { 420, MOST, false, 31, true }
                rolls = {}
                packets.handle(raw_action(ME, 6, 98, { { MOB, results }, { ME, { { 421, 11, false, 6, true } } } }), ctx(), 0)
                eq(rolls, { { 98 + 512, 11, 421, 6 } }, ('%d ahead, parts %d'):format(ahead, parts))
                rolls = {}
                packets.handle(raw_action(ME, 6, 98, { { ME, results } }), ctx(), 0)
                eq({ #rolls, rolls[#rolls] }, { ahead + 1, { 98 + 512, MOST, 420, 31 } })
            end
        end
    end)
    jobs.each = each
    if not ok then error(err, 0) end
end)

test('a raw 0x028: another\'s Erase and Esuna take off a trust the status they name', function ()
    buffs.clear()
    buffs.gain(TRUST, POISON, 0); buffs.gain(TRUST, SLEEP, 0)
    packets.handle(raw_action(STRANGER, SPELL, 143, { { STRANGER, { { 341, SLEEP } } }, { TRUST, { { 341, POISON } } } }), ctx(), 1)
    eq(buffs.of(TRUST, 1), { [SLEEP] = true })
    packets.handle(raw_action(STRANGER, SPELL, 95, { { TRUST, { { 0, SLEEP } } } }), ctx(), 2)
    eq(buffs.of(TRUST, 2), {})
end)

test('a raw 0x028: the widest ids, message and action param, and an action on no one', function ()
    local HIGH = 0xFEDCBA98  -- every byte its own, the top bit set
    local c, spell = ctx(), nil
    c.tracks = { [HIGH] = true }
    c.duration = function (id) spell = id end
    buffs.clear()
    packets.handle(raw_action(STRANGER, SPELL, 0xFFFE, { { HIGH, { { 230, POISON } } } }), c, 0)
    eq({ buffs.of(HIGH, 1), spell }, { { [POISON] = true }, 0xFFFE })
    -- 742 is 230 with the message's top bit set: not a gain.
    packets.handle(raw_action(STRANGER, SPELL, 1, { { HIGH, { { 742, SLEEP } } } }), c, 0)
    eq(buffs.of(HIGH, 1), { [POISON] = true })
    packets.handle(raw_action(ME, 8, 0, {}), c, 20)
    eq(packets.casting(21), true)
    packets.handle(raw_action(ME, SPELL, 0, {}), c, 22)
    eq(packets.casting(23), false)
end)

test('a 0x029: the message\'s top bit is a flag, and one cut short is dropped', function ()
    buffs.clear()
    packets.handle(message_packet(TRUST, POISON, 186 + 0x8000), ctx(), 0)
    eq(buffs.of(TRUST, 1), { [POISON] = true })
    buffs.clear()
    packets.handle({ id = 0x029, data = message_packet(TRUST, POISON, 186).data:sub(1, 0x19) }, ctx(), 0)
    eq(buffs.of(TRUST, 1), {})
end)

test('with no time given, as in game, a packet is timed by the clock', function ()
    local was, clock = os.clock, 5000
    rawset(os, 'clock', function () return clock end)
    local ok, err = pcall(function ()
        buffs.clear()
        packets.handle(raw_action(MOB, MOB_SKILL, 1, { { TRUST, { { 242, POISON } } } }), ctx())
        packets.handle(message_packet(PET, SLEEP, 186), ctx())
        eq({ buffs.of(TRUST, 5299), buffs.of(TRUST, 5300) }, { { [POISON] = true }, {} })
        eq({ buffs.of(PET, 5299), buffs.of(PET, 5300) }, { { [SLEEP] = true }, {} })
        packets.handle(player_update(TRUST, true, true), ctx())
        eq({ buffs.of(TRUST, 5179), buffs.of(TRUST, 5180) }, { { [14] = true }, {} })  -- Charm
        packets.handle(raw_action(ME, 8, 0, {}), ctx())
        eq({ packets.casting(5001) }, { true, 5000 })
        packets.handle({ id = 0x01F, data = '' }, ctx())
        eq(packets.items_at(), 5000)
        packets.handle({ id = 0x00B, data = '' }, ctx())
        eq({ packets.zoning(5059), packets.zoning(5061) }, { true, false })
        packets.handle({ id = 0x00A, data = '' }, ctx())
        eq({ packets.zoning(5002), packets.zoning(5004) }, { true, false })
        -- For the files after this one: no zoning, no inventory packet, long ago.
        packets.handle({ id = 0x00A, data = '' }, ctx(), 0)
        packets.handle({ id = 0x01F, data = '' }, ctx(), 0)
    end)
    rawset(os, 'clock', was)
    if not ok then error(err, 0) end
end)

test('each inventory packet is noted, and no other', function ()
    for i, id in ipairs({ 0x01C, 0x01D, 0x01E, 0x01F, 0x020 }) do
        packets.handle({ id = id, data = '' }, ctx(), i)
        eq(packets.items_at(), i, ('0x%03X'):format(id))
    end
    for _, id in ipairs({ 0x01B, 0x021 }) do packets.handle({ id = id, data = '' }, ctx(), 9) end
    eq(packets.items_at(), 5)
end)

test('a raw 0x028 cut short anywhere in its results is dropped whole, with no error', function ()
    local whole = raw_action(MOB, MOB_SKILL, 1234, { { TRUST, { { 242, POISON } } }, { PET, { { 242, SLEEP, true } } } }).data
    for n = 0, #whole - 1 do
        buffs.clear()
        packets.handle({ id = 0x028, data = whole:sub(1, n) }, ctx(), 0)
        eq({ buffs.of(TRUST, 1), buffs.of(PET, 1) }, { {}, {} }, n .. ' bytes')
    end
    packets.handle({ id = 0x028, data = whole }, ctx(), 0)
    eq({ buffs.of(TRUST, 1), buffs.of(PET, 1) }, { { [POISON] = true }, { [SLEEP] = true } })
end)

test('a packet Sidekick doesn\'t read is let go on its id alone', function ()
    local asked = {}
    packets.handle(setmetatable({}, { __index = function (_, k) asked[#asked + 1] = k; return k == 'id' and 0x00E or nil end }), ctx())
    eq(asked, { 'id' })
end)

test('a heal is read against the HP each target is missing as it lands', function ()
    local c = ctx()
    c.missing = function (sid) return ({ [TRUST] = 150 })[sid] end  -- topped up since; PET: unknown
    observed.clear()
    observed.sent('ma7', { need = { [TRUST] = 500, [PET] = 500 }, mult = 1, at = 0 })
    packets.action(action(ME, SPELL, 7, { { TRUST, 7, 150 } }), c, 1)  -- capped by the top-up
    eq(observed.learned.ma7, nil)
    observed.sent('ma7', { need = { [TRUST] = 500, [PET] = 500 }, mult = 1, at = 0 })
    packets.action(action(ME, SPELL, 7, { { PET, 7, 300 } }), c, 1)    -- the send's 500 still holds
    eq(observed.learned.ma7, 300)
    observed.learned.ma7 = nil
end)

test('news: statuses on those tracked, yours and your party\'s lists changing, a real HP drop; nothing else', function ()
    local c, last = ctx(), packets.news()
    local function news() local n = packets.news() - last; last = packets.news(); return n end
    local function handle(id, data) packets.handle({ id = id, data = data }, c, 0); return news() end
    buffs.clear()
    packets.action(action(MOB, MOB_SKILL, 1234, { { TRUST, 242, POISON } }), c, 0)
    eq(news(), 1)
    packets.action(action(ME, SPELL, 14, { { TRUST, 83, POISON } }), c, 1)
    eq(news(), 1)
    packets.action(action(MOB, MOB_SKILL, 1234, { { STRANGER, 242, POISON } }), c, 1)
    packets.action(action(ME, 8, 1, {}), c, 2)  -- your own cast begins, and ends
    packets.action(action(ME, SPELL, 1, {}), c, 3)
    eq(news(), 0)
    local function zeros(n) return ('\0'):rep(n) end
    local function own(hpp) return zeros(4) .. '\1\0\0\0' .. zeros(14) .. string.char(hpp) .. zeros(17) end     -- 0x0DF
    local function member(hpp) return zeros(4) .. '\2\0\0\0' .. zeros(21) .. string.char(hpp) .. zeros(26) end  -- 0x0DD
    for id, of in pairs({ [0x0DF] = own, [0x0DD] = member }) do
        eq({ handle(id, of(90)), handle(id, of(90)), handle(id, of(86)), handle(id, of(81)), handle(id, of(100)),
             handle(id, of(3)), handle(id, of(0)), handle(id, 'short') }, { 0, 0, 0, 1, 0, 1, 1, 0 })
    end
    -- Another member's HP% isn't this one's; one in another zone (0x0DD's ZoneNo) has none, which isn't a drop.
    eq({ handle(0x0DF, own(100)), handle(0x0DD, member(50)), handle(0x0DF, own(98)) }, { 0, 0, 0 })
    eq(handle(0x0DD, zeros(4) .. '\2\0\0\0' .. zeros(24) .. '\100\0' .. zeros(22)), 0)
    -- The header's sequence number (its last two bytes) differs in every packet.
    eq({ handle(0x076, '\118\0\1\0a'), handle(0x076, '\118\0\2\0a'), handle(0x076, '\118\0\3\0b') }, { 1, 0, 1 })
    local function mine(kind, status, timer)
        return zeros(4) .. string.char(kind) .. zeros(3) .. string.char(status) .. zeros(63) .. string.char(timer) .. zeros(127)
    end
    eq({ handle(0x063, mine(9, 6, 1)), handle(0x063, mine(9, 6, 2)), handle(0x063, mine(9, 0, 2)), handle(0x063, mine(5, 1, 1)),
         handle(0x063, '') }, { 1, 0, 1, 0, 0 })  -- a timer alone, another type or none: not news
    eq({ handle(0x00A, ''), handle(0x0DF, own(10)) }, { 0, 0 })  -- a zone: the HP% before it isn't compared with
    packets.handle({ id = 0x00A, data = '' }, c, -100)  -- settled
    buffs.clear()
end)

test('news in a 0x029: a status gained or lost on those tracked, and Doom\'s counter when its landing was missed', function ()
    local c, last = ctx(), packets.news()
    local function handle(...)
        packets.handle(message_packet(...), c, 0)
        local n = packets.news() - last
        last = packets.news()
        return n
    end
    buffs.clear()
    eq({ handle(TRUST, POISON, 203), handle(TRUST, POISON, 206), handle(STRANGER, POISON, 203), handle(TRUST, 40, 1) },
       { 1, 1, 0, 0 })
    eq({ handle(TRUST, 9, 112), handle(TRUST, 8, 112) }, { 1, 0 })
    buffs.clear()
end)

test('how long the server takes nothing after your action: by its kind, 0.1s added', function ()
    local function after(category, param, spell)
        packets.action(action(ME, category, param, { { ME, 0, spell or 0 } }), ctx(), 50)
        local _, wait = packets.last_finish()
        return math.floor(wait * 10 + 0.5) / 10
    end
    local CUT, WS_USE = 28787, 24931
    eq({ cure = after(SPELL, 1), distract2 = after(SPELL, 842), storm2 = after(SPELL, 857), cast_cut = after(8, CUT, 1),
         slow_cut = after(8, CUT, 842), ws_start = after(7, WS_USE), ws = after(3, 32), jump = after(3, 66),
         ability = after(6, 35), waltz = after(14, 190), rune = after(15, 358), item = after(5, ECHO),
         item_cut = after(9, CUT), shot = after(2, 0), shot_cut = after(12, CUT) },
       { cure = 2.6, distract2 = 4.1, storm2 = 4.1, cast_cut = 2.1, slow_cut = 4.1, ws_start = 2.9, ws = 2.5, jump = 0.5, ability = 0.5, waltz = 0.5, rune = 0.5, item = 0.5,
         item_cut = 0.5, shot = 1.3, shot_cut = 1.3 })
    -- A paralyzed cast: a spell's finish, then the cast cut short.
    packets.action(action(ME, SPELL, 1, {}), ctx(), 60)
    eq(after(8, CUT, 1), 2.1)
    -- Another's action, and your own cast beginning, change nothing.
    packets.action(action(STRANGER, SPELL, 842, {}), ctx(), 61)
    packets.action(action(ME, 8, 1, {}), ctx(), 62)
    eq({ packets.last_finish() }, { 50, 2.1 })
    packets.action(action(ME, 6, 35, {}), ctx(), 63)
end)

test('a paralyzed swing or ability, and a weapon skill out of range: no spell, so the wait before it stands', function ()
    local PARALYZED, TOO_FAR = 84, 78
    packets.action(action(ME, SPELL, 1, {}), ctx(), 70)
    packets.action(action(ME, SPELL, 0, { { MOB, PARALYZED, 0 } }), ctx(), 72)
    eq({ packets.last_finish() }, { 70, 2.6 })
    packets.action(action(ME, 7, 24931, {}), ctx(), 80)
    packets.action(action(ME, SPELL, 0, { { MOB, TOO_FAR, 0 } }), ctx(), 80.4)
    local at, wait = packets.last_finish()
    eq({ at, math.floor(wait * 10 + 0.5) }, { 80, 29 })
    packets.action(action(ME, 6, 35, {}), ctx(), 90)
end)

test('a cast whose target died: held for the rest of its cast time too, any other cut cast is not', function ()
    local CUT, CANNOT_ATTACK, INTERRUPTED = 28787, 446, 16
    local c = ctx()
    c.cast_time = function (id) return ({ [4] = 2.5, [842] = 5 })[id] end
    local function wait_after(spell, message, late)
        packets.action(action(ME, 8, 24931, {}), c, 100)
        packets.action(action(ME, 8, CUT, { { ME, 0, spell } }), c, 101)
        packets.handle(message_packet(ME, 0, message), c, 101 + (late or 0))
        local at, wait = packets.last_finish()
        return math.floor((at + wait - 100) * 10 + 0.5) / 10  -- from the cast's start
    end
    eq({ died = wait_after(4, CANNOT_ATTACK), slow = wait_after(842, CANNOT_ATTACK),
         hit = wait_after(4, INTERRUPTED), unknown = wait_after(5, CANNOT_ATTACK), late = wait_after(4, CANNOT_ATTACK, 3) },
       { died = 5.0, slow = 9.5, hit = 3.1, unknown = 3.1, late = 3.1 })
    packets.action(action(ME, 6, 35, {}), c, 110)
end)

-- The server naming your target (0x058), your client asking to engage or switch to one (0x01A), and an auto-attack.
local function bytes(v, n)
    local d = {}
    for i = 0, n - 1 do d[#d + 1] = string.char(math.floor(v / 256 ^ i) % 256) end
    return table.concat(d)
end
local function target(sid, now)
    packets.handle({ id = 0x058, data = bytes(0, 4) .. bytes(ME, 4) .. bytes(sid, 4) .. bytes(0, 4) }, ctx(), now)
end
local function ask(action_id, sid, now, blocked)
    packets.sent({ id = 0x01A, blocked = blocked,
                   data = bytes(0, 4) .. bytes(sid, 4) .. bytes(0, 2) .. bytes(action_id, 2) .. bytes(0, 16) }, now)
end
local function swing(actor, at, now) packets.handle(raw_action(actor, 1, 0, { { at, { { 15, 0 } } } }), ctx(), now) end
local ATTACK, SWITCH, OTHER = 0x02, 0x0F, 0x1000101

test('opening: from each 0x058 until your own auto-attack at it; a target of none, or a zone, ends it', function ()
    eq(packets.opening(), false)
    target(MOB, 0)
    eq({ packets.opening() }, { true, MOB })
    swing(TRUST, MOB, 1); swing(MOB, ME, 1)
    packets.handle(raw_action(ME, SPELL, 1, { { TRUST, { { 0, 0 } } } }), ctx(), 1)
    eq(packets.opening(), true)   -- another's swing, your spell: not yours at it
    swing(ME, MOB, 1)
    eq(packets.opening(), false)  -- a miss (15) does
    target(MOB, 2)
    eq(packets.opening(), true)   -- engaged again, the same mob too
    target(0, 3)
    eq(packets.opening(), false)
    target(MOB, 4)
    packets.handle({ id = 0x00A, data = '' }, ctx(), 5)
    eq(packets.opening(), false)
end)

test('opening: a switch resets it as your client asks, before the server says; only a swing at the new target ends it', function ()
    target(MOB, 10); swing(ME, MOB, 11)
    eq(packets.opening(), false)
    ask(SWITCH, OTHER, 20)
    eq({ packets.opening() }, { true, OTHER })
    swing(ME, MOB, 20.3)          -- at the old one, on its way as you switched
    eq(packets.opening(), true)
    target(OTHER, 27)             -- after a long cast
    eq(packets.opening(), true)
    swing(ME, OTHER, 27.1)
    eq(packets.opening(), false)
    ask(ATTACK, MOB, 30)          -- /attack on another while engaged switches too
    eq(packets.opening(), true)
    swing(ME, MOB, 31)
    ask(ATTACK, MOB, 32); ask(SWITCH, MOB, 32)  -- the one you're on: the server does nothing
    ask(SWITCH, OTHER, 33, true)                -- never sent
    ask(0x09, OTHER, 33)                        -- an ability
    eq(packets.opening(), false)
end)

test('opening: disengaging ends it, and the same mob engaged again starts it as your client asks', function ()
    target(MOB, 35); swing(ME, MOB, 36)
    ask(0x04, MOB, 37)
    eq({ packets.opening() }, { false, nil })
    ask(ATTACK, MOB, 38)
    eq({ packets.opening() }, { true, MOB })
    ask(0x04, MOB, 39)
    eq({ packets.opening() }, { false, nil })
end)

test('opening: packets cut short change nothing; a swing at another mob counts only past 2 s', function ()
    target(MOB, 35)
    packets.sent({ id = 0x01A, data = bytes(0, 4) .. bytes(OTHER, 4) }, 35)
    packets.handle({ id = 0x058, data = bytes(0, 8) }, ctx(), 35)
    local e = raw_action(ME, 1, 0, { { MOB, { { 15, 0 } } } })
    for _, n in ipairs({ 0, 8, 18, 22 }) do
        packets.handle({ id = e.id, data = e.data:sub(1, n) }, ctx(), 35)
    end
    eq({ packets.opening() }, { true, MOB })
    swing(ME, OTHER, 37)
    eq({ packets.opening() }, { true, MOB })
    swing(ME, OTHER, 37.1)
    eq({ packets.opening() }, { false, OTHER })
end)

test('opening: an /assist, or a switch refused, ends by your swings at the mob you never left', function ()
    target(MOB, 40); swing(ME, MOB, 41)
    target(OTHER, 50)
    swing(ME, MOB, 51)
    eq(packets.opening(), true)
    swing(ME, MOB, 54)
    eq({ packets.opening() }, { false, MOB })
    packets.handle({ id = 0x00A, data = '' }, ctx(), 55)
end)
