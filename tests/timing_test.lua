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
    eq(rows[4], { label = 'Files', n = 2, average = 500, worst = 750, each_second = 100 })
    eq(rows[1], { label = 'Packets', n = 0, average = 0, worst = 0, each_second = 0 })
    timing.start(10)  -- starts over
    local _, again = timing.stop()
    eq(again[4].n, 0)
    timing.clock = clock
end)

test('every area has its Japanese', function ()
    for _, a in ipairs(timing.AREAS) do eq({ a[2], ja.words[a[2]] ~= nil }, { a[2], true }) end
end)
