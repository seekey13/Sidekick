-- core/resources.lua's read of the client's DATs, against a fake resource manager: a row's Name is { the client's
-- language, Japanese, English }, so the English name is the third on an English and a Japanese client alike
-- (issue #112: a Japanese client's catalog had only Japanese names, and nothing in core/knowledge.lua matched).
local resources = require('core.resources')

-- Every job's level 0 (unlearnable): LevelRequired[1] is no job's, then WAR..RUN.
local function levels(job, lv)
    local t = {}
    for i = 1, 23 do t[i] = 0 end
    if job then t[job + 1] = lv end
    return t
end

local ENGLISH = { 'Focus', '集中', 'Focus' }
local JAPANESE = { '集中', '集中', 'Focus' }

local function rm(rows)
    local function by_id(kind) return function (_, id) return rows[kind][id] end end
    return { GetSpellById = by_id('spells'), GetAbilityById = by_id('abilities'), GetItemById = by_id('items') }
end

test('a name read: English from the third, Japanese from the second, on either client', function ()
    eq({ resources.names({ Name = ENGLISH }) }, { 'Focus', '集中' })
    eq({ resources.names({ Name = JAPANESE }) }, { 'Focus', '集中' })
end)

test('a name read with no third, or an empty one: English from the first', function ()
    eq({ resources.names({ Name = { 'Focus', '集中' } }) }, { 'Focus', '集中' })
    eq({ resources.names({ Name = { 'Focus', '集中', '' } }) }, { 'Focus', '集中' })
end)

test('abilities on a Japanese client: by their English names, the Japanese kept', function ()
    local m = rm({ abilities = {
        [548] = { Name = JAPANESE, Type = 1, Element = 15, ManaCost = 0, TPCost = 0, RecastTimerId = 13, Targets = 1,
                  Range = 0, AreaRange = 0 },
        [550] = { Name = { 'チャクラ', 'チャクラ', 'Chakra' }, Type = 1, Element = 15, ManaCost = 0, TPCost = 0,
                  RecastTimerId = 15, Targets = 1, Range = 0, AreaRange = 0 },
        [600] = { Name = { '', '', '' } },  -- an unused id: no row
    } })
    local out = resources.abilities(m)
    eq({ out[548].en, out[548].jp, out[548].recast_id }, { 'Focus', '集中', 13 })
    eq({ out[550].en, out[550].jp }, { 'Chakra', 'チャクラ' })
    eq(out[600], nil)
end)

test('spells on a Japanese client: by their English names, the Japanese kept', function ()
    local m = rm({ spells = {
        [1] = { Name = { 'ケアル', 'ケアル', 'Cure' }, Type = 1, Skill = 33, Element = 6, Targets = 63, ManaCost = 8,
                CastTime = 8, RecastDelay = 20, Range = 20, AreaRange = 0, Requirements = 0, LevelRequired = levels(3, 1) },
    } })
    local out = resources.spells(m)
    eq({ out[1].en, out[1].jp, out[1].lv }, { 'Cure', 'ケアル', { [3] = 1 } })
end)

test('a client that reads in Japanese: Cure\'s first name is its Japanese one', function ()
    local function client(name) return rm({ spells = { [1] = name and { Name = name } } }) end
    eq(resources.japanese(client({ 'ケアル', 'ケアル', 'Cure' })), true)
    eq(resources.japanese(client({ 'Cure', 'ケアル', 'Cure' })), false)  -- an English client
    eq(resources.japanese(client({ 'Cure', '', 'Cure' })), false)  -- no Japanese name
    eq(resources.japanese(client(nil)), false)  -- no Cure
end)

test('items on a Japanese client: by their English names, the Japanese kept; a missing one false', function ()
    local items = resources.items(rm({ items = { [4148] = { Name = { '毒消し', '毒消し', 'Antidote' } } } }))
    eq(items[4148], { en = 'Antidote', jp = '毒消し' })
    eq(items[1], false)
end)
