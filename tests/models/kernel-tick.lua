-- tests/models/kernel-tick.lua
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
-- Host model for the kernel-tick two-port flood.
-- z88dk-ticks -mz180 supplies the Z180 memory model (banks, in0/out0 MMU).
-- This script is the devices ticks does not time: PRT0 and both ASCI
-- ports, plus the interrupts-off measurement.
--
-- PRT reload 7199 is (7199+1)*20 = 144000 T-states, 256 Hz at
-- PHI = 36.864 MHz. A 115200 8N2 character is 3520 T-states.
-- The receive FIFO is 4 deep; a byte that finds it full sets OVRN.
--
-- ticks calls interrupt() only while IFF is on, and it has no Z80
-- EI-delay. PORT_HOLD makes the following poll return no vector so
-- EI / RETI cannot nest on the kernel stack. PORT_OFF opens a measured
-- window at a DI. A window opened by a delivered vector is the accept
-- path. Both close on the next poll, which is the first time IFF is on.

local CHAR_T = 3520
local FIFO_MAX = 4
local PRT_DIV = 20

local VEC_PRT0 = 0xE4
local VEC_ASCI0 = 0xEE
local VEC_ASCI1 = 0xF0

local PORT_OFF = 0x20
local PORT_HOLD = 0x21
local PORT_FLOOD = 0x22
local PORT_STOP = 0x23
local PORT_WORST = 0x24
local TDR0 = 0xC6

local icr = 0
local rldr = 0
local tcr = 0
local cntla0 = 0
local cntla1 = 0
local cntlb0 = 0
local cntlb1 = 0
local stat0 = 0
local stat1 = 0
local prt_pending = false
local prt_edges = 0
local prt_delivered = 0
local next_prt = nil
local next0 = nil
local next1 = nil
local armed = false
local frozen = false

local fifo0 = {}
local fifo1 = {}
local ovrn0 = 0
local ovrn1 = 0
local latch0 = false
local latch1 = false
local sent0 = 0
local sent1 = 0
local delivered0 = 0
local delivered1 = 0
local seq0 = 0
local seq1 = 0

local in_off = false
local off_at = 0
local off_mark = false
local worst = 0
local worst_mark = 0
local worst_accept = 0
local windows = 0
local suppress = false
local worst_snap = { 0, 0, 0, 0 }
local worst_i = 1

local proof_path = os.getenv("MK_TICK_SCHEDULER_PROOF") or "./host-io.txt"
local progress_path = (proof_path:match("^(.*)/") or ".") .. "/progress.txt"

local function lo(port)
    return port & 255
end

local function ioff(port)
    port = lo(port)
    if (port & 0xC0) ~= (icr & 0xC0) then
        return nil
    end
    return port & 0x3F
end

local function period()
    local p = (rldr + 1) * PRT_DIV
    if p < PRT_DIV then
        p = PRT_DIV
    end
    return p
end

local function enqueue(fifo, n, sent, ovrn, seq, latch)
    local room = FIFO_MAX - #fifo
    if room < 0 then
        room = 0
    end
    local keep = n
    if keep > room then
        keep = room
    end
    local drop = n - keep
    sent = sent + n
    if drop > 0 then
        ovrn = ovrn + drop
        latch = true
    end
    for _ = 1, keep do
        seq = (seq + 1) & 255
        fifo[#fifo + 1] = seq
    end
    return sent, ovrn, seq, latch
end

local function catchup(cycles)
    if not armed and next_prt == nil then
        return
    end
    if armed and next0 ~= nil and cycles >= next0 then
        local n = (cycles - next0) // CHAR_T + 1
        sent0, ovrn0, seq0, latch0 = enqueue(fifo0, n, sent0, ovrn0, seq0, latch0)
        next0 = next0 + n * CHAR_T
    end
    if armed and next1 ~= nil and cycles >= next1 then
        local n = (cycles - next1) // CHAR_T + 1
        sent1, ovrn1, seq1, latch1 = enqueue(fifo1, n, sent1, ovrn1, seq1, latch1)
        next1 = next1 + n * CHAR_T
    end
    if next_prt ~= nil and cycles >= next_prt then
        local p = period()
        local n = (cycles - next_prt) // p + 1
        prt_edges = prt_edges + n
        prt_pending = true
        next_prt = next_prt + n * p
    end
end

local function open_off(cycles, mark)
    if in_off then
        return
    end
    in_off = true
    off_at = cycles
    off_mark = mark
end

local function close_off(cycles)
    if not in_off then
        return
    end
    local dt = cycles - off_at
    if off_mark then
        dt = dt + 16
        if dt > worst_mark then
            worst_mark = dt
        end
    else
        if dt > worst_accept then
            worst_accept = dt
        end
    end
    if dt > worst then
        worst = dt
    end
    in_off = false
    windows = windows + 1
end

local function snap()
    local w = worst
    if w < 0 then
        w = 0
    end
    worst_snap[1] = w & 255
    worst_snap[2] = (w >> 8) & 255
    worst_snap[3] = (w >> 16) & 255
    worst_snap[4] = (w >> 24) & 255
    worst_i = 1
end

local function note_progress(cycles)
    if prt_delivered == 0 or (prt_delivered % 4096) ~= 0 then
        return
    end
    local f = io.open(progress_path, "w")
    if f == nil then
        return
    end
    f:write(string.format(
        "prt=%d cycles=%d worst=%d ovrn0=%d ovrn1=%d\n",
        prt_delivered, cycles, worst, ovrn0, ovrn1))
    f:close()
end

local function write_proof()
    local f = io.open(proof_path, "w")
    if f == nil then
        io.stderr:write("proof file open failed\n")
        return
    end
    f:write(string.format("RLDR=%d\n", rldr & 65535))
    f:write(string.format("TCR=%02X\n", tcr & 255))
    f:write(string.format("CNTLA0=%02X\n", cntla0 & 255))
    f:write(string.format("CNTLA1=%02X\n", cntla1 & 255))
    f:write(string.format("CNTLB0=%02X\n", cntlb0 & 255))
    f:write(string.format("CNTLB1=%02X\n", cntlb1 & 255))
    f:write(string.format("STAT0=%02X\n", stat0 & 255))
    f:write(string.format("STAT1=%02X\n", stat1 & 255))
    f:write(string.format("DELIVERED0=%d\n", delivered0))
    f:write(string.format("DELIVERED1=%d\n", delivered1))
    f:write(string.format("HOST_OVRN0=%d\n", ovrn0))
    f:write(string.format("HOST_OVRN1=%d\n", ovrn1))
    f:write(string.format("SENT0=%d\n", sent0))
    f:write(string.format("SENT1=%d\n", sent1))
    f:write(string.format("FIFO0=%d\n", #fifo0))
    f:write(string.format("FIFO1=%d\n", #fifo1))
    f:write(string.format("PRT_EDGES=%d\n", prt_edges))
    f:write(string.format("PRT_DELIVERED=%d\n", prt_delivered))
    f:write(string.format("WORST_OFF=%d\n", worst))
    f:write(string.format("WORST_MARK=%d\n", worst_mark))
    f:write(string.format("WORST_ACCEPT=%d\n", worst_accept))
    f:write(string.format("WINDOWS=%d\n", windows))
    f:write(string.format("ARMED=%d\n", armed and 1 or 0))
    f:close()
end

local function stat_byte(ie, fifo, latch)
    local v = ie & 0x09
    v = v | 0x02
    if #fifo > 0 then
        v = v | 0x80
    end
    if latch then
        v = v | 0x40
    end
    return v
end

local function pop_byte(fifo, which)
    if #fifo == 0 then
        return 0
    end
    local b = table.remove(fifo, 1)
    if which == 0 then
        delivered0 = delivered0 + 1
    else
        delivered1 = delivered1 + 1
    end
    return b & 255
end

function io_out(port, value, cycles)
    port = lo(port)
    value = value & 255

    if port == PORT_STOP then
        if not frozen then
            catchup(cycles)
            close_off(cycles)
            frozen = true
            snap()
            write_proof()
        end
        return 0
    end

    if not frozen then
        catchup(cycles)
    end

    if port == PORT_OFF then
        open_off(cycles, true)
        return 0
    end
    if port == PORT_HOLD then
        suppress = true
        return 0
    end
    if port == PORT_FLOOD then
        if not armed then
            armed = true
            next0 = cycles + CHAR_T
            next1 = cycles + (CHAR_T // 2)
        end
        return 0
    end
    if port == PORT_WORST then
        return 0
    end

    if port == 0x3F or port == 0xFF then
        icr = value
        return -1
    end

    local off = ioff(port)
    if off == nil then
        return -1
    end
    if off == 0x38 or off == 0x39 or off == 0x3A or off == 0x3F then
        if off == 0x3F then
            icr = value
        end
        return -1
    end
    if off == 0x00 then
        cntla0 = value
        if (value & 0x08) == 0 then
            latch0 = false
        end
        return 0
    end
    if off == 0x01 then
        cntla1 = value
        if (value & 0x08) == 0 then
            latch1 = false
        end
        return 0
    end
    if off == 0x02 then
        cntlb0 = value
        return 0
    end
    if off == 0x03 then
        cntlb1 = value
        return 0
    end
    if off == 0x04 then
        stat0 = value & 0x09
        return 0
    end
    if off == 0x05 then
        stat1 = value & 0x09
        return 0
    end
    if off == 0x06 then
        io.write(string.char(value))
        if value == 10 then
            io.flush()
            write_proof()
        end
        return 0
    end
    if off == 0x0E then
        rldr = (rldr & 0xFF00) | value
        return 0
    end
    if off == 0x0F then
        rldr = (rldr & 0x00FF) | (value * 256)
        return 0
    end
    if off == 0x10 then
        tcr = value
        if next_prt == nil and (value & 0x11) == 0x11 then
            next_prt = cycles + period()
        end
        return 0
    end
    return -1
end

function io_in(port, cycles)
    port = lo(port)
    if port == PORT_WORST then
        local b = worst_snap[worst_i] or 0
        worst_i = worst_i + 1
        if worst_i > 4 then
            worst_i = 1
        end
        return b & 255
    end
    if not frozen then
        catchup(cycles)
    end
    local off = ioff(port)
    if off == nil then
        return nil
    end
    if off == 0x38 or off == 0x39 or off == 0x3A or off == 0x3F then
        return nil
    end
    if off == 0x00 then
        return cntla0 & 255
    end
    if off == 0x01 then
        return cntla1 & 255
    end
    if off == 0x02 then
        return cntlb0 & 255
    end
    if off == 0x03 then
        return cntlb1 & 255
    end
    if off == 0x04 then
        return stat_byte(stat0, fifo0, latch0)
    end
    if off == 0x05 then
        return stat_byte(stat1, fifo1, latch1)
    end
    if off == 0x08 then
        return pop_byte(fifo0, 0)
    end
    if off == 0x09 then
        return pop_byte(fifo1, 1)
    end
    if off == 0x0C then
        return 0
    end
    if off == 0x0E then
        return rldr & 255
    end
    if off == 0x0F then
        return (rldr >> 8) & 255
    end
    if off == 0x10 then
        local v = tcr & 255
        if prt_pending then
            v = v | 0x40
        end
        prt_pending = false
        return v
    end
    return nil
end

function interrupt(cycles)
    if not frozen then
        catchup(cycles)
    end
    close_off(cycles)
    if suppress then
        suppress = false
        return false
    end
    if frozen then
        return false
    end
    if prt_pending and (tcr & 0x10) ~= 0 then
        prt_pending = false
        prt_delivered = prt_delivered + 1
        note_progress(cycles)
        open_off(cycles, false)
        return VEC_PRT0
    end
    if #fifo0 > 0 and (stat0 & 0x08) ~= 0 then
        open_off(cycles, false)
        return VEC_ASCI0
    end
    if #fifo1 > 0 and (stat1 & 0x08) ~= 0 then
        open_off(cycles, false)
        return VEC_ASCI1
    end
    return false
end
