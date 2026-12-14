--[[
    Hold my commands (ui.hold_commands): your own action commands while automation runs, fitted into Sidekick's turns
    instead of failing while it casts. A /ja, /ma, /ws, /ra or /item, typed, from a macro, or sent by Multisend from
    another client:
      - Sidekick free (not casting, out of the lockout after an action): it goes now, and Sidekick waits its usual
        gap after it (Sidekick.lua).
      - Sidekick casting or in the lockout: it's held, one at a time (a newer one replaces it), and sent the moment the
        server will take one, ahead of anything Sidekick would do. An ability still on recast stays held, Sidekick
        acting meanwhile, until it's ready.
      - Dropped, with a line to say why: unsent after hold.WAIT seconds; a weapon skill under 1000 TP or while not
        engaged; automation stopped; a zone.
    Sidekick's own commands come back through the same command event: it says what it queues (hold.mine) and those
    pass. Another addon's command (/up fire) is held as an action too; once it goes, the action command that addon
    sends for it within hold.FOLLOW seconds passes (hold.follow), so it isn't held a second time. A choice from the game's own menus (Abilities, Magic) is no command and never reaches here.
    Adapted from SidekickCP's Hold my commands (Benthere407/SidekickCP, core/hold.lua).
]]--

local hold = {}

hold.WAIT = 10         -- seconds a held command may wait before it's dropped
hold.OWN_WAIT = 5      -- seconds a command Sidekick queued takes to come back through the command event
hold.FOLLOW = 1        -- seconds after an addon's command goes in which the action it sends passes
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
    ['/up'] = 'addon',  -- another addon's command that sends an action of its own (/up fire)
}

local own = {}   -- [command] = when Sidekick queued it
local held       -- { command, kind, name, at }
local follow_until -- an addon's command just went: the action it sends passes till then

-- Sidekick is about to queue `command`: let it through when it comes back.
function hold.mine(command, now) own[command] = now end

-- An addon's command (kind 'addon') has just gone: the next action command, the one it sends, passes.
function hold.follow(now) follow_until = now + hold.FOLLOW end

-- The kind of action `command` is ('ws', 'ja', 'ma', 'ra', 'item') when it's one of yours to hold; nil for any
-- other command and for Sidekick's own.
function hold.kind(command, now)
    local verb = (command:match('^%s*(%S+)') or ''):lower()
    local kind = hold.VERBS[verb]
    if not kind then return nil end
    if follow_until then
        local following = now <= follow_until and kind ~= 'addon'
        if following or now > follow_until then follow_until = nil end
        if following then return nil end
    end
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
    local a = find and h.kind ~= 'addon' and h.name ~= '' and find(h.name, h.kind)  -- /up fire is no spell Fire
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
