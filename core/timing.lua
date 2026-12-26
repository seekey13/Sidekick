--[[
    /sk timing: how long each part of Sidekick's work holds the game's thread, over some seconds of play.

    Off (timing.on false), it costs each place it times one table read. A place timed:

        local t = timing.on and timing.clock()
        ...the work...
        if t then timing.add('draw', t) end

    timing.start(seconds)   starts over, for that long
    timing.add(area, t)     one more run of `area` (a key of timing.AREAS), begun at `t`
    timing.due()            the time is up
    timing.stop()           off; returns the seconds it ran, a row per area, in order: { label, n, average, worst,
                            slow (how many took over timing.SLOW), each_second }, times in milliseconds, and the
                            milliseconds each second of it all
    timing.clock()          seconds, to well under a microsecond in game...
    timing.coarse           ...unless this is true: that clock couldn't be had, and os.clock stands in
]]--

local timing = {}

timing.on = false
timing.SECONDS, timing.MIN, timing.MAX = 30, 5, 600  -- how long, with nothing said, and at least and at most

timing.SLOW = 5  -- milliseconds: near a third of a frame at 60 a second. One is a fluke, many are a stutter

-- In the order reported. 'frame' holds the four before it; packets and commands arrive outside it. Packets in two:
-- Sidekick skips most of the others, so counted together they'd hide what one from a fight takes.
timing.AREAS = {
    { 'read', 'Game re-read' }, { 'decide', 'Deciding' }, { 'files', 'Files and other sessions' },
    { 'draw', 'Drawing windows' }, { 'frame', 'Whole frame (the four above)' }, { 'battle', 'Battle packets' },
    { 'packets', 'Other packets' }, { 'commands', 'Commands' },
}
local APART = { frame = true, battle = true, packets = true, commands = true }  -- these add up to all of it

-- Windows' performance counter: os.clock there moves a millisecond at a time, and most of this takes less. Declared
-- under names of our own, as another addon may have declared it with other types. Off Windows (the tests), os.clock.
local function counter()
    local ok, clock = pcall(function ()
        local ffi = require('ffi')
        if ffi.os ~= 'Windows' then return nil end
        ffi.cdef([[
            int sidekick_qpc(int64_t *count) __asm__("QueryPerformanceCounter");
            int sidekick_qpf(int64_t *per_second) __asm__("QueryPerformanceFrequency");
        ]])
        local C, n = ffi.C, ffi.new('int64_t[1]')
        C.sidekick_qpf(n)
        local per_second = tonumber(n[0])
        C.sidekick_qpc(n)
        return function ()
            C.sidekick_qpc(n)
            return tonumber(n[0]) / per_second
        end
    end)
    timing.coarse = not (ok and clock)
    return ok and clock or function () return os.clock() end
end

local began, ends = 0, 0
local count, total, worst, slow = {}, {}, {}, {}  -- by area

function timing.start(seconds)
    timing.clock = timing.clock or counter()
    for _, a in ipairs(timing.AREAS) do count[a[1]], total[a[1]], worst[a[1]], slow[a[1]] = 0, 0, 0, 0 end
    began = timing.clock()
    ends = began + seconds
    timing.on = true
end

function timing.add(area, t)
    local took = timing.clock() - t
    count[area], total[area] = count[area] + 1, total[area] + took
    if took > worst[area] then worst[area] = took end
    if took * 1000 > timing.SLOW then slow[area] = slow[area] + 1 end
end

function timing.due() return timing.on and timing.clock() >= ends end

function timing.stop()
    timing.on = false
    local ran, rows, all = timing.clock() - began, {}, 0
    for i, a in ipairs(timing.AREAS) do
        local n, ms = count[a[1]], total[a[1]] * 1000
        rows[i] = { label = a[2], n = n, average = n > 0 and ms / n or 0, worst = worst[a[1]] * 1000,
                    slow = slow[a[1]], each_second = ran > 0 and ms / ran or 0 }
        if APART[a[1]] then all = all + rows[i].each_second end
    end
    return ran, rows, all
end

return timing
