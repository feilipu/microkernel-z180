-- tests/models/io-console.lua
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
-- Host model for the io-console blocking console.
-- z88dk-ticks -mz180 is the Z180 memory model. This script is PRT0,
-- both ASCI ports, and the lost-wakeup injection.
--
-- PRT reload 7199 is (7199+1)*20 = 144000 T-states. Both ports are
-- 115200 8N2 once CNTLB is 0x01 (3520 T). The stock ASCI1 init leaves
-- 9600 in CNTLB1; the image overwrites that before the timed phases.
-- Only one received byte is visible. The shipped ISR enables after the
-- RDR read, and z88dk-ticks accepts that interrupt before the next
-- instruction, so a second byte already in the lua FIFO nests the
-- nucleus. A byte that is due while one is still visible waits one
-- character time. A push into a full four-deep FIFO sets OVRN.
--
-- ticks polls interrupt() every -int cycles while IFF is on. PORT_WIN
-- plants one ASCI0 byte and the next poll returns that vector ahead of
-- PRT, so the block-window recheck sees the wake flag. PORT_HOLD covers
-- the EI / RETI pair only. A sticky "next poll" suppress would swallow
-- the interrupt that lands in the following syscall, because that
-- syscall's open window is shorter than the poll period.

local CHAR0_T = 3520
local FIFO_MAX = 4
local PRT_DIV = 20
local WAKE_GAP = 300000
local WAKE_N = 1000
local TYPED_N = 18
local FLOOD_N = 64
local TYPED = "Hello from ASCI0.\n"

local VEC_PRT0 = 0xE4
local VEC_ASCI0 = 0xEE
local VEC_ASCI1 = 0xF0

local PORT_OFF = 0x20
local PORT_HOLD = 0x21
local PORT_PHASE = 0x22
local PORT_STOP = 0x23
local PORT_LAT = 0x24
local PORT_WIN = 0x25
local PORT_ASLEEP = 0x26
local PORT_AWAKE = 0x27
local PORT_BANNER = 0x28

local PHASE_TYPED = 1
local PHASE_FLOOD = 2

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

local phase = 0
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
local win_seq = 0
local win_n = 0
local late_win = 0
local typed_i = 0
local flood_i = 0
local next_typed = nil
local next_flood = nil
local next1 = nil
local asleep = false
local force_asci = false

local lat_open = false
local lat_start = 0
local lat_max = 0
local lat_n = 0
local lat_snap = { 0, 0, 0, 0 }
local lat_i = 1

local echo_buf = {}
local banner_on = false
local frozen = false

local in_off = false
local off_at = 0
local worst = 0
local hold_until = -1
local HOLD_SHADOW = 64

local proof_path = os.getenv("MK_CONSOLE_IO_PROOF") or "./host-io.txt"
local echo_path = os.getenv("MK_CONSOLE_IO_ECHO") or "./echo.bin"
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

local function prt_period()
    local p = (rldr + 1) * PRT_DIV
    if p < PRT_DIV then
        p = PRT_DIV
    end
    return p
end

-- Stock divisors: PS selects /30 instead of /10, DR selects /64 instead
-- of /16. SS_DIV_2 with neither bit is 115200 8N2 (3520 T). Both bits is 9600.
local function char_period(cntlb)
    local t = CHAR0_T
    if (cntlb & 0x20) ~= 0 then
        t = t * 3
    end
    if (cntlb & 0x08) ~= 0 then
        t = t * 4
    end
    return t
end

local function push_fifo(fifo, value, which)
    if #fifo >= FIFO_MAX then
        if which == 0 then
            ovrn0 = ovrn0 + 1
            latch0 = true
        else
            ovrn1 = ovrn1 + 1
            latch1 = true
        end
        return false
    end
    fifo[#fifo + 1] = value & 255
    if which == 0 then
        sent0 = sent0 + 1
    else
        sent1 = sent1 + 1
    end
    return true
end

local function note_lat_start(cycles)
    if not asleep or lat_open then
        return
    end
    lat_open = true
    lat_start = cycles
end

local function service_tx(cycles)
    if phase >= PHASE_TYPED and next1 ~= nil and cycles >= next1 then
        local step = char_period(cntlb1)
        if #fifo1 == 0 then
            if push_fifo(fifo1, sent1 & 255, 1) then
                next1 = cycles + step
            else
                next1 = cycles + step
            end
        else
            -- Still visible. Pushing now would nest on the EI after RDR.
            next1 = cycles + step
        end
    end
    if phase == PHASE_TYPED and next_typed ~= nil and cycles >= next_typed and typed_i < TYPED_N then
        local b = TYPED:byte(typed_i + 1)
        if #fifo0 == 0 and push_fifo(fifo0, b, 0) then
            note_lat_start(cycles)
            typed_i = typed_i + 1
            next_typed = nil
        else
            next_typed = cycles + char_period(cntlb0)
        end
    end
    if phase == PHASE_FLOOD and next_flood ~= nil and cycles >= next_flood and flood_i < FLOOD_N then
        local step = char_period(cntlb0)
        if #fifo0 == 0 and (cntla0 & 0x10) == 0 and push_fifo(fifo0, flood_i & 255, 0) then
            note_lat_start(cycles)
            flood_i = flood_i + 1
            next_flood = cycles + step
        else
            next_flood = cycles + step
        end
    end
    if next_prt ~= nil and cycles >= next_prt then
        local p = prt_period()
        local n = (cycles - next_prt) // p + 1
        if n > 4 then
            n = 4
        end
        prt_edges = prt_edges + n
        prt_pending = true
        next_prt = next_prt + n * p
    end
end

local function open_off(cycles)
    if in_off then
        return
    end
    in_off = true
    off_at = cycles
end

local function close_off(cycles)
    if not in_off then
        return
    end
    local dt = cycles - off_at
    if dt > worst then
        worst = dt
    end
    in_off = false
end

local function snap_lat()
    local w = lat_max
    if w < 0 then
        w = 0
    end
    lat_snap[1] = w & 255
    lat_snap[2] = (w >> 8) & 255
    lat_snap[3] = (w >> 16) & 255
    lat_snap[4] = (w >> 24) & 255
    lat_i = 1
end

local function note_progress(cycles)
    local f = io.open(progress_path, "w")
    if f == nil then
        return
    end
    f:write(string.format(
        "phase=%d cycles=%d win=%d late=%d typed=%d flood=%d ovrn0=%d ovrn1=%d lat=%d prt=%d\n",
        phase, cycles, win_n, late_win, typed_i, flood_i, ovrn0, ovrn1, lat_max, prt_delivered))
    f:close()
end

local function write_echo()
    local f = io.open(echo_path, "wb")
    if f == nil then
        return
    end
    f:write(table.concat(echo_buf))
    f:close()
end

local function write_proof()
    local f = io.open(proof_path, "w")
    if f == nil then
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
    f:write(string.format("WIN=%d\n", win_n))
    f:write(string.format("LATE_WIN=%d\n", late_win))
    f:write(string.format("TYPED=%d\n", typed_i))
    f:write(string.format("FLOOD=%d\n", flood_i))
    f:write(string.format("LAT=%d\n", lat_max))
    f:write(string.format("LAT_N=%d\n", lat_n))
    f:write(string.format("ECHO=%d\n", #echo_buf))
    f:write(string.format("PHASE=%d\n", phase))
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
            service_tx(cycles)
            close_off(cycles)
            frozen = true
            snap_lat()
            write_echo()
            write_proof()
        end
        return 0
    end

    if not frozen then
        service_tx(cycles)
    end

    if port == PORT_OFF then
        open_off(cycles, true)
        return 0
    end
    if port == PORT_HOLD then
        hold_until = cycles + HOLD_SHADOW
        return 0
    end
    if port == PORT_PHASE then
        phase = value
        if value == PHASE_TYPED and next1 == nil then
            next1 = cycles + char_period(cntlb1)
        end
        if value == PHASE_FLOOD and next_flood == nil then
            next_flood = cycles + char_period(cntlb0)
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_WIN then
        if win_n < WAKE_N then
            push_fifo(fifo0, win_seq & 255, 0)
            win_seq = win_seq + 1
            win_n = win_n + 1
            force_asci = true
            if (win_n % 100) == 0 then
                note_progress(cycles)
            end
        end
        return 0
    end
    if port == PORT_ASLEEP then
        asleep = true
        if phase == 0 then
            late_win = late_win + 1
            note_progress(cycles)
        end
        if phase == PHASE_TYPED and typed_i < TYPED_N and next_typed == nil then
            next_typed = cycles + WAKE_GAP
        end
        return 0
    end
    if port == PORT_AWAKE then
        if lat_open then
            local dt = cycles - lat_start
            if dt > lat_max then
                lat_max = dt
            end
            lat_n = lat_n + 1
            lat_open = false
        end
        asleep = false
        snap_lat()
        return 0
    end
    if port == PORT_BANNER then
        banner_on = true
        write_echo()
        write_proof()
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
        local ch = string.char(value)
        if banner_on or frozen then
            io.write(ch)
            if value == 10 then
                io.flush()
            end
        else
            echo_buf[#echo_buf + 1] = ch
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
            next_prt = cycles + prt_period()
        end
        return 0
    end
    return -1
end

function io_in(port, cycles)
    port = lo(port)
    if port == PORT_LAT then
        local b = lat_snap[lat_i] or 0
        lat_i = lat_i + 1
        if lat_i > 4 then
            lat_i = 1
        end
        return b & 255
    end
    if not frozen then
        service_tx(cycles)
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
        service_tx(cycles)
    end
    close_off(cycles)
    if cycles <= hold_until then
        return false
    end
    if frozen then
        return false
    end
    if force_asci and #fifo0 > 0 and (stat0 & 0x08) ~= 0 then
        force_asci = false
        open_off(cycles)
        return VEC_ASCI0
    end
    if prt_pending and (tcr & 0x10) ~= 0 then
        prt_pending = false
        prt_delivered = prt_delivered + 1
        if (prt_delivered % 4096) == 0 then
            note_progress(cycles)
        end
        open_off(cycles)
        return VEC_PRT0
    end
    if #fifo0 > 0 and (stat0 & 0x08) ~= 0 then
        open_off(cycles)
        return VEC_ASCI0
    end
    if #fifo1 > 0 and (stat1 & 0x08) ~= 0 then
        open_off(cycles)
        return VEC_ASCI1
    end
    return false
end
