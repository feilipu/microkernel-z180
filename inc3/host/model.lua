-- Host plant for the increment-3 switch tail.
-- Ticks calls interrupt() when IFF is set and a -int period has elapsed.
-- The switch arms PORT_TAIL immediately before ei on the restore tail.
-- A return of 0 is the IM2 vector low byte: (I << 8) | 0, the per-task
-- table in Common Area 1. Any other moment returns false, so a task
-- running with interrupts enabled is not preempted.

local PORT_TAIL = 0x10
local TDR0 = 0xC6
local armed = false

local function lo(port)
    return port & 255
end

function io_out(port, value, cycles)
    port = lo(port)
    value = value & 255
    if port == PORT_TAIL then
        armed = value ~= 0
        return 0
    end
    if port == TDR0 then
        io.write(string.char(value))
        io.flush()
        return 0
    end
    return -1
end

function interrupt(cycles)
    if armed then
        armed = false
        return 0
    end
    return false
end
