-- tests/models/kernel-switch.lua
--
-- Copyright (c) November 2026 Phillip Stevens (feilipu)
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.
--
-- Host plant for the kernel-switch tail.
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
