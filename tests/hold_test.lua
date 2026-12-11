-- core/hold.lua: your own commands queued while Sidekick is busy (Queue my commands).
local hold = require('core.hold')

-- A snapshot at `now`, your TP and status (1 engaged) as given, recasts by action name.
local function snap(now, me, waits)
    return { now = now, me = me or { tp = 0, status = 1 },
             recast = function (a) return (waits or {})[a.name] or 0 end }
end

-- The catalog's actions by name, for take's recast look-up.
local CAT = { provoke = { name = 'Provoke' }, cure = { name = 'Cure' } }
local function find(name) return CAT[name:lower()] end

test('your action commands are held by kind; any other command, and none, is not', function ()
    hold.clear()
    eq({ hold.kind('/ja "Provoke" <t>', 0), hold.kind('/JobAbility Provoke <t>', 0), hold.kind('/pet "Fight" <t>', 0) },
       { 'ja', 'ja', 'ja' })
    eq({ hold.kind('/ma "Cure" <me>', 0), hold.kind('/song "Army\'s Paeon" <me>', 0), hold.kind('/nin "Utsusemi: Ichi" <me>', 0) },
       { 'ma', 'ma', 'ma' })
    eq({ hold.kind('/ws "Savage Blade" <t>', 0), hold.kind('/ra <t>', 0), hold.kind('/item "Echo Drops" <me>', 0) },
       { 'ws', 'ra', 'item' })
    eq({ hold.kind('/sk start', 0), hold.kind('/p hi', 0), hold.kind('/check Kupipi', 0), hold.kind('', 0) },
       { nil, nil, nil, nil })
end)

test('Sidekick\'s own command passes once, as it comes back; after OWN_WAIT it is yours again', function ()
    hold.mine('/ma "Cure" <me>', 10)
    eq(hold.kind('/ma "Cure" <me>', 11), nil)
    eq(hold.kind('/ma "Cure" <me>', 12), 'ma')  -- once only: the same typed again is yours
    hold.mine('/ma "Cure" <me>', 20)
    eq(hold.kind('/ma "Cure" <me>', 20 + hold.OWN_WAIT + 1), 'ma')  -- it never came back: a later one is yours
end)

test('the action\'s name, quoted or not, its target left off', function ()
    eq({ hold.name('/ja "Provoke" <t>'), hold.name('/ja Provoke <t>'), hold.name('/ma "Cure IV" <p1>') },
       { 'Provoke', 'Provoke', 'Cure IV' })
    eq({ hold.name('/ra <t>'), hold.name('/ws "Savage Blade"'), hold.name('/ja Provoke') }, { '', 'Savage Blade', 'Provoke' })
end)

test('one held at a time: a newer one replaces it; peek counts down to the drop', function ()
    hold.clear()
    eq({ hold.held(), hold.peek(0) }, { false, nil })
    hold.put('/ja "Provoke" <t>', 'ja', 100)
    hold.put('/ma "Cure" <me>', 'ma', 102)
    eq(hold.peek(105), { command = '/ma "Cure" <me>', name = 'Cure', kind = 'ma', left = hold.WAIT - 3 })
    eq(hold.take(snap(105), find), '/ma "Cure" <me>')
    eq(hold.held(), false)
end)

test('past its wait it is dropped, by take or by expire, with the line to say so', function ()
    hold.put('/ja "Provoke" <t>', 'ja', 0)
    eq(hold.expire(hold.WAIT), nil)
    eq(hold.expire(hold.WAIT + 0.5), { 'Queued command dropped, not sent within %d s: %s', hold.WAIT, '/ja "Provoke" <t>' })
    eq(hold.held(), false)
    hold.put('/ja "Provoke" <t>', 'ja', 0)
    local cmd, said = hold.take(snap(hold.WAIT + 1), find)
    eq({ cmd, said and said[1], hold.held() }, { nil, 'Queued command dropped, not sent within %d s: %s', false })
end)

test('a weapon skill is dropped under 1000 TP or while not engaged', function ()
    hold.put('/ws "Savage Blade" <t>', 'ws', 0)
    local cmd, said = hold.take(snap(1, { tp = 999, status = 1 }), find)
    eq({ cmd, said }, { nil, { 'Queued weapon skill dropped, %d TP: %s', 999, '/ws "Savage Blade" <t>' } })
    hold.put('/ws "Savage Blade" <t>', 'ws', 0)
    cmd, said = hold.take(snap(1, { tp = 1500, status = 0 }), find)
    eq({ cmd, said }, { nil, { 'Queued weapon skill dropped, not engaged: %s', '/ws "Savage Blade" <t>' } })
    hold.put('/ws "Savage Blade" <t>', 'ws', 0)
    eq(hold.take(snap(1, { tp = 1000, status = 1 }), find), '/ws "Savage Blade" <t>')
end)

test('an ability on recast stays held till it\'s ready; one that won\'t be ready in time is dropped', function ()
    hold.put('/ja "Provoke" <t>', 'ja', 0)
    local cmd, said = hold.take(snap(1, nil, { Provoke = 4 }), find)
    eq({ cmd, said, hold.held() }, { nil, nil, true })  -- kept: Sidekick acts meanwhile
    eq(hold.take(snap(5, nil, { Provoke = 0 }), find), '/ja "Provoke" <t>')
    hold.put('/ja "Provoke" <t>', 'ja', 0)
    cmd, said = hold.take(snap(2, nil, { Provoke = 30 }), find)
    eq({ cmd, said }, { nil, { 'Queued command dropped, on recast for %d s: %s', 30, '/ja "Provoke" <t>' } })
    hold.put('/ja "Unknown Thing" <t>', 'ja', 0)  -- not one Sidekick knows: it goes as it is
    eq(hold.take(snap(1), find), '/ja "Unknown Thing" <t>')
end)

test('/up (another addon\'s) is held; once it goes, the action that addon sends passes, once, within FOLLOW', function ()
    hold.clear()
    eq(hold.kind('/up fire', 0), 'addon')
    hold.follow(10)
    eq(hold.kind('/up ice', 10.2), 'addon')  -- another /up isn't the addon's own: held as ever
    eq(hold.kind('/ma "Fire" <t>', 10.5), nil)  -- the addon's
    eq(hold.kind('/ma "Fire" <t>', 10.6), 'ma')  -- once only
    hold.follow(20)
    eq(hold.kind('/ja "Provoke" <t>', 20 + hold.FOLLOW + 0.1), 'ja')  -- too late: yours
    eq(hold.kind('/ja "Provoke" <t>', 21.5), 'ja')
end)

test('a held /up looks up no recast: its word is no action of yours', function ()
    hold.put('/up provoke', 'addon', 0)
    eq(hold.peek(0).name, 'provoke')
    eq(hold.take(snap(1, nil, { Provoke = 60 }), find), '/up provoke')
end)

hold.clear()
