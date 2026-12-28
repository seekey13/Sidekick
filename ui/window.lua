--[[
    The standard Sidekick UI, and the reference: it uses only the `view` and `act`
    every UI is given (ui/README.md), so any theme in ui/ can replace it, and takes each
    setting's range from ui/model.lua's REMOTE_SET. ImGui only: it reads no game
    state and decides nothing. Everything is drawn on ImGui's draw lists in
    ui/kit.lua's look (docs/vana-ui-style.md); Sidekick Settings' sidebar and page
    layout follow VanaCore's addons/vanacore/vana/vana.lua (Copyright (C) 2026
    Vekien, GPL-3.0-or-later).

    Three windows: the HUD (Sidekick: the party's bars, a pet's under its owner's (yours,
    and another session's), with a label at whoever
    this session's next action is for and one at whoever each other session's
    latest went to; your card's run button and cog, and those of another session's
    card; at your card, while your target is a player you could track, Add Tracked,
    in a little window of its own to take the click), the widget (SK Widget,
    `ui.widget`: a pill per character with its run button and cog, then Add
    Tracked as the HUD's, up with the HUD closed too) and Sidekick Settings (a page per
    group of sections; another session's too, drawn from the view it publishes,
    its changes sent to it).

    Ashita's binding: widget values are one-element tables ({ 'text' }), and Text
    takes a printf format (kit.esc doubles any '%'). Draw-list text and
    kit.tooltip's are drawn as is.

    Its words are English, or Japanese on a Japanese client (core/lang.lua: t and
    f); ids stay English, so a control keeps its state when the language changes.
    Names the game gives (a trust's, your pet's, the mob's) are Shift-JIS on a
    Japanese client: drawn through lang.text, kept as they are for `act`.
]]--

local imgui = require('imgui')
local kit = require('ui.kit')
local lang = require('core.lang')
local LIMITS = require('ui.model').REMOTE_SET  -- each setting's range, as a session takes it from another
local util = require('core.util')

local window = {}

local P, S = kit.P, kit.S
local BODY, SMALL = kit.BODY, kit.SMALL
local t, f, game_text = lang.t, lang.f, lang.text

-- { label, key, min, max, help } for view.ui's HUD sizes, in pixels: General's, Party's, Pet's, then Alliance /
-- Tracked's.
local OFFSET_HELP = 'Pixels in from the HP bar\'s left edge, to stagger the bars.'
local PET_OFFSET_HELP = 'Pixels in from the cards\' left edge, to indent or stagger the bars.'
local UI_SLIDERS = {
    { 'Icon size', 'icon_size', 8, 64, 'Pixels: run and the cog on your bar and on each other Sidekick session\'s, in '
        .. 'your party, alliance or tracked; at most half the bar\'s width each. Taller than the bar, they spill past it.' },
    { 'Spacing', 'gap', 0, 40, 'Pixels between members.' },
    { 'Name text size', 'name_size', 8, 64, 'Pixels: the name on each card\'s HP bar.' },
    { 'Slot text size', 'text_size', 8, 48, 'Pixels: the slot on each card (ME, P1-P5); the title, its close button and '
        .. 'the action labels too.' },
    { 'HP bar width', 'hp_width', 80, 600, 'Pixels.' },
    { 'HP bar height', 'hp_height', 10, 120, 'Pixels.' },
    { 'MP bar width', 'mp_width', 80, 600, 'Pixels.' },
    { 'MP bar height', 'mp_height', 4, 80, 'Pixels.' },
    { 'MP bar offset', 'mp_offset', 0, 300, OFFSET_HELP },
    { 'TP bar width', 'tp_width', 80, 600, 'Pixels: its three parts, 1000 TP each, together.' },
    { 'TP bar height', 'tp_height', 4, 80, 'Pixels.' },
    { 'TP bar offset', 'tp_offset', 0, 300, OFFSET_HELP },
    { 'HP bar width', 'pet_hp_width', 80, 600, 'Pixels.' },
    { 'HP bar height', 'pet_hp_height', 4, 80, 'Pixels.' },
    { 'HP bar offset', 'pet_hp_offset', 0, 300, PET_OFFSET_HELP },
    { 'MP bar width', 'pet_mp_width', 80, 600, 'Pixels.' },
    { 'MP bar height', 'pet_mp_height', 4, 80, 'Pixels.' },
    { 'MP bar offset', 'pet_mp_offset', 0, 300, PET_OFFSET_HELP },
    { 'TP bar width', 'pet_tp_width', 80, 600, 'Pixels: its three parts, 1000 TP each, together.' },
    { 'TP bar height', 'pet_tp_height', 4, 80, 'Pixels.' },
    { 'TP bar offset', 'pet_tp_offset', 0, 300, PET_OFFSET_HELP },
    { 'Name/slot text size', 'ally_text_size', 8, 48, 'Pixels: the slot and name on each alliance member\'s and '
        .. 'tracked player\'s row, and on a pet\'s card.' },
    { 'HP bar width', 'ally_hp_width', 80, 600, 'Pixels.' },
    { 'HP bar height', 'ally_hp_height', 4, 80, 'Pixels.' },
    { 'MP bar width', 'ally_mp_width', 80, 600, 'Pixels: the thin MP bar under the row of an alliance member or '
        .. 'tracked player with MP (a tracked player\'s while another Sidekick session gives it).' },
    { 'MP bar height', 'ally_mp_height', 2, 80, 'Pixels.' },
    { 'MP bar offset', 'ally_mp_offset', 0, 300, OFFSET_HELP },
    -- The buff icons' (ui.buff_icons); a sixth field is the value when there is none, where the least isn't.
    { 'Buff icon size', 'buff_size', 8, 64, 'Pixels: each buff icon along the top of a party card\'s HP bar.' },
    { 'Buff icon height', 'buff_offset', -64, 64, 'Pixels: 0 centres the icons on the HP bar\'s top edge, half over '
        .. 'the bar. Above 0 raises them, up past the bar; below 0 lowers them into it.', 0 },
    { 'Timer text size', 'buff_timer_size', 8, 32,
      'Pixels: the time on each buff\'s icon, and the count of those past the bar\'s end (+N).' },
}
local UI_SLIDER = {}  -- by key
for _, l in ipairs(UI_SLIDERS) do UI_SLIDER[l[2]] = l end

local JOINED = { party = '  (in your party)', alliance = '  (in your alliance)' }  -- a tracked player's note

local act                    -- this frame's actions (another session's, while drawing its Sidekick Settings)
local settings_open = false  -- Sidekick Settings shown: view.ui.settings, and a cog's click from that same frame
local profile_names = {}     -- per Sidekick Settings window ('' for yours, else the session's name), this session only:
                             -- { typed = { name }, shown }, the name filled in again when the profile loaded changes
local panes = {}             -- per Sidekick Settings window: { page, folded = { [section id] = true }, debuff = slot }
local user_scale = 1         -- Sidekick Settings' size (view.ui.scale), taken up while nothing is held

-- HUD -----------------------------------------------------------------------------

local HUD_PAD, BAR_GAP, ROUND = 8, 3, 4  -- the panel's padding, between bars, the bars' corners (pixels)
local BAR_FILL = 0.7                     -- the fill lets the game show through, as the reference bar
local BAR_TRACK_A = 0.7                  -- bar background stays at 70%: gray hovered, black while not
local BAR_EDGE = 1                       -- the stroke around each bar
local BAR_EDGE_A = 0.7                   -- that stroke is black at 70%, and it does not fade with the panel
local BAR_OFF = '#0c0c0c'                -- the background while the pointer is off the panel; the stroke is always this
local PET_WELL = '#C2FFFF'               -- your pet's name over 75% HP, where a member's is white
local TITLE = 'Sidekick'

-- The HP bars' job colours and glow, together: the file's main chunk is near Lua's 200 locals.
local hpbar = {}

-- Job colours (ui.job_colors), by job id: WoW's raid frame colour of the class nearest the job where one is, a colour
-- of its own where none is, no two alike.
hpbar.COLORS = {
    [1] = '#C69B6D',   -- WAR  tan        (Warrior)
    [2] = '#00FF98',   -- MNK  jade       (Monk)
    [3] = '#FFFFFF',   -- WHM  white      (Priest)
    [4] = '#3FC7EB',   -- BLM  light blue (Mage)
    [5] = '#C41E3A',   -- RDM  crimson    (Death Knight)
    [6] = '#FFF468',   -- THF  yellow     (Rogue)
    [7] = '#F48CBA',   -- PLD  pink       (Paladin)
    [8] = '#A330C9',   -- DRK  purple     (Demon Hunter)
    [9] = '#FF7C0A',   -- BST  orange     (Druid)
    [10] = '#E040E0',  -- BRD  magenta
    [11] = '#AAD372',  -- RNG  green      (Hunter)
    [12] = '#F24B2A',  -- SAM  vermilion
    [13] = '#7A5C7A',  -- NIN  dusk plum
    [14] = '#33937F',  -- DRG  teal       (Evoker)
    [15] = '#8788EE',  -- SMN  lavender   (Warlock)
    [16] = '#0070DD',  -- BLU  blue       (Shaman)
    [17] = '#A67C00',  -- COR  old gold
    [18] = '#FFC8A8',  -- PUP  porcelain
    [19] = '#FF3399',  -- DNC  hot pink
    [20] = '#6A2EF0',  -- SCH  violet
    [21] = '#2EB84A',  -- GEO  leaf green
    [22] = '#9CF5F5',  -- RUN  ice
}
hpbar.UNKNOWN = '#8E929A'  -- a job not known, with Job colors on: a grey no job has, so it can't pass for one

-- Where a member's subjob colour goes on its HP bar (ui.split), in the order Sidekick Settings lists them.
hpbar.SPLITS = { { key = 'diagonal', label = 'Diagonal' }, { key = 'horizontal', label = 'Horizontal' },
                 { key = 'vertical', label = 'Vertical' } }
hpbar.SPLIT = {}  -- by key
for _, s in ipairs(hpbar.SPLITS) do hpbar.SPLIT[s.key] = s end

-- The HP glow (ui.hp_glow): TargetBar's lock-on fringe (addons/ashita/TargetBar: LOCK_GLOW, draw_lock), the bar's rounded
-- rect grown a pixel at a time in 1px strokes fading out, { pixels out, alpha }, the last on the bar's own edge. Its
-- colour and strength go with the name's at that HP: yellow at a third from 75%, orange at two thirds from 50%, and
-- TargetBar's red whole from 25%.
hpbar.GLOW_RINGS = { { 4, 0.14 }, { 3, 0.22 }, { 2, 0.34 }, { 1, 0.50 }, { 0, 0.72 } }
hpbar.GLOW_RED = '#FF4A40'

local HUD_FLAGS = ImGuiWindowFlags_NoTitleBar + ImGuiWindowFlags_NoResize + ImGuiWindowFlags_NoScrollbar
    + ImGuiWindowFlags_NoScrollWithMouse + ImGuiWindowFlags_AlwaysAutoResize + ImGuiWindowFlags_NoBackground
    + ImGuiWindowFlags_NoBringToFrontOnFocus

-- The title's tooltip: the job, what automation is doing, and what may hold it up.
local function status_tip(view)
    local s = view.status
    local lines = { view.job, ('%s: %s'):format(t(s.state), s.text) }
    if view.profiles.active then lines[1] = f('%s  (profile %s)', view.job, view.profiles.active) end
    if s.dim then lines[#lines + 1] = ('(%s)'):format(s.dim) end
    if view.held then lines[#lines + 1] = f('Queued: %s (%ds)', view.held.command, view.held.left) end
    if #view.flags > 0 then
        local flags = {}
        for i, flag in ipairs(view.flags) do flags[i] = t(flag) end
        lines[#lines + 1] = '[' .. table.concat(flags, '] [') .. ']'
    end
    for _, e in ipairs({ { 'Target', view.bt }, { 'Pet', view.pet } }) do
        if e[2] then lines[#lines + 1] = ('%s: %s  %d%%  %s'):format(t(e[1]), game_text(e[2].name), e[2].hpp, e[2].dist) end
    end
    return table.concat(lines, '\n')
end

local function member_tip(p)
    local notes = {}
    if p.kind == 'trust' or p.kind == 'tracked' or p.kind == 'alliance' then notes[#notes + 1] = t(p.kind) end
    if p.job then notes[#notes + 1] = p.job end
    if not (p.alive or p.away) then notes[#notes + 1] = t('KO') end
    if p.away then notes[#notes + 1] = t('away') end
    local line = ('HP %d%%'):format(p.hpp) .. (p.uses_mp and ('  MP %d%%'):format(p.mpp) or '')
        .. (p.kind ~= 'tracked' and ('  TP %d'):format(p.tp) or '')  -- a tracked player's can't be read
    if p.dist ~= '' and not p.away then line = line .. '  ' .. p.dist end
    local name = game_text(p.name)
    local lines = { #notes > 0 and ('%s (%s)'):format(name, lang.list(notes)) or name, line }
    if p.buffs_all ~= '' then lines[#lines + 1] = p.buffs_all end
    return table.concat(lines, '\n')
end

-- A pet's tooltip: its MP % and TP only while known (another session's, once its file names that pet), its MP %
-- only while it has MP.
local function pet_tip(pet)
    if not pet.pools then return f('%s (pet)\nHP %d%%  %s', game_text(pet.name), pet.hpp, pet.dist) end
    if not pet.uses_mp then return f('%s (pet)\nHP %d%%  TP %d  %s', game_text(pet.name), pet.hpp, pet.tp, pet.dist) end
    return f('%s (pet)\nHP %d%%  MP %d%%  TP %d  %s', game_text(pet.name), pet.hpp, pet.mpp, pet.tp, pet.dist)
end

-- One pixel row of a two-colour fill, at (x, y): from `lx` to `rx` across it, `main` up to `a`, `sub` from `b`, and
-- between them the blend, which ImGui shades from one end's colour to the other's.
function hpbar.span(dl, x, y, lx, rx, a, b, main, sub, alpha)
    if rx <= lx then return end
    if a > lx then dl:AddRectFilled({ x + lx, y }, { x + math.min(rx, a), y + 1 }, kit.u32(main, alpha)) end
    local u0, u1 = math.max(lx, a), math.min(rx, b)
    if u1 > u0 then
        local c0 = kit.u32(kit.mix(main, sub, (u0 - a) / (b - a)), alpha)
        local c1 = kit.u32(kit.mix(main, sub, (u1 - a) / (b - a)), alpha)
        dl:AddRectFilledMultiColor({ x + u0, y }, { x + u1, y + 1 }, c0, c1, c1, c0)
    end
    if rx > b then dl:AddRectFilled({ x + math.max(lx, b), y }, { x + rx, y + 1 }, kit.u32(sub, alpha)) end
end

-- A fill fw by h from (x, y) in two colours, `c` = { main, sub, split, blend }: a pixel row at a time, as ImGui's
-- gradient has no rounded corners. The rows within `r` of the top and the bottom are set in to the corners' arcs (as
-- auctionhouse-vanacore's aurora is): the left ones always, the right ones only when `full`, as a solid fill's.
-- Diagonal: main above a 45° line down from the fill's top-right corner, sub below; the blend (0 to 100) fades across
-- it, up to a bar's height each way. Horizontal: main over sub, the fade centred on the bar's middle, up to its whole
-- height. Vertical: main then sub, the fade centred on the fill's middle, up to its whole width. A blend of 0 is a hard
-- edge, softened by half a pixel each way.
function hpbar.two_fill(dl, x, y, fw, h, r, full, c, alpha)
    local k = c.blend / 100
    h = math.floor(h)
    for dy = 0, h - 1 do
        local v = dy + 0.5  -- the row's middle
        local yc = dy < r and r - v or dy >= h - r and v - (h - r) or nil
        local ins = yc and r - math.sqrt(math.max(0, r * r - yc * yc)) or 0
        local lx, rx = ins, fw - (full and ins or 0)
        if c.split == 'horizontal' then
            local half = math.max(0.5, k * h / 2)
            local color = kit.mix(c.main, c.sub, (v - (h / 2 - half)) / (2 * half))
            if rx > lx then dl:AddRectFilled({ x + lx, y + dy }, { x + rx, y + dy + 1 }, kit.u32(color, alpha)) end
        elseif c.split == 'vertical' then
            local half = math.max(0.5, k * fw / 2)
            hpbar.span(dl, x, y + dy, lx, rx, fw / 2 - half, fw / 2 + half, c.main, c.sub, alpha)
        else
            local half = math.max(0.5, k * h)
            hpbar.span(dl, x, y + dy, lx, rx, fw - half - v, fw + half - v, c.main, c.sub, alpha)
        end
    end
end

-- A track at (x, y), w by h, `filled` (0 to 1) of it in `color`: a colour, or a two-colour fill's table
-- (hpbar.two_fill).
-- The whole bar has a background at 70% that does not fade with the panel: gray while the pointer is over
-- it (`chrome` 1), near-black while not. A 1px stroke in that same near-black, at 70%, sits on the edge.
-- The fill is at 70% too.
local function track(dl, x, y, w, h, filled, color, alpha, chrome)
    local r = math.min(ROUND, math.floor(h / 2))
    kit.fill(dl, x, y, w, h, kit.mix(BAR_OFF, P.track, chrome), r, BAR_TRACK_A)
    local fw = util.clamp(util.round(w * filled), 0, w)
    if fw > 0 and type(color) == 'table' then
        hpbar.two_fill(dl, x, y, fw, h, math.min(r, fw / 2), fw >= w, color, alpha * BAR_FILL)
    elseif fw > 0 then
        kit.fill(dl, x, y, fw, h, color, math.min(r, fw / 2), alpha * BAR_FILL, fw < w and kit.LEFT_CORNERS or nil)
    end
    kit.outline(dl, x, y, w, h, BAR_OFF, r, BAR_EDGE_A, BAR_EDGE)
end

-- A bar: `pct` of its track filled (eased, by `id`).
local function bar(dl, id, x, y, w, h, pct, color, alpha, chrome)
    track(dl, x, y, w, h, kit.ease(id, util.clamp(pct, 0, 100) / 100, 12), color, alpha, chrome)
end

local TIER, TIERS = 1000, 3  -- TP: a weapon skill's worth, and how many stand

-- The TP bar: a track per 1000 TP side by side, each filling once the one before is full (eased, by `id`); the one
-- still filling is drawn faint, as Floaties draws it.
local function tp_bar(dl, id, x, y, w, h, tp, alpha, chrome)
    local tiers = kit.ease(id, util.clamp(tp, 0, TIER * TIERS) / TIER, 12)
    local tw = (w - (TIERS - 1) * BAR_GAP) / TIERS
    for i = 1, TIERS do
        local filled = util.clamp(tiers - (i - 1), 0, 1)
        local tx = util.round(x + (i - 1) * (tw + BAR_GAP))
        track(dl, tx, y, util.round(x + i * tw + (i - 1) * BAR_GAP) - tx, h, filled, P.tp,
            (filled < 1 and 0.5 or 1) * alpha, chrome)
    end
end

-- A round button s across at (x, y): `lit` (running, its settings shown) fills it in the accent. Returns clicked,
-- hovered.
local function disc_button(id, x, y, s, glyph, lit, help)
    local hovered, clicked = kit.hit(id, x, y, s, s)
    kit.tip(help)
    local dl = imgui.GetWindowDrawList()
    local disc = lit and (hovered and P.accent2 or P.accent) or (hovered and P.accent_lo or P.well)
    kit.circle(dl, x + s / 2, y + s / 2, s / 2, disc)
    kit.icon(dl, glyph, x + s / 2, y + s / 2, s * 0.62, lit and P.ink or P.text, 1, disc)
    return clicked, hovered
end

-- A character's act: yours, or another session's (`c.remote`), made only when it's used.
local function act_of(c) return c.remote and act.remote(c.name) or act end

-- A character's run button at (x, y) and its cog `gap` right of it, each `s` across, by the ids in `ids`: `c` is
-- { name, running, shown (its Sidekick Settings), remote (nil for yours) }. `lit`: the run button is lit while it
-- runs; `tip`: your own cog's tooltip. Returns whether either is hovered.
local function run_and_cog(c, ids, x, y, s, gap, lit, tip)
    local help = c.remote and f(c.running and 'Stop %s\'s automation' or 'Start %s\'s automation', c.name)
        or t(c.running and 'Stop automation' or 'Start automation')
    local run, over_run = disc_button(ids[1], x, y, s, c.running and 'stop' or 'play', lit and c.running, help)
    if run then act_of(c).run(not c.running) end
    local cog, over_cog = disc_button(ids[2], x + s + gap, y, s, 'cog', c.shown,
        c.remote and f('Settings for %s', c.name) or t(tip))
    if cog and c.remote then act.watch(c.name, not c.shown)
    elseif cog then
        settings_open = not settings_open
        act.settings(settings_open)
    end
    return over_run or over_cog
end

-- Tracker's close: an X, dim until the pointer is on it, then rose. No disc behind it.
local function close_mark(id, cx, cy, box, alpha)
    local hovered, clicked = kit.hit(id, cx - box / 2, cy - box / 2, box, box)
    kit.icon(imgui.GetWindowDrawList(), 'close', cx, cy, box * 0.72, hovered and P.rose or P.dim, alpha)
    return clicked, hovered
end

-- "Sidekick", then close (s pixels across); the title's hover area says what automation is doing.
-- Both fade with the panel (`chrome`).
local function title_row(dl, view, ts, x0, y0, pw, th, s, chrome)
    local font = kit.fonts.semi
    local _, h = kit.measure(TITLE, font, ts)
    kit.halo(dl, x0 + HUD_PAD, y0 + (th - h) / 2, TITLE, P.white, font, ts, chrome)
    local cx, cy = x0 + pw - HUD_PAD - s / 2, y0 + th / 2
    imgui.SetCursorScreenPos({ x0, y0 })
    imgui.Dummy({ cx - s / 2 - x0, th })
    kit.tip(status_tip(view))
    local clicked = close_mark('##sk_close', cx, cy, s, chrome)
    kit.tip(t('Close (/sk hud opens it again)'))
    if clicked then act.close() end  -- Sidekick Settings stay: /sk has them
end

-- Run and the cog on an HP bar `w` wide and `h` high: `ui.icon_size` across, at most half the bar's width each.
-- Returns their size and their top's offset from the bar's: their bottom 2 up from the bar's (out of the way of the
-- buff icons along its top), or once they're taller than the bar less that margin, centred on it, spilling past it
-- above and below.
local function icon_box(ui, w, h)
    local s = math.min(ui.icon_size, math.floor((w - 8) / 2))
    return s, math.max(math.floor((h - s) / 2), h - s - 2)
end

-- Run and the cog at the bottom right of the HP bar of your card, or of another session's card or row: line `l`, its
-- bar's left at `x`, its top at `y`. Returns whether one is hovered, so the line's own tooltip gives way.
local function line_icons(view, l, x, y)
    local p, r = l.p, l.p.session
    local c = r and { name = r.name, running = r.running, shown = r.open, remote = r }
        or { name = p.name, running = view.status.running, shown = settings_open }
    local id = r and ('_' .. r.name) or ''
    return run_and_cog(c, { '##sk_run' .. id, '##sk_cog' .. id }, x + l.bar_w - 6 - l.icon * 2, y + l.icon_dy, l.icon,
        4, true, 'Settings')
end

-- The name on an HP bar. Over 75% it stays `well` (white, unless given); at 75% it turns yellow, at 50% orange and at
-- 25% red. Away, it greys with the bars.
local function name_color(p, well)
    if p.away then return P.dim end
    local hpp = p.hpp or 100
    if hpp <= 25 then return P.red end
    if hpp <= 50 then return P.orange end
    if hpp <= 75 then return P.yellow end
    return well or P.white
end

-- A slot (ME, P1, B0, T1, PET): white, grey away as the rest of its line.
local function slot_color(p) return p.away and P.dim or P.white end

-- What line `p`'s HP bar is filled with: the HUD's red, or with Job colors on its main job's colour (a pet's line
-- carries its owner's), blended into its subjob's with Subjob color on (`ui.split`, `ui.blend`; a pet has none). A
-- job the palette doesn't know, or none known, is grey (hpbar.UNKNOWN).
function hpbar.paint(ui, p)
    if not ui.job_colors then return P.hp end
    local main = hpbar.COLORS[p.main or 0]
    if not main then return hpbar.UNKNOWN end
    local sub = ui.sub_colors and hpbar.COLORS[p.sub or 0]
    if not sub then return main end
    return { main = main, sub = sub, split = ui.split, blend = ui.blend }
end

-- The HP glow round line `p`'s HP bar, w by h at (x, y), with `ui.hp_glow` on: from 75% HP down, as its name changes
-- colour (hpbar.GLOW_RINGS). None on one away (its HP is stale), dead, or at 0% (a pet). Drawn after the bar, before
-- what goes under it, and outside it: in the panel's padding (HUD_PAD) or the gap to the next bar, so nothing moves.
function hpbar.glow(dl, ui, x, y, w, h, p)
    local hpp = p.hpp or 100
    if not ui.hp_glow or p.away or p.alive == false or hpp <= 0 or hpp > 75 then return end
    local color, strength = P.yellow, 0.333
    if hpp <= 25 then color, strength = hpbar.GLOW_RED, 1
    elseif hpp <= 50 then color, strength = P.orange, 0.666 end
    local r0 = math.min(ROUND, math.floor(h / 2), math.floor(w / 2))
    for _, ring in ipairs(hpbar.GLOW_RINGS) do
        local e = ring[1]
        local r = math.min(r0 + e, math.floor((h + e * 2) / 2), math.floor((w + e * 2) / 2))
        kit.outline(dl, x - e, y - e, w + e * 2, h + e * 2, color, r, ring[2] * strength)
    end
end

-- The buff icons (ui.buff_icons): a row of each party card's statuses (view.party[i].statuses) along its HP bar's top
-- edge, from its left, the closest to wearing off first, `ui.buff_size` across and `GAP` apart, their middles
-- `ui.buff_offset` above that edge (into the bar below 0); on each the time it has left: yours (ui.buff_timers), and
-- with ui.buff_party_timers others' where known, an estimate. Drawn last of the HUD, over the bars and the names, and
-- short of run and the cog where they're at its height; a tooltip, a window of its own, still goes over them. Once
-- they're past the bar's end (or those buttons) the last place, on a
-- dark square, says how many more there are (+N), and its tooltip lists those, each icon with its time and its name.
-- `PAD` is kept clear round the row: your card comes down for it to clear the title row by that much. One table, as
-- hpbar is.
local buffrow = { icons = require('core.icons'), GAP = 2, PAD = 2, KINDS = { self = true, party = true, trust = true } }

-- Seconds as the largest whole unit, the rest dropped: 3h, 25m, 47s (never 0m 32s).
function buffrow.left(sec)
    sec = math.max(0, math.floor(sec))
    if sec >= 3600 then return math.floor(sec / 3600) .. 'h' end
    if sec >= 60 then return math.floor(sec / 60) .. 'm' end
    return sec .. 's'
end

-- Whether line `l` has a row: a party card (yours, a party member's, a trust's), with Buff icons on. Not a pet's
-- card, nor an alliance member's or tracked player's row.
function buffrow.on(ui, l)
    return ui.buff_icons and not l.row and not l.pet and buffrow.KINDS[l.p.kind] == true
end

-- How far a row reaches above its bar's top, and below it (0 when it doesn't), with `PAD` round it: from the settings
-- alone, so a card stays put as statuses come and go. Its text counts too once it's taller than the icons: a time
-- stands on its icon's bottom, the +N is centred on its place.
function buffrow.reach(ui)
    local s = ui.buff_size
    local _, th = kit.measure('0', kit.fonts.semi, ui.buff_timer_size)
    local up, down = math.max(s / 2, th - s / 2) + buffrow.PAD, math.max(s / 2, th / 2) + buffrow.PAD
    return math.max(0, math.ceil(ui.buff_offset + up)), math.max(0, math.ceil(down - ui.buff_offset))
end

-- The seconds status `it` has left, as the row goes by them: yours always (the client's own timers), another's estimate
-- only with Party buff timers on. nil for one with none.
function buffrow.ends(ui, it)
    if it.left and (not it.estimated or ui.buff_party_timers) then return it.left end
end

-- `list` with the closest to wearing off first, those with no time after them, each kind in the order given.
function buffrow.sorted(ui, list)
    local keyed = {}
    for i, it in ipairs(list) do keyed[i] = { it = it, i = i, ends = buffrow.ends(ui, it) } end
    table.sort(keyed, function (a, b)
        if (a.ends == nil) ~= (b.ends == nil) then return a.ends ~= nil end
        if a.ends and a.ends ~= b.ends then return a.ends < b.ends end
        return a.i < b.i
    end)
    local out = {}
    for i, k in ipairs(keyed) do out[i] = k.it end
    return out
end

-- The time drawn on status `it`'s icon, or nil: yours with Buff timers on, another's estimate with Party buff timers.
function buffrow.shown(ui, it)
    if not it.left then return nil end
    if it.estimated then return ui.buff_party_timers and buffrow.left(it.left) or nil end
    return ui.buff_timers and buffrow.left(it.left) or nil
end

-- A status's tooltip: its name, and the time it has left as the row goes by it (buffrow.ends), an estimate after a ~.
function buffrow.tip(ui, it)
    local left = buffrow.ends(ui, it)
    if not left then return it.name end
    return ('%s  %s%s'):format(it.name, it.estimated and '~' or '', buffrow.left(left))
end

-- Status `it`'s icon, s across at (x, y); a dark square in its place while its texture can't be had.
function buffrow.icon(dl, it, x, y, s)
    local tex = buffrow.icons.status(it.id)
    if tex and pcall(function () dl:AddImage(tex, { x, y }, { x + s, y + s }, { 0, 0 }, { 1, 1 }, 0xFFFFFFFF) end) then
        return
    end
    local r = math.min(ROUND, math.floor(s / 4))
    kit.fill(dl, x, y, s, s, P.well, r, 0.85)
    kit.outline(dl, x, y, s, s, BAR_OFF, r, BAR_EDGE_A)
end

-- Status `it`'s icon, s across at (x, top), with its time on it (buffrow.shown).
function buffrow.paint(dl, ui, it, x, top, s)
    buffrow.icon(dl, it, x, top, s)
    local text = buffrow.shown(ui, it)
    if text then
        local font, px = kit.fonts.semi, ui.buff_timer_size
        local tw, th = kit.measure(text, font, px)
        kit.halo(dl, x + (s - tw) / 2, top + s - th, text, P.white, font, px)
    end
end

-- The +N's tooltip: the statuses the row had no room for (`rest`), one to a line, each icon with its time on it and its
-- name after it, in the tooltip's text.
buffrow.LINE_GAP, buffrow.NAME_GAP = 4, 6

function buffrow.rest(ui, rest)
    local s, font, px = ui.buff_size, kit.fonts.text, S(SMALL + 0.5)
    local w = 0
    for _, it in ipairs(rest) do w = math.max(w, (kit.measure(it.name, font, px))) end
    kit.tooltip_draw(function (dl, x, y)
        for i, it in ipairs(rest) do
            local top = y + (i - 1) * (s + buffrow.LINE_GAP)
            buffrow.paint(dl, ui, it, x, top, s)
            kit.text_mid(dl, x + s + buffrow.NAME_GAP, top + s / 2, it.name, P.text, font, px)
        end
    end, s + buffrow.NAME_GAP + math.ceil(w), #rest * (s + buffrow.LINE_GAP) - buffrow.LINE_GAP)
end

-- Line `l`'s row, its HP bar's left at x and its top at y. As many as fit across the bar, short of run and the cog
-- where any line's (`lines`, the HUD's) are at the row's height (a click there is theirs: the icons take none); past
-- that, the last place says how many more (+N) on a dark square, at the timers' size, and its tooltip lists them.
-- Hovered by the mouse alone (no item: dragging the HUD by an icon still moves it): each icon's tooltip its name and time.
function buffrow.draw(dl, ui, l, x, y, lines)
    local list = l.p.statuses
    if not (list and list[1]) then return end
    list = buffrow.sorted(ui, list)
    local s, gap = ui.buff_size, buffrow.GAP
    local top, room = math.floor(y - ui.buff_offset - s / 2), l.bar_w
    for _, o in ipairs(lines) do  -- every line's bar starts at x; `y - l.top` is the HUD's top
        local by = y - l.top + o.top + (o.icon_dy or 0)
        if o.icon and top < by + o.icon and top + s > by then room = math.min(room, o.bar_w - 6 - 2 * o.icon - gap) end
    end
    local fit = math.max(1, math.floor((room + gap) / (s + gap)))
    local shown = #list > fit and fit - 1 or #list
    for i = 1, shown do
        local ix = x + (i - 1) * (s + gap)
        buffrow.paint(dl, ui, list[i], ix, top, s)
        if kit.over(ix, top, s, s) then kit.tooltip(buffrow.tip(ui, list[i])) end
    end
    if shown == #list then return end
    local ix, rest = x + shown * (s + gap), {}
    for i = shown + 1, #list do rest[#rest + 1] = list[i] end
    local r = math.min(ROUND, math.floor(s / 4))
    kit.fill(dl, ix, top, s, s, BAR_OFF, r, 0.75)
    kit.outline(dl, ix, top, s, s, BAR_OFF, r, BAR_EDGE_A)
    local more, font, px = '+' .. #rest, kit.fonts.semi, ui.buff_timer_size
    local mw, mh = kit.measure(more, font, px)
    kit.halo(dl, ix + (s - mw) / 2, top + (s - mh) / 2, more, P.white, font, px)
    if kit.over(ix, top, s, s) then buffrow.rest(ui, rest) end
end

-- A member's card, line `l`, at (x, y): the HP bar over the MP bar over the TP bar, the MP and TP bars each its
-- offset in from the HP bar's left, the name on the first and the slot on the last (`ui.show_slot`), the % of each
-- (TP's number) only in its tooltip. `l.no_mp` leaves the MP bar out, the TP bar up under the HP bar. The name turns
-- yellow at 75% HP, orange at 50% and red at 25%. Away, the bars fade and the text greys. `l.id` keeps the bars'
-- eased fills apart.
local function card(dl, ui, l, x, y, chrome)
    local p, id = l.p, l.id
    local fx, mp_top = x + HUD_PAD, y + ui.hp_height + BAR_GAP
    local tp_top = l.no_mp and mp_top or mp_top + ui.mp_height + BAR_GAP
    local fade = p.away and 0.45 or 1
    bar(dl, 'hp.' .. id, fx, y, ui.hp_width, ui.hp_height, p.hpp, hpbar.paint(ui, p), fade, chrome)
    hpbar.glow(dl, ui, fx, y, ui.hp_width, ui.hp_height, p)
    if not l.no_mp then
        bar(dl, 'mp.' .. id, fx + ui.mp_offset, mp_top, ui.mp_width, ui.mp_height, p.mpp, P.mp, fade, chrome)
    end
    tp_bar(dl, 'tp.' .. id, fx + ui.tp_offset, tp_top, ui.tp_width, ui.tp_height, p.tp, fade, chrome)
    local font, name = kit.fonts.semi, game_text(p.name)
    if l.icon then name = kit.fit(name, l.bar_w - 16 - 2 * l.icon, font, ui.name_size) end  -- ends 4 short of run
    local _, nh = kit.measure(name, font, ui.name_size)
    kit.halo(dl, fx + 6, y + ui.hp_height - nh, name, name_color(p), font, ui.name_size)
    if not ui.show_slot then return end
    local _, th = kit.measure(p.tag, font, ui.text_size)
    kit.halo(dl, fx + ui.tp_offset + 6, tp_top + (ui.tp_height - th) / 2, p.tag, slot_color(p), font, ui.text_size)
end

-- A pet's card, line `l`, at (x, y), yours or another session's: its HP bar over its MP bar over its TP bar, each
-- sized by Pet's settings and its offset in from the cards' left, its name on the first and its slot (PET) on the
-- last, at the rows' text size; `l.no_mp` leaves the MP bar out, as a card's. The name is coloured as a card's, but
-- pale cyan while healthy. `l.id` keeps the bars' eased fills apart.
local function pet_card(dl, ui, l, x, y, chrome)
    local p, id, ts, fx = l.p, l.id, ui.ally_text_size, x + HUD_PAD
    local hx, tx, hh, th = fx + ui.pet_hp_offset, fx + ui.pet_tp_offset, ui.pet_hp_height, ui.pet_tp_height
    local mp_top = y + hh + BAR_GAP
    local tp_top = l.no_mp and mp_top or mp_top + ui.pet_mp_height + BAR_GAP
    bar(dl, 'hp.' .. id, hx, y, ui.pet_hp_width, hh, p.hpp, hpbar.paint(ui, p), 1, chrome)
    hpbar.glow(dl, ui, hx, y, ui.pet_hp_width, hh, p)
    if not l.no_mp then
        bar(dl, 'mp.' .. id, fx + ui.pet_mp_offset, mp_top, ui.pet_mp_width, ui.pet_mp_height, p.mpp, P.mp, 1, chrome)
    end
    tp_bar(dl, 'tp.' .. id, tx, tp_top, ui.pet_tp_width, th, p.tp, 1, chrome)
    local font, name = kit.fonts.semi, game_text(p.name)
    local _, nh = kit.measure(name, font, ts)
    kit.halo(dl, hx + 6, y + (hh - nh) / 2, name, name_color(p, PET_WELL), font, ts)
    if not ui.show_slot then return end
    local _, sh = kit.measure(p.tag, font, ts)
    kit.halo(dl, tx + 6, tp_top + (th - sh) / 2, p.tag, slot_color(p), font, ts)
end

-- A row's MP strip (`l.mp_strip`) sits this far under its HP bar: closer than the rows are, so it reads as its row's.
local STRIP_GAP = 1

-- An alliance member's or tracked player's row, line `l`, its bar's top at `top`: a thin HP bar with the slot
-- (`ui.show_slot`) and the name on it, the name coloured as a card's, its HP % only in its tooltip; under it a thin
-- MP bar (`l.mp_strip`: one with MP), sized by `ui.ally_mp_*`, `ally_mp_offset` in from the HP bar's left. No TP:
-- the alliance's isn't drawn, a tracked player's can't be read.
local function row(dl, ui, l, x, top, chrome)
    local p, ts, h = l.p, ui.ally_text_size, ui.ally_hp_height
    local fx, font, name = x + HUD_PAD, kit.fonts.semi, game_text(p.name)
    local fade = p.away and 0.45 or 1
    bar(dl, 'hp.' .. l.id, fx, top, ui.ally_hp_width, h, p.hpp, hpbar.paint(ui, p), fade, chrome)
    hpbar.glow(dl, ui, fx, top, ui.ally_hp_width, h, p)
    if l.mp_strip then
        bar(dl, 'mp.' .. l.id, fx + ui.ally_mp_offset, top + h + STRIP_GAP, ui.ally_mp_width, ui.ally_mp_height, p.mpp,
            P.mp, fade, chrome)
    end
    local nx = fx + 6
    if ui.show_slot then
        local _, th = kit.measure(p.tag, font, ts)
        kit.halo(dl, nx, top + (h - th) / 2, p.tag, slot_color(p), font, ts)
        nx = nx + kit.measure(p.tag .. ' ', font, ts)
    end
    local _, nh = kit.measure(name, font, ts)
    kit.halo(dl, nx, top + (h - nh) / 2, name, name_color(p), font, ts)
end

local ADD_TRACKED = 'Add Tracked'
local asked  -- the target Add Tracked was clicked for, while still your target and not yet shown tracked

-- Your target while Add Tracked is up for them: not once it's clicked, as the snapshot that shows them tracked comes up
-- to a tenth of a second later, and a second click then would /check them again.
local function trackable(view)
    local who = view.track.target
    return who ~= asked and who or nil
end

-- The Add Tracked pill `ph` high, its words at `px`: its width, then from its left its words' and its icon's, and the
-- icon's size (the pill's height less a margin above and below, that margin after it too).
local function add_tracked_size(ph, px)
    local margin, lead = util.round(ph * 0.12), util.round(ph * 0.36)
    local icon = ph - margin * 2
    local ix = lead + math.ceil(kit.measure(t(ADD_TRACKED), kit.fonts.semi, px)) + util.round(ph * 0.23)
    return ix + icon + margin, lead, ix, icon
end

-- Add Tracked at (x, y), `ph` high with its words at `px`, then Material Design's plus-circle: a pill in vana's pill
-- colours, lit under the pointer. A click anywhere on it tracks `who`, your target, as Tracked's Track button does.
-- Each target's its own control, as there: a new one's pill starts unlit, not as the last was left when clicked.
local function add_tracked(id, x, y, ph, px, who)
    id = id .. '_' .. who
    local w, lead, ix, icon = add_tracked_size(ph, px)
    local hovered, clicked, held = kit.hit(id, x, y, w, ph)
    kit.tip(f('Track %s', who) .. '\n'
        .. t('Heal, clear, raise and buff them too, with what reaches outside the party. This session only.'))
    local lit = kit.ease(id, hovered and 1 or 0, 22)
    local body = kit.mix(kit.mix(P.accent_bg, P.accent_lo, lit * 0.6), '#000000', held and 0.15 or 0)
    local fg, dl, cy = kit.mix(P.accent2, P.white, lit), imgui.GetWindowDrawList(), y + ph / 2
    kit.fill(dl, x, y, w, ph, body, ph / 2)
    kit.outline(dl, x, y, w, ph, kit.mix(P.accent_lo, P.accent, lit), ph / 2)
    kit.text_mid(dl, x + lead, cy, t(ADD_TRACKED), fg, kit.fonts.semi, px)
    kit.icon(dl, 'plus_circle', x + ix + icon / 2, cy, icon, fg, 1, body)
    if clicked then asked = who; act.track(who) end
end

local hud_add  -- where the HUD's Add Tracked pill goes this frame, { x, y, ph, px, who }: nil while it has none

-- Labels in pills side by side, the first's point just right of the panel at `cy`: this session's amber while running
-- (what goes), grey while stopped (what would); another session's blue, after its name on a darker part. On the
-- background list: they sit outside the window without widening it, as a transparent window area would block the
-- game's clicks. Add Tracked (`track`, your target's name) only has its shadow and point here: it's drawn and clicked
-- in a window of its own (add_window), once the HUD's is done.
local function draw_labels(list, ts, right, cy)
    if not list[1] then return end
    local dl = imgui.GetBackgroundDrawList()
    local font = kit.fonts.semi
    local h, pad = math.floor(ts * 1.6), math.floor(ts * 0.6)
    cy = math.floor(cy - h / 2) + h / 2  -- their tops on whole pixels, as Add Tracked's window is: all in line
    local x = right + 2 + math.floor(h * 0.45)  -- the first pill's left, after its point
    for i, l in ipairs(list) do
        local who = l.session
        local nw = who and kit.measure(who, font, ts) + pad * 2 or 0  -- the name's part
        local w = l.track and add_tracked_size(h, ts) or nw + kit.measure(l.text, font, ts) + pad * 2
        local color = l.track and P.accent_lo or who and P.accent or l.held and P.teal or l.live and P.amber or P.seg
        kit.fill(dl, x, cy - h / 2 + 2, w, h, '#000000', h / 2, 0.3)  -- its shadow
        if i == 1 then kit.tri(dl, { right + 2, cy }, { x + h / 4, cy - h * 0.32 }, { x + h / 4, cy + h * 0.32 }, color) end
        if l.track then
            hud_add = { x = x, y = cy - h / 2, ph = h, px = ts, who = l.track }
        else
            kit.fill(dl, x, cy - h / 2, w, h, color, h / 2)
            if who then
                kit.fill(dl, x, cy - h / 2, nw, h, P.accent_lo, h / 2, 1, kit.LEFT_CORNERS)
                kit.text_mid(dl, x + pad, cy, who, P.white, font, ts)
            end
            kit.text_mid(dl, x + nw + pad, cy, l.text, (who or l.live or l.held) and P.ink or P.text2, font, ts)
        end
        x = x + w + math.floor(h * 0.3)
    end
end

-- view.ui's sizes, each held to its slider's range: nothing checks a value edited
-- by hand or set by a custom UI, and ImGui asserts on a zero-size button. Its switches and colour settings too, each
-- its default when missing or not one it takes.
local function hud_sizes(ui)
    local out = { show_slot = ui.show_slot ~= false, job_colors = ui.job_colors ~= false, sub_colors = ui.sub_colors ~= false,
                  hp_glow = ui.hp_glow ~= false, split = hpbar.SPLIT[ui.split] and ui.split or 'diagonal',
                  blend = util.clamp(math.floor(tonumber(ui.blend) or 50), 0, 100),
                  buff_icons = ui.buff_icons ~= false, buff_timers = ui.buff_timers ~= false,
                  buff_party_timers = ui.buff_party_timers == true }
    for _, l in ipairs(UI_SLIDERS) do
        out[l[2]] = util.clamp(math.floor(tonumber(ui[l[2]]) or l[6] or l[3]), l[3], l[4])
    end
    return out
end

-- The HUD's lines from the top: each party line's card (`member`, its index in view.party) with a pet's card under
-- its owner's (`pet`, its line, with its owner's `member`): yours (view.pet), and another session's (its line's
-- `pet`), drawn from a line of the same shape tagged PET; then a row (`row`) for each of the alliance (`ally`, its
-- index in view.alliance), B0-B5 then C0-C5, then for each tracked player (`member`), a pet of theirs under it.
-- `group` keeps a party's rows together; `id` keeps the eased fills apart, two sessions' Carbuncles too. `mp_strip`: a
-- row has an MP bar, its player having MP (uses_mp: the alliance's by their jobs, a tracked player's while a
-- session file gives it). `no_mp`: its MP bar is left out (`ui.hide_mp`), as it has no MP (0/0); not that of another
-- session's pet its file doesn't name yet: it can't be read, and stays empty.
local function lines_of(view)
    local out, hide = {}, view.ui.hide_mp ~= false
    local function add(i, p, row_of)
        out[#out + 1] = { p = p, id = p.name, member = i, row = row_of ~= nil, group = row_of,
                          no_mp = not row_of and hide and not p.uses_mp, mp_strip = row_of ~= nil and p.uses_mp }
        local pet = i == 1 and view.pet or p.pet
        if pet then
            out[#out + 1] = { p = { name = pet.name, tag = 'PET', hpp = pet.hpp, mpp = pet.mpp, tp = pet.tp, main = p.main },
                              id = ('pet.%s.%s'):format(p.name, pet.name), member = i, pet = pet,
                              no_mp = hide and pet.pools and not pet.uses_mp }
        end
    end
    for i, p in ipairs(view.party) do
        if p.kind ~= 'tracked' then add(i, p) end
    end
    for j, p in ipairs(view.alliance) do
        out[#out + 1] = { p = p, id = 'ally.' .. p.name, ally = j, row = true, group = p.tag:sub(1, 1),
                          mp_strip = p.uses_mp == true }
    end
    for i, p in ipairs(view.party) do
        if p.kind == 'tracked' then add(i, p, 'T') end
    end
    return out
end

-- Line `l`'s HP bar's size, and its height: a card's three bars (two with its MP bar left out), a pet's by Pet's
-- settings, a row's one (and its MP strip).
local function line_size(ui, l)
    if l.row then
        local h = ui.ally_hp_height
        return ui.ally_hp_width, h, h + (l.mp_strip and STRIP_GAP + ui.ally_mp_height or 0)
    end
    local w, hp, mp, tp = ui.hp_width, ui.hp_height, ui.mp_height, ui.tp_height
    if l.pet then w, hp, mp, tp = ui.pet_hp_width, ui.pet_hp_height, ui.pet_mp_height, ui.pet_tp_height end
    return w, hp, hp + BAR_GAP + (l.no_mp and 0 or mp + BAR_GAP) + tp
end

-- Between lines `a` and `b`: above a pet's card, the HP glow's reach (it sits close under its owner's line, the glow
-- clear of the line above, glow on or off), a party's rows close together, a gap before and after them, `ui.gap`
-- between cards.
local function gap_between(ui, a, b)
    if b.pet then return hpbar.GLOW_RINGS[1][1] end
    if a.row and b.row and a.group == b.group then return BAR_GAP end
    if a.row or b.row then return math.max(ui.gap, BAR_GAP) end
    return ui.gap
end

-- Whether the arrow points at line `l`: an alliance member's row by its index there, your pet's card for its own
-- actions, else the member's.
local function pointed(view, l)
    local ptr = view.pointer
    if not ptr then return false end
    if l.ally then return ptr.ally == l.ally end
    local to_pet = ptr.pet == true and view.pet ~= nil
    if l.pet then return to_pet and ptr.member == l.member end
    return not to_pet and ptr.member == l.member
end

-- The labels at line `l`: at your own card Add Tracked first while your target is a player you could track (first, so
-- it stays put to be clicked), then this session's, then each other session's there (its pet's own at its pet's card).
local function labels_at(view, l)
    local out = {}
    local who = l.p.kind == 'self' and trackable(view)
    if who then out[1] = { track = who } end
    -- Your command queued while Sidekick is busy (core/hold.lua), at your card: first after Add Tracked, so it's seen.
    if view.held and l.p.kind == 'self' and not l.pet then
        out[#out + 1] = { text = f('Queued:%s %ds', view.held.text, view.held.left), held = true }
    end
    if pointed(view, l) then out[#out + 1] = view.pointer end
    for _, o in ipairs(view.others) do
        if l.ally and o.ally == l.ally or not l.ally and o.member == l.member and (not o.pet) == (not l.pet) then
            out[#out + 1] = o
        end
    end
    return out
end

local function draw_hud(view)
    local ui = hud_sizes(view.ui)
    local dl = imgui.GetWindowDrawList()
    local x0, y0 = imgui.GetCursorScreenPos()
    local th, s = math.floor(ui.text_size * 1.8), math.floor(ui.text_size * 1.25)
    local lines = lines_of(view)
    -- The panel as wide as the bars drawn: a card's always (yours always is), a pet's and a row's only while one is
    -- out, as an area of the window no one sees still takes the game's clicks.
    local bars = math.max(ui.hp_width, ui.mp_offset + ui.mp_width, ui.tp_offset + ui.tp_width)
    for _, l in ipairs(lines) do
        if l.row then
            bars = math.max(bars, ui.ally_hp_width, l.mp_strip and ui.ally_mp_offset + ui.ally_mp_width or 0)
        elseif l.pet then
            bars = math.max(bars, ui.pet_hp_offset + ui.pet_hp_width, ui.pet_mp_offset + ui.pet_mp_width,
                ui.pet_tp_offset + ui.pet_tp_width)
        end
    end
    local pw = math.max(2 * HUD_PAD + bars,
                        math.ceil(HUD_PAD + kit.measure(TITLE, kit.fonts.semi, ui.text_size) + 8 + s + HUD_PAD))  -- the title row fits
    -- Each line's `top` (from y0), its HP bar's `bar_w` and its height `h`; on your card and on another session's card
    -- or row, run and the cog `icon` across, their top `icon_dy` from the bar's. They may spill past a thin bar: a line
    -- with them comes down for them to clear the title row and, by BAR_GAP, the icons above (`clear`), and the panel
    -- reaches past the lowest. A party card's buff icons (buffrow) go over what's above and below them, the HUD's top
    -- layer, but clear of the title row (your card, the first, comes down for them) and never past the window, which
    -- would cut them off: the panel reaches past the lowest.
    local below, clear, low = th, th, -math.huge
    local over, under = buffrow.reach(ui)
    for i, l in ipairs(lines) do
        local bar_h
        l.bar_w, bar_h, l.h = line_size(ui, l)
        if not l.pet and (l.p.kind == 'self' or l.p.session) then l.icon, l.icon_dy = icon_box(ui, l.bar_w, bar_h) end
        if i > 1 then below = below + gap_between(ui, lines[i - 1], l) end
        if l.icon then below = math.max(below, clear - l.icon_dy) end
        l.buffs = buffrow.on(ui, l)
        if l.buffs then below = math.max(below, (i == 1 and th or 0) + over) end
        l.top, below = below, below + l.h
        if l.icon then clear = l.top + l.icon_dy + l.icon + BAR_GAP end
        if l.buffs then low = math.max(low, l.top + under) end
    end
    local ph = math.max(below, clear - BAR_GAP, low) + HUD_PAD
    -- The panel is solid while the mouse is over the window (last frame's rect, as IsWindowHovered reads it) and gone
    -- off it. The bars stay.
    local chrome = kit.ease('chrome', imgui.IsWindowHovered() and 1 or 0)
    kit.fill(dl, x0, y0, pw, ph, P.bg, 6, chrome)
    kit.outline(dl, x0, y0, pw, ph, P.border, 6, chrome)
    title_row(dl, view, ui.text_size, x0, y0, pw, th, s, chrome)
    for _, l in ipairs(lines) do  -- every bar first: icons spilling past theirs stay on top of the next line's
        local draw = l.row and row or l.pet and pet_card or card
        draw(dl, ui, l, x0, y0 + l.top, chrome)
    end
    local icon_low = -math.huge  -- a hovered icon's bottom: the line it's on, or spills onto, keeps its tooltip
    for _, l in ipairs(lines) do
        local y = y0 + l.top
        if l.icon and line_icons(view, l, x0 + HUD_PAD, y) then icon_low = y + l.icon_dy + l.icon end
        imgui.SetCursorScreenPos({ x0 + HUD_PAD, y })
        imgui.Dummy({ pw - 2 * HUD_PAD, l.h })
        if y >= icon_low then kit.tip(l.pet and pet_tip(l.pet) or member_tip(l.p)) end
        draw_labels(labels_at(view, l), ui.text_size, x0 + pw, y + l.h / 2)
    end
    for _, l in ipairs(lines) do  -- the buff icons last, over everything: their tooltips replace a line's or a button's
        if l.buffs then buffrow.draw(dl, ui, l, x0 + HUD_PAD, y0 + l.top, lines) end
    end
    imgui.SetCursorScreenPos({ x0, y0 + ph - HUD_PAD })
    imgui.Dummy({ pw, HUD_PAD })  -- the bottom padding, and the panel's full width, for the auto-size
end

-- The widget ------------------------------------------------------------------------

local WIDGET_FLAGS = ImGuiWindowFlags_NoTitleBar + ImGuiWindowFlags_NoResize + ImGuiWindowFlags_AlwaysAutoResize
    + ImGuiWindowFlags_NoScrollbar + ImGuiWindowFlags_NoScrollWithMouse + ImGuiWindowFlags_NoBackground
local WIDGET_SIZES = { 10, 48 }  -- view.ui.widget_size's range: its text and icons' height, in pixels

local function widget_size(ui)
    return util.clamp(math.floor(tonumber(ui and ui.widget_size) or 16), WIDGET_SIZES[1], WIDGET_SIZES[2])
end

-- The characters the widget shows: you, then every other Sidekick session on this PC (view.sessions, by name: from
-- their files, so a zone leaves them as they were). { name, running, halted, shown (its Sidekick Settings), profiles
-- (nil while unknown), remote (nil for yours) }.
local function characters(view)
    local me = view.party[1]
    local out = { { name = me and me.name or t('You'), running = view.status.running, halted = view.status.halted,
                    shown = settings_open, profiles = view.profiles } }
    for _, r in ipairs(view.sessions or {}) do
        out[#out + 1] = { name = r.name, running = r.running, halted = r.halted, shown = r.open, profiles = r.profiles,
                          remote = r }
    end
    return out
end

-- A character's profiles, right-clicking its name: Default, then each saved; a click loads it there. As tall as a
-- drop-down's list (Drop-down rows), then it scrolls, opening at the one loaded.
local function profile_menu(c, id, px)
    kit.list_size(px, 0, S(1200))
    kit.popup(id, px, function ()
        local p = c.profiles
        if kit.selectable(t('Default') .. id .. '_default', p.active == nil) then act_of(c).profile(nil) end
        for i, name in ipairs(p.names or {}) do  -- over a blank row, so a name with '##' in it shows whole
            local sx = imgui.GetCursorPosX()
            if kit.selectable(id .. '_' .. i, name == p.active) then act_of(c).profile(name) end
            imgui.SameLine(sx)
            imgui.Text(kit.esc(name))
        end
    end)
end

-- One row on a panel of its own: each character in a pill, green while running (blue while something holds it: AFK
-- sleep, a mount, a zone...) and red while stopped, holding its
-- name, its run button and its cog, `ui.widget_size` pixels high. Right-click a name for its profiles; hover it for
-- what it's doing. After them, while your target is a player you could track, Add Tracked.
local function draw_widget(view)
    local dl = imgui.GetWindowDrawList()
    local x0, y0 = imgui.GetCursorScreenPos()
    local h = widget_size(view.ui)
    local function px(k) return util.round(h * k) end
    local pad, apart, gap = px(0.3), px(0.4), px(0.3)  -- round the pills, between them, between a pill's parts
    local edge, lead = px(0.15), px(0.45)              -- inside a pill: round its buttons, before its name
    local list, font = characters(view), kit.fonts.semi
    local pill_h = h + edge * 2
    local pw = pad * 2 - apart
    for _, c in ipairs(list) do
        c.w = math.ceil(kit.measure(c.name, font, h))
        c.pill = lead + c.w + gap + h + math.floor(gap / 2) + h + edge
        pw = pw + c.pill + apart
    end
    local who = trackable(view)  -- last, so the characters' pills stay put as it comes and goes
    if who then pw = pw + add_tracked_size(pill_h, h) + apart end
    local ph = pill_h + pad * 2
    kit.fill(dl, x0, y0, pw, ph, P.bg, px(0.5))
    kit.outline(dl, x0, y0, pw, ph, P.border, px(0.5))

    local x, cy = x0 + pad, y0 + ph / 2
    for _, c in ipairs(list) do
        local id = c.remote and ('##sk_widget_' .. c.name) or '##sk_widget'
        kit.fill(dl, x, y0 + pad, c.pill, pill_h, c.halted and P.held or c.running and P.go or P.halt, pill_h / 2)
        local nx = x + lead
        kit.text_mid(dl, nx, cy, c.name, P.white, font, h)
        imgui.SetCursorScreenPos({ x, y0 + pad })
        imgui.Dummy({ lead + c.w, pill_h })  -- an item to hover, not a button: the widget still drags by its name
        local menu = id .. '_profiles'
        local state = c.halted and f('Halted (%s)', t(c.halted)) or t(c.running and 'Running' or 'Stopped')
        if imgui.IsItemHovered() then
            if not c.remote then  -- your status's tooltip names the profile already
                kit.tooltip(status_tip(view) .. t('\nRight-click to load a profile.'))
            elseif c.profiles then
                kit.tooltip(f('%s: %s\nProfile: %s\nRight-click to load another.', c.name, state,
                    c.profiles.active or t('Default')))
            else  -- its profiles never came (its file left them out)
                kit.tooltip(('%s: %s'):format(c.name, state))
            end
            if c.profiles and imgui.IsMouseClicked(1) then imgui.OpenPopup(menu) end
        end
        if c.profiles and imgui.IsPopupOpen(menu) then profile_menu(c, menu, h) end  -- the row's size, not Settings'
        -- The run button unlit: the pill says whether it runs.
        run_and_cog(c, { id .. '_run', id .. '_cog' }, nx + c.w + gap, cy - h / 2, h, math.floor(gap / 2), false,
            'Open or close Sidekick Settings')
        x = x + c.pill + apart
    end
    if who then add_tracked('##sk_widget_track', x, y0 + pad, pill_h, h, who) end
    imgui.SetCursorScreenPos({ x0, y0 + ph - 1 })
    imgui.Dummy({ pw, 1 })  -- the panel's full size, for the auto-size
end

-- Sidekick Settings: the page's rows -----------------------------------------------------

-- Fixed for every job. 390 is the narrowest page that still holds a slider beside
-- "Focus danger under" and the longest roll name ("Companion's Roll (Pet Regain
-- & Regen)") beside "Roll 1". Song, rune and maneuver picks have their own widths
-- below and wrap onto the next line; the window does not grow to fit a job.
local SIDE_W, PAGE_W, WIN_H, MARGIN = 160, 390, 580, 6  -- unscaled, as every size from here
local TITLE_H, HEAD_H, ROW_H, NAV_H, CHIP_LINE = 44, 28, 30, 28, 26
local LEFT, PAD, GUTTER = 24, 18, 12
local SLIDER_W, PICK_W, ROLL_W, RUNE_W, MANEUVER_W, SONG_W, CHIP_W = 180, 220, 286, 168, 90, 248, 30
local FOOT = { Profiles = true, Automation = true, ['UI / Log'] = true }  -- set apart at the foot of the list of pages

--[[ pg: where a page's rows go, from top to bottom: { dl, x, w, y (the next row's top), lx (where labels start),
     right (where controls end), alpha (0.55 under a section switched off) }. ]]--

-- A line `h` tall (ROW_H unless given): the band under the mouse, `label` at the left (cut to `room` pixels when
-- given: a control sits after it), `help` over the label's half, each as given (in the UI's language already).
-- Returns its first line's middle.
local function line(pg, label, help, h, color, room)
    h = h or S(ROW_H)
    local y = pg.y
    pg.y = y + h
    if kit.over(pg.x + S(4), y, pg.w - S(8), h) then kit.fill(pg.dl, pg.x + S(4), y, pg.w - S(8), h, P.hover, S(3), 0.8) end
    local cy = y + math.min(h, S(ROW_H)) / 2
    if label and room then label = kit.fit(label, room, kit.fonts.text, S(BODY)) end
    if label then kit.text_mid(pg.dl, pg.lx, cy, label, color or P.text, kit.fonts.text, S(BODY), pg.alpha) end
    if help and kit.over(pg.x, y, pg.w / 2, h) then kit.tooltip(help) end
    return cy
end

-- A control's id from its label (English, whatever the UI's language) and the setting it sets:
-- 'Rest under##sk_rest_mp'.
local function id_of(label, path) return label .. '##sk_' .. path:gsub('%.', '_') end

-- The helpers from here to `choice` take their label, help and unit in English and show them in the UI's language.

-- A slider for setting `path` (`value`), over its range in LIMITS unless `range` ({ min, max }) is given. Given `off`
-- (why it can't work), it's greyed and dead, and `off` is the whole line's tooltip in place of `help`.
local function slider(pg, label, path, value, help, unit, range, off)
    local top = pg.y
    help = off or help
    local cy = line(pg, t(label), help and t(help), nil, off and P.dim or nil, pg.right - S(SLIDER_W) - S(8) - pg.lx)
    local r = range or LIMITS[path]
    local v, moved = kit.slider(id_of(label, path), pg.right - S(SLIDER_W), cy, S(SLIDER_W), value, r[1], r[2], not off,
        pg.alpha, unit and t(unit))
    if off and kit.over(pg.x, top, pg.w, pg.y - top) then kit.tooltip(t(off)) end
    if moved and not off then act.set(path, v) end
end

-- A switch: `set(on)` when flipped, else setting `path` (also its id).
local function switch(pg, label, path, on, help, set)
    help = help and t(help)
    local cy = line(pg, t(label), help)
    local v, flipped = kit.switch(id_of(label, path), pg.right - S(kit.SW_W), cy, on, true, pg.alpha)
    kit.tip(help)
    if flipped then (set or function (x) act.set(path, x) end)(v) end
end

-- A drop-down at the right of a labelled line; `body` lists its choices. Given `off` (why it can't work), it's greyed
-- and dead, as a slider's.
local function pick(pg, label, id, shown, body, help, w, off)
    w = w or S(PICK_W)
    local top = pg.y
    help = off or help
    local cy = line(pg, t(label), help and t(help), nil, off and P.dim or nil, pg.right - w - S(8) - pg.lx)
    kit.dropdown(id, pg.right - w, cy, w, shown, not off, pg.alpha, off and function () end or body)
    if off and kit.over(pg.x, top, pg.w, pg.y - top) then kit.tooltip(t(off)) end
end

-- Text across the page, wrapped.
local function note(pg, s, color)
    local px = S(SMALL + 0.5)
    for _, l in ipairs(kit.wrap(s, kit.fonts.text, px, pg.right - pg.lx)) do
        kit.text_mid(pg.dl, pg.lx, pg.y + S(11), l, color or P.dim, kit.fonts.text, px, pg.alpha)
        pg.y = pg.y + S(22)
    end
end

-- Whether something can go now, ending at `right`: 'ready' in teal, else why not, dim.
local function readiness(pg, right, cy, avail, ready)
    kit.text_right(pg.dl, right, cy, avail, ready and P.teal or P.dim, kit.fonts.text, S(SMALL + 0.5), pg.alpha)
end

-- A group's heading inside a section: Tracker's small capitals, a line after.
local function subheader(pg, s)
    pg.y = pg.y + S(8)
    local cy = pg.y + S(12)
    local font, px, spacing = kit.fonts.semi_italic, S(SMALL), math.max(1, S(1.2))
    local title = string.upper(t(s))
    local tw = kit.text_spaced(pg.dl, pg.lx, cy, title, P.teal, font, px, spacing, pg.alpha)
    local tx = pg.lx + tw + S(10)
    if pg.right > tx then kit.line(pg.dl, tx, cy, pg.right, cy, P.teal, 0.35 * pg.alpha) end
    pg.y = pg.y + S(26)
end

-- Lays `items` ({ w, wrap, pre }) out in lines from x0 to right, `gap` apart, each getting .x and .line (from 1):
-- one with `wrap` starts a line, `pre` adds room before one that doesn't. Returns the number of lines.
local function flow(items, x0, right, gap)
    local x, n = x0, 1
    for i, it in ipairs(items) do
        if i > 1 and (it.wrap or x + (it.pre or 0) + it.w > right) then x, n = x0, n + 1
        elseif i > 1 then x = x + (it.pre or 0) end
        it.x, it.line = x, n
        x = x + it.w + gap
    end
    return n
end

-- What a pick shows: its choice's `field` (label), or `none` (None); a pick the job no longer has says so
-- (a name, as one who isn't here now, doesn't).
local function shown_pick(current, choices, field, none)
    for _, c in ipairs(choices) do
        if c.name == current then return c[field or 'label'] end
    end
    if current == '' then return none or t('None') end
    return choices.names and choices.label(current) or f('%s (not available)', lang.name(current))
end

-- A drop-down's list for setting `path`: `none` (None) for '', then each of `choices` ({ name, label }) by its
-- `field` (label), `current` ticked, each with the tooltip `tip(choice)` gives; `id` keeps their ids apart.
local function options(id, path, current, choices, field, tip, none)
    return function ()
        if kit.selectable((none or t('None')) .. '##' .. id .. '_none', current == '') then act.set(path, '') end
        for _, c in ipairs(choices) do
            if kit.selectable(c[field or 'label'] .. '##' .. id .. '_' .. c.name, c.name == current) then act.set(path, c.name) end
            if tip then kit.tip(tip(c)) end
        end
    end
end

-- Names as choices, each shown by `label(name)`: the game's text (a member's name) unless given (a spell's,
-- lang.name).
local function named(names, label)
    label = label or game_text
    local out = { names = true, label = label }
    for i, n in ipairs(names) do out[i] = { name = n, label = label(n) } end
    return out
end

-- A labelled line's drop-down for setting `path` (`none` for '', None unless given), `w` wide (PICK_W).
local function choice(pg, label, id, path, current, choices, help, w, tip, none)
    none = none and t(none)
    pick(pg, label, label .. '##sk_' .. id, shown_pick(current, choices, nil, none),
        options('sk_' .. id, path, current, choices, nil, tip, none), help, w)
end

-- A slot's drop-down at (x, cy), `w` wide, for setting `path`. Returns whether it's hovered.
local function slot_pick(id, path, current, choices, x, cy, w, alpha, field, tip)
    return kit.dropdown('##' .. id, x, cy, w, shown_pick(current, choices, field), true, alpha,
        options(id, path, current, choices, field, tip))
end

-- Sidekick Settings bodies ---------------------------------------------------------------

local HEAL_LINES = {
    { 'Heal under', 'threshold', 'Under this HP %, heal with the most HP for the MP or TP. Over it, missing HP is left be.' },
    { 'Danger under', 'danger', 'Under this HP %, heal fastest instead, and wait for a heal nearly ready.' },
    { 'Critical under', 'critical', 'Under this HP %, boost the heal first (Divine Seal) or save them (Martyr).' },
}
-- Every heal efficient healing could use is off (heal rows, or Cure, Cure II, Regen... unticked): nothing for Heal under;
-- every one that can reach the focus member (not Chakra or Drain): nothing for Focus heal under.
local NO_EFFICIENT = {
    threshold = 'All efficient healing abilities are disabled, so Heal under can\'t work.',
    focus_threshold = 'All efficient healing abilities that can reach the focus member are disabled, so Focus heal under '
        .. 'can\'t work.',
}
local HEAL_TIP = 'Untick to never heal them for their own sake; an area heal may still land on them.'
local WHO_TIP = 'Untick to never clear debuffs on them, Doom too: someone else sees to them.'

-- Player chips, one row each: your party, alliance party B (group 'a'), alliance party C (group 'b'), then tracked.
-- An empty slot is left out, a row with none there too; but not a buff's target still on in one, so it can be
-- switched off before whoever takes the slot gets it.
local SLOT_GROUPS = { 'party', 'a', 'b', 'tracked' }

local function slot_groups(chips)
    local by, out = {}, {}
    for _, name in ipairs(SLOT_GROUPS) do by[name] = {} end
    for _, tg in ipairs(chips or {}) do
        local list = by[tg.group]
        if list and (tg.present or tg.on) then list[#list + 1] = tg end
    end
    for _, name in ipairs(SLOT_GROUPS) do
        if by[name][1] then out[#out + 1] = by[name] end
    end
    return out
end

local function slot_look(tg) return tg.immune and 'empty' or tg.on and 'on' or 'off' end

-- A trust that can't be hurt (core/game.lua: immune) is never healed, buffed or cleansed: its chip is greyed and dead.
local IMMUNE_TIP = 'This trust can\'t be hurt: Sidekick never heals, buffs or cleanses it.'
local function slot_tip(tg, tip)
    if tg.immune then return game_text(tg.name) .. '\n' .. t(IMMUNE_TIP) end
    return tip
end

-- `chips` in their rows, from pg.lx. `make_id`, `tip_of` and `on_click` take the chip.
local function draw_slot_rows(pg, chips, make_id, tip_of, on_click)
    local laid, lines = {}, 0
    for _, group in ipairs(slot_groups(chips)) do
        local items = {}
        for j, tg in ipairs(group) do items[j] = { w = S(CHIP_W), t = tg } end
        local n = flow(items, pg.lx, pg.right, S(4))
        laid[#laid + 1] = { items = items, at = lines }
        lines = lines + n
    end
    if lines == 0 then return end
    local y = pg.y
    line(pg, nil, nil, lines * S(CHIP_LINE))
    for _, g in ipairs(laid) do
        for _, it in ipairs(g.items) do
            local tg = it.t
            if kit.chip(make_id(tg), it.x, y + (g.at + it.line - 0.5) * S(CHIP_LINE), it.w, tg.label, slot_look(tg),
                    not tg.immune, pg.alpha) then
                on_click(tg)
            end
            kit.tip(slot_tip(tg, tip_of(tg)))
        end
    end
end

-- Who healing looks after: ME and P1-P5, then B0-B5, C0-C5 and tracked players, as far as someone is there.
local function heal_targets(pg, h)
    local tip = t(HEAL_TIP)
    draw_slot_rows(pg, h.targets, function (tg)
        return tg.label .. '##sk_heal_' .. tg.slot
    end, function (tg)
        return tg.name and game_text(tg.name) .. '\n' .. tip or t('empty slot')
    end, function (tg)
        if tg.name then act.skip(tg.name, tg.on) end
    end)
end

-- heal.tp_reserve, and on the lines under it the chips naming what keeps it, greyed and dead while it's 0.
local TP_RESERVE_TIP = 'Waltzes leave this much TP for weapon skills and steps, for what the chips under it name. '
    .. 'Waking, and a waltz with Contradance up, always may spend it.'
local function tp_reserve(pg, h)
    slider(pg, 'TP Reserve', 'heal.tp_reserve', h.tp_reserve, TP_RESERVE_TIP)
    local off, keep, items = h.tp_reserve == 0, {}, {}
    for i, c in ipairs(h.tp_keep) do
        items[i] = { w = kit.chip_width(c.label), c = c }
        keep[c.key] = c.on
    end
    local y = pg.y
    line(pg, nil, nil, flow(items, pg.lx, pg.right, S(4)) * S(CHIP_LINE))
    local untick = '\n' .. t('Untick to let it spend the TP.')
    for _, it in ipairs(items) do
        local c = it.c
        if kit.chip(c.key .. '##sk_tp_keep_' .. c.key, it.x, y + (it.line - 0.5) * S(CHIP_LINE), it.w, c.label,
                c.on and 'on' or 'off', not off, off and pg.alpha * 0.45 or pg.alpha) then
            act.set('heal.tp_keep.' .. c.key, not c.on)
        end
        kit.tip(t(c.tip) .. untick)
    end
    -- Danger heals keeping it while efficient heals don't: they spend it first. (Critical heals ticks Danger
    -- heals, ui/model.lua's act.set.)
    if not off and keep.danger and not keep.efficient then
        note(pg, t('Efficient heals spend the TP before anyone is under Danger under.'), P.amber)
    end
end

local function draw_heal_settings(view, pg)
    local h = view.heal
    local off = function (key)
        return (key == 'focus_threshold' and h.no_focus_efficient or h.no_efficient) and NO_EFFICIENT[key] or nil
    end
    heal_targets(pg, h)
    for _, l in ipairs(HEAL_LINES) do slider(pg, l[1], 'heal.' .. l[2], h[l[2]], l[3], '%', nil, off(l[2])) end
    -- A heal line at or under its danger line leaves nothing between them: only danger heals go.
    if h.threshold <= h.danger and not h.no_efficient then note(pg, t('Heal under is at or under Danger under: no efficient heals, only danger ones.'), P.amber) end
    choice(pg, 'Focus', 'focus', 'heal.focus', h.focus, named(h.focus_names), 'Heal this member first, on its own lines.')
    if h.focus ~= '' then  -- the focus member's lines, once there's one
        for _, l in ipairs(HEAL_LINES) do
            slider(pg, 'Focus ' .. l[1]:lower(), 'heal.focus_' .. l[2], h['focus_' .. l[2]], 'For the focus member: ' .. l[3],
                '%', nil, off('focus_' .. l[2]))
        end
        if h.focus_threshold <= h.focus_danger and not h.no_focus_efficient then
            note(pg, t('Focus heal under is at or under Focus danger under: the focus member gets danger heals only.'), P.amber)
        end
    end
    -- Each potency only for a job with a heal it raises.
    local p = h.potencies or {}
    if p.cure then
        slider(pg, 'Cure potency +', 'heal.cure_potency', h.cure_potency, 'Cure potency % from gear, until a cure has been seen healing.', '%')
    end
    if p.waltz then
        slider(pg, 'Waltz potency +', 'heal.waltz_potency', h.waltz_potency, 'Waltz potency % from gear, until a waltz has been seen healing.', '%')
    end
    if p.regen then slider(pg, 'Regen potency +', 'heal.regen_potency', h.regen_potency, 'HP per Regen tick from gear.') end
    if h.waltzes then tp_reserve(pg, h) end
    if h.stratagems then
        switch(pg, 'Keep a stratagem for healing', 'heal.reserve', h.reserve,
            'Buff rows and efficient healing never spend the last stratagem charge, so danger healing has one for '
                .. 'Accession, Rapture or the stratagems on heal rows.')
    end
end

local function draw_recover_settings(view, pg)
    local r = view.recover
    slider(pg, 'MP under', 'recover.mp', r.mp, 'Recover MP under this MP % (yours; a member\'s for Devotion).', '%')
    slider(pg, 'TP under', 'recover.tp', r.tp, 'In combat, get TP back under this.')
    if r.spends_tp then
        slider(pg, 'Spend TP from', 'recover.min_tp', r.min_tp, 'Chivalry turns all your TP into MP: only from this much.')
    end
    if r.devotion then
        choice(pg, 'Devotion on', 'recover_target', 'recover.target', r.target, named(r.names),
            'Devotion goes only on this member, once their MP is under MP under; while they aren\'t in your party, on the '
                .. 'member lowest on MP. Lowest MP: always the member lowest on MP.',
            nil, nil, 'Lowest MP')
    end
end

local function draw_pet_settings(view, pg)
    slider(pg, 'Pet HP under', 'pet.heal', view.pet_heal, 'Heal your pet under this HP %.', '%')
    if view.pet_sends then
        switch(pg, 'Send at your target', 'pet.at_t', view.pet_at_t == true,
            'Send your pet at your own target (<t>), and only while you are engaged, instead of the battle target.')
    end
end

local function draw_follow(view, pg)
    local fo = view.follow
    choice(pg, 'Leader', 'follow_target', 'follow.target', fo.target, named(fo.names), 'Who to follow; resting stands up when they leave too.')
    slider(pg, 'Follow past', 'follow.distance', fo.distance, 'Yalms.', 'y')
end

-- The leader is Follow's (follow.target), shown here too.
local function draw_rest(view, pg)
    local r, fo = view.rest, view.follow
    slider(pg, 'Rest under', 'rest.mp', r.mp, 'Rest when your MP falls under this %, until it is full.', '%')
    choice(pg, 'Leader', 'rest_leader', 'follow.target', fo.target, named(fo.names),
        'Stand up when they are further than Stand past. The same leader as Follow\'s.')
    slider(pg, 'Stand past', 'rest.distance', r.distance, 'Yalms from the leader.', 'y')
end

local function draw_afk(view, pg)
    local a = view.afk
    slider(pg, 'Sleep after', 'afk.minutes', a.minutes, 'Minutes with no one in your party moving and no combat.', 'm')
    if a.asleep then note(pg, t('Asleep: move to wake.'))
    elseif a.left then note(pg, f('Sleeps in %d min without movement or combat.', math.ceil(a.left / 60))) end
end

local function draw_buff_settings(view, pg)
    local b = view.buff
    switch(pg, 'Hold area buffs for the group', 'buff.hold_aoe', b.hold_aoe,
        'Hold an area buff spell (Protectra, Barfira, songs) while a player in your party who lacks it is out of its '
        .. 'reach, so nobody is left out. Trusts and members in another zone never hold it.')
    if b.hold_aoe then
        switch(pg, 'Ask them to gather', 'buff.gather', b.gather,
            'While one is held that someone near you lacks too, say "Gather together for <spell>" in party chat, '
                .. 'at most every 5 seconds.')
    end
    if b.shadows then
        switch(pg, 'Cast Utsusemi at one shadow', 'buff.one_shadow', b.one_shadow,
            'Recast Utsusemi while its last shadow is up, not only once it is gone. For Ichi, which cannot replace '
                .. 'Ni\'s shadows, that shadow is cancelled a second into the cast, so the new ones land.')
    end
end

local RISKS = {
    lowest = 'Lowest: banks lucky, and never doubles once a die could bust (6 or more).',
    medium = 'Medium: banks lucky, chases it while it is one die away, and doubles off unlucky up to 8.',
    highest = 'Highest: 11 or nothing. Rolls past lucky, and doubles at 6-10 while Fold is ready to undo a Bust; '
        .. 'without Fold, plays as Medium.',
}
local RISK_HELP = 'How far Double-Up chases a total. Every risk doubles at 5 or under (Lowest and Medium bank a lucky '
    .. 'there), never at 11, and turns 10 into 11 with Snake Eye. Fold clears a Bust whenever it is ready.'

local function lucky(c) return f('Lucky %d, unlucky %d.', c.lucky, c.unlucky) end

local function draw_rolls(view, pg)
    local r = view.roll
    choice(pg, 'Roll 1', 'roll_first', 'roll.first', r.first, r.choices, nil, S(ROLL_W), lucky)
    if r.two then
        choice(pg, 'Roll 2', 'roll_second', 'roll.second', r.second, r.choices, nil, S(ROLL_W), lucky)
        if r.second ~= '' and r.second == r.first then note(pg, t('Roll 2 is Roll 1: one roll kept up')) end
    else
        note(pg, t('Roll 2: Corsair main job only'))
    end
    local labels, ids, index = {}, {}, 0
    for i, risk in ipairs(r.risks) do
        local word = util.capitalize(risk)
        labels[i] = t(word)
        ids[i] = word .. '##sk_roll_risk_' .. risk
        if risk == r.risk then index = i end
    end
    local cy = line(pg, t('Risk'), t(RISK_HELP))
    local px = S(BODY - 1)
    local picked, moved, over = kit.segments(ids, pg.right - kit.segments_width(labels, px), cy, labels, index, true, pg.alpha, px)
    if over then kit.tooltip(t(RISKS[r.risks[over]])) end
    if moved then act.set('roll.risk', r.risks[picked]) end
    if r.two then
        switch(pg, 'Max risk while an 11 is up', 'roll.max_at_11', r.max_at_11,
            'While one roll stands at 11, a Bust can\'t happen, so the other is doubled until it is 11 too (rolled again '
                .. 'when it can no longer be doubled). '
                .. 'Once no roll at 11 is up, the risk picked is back.')
        if r.eleven then note(pg, f('Risk at max: %s is at 11', lang.name(r.eleven)), P.teal) end
    end
    local l = r.last
    if l then
        local word = l.bust and ' (Bust)' or l.total == l.lucky and ' (lucky)' or l.total == 11 and ' (11)'
            or l.total == l.unlucky and ' (unlucky)' or nil
        note(pg, f('Last: %s %d%s', lang.name(l.name), l.total, word and t(word) or ''), l.bust and P.rose or P.text2)
    end
end

local SONG_HELP = {
    area = 'Sung as they are, on you and everyone in your party near you, whenever someone there lacks one. '
        .. 'A member with songs of their own picked keeps only the slots those leave.',
}
local SONGS_TIP = 'Two songs of one kind (Victory and Advancing March) stand side by side; a song picked twice is one. '
    .. 'While an area song is owed, the songs on one member wait: it would push them out.'

-- BRD: a line per target, Area first, then each party slot that is filled or has a pick; a drop-down per song slot.
-- The drop-downs are SONG_W, wide enough for the longest song, and wrap. A member's name sits on the label line.
local function draw_songs(view, pg)
    local m = view.song
    local col, gap, box = S(56), S(6), S(SONG_W)
    for _, set in ipairs(m.sets) do
        local picked = false
        for i = 1, m.slots do picked = picked or set.picks[i] ~= '' end
        if set.key == 'area' or set.present or picked then
            local dim = set.key ~= 'area' and not (set.present and m.pianissimo and not set.immune)
            local name = set.key ~= 'area' and (set.name and game_text(set.name) or t('no one')) or nil
            local items = {}
            for i = 1, m.slots do items[i] = { w = box, i = i } end
            local lines = flow(items, pg.lx + col, pg.right, gap)
            -- A name shares the label line, so the picks start on the next one.
            local h = S(ROW_H) + (lines - (name and 0 or 1)) * S(CHIP_LINE)
            local help = SONG_HELP[set.key] and t(SONG_HELP[set.key]) or f('Sung on %s alone, through Pianissimo, whenever they lack one.',
                set.name and game_text(set.name) or t('whoever is in this party slot'))
            if set.immune then help = slot_tip(set) end
            local cy = line(pg, set.label, help, h, dim and P.dim or P.text)
            for _, it in ipairs(items) do
                local icy = cy + (it.line - (name and 0 or 1)) * S(CHIP_LINE)
                slot_pick(('sk_song_%s_%d'):format(set.key, it.i), ('song.%s_%d'):format(set.key, it.i), set.picks[it.i],
                    m.choices, it.x, icy, box, pg.alpha)
            end
            if name then
                local px = S(SMALL + 0.5)
                kit.text_right(pg.dl, pg.right, cy, kit.fit(name, pg.right - pg.lx - col, kit.fonts.text, px),
                    P.dim, kit.fonts.text, px, pg.alpha)
            end
        end
    end
    local y = pg.y
    if m.pianissimo then
        note(pg, f('Pianissimo: %s', m.avail), m.ready and P.teal or P.dim)
    else
        note(pg, t('Songs on one member need Pianissimo (Bard 20)'), P.dim)
    end
    if kit.over(pg.x, y, pg.w, pg.y - y) then kit.tooltip(t(SONGS_TIP)) end
    if m.pianissimo then
        switch(pg, 'Pianissimo fast casting', 'song.fast', m.fast,
            'Fire Pianissimo before an area song too, for its shorter cast, and cancel it a second into the cast '
                .. 'so the song still lands on everyone near you. None is fired while Nightingale is up (its casts are '
                .. 'short already); with Pianissimo on recast the area song goes without it. A Pianissimo already up '
                .. 'goes to the next area song, or to a member\'s song while that area song can\'t go yet.')
    end
    if m.timed then
        slider(pg, 'Song Duration', 'song.duration', m.duration,
            'Seconds: sing each song again this long after it landed, before it wears (0: only once it\'s gone). '
            .. 'Set it just under your songs\' real duration, gear included; doubled for a song sung under Troubadour. '
            .. 'While Nightingale and Troubadour are both up, every song sung without Troubadour is sung again.', 's')
    end
end

local function draw_geo(view, pg)
    local g = view.geo
    slider(pg, 'Recall past', 'geo.distance', g.distance,
        'Yalms: Full Circle the luopan once who it is on is further than this from it, so it goes down again.', 'y')
    slider(pg, 'Keep after combat', 'geo.linger', g.linger,
        'Seconds a debuff luopan waits once combat is over before Full Circle recalls it: a new battle target in that time keeps it.', 's')
    choice(pg, 'Entrust to', 'geo_entrust', 'geo.entrust', g.entrust, named(g.names),
        'With Entrust on, put the Indi- spell picked on this member (within 20 yalms).')
    choice(pg, 'Entrust spell', 'geo_entrust_spell', 'geo.entrust_spell', g.entrust_spell, named(g.indi, lang.name),
        'The Indi- spell Entrust puts on that member whenever they lack its aura.')
end

-- What a set's slots show of each rune.
local SHOWS = { element = 'Each rune by the element it adds to your attacks.',
                resist = 'Each rune by the element it resists.', ailments = 'Each rune by the ailments it defends against.' }

local function rune_tip(r)
    return f('%s: adds %s, resists %s, against %s.', r.label or r.name, r.element, r.resist, r.ailments)
end

-- A rune for slot `i` of `set`, or None ('').
local function rune_pick(set, i, runes, x, cy, w, alpha)
    local current = set.picks[i]
    if slot_pick(('sk_rune_%s_%d'):format(set.key, i), ('rune.%s_%d'):format(set.key, i), current, runes, x, cy, w, alpha,
            set.shows, rune_tip) then
        kit.tooltip(shown_pick(current, runes, set.shows) .. '\n' .. t(SHOWS[set.shows]))
    end
end

-- A line per set, Idle then each ward, as an ability's row: its name, whether a ward is ready, its switch at the right.
-- The rune picks are RUNE_W (the longest ailment list) and wrap under that line.
local function draw_runes(view, pg)
    local r = view.rune
    local gap, box = S(6), S(RUNE_W)
    local sx = pg.right - S(kit.SW_W)
    for _, set in ipairs(r.sets) do
        local items = {}
        for i = 1, r.slots do items[i] = { w = box, i = i } end
        local lines = flow(items, pg.lx, pg.right, gap)
        local help = set.ward and f('Once %s is ready, its runes take the slots, then it fires in combat.', set.label)
            or t('The runes kept up the rest of the time.')
        local ax = sx - S(12)  -- where the name's room ends
        if set.ward then ax = ax - kit.measure(set.avail or '', kit.fonts.text, S(SMALL + 0.5)) - S(12) end
        local cy = line(pg, set.label, help, S(ROW_H) + lines * S(CHIP_LINE), set.on and P.text or P.dim, ax - pg.lx)
        if set.ward then readiness(pg, sx - S(12), cy, set.avail, set.ready) end
        local on, flipped = kit.switch(set.label .. '##sk_rune_' .. set.key, sx, cy, set.on, true, pg.alpha)
        kit.tip(help)
        if flipped then
            if set.ward then act.row(set.ward, on) else act.set('rune.idle', on) end
        end
        for _, it in ipairs(items) do rune_pick(set, it.i, r.runes, it.x, cy + it.line * S(CHIP_LINE), box, pg.alpha) end
    end
end

-- PUP: a drop-down per maneuver slot, by element (None for ''), MANEUVER_W wide so "Thunder" fits. They wrap.
-- Whether they can go sits on the last line when it fits beside them, and on a line of its own when it doesn't.
local function draw_maneuvers(view, pg)
    local m = view.maneuver
    local gap, box, px = S(6), S(MANEUVER_W), S(SMALL + 0.5)
    local items = {}
    for i = 1, #m.picks do items[i] = { w = box, i = i } end
    local lines = flow(items, pg.lx, pg.right, gap)
    local avail_w = kit.measure(m.avail or '', kit.fonts.text, px)
    local last = items[#items]
    local beside = last and pg.right - (last.x + last.w + S(10)) or 0
    local extra = (beside >= avail_w) and 0 or 1
    local cy = line(pg, nil, nil, S(ROW_H) + (lines - 1 + extra) * S(CHIP_LINE))
    for _, it in ipairs(items) do
        local i = it.i
        if slot_pick('sk_maneuver_' .. i, 'maneuver.slot_' .. i, m.picks[i], m.choices, it.x, cy + (it.line - 1) * S(CHIP_LINE),
                box, pg.alpha) then
            kit.tooltip(t('The same element in two slots keeps two up.'))
        end
    end
    readiness(pg, pg.right, cy + (extra == 0 and last.line - 1 or lines) * S(CHIP_LINE), m.avail, m.ready)
end

-- Each tracked player with its Untrack button (one who joined your party or alliance too), then Track for your
-- target.
local function draw_track(view, pg)
    local px = S(BODY)
    for _, list in ipairs({ view.party, view.alliance }) do
        for _, p in ipairs(list) do
            if p.tracked then
                local cy = line(pg, nil, nil)
                local untrack = t('Untrack')
                local bw = kit.button_width(untrack)
                if kit.button('Untrack##sk_untrack_' .. p.name, pg.right - bw, cy, untrack, 'ghost', true, pg.alpha) then
                    act.untrack(p.name)
                end
                local s = ('%s %s'):format(p.tag, game_text(p.name)) .. (JOINED[p.kind] and t(JOINED[p.kind]) or p.job and ('  ' .. p.job) or '')
                if p.shared and not JOINED[p.kind] then s = s .. f('  (from %s)', p.shared) end
                local room = pg.right - bw - S(12) - pg.lx
                kit.text_mid(pg.dl, pg.lx, cy, kit.fit(s, room, kit.fonts.text, px), p.away and P.dim or P.text, kit.fonts.text, px, pg.alpha)
                local where = p.away and t(p.kind == 'tracked' and 'Out of range.' or 'In another zone.') or nil
                local from = p.shared and f('Tracked while %s\'s session lists them; Untrack keeps them off until tracked again.', p.shared)
                local help = where and from and (where .. '\n' .. from) or where or from
                if help and kit.over(pg.lx, cy - S(ROW_H) / 2, room, S(ROW_H)) then kit.tooltip(help) end
            end
        end
    end
    local who = view.track.target
    if who then
        local cy = line(pg, nil, nil)
        if kit.button(('Track %s##sk_track'):format(who), pg.lx, cy, f('Track %s', who), 'accent', true, pg.alpha) then act.track(who) end
        kit.tip(t('Heal, clear, raise and buff them too, with what reaches outside the party. This session only.'))
    else
        note(pg, view.session and f('Target a player outside the alliance in %s\'s game to track them there.', view.session)
            or t('Target a player outside your alliance to track them, or /sk track Name.'))
    end
end

-- A profile's line in the list: lit when it's the one in use. Returns clicked.
local function profile_item(pg, id, name, on, help)
    local ih = S(28)
    local x, y, w = pg.x + S(4), pg.y, pg.w - S(8)
    pg.y = y + ih
    local hovered, clicked = kit.hit(id, x, y, w, ih)
    kit.tip(help)
    local lit = kit.ease(id, on and 1 or 0, 20)
    if lit > 0.01 then
        kit.fill(pg.dl, x, y, w, ih, P.accent_bg, S(3), 0.9 * lit)
        kit.fill(pg.dl, x, y + S(5), S(2), ih - S(10), P.accent, S(1), lit)
    end
    if hovered and not on then kit.fill(pg.dl, x, y, w, ih, P.hover, S(3), 0.8) end
    kit.text_mid(pg.dl, pg.lx, y + ih / 2, name, on and P.white or P.text, kit.fonts.text, S(BODY))
    return clicked
end

-- The name to save under, Save / Save as / New / Delete, then every profile: a click loads it (Default, the working
-- copy as it was before one was loaded).
local function draw_profiles(view, pg)
    local p = view.profiles
    local active = p.active or ''
    local state = profile_names[view.session or '']
    if not state then state = { typed = { '' } }; profile_names[view.session or ''] = state end
    local profile_name = state.typed
    if active ~= state.shown then profile_name[1], state.shown = active, active end
    local cy = line(pg, t('Name'), t('A name for Save or Save as. Each job pair has its own profiles.'))
    local fw = S(260)
    kit.input('##sk_profile_name', pg.right - fw, cy, fw, profile_name, 64, t('Name to save under'))
    local typed = profile_name[1]:match('^%s*(.-)%s*$')
    -- { label, id, kind, help, what a click does }
    local buttons = {
        { 'Save', 'save', 'accent', 'Save the settings as they are now under this name. With a profile loaded and the name changed, '
            .. 'rename that profile instead. Never over another profile: Save as replaces one.',
          function () act.save_profile(typed) end },
        { 'Save as', 'save_as', 'ghost', 'Save the settings as they are now under this name, over any profile already named so.',
          function () act.save_profile(typed, true) end },
        { 'New', 'new', 'ghost', 'Every setting back to its default, on Default. Saved profiles are kept.',
          function () act.new_profile(); profile_name[1] = '' end },
    }
    if p.active then
        buttons[#buttons + 1] = { 'Delete', 'delete', 'danger', f('Delete %s, and go back to Default.', p.active),
                                  function () act.delete_profile(p.active) end }
    end
    for _, b in ipairs(buttons) do b.label = t(b[1]) end
    local by = line(pg, nil, nil, S(ROW_H) + S(4))
    local bx = pg.right - (#buttons - 1) * S(6)
    for _, b in ipairs(buttons) do bx = bx - kit.button_width(b.label) end
    for _, b in ipairs(buttons) do
        local clicked, bw = kit.button(b[1] .. '##sk_profile_' .. b[2], bx, by, b.label, b[3], true, pg.alpha)
        kit.tip(b[2] == 'delete' and b[4] or t(b[4]))  -- Delete's is filled in already
        if clicked then b[5]() end
        bx = bx + bw + S(6)
    end
    if typed ~= p.active and util.contains(p.names, typed) then note(pg, f('%s exists: Save as replaces it.', typed), P.amber) end
    subheader(pg, 'SAVED')
    if profile_item(pg, 'Default##sk_profile_default', t('Default'), p.active == nil,
            t('The working copy: your settings as they were before a profile was loaded.')) then
        act.profile(nil)
    end
    -- (drawn on the draw list, a name with '##' in it is shown whole)
    for i, name in ipairs(p.names) do
        if profile_item(pg, '##sk_profile_' .. i, name, name == p.active) then act.profile(name) end
    end
    pg.y = pg.y + S(6)
    note(pg, t('Changes save to the settings in use; to a profile only with Save.'), P.faint)
end

local function draw_recent(view, pg)
    if #view.recent == 0 then return note(pg, t('Nothing sent yet.')) end
    local px = S(SMALL + 0.5)
    for _, r in ipairs(view.recent) do
        local cy = line(pg, nil, nil, S(24))
        kit.text_right(pg.dl, pg.lx + S(30), cy, f('%ds', r.age), P.faint, kit.fonts.text, px, pg.alpha)
        local tx = pg.lx + S(40)
        kit.text_mid(pg.dl, tx, cy, r.text, P.text, kit.fonts.text, px, pg.alpha)
        local wx = tx + kit.measure(r.text, kit.fonts.text, px) + S(10)
        if pg.right - wx > S(30) then
            kit.text_mid(pg.dl, wx, cy, kit.fit(r.why, pg.right - wx, kit.fonts.text, px), P.dim, kit.fonts.text, px, pg.alpha)
        end
    end
end

-- Sidekick Settings' size, % of the size for the screen: view.ui.scale, held to its slider's range.
local function ui_scale(ui) return util.clamp(math.floor(tonumber(ui and ui.scale) or 100), 50, 200) end

-- The most choices a drop-down's list shows before it scrolls: view.ui.list_rows, held to its slider's range.
local function list_rows(ui) return kit.rows(ui and ui.list_rows) end

-- The themes in Sidekick's ui folder, Standard first, the one drawing lit: a click on another draws Sidekick with it,
-- on every character on this PC. One that failed to load says so, why in its tooltip, and isn't taken.
local function draw_themes(view, pg)
    local th = view.themes
    if not (th and th.list and th.list[1]) then return end
    subheader(pg, 'THEME')
    for _, it in ipairs(th.list) do
        local name = it.standard and t('Standard') or it.name
        local on = it.key == th.current
        if profile_item(pg, '##sk_theme_' .. it.key, it.error and f('%s (failed to load)', name) or name, on,
                it.error and f('Failed to load: %s', it.error) or it.file) and not on and not it.error then
            act.theme(it.key)
        end
    end
    pg.y = pg.y + S(6)
    note(pg, t('Every character on this PC draws with the theme picked here. To add one, put its .lua file in '
        .. 'Sidekick\'s ui folder (ui/README.md says how).'), P.faint)
end

-- Another session's shows only what it sent: its HUD is its own.
local function draw_ui(view, pg)
    if view.session then return draw_recent(view, pg) end
    draw_themes(view, pg)
    local sizes = hud_sizes(view.ui)
    local function size(key, off)
        local l = UI_SLIDER[key]
        slider(pg, l[1], 'ui.' .. key, sizes[key], l[5], 'px', { l[3], l[4] }, off)
    end
    subheader(pg, 'HUD - General')
    switch(pg, 'Show the HUD', 'ui.open', view.ui.open == true,
        'The party\'s HP, MP and TP, apart from this window: closing either leaves the other. Also /sk hud.',
        act.hud)
    size('icon_size')
    switch(pg, 'Show player slot', 'ui.show_slot', sizes.show_slot,
        'The slot on each bar: ME and P1-P5 on the cards, B0-C5 and T1... on the rows, PET on a pet\'s card. Off, the '
        .. 'names alone.')
    size('gap')
    switch(pg, 'Hide unused MP bars', 'ui.hide_mp', view.ui.hide_mp ~= false,
        'Leave out the MP bar of a member or pet with no MP (0/0): a job without it, a wyvern, a jug pet.')
    switch(pg, 'Lock position', 'ui.locked', view.ui.locked == true,
        'Keep the HUD and the widget where they are: dragging them no longer moves them.')
    subheader(pg, 'HUD - Colors')
    switch(pg, 'Job colors', 'ui.job_colors', sizes.job_colors,
        'Each HP bar in its main job\'s color, a pet\'s in its owner\'s. One whose job can\'t be read (an alliance '
        .. 'member out of your zone or /anon, a tracked player before a /check) is grey.')
    switch(pg, 'Subjob color', 'ui.sub_colors', sizes.sub_colors,
        'Blend each member\'s HP bar into its subjob\'s color, by Split and Blend. A pet keeps its owner\'s main job '
        .. 'color.')
    local unblended = not (sizes.job_colors and sizes.sub_colors) and 'Needs Job colors and Subjob color on.' or nil
    pick(pg, 'Split', 'Split##sk_ui_split', t(hpbar.SPLIT[sizes.split].label), function ()
        for _, s in ipairs(hpbar.SPLITS) do
            if kit.selectable(t(s.label) .. '##sk_ui_split_' .. s.key, s.key == sizes.split) then act.set('ui.split', s.key) end
        end
    end, 'Where the subjob\'s color goes. Diagonal: the bottom-right corner, under a 45° line down from the fill\'s '
        .. 'top-right. Horizontal: the bottom half. Vertical: the right half.', nil, unblended)
    slider(pg, 'Blend', 'ui.blend', sizes.blend,
        'How gradually the main job\'s color turns into the subjob\'s: 0% is a hard edge, 100% the widest fade.', '%',
        { 0, 100 }, unblended)
    switch(pg, 'HP glow', 'ui.hp_glow', sizes.hp_glow,
        'A glow round the HP bar as the name changes color: yellow from 75% HP, orange from 50%, red from 25%. None on '
        .. 'someone dead or away.')
    subheader(pg, 'HUD - Party')
    for _, key in ipairs({ 'name_size', 'text_size', 'hp_width', 'hp_height', 'mp_width', 'mp_height', 'mp_offset',
                           'tp_width', 'tp_height', 'tp_offset' }) do
        size(key)
    end
    subheader(pg, 'HUD - Buffs')
    switch(pg, 'Buff icons', 'ui.buff_icons', sizes.buff_icons,
        'A row of icons along the top of each party card\'s HP bar: the statuses on you, your party and your trusts, '
        .. 'the closest to wearing off first. Point at one for its name; those past the bar\'s end are counted in the '
        .. 'last place (+N): point at it to list them.')
    local no_icons = not sizes.buff_icons and 'Needs Buff icons on.' or nil
    size('buff_size', no_icons)
    size('buff_offset', no_icons)
    switch(pg, 'Buff timers', 'ui.buff_timers', sizes.buff_timers,
        'The time left on each of your own buffs, on its icon: 3h, 25m, 47s, the closest to wearing off first. Exact: '
        .. 'the game times your own.')
    switch(pg, 'Party buff timers', 'ui.buff_party_timers', sizes.buff_party_timers,
        'The time left on a party member\'s or trust\'s buff too, where known: Sidekick saw it land, from a spell whose '
        .. 'duration it knows (Protect, Shell, Haste, Refresh, Regen, songs, storms...). An estimate, by that spell\'s '
        .. 'base duration: gear or merits that lengthen it aren\'t counted, and once it runs out with the buff still on, '
        .. 'its time goes.')
    size('buff_timer_size', no_icons)  -- the +N's size too, with both timers off
    subheader(pg, 'HUD - Pet')
    for _, key in ipairs({ 'pet_hp_width', 'pet_hp_height', 'pet_hp_offset', 'pet_mp_width', 'pet_mp_height',
                           'pet_mp_offset', 'pet_tp_width', 'pet_tp_height', 'pet_tp_offset' }) do
        size(key)
    end
    subheader(pg, 'HUD - Alliance / Tracked')  -- last, as the alliance's and tracked players' rows are in the HUD
    for _, key in ipairs({ 'ally_text_size', 'ally_hp_width', 'ally_hp_height', 'ally_mp_width', 'ally_mp_height',
                           'ally_mp_offset' }) do
        size(key)
    end
    subheader(pg, 'Widget')
    switch(pg, 'Show the widget', 'ui.widget', view.ui.widget == true,
        'One row of its own: each character\'s name (yours, then each other Sidekick session\'s), its Start/Stop and its '
        .. 'Settings. Right-click a name to load a profile. Up with the HUD closed too. Also /sk widget.')
    slider(pg, 'Widget size', 'ui.widget_size', widget_size(view.ui), 'Pixels: the widget\'s text and icons\' height.',
        'px', WIDGET_SIZES)
    subheader(pg, 'Sidekick Settings')
    slider(pg, 'Size', 'ui.scale', ui_scale(view.ui),
        'This window\'s size, % of the size that suits your screen. Taken up once the slider is let go.', '%', { 50, 200 })
    slider(pg, 'Drop-down rows', 'ui.list_rows', list_rows(view.ui),
        'The most choices a drop-down or the widget\'s profile menu shows at once; scroll for the rest. Lower it on a '
        .. 'small screen.', nil,
        kit.LIST_ROWS)
    subheader(pg, 'LOG')
    draw_recent(view, pg)
    subheader(pg, 'CLIENT')
    switch(pg, 'Japanese client', 'japanese', view.japanese,
        'Send spell, ability and item names in Japanese, and show Sidekick in Japanese, on every job.')
    -- (only ever shown in English: the window can't draw Japanese then)
    if view.japanese and not lang.drawable then
        local needs = kit.dynamic and 'a Japanese font in Windows\' Fonts (Meiryo, Yu Gothic or MS Gothic)'
            or 'a Japanese font in Ashita\'s boot config, [ashita.imgui.fonts] with is_jp (Sidekick\'s README says '
            .. 'how), and a restart'
        note(pg, 'This window stays in English: Japanese needs ' .. needs .. '. Names still go out in Japanese.'
            .. (kit.ja_error and ' (Ashita\'s fonts couldn\'t be read: ' .. kit.ja_error .. ')' or ''), P.amber)
    end
end

-- Rows ------------------------------------------------------------------------------

local HOLD_TIP = 'Wait while a modifier picked here can\'t go with the spell (on recast, too few charges, the wrong Arts, '
    .. 'Accession unable to spread it, or short of MP for it); otherwise the spell goes without it.'

local MATCH_WEATHER_TIP = 'Cast the storm matching the zone\'s weather. With no elemental weather, the last one you picked goes.'
local MATCH_ELEMENT_TIP = 'Cast the one your weather (a storm on you counts) and the day favor most. '
    .. 'With neither on its side (Lightsday under clear skies, say: there is no light one), the last one you picked goes.'
local TIER_TIP = 'Untick to never heal with it; the other tiers still go.'
local WAKE_TIP = 'Untick to never heal with it; the other tiers still go, and it still wakes a sleeper.'

-- A row's gate, as a pill after its name: Combat in the palette's rose, Idle in its teal. `word`, when
-- there, is its key in core/ja.lua: Idle's there is the rune set's 通常時, a gate's 戦闘外.
local GATES = {
    combat = { label = 'Combat', tint = P.rose,
               help = 'Only in combat: while there is a battle target, and for a few seconds after.',
               fixed = 'Built in: it only goes in combat.' },
    idle = { label = 'Idle', word = 'Idle (gate)', tint = P.teal,
             help = 'Only out of combat: once the battle target has been gone a few seconds.',
             fixed = 'Built in: it only goes out of combat.' },
}
-- The pills in the order they're drawn, by the gate that leads: both (with no gate, Combat first), or one alone.
local BOTH = { combat = { 'combat', 'idle' }, idle = { 'idle', 'combat' } }
local ALONE = { combat = { 'combat' }, idle = { 'idle' } }
local GATE_GAP = 4

local function gate_label(gate)
    local spec = GATES[gate]
    return lang.on and t(spec.word or spec.label) or spec.label
end

-- The room row `r`'s pills take, hovered or not, so its name leaves it either way and the one set stays put.
local function gate_room(r)
    if r.gate_fixed then return GATES[r.gate] and kit.pill_width(gate_label(r.gate)) or 0 end
    return kit.pill_width(gate_label('combat')) + S(GATE_GAP) + kit.pill_width(gate_label('idle'))
end

-- The gates row `r` shows, in order (nil for none): the one it's set to (or has built in), then, while the row is
-- hovered (`reveal`, eased: the other fades out as it ends) and its gate isn't built in, the other. `lead` (revealed)
-- goes first.
local function gate_order(r, reveal, lead)
    if r.gate_fixed or reveal <= 0 then return ALONE[r.gate] end
    return BOTH[lead or 'combat']
end

-- The gates of `order` from x, centred on cy: a click on one sets the row's gate to it (the other goes), a click on the
-- one set clears it. The one not set is drawn at `reveal`; all dimmed while the row is off, as its name is. Ids by the
-- English words, whatever the language.
local function draw_gates(id, r, order, x, cy, reveal, alpha)
    alpha = alpha * (r.on and 1 or 0.5)
    for _, gate in ipairs(order) do
        local spec, set, label = GATES[gate], gate == r.gate, gate_label(gate)
        if kit.pill(spec.label .. '##' .. id .. '_gate', x, cy, label, spec.tint, set, not r.gate_fixed,
                alpha * (set and 1 or reveal)) then
            act.gate(r.key, not set and gate or nil)
        end
        if r.gate_fixed then kit.tip(t(spec.fixed))
        else
            kit.tip(t(spec.help) .. (set and t('\nClick again to let it go any time.') or '')
                .. (r.also and f('\nShared with its row under %s: set here, it is set there too.', t(r.also)) or ''))
        end
        x = x + kit.pill_width(label) + S(GATE_GAP)
    end
end

-- By window and row id (kit.prefix, as kit.ease's), while the pointer is over the row: the gate it had when the
-- pointer came (false for none).
local leads = {}

-- How far the pointer's being over a row's band (`y`, `h` tall) has eased in, for its gate pills, and the gate they
-- lead with: the one set (`gate`), but while the pointer stays, the one set when it came, so a click never moves a pill
-- from under it (Idle clicked stays second, where a second click clears it; it goes first once the pointer leaves).
local function revealed(pg, id, y, h, gate)
    local over, lead, key = kit.over(pg.x + S(4), y, pg.w - S(8), h), gate, kit.prefix .. id
    if not over then
        leads[key] = nil
    else
        if leads[key] == nil then leads[key] = gate or false end
        lead = leads[key]
    end
    return kit.ease(id .. '_gates', over and 1 or 0, 22), lead
end

-- By window and tier id (kit.prefix, as leads), while the pointer is over a heal's line: the order its stratagems had
-- when it came, by name.
local mod_orders = {}

-- Heal tier `tr`'s stratagem chips ({ w, m, x, line }), laid out from `x` on lines whose first's middle is `cy`; `id`
-- its id. Those on come first, then the others, each in the catalog's order; but while the pointer is over their
-- lines, in the order they had when it came, so a click never moves one from under it (one turned on there joins those
-- on once the pointer leaves). Returns them, the lines they take (1 at least) and whether the pointer is over those.
local function tier_chips(pg, id, tr, x, cy)
    local key, mods = kit.prefix .. id, tr.mods or {}
    local function lay(order)
        local chips = {}
        for i, m in ipairs(order) do chips[i] = { w = kit.chip_width(m.label), m = m } end
        return chips, #chips > 0 and flow(chips, x, pg.right, S(4)) or 1
    end
    local function lit_first()
        local order = {}
        for _, lit in ipairs({ true, false }) do
            for _, m in ipairs(mods) do
                if m.on == lit then order[#order + 1] = m end
            end
        end
        return order
    end
    local order = lit_first()
    if mod_orders[key] then
        local of, kept = {}, {}
        for _, m in ipairs(mods) do of[m.name] = m end
        for _, name in ipairs(mod_orders[key]) do kept[#kept + 1] = of[name] end
        -- Not the stratagems it came to (another job's view): as if it had just come.
        if #kept == #mods then order = kept else mod_orders[key] = nil end
    end
    local chips, n = lay(order)
    local over = kit.over(pg.x + S(4), cy - S(CHIP_LINE) / 2, pg.w - S(8), n * S(CHIP_LINE))
    if not over and mod_orders[key] then
        mod_orders[key] = nil
        chips, n = lay(lit_first())
    elseif over and not mod_orders[key] then
        local names = {}
        for i, m in ipairs(order) do names[i] = m.name end
        mod_orders[key] = names
    end
    return chips, n, over
end

-- Heal tier `tr`'s stratagem chips (tier_chips's, from its first line's middle `cy`), `id` its id: those on always;
-- with the pointer `over` their lines, the others too, eased in, as a row's gate pills. Dimmed while the heal can't go
-- (its row off, or it unticked), as its name is. Each one's tooltip is what it does ('Half the MP').
local function tier_mods(pg, id, r, tr, chips, cy, over)
    local reveal = kit.ease(id .. '_mods', over and 1 or 0, 22)
    local alpha = pg.alpha * (r.on and tr.on and 1 or 0.5)
    for _, c in ipairs(chips) do
        local m = c.m
        if m.on or reveal > 0 then
            if kit.chip(m.label .. '##' .. id .. '_mod_' .. m.name, c.x, cy + (c.line - 1) * S(CHIP_LINE), c.w, m.label,
                    m.on and 'on' or 'off', true, alpha * (m.on and 1 or reveal)) then
                act.heal_mod(tr.name, m.name, not m.on)
            end
            kit.tip((((m.note or lang.name(m.name)):gsub('^%l', string.upper))))
        end
    end
end

local NAME_MIN = 72  -- px a row's name keeps (when it's that long) before its readiness gives way

-- Row `r`'s readiness, ending at `right`: ready or why not, cut to leave its name (`label`, from `lx`: NAME_MIN of
-- it at least) and its gate pills' `room`; with the pointer over it, its action's name (r.action), after the reason
-- in full when that's cut. Returns where it starts.
local function row_readiness(pg, r, label, lx, right, cy, room)
    local px = S(SMALL + 0.5)
    local keep = math.min(kit.measure(label, kit.fonts.text, S(BODY)), S(NAME_MIN))
    local avail = kit.fit(r.avail, right - lx - keep - S(8) - room - S(12), kit.fonts.text, px)
    local aw = kit.measure(avail, kit.fonts.text, px)
    readiness(pg, right, cy, avail, r.ready)
    local whole = avail ~= r.avail and r.avail or nil
    if (whole or r.action) and kit.over(right - aw, cy - S(10), aw, S(20)) then
        kit.tooltip(whole and r.action and whole .. '\n' .. r.action or whole or r.action)
    end
    return right - aw
end

-- One row per settings key: its name (and how many you carry), ready or why not, its switch. Under that, on their
-- own lines: its pick, then its targets a row at a time (ME P1-P5, then B0-B5, C0-C5 and tracked; no empty slot), then its
-- modifiers fired before its spell (Penury, Celerity, Accession, Embolden...) and Hold, then a heal's tiers as
-- checkboxes; a heal row whose heals take stratagems (SCH's) has each on a line of its own, its stratagems after it
-- from one column (tier_mods). Its gate's pills (Combat, Idle) follow its name, pick or not.
local function family_row(pg, sid, r)
    local id = sid .. '_' .. r.key
    local n = r.count or r.tools
    local hold = t('Hold')
    local laid, tlines = {}, 0
    for _, group in ipairs(slot_groups(r.targets)) do
        local items = {}
        for j, tg in ipairs(group) do items[j] = { w = S(CHIP_W), t = tg } end
        laid[#laid + 1] = { items = items, at = tlines }
        tlines = tlines + flow(items, pg.lx, pg.right, S(4))
    end
    local mods = {}
    for _, m in ipairs(r.mods or {}) do mods[#mods + 1] = { w = kit.chip_width(m.label), m = m } end
    if r.mods then mods[#mods + 1] = { w = kit.chip_width(hold), hold = true } end
    local mod_lines = #mods > 0 and flow(mods, pg.lx, pg.right, S(4)) or 0
    local pick_lines = r.choices and 1 or 0
    -- The first line under the name: line() puts the name's middle (cy) ROW_H / 2 down, whatever the row's height.
    local top = pg.y + S(ROW_H) / 2 + S(ROW_H) / 2 + S(CHIP_LINE) / 2 - S(2)
    local tiers, px_tier, tier_lines = {}, S(SMALL + 0.5), 0
    if r.heal_mods then
        local name_w = 0
        for _, tr in ipairs(r.tiers) do name_w = math.max(name_w, kit.measure(tr.label, kit.fonts.text, px_tier)) end
        local mx = pg.lx + S(kit.CB) + S(6) + name_w + S(12)  -- the stratagems' column
        for _, tr in ipairs(r.tiers) do
            local tid = id .. '_' .. tr.name
            local chips, chip_lines, over = tier_chips(pg, tid, tr, mx,
                top + (pick_lines + tlines + mod_lines + tier_lines) * S(CHIP_LINE))
            tiers[#tiers + 1] = { x = pg.lx, line = tier_lines + 1, tr = tr, id = tid, chips = chips, over = over }
            tier_lines = tier_lines + chip_lines
        end
    else
        for _, tr in ipairs(r.tiers or {}) do
            tiers[#tiers + 1] = { w = S(kit.CB) + S(6) + kit.measure(tr.label, kit.fonts.text, px_tier), pre = S(8), tr = tr }
        end
        tier_lines = #tiers > 0 and flow(tiers, pg.lx, pg.right, S(4)) or 0
    end
    local lines = pick_lines + tlines + mod_lines + tier_lines
    local y0, h = pg.y, S(ROW_H) + lines * S(CHIP_LINE) + (lines > 0 and S(4) or 0)
    local cy = line(pg, nil, nil, h)
    local reveal, lead = revealed(pg, id, y0, h, r.gate)
    local gates, room = gate_order(r, reveal, lead), gate_room(r)

    -- An item shows how many you carry, ninjutsu their tools; ### keeps its id while the count changes.
    local sx = pg.right - S(kit.SW_W)
    local on, flipped = kit.switch(n and ('%s (%d)###%s'):format(r.label, n, id) or r.label .. '##' .. id, sx, cy, r.on, true, pg.alpha)
    if flipped then act.row(r.key, on) end
    local label = n and ('%s (%d)'):format(r.label, n) or r.label
    local ax = row_readiness(pg, r, label, pg.lx, sx - S(12), cy, room)
    local name = kit.fit(label, ax - S(12) - pg.lx - room - S(8), kit.fonts.text, S(BODY))
    kit.text_mid(pg.dl, pg.lx, cy, name, r.on and P.text or P.dim, kit.fonts.text, S(BODY), pg.alpha)
    if gates then
        draw_gates(id, r, gates, pg.lx + kit.measure(name, kit.fonts.text, S(BODY)) + S(8), cy, reveal, pg.alpha)
    end

    local any = false
    for _, m in ipairs(r.mods or {}) do any = any or m.on end
    local line_i = 0
    if r.choices then
        line_i = 1
        kit.dropdown('##pick_' .. id, pg.lx, top, S(PICK_W), r.choice, true, pg.alpha, function ()
            for _, c in ipairs(r.choices) do
                -- Enspells, storms: Auto first, following the sky (Match); a tier picked leaves it.
                if c.match then
                    if kit.selectable(c.label, r.match) then act.match(r.key, true) end
                    kit.tip(t(r.match_rule == 'weather' and MATCH_WEATHER_TIP or MATCH_ELEMENT_TIP))
                elseif kit.selectable(c.label, not r.match and c.name == r.pick) then
                    act.pick(r.key, c.name)
                end
            end
        end)
    end
    for _, g in ipairs(laid) do
        for _, it in ipairs(g.items) do
            local tg = it.t
            local icy = top + (line_i + g.at + it.line - 1) * S(CHIP_LINE)
            if kit.chip(tg.label .. '##' .. id .. tg.slot, it.x, icy, it.w, tg.label, slot_look(tg), not tg.immune, pg.alpha) then
                act.target(r.key, tg.slot, not tg.on)
            end
            kit.tip(slot_tip(tg, tg.name and game_text(tg.name) or t('empty slot')))
        end
    end
    line_i = line_i + tlines
    for _, it in ipairs(mods) do
        local icy = top + (line_i + it.line - 1) * S(CHIP_LINE)
        if it.hold then
            -- With no modifier on, it waits for nothing: an outline, but kept and still clickable.
            if kit.chip('Hold##' .. id .. '_hold', it.x, icy, it.w, hold, not any and 'empty' or r.hold and 'held' or 'off', true, pg.alpha) then
                act.hold(r.key, not r.hold)
            end
            kit.tip(t(HOLD_TIP) .. (any and '' or t('\nNo modifier is on here: it waits for nothing.')))
        else
            local m = it.m
            if kit.chip(m.label .. '##' .. id .. '_mod_' .. m.name, it.x, icy, it.w, m.label, m.on and 'on' or 'off', true, pg.alpha) then
                act.mod(r.key, m.name, not m.on)
            end
            kit.tip(m.note and f('%s first: %s', lang.name(m.name), m.note) or lang.name(m.name))
        end
    end
    line_i = line_i + mod_lines
    for _, it in ipairs(tiers) do
        local tr, icy = it.tr, top + (line_i + it.line - 1) * S(CHIP_LINE)
        local ticked, ticks = kit.checkbox(tr.label .. '##sk_heal_spell_' .. tr.name, it.x, icy, tr.on, true, pg.alpha)
        if ticks then act.heal_spell(tr.name, ticked) end
        kit.tip(t(tr.wakes and WAKE_TIP or TIER_TIP))
        kit.text_mid(pg.dl, it.x + S(kit.CB) + S(6), icy, tr.label, r.on and tr.on and P.text2 or P.dim, kit.fonts.text,
            px_tier, pg.alpha)
        if it.chips then tier_mods(pg, it.id, r, tr, it.chips, icy, it.over) end
    end
end

local REMOVER_TIP = 'Untick to never use it: the debuffs only it removes are greyed out below.'
local MOD_TIP = 'Tick to use it just before the spell it fits, when it is ready; the spell never waits for it.'
local DEBUFF_TIP = 'Untick to leave it on: worth it for what doesn\'t matter to your job (MP Down on a Warrior).'

-- Debuff removal's spells and abilities, a checkbox each: its name, then ready or why not at the right.
local function remover_row(pg, sid, r)
    local id, y0 = sid .. '_' .. r.key, pg.y
    local cy = line(pg, nil, nil)
    local reveal, lead = revealed(pg, id, y0, S(ROW_H), r.gate)
    local gates, room = gate_order(r, reveal, lead), gate_room(r)
    local on, flipped = kit.checkbox(r.label .. '##' .. sid .. '_with_' .. r.key, pg.lx, cy, r.on, true, pg.alpha)
    if flipped then act.row(r.key, on) end
    kit.tip(t(r.mod and MOD_TIP or REMOVER_TIP) .. (r.shared and t('\nIt heals too: unticked here, it is unticked under Heal.') or ''))
    local lx = pg.lx + S(kit.CB) + S(10)
    local ax = row_readiness(pg, r, r.label, lx, pg.right, cy, room)
    local name = kit.fit(r.label, ax - S(12) - lx - room - S(8), kit.fonts.text, S(BODY))
    kit.text_mid(pg.dl, lx, cy, name, r.on and P.text or P.dim, kit.fonts.text, S(BODY), pg.alpha)
    if gates then draw_gates(id, r, gates, lx + kit.measure(name, kit.fonts.text, S(BODY)) + S(8), cy, reveal, pg.alpha) end
end

-- A tab for everyone, then one for each player removal runs on, then None, All and the
-- tab's debuffs. Everyone's are those of each player without a set of their own.
local function debuff_panel(pg, pane, debuffs, who)
    local everyone = t('Everyone')
    local tabs = { { label = everyone, id = '*', w = kit.chip_width(everyone),
                     tip = t('Everyone without a set of their own, and whoever joins. A player\'s first change gives them their own.') } }
    for _, tg in ipairs(who or {}) do
        if tg.on and tg.name then
            tabs[#tabs + 1] = { label = tg.label, id = tg.slot, name = tg.name, w = S(CHIP_W), tip = game_text(tg.name) }
        end
    end
    local active = tabs[1]
    for _, tab in ipairs(tabs) do
        if tab.name ~= nil and tab.name == pane.debuff then active = tab end
    end
    pane.debuff = active.name
    local items = {}
    for i, tab in ipairs(tabs) do items[i] = { w = tab.w, t = tab } end
    local n = flow(items, pg.lx, pg.right, S(4))
    local y = pg.y
    line(pg, nil, nil, n * S(CHIP_LINE))
    for _, it in ipairs(items) do
        local tab = it.t
        if kit.chip(tab.label .. '##remove_tab_' .. tab.id, it.x, y + (it.line - 0.5) * S(CHIP_LINE), it.w,
                tab.label, tab == active and 'on' or 'off', true, pg.alpha) then
            active, pane.debuff = tab, tab.name
        end
        kit.tip(tab.tip)
    end
    local whose = active.name or '*'
    local none, all, names = t('None'), t('All'), {}
    local chips = { { w = kit.button_width(none), kind = 'none' }, { w = kit.button_width(all), kind = 'all' } }
    for _, r in ipairs(debuffs) do
        chips[#chips + 1] = { w = kit.chip_width(r.label), r = r }
        names[#names + 1] = r.key
    end
    local clines = flow(chips, pg.lx, pg.right, S(4))
    local cy0 = pg.y
    line(pg, nil, nil, clines * S(CHIP_LINE))
    for _, it in ipairs(chips) do
        local icy = cy0 + (it.line - 0.5) * S(CHIP_LINE)
        if it.kind == 'none' then
            if kit.button('None##remove_debuff_none', it.x, icy, none, 'ghost', true, pg.alpha) then
                act.debuffs(names, false, active.name)
            end
            kit.tip(t('Leave all of these debuffs on.'))
        elseif it.kind == 'all' then
            if kit.button('All##remove_debuff_all', it.x, icy, all, 'ghost', true, pg.alpha) then
                act.debuffs(names, true, active.name)
            end
            kit.tip(t('Remove all of these debuffs.'))
        else
            local r = it.r
            local on = r.on
            if active.name and r.own and r.own[active.name] ~= nil then on = r.own[active.name] end
            local usable = r.usable ~= false
            if kit.chip(r.label .. '##remove_' .. whose .. '_' .. r.key, it.x, icy, it.w, r.label,
                    not usable and 'empty' or on and 'on' or 'off', usable, pg.alpha) then
                act.debuff(r.key, not on, active.name)
            end
            local by = r.action ~= '' and f('Removed by %s', r.action) .. '\n' or ''
            local left = not on and not usable and t('\nSwitched off: left on once something removes it again.') or ''
            local how = usable and DEBUFF_TIP or 'Tick something above that removes it.'
            kit.tip(('%s%s\n%s%s'):format(by, r.avail, t(how), left))
        end
    end
end

-- Spells and abilities, then items (rows with a count) under a heading of their own. Debuff removal lists who it
-- runs on, then its spells and abilities as checkboxes, then a tab of debuff chips for everyone and for each player
-- it runs on.
local function section_rows(pg, s, has_body, pane)
    local removers, debuffs, acts, items = {}, {}, {}, {}
    for _, r in ipairs(s.rows) do
        table.insert(r.remover and removers or r.debuff and debuffs or r.count and items or acts, r)
    end
    if s.who then
        local tip = t(WHO_TIP)
        draw_slot_rows(pg, s.who, function (tg)
            return tg.label .. '##sk_remove_who_' .. tg.slot
        end, function (tg)
            return tg.name and game_text(tg.name) .. '\n' .. tip or t('empty slot')
        end, function (tg)
            if tg.name then act.who(tg.name, not tg.on) end
        end)
    end
    if #removers > 0 then
        subheader(pg, 'REMOVERS')
        for _, r in ipairs(removers) do
            remover_row(pg, s.id, r)
        end
    end
    if #debuffs > 0 then
        subheader(pg, 'DEBUFFS')
        debuff_panel(pg, pane, debuffs, s.who)
    end
    if #acts > 0 and has_body then subheader(pg, 'ACTIONS') end
    for _, r in ipairs(acts) do family_row(pg, s.id, r) end
    if #items > 0 then
        subheader(pg, 'ITEMS')
        for _, r in ipairs(items) do family_row(pg, s.id, r) end
    end
end

-- Sidekick Settings -----------------------------------------------------------------------

local SWITCH_HELP = {
    follow = 'Follow the leader once they are further away than the distance: mounted, in a safe zone and with '
        .. 'automation stopped too.',
    heal = 'Heal the party with the rows that are on.',
    revive = 'Raise fallen members with the rows that are on.',
    wake = 'Wake a sleeping member with a cure or waltz that is on under Heal; an area one for two or more.',
    remove = 'Remove the debuffs that are on for the players that are on, with the spells, abilities and items ticked.',
    buff = 'Keep the buffs that are on up on their targets.',
    roll = 'Keep the rolls picked up, and Double-Up the last one by the risk picked. Held for the group with '
        .. 'Hold area buffs, as an area buff.',
    song = 'Keep the songs picked up: the area ones on everyone near you, then each member\'s own through Pianissimo. '
        .. 'Held for the group with Hold area buffs, as an area buff.',
    geo = 'Keep a luopan down: the Geo row\'s on its target, or the Geo debuff\'s on your battle target in combat. '
        .. 'Full Circle recalls it when its target leaves it, and a debuff\'s after combat.',
    rune = 'Keep the runes picked up: a ward\'s set once it is ready, then the ward in combat; the Idle set the rest '
        .. 'of the time. Lunge and Swipe are yours: the runes go back up after.',
    pet = 'Look after your pet, and send it in, with the rows that are on.',
    maneuver = 'Keep the maneuvers picked up on you while your automaton is out (none under Overload).',
    recover = 'Get MP and TP back with the rows that are on.',
    rest = 'Rest for MP out of combat once it falls under a line; stand at full MP, or when the leader leaves.',
    afk = 'While running, pause automation once no one in your party has moved and there has been no combat for '
        .. 'a while; your own movement wakes it (a pull doesn\'t), and so does the leader leaving with Follow on. '
        .. 'Nothing is stopped or saved.',
}

local BODIES = {
    follow = draw_follow, heal = draw_heal_settings, recover = draw_recover_settings, buff = draw_buff_settings,
    roll = draw_rolls, song = draw_songs, geo = draw_geo, rune = draw_runes, maneuver = draw_maneuvers,
    pet = draw_pet_settings, rest = draw_rest, afk = draw_afk, track = draw_track, ui = draw_ui, profile = draw_profiles,
}

-- Another session's shows only its Wait for first hit, kept with its job pair: the rest are this PC's, in `ui`, which it
-- doesn't send.
function BODIES.automation(view, pg)
    switch(pg, 'Wait for first hit', 'opener.on', view.opener.on,
        'Leading a party with Trusts, hold everything but critical healing each time you engage or switch target, '
        .. 'until your first auto-attack there, hit or miss: Trusts wait for it, and actions put it off. Turn it off to '
        .. 'fight without swinging (at range).')
    if view.session then return end
    switch(pg, 'After zone stop', 'ui.zone_stop', view.ui.zone_stop == true,
        'Stop automation each time you zone, logging in and out too: it stays stopped in the new zone until you start '
        .. 'it.')
    switch(pg, 'Queue my commands', 'ui.queue_commands', view.ui.queue_commands == true,
        'While automation runs, your own /ja, /ma, /ws, /ra and /item (typed, a macro, or Multisend) wait for '
        .. 'Sidekick\'s cast to land and go first, instead of failing. One at a time: a newer one replaces it. Shown on '
        .. 'your HUD card till it goes; dropped after 10 s. Off: they go straight to the game.')
    switch(pg, 'Always load stopped', 'ui.load_stopped', view.ui.load_stopped ~= false,
        'Start stopped each time Sidekick loads. Off: automation comes back as it was when Sidekick last ran, running '
        .. 'or stopped.')
end

-- A section's heading: a chevron and its title (a click folds it), a line, its switch at the end. Returns folded.
local function heading(pane, pg, s)
    local dl, cy = pg.dl, pg.y + S(HEAD_H) / 2
    local line_end, help = pg.right, SWITCH_HELP[s.id] and t(SWITCH_HELP[s.id])
    if s.on ~= nil then
        local on, flipped = kit.switch(s.title .. '##sk_on_' .. s.id, line_end - S(kit.SW_W), cy, s.on, true)
        kit.tip(help)
        if flipped then act.section(s.id, on) end
        line_end = line_end - S(kit.SW_W) - S(12)
    end
    local font, px, spacing = kit.fonts.semi_italic, S(SMALL), math.max(1, S(1.2))
    local title = string.upper(t(s.title))
    local tw = kit.text_spaced(nil, 0, 0, title, nil, font, px, spacing)
    local hovered, clicked = kit.hit('##sk_fold_' .. s.id, pg.x + S(2), cy - S(12), S(LEFT) - S(2) + tw + S(8), S(24))
    kit.tip(help)
    if clicked then pane.folded[s.id] = not pane.folded[s.id] or nil end
    local folded = pane.folded[s.id] == true
    kit.icon(dl, folded and 'right' or 'down', pg.x + S(GUTTER), cy, S(11), hovered and P.teal or P.faint)
    local base = s.on == false and kit.mix(P.teal, P.dim, 0.55) or P.teal
    kit.text_spaced(dl, pg.lx, cy, title, kit.mix(base, P.white, hovered and 0.25 or 0), font, px, spacing)
    local tx = pg.lx + tw + S(10)
    if line_end > tx then kit.line(dl, tx, cy, line_end, cy, P.line) end
    pg.y = pg.y + S(HEAD_H) + S(2)
    return folded
end

-- Its heading (none when the page says it already: Profiles, Automation, UI / Log), its settings, then its rows;
-- switched off, they're drawn faded, still settable.
local function draw_section(view, pane, pg, s, page)
    if not (s.on == nil and s.title == page) and heading(pane, pg, s) then return end
    pg.alpha = s.on == false and 0.55 or 1
    local body = BODIES[s.id]
    if body then body(view, pg) end
    if s.rows then section_rows(pg, s, body ~= nil, pane) end
    pg.alpha = 1
    pg.y = pg.y + S(14)
end

-- The pages: one per `header`, in the order the sections come. `on`: a switch of one of its sections is.
local function pages_of(view)
    local pages, of = {}, {}
    for _, s in ipairs(view.sections) do
        local p = of[s.header]
        if not p then
            p = { name = s.header, sections = {} }
            of[s.header], pages[#pages + 1] = p, p
        end
        p.sections[#p.sections + 1] = s
        if s.on ~= nil then p.switches, p.on = true, p.on or s.on end
    end
    return pages
end

local function find(pages, name)
    for _, p in ipairs(pages) do if p.name == name then return p end end
end

-- The page shown first: the first of the list's top, not its foot.
local function first(pages)
    for _, p in ipairs(pages) do if not FOOT[p.name] then return p.name end end
    return pages[1] and pages[1].name
end

-- A page's line in the list: a dot, teal while one of its switches is on (a ring when all are off), its name and
-- `tag` (the profile loaded). A click shows it. Returns its height.
local function nav_item(pane, page, x, y, w, tag)
    local dl, ih = imgui.GetWindowDrawList(), S(NAV_H)
    local hovered, clicked = kit.hit('##sk_page_' .. page.name, x, y, w, ih)
    if clicked then pane.page = page.name end
    local active = pane.page == page.name
    local lit = kit.ease('nav.' .. page.name, active and 1 or 0, 20)
    if lit > 0.01 then
        kit.fill(dl, x, y, w, ih, P.accent_bg, 0, 0.9 * lit)
        kit.fill(dl, x, y, S(2), ih, P.accent, 0, lit)
    end
    if hovered and not active then kit.fill(dl, x, y, w, ih, P.hover, 0, 0.7) end
    local cy, dx = y + ih / 2, x + S(PAD) + S(4)
    if page.switches and page.on then kit.circle(dl, dx, cy, S(3.5), P.teal)
    elseif page.switches then kit.ring(dl, dx, cy, S(3.5), P.faint) end
    if hovered and page.switches and not page.on then kit.tooltip(t('Every switch here is off.')) end
    local nx, px, name = x + S(PAD) + S(16), S(BODY + 0.5), t(page.name)
    kit.text_mid(dl, nx, cy, name, active and P.white or P.text, kit.fonts.text, px)
    if tag then
        local room = x + w - S(PAD) - (nx + kit.measure(name, kit.fonts.text, px) + S(8))
        if room > S(20) then
            kit.text_right(dl, x + w - S(PAD), cy, kit.fit(tag, room, kit.fonts.text, S(SMALL)), P.faint, kit.fonts.text, S(SMALL))
        end
    end
    return ih
end

-- Whose settings these are (Sidekick Settings, or the session's name), its job and whether it runs; then its pages, and
-- Profiles, Automation and UI / Log at the foot.
local function draw_sidebar(view, pane, pages, name, x, y, w, h)
    local dl, pad = imgui.GetWindowDrawList(), S(PAD)
    local st = view.status
    local title_px, small = S(BODY), S(SMALL)
    kit.text_mid(dl, x + pad, y + S(24), kit.fit(name or t('Sidekick Settings'), w - pad * 2, kit.fonts.semi, title_px), P.white, kit.fonts.semi, title_px)
    kit.text_mid(dl, x + pad, y + S(46), kit.fit(view.job, w - pad * 2, kit.fonts.text, small), P.dim, kit.fonts.text, small)
    kit.circle(dl, x + pad + S(3), y + S(65), S(3), st.running and P.teal or P.faint)
    kit.text_mid(dl, x + pad + S(12), y + S(65), t(st.state), st.running and P.teal or P.dim, kit.fonts.text, small)
    if kit.over(x, y, w, S(78)) then
        kit.tooltip(name and t('Changes here are sent to that session, which applies them within a second or so.') or status_tip(view))
    end
    local ny = y + S(86)
    kit.line(dl, x + pad, ny - S(6), x + w - pad, ny - S(6), P.border, 0.8)
    local foot = {}
    for _, p in ipairs(pages) do
        if FOOT[p.name] then foot[#foot + 1] = p else ny = ny + nav_item(pane, p, x, ny + S(2), w) end
    end
    if #foot == 0 then return end
    local fy = y + h - S(10) - #foot * S(NAV_H)
    kit.line(dl, x + pad, fy - S(26), x + w - pad, fy - S(26), P.border, 0.8)
    kit.text_mid(dl, x + pad, fy - S(12), t('SETUP'), P.faint, kit.fonts.semi, S(SMALL - 1.5))
    for _, p in ipairs(foot) do
        fy = fy + nav_item(pane, p, x, fy, w, p.name == 'Profiles' and view.profiles.active or nil)
    end
end

-- A page's title line: its name, `note` after it, the close button (open[1] = false) at the right, a line under.
local function title_bar(title, note_, x, y, w, open)
    local dl = imgui.GetWindowDrawList()
    local cy = y + S(TITLE_H) / 2
    local font, px = kit.fonts.semi, S(BODY)
    kit.text_mid(dl, x + S(LEFT), cy, title, P.white, font, px)
    local box = S(21)
    local cx = x + w - S(PAD) - box / 2
    if note_ then
        local nx = x + S(LEFT) + kit.measure(title, font, px) + S(10)
        local room = cx - box / 2 - S(8) - nx
        if room > S(30) then kit.text_mid(dl, nx, cy, kit.fit(note_, room, kit.fonts.text, S(SMALL)), P.faint, kit.fonts.text, S(SMALL)) end
    end
    if close_mark('##sk_settings_close', cx, cy, box) then open[1] = false end
    kit.tip(t('Close'))
    kit.line(dl, x, y + S(TITLE_H), x + w, y + S(TITLE_H), P.border)
end

-- The page's sections, scrolling under its title. A Lua error inside still ends the child, then is raised.
local function draw_page(view, pane, page, x, y, w, h, open)
    title_bar(t(page.name), page.name == 'Profiles' and view.profiles.active and f('loaded: %s', view.profiles.active) or nil,
        x, y, w, open)
    imgui.SetCursorScreenPos({ x, y + S(TITLE_H) + 1 })
    local ok, err = true, nil
    if kit.child('##sk_pane_' .. page.name, w, h - S(TITLE_H) - 1) then
        ok, err = pcall(function ()
            local cx, cy = imgui.GetCursorScreenPos()
            local pg = { dl = imgui.GetWindowDrawList(), x = cx, w = w, y = cy + S(10), lx = cx + S(LEFT), right = cx + w - S(PAD), alpha = 1 }
            for _, s in ipairs(page.sections) do draw_section(view, pane, pg, s, page.name) end
            imgui.SetCursorScreenPos({ cx, pg.y })
            imgui.Dummy({ 1, S(10) })  -- what's drawn has no item: this one tells the child how far it scrolls
        end)
    end
    imgui.EndChild()
    if not ok then error(err, 0) end
end

-- A Sidekick Settings window's inside, from `view`: `key` and `name` are '' and nil for yours, the session's name for
-- another's.
local function draw_settings(view, key, name, x, y, side, pw, ph, open)
    local pages = pages_of(view)
    local pane = panes[key]
    if not pane then pane = { folded = {} }; panes[key] = pane end
    if not find(pages, pane.page) then pane.page = first(pages) end
    draw_sidebar(view, pane, pages, name, x, y, side, ph)
    local page = find(pages, pane.page)
    if page then draw_page(view, pane, page, x + side + 1, y, pw - side - 1, ph, open) end
end

-- Windows ---------------------------------------------------------------------------

local SETTINGS_FLAGS = ImGuiWindowFlags_NoTitleBar + ImGuiWindowFlags_NoResize + ImGuiWindowFlags_NoScrollbar
    + ImGuiWindowFlags_NoScrollWithMouse + ImGuiWindowFlags_NoCollapse + ImGuiWindowFlags_NoBackground
    + ImGuiWindowFlags_NoNavInputs  -- NoNavInputs: Tab is the game's (target cycling), not ImGui's
local SETTINGS_COLOURS = {
    { ImGuiCol_ChildBg, { 0, 0, 0, 0 } }, { ImGuiCol_ScrollbarBg, { 0, 0, 0, 0 } },
    { ImGuiCol_ScrollbarGrab, kit.rgba('#3A4158') }, { ImGuiCol_ScrollbarGrabHovered, kit.rgba('#4A5270') },
    { ImGuiCol_ScrollbarGrabActive, kit.rgba(P.accent_lo) },
}

-- A Sidekick Settings window, the `index`th open (each starts a little further down and right): ImGui draws none of it, the
-- panel and its sidebar are drawn here, then `body(x, y, side, pw, ph)` inside. Returns the error the body raised.
local function settings_shell(label, open, index, body)
    local m, side = S(MARGIN), S(SIDE_W)
    local pw, ph = side + S(PAGE_W), S(WIN_H)
    local sw, sh = kit.screen()
    imgui.SetNextWindowPos({ sw / 2 + index * S(36), sh / 2 + index * S(36) }, ImGuiCond_FirstUseEver, { 0.5, 0.5 })
    imgui.SetNextWindowSize({ pw + m * 2, ph + m * 2 }, ImGuiCond_Always)
    local vars = kit.push_style(SETTINGS_COLOURS, ImGuiStyleVar_WindowPadding, { 0, 0 }, ImGuiStyleVar_WindowBorderSize, 0,
        ImGuiStyleVar_ItemSpacing, { 0, 0 }, ImGuiStyleVar_ScrollbarSize, S(6), ImGuiStyleVar_ScrollbarRounding, S(3))
    local ok, err = true, nil
    if imgui.Begin(label, open, SETTINGS_FLAGS) then
        local x, y = imgui.GetCursorScreenPos()
        x, y = x + m, y + m
        local dl = imgui.GetWindowDrawList()
        kit.fill(dl, x - 1, y, pw + 2, ph + 2, '#000000', S(6), 0.35)  -- its shadow
        kit.fill(dl, x, y, pw, ph, P.bg, S(5))
        kit.fill(dl, x, y, side, ph, P.side, S(5), 1, kit.LEFT_CORNERS)
        kit.line(dl, x + side, y, x + side, y + ph, P.border)
        kit.outline(dl, x, y, pw, ph, P.border, S(5))
        ok, err = pcall(body, x, y, side, pw, ph)
    end
    imgui.End()
    kit.pop_style(SETTINGS_COLOURS, vars)
    if not ok then return err end
end

-- The HUD or the widget: a window ImGui draws nothing of, `draw(view)` inside under pcall
-- (Begin, the body, End); returns the error the body raised.
local NO_COLOURS = {}
local function panel(title, flags, draw, view)
    local vars = kit.push_style(NO_COLOURS, ImGuiStyleVar_WindowPadding, { 0, 0 }, ImGuiStyleVar_WindowBorderSize, 0)
    local shown = imgui.Begin(title, true, flags + (view.ui.locked and ImGuiWindowFlags_NoMove or 0))
    kit.pop_style(NO_COLOURS, vars)
    local ok, err = true, nil
    if shown then ok, err = pcall(draw, view) end
    imgui.End()  -- ImGui keeps where it was dragged, in imgui.ini
    if not ok then return err end
end

local ADD_FLAGS = HUD_FLAGS + ImGuiWindowFlags_NoMove + ImGuiWindowFlags_NoSavedSettings + ImGuiWindowFlags_NoFocusOnAppearing

-- The HUD's Add Tracked pill (`at`, from draw_labels), in a window of its own put on it each frame and just its size:
-- the HUD's labels sit outside the HUD's window, where a click goes to the game, and this one's has to come here. No
-- minimum size or rounding, so it's no bigger than the pill and takes no click beside it. On whole pixels, as ImGui
-- floors a window's place: a pill half a pixel lower would lose its bottom edge to its window's clip. Returns the error
-- it raised.
local function add_window(at)
    local x, y, w = math.floor(at.x), math.floor(at.y), add_tracked_size(at.ph, at.px)
    imgui.SetNextWindowPos({ x, y }, ImGuiCond_Always)
    imgui.SetNextWindowSize({ w, at.ph }, ImGuiCond_Always)
    local vars = kit.push_style(NO_COLOURS, ImGuiStyleVar_WindowPadding, { 0, 0 }, ImGuiStyleVar_WindowBorderSize, 0,
        ImGuiStyleVar_WindowMinSize, { 1, 1 }, ImGuiStyleVar_WindowRounding, 0)
    local shown = imgui.Begin('Sidekick Add Tracked', true, ADD_FLAGS)
    kit.pop_style(NO_COLOURS, vars)
    local ok, err = true, nil
    if shown then ok, err = pcall(add_tracked, '##sk_add_tracked', x, y, at.ph, at.px, at.who) end
    imgui.End()
    if not ok then return err end
end

local function settings_window(view)
    local open = { true }
    local err = settings_shell('Sidekick Settings', open, 0, function (x, y, side, pw, ph)
        draw_settings(view, '', nil, x, y, side, pw, ph, open)
    end)
    if not open[1] then
        settings_open = false
        act.settings(false)
    end
    return err
end

-- Another session's Sidekick Settings, from the view it published, its changes sent to it; until its first view comes, or
-- from a session running other code, a line saying so.
local function remote_window(r, index)
    local open = { true }
    local mine = act
    local err = settings_shell(('Sidekick Settings: %s###sk_settings_%s'):format(r.name, r.name), open, index, function (x, y, side, pw, ph)
        act = mine.remote(r.name)
        if r.view and not r.other then return draw_settings(r.view, r.name, r.name, x, y, side, pw, ph, open) end
        local dl = imgui.GetWindowDrawList()
        kit.text_mid(dl, x + S(PAD), y + S(24), kit.fit(r.name, side - S(PAD) * 2, kit.fonts.semi, S(BODY + 2)), P.white, kit.fonts.semi, S(BODY + 2))
        title_bar(t('Sidekick Settings'), nil, x + side + 1, y, pw - side - 1, open)
        local pg = { dl = dl, x = x + side + 1, w = pw - side - 1, y = y + S(TITLE_H) + S(14), lx = x + side + 1 + S(LEFT),
                     right = x + pw - S(PAD), alpha = 1 }
        note(pg, r.other and f('%s runs another version of Sidekick: /addon reload sidekick there.', r.name)
            or f('Waiting for %s\'s session...', r.name))
    end)
    act = mine
    if not (open[1] and not err) then act.watch(r.name, false) end  -- a view that won't draw isn't drawn again
    return err
end

-- Once, at load, before any frame: Segoe UI, which ImGui 1.81 (Ashita 4.16) takes only then.
function window.load() kit.bake() end

-- One frame. A Lua error raised while drawing is raised again after the windows
-- are ended, so ImGui stays balanced and Sidekick reports it. Its words are in the
-- client's language once the kit has a font for it (Meiryo for Japanese).
function window.render(view, act_)
    act = act_
    if not imgui.IsAnyItemActive() then user_scale = ui_scale(view.ui) / 100 end  -- not mid-drag: the window would move under it
    kit.frame(user_scale, view.japanese == true)
    kit.list_rows = list_rows(view.ui)
    lang.use(view.japanese)
    local open = view.ui.open ~= false
    settings_open = view.ui.settings == true  -- /sk's, apart from the HUD
    if view.track.target ~= asked then asked = nil end  -- shown tracked, or someone else targeted: Add Tracked's back
    local err
    if open then
        kit.prefix = 'hud|'
        hud_add = nil
        err = panel('Sidekick', HUD_FLAGS, draw_hud, view)
        if hud_add then err = add_window(hud_add) or err end
    end
    if view.ui.widget then
        kit.prefix = 'widget|'
        err = panel('SK Widget', WIDGET_FLAGS, draw_widget, view) or err
    end
    kit.prefix = ''
    if settings_open then err = settings_window(view) or err end
    for i, r in ipairs(view.remote or {}) do  -- the cogs' and /sk alt's, apart from the HUD too
        kit.prefix = r.name .. '|'
        err = remote_window(r, i) or err
    end
    kit.prefix = ''
    kit.tooltips()
    if err then error(err, 0) end
end

return window
