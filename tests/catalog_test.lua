-- core/catalog.lua against the dumped client DATs (tests/data). Job-wide parity
-- with v2 lives in tools/parity.lua; this covers what parity can't: subjobs,
-- SCH's Addendum gate, level and learned gating, and name parsing.
local catalog = require('core.catalog')
local K = require('core.knowledge')
local res = {
    spells = dofile('tests/data/spells.lua'),
    abilities = dofile('tests/data/abilities.lua'),
    statuses = dofile('tests/data/statuses.lua'),
}

local WHM, BLM, RDM, BLU, SCH, BST, MNK = 3, 4, 5, 16, 20, 9, 2

-- Catalog for main/sub at the given levels; every spell learned unless `unlearned`
-- names it; abilities only those named in `jas`.
local function build(main, main_lv, sub, sub_lv, jas, unlearned)
    local has = {}
    for _, n in ipairs(jas or {}) do has[n] = true end
    return catalog.build(res, {
        main = main, main_lv = main_lv, sub = sub, sub_lv = sub_lv or 0,
        has_spell = function (id) return not (unlearned and unlearned[res.spells[id].en]) end,
        has_ability = function (id) return has[res.abilities[id].en] == true end,
    }, K)
end

local find = require('tests.fake').named

test('split parses roman and ninjutsu tiers, leaves other names alone', function ()
    eq({ catalog.split('Cure IV') }, { 'Cure', 4 })
    eq({ catalog.split('Utsusemi: Ni') }, { 'Utsusemi', 2 })
    eq({ catalog.split('Haste') }, { 'Haste', 1 })
    eq({ catalog.split('Addendum: White') }, { 'Addendum: White', 1 })
    eq({ catalog.split('Geo-INT') }, { 'Geo-INT', 1 })
end)

test('durations: every spell\'s base duration the knowledge gives, by tier, whoever casts it; none for the rest', function ()
    local d, songs = catalog.durations(res, K)
    eq({ d[43], d[129], d[57], d[108], d[110], d[115], d[397], d[4] }, { 1800, 1800, 180, 75, 60, 180, 120, nil })
    eq({ songs[397], songs[43], songs[57] }, { true, nil, nil })  -- Valor Minuet IV a song; Protect, Haste not
end)

test('WHM 75 Cure IV: heal from main, DAT level/cost, tier potency', function ()
    local a = find(build(WHM, 75), 'Cure IV')
    eq({ a.role, a.from, a.level, a.mp, a.potency, a.wakes }, { 'heal', 'main', 41, 88, 400, true })
end)

test('level gates spells: WHM 40 has no Cure IV', function ()
    eq(find(build(WHM, 40), 'Cure IV'), nil)
end)

test('unlearned spells are left out', function ()
    eq(find(build(WHM, 75, nil, 0, nil, { ['Cure IV'] = true }), 'Cure IV'), nil)
end)

test('subjob spells come from the sub at its level', function ()
    local cat = build(BLM, 75, WHM, 37)
    eq(find(cat, 'Cure III').from, 'sub')
    eq(find(cat, 'Cure IV'), nil)  -- WHM 41
end)

test('buff status: family name, explicit name, and the full name for tier II', function ()
    local cat = build(RDM, 75, WHM, 37)
    eq(find(cat, 'Protect IV').status, { 40 })
    eq(find(cat, 'Enfire II').status, { 277 })  -- "Enfire II", not Enfire's 94
    eq(find(build(WHM, 75), 'Protectra V').status, { 40 })
end)

test('SCH Addendum spells need Addendum or Enlightenment when only SCH can cast them', function ()
    eq(find(build(SCH, 75), 'Poisona').requires, { 401, 416 })
    eq(find(build(SCH, 75), 'Sleep').requires, { 402, 416 })  -- Addendum: Black
    eq(find(build(SCH, 75), 'Raise').requires, nil)           -- plain Raise needs nothing
end)

test('a knowledge row that would require more of an Addendum spell is refused, not dropped', function ()
    local k = setmetatable({ Poisona = { role = 'remove', removes = 'Poison', requires = 'Composure' } }, { __index = K })
    local ok, err = pcall(catalog.build, res, { main = SCH, main_lv = 75, sub_lv = 0,
        has_spell = function () return true end, has_ability = function () return false end }, k)
    eq({ ok, (tostring(err):match('Poisona: .*')) }, { false, 'Poisona: an Addendum spell can\'t require more' })
end)

test('a non-SCH source drops the Addendum gate (SCH/WHM, WHM/SCH)', function ()
    eq(find(build(SCH, 75, WHM, 37), 'Poisona').requires, nil)  -- WHM sub casts it at 6
    eq(find(build(WHM, 75, SCH, 37), 'Poisona').requires, nil)
    eq(find(build(SCH, 75, WHM, 37), 'Raise II').requires, { 401, 416 })  -- WHM 56, sub too low
end)

test('one action, several uses: Chakra heals and cures', function ()
    local cat = build(MNK, 75, nil, 0, { 'Chakra' })
    eq(find(cat, 'Chakra', 'heal') ~= nil, true)
    eq(find(cat, 'Chakra', 'remove').removes, { 3, 5 })
end)

test('kind-specific uses: BLU Wild Carrot heals, BST Wild Carrot is a pet move', function ()
    local blu = find(build(BLU, 75), 'Wild Carrot')
    eq({ blu.kind, blu.role, blu.potency }, { 'ma', 'heal', 120 })
    local bst = find(build(BST, 75, nil, 0, { 'Wild Carrot' }), 'Wild Carrot')
    eq({ bst.kind, bst.role, bst.area }, { 'pet', 'heal', 8 })
end)

test('heal fields: cast seconds, Regen ticks, boosts with their status', function ()
    local cat = build(WHM, 75, nil, 0, { 'Divine Seal' })
    eq({ find(cat, 'Cure V').cast, find(cat, 'Curaga').area, find(cat, 'Cure').skill }, { 2.5, 8, 33 })
    eq({ find(cat, 'Regen III', 'heal').tick, find(cat, 'Regen III', 'heal').status }, { 20, { 42 } })
    eq(find(cat, 'Regen III', 'buff').label, 'Regen (keep up)')
    local ds = find(cat, 'Divine Seal')
    eq({ ds.boost, ds.status }, { { kind = 'cure', factor = 2, mp = 1 }, { 78 } })
    eq(find(build(SCH, 75, nil, 0, { 'Accession' }), 'Accession').boost,
        { kind = 'healing', factor = 1, area = 10, mp = 2, tiers = 4 })
end)

test('a tier past the table has no tick nor duration, not the whole list', function ()
    local k = setmetatable({ Regen = { role = 'heal', status = 'Regen', tick = { 5, 12, 20 }, duration = { 75, 60, 60 } } },
        { __index = K })
    local cat = catalog.build(res, { main = WHM, main_lv = 99, sub_lv = 0,
        has_spell = function () return true end, has_ability = function () return false end }, k)
    local iii, iv = find(cat, 'Regen III', 'heal'), find(cat, 'Regen IV', 'heal')
    eq({ iii.tick, iii.duration, iv.tick, iv.duration }, { 20, 60, 0, nil })
end)

test('the tiers past 75 have their values: Cure VI, Curaga V, Regen IV and V, Curing Waltz V', function ()
    local DNC = 19
    local whm, sch = build(WHM, 99), build(SCH, 99)
    local iv, v = find(whm, 'Regen IV', 'heal'), find(sch, 'Regen V', 'heal')
    eq({ find(whm, 'Cure VI').potency, find(whm, 'Curaga V').potency, iv.tick, iv.duration, v.tick, v.duration,
         find(sch, 'Regen V', 'buff').duration },
       { 890, 600, 30, 60, 40, 60, 60 })
    eq(find(build(DNC, 99, nil, 0, { 'Curing Waltz V' }), 'Curing Waltz V').potency, 787)
end)

test('RDM past 75: Temper and the Gain- spells are buffs, the Gain- spells one pick, either server\'s status counting', function ()
    local cat = build(RDM, 99)
    local temper, str, chr = find(cat, 'Temper'), find(cat, 'Gain-STR'), find(cat, 'Gain-CHR')
    eq({ temper.role, temper.status, temper.duration, temper.level }, { 'buff', { 432 }, 180, 95 })
    eq({ str.role, str.pick_one, str.status, str.duration }, { 'buff', 'gain', { 80, 119 }, 300 })
    eq(chr.status, { 86, 125 })
    eq(find(build(RDM, 94), 'Temper'), nil)
    eq(find(build(RDM, 80), 'Gain-VIT'), nil)
end)

test('past 99 a spell\'s level is the job points spent on the main job: Refresh III and Temper II at 1200', function ()
    local function jp(main, main_lv, spent, sub, sub_lv)
        return catalog.build(res, { main = main, main_lv = main_lv, sub = sub, sub_lv = sub_lv or 0, jp_spent = spent,
            has_spell = function () return true end, has_ability = function () return false end }, K)
    end
    local cat = jp(RDM, 99, 1200)
    local r3, t2 = find(cat, 'Refresh III'), find(cat, 'Temper II')
    eq({ r3.role, r3.from, r3.level, r3.status }, { 'buff', 'main', 1200, { 43 } })
    eq({ t2.role, t2.family, t2.tier, t2.status, t2.level }, { 'buff', 'Temper', 2, { 432 }, 1200 })
    eq(find(jp(RDM, 99, 1199), 'Temper II'), nil)
    eq(find(build(RDM, 99), 'Refresh III'), nil)  -- no job points read: none
    eq(find(jp(RDM, 98, 2100), 'Refresh III'), nil)  -- job points count at 99 only
    eq(find(jp(WHM, 99, 2100, RDM, 49), 'Refresh III'), nil)  -- a subjob's never: they're the main job's
    eq(find(jp(22, 99, 550), 'Temper').from, 'main')  -- RUN's Temper is a job point spell
end)

-- Every job at 99 with 2100 job points spent, every spell learned and every ability listed: each row is used, so
-- a status name the client lacks (an assert in catalog.build) shows up here and not in game.
local function maxed(main, jas)
    local has = {}
    for _, n in ipairs(jas or {}) do has[n] = true end
    return catalog.build(res, { main = main, main_lv = 99, sub_lv = 0, jp_spent = 2100,
        has_spell = function () return true end,
        has_ability = function (id) return jas == nil or has[res.abilities[id].en] == true end }, K)
end

test('every job at 99 with job points, every spell and ability: each knowledge row\'s statuses are the client\'s', function ()
    for job = 1, 22 do
        local ok, err = pcall(maxed, job)
        eq(ok, true, ('job %d: %s'):format(job, tostring(err)))
    end
end)

-- The uses of `name` in `cat`, one per role: { [role] = action }.
local function roles(cat, name)
    local out = {}
    for _, a in ipairs(cat) do if a.name == name then out[a.role] = a end end
    return out
end

test('past 75, white magic: Cura heals, the Boost- spells one pick, Sacrosanctity; no Full Cure', function ()
    local whm = maxed(WHM, { 'Sacrosanctity' })
    local c1, c2, c3 = find(whm, 'Cura'), find(whm, 'Cura II'), find(whm, 'Cura III')
    eq({ c1.role, c1.potency, c2.potency, c3.potency, c1.wakes, c1.from }, { 'heal', 30, 60, 130, true, 'main' })
    local str, chr = find(whm, 'Boost-STR'), find(whm, 'Boost-CHR')
    eq({ str.role, str.pick_one, str.status, str.duration, chr.status }, { 'buff', 'stat_boost', { 80, 119 }, 300, { 86, 125 } })
    eq({ #str.others, str.others[1], str.others[14], find(maxed(RDM), 'Gain-STR').others }, { 14, 80, 125, nil })
    local s = find(whm, 'Sacrosanctity')
    eq({ s.role, s.gate, s.status }, { 'buff', 'combat', { 477 } })
    eq(find(whm, 'Full Cure').role, nil)  -- listed, not automated: its cost and effect unknown to LSB
    eq(find(build(WHM, 39), 'Cura'), nil)
end)

test('past 75, Scholar, Rune Fencer, Dark Knight: their buffs, Drain III, Endark II at 100 job points', function ()
    local sch = maxed(SCH)
    eq(find(sch, 'Adloquium').status, { 170 })
    local up, down = find(sch, 'Animus Augeo'), find(sch, 'Animus Minuo')
    eq({ up.pick_one, up.status, down.pick_one, down.status }, { nil, { 289 }, nil, { 291 } })  -- a row each
    local em = find(sch, 'Embrava')
    eq({ em.role, em.requires, em.status, em.mpp }, { 'buff', { 377 }, { 228 }, 20 })  -- only under Tabula Rasa
    -- A storm II (100 job points) shows a status of its own named as the storm I's, whose lower id a name gives.
    eq({ find(sch, 'Sandstorm').status, find(sch, 'Sandstorm II').status, find(sch, 'Voidstorm II').status },
       { { 181, 592 }, { 181, 592 }, { 185, 596 } })
    local run = maxed(22, { 'One for All', 'Battuta', 'Liement' })
    eq({ find(run, 'Crusade').status, find(run, 'Crusade').role }, { { 289 }, 'buff' })
    eq({ find(run, 'One for All').gate, find(run, 'One for All').status }, { 'combat', { 538 } })
    eq({ find(run, 'Battuta').role, find(run, 'Liement').role }, { 'ward', 'ward' })
    local drk = maxed(8)
    eq(find(drk, 'Drain III').potency, 240)
    local e1, e2 = find(drk, 'Endark'), find(drk, 'Endark II')
    eq({ e1.role, e1.status, e2.family, e2.tier, e2.status, e2.level }, { 'buff', { 288 }, 'Endark', 2, { 288 }, 100 })
end)

test('past 75, ninjutsu: Gekka and Yain one pick, Myoshu, Migawari and Kakka, each with its own tool', function ()
    local nin = maxed(13)
    local function t(name) local a = find(nin, name); return { a.role, a.pick_one, a.status, a.tool } end
    eq(t('Gekka: Ichi'), { 'buff', 'nin_enmity', { 289 }, 8803 })
    eq(t('Yain: Ichi'), { 'buff', 'nin_enmity', { 171 }, 8804 })
    eq(t('Myoshu: Ichi'), { 'buff', nil, { 290 }, 2642 })
    eq(t('Migawari: Ichi'), { 'buff', nil, { 471 }, 2970 })
    eq(t('Kakka: Ichi'), { 'buff', nil, { 227 }, 2644 })
end)

test('past 75, blue magic: White Wind and Restoral heal, Exuviation heals you and erases, Winds of Promyvion erases',
        function ()
    local blu = maxed(BLU)
    eq({ find(blu, 'White Wind').potency, find(blu, 'White Wind').area }, { 600, 8 })
    eq({ find(blu, 'Restoral').role, find(blu, 'Restoral').potency }, { 'heal', nil })  -- learned from a cast
    local ex = roles(blu, 'Exuviation')
    eq({ ex.heal.potency, ex.heal.area, ex.remove.one_of, ex.remove.area }, { 90, 0, true, 0 })
    local winds = find(blu, 'Winds of Promy.')
    eq({ winds.role, winds.one_of, winds.shared, winds.area }, { 'remove', true, nil, 8 })  -- not Esuna's rule
    eq(find(maxed(WHM), 'Esuna').shared, true)
    local function b(name) local a = find(blu, name); return { a.role, a.status, a.area } end
    eq(b('Regeneration'), { 'buff', { 42 }, 0 })
    eq(b('Nat. Meditation'), { 'buff', { 91 }, 0 })
    eq(b('Erratic Flutter'), { 'buff', { 33 }, 0 })
    eq({ find(blu, 'Mighty Guard').status, find(blu, 'Mighty Guard').requires }, { { 604 }, { 485 } })  -- Unbridled
end)

test('past 75, job abilities: combat buffs for MNK, BST (with a pet), PLD, RNG and COR', function ()
    local function ja(job, name)
        local a = find(maxed(job, { name }), name)
        return { a.role, a.gate, a.status, a.pet }
    end
    eq(ja(MNK, 'Mantra'), { 'buff', 'combat', { 88 }, nil })
    eq(ja(MNK, 'Formless Strikes'), { 'buff', 'combat', { 341 }, nil })
    eq(ja(BST, 'Killer Instinct'), { 'buff', 'combat', { 349 }, true })
    eq(ja(7, 'Palisade'), { 'buff', 'combat', { 478 }, nil })
    eq(ja(11, 'Decoy Shot'), { 'buff', 'combat', { 482 }, nil })
    eq(ja(11, 'Hover Shot'), { 'buff', 'combat', { 628 }, nil })
    eq(ja(17, 'Triple Shot'), { 'buff', 'combat', { 467 }, nil })
end)

test('Summoner: Elemental Siphon with a spirit out; the other avatars\' wards, listed by level as Carbuncle\'s are',
        function ()
    local SMN = 15
    local function smn(lv) return build(SMN, lv, nil, 0, { 'Elemental Siphon' }) end
    local siphon = find(smn(50), 'Elemental Siphon')
    eq({ siphon.role, siphon.pet[1], #siphon.pet }, { 'recover', 'FireSpirit', 8 })
    local cat = smn(99)
    local ww = find(cat, 'Whispering Wind')
    eq({ ww.role, ww.kind, ww.pet, ww.potency, ww.hidden, ww.wakes }, { 'heal', 'pet', { 'Garuda' }, 200, true, nil })
    local spring = roles(cat, 'Spring Water')
    eq({ spring.heal.wakes, spring.remove.pet, spring.remove.removes }, { true, { 'Leviathan' }, { 3, 4, 5, 6, 7, 8 } })
    local ruby = find(cat, 'Soothing Ruby')
    local erase = find(maxed(WHM), 'Erase')
    eq({ ruby.role, ruby.pet, ruby.removes[1], #ruby.removes }, { 'remove', { 'Carbuncle' }, 3, 7 + #erase.removes })
    local function ward(name) local a = find(cat, name); return { a.role, a.pet[1], a.status } end
    eq(ward('Aerial Armor'), { 'buff', 'Garuda', { 36 } })
    eq(ward('Frost Armor'), { 'buff', 'Shiva', { 35 } })
    eq(ward('Rolling Thunder'), { 'buff', 'Ramuh', { 98 } })
    eq(ward('Crimson Howl'), { 'buff', 'Ifrit', { 68 } })
    eq(ward('Lightning Armor'), { 'buff', 'Ramuh', { 38 } })
    eq(ward('Ecliptic Growl'), { 'buff', 'Fenrir', { 80, 119 } })
    eq(ward('Earthen Ward'), { 'buff', 'Titan', { 37 } })
    eq(ward('Noctoshield'), { 'buff', 'Diabolos', { 116 } })
    eq(ward('Ecliptic Howl'), { 'buff', 'Fenrir', { 90, 92 } })
    eq(ward('Dream Shroud'), { 'buff', 'Diabolos', { 190, 191 } })
    eq(ward('Earthen Armor'), { 'buff', 'Titan', { 458 } })
    eq(ward('Inferno Howl'), { 'buff', 'Ifrit', { 94 } })
    eq(ward('Heavenward Howl'), { 'buff', 'Fenrir', { 487, 488 } })
    eq(ward('Soothing Current'), { 'buff', 'Leviathan', { 586 } })
    local h1, h2 = find(cat, 'Hastega'), find(cat, 'Hastega II')
    eq({ h1.kind, h1.status, h2.family, h2.tier }, { 'pet', { 33 }, 'Hastega', 2 })
    eq(find(smn(98), 'Hastega II'), nil)
    eq(find(smn(47), 'Hastega'), nil)
    eq(find(smn(48), 'Hastega').hidden, true)
    -- The spell named Hastega is no player's: the pact's row isn't it.
    eq(find(build(WHM, 75), 'Hastega'), nil)
end)

test('items: last, used on you, specific first, spelled as the client does', function ()
    local named = { spells = res.spells, abilities = res.abilities, statuses = res.statuses,
                    items = { [5356] = { en = 'Rmdy. Ointment', jp = '' } } }
    local cat = catalog.build(named, { main = BLM, main_lv = 75, sub_lv = 0,
        has_spell = function () return true end, has_ability = function () return false end }, K)
    local tail = {}
    for i = #cat - 8, #cat do tail[#tail + 1] = cat[i].name end
    eq(tail, { 'Antidote', 'Eye Drops', 'Echo Drops', 'Holy Water', 'Tincture', 'Hallowed Water',
               'Rmdy. Ointment', 'Remedy', 'Panacea' })
    eq(cat[#cat - 9].kind ~= 'item', true)
    local echo = find(cat, 'Echo Drops')
    eq({ echo.kind, echo.role, echo.id, echo.removes, echo.targets }, { 'item', 'remove', 4151, { 6 }, 1 })
    eq(find(cat, 'Rmdy. Ointment').family, 'Remedy Ointment')
end)

test('families without knowledge are listed with no role', function ()
    local a = find(build(BLM, 75), 'Fire IV')
    eq({ a ~= nil, a and a.role }, { true, nil })
end)

test('trust spells are not catalogued', function ()
    eq(find(build(WHM, 75), 'Shantotto'), nil)
end)

-- The server lists some abilities only while they can be used (LSB's addType):
-- pet commands, blood pacts and Ready moves with the right pet out, stratagems
-- under their Arts. Each is catalogued by its job and level anyway, once.
test('a PUP has every maneuver and Deploy even when the client lists none', function ()
    local PUP, WAR = 18, 1
    local names = {}
    for _, a in ipairs(build(PUP, 75, nil, 0, {})) do
        if a.role == 'maneuver' then names[#names + 1] = a.name end
    end
    eq(names, { 'Fire Maneuver', 'Ice Maneuver', 'Wind Maneuver', 'Earth Maneuver',
                'Thunder Maneuver', 'Water Maneuver', 'Light Maneuver', 'Dark Maneuver' })
    local n = 0
    for _, a in ipairs(build(PUP, 75, nil, 0, { 'Fire Maneuver' })) do
        if a.name == 'Fire Maneuver' then n = n + 1 end
    end
    eq(n, 1)
    local deploy = find(build(PUP, 75, nil, 0, {}), 'Deploy')
    eq({ deploy.role, deploy.kind, deploy.hidden }, { 'pet_send', 'pet', true })
    eq(find(build(WAR, 75, PUP, 37, {}), 'Ice Maneuver').role, 'maneuver')
    eq(find(build(WHM, 75, nil, 0, {}), 'Fire Maneuver'), nil)
end)

test('pet commands and pacts by job and level, with no pet out', function ()
    local SMN, BST_ = 15, BST
    local function has(list, ...)
        local out = {}
        for i, name in ipairs({ ... }) do out[i] = find(list, name) ~= nil end
        return out
    end
    eq(has(build(SMN, 75), 'Assault', 'Avatar\'s Favor', 'Healing Ruby', 'Healing Ruby II', 'Shining Ruby'),
       { true, true, true, true, true })
    -- Shining Ruby at 24, Avatar's Favor at 55, Healing Ruby II at 65.
    eq(has(build(SMN, 50), 'Assault', 'Avatar\'s Favor', 'Healing Ruby', 'Healing Ruby II', 'Shining Ruby'),
       { true, false, true, false, true })
    eq(has(build(WHM, 75, SMN, 20), 'Assault', 'Healing Ruby', 'Shining Ruby'), { true, true, false })
    eq(has(build(BST_, 75), 'Fight'), { true })
    local carrot = find(build(BST_, 75), 'Wild Carrot', 'heal')
    eq({ carrot.kind, carrot.hidden }, { 'pet', true })
    eq(has(build(BST_, 20), 'Wild Carrot'), { false })  -- Ready moves from 25
    eq(has(build(WHM, 75), 'Fight', 'Assault', 'Deploy', 'Healing Ruby'), { false, false, false, false })
end)

test('stratagems by SCH level, outside either Arts', function ()
    local function names(list)
        local out, seen = {}, {}
        for _, a in ipairs(list) do
            if a.hidden and a.kind == 'ja' and not seen[a.name] then out[#out + 1] = a.name; seen[a.name] = true end
        end
        table.sort(out)
        return out
    end
    eq(names(build(SCH, 75)), { 'Accession', 'Addendum: Black', 'Addendum: White', 'Alacrity', 'Celerity',
                                'Parsimony', 'Penury', 'Rapture', 'Tranquility' })
    eq(names(build(SCH, 30)), { 'Addendum: Black', 'Addendum: White', 'Alacrity', 'Celerity', 'Parsimony', 'Penury' })
    eq(names(build(RDM, 75, SCH, 37)), { 'Addendum: Black', 'Addendum: White', 'Alacrity', 'Celerity', 'Parsimony', 'Penury' })
    -- Listed by the client too: still once each, and not marked when knowledge has no `learn`.
    local both = build(SCH, 75, nil, 0, { 'Penury', 'Light Arts' })
    local n = 0
    for _, a in ipairs(both) do if a.name == 'Penury' then n = n + 1 end end
    eq({ n, find(both, 'Light Arts').hidden }, { 1, nil })
end)

test('MP cost is the client\'s, even where the CatsEyeXI server lists another', function ()
    eq(find(build(WHM, 75), 'Arise').mp, 150)  -- server spell_list says 300
end)
