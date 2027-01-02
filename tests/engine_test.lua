-- core/engine.lua and the behaviors, on fake snapshots over a real catalog
-- (WHM 75 / BLM 37 from the dumped client data).
local engine = require('core.engine')
local settings = require('core.settings')
local fake = require('tests.fake')

local cat = fake.catalog(3, 75, 4, 37, { 'Divine Seal', 'Martyr' })
local snap = fake.snap

local function decide(g, cfg, mem, list) return fake.decide(g, list or cat, cfg, mem) end

-- Healing (behaviors/heal.lua). Members have 1000 HP; WHM 75 table potencies x 1.25.
local heal = require('behaviors.heal')
local stratagems = require('jobs.sch')
local observed = require('core.observed')
local can = require('core.can')
local status = require('core.status')

local DNC, SCH, PLD = 19, 20, 7
local DIVINE_SEAL, LIGHT_ARTS, ACCESSION, MAJESTY, REGEN = 78, 358, 366, 621, 42
local dnc = fake.catalog(3, 75, DNC, 37, { 'Curing Waltz', 'Curing Waltz II' })
local sch = fake.catalog(SCH, 75, nil, 0, { 'Accession' })

-- Four members at `hpp`, together or 20 yalms apart (past every heal's 10y radius).
local function four(hpp, spread)
    local t = {}
    for i = 1, 4 do t[i] = { name = 'P' .. i, hpp = hpp, pos = spread and { i * 20, 0, 0 } or nil } end
    return t
end

local function with(g, statuses)
    for _, id in ipairs(statuses) do g.me.buffs[id] = true end
    return g
end

-- Regen out of the way, for tests about something else.
local function no_regen()
    local cfg = settings.defaults()
    cfg.rows.Regen = { on = false }
    return cfg
end

test('efficient: the best HP per MP, never paying for overheal', function ()
    local cmd, intent = decide(snap({ { name = 'A', hpp = 70 } }), no_regen())
    eq({ cmd, intent.why }, { '/ma "Cure III" 101', 'efficient: A 70%' })    -- 250 of 300 for 46 MP
end)

-- The heal line raised to `n`, for tests about what goes on near full HP.
local function heal_under(n)
    local cfg = settings.defaults()
    cfg.heal.threshold = n
    return cfg
end

test('efficient runs from the danger line up to the heal line; the focus member has its own', function ()
    eq(decide(snap({ { name = 'A', hpp = 74 } })), '/ma "Regen II" 101')             -- under 75: 240 of 260
    eq({ decide(snap({ { name = 'A', hpp = 76 } })) }, { nil, 'nothing to do' })  -- over it: left be
    local cfg = settings.defaults()
    cfg.heal.focus = 'A'
    eq(decide(snap({ { name = 'A', hpp = 80 } }), cfg), '/ma "Regen" 101')             -- under the focus line, 85
    eq({ decide(snap({ { name = 'A', hpp = 86 } }), cfg) }, { nil, 'nothing to do' })
    local cmd, intent = decide(snap({ { name = 'A', hpp = 90 } }), heal_under(99))
    eq({ cmd, intent.why }, { '/ma "Cure" 101', 'efficient: A 90%' })    -- 37.5 of 100 for 8 MP
    eq({ decide(snap({ { name = 'A', hpp = 100 } }), heal_under(99)) }, { nil, 'nothing to do' })
end)

test('efficient waits while every heal would overheal', function ()
    local cfg = heal_under(99)
    eq({ decide(snap({ { name = 'A', hpp = 98 } }), cfg) }, { nil, 'nothing to do' })  -- 20 missing: Cure is 37.5
    eq(decide(snap({ { name = 'A', hpp = 96 } }), cfg), '/ma "Cure" 101')                -- 40 missing: Cure fits
    eq(decide(snap({ { name = 'A', hpp = 49 }, { name = 'B', hpp = 98 } }, nil, { Cure = 5 }), cfg),
        '/ma "Cure V" 101')    -- danger is untouched
end)

test('Regen: the biggest whose whole total lands', function ()
    eq(decide(snap({ { name = 'A', hpp = 85 } }), heal_under(90)), '/ma "Regen" 101')    -- 125 of 150 for 15 MP
    eq(decide(snap({ { name = 'A', hpp = 70 } })), '/ma "Regen II" 101')     -- 240 of 300 for 36 MP
    eq(decide(snap({ { name = 'A', hpp = 60 } })), '/ma "Regen III" 101')    -- 400 of 400 for 64 MP
end)

test('Regen wins a big enough gap; while it ticks efficient waits, danger does not', function ()
    eq(decide(snap({ { name = 'A', hpp = 60 } })), '/ma "Regen III" 101')    -- 400 over 60s for 64 MP
    local pending = { name = 'A', hpp = 60, hot = 400, buffs = { [REGEN] = true } }
    eq({ decide(snap({ pending })) }, { nil, 'nothing to do' })
    eq(decide(snap({ { name = 'A', hpp = 45, hot = 400, buffs = { [REGEN] = true } } })), '/ma "Cure V" 101')
end)

test('a Regen not yours counts as a whole Regen I still to come', function ()
    local theirs = function (hpp) return { { name = 'A', hpp = hpp, buffs = { [REGEN] = true } } } end
    local full = heal_under(99)
    eq({ decide(snap(theirs(90)), full) }, { nil, 'nothing to do' })  -- 100 missing, 125 on its way
    eq(decide(snap(theirs(70)), full), '/ma "Cure" 101')                -- 300 missing: the other 175
    eq({ decide(snap(theirs(70))) }, { nil, 'nothing to do' })        -- on the heal line (75), 700 + 125 is over it
    eq(decide(snap(theirs(45))), '/ma "Cure V" 101')                    -- danger ignores it
    eq({ decide(snap({ { name = 'A', hpp = 90, buffs = { [539] = true } } }), full) }, { nil, 'nothing to do' })  -- GEO aura
    -- Yours on its last tick (or stretched past the table by gear) has nothing left to come.
    eq(decide(snap({ { name = 'A', hpp = 90, hot = 0, buffs = { [REGEN] = true } } }), full), '/ma "Cure" 101')
end)

test('a Regen sent is counted once it lands, tick by tick', function ()
    local _, intent = decide(snap({ { name = 'A', hpp = 60 } }))
    intent.sent(0)
    observed.landed('ma111', 101, 10)
    eq({ observed.hot(101, 10, true), observed.hot(101, 40, true), observed.hot(101, 70, true) }, { 400, 200, 0 })
    eq(observed.hot(101, 90, true), 0)    -- still up past the table: yours, with nothing counted
    eq(observed.hot(101, 95), nil)        -- gone: over
    eq(observed.hot(101, 96, true), nil)  -- a Regen there now isn't yours
end)

test('Curaga for a bunched group, a single heal once they spread', function ()
    local cmd, intent = decide(snap(four(70)))
    eq({ cmd, intent.why }, { '/ma "Curaga III" 1', 'efficient: P1 70% +3' })  -- 1200 HP for 180 MP
    eq(decide(snap(four(70, true))), '/ma "Regen II" 101')
end)

test('each member helped weighs in: Curaga for three, one at a time for two', function ()
    local three = { { name = 'P1', hpp = 70 }, { name = 'P2', hpp = 70 }, { name = 'P3', hpp = 70 } }
    eq(decide(snap(three)), '/ma "Curaga III" 1')  -- 900 for 180 MP x sqrt 3 beats Regen II's 240 for 36
    table.remove(three)
    eq(decide(snap(three)), '/ma "Regen II" 101')      -- 600 for 180 MP x sqrt 2 does not
end)

test('efficient: never a Curaga for one member, whoever else is scratched or whatever else can go', function ()
    local cfg = no_regen()
    cfg.heal.never = { Cure = true, ['Cure II'] = true, ['Cure III'] = true, ['Cure IV'] = true, ['Cure V'] = true }
    local function pick(other)
        local g = snap({ { name = 'A', hpp = 60 }, { name = 'B', hpp = other }, { name = 'C', hpp = 80 } })
        g.learned = { ma9 = 400 }
        return (decide(g, cfg))
    end
    eq(pick(80), nil)                    -- B and C hurt, but over the heal line (75): A alone counts
    eq(pick(60), '/ma "Curaga III" 1')  -- two under it
end)

test('danger: never a Curaga for one member, nor a wait for one; critical still takes it', function ()
    local function pick(others, waits, cfg)
        local g = snap(others, nil, waits)
        g.learned = { ma9 = 523, ma10 = 1023 }  -- Curaga III and IV as seen in play, past the table's
        return (decide(g, cfg))
    end
    local function party(hpp, other)
        return { { name = 'A', hpp = hpp, max_hp = 1500 }, { name = 'B', hpp = other or 88, max_hp = 1500 } }
    end
    local v, both = { ['Cure V'] = 5 }, { ['Cure V'] = 5, ['Cure IV'] = 5 }
    eq(pick(party(35), v), '/ma "Cure IV" 101')
    eq(pick(party(35), both), '/ma "Cure III" 101')
    eq(pick(party(35, 40), v), '/ma "Curaga IV" 1')  -- two in danger
    local cfg = settings.defaults()
    cfg.heal.never = { Cure = true, ['Cure II'] = true, ['Cure III'] = true }
    eq({ decide(snap(party(35), nil, both), cfg) }, { nil, 'waiting for a cure' })  -- Curagas ready: waits for a Cure
    cfg.rows.Cura = { on = false }
    cfg.heal.never['Cure IV'], cfg.heal.never['Cure V'] = true, true
    eq(pick(party(35), nil, cfg), nil)  -- nothing else to heal with: still none
    eq(pick(party(35, 40), nil, cfg), '/ma "Curaga IV" 1')
    local waits = { Curaga = 5, ['Curaga II'] = 5, ['Curaga III'] = 5, ['Curaga IV'] = 5 }
    eq({ decide(snap(party(35), nil, waits), cfg) }, { nil, 'nothing to do' })  -- no hold for one
    eq({ decide(snap(party(35, 40), nil, waits), cfg) }, { nil, 'waiting for a cure' })
    -- Two in danger that no one Curaga covers: each is one member. No Curaga, and no wait for one.
    local apart = party(35, 40)
    apart[2].pos = { 18, 0, 0 }
    eq(pick(apart, nil, cfg), nil)
    eq({ decide(snap(apart, nil, waits), cfg) }, { nil, 'nothing to do' })
    -- Critical would take the Curaga for one: it waits for it.
    waits['Divine Seal'], waits.Martyr = 60, 60
    eq({ decide(snap(party(25), nil, waits), cfg) }, { nil, 'waiting for a cure' })
    both['Divine Seal'], both.Martyr = 60, 60
    eq(pick(party(25), both), '/ma "Curaga IV" 1')  -- critical: the biggest heal, one member or not
end)

test('danger: Divine Waltz, which costs no MP, still goes for one member', function ()
    local list = fake.catalog(3, 75, DNC, 37, { 'Divine Waltz' })
    local g = snap({ { name = 'A', hpp = 45 } }, nil,
        { Cure = 3, ['Cure II'] = 3, ['Cure III'] = 3, ['Cure IV'] = 3, ['Cure V'] = 3 })
    g.me.tp = 1000
    eq(decide(g, nil, nil, list), '/ja "Divine Waltz" 1')
end)

test('danger: an instant waltz before a slower, bigger cure', function ()
    local g = snap({ { name = 'A', hpp = 45 } })
    g.me.tp = 400
    local cmd, intent = decide(g, nil, nil, dnc)
    eq({ cmd, intent.why }, { '/ja "Curing Waltz II" 101', 'danger: A 45%' })
end)

-- At 99, 2000 MP: the tiers past 75 (Cure VI, Regen IV and V, Curing Waltz V).
local function at99(others, main, sub)
    local g = snap(others, { main = main, main_lv = 99, sub = sub, sub_lv = sub and 49 or 0 })
    g.me.mp = 2000
    return g
end

test('danger at 99: the cheapest Cure that covers the need, Cure VI only past Cure V', function ()
    local whm = fake.catalog(3, 99, 4, 49, { 'Divine Seal', 'Martyr' })
    local function pick(max_hp) return (decide(at99({ { name = 'A', hpp = 45, max_hp = max_hp } }, 3, 4), nil, nil, whm)) end
    -- 165, 440, 550 and 1100 missing: Cure VI (1112.5) is the faster cast, but III, IV and V cover theirs for less
    eq({ pick(300), pick(800), pick(1000), pick(2000) },
       { '/ma "Cure III" 101', '/ma "Cure IV" 101', '/ma "Cure V" 101', '/ma "Cure VI" 101' })
end)

test('efficient at 99: Regen IV and V heal, the biggest whose whole total lands', function ()
    local member = { { name = 'A', hpp = 55, max_hp = 2000 } }    -- 900 missing
    eq(decide(at99(member, 3, 4), nil, nil, fake.catalog(3, 99, 4, 49)), '/ma "Regen IV" 101')    -- 600 for 82 MP
    member = { { name = 'A', hpp = 55, max_hp = 2000 } }
    eq(decide(at99(member, SCH), nil, nil, fake.catalog(SCH, 99, nil, 0)), '/ma "Regen V" 101')  -- 800 for 100 MP
end)

test('danger at 99: Curing Waltz V for a need past IV, IV for one it covers', function ()
    local dnc99 = fake.catalog(DNC, 99, nil, 0,
        { 'Curing Waltz', 'Curing Waltz II', 'Curing Waltz III', 'Curing Waltz IV', 'Curing Waltz V' })
    local function pick(max_hp)
        local g = at99({ { name = 'A', hpp = 45, max_hp = max_hp } }, DNC)
        g.me.mp, g.me.tp = 0, 1000
        return (decide(g, nil, nil, dnc99))
    end
    eq({ pick(2000), pick(1000) }, { '/ja "Curing Waltz V" 101', '/ja "Curing Waltz IV" 101' })  -- 1100 and 550 missing
end)

test('critical: Divine Seal, then the boosted cure that does the job cheapest', function ()
    local g = snap({ { name = 'A', hpp = 20 } })
    eq(decide(g), '/ja "Divine Seal" <me>')
    eq(decide(with(g, { DIVINE_SEAL })), '/ma "Cure IV" 101')    -- x2 caps IV and V at 800: the cheaper
    eq(decide(snap({ { name = 'A', hpp = 20 } }, nil, { ['Divine Seal'] = 600 })), '/ja "Martyr" 101')
end)

test('critical: no Divine Seal when a waltz would still be the heal', function ()
    local whm_dnc = fake.catalog(3, 75, DNC, 37, { 'Divine Seal', 'Curing Waltz', 'Curing Waltz II' })
    local g = snap({ { name = 'A', hpp = 20 } })
    g.me.tp = 1000
    eq(decide(g, nil, nil, whm_dnc), '/ja "Curing Waltz II" 101')
end)

test('critical: Divine Seal boosts a blue magic cure too', function ()
    local whm_blu = fake.catalog(3, 75, 16, 37, { 'Divine Seal' })
    local cfg = settings.defaults()
    for _, k in ipairs({ 'Cure', 'Curaga', 'Regen' }) do cfg.rows[k] = { on = false } end
    eq(decide(snap({ { name = 'A', hpp = 20 } }), cfg, nil, whm_blu), '/ja "Divine Seal" <me>')
end)

test('a pet\'s area heal goes off around the pet', function ()
    local smn = fake.catalog(15, 75, nil, 0, { 'Healing Ruby', 'Healing Ruby II' })
    local g = snap(four(45), { pet = { name = 'Carbuncle', pos = { 0, 0, 0 } } })
    g.me.pos = { 50, 0, 0 }
    local cmd, intent = decide(g, nil, nil, smn)
    eq({ cmd, intent.why }, { '/pet "Healing Ruby II" <me>', 'danger: P1 45% +3' })
    g = snap(four(45), { pet = { name = 'Carbuncle', pos = { 50, 0, 0 } } })
    eq(decide(g, nil, nil, smn), '/pet "Healing Ruby" 101')
end)

test('learned potency replaces the table; a reading under Divine Seal is halved', function ()
    local g = snap({ { name = 'A', hpp = 60 } })
    g.learned = { ma3 = 400 }
    eq(decide(g), '/ma "Cure III" 101')    -- Regen III without it
    local _, intent = decide(with(snap({ { name = 'A', hpp = 20 } }), { DIVINE_SEAL }))
    intent.sent(0)
    observed.healed('ma4', 101, 800, 1)  -- capped at the 800 missing: says nothing
    eq(observed.learned.ma4, nil)
    observed.healed('ma4', 101, 600, 1)
    eq(observed.learned.ma4, 300)
end)

test('a reading counts only for the heal sent, while it can still be landing', function ()
    observed.sent('ma2', { need = { [101] = 300 }, mult = 1, at = 0 })
    observed.healed('ma2', 101, 100, 20)  -- too late: a cast by hand, HP since changed
    eq(observed.learned.ma2, nil)
    observed.healed('ma2', 101, 100, 3)
    observed.done('ma2')
    observed.healed('ma2', 101, 50, 4)    -- spent: the next one is by hand
    eq(observed.learned.ma2, 100)
end)

test('a heal capped by a top-up since the send teaches nothing; HP shown before or after it lands', function ()
    observed.learned.ma4 = nil
    observed.sent('ma4', { need = { [101] = 800 }, mult = 1, at = 0 })
    observed.healed('ma4', 101, 300, 1, 300)  -- someone's cure left 300 missing: capped, not a weak Cure IV
    observed.healed('ma4', 101, 300, 1, 0)    -- the client already shows it landed, at full
    eq(observed.learned.ma4, nil)
    observed.healed('ma4', 101, 600, 1, 800)  -- shown before it lands, nothing changed: 600 of 800
    eq(observed.learned.ma4, 600)
    observed.learned.ma4 = nil
    observed.healed('ma4', 101, 300, 1, 500)  -- shown after it lands: 300 of 800, 500 still missing
    eq(observed.learned.ma4, 300)
    observed.learned.ma4 = nil
    observed.done('ma4')
end)

test('Majesty spreads one Cure over a bunched group, and is divided out of a reading', function ()
    local pld = fake.catalog(PLD, 75, nil, 0, { 'Majesty' })
    local cmd, intent = decide(with(snap(four(70)), { MAJESTY }), nil, nil, pld)
    eq({ cmd, intent.why }, { '/ma "Cure III" 1', 'efficient: P1 70% +3' })
    cmd, intent = decide(with(snap(four(70, true)), { MAJESTY }), nil, nil, pld)
    eq({ cmd, intent.why }, { '/ma "Cure III" 101', 'efficient: P1 70%' })
    intent.sent(0)
    observed.healed('ma3', 101, 250, 1)
    eq(observed.learned.ma3, 200)  -- 250 / 1.25
end)

test('danger fires Accession when a spread Cure IV beats every single cure', function ()
    local three = { four(45)[1], four(45)[2], four(45)[3] }
    local cmd, intent = decide(with(snap(three), { LIGHT_ARTS }), nil, nil, sch)
    eq({ cmd, intent.why }, { '/ja "Accession" <me>', 'danger: P1 45% +2, for Cure IV' })
    eq(decide(with(snap({ { name = 'A', hpp = 45 } }), { LIGHT_ARTS }), nil, nil, sch), '/ma "Cure IV" 101')
    eq(decide(with(snap(four(70)), { LIGHT_ARTS }), no_regen(), nil, sch), '/ma "Cure III" 101')   -- efficient: no charge
    -- Up (by hand or from the line above): Cure I-IV spread, Cure V never does.
    local whm_sch = fake.catalog(3, 75, SCH, 37, { 'Accession' })
    three = { four(45)[1], four(45)[2], four(45)[3] }
    eq(decide(with(snap(three), { LIGHT_ARTS, ACCESSION }), nil, nil, whm_sch), '/ma "Cure IV" 1')
end)

test('a stratagem with its timer running but a charge banked is usable', function ()
    local pool = stratagems.POOL
    eq({ pool:wait(100, 75), pool:wait(200, 75), pool:wait(100, 37), pool:wait(100, 5) }, { 0, 8, 0, 100 })
    local accession
    for _, a in ipairs(sch) do if a.name == 'Accession' and a.role == 'emergency' then accession = a end end
    local g = with(snap({}), { LIGHT_ARTS })
    g.recast = function () return stratagems.POOL:wait(100, 75) end
    eq(can.use(accession, g), true)
end)

test('sky: the day and weather bonus, one cast in three', function ()
    local function sky(weather, day, storm)
        local g = snap({}, { weather = weather, day = day })
        if storm then g.me.buffs[184] = true end  -- Aurorastorm
        return math.floor(heal.sky(g) * 1000 + 0.5) / 1000
    end
    eq({ sky(17, 6), sky(19, 7), sky(18, nil, true), sky(16, nil, true) }, { 0.117, -0.117, 0.033, 0.083 })
end)

test('low on MP, a TP heal beats an MP heal by share of what you have', function ()
    local g = snap({ { name = 'A', hpp = 70 } })
    g.me.tp, g.me.mp = 1000, 60
    eq(decide(g, no_regen(), nil, dnc), '/ja "Curing Waltz II" 101')
    g.me.mp = 1000
    eq(decide(g, no_regen(), nil, dnc), '/ma "Cure III" 101')
end)

test('TP at the cap is free: a waltz then; at 2650 TP the cure again', function ()
    local g = snap({ { name = 'A', hpp = 70 } })
    g.me.tp = 3000
    eq(decide(g, no_regen(), nil, dnc), '/ja "Curing Waltz II" 101')
    g.me.tp = 2650
    eq(decide(g, no_regen(), nil, dnc), '/ma "Cure III" 101')
end)

test('a heal nearly off recast holds in danger (not debuff removal), never in efficient', function ()
    local waits = {}
    for _, a in ipairs(cat) do if a.role == 'heal' then waits[a.name] = 5 end end
    local cfg = settings.defaults()
    cfg.rows.Protect = { on = true, targets = { [1] = true } }
    local g = snap({ { name = 'A', hpp = 45 } }, nil, waits)
    eq({ decide(g, cfg) }, { nil, 'waiting for a cure' })
    g.units[2].buffs[3] = true  -- poisoned
    eq(decide(g, cfg), '/ma "Poisona" 101')
    eq(decide(snap({ { name = 'A', hpp = 70 } }, nil, waits), cfg), '/ma "Protect IV" 101')
end)

test('a member out of reach is skipped, not the end of healing', function ()
    local g = snap({ { name = 'Far', hpp = 20, dist = 30, pos = { 100, 0, 0 } }, { name = 'Near', hpp = 60 } })
    eq(decide(g), '/ma "Regen III" 102')
end)

test('the focus member enters danger at 59% while others wait for 49%', function ()
    local cfg = settings.defaults()
    cfg.heal.focus = 'Tank'
    local g = snap({ { name = 'A', hpp = 55 }, { name = 'Tank', hpp = 59 } })
    local cmd, intent = decide(g, cfg)
    eq({ cmd, intent.why }, { '/ma "Cure IV" 102', 'danger: Tank 59%' })
    intent = select(2, decide(g))
    eq(intent.why:match('^%a+'), 'efficient')
end)

test('a skipped member is never healed for their own sake', function ()
    local cfg = settings.defaults()
    cfg.heal.skip = { A = true }
    eq({ decide(snap({ { name = 'A', hpp = 40 } }), cfg) }, { nil, 'nothing to do' })
end)

test('removal: the specific -na first, Erase for what only it clears', function ()
    local g = snap({ { name = 'A', buffs = { [4] = true, [13] = true } } })  -- Paralysis, Slow
    eq(decide(g), '/ma "Paralyna" 101')
    g = snap({ { name = 'A', buffs = { [13] = true } } })
    eq(decide(g), '/ma "Erase" 101')
end)

test('removal: debuffs switched off are left on, and removers unticked are never used', function ()
    local cfg = settings.defaults()
    cfg.remove.skip = { paralysis = true }
    local g = snap({ { name = 'A', buffs = { [4] = true, [13] = true } } })  -- Paralysis, Slow
    eq(decide(g, cfg), '/ma "Erase" 101')
    cfg.remove.skip.slow = true
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
    cfg.remove.skip = {}
    cfg.rows.Paralyna = { on = false }
    eq(decide(g, cfg), '/ma "Erase" 101')
end)

test('removal: Doom goes as any debuff, left with its chip off or on a player switched off', function ()
    local cfg = settings.defaults()
    local g = snap({ { name = 'A', buffs = { [15] = true } } })
    eq(decide(g, cfg), '/ma "Cursna" 101')
    cfg.remove.skip = { doom = true }
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
    cfg.remove.skip = {}
    cfg.remove.off = { A = true }
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
end)

test('removal goes after danger healing, ahead of efficient healing', function ()
    local g = snap({ { name = 'A', hpp = 70, buffs = { [4] = true } } })  -- Paralysis
    eq(decide(g), '/ma "Paralyna" 101')
    g = snap({ { name = 'A', hpp = 40, buffs = { [4] = true } } })
    local cmd, intent = decide(g)
    eq({ cmd ~= nil, intent.why:match('^%a+') }, { true, 'danger' })
end)

test('efficient healing goes by heal: shown as it, switched by it, quiet while holding or Invisible', function ()
    local _, intent = decide(snap({ { name = 'A', hpp = 70 } }))
    eq({ intent.behavior, intent.why:match('^%a+') }, { 'heal', 'efficient' })
    local cfg = settings.defaults()
    cfg.heal.on = false
    eq({ decide(snap({ { name = 'A', hpp = 70 } }), cfg) }, { nil, 'nothing to do' })
    eq({ decide(with(snap({ { name = 'A', hpp = 70 } }), { status.INVISIBLE })) }, { nil, 'invisible' })
    local waits = {}  -- every cure nearly off recast; Regen, which danger never casts, ready for B
    for _, a in ipairs(cat) do if a.role == 'heal' and not a.tick then waits[a.name] = 5 end end
    local g = snap({ { name = 'A', hpp = 45 }, { name = 'B', hpp = 70 } }, nil, waits)
    eq({ decide(g) }, { nil, 'waiting for a cure' })
    g.units[2].buffs[4] = true  -- Paralysis: removal is quick, so it still goes
    eq(decide(g), '/ma "Paralyna" 101')
end)

test('revive: the best raise, idle only, and not again while they decide', function ()
    local mem = {}
    local g = snap({ { name = 'Dead', hpp = 0 } })
    local cmd, intent = decide(g, nil, mem)
    eq(cmd, '/ma "Arise" 101')
    engine.sent(intent, g, mem)
    eq({ decide(g, nil, mem) }, { nil, 'nothing to do' })
    eq({ decide(snap({ { name = 'Dead', hpp = 0 } }, { combat = true })) }, { nil, 'nothing to do' })
end)

test('buffs are opt-in, and go only where they are missing', function ()
    local g = snap({ { name = 'A' } })
    eq({ decide(g) }, { nil, 'nothing to do' })
    local cfg = settings.defaults()
    cfg.rows.Protect = { on = true, targets = { [1] = true } }
    eq(decide(g, cfg), '/ma "Protect IV" 101')
    g.units[2].buffs[40] = true
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
end)

test('Auto (best) waits out its best tier\'s recast, never casting a lower one meanwhile; short on MP, a lower one goes',
        function ()
    local cfg = settings.defaults()
    cfg.rows.Protect = { on = true, targets = { [1] = true } }
    cfg.rows.Protectra = { on = true }
    local g = snap({ { name = 'A' } }, nil, { ['Protect IV'] = 10, ['Protectra V'] = 30 })
    eq({ decide(g, cfg) }, { nil, 'nothing to do' }, 'Protect III would keep Protect IV off A until it wore')
    g.recast = function () return 0 end
    eq(decide(g, cfg), '/ma "Protect IV" 101')
    g.me.mp = 50  -- Protect IV takes 65
    eq(decide(g, cfg), '/ma "Protect III" 101')
    g.me.mp, g.units[2].buffs[40] = 1000, true
    eq(decide(g, cfg), '/ma "Protectra V" <me>')
    -- A tier picked waits for its own recast, as before.
    cfg.rows.Protect.pick, cfg.rows.Protectra.on = 'Protect II', false
    g.units[2].buffs[40] = nil
    g.recast = function (a) return a.name == 'Protect II' and 5 or 0 end
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
end)

test('a pick_one group casts only its pick; an area buff covers those near you', function ()
    local cfg = settings.defaults()
    cfg.rows.barelement = { on = true }
    local g = snap({ { name = 'A' } })
    eq({ decide(g, cfg) }, { nil, 'nothing to do' })
    cfg.rows.barelement.pick = 'Barfira'
    eq(decide(g, cfg), '/ma "Barfira" <me>')
end)

test('Composure is the first buff, after healing', function ()
    local RDM, COMPOSURE = 5, 419
    local rdm = fake.catalog(RDM, 75, 3, 37, { 'Composure' })
    local hurt = { { name = 'A', hpp = 60 } }
    local g = snap(hurt, { main = RDM, sub = 3 })
    local cfg = no_regen()
    eq(decide(g, cfg, nil, rdm):match('^/ma "Cure'), '/ma "Cure')  -- opt-in, as every buff
    cfg.rows.Composure, cfg.rows.Protect = { on = true }, { on = true }
    eq(decide(g, cfg, nil, rdm):match('^/ma "Cure'), '/ma "Cure')
    local cmd, intent = decide(snap({ { name = 'A' } }, { main = RDM, sub = 3 }), cfg, nil, rdm)
    eq({ cmd, intent.behavior }, { '/ja "Composure" <me>', 'buff' })  -- ahead of Protect
    eq(decide(with(snap({ { name = 'A' } }, { main = RDM, sub = 3 }), { COMPOSURE }), cfg, nil, rdm):match('^/ma "Protect'),
       '/ma "Protect')
end)

test('gates stop everything', function ()
    eq({ decide(snap({ { name = 'A', hpp = 50, hp = 500 } }, { casting = true })) }, { nil, 'casting' })
    eq({ decide(snap({ { name = 'A', hpp = 50, hp = 500 } }, { silenced = true })) }, { nil, 'nothing to do' })
end)

test('throttle: 1.1s from send to send, and as long after an action as the server takes nothing', function ()
    local mem = { sent_at = 100 }
    eq(engine.ready({ now = 101 }, mem), false)
    eq(engine.ready({ now = 101.2 }, mem), true)
    eq(engine.ready({ now = 103, finished = 100.5, finish_wait = 2.6 }, mem), false)
    eq(engine.ready({ now = 103.2, finished = 100.5, finish_wait = 2.6 }, mem), true)
    eq(engine.ready({ now = 100.8, finished = 100.2, finish_wait = 0.5 }, mem), false)  -- too soon after the send
    eq(engine.ready({ now = 101.2, finished = 100.9, finish_wait = 0.5 }, mem), false)  -- after the finish
    eq(engine.ready({ now = 101.5, finished = 100.9, finish_wait = 0.5 }, mem), true)
end)

-- A Japanese client (cfg.ui.japanese): names from the DAT's Japanese column.
test('in Japanese, spells, abilities and items go by their Japanese names; an English one is flagged', function ()
    local cfg = settings.defaults()
    cfg.ui.japanese = true
    local function named(n) for _, a in ipairs(cat) do if a.name == n then return a end end end
    local cure, seal = named('Cure IV'), named('Divine Seal')
    local me, p1 = { kind = 'self' }, { kind = 'party', slot = 1, sid = 12345678, name = 'Tank' }
    eq({ engine.command({ action = cure, target = p1 }, cfg) }, { '/ma "\131P\131A\131\139IV" 12345678', false })
    eq({ engine.command({ action = seal }, cfg) }, { '/ja "\143\151\144_\130\204\136\243" <me>', false })
    eq({ can.command({ kind = 'item', name = 'Echo Drops', jp = '\131G\131R\129[\131h\131\141\131b\131v' }, me, true) },
        { '/item "\131G\131R\129[\131h\131\141\131b\131v" <me>', false })
    eq({ can.command({ kind = 'item', name = 'Rmdy. Ointment', jp = '' }, me, true) }, { '/item "Rmdy. Ointment" <me>', true })
    eq({ can.command({ kind = 'ma', name = 'Custom' }, me, true) }, { '/ma "Custom" <me>', true })
    cfg.ui.japanese = false
    eq({ engine.command({ action = cure, target = p1 }, cfg) }, { '/ma "Cure IV" 12345678', false })
    eq({ engine.command({ command = '/heal on', action = { name = 'Rest' } }, cfg) }, { '/heal on' })
end)

test('everyone goes by server id, you and trusts included, as v2 aims; an action only ever on you as <me>', function ()
    local cure, seal = fake.named(cat, 'Cure IV'), fake.named(cat, 'Divine Seal')
    local function to(u) return (can.command(cure, u, false)) end
    local me = { kind = 'self', slot = 0, sid = 1, name = 'Me' }
    eq({ to({ kind = 'party', slot = 1, sid = 101, name = 'Tank' }), to({ kind = 'alliance', slot = 7, sid = 302, name = 'Ally' }),
         to({ kind = 'tracked', sid = 201, name = 'Out' }), to(me), to(nil), (can.command(seal, me, false)) },
       { '/ma "Cure IV" 101', '/ma "Cure IV" 302', '/ma "Cure IV" 201', '/ma "Cure IV" 1', '/ma "Cure IV" <me>',
         '/ja "Divine Seal" <me>' })
    -- A trust's name isn't its own (another player's Kupipi, the NPC Kupipi): its id is.
    eq({ to({ kind = 'trust', slot = 2, sid = 0x1000002, name = 'Kupipi' }),
         to({ kind = 'trust', slot = 5, sid = 0x1000005, name = 'D.Shantotto' }) },
       { '/ma "Cure IV" 16777218', '/ma "Cure IV" 16777221' })
    -- An id the client hasn't filled in yet (just joined, zoning): the slot, never a command with no target.
    eq({ to({ kind = 'party', slot = 5, sid = 0, name = '' }), to({ kind = 'alliance', slot = 6, sid = 0, name = '' }),
         to({ kind = 'alliance', slot = 12, sid = 0, name = '' }), to({ kind = 'alliance', slot = 17, sid = 0 }),
         to({ kind = 'party', slot = 3, sid = 103, name = '' }), to({ kind = 'self', slot = 0, sid = 0, name = 'Me' }) },
       { '/ma "Cure IV" <p5>', '/ma "Cure IV" <a10>', '/ma "Cure IV" <a20>', '/ma "Cure IV" <a25>', '/ma "Cure IV" 103',
         '/ma "Cure IV" <me>' })
end)

test('a trust that can\'t be hurt (Moogle, Kupofried) is never healed, buffed or cleansed', function ()
    local function moogle(t)
        t.kind, t.name, t.immune = 'trust', 'Moogle', true
        return t
    end
    eq({ decide(snap({ moogle({ hpp = 30 }) }), no_regen()) }, { nil, 'nothing to do' })
    -- Left out of a heal's count too: the member beside it is cured on their own.
    local cmd = decide(snap({ moogle({ hpp = 30 }), { name = 'A', hpp = 30 } }), no_regen())
    eq(cmd, '/ma "Cure V" 102')  -- A alone: no Curaga for two
    local cfg = settings.defaults()
    cfg.heal.on = false
    eq({ decide(snap({ moogle({ buffs = { [3] = true } }) }), cfg) }, { nil, 'nothing to do' })  -- Poisoned
end)

test('a charmed player (Charm, Charm II) is never healed, buffed or cleansed until it wears off', function ()
    local CHARM, CHARM_II, POISON = 14, 17, 3
    local function charmed(t, id)
        t.buffs = t.buffs or {}
        t.buffs[id or CHARM] = true
        return t
    end
    eq({ decide(snap({ charmed({ name = 'A', hpp = 30 }) }), no_regen()) }, { nil, 'nothing to do' })
    eq({ decide(snap({ charmed({ name = 'A', hpp = 30 }, CHARM_II) }), no_regen()) }, { nil, 'nothing to do' })
    -- Any kind: a trust, the alliance's other parties, a tracked player.
    for _, kind in ipairs({ 'trust', 'alliance', 'tracked' }) do
        eq({ decide(snap({ charmed({ name = 'A', kind = kind, hpp = 30 }) }), no_regen()) }, { nil, 'nothing to do' })
    end
    -- Left out of a heal's count too: the member beside them is cured on their own.
    eq(decide(snap({ charmed({ name = 'A', hpp = 30 }), { name = 'B', hpp = 30 } }), no_regen()), '/ma "Cure V" 102')
    local cfg = settings.defaults()
    cfg.heal.on = false
    eq({ decide(snap({ charmed({ name = 'A', buffs = { [POISON] = true } }) }), cfg) }, { nil, 'nothing to do' })
    cfg.rows.Protect = { on = true, targets = { [1] = true } }
    eq({ decide(snap({ charmed({ name = 'A' }) }), cfg) }, { nil, 'nothing to do' })
    -- Once it wears off, they're looked after again.
    eq(decide(snap({ { name = 'A', hpp = 30 } }), no_regen()), '/ma "Cure V" 101')
    eq(decide(snap({ { name = 'A' } }), cfg), '/ma "Protect IV" 101')
end)

test('a heal unticked on its own (heal.never) never heals; its row\'s other tiers still do', function ()
    local cfg = no_regen()
    cfg.heal.never = { ['Cure III'] = true }
    eq(decide(snap({ { name = 'A', hpp = 70 } }), cfg), '/ma "Cure" 101')   -- Cure III's 250 of 300 gone: Cure ties Cure II, cheaper
    cfg = settings.defaults()
    cfg.heal.never = { ['Regen II'] = true }
    eq(decide(snap({ { name = 'A', hpp = 70 } }), cfg), '/ma "Regen" 101')     -- Regen II's 240 of 300 gone
    cfg = no_regen()
    cfg.heal.never = { Cure = true, ['Cure II'] = true, ['Cure III'] = true, ['Cure IV'] = true, ['Cure V'] = true }
    eq(decide(snap({ { name = 'A', hpp = 40 }, { name = 'B', hpp = 40 } }), cfg), '/ma "Curaga IV" 1')  -- in danger too: a Curaga for two
end)

test('Cures seen healing more than the table can outscore Regen per MP', function ()
    -- A 75 WHM's real Cure and Cure II (learned): 90 for 8 MP, 190 for 24, both over Regen II's 240 for 36.
    local g = snap({ { name = 'A', hpp = 70 } })
    g.learned = { ma1 = 90, ma2 = 190 }
    eq(decide(g), '/ma "Cure" 101')
    local cfg = settings.defaults()
    cfg.heal.never = { ['Cure'] = true, ['Cure II'] = true }
    eq(decide(g, cfg), '/ma "Regen II" 101')
end)


-- A row's own gate: Combat or Idle (cfg.gates, can.gate) ------------------------------------

test('a row set to Combat goes only in combat, one set to Idle only out of it, whichever tier it picks', function ()
    local cfg = settings.defaults()
    cfg.rows.Protect = { on = true, targets = { [1] = true } }
    cfg.gates.Protect = 'combat'
    eq({ decide(snap({ { name = 'A' } }), cfg) }, { nil, 'nothing to do' })
    eq(decide(snap({ { name = 'A' } }, { combat = true }), cfg), '/ma "Protect IV" 101')
    cfg.gates.Protect = 'idle'
    eq(decide(snap({ { name = 'A' } }), cfg), '/ma "Protect IV" 101')
    eq({ decide(snap({ { name = 'A' } }, { combat = true }), cfg) }, { nil, 'nothing to do' })
    cfg.rows.Protect.pick = 'Protect II'
    eq({ decide(snap({ { name = 'A' } }, { combat = true }), cfg) }, { nil, 'nothing to do' })
    eq(decide(snap({ { name = 'A' } }), cfg), '/ma "Protect II" 101')
    cfg.gates.Protect = nil  -- any time again
    eq(decide(snap({ { name = 'A' } }, { combat = true }), cfg), '/ma "Protect II" 101')
end)

test('a heal row set to Idle leaves combat to the other rows: Curaga heals instead of Cure, two members or more', function ()
    local cfg = no_regen()
    eq(decide(snap({ { name = 'A', hpp = 70 } }, { combat = true }), cfg), '/ma "Cure III" 101')
    cfg.gates.Cure = 'idle'
    eq({ decide(snap({ { name = 'A', hpp = 70 } }, { combat = true }), cfg) }, { nil, 'nothing to do' })
    eq(decide(snap(four(70), { combat = true }), cfg), '/ma "Curaga III" 1')
    eq({ decide(snap({ { name = 'A', hpp = 45 } }, { combat = true }), cfg) }, { nil, 'nothing to do' })
    eq(decide(snap(four(45), { combat = true }), cfg), '/ma "Curaga IV" 1')
    eq(decide(snap({ { name = 'A', hpp = 70 } }), cfg), '/ma "Cure III" 101')
end)

test('a gate built in wins over the row\'s; an action on the enemy takes none, its battle target says', function ()
    local raise, drain, protect = fake.named(cat, 'Raise'), fake.named(cat, 'Drain'), fake.named(cat, 'Protect IV')
    eq({ can.gate(raise, { gates = { Raise = 'combat' } }), can.built_gate(raise) }, { 'idle', 'idle' })
    eq({ can.gate(drain, { gates = { Drain = 'idle' } }), can.built_gate(drain) }, { nil, 'combat' })
    eq({ can.gate(protect, { gates = { Protect = 'idle' } }), can.gate(protect, {}), can.built_gate(protect) },
       { 'idle', nil, nil })
    eq({ can.use(protect, snap({}, { combat = true, gates = { Protect = 'idle' } })) }, { false, 'idle only' })
    eq({ can.use(protect, snap({}, { gates = { Protect = 'combat' } })) }, { false, 'combat only' })
    local cfg = settings.defaults()
    cfg.gates.Raise, cfg.gates.Arise = 'combat', 'combat'
    eq({ decide(snap({ { name = 'Dead', hpp = 0 } }, { combat = true }), cfg) }, { nil, 'nothing to do' })
    eq(decide(snap({ { name = 'Dead', hpp = 0 } }), cfg), '/ma "Arise" 101')
end)

test('the gates are laid on a copy of the snapshot for the decision: the snapshot itself is left as it was', function ()
    local cfg, g = settings.defaults(), snap({ { name = 'A' } })
    cfg.gates.Protect = 'idle'
    decide(g, cfg)
    eq(rawget(g, 'gates'), nil)
end)

test('Wait for first hit: only what can\'t wait until your first swing, and only with it on', function ()
    local function at(hpp, over)
        local g = snap({ { name = 'A', hpp = hpp } }, over)
        g.opening = true
        return g
    end
    local cfg = settings.defaults()
    eq(cfg.opener.on, false)
    eq(decide(at(45), cfg), '/ma "Cure V" 101')  -- off: as ever
    cfg.opener.on = true
    local wait = 'waiting for your first hit'
    eq({ decide(at(45), cfg) }, { nil, wait })   -- danger
    eq({ decide(at(70), cfg) }, { nil, wait })   -- efficient
    eq(decide(at(20), cfg), '/ja "Divine Seal" <me>')  -- critical
    local g = at(100)
    g.units[2].buffs[4] = true  -- Paralysis
    eq({ decide(g, cfg) }, { nil, wait })
    g.opening = false
    eq(decide(g, cfg), '/ma "Paralyna" 101')     -- swung
    -- Stopped, Follow goes on.
    cfg.follow.on, cfg.follow.target = true, 'A'
    g = at(100)
    g.units[2].dist = 12
    eq({ decide(g, cfg) }, { nil, wait })
    eq(engine.free(g, cat, cfg, {}).command, '/follow <p1>')
end)

test('Wait for first hit: Doom on anyone and your own Bind are still removed, nothing else', function ()
    local BIND, DOOM, CURSE = 11, 15, 9
    local cfg, wait = settings.defaults(), 'waiting for your first hit'
    cfg.opener.on = true
    local function at(mine, theirs)
        local g = with(snap({ { name = 'A' } }), mine)
        for _, id in ipairs(theirs) do g.units[2].buffs[id] = true end
        g.opening = true
        return g
    end
    eq(decide(at({}, { DOOM }), cfg), '/ma "Cursna" 101')
    eq(decide(at({ DOOM }, {}), cfg), '/ma "Cursna" 1')
    eq(decide(at({ BIND }, {}), cfg), '/ma "Erase" 1')
    eq({ decide(at({}, { BIND }), cfg) }, { nil, wait })
    eq({ decide(at({ 128 }, { CURSE }), cfg) }, { nil, wait })  -- Burn, Curse
    cfg.remove.off.A = true
    eq({ decide(at({}, { DOOM }), cfg) }, { nil, wait })        -- left alone, as ever
end)
