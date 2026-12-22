--[[
    Hold my commands (ui.queue_commands): your own action commands while automation runs, fitted into Sidekick's turns
    instead of failing while it casts. A /ja, /ma, /ws, /ra or /item, typed, from a macro, or sent by Multisend from
    another client:
      - Sidekick free (not casting, out of the lockout after an action): it goes now, and Sidekick waits its usual
        gap after it (Sidekick.lua).
      - Sidekick casting or in the lockout: it's held, one at a time (a newer one replaces it), and sent the moment the
        server will take one, ahead of anything Sidekick would do. An ability still on recast stays held, Sidekick
        acting meanwhile, until it's ready.
      - Dropped, with a line to say why: unsent after hold.WAIT seconds; a weapon skill under 1000 TP or while not
        engaged; automation stopped; Queue my commands turned off; a zone.
    Sidekick's own commands come back through the same command event: it says what it queues (hold.mine) and those
    pass. Not held either, going straight to the game as before:
      - another addon's command that casts for you (upcast's /up fire): that addon acts on it at once, held or not
        (every addon sees a line another blocked), so the /ma or /ja it sends is what's held, like yours;
      - a command with a sub-target (<st>, <stpc>...): the game's cursor opens as you press it, not seconds later;
      - the command of yours that just went, pressed again with nothing sent since (hold.again): the game turns it
        down, as before, rather than a double-tap running it twice.
    A choice from the game's own menus (Abilities, Magic) is no command and never reaches here.

    Based on Hold my commands in SidekickCP's core/hold.lua, by Benthere (Benthere407,
    https://github.com/Benthere407/SidekickCP; Copyright (C) 2026 Benthere, GPL-3.0): the feature and its design are
    theirs (yours go now or wait for Sidekick's cast, one held at a time, the wait and weapon skill drops, Sidekick's
    own commands passing by hold.mine). Adapted for Sidekick from 2026-12-11.
]]--

local hold = {}

hold.WAIT = 10         -- seconds a held command may wait before it's dropped
hold.OWN_WAIT = 5      -- seconds a command Sidekick queued takes to come back through the command event
hold.SOON = 0.5        -- a held ability this close to ready: Sidekick waits for it rather than act (core/game.lua's
                       -- READY_DELAY: a recast first read 0 is trusted only this long after)
hold.WS_TP = 1000
local ENGAGED = 1

-- The commands held, by their first word, and the kind of action each sends.
hold.VERBS = {
    ['/ws'] = 'ws', ['/weaponskill'] = 'ws',
    ['/ja'] = 'ja', ['/jobability'] = 'ja', ['/pet'] = 'ja',
    ['/ma'] = 'ma', ['/magic'] = 'ma', ['/song'] = 'ma', ['/so'] = 'ma', ['/ninjutsu'] = 'ma', ['/nin'] = 'ma',
    ['/ra'] = 'ra', ['/range'] = 'ra', ['/shoot'] = 'ra', ['/throw'] = 'ra',
    ['/item'] = 'item',
}

local own = {}   -- [command] = when Sidekick queued it
local held       -- { command, kind, name, at }
local gone       -- { command, at }: the last of yours that went, and the send time Sidekick noted for it

-- Sidekick is about to queue `command`: let it through when it comes back.
function hold.mine(command, now) own[command] = now end

-- Your `command` has just gone, Sidekick noting `at` as its last send.
function hold.went(command, at) gone = { command = command, at = at } end

-- Whether `command` is the one of yours that just went, pressed again, nothing sent since (`sent_at`, the last send
-- Sidekick noted): a double-tap, which goes to the game to be turned down rather than held to run twice.
function hold.again(command, sent_at) return gone ~= nil and gone.command == command and gone.at == sent_at end

-- The kind of action `command` is ('ws', 'ja', 'ma', 'ra', 'item') when it's one of yours to hold; nil for any
-- other command, for one with a sub-target (<st>, <stpc>...: the game's cursor opens now) and for Sidekick's own.
function hold.kind(command, now)
    local verb = (command:match('^%s*(%S+)') or ''):lower()
    local kind = hold.VERBS[verb]
    if not kind or command:lower():find('<st', 1, true) then return nil end
    local at = own[command]
    if at then
        own[command] = nil
        if now - at <= hold.OWN_WAIT then return nil end
    end
    for c, t in pairs(own) do if now - t > hold.OWN_WAIT then own[c] = nil end end
    return kind
end

-- The action `command` names: '/ja "Provoke" <t>' and '/ja Provoke <t>' are both 'Provoke'; '' for none (/ra <t>).
-- A target given as a bare word ('/ma Cure Kupipi') stays in it: no action is named that, so nothing is looked up.
function hold.name(command)
    local rest = command:match('^%s*%S+%s*(.-)%s*$') or ''
    local quoted = rest:match('^"([^"]*)"')
    if quoted then return quoted end
    return (rest:gsub('%s*<[^>]*>$', ''))
end

-- Hold `command` (a newer one replaces it).
function hold.put(command, kind, now) held = { command = command, kind = kind, name = hold.name(command), at = now } end

function hold.held() return held ~= nil end

-- The held command, its action's name and the seconds before it's dropped, for the HUD; nil when none.
function hold.peek(now)
    if held then
        return { command = held.command, name = held.name, kind = held.kind, left = math.max(0, hold.WAIT - (now - held.at)) }
    end
end

function hold.clear() held = nil end

-- The held command to send now that the server will take one, or nil: then the second result is the line to say why
-- it was dropped ({ format, its values }), or nil while it's kept (its ability on recast), and the third, while kept,
-- the seconds till it's ready. `g`: the snapshot. `find(name, kind)`: the catalog's
-- action by that name, nil when it's none Sidekick knows (then it goes as it is).
function hold.take(g, find)
    local h = held
    if not h then return nil end
    if g.now - h.at > hold.WAIT then
        held = nil
        return nil, { 'Queued command dropped, not sent within %d s: %s', hold.WAIT, h.command }
    end
    if h.kind == 'ws' then
        if (g.me.tp or 0) < hold.WS_TP then
            held = nil
            return nil, { 'Queued weapon skill dropped, %d TP: %s', g.me.tp or 0, h.command }
        end
        if g.me.status ~= ENGAGED then
            held = nil
            return nil, { 'Queued weapon skill dropped, not engaged: %s', h.command }
        end
    end
    local a = find and h.name ~= '' and find(h.name, h.kind)
    if a and g.recast then
        local wait = g.recast(a)
        if wait > 0 then
            if wait > hold.WAIT - (g.now - h.at) then
                held = nil
                return nil, { 'Queued command dropped, on recast for %d s: %s', math.ceil(wait), h.command }
            end
            return nil, nil, wait  -- kept: it goes once ready
        end
    end
    held = nil
    return h.command
end

-- A held command past hold.WAIT is dropped even while the server won't take one: the line to say so ({ format,
-- its values }), or nil.
function hold.expire(now)
    if held and now - held.at > hold.WAIT then
        local c = held.command
        held = nil
        return { 'Queued command dropped, not sent within %d s: %s', hold.WAIT, c }
    end
end

return hold
