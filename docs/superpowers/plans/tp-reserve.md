# TP reserve for Dancer and /DNC

Drafted 2026-12-10. Status: plan, not started; questions answered 2026-12-10. Phase: 4 follow-up (DNC, [masterplan](masterplan.md)).

## Goal

Waltzes heal with TP, and today healing spends every point of it: a DNC or /DNC
healing chip damage can sit at 200 TP all fight and never weapon skill, Step or
Samba. A **TP reserve** is a floor that healing leaves alone: a waltz goes only
when the TP left after it is at least the reserve. Two switches say which healing
bands keep it (efficient, danger); under your critical line it always gives way,
so a dying member is still saved.

Example, reserve 1000: at 1350 TP Curing Waltz III (500) waits; Curing Waltz II
(350) goes, leaving 1000. Under Trance every waltz costs nothing, so the reserve
never holds one back.

## What the code does now

- `can.use` (`core/can.lua:140`) refuses an action only when `can.tp(a, g) > g.me.tp`.
  `can.tp` already asks the job modules (`jobs/dnc.lua`'s `dnc.tp`: Trance waives the TP).
- `behaviors/heal.lua`: `want()` builds `ready` once from `can.use`, then runs the
  bands. `waltz(a)` is "costs TP". `share()` scores a waltz as `tp / g.me.tp`, free at
  `TP_CAP`. A danger heal near ready can make the band `hold`.
- `behaviors/remove.lua:109` (Healing Waltz) and `behaviors/wake.lua:51` (waltzes wake)
  spend TP through `can.use` too.
- The closest precedent is SCH's `heal.reserve` (keep the last stratagem for healing),
  which runs the other way (buffs leave something for healing). `can.spare_hp` is the
  closest shape for the check itself.

## Design

### Settings

In `cfg.heal` (`core/settings.lua`'s defaults):

| Key | Value | Default | Meaning |
|---|---|---|---|
| `tp_reserve` | 0 to 3000, flat TP | 0 (off: today's behaviour, so nobody's waltzes change on upgrade) | the TP healing leaves |
| `tp_reserve_efficient` | bool | true | efficient heals (chip damage) keep the reserve |
| `tp_reserve_danger` | bool | true | danger heals keep it |

Critical always ignores it; there is no switch for that. They live in `heal`, per
job pair like every other heal setting, so DNC/WAR and WHM/DNC each keep their own,
and they ride along with profiles (`core/profiles.lua` snapshots `cfg.heal`), so a
Dynamis profile can keep 0 and an EXP one 1000. Ashita's settings library should fill the missing keys from `settings.defaults()` in
an older file; verify that it merges nested keys (`heal` already exists there), and
read them as `cfg.heal.tp_reserve or 0` and `~= false` for the switches either way.

### The check: `can.spare_tp(a, g, cfg, band)`

New in `core/can.lua`, beside `can.spare_hp`, and listed in its header:

```lua
-- Whether spending `a`'s TP now leaves heal.tp_reserve (core/settings.lua). Free (Trance) always;
-- in a healing band only when that band keeps the reserve: never critical, efficient and
-- danger by heal.tp_reserve_efficient and heal.tp_reserve_danger. No band (removal, waking):
-- kept whenever the reserve is set.
local KEEPS = { efficient = 'tp_reserve_efficient', danger = 'tp_reserve_danger' }
function can.spare_tp(a, g, cfg, band)
    local h, tp = cfg.heal, can.tp(a, g)
    local reserve = h.tp_reserve or 0
    if tp == 0 or reserve == 0 or band == 'critical' then return true end
    if band and h[KEEPS[band]] == false then return true end
    return g.me.tp - tp >= reserve
end
```

Core, not `jobs/dnc.lua`: waltzes come from the subjob too, and the rule is about
the TP cost, not the job. Nothing names DNC, so `tests/jobs_test.lua`'s rule (core
never requires a job module) holds.

### Where it applies

| Spender | File | Reserve |
|---|---|---|
| Efficient heals (chip damage) | `behaviors/heal.lua` | held while `tp_reserve_efficient` |
| Danger heals | `behaviors/heal.lua` | held while `tp_reserve_danger` |
| Critical heals, Contradance's boosted waltz | `behaviors/heal.lua` | ignored |
| Healing Waltz (debuff removal) | `behaviors/remove.lua` | held |
| Waking a sleeper | `behaviors/wake.lua` | held, but a cure or other free heal still wakes them |
| Sambas, Presto (buff rows) | `behaviors/buff.lua` | not held (decided: the reserve is healing's floor only) |
| Reverse Flourish, Chivalry (recover) | `behaviors/recover.lua` | not touched: they give TP or have `recover.min_tp` |

### Heal changes (`behaviors/heal.lua`)

1. `best_of(band, ...)`: skip `a` when `not can.spare_tp(a, ctx.g, cfg, band)`. Done
   per band, not in `want()`'s `ready`, since critical ignores the reserve. Pass the
   cfg through `ctx` (it already carries `ctx.s = cfg.heal`; use `ctx.s.tp_reserve`
   or give `spare_tp` the heal section).
2. `share()`: score a waltz against the TP you may spend, `tp / (g.me.tp - reserve)`,
   in a band that keeps the reserve (give `share` the band; the same `KEEPS` rule, so
   expose it as `can.tp_kept(cfg, band)` returning the reserve or 0). Otherwise efficient healing ranks a 350 TP waltz as cheap at
   1350 TP when only 350 of it is spendable. Keep the `TP_CAP` rule (TP past 3000 is
   lost anyway, so a waltz is free there), and guard the division (the check above
   means the spendable TP is at least the cost).
3. The danger `hold`: a waltz kept back by the reserve isn't "nearly off recast",
   so it must not make the band wait. `waiting` is filled from `can.use`'s recast
   wait; filter it with `spare_tp` for the danger band too (a no-op while
   `tp_reserve_danger` is off).
4. Header comment: one line on the reserve under "efficient" and "danger".

### Removal and waking

- `behaviors/remove.lua`: add `and can.spare_tp(a, g, cfg)` beside `can.use(a, g)`
  at line 109 (no band: removal is never critical).
- `behaviors/wake.lua`: filter `heals` with `can.spare_tp(a, g, cfg)`; the cost sort
  is unchanged. A sleeper with only waltzes on hand and too little TP above the
  reserve stays asleep until TP builds: say so in the module header.

### Seeing it: `/sk plan` and the rows

The rows' ready state (`ui/model.lua`'s `help.ready`, the HUD's next-action label)
goes through `can.use`, which knows nothing of the reserve, so a held waltz would
look ready. Add the reason in the model's row readiness for heal and remove rows:
`false, 'TP reserve'` when `can.use` passes and `spare_tp` doesn't. `/sk plan`
then shows why nothing went. Translate `'TP reserve'` in `core/ja.lua`.

### UI

Only shown when the catalog has a heal or removal row that costs TP (a waltz: the
same test as heal.lua's `waltz(a)`), like `stratagems` gates `heal.reserve`.

- `ui/model.lua`: `view.heal.tp_reserve`, `tp_reserve_efficient`, `tp_reserve_danger`
  and `waltzes` (bool) in `model.build`; in `model.REMOTE_SET`,
  `['heal.tp_reserve'] = { 0, 3000 }` and `'bool'` for the two switches, so an alt's
  can be set from another session.
- `ui/window.lua` (Heal page, after Waltz potency):
  - `slider(pg, 'Keep TP', 'heal.tp_reserve', h.tp_reserve, 'Waltzes leave this much TP for weapon skills and steps. Critical heals always may spend it.')`
  - `switch(pg, 'Keep it for efficient heals', 'heal.tp_reserve_efficient', ...)`
  - `switch(pg, 'Keep it for danger heals', 'heal.tp_reserve_danger', ...)`
  - The two switches greyed while the reserve is 0 (as `off()` greys the heal lines),
    and an amber note when both are off: "Healing spends the reserve; only removal and
    waking keep it."
- `ui/classic.lua`: an `int_field` `TP Reserve` and two checkboxes, with `TIP` entries.
- `core/ja.lua`: the labels, tooltips and note.
- Optional, later: a tick on the HUD's TP bar at the reserve (`ui/window.lua`'s
  `tp_bar`), on your own card only.

### Command (optional)

`/sk tpreserve <0-3000|off>` in `Sidekick.lua`'s command table and help line (English
and `core/ja.lua`'s Japanese), setting `heal.tp_reserve` through the same `act.set`
path. The switches stay in Sidekick Settings. Handy for a macro before a weapon skill fight; skip if the slider is enough.

### Docs

- `README.md`, Dancer: "Keeps a **TP reserve** you set for weapon skills, waltzing
  only with the TP above it, for efficient heals, danger heals or both; never when
  someone is critical."
- `ui/README.md`: `tp_reserve`, `tp_reserve_efficient`, `tp_reserve_danger` and
  `waltzes` in the heal view's fields; `'heal.tp_reserve'` (0 to 3000) and the two
  bool paths in the `act.set` table.
- `core/settings.lua`: comment on the new default.
- `docs/superpowers/plans/masterplan.md`: a line in the Phase 4 DNC entry once done.

## Tests (offline, `luajit tests/run.lua`)

In `tests/dnc_test.lua`, with the existing fakes:

1. Reserve 0: today's picks unchanged (the existing tests are the guard).
2. Reserve 1000, 1350 TP, a member in efficient range: Curing Waltz II goes, III doesn't.
3. Reserve 1000, 1100 TP: no waltz in efficient or danger; the subjob's Cure goes instead when there is one.
4. Same TP, a member under critical: the waltz goes.
5. Under Trance, 0 TP: the waltz goes (free).
6. Danger band with only a reserved waltz: no `hold` intent.
6a. `tp_reserve_danger` off: at 1100 TP the danger waltz goes; efficient still holds.
6b. `tp_reserve_efficient` off: chip damage spends the reserve; danger still holds.
6c. Both off: Healing Waltz and waking still keep the reserve.
7. Healing Waltz: held by the reserve; goes once TP is above it.
8. Waking: a free cure wakes when the waltz is reserved; nothing when only waltzes.
9. Efficient scoring: at the same TP, a higher reserve makes the waltz rank below a cure it beat before (the `share` change).
10. `/sk plan` / row readiness shows `TP reserve`.

Elsewhere: `tests/ui_model_test.lua` (view fields, `waltzes` false on WHM/BLM, true on
WHM/DNC; REMOTE_SET range), `tests/ui_window_test.lua` (the slider drawn on DNC and
not on WHM, setting it writes `cfg.heal.tp_reserve`; same for Classic),
`tests/settings_test.lua` (defaults 0, true, true; an old file without the keys loads them),
`tests/profiles_test.lua` (a profile saves and restores the three),
`tests/lang_test.lua` (no English left on a Japanese DNC page). Run `luacheck .`.

In-game (e2e) checks need your explicit go-ahead and confirmation that the client is
on the dev server as `Dev`, per [CLAUDE.md](../../../CLAUDE.md); none are part of this plan's
done criteria.

## Steps

1. `can.spare_tp` + settings default + tests 1-5 (core rule, no UI).
2. Heal: per-band skip, `share`, the danger hold, both switches; tests 6, 6a-6c and 9.
3. Removal and waking; tests 7-8.
4. Row readiness / `/sk plan` reason; test 10.
5. UI: model, standard window, Classic, Japanese; UI tests.
6. Optional command and HUD tick.
7. Docs and masterplan line; `luajit tests/run.lua` and `luacheck .` clean.

Each step is one commit and keeps the suite green.

## Decisions (2026-12-10)

1. **Bands.** Both efficient and danger get a switch (`tp_reserve_efficient`,
   `tp_reserve_danger`, both on by default); critical always spends the reserve.
2. **Sambas.** Not held: the reserve is healing's floor only (waltzes, Healing Waltz,
   waking).
3. **Units.** A flat TP number, 0 to 3000, like `recover.tp` and `recover.min_tp`.
4. **Profiles.** Saved with them, through `cfg.heal`.

## Still open

- Removal and waking keep the reserve whenever it's set. If that proves too strict
  (a slept member with only waltzes on hand), they could follow
  `tp_reserve_efficient` instead.
