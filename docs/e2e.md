# In-game end-to-end tests

For [issue #56](https://github.com/seekey13/Sidekick/issues/56). A scenario sets a scene in a live game with GM commands, lets Sidekick act on it, and checks what it sent and what landed. It runs on the dev server, where `Test` and `God` are GMs. The offline tests (`luajit tests/run.lua`) check the decisions. These check everything the offline tests can't: the client taking the command, the server taking the action, and how long each step takes.

| Piece | What it is |
|---|---|
| [tools/gm.lua](../tools/gm.lua) | The GM commands that set a scene. [gm-commands.md](gm-commands.md) has the commands and their quirks. |
| [tools/e2e.lua](../tools/e2e.lua) | The runner. It lives in Sidekick's own Lua state, which VanaCore's MCP reaches. |
| [tests/e2e/](../tests/e2e/) | The scenarios, one file each. `suite.lua` lists the order `all` runs them in. |
| [tools/e2e.mjs](../tools/e2e.mjs) | Runs scenarios from a terminal, through the MCP. |
| [tests/e2e_test.lua](../tests/e2e_test.lua) | The runner's own offline tests, against a fake client. |

Nothing in Sidekick requires any of these, and release zips leave `tools/` and `tests/` out.

## Running them

The game under test needs:
- VanaCore's MCP on: `[mcp] enabled=1` in `vanacore.ini`, or /vana > Client > AI MCP. Each game takes the next free port from 47800, and `game_state` names the character on a port.
- Sidekick loaded.
- Its character at GM level 1 or more. Level 4 adds `!exec`, used for a tracked player's HP %.
- Around it:
  - a player in its party (`t.member()`, Test);
  - one in the alliance's other parties (`t.ally()`, Alliance);
  - a tracked player near it (`t.tracked()`, Tracked).

  A scenario that needs one who isn't there skips.

From a terminal:

```
node tools/e2e.mjs run all            # or names: run heal wake
node tools/e2e.mjs list               # the scenarios and what each checks
node tools/e2e.mjs report             # the results since the runner loaded
node tools/e2e.mjs status | abort
node tools/e2e.mjs --port 47801 run all
```

`run` prints each result as it finishes and exits 1 if any failed. A failure comes with its last 15 events and what Sidekick thought at that moment. Before a run, the runner and the GM commands are loaded again from their files, so edits take effect.

From a Claude session, connect the MCP with `claude mcp add --transport http vanacore http://127.0.0.1:47800/mcp`. Then call `hello`, and use the `lua` tool with `addon = "Sidekick"`:

```
return require('tools.e2e').run('all')    -- queues them; one runs at a time, a frame at a time
return require('tools.e2e').status()      -- running, queued, finished
return require('tools.e2e').report()      -- results: result, why, seconds, notes, timings, trail
```

What a scene changes is undone after it, whatever the result, a fault in the runner included. Only Sidekick unloading or reloading mid-scenario cuts that short:
- HP and MP go back to full.
- A status given is taken off.
- A death is revived: `!homepoint` revives the dead at their home point, then `!bring` brings them back.
- Settings go back to what they were. A scenario's own setting is never saved while it runs.
- Automation is stopped again if it was off.

Run one suite at a time, and leave the characters standing still while it runs.

## The scenarios

As run on 2026-11-02, with Dev (the test account until God replaced it) a WHM75, Test in its party, Alliance in the alliance, and Tracked tracked:

| Scenario | Checks | Result |
|---|---|---|
| `idle` | Everyone full, nothing on them: no sends for 8 s | pass |
| `heal` | Test at 40%: a heal on Test that lands | pass: Cure V sent 0.4–0.8 s after, landed 2.9–3.2 s after that |
| `heal_self` | You at 40% | pass: Cure IV / Cure V on Dev |
| `heal_tracked` | Tracked at 40% (set from the server's max) | pass: Cure V on Tracked, by name |
| `heal_alliance` | Alliance at 40%: a heal that lands (no switch: the alliance is always healed) | not run since the switch went (before: pass with it off, so none sent) |
| `max_hp_weakness`, `max_hp_curse`, `max_hp_alliance` | PR #98: a max HP seen at full under Weakness or a Curse was kept after it went, so Sidekick read the player as near full and healed them not at all. Each puts the status on a player at full and a GM takes it off, their HP left where the lower max held it: Weakness on Test (25%, under the critical line), a Curse on Test (its power set to leave them halfway between their danger line and threshold, efficient healing's band; removal off for the scenario, or Cursna would take it first), Weakness on Alliance. Under the status: no heal, and for Test no max kept (read from the client's icons). Once it's gone: Sidekick's max for them their own again, within what whole HP% allows, and a heal on them that lands. Alliance's statuses come from packets: read, no max is kept; missed, the max seen under it is dropped once their HP and HP% disagree with it. `run max_hp_weakness max_hp_curse max_hp_alliance` runs just these | 2026-11-14: pass, each. Weakness left Test at 350 of 1402 HP and Alliance at 355 of 1422 (24%); Sidekick's max 1458 and 1479 (whole HP%), a Cure V / Cure VI from the critical band 2.3 s / 0.7 s after it went. The Curse (38) left Test at 61%: Regen III from the efficient band 0.4 s after. Each landed 2.5–2.8 s after the send. Sidekick read the Weakness on Alliance too, so the drop on disagreement wasn't reached in game |
| `remove` | Poison on Test: Poisona, and the Poison goes | pass: sent 0.4 s after, landed 1.2 s after that |
| `wake` | Sleep on Test at full HP: a heal that wakes | pass: Cure |
| `charm_wake` | PR #110: Charm (its status only, from `!addeffect`) then Sleep on Test, each read from the client's icons: nothing sent on Test for 8 s. Charm taken off: read gone, then a heal that wakes them, lands, and they wake | 2026-11-18: pass. Charm read gone 0.46 s after it was taken off, and a Cure sent with it; landed 2.7 s after the send |
| `charm_alliance` | PR #110: a real charm on Alliance, by you (`!exec`, GM level 4: Charm's status, then `player:charm`), which nothing but their update (0x00D, its CharmFlag) tells Sidekick of; the server's `isCharmed` checked through `!exec`'s answer. At 40% HP: nothing sent on them for 8 s, the Charm still read. Taken off as it wears off (the wear-off goes to them alone): read gone within 5 s, not held `CHARM_HOLD`, and a heal that lands. Charmed by you, they follow you while it runs: engage nothing. Skips without GM level 4 or with Alliance out of range. `run charm_wake charm_alliance` runs just these | 2026-11-18: pass. Charm read from their 0x00D 0.29 s after it; read gone 0.43 s after it wore off, and a Cure V sent with it; landed 3.35 s after the send |
| `doom` | Doom on Test: Cursna, and again while the Doom stays. Out of `all` now: `cursna_party` checks all it does; still run by name | pass: the first had no effect, a second went at its recast |
| `cursna_party`, `cursna_alliance`, `cursna_tracked` | One each: Doom on Test (party), Alliance (alliance) or Tracked (tracked). Sidekick reads it and sends a Cursna that lands; another within its recast of the last while the Doom stays (up to 4); a heal that lands at 40% HP after the first Cursna and again at the end (Sidekick still acting after a Cursna); and no Cursna once the Doom is gone; Sidekick reading it gone with no Cursna that took it fails. `run cursna_party cursna_alliance cursna_tracked doom_count` runs just these. Tracked's 40% is set by `!exec`: checked before any Doom, and without GM level 4 `cursna_tracked` skips. Skipped too with healing off for them or Cursna gated to combat. A Doom left from the scenario before (its removal tells only them) is waited out first, here and in `doom_count` | 2026-11-13, on the Doom counter: pass, each. Cursna sent 0.9–1.4 s before it landed, the next at its recast; the Doom taken off by Cursna 1 to 4, or outlasting all 4; a heal 1.6–2.2 s after the HP fell |
| `doom_count` | Doom on Alliance with removal off: Sidekick reads it for 50 s while its counter runs (past the 45 s it was dropped at before), then, a GM taking it off (silent to all but them), reads it gone once the counts stop | pass: read 0.2 s after it landed, gone 6.7 s after the removal |
| `buff` | A row's buff taken off Test goes back on (a Protect row for Test for the scenario, if none is on) | pass: Protect IV |
| `rest` | Low MP with resting on (on for the scenario): `/heal` within seconds under Rest under's MP line | not run since the MP line replaced the quiet delay (before: pass) |
| `job_change` | Your main job changed to another at the same level (and back after): every job ability listed is one the client has, and some of the old job's have gone | not run yet |
| `revive` | Test dies: a Raise that lands | **fail**: "Dev cannot cast Arise." (below) |

### What they found

- **Fixed: every command on another player failed.** `can.command` aimed at a server id (`/ma "Cure V" 2`), and the client takes no numeric target: "...A command error occurred.", every 1.1 s. It sends players' names now, and a trust goes by party slot: on this server a trust's name has no space, but another player's trust, or an NPC, can have the same one. A mob another party of the alliance claimed still goes by server id, which the client refuses just the same: marked in `core/can.lua` as one to solve.
- **Reverted 2026-11-03, not yet run in game: everyone goes by server id again.** Trusts weren't being targeted by party slot, so `can.command` aims as v2 (Sidekick) has since January: party, trusts, alliance, tracked players and you by server id; an action only ever on you as `<me>`; one with no id yet by party slot. The refusal above wasn't only that small id: no numeric target went, an NPC's long id included (6561657), so this may fail the same way. Run `heal`, `heal_self`, `heal_tracked` and `heal_alliance` again, and a trust's heal, to see whether ids land under VanaCore. Judge each by its first send: the chat box refuses a line sent within about 1.5 s of the last (`tools/gm.lua`), and a refused command goes again every 1.1 s.
- **Open: Arise.** The client's data has Arise at WHM75, so Sidekick picks it over Raise III. The server's `spell_list` has it at WHM 99, and answers "Dev cannot cast Arise." `behaviors/revive.lua` marks a raise as done when it's sent and waits 60 s (`RAISE_WAIT`) before raising again, so a raise the server refuses is never noticed. It would send Arise every minute and never Raise III.
- **Set up on Dev, not a code fault: Sidekick's Japanese-client switch was on with an English client.** Every name went in Japanese and was refused. It's off now.
- **Changed 2026-11-13: Doom on a trust, a pet, the alliance or a tracked player is read from its counter.** The server sends "<target>'s doom counter is now down to N" (0x029, message 112) to all in range every 3 s, the first 3–6 s after it lands. Each count holds the Doom 8 s (`buffs.DOOM_HOLD`). Before, Sidekick guessed: a Doom lasted 45 s at most, and 6 Cursnas with no effect (the Doom retries slider) dropped it. Both are gone, the slider too. The end: Cursna's "narrowly escapes impending doom" (359, in its 0x028, to all in range) at once; the same as a 0x029 (an NM's death) too. A removal that names it to no one, which is any of a player's statuses taken off by other than a spell (a GM, Holy Water they drink: `status_effect_container.cpp` sends a player's wear-off to that player only), shows by the counts stopping.
- **For reference:** Cursna takes off Doom (10 + healing skill / 30)% of the time, about one cast in five at WHM75, and its recast is 10 s. A heal reached the server 0.4–0.8 s after the HP fell, and a spell landed 1.2–3.2 s after it was sent.

## Writing one

A scenario is a file in `tests/e2e/` that returns `{ about, run = function (t) ... end }`, with optional `timeout` seconds (120 by default). Add its name to `suite.lua` for `all`. The usual shape:

```lua
return {
    about = 'a party member at 40% HP gets a heal that lands',
    run = function (t)
        local who = t.member()          -- skips when there's none
        t.start()                       -- automation on (off again after, if it was)
        t.settle()                      -- everyone full, Sidekick quiet for 3 s
        t.gm.hp_pct(who, 40)            -- the scene: timed from here, undone after
        local sent = t.expect({ behavior = 'heal', on = who }, 10)
        t.lands(sent, 15)
    end,
}
```

| Call | Does |
|---|---|
| `t.gm.<command>(...)` | A [tools/gm.lua](../tools/gm.lua) command, which sets `t.since` (the scene's moment) and undoes itself after the scenario. Its reads (`who`, `mob`, `cursor`, `me`) change neither. |
| `t.expect(want, timeout)` | Waits for Sidekick's next send since `t.since` matching `want`, and returns it with `after`, its seconds after the scene. `want` can give `behavior` (heal, remove, wake, revive, buff, rest, recover, pet, follow), `on` (a name, any case), `action` (the English name), `family` (Cure for Cure III) and `kind` (`ma`, `ja`, `item`). |
| `t.lands(sent, timeout)` | Waits for your 0x028 finish of that kind on that target, and returns it, with the first target's `message`. It fails on the client's "A command error occurred", on the server's "cannot cast" and the like, and on an interrupt. |
| `t.expect_none(want, seconds)` | Fails if a matching send goes within that time |
| `t.wait(s)`, `t.wait_for(pred, timeout, what)` | Waits, a frame at a time. Never block: a scenario runs inside the game's frame. |
| `t.check(ok, fmt, ...)`, `t.fail(...)` | Fails the scenario |
| `t.need(ok, fmt, ...)`, `t.skip(...)` | Skips it, for a setting or a player that isn't there |
| `t.note(fmt, ...)`, `t.time(label, s)` | Adds to the report |
| `t.setting(path, value)` | A Sidekick setting for this scenario only: `'rest.on'`, or `{ 'rows', 'Protect' }`. Not saved while it runs; put back after. |
| `t.finally(fn)` | Runs after, whatever happens. The last registered runs first. |
| `t.me()`, `t.member()`, `t.ally()`, `t.tracked()` | Who's who |
| `t.who(name)` | What the client reads of a player (gm.who) |
| `t.unit(name)` | Sidekick's own unit for them, with its `buffs` |
| `t.cfg()`, `t.actions()`, `t.action(name)` | Sidekick's settings and catalog, as it decides on them |
| `t.status()` | Sidekick's own status: `running`, `intent`, `why`, `sent` |
| `t.sk(args)` | A `/sk` command |
| `t.events(kind)`, `t.sends(want)` | What the runner recorded since the scenario began: `sent`, `act` (0x01A, 0x037), `camp` (0x0E8), `begin`, `finish`, `interrupt` (0x028), `gm`, `line` (chat) |
| `t.revive(name)`, `t.settle()`, `t.idle(quiet, timeout)` | The cleanup's revive; the starting point; Sidekick quiet |

How the runner sees Sidekick, with no line in `Sidekick.lua`: it wraps `share.tick` and `engine.decide` in their modules. These hand it Sidekick's `status` and the snapshot, catalog and settings it decides on, and pass everything on untouched. `e2e.unwatch()` puts them back, and so does a reload of Sidekick. While a scenario runs, `unwatch()` aborts it and returns false; call it again once its cleanup is done. A fault in the runner ends the scenario as an error at its next wait, after which its cleanup runs. It never errors the frame, so VanaCore never unloads Sidekick for it.
