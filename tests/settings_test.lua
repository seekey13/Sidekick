-- core/settings.lua's files, against a fake of Ashita's settings library: `ui`
-- has its own, shared by every job pair, and a relog's fresh tables are noticed.

local copy = require('core.util').copy

-- As Ashita's library does: the file's values, the defaults for the rest.
local function merge(t, defaults)
    for k, v in pairs(defaults) do
        if t[k] == nil then t[k] = copy(v)
        elseif type(v) == 'table' and type(t[k]) == 'table' then merge(t[k], v) end
    end
    return t
end

-- files = { [alias] = what is on disk }.
local function fake_lib(files)
    local lib = { cache = {}, files = files or {} }
    function lib.load(defaults, alias)
        lib.cache[alias] = merge(copy(lib.files[alias] or {}), defaults)
        return lib.cache[alias]
    end
    function lib.save(alias) lib.files[alias] = copy(lib.cache[alias]) end
    function lib.get(alias) return lib.cache[alias] end
    -- A logout and login: every cached table saved, then loaded again into a new one.
    function lib.relog()
        for alias, t in pairs(lib.cache) do
            lib.files[alias] = copy(t)
            lib.cache[alias] = copy(t)
        end
    end
    return lib
end

-- fn(settings, lib) with a fresh core/settings.lua on a fake library.
local function with_lib(files, fn)
    local lib, old_T = fake_lib(files), rawget(_G, 'T')
    rawset(_G, 'T', function (t) return t end)
    package.loaded['settings'] = lib
    local ok, err = pcall(fn, dofile('core/settings.lua'), lib)
    package.loaded['settings'] = nil
    rawset(_G, 'T', old_T)
    if not ok then error(err, 0) end
end

test('ui loads from and saves to its own file, never the job pair\'s; an old pair file\'s ui is dropped', function ()
    with_lib({ WHM_BLM = { heal = { danger = 40 }, ui = { open = true, display = 'tabs' } } }, function (settings, lib)
        local cfg = settings.load('WHM_BLM')
        eq({ cfg.heal.danger, cfg.ui.hp_width, cfg.ui.open, cfg.ui.display }, { 40, 220, false, nil })
        local ui = cfg.ui
        cfg.ui.hp_width, cfg.heal.critical = 300, 20
        settings.save()
        eq({ lib.files.WHM_BLM.ui, lib.files.WHM_BLM.heal.critical, lib.files.ui.hp_width }, { nil, 20, 300 })
        eq(rawequal(cfg.ui, ui), true, 'cfg.ui is kept')
    end)
end)

test('every job pair shares ui; the rest is the pair\'s own', function ()
    with_lib({}, function (settings)
        local cfg = settings.load('WHM_BLM')
        cfg.ui.hp_width, cfg.heal.critical = 300, 20
        settings.save()
        cfg = settings.load('WHM_SCH')
        eq({ cfg.ui.hp_width, cfg.heal.critical }, { 300, 30 })
    end)
end)

test('the Japanese client is shared by every job pair, in ui; a pair\'s own from before is carried over once', function ()
    with_lib({ WHM_BLM = { japanese = true }, BRD_WHM = { japanese = false } }, function (settings, lib)
        local cfg = settings.load('WHM_BLM')
        eq({ cfg.japanese, cfg.ui.japanese }, { nil, true })
        eq({ lib.files.WHM_BLM.japanese, lib.files.ui.japanese }, { nil, true })  -- saved at once
        eq(settings.load('BRD_WHM').ui.japanese, true)  -- an old off never turns it off
        eq(lib.files.BRD_WHM.japanese, nil)
        cfg = settings.load('WHM_BLM')
        cfg.ui.japanese = false
        settings.save()
        eq(settings.load('WHM_BLM').ui.japanese, false)  -- nothing left to carry over again
    end)
end)

test('HUD sizes a ui file from before them lacks come from what drew those parts then, so it looks as it did', function ()
    with_lib({ ui = { hp_width = 300, hp_height = 12, mp_height = 10, text_size = 20 } }, function (settings, lib)
        local cfg = settings.load('WHM_BLM')
        -- An alliance row: the HP bar's width, the MP bar's height, the text's size. The icons: 1.25 times the
        -- text's size, as far as the HP bar fitted them (12 less 4).
        eq({ cfg.ui.ally_hp_width, cfg.ui.ally_hp_height, cfg.ui.ally_text_size, cfg.ui.icon_size }, { 300, 10, 20, 8 })
        -- The rows' MP bar, newer: the row's width, a third of its height, set in by none.
        eq({ cfg.ui.ally_mp_width, cfg.ui.ally_mp_height, cfg.ui.ally_mp_offset }, { 300, 3, 0 })
        -- Each of a pet's bars: an alliance row's size, as it drew them.
        eq({ cfg.ui.pet_hp_width, cfg.ui.pet_mp_width, cfg.ui.pet_tp_width, cfg.ui.pet_hp_height, cfg.ui.pet_mp_height,
             cfg.ui.pet_tp_height, cfg.ui.pet_hp_offset }, { 300, 300, 300, 10, 10, 10, 0 })
        settings.save()
        eq({ lib.files.ui.ally_hp_width, lib.files.ui.icon_size, lib.files.ui.pet_tp_height }, { 300, 8, 10 })
    end)
    with_lib({ ui = { hp_height = 10 } }, function (settings)  -- 10 less 4 is under the icon size's 8: held to it
        eq(settings.load('WHM_BLM').ui.icon_size, 8)
    end)
    with_lib({ ui = { hp_width = 300, ally_hp_width = 150, icon_size = 30, pet_mp_height = 4 } }, function (settings)
        local ui = settings.load('WHM_BLM').ui  -- saved since: kept, and a pet's others from the alliance row's
        eq({ ui.ally_hp_width, ui.icon_size, ui.ally_hp_height, ui.ally_text_size }, { 150, 30, 18, 14 })
        eq({ ui.pet_hp_width, ui.pet_hp_height, ui.pet_mp_height }, { 150, 18, 4 })
    end)
    with_lib({}, function (settings)  -- a new install: the defaults
        local ui, d = settings.load('WHM_BLM').ui, settings.defaults().ui
        for _, k in ipairs({ 'ally_hp_width', 'ally_hp_height', 'ally_mp_width', 'ally_mp_height', 'ally_text_size',
                             'icon_size', 'pet_hp_width',
                             'pet_mp_width', 'pet_tp_width', 'pet_hp_height', 'pet_mp_height', 'pet_tp_height' }) do
            eq(ui[k], d[k], k)
        end
        eq({ ui.show_slot, ui.mp_offset, ui.tp_offset, ui.pet_hp_offset, ui.pet_mp_offset, ui.pet_tp_offset },
           { true, 0, 0, 0, 0, 0 })
    end)
end)

test('after a relog the library saves new tables: switched() says to load them again', function ()
    with_lib({}, function (settings, lib)
        eq(settings.switched(), false)  -- nothing loaded yet
        settings.load('WHM_BLM')
        eq(settings.switched(), false)
        lib.relog()
        eq(settings.switched(), true)
        local cfg = settings.load('WHM_BLM')
        eq(settings.switched(), false)
        cfg.ui.hp_width = 444
        settings.save()
        eq(lib.files.ui.hp_width, 444)
    end)
end)

-- Issue #123: a job pair's file named before in the client's language, 白_黒 (as UTF-8 here; in game Shift-JIS) for
-- WHM_BLM. fn(settings, lib, disk) with the library's files where io.open, os.remove and os.rename find them too, as
-- the library names them (`DIR`, then \<alias>.lua; a backup, WHM_BLM.lua.bak, by its whole name); disk.locked[name]:
-- that file can't be removed or renamed (as when another program holds it). A rename doesn't replace a file, as on
-- Windows.
local DIR = 'X:\\Game\\config\\addons\\sidekick\\Kupipi_1\\'
local OLD = '白_黒'
local BAK = 'WHM_BLM.lua.bak'
local function on_disk(files, fn)
    local real_open, real_remove, real_rename = io.open, os.remove, os.rename
    local disk = { locked = {} }
    local function alias(p)
        if p:sub(1, #DIR + 1) ~= DIR .. '\\' then return nil end
        local name = p:sub(#DIR + 2)
        return name:match('^(.+)%.lua$') or name
    end
    with_lib(files, function (settings, lib)
        lib.settings_path = function () return DIR end
        rawset(io, 'open', function (p, mode)
            local a = alias(p)
            if not a then return real_open(p, mode) end
            if mode ~= 'rb' then error('carry_over writes no file') end
            if lib.files[a] == nil then return nil end
            return { close = function () return true end }
        end)
        rawset(os, 'remove', function (p)
            local a = alias(p)
            if not a then return real_remove(p) end
            if disk.locked[a] or lib.files[a] == nil then return nil, 'denied' end
            lib.files[a] = nil
            return true
        end)
        rawset(os, 'rename', function (p, q)
            local a, b = alias(p), alias(q)
            if not a then return real_rename(p, q) end
            if disk.locked[a] or lib.files[a] == nil or lib.files[b] ~= nil then return nil, 'denied' end
            lib.files[b], lib.files[a] = lib.files[a], nil
            return true
        end)
        local ok, err = pcall(fn, settings, lib, disk)
        rawset(io, 'open', real_open)
        rawset(os, 'remove', real_remove)
        rawset(os, 'rename', real_rename)
        if not ok then error(err, 0) end
    end)
end

test('a job pair\'s file named in the client\'s language is moved to its English name: its settings and profiles kept',
     function ()
    on_disk({ [OLD] = { heal = { danger = 40 }, profiles = { Dyna = { heal = { danger = 45 } } } } }, function (settings, lib)
        local cfg = settings.load('WHM_BLM', OLD)
        eq({ cfg.heal.danger, cfg.profiles.Dyna.heal.danger }, { 40, 45 })
        eq({ lib.files[OLD], lib.files.WHM_BLM.heal.danger, lib.files[BAK] }, { nil, 40, nil })
        cfg.heal.danger = 35
        settings.save()
        eq({ lib.files[OLD], settings.load('WHM_BLM', OLD).heal.danger }, { nil, 35 })  -- moved once
    end)
end)

test('the old file is moved over the English one there too, which is kept as WHM_BLM.lua.bak over an older one',
     function ()
    -- A relog writes the English file from the defaults first; a downgrade and upgrade leaves it holding settings.
    on_disk({ [OLD] = { heal = { danger = 40 } }, WHM_BLM = { heal = { danger = 55 } }, [BAK] = { heal = { danger = 60 } } },
            function (settings, lib)
        eq(settings.load('WHM_BLM', OLD).heal.danger, 40)
        eq({ lib.files[OLD], lib.files[BAK].heal.danger }, { nil, 55 })
    end)
end)

test('no old file, or a name the same in English: the job pair\'s own file, as it is', function ()
    on_disk({ WHM_BLM = { heal = { danger = 40 } } }, function (settings, lib)
        eq(settings.load('WHM_BLM', OLD).heal.danger, 40)
        eq(settings.load('WHM_BLM', 'WHM_BLM').heal.danger, 40)  -- an English client: nothing moved, nothing removed
        eq(settings.load('WHM_BLM').heal.danger, 40)
        eq(lib.files.WHM_BLM.heal.danger, 40)
    end)
end)

test('the old file can\'t be moved: it stays, to move at the next load, and the English one is put back', function ()
    on_disk({ [OLD] = { heal = { danger = 40 } }, WHM_BLM = { heal = { danger = 55 } } }, function (settings, lib, disk)
        disk.locked[OLD] = true
        eq(settings.load('WHM_BLM', OLD).heal.danger, 55)  -- the English file, this time
        eq({ lib.files[OLD].heal.danger, lib.files[BAK] }, { 40, nil })
        disk.locked[OLD] = nil
        eq(settings.load('WHM_BLM', OLD).heal.danger, 40)
        eq({ lib.files[OLD], lib.files[BAK].heal.danger }, { nil, 55 })
    end)
    on_disk({ [OLD] = { heal = { danger = 40 } } }, function (settings, lib, disk)  -- no English file
        disk.locked[OLD] = true
        eq(settings.load('WHM_BLM', OLD).heal.danger, 50)  -- the defaults, this time
        eq(lib.files[OLD].heal.danger, 40)
    end)
end)

test('the English file can\'t be set aside: nothing is moved, and it loads as it is', function ()
    on_disk({ [OLD] = { heal = { danger = 40 } }, WHM_BLM = { heal = { danger = 55 } } }, function (settings, lib, disk)
        disk.locked.WHM_BLM = true
        eq(settings.load('WHM_BLM', OLD).heal.danger, 55)
        eq({ lib.files[OLD].heal.danger, lib.files[BAK] }, { 40, nil })
    end)
end)

test('a key the file lacks is the defaults\' table in Ashita\'s library: writing a profile there leaves its defaults alone', function ()
    with_lib({ WHM_BLM = { heal = { danger = 40 } } }, function (settings, lib)
        -- As Ashita's merge: a missing key takes the defaults' own table, and the defaults are kept.
        function lib.load(defaults, alias)
            local t = copy(lib.files[alias] or {})
            local function by_ref(x, d)
                for k, v in pairs(d) do
                    if x[k] == nil then x[k] = v
                    elseif type(v) == 'table' and type(x[k]) == 'table' then by_ref(x[k], v) end
                end
            end
            by_ref(t, defaults)
            lib.cache[alias], lib.defaults = t, lib.defaults or {}
            lib.defaults[alias] = defaults
            return t
        end
        local cfg = settings.load('WHM_BLM')
        cfg.profiles.Dyna, cfg.heal.skip.Kupipi, cfg.ui.hp_width = {}, true, 300
        eq({ lib.defaults.WHM_BLM.profiles, lib.defaults.WHM_BLM.heal.skip, lib.defaults.ui.hp_width }, { {}, {}, 220 })
    end)
end)

test('a buff is named by its spell, family or row key, or in Japanese by its spell', function ()
    local settings = require('core.settings')
    local cat = require('tests.fake').catalog(3, 75, 4, 37)
    local p4
    for _, a in ipairs(cat) do if a.name == 'Protect IV' then p4 = a end end
    eq({ settings.buff_named(cat, 'protect iv') }, { p4, true })
    eq({ settings.buff_named(cat, p4.jp:lower()) }, { p4, true })
    eq(settings.buff_named(cat, 'protect').family, 'Protect')
    eq(settings.buff_named(cat, 'barelement').pick_one, 'barelement')
    eq(settings.buff_named(cat, 'nothing'), nil)
end)
