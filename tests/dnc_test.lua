-- Dancer (jobs/dnc.lua): the stances' blocks, Trance's free TP, and finishing moves past five.
local can = require('core.can')
local settings = require('core.settings')
local fake = require('tests.fake')

local DNC, WHM = 19, 3
local SABER, FAN, TRANCE = 410, 411, 376
local FM4, FM5, FM6 = 384, 385, 588  -- Finishing Move (4), (5), (6+)
local cat = fake.catalog(DNC, 75, WHM, 37, { 'Curing Waltz', 'Curing Waltz II', 'Curing Waltz III',
    'Curing Waltz IV', 'Divine Waltz', 'Healing Waltz', 'Drain Samba', 'Aspir Samba', 'Haste Samba',
    'Saber Dance', 'Fan Dance', 'No Foot Rise', 'Reverse Flourish', 'Presto' })

local named = fake.named

-- DNC 75 / WHM 37 with `tp`, these statuses on you, and `others`; `over` sets snapshot fields.
local function snap(tp, buffs, others, over)
    local o = { main = DNC, main_lv = 75, sub = WHM, sub_lv = 37 }
    for k, v in pairs(over or {}) do o[k] = v end
    local g = fake.snap(others, o)
    g.me.tp = tp
    for _, id in ipairs(buffs or {}) do g.me.buffs[id] = true end
    return g
end

-- Rows on: { ['Saber Dance'] = true, samba = 'Haste Samba', ... } (a string picks the spell).
local function cfg_with(rows)
    local cfg = settings.defaults()
    for key, v in pairs(rows or {}) do cfg.rows[key] = { on = true, pick = type(v) == 'string' and v or nil } end
    return cfg
end

local function decide(g, cfg) return fake.decide(g, cat, cfg) end

test('catalog: Trance waives waltzes and Aspir Samba; stances name what they block', function ()
    eq({ named(cat, 'Curing Waltz III').trance, named(cat, 'Divine Waltz').trance,
         named(cat, 'Healing Waltz').trance, named(cat, 'Aspir Samba').trance },
       { true, true, true, true })
    eq({ named(cat, 'Drain Samba').trance, named(cat, 'Haste Samba').trance }, { nil, nil })
    eq({ named(cat, 'Curing Waltz').names, named(cat, 'Haste Samba').names },
       { { [SABER] = 'Saber Dance' }, { [FAN] = 'Fan Dance' } })
    eq({ named(cat, 'Reverse Flourish').requires, named(cat, 'No Foot Rise').status }, { { FM5, FM6 }, { FM5, FM6 } })
end)

test('Saber Dance: no waltz, and the row says why; the subjob cure heals instead', function ()
    local g = snap(1000, { SABER }, { { name = 'A', hpp = 45 } })
    eq({ can.use(named(cat, 'Curing Waltz II'), g) }, { false, 'blocked by Saber Dance' })
    eq(decide(g), '/ma "Cure III" 101')
    g.me.buffs[SABER] = nil
    eq(decide(g), '/ja "Curing Waltz IV" 101')
end)

test('Fan Dance: no samba', function ()
    local g = snap(1000, { FAN }, {}, { combat = true })
    eq({ can.use(named(cat, 'Haste Samba'), g) }, { false, 'blocked by Fan Dance' })
    eq(decide(g, cfg_with({ samba = 'Haste Samba' })), nil)
end)

test('Trance: a waltz at no TP, the biggest one, since it costs nothing', function ()
    local g = snap(0, {}, { { name = 'A', hpp = 45 } })
    eq(decide(g), '/ma "Cure III" 101')    -- no TP, no waltz
    g.me.buffs[TRANCE] = true
    eq(can.use(named(cat, 'Curing Waltz IV'), g), true)
    eq(decide(g), '/ja "Curing Waltz IV" 101')
end)

test('Trance: a free waltz beats Regen for chip damage', function ()
    local g = snap(0, {}, { { name = 'A', hpp = 70 } })
    eq(decide(g), '/ma "Regen" 101')
    g.me.buffs[TRANCE] = true
    eq(decide(g), '/ja "Curing Waltz III" 101')
end)

test('Trance: Aspir Samba at no TP; Drain and Haste Samba still want theirs', function ()
    local g = snap(0, { TRANCE }, {}, { combat = true })
    eq(decide(g, cfg_with({ samba = 'Aspir Samba' })), '/ja "Aspir Samba" <me>')
    eq({ can.use(named(cat, 'Haste Samba'), g) }, { false, 'TP' })
    eq(decide(g, cfg_with({ samba = 'Haste Samba' })), nil)
end)

test('sambas and Presto go in combat only', function ()
    local cfg = cfg_with({ samba = 'Haste Samba', Presto = true })
    eq({ can.use(named(cat, 'Haste Samba'), snap(1000)) }, { false, 'combat only' })
    eq(decide(snap(1000), cfg), nil)
    eq(decide(snap(1000, {}, {}, { combat = true }), cfg), '/ja "Haste Samba" <me>')
    eq(decide(snap(1000), cfg_with({ Presto = true })), nil)
    eq(decide(snap(1000, {}, {}, { combat = true }), cfg_with({ Presto = true })), '/ja "Presto" <me>')
end)

test('Trance: a sleeper is woken with a free waltz rather than a cure', function ()
    local g = snap(1000, {}, { { name = 'A', buffs = { [2] = true } } })
    eq(decide(g), '/ma "Cure" 101')    -- 8 MP beats 200 TP
    g.me.buffs[TRANCE] = true
    eq(decide(g), '/ja "Curing Waltz" 101')
end)

test('finishing moves: Reverse Flourish at five or more, No Foot Rise under five', function ()
    local g = snap(200, { FM4 }, {}, { combat = true })
    eq({ can.use(named(cat, 'Reverse Flourish'), g) }, { false, 'needs Finishing Move (5)' })
    local cfg = cfg_with({ ['No Foot Rise'] = true })
    eq(decide(g, cfg), '/ja "No Foot Rise" <me>')
    for _, fm in ipairs({ FM5, FM6 }) do
        g = snap(200, { fm }, {}, { combat = true })
        eq(decide(g, cfg), '/ja "Reverse Flourish" <me>')
        g.me.tp = 1500  -- over the TP line: No Foot Rise has nothing to add
        eq(decide(g, cfg), nil)
    end
end)

-- TP reserve (heal.tp_reserve, can.tp_kept): waltzes leave it for what its chips name; critical (unless its
-- chip is ticked), waking, Trance and Contradance spend it. DNC/WAR, so no subjob cure steps in.
local WAR, SLEEP, POISON, CONTRADANCE = 1, 2, 3, 582
local bare = fake.catalog(DNC, 75, WAR, 37, { 'Curing Waltz', 'Curing Waltz II', 'Curing Waltz III',
    'Curing Waltz IV', 'Divine Waltz', 'Healing Waltz', 'Contradance' })

-- DNC 75 / WAR 37 at `tp` with `others`, on `buffs`; `waits` as fake.snap's.
local function war(tp, others, buffs, waits)
    local g = fake.snap(others, { main = DNC, main_lv = 75, sub = WAR, sub_lv = 37 }, waits)
    g.me.tp = tp
    for _, id in ipairs(buffs or {}) do g.me.buffs[id] = true end
    return g
end

-- The defaults with heal.tp_reserve at `reserve` and `keep` over heal.tp_keep.
local function reserving(reserve, keep)
    local cfg = settings.defaults()
    cfg.heal.tp_reserve = reserve
    for k, v in pairs(keep or {}) do cfg.heal.tp_keep[k] = v end
    return cfg
end

test('can.tp_kept: the reserve for a use whose chip is on; none for waking, a chip off or critical\'s unticked', function ()
    local h = reserving(1000, { danger = false }).heal
    eq({ can.tp_kept(h, 'efficient'), can.tp_kept(h, 'danger'), can.tp_kept(h, 'remove'),
         can.tp_kept(h, 'critical'), can.tp_kept(h, 'wake') }, { 1000, 0, 1000, 0, 0 })
    eq(can.tp_kept(reserving(1000, { critical = true }).heal, 'critical'), 1000)
    local g = war(1350)
    eq({ can.spare_tp(named(bare, 'Curing Waltz II'), g, h, 'efficient'),
         can.spare_tp(named(bare, 'Curing Waltz III'), g, h, 'efficient'),
         can.spare_tp(named(bare, 'Curing Waltz III'), g, h, 'danger') }, { true, false, true })
    eq(can.spare_tp(named(bare, 'Curing Waltz IV'), war(0, {}, { TRANCE }), h, 'efficient'), true)  -- free
end)

test('TP reserve: off at 0; a waltz goes only with the TP left over it, the biggest that leaves it', function ()
    local hurt = { { name = 'A', hpp = 45 } }
    eq(decide(snap(1350, {}, hurt)), '/ja "Curing Waltz IV" 101')
    eq(fake.decide(snap(1350, {}, hurt), cat, reserving(1000)), '/ja "Curing Waltz II" 101')  -- leaves 1000
    eq(fake.decide(snap(1100, {}, hurt), cat, reserving(1000)), '/ma "Cure III" 101')         -- the subjob's cure
    eq(fake.decide(war(1350, { { name = 'A', hpp = 65 } }), bare, reserving(1000)), '/ja "Curing Waltz II" 101')
end)

test('TP reserve: nothing left to spend says why in /sk plan', function ()
    local cmd, why = fake.decide(war(1100, { { name = 'A', hpp = 45 } }), bare, reserving(1000))
    eq({ cmd, why }, { nil, 'holding Curing Waltz IV: TP reserve' })
    cmd, why = fake.decide(war(1100, { { name = 'A', hpp = 65 } }), bare, reserving(1000))
    eq({ cmd, why }, { nil, 'holding Curing Waltz III: TP reserve' })
    -- at or under the reserve, the same one: weighed with the reserve waived, not by TP under it
    for _, tp in ipairs({ 1000, 700 }) do
        eq(select(2, fake.decide(war(tp, { { name = 'A', hpp = 65 } }), bare, reserving(1000))),
           'holding Curing Waltz III: TP reserve', tp)
    end
    eq(select(2, fake.decide(war(1100, { { name = 'A', hpp = 90 } }), bare, reserving(1000))), 'nothing to do')
end)

test('TP reserve: spent under critical, under Trance (free) and with Contradance up (not to waste it)', function ()
    eq(fake.decide(war(1100, { { name = 'A', hpp = 20 } }), bare, reserving(1000)), '/ja "Contradance" <me>')
    eq(fake.decide(war(1100, { { name = 'A', hpp = 20 } }, { CONTRADANCE }), bare, reserving(1000)),
       '/ja "Curing Waltz IV" 101')
    -- lifted into danger by someone else before the boosted waltz went: boosted, a smaller one does, and still
    -- spends the reserve (1100 - 500)
    eq(fake.decide(war(1100, { { name = 'A', hpp = 45 } }, { CONTRADANCE }), bare, reserving(1000)),
       '/ja "Curing Waltz III" 101')
    eq(fake.decide(war(0, { { name = 'A', hpp = 45 } }, { TRANCE }), bare, reserving(1000)), '/ja "Curing Waltz IV" 101')
end)

test('TP reserve: Critical heals ticked, critical leaves it too, and no Contradance goes for a waltz it holds', function ()
    local critical, dying = reserving(1000, { critical = true }), { { name = 'A', hpp = 20 } }
    eq({ fake.decide(war(1100, dying), bare, critical) }, { nil, 'holding Curing Waltz IV: TP reserve' })
    eq(fake.decide(war(1350, dying), bare, critical), '/ja "Contradance" <me>')  -- Curing Waltz II leaves it
    eq(fake.decide(war(0, dying, { TRANCE }), bare, critical), '/ja "Contradance" <me>')  -- for a free waltz
end)

test('TP reserve: its chips, one band at a time', function ()
    local danger, chip = { { name = 'A', hpp = 45 } }, { { name = 'A', hpp = 65 } }
    local no_danger, no_efficient = reserving(1000, { danger = false }), reserving(1000, { efficient = false })
    eq(fake.decide(war(1100, danger), bare, no_danger), '/ja "Curing Waltz IV" 101')
    eq(fake.decide(war(1100, chip), bare, no_danger), nil)
    eq(fake.decide(war(1100, chip), bare, no_efficient), '/ja "Curing Waltz III" 101')
    eq(fake.decide(war(1100, danger), bare, no_efficient), nil)
end)

test('TP reserve: a waltz it would hold back once ready never makes danger healing wait', function ()
    local waits = { ['Curing Waltz'] = 10, ['Curing Waltz II'] = 10, ['Curing Waltz III'] = 10,
                    ['Curing Waltz IV'] = 10, ['Divine Waltz'] = 10 }
    local hurt = { { name = 'A', hpp = 45 } }
    eq(select(2, fake.decide(war(1100, hurt, {}, waits), bare, reserving(0))), 'waiting for a cure')
    eq(select(2, fake.decide(war(1100, hurt, {}, waits), bare, reserving(1000))), 'nothing to do')
end)

test('TP reserve: efficient healing weighs a waltz by the TP over it', function ()
    local cfg = reserving(0)
    cfg.rows.Regen = { on = false }
    local function at(reserve)
        cfg.heal.tp_reserve = reserve
        local g = snap(1350, {}, { { name = 'A', hpp = 60 } })
        g.me.mp = 100
        return fake.decide(g, cat, cfg)
    end
    eq(at(0), '/ja "Curing Waltz III" 101')
    eq(at(800), '/ma "Cure III" 101')  -- 500 of the 550 over 800 costs more than 46 of 100 MP
end)

test('TP reserve: Healing Waltz leaves it while its chip is on', function ()
    local poisoned = { { name = 'A', buffs = { [POISON] = true } } }
    eq(fake.decide(war(300, poisoned), bare, reserving(0)), '/ja "Healing Waltz" 101')
    eq({ fake.decide(war(300, poisoned), bare, reserving(200)) }, { nil, 'holding Healing Waltz: TP reserve' })
    eq(fake.decide(war(400, poisoned), bare, reserving(200)), '/ja "Healing Waltz" 101')
    eq(fake.decide(war(300, poisoned), bare, reserving(200, { remove = false })), '/ja "Healing Waltz" 101')
end)

test('TP reserve: waking spends it, a sleeper in danger too', function ()
    eq(fake.decide(war(300, { { name = 'A', buffs = { [SLEEP] = true } } }), bare, reserving(1000)),
       '/ja "Curing Waltz" 101')
    eq(fake.decide(war(1100, { { name = 'A', hpp = 45, buffs = { [SLEEP] = true } } }), bare, reserving(1000)),
       '/ja "Curing Waltz" 101')
    eq(fake.decide(snap(1000, {}, { { name = 'A', buffs = { [SLEEP] = true } } }), cat, reserving(1000)),
       '/ma "Cure" 101')  -- a cheaper cure still wakes first
end)
