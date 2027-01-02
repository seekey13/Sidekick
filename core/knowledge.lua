--[[
    What the client DATs don't say: what an action is FOR.

    One row per family (the name without its tier: "Cure IV" -> Cure), shared by
    every job, so the Cure row covers WHM, RDM, PLD and SCH alike. Level, cost,
    recast, range, targets, element and SCH's Addendum gate all come from the
    DATs; see core/catalog.lua. A family with no row is not automated. Rows a job
    module acts on itself, or that need its code, are in the module (core/jobs.lua).

    A row is one use, or a list of uses when one action does several jobs
    (Chakra heals and cures). An exact name ("Healing Ruby II") beats its family.

    role       heal | pet_heal | remove | remove_mod | pet_remove | pet_send | emergency | revive | roll |
               recover | buff | modifier | geo | rune | ward | maneuver | song
               (roll, geo, rune, ward, maneuver and song: a job module's, jobs/cor.lua,
               geo.lua, run.lua, pup.lua and brd.lua)
               (a modifier is a JA fired just before the spell it changes: core/engine.lua)
               (a remove_mod is a JA fired just before the removal it changes, when it can go:
               Divine Caress, a row of its own under Debuff removal, opt-in; behaviors/remove.lua)
               (a heal's area comes from the DAT: Curaga is a heal like Cure)
    status     what a buff shows: status name (lowest id with that name wins), id,
               or a list (any one counts). Omitted = the status named like the
               action, else like its family. false = nothing readable.
    others     statuses that count as it up on anyone but you, its own among them: ones a cast would
               strip (Boost- on a member under another stat boost, a Red Mage's Gain; behaviors/buff.lua)
    removes    statuses a removal clears
    shared     an area removal cast on you that clears on others only what you have too (Esuna: the
               server's esuna.lua; behaviors/remove.lua)
    potency    HP healed per tier, before gear and CatsEyeXI's x1.25: a prior until
               a cast is seen (core/observed.lua)
    tick       HP per 3s tick, per tier (Regen)
    boost      { kind, factor, potency =, area =, mp =, tiers = }: while its status is
               on you, heals of that kind ('healing' = Cure/Curaga, 'cure' = those and
               blue magic cures, 'waltz') heal
               x factor and +potency %, and a Cure up to tier `tiers` covers `area`
               yalms at `mp` x the cost (behaviors/heal.lua)
    guards     an emergency for yourself: fired when you are under your own critical line, whether
               or not a heal follows (Mana Wall; behaviors/heal.lua)
    wakes      the heal also cures sleep
    gives      'tp' for a recover that restores TP (default MP)
    costs_hp   paid for with your HP: only while you're over the danger line
    swaps      trades your HP for your MP: only while you have more HP than MP
    spends_tp  turns all your TP into MP (Chivalry): only from recover.min_tp up
    ammo       item ids, one of which must be in your ammo slot (pet food, oils, shuriken)
    tool       the ninja tool item a cast spends from your inventory (jobs/nin.lua)
    mpp        your MP, as a % of your max, a cast needs: the server charges that share of max MP
               where the DAT says 1, which the client checks (Embrava's 20%: LSB's battleutils)
    last_shadow the status that shows one shadow left (Utsusemi, jobs/nin.lua)
    falls_back a buff row on Auto (best) casts a lower tier while the best is on recast (Utsusemi:
               Ichi while Ni recasts; Tonko and Monomi, whose Invisible and Sneak have no potency
               a lower tier would keep off); any other row waits for its best (behaviors/buff.lua)
    pet_range  yalms your pet may be from you (the server refuses Repair past 20)
    item       an inventory item's id: used on you with /item (opt-in: items cost gil)
    one_of     clears just one of `removes` per use, at random (Remedy Ointment)
    gate       'combat' | 'idle' (enemy-targeted actions are combat-only anyway); built in: a row's
               own Combat or Idle (cfg.gates, can.gate) can't change it
    pick_one   families sharing a key keep one selection (enspells, storms, bar-elements)
    match      'weather' | 'element': the row can follow the sky (Auto, first in its list),
               picking the tier whose DAT element matches the zone's weather (storms), or the
               one your weather and the day favor most (enspells) (core/sky.lua)
    blocked_by skip while you have any of these statuses
    trance     no TP needed under Trance (waltzes, Aspir Samba: jobs/dnc.lua)
    requires   needs any of these statuses on you
    priority   sorts ahead (+) / behind (-) inside its role
    area       overrides the DAT's area: 0 for blue magic the DAT gives an area (15)
               though it lands on you alone (Battery Charge, Occultation...)
    main_only  never from a subjob
    learn      { [job] = level (or one per tier) }: an ability the server lists only
               while it can be used, so HasAbility misses it: a pet command, blood
               pact or Ready move with no such pet out, a stratagem outside its Arts
               (LSB's addType). Catalogued from the job's level anyway, shown in
               settings, and sent only while the client lists it (core/catalog.lua,
               can.use)
    first      goes ahead of every behavior, healing too, but for a critical
               member's: a lasting stance healing is cheaper or possible under
               (Light Arts, Addendum: White; behaviors/buff.lua)
    pet        needs a pet out (true) or one of these pets
    pet_fights needs that pet fighting: the server refuses it otherwise, starting no recast (Spur)
    kind       'ma' | 'ja' | 'pet': this use only for that command kind
    label      UI name when one action has several uses
    note       short UI hint
    travel     travel buff (Sneak, Deodorize, Invisible): still cast while you're Invisible, when
               nothing else but danger healing goes (core/engine.lua)
    duration   seconds a buff lasts (or per tier), for statuses read off packets (trusts)
    mob_skill  the id a jug pet's move carries in its action packet (the server's mob skill)
    applies    a modifier's test of a catalog record: which spells a buff row, or a heal itself (one
               marked `heal`: heal.mods), may turn it on for (a remove_mod's: which removals it goes before)
    cost       a modifier's factor on the spell's MP (Penury, Parsimony: 0.5): healing counts it
               while the modifier will go (behaviors/heal.lua)
    heals      a modifier's factor on what a heal restores (Rapture: 1.5), counted the same way
    heal       a modifier a heal may turn on for itself (SCH's stratagems; not Embolden, whose long recast and
               boost to Regen healing doesn't weigh)
    spreads    { area =, mp =, others = }: the modifier makes a single-target spell land on everyone
               in your party within `area` yalms of you, at `mp` x the cost (Accession, Diffusion);
               `others`: only while someone but you lacks it (Diffusion's long recast)
    unbridled  blue magic cast through Unbridled Learning, never set (jobs/blu.lua)
    luopan     'buff' | 'debuff': a Geo- spell, put down as a luopan; 'spend': spends
               the luopan (Radial Arcana)
    decide     function (a, g, cat, cfg, mem): a recover row that decides for itself
               what to send for it (Radial Arcana, jobs/geo.lua)
    lucky      a Phantom Roll's lucky and unlucky totals (jobs/cor.lua)
    unlucky
    rune       { element, resist, ailments }: what a rune adds, resists and defends
               against, as Runes shows it (jobs/run.lua)
]]--

local jobs = require('core.jobs')

-- Status sets for removals (ids: several names repeat in the status table).
local CURSE    = { 9, 15, 20, 30 }  -- Curse, Doom, Curse II, Bane
local ESUNA    = { 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 20, 21, 30, 31 }
local ERASABLE = { 10, 11, 12, 13, 21, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139,
    140, 141, 142, 144, 145, 146, 147, 148, 149, 156, 167, 174, 175, 189, 192, 194, 291, 298, 404 }
local WALTZ    = { 3, 4, 5, 6, 8, 9, 11, 12, 13, 31, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137,
    138, 139, 140, 141, 142, 144, 145, 146, 147, 148, 149, 156, 167, 174, 175, 189, 404 }
local PET_CLEANSE = { 3, 4, 5, 6, 8, 9, 31, 10, 11, 12, 13, 21, 128, 129, 130, 131, 132, 133, 134, 135,
    136, 137, 138, 139, 140, 141, 142, 144, 145, 146, 147, 148, 149, 156, 167, 174, 175, 189, 192, 194, 291, 298, 404 }

-- Ammo items (ids) the server takes: Pet Food Alpha to Theta Biscuit; Automaton Oil to +3;
-- shuriken, Shuriken to Yoru (v2's list).
local PET_FOOD = { 17016, 17017, 17018, 17019, 17020, 17021, 17022, 17023 }
local OILS     = { 18731, 18732, 18733, 19185 }
local SHURIKEN = { 17301, 17302, 17303, 17304, 18712, 22999 }

-- What a Panacea clears (the server's item script): Paralysis, Bind, Weight, Addle,
-- the elemental DoTs, Dia, Bio, stat downs, Inhibit TP.
local PANACEA = { 4, 11, 12, 21, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142,
    144, 145, 147, 148, 149, 167, 168, 174, 175 }

-- The jug pets, as the client names them (LSB's pet_list): Spur is for no other pet, and the server refuses it
-- with no recast. A charmed mob, an avatar and an automaton are not among them.
-- ponytail: a jug pet CatsEyeXI adds or renames is missing here until it's added: Spur then shows 'wrong pet'.
local JUGS = {
    'SheepFamiliar', 'HareFamiliar', 'CrabFamiliar', 'CourierCarrie', 'Homunculus', 'FlytrapFamiliar',
    'TigerFamiliar', 'FlowerpotBill', 'EftFamiliar', 'LizardFamiliar', 'MayflyFamiliar', 'FunguarFamiliar',
    'BeetleFamiliar', 'AntlionFamiliar', 'MiteFamiliar', 'LullabyMelodia', 'KeenearedSteffi', 'FlowerpotBen',
    'SaberSiravarde', 'ColdbloodComo', 'ShellbusterOrob', 'VoraciousAudrey', 'AmbusherAllie',
    'LifedrinkerLars', 'PanzerGalahad', 'ChopsueyChucky', 'AmigoSabotender', 'CraftyClyvonne',
    'BloodclawShasr', 'LuckyLulush', 'FatsoFargann', 'DiscreetLouise', 'SwiftSieghard', 'DipperYuly',
    'FlowerpotMerle', 'NurseryNazuna', 'MailbusterCeta', 'AudaciousAnna', 'PrestoJulio', 'BugeyedBroncha',
    'GooeyGerard', 'GorefangHobs', 'FaithfulFalcor', 'CrudeRaphie', 'DapperMac', 'SlipperySilas',
    'TurbidToloi', 'SweetCaroline', 'AmiableRoche', 'HeadbreakerKen', 'AnklebiterJedd', 'CursedAnnabelle',
    'BrainyWaluis', 'SlimeFamiliar', 'SultryPatrice', 'GenerousArthur', 'RedolentCandi', 'AlluringHoney',
    'LynxFamiliar', 'VivaciousGaston', 'CaringKiyomaro', 'VivaciousVickie', 'SuspiciousAlice', 'SurgingStorm',
    'SubmergedIyo', 'WarlikePatrick', 'RhymingShizuna', 'BlackbeardRandy', 'ThreestarLynn', 'HurlerPercival',
    'AcuexFamiliar', 'FluffyBredo', 'WeevilFamiliar', 'StalwartAngelina', 'FleetReinhard', 'SharpwitHermes',
    'P.CrabFamiliar', 'JovialEdwin', 'AttentiveIbuki', 'SwoopingZhivago', 'SunburstMalfik', 'AgedAngus',
    'ScissorlegXerin', 'BouncingBertha', 'SpiderFamiliar', 'GussyHachirobe', 'ColibriFamiliar', 'ChoralLeera',
    'DroopyDortwin', 'PonderingPeter', 'HeraldHenry', 'Hip.Familiar', 'DaringRoland', 'MosquitoFamiliar',
    'Left-HandedYoko', 'BraveHeroGlenn', 'Y.BeetleFamiliar', 'EnergizedSefina',
}

-- The elemental spirits, as the client names them (LSB's pet_list): Elemental Siphon drains one.
local SPIRITS = { 'FireSpirit', 'IceSpirit', 'AirSpirit', 'EarthSpirit', 'ThunderSpirit', 'WaterSpirit', 'LightSpirit',
                  'DarkSpirit' }

-- Jobs, for `learn`.
local BST, SMN, PUP, SCH = 9, 15, 18, 20

-- What Divine Caress works on (retail's list): the -na spells, not Erase or Esuna.
-- ponytail: CatsEyeXI's own list is unknown until it has the ability; check in game which spells spend the status.
local NA = { Poisona = true, Paralyna = true, Blindna = true, Silena = true, Stona = true, Viruna = true, Cursna = true }
local function na(a) return a.kind == 'ma' and NA[a.family] == true end

local LIGHT = { 'Light Arts', 'Addendum: White' }
local DARK = { 'Dark Arts', 'Addendum: Black' }
local SAMBA = { role = 'buff', gate = 'combat', pick_one = 'samba', blocked_by = 'Fan Dance' }
local FINISHING_5 = { 'Finishing Move (5)', 'Finishing Move (6+)' }  -- five or more (jobs/dnc.lua)

local K = {
    -- heal ---------------------------------------------------------------------
    -- Cure and Curing Waltz to 99 (LSB's scripts). Cure I-V: the old formula's soft caps. Cure
    -- VI has only the new one: 890 at 500 cure power, the bracket a 99 WHM is in (its cap,
    -- 1010, takes 700). A waltz is (target VIT + your CHR) x its multiplier + a base,
    -- uncapped: Curing Waltz V at the 150 VIT + CHR Curing Waltz IV's 600 stands for
    -- (600 + 1.25 x 150).
    ['Cure']              = { role = 'heal', wakes = true, potency = { 30, 90, 200, 400, 700, 890 } },
    ['Curing Waltz']      = { role = 'heal', wakes = true, blocked_by = 'Saber Dance', trance = true, potency = { 70, 140, 300, 600, 787 } },
    -- Drain III (DRK, 550 job points): Drain II's x4/3, the ratio of their LSB means at a 99 DRK's ~400 skill.
    ['Drain']             = { role = 'heal', potency = { 90, 180, 240 } },
    ['Pollen']            = { role = 'heal', potency = { 30 } },
    ['Magic Fruit']       = { role = 'heal', wakes = true, potency = { 300 } },
    ['Plenilune Embrace'] = { role = 'heal', wakes = true, potency = { 650 } },
    -- Vivacious Pulse, Chakra, Mending Halation (LSB's scripts): no gear or x1.25 on them.
    -- Pulse: 10 + Divine skill / 2, + half the matching stat per rune up (Tenebrae none): a RUN 75's
    -- ~230 skill and two runes on ~60.
    ['Vivacious Pulse']   = { role = 'heal', potency = { 185 } },
    ['Healing Ruby']      = { role = 'heal', wakes = true, pet = { 'Carbuncle' }, potency = { 250, 250 }, learn = { [SMN] = { 1, 65 } } },
    -- Whispering Wind, Spring Water: 16 + 2.5 x, and 47 + 3 x (more with the ward's TP), the avatar's level (LSB):
    -- ~200 and ~270 at 75. Only Spring Water wakes, and it clears Slow half the time besides.
    ['Whispering Wind']   = { role = 'heal', pet = { 'Garuda' }, potency = { 200 }, learn = { [SMN] = 36 } },
    ['Spring Water']      = {
        { role = 'heal', wakes = true, pet = { 'Leviathan' }, potency = { 270 }, learn = { [SMN] = 47 } },
        { role = 'remove', pet = { 'Leviathan' }, learn = { [SMN] = 47 },
          removes = { 'Poison', 'Blindness', 'Paralysis', 'Silence', 'Petrification', 'Disease' } },
    },
    ['Wild Carrot']       = {
        { kind = 'ma', role = 'heal', wakes = true, potency = { 120 } },
        { kind = 'pet', role = 'heal', pet = { 'KeenearedSteffi', 'Rabbit' }, potency = { 120 }, mob_skill = 3903,
          learn = { [BST] = 25 } },
    },
    -- Chakra: VIT x 2 + (MNK level + 1) x 0.2% of max HP: a MNK 75 on ~70 VIT and ~1100 HP.
    ['Chakra'] = {
        { role = 'heal', potency = { 300 } },
        { role = 'remove', removes = { 'Poison', 'Blindness' } },
    },
    -- ponytail: area priors are guesses until the in-game check (Curaga, Cura, Divine Waltz, Healing Breeze, White Wind,
    -- Healing Ruby, Whispering Wind, Spring Water, Wild Carrot).
    -- Curaga: each tier's floor (LSB's minCure), Curaga V's too.
    ['Curaga']           = { role = 'heal', wakes = true, potency = { 60, 130, 270, 450, 600 } },
    -- Cura (WHM, cast on you, healing your party around you): I has Cure's formula (its soft cap), II and III
    -- Curaga's and Curaga II's (their floors).
    ['Cura']             = { role = 'heal', wakes = true, potency = { 30, 60, 130 } },
    ['Divine Waltz']     = { role = 'heal', wakes = true, blocked_by = 'Saber Dance', trance = true, potency = { 70, 300 } },
    ['Healing Breeze']   = { role = 'heal', wakes = true, potency = { 90 } },
    -- White Wind (BLU 94): its floor, max HP / 7 x 2, at a 99 BLU's ~2100 HP. Restoral (BLU 99), on you alone: no
    -- server script to go by, so it goes only when nothing else can until a cast is seen (behaviors/heal.lua).
    ['White Wind']       = { role = 'heal', wakes = true, potency = { 600 } },
    ['Restoral']         = { role = 'heal' },
    -- Exuviation (BLU 75): Healing Breeze's formula, on you alone (the DAT gives it an area), and one erasable
    -- ailment off.
    ['Exuviation']       = {
        { role = 'heal', wakes = true, potency = { 90 }, area = 0 },
        { role = 'remove', removes = ERASABLE, one_of = true, area = 0 },
    },
    -- Mending Halation: 7 x the luopan's level (yours), 525 at 75; +5% a merit.
    ['Mending Halation'] = { role = 'heal', main_only = true, pet = true, potency = { 525 } },
    -- Two rows: healing decides when a Regen is worth casting; "keep up" holds it on chosen targets.
    -- Ticks and durations to Regen V: LSB's enhancing spell table.
    ['Regen'] = {
        { role = 'heal', status = 'Regen', tick = { 5, 12, 20, 30, 40 }, duration = { 75, 60, 60, 60, 60 } },
        { role = 'buff', label = 'Regen (keep up)', duration = { 75, 60, 60, 60, 60 } },
    },

    -- emergency (critical HP) --------------------------------------------------
    ['Divine Seal']  = { role = 'emergency', boost = { 'cure', 2 } },
    ['Martyr']       = { role = 'emergency' },
    ['Contradance']  = { role = 'emergency', boost = { 'waltz', 2 } },
    ['Apogee']       = { role = 'emergency', pet = { 'Carbuncle' } },
    -- Rapture, Accession, Tranquility: jobs/sch.lua
    -- Mana Wall: for you alone; in combat only and never while weakened, so a raise's low HP never spends
    -- its 10 minutes.
    -- ponytail: no MP floor: retail's takes the damage from MP, LSB's is a flat -50% with no MP; check CatsEyeXI's in game.
    ['Mana Wall']    = { role = 'emergency', guards = true, gate = 'combat', status = 'Mana Wall', blocked_by = 'weakness',
                         note = 'when you are critical' },

    -- remove -------------------------------------------------------------------
    ['Poisona']       = { role = 'remove', removes = 'Poison' },
    ['Paralyna']      = { role = 'remove', removes = 'Paralysis' },
    ['Blindna']       = { role = 'remove', removes = 'Blindness' },
    ['Silena']        = { role = 'remove', removes = 'Silence' },
    ['Stona']         = { role = 'remove', removes = 'Petrification' },
    ['Viruna']        = { role = 'remove', removes = { 'Disease', 'Plague' } },
    ['Cursna']        = { role = 'remove', removes = CURSE },
    ['Erase']         = { role = 'remove', removes = ERASABLE },
    ['Esuna']         = { role = 'remove', removes = ESUNA, shared = true },
    ['Healing Waltz'] = { role = 'remove', removes = WALTZ, blocked_by = 'Saber Dance', trance = true },
    -- Winds of Promyvion (BLU 89): one erasable ailment off each of your party around you.
    ['Winds of Promy.'] = { role = 'remove', removes = ERASABLE, one_of = true },
    -- Soothing Ruby (Carbuncle, SMN 94): erasable ailments and the -na ones but Petrification, at random, as many as
    -- (summoning skill + 99) / 100, up to 6 (LSB's summoner.lua): 4 at a 99 SMN's.
    ['Soothing Ruby'] = { role = 'remove', pet = { 'Carbuncle' }, learn = { [SMN] = 94 },
                          removes = { 3, 4, 5, 6, 8, 9, 31, unpack(ERASABLE) } },
    -- Divine Caress: the target then resists what the -na took off. Its status on you is the lower id (453).
    ['Divine Caress'] = { role = 'remove_mod', applies = na, note = 'before a -na spell' },

    -- remove: items, on you only and after any spell. behaviors/remove.lua orders them by what
    -- they'd clear on you, then by priority: cheap and specific first.
    ['Antidote']        = { role = 'remove', item = 4148, removes = 'Poison', priority = 30 },
    ['Eye Drops']       = { role = 'remove', item = 4150, removes = 'Blindness', priority = 30 },
    ['Echo Drops']      = { role = 'remove', item = 4151, removes = 'Silence', priority = 30 },
    ['Holy Water']      = { role = 'remove', item = 4154, removes = CURSE, priority = 20 },  -- Doom one time in three
    ['Hallowed Water']  = { role = 'remove', item = 5306, removes = CURSE, priority = 15 },  -- the same, dearer
    ['Tincture']        = { role = 'remove', item = 5418, removes = { 'Plague', 'Disease' }, priority = 20 },
    ['Remedy Ointment'] = { role = 'remove', item = 5356, removes = { 3, 4, 5, 6, 8 }, priority = 10, one_of = true },
    ['Remedy']          = { role = 'remove', item = 4155, removes = { 3, 4, 5, 6 }, priority = 5 },  -- Disease half the time
    ['Panacea']         = { role = 'remove', item = 4149, removes = PANACEA },

    -- revive -------------------------------------------------------------------
    ['Raise'] = { role = 'revive', gate = 'idle' },
    ['Arise'] = { role = 'revive', gate = 'idle' },

    -- recover ------------------------------------------------------------------
    ['Aspir']            = { role = 'recover' },
    ['Convert']          = { role = 'recover', priority = 100, costs_hp = true, swaps = true },
    ['Chivalry']         = { role = 'recover', spends_tp = true },
    ['Devotion']         = { role = 'recover', costs_hp = true },
    -- Elemental Siphon (SMN 50): MP from the elemental spirit out, more for one the day and weather favor.
    ['Elemental Siphon'] = { role = 'recover', pet = SPIRITS },
    -- Radial Arcana: jobs/geo.lua
    ['Meditate']         = { role = 'recover', gives = 'tp', priority = 100, status = 801 },
    ['Reverse Flourish'] = { role = 'recover', gives = 'tp', priority = 100, requires = FINISHING_5 },

    -- pet ----------------------------------------------------------------------
    -- The ammo is equipped from your bags or wardrobes when it's needed (core/ammo.lua).
    ['Spirit Link']   = { role = 'pet_heal', pet = true, costs_hp = true },
    ['Life Cycle']    = { role = 'pet_heal', pet = true, main_only = true, costs_hp = true },
    ['Dematerialize'] = { role = 'pet_heal', pet = true, main_only = true },
    ['Repair']        = { role = 'pet_heal', pet = true, priority = 100, ammo = OILS, pet_range = 20 },
    ['Role Reversal'] = { role = 'pet_heal', pet = true, costs_hp = true },
    ['Maintenance']   = { role = 'pet_remove', pet = true, removes = PET_CLEANSE, ammo = OILS },
    -- The server's Reward takes pet food only (no Pet Poultice or Roborant); each one also gives Regen.
    ['Reward']        = { role = 'pet_heal', pet = true, ammo = PET_FOOD },
    -- Send the pet at your battle target.
    ['Assault'] = { role = 'pet_send', pet = true, learn = { [SMN] = 1 } },
    ['Fight']   = { role = 'pet_send', pet = true, learn = { [BST] = 1 } },
    ['Deploy']  = { role = 'pet_send', pet = true, learn = { [PUP] = 1 } },

    -- buff: white / enhancing magic ---------------------------------------------
    ['Protect']   = { role = 'buff', duration = 1800 },
    ['Shell']     = { role = 'buff', duration = 1800 },
    ['Protectra'] = { role = 'buff', status = 'Protect', duration = 1800 },
    ['Shellra']   = { role = 'buff', status = 'Shell', duration = 1800 },
    ['Haste']     = { role = 'buff', priority = 25, duration = 180 },
    ['Refresh']   = { role = 'buff', priority = 50, duration = 150 },
    ['Flurry']    = { role = 'buff', priority = 25, status = 581, duration = 180 },
    -- A row each: Phalanx is for you alone, Phalanx II goes on others too.
    ['Phalanx']    = { role = 'buff' },
    ['Phalanx II'] = { role = 'buff', label = 'Phalanx II' },
    -- Temper and Temper II (RDM 95, 1200 job points): Multi Strikes on you.
    ['Temper']    = { role = 'buff', status = 'Multi Strikes', duration = 180 },
    -- Crusade (RUN 56): enmity up on you. Endark and Endark II (DRK 85, 100 job points): one status for both.
    ['Crusade']   = { role = 'buff', status = 'Enmity Boost', duration = 300 },
    ['Endark']    = { role = 'buff', status = 'Endark', duration = 180 },
    -- Scholar's party buffs: Adloquium (88) Regain; Animus Augeo and Minuo (85) enmity up or down, a row each for
    -- their own targets (the tank, the damage dealers), one overwriting the other on whom both land;
    -- Embrava (5) only under Tabula Rasa, and only with the 20% of your max MP the server charges for it.
    ['Adloquium']    = { role = 'buff', status = 'Regain' },
    ['Animus Augeo'] = { role = 'buff', status = 'Enmity Boost' },
    ['Animus Minuo'] = { role = 'buff', status = 'Enmity Down' },
    ['Embrava']      = { role = 'buff', requires = 'Tabula Rasa', mpp = 20, duration = 90 },
    ['Stoneskin'] = { role = 'buff' },
    ['Blink']     = { role = 'buff' },
    ['Aquaveil']  = { role = 'buff' },
    ['Reraise']   = { role = 'buff' },
    ['Auspice']   = { role = 'buff' },
    ['Enlight']   = { role = 'buff' },
    ['Reprisal']  = { role = 'buff' },
    ['Foil']      = { role = 'buff' },
    ['Klimaform'] = { role = 'buff' },
    ['Afflatus Solace'] = { role = 'buff', pick_one = 'afflatus' },
    ['Afflatus Misery'] = { role = 'buff', pick_one = 'afflatus' },
    ['Sneak']     = { role = 'buff', gate = 'idle', travel = true, priority = -10 },
    ['Invisible'] = { role = 'buff', gate = 'idle', travel = true, priority = -20 },
    ['Deodorize'] = { role = 'buff', gate = 'idle', travel = true, priority = -15 },
    -- Bar-spells, enspells, spikes: below. Enspell II shows its own status ("Enfire II"), found by the full name.
    ['Dread Spikes'] = { role = 'buff' },

    -- modifier: Scholar's stratagems (Penury, Accession...) are jobs/sch.lua's.
    -- No chip: fired by itself for an Addendum spell you lack the Addendum for (core/catalog.lua).
    -- Under Dark Arts, as v2: under Light Arts, Addendum: White is the way in.
    ['Enlightenment'] = { role = 'modifier', requires = DARK, main_only = true },

    -- Corsair's Phantom Rolls, Double-Up, Fold and Snake Eye are jobs/cor.lua's.

    -- Rune Fencer's runes, wards and Embolden are jobs/run.lua's.

    -- buff: Scholar -------------------------------------------------------------
    -- Light Arts first, ahead of healing: it makes white magic cheaper and opens
    -- the stratagems; Addendum: White then opens its spells (Raise, Erase, the -na).
    ['Light Arts']      = { role = 'buff', pick_one = 'arts', priority = 100, status = LIGHT, first = true },
    ['Dark Arts']       = { role = 'buff', pick_one = 'arts', priority = 100, status = { 'Dark Arts', 'Addendum: Black' } },
    ['Addendum: White'] = { role = 'buff', pick_one = 'addendum', priority = 90, requires = 'Light Arts', first = true,
                            learn = { [SCH] = 10 } },
    ['Addendum: Black'] = { role = 'buff', pick_one = 'addendum', requires = 'Dark Arts', learn = { [SCH] = 30 } },
    ['Sublimation'] = {
        { role = 'buff', priority = 50, status = { 'Sublimation: Activated', 'Sublimation: Complete' } },
        { role = 'recover', requires = { 'Sublimation: Activated', 'Sublimation: Complete' } },
    },
    -- Storms: below.

    -- Bard's songs and Pianissimo are jobs/brd.lua's.
    ['Troubadour']  = { role = 'buff', priority = 100 },
    ['Nightingale'] = { role = 'buff', priority = 100 },

    -- buff: Blue magic (the status is a generic boost, not the spell's name) ------
    ['Cocoon']          = { role = 'buff', status = 'Defense Boost' },
    ['Harden Shell']    = { role = 'buff', status = 'Defense Boost', area = 0, unbridled = true },
    ['Metallic Body']   = { role = 'buff', status = 'Stoneskin' },
    ['Diamondhide']     = { role = 'buff', status = 'Stoneskin' },
    ['Refueling']       = { role = 'buff', status = 'Haste' },
    ['Animating Wail']  = { role = 'buff', status = 'Haste', area = 0 },
    ['Feather Barrier'] = { role = 'buff', status = 'Evasion Boost' },
    ['Memento Mori']    = { role = 'buff', status = 'Magic Atk. Boost' },
    ['Saline Coat']     = { role = 'buff', status = 'Magic Def. Boost' },
    ['Amplification']   = { role = 'buff', status = { 'Magic Atk. Boost', 'Magic Def. Boost' } },
    ['Zephyr Mantle']   = { role = 'buff', status = 'Blink' },
    ['Occultation']     = { role = 'buff', status = 'Blink', area = 0 },
    ['Warm-Up']         = { role = 'buff', status = 'Accuracy Boost' },
    ['Triumphant Roar'] = { role = 'buff', status = 'Attack Boost' },
    ['Carcharian Verve']= { role = 'buff', status = 'Attack Boost', unbridled = true },
    ['Reactor Cool']    = { role = 'buff', status = 'Ice Spikes' },
    ['Plasma Charge']   = { role = 'buff', status = 'Shock Spikes' },
    ['Battery Charge']  = { role = 'buff', status = 'Refresh', priority = 50, area = 0 },
    ['Magic Barrier']   = { role = 'buff', status = 'Magic Shield' },
    ['Barrier Tusk']    = { role = 'buff', status = 'Physical Shield', area = 0 },
    ['O. Counterstance']= { role = 'buff', status = 'Counterstance' },
    ['Pyric Bulwark']   = { role = 'buff', unbridled = true },
    -- Past 75: Regeneration (78) on you alone, though the DAT gives it an area; Natural Meditation and Erratic
    -- Flutter (99); Mighty Guard (99) through Unbridled Learning.
    ['Regeneration']    = { role = 'buff', status = 'Regen', area = 0 },
    ['Nat. Meditation'] = { role = 'buff', status = 'Attack Boost' },
    ['Erratic Flutter'] = { role = 'buff', status = 'Haste' },
    ['Mighty Guard']    = { role = 'buff', unbridled = true },
    -- Diffusion: jobs/blu.lua
    -- No chip: fired by itself before an Unbridled spell (core/catalog.lua); level 75 on CatsEyeXI.
    ['Unbridled Learning'] = { role = 'modifier', main_only = true },

    -- buff: Geomancer's Indi- auras and the luopan's Geo- ones are jobs/geo.lua's.
    ['Lasting Emanation']  = { role = 'buff', pick_one = 'geo_ja', label = 'Lasting Emanation (Duration)', main_only = true, pet = true, status = false },
    ['Ecliptic Attrition'] = { role = 'buff', pick_one = 'geo_ja', label = 'Ecliptic Attrition (Effect)', main_only = true, pet = true, status = false },

    -- buff: Ninja -----------------------------------------------------------------
    -- Each cast spends a tool from your inventory (Shihei, Shinobi-tabi, Sanjaku-tenugui; jobs/nin.lua).
    ['Utsusemi'] = { role = 'buff', status = { 66, 444, 445, 446 }, last_shadow = 66, tool = 1179, falls_back = true },  -- Copy Image (1-4+)
    ['Monomi']   = { role = 'buff', gate = 'idle', travel = true, priority = -10, status = 'Sneak', tool = 2553, falls_back = true },
    ['Tonko']    = { role = 'buff', gate = 'idle', travel = true, priority = -20, status = 'Invisible', tool = 1194, falls_back = true },
    ['Yonin']    = { role = 'buff', pick_one = 'nin_stance' },
    ['Innin']    = { role = 'buff', pick_one = 'nin_stance' },
    -- Past 75, each its own tool (LSB's spell_list), Shikanofuda standing in: Gekka (88) and Yain (91), enmity up or
    -- down, one at a time (each takes the other off); Myoshu (85) Subtle Blow, Migawari (88), Kakka (93) Store TP.
    ['Gekka']    = { role = 'buff', pick_one = 'nin_enmity', status = 'Enmity Boost', tool = 8803 },  -- Ranka
    ['Yain']     = { role = 'buff', pick_one = 'nin_enmity', status = 'Pax', tool = 8804 },  -- Furusumi
    ['Myoshu']   = { role = 'buff', status = 'Subtle Blow Plus', tool = 2642 },  -- Kabenro
    ['Migawari'] = { role = 'buff', tool = 2970 },  -- Mokujin
    ['Kakka']    = { role = 'buff', status = 'Store TP', tool = 2644 },  -- Ryuno
    ['Sange']    = { role = 'buff', gate = 'combat', ammo = SHURIKEN },  -- Daken then throws the shuriken worn

    -- buff: Dancer ------------------------------------------------------------------
    ['Drain Samba']  = SAMBA,
    ['Aspir Samba']  = { role = 'buff', gate = 'combat', pick_one = 'samba', blocked_by = 'Fan Dance', trance = true },
    ['Haste Samba']  = SAMBA,
    ['Saber Dance']  = { role = 'buff', gate = 'combat', status = { 'Saber Dance', 'Fan Dance' } },
    ['Fan Dance']    = { role = 'buff', gate = 'combat', status = { 'Saber Dance', 'Fan Dance' } },
    -- ponytail: five taken as full; a max finishing move bonus (gear) would allow more.
    ['No Foot Rise'] = { role = 'buff', status = FINISHING_5 },
    ['Presto']       = { role = 'buff', gate = 'combat' },  -- for your next Step, by hand
    -- Does nothing while Sneak or Invisible is up (it won't overwrite either): used once both are off.
    ['Spectral Jig'] = { role = 'buff', gate = 'idle', travel = true, priority = -20, status = { 'Sneak', 'Invisible' } },

    -- buff: job abilities ---------------------------------------------------------
    ['Composure']  = { role = 'buff', priority = 100 },
    ['Majesty']    = { role = 'buff', priority = 100, boost = { 'cure', potency = 25, area = 10 } },
    ['Boost']      = { role = 'buff', status = false },
    ['Avatar\'s Favor'] = { role = 'buff', pet = true, learn = { [SMN] = 55 } },
    ['Shining Ruby']    = { role = 'buff', pet = { 'Carbuncle' }, learn = { [SMN] = 24 } },
    -- The other avatars' Blood Pact: Ward buffs, on your party around the avatar, each with its avatar out (LSB's
    -- abilities.sql levels). Ecliptic Growl raises every stat; Ecliptic Howl, Dream Shroud and Heavenward Howl
    -- give two statuses each, which way round the moon decides. Hastega, the pact (the spell of that name is no
    -- player's): Hastega II its second tier.
    ['Aerial Armor']     = { role = 'buff', pet = { 'Garuda' }, status = 'Blink', learn = { [SMN] = 25 } },
    ['Frost Armor']      = { role = 'buff', pet = { 'Shiva' }, status = 'Ice Spikes', learn = { [SMN] = 28 } },
    ['Rolling Thunder']  = { role = 'buff', pet = { 'Ramuh' }, status = 'Enthunder', learn = { [SMN] = 31 } },
    ['Crimson Howl']     = { role = 'buff', pet = { 'Ifrit' }, status = 'Warcry', learn = { [SMN] = 38 } },
    ['Lightning Armor']  = { role = 'buff', pet = { 'Ramuh' }, status = 'Shock Spikes', learn = { [SMN] = 42 } },
    ['Ecliptic Growl']   = { role = 'buff', pet = { 'Fenrir' }, status = { 80, 119 }, learn = { [SMN] = 43 } },  -- STR Boost
    ['Earthen Ward']     = { role = 'buff', pet = { 'Titan' }, status = 'Stoneskin', learn = { [SMN] = 46 } },
    ['Hastega']          = { role = 'buff', kind = 'pet', pet = { 'Garuda' }, status = 'Haste', learn = { [SMN] = { 48, 99 } } },
    ['Noctoshield']      = { role = 'buff', pet = { 'Diabolos' }, status = 'Phalanx', learn = { [SMN] = 49 } },
    ['Ecliptic Howl']    = { role = 'buff', pet = { 'Fenrir' }, status = { 'Accuracy Boost', 'Evasion Boost' }, learn = { [SMN] = 54 } },
    ['Dream Shroud']     = { role = 'buff', pet = { 'Diabolos' }, status = { 'Magic Atk. Boost', 'Magic Def. Boost' },
                             learn = { [SMN] = 56 } },
    ['Earthen Armor']    = { role = 'buff', pet = { 'Titan' }, learn = { [SMN] = 82 } },
    ['Inferno Howl']     = { role = 'buff', pet = { 'Ifrit' }, status = 'Enfire', learn = { [SMN] = 88 } },
    ['Heavenward Howl']  = { role = 'buff', pet = { 'Fenrir' }, status = { 'Endrain', 'Enaspir' }, learn = { [SMN] = 96 } },
    ['Soothing Current'] = { role = 'buff', pet = { 'Leviathan' }, status = 'Curing Conduit', learn = { [SMN] = 99 } },
    ['Spirit Bond']     = { role = 'buff', gate = 'combat', pet = true },
    ['Hasso']  = { role = 'buff', pick_one = 'sam_stance' },
    ['Seigan'] = { role = 'buff', pick_one = 'sam_stance' },
    ['Berserk']    = { role = 'buff', gate = 'combat', blocked_by = 'Defender' },
    ['Defender']   = { role = 'buff', gate = 'combat', blocked_by = 'Berserk' },
    ['Warcry']     = { role = 'buff', gate = 'combat', blocked_by = 'Blood Rage' },
    ['Blood Rage'] = { role = 'buff', gate = 'combat', blocked_by = 'Warcry' },
    ['Scarlet Delirium'] = { role = 'buff', gate = 'combat', status = { 479, 480 } },
    ['Scavenge']   = { role = 'buff' },
    ['Bounty Shot']= { role = 'buff' },
    ['Velocity Shot'] = { role = 'buff', gate = 'combat', main_only = true },
    -- Spur: Store TP for a jug pet, on the pet (nothing to read on you), and only while it fights.
    ['Spur'] = { role = 'buff', gate = 'combat', pet = JUGS, pet_fights = true, status = false },
    -- Mantra (MNK 75): max HP up on your party around you. Killer Instinct (BST 75): your pet's killer effect on
    -- your party around you, with a pet out.
    ['Mantra']          = { role = 'buff', gate = 'combat', status = 'Max HP Boost' },
    ['Killer Instinct'] = { role = 'buff', gate = 'combat', pet = true },
}

-- Pick-one groups whose members each show the status named like them: the key, then its members.
-- Enspells and storms can follow the sky (`match`, core/sky.lua).
local MATCH = { enspell = 'element', storm = 'weather' }
-- A storm II (SCH, 100 job points) shows a status of its own, 589-596, named as the storm's (178-185), whose
-- lower id a name gives: each storm row takes both, either one counting.
local STORM_II = { Firestorm = 589, Hailstorm = 590, Windstorm = 591, Sandstorm = 592, Thunderstorm = 593,
                   Rainstorm = 594, Aurorastorm = 595, Voidstorm = 596 }
for key, names in pairs({
    enspell = { 'Enfire', 'Enblizzard', 'Enaero', 'Enstone', 'Enthunder', 'Enwater' },
    spikes = { 'Blaze Spikes', 'Ice Spikes', 'Shock Spikes' },
    storm = { 'Sandstorm', 'Rainstorm', 'Windstorm', 'Firestorm', 'Hailstorm', 'Thunderstorm', 'Voidstorm', 'Aurorastorm' },
}) do
    for _, name in ipairs(names) do
        K[name] = { role = 'buff', pick_one = key, duration = key == 'storm' and 180 or nil, match = MATCH[key],
                    status = STORM_II[name] and { name, STORM_II[name] } }
    end
end

-- Bar-spells, one pick-one group each: the single-target spell shows its own status, its area -ra the single's.
for key, bars in pairs({
    barelement = { Barfire = 'Barfira', Barblizzard = 'Barblizzara', Baraero = 'Baraera', Barstone = 'Barstonra',
                   Barthunder = 'Barthundra', Barwater = 'Barwatera' },
    barstatus = { Barsleep = 'Barsleepra', Barpoison = 'Barpoisonra', Barparalyze = 'Barparalyzra', Barblind = 'Barblindra',
                  Barsilence = 'Barsilencera', Barpetrify = 'Barpetra', Barvirus = 'Barvira', Baramnesia = 'Baramnesra' },
}) do
    for single, area in pairs(bars) do
        K[single] = { role = 'buff', pick_one = key }
        K[area] = { role = 'buff', pick_one = key, status = single }
    end
end

-- Plain combat-only self buffs.
for _, name in ipairs({
    'Aggressor', 'Retaliation', 'Warrior\'s Charge', 'Dodge', 'Focus', 'Counterstance', 'Footwork',
    'Impetus', 'Perfect Counter', 'Conspirator', 'Assassin\'s Charge', 'Feint', 'Fealty', 'Rampart',
    'Sentinel', 'Holy Circle', 'Arcane Circle', 'Last Resort', 'Souleater', 'Consume Mana',
    'Diabolic Eye', 'Ancient Circle', 'Sharpshot', 'Unlimited Shot', 'Flashy Shot', 'Stealth Shot',
    'Warding Circle', 'Third Eye', 'Swordplay', 'Restraint', 'Saboteur', 'Double Shot', 'Issekigan',
    -- past 75 (Sacrosanctity and One for All on your party around you)
    'Formless Strikes', 'Sacrosanctity', 'Palisade', 'Decoy Shot', 'Hover Shot', 'Triple Shot', 'One for All',
}) do
    K[name] = { role = 'buff', gate = 'combat' }
end

-- Absorb- spells (DRK): drain a stat off your battle target onto you.
for name, status in pairs({
    STR = 'STR Boost', DEX = 'DEX Boost', VIT = 'VIT Boost', AGI = 'AGI Boost',
    INT = 'INT Boost', MND = 'MND Boost', CHR = 'CHR Boost', ACC = 'Accuracy Boost',
}) do
    K['Absorb-' .. name] = { role = 'buff', pick_one = 'absorb', status = status }
end
K['Absorb-Attri'] = { role = 'buff', pick_one = 'absorb', status = false }
K['Absorb-TP']    = { role = 'buff', pick_one = 'absorb', status = false }

-- Gain- spells (RDM 81-99): a stat boost on you, and Boost- spells (WHM 81-99) the same on your party around you;
-- one at a time (a new one takes the last one's place, LSB's enhancing_spell.lua). Retail shows it as 119-125, LSB
-- as the lower "STR Boost"... (80-86): either counts. Boost-'s group isn't "Boost", Monk's ability. Since a Boost-
-- would strip a member's other stat boost (a Red Mage's Gain), any one on them counts as up (`others`).
local STAT_BOOSTS = { 80, 81, 82, 83, 84, 85, 86, 119, 120, 121, 122, 123, 124, 125 }
for name, status in pairs({
    STR = { 80, 119 }, DEX = { 81, 120 }, VIT = { 82, 121 }, AGI = { 83, 122 },
    INT = { 84, 123 }, MND = { 85, 124 }, CHR = { 86, 125 },
}) do
    K['Gain-' .. name] = { role = 'buff', pick_one = 'gain', status = status, duration = 300 }
    K['Boost-' .. name] = { role = 'buff', pick_one = 'stat_boost', status = status, others = STAT_BOOSTS, duration = 300 }
end

-- The job modules' own rows (core/jobs.lua).
for _, rows in jobs.each('knowledge') do
    for name, row in pairs(rows) do
        assert(K[name] == nil, 'a job module repeats a knowledge row: ' .. name)
        K[name] = row
    end
end

return K
