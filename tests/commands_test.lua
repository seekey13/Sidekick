-- Sidekick.lua's commands and which windows it draws, with Ashita stubbed out: /sk, /sk hud, /sk alt, /sk toggle,
-- v2's command names, zoning and a UI's error. Sidekick.lua runs on fresh copies of every module, and everything it's given is put back at the end, so
-- no other test sees any of it.
local fake_names = { 'core%.', 'jobs%.', 'ui%.', 'tests%.fake' }
local saved_loaded = {}
for k, v in pairs(package.loaded) do saved_loaded[k] = v end
local GLOBALS = { 'addon', 'ashita', 'AshitaCore', 'T', 'print' }
local saved_globals = {}
for _, k in ipairs(GLOBALS) do saved_globals[k] = rawget(_G, k) end
local saved_clock, saved_args = os.clock, rawget(string, 'args')

local function restore()
    for k in pairs(package.loaded) do
        if saved_loaded[k] == nil then package.loaded[k] = nil end
    end
    for k, v in pairs(saved_loaded) do package.loaded[k] = v end
    for _, k in ipairs(GLOBALS) do rawset(_G, k, saved_globals[k]) end
    rawset(os, 'clock', saved_clock)
    rawset(string, 'args', saved_args)
end

local copy = require('core.util').copy

-- Ashita's language the client's, Japanese (issue #123): a job's abbreviation asked with no language is its Japanese,
-- in Shift-JIS (WHM's 白); asked in English (2), WHM. The jobs the fake game reads (tests/fake.lua's snap: WHM/BLM).
-- `no_english`: asked in English, nothing.
local japanese_client, no_english = false, false
local ABBR = { [3] = { 'WHM', '\148\146' }, [4] = { 'BLM', '\141\149' } }

-- What a session file of another Sidekick session reads as (core/share.lua).
local function alt(name, sid)
    return { name = name, members = { { sid = sid, name = name } }, epoch = 1, calls = {}, acks = {}, watch = {},
             running = false }
end

-- Sidekick.lua loaded afresh. `custom`: true for a ui/custom.lua; else the themes, { files = { the bare names in ui/ },
-- uis = { [key] = its table (a stub's render added), or why it failed to load }, picked = the key in theme.txt }.
-- Returns { sk(command) -> chat, frame() -> the view drawn or nil, by (the key of the theme that drew it), theme
-- ({ files, picked, writes, unwritable }: ui/ and theme.txt, live), sessions, sent, loading(on), ui (Standard's stub:
-- its render can be replaced), act (the last frame's), party and over
-- (who the game reads besides you, and its snapshot's flags), queued (the commands sent to the game), files (the settings
-- files, by alias), out (chat since the last command), player (the game's, its functions replaceable), packet(id, data)
-- (one arrives), reads (how many times the game was read) }. frame(seconds) comes that long after the last, 1 if not given. With `spells`, you know every spell your job has (else none).
-- `ui`: what the ui file was left holding, over its defaults. `login`: loaded before you're in, as at the title screen,
-- so the game reads loading till env.loading(false).
local function boot(custom, spells, ui, login)
    for k in pairs(package.loaded) do
        for _, p in ipairs(fake_names) do
            if k:match('^' .. p) then package.loaded[k] = nil end
        end
    end
    local env = { sessions = {}, sent = {}, out = {}, renders = {}, party = { { name = 'B' } }, over = {}, queued = {} }
    rawset(_G, 'print', function (s) env.out[#env.out + 1] = s end)
    rawset(string, 'args', function (s)  -- Ashita's, from 'common'
        local t = {}
        for w in s:gmatch('%S+') do t[#t + 1] = w end
        return t
    end)
    rawset(_G, 'addon', {})
    rawset(_G, 'T', function (t) return t end)
    local handlers = {}
    rawset(_G, 'ashita', { events = { register = function (ev, _, fn) handlers[ev] = fn end },
                           fs = { get_dir = function () return {} end } })
    local player = { GetMainJobLevel = function () return 75 end, GetMainJob = function () return 3 end,
        GetSubJob = function () return 0 end, GetSubJobLevel = function () return 0 end,
        GetJobPointsSpent = function () return 0 end,
        HasSpell = function () return spells == true end, HasAbility = function () return false end }
    env.player = player
    rawset(_G, 'AshitaCore', {
        GetMemoryManager = function () return { GetPlayer = function () return player end } end,
        GetResourceManager = function ()
            return { GetString = function (_, _, id, language)
                if no_english and language == 2 then return nil end
                local job = ABBR[id] or ABBR[3]
                return japanese_client and language ~= 2 and job[2] or job[1]
            end }
        end,
        GetChatManager = function ()
            return { QueueCommand = function (_, _, command) env.queued[#env.queued + 1] = command end }
        end,
        GetPacketManager = function () return { AddOutgoingPacket = function () end } end,
        GetInstallPath = function () return 'C:/nowhere' end,
    })
    package.loaded['common'] = true
    local same = function (s) return s end
    package.loaded['chat'] = { header = function () return '' end, message = same, error = same, warning = same }
    package.loaded['imgui'] = { IsAnyItemActive = function () return false end }
    env.files = {}
    package.loaded['settings'] = {
        load = function (defaults, alias)
            if not env.files[alias] then
                env.files[alias] = copy(defaults)
                for k, v in pairs(alias == 'ui' and ui or {}) do env.files[alias][k] = v end
            end
            return env.files[alias]
        end,
        save = function () end,
        get = function (alias) return env.files[alias] end,
        settings_path = function () return 'C:/nowhere/config' end,
    }
    local fake = require('tests.fake')
    local loading = login == true
    function env.loading(on) loading = on end
    package.loaded['core.game'] = {
        read = function (now)
            env.reads = (env.reads or 0) + 1
            if loading then return { loading = true, now = now, tracks = {} } end
            local g = fake.snap(copy(env.party), copy(env.over))
            g.now, g.loading = now, false
            return g
        end,
        sent = function () end,
        find_player = function () end,
    }
    package.loaded['core.resources'] = { load = function () return fake.res end }
    local share = require('core.share')
    share.tick = function () share.sessions = env.sessions; return env.sessions end
    share.me = function () return 'Me' end
    share.send = function (to, call)
        env.sent[#env.sent + 1] = to .. ' ' .. call[1] .. ' ' .. tostring(call[2])
        return true
    end
    -- A stub UI for the theme `key`: each frame it draws, it keeps the view and act, and env.by its key.
    local function stub(t, key)
        t.render = t.render or function (view, act) env.renders[#env.renders + 1], env.act, env.by = view, act, key end
        return t
    end
    env.ui = stub({}, 'window')
    package.loaded['ui.window'] = env.ui
    -- ui/ holds `custom`'s themes (a ui/custom.lua of your own isn't taken), and theme.txt its `picked`.
    local th = custom == true and { files = { 'custom.lua' } } or custom or {}
    env.theme = { files = th.files or {}, picked = th.picked, writes = 0 }
    local themes = require('core.themes')
    themes.files = function () return env.theme.files end
    themes.open = function (path)
        local key = path:match('([^/\\]+)%.[Ll][Uu][Aa]$')
        local found = (th.uis or {})[key]
        if type(found) == 'string' then return nil, found end  -- why it failed
        return stub(found or {}, key)
    end
    themes.read = function () return env.theme.picked end
    themes.write = function (key)
        env.theme.writes = env.theme.writes + 1
        if env.theme.unwritable then return false end
        env.theme.picked = key
        return true
    end
    local clock = 0
    rawset(os, 'clock', function () return clock end)
    dofile('Sidekick.lua')
    handlers.load()  -- Ashita's load event, once the file has run
    function env.wait(seconds) clock = clock + seconds end  -- time passes with no frame
    function env.frame(seconds)
        clock = clock + (seconds or 1)
        env.renders = {}
        handlers.d3d_present()
        return env.renders[1]
    end
    function env.packet(id, data) handlers.packet_in({ id = id, data = data or '' }) end
    function env.sk(command)
        env.out = {}
        handlers.command({ command = command })
        return table.concat(env.out, ' | ')
    end
    -- A command as the game passes it on (typed, a macro, Sidekick's own queued): the event, `blocked` set when
    -- Sidekick took it; env.out its chat. `taken`: an earlier addon took it (its `blocked` already set).
    function env.command(command, taken)
        env.out = {}
        local e = { command = command, blocked = taken }
        handlers.command(e)
        return e
    end
    env.frame()
    return env
end

-- The names of the other sessions' Sidekick Settings in a view.
local function remote(v)
    local out = {}
    for _, r in ipairs(v and v.remote or {}) do out[#out + 1] = r.name end
    return out
end

-- Whether `name` is any string in the view.
local function mentions(v, name, seen)
    seen = seen or {}
    if v == name then return true end
    if type(v) ~= 'table' or seen[v] then return false end
    seen[v] = true
    for k, x in pairs(v) do
        if mentions(k, name, seen) or mentions(x, name, seen) then return true end
    end
    return false
end

local ok, err = pcall(function ()
    local e = boot(false)
    e.sessions.Beta, e.sessions.Gamma = alt('Beta', 2), alt('Gamma', 3)
    e.frame()

    test('/sk shows and hides Sidekick Settings alone; /sk hud the HUD, remembered', function ()
        eq(e.frame(), nil)  -- nothing up at load: not drawn
        eq(e.sk('/sk'), '')  -- the standard UI: no hint
        local v = e.frame()
        eq({ v.ui.settings, v.ui.open }, { true, false })
        e.sk('/sk hud')
        v = e.frame()
        eq({ v.ui.settings, v.ui.open, e.files.ui.open }, { true, true, true })
        e.sk('/sk')
        v = e.frame()
        eq({ v.ui.settings, v.ui.open }, { false, true })
        e.sk('/sk hud')
        eq({ e.frame(), e.files.ui.open }, { nil, false })
    end)

    test('/sidekick answers as /sk does, any case', function ()
        e.sk('/sidekick')
        eq(e.frame().ui.settings, true)
        e.sk('/SideKick')
        eq(e.frame(), nil)
        e.sk('/sidekick hud')
        eq({ e.frame().ui.open, e.files.ui.open }, { true, true })
        e.sk('/Sidekick HUD')
        eq({ e.frame(), e.files.ui.open }, { nil, false })
        eq({ e.sk('/sidekickx'), e.frame() }, { '', nil })  -- not ours: Sidekick Settings stays closed
    end)

    test('/sk alt shows every alt\'s Sidekick Settings, or the one named, and hides them all while any is up', function ()
        eq(e.sk('/sk alt'), '')
        eq(remote(e.frame()), { 'Beta', 'Gamma' })  -- with the HUD and yours closed too
        e.sk('/sk alt beta')
        eq(remote(e.frame()), { 'Gamma' })
        e.sk('/sk alt')  -- one is up: all go
        eq(e.frame(), nil)
        e.sk('/sk alt ALL')
        eq(remote(e.frame()), { 'Beta', 'Gamma' })
        e.sk('/sk alt all')
        eq(e.frame(), nil)
    end)

    test('/sk alt says when there\'s no such alt, it\'s you, or none at all', function ()
        eq(e.sk('/sk alt Nobody'), 'No Sidekick session "Nobody" on this PC (sessions: Beta, Gamma).')
        eq(e.sk('/sk alt me'), 'That\'s you: /sk opens your Sidekick Settings, /sk start|stop your automation.')
        local live = e.sessions
        e.sessions = {}
        e.frame()
        eq({ e.sk('/sk alt'), e.sk('/sk alt all') }, { 'No other Sidekick sessions on this PC.',
                                                       'No other Sidekick sessions on this PC.' })
        e.sessions = live
        e.frame()
    end)

    test('/sk alt start|stop reaches every alt or the one named, never you; a lone Start that\'s an alt is that alt',
        function ()
        e.sent = {}
        eq(e.sk('/sk alt stop'), 'Sent stop to Beta, Gamma.')
        eq(e.sk('/sk alt start gamma'), 'Sent start to Gamma.')
        eq(e.sk('/sk alt stop all'), 'Sent stop to Beta, Gamma.')
        eq(e.sent, { 'Beta run false', 'Gamma run false', 'Gamma run true', 'Beta run false', 'Gamma run false' })
        e.sessions.Start = alt('Start', 4)
        e.frame()
        e.sent = {}
        eq(e.sk('/sk alt Start'), '')  -- Start's Sidekick Settings, not every alt started
        eq({ remote(e.frame()), e.sent }, { { 'Start' }, {} })
        e.sk('/sk alt Start')
        eq(e.sk('/sk alt start all'), 'Sent start to Beta, Gamma, Start.')
        eq(e.sk('/sk alt start Start'), 'Sent start to Start.')
        e.sessions.Start = nil
        e.frame()
    end)

    test('/sk toggle starts automation when stopped, stops it when running, yours alone; mid-zone it only stops',
        function ()
        e.sent = {}
        eq({ e.sk('/sk toggle'), e.sk('/sidekick TOGGLE'), e.sent }, { 'Automation started.', 'Automation stopped.', {} })
        e.sk('/sk toggle')
        e.loading(true)
        e.frame()
        eq({ e.sk('/sk toggle'), e.sk('/sk toggle') }, { 'Automation stopped.', 'Waiting for the game to load your job.' })
        e.loading(false)
        e.frame()
        eq(e.sk('/sk toggle'), 'Automation started.')  -- stopped all along: the second mid-zone did nothing
        local named = '/sk toggle takes no name, it\'s this session\'s alone: use /sk start|stop %s.'
        eq({ e.sk('/sk toggle B'), e.sk('/sk toggle all'), e.sent }, { named:format('B'), named:format('all'), {} })
        e.loading(true)
        e.frame()
        eq(e.sk('/sk toggle B'), named:format('B'))  -- mid-zone too
        e.loading(false)
        e.frame()
        eq(e.sk('/sk toggle'), 'Automation stopped.')  -- running all along: no name toggled you
    end)

    test('while zoning, every window but the HUD stays up, as it is now; only stop goes through', function ()
        e.sk('/sk hud'); e.sk('/sk'); e.sk('/sk alt')
        local v = e.frame()
        eq({ v.ui.open, v.ui.settings, remote(v) }, { true, true, { 'Beta', 'Gamma' } })
        e.loading(true)
        v = e.frame()  -- the widget's off: still drawn
        eq({ v.ui.open, v.ui.settings, remote(v) }, { false, true, { 'Beta', 'Gamma' } })
        e.act.watch('Beta', false)  -- its window's close, mid-zone
        eq(remote(e.frame()), { 'Gamma' })
        e.sent = {}
        eq(e.sk('/sk alt stop'), 'Sent stop to Beta, Gamma.')
        eq(e.sent, { 'Beta run false', 'Gamma run false' })
        eq({ e.sk('/sk alt'), e.sk('/sk'), e.sk('/sk hud') }, { 'Waiting for the game to load your job.',
            'Waiting for the game to load your job.', 'Waiting for the game to load your job.' })
        e.loading(false)
        v = e.frame()
        eq({ v.ui.open, v.ui.settings, remote(v) }, { true, true, { 'Gamma' } })
    end)

    test('a UI\'s error closes every window of it, said once with how to open them again; /sk opens its own', function ()
        local render = e.ui.render
        e.ui.render = function () error('boom', 0) end
        e.out = {}
        e.frame()
        eq(e.out, { 'Window closed on an error (/sk hud or /sk opens it again): boom' })
        e.ui.render = render
        eq(e.frame(), nil)
        e.sk('/sk')
        local v = e.frame()
        eq({ v.ui.settings, v.ui.open, remote(v), e.files.ui.open }, { true, false, {}, true })
        e.sk('/sk hud')
        eq(e.frame().ui.open, true)
        e.sk('/sk'); e.sk('/sk hud')
    end)

    test('/sk timing gives each part its own cost, then reports once; again with nothing, reports sooner', function ()
        local timing, now, put_back = require('core.timing'), 0, {}
        local clock = timing.clock
        timing.clock = function () return now end
        -- `name` of `module` takes `ms` more from here.
        local function costs(module, name, ms)
            local fn = module[name]
            put_back[#put_back + 1] = function () module[name] = fn end
            module[name] = function (...) now = now + ms / 1000; return fn(...) end
        end
        local share, themes = require('core.share'), require('core.themes')
        costs(require('core.game'), 'read', 1)
        costs(require('core.engine'), 'decide', 2)
        costs(share, 'tick', 4)
        local synced = share.tick
        share.tick = function (...) share.syncs = share.syncs + 1; return synced(...) end
        costs(e.ui, 'render', 8)
        local packets = require('core.packets')
        local handle = packets.handle
        put_back[#put_back + 1] = function () packets.handle = handle end
        packets.handle = function () end  -- (these packets are empty)
        costs(packets, 'handle', 16)
        costs(require('core.settings'), 'save', 32)
        costs(themes, 'scan', 64)

        eq(e.sk('/sk timing 5'), 'Timing Sidekick for 5 seconds. /sk timing again reports sooner.')
        e.out = {}
        e.frame()  -- nothing to decide or draw
        e.packet(0x028); e.packet(0x028); e.packet(0x00A)
        e.sk('/sk hud')
        e.frame()
        e.loading(true)
        e.frame()  -- zoning: neither a re-read nor a decision, but drawn
        e.loading(false)
        eq({ e.out, timing.on }, { {}, true })
        eq(e.sk('/sk timing 30'), 'Already timing. /sk timing reports now and ends it.')  -- a macro pressed twice
        e.out = {}
        now = 9.843  -- 10 seconds in, once this last frame's drawn
        e.sk('/sk')  -- Sidekick Settings open: ui/ looked at again
        now = 9.921
        e.frame()
        eq({ e.out, timing.on }, { {
            'Timing over 10 seconds:',
            '  Game re-read: 3 times, average 1.000 ms, worst 1.000 ms, over 5 ms 0 times, 0.30 ms each second',
            '  Deciding: 3 times, average 1.333 ms, worst 2.000 ms, over 5 ms 0 times, 0.40 ms each second',
            '  Files and other sessions: 5 times, average 16.000 ms, worst 64.000 ms, over 5 ms 1 times, 8.00 ms each second',
            '  Drawing windows: 3 times, average 8.000 ms, worst 8.000 ms, over 5 ms 3 times, 2.40 ms each second',
            '  Whole frame (the four above): 4 times, average 28.000 ms, worst 79.000 ms, over 5 ms 3 times, 11.20 ms each second',
            '  Battle packets: 2 times, average 16.000 ms, worst 16.000 ms, over 5 ms 2 times, 3.20 ms each second',
            '  Other packets: 1 times, average 16.000 ms, worst 16.000 ms, over 5 ms 1 times, 1.60 ms each second',
            '  Commands: 3 times, average 11.000 ms, worst 32.000 ms, over 5 ms 1 times, 3.30 ms each second',
            '  All of Sidekick: 19.30 ms each second (1.9% of the time)',
        }, false })
        e.out = {}
        e.frame()
        e.packet(0x028)
        eq(e.out, {})  -- off: nothing more
        for i = #put_back, 1, -1 do put_back[i]() end

        e.sk('/sk timing')
        local os_clock = os.clock
        local later = os_clock() + 0.2  -- a re-read, sooner than the files are due
        rawset(os, 'clock', function () return later end)
        e.frame()
        rawset(os, 'clock', os_clock)
        local report = e.sk('/sk timing')
        eq({ report:find('Files and other sessions: 0 times, average 0.000 ms', 1, true) ~= nil, timing.on }, { true, false })
        for _, bad in ipairs({ 'x', '4', '601', 'nan' }) do
            eq({ e.sk('/sk timing ' .. bad), timing.on }, { '/sk timing [seconds (5 to 600)]', false })
        end
        timing.clock = clock
        e.sk('/sk hud'); e.sk('/sk')
        e.frame()
    end)

    test('v2\'s names still work: config, panel, addtarget, removetarget and debug', function ()
        e.sk('/sk config')
        local v = e.frame()
        eq({ v.ui.settings, v.ui.open }, { true, false })
        e.sk('/sk PANEL')
        eq({ e.frame().ui.open, e.files.ui.open }, { true, true })
        e.sk('/sk config'); e.sk('/sidekick panel')
        eq({ e.frame(), e.files.ui.open }, { nil, false })
        eq({ e.sk('/sk debug'), e.sk('/sk debug') }, { 'Action log on.', 'Action log off.' })
        e.over, e.queued = { target = { sid = 500, tidx = 1500, name = 'Out' } }, {}
        e.frame()
        eq({ e.sk('/sk addtarget'), e.queued }, { 'Tracking Out: healed, cleared, raised and buffed (buff rows pick them '
            .. 'by name). Checking their level.', { '/check Out' } })
        eq({ e.sk('/sk removetarget out'), e.sk('/sk removetarget Out') }, { 'Stopped tracking Out.', 'Not tracking "Out".' })
        e.over = {}
        e.frame()
    end)

    -- Follow's settings, in the job pair's file.
    local function follow_of(env)
        for _, file in pairs(env.files) do
            if file.follow then return file.follow end
        end
    end

    test('/sk follow toggles Follow; with a name, that leader is followed, spelled as the game does', function ()
        local f = follow_of(e)
        eq({ f.on, f.target }, { false, '' })
        eq(e.sk('/sk follow'), 'Follow on, but no leader yet: /sk follow <name>.')
        eq({ e.sk('/sk follow'), f.on }, { 'Follow off.', false })
        eq(e.sk('/sk follow b'), 'Following B past 5 yalms.')
        eq({ f.on, f.target }, { true, 'B' })
        eq(e.sk('/sk follow b'), 'Following B past 5 yalms.')  -- a name never toggles
        eq({ e.sk('/sk follow'), f.on, f.target }, { 'Follow off.', false, 'B' })
        eq(e.sk('/sk follow'), 'Following B past 5 yalms.')
        eq({ e.sk('/sk follow off'), e.sk('/sk follow off'), e.sk('/sk follow ON'), e.sk('/sk follow on') },
           { 'Follow off.', 'Follow off.', 'Following B past 5 yalms.', 'Following B past 5 yalms.' })
    end)

    test('/sk follow <name>: one off the Leader list is kept with a warning, never you; a leader named Off by name', function ()
        local f = follow_of(e)
        eq(e.sk('/sk follow me'), 'That\'s you: /sk follow <name> follows someone on the Leader list.')
        eq({ f.on, f.target }, { true, 'B' })  -- left as it was
        local away = 'Following Nobody past 5 yalms. | Nobody isn\'t on the Leader list now: followed once in your party '
            .. 'or alliance, or tracked (/sk track Nobody).'
        eq({ e.sk('/sk follow nOBODY'), f.on, f.target }, { away, true, 'Nobody' })  -- spelled as names are
        eq({ e.sk('/sk follow'), e.sk('/sk follow') }, { 'Follow off.', away })  -- turned on again, still away
        e.party = { { name = 'B' }, { name = 'Off', kind = 'alliance' }, { name = 'Out', kind = 'tracked' } }
        e.frame()
        eq({ e.sk('/sk follow off'), f.target }, { 'Following Off past 5 yalms.', 'Off' })
        eq({ e.sk('/sk follow OUT'), f.target }, { 'Following Out past 5 yalms.', 'Out' })
        e.party = { { name = 'B' } }
        e.frame()
        e.sk('/sk follow B')
    end)

    test('/sk tpreserve sets the TP waltzes leave, held to 0-3000; off is 0; none says what it is', function ()
        local h
        for _, file in pairs(e.files) do h = h or file.heal end
        eq({ e.sk('/sk tpreserve'), h.tp_reserve }, { 'TP reserve off.', 0 })
        eq({ e.sk('/sk tpreserve 1500'), h.tp_reserve }, { 'Waltzes leave 1500 TP.', 1500 })
        eq({ e.sk('/sk tpreserve'), h.tp_reserve }, { 'Waltzes leave 1500 TP.', 1500 })
        eq({ e.sk('/sk tpreserve 9999'), h.tp_reserve }, { 'Waltzes leave 3000 TP.', 3000 })
        eq({ e.sk('/sk tpreserve lots'), h.tp_reserve }, { '/sk tpreserve <0-3000|off>', 3000 })
        eq({ e.sk('/sk tpreserve OFF'), h.tp_reserve }, { 'TP reserve off.', 0 })
    end)

    test('/sk devotion <name> aims Devotion at that member, spelled as the game does; off at the lowest; never you', function ()
        local r
        for _, file in pairs(e.files) do r = r or file.recover end
        eq(r.target, '')
        eq({ e.sk('/sk devotion b'), r.target }, { 'Devotion only on B.', 'B' })
        eq({ e.sk('/sk devotion me'), r.target }, { 'That\'s you: Devotion goes on another member.', 'B' })
        local away = function (n)
            return ('Devotion only on %s. | %s isn\'t in your party now: Devotion goes on whoever is lowest until they '
                .. 'are.'):format(n, n)
        end
        eq({ e.sk('/sk devotion lATER'), r.target }, { away('Later'), 'Later' })  -- not here yet: kept, spelled as names are
        eq({ e.sk('/sk devotion OFF'), r.target }, { 'Devotion on whoever is lowest on MP.', '' })
        eq({ e.sk('/sk devotion'), r.target }, { 'Devotion on whoever is lowest on MP.', '' })
        e.party = { { name = 'B' }, { name = 'Zed', kind = 'alliance' }, { name = 'Out', kind = 'tracked' } }
        e.frame()
        eq({ e.sk('/sk devotion zed'), r.target }, { away('Zed'), 'Zed' })  -- another party's: Devotion can't reach them
        eq({ e.sk('/sk devotion OUT'), r.target }, { away('Out'), 'Out' })
        e.party = { { name = 'B' } }
        e.frame()
        e.sk('/sk devotion off')
    end)

    test('Follow goes on with automation stopped, mounted or in a safe zone too; never while you move', function ()
        e.party, e.queued = { { name = 'B', dist = 9 } }, {}
        e.frame()
        eq(e.queued, { '/follow <p1>' })
        e.over = { moving = true }
        e.frame(); e.frame()
        eq(e.queued, { '/follow <p1>' })
        e.over = { mounted = true }
        e.frame()
        eq(#e.queued, 2)
        e.over = { safe = true }
        e.frame(); e.frame()  -- the first inside the 1.1s throttle
        eq(#e.queued, 3)
        e.sk('/sk start')
        e.over = { mounted = true }
        e.frame(); e.frame()
        eq({ #e.queued, e.queued[4] }, { 4, '/follow <p1>' })  -- running, as well
        e.sk('/sk stop')
        e.sk('/sk follow off')
        e.frame(); e.frame()
        eq(#e.queued, 4)
        e.party, e.over = { { name = 'B' } }, {}
        e.frame()
    end)

    test('Stopped, Follow alone is sent, though a cure is due; started, the cure goes first', function ()
        local s = boot(false, true)
        s.party = { { name = 'B', hpp = 40, dist = 9 } }
        s.sk('/sk follow B')
        s.queued = {}
        s.frame(); s.frame(); s.frame()  -- the second inside the 1.1s throttle
        eq(s.queued, { '/follow <p1>', '/follow <p1>' })
        s.sk('/sk start')
        s.frame(); s.frame()
        eq(s.queued[3]:match('^/ma "Cur'), '/ma "Cur')
    end)

    test('Always load stopped, on by default: a load starts stopped, whatever was left', function ()
        local s = boot(false, nil, { running = true })
        eq({ s.out, s.sk('/sk toggle') }, { {}, 'Automation started.' })
        s.frame()
        eq(s.files.ui.running, true)  -- not kept while it's on: no file written for each start and stop
        s.sk('/sk stop')
        s.frame()
        eq(s.files.ui.running, true)
        s.files.ui.load_stopped = false  -- turned off: kept from then on
        s.frame()
        eq(s.files.ui.running, false)
    end)

    test('Always load stopped off: a load starts as automation was left, kept as it changes, by any way', function ()
        local s = boot(false, nil, { load_stopped = false, running = true })
        eq({ s.out, s.sk('/sk toggle') },
           { { 'Automation started, as it was left (Always load stopped is off).' }, 'Automation stopped.' })
        s.sk('/sk')
        s.frame()
        eq(s.files.ui.running, false)
        s.act.run(true)  -- the run icon
        s.frame()
        eq(s.files.ui.running, true)
        s.loading(true)
        s.frame()
        s.sk('/sk stop')  -- mid-zone
        s.frame()
        eq(s.files.ui.running, false)
        s.loading(false)
        s.frame()
        eq(boot(false, nil, { load_stopped = false }).sk('/sk toggle'), 'Automation started.')  -- left stopped: stopped
    end)

    test('After zone stop: off, a zone leaves automation running; on, it stops as the zone begins, said once', function ()
        local z = boot(false)
        z.sk('/sk start')
        z.loading(true); z.frame(); z.frame()
        z.loading(false); z.frame()
        eq(z.sk('/sk toggle'), 'Automation stopped.')  -- running through the zone
        z.files.ui.zone_stop = true
        z.sk('/sk start')
        z.out = {}
        z.loading(true); z.frame(); z.frame()
        eq(z.out, { 'Automation stopped: you zoned (After zone stop).' })
        z.loading(false); z.frame()
        eq(z.sk('/sk toggle'), 'Automation started.')  -- stopped after it
        z.sk('/sk stop')
        z.out = {}
        z.loading(true); z.frame()
        eq(z.out, {})  -- stopped already: nothing to say
        z.loading(false); z.frame()
        z.files.ui.load_stopped = false
        z.sk('/sk start')
        z.frame()
        eq(z.files.ui.running, true)
        z.loading(true); z.frame()
        eq(z.files.ui.running, false)  -- what the next load starts as
    end)

    test('After zone stop on, a login starts stopped, whatever was left; Sidekick loaded in a zone resumes', function ()
        local left = { load_stopped = false, running = true, zone_stop = true }
        local s = boot(false, nil, left, true)  -- a logout's stop reaches no file: running = true stays in it
        s.loading(false); s.frame()
        eq({ s.out, s.files.ui.running }, { {}, false })  -- the file put right
        eq(s.sk('/sk toggle'), 'Automation started.')
        eq(boot(false, nil, left).out, { 'Automation started, as it was left (Always load stopped is off).' })
        left.zone_stop = false
        local l = boot(false, nil, left, true)
        l.loading(false); l.frame()
        eq(l.out, { 'Automation started, as it was left (Always load stopped is off).' })
    end)

    test('a relog: Always load stopped off, as the character left it; After zone stop on, stopped; else as it is',
        function ()
        local s = boot(false)
        -- Logged out and in to a character whose ui file holds `ui` over the defaults: the library loads every file
        -- again, into new tables.
        local function relog(ui, typed)
            s.loading(true); s.frame()
            if typed then s.sk(typed) end
            local f = copy(s.files.ui)
            f.load_stopped, f.zone_stop, f.running = true, false, false
            for k, v in pairs(ui) do f[k] = v end
            s.files.ui, s.out = f, {}
            s.loading(false); s.frame()
            return s.out
        end
        s.sk('/sk start')
        eq({ relog({ load_stopped = false, running = false }), s.files.ui.running },
           { { 'Automation stopped, as it was left (Always load stopped is off).' }, false })
        eq({ relog({ running = true }), s.sk('/sk toggle') }, { {}, 'Automation started.' })  -- load_stopped on: as is
        eq(relog({ load_stopped = false, running = true }), {})  -- running already
        eq(relog({ zone_stop = true }), { 'Automation stopped: you zoned (After zone stop).' })  -- the login stops it
        s.sk('/sk start')
        eq({ relog({ load_stopped = false, running = true }, '/sk stop'), s.files.ui.running }, { {}, false })
    end)

    test('Always load stopped off: a /sk stop while you first load stands', function ()
        local s = boot(false, nil, { load_stopped = false, running = true }, true)
        eq(s.sk('/sk stop'), 'Automation stopped.')
        s.out = {}
        s.loading(false); s.frame()
        eq({ s.out, s.files.ui.running, s.sk('/sk toggle') }, { {}, false, 'Automation started.' })
    end)

    test('with ui/custom.lua, the first /sk says what changed, once', function ()
        local c = boot(true)
        local hint = '/sk shows Sidekick Settings now, /sk hud the HUD: a custom UI draws them for view.ui.settings '
            .. '(ui/README.md, Upgrading from 3.0.0).'
        eq({ c.sk('/sk'), c.frame().ui.settings }, { hint, true })
        eq({ c.sk('/sk'), c.sk('/sk') }, { '', '' })
        local t = boot({ files = { 'custom.lua', 'classic.lua' }, uis = { classic = { name = 'Classic' } }, picked = 'classic' })
        eq({ t.sk('/sk'), t.frame() and t.by }, { '', 'classic' })  -- a theme picked: no hint, ui/custom.lua or not
    end)

    -- ui/ with Sidekick's own files, a theme that names itself, one that failed to load and one that goes by its file's.
    local UI = { 'classic.lua', 'kit.lua', 'model.lua', 'window.lua', 'broken.lua', 'Mine.LUA' }
    local function themed(picked, uis, files)
        local all = { classic = { name = 'Classic' }, broken = 'ui/broken.lua:3: unexpected symbol' }
        for k, v in pairs(uis or {}) do all[k] = v end
        return boot({ files = files or UI, uis = all, picked = picked })
    end
    local SAVED = '. /sk theme lists them all.'
    -- The view's themes, Sidekick Settings opened for it (and closed after, a frame seeing them go): the one drawing, then
    -- each 'key name' ('!' after one that failed to load).
    local function shown(s)
        s.sk('/sk')
        local v = s.frame()
        s.sk('/sk')
        s.frame()
        local out = { v.themes.current }
        for _, it in ipairs(v.themes.list) do out[#out + 1] = it.key .. ' ' .. it.name .. (it.error and '!' or '') end
        return out
    end

    test('with no theme picked, ui/custom.lua draws, as before themes; else Standard', function ()
        local c = boot(true)
        c.sk('/sk')
        eq({ c.frame() ~= nil, c.by }, { true, 'custom' })
        local s = themed()
        s.sk('/sk')
        eq({ s.frame() ~= nil, s.by }, { true, 'window' })
    end)

    test('/sk theme lists Standard, then each theme in ui/ by name, but Sidekick\'s own files; the one drawing marked',
        function ()
        eq(themed().sk('/sk theme'), 'Themes: Standard (in use), broken (failed to load), Classic, Mine. '
            .. '/sk theme <name> switches every character on this PC.')
        eq(shown(themed('classic')), { 'classic', 'window Standard', 'broken broken!', 'classic Classic', 'Mine Mine' })
    end)

    test('/sk theme <name> draws with it at once, saved for every character: by its name or its file\'s, any case',
        function ()
        local s = themed()
        s.sk('/sk')
        eq({ s.sk('/sk theme CLASSIC'), s.frame() ~= nil, s.by, s.theme.picked },
           { 'Theme: Classic' .. SAVED, true, 'classic', 'classic' })
        eq({ s.sk('/sk theme "standard"'), s.frame() ~= nil, s.by, s.theme.picked },
           { 'Theme: Standard' .. SAVED, true, 'window', 'window' })
        eq({ s.sk('/sk theme MINE'), s.frame() ~= nil, s.by, s.theme.picked }, { 'Theme: Mine' .. SAVED, true, 'Mine', 'Mine' })
        eq({ s.sk('/sk theme broken'), s.theme.picked }, { 'Theme broken failed to load: ui/broken.lua:3: unexpected symbol', 'Mine' })
        eq({ s.sk('/sk theme Nope'), s.theme.picked }, { 'No theme "Nope" in Sidekick\'s ui folder. /sk theme lists them.', 'Mine' })
        s.loading(true)  -- needs no game: while you zone too
        eq({ s.sk('/sk theme classic'), s.theme.picked }, { 'Theme: Classic' .. SAVED, 'classic' })
    end)

    test('act.theme picks one as /sk theme does; one that failed to load isn\'t taken', function ()
        local s = themed()
        s.sk('/sk')
        s.frame()
        s.act.theme('classic')
        eq({ s.frame().themes.current, s.by, s.theme.picked }, { 'classic', 'classic', 'classic' })
        s.act.theme('broken')
        eq({ s.frame().themes.current, s.by, s.theme.writes }, { 'classic', 'classic', 1 })
    end)

    test('another session\'s pick is drawn here within a second; theme.txt unread, the theme stays', function ()
        local s = themed('window')
        s.sk('/sk')
        s.frame()
        s.sessions.Beta = alt('Beta', 2)
        s.theme.picked = 'classic'  -- written by another session
        s.frame()
        eq({ s.frame() ~= nil, s.by, s.out }, { true, 'classic', {} })
        s.theme.picked = nil  -- caught while it rewrites it
        s.frame()
        eq({ s.frame() ~= nil, s.by }, { true, 'classic' })
    end)

    test('theme.txt isn\'t read with no other session up to change it', function ()
        local s = themed('window')
        s.sk('/sk')
        s.frame()
        s.theme.picked = 'classic'
        s.frame()
        eq({ s.frame() ~= nil, s.by }, { true, 'window' })
        s.sessions.Beta = alt('Beta', 2)  -- one starts: its pick is taken up
        s.frame()
        eq({ s.frame() ~= nil, s.by }, { true, 'classic' })
    end)

    test('another session\'s pick of a theme that failed to load here is looked for again: fixed since, it draws',
        function ()
        local uis = { classic = { name = 'Classic' }, mine = 'ui/mine.lua:1: unexpected symbol' }
        local s = boot({ files = { 'classic.lua', 'mine.lua' }, uis = uis, picked = 'window' })
        s.sk('/sk')
        s.frame()
        uis.mine = { name = 'Mine' }  -- fixed, then picked in another session (its look in ui/ loaded it)
        s.sessions.Beta = alt('Beta', 2)
        s.theme.picked = 'mine'
        s.frame()
        eq({ s.frame() ~= nil, s.by, s.out }, { true, 'mine', {} })
    end)

    test('another session\'s pick of a theme added since this one loaded draws here; its load not run, chat says so',
        function ()
        local loads = {}
        local s = themed('window', { later = { load = function () loads[#loads + 1] = 'later' end } }, {})
        s.sk('/sk')
        s.frame()
        s.theme.files = { 'later.lua' }  -- added, then picked in another session
        s.sessions.Beta = alt('Beta', 2)
        s.theme.picked = 'later'
        s.frame()
        eq({ s.frame() ~= nil, s.by, loads, s.out },
           { true, 'later', {}, { 'later finishes setting up at the next load: /addon reload sidekick.' } })
    end)

    test('another theme\'s error says how to go back to Standard, the PC\'s pick being kept across loads', function ()
        local s = themed('classic', { classic = { name = 'Classic', render = function () error('boom', 0) end } })
        s.sk('/sk')
        s.frame()
        eq(s.out, { 'Window closed on an error in theme Classic (/sk hud or /sk opens it again, /sk theme standard goes '
            .. 'back to Standard): boom' })
    end)

    test('/sk theme while zoning: the view drawn from before the zone lists the theme now drawing', function ()
        local s = themed()
        s.sk('/sk')
        s.frame()
        s.loading(true)
        s.sk('/sk theme classic')
        local v = s.frame()
        eq({ s.by, v and v.themes.current }, { 'classic', 'classic' })
        s.loading(false)
    end)

    test('the theme picked draws from the load; one not in ui/, or failing to load, is said and Standard drawn', function ()
        local s = themed('classic')
        s.sk('/sk')
        eq({ s.out, s.frame() ~= nil, s.by }, { {}, true, 'classic' })
        local gone = themed('classic', nil, { 'window.lua' })
        gone.sk('/sk')
        eq({ gone.frame() ~= nil, gone.by }, { true, 'window' })
        eq(themed('classic', nil, { 'window.lua' }).out, { 'No theme "classic" in Sidekick\'s ui folder: using Standard.' })
        eq(themed('broken').out, { 'Theme broken failed to load, using Standard: ui/broken.lua:3: unexpected symbol' })
        eq(boot({ files = { 'custom.lua' }, uis = { custom = 'boom' } }).out, { 'Theme custom failed to load, using Standard: boom' })
    end)

    test('a theme added to ui/ is found when Sidekick Settings open; the one drawing stays listed once its file goes',
        function ()
        local s = themed(nil, { new = { name = 'New' } }, {})
        eq(shown(s), { 'window', 'window Standard' })
        s.theme.files = { 'new.lua' }
        eq(shown(s), { 'window', 'window Standard', 'new New' })
        s.sk('/sk theme new')
        s.theme.files = {}
        eq(s.sk('/sk theme'), 'Themes: Standard, New (in use). /sk theme <name> switches every character on this PC.')
        eq(shown(s), { 'new', 'window Standard', 'new New' })
    end)

    test('every theme\'s load runs at Ashita\'s load event, drawing or not; one found after says a reload finishes it',
        function ()
        local loads = {}
        local function loader(name) return { load = function () loads[#loads + 1] = name end } end
        local s = themed(nil, { fonts = loader('fonts'), later = loader('later'), bad = { load = function () error('no font', 0) end } },
            { 'fonts.lua', 'bad.lua' })
        eq({ loads, s.out }, { { 'fonts' }, { 'Theme bad failed at load: no font' } })
        s.theme.files = { 'fonts.lua', 'bad.lua', 'later.lua' }
        eq(s.sk('/sk theme later'), 'Theme: later' .. SAVED
            .. ' | later finishes setting up at the next load: /addon reload sidekick.')
        eq({ loads, s.sk('/sk theme fonts') }, { { 'fonts' }, 'Theme: fonts' .. SAVED })
    end)

    test('a pick theme.txt can\'t take still draws here, and says so; the file\'s theme isn\'t taken back', function ()
        local s = themed('window')
        s.theme.unwritable = true
        eq(s.sk('/sk theme classic'), 'The theme couldn\'t be saved: the other sessions and the next load won\'t have it.'
            .. ' | Theme: Classic' .. SAVED)
        s.sk('/sk')
        s.frame()
        eq({ s.frame() ~= nil, s.by, s.theme.picked }, { true, 'classic', 'window' })
    end)

    test('a job change\'s abilities, listed once the server\'s ability list comes after the job', function ()
        local s = boot(false)
        local p, has = s.player, { [757] = true }  -- Afflatus Solace, WHM's
        p.HasAbility = function (_, id) return has[id] == true end
        s.packet(0x0AC)  -- WHM's list, as at login
        s.sk('/sk')
        s.frame()
        local v = s.frame()
        eq({ mentions(v, 'Afflatus Solace'), mentions(v, 'Berserk') }, { true, false })
        p.GetMainJob = function () return 1 end  -- WAR: the client still lists WHM's abilities
        v = s.frame()
        eq({ mentions(v, 'Afflatus Solace'), mentions(v, 'Berserk') }, { true, false })
        has = { [543] = true }  -- then the server's list: Berserk
        s.packet(0x0AC)
        v = s.frame()
        eq({ mentions(v, 'Afflatus Solace'), mentions(v, 'Berserk') }, { false, true })
    end)

    -- Issue #112: on a Japanese client every name goes in English while Japanese client is off.
    local TURN_ON = 'This game client is in Japanese, but Japanese client is off in Sidekick Settings: commands go out '
        .. 'in English, which the client won\'t take. Turn it on there.'

    test('a client that reads in Japanese, Japanese client off: told to turn it on, once a session', function ()
        local s = boot(false)
        eq(s.out, {})  -- an English client: nothing said
        require('core.resources').load().japanese = true
        s.frame()
        eq(s.out, { TURN_ON })
        s.out = {}
        s.frame()
        s.frame()
        eq(s.out, {})
    end)

    test('a client that reads in Japanese, Japanese client on: nothing said', function ()
        local s = boot(false, nil, { japanese = true })
        require('core.resources').load().japanese = true
        s.out = {}
        s.frame()
        eq(s.out, {})
    end)

    -- Issue #123: the job pair's file and the job line by the jobs' English abbreviations, whatever Ashita's language.
    -- `looked`: the files looked for to move to the English name (core/settings.lua's carry_over), none of them there.
    local looked
    local function on_japanese_client(body)
        japanese_client, looked = true, {}
        local real_open = io.open
        rawset(io, 'open', function (path, mode)
            if path:find('C:/nowhere/config', 1, true) == 1 then looked[#looked + 1] = path; return nil end
            return real_open(path, mode)
        end)
        local done, why = pcall(body)
        japanese_client, no_english = false, false
        rawset(io, 'open', real_open)
        if not done then error(why, 0) end
    end

    test('a client in Japanese: the job pair\'s file is WHM_BLM, and the job line WHM 75 / BLM 37', function ()
        on_japanese_client(function ()
            local s = boot(false)
            eq({ s.files.WHM_BLM ~= nil, s.files['\148\146_\141\149'] }, { true, nil })
            eq(looked, { 'C:/nowhere/config\\\148\146_\141\149.lua' })  -- 白_黒.lua, the file's old name
            s.sk('/sk hud')
            eq(s.frame().job, 'WHM 75 / BLM 37')
            s.over = { zone = 230 }  -- for /sk state's line
            s.frame()
            eq(s.sk('/sk state'):sub(1, 11), 'WHM75/BLM37')
            eq(s.sk('/sk profile'):sub(1, 20), 'Profiles for WHM_BLM')
        end)
    end)

    test('a client in Japanese, Japanese client on: the job line in Japanese, in chat too', function ()
        on_japanese_client(function ()
            local s = boot(false, nil, { japanese = true })
            s.sk('/sk hud')
            eq(s.frame().job, '白75/黒37')
            s.over = { zone = 230 }  -- for /sk state's line
            s.frame()
            eq(s.sk('/sk state'):sub(1, 9), '\148\14675/\141\14937')  -- 白75/黒37, in Shift-JIS as chat takes it
            eq(s.sk('/sk profile'):sub(1, 5), '\148\146_\141\149')  -- 白_黒のプロファイル
        end)
    end)

    test('a client in Japanese with no English abbreviations: the job pair\'s file by Ashita\'s, nothing moved',
         function ()
        on_japanese_client(function ()
            no_english = true
            local s = boot(false)
            eq({ s.files['\148\146_\141\149'] ~= nil, looked }, { true, {} })
        end)
    end)
end)

-- Queue my commands (core/hold.lua), through Sidekick.lua: the command event, the HUD's view and tick.
local ok2, err2 = pcall(function ()
    local boot_default = boot
    -- Off by default: on here, unless a test gives its own `ui`.
    local function boot(custom, spells, ui) return boot_default(custom, spells, ui or { queue_commands = true }) end
    local PROVOKE = '/ja "Provoke" <t>'
    local function queued(e, command)
        local n = 0
        for _, c in ipairs(e.queued) do if c == command then n = n + 1 end end
        return n
    end

    test('stopped, your commands go straight to the game', function ()
        local e = boot(false)
        e.over = { casting = true }
        e.frame()
        eq({ e.command(PROVOKE).blocked, e.out }, { nil, {} })
    end)

    test('running and casting, your ability is queued, shown on the HUD, and sent first once the cast lands', function ()
        local e = boot(false)
        e.sk('/sk hud')
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        local ev = e.command(PROVOKE)
        eq({ ev.blocked, e.out }, { true, { 'Queued until Sidekick is free: ' .. PROVOKE } })
        local v = e.frame()
        eq({ v.held.text, v.held.command, v.held.left }, { 'Provoke', PROVOKE, 9 })
        eq(queued(e, PROVOKE), 0)
        e.over = {}  -- the cast lands
        v = e.frame()
        eq({ queued(e, PROVOKE), v.held }, { 1, nil })
        eq(e.command(PROVOKE).blocked, nil)  -- it comes back through the command event: Sidekick's own, it passes
        eq(e.queued[#e.queued], PROVOKE)  -- nothing of Sidekick's went in the same tick
    end)

    test('a newer command replaces the queued one, and says so', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE)
        local ev = e.command('/ma "Cure" <me>')
        eq({ ev.blocked, e.out }, { true, { 'Queued in place of ' .. PROVOKE .. ': /ma "Cure" <me>' } })
        ev = e.command('/ma "Cure" <me>')
        eq({ ev.blocked, e.out }, { true, {} })  -- pressed again: still queued, nothing new said
        e.over = {}
        e.frame()
        eq({ queued(e, PROVOKE), queued(e, '/ma "Cure" <me>') }, { 0, 1 })
    end)

    test('Sidekick free, your command goes now, untouched', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.frame()
        e.frame()
        eq({ e.command(PROVOKE).blocked, e.out }, { nil, {} })
    end)

    test('Sidekick free, your command goes now, and Sidekick waits its usual gap after it', function ()
        local e = boot(false, true)
        e.sk('/sk start')
        e.frame()
        e.frame()
        local n = #e.queued
        eq({ e.command(PROVOKE).blocked, e.out }, { nil, {} })
        e.party = { { name = 'B', hpp = 40 } }
        e.frame()  -- a second on: still in its gap
        eq(#e.queued, n)
        e.frame()
        eq(#e.queued, n + 1)  -- then its heal
    end)

    test('a held ability whose recast is all but up (its first read of 0): Sidekick waits for it, not acting first',
        function ()
        local e = boot(false, true)
        e.party = { { name = 'B', hpp = 40 } }
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command('/ma "Dia" <t>')
        local n = #e.queued
        e.over = { recast = function (a) return a.name == 'Dia' and 0.5 or 0 end }  -- the cast lands
        e.frame()
        eq(#e.queued, n)  -- nothing of Sidekick's ahead of it
        e.over = {}
        e.frame()
        eq(e.queued[n + 1], '/ma "Dia" <t>')
    end)

    test('a queued /pet command never reads the recast of a spell of the same name', function ()
        local e = boot(false, true)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command('/pet "Dia" <t>')
        e.over = { recast = function (a) return a.name == 'Dia' and 8 or 0 end }  -- the spell Dia's, on recast
        e.frame()
        eq(queued(e, '/pet "Dia" <t>'), 1)
    end)

    test('a command queued by its Japanese name (a Japanese client\'s macro) waits out its recast too', function ()
        local e = boot(false, true)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        local dia = '/ma "\131f\131B\131A" <t>'  -- ディア, in Shift-JIS as the client sends it (tests/data/spells.lua)
        e.command(dia)
        e.over = { recast = function (a) return a.name == 'Dia' and 8 or 0 end }  -- the cast lands, Dia on recast
        e.frame()
        eq(queued(e, dia), 0)
        e.over = {}
        e.frame()
        eq(queued(e, dia), 1)
    end)

    test('a line an earlier addon already took is left to it: not queued, so not run twice', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE, true)
        eq(e.out, {})
        e.over = {}
        e.frame()
        eq(queued(e, PROVOKE), 0)
    end)

    test('while zoning, the view drawn has nothing queued: it was dropped as the zone began', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.sk('/sk')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE)
        eq(e.frame().held.text, 'Provoke')
        e.loading(true)
        e.out = {}
        local v = e.frame()
        eq({ v.held, e.out }, { nil, { 'Queued command dropped: you zoned.' } })
    end)

    test('a queued command is dropped when automation stops, and past its wait', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE)
        e.sk('/sk stop')
        e.out = {}
        e.over = {}
        e.frame()
        eq({ e.out, queued(e, PROVOKE) }, { { 'Queued command dropped: automation stopped.' }, 0 })
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE)
        e.out = {}
        for _ = 1, 11 do e.frame() end  -- each frame a second on: casting past the wait
        eq({ e.out, queued(e, PROVOKE) }, { { 'Queued command dropped, not sent within 10 s: ' .. PROVOKE }, 0 })
    end)

    test('a queued command is dropped when Queue my commands is turned off, not sent once the cast lands', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.sk('/sk')
        e.over = { casting = true }
        e.frame()
        e.command(PROVOKE)
        eq(e.frame().held.text, 'Provoke')
        e.act.set('ui.queue_commands', false)
        e.out = {}
        local v = e.frame()
        eq({ v.held, e.out }, { nil, { 'Queued command dropped: Queue my commands turned off.' } })
        e.over = {}
        for _ = 1, 5 do e.frame() end  -- the cast has landed, past Sidekick's gap
        eq(queued(e, PROVOKE), 0)
    end)

    test('/up goes to its addon, not queued; the /ma that addon sends is queued like yours', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        eq({ e.command('/up fire').blocked, e.out }, { nil, {} })
        eq({ e.command('/ma "Fire IV" <t>').blocked, e.out }, { true, { 'Queued until Sidekick is free: /ma "Fire IV" <t>' } })
    end)

    test('a command with a sub-target goes straight to the game, Sidekick busy: its cursor opens now', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.over = { casting = true }
        e.frame()
        eq({ e.command('/ma "Cure" <stpc>').blocked, e.out }, { nil, {} })
    end)

    test('a double-tap of the command of yours that just went goes to the game, not queued to run twice', function ()
        local e = boot(false, true)
        e.sk('/sk start')
        e.frame()
        e.frame()
        local HASTE = '/ma "Haste" <me>'
        eq(e.command(PROVOKE).blocked, nil)  -- Sidekick free: it goes
        eq({ e.command(PROVOKE).blocked, e.out }, { nil, {} })  -- pressed again in its gap: the game turns it down
        eq(e.command(HASTE).blocked, true)  -- another of yours waits its turn
        eq(e.command(PROVOKE).blocked, nil)  -- Provoke again, still a double-tap: Haste stays queued
        e.party = { { name = 'B', hpp = 40 } }
        e.frame()  -- in the gap
        e.frame()
        local n = #e.queued
        eq(e.queued[n], HASTE)  -- released
        eq(e.command(HASTE).blocked, nil)  -- its own coming back through the event
        eq(e.command(HASTE).blocked, nil)  -- and you pressing it again: a double-tap
        e.frame()
        e.frame()
        eq(#e.queued, n + 1)  -- Sidekick's heal, after its gap
        eq(e.command(HASTE).blocked, true)  -- something went since: yours is queued again
    end)

    -- 0x0DF for B: their HP% (at 0x16).
    local function vitals(hpp) return ('\0'):rep(4) .. '\101\0\0\0' .. ('\0'):rep(14) .. string.char(hpp) .. ('\0'):rep(17) end

    test('a real HP drop has the game read on the next frame, and answered; one a quarter second at most', function ()
        local e = boot(false, true)
        e.packet(0x0DF, vitals(100))
        e.frame()
        local n = e.reads
        e.packet(0x0DF, vitals(40))
        e.frame(0.02)
        eq(e.reads, n)  -- automation stopped: the usual read will do
        e.sk('/sk start')
        e.frame()
        e.packet(0x0DF, vitals(100))
        e.frame()
        n = e.reads
        e.frame(0.02)
        eq({ e.reads, #e.queued }, { n, 0 })  -- no news
        e.packet(0x0DF, vitals(98))
        e.frame(0.02)
        eq(e.reads, n)  -- a scratch
        e.party = { { name = 'B', hpp = 40 } }
        e.packet(0x0DF, vitals(40))
        e.frame(0.02)
        eq({ e.reads, #e.queued }, { n + 1, 1 })  -- healed at once
    end)

    -- A party status list (0x076) nothing sent before.
    local lists = 0
    local function news(e)
        lists = lists + 1
        e.packet(0x076, '\118\0\0\0' .. lists)
    end
    -- How many reads news brings on the next frame, long after the last early one and under 0.1s after the last read.
    local function early(e)
        e.frame(0.3)
        local n = e.reads
        news(e)
        e.frame(0.02)
        return e.reads - n
    end

    test('news brings no early read while nothing could be sent: stopped, casting, the gap after an action, a town', function ()
        local e = boot(false, true)
        eq(early(e), 0)
        e.sk('/sk start')
        e.frame()
        eq(early(e), 1)
        e.over = { safe = true }
        eq(early(e), 0)
        e.over = {}
        eq(early(e), 1)
        e.party = { { name = 'B', hpp = 40 } }
        e.frame()
        eq({ #e.queued, early(e) }, { 1, 0 })  -- healed: Sidekick's own gap
        e.party = { { name = 'B' } }
        e.frame()
        e.frame()
        eq(early(e), 1)
        local packets = require('core.packets')
        local casting, last_finish = packets.casting, packets.last_finish
        packets.casting = function () return true end
        eq(early(e), 0)
        packets.casting = casting
        packets.last_finish = function () return os.clock(), true end  -- a spell just done
        eq(early(e), 0)
        packets.last_finish = last_finish
        eq(early(e), 1)
    end)

    test('heavy traffic adds at most 4 reads a second', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.frame()
        local n = e.reads
        for _ = 1, 200 do  -- 2 seconds at 100 frames a second, news in every one
            news(e)
            e.frame(0.01)
        end
        eq({ e.reads - n >= 22, e.reads - n <= 24 }, { true, true }, ('%d reads'):format(e.reads - n))
    end)

    test('a command\'s own read isn\'t early, and leaves the news for the frame, which acts on it', function ()
        local e = boot(false)
        e.sk('/sk start')
        e.frame()
        e.frame(0.05)
        local n = e.reads
        news(e)
        e.sk('/sk plan')
        eq(e.reads, n)
        e.frame(0.01)
        eq(e.reads, n + 1)
        e.frame()
        n = e.reads
        news(e)
        e.wait(0.2)
        e.sk('/sk plan')  -- the usual read, due by now
        eq(e.reads, n + 1)
        e.frame(0.01)
        eq(e.reads, n + 2)
    end)

    test('Queue my commands off (the default, an older ui file\'s hold_commands on or not), your commands go straight '
        .. 'to the game while it runs too', function ()
        for _, ui in ipairs({ {}, { hold_commands = true }, { queue_commands = false } }) do
            local e = boot(false, nil, ui)
            e.sk('/sk start')
            e.over = { casting = true }
            e.frame()
            eq({ e.command(PROVOKE).blocked, e.out }, { nil, {} })
        end
    end)
end)
restore()
if not ok then error(err, 0) end
if not ok2 then error(err2, 0) end
