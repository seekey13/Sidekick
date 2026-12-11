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
and they ride along with profiles (`core/profiles.lua` snapshots `cfg.heal`, and its
`backfill` gives an older profile the defaults), so a Dynamis profile can keep 0 and
an EXP one 1000. An older settings file gets the new keys from the defaults: Ashita's
library merges nested keys, as `tests/settings_test.lua`'s fake does and as the bare
reads of later heal keys (`waltz_potency`, SCH's `reserve`) already rely on. So read
them bare, with no `or 0` guards.

### The rule: `can.tp_kept(h, band)`

One function in `core/can.lua`, beside `can.spare_hp`, listed in its header. It
takes the heal section (`ctx.s` in heal.lua, `cfg.heal` in removal and waking):

```lua
-- The TP healing leaves in `band` (heal.tp_reserve, core/settings.lua): none under critical, nor in
-- a band whose switch is off (heal.tp_reserve_efficient, heal.tp_reserve_danger). No band (removal,
-- waking): the whole reserve.
local KEEPS = { efficient = 'tp_reserve_efficient', danger = 'tp_reserve_danger' }
function can.tp_kept(h, band)
    if band == 'critical' or band and not h[KEEPS[band]] then return 0 end
    return h.tp_reserve
end

-- Whether `a` can spend its TP now and leave what `band` keeps. A free one (Trance) always can.
function can.spare_tp(a, g, h, band)
    local tp = can.tp(a, g)
    return tp == 0 or g.me.tp - tp >= can.tp_kept(h, band)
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
| Critical heals | `behaviors/heal.lua` | ignored |
| A waltz while Contradance is up on you | `behaviors/heal.lua` | ignored in every band, so the Contradance isn't wasted |
| Healing Waltz (debuff removal) | `behaviors/remove.lua` | held |
| Waking a sleeper | `behaviors/wake.lua` | held, but a cure or other free heal still wakes them |
| Sambas, Presto (buff rows) | `behaviors/buff.lua` | not held (decided: the reserve is healing's floor only) |
| Reverse Flourish, Chivalry (recover) | `behaviors/recover.lua` | not touched: they give TP or have `recover.min_tp` |

Checked: nothing else in healing spends TP. `guard`, `emergency`, Accession (cures
only) and the engine's modifiers cost none, and Contradance itself has no TP cost.
Divine Waltz is a `heal` row, so it goes through `best_of` like the others.

### Heal changes (`behaviors/heal.lua`)

1. A band's kept TP: `kept = ctx.waltz_up and 0 or can.tp_kept(ctx.s, band)`.
   `context()` sets `ctx.waltz_up` when a boost of kind `'waltz'` (Contradance) is in
   `ctx.up`. Contradance fires only from the critical band (`emergency`); without
   this, a member lifted into danger by someone else before the waltz goes would have
   the boosted waltz held and the Contradance wasted.
2. `best_of(band, ...)`: skip `a` when `can.tp(a, g) > 0 and g.me.tp - can.tp(a, g) < kept`.
   Per band, not in `want()`'s `ready`, since critical keeps nothing. `emergency`'s
   `boosts_best` calls `best_of('critical', ...)`, so Contradance's check is unchanged.
3. `share()`: take `kept` and score a waltz as `tp / (g.me.tp - kept)`. Otherwise
   efficient healing ranks a 350 TP waltz as cheap at 1350 TP when only 350 of it is
   spendable. Keep the `TP_CAP` rule (TP past 3000 is lost anyway, so a waltz is
   free there). Every caller is behind the filter in 2, so `g.me.tp - kept` is at
   least the cost, which is above 0: no division by zero.
4. The danger `hold`: `waiting` holds heals `can.use` refused only for recast (it
   checks TP first, `core/can.lua:140` before `:167`). Drop from it a waltz the
   danger band would keep back once it's ready, so a reserved waltz never makes the
   band wait.
5. Remember what was held back (below), and add one line on the reserve to the
   header under "efficient" and "danger".

### Removal and waking

- `behaviors/remove.lua`: add `and can.spare_tp(a, g, cfg.heal)` beside `can.use(a, g)`
  at line 109 (no band: removal is never critical).
- `behaviors/wake.lua`: filter `heals` with `can.spare_tp(a, g, cfg.heal)`; the cost
  sort is unchanged. A sleeper with only waltzes on hand and too little TP above the
  reserve stays asleep until TP builds. A sleeper who is also in the danger band is
  in the same spot: `heal.urgent` runs before waking (`core/engine.lua:52-56`), so
  with `tp_reserve_danger` on they get neither a heal nor a wake until they're
  critical. Say both in the module header.

### Seeing it: `/sk plan`

`/sk plan` prints only `engine.decide`'s why (`Sidekick.lua:349-357`), which ends in
`'nothing to do'` or `'waiting for a cure'` (`core/engine.lua:175-178`) and never
reads row state. So:

- heal, removal and waking set `mem.tp_held = { action = a, at = g.now }` when the
  reserve, and only the reserve, kept back the action they'd have sent. They use
  `mem` the way `mem.gather` and `mem.waiting` already do; `heal.want` now ignores
  the `mem` its runner gets, so pass it through. They clear it otherwise.
- `engine.decide` adds `or held and ('holding %s: TP reserve'):format(held.action.name)`
  before `'nothing to do'`.
- `core/ja.lua`: the pattern for that reason.

Whether the heal and Healing Waltz rows also say "TP reserve" is an open choice
(below).

### UI

Only shown when the catalog has a heal or removal row that costs TP:
`(a.role == 'heal' or a.role == 'remove') and (a.tp or 0) > 0`. heal.lua's `waltz`
is local, so the model re-implements this rather than sharing it. It catches subjob
DNC (the catalog's `from = 'sub'` rows) and a Healing Waltz-only catalog; Trance
changes `can.tp`, not `a.tp`; pet moves (`tp = -1`) are left out.

- `ui/model.lua`: `view.heal.tp_reserve`, `tp_reserve_efficient`, `tp_reserve_danger`
  and `waltzes` (bool) in `model.build`; in `model.REMOTE_SET`,
  `['heal.tp_reserve'] = { 0, 3000 }` and `'bool'` for the two switches (it already
  takes `'bool'`: `heal.reserve`), so an alt's can be set from another session.
- `ui/window.lua` (Heal page, after Waltz potency):
  - `slider(pg, 'Keep TP', 'heal.tp_reserve', h.tp_reserve, 'Waltzes leave this much TP for weapon skills and steps. Critical heals always may spend it.')`
  - `switch(pg, 'Keep it for efficient heals', 'heal.tp_reserve_efficient', ...)`
  - `switch(pg, 'Keep it for danger heals', 'heal.tp_reserve_danger', ...)`
  - Greyed while the reserve is 0. The window's `switch` (`ui/window.lua:993`)
    always draws enabled, unlike `slider` and `pick`, so give it an `off` argument
    passed on to `kit.switch` (it ignores the flip while off), with a ui_window test.
  - An amber note when efficient is off and danger is on: "Efficient heals spend the
    reserve before anyone reaches Danger." And one when both are off: "Healing spends
    the reserve; only removal and waking keep it."
- `ui/classic.lua`: a `slider` `TP Reserve` (as `recover.tp` and `recover.min_tp`
  are, `ui/classic.lua:1081-1084`; `int_field` steps by 1, clumsy over 0-3000) and
  two checkboxes, with `TIP` entries.
- `core/ja.lua`: the labels, tooltips and notes.
- Optional, later: a tick on the HUD's TP bar at the reserve (`ui/window.lua`'s
  `tp_bar`), on your own card only.

### Command (optional)

`/sk tpreserve <0-3000|off>` in `Sidekick.lua`'s `COMMANDS`, written like `focus`:
it sets `cfg.heal.tp_reserve` itself (clamped to 0-3000 with `util.clamp`, `off` as
0), calls `settings.save()` and prints the new value. Add it to the `HELP` string
(`Sidekick.lua:832`) and `core/ja.lua`'s Japanese help. The switches stay in
Sidekick Settings. Handy for a macro before a weapon skill fight; skip if the slider
is enough.

### Docs

- `README.md`, Dancer: "Keeps a **TP reserve** you set for weapon skills, waltzing
  only with the TP above it, for efficient heals, danger heals or both; never when
  someone is critical."
- `README.md` command table, if the command is built.
- `ui/README.md`: `tp_reserve`, `tp_reserve_efficient`, `tp_reserve_danger` and
  `waltzes` in the heal view's fields; `'heal.tp_reserve'` (0 to 3000) and the two
  bool paths in the `act.set` table.
- `core/settings.lua`: comment on the new defaults.
- `docs/superpowers/plans/masterplan.md`: a line in the Phase 4 DNC entry once done.

## Tests (offline, `luajit tests/run.lua`)

`can.tp_kept` and `can.spare_tp` on their own (in `tests/dnc_test.lua` or a can test):
each band with each switch, critical, no band, a free action.

In `tests/dnc_test.lua`, with the existing fakes:

1. Reserve 0: today's picks unchanged (the existing tests are the guard).
2. Reserve 1000, 1350 TP, a member in efficient range: Curing Waltz II goes, III doesn't.
3. Reserve 1000, 1100 TP: no waltz in efficient or danger; the subjob's Cure goes instead when there is one.
4. Same TP, a member under critical: the waltz goes.
5. Under Trance, 0 TP: the waltz goes (free).
6. Danger hold: the only waltz on recast (a wait of 15 s or less) with TP between its cost and cost + reserve: no `hold` intent. With the reserve 0, the same setup does hold (so the test can fail).
7. `tp_reserve_danger` off: at 1100 TP the danger waltz goes; efficient still holds.
8. `tp_reserve_efficient` off: chip damage spends the reserve; danger still holds.
9. Both off: Healing Waltz and waking still keep the reserve.
10. Contradance (added to the test catalog) up, member in danger, TP inside the reserve: the waltz goes.
11. Healing Waltz: held by the reserve; goes once TP is above it.
12. Waking: a free cure wakes when the waltz is reserved; nothing when only waltzes.
13. Efficient scoring: at the same TP, a higher reserve makes the waltz rank below a cure it beat before (the `share` change).
14. `engine.decide`'s second result is `holding Curing Waltz III: TP reserve` when the reserve alone held it back, and not once it no longer does.

Elsewhere: `tests/ui_model_test.lua` (view fields, `waltzes` false on WHM/BLM, true on
WHM/DNC and on a Healing Waltz-only catalog; REMOTE_SET range and bools),
`tests/ui_window_test.lua` (the slider and switches drawn on DNC and not on WHM,
setting them writes `cfg.heal`; the switches greyed at reserve 0; both notes; same
for Classic), `tests/settings_test.lua` (defaults 0, true, true),
`tests/profiles_test.lua` (a profile saves and restores the three),
`tests/commands_test.lua` (`/sk tpreserve 1500`, `off`, a value past 3000 clamped),
`tests/lang_test.lua` (no English left on a Japanese DNC page). Run `luacheck .`.

In-game (e2e) checks need your explicit go-ahead and confirmation that the client is
on the dev server as `Dev`, per [CLAUDE.md](../../../CLAUDE.md); none are part of this plan's
done criteria.

## Steps

1. Settings defaults, `can.tp_kept` / `can.spare_tp` and their unit tests.
2. Heal: per-band skip, Contradance, `share`, the danger hold; tests 1-10 and 13.
3. Removal and waking; tests 11-12.
4. `/sk plan`'s reason through `mem.tp_held`; test 14.
5. UI: model, the window's `switch` greying, standard window, Classic, Japanese; UI tests.
6. Optional command (with its test) and HUD tick.
7. Docs and masterplan line; `luajit tests/run.lua` and `luacheck .` clean.

Each step is one commit and keeps the suite green.

## Decisions (2026-12-10)

1. **Bands.** Both efficient and danger get a switch (`tp_reserve_efficient`,
   `tp_reserve_danger`, both on by default); critical always spends the reserve.
2. **Sambas.** Not held: the reserve is healing's floor only (waltzes, Healing Waltz,
   waking).
3. **Units.** A flat TP number, 0 to 3000, like `recover.tp` and `recover.min_tp`.
4. **Profiles.** Saved with them, through `cfg.heal`.

## Review (2026-12-11)

An adversarial review's clear fixes are folded in above:
- `/sk plan`'s reason through `mem`, since it never read row state.
- One `can.tp_kept` instead of two functions repeating the switch rule.
- Contradance's boosted waltz never held.
- The window's `switch` needs an `off` argument to grey.
- A danger-hold test that can fail.
- The command written like `focus`, with a test.
- Classic gets a slider.
- No verify step or guards for nested settings merges.
- The wake/danger interaction written down.

## Still open

- **Rows saying "TP reserve".** Row readiness (`ui/model.lua`'s `availability`) has
  no band or cfg, and walks tiers highest first, so a band-dependent rule can mislead
  there.
- **Efficient off with danger on.** That combination spends the reserve on chip damage
  before danger heals can use it. Keep two switches with a warning (as above), or use
  one switch ("Danger heals keep it too").
- **Removal and waking.** They keep the reserve whenever it's set. They could follow a
  band's switch instead.
