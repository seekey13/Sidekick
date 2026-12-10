-- SCH's stratagems (jobs/sch.lua) through the engine's modifier chain: a buff
-- row's stratagems fired first, Accession spreading a buff, and Enlightenment
-- for an Addendum spell; the row's chips in ui/model.lua.
local engine = require('core.engine')
local settings = require('core.settings')
local can = require('core.can')
local model = require('ui.model')
local fake = require('tests.fake')

local SCH, RDM, WHM, BLM = 20, 5, 3, 4
local LIGHT_ARTS, DARK_ARTS, ADDENDUM_WHITE, ENLIGHTENMENT = 358, 359, 401, 416
local PERPETUANCE, ACCESSION, PROTECT = 469, 366, 40
local STRATAGEMS = { 'Light Arts', 'Dark Arts', 'Addendum: White', 'Penury', 'Celerity', 'Accession', 'Perpetuance',
    'Parsimony', 'Alacrity', 'Enlightenment' }
local cat = fake.catalog(SCH, 75, RDM, 37, STRATAGEMS)

-- A snapshot with these statuses on you; others in slots 1..n.
local function snap(buffs, others, waits)
    local g = fake.snap(others or {}, { main = SCH, sub = RDM }, waits)
    for _, id in ipairs(buffs) do g.me.buffs[id] = true end
    return g
end

local function cfg_with(rows)
    local cfg = settings.defaults()
    for k, v in pairs(rows) do cfg.rows[k] = v end
    return cfg
end

local function decide(g, cfg, mem, list) return fake.decide(g, list or cat, cfg, mem) end

local function step(g, cfg, mem) return fake.step(g, cat, cfg, mem) end

local named = fake.named

test('catalog: the stratagems are modifiers that say which spells they fit', function ()
    local pen, per, acc, par = named(cat, 'Penury', 'modifier'), named(cat, 'Perpetuance'),
        named(cat, 'Accession', 'modifier'), named(cat, 'Parsimony')
    local protect, spikes, raise = named(cat, 'Protect IV'), named(cat, 'Blaze Spikes'), named(cat, 'Raise II')
    eq({ pen.applies(protect), pen.applies(spikes), par.applies(spikes), par.applies(protect) }, { true, false, true, false })
    eq({ per.applies(protect), per.applies(spikes), per.status }, { true, false, { PERPETUANCE } })
    eq({ acc.applies(protect), acc.applies(named(cat, 'Sandstorm')), acc.applies(raise), acc.spreads.mp }, { true, true, false, 2 })
    eq(named(cat, 'Accession', 'emergency').boost.area, 10)  -- healing keeps its own
end)

test('catalog: an Addendum spell can go through Enlightenment', function ()
    local raise = named(cat, 'Raise II')
    eq({ raise.requires, raise.via and raise.via.name }, { { ADDENDUM_WHITE, ENLIGHTENMENT }, 'Enlightenment' })
    eq(named(cat, 'Protect IV').via, nil)
end)

test('can.use: under Dark Arts an Addendum spell is usable while Enlightenment is', function ()
    local raise = named(cat, 'Raise II')
    eq(can.use(raise, snap({ DARK_ARTS })), true)
    eq(select(2, can.use(raise, snap({ DARK_ARTS }, {}, { Enlightenment = 200 }))), 'needs Addendum: White')
    eq(select(2, can.use(raise, snap({ LIGHT_ARTS }))), 'needs Addendum: White')  -- Addendum: White is the way in there
    eq(can.use(raise, snap({ LIGHT_ARTS, ADDENDUM_WHITE })), true)
end)

test('revive under Dark Arts: Enlightenment first, then the raise while its status is expected', function ()
    local g = snap({ DARK_ARTS }, { { name = 'A', hpp = 0 } })
    local cfg, mem = settings.defaults(), {}
    local cmd, intent = step(g, cfg, mem)
    eq({ cmd, intent.behavior, intent.why }, { '/ja "Enlightenment" <me>', 'revive', 'for Raise II -> A: A' })
    -- The JA is on recast now and its status not read yet: still the raise.
    g = snap({ DARK_ARTS }, { { name = 'A', hpp = 0 } }, { Enlightenment = 300 })
    g.now = 1001
    eq(step(g, cfg, mem), '/ma "Raise II" 101')
    -- No status after the window: the raise can't go.
    g = snap({ DARK_ARTS }, { { name = 'A', hpp = 0 } }, { Enlightenment = 300 })
    g.now = 1000 + engine.EXPECT + 0.1
    eq(decide(g, cfg, mem), nil)
end)

test('a buff row\'s stratagem goes first, then the spell; never when it can\'t', function ()
    local cfg = cfg_with({ Protect = { on = true, mods = { Perpetuance = true, Penury = true } } })
    local mem = {}
    local g = snap({ LIGHT_ARTS })
    eq(step(g, cfg, mem), '/ja "Penury" <me>')
    g = snap({ LIGHT_ARTS })
    g.now = 1001.5
    eq(step(g, cfg, mem), '/ja "Perpetuance" <me>')
    g = snap({ LIGHT_ARTS, PERPETUANCE })  -- Penury's status read, Perpetuance's expected
    eq(step(g, cfg, mem), '/ma "Protect IV" 1')
    -- Dark Arts: no white stratagem, so the spell alone.
    eq(decide(snap({ DARK_ARTS }), cfg, {}), '/ma "Protect IV" 1')
    -- No charge left: the spell alone.
    eq(decide(snap({ LIGHT_ARTS }, {}, { Penury = 30, Perpetuance = 30 }), cfg, {}), '/ma "Protect IV" 1')
    -- A stratagem that doesn't fit the spell is never fired for it.
    cfg = cfg_with({ spikes = { on = true, pick = 'Blaze Spikes', mods = { Penury = true } } })
    eq(decide(snap({ LIGHT_ARTS }), cfg, {}), '/ma "Blaze Spikes" <me>')
end)

test('Accession spreads a buff from you whenever one of its targets near lacks it (as v2)', function ()
    local cfg = cfg_with({ Protect = { on = true, targets = { [0] = true, [1] = true, [2] = true },
                                       mods = { Accession = true } } })
    local others = { { name = 'A' }, { name = 'B', buffs = { [PROTECT] = true } } }
    local mem = {}
    local cmd, intent = step(snap({ LIGHT_ARTS }, others), cfg, mem)
    eq({ cmd, intent.why }, { '/ja "Accession" <me>', 'for Protect IV: Me +1 lack it' })
    local g = snap({ LIGHT_ARTS }, others, { Accession = 40 })
    g.now = 1001.5
    eq(step(g, cfg, mem), '/ma "Protect IV" <me>')
    -- One lacks it: spread all the same.
    cmd, intent = decide(snap({ LIGHT_ARTS, PROTECT }, others), cfg, {})
    eq({ cmd, intent.why }, { '/ja "Accession" <me>', 'for Protect IV: A lacks it' })
    -- Accession already up (healing fired it): used, though off recast it couldn't be.
    others = { { name = 'A' }, { name = 'B' } }
    eq(decide(snap({ LIGHT_ARTS, ACCESSION }, others, { Accession = 40 }), cfg, {}), '/ma "Protect IV" <me>')
    -- Not the MP for twice the cost: one at a time.
    g = snap({ LIGHT_ARTS }, others)
    g.me.mp = 100
    eq(decide(g, cfg, {}), '/ma "Protect IV" 1')
    -- Untargeted members don't count: with only them lacking it, nothing to do.
    cfg.rows.Protect.targets = { [0] = true }
    eq(decide(snap({ LIGHT_ARTS, PROTECT }, others), cfg, {}), nil)
end)

test('Heal\'s Accession row gated to Combat leaves the buff\'s Accession chip alone, held or not', function ()
    local cfg = cfg_with({ Protect = { on = true, targets = { [0] = true, [1] = true }, mods = { Accession = true } } })
    cfg.gates.Accession = 'combat'
    local others = { { name = 'A' } }
    eq(decide(snap({ LIGHT_ARTS }, others), cfg, {}), '/ja "Accession" <me>', 'out of combat: still spreads')
    cfg.rows.Protect.hold = true
    eq(decide(snap({ LIGHT_ARTS }, others), cfg, {}), '/ja "Accession" <me>', 'held: no wait on the heal row\'s gate')
    -- Another session may gate the heal row, never a modifier that is only a chip.
    local act = model.actions(cfg, { running = false, sent = {} }, function () end)
    local function apply(key, gate) return model.apply(act, cfg, { 'gate', key, gate, n = 2 }, cat) end
    eq({ apply('Accession', 'idle'), apply('Penury', 'idle') }, { true, false })
end)

test('Accession: held for the group like an area spell, and only for the row\'s targets', function ()
    local cfg = cfg_with({ Protect = { on = true, targets = { [0] = true, [1] = true, [2] = true },
                                       mods = { Accession = true } } })
    cfg.buff.hold_aoe = true
    local others = { { name = 'A' }, { name = 'B', dist = 15 } }
    local mem = {}
    eq({ decide(snap({ LIGHT_ARTS }, others), cfg, mem) }, { nil, 'holding Protect IV: B 15.0y away' })
    eq(engine.gather(snap({ LIGHT_ARTS }, others), cfg, mem), '/p Gather together for Protect IV')
    cfg.rows.Protect.targets = { [0] = true, [1] = true }
    eq(decide(snap({ LIGHT_ARTS }, others), cfg, {}), '/ja "Accession" <me>')
end)

test('UI: a buff row shows the stratagems that fit it, and act.mod turns one on and off', function ()
    local names = { job = function () return 'SCH' end, statuses = fake.res.statuses }
    local cfg = settings.defaults()
    local function rows()
        local view = model.build(fake.snap({}), cat, cfg, { running = false, sent = {} }, names)
        local out = {}
        for _, s in ipairs(view.sections) do
            if s.id == 'buff' then
                out.has_mods = s.has_mods
                for _, r in ipairs(s.rows) do out[r.key] = r end
            end
        end
        return out
    end
    local function chips(r)
        local out = {}
        for i, m in ipairs(r.mods or {}) do out[i] = m.label .. (m.on and '+' or '') end
        return out
    end
    local r = rows()
    eq({ r.has_mods, chips(r.Protect), chips(r.spikes), chips(r.storm), r['Light Arts'] and r['Light Arts'].mods },
       { true, { 'Penury', 'Celerity', 'Accession', 'Tranquility', 'Perpetuance' }, { 'Parsimony', 'Alacrity' },
         { 'Penury', 'Celerity', 'Accession', 'Tranquility', 'Perpetuance' }, nil })
    eq(r.Protect.mods[3].note, 'on everyone near you, at twice the MP')
    local function heal_view(list)
        return model.build(fake.snap({}), list, cfg, { running = false, sent = {} }, names).heal
    end
    eq({ heal_view(cat).stratagems, heal_view(cat).reserve, heal_view(fake.catalog(WHM, 75, BLM, 37)).stratagems },
       { true, false, false })
    local n = 0
    local act = model.actions(cfg, {}, function () n = n + 1 end)
    act.mod('Protect', 'Accession')
    eq({ cfg.rows.Protect, chips(rows().Protect) }, { { on = false, mods = { Accession = true } }, { 'Penury', 'Celerity', 'Accession+', 'Tranquility', 'Perpetuance' } })
    act.mod('Protect', 'Accession')
    eq({ cfg.rows.Protect.mods, n }, { {}, 2 })
    -- Jobs without stratagems: no chips.
    local whm = fake.catalog(WHM, 75, BLM, 37)
    local view = model.build(fake.snap({}), whm, settings.defaults(), { running = false, sent = {} }, names)
    for _, s in ipairs(view.sections) do
        if s.id == 'buff' then eq(s.has_mods, false) end
    end
end)

test('Accession held for the group like Protectra, even for one far player lacking it', function ()
    local cfg = cfg_with({ Protect = { on = true, targets = { [0] = true, [1] = true, [2] = true },
                                       mods = { Accession = true } } })
    cfg.buff.hold_aoe = true
    local others = { { name = 'A', buffs = { [PROTECT] = true } }, { name = 'B', dist = 15 } }
    eq({ decide(snap({ LIGHT_ARTS, PROTECT }, others), cfg, {}) }, { nil, 'holding Protect IV: B 15.0y away' })
end)

test('charges: counted from the pool timer and your SCH level', function ()
    local sch = require('jobs.sch')
    local p = sch.POOL
    eq({ p:banked(0, 75), p:banked(1, 75), p:banked(100, 75), p:banked(240, 75), p:banked(0, 37), p:banked(0, 5) },
       { 5, 4, 2, 0, 2, 0 })
end)

test('heal.reserve: buff rows leave the last charge for healing', function ()
    local protect = cfg_with({ Protect = { on = true, targets = { [0] = true, [1] = true },
                                           mods = { Penury = true, Accession = true } } })
    local addendum = cfg_with({ addendum = { on = true, pick = 'Addendum: White' } })
    local others = { { name = 'A', buffs = { [PROTECT] = true } } }
    local function with(cfg, charges, reserve)
        local g = snap({ LIGHT_ARTS }, others)
        g.stratagems = charges
        cfg.heal.reserve = reserve
        return (decide(g, cfg, {}))
    end
    eq({ with(protect, 1, false), with(protect, 2, true) }, { '/ja "Penury" <me>', '/ja "Penury" <me>' })
    eq({ with(addendum, 1, false), with(addendum, 2, true) }, { '/ja "Addendum: White" <me>', '/ja "Addendum: White" <me>' })
    -- One left: no Penury, no Accession, the spell alone; no Addendum.
    eq({ with(protect, 1, true), with(addendum, 1, true) }, { '/ma "Protect IV" 1', nil })
    -- Charges unknown (no SCH): nothing held back.
    eq(with(protect, nil, true), '/ja "Penury" <me>')
end)

test('heal\'s own Accession is expected too, so a lagging status read spends no second charge', function ()
    local cfg = settings.defaults()
    local others = { { name = 'A', hpp = 45 }, { name = 'B', hpp = 45 }, { name = 'C', hpp = 45 } }
    local mem = {}
    eq(step(snap({ LIGHT_ARTS }, others), cfg, mem), '/ja "Accession" <me>')
    local g = snap({ LIGHT_ARTS }, others)
    g.now = 1001.2
    local cmd = step(g, cfg, mem)
    eq(cmd:match('^/ma "Cure'), '/ma "Cure')
end)

test('expected statuses stay out of the snapshot the HUD and /sk state read', function ()
    local g = snap({ DARK_ARTS }, { { name = 'A', hpp = 0 } })
    local mem = { expect = { [ENLIGHTENMENT] = 1001 } }
    eq(decide(g, settings.defaults(), mem), '/ma "Raise II" 101')
    eq({ g.me.buffs[ENLIGHTENMENT], g.units[1].buffs[ENLIGHTENMENT] }, { nil, nil })
end)

test('Hold on a row: its spell waits while a stratagem picked can\'t go (wrong Arts, no charge); without, it goes alone', function ()
    local cfg = cfg_with({ Protect = { on = true, mods = { Penury = true }, hold = true } })
    eq(decide(snap({ DARK_ARTS }), cfg, {}), nil)
    eq(decide(snap({ LIGHT_ARTS }), cfg, {}), '/ja "Penury" <me>')
    cfg.rows.Protect.hold = nil
    eq(decide(snap({ DARK_ARTS }), cfg, {}), '/ma "Protect IV" 1')
end)

test('Hold counts the charges: it waits while there are more stratagems to fire than charges to spend', function ()
    local cfg = cfg_with({ Protect = { on = true, mods = { Penury = true, Celerity = true }, hold = true } })
    local function with(charges, reserve, over)
        local g = snap({ LIGHT_ARTS })
        g.stratagems = charges
        for _, id in ipairs(over or {}) do g.me.buffs[id] = true end
        cfg.heal.reserve = reserve
        return decide(g, cfg, {})
    end
    eq({ with(1) }, { nil, 'holding Protect IV for Penury' })
    eq(with(2), '/ja "Penury" <me>')
    eq(with(2, true), nil, 'the reserve leaves one: too few for two')
    eq(with(1, false, { 360 }), '/ja "Celerity" <me>', 'Penury up already: one to fire, one charge')
    eq(with(nil), '/ja "Penury" <me>', 'charges unknown: not counted')
end)

test('Hold and Accession: waits only when the spell would spread to someone it reaches', function ()
    local cfg = cfg_with({ Protect = { on = true, targets = { [0] = false, [1] = true }, mods = { Accession = true }, hold = true } })
    local function with(others, waits)
        local g = snap({ LIGHT_ARTS }, others, waits)
        return (decide(g, cfg, {}))
    end
    eq(with({ { name = 'A' } }, { Accession = 30 }), nil, 'A near and lacking it: waits for Accession')
    eq(with({ { name = 'A', dist = 15 } }, { Accession = 30 }), '/ma "Protect IV" 101', 'A too far to spread to: goes alone')
end)

test('a held row says what it waits for', function ()
    local cfg = cfg_with({ Protect = { on = true, mods = { Penury = true }, hold = true } })
    local v = model.build(snap({ DARK_ARTS }), cat, cfg, { running = false, sent = {} },
        { job = function () return 'SCH' end, statuses = fake.res.statuses })
    local row
    for _, s in ipairs(v.sections) do
        for _, r in ipairs(s.rows or {}) do if r.key == 'Protect' then row = r end end
    end
    eq({ row.ready, row.avail }, { false, 'waits for Penury: needs Light Arts' })
end)

-- The client lists the stratagems only under their Arts (LSB's addType): a SCH
-- loaded outside either still has them, each waiting on its Arts.
local bare = fake.catalog(SCH, 75, RDM, 37, { 'Light Arts', 'Dark Arts', 'Enlightenment' })

test('loaded outside either Arts: the stratagems are still there, each waiting on its Arts', function ()
    local names = { job = function () return 'SCH' end, statuses = fake.res.statuses }
    local view = model.build(snap({}), bare, settings.defaults(), { running = false, sent = {} }, names)
    local rows = {}
    for _, s in ipairs(view.sections) do
        for _, r in ipairs(s.rows or {}) do rows[r.key] = r end
    end
    local chips = {}
    for i, m in ipairs(rows.Protect.mods) do chips[i] = m.label end
    eq(chips, { 'Penury', 'Celerity', 'Accession', 'Tranquility' })
    eq({ rows.Rapture.ready, rows.Rapture.avail, rows.addendum.avail }, { false, 'needs Light Arts', 'pick one' })
    eq(view.heal.stratagems, true)
    -- Under Light Arts, but the client doesn't list it (a merit not taken): never sent.
    local g = snap({ LIGHT_ARTS })
    g.listed = function (a) return a.name ~= 'Tranquility' end
    eq({ can.use(named(bare, 'Tranquility'), g) }, { false, 'not listed' })
    eq(can.use(named(bare, 'Rapture'), g), true)
end)

test('Light Arts goes first, ahead of healing; then the cure', function ()
    local cfg = cfg_with({ arts = { on = true, pick = 'Light Arts' }, Regen = { on = false } })
    local hurt = { { name = 'A', hpp = 60 } }
    local cmd, intent = decide(snap({}, hurt), cfg, {})
    eq({ cmd, intent.behavior }, { '/ja "Light Arts" <me>', 'buff' })
    eq(decide(snap({ LIGHT_ARTS }, hurt), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
    -- On recast, or with the buff section off, healing doesn't wait for it.
    eq(decide(snap({}, hurt, { ['Light Arts'] = 30 }), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
    cfg.buff.on = false
    eq(decide(snap({}, hurt), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
    -- Someone critical: their cure goes at once, Light Arts once they're out of it (or with no cure that can go).
    cfg.buff.on = true
    local critical = { { name = 'A', hpp = 10 } }
    eq(decide(snap({}, critical), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
    local none = {}
    for _, a in ipairs(cat) do if a.role == 'heal' then none[a.name] = 60 end end
    eq(decide(snap({}, critical, none), cfg, {}),
       '/ja "Light Arts" <me>')
    cfg.heal.on = false
    eq(decide(snap({}, critical), cfg, {}), '/ja "Light Arts" <me>')
    -- Dark Arts picked keeps its place among the buffs, after healing.
    cfg = cfg_with({ arts = { on = true, pick = 'Dark Arts' }, Regen = { on = false } })
    eq(decide(snap({}, hurt), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
end)

test('Addendum: White goes first too, once Light Arts is up', function ()
    local cfg = cfg_with({ arts = { on = true, pick = 'Light Arts' }, addendum = { on = true, pick = 'Addendum: White' },
                          Regen = { on = false } })
    local hurt = { { name = 'A', hpp = 60 } }
    eq(decide(snap({}, hurt), cfg, {}), '/ja "Light Arts" <me>')
    local cmd, intent = decide(snap({ LIGHT_ARTS }, hurt), cfg, {})
    eq({ cmd, intent.behavior }, { '/ja "Addendum: White" <me>', 'buff' })
    eq(decide(snap({ ADDENDUM_WHITE }, hurt), cfg, {}):match('^/ma "Cure'), '/ma "Cure')
end)

-- A heal row's stratagems (behaviors/heal.lua): each tier's own (rows[key].spell_mods), else the row's (rows[key].mods,
-- as saved before), set with act.heal_mod.
local function status_of(name) return named(cat, name, 'modifier').status[1] end
-- Healing's rows `rows` on, Regen's off (it would take an efficient member's need first).
local function heal_cfg(rows)
    local cfg = cfg_with(rows)
    cfg.rows.Regen = { on = false }
    return cfg
end

test('a heal row\'s stratagems go first, then the cure; a cure never waits for one', function ()
    local cfg = heal_cfg({ Cure = { on = true, mods = { Penury = true, Tranquility = true } } })
    local A = { { name = 'A', hpp = 70 } }  -- efficient
    local mem = {}
    local cmd, intent = step(snap({ LIGHT_ARTS }, A), cfg, mem)
    eq({ cmd, intent.behavior }, { '/ja "Penury" <me>', 'heal' })
    local g = snap({ LIGHT_ARTS }, A)
    g.now = 1001.5
    eq(step(g, cfg, mem), '/ja "Tranquility" <me>')
    g = snap({ LIGHT_ARTS, status_of('Penury') }, A)  -- Penury's read, Tranquility's expected
    g.now = 1002.5
    eq((step(g, cfg, mem)):match('^/ma "Cure[ IV]*" 101$') ~= nil, true)
    -- Dark Arts, or no charge: the cure alone.
    eq((decide(snap({ DARK_ARTS }, A), cfg, {})):match('^/ma "Cure') ~= nil, true)
    eq((decide(snap({ LIGHT_ARTS }, A, { Penury = 30, Tranquility = 30 }), cfg, {})):match('^/ma "Cure') ~= nil, true)
    -- Not listed by the client (Tranquility, a merit not taken): skipped, Penury still goes.
    g = snap({ LIGHT_ARTS, status_of('Penury') }, A)
    g.listed = function (a) return a.name ~= 'Tranquility' end
    eq((decide(g, cfg, {})):match('^/ma "Cure') ~= nil, true)
end)

test('Penury\'s half MP is counted: a Cure IV you can only afford with it, fired with it', function ()
    local A = { { name = 'A', hpp = 40 } }  -- danger
    local function low(buffs)
        local g = snap(buffs, A)
        g.me.mp = 50  -- Cure IV is 88, 44 under Penury
        return g
    end
    eq(decide(low({ LIGHT_ARTS }), settings.defaults(), {}), '/ma "Cure III" 101')
    local cfg = cfg_with({ Cure = { on = true, mods = { Penury = true } } })
    local cmd, intent = decide(low({ LIGHT_ARTS }), cfg, {})
    eq({ cmd, intent.why }, { '/ja "Penury" <me>', 'for Cure IV -> A: danger: A 40%' })
    eq(decide(low({ LIGHT_ARTS, status_of('Penury') }), cfg, {}), '/ma "Cure IV" 101')
    -- Penury can't go (no charge): Cure IV is out of reach again.
    local g = low({ LIGHT_ARTS })
    g.recast = function (a) return a.name == 'Penury' and 30 or 0 end
    eq(decide(g, cfg, {}), '/ma "Cure III" 101')
end)

test('heal.reserve: efficient healing leaves the last charge, danger and critical spend it', function ()
    local cfg = heal_cfg({ Cure = { on = true, mods = { Penury = true } } })
    cfg.heal.reserve = true
    local function at(hpp, charges)
        local g = snap({ LIGHT_ARTS }, { { name = 'A', hpp = hpp } })
        g.stratagems = charges
        return (decide(g, cfg, {}))
    end
    eq({ at(70, 2), at(40, 2), at(40, 1) }, { '/ja "Penury" <me>', '/ja "Penury" <me>', '/ja "Penury" <me>' })
    eq(at(70, 1):match('^/ma "Cure') ~= nil, true)
end)

test('UI: each heal tier shows its own stratagems, no Accession and no Hold; act.heal_mod keeps the row on', function ()
    local names = { job = function () return 'SCH' end, statuses = fake.res.statuses }
    local cfg = settings.defaults()
    local function rows()
        local view = model.build(snap({}), cat, cfg, { running = false, sent = {} }, names)
        local out = {}
        for _, s in ipairs(view.sections) do
            if s.id == 'heal' then
                out.has_mods = s.has_mods
                for _, r in ipairs(s.rows) do out[r.key] = r end
            end
        end
        return out
    end
    local function tier(r, name)
        for _, tr in ipairs(r.tiers or {}) do
            if tr.name == name then return tr end
        end
    end
    local function chips(tr)
        local out = {}
        for i, m in ipairs(tr and tr.mods or {}) do out[i] = m.name .. (m.on and '+' or '') end
        return out
    end
    local r = rows()
    eq({ r.has_mods, chips(tier(r.Cure, 'Cure IV')), chips(tier(r.Regen, 'Regen')), r.Cure.heal_mods, r.Cure.mods,
         r.Cure.hold, r.Rapture.mods, r.Rapture.tiers },
       { true, { 'Penury', 'Celerity', 'Rapture', 'Tranquility' }, { 'Penury', 'Celerity', 'Tranquility', 'Perpetuance' },
         true, nil, nil, nil, nil })
    local act = model.actions(cfg, {}, function () end)
    act.heal_mod('Cure', 'Cure IV', 'Penury')
    r = rows()
    eq({ cfg.rows.Cure, chips(tier(r.Cure, 'Cure IV')), chips(tier(r.Cure, 'Cure III')) },
       { { on = true, spell_mods = { ['Cure IV'] = { Penury = true } } },
         { 'Penury+', 'Celerity', 'Rapture', 'Tranquility' }, { 'Penury', 'Celerity', 'Rapture', 'Tranquility' } })
    act.heal_mod('Cure', 'Cure IV', 'Penury', false)
    eq(cfg.rows.Cure, { on = true, spell_mods = { ['Cure IV'] = {} } })
    -- A row saved before each tier had its own: every tier shows the row's, and a tier's first change starts from it.
    cfg.rows.Cure = { on = true, mods = { Celerity = true } }
    r = rows()
    eq({ chips(tier(r.Cure, 'Cure')), chips(tier(r.Cure, 'Cure II')) },
       { { 'Penury', 'Celerity+', 'Rapture', 'Tranquility' }, { 'Penury', 'Celerity+', 'Rapture', 'Tranquility' } })
    act.heal_mod('Cure', 'Cure II', 'Penury', true)
    eq(cfg.rows.Cure.spell_mods, { ['Cure II'] = { Celerity = true, Penury = true } })
    cfg.rows.Cure = { on = true }
    -- From another session: only a stratagem that fits that heal of the row, never Accession.
    local function apply(key, spell, name, on)
        return model.apply(act, cfg, { 'heal_mod', key, spell, name, on, n = 4 }, cat)
    end
    eq({ apply('Cure', 'Cure II', 'Rapture', true), apply('Cure', 'Cure II', 'Accession', true),
         apply('Protect', 'Protect', 'Penury', true), apply('Cure', 'Cure II', 'Parsimony', true),
         apply('Cure', 'Curaga', 'Penury', true) }, { true, false, false, false, false })
    eq(cfg.rows.Cure.spell_mods['Cure II'], { Rapture = true })
    -- Without stratagems: no chips on heal rows.
    local view = model.build(fake.snap({}), fake.catalog(WHM, 75, BLM, 37), settings.defaults(), { running = false, sent = {} }, names)
    for _, s in ipairs(view.sections) do
        if s.id == 'heal' then
            eq(s.has_mods, false)
            for _, row in ipairs(s.rows) do
                eq(row.heal_mods, nil, row.key)
                for _, tr in ipairs(row.tiers or {}) do eq(tr.mods, nil, tr.name) end
            end
        end
    end
end)

test('a heal tier\'s own stratagems: Penury set on Cure IV alone goes before Cure IV, never before Cure III', function ()
    local A = { { name = 'A', hpp = 40 } }  -- danger
    local function low(mp)
        local g = snap({ LIGHT_ARTS }, A)
        g.me.mp = mp
        return g
    end
    local cfg = cfg_with({ Cure = { on = true, spell_mods = { ['Cure IV'] = { Penury = true } } } })
    -- 50 MP: Cure IV only with Penury (88, 44 under it): Penury goes first, for Cure IV.
    local cmd, intent = decide(low(50), cfg, {})
    eq({ cmd, intent.why }, { '/ja "Penury" <me>', 'for Cure IV -> A: danger: A 40%' })
    -- On Cure III alone: Cure IV is out of reach, Cure III goes after its Penury.
    cfg = cfg_with({ Cure = { on = true, spell_mods = { ['Cure III'] = { Penury = true } } } })
    cmd, intent = decide(low(50), cfg, {})
    eq({ cmd, intent.why:find('for Cure III', 1, true) ~= nil }, { '/ja "Penury" <me>', true })
    -- A tier's own set, even empty, stands in for the row's.
    cfg = cfg_with({ Cure = { on = true, mods = { Penury = true }, spell_mods = { ['Cure IV'] = {} } } })
    eq(decide(low(50), cfg, {}), '/ja "Penury" <me>')
    _, intent = decide(low(50), cfg, {})
    eq(intent.why:find('for Cure IV', 1, true), nil)
end)

test('Rapture on a heal row is ranked at its x1.5: never fired for a cure that would then overheal', function ()
    local cfg = heal_cfg({ Cure = { on = true, mods = { Rapture = true } } })
    local fired = 0
    for _, max_hp in ipairs({ 200, 300, 400, 600 }) do
        for hpp = 50, 84, 2 do
            local function g_(up)
                local g = snap(up and { LIGHT_ARTS, status_of('Rapture') } or { LIGHT_ARTS },
                    { { name = 'A', hpp = hpp, max_hp = max_hp } })
                return g
            end
            if decide(g_(false), cfg, {}) == '/ja "Rapture" <me>' then
                fired = fired + 1
                eq((decide(g_(true), cfg, {}) or ''):match('^/ma "Cure') ~= nil, true, ('%d max HP at %d%%'):format(max_hp, hpp))
            end
        end
    end
    eq(fired > 0, true)
end)

test('Accession with one charge left counts no Penury it may not get: Cure IV spread only on MP for it alone', function ()
    local cfg = cfg_with({ Cure = { on = true, mods = { Penury = true } } })
    local three = { { name = 'A', hpp = 45 }, { name = 'B', hpp = 45 }, { name = 'C', hpp = 45 } }
    local function g_(buffs)
        local g = snap(buffs, three)
        g.me.mp = 120  -- Cure IV spread: 176, 88 under Penury
        return g
    end
    local _, intent = decide(g_({ LIGHT_ARTS }), cfg, {})
    eq(intent.why:find('for Cure IV', 1, true), nil)
    -- Penury up already: the spread Cure IV fits.
    local cmd
    cmd, intent = decide(g_({ LIGHT_ARTS, status_of('Penury') }), cfg, {})
    eq({ cmd, intent.why:find('for Cure IV', 1, true) ~= nil }, { '/ja "Accession" <me>', true })
end)

test('heal rows take only the modifiers marked for them: RUN\'s Embolden stays off Regen', function ()
    local RUN = 22
    local run = fake.catalog(RUN, 75, WHM, 37, { 'Embolden' })
    local names = { job = function () return 'RUN' end, statuses = fake.res.statuses }
    local cfg = settings.defaults()
    local view = model.build(fake.snap({}, { main = RUN, sub = WHM }), run, cfg, { running = false, sent = {} }, names)
    for _, s in ipairs(view.sections) do
        if s.id == 'heal' then
            for _, r in ipairs(s.rows) do eq(r.mods, nil, r.key) end
        end
    end
    local act = model.actions(cfg, {}, function () end)
    eq(model.apply(act, cfg, { 'heal_mod', 'Regen', 'Regen', 'Embolden', true, n = 4 }, run), false)
    cfg.rows.Regen = { on = true, mods = { Embolden = true } }  -- saved by hand: still never fired for healing
    cfg.rows.Cure = { on = false }
    local g = fake.snap({ { name = 'A', hpp = 70 } }, { main = RUN, sub = WHM })
    eq((fake.decide(g, run, cfg, {})), '/ma "Regen II" 101')
end)

test('critical: a heal row\'s stratagems are never sent first, the cure goes at once; one up already still counts', function ()
    local cfg = heal_cfg({ Cure = { on = true, mods = { Penury = true, Tranquility = true, Rapture = true } } })
    -- Rapture's and Tranquility's own emergency rows (fired on their own in critical, as before) aside.
    cfg.rows.Rapture, cfg.rows.Tranquility = { on = false }, { on = false }
    local A = { { name = 'A', hpp = 20 } }
    eq((decide(snap({ LIGHT_ARTS }, A), cfg, {})):match('^/ma "Cure') ~= nil, true)
    local _, intent = decide(snap({ LIGHT_ARTS }, A), cfg, {})
    eq(intent.mods, nil)
    -- 50 MP: Cure IV only with Penury, here only when it is up already.
    local function low(buffs)
        local g = snap(buffs, A)
        g.me.mp = 50
        return g
    end
    eq({ (decide(low({ LIGHT_ARTS }), cfg, {})), (decide(low({ LIGHT_ARTS, status_of('Penury') }), cfg, {})) },
       { '/ma "Cure III" 101', '/ma "Cure IV" 101' })
end)
