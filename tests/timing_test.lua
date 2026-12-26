-- core/timing.lua: the times /sk timing reports.
local ja = require('core.ja')
local timing = require('core.timing')

test('each area\'s count, average, worst and share of a second, in milliseconds', function ()
    local clock, now = timing.clock, 100
    timing.clock = function () return now end
    timing.start(10)
    eq({ timing.on, timing.due() }, { true, false })
    for _, took in ipairs({ 0.25, 0.75 }) do
        local t = timing.clock()
        now = now + took
        timing.add('files', t)
    end
    now = 110
    eq(timing.due(), true)
    local ran, rows = timing.stop()
    eq({ ran, timing.on, timing.due() }, { 10, false, false })
    eq(rows[3], { label = 'Files and other sessions', n = 2, average = 500, worst = 750, slow = 2, each_second = 100 })
    eq(rows[1], { label = 'Game re-read', n = 0, average = 0, worst = 0, slow = 0, each_second = 0 })
    timing.start(10)  -- starts over
    local _, again = timing.stop()
    eq(again[3].n, 0)
    timing.clock = clock
end)

test('every area has its Japanese', function ()
    for _, a in ipairs(timing.AREAS) do eq({ a[2], ja.words[a[2]] ~= nil }, { a[2], true }) end
end)

-- timing.lua loaded afresh, with `ffi` as LuaJIT's, and started: the module.
local function started(ffi)
    local real = package.loaded.ffi
    package.loaded.ffi = ffi
    local fresh = dofile('core/timing.lua')
    local ok, err = pcall(fresh.start, 5)
    package.loaded.ffi = real
    if not ok then error(err, 0) end
    return fresh
end

test('on Windows the clock is its performance counter, in seconds', function ()
    local count, declared = 5000, ''
    local windows = started({
        os = 'Windows',
        cdef = function (s) declared = declared .. s end,
        new = function () return {} end,
        C = { sidekick_qpf = function (n) n[0] = 1000 end, sidekick_qpc = function (n) n[0] = count end },
    })
    count = 7500
    eq({ windows.clock(), windows.coarse }, { 7.5, false })
    eq({ declared:find('"QueryPerformanceCounter"', 1, true) ~= nil,
         declared:find('"QueryPerformanceFrequency"', 1, true) ~= nil }, { true, true })
end)

test('without that counter, os.clock stands in and is said to be coarse', function ()
    local broken = { os = 'Windows', cdef = function () error('no') end }
    for _, ffi in ipairs({ broken, { os = 'Linux' } }) do
        local t = started(ffi)
        eq({ type(t.clock()), t.coarse }, { 'number', true })
    end
end)
