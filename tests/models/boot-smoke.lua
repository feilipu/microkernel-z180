-- tests/models/boot-smoke.lua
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
-- Host model for the boot-smoke image.
-- Ticks does not time PRT or ASCI. This script does.
-- PRT period is (RLDR+1) * 20 T-states, which is 144000 at reload 7199
-- and PHI = 36.864 MHz. ASCI loopback bytes arrive every 3520 T-states,
-- one character at 115200 8N2. A byte that finds a full 4-deep FIFO sets OVRN.

local CHAR_T = 3520

local IL = 0
local ICR = 0
local CNTLA = 0
local CNTLB = 0
local STAT_IE = 0
local TCR = 0
local RLDR = 0
local RCR = -1
local DCNTL = -1
local CMR = -1
local CCR = -1
local OMCR = -1
local ITC = -1
local CBAR = -1
local CBR = -1
local BBR = -1
local cbar_writes = 0
local bbr_writes = 0
local bbr_bad = 0
local cbar_bad = 0

local fifo = {}
local ovrn = 0
local led = {}
local tx_count = 0

local next_prt = nil
local flood_next = nil
local flood_sent = 0
local flood_left = 0
local armed = false
local lines = 0

local proof_path = os.getenv("MK_STARTUP_PROOF") or "./host-io.txt"

local function lo(port)
    return port & 255
end

local function note_mmu(port, value)
    if port == 0x3F or port == 0xFF then
        ICR = value
    elseif port == 0xFA or port == 0x3A then
        CBAR = value
        cbar_writes = cbar_writes + 1
        if value ~= 0xF0 then
            cbar_bad = cbar_bad + 1
        end
    elseif port == 0xF9 or port == 0x39 then
        BBR = value
        bbr_writes = bbr_writes + 1
        if value ~= 0x00 then
            bbr_bad = bbr_bad + 1
        end
    elseif port == 0xF8 or port == 0x38 then
        CBR = value
    end
end

local function write_proof()
    local led0 = led[1]
    local f = io.open(proof_path, "w")
    if f == nil then
        io.stderr:write("proof file open failed\n")
        return
    end
    f:write(string.format("ICR=%02X\n", ICR & 255))
    f:write(string.format("RCR=%02X\n", RCR & 255))
    f:write(string.format("ITC=%02X\n", ITC & 255))
    f:write(string.format("OMCR=%02X\n", OMCR & 255))
    f:write(string.format("DCNTL=%02X\n", DCNTL & 255))
    f:write(string.format("CMR=%02X\n", CMR & 255))
    f:write(string.format("CCR=%02X\n", CCR & 255))
    f:write(string.format("CBAR=%02X writes=%d bad=%d\n", CBAR & 255, cbar_writes, cbar_bad))
    f:write(string.format("CBR=%02X\n", CBR & 255))
    f:write(string.format("BBR=%02X writes=%d bad=%d\n", BBR & 255, bbr_writes, bbr_bad))
    f:write(string.format("IL=%02X\n", IL & 255))
    f:write(string.format("RLDR=%d\n", RLDR & 65535))
    f:write(string.format("TCR=%02X\n", TCR & 255))
    f:write(string.format("CNTLA=%02X\n", CNTLA & 255))
    f:write(string.format("CNTLB=%02X\n", CNTLB & 255))
    f:write(string.format("STAT_IE=%02X\n", STAT_IE & 255))
    f:write(string.format("LED_WRITES=%d\n", #led))
    if led0 ~= nil then
        f:write(string.format("LED0=%02X\n", led0 & 255))
    else
        f:write("LED0=none\n")
    end
    f:write(string.format("FLOOD_SENT=%d\n", flood_sent))
    f:write(string.format("HOST_OVRN=%d\n", ovrn))
    f:write(string.format("TX_BYTES=%d\n", tx_count))
    f:close()
end

function io_out(port, value, cycles)
    port = lo(port)
    value = value & 255
    note_mmu(port, value)

    if port == 0x3F or port == 0xFF or port == 0xFA or port == 0x3A
        or port == 0xF9 or port == 0x39 or port == 0xF8 or port == 0x38 then
        return -1
    end
    if port == 0xF6 then
        RCR = value
        return 0
    end
    if port == 0xF4 then
        ITC = value
        return 0
    end
    if port == 0xFE then
        OMCR = value
        return 0
    end
    if port == 0xF2 then
        DCNTL = value
        return 0
    end
    if port == 0xDE then
        CMR = value
        return 0
    end
    if port == 0xDF then
        CCR = value
        return 0
    end
    if port == 0xF3 then
        IL = value
        return 0
    end
    if port == 0xC0 then
        CNTLA = value
        if (value & 0x08) == 0 then
            ovrn = 0
        end
        return 0
    end
    if port == 0xC2 then
        CNTLB = value
        return 0
    end
    if port == 0xC4 then
        STAT_IE = value & 0x09
        return 0
    end
    if port == 0xC6 then
        tx_count = tx_count + 1
        io.write(string.char(value))
        io.flush()
        if value == 10 then
            lines = lines + 1
            if not armed then
                armed = true
                flood_sent = 0
                flood_left = 64
                flood_next = cycles + CHAR_T
            end
            if lines >= 2 then
                write_proof()
            end
        end
        return 0
    end
    if port == 0xCE then
        RLDR = (RLDR & 0xFF00) | value
        return 0
    end
    if port == 0xCF then
        RLDR = (RLDR & 0x00FF) | (value * 256)
        return 0
    end
    if port == 0xD0 then
        TCR = value
        if next_prt == nil and (value & 0x11) == 0x11 then
            local period = (RLDR + 1) * 20
            next_prt = cycles + period
        end
        return 0
    end
    if port == 0x0E then
        led[#led + 1] = value
        return 0
    end
    return -1
end

function io_in(port, cycles)
    port = lo(port)
    if port == 0xF3 then
        return IL & 255
    end
    if port == 0xC0 then
        return CNTLA & 255
    end
    if port == 0xC2 then
        return CNTLB & 255
    end
    if port == 0xC4 then
        local v = STAT_IE & 0x09
        v = v | 0x02
        if #fifo > 0 then
            v = v | 0x80
        end
        if ovrn ~= 0 then
            v = v | 0x40
        end
        return v
    end
    if port == 0xC8 then
        if #fifo == 0 then
            return 0
        end
        return table.remove(fifo, 1) & 255
    end
    if port == 0xD0 then
        return TCR & 255
    end
    if port == 0xCC or port == 0xCD then
        return 0
    end
    if port == 0xCE then
        return RLDR & 255
    end
    if port == 0xCF then
        return (RLDR >> 8) & 255
    end
    return nil
end

function interrupt(cycles)
    local period = (RLDR + 1) * 20
    if period < 20 then
        period = 20
    end
    local prt_due = next_prt ~= nil and cycles >= next_prt
    local asci_due = flood_next ~= nil and flood_left > 0 and cycles >= flood_next
    if prt_due then
        next_prt = next_prt + period
        return (IL & 0xE0) | 0x04
    end
    if asci_due then
        local b = flood_sent
        if #fifo >= 4 then
            ovrn = ovrn + 1
        else
            fifo[#fifo + 1] = b
        end
        flood_sent = flood_sent + 1
        flood_left = flood_left - 1
        flood_next = flood_next + CHAR_T
        return (IL & 0xE0) | 0x0E
    end
    return false
end
