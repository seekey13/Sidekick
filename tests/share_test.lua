-- Sessions on one PC (core/share.lua): the session file's text, staleness, and
-- auto-track syncing the tracked list with what other sessions list.
local buffs = require('core.buffs')
local share = require('core.share')
local tracked = require('core.tracked')
local fake = require('tests.fake')

local WHM, BLM, RDM, WAR, PROTECT = 3, 4, 5, 1, 40

local function member(sid, name, over)
    local m = { sid = sid, name = name, main = WHM, main_lv = 75, sub = BLM, sub_lv = 37,
                hpp = 80, hp = 800, max_hp = 1000, mpp = 50, mp = 400, here = true }
    for k, v in pairs(over or {}) do m[k] = v end
    return m
end

local function session(name, beat, members)
    return { name = name, heartbeat = beat, running = false, members = members }
end

local function reset() tracked.list, tracked.declined = {}, {} end

-- The file -----------------------------------------------------------------------

test('a session file reads back as written: running, heartbeat, you first, names with spaces', function ()
    local text = share.encode({ member(10, 'Box'), member(11, 'Two Words', { max_hp = 0 }) }, true, 1700000000)
    local s = share.decode(text)
    eq({ s.name, s.heartbeat, s.running, #s.members }, { 'Box', 1700000000, true, 2 })
    eq(s.members[2], member(11, 'Two Words', { max_hp = 0 }))
end)

test('a file caught mid-write, empty or of another version reads as nothing', function ()
    local text = share.encode({ member(10, 'Box') }, false, 5)
    eq(share.decode(nil), nil)
    eq(share.decode(''), nil)
    eq(share.decode(text:sub(1, #text - 12)), nil)  -- the last line cut short
    eq(share.decode(text:sub(1, #text - 6)), nil)   -- cut after the name: the end line is missing
    eq(share.decode((text:gsub('session 6', 'session 5'))), nil)
    eq(share.decode('sk session 6\n5 0 0\nend\n'), nil)  -- no members
    eq(share.decode((text:gsub('\nend', '\nwhat 1\nend'))), nil)  -- a line of no kind it knows
end)

test('its profiles read back, Default as no active one; one that won\'t read is left out', function ()
    local p = { active = 'Two Words', names = { 'Two Words', 'Sky##1' } }
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { profiles = p })).profiles, p)
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { profiles = { names = {} } })).profiles, { names = {} })
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5)).profiles, nil)
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { profiles = { active = 3, names = {} } })).profiles, nil)
end)

test('what holds a session reads back; nothing, or one that won\'t read, is nil', function ()
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { halted = 'AFK asleep' })).halted, 'AFK asleep')
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5)).halted, nil)
    local text = share.encode({ member(10, 'Box') }, true, 5):gsub('\nend', '\nhalted 3\nend')
    eq(share.decode(text).halted, nil)
end)

test('what its automation just sent reads back, no target when on itself; one that won\'t read is left out', function ()
    local act = { behavior = 'heal', action = 'Cure IV', target = 'Two Words' }
    local text = share.encode({ member(10, 'Box') }, true, 5, { act = act })
    eq(share.decode(text).act, act)
    local song = { behavior = 'song', action = 'Valor Minuet IV' }
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { act = song })).act, song)
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5)).act, nil)
    for _, bad in ipairs({ 'act {1="heal"', 'act {behavior="heal"}', 'act {behavior="heal",action="Cure",target=3}', 'act 42' }) do
        local s = share.decode((text:gsub('act [^\n]+', bad)))
        eq({ s.name, s.act }, { 'Box', nil }, bad)
    end
end)

test('its pet\'s MP % and TP, and whether it has MP, read back by the pet\'s id and name; none, and a pet line that won\'t read is no file', function ()
    local pet = { sid = 0x1000700, name = 'Ifrit', mpp = 47, tp = 1750, uses_mp = true }
    local text = share.encode({ member(10, 'Box') }, true, 5, { pet = pet })
    eq(share.decode(text).pet, pet)
    local sheep = { sid = 0x1000701, name = 'Wild Sheep', mpp = 0, tp = 300, uses_mp = false }  -- charmed: a name of two words
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5, { pet = sheep })).pet, sheep)
    eq(share.decode(share.encode({ member(10, 'Box') }, true, 5)).pet, nil)
    for _, cut in ipairs({ 'pet 16777984 47 1750', 'pet 16777984 47 1750 1', 'pet 16777984 47 1750 1 ' }) do
        eq(share.decode((text:gsub('pet [^\n]+', cut))), nil, cut)  -- cut short: as any line of no kind it knows
    end
end)

test('your pet is published while it lives: its id, name, MP % and TP, whether it has MP; none out, one at 0%, or one not named yet, is none', function ()
    eq(share.pet(fake.snap({}, { pet = { sid = 0x1000700, name = 'Ifrit', hpp = 80, mpp = 60, tp = 1500, uses_mp = true } })),
       { sid = 0x1000700, name = 'Ifrit', mpp = 60, tp = 1500, uses_mp = true })
    eq(share.pet(fake.snap({}, { pet = { sid = 0x1000700, name = 'Wyvern', hpp = 80, mpp = 0, tp = 1500 } })),
       { sid = 0x1000700, name = 'Wyvern', mpp = 0, tp = 1500, uses_mp = false })
    eq(share.pet(fake.snap({}, { pet = { sid = 0x1000700, name = 'Ifrit', hpp = 0, mpp = 60, tp = 0 } })), nil)
    eq(share.pet(fake.snap({}, { pet = { sid = 0x1000700, name = '', hpp = 80, mpp = 60, tp = 0 } })), nil)
    eq(share.pet(fake.snap({})), nil)
end)

test('remote control lines read back: who it watches, its calls and its acknowledgements, its epoch', function ()
    local calls = { { to = 'Two', epoch = 7, n = 3, call = { 'set', n = 2, 'heal.danger', 60 } },
                    { to = 'Two', epoch = 7, n = 4, call = { 'pick', n = 2, 'Protect' } } }  -- Auto: a nil after the key
    local text = share.encode({ member(10, 'Box') }, false, 5,
        { epoch = 1234, watch = { Two = true, Three = true }, calls = calls, acks = { Two = { epoch = 9, n = 12 }, Idle = { epoch = 1, n = 0 } } })
    local s = share.decode(text)
    eq({ s.epoch, s.watch, s.calls, s.acks }, { 1234, { Two = true, Three = true }, calls, { Two = { epoch = 9, n = 12 } } })
    eq(share.decode((text:gsub('do Two 7 4 [^\n]+', 'do Two 7 4 {1="pick",2="Prot'))).calls, { calls[1] })  -- one cut short: skipped
end)

test('pack and unpack: nested plain data round trips, quotes, backslashes and new lines in strings', function ()
    local v = { 1, -2.5, 'a "q" \\ b\nc', true, false, { x = { [3] = 'y' }, ['k=v,}'] = 1e20 }, n = 6 }
    eq(share.unpack(share.pack(v)), v)
    eq(share.pack('a\nb'):find('\n'), nil)  -- one line, whatever the strings hold
    eq(share.unpack(share.pack({ f = print, k = 1 })), { k = 1 })  -- a function is left out
    for _, bad in ipairs({ '', '{', '{1=}', '{1=2', '"abc', '{1=2}x', 'return 1', '{["a"]=1}', 'os.exit()', 42 }) do
        eq(share.unpack(bad), nil, tostring(bad))
    end
    eq(share.unpack(('{1='):rep(100000)), nil)  -- nested past the stack: nothing, no error
    eq({ share.pack(1 / 0), share.pack(0 / 0), share.unpack(share.pack({ 'set', 1 / 0, -1 / 0, 0 / 0, 5 })) },
       { nil, nil, { 'set', [5] = 5 } })  -- no text reads back as them: left out
end)

test('a call that won\'t read is skipped, the rest of its file still read', function ()
    local calls = { { to = 'Two', epoch = 7, n = 3, call = { 'run', n = 1, true } } }
    local text = share.encode({ member(10, 'Box') }, false, 5, { epoch = 1, calls = calls })
    local s = share.decode((text:gsub('\nend', '\ndo Two 7 2 {1="run",2=inf}\nend')))
    eq({ s.name, s.calls }, { 'Box', calls })
end)

test('the roster is you and your party\'s players with their jobs; a max HP only once known', function ()
    local g = fake.snap({ { name = 'P1', jobs = { RDM, 70, WAR, 35 }, max_known = true },
                          { name = 'Trust', kind = 'trust' },
                          { name = 'B0', kind = 'alliance' },
                          { name = 'Out', kind = 'tracked' },
                          { name = 'P2', hpp = 40, in_zone = false },
                          { name = '' } })  -- not filled in yet: left out, not a file no one can read
    g.me.jobs, g.me.max_known = { WHM, 75, BLM, 37 }, true
    local r = share.roster(g)
    eq(#r, 3)
    eq({ r[1].name, r[1].main, r[1].main_lv, r[1].max_hp }, { 'Me', WHM, 75, 1000 })
    eq({ r[2].name, r[2].main, r[2].sub_lv, r[2].max_hp }, { 'P1', RDM, 35, 1000 })
    eq({ r[3].name, r[3].hpp, r[3].max_hp, r[3].main, r[3].here, r[2].here }, { 'P2', 40, 0, nil, false, true })
    eq(share.decode(share.encode(r, false, 1)).members[3].main_lv, 0)  -- unknown jobs as 0
end)

test('a session is live until STALE seconds pass without a write', function ()
    local all = { A = session('A', 100, {}), B = session('B', 94, {}) }
    local live = share.live(all, 100 + share.STALE - 1)
    eq({ live.A ~= nil, live.B ~= nil }, { true, false })
end)

-- Auto-track ---------------------------------------------------------------------

test('auto-track: another session\'s party is tracked with its levels and max HP, no /check needed', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box'), member(501, 'Mate', { main = RDM, max_hp = 0 }) }) }, { [1] = true }, 0)
    eq(#tracked.list, 2)
    local t = tracked.find(501)
    eq({ t.name, t.auto, t.main, t.main_lv, t.max_hp, t.shared_hpp }, { 'Mate', 'Box', RDM, 75, nil, 80 })
    eq(tracked.find(500).max_hp, 1000)
    eq(share.known({ Box = session('Box', 1, { member(500, 'Box') }) }, 500).main_lv, 75)
    eq(share.known({ Box = session('Box', 1, { member(500, 'Box', { main_lv = 0 }) }) }, 500), nil)  -- /anon
    reset()
end)

test('auto-track: nobody in your own party or alliance, you included', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box'), member(1, 'Me'), member(101, 'P1') }) },
        { [1] = true, [101] = true }, 0)
    eq({ #tracked.list, tracked.list[1].sid }, { 1, 500 })
    -- Box joins your party: their entry goes, they're a member now
    share.sync({ Box = session('Box', 1, { member(500, 'Box') }) }, { [1] = true, [500] = true }, 0)
    eq(#tracked.list, 0)
    reset()
end)

test('auto-track: a player no live session lists is dropped after GRACE seconds, statuses and all', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box'), member(501, 'Mate') }) }, {}, 0)
    buffs.gain(501, PROTECT, 0)
    local short = { Box = session('Box', 2, { member(500, 'Box') }) }  -- Mate left Box's party, or a short roster
    share.sync(short, {}, 1)
    eq({ #tracked.list, tracked.find(501).shared_hpp, buffs.of(501, 1) }, { 2, nil, { [PROTECT] = true } })
    share.sync({ Box = session('Box', 3, { member(500, 'Box'), member(501, 'Mate') }) }, {}, 5)  -- back: kept
    share.sync(short, {}, 6)
    share.sync(short, {}, 6 + share.GRACE - 1)
    eq(#tracked.list, 2)
    share.sync(short, {}, 6 + share.GRACE)
    eq({ #tracked.list, tracked.find(501), buffs.of(501, 1) }, { 1, nil, {} })
    share.sync({}, {}, 30)  -- Box's session gone
    share.sync({}, {}, 30 + share.GRACE)
    eq(#tracked.list, 0)
    reset()
end)

test('auto-track: hand-tracked players are never dropped, and get what the file says', function ()
    reset()
    tracked.add(501, 'Mate', 1100)
    share.sync({ Box = session('Box', 1, { member(500, 'Box'), member(501, 'Mate', { main = RDM }) }) }, {}, 0)
    local t = tracked.find(501)
    eq({ t.auto, t.main, t.max_hp }, { nil, RDM, 1000 })
    share.sync({}, {}, 0)
    share.sync({}, {}, share.GRACE)
    eq({ #tracked.list, tracked.list[1].sid }, { 1, 501 })
    reset()
end)

test('auto-track: tracking one by hand makes them yours, kept when the file stops listing them', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box') }) }, {}, 0)
    eq(tracked.add(500, 'Box', 1100), false)  -- already tracked
    eq(tracked.find(500).auto, nil)
    share.sync({}, {}, 0)
    eq(#tracked.list, 1)
    reset()
end)

test('auto-track: one untracked by hand stays off until tracked by hand again', function ()
    reset()
    local live = { Box = session('Box', 1, { member(500, 'Box') }) }
    share.sync(live, {}, 0)
    eq(tracked.remove('box').auto, 'Box')
    share.sync(live, {}, 0)
    eq(#tracked.list, 0)
    tracked.add(500, 'Box', 1100)
    share.sync(live, {}, 0)
    eq({ #tracked.list, tracked.list[1].auto }, { 1, nil })
    reset()
end)

test('auto-track: an /anon member\'s level from the file (0) never hides one known', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box') }) }, {}, 0)
    share.sync({ Box = session('Box', 2, { member(500, 'Box', { main = 0, main_lv = 0, sub = 0, sub_lv = 0, max_hp = 0 }) }) }, {}, 0)
    local t = tracked.find(500)
    eq({ t.main, t.main_lv, t.max_hp }, { WHM, 75, 1000 })
    reset()
end)

test('auto-track: one who joins your alliance keeps the statuses seen on them', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box') }) }, {}, 0)
    buffs.gain(500, PROTECT, 0)
    share.sync({ Box = session('Box', 2, { member(500, 'Box') }) }, { [500] = true }, 0)
    eq({ #tracked.list, buffs.of(500, 1) }, { 0, { [PROTECT] = true } })
    buffs.clear()
    reset()
end)

test('auto-track: HP from a file only for a member in its owner\'s zone; dropped when no file lists them', function ()
    reset()
    tracked.add(501, 'Mate', 1100)
    share.sync({ Box = session('Box', 1, { member(500, 'Box'), member(501, 'Mate', { here = false }) }) }, {}, 0)
    local t = tracked.find(501)
    eq({ t.shared_hpp, t.max_hp, tracked.find(500).shared_hpp }, { nil, 1000, 80 })
    share.sync({}, {}, 0)  -- hand-tracked, no file lists them now: nothing of the file's kept
    eq({ t.shared_hpp, t.max_hp, t.main_lv }, { nil, nil, 75 })
    reset()
end)

test('auto-track: MP from a file only while its owner is in their zone; none once no file lists them, or they join you', function ()
    reset()
    share.sync({ Box = session('Box', 1, { member(500, 'Box', { mpp = 70, mp = 700 }),
                                           member(501, 'Mate', { here = false }) }) }, {}, 0)
    local own, other = tracked.find(500), tracked.find(501)
    eq({ own.shared_mpp, own.shared_mp, other.shared_mpp, other.shared_mp }, { 70, 700, nil, nil })
    share.sync({ Box = session('Box', 2, { member(500, 'Box'), member(501, 'Mate') }) }, {}, 1)
    eq({ other.shared_mpp, other.shared_mp }, { 50, 400 })
    share.sync({ Box = session('Box', 3, { member(500, 'Box'), member(501, 'Mate') }) }, { [501] = true }, 2)  -- Mate joins you
    eq({ tracked.find(501), own.shared_mpp }, { nil, 50 })
    share.sync({}, {}, 3)  -- no file lists them now (Box closed: share.live leaves it out)
    eq({ own.shared_mpp, own.shared_mp }, { nil, nil })
    reset()
end)

test('auto-track: a player two sessions list comes from their own session\'s file, whatever the order', function ()
    reset()
    local live = { A = session('A', 1, { member(500, 'A'), member(600, 'B', { hpp = 10 }) }),
                   B = session('B', 1, { member(600, 'B', { hpp = 90 }), member(500, 'A', { hpp = 20 }) }) }
    share.sync(live, {}, 0)
    eq({ tracked.find(500).auto, tracked.find(500).shared_hpp, tracked.find(600).auto, tracked.find(600).shared_hpp },
       { 'A', 80, 'B', 90 })
    reset()
end)

test('auto-track: with no file of their own, one from an owner in their zone over the first by name', function ()
    reset()
    local live = { A = session('A', 1, { member(500, 'A'), member(700, 'Out', { here = false, mpp = 10 }) }),
                   B = session('B', 1, { member(600, 'B'), member(700, 'Out', { hpp = 30, mpp = 60 }) }) }
    share.sync(live, {}, 0)
    local t = tracked.find(700)
    eq({ t.auto, t.shared_hpp, t.shared_mpp }, { 'B', 30, 60 })
    live.A.members[2].here = true  -- both in their zone: the first by name again
    share.sync(live, {}, 1)
    eq({ t.auto, t.shared_mpp }, { 'A', 10 })
    reset()
end)

test('a player a session lists can be found by name, in any case, out of sight', function ()
    local live = { Box = session('Box', 1, { member(500, 'Box'), member(501, 'Mate') }) }
    eq(share.named(live, 'mate'), { sid = 501, name = 'Mate' })
    eq(share.named(live, 'nobody'), nil)
end)

test('a /check at another level drops the max HP a file gave', function ()
    reset()
    tracked.add(501, 'Mate', 1100)
    local t = tracked.find(501)
    t.main_lv, t.max_hp = 75, 2000
    tracked.checked(501, WHM, 75, BLM, 37)
    eq(t.max_hp, 2000)
    tracked.checked(501, WHM, 60, BLM, 30)
    eq(t.max_hp, nil)
    reset()
end)

-- Remote control ----------------------------------------------------------------

local function call(fn, ...) return { fn, n = select('#', ...), ... } end

test('/sk start|stop reaches you, a session by name in any case, or you and every session with all', function ()
    local live = { Beta = session('Beta', 1, { member(2, 'Beta') }), Gamma = session('Gamma', 1, { member(3, 'Gamma') }) }
    eq({ share.reach(live, 'Alpha', nil) }, { true, {} })
    eq({ share.reach(live, 'Alpha', 'alpha') }, { true, {} })
    eq({ share.reach(live, 'Alpha', 'gAMMA') }, { false, { 'Gamma' } })
    eq({ share.reach(live, 'Alpha', 'ALL') }, { true, { 'Beta', 'Gamma' } })
    eq({ share.reach({}, 'Alpha', 'all') }, { true, {} })
    eq({ select('#', share.reach(live, 'Alpha', 'Nobody')), share.reach(live, 'Alpha', 'Nobody') }, { 2 })
    eq({ share.reach(live, 'All', 'all') }, { true, {} })  -- you, named All: this session alone
    live.All = session('All', 1, { member(4, 'All') })  -- a character named All is that session
    eq({ share.reach(live, 'Alpha', 'all') }, { false, { 'All' } })
end)

test('/sk alt reaches every other session, in order, or one by name in any case; none, nil', function ()
    local live = { Gamma = session('Gamma', 1, { member(3, 'Gamma') }), Beta = session('Beta', 1, { member(2, 'Beta') }) }
    eq(share.alts(live), { 'Beta', 'Gamma' })
    eq(share.alts(live, 'ALL'), { 'Beta', 'Gamma' })  -- as /sk stop all
    eq(share.alts(live, 'gAMMA'), { 'Gamma' })
    eq(share.alts(live, 'Nobody'), nil)
    eq({ share.alts({}), share.alts({}, 'Beta'), share.alts({}, 'all') }, {})
    live.All = session('All', 1, { member(4, 'All') })
    eq(share.alts(live, 'all'), { 'All' })  -- a character named All, by name first
end)

test('a slider\'s drag queues only its latest value; anything between keeps both', function ()
    local pending = {}
    share.queue(pending, 'Two', 7, call('set', 'heal.danger', 50), 1)
    share.queue(pending, 'Three', 8, call('set', 'heal.danger', 10), 2)  -- another session's
    share.queue(pending, 'Two', 7, call('set', 'heal.danger', 55), 3)
    eq({ #pending, pending[2].n, pending[2].call[3] }, { 2, 3, 55 })
    share.queue(pending, 'Two', 7, call('save_profile', 'X'), 4)
    share.queue(pending, 'Two', 7, call('set', 'heal.danger', 60), 5)  -- after a save: the save keeps 55
    share.queue(pending, 'Two', 7, call('row', 'Cure', true), 6)
    share.queue(pending, 'Two', 7, call('row', 'Cure', false), 7)  -- toggles are never merged
    local ns = {}
    for i, p in ipairs(pending) do ns[i] = p.n end
    eq(ns, { 2, 3, 4, 5, 6, 7 })
end)

test('a call goes once: applied in order, acknowledged, then dropped by its sender', function ()
    local applied, pending = {}, {}
    share.queue(pending, 'Two', 70, call('row', 'Cure', false), 1)
    share.queue(pending, 'Two', 70, call('run', true), 2)
    share.queue(pending, 'Three', 80, call('run', true), 3)
    local box = session('Box', 1, { member(500, 'Box') })
    box.epoch, box.calls, box.watch, box.acks = 11, pending, {}, {}
    local got = share.inbox({ Box = box }, 'Two', 70, applied)
    eq({ #got, got[1].from, got[1].call[1], got[2].call[1] }, { 2, 'Box', 'row', 'run' })
    eq(share.inbox({ Box = box }, 'Two', 70, applied), {})  -- read again: nothing new
    eq(share.inbox({ Box = box }, 'Two', 71, {}), {})       -- Two reloaded since: not its calls
    local two = session('Two', 1, { member(600, 'Two') })
    two.epoch, two.calls, two.watch, two.acks = 70, {}, {}, { Box = applied.Box }
    local three = session('Three', 1, { member(700, 'Three') })
    three.epoch, three.calls, three.watch, three.acks = 80, {}, {}, {}
    share.settle(pending, { Two = two, Three = three }, 'Box', 11)
    eq({ #pending, pending[1].to }, { 1, 'Three' })
    three.epoch = 81  -- reloaded before it took it: dropped, never sent to the new load
    share.settle(pending, { Two = two, Three = three }, 'Box', 11)
    eq(#pending, 0)
    share.queue(pending, 'Gone', 1, call('run', true), 4)
    share.settle(pending, {}, 'Box', 11)
    eq(#pending, 0)
end)

test('a sender\'s reload starts its calls again from the first; an ack for its old load drops nothing', function ()
    local applied = {}
    local box = session('Box', 1, { member(500, 'Box') })
    box.epoch, box.watch, box.acks = 11, {}, {}
    box.calls = { { to = 'Two', epoch = 70, n = 5, call = call('run', true) } }
    eq(#share.inbox({ Box = box }, 'Two', 70, applied), 1)
    box.epoch, box.calls = 12, { { to = 'Two', epoch = 70, n = 1, call = call('run', false) } }
    local got = share.inbox({ Box = box }, 'Two', 70, applied)
    eq({ #got, got[1].call[2], applied.Box }, { 1, false, { epoch = 12, n = 1 } })
    local pending = { { to = 'Two', epoch = 70, n = 1, call = call('run', true) } }
    local two = session('Two', 1, { member(600, 'Two') })
    two.epoch, two.calls, two.watch, two.acks = 70, {}, {}, { Box = { epoch = 11, n = 5 } }
    share.settle(pending, { Two = two }, 'Box', 12)
    eq(#pending, 1)
end)

test('a session is watched while one has its Sidekick Settings open, and busy while calls for it wait', function ()
    local box = session('Box', 1, { member(500, 'Box') })
    box.watch, box.calls = {}, {}
    eq({ share.watched({ Box = box }, 'Two') }, { false, false })
    box.calls = { { to = 'Two', epoch = 1, n = 1, call = call('run', true) } }
    eq({ share.watched({ Box = box }, 'Two') }, { false, true })
    box.watch = { Two = true }
    eq({ share.watched({ Box = box }, 'Two') }, { true, true })
end)

-- Two sessions over an in-memory filesystem, share.tick's files end to end: fn(a, b, files, DIR),
-- `a` and `b` each a core/share.lua of its own. The folder is listed at each read, so each finds the other at once,
-- unless `scan` (share.SCAN, as in game) is given.
local function two_sessions(fn, scan)
    local files = {}
    local real = { open = io.open, remove = os.remove, rename = os.rename, AshitaCore = rawget(_G, 'AshitaCore'),
                   ashita = rawget(_G, 'ashita') }
    local DIR = 'X:\\config\\addons\\sidekick\\'
    rawset(io, 'open', function (p, mode)
        if mode == 'r' and not files[p] then return nil end
        local buf = {}
        return { write = function (_, t) buf[#buf + 1] = t; return true end, read = function () return files[p] end,
                 close = function () if mode == 'w' then files[p] = table.concat(buf) end; return true end }
    end)
    rawset(os, 'remove', function (p) files[p] = nil end)
    rawset(os, 'rename', function (a, b)
        if not files[a] or files[b] then return nil end
        files[b], files[a] = files[a], nil
        return true
    end)
    rawset(_G, 'AshitaCore', { GetInstallPath = function () return 'X:' end })
    rawset(_G, 'ashita', { fs = { get_dir = function ()
        local out = {}
        for p in pairs(files) do out[#out + 1] = p:sub(#DIR + 1) end
        return out
    end } })
    local original = package.loaded['core.share']
    local ok, err = pcall(function ()
        package.loaded['core.share'] = nil
        local a = require('core.share')
        package.loaded['core.share'] = nil
        local b = require('core.share')
        b.epoch = a.epoch + 1
        a.SCAN, b.SCAN = scan or a.EVERY, scan or b.EVERY
        fn(a, b, files, DIR)
    end)
    rawset(io, 'open', real.open)
    rawset(os, 'remove', real.remove)
    rawset(os, 'rename', real.rename)
    rawset(_G, 'AshitaCore', real.AshitaCore)
    rawset(_G, 'ashita', real.ashita)
    package.loaded['core.share'] = original
    reset()
    assert(ok, err)
end

local function in_game(sid, name) return { loading = false, units = { fake.unit({ kind = 'self', slot = 0, sid = sid, name = name }) } } end
local function idle() return nil end

test('two sessions: a call goes, is applied once and acknowledged; a watched session publishes its view', function ()
    two_sessions(function (a, b, files, DIR)
        local ga, gb = in_game(1, 'Alpha'), in_game(2, 'Beta')
        local sa, sb = { running = false, open = true, watching = {} }, { running = false, open = true, watching = {} }
        local got = {}
        local fail = false
        local hb = { apply = function (from, c) got[#got + 1] = { from, c[1] }; sb.running = c[2] end,
                     view = function ()
                         if fail then error('no view') end
                         return { job = 'WHM 75', sections = { { id = 'heal', on = true } } }
                     end, act = idle }
        local ha = { apply = function () error('nothing is sent to Alpha') end, view = function () error('nobody watches Alpha') end,
                     act = idle }
        local clock = 0
        local function both() clock = clock + 1; a.tick(ga, clock, sa, ha); b.tick(gb, clock, sb, hb) end
        both(); both()
        eq({ a.sessions.Beta ~= nil, b.sessions.Alpha ~= nil, a.send('Nobody', { 'run', n = 1, true }) }, { true, true, false })
        eq({ a.me(), b.me() }, { 'Alpha', 'Beta' })  -- /sk stop reaches others while loading by it
        eq(a.send('Beta', { 'run', n = 1, true }), true)
        both()
        eq({ got, sb.running }, { { { 'Alpha', 'run' } }, true })
        eq(share.decode(files[DIR .. 'session_Beta.txt']).running, true)
        both(); both()
        eq({ #got, #share.decode(files[DIR .. 'session_Alpha.txt']).calls }, { 1, 0 })  -- acknowledged: no longer sent
        sa.watching.Beta, sa.open = true, false  -- the HUD closed: Beta's Sidekick Settings stand apart (/sk alt), watched
        both(); both()
        eq({ share.decode(files[DIR .. 'session_Alpha.txt']).watch, files[DIR .. 'view_Beta.txt'] ~= nil }, { { Beta = true }, true })
        sa.open = true
        both(); both()
        eq(a.views.Beta, { job = 'WHM 75', sections = { { id = 'heal', on = true } } })
        fail = true  -- its view fails while still watched: the file goes, and isn't kept as if current
        both()
        fail = false
        clock = clock + 1
        a.tick(ga, clock, sa, ha)
        eq(a.views.Beta, nil)
        b.tick(gb, clock, sb, hb)
        both()
        eq(a.views.Beta ~= nil, true)
        sa.watching.Beta = nil
        both(); both()
        eq({ a.views.Beta, files[DIR .. 'view_Beta.txt'] }, { nil, nil })
        b.close()
        eq({ files[DIR .. 'session_Beta.txt'], files[DIR .. 'session_Alpha.txt'] ~= nil }, { nil, true })
        a.close()
        eq(a.me(), nil)
    end)
end)

test('syncs counts the ticks that read and write the files, not the ones between or those with no roster yet', function ()
    two_sessions(function (a)
        local status, hooks = { running = false, watching = {} }, { act = idle }
        local function tick(g, clock) a.tick(g, clock, status, hooks); return a.syncs end
        eq({ tick({ loading = true }, 1), tick(in_game(1, 'Alpha'), 2), tick(in_game(1, 'Alpha'), 2.5),
             tick(in_game(1, 'Alpha'), 3) }, { 0, 1, 1, 2 })
    end)
end)

test('two sessions: what one\'s automation sends is in its file at once, read four times a second while the other\'s HUD shows, not its widget', function ()
    two_sessions(function (a, b, files, DIR)
        local ga, gb = in_game(1, 'Alpha'), in_game(2, 'Beta')
        local sa, sb = { running = false, open = true, watching = {} }, { running = true, open = false, watching = {} }
        local acting
        local ha = { apply = function () end, view = function () end, act = idle }
        local hb = { apply = function () end, view = function () end, act = function () return acting end }
        a.tick(ga, 1, sa, ha); b.tick(gb, 1, sb, hb)
        a.tick(ga, 2, sa, ha); b.tick(gb, 2, sb, hb)  -- each has read the other: Beta runs, and Alpha's HUD shows
        acting = { behavior = 'heal', action = 'Cure IV', target = 'Alpha' }
        b.tick(gb, 2.1, sb, hb)  -- not due for a second, but it acted
        eq(share.decode(files[DIR .. 'session_Beta.txt']).act, acting)
        a.tick(ga, 2.25, sa, ha)
        eq(a.sessions.Beta.act, acting)
        acting = nil
        b.tick(gb, 2.3, sb, hb)  -- done: off at once too
        eq(share.decode(files[DIR .. 'session_Beta.txt']).act, nil)
        sa.open = false  -- Alpha's HUD closed (the widget up, say): read every second again
        a.tick(ga, 2.5, sa, ha)
        acting = { behavior = 'song', action = 'Valor Minuet IV' }
        b.tick(gb, 2.6, sb, hb)
        a.tick(ga, 3, sa, ha)
        eq(a.sessions.Beta.act, nil)
        a.tick(ga, 3.5, sa, ha)
        eq(a.sessions.Beta.act, acting)
        a.close()
        b.close()
    end)
end)

-- `g` with `name` (server id `sid`) in its party.
local function with(g, sid, name)
    g.units[#g.units + 1] = fake.unit({ kind = 'party', slot = #g.units, sid = sid, name = name })
    return g
end

test('two sessions in a party: one\'s pet is in its file, written and read four times a second while the other\'s HUD shows', function ()
    two_sessions(function (a, b, files, DIR)
        local ga, gb = with(in_game(1, 'Alpha'), 2, 'Beta'), with(in_game(2, 'Beta'), 1, 'Alpha')
        local sa, sb = { running = false, open = true, watching = {} }, { running = false, open = false, watching = {} }
        local h = { apply = function () end, view = function () end, act = idle }
        gb.pet = { sid = 0x1000700, name = 'Ifrit', hpp = 80, mpp = 60, tp = 500, uses_mp = true }
        a.tick(ga, 1, sa, h); b.tick(gb, 1, sb, h)
        eq(share.decode(files[DIR .. 'session_Beta.txt']).pet,
           { sid = 0x1000700, name = 'Ifrit', mpp = 60, tp = 500, uses_mp = true })
        gb.pet.tp = 1200
        b.tick(gb, 1.25, sb, h)  -- Beta has read Alpha, in its party: its pet's TP is written as it moves
        a.tick(ga, 2, sa, h)  -- Alpha has read it: neither runs, but Beta's pet is out and Alpha's HUD shows
        eq(a.sessions.Beta.pet.tp, 1200)
        gb.pet.tp = 1500
        b.tick(gb, 2, sb, h)
        a.tick(ga, 2.25, sa, h)
        eq(a.sessions.Beta.pet.tp, 1500)
        gb.pet = nil  -- dismissed: off at its next write, and both back to every second
        b.tick(gb, 3, sb, h)
        a.tick(ga, 3.25, sa, h)
        eq(a.sessions.Beta.pet, nil)
        gb.pet = { sid = 0x1000701, name = 'Garuda', hpp = 100, mpp = 90, tp = 0 }
        b.tick(gb, 4, sb, h)
        a.tick(ga, 4, sa, h)
        eq(a.sessions.Beta.pet, nil)  -- not due: it read no pet at 3.25, so every second again
        a.tick(ga, 4.25, sa, h)
        eq(a.sessions.Beta.pet.sid, 0x1000701)
        ga.units[2], gb.units[2] = nil, nil  -- apart: Alpha's HUD draws no pet of Beta's, so each every second again
        b.tick(gb, 4.25, sb, h); a.tick(ga, 4.5, sa, h)
        gb.pet.tp = 300
        b.tick(gb, 4.5, sb, h)
        eq(share.decode(files[DIR .. 'session_Beta.txt']).pet.tp, 0)  -- not due
        b.tick(gb, 5.25, sb, h)
        a.tick(ga, 4.75, sa, h); a.tick(ga, 5.25, sa, h)
        eq(a.sessions.Beta.pet.tp, 0)  -- written, but not due
        a.close()
        b.close()
    end)
end)

test('a write that fails while it acts is tried again at the next tick, not at every read until it goes', function ()
    two_sessions(function (a, b, files, DIR)
        local ga, sa = in_game(1, 'Alpha'), { running = true, open = false, watching = {} }
        local acting
        local ha = { apply = function () end, view = function () end, act = function () return acting end }
        b.tick(in_game(2, 'Beta'), 1, { running = false, watching = {} }, { apply = idle, view = idle, act = idle })
        a.tick(ga, 1, sa, ha)  -- Beta is up: what Alpha does is written for it
        local open, failing, tried = io.open, true, 0
        rawset(io, 'open', function (p, mode)
            if mode == 'w' then
                tried = tried + 1
                if failing then return nil end
            end
            return open(p, mode)
        end)
        acting = { behavior = 'heal', action = 'Cure IV', target = 'Alpha' }
        a.tick(ga, 1.1, sa, ha)  -- it acted: tried at once, and the write fails
        a.tick(ga, 1.2, sa, ha); a.tick(ga, 1.3, sa, ha)  -- not due again until 2.1
        eq(tried, 1)
        failing = false
        a.tick(ga, 2.2, sa, ha)
        eq({ tried, share.decode(files[DIR .. 'session_Alpha.txt']).act }, { 2, acting })
        a.close()
        b.close()
    end)
end)

-- What the sessions ask of the disk: fn(a, b, files, DIR, io, at) with two_sessions' at share.SCAN as in game, `io` the
-- listings, reads and writes since it was last cleared (io.clear()), and at(t) setting the PC's clock (os.time) to t.
local function counted(fn)
    local time = os.time
    local now = 1000000
    rawset(os, 'time', function () return now end)
    local ok, err = pcall(two_sessions, function (a, b, files, DIR)
        local n = {}
        function n.clear() n.lists, n.reads, n.writes = 0, 0, 0 end
        n.clear()
        local open, get_dir = io.open, ashita.fs.get_dir
        rawset(io, 'open', function (p, mode)
            local k = mode == 'r' and 'reads' or 'writes'
            n[k] = n[k] + 1
            return open(p, mode)
        end)
        ashita.fs.get_dir = function (...) n.lists = n.lists + 1; return get_dir(...) end
        fn(a, b, files, DIR, n, function (t) now = 1000000 + math.floor(t) end)
    end, share.SCAN)
    rawset(os, 'time', time)
    assert(ok, err)
end
local quiet = { apply = idle, view = idle, act = idle }

test('alone, a session lists the folder and writes its file every SCAN seconds, whatever changes, and reads nothing', function ()
    counted(function (a, _, files, DIR, n, at)
        local g, s = in_game(1, 'Alpha'), { running = true, open = true, watching = {} }
        local step = 0
        local h = { apply = idle, view = idle, act = function () return { behavior = 'heal', action = 'Cure ' .. step } end }
        a.tick(g, 0, s, h)
        eq({ n.lists, n.writes }, { 1, 1 })
        n.clear()
        for t = 1, 5 * share.SCAN do
            step, g.units[1].hp = t, 1000 - t
            at(t)
            a.tick(g, t, s, h)
        end
        eq({ n.lists, n.reads, n.writes }, { 5, 0, 5 })
        a.close()
    end)
end)

test('two idle sessions: each reads the other every second, and writes only for its heartbeat, never going stale', function ()
    counted(function (a, b, _, _, n, at)
        local ga, gb, s = in_game(1, 'Alpha'), in_game(2, 'Beta'), { running = false, watching = {} }
        for t = 0, share.SCAN do at(t); a.tick(ga, t, s, quiet); b.tick(gb, t, s, quiet) end
        eq({ a.sessions.Beta ~= nil, b.sessions.Alpha ~= nil }, { true, true })
        n.clear()
        for t = share.SCAN + 1, share.SCAN + 20 do
            at(t)
            a.tick(ga, t, s, quiet); b.tick(gb, t, s, quiet)
            eq({ a.sessions.Beta ~= nil, b.sessions.Alpha ~= nil }, { true, true }, 'at ' .. t)
        end
        eq({ n.lists, n.reads, n.writes }, { 2 * 20 / share.SCAN, 40, 2 * 20 / share.BEAT })
        ga.units[1].hp = 1  -- a change goes at the next tick, heartbeat due or not
        n.clear()
        a.tick(ga, share.SCAN + 21, s, quiet)
        eq(n.writes, 1)
        a.close(); b.close()
    end)
end)

test('a session found within SCAN seconds is controlled as before: a call goes, once, and its view comes', function ()
    counted(function (a, b, _, _, _, at)
        local ga, gb = in_game(1, 'Alpha'), in_game(2, 'Beta')
        local sa, sb = { running = false, open = true, watching = {} }, { running = false, watching = {} }
        local got = {}
        local hb = { apply = function (_, c) got[#got + 1] = c[1] end, view = function () return { job = 'WHM 75' } end, act = idle }
        local t = 0
        local function run(seconds)
            for _ = 1, seconds / 0.25 do t = t + 0.25; at(t); a.tick(ga, t, sa, quiet); b.tick(gb, t, sb, hb) end
        end
        for _ = 1, 10 do t = t + 1; at(t); a.tick(ga, t, sa, quiet) end  -- Alpha alone a while
        run(share.SCAN + 1)
        eq({ a.sessions.Beta ~= nil, b.sessions.Alpha ~= nil }, { true, true })
        eq(a.send('Beta', { 'run', n = 1, true }), true)
        run(0.5)
        eq(got, { 'run' })
        sa.watching.Beta = true
        run(2)
        eq({ got, a.views.Beta }, { { 'run' }, { job = 'WHM 75' } })
        b.close()  -- gone: off once its last heartbeat is STALE
        for _ = 1, share.STALE + 2 do t = t + 1; at(t); a.tick(ga, t, sa, quiet) end
        eq(a.sessions, {})
        a.close()
    end)
end)

test('another character logged in: the folder is listed at once, and its own file is never taken for another session\'s', function ()
    counted(function (a, b, _, _, n, at)
        local s = { running = false, watching = {} }
        b.tick(in_game(2, 'Beta'), 0, s, quiet)
        a.tick(in_game(1, 'Alpha'), 0, s, quiet)
        b.close()
        n.clear()
        for t = 1, 20 do
            at(t)
            a.tick(in_game(2, 'Beta'), t, s, quiet)
            if t == 1 then eq(n.lists, 1) end
            eq(a.sessions, {}, 'at ' .. t)
        end
        eq({ a.me(), a.sessions }, { 'Beta', {} })
        a.close()
    end)
end)

-- Alpha and Beta ticking every 0.1 s (a snapshot's pace) with the PC's clock at it, Beta stalled from `from` for `stall`
-- seconds: each(t) after every step.
local function stalled(a, b, at, sa, sb, hb, from, stall, last, each)
    local ga, gb = in_game(1, 'Alpha'), in_game(2, 'Beta')
    for i = 0, last * 10 do
        local t = i / 10
        at(t)
        a.tick(ga, t, sa, quiet)
        if t < from or t >= from + stall then b.tick(gb, t + 0.05, sb, hb) end
        each(t)
    end
end

test('a stall of 3 s drops no session, whenever it starts; back from a longer one, it is seen within about a second', function ()
    for phase = 0, 19 do
        counted(function (a, b, _, _, _, at)
            local s, from = { running = false, watching = {} }, 10 + phase / 10
            stalled(a, b, at, s, s, quiet, from, 3, 20, function (t)
                if t > 6 then eq(a.sessions.Beta ~= nil, true, ('stalled at %s, gone at %s'):format(from, t)) end
            end)
            a.close(); b.close()
        end)
        counted(function (a, b, _, _, _, at)
            local s, from, gone, back = { running = false, watching = {} }, 10 + phase / 10, false, nil
            stalled(a, b, at, s, s, quiet, from, 9, 26, function (t)
                if t > from and not a.sessions.Beta then gone = true end
                if t >= from + 9 and a.sessions.Beta and not back then back = t - from - 9 end
            end)
            eq({ gone, back ~= nil and back <= 1.3 }, { true, true }, ('stalled at %s, back after %s'):format(from, tostring(back)))
            a.close(); b.close()
        end)
    end
end)

test('a call dropped as its session went stale isn\'t applied when that session comes back', function ()
    for stall = 8, 11 do
        for phase = 0, 9 do
            counted(function (a, b, _, _, _, at)
                local from, got, dropped, sent = 10 + phase / 10, 0, false, false
                local sa, sb = { running = false, open = true, watching = {} }, { running = false, watching = {} }
                local hb = { apply = function () got = got + 1 end, view = idle, act = idle }
                stalled(a, b, at, sa, sb, hb, from, stall, 30, function (t)
                    if t >= from + 1 and not sent then sent = a.send('Beta', { 'run', n = 1, true }) end
                    if sent and t < from + stall - 0.05 and not a.sessions.Beta then dropped = true end
                end)
                eq({ sent, dropped, got }, { true, true, 0 }, ('stalled %s s at %s'):format(stall, from))
                a.close(); b.close()
            end)
        end
    end
end)

test('a swap that fails while alone leaves no file: written again at the next tick, not the next listing', function ()
    counted(function (a, _, files, DIR, _, at)
        local g, s, file = in_game(1, 'Alpha'), { running = false, watching = {} }, DIR .. 'session_Alpha.txt'
        a.tick(g, 0, s, quiet)
        local rename = os.rename
        rawset(os, 'rename', function () return nil end)
        at(share.SCAN)
        a.tick(g, share.SCAN, s, quiet)
        eq(files[file], nil)
        rawset(os, 'rename', rename)
        at(share.SCAN + 1)
        a.tick(g, share.SCAN + 1, s, quiet)
        eq(files[file] ~= nil, true)
        a.close()
    end)
end)

test('a file is decoded again only when it changes, and written when the PC\'s clock is set back', function ()
    counted(function (a, b, files, DIR, n, at)
        local s = { running = false, watching = {} }
        b.tick(in_game(2, 'Beta'), 0, s, quiet)
        a.tick(in_game(1, 'Alpha'), 0, s, quiet)
        local was = a.sessions.Beta
        a.tick(in_game(1, 'Alpha'), 1, s, quiet)
        eq(rawequal(a.sessions.Beta, was), true)
        at(share.SCAN)
        b.tick(in_game(2, 'Beta'), share.SCAN, s, quiet)
        a.tick(in_game(1, 'Alpha'), share.SCAN, s, quiet)
        eq(rawequal(a.sessions.Beta, was), false)
        at(-100)
        n.clear()
        a.tick(in_game(1, 'Alpha'), share.SCAN + 1, s, quiet)
        eq({ n.writes, share.decode(files[DIR .. 'session_Alpha.txt']).heartbeat }, { 1, 1000000 - 100 })
        a.close(); b.close()
    end)
end)
