-- tests/models/kernel-interrupt.lua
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
-- Host model for the kernel-interrupt entry proof.
-- z88dk-ticks -mz180 supplies the Z180 memory model (banks, in0/out0 MMU).
-- This script is the devices ticks does not time: PRT0 and both ASCI
-- ports, plus the one-shot plants the proof arms.
--
-- PRT reload 719 is (719+1)*20 = 14400 T-states, 2560 Hz at
-- PHI = 36.864 MHz, ten times the 256 Hz tick (reload 7199, 144000
-- T-states). A 115200 8N2 character is 3520 T-states. The receive
-- FIFO is 4 deep; a byte that finds it full sets OVRN.

local CHAR_T = 3520
local FIFO_MAX = 4

local VEC_PRT0 = 0xE4
local VEC_ASCI0 = 0xEE
local VEC_ASCI1 = 0xF0

local PORT_ARM_A = 0x10
local PORT_ARM_B = 0x11
local PORT_ARM_WAKE = 0x12
local PORT_STRESS = 0x13
local PORT_FIRE = 0x14
local PORT_ARM_PAIR = 0x15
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
local stress = false

local fifo0 = {}
local fifo1 = {}
local ovrn0 = 0
local ovrn1 = 0
local sent0 = 0
local sent1 = 0
local delivered0 = 0
local delivered1 = 0
local wake_seq = 0
local stress_seq0 = 0
local stress_seq1 = 0

local proof_path = os.getenv("MK_INTERRUPT_ENTRY_PROOF") or "./host-io.txt"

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
    local p = (rldr + 1) * 20
    if p < 20 then
        p = 20
    end
    return p
end

local function push_byte(fifo, byte, which)
    if which == 0 then
        sent0 = sent0 + 1
        if #fifo >= FIFO_MAX then
            ovrn0 = ovrn0 + 1
            return
        end
    else
        sent1 = sent1 + 1
        if #fifo >= FIFO_MAX then
            ovrn1 = ovrn1 + 1
            return
        end
    end
    fifo[#fifo + 1] = byte & 255
end

local function catchup(cycles)
    if not stress then
        return
    end
    local guard = 0
    while next0 ~= nil and cycles >= next0 and guard < 16 do
        stress_seq0 = (stress_seq0 + 1) & 255
        push_byte(fifo0, stress_seq0, 0)
        next0 = next0 + CHAR_T
        guard = guard + 1
    end
    if next0 ~= nil and cycles >= next0 then
        local skip = math.floor((cycles - next0) / CHAR_T) + 1
        ovrn0 = ovrn0 + skip
        sent0 = sent0 + skip
        next0 = next0 + skip * CHAR_T
    end
    guard = 0
    while next1 ~= nil and cycles >= next1 and guard < 16 do
        stress_seq1 = (stress_seq1 + 1) & 255
        push_byte(fifo1, stress_seq1, 1)
        next1 = next1 + CHAR_T
        guard = guard + 1
    end
    if next1 ~= nil and cycles >= next1 then
        local skip = math.floor((cycles - next1) / CHAR_T) + 1
        ovrn1 = ovrn1 + skip
        sent1 = sent1 + skip
        next1 = next1 + skip * CHAR_T
    end
    if next_prt ~= nil and cycles >= next_prt then
        prt_pending = true
        local p = period()
        local steps = math.floor((cycles - next_prt) / p) + 1
        prt_edges = prt_edges + steps
        next_prt = next_prt + steps * p
    end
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
    f:write(string.format("STRESS=%d\n", stress and 1 or 0))
    f:close()
end

local function stat_byte(ie, fifo, ovrn)
    local v = ie & 0x09
    v = v | 0x02
    if #fifo > 0 then
        v = v | 0x80
    end
    if ovrn ~= 0 then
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
    catchup(cycles)

    if port == 0x3F or port == 0xFF then
        icr = value
        return -1
    end

    if port == PORT_ARM_A then
        push_byte(fifo0, 0x5A, 0)
        push_byte(fifo1, 0xA5, 1)
        return 0
    end
    if port == PORT_ARM_B then
        push_byte(fifo0, 0x22, 0)
        return 0
    end
    if port == PORT_ARM_PAIR then
        -- Both ASCI sources pending while the PRT entry is still in
        -- the kernel. interrupt() returns one vector per poll, so the
        -- second source strikes at the kmode enable landing.
        push_byte(fifo0, 0x22, 0)
        push_byte(fifo1, 0x31, 1)
        return 0
    end
    if port == PORT_ARM_WAKE then
        wake_seq = (wake_seq + 1) & 255
        push_byte(fifo0, wake_seq, 0)
        return 0
    end
    if port == PORT_STRESS then
        stress = true
        local p = period()
        next_prt = cycles + p
        next0 = cycles + CHAR_T
        next1 = cycles + (CHAR_T / 2)
        return 0
    end
    if port == PORT_FIRE then
        prt_pending = true
        return 0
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
            ovrn0 = 0
        end
        return 0
    end
    if off == 0x01 then
        cntla1 = value
        if (value & 0x08) == 0 then
            ovrn1 = 0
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
        io.flush()
        if value == 10 then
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
        return 0
    end
    return -1
end

function io_in(port, cycles)
    port = lo(port)
    catchup(cycles)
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
        return stat_byte(stat0, fifo0, ovrn0)
    end
    if off == 0x05 then
        return stat_byte(stat1, fifo1, ovrn1)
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
    catchup(cycles)
    if prt_pending then
        prt_pending = false
        prt_delivered = prt_delivered + 1
        return VEC_PRT0
    end
    if #fifo0 > 0 and (stat0 & 0x08) ~= 0 then
        return VEC_ASCI0
    end
    if #fifo1 > 0 and (stat1 & 0x08) ~= 0 then
        return VEC_ASCI1
    end
    return false
end
