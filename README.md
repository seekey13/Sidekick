<div align="center">

# Sidekick

**Support-job automation for Ashita v4 on [CatsEyeXI](https://www.catseyexi.com/).**

Heals, cures, buffs, raises and recovers for you, your party, your alliance and anyone you track.

[![License: GPL v3](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
![Ashita v4](https://img.shields.io/badge/Ashita-v4-8a2be2.svg)
![Status](https://img.shields.io/badge/status-in%20development-orange.svg)

</div>

---

Sidekick v3 is a ground-up rewrite of Sidekick v2. Instead of hand-written job files, it reads your spells and abilities straight from the game client and server, so it knows exactly what your character can do at any level, on any job pair.

## Features

- **Urgency-based healing**: the most HP per MP when someone is hurt, the fastest cure when they're in danger, a boost (Divine Seal, Accession, Majesty) when they're critical, and your own guard (Mana Wall) when it's you. Weighs area cures and Regen against single-target, and learns what your cures actually heal.
- **Status removal**: -na spells, Erase, Esuna, waltzes and (opt-in) items, with per-player, per-debuff control.
- **Wake, raise and buff**: wakes sleepers, raises the KO'd and keeps up the buffs you choose on the targets you choose.
- **Recovery**: MP and TP through Convert, Devotion, Aspir, Chivalry, Meditate, resting and more.
- **Pet care**: Repair, Spirit Link, Reward, sending your pet in (at the battle target, or at your own target while engaged), and auto-equipping oils and pet food.
- **Queue my commands** (opt-in): your own `/ja`, `/ma`, `/ws`, `/ra` and `/item` wait for Sidekick's cast to land and then go first, instead of failing while it casts.
- **Wait for first hit** (off by default; Sidekick Settings, Automation, or right-click Start/Stop in Classic): when you lead a party with Trusts, holds everything but critical healing and removing Doom (or your own Bind) after you engage or switch target, until your first auto-attack there, so your Trusts join in sooner.
- **Follow, rest and AFK sleep**: follows a leader, rests when MP runs low, and pauses itself if the party goes quiet.
- **Alliance and tracked players**: looks after all three parties, plus players outside your alliance.
- **Multiboxing**: every Sidekick session on one PC sees the others (your alts) and can start, stop and configure them.
- **Profiles**: named settings snapshots per job pair (Dynamis, EXP...).
- **Japanese client support**: commands go out in Japanese and the whole UI can be shown in Japanese. On a Japanese client, turn on **Japanese client** in Sidekick Settings, since the client won't take English names. Sidekick reminds you once if it's off.

## Installation

1. Download or clone this repository into `Ashita/addons/sidekick`.
2. In game: `/addon load sidekick`
3. Configure with `/sk`, open the HUD with `/sk hud`, and press run on your card (or `/sk start`).

Automation starts **off** after a load; turn off **Always load stopped** (Sidekick Settings, Automation) to have it come back as you left it, running or stopped. **After zone stop** there stops it each time you zone, and keeps it off when you log in. Healing, removal, waking, raising, recovery and pet care are on by default; buffs, items, following and resting are opt-in. Following, once on, works with automation stopped too, and stays on through a load: it follows again at once.

> [!NOTE]
> v3 replaces Sidekick v2: both answer `/sk` and `/sidekick`, so don't load them together. Installing over v2? Delete its folder first (v2's `lib/` would otherwise stay behind). v2's settings in `config/addons/sidekick/` are left as they are and never read.

## Commands

`/sidekick` works anywhere `/sk` does (`/sidekick hud`, `/sidekick start`...).

| Command | Description |
| --- | --- |
| `/sk` | Open or close Sidekick Settings |
| `/sk hud` | Show or hide the HUD |
| `/sk alt` `[Name\|all]` | Open or close your alts' Sidekick Settings: the one named, or every alt's (closing them all while any is open) |
| `/sk alt start` \| `stop` `[Name\|all]` | Your alts' automation on/off: the one named, or every alt's |
| `/sk start` \| `stop` `[Name\|all]` | Automation on/off, for this or another session on this PC |
| `/sk toggle` | Automation on if it's off, off if it's on (this session only) |
| `/sk plan` | Show what it would do right now, without doing it |
| `/sk buff <spell> <targets>` | Keep a buff up (`me`, `p1`–`p5`, `b0`–`c5`, a tracked name); `off` to stop |
| `/sk focus <Name>` \| `off` | Heal this member first |
| `/sk tpreserve` `[0-3000\|off]` | The TP waltzes leave for weapon skills (`off`: none); with nothing after it, what it is |
| `/sk devotion <Name>` \| `off` | Devotion only on this party member (while they aren't in your party, on whoever is lowest on MP); `off`, always on whoever is lowest |
| `/sk follow` `[Name\|on\|off]` | Follow on or off (toggled with nothing after it); with a name, follow that leader: anyone in your party, alliance or tracked (a name not there yet is kept, with a warning). Follow goes on mounted, in town and while automation is stopped |
| `/sk rest` / `afk` `[on\|off]` | Rest when MP runs low / AFK sleep |
| `/sk track` / `untrack` `[Name]` | Look after a player outside your alliance |
| `/sk profile [Name]` | Load a profile, or list them |
| `/sk widget` | Toggle the compact status widget |
| `/sk theme` `[Name]` | List the themes, or draw Sidekick with one (`standard`, `Classic`...) on every character on this PC |
| `/sk catalog` | What it can automate for your job |
| `/sk timing` `[seconds]` | Time Sidekick's own work for that long (30 with nothing after it), then report the average and worst of each part in chat, and how often it took over 5 ms |
| `/sk help` | Full command list |

## Interface

- **HUD**: a card per party member and pet with HP/MP/TP bars, the alliance and tracked players below as HP rows with a thin MP bar (an alliance member's by their jobs in your zone, or once seen with MP while /anon, a tracked player's while another Sidekick session lists their MP), and a label showing the next action and who it's for. Each HP bar takes its member's job colour, blended into the subjob's, and glows yellow, orange then red as HP drops. Along the top of each party card's HP bar runs a row of its statuses' icons, the closest to wearing off first, yours with the time each has left (3h, 25m, 47s); point at the **+N** at its end to list the rest; **Party buff timers** adds an estimate on others' where Sidekick saw the spell land and knows its duration. Its look is set under **UI / Log** in six groups: General, Colors, Party, Buffs, Pet, and Alliance / Tracked. Target a player outside your alliance and an **Add Tracked** pill at your card tracks them in one click.
- **Widget**: a compact pill per character with run/stop and settings, handy beside another party list, and the same Add Tracked pill.
- **Sidekick Settings** (`/sk`, or the cog on your card or the widget): one page per behavior (Heal, Remove, Buff, Pet, Recover, Follow, AFK...), with on/off switches per section. Point at a spell or ability to limit it to **Combat** (only while there's a battle target, and a few seconds after) or **Idle** (only out of combat); the one picked stays shown beside its name. Some come that way already, like Berserk (Combat) or Spectral Jig and Sneak (Idle).

- **Themes**: the windows above are Standard. **Classic** draws Sidekick 2.9.1's windows instead (Configuration, Widget and Party State). Pick one under Sidekick Settings' **UI / Log**, Theme, or with `/sk theme`; every character on the PC follows.

A theme is a single `.lua` file in `ui/`; see [ui/README.md](ui/README.md) to build your own.

### Queue my commands

**Off by default**: turn it on under Sidekick Settings, **Automation** (Classic: right-click Start/Stop). Off, your commands go straight to the game.

With it on, while automation runs, an action command of your own (`/ja`, `/jobability`, `/pet`, `/ma`, `/magic`, `/song`, `/nin`, `/ws`, `/weaponskill`, `/ra`, `/shoot`, `/throw`, `/item`) fits into Sidekick's turns instead of failing while it casts. It works the same typed, from a macro, or sent by Multisend from another client:

- **Sidekick free** (not casting, past its wait after an action): your command goes now, and Sidekick waits its usual gap after it.
- **Sidekick busy** (casting, or in that wait): your command is queued, chat says `Queued until Sidekick is free: ...`, and it goes as soon as the server will take it once the cast lands (Sidekick's usual gap: 3 s after a spell, 1 s after an ability), ahead of any heal, buff or removal. The HUD shows it on your card as a teal **Queued:Provoke 8s** pill, counting down (Classic: a yellow **Queued:** line in Party State).
- **One at a time**: a newer command replaces the queued one (`Queued in place of ...`).
- **Dropped**, with a chat line: not sent within 10 s; an ability whose recast won't be ready in time (one ready sooner waits, Sidekick acting meanwhile); a weapon skill under 1000 TP or while not engaged; automation stopped; **Queue my commands** turned off; a zone.

These go straight to the game, never queued:

- **Another addon's command** that casts for you, such as upcast's `/up fire`: that addon acts on it at once, and the `/ma` or `/ja` it sends is what's queued.
- **A sub-target** (`<st>`, `<stpc>`, `<stpt>`...): the game's target cursor opens as you press it, not seconds later.
- **A double-tap**: the command of yours that just went, pressed again before anything else is sent. The game turns it down, as it did before, so it doesn't run twice.

Sidekick's own commands are never queued, and with automation stopped yours go straight to the game. An ability picked from the game's own menus (Abilities, Magic) is no command and can't be queued: use a macro or type it.

For example, as WHM with Sidekick casting Cure IV, press your `/ja "Divine Seal" <me>` macro: it's queued, shows on your card, and goes once Cure IV has landed and the server will take it, before Sidekick's next spell.

Queue my commands comes from Benthere's [SidekickCP](https://github.com/Benthere407/SidekickCP), where it's called Hold my commands.

## Job logic

Every job gets healing, removal, buffs and recovery from what it knows. These jobs also have logic of their own.

<details>
<summary><b>Bard</b></summary>

Keeps the songs you pick up, as **Area** songs on everyone nearby or per-slot songs through Pianissimo. Tracks each song's age to re-sing the oldest first, re-sings before expiry with **Song Duration**, and handles Nightingale/Troubadour and optional Pianissimo fast casting. Past 75 (retail), Sentinel's Scherzo is a song to pick too.
</details>

<details>
<summary><b>Beastmaster</b></summary>

A rabbit's **Wild Carrot** joins your heals once two Ready charges are banked, used only when someone is in danger so chip damage leaves charges for attacks.
</details>

<details>
<summary><b>Blue Mage</b></summary>

Casts only the blue magic you have set. **Unbridled Learning** fires for the spells that need it, and a **Diffusion** chip spreads self-buffs to the party when they need it. From 75, Exuviation heals you and erases one ailment, and past it (retail) White Wind and Restoral heal, Winds of Promyvion erases an ailment from everyone near you, and Regeneration, Natural Meditation, Erratic Flutter and Mighty Guard are buffs.
</details>

<details>
<summary><b>Corsair</b></summary>

Keeps your chosen rolls up and **Double-Ups** by your chosen risk, using Snake Eye and Fold to land lucky numbers and undo Busts. `/sk "Bolter's Roll"` rolls one on demand. Past 75 (retail), Courser's, Blitzer's, Tactician's, Allies', Miser's and Avenger's Rolls are on the list, and Triple Shot is a combat buff.
</details>

<details>
<summary><b>Dancer</b></summary>

Heals with waltzes, with free waltzes under **Trance**, and keeps sambas and Saber/Fan Dance up as buffs, working around the moves each one blocks. Uses No Foot Rise and Reverse Flourish to manage finishing moves.

**TP Reserve** (Heal page, or `/sk tpreserve`) sets a **TP reserve** for weapon skills and steps: waltzes then go only with the TP above it. The chips under it pick what keeps it: **Efficient heals**, **Danger heals**, **Critical heals** (off until you tick it; ticking it ticks Danger heals, which heal everyone under Critical too) and **Debuff Removal** (Healing Waltz). Contradance's boosted waltz and waking a sleeper always may spend it, and under Trance a waltz costs nothing. A /DNC gets the same.
</details>

<details>
<summary><b>Geomancer</b></summary>

Places your **Geo** luopan on the right target, or a debuff luopan on your battle target in combat, and recalls it with **Full Circle** when it's out of place. Supports Blaze of Glory, **Entrust**, and **Radial Arcana** for MP. Past 75 (retail), Wilt, Malaise, Gravity and Fade join the debuffs, as luopans and Indi- spells.
</details>

<details>
<summary><b>Ninja</b></summary>

Keeps **Utsusemi** shadows up with the tools you carry, and shows how many casts you have left. Can recast at one shadow, and equips shuriken for Sange. Past 75 (retail), Gekka or Yain (one at a time), Myoshu, Migawari and Kakka are buffs, each spending its own tool or a Shikanofuda.
</details>

<details>
<summary><b>Puppetmaster</b></summary>

Keeps your chosen **maneuvers** up while the automaton is out, skipping them under Overload. Equips the best oil for Repair and Maintenance.
</details>

<details>
<summary><b>Rune Fencer</b></summary>

Keeps your chosen **runes** up with separate sets for idle, **Vallation**, **Valiance**, **Pflug** and **Battuta** (and past 75, retail, **Liement**), firing wards in combat. An **Embolden** chip boosts enhancing spells. Crusade and, past 75, One for All are buffs.
</details>

<details>
<summary><b>Scholar</b></summary>

Handles **Light/Dark Arts** and Addendum automatically, fires **stratagems** (Penury, Celerity, Perpetuance, Accession, Tranquility...) just before the spells you tag, buffs and heals alike. Each heal has its own: tag Cure IV with Penury to halve its MP and leave Cure II without it, or a Curaga or Regen with Tranquility to lower its enmity, Celerity to cast it faster or Rapture to heal more. It can save the last charge for emergency healing. Choose **Auto** at the top of your storm's list and it casts the storm matching the zone's weather, going back to the last storm you picked when there's no elemental weather. Embrava is a buff while Tabula Rasa is up and you have the 20% of your max MP it costs, and past 75 (retail) Adloquium, Animus Augeo and Animus Minuo are too. Augeo and Minuo are a row each, so the tank can get one and the damage dealers the other. Tick a member in only one of them, as each overwrites the other.
</details>

<details>
<summary><b>Red Mage</b></summary>

Choose **Auto** at the top of your enspell's list and it casts the enspell your weather (a storm on you counts) and the day favor most, at the best tier you have: Enfire under Hot Spell, but Enwater under Hot Spell on Watersday, where the day cancels the weather's bonus. There's no light or dark enspell, so when neither your weather nor the day helps one (Lightsday under clear skies, say), the last enspell you picked goes. Past 75 (retail) it keeps **Temper** up and the **Gain** spell you pick (one at a time, as the game allows). Spells unlocked with job points, such as Refresh III and Temper II, show once you've spent enough on Red Mage. Convert and the rest come from the shared engine, as for the jobs below.
</details>

<details>
<summary><b>Other jobs</b></summary>

White Mage, Paladin, Summoner, Dragoon and the rest are handled by the shared engine: Divine Seal and Martyr, Divine Caress before a -na spell (opt-in, under Debuff removal), Mana Wall, Convert, Majesty and Chivalry, Healing Ruby, Spirit Link and more, all read from the game.

White Mage heals with Cura too (from 40), and past 75 (retail) keeps up the Boost spell you pick (one at a time, under **Stat boost**) and Sacrosanctity. It doesn't recast a Boost for a party member who has another stat boost up, such as a Red Mage's Gain, because the new one would replace it. Summoner takes MP from a spirit with Elemental Siphon, and with an avatar out uses its healing, removal and buff wards (Whispering Wind, Spring Water, Hastega, Earthen Ward, Noctoshield...) as it does Carbuncle's. Monk's Mantra and Formless Strikes and a Beastmaster's Killer Instinct (with a pet out) are combat buffs, at 75 with merits. Past 75 (retail): Dark Knight's Endark and Drain III, Paladin's Palisade, Ranger's Decoy Shot and Hover Shot.
</details>

## Configuration

Settings are saved per character and job pair in `config/addons/sidekick/<character>/`, profiles included. The HUD layout is shared across job pairs.

<details>
<summary><b>Japanese font on Ashita 4.16</b></summary>

Ashita 4.16 must load the Japanese font itself. Copy `meiryo.ttc` from `C:\Windows\Fonts` to `Ashita\resources\fonts\`, add this to your boot config, and restart the game:

```ini
[ashita.imgui.fonts]
font0.family = Agave
font0.size   = 18,24,32
font1.family = meiryo.ttc
font1.size   = 18
font1.is_jp  = true
```

Under VanaCore (ImGui 1.92) no setup is needed.
</details>

## Development

Requires `luajit` and `luacheck`.

```sh
luajit tests/run.lua   # unit tests (offline, no game needed)
luacheck .
```

See [docs/e2e.md](docs/e2e.md) for in-game end-to-end tests.

## License

Sidekick is released under the [GNU GPL v3 or later](LICENSE). Copyright © 2026 Seekey.

**Queue my commands** (`core/hold.lua`) is based on Hold my commands in Benthere's [SidekickCP](https://github.com/Benthere407/SidekickCP) (Copyright © 2026 Benthere, GPL-3.0).

The test runner and assertion framework (`tests/run.lua`) were originally written by [LeebsNick](https://github.com/LeebsNick) for Sidekick v2, in [Sidekick2 PR #278](https://github.com/seekey13/Sidekick2/pull/278) (Copyright © 2026 LeebsNick, MIT).

The UI kit (`ui/kit.lua`) and settings layout (`ui/window.lua`) are based on VanaCore's `/vana` window (Copyright © 2026 Vekien, GPL-3.0-or-later). Sidekick is not affiliated with or endorsed by VanaCore or Vekien. `tests/data/` is dumped from the game client and isn't covered by this license.
