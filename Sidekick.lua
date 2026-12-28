--[[
Sidekick - Support Job Automation Framework (v3)
Copyright (c) 2026 Seekey
https://github.com/seekey13/Sidekick

This addon is designed for Ashita v4 and the CatsEyeXI private server.

This program is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version. It is
distributed WITHOUT ANY WARRANTY; see LICENSE for the details.
SPDX-License-Identifier: GPL-3.0-or-later
]]--

addon.name    = 'Sidekick'
addon.author  = 'Seekey'
addon.version = '3.2.2'
addon.desc    = 'Support Job Automation Framework'
addon.link    = 'https://github.com/seekey13/Sidekick'

require('common')
local chat = require('chat')
local afk = require('core.afk')
local can = require('core.can')
local catalog = require('core.catalog')
local engine = require('core.engine')
local follow = require('behaviors.follow')
local game = require('core.game')
local hold = require('core.hold')
local knowledge = require('core.knowledge')
local lang = require('core.lang')
local observed = require('core.observed')
local packets = require('core.packets')
local profiles = require('core.profiles')
local resources = require('core.resources')
local settings = require('core.settings')
local share = require('core.share')
local themes = require('core.themes')
local timing = require('core.timing')
local tracked = require('core.tracked')
local util = require('core.util')
local imgui = require('imgui')
local blu = require('jobs.blu')
local brd = require('jobs.brd')
local cor = require('jobs.cor')
local effects = require('core.status')
local model = require('ui.model')

local cfg, cfg_pair    -- settings for the current job pair

-- Whether chat is in Japanese: the client is (Shift-JIS, whatever the window can draw).
local function japanese() return cfg ~= nil and cfg.ui.japanese == true end
-- A client that reads in Japanese with Japanese client off told to turn it on, once a session (issue #112).
local warned_japanese = false

-- A line in chat in `style` (chat.message, chat.error, chat.warning), in the client's language.
local function say(style, fmt, ...)
    print(chat.header(addon.name) .. style(lang.chat(japanese(), fmt, ...)))
end
local function printf(fmt, ...) say(chat.message, fmt, ...) end

-- A word, a sentence built in English or an action's name (`a`, a catalog record, or a name alone), for a chat
-- line: in the client's language.
local function word(s) return lang.t(s, japanese()) end
local function sentence(s) return lang.why(s, japanese()) end
local function named(a)
    if type(a) == 'table' then return lang.name(a.name, a.jp or false, japanese()) end
    return lang.name(a, nil, japanese())
end

-- A job's abbreviation in English (WHM), whatever the client's language (issue #123): the job pair's settings file
-- goes by it (WHM_BLM.lua), and the UI finds a job's name by it. 'none' for no job. With no English, Ashita's own: the
-- old file's name (old_pair) is then the same, so nothing is moved.
local function abbr(job)
    if job <= 0 then return 'none' end
    local rm = AshitaCore:GetResourceManager()
    return rm:GetString('jobs.names_abbr', job, 2) or rm:GetString('jobs.names_abbr', job) or 'none'  -- 2: English
end
-- The job pair's settings file as Sidekick named it before issue #123: by the abbreviations in Ashita's language, on a
-- Japanese client 白_黒 for WHM_BLM. core/settings.lua moves that file to the English name.
local function old_pair(main, sub)
    local rm = AshitaCore:GetResourceManager()
    local function old(job) return job > 0 and rm:GetString('jobs.names_abbr', job) or 'none' end
    return old(main) .. '_' .. old(sub)
end
-- A job for a chat line: in the client's language (白 for WHM with Japanese client on).
local function job_word(job) return lang.job(abbr(job), japanese()) end
-- The job pair for a chat line: WHM_BLM, or 白_黒 with Japanese client on.
local function pair_word() return (cfg_pair:gsub('[^_]+', function (j) return lang.job(j, japanese()) end)) end

-- The catalog for the character as it is right now, rebuilt when job, level, job
-- points spent (spells past 99), the blue magic set changes, or the server's spell
-- or ability list arrives (a job change's abilities may trail the job: core/packets.lua),
-- or on demand.
local cat = { key = nil, list = {}, by_spell = {}, removers = {} }
-- The blue magic set not known yet: said once, and only when loaded in game
-- (on login the zone-in 0x044 may come a moment after the job level).
local said_unset = AshitaCore:GetMemoryManager():GetPlayer():GetMainJobLevel() == 0
local function current_catalog(force)
    local p = AshitaCore:GetMemoryManager():GetPlayer()
    local jp = p:GetJobPointsSpent(p:GetMainJob())
    local key = ('%d/%d/%d/%d/%d/%d/%d'):format(p:GetMainJob(), p:GetMainJobLevel(), p:GetSubJob(), p:GetSubJobLevel(),
                                            jp, blu.version(), packets.lists())
    if force or key ~= cat.key then
        cat.key, cat.by_spell, cat.removers = key, {}, {}
        local blue = p:GetMainJob() == blu.JOB or p:GetSubJob() == blu.JOB
        if blue and not blu.set() and not said_unset then
            said_unset = true
            printf('No blue magic until the server sends your set spells: it does when you zone or change one.')
        end
        local res = resources.load()
        cat.list = catalog.build(res, {
            main = p:GetMainJob(), main_lv = p:GetMainJobLevel(),
            sub = p:GetSubJob(), sub_lv = p:GetSubJobLevel(), jp_spent = jp,
            has_spell = function (id) return p:HasSpell(id) end,
            has_ability = function (id) return p:HasAbility(id) end,
            set_spells = blu.set() or {},  -- none until the server says (jobs/blu.lua)
        }, knowledge)
        -- Names in Japanese by their English one, for chat with the window closed too (the view learns them as well).
        lang.learn(cat.list, res.spells, res.abilities, res.statuses)
        for _, a in ipairs(cat.list) do
            if a.kind == 'ma' then cat.by_spell[a.id] = a end
            if (a.role == 'remove' or a.role == 'pet_remove') and a.removes and a.kind ~= 'item' then
                cat.removers[observed.key(a)] = a
            end
        end
    end
    return cat.list
end

local mem = {}         -- the engine's memory between ticks

-- What the window shows and toggles besides the settings.
local status = {
    running = false,  -- automation on (/sk start); resumed on load only with Always load stopped off (cfg.ui)
    open = nil,       -- the HUD shown (/sk hud); from cfg.ui.open at the first settings load
    settings = false, -- Sidekick Settings shown (/sk); never reopened on load
    failed = nil,     -- the UI raised an error: not drawn, the widget either, until /sk, /sk hud, /sk alt or /sk widget
    log = false,      -- /sk log prints each action to chat; off unless debugging
    intent = nil,     -- the latest decision as a sent-style entry, or nil and...
    why = nil,        -- ...why nothing (a gate, 'nothing to do', 'waiting for a cure')
    sent = {},        -- the last 10 sends, newest first: { at, command, english, action, kind, target, behavior, why }
    sessions = {},    -- the other Sidekick sessions on this PC (core/share.lua), by name...
    watching = {},    -- ...those whose Sidekick Settings are shown here (a cog, /sk alt): { [name] = true }...
    views = {},       -- ...and the views they published for it
    restart = nil,    -- automation just started: AFK sleep starts over (core/afk.lua)
    themes = nil,     -- the themes in ui/ and the one drawing (core/themes.lua's shown): view.themes
}
local SENT_KEPT = 10

-- Packets feed the cast lock and the trusts' statuses; they need to know who you
-- are, who is tracked, and how long a spell's buff lasts.
-- Every spell's base duration, whoever casts it, and which are songs (core/catalog.lua), made the first time asked.
local durations, songs
local function base()
    if not durations then durations, songs = catalog.durations(resources.load(), knowledge) end
end
local packet_ctx = {
    tracks = {}, timed = {},
    duration = function (spell_id)
        local a = cat.by_spell[spell_id]
        return a and a.duration
    end,
    known = function (spell_id)  -- any spell's, whoever casts it: where yours (duration) has none
        base()
        return durations[spell_id]
    end,
    song = function (spell_id)  -- whoever sings it: two of a kind from two bards both stand
        base()
        return songs[spell_id] == true
    end,
    cast_time = function (spell_id)  -- any spell's, yours to automate or not: before Fast Cast
        local s = resources.load().spells[spell_id]
        return s and s.cast and s.cast / 4
    end,
    spell = function (spell_id)  -- for the job modules: your songs are stamped on who they land on (jobs/brd.lua)
        return cat.by_spell[spell_id]
    end,
    removes = function (key)  -- your removers, cleared on their landing
        local a = cat.removers[key]
        if a then return a.removes, a.shared == true end  -- Esuna's (core/knowledge.lua: `shared`)
    end,
    missing = game.missing,  -- HP missing as a heal lands: a top-up since the send caps it
}

-- Latest game snapshot, at most 10 a second, but for one read early on news (below): plenty for a 1.1s action
-- throttle. Returns it and whether it was just read.
local snap = { loading = true, now = 0, tracks = {} }
-- What a load (the first, or a relog's) asks of automation besides the file: `zoned_in`, the game was read loading
-- since Sidekick loaded (you came in by a login or a zone, which After zone stop stops); `stopped_early`, /sk stop was
-- said while loading, which the load doesn't undo.
local zoned_in, stopped_early = false, false

-- After zone stop: automation stopped, and said, when it was running.
local function stop_for_zone()
    if not status.running then return end
    status.running = false
    printf('Automation stopped: you zoned (After zone stop).')
end

-- News in the packets (core/packets.lua: a status, a real drop in HP) has the game read on the next frame rather than
-- up to 0.1s later: only while automation runs and the server would take a command, as nothing can answer it before
-- (nor in a town, an event or AFK sleep), and at most every EARLY_EVERY seconds, so heavy traffic adds 4 reads a second
-- at most. News within that of the last early read waits for the usual one, which comes 0.1s after any read: the longest
-- wait is what it was.
local EARLY_EVERY = 0.25
local early_at, news_read = -math.huge, 0
local function early(now)
    if packets.news() == news_read or not status.running or now - early_at < EARLY_EVERY then return false end
    if snap.safe or snap.afk then return false end
    if packets.casting(now) then return false end
    local finished, finish_wait = packets.last_finish()
    return engine.ready({ now = now, finished = finished, finish_wait = finish_wait }, mem)
end

-- `drawing`: asked for by the frame, which acts on a fresh read. A command's own read leaves the news for the frame.
local function refresh(now, drawing)
    if now - snap.now < 0.1 and not snap.loading then
        if not (drawing and early(now)) then return snap, false end
        early_at = now
    end
    if drawing then news_read = packets.news() end
    local was_loading = snap.loading
    snap = game.read(now, not status.running or mem.afk and mem.afk.asleep)
    zoned_in = zoned_in or snap.loading
    -- After zone stop: a zone (a logout too) stops automation as it begins. A logout's stop reaches no file (the
    -- settings library has already moved to the next character's), so the login stops it too (zoned_in).
    if snap.loading and not was_loading and cfg and cfg.ui.zone_stop == true then stop_for_zone() end
    if not snap.loading then
        current_catalog()
        packet_ctx.me, packet_ctx.pet, packet_ctx.tracks = snap.me.sid, snap.pet and snap.pet.sid, snap.tracks
        packet_ctx.timed = snap.timed or {}
        packet_ctx.buffs, packet_ctx.slots = snap.me.buffs, brd.slots(snap)
        local pair = abbr(snap.main) .. '_' .. abbr(snap.sub)
        if pair ~= cfg_pair then brd.clear() end  -- your songs go with the job
        local relog = settings.switched()  -- logged out and in: the library has loaded every file afresh
        if pair ~= cfg_pair or relog then
            cfg, cfg_pair, mem = settings.load(pair, old_pair(snap.main, snap.sub)), pair, {}
        end
        -- The first settings load: the HUD as it was left. It stays as it is across a job change and a relog; only
        -- /sk hud and its close button move it.
        local first = status.open == nil
        if first then status.open = cfg.ui.open end
        -- The first load and a relog: automation stopped if you came in by a zone with After zone stop on, else as this
        -- character left it with Always load stopped off. A job change leaves it as it is.
        if first or relog then
            if zoned_in and cfg.ui.zone_stop == true then
                stop_for_zone()
            elseif cfg.ui.load_stopped == false and not stopped_early and status.running ~= (cfg.ui.running == true) then
                status.running = cfg.ui.running == true
                printf('Automation %s, as it was left (Always load stopped is off).',
                    word(status.running and 'started' or 'stopped'))
            end
        end
        stopped_early = false
        -- Japanese client off on a client that reads in Japanese: every name goes in English, which it won't take.
        -- It stays opt-in (the masterplan's Japanese), so it's said, not switched.
        if not warned_japanese and not japanese() and resources.load().japanese then
            warned_japanese = true
            say(chat.warning, 'This game client is in Japanese, but Japanese client is off in Sidekick Settings: '
                .. 'commands go out in English, which the client won\'t take. Turn it on there.')
        end
        -- AFK sleep counts only while running, and starts over on a start or a job change.
        if status.restart then mem.afk, status.restart = nil, nil end
        if status.running then
            mem.afk = mem.afk or {}
            local said
            snap.afk, said = afk.update(snap, cfg, mem.afk)
            snap.afk_in = afk.left(snap, cfg, mem.afk)
            if said then printf('%s', sentence(said)) end
        else
            mem.afk = nil
        end
    end
    return snap, true
end

local function entry(intent, g)
    local command, english = engine.command(intent, cfg, g)
    return { at = g.now, command = command, english = english, action = intent.action.name, jp = intent.action.jp,
             kind = intent.action.kind, target = intent.target and intent.target.name, behavior = intent.behavior,
             why = intent.why }
end

-- Names a Japanese client was sent in English (no Japanese one in the DAT), each
-- warned about once a session, as v2: the client won't take them.
local warned_english = {}

-- Each new Phantom Roll total, its die and a Bust, printed while the log is on
-- (as v2, lucky and 11 called out).
local rolled_at
local function say_roll(g)
    local r = g.roll
    if not r or r.at == rolled_at then return end
    rolled_at = r.at
    for _, a in ipairs(status.log and cat.list or {}) do
        if a.id == r.id and a.lucky then
            if r.bust then printf('%s: Bust', named(a)); return end
            local called = r.total == a.lucky and ': lucky!' or r.total == 11 and ': 11!' or r.total == a.unlucky and ': unlucky'
            printf('%s: %d (total %d)%s', named(a), r.die or 0, r.total, called and word(called) or '')
        end
    end
end

-- The catalog's kinds a queued command's kind may name (/pet's are the catalog's 'pet'): a /pet "Stone II" isn't the
-- spell's. None for a weapon skill or a ranged attack: no recast is read for them.
local HELD_KINDS = { ja = { ja = true, pet = true }, ma = { ma = true }, item = { item = true } }

-- The catalog's action named `name` (any case) of `kind`, for a queued command's recast: by its English name or its
-- Japanese one (a Japanese client's macro, in the DAT's encoding). nil for one Sidekick doesn't know.
local function held_action(name, kind)
    local kinds = HELD_KINDS[kind]
    if not kinds then return nil end
    name = name:lower()
    for _, a in ipairs(cat.list) do
        if kinds[a.kind] and (a.name:lower() == name or (a.jp or '') ~= '' and a.jp:lower() == name) then return a end
    end
end

-- A command of yours queued while Sidekick was busy (core/hold.lua) goes first, once the server will take it: true
-- when it went, or when its ability is all but ready (hold.SOON), so Sidekick doesn't act ahead of it. One past its
-- wait is dropped meanwhile; one whose ability is on recast for longer waits, Sidekick acting till then.
local function send_held(g)
    if not hold.held() then return false end
    local said = hold.expire(g.now)
    if said then printf(unpack(said)) end
    if not hold.held() or g.casting or not engine.ready(g, mem) then return false end
    local h = hold.peek(g.now)
    local command, wait
    command, said, wait = hold.take(g, held_action)
    if said then printf(unpack(said)) end
    if not command then return wait ~= nil and wait <= hold.SOON end
    hold.mine(command, g.now)
    AshitaCore:GetChatManager():QueueCommand(0, command)
    mem.sent_at = g.now
    hold.went(command, g.now)
    table.insert(status.sent, 1, { at = g.now, command = command, action = h.name ~= '' and h.name or command,
                                   kind = h.kind, behavior = 'queued', why = 'your command' })
    status.sent[SENT_KEPT + 1] = nil
    if status.log then printf('%s  (%s)', command, word('your queued command')) end
    return true
end

-- Decide on each fresh snapshot: to act when running and the server will take a
-- command, and while the HUD, Sidekick Settings or the widget is up, to show what it would do. While automation is
-- stopped only a commanded roll (/sk "Bolter's Roll") is sent, and Follow, decided alone (engine.free). A decision
-- that isn't sent changes nothing (revive marks a raise only through intent.sent).
local function tick(g)
    local queuing = cfg and cfg.ui.queue_commands == true
    if hold.held() and (g.loading or not status.running or not queuing) then
        hold.clear()
        printf('Queued command dropped: %s.', word(g.loading and 'you zoned'
            or not status.running and 'automation stopped' or 'Queue my commands turned off'))
    end
    if g.loading then return end
    say_roll(g)
    -- A status cancelled mid-cast (Utsusemi's last shadow, jobs/nin.lua; Pianissimo
    -- under an area song, jobs/brd.lua): packet 0x0F1, as the Debuff addon sends.
    local off = engine.cancel(g, mem)
    if off then
        AshitaCore:GetPacketManager():AddOutgoingPacket(0xF1, { 0xF1, 0x04, 0x00, 0x00, off % 256, math.floor(off / 256), 0x00, 0x00 })
    end
    if send_held(g) then return end
    local act = (status.running or cor.pending(mem) or cfg.follow.on) and engine.ready(g, mem)
    if not (act or status.open or status.settings or cfg.ui.widget) then return end
    local intent, why = engine.decide(g, cat.list, cfg, mem)
    status.intent, status.why = intent and entry(intent, g), why
    local gather = status.running and engine.gather(g, cfg, mem)
    if gather then AshitaCore:GetChatManager():QueueCommand(1, gather) end
    if not act then return end
    local e = status.intent
    if not status.running and not (intent and intent.once) then
        intent = engine.free(g, cat.list, cfg, mem)
        e = intent and entry(intent, g)
    end
    if not intent then return end
    hold.mine(e.command, g.now)  -- Sidekick's own: it comes back through the command event, and passes
    AshitaCore:GetChatManager():QueueCommand(0, e.command)
    if e.english and not warned_english[e.action] then
        warned_english[e.action] = true
        say(chat.warning, 'No Japanese name for "%s": sent in English, which the Japanese client won\'t take.', e.action)
    end
    engine.sent(intent, g, mem)
    game.sent(intent.action)
    table.insert(status.sent, 1, e)
    status.sent[SENT_KEPT + 1] = nil
    if status.log then printf('%s  (%s: %s)', e.command, word(intent.behavior), sentence(intent.why)) end
end

-- /sk timing's report: each part of Sidekick's work on the game's thread.
local function show_timing()
    local ran, rows, all = timing.stop()
    printf('Timing over %d seconds:', math.floor(ran + 0.5))
    for _, r in ipairs(rows) do
        printf('  %s: %d times, average %.3f ms, worst %.3f ms, over %d ms %d times, %.2f ms each second', word(r.label),
            r.n, r.average, r.worst, timing.SLOW, r.slow, r.each_second)
    end
    printf('  All of Sidekick: %.2f ms each second (%.1f%% of the time)', all, all / 10)
    if timing.coarse then printf('Only a coarse clock could be had here: times under 20 ms can\'t be trusted.') end
end

-- /sk timing [seconds]: times Sidekick's work for that long, then reports; again with nothing, reports now.
-- With seconds while it runs, nothing: a macro pressed twice loses no times.
local function timing_command(args)
    local w = args[3]
    local n = tonumber(w)
    if w and not (n and n >= timing.MIN and n <= timing.MAX) then
        return printf('/sk timing [seconds (%d to %d)]', timing.MIN, timing.MAX)
    end
    if timing.on then
        if n then return printf('Already timing. /sk timing reports now and ends it.') end
        return show_timing()
    end
    n = math.floor(n or timing.SECONDS)
    timing.start(n)
    printf('Timing Sidekick for %d seconds. /sk timing again reports sooner.', n)
end

-- Names in chat-sized lines.
local function print_names(title, names)
    local line = title .. ':'
    for _, n in ipairs(names) do
        if #line + #n > 110 then printf('%s', line); line = '   ' end
        line = line .. ' ' .. n .. ','
    end
    printf('%s', (line:gsub(',$', '')))
end

-- /sk catalog [unknown]: what Sidekick can automate for this job, by role;
-- 'unknown' lists the actions no knowledge row covers.
local function show_catalog(which)
    local by_role, order = {}, {}
    for _, a in ipairs(current_catalog(true)) do
        local role = a.role or 'unknown'
        if not by_role[role] then by_role[role] = {}; order[#order + 1] = role end
        local names = by_role[role]
        -- Each tier by its own name: a label ('Regen (keep up)') names a row, but a pick-one member's own.
        names[#names + 1] = japanese() and named(a) or a.pick_one and a.label or a.name
    end
    table.sort(order)
    for _, role in ipairs(order) do
        local names = by_role[role]
        if (role == 'unknown') == (which == 'unknown') then
            print_names(('%s (%d)'):format(word(role), #names), names)
        end
    end
    if which ~= 'unknown' and by_role.unknown then
        printf('%d more with no automation; /sk catalog unknown lists them.', #by_role.unknown)
    end
end

-- /sk state: the snapshot automation decides from, to check it reads the game right.
local function show_state(g)
    local statuses = resources.load().statuses
    local flags = {}
    for _, f in ipairs(model.FLAGS) do if g[f] then flags[#flags + 1] = f end end
    printf('%s%d/%s%d  zone %d  %s', job_word(g.main), g.main_lv, job_word(g.sub), g.sub_lv, g.zone,
        table.concat(flags, ' '))
    for _, u in ipairs(g.units) do
        local names = {}
        for id in pairs(u.buffs) do names[#names + 1] = statuses[id] and statuses[id].en or tostring(id) end
        table.sort(names)
        local out = u.kind == 'tracked'  -- max HP estimated from the level, or yours (else a session file's); MP from a file alone
        local guess = out and not tracked.find(u.sid).max_hp
        local kind = u.auto and 'auto' or out and 'track' or u.kind == 'alliance' and model.TAGS[u.slot] or u.kind
        printf('  %-5s %-14s HP %3d%%%s %s  %s  %s', kind, u.name, u.hpp,
            u.max_hp and ((guess and '/~' or '/') .. u.max_hp) or '',
            out and (u.main_lv and ('%s%d'):format(job_word(u.main), u.main_lv) or 'lv ?')
                .. (u.uses_mp and (' MP %3d%%'):format(u.mpp) or '') or ('MP %3d%%'):format(u.mpp),
            u.in_zone and ('%.1fy'):format(u.dist or 0) or 'away', table.concat(names, ', '))
    end
    for _, t in ipairs({ { 'bt', g.bt }, { 't', g.t }, { 'pet', g.pet } }) do
        local e = t[2]
        if e then printf('  %-5s %-14s HP %3d%%  %.1fy%s', t[1], e.name, e.hpp, e.dist, e.mob and ' (mob)' or '') end
    end
    if g.stratagems then printf('  stratagems %d', g.stratagems) end
    if g.ready then printf('  Ready charges %d', g.ready) end
end

-- /sk plan: what automation would do this moment, without doing it.
local function show_plan(g)
    local intent, why = engine.decide(g, cat.list, cfg, mem)
    if intent then
        printf('Would send %s  (%s: %s)', engine.command(intent, cfg, g), word(intent.behavior), sentence(intent.why))
    else
        printf('Nothing to do now: %s.', sentence(why))
    end
    if not engine.ready(g, mem) then printf('(still inside the post-action lockout)') end
end

-- The tracked player named `name` (any case), else nil.
local function tracked_named(name) return util.named(tracked.list, name) end

-- /sk buff [name] [me p1..p5 b0..c5 <tracked name> | off]: turn a buff row on for
-- those targets, or off; with no name, list the rows that are on. The buff's name
-- is the longest run of leading words naming one; the words after it are tracked players.
local SLOTS = { p0 = 0 }  -- me, p1-p5, and the alliance's b0-b5, c0-c5
for slot, tag in pairs(model.TAGS) do SLOTS[tag:lower()] = slot end
local function buff_command(args)
    local words, slots, off = {}, {}, false
    for i = 3, #args do
        local w = args[i]:lower()
        if SLOTS[w] then slots[SLOTS[w]] = true elseif w == 'off' then off = true else words[#words + 1] = w end
    end
    local a, n, spell
    for k = #words, 1, -1 do
        a, spell = settings.buff_named(cat.list, table.concat(words, ' ', 1, k))
        if a then n = k; break end
    end
    local name = table.concat(words, ' ', 1, n or #words)
    if name == '' then
        local shown = 0
        for key, row in pairs(cfg.rows) do
            if row.on and row.targets then
                local t = {}
                for slot in pairs(row.targets) do
                    t[#t + 1] = type(slot) == 'string' and slot or model.TAGS[slot]:lower()
                end
                table.sort(t)
                printf('  %s%s -> %s', named(key), row.pick and word(' (%s)'):format(named(row.pick)) or '', table.concat(t, ' '))
                shown = shown + 1
            end
        end
        if shown == 0 then printf('No buffs on. /sk buff Haste p1 p2 turns one on; /sk catalog lists them.') end
        return
    end
    if not a then printf('No buff "%s" for this job. /sk catalog lists them.', name); return end
    for k = n + 1, #words do
        local t = tracked_named(words[k])
        if not t then printf('Not tracking "%s": /sk track %s first.', words[k], words[k]); return end
        slots[t.name] = true
    end
    local key = settings.key(a)
    local row = cfg.rows[key] or { targets = { [0] = true } }
    row.on = not off
    if spell and (a.pick_one or a.tier > 1) then row.pick, row.match = a.name, nil end  -- a tier picked leaves Auto
    if next(slots) then row.targets = slots end
    cfg.rows[key] = row
    settings.save()
    if not row.on then printf('%s off.', named(key))
    elseif a.pick_one and not row.pick then printf('%s on, but pick one: /sk buff <spell name>.', named(key))
    else printf('%s on%s.', named(key), row.pick and word(' (%s)'):format(named(row.pick)) or '') end
    for slot in pairs(row.on and slots or {}) do
        local outside = type(slot) == 'string' or slot > 5  -- a tracked name, or the alliance's B0-C5
        if outside and not can.outside(a) then
            printf('%s can\'t go on players outside your party: not on %s.', named(a.family), model.TAGS[slot] or slot)
        end
    end
end

-- /sk afk [on | off | minutes]: AFK sleep on, off, or after that many minutes;
-- with nothing, how it stands.
local function afk_command(w, g)
    local n = tonumber(w)
    if w == 'on' or w == 'off' then
        cfg.afk.on = w == 'on'
    elseif n then
        cfg.afk.on, cfg.afk.minutes = true, util.clamp(math.floor(n), afk.MIN, afk.MAX)
    elseif w ~= '' then
        printf('/sk afk [on | off | minutes (%d to %d)]', afk.MIN, afk.MAX)
        return
    end
    if w ~= '' then settings.save() end
    if not cfg.afk.on then printf('AFK sleep off.'); return end
    local st = mem.afk or {}
    local left = afk.left(g, cfg, st)
    local now = not status.running and word('counts only while running') or st.asleep and word('asleep: move to wake')
        or left and word('sleeps in %d min'):format(math.ceil(left / 60)) or word('starts counting now')
    printf('AFK sleep after %d min with no party movement or combat (%s).', cfg.afk.minutes, now)
end

-- /sk follow [name | on | off]: Follow on or off, toggled with no word; with a name, that leader followed, spelled as
-- the game does. One not on Sidekick Settings' Leader list now (your party, your alliance, a tracked player) is taken
-- too, as names are spelled (Kupipi), with a warning: a macro may name them before they join. Never you. A leader
-- named Off goes by name.
local function follow_command(w, g)
    local f = cfg.follow
    local leader = w and follow.leader(g, w)
    local toggle = (w or ''):lower()
    if leader then
        f.on, f.target = true, leader.name
    elseif toggle == 'on' or toggle == 'off' or toggle == '' then
        f.on = toggle == 'on' or toggle == '' and not f.on
    elseif toggle == g.me.name:lower() then
        printf('That\'s you: /sk follow <name> follows someone on the Leader list.')
        return
    else
        f.on, f.target = true, util.capitalize(toggle)
    end
    settings.save()
    if not f.on then printf('Follow off.')
    elseif f.target == '' then printf('Follow on, but no leader yet: /sk follow <name>.')
    else
        printf('Following %s past %d yalms.', f.target, f.distance)
        if not follow.leader(g, f.target) then
            printf('%s isn\'t on the Leader list now: followed once in your party or alliance, or tracked (/sk track %s).',
                   f.target, f.target)
        end
    end
end

-- /sk profile [name | default]: load a profile of this job pair's (Sidekick Settings
-- saves them), or Default; with no name, list them. Names may have spaces.
local function profile_command(args)
    local name = table.concat(args, ' ', 3)
    if name == '' then
        local list = profiles.names(cfg)
        printf('Profiles for %s (loaded: %s): Default%s', pair_word(), profiles.active(cfg) or word('Default'),
            #list > 0 and (', ' .. table.concat(list, ', ')) or '')
        return
    end
    if name:lower() == 'default' then
        profiles.load_default(cfg)
        settings.save()
        printf('Profile: Default.')
        return
    end
    local stored = profiles.find(cfg, name)
    if not stored then printf('No profile "%s" for %s. /sk profile lists them.', name, pair_word()); return end
    profiles.load(cfg, stored)
    settings.save()
    printf('Profile loaded: %s.', stored)
end

-- /sk track [name] and the UI's Track button: a player outside your alliance, by
-- name or your current target. A /check asks their level, so heals are sized
-- (they're told you examined them, as v2 did); tracking them again asks again.
local function track(name)
    local g = snap
    if g.loading then return end
    local p = name and (game.find_player(name) or share.named(share.sessions, name)) or not name and g.target
    if not p then
        if name then printf('No player "%s" near you.', name) else printf('Target a player first, or /sk track <name>.') end
        return
    end
    for _, u in ipairs(g.units) do
        if u.sid == p.sid and u.kind ~= 'tracked' then
            printf('%s is in your %s.', p.name, word(u.kind == 'alliance' and 'alliance' or 'party'))
            return
        end
    end
    local shared = share.known(share.sessions, p.sid)  -- their level comes from a session file: no /check
    local had = tracked.find(p.sid)
    local from = had and had.auto
    if tracked.add(p.sid, p.name, p.tidx) then
        printf('Tracking %s: healed, cleared, raised and buffed (buff rows pick them by name).%s', p.name,
            shared and '' or word(' Checking their level.'))
    elseif from then
        printf('Tracking %s yourself now: kept when %s\'s session stops listing them.', p.name, from)
    else
        printf('Already tracking %s%s.', p.name, shared and '' or word('; checking their level again'))
    end
    if not shared then AshitaCore:GetChatManager():QueueCommand(1, '/check ' .. p.name) end
end

-- No Sidekick session `who` on this PC: said, with those there are.
local function no_session(who)
    local live = {}
    for name in pairs(share.sessions) do live[#live + 1] = name end
    table.sort(live)
    printf('No Sidekick session "%s" on this PC (%s).', who,
        live[1] and word('sessions: %s'):format(table.concat(live, ', ')) or word('no other sessions'))
end

-- Automation on or off in the other sessions named in `others`, sent as their run icons would be; each prints it in its
-- own chat once applied. `me`: your name, nil while loading with no session file of yours up (none can be reached then).
local function send_run(me, on, others)
    if not me then printf('Other sessions can\'t be reached until your game has loaded.'); return end
    for _, name in ipairs(others) do share.send(name, { 'run', n = 1, on }) end
    printf('Sent %s to %s.', word(on and 'start' or 'stop'), table.concat(others, ', '))
end

-- /sk start|stop [name|all]: automation on or off here, in another Sidekick
-- session on this PC by its character's name, or here and in every one. `me`: as send_run's.
local function run_command(me, on, who)
    local here, others = share.reach(share.sessions, me or '', who)
    if not here and not others then no_session(who); return end
    if here then
        status.running = on
        if snap.loading or not cfg then stopped_early = true end  -- a stop while you load: the load doesn't undo it
        if on then status.restart = true end  -- wakes AFK sleep, as the run icon's start
        printf('Automation %s.', word(on and 'started' or 'stopped'))
    end
    if others[1] then
        send_run(me, on, others)
    elseif here and who and who:lower() == 'all' and not next(share.sessions) then
        printf('No other Sidekick sessions on this PC.')
    end
end

-- /sk toggle: your automation on if it's off, off if it's on; yours alone, as v2's. A name isn't taken as you.
local function toggle_command(args, me)
    if args[3] then return printf('/sk toggle takes no name, it\'s this session\'s alone: use /sk start|stop %s.', args[3]) end
    run_command(me, not status.running)
end

-- What /sk alt's words ask: automation on or off (`on`; nil to show or hide their Sidekick Settings), and for whom. A
-- lone start or stop that's an alt's name is that alt, as share.reach takes a session named All by name: `all` then
-- reaches every alt.
local function alt_args(args)
    local w = (args[3] or ''):lower()
    if (w == 'start' or w == 'stop') and (args[4] or not share.alts(share.sessions, w)) then
        return w == 'start', args[4]
    end
    return nil, args[3]
end

-- /sk alt [name|all]: your alts' Sidekick Settings (the other Sidekick sessions on this PC) shown here, or hidden: the
-- one named, else every one, hidden while any is shown. /sk alt start|stop [name|all]: their automation on or off, the
-- one named, else every one's. `me`: as send_run's.
local function alt_command(args, me)
    local on, who = alt_args(args)
    local alts = share.alts(share.sessions, who)
    if not alts then
        if who and me and who:lower() == me:lower() then
            printf('That\'s you: /sk opens your Sidekick Settings, /sk start|stop your automation.')
        elseif who and who:lower() ~= 'all' then no_session(who)
        else printf('No other Sidekick sessions on this PC.') end
        return
    end
    if on ~= nil then send_run(me, on, alts); return end
    local shown = false
    for _, name in ipairs(alts) do shown = shown or status.watching[name] == true end
    for _, name in ipairs(alts) do status.watching[name] = not shown or nil end
    if not shown then status.failed = nil end
end

-- The UI's Untrack buttons, and /sk untrack <name>.
local function untrack(name)
    local t = tracked.remove(name)
    if not t then printf('Not tracking "%s".', name)
    elseif t.auto then printf('Stopped tracking %s (from %s\'s session) until /sk track %s.', t.name, t.auto, t.name)
    else printf('Stopped tracking %s.', t.name) end
end
local tracking = { add = track, remove = untrack }

-- Settings the UI changed, saved once no widget is held: a dragged slider saves when let go.
local unsaved = false
local function changed() unsaved = true end

local names = { job = abbr }
local function view(g)
    local res = resources.load()
    names.statuses, names.spells, names.abilities = res.statuses, res.spells, res.abilities
    status.held = hold.peek(g.now)
    return model.build(g, cat.list, cfg, status, names)
end

-- The view the UI draws, built once per fresh snapshot and again after anything
-- changes what it shows (an act call, a command, another session's call), not every frame.
local shown
local function stale() shown = nil end

-- The UI: the theme picked for this PC (core/themes.lua, ui/README.md), drawn here and by every other session. With
-- none picked, ui/custom.lua when there is one (as before themes), else Standard (ui/window.lua); Standard too, said in
-- chat, when the one picked isn't in ui/ or failed to load.
themes.init(require('ui.window'))
local ui, theme       -- the theme drawing: its table, and its entry in themes.list
local theme_read      -- what theme.txt held when last read or written: the PC's pick, nil for none
local theme_at = 0    -- when it was last read (os.clock)
local hinted = false  -- ui/custom.lua drawing: the first /sk has said what 3.0.1 changed (one for 3.0.0 shows nothing)

-- A theme's name for chat: Standard's in the client's language.
local function theme_name(t) return t.key == themes.STANDARD and word('Standard') or t.name end

-- The themes in ui/ looked at again (a file added since), for the view.
local function rescan()
    themes.scan(theme)
    status.themes = themes.shown(theme)
    stale()
end

-- Draw with the theme `key` names (nil: none picked), from ui/ as last looked at.
local function use_theme(key)
    local t = themes.get(key or themes.OLD)
    if key and not t then
        say(chat.error, 'No theme "%s" in Sidekick\'s ui folder: using Standard.', key)
    elseif t and t.error then
        say(chat.error, 'Theme %s failed to load, using Standard: %s', t.name, t.error)
    end
    if not (t and t.ui) then t = themes.list[1] end
    theme, ui = t, t.ui
    status.themes, status.failed = themes.shown(t), nil
    stale()
end
theme_read = themes.read()
use_theme(theme_read)

-- The theme drawing, found after Sidekick loaded: its `load` hasn't run, so chat says what finishes it.
local function unfinished(t)
    if type(t.ui.load) == 'function' and not t.loaded then
        printf('%s finishes setting up at the next load: /addon reload sidekick.', theme_name(t))
    end
end

-- `t` picked for this PC: drawn here at once, by each other session within a second (follow_theme), and at each load
-- after (theme.txt). One that failed to load isn't taken.
local function pick_theme(t)
    if t.error then return say(chat.error, 'Theme %s failed to load: %s', t.name, t.error) end
    if themes.write(t.key) then theme_read = t.key
    else say(chat.error, 'The theme couldn\'t be saved: the other sessions and the next load won\'t have it.') end
    use_theme(t.key)
    printf('Theme: %s. /sk theme lists them all.', theme_name(t))
    unfinished(t)
end

-- The UI's Theme pick (act.theme), by its key.
local function theme_act(key)
    local t = themes.get(key)
    if t then pick_theme(t) end
end

-- Another session's pick, taken up within a second. Unread (no file yet, or caught mid-write), the theme stays. One
-- not in ui/ as last looked at, or that failed to load then, is looked for again: that session found it, or it's fixed.
-- With no other session known, the file isn't read: one that just started is found within share.SCAN seconds.
local function follow_theme(now)
    if now - theme_at < 1 or not next(status.sessions or {}) then return end
    theme_at = now
    local key = themes.read()
    if key and key ~= theme_read then
        theme_read = key
        local t = themes.get(key)
        if not (t and t.ui) then themes.scan(theme) end
        use_theme(key)
        unfinished(theme)
    end
end

-- `act`, each call of which makes the view stale. Built again only for new settings (another job pair, a relog),
-- not every frame: cfg is the one thing model.actions is given that changes.
local act_cfg, act_proxy
local function acts()
    if not act_proxy or act_cfg ~= cfg then
        local act = model.actions(cfg, status, changed, tracking, share.send, theme_act)
        act_cfg, act_proxy = cfg, setmetatable({}, { __index = function (_, k)
            local f = act[k]
            return f and function (...) stale(); return f(...) end
        end })
    end
    return act_proxy
end

-- The last view built from a snapshot that wasn't loading: while zoning, the widget and Sidekick Settings are drawn
-- from it (never from the loading snapshot, which holds none of the party), the HUD not at all.
local good

-- That view while zoning: the HUD closed, your automation as it is now, held by the zone, the other sessions as
-- their files say, and the Sidekick Settings shown as they are now (the widget's cogs open and close them mid-zone). No
-- target to track: the widget's Add Tracked would do nothing till the zone is in.
local function zoning_view()
    local v = util.shallow_copy(good)
    v.ui, v.status = util.shallow_copy(good.ui), util.shallow_copy(good.status)
    v.ui.open = false
    v.ui.settings = status.settings
    v.track = {}
    v.status.running = status.running
    v.status.halted = status.running and 'zoning' or nil
    v.held = nil  -- dropped as you zone (tick), said in chat
    v.sessions = model.sessions(status)
    v.remote = model.remote(status)
    v.themes = status.themes and util.copy(status.themes) or v.themes  -- /sk theme works while zoning
    return v
end

-- The UI, each frame while open. A Lua error closes it, every window of it, so it's reported once.
local function draw(g)
    local ok, err = pcall(function ()
        if g.loading then return ui.render(zoning_view(), acts()) end
        shown = shown or view(g)
        good = shown
        ui.render(shown, acts())
    end)
    if ok then return end
    status.open, status.settings, status.watching, status.failed = false, false, {}, true
    if theme.key == themes.STANDARD then
        return say(chat.error, 'Window closed on an error (/sk hud or /sk opens it again): %s', tostring(err))
    end
    -- Another theme's: picked for the whole PC and kept across loads, so say the way back.
    say(chat.error, 'Window closed on an error in theme %s (/sk hud or /sk opens it again, /sk theme standard goes '
        .. 'back to Standard): %s', theme_name(theme), tostring(err))
end

-- Some window is up: the HUD, Sidekick Settings (yours or an alt's) or the widget.
local function any_window()
    return not status.failed
        and (status.open or status.settings or next(status.watching) ~= nil or cfg ~= nil and cfg.ui.widget)
end

-- Remote control: what another session sent (core/share.lua), made through this
-- session's own act as if clicked here, when it's a call ui/model.lua lets it make.
local view_failed  -- the last error building your view for another session, printed once
local shared = {
    view = function ()
        local ok, v = pcall(view, snap)
        if ok then view_failed = nil; return model.published(v) end
        if v ~= view_failed then
            say(chat.error, 'Settings view for another session failed: %s', tostring(v))
            view_failed = v
        end
        error(v, 0)
    end,
    apply = function (from, call)
        local ok, done = pcall(model.apply, acts(), cfg, call, cat.list)
        if not ok then
            say(chat.error, '%s\'s session sent %s, which failed: %s', from, tostring(call[1]), tostring(done))
        elseif done and call[1] == 'run' then
            printf('Automation %s from %s\'s session.', word(status.running and 'started' or 'stopped'), from)
        end
    end,
    -- What automation just sent, while it lands: the other sessions' HUDs point at it.
    act = function ()
        local e = model.landing(status, snap)
        return e and { behavior = e.behavior, action = e.action, target = e.target }
    end,
    -- Your profiles: the other sessions' widgets list them, to load one here.
    profiles = function ()
        if cfg then return { active = profiles.active(cfg), names = profiles.names(cfg) } end
    end,
    -- What holds your automation while it runs (zoning too): the other sessions' widgets turn its pill blue.
    halted = function () return status.running and model.halted(snap) or nil end,
}

local settings_were = false  -- Sidekick Settings were shown last frame: opening them looks at ui/ again

ashita.events.register('d3d_present', 'sidekick_present', function ()
    local frame = timing.on and timing.clock()
    local g, fresh = refresh(os.clock(), true)
    if fresh then
        -- Not while zoning: every frame re-reads then, next to nothing, and would hide what a real one takes.
        if frame and not g.loading then timing.add('read', frame) end
        stale()
        local t = timing.on and timing.clock()
        tick(g)
        if t and not g.loading then timing.add('decide', t) end
        t = timing.on and timing.clock()
        local syncs, read_at = share.syncs, theme_at
        status.sessions = share.tick(g, g.now, status, shared)
        status.views = share.views
        for name in pairs(status.watching) do
            if not status.sessions[name] then status.watching[name] = nil end  -- gone: its window closes
        end
        follow_theme(os.clock())
        -- Most re-reads touch no file: counted, they'd hide what one that does takes.
        if t and (share.syncs ~= syncs or theme_at ~= read_at) then timing.add('files', t) end
    end
    if status.settings and not settings_were then
        local t = timing.on and timing.clock()
        rescan()
        if t then timing.add('files', t) end
    end
    settings_were = status.settings
    -- Each window apart from the others; while zoning, all but the HUD, from the last view of the party.
    if any_window() and (good or not g.loading) then
        local t = timing.on and timing.clock()
        draw(g)
        if t then timing.add('draw', t) end
    end
    -- Always load stopped off: automation's state kept as it changes (a command, a click, another session, a zone), for
    -- the next load to start as it was left.
    if cfg and cfg.ui.load_stopped == false and cfg.ui.running ~= status.running then
        cfg.ui.running = status.running
        unsaved = true
    end
    if unsaved and not imgui.IsAnyItemActive() then
        local t = timing.on and timing.clock()
        settings.save()
        unsaved = false
        if t then timing.add('files', t) end
    end
    if frame then
        timing.add('frame', frame)
        if timing.due() then show_timing() end
    end
end)

-- Every theme's fonts, outside any frame (ImGui 1.81 takes none mid-frame), so a switch to one needs no reload. An
-- error is reported, and the theme still drawn.
ashita.events.register('load', 'sidekick_load', function ()
    for _, failed in ipairs(themes.load_all()) do
        say(chat.error, 'Theme %s failed at load: %s', theme_name(failed[1]), failed[2])
    end
end)

ashita.events.register('unload', 'sidekick_unload', share.close)

ashita.events.register('packet_in', 'sidekick_packet_in', function (e)
    local t = timing.on and timing.clock()
    packets.handle(e, packet_ctx)
    if t then timing.add(e.id == 0x028 and 'battle' or 'packets', t) end
end)

-- Your engage or switch of target, as the client asks for it (Wait for first hit).
ashita.events.register('packet_out', 'sidekick_packet_out', function (e) packets.sent(e) end)

local HELP = '/sk (or /sidekick) opens or closes Sidekick Settings. Commands: hud, alt [name|all], alt start|stop [name|all], widget, '
    .. 'start [name|all], stop [name|all], toggle, plan, state, '
    .. 'buff [name] [me p1..p5 b0..c5 <tracked>|off], focus <name|off>, devotion <name|off>, tpreserve [0-3000|off], '
    .. 'follow [name|on|off], rest [on|off], track [name], untrack <name|all>, profile [name|default], afk [on|off|minutes], theme [name], catalog [unknown], '
    .. 'log, timing [seconds], help. A Phantom Roll\'s name (Bolter\'s Roll) rolls it now, then Double-Ups at Lowest'

-- A command's name argument, or '' for none or `off`.
local function name_or_off(args) return args[3] and args[3]:lower() ~= 'off' and args[3] or '' end

-- The words of a command from args[first] on, quotes around them stripped ("Bolter's Roll").
local function words_from(args, first)
    local parts = {}
    for i = first, #args do
        local w = args[i]:gsub('^"+', ''):gsub('"+$', '')
        if w ~= '' then parts[#parts + 1] = w end
    end
    return table.concat(parts, ' ')
end

-- /sk theme [name]: the themes in ui/, the one drawing marked; with a name (a theme's, or its file's), that one,
-- on every character on this PC.
local function theme_command(args)
    rescan()
    local wanted = words_from(args, 3)
    if wanted == '' then
        local listed = {}
        for i, t in ipairs(themes.list) do
            listed[i] = theme_name(t) .. (t == theme and word(' (in use)') or t.error and word(' (failed to load)') or '')
        end
        return printf('Themes: %s. /sk theme <name> switches every character on this PC.', table.concat(listed, ', '))
    end
    local t = themes.find(wanted)
    if not t then return printf('No theme "%s" in Sidekick\'s ui folder. /sk theme lists them.', wanted) end
    pick_theme(t)
end

-- /sk commands that need nothing loaded: (args).
local ANYTIME = {
    catalog = function (args) show_catalog((args[3] or ''):lower()) end,
    log = function ()
        status.log = not status.log
        printf('Action log %s.', word(status.log and 'on' or 'off'))
    end,
    theme = theme_command,
    timing = timing_command,
    help = function () printf('%s', word(HELP)) end,
}

-- The rest, once the game has loaded your job: (args, g).
local COMMANDS = {
    [''] = function ()
        status.settings, status.failed = not status.settings, nil
        if hinted or theme.key ~= themes.OLD then return end
        hinted = true
        printf('/sk shows Sidekick Settings now, /sk hud the HUD: a custom UI draws them for view.ui.settings '
            .. '(ui/README.md, Upgrading from 3.0.0).')
    end,
    hud = function ()
        status.open, status.failed = not status.open, nil
        cfg.ui.open = status.open
        settings.save()
    end,
    alt = function (args, g) alt_command(args, g.me.name) end,
    widget = function ()
        cfg.ui.widget, status.failed = not cfg.ui.widget, nil
        settings.save()
        printf('Widget %s.', word(cfg.ui.widget and 'on' or 'off'))
    end,
    start = function (args, g) run_command(g.me.name, true, args[3]) end,
    stop = function (args, g) run_command(g.me.name, false, args[3]) end,
    toggle = function (args, g) toggle_command(args, g.me.name) end,
    plan = function (_, g) show_plan(g) end,
    state = function (_, g) show_state(g) end,
    buff = buff_command,
    profile = profile_command,
    focus = function (args)
        local name = name_or_off(args)
        cfg.heal.focus = name
        settings.save()
        if name == '' then printf('Focus off.') else printf('Focus: %s.', name) end
    end,
    -- Devotion only on that member, spelled as the game does while they're in your party; off, on whoever is lowest.
    -- One not in your party now (another party of the alliance, tracked, not here yet) is taken too, as names are
    -- spelled (Kupipi), with a warning: until they're in your party, Devotion goes on whoever is lowest. Never you.
    devotion = function (args, g)
        local name, member = name_or_off(args), nil
        if name ~= '' and name:lower() == g.me.name:lower() then
            printf('That\'s you: Devotion goes on another member.')
            return
        end
        for _, u in ipairs(g.units) do
            if u.kind ~= 'self' and can.in_party(u) and u.name:lower() == name:lower() then member = u end
        end
        if member then name = member.name else name = util.capitalize(name:lower()) end
        cfg.recover.target = name
        settings.save()
        if name == '' then printf('Devotion on whoever is lowest on MP.') return end
        printf('Devotion only on %s.', name)
        if not member then printf('%s isn\'t in your party now: Devotion goes on whoever is lowest until they are.', name) end
    end,
    -- The TP waltzes leave (heal.tp_reserve), 0 to 3000; off is 0. With none, says what it is. What keeps it
    -- (heal.tp_keep) is chosen in Sidekick Settings.
    tpreserve = function (args)
        local w = (args[3] or ''):lower()
        local n = w == 'off' and 0 or tonumber(w)
        if n then
            cfg.heal.tp_reserve = util.clamp(math.floor(n), 0, 3000)
            settings.save()
        elseif w ~= '' then
            printf('/sk tpreserve <0-3000|off>')
            return
        end
        if cfg.heal.tp_reserve == 0 then printf('TP reserve off.') return end
        printf('Waltzes leave %d TP.', cfg.heal.tp_reserve)
    end,
    follow = function (args, g) follow_command(args[3], g) end,
    track = function (args, g)
        -- With no name it only adds your target when it's someone new: one already
        -- tracked is re-checked by name, so no one is examined by accident.
        local new = g.target
        for _, u in ipairs(g.units) do
            if new and u.sid == new.sid then new = nil end
        end
        if args[3] or new then track(args[3]); return end
        if not tracked.list[1] then printf('Tracking no one. Target a player, then /sk track (or /sk track <name>).'); return end
        local list = {}
        for i, t in ipairs(tracked.list) do
            list[i] = t.name .. (t.main_lv and (' (%s%d)'):format(job_word(t.main), t.main_lv) or '')
                .. (t.auto and (' from ' .. t.auto) or '')
        end
        printf('Tracking: %s. Target another player to add them.', table.concat(list, ', '))
    end,
    untrack = function (args)
        if not args[3] then printf('/sk untrack <name|all>'); return end
        if args[3]:lower() ~= 'all' or tracked_named('all') then untrack(args[3]); return end
        local declined = {}
        while tracked.list[1] do
            local t = tracked.remove(tracked.list[1].name)
            if t.auto then declined[#declined + 1] = t.name end
        end
        printf('Tracking no one.')
        if declined[1] then
            printf('Other sessions\' players kept off until tracked by hand (/sk track <name>): %s.', table.concat(declined, ', '))
        end
    end,
    afk = function (args, g) afk_command((args[3] or ''):lower(), g) end,
    rest = function (args)
        local w = (args[3] or ''):lower()
        cfg.rest.on = w == 'on' or (w ~= 'off' and not cfg.rest.on)
        settings.save()
        printf('Resting %s.', word(cfg.rest.on and 'on' or 'off'))
    end,
}

-- /sk "Bolter's Roll": that roll now, then Double-Up at lowest (jobs/cor.lua).
local function roll_command(roll, g)
    cor.order(mem, roll)
    local ok, why = can.use(roll, g)
    if g.me.buffs[effects.INVISIBLE] then
        printf('%s once Invisible wears, then Double-Up at lowest.', named(roll))
    elseif cor.bust_waits(g, cat.list) then
        printf('%s once Bust is gone, then Double-Up at lowest.', named(roll))
    elseif not ok then
        printf('%s when it can (%s), then Double-Up at lowest.', named(roll), sentence(why))
    else
        printf('%s, then Double-Up at lowest.', named(roll))
    end
end

-- The commands Sidekick answers: /sk, or /sidekick spelled out.
local PREFIXES = { ['/sk'] = true, ['/sidekick'] = true }

-- v2's names for the commands v3 renamed, so v2's macros still work. Help lists only v3's.
local V2_NAMES = { config = '', panel = 'hud', addtarget = 'track', removetarget = 'untrack', debug = 'log' }

-- Your own /ja, /ma, /ws, /ra, /item while automation runs (ui.queue_commands): through now when Sidekick is free, it
-- waiting its gap after it; else queued, and sent ahead of Sidekick's next action (core/hold.lua). The one of yours
-- that just went, pressed again with nothing sent since, goes through too: the game turns it down, as before.
local function hold_command(e, kind)
    if not (status.running and cfg and cfg.ui.queue_commands == true) then return end
    local g = refresh(os.clock())
    if g.loading then return end
    if not g.casting and engine.ready(g, mem) then
        mem.sent_at = g.now
        hold.went(e.command, g.now)
        return
    end
    if hold.again(e.command, mem.sent_at) then return end
    e.blocked = true
    local before = hold.peek(g.now)
    hold.put(e.command, kind, g.now)
    stale()
    if before and before.command == e.command then return end  -- pressed again: still queued, nothing new to say
    if before then
        printf('Queued in place of %s: %s', before.command, e.command)
    else
        printf('Queued until Sidekick is free: %s', e.command)
    end
end

local function on_command(e)
    local kind = hold.kind(e.command, os.clock())
    -- A line an earlier addon took is that addon's: queued and sent again, it would run twice.
    if kind and not e.blocked then return hold_command(e, kind) end
    local args = e.command:args()
    if #args == 0 or not PREFIXES[args[1]:lower()] then return end
    e.blocked = true
    stale()
    local sub = (args[2] or ''):lower()
    sub = V2_NAMES[sub] or sub
    if ANYTIME[sub] then return ANYTIME[sub](args) end
    local g = refresh(os.clock())
    -- Stop, yours or your alts', goes through while you load (a zone): your file keeps carrying calls for
    -- share.LOADING seconds. So does a toggle that stops.
    if g.loading or not cfg then
        if sub == 'stop' then return run_command(share.me(), false, args[3]) end
        if sub == 'toggle' and (status.running or args[3]) then return toggle_command(args, share.me()) end
        if sub == 'alt' and alt_args(args) == false then return alt_command(args, share.me()) end
        return printf('Waiting for the game to load your job.')
    end
    if COMMANDS[sub] then return COMMANDS[sub](args, g) end
    local name = words_from(args, 2)  -- a roll's name
    local roll = cor.roll_named(cat.list, name)
    if roll then return roll_command(roll, g) end
    if name:lower():find('roll', 1, true) then
        for _, a in ipairs(cat.list) do
            if a.lucky then printf('No roll "%s". /sk help lists the commands.', name); return end
        end
    end
    ANYTIME.help()
end

ashita.events.register('command', 'sidekick_command', function (e)
    local t = timing.on and timing.clock()
    on_command(e)
    if t then timing.add('commands', t) end
end)
