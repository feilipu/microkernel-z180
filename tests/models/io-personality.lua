-- tests/models/io-personality.lua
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
-- Host model for the io-personality CP/M console.
--
-- This model owns DMA0. Do not return -1 for those registers.
-- z88dk-ticks does not move bytes for Z180 DMA, and a lua memory hook
-- replaces the built-in MMU. This script owns the 1 MB, the MMU, PRT0,
-- both ASCI ports, and DMA0. Cycle-steal (DMODE bit MMOD clear) copies
-- a few bytes per interrupt poll so the serial ISR still runs. Burst
-- (MMOD set) finishes the copy in the DSTAT write and charges FIFO
-- overruns for the time the CPU would have been stopped.

local CHAR0_T = 3520
local FIFO_MAX = 4
local PRT_DIV = 20
local DMA_BURST = 4
local LINE = "Hi\r"

local VEC_PRT0 = 0xE4
local VEC_ASCI0 = 0xEE
local VEC_ASCI1 = 0xF0

local PORT_OFF = 0x20
local PORT_HOLD = 0x21
local PORT_PHASE = 0x22
local PORT_STOP = 0x23
local PORT_WIN = 0x25
local PORT_ASLEEP = 0x26
local PORT_AWAKE = 0x27
local PORT_BANNER = 0x28
local PORT_ONE = 0x29
local PORT_WBOOT = 0x2A

local PHASE_FLOOD = 2
local PHASE_LINE = 3

local OFF_CBR = 0x38
local OFF_BBR = 0x39
local OFF_CBAR = 0x3A
local OFF_ICR = 0x3F
local OFF_SAR0L = 0x20
local OFF_SAR0H = 0x21
local OFF_SAR0B = 0x22
local OFF_DAR0L = 0x23
local OFF_DAR0H = 0x24
local OFF_DAR0B = 0x25
local OFF_BCR0L = 0x26
local OFF_BCR0H = 0x27
local OFF_DSTAT = 0x30
local OFF_DMODE = 0x31

local icr = 0
local cbar = 0xF0
local cbr = 0
local bbr = 0
local sealed = false

local mem = {}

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
local delivered0 = 0
local delivered1 = 0
local flood_i = 0
local line_i = 0
local next_flood = nil
local next_line = nil
local force_asci = false
local prefer0 = true

local sar_l, sar_h, sar_b = 0, 0, 0
local dar_l, dar_h, dar_b = 0, 0, 0
local bcr_l, bcr_h = 0, 0
local sar, dar, bcr = 0, 0, 0
local dstat = 0
local dmode = 0
local dma_on = false
local dma_runs = 0
local dma_bytes = 0
local dmode_bad = 0

local echo_buf = {}
local banner_on = false
local frozen = false
local wboot_armed = 0
local itc = 0

local proof_path = os.getenv("MK_CPM_PERSONALITY_PROOF") or "./host-io.txt"
local echo_path = os.getenv("MK_CPM_PERSONALITY_ECHO") or "./echo.bin"
local progress_path = (proof_path:match("^(.*)/") or ".") .. "/progress.txt"

local function lo(port)
    return port & 255
end

local function ioff(port)
    port = lo(port)
    if port == 0x3F then
        return OFF_ICR
    end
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

local function translate(logical)
    logical = logical & 0xFFFF
    local page = logical >> 12
    local ba = cbar & 0x0F
    local ca = (cbar >> 4) & 0x0F
    local base = 0
    if page < ba then
        base = 0
    elseif page < ca then
        base = bbr
    else
        base = cbr
    end
    return (((base + page) & 0xFF) << 12) | (logical & 0x0FFF)
end

local function mem_byte(phys)
    return mem[phys & 0xFFFFF] or 0
end

local function seal()
    if os.getenv("MK_SEAL") ~= "1" then
        return
    end
    if sealed then
        return
    end
    sealed = true
    for i = 0, 65535 do
        mem[0xF0000 + i] = mem[i] or 0
    end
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
    return true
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

local function sync_dma_regs()
    sar_l = sar & 255
    sar_h = (sar >> 8) & 255
    sar_b = (sar >> 16) & 15
    dar_l = dar & 255
    dar_h = (dar >> 8) & 255
    dar_b = (dar >> 16) & 15
    bcr_l = bcr & 255
    bcr_h = (bcr >> 8) & 255
end

local function dma_byte()
    if bcr <= 0 then
        return false
    end
    mem[dar] = mem_byte(sar)
    sar = (sar + 1) & 0xFFFFF
    dar = (dar + 1) & 0xFFFFF
    bcr = bcr - 1
    dma_bytes = dma_bytes + 1
    return true
end

local function dma_finish()
    dma_on = false
    dstat = dstat & (~0x40)
    sync_dma_regs()
end

local function dma_step(n)
    if not dma_on then
        return
    end
    for _ = 1, n do
        if not dma_byte() then
            break
        end
    end
    if bcr <= 0 then
        dma_finish()
    else
        sync_dma_regs()
    end
end

local function note_progress(cycles)
    local f = io.open(progress_path, "w")
    if f == nil then
        return
    end
    f:write(string.format(
        "phase=%d cycles=%d line=%d flood=%d dma_on=%s runs=%d bytes=%d ovrn0=%d ovrn1=%d\n",
        phase, cycles, line_i, flood_i, tostring(dma_on), dma_runs, dma_bytes, ovrn0, ovrn1))
    f:close()
end

local function service_tx(cycles)
    if next_line ~= nil and cycles >= next_line then
        local b = LINE:byte(line_i + 1)
        if b ~= nil and push_fifo(fifo0, b, 0) then
            line_i = line_i + 1
            next_line = nil
        end
    end
    if phase == PHASE_FLOOD and dma_on and next_flood ~= nil and cycles >= next_flood then
        local n = (cycles - next_flood) // CHAR0_T + 1
        if n > 4 then
            n = 4
        end
        for _ = 1, n do
            push_fifo(fifo0, flood_i & 255, 0)
            push_fifo(fifo1, flood_i & 255, 1)
            flood_i = flood_i + 1
        end
        next_flood = next_flood + n * CHAR0_T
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

local function burst_overrun(nbytes)
    local chars = (nbytes * 6) // CHAR0_T
    for i = 1, chars do
        push_fifo(fifo0, i & 255, 0)
        push_fifo(fifo1, i & 255, 1)
        flood_i = flood_i + 1
    end
end

local function dma_start(cycles)
    sar = ((sar_b & 15) << 16) | (sar_h << 8) | sar_l
    dar = ((dar_b & 15) << 16) | (dar_h << 8) | dar_l
    bcr = (bcr_h << 8) | bcr_l
    if bcr == 0 then
        bcr = 65536
    end
    dma_runs = dma_runs + 1
    if dmode ~= 0 then
        dmode_bad = dmode_bad + 1
    end
    local nbytes = bcr
    if (dmode & 0x02) ~= 0 then
        while dma_byte() do
        end
        dma_finish()
        if phase == PHASE_FLOOD then
            burst_overrun(nbytes)
        end
        note_progress(cycles)
        return
    end
    dma_on = true
    dstat = dstat | 0x40
    if phase == PHASE_FLOOD and next_flood == nil then
        next_flood = cycles
    end
    note_progress(cycles)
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
    f:write(string.format("FLOOD=%d\n", flood_i))
    f:write(string.format("LINE=%d\n", line_i))
    f:write(string.format("DMA_RUNS=%d\n", dma_runs))
    f:write(string.format("DMA_BYTES=%d\n", dma_bytes))
    f:write(string.format("DMODE=%d\n", dmode & 255))
    f:write(string.format("DMODE_BAD=%d\n", dmode_bad))
    f:write(string.format("PHASE=%d\n", phase))
    f:write(string.format("ECHO=%d\n", #echo_buf))
    f:write(string.format("PRT_DELIVERED=%d\n", prt_delivered))
    f:write(string.format("WBOOT_ARMED=%d\n", wboot_armed))
    f:close()
end

local function asci_vector()
    local r0 = #fifo0 > 0 and (stat0 & 0x08) ~= 0
    local r1 = #fifo1 > 0 and (stat1 & 0x08) ~= 0
    if force_asci and r0 then
        force_asci = false
        prefer0 = false
        return VEC_ASCI0
    end
    if r0 and (not r1 or prefer0) then
        prefer0 = false
        return VEC_ASCI0
    end
    if r1 then
        prefer0 = true
        return VEC_ASCI1
    end
    if r0 then
        return VEC_ASCI0
    end
    return nil
end

function memory_read(addr, typ, cycles)
    if typ == ticks.MEM_TYPE_PHYSICAL then
        return mem_byte(addr)
    end
    return mem_byte(translate(addr))
end

function memory_write(addr, value, typ, cycles)
    value = value & 255
    if typ == ticks.MEM_TYPE_INST or typ == ticks.MEM_TYPE_PHYSICAL then
        mem[addr & 0xFFFFF] = value
        return 0
    end
    mem[translate(addr)] = value
    return 0
end

function io_out(port, value, cycles)
    port = lo(port)
    value = value & 255
    if port == PORT_STOP then
        if not frozen then
            service_tx(cycles)
            frozen = true
            write_echo()
            write_proof()
        end
        return 0
    end
    if not frozen then
        service_tx(cycles)
    end
    if port == PORT_OFF or port == PORT_HOLD or port == PORT_AWAKE or port == PORT_WIN then
        return 0
    end
    if port == PORT_PHASE then
        phase = value
        if value == PHASE_LINE then
            line_i = 0
            next_line = nil
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_ASLEEP then
        if phase == PHASE_LINE and line_i < #LINE and next_line == nil then
            next_line = cycles + 2000
        end
        return 0
    end
    if port == PORT_BANNER then
        banner_on = value ~= 0
        return 0
    end
    if port == PORT_ONE then
        push_fifo(fifo0, value, 0)
        force_asci = true
        return 0
    end
    if port == PORT_WBOOT then
        -- Held until IFF is on. The first sample after wboot's EI
        -- must take kernel mode; the window itself stays masked.
        prt_pending = true
        wboot_armed = 1
        return 0
    end

    local off = ioff(port)
    if off == nil then
        return 0
    end
    if off == OFF_ICR then
        icr = value
        return 0
    end
    if off == OFF_CBAR then
        cbar = value
        return 0
    end
    if off == OFF_BBR then
        bbr = value
        return 0
    end
    if off == OFF_CBR then
        cbr = value
        if value == 0xF0 then
            seal()
        end
        return 0
    end
    if off == OFF_SAR0L then sar_l = value; return 0 end
    if off == OFF_SAR0H then sar_h = value; return 0 end
    if off == OFF_SAR0B then sar_b = value; return 0 end
    if off == OFF_DAR0L then dar_l = value; return 0 end
    if off == OFF_DAR0H then dar_h = value; return 0 end
    if off == OFF_DAR0B then dar_b = value; return 0 end
    if off == OFF_BCR0L then bcr_l = value; return 0 end
    if off == OFF_BCR0H then bcr_h = value; return 0 end
    if off == OFF_DMODE then
        dmode = value
        return 0
    end
    if off == OFF_DSTAT then
        dstat = value
        if (value & 0x40) ~= 0 then
            dma_start(cycles)
        else
            dma_on = false
        end
        return 0
    end
    if off == 0x00 then
        cntla0 = value
        if (value & 0x08) == 0 then latch0 = false end
        return 0
    end
    if off == 0x01 then
        cntla1 = value
        if (value & 0x08) == 0 then latch1 = false end
        return 0
    end
    if off == 0x02 then cntlb0 = value; return 0 end
    if off == 0x03 then cntlb1 = value; return 0 end
    if off == 0x04 then stat0 = value & 0x09; return 0 end
    if off == 0x05 then stat1 = value & 0x09; return 0 end
    if off == 0x06 then
        local ch = string.char(value)
        if banner_on or frozen then
            io.write(ch)
            if value == 10 then io.flush() end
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
    if off == 0x34 then
        itc = value
        return 0
    end
    return 0
end

function io_in(port, cycles)
    port = lo(port)
    if not frozen then
        service_tx(cycles)
    end
    local off = ioff(port)
    if off == nil then
        return 0
    end
    if off == OFF_ICR then return icr & 255 end
    if off == OFF_CBAR then return cbar & 255 end
    if off == OFF_BBR then return bbr & 255 end
    if off == OFF_CBR then return cbr & 255 end
    if off == OFF_SAR0L then return sar_l end
    if off == OFF_SAR0H then return sar_h end
    if off == OFF_SAR0B then return sar_b end
    if off == OFF_DAR0L then return dar_l end
    if off == OFF_DAR0H then return dar_h end
    if off == OFF_DAR0B then return dar_b end
    if off == OFF_BCR0L then return bcr_l end
    if off == OFF_BCR0H then return bcr_h end
    if off == OFF_DSTAT then return dstat & 255 end
    if off == OFF_DMODE then return dmode & 255 end
    if off == 0x00 then return cntla0 & 255 end
    if off == 0x01 then return cntla1 & 255 end
    if off == 0x02 then return cntlb0 & 255 end
    if off == 0x03 then return cntlb1 & 255 end
    if off == 0x04 then return stat_byte(stat0, fifo0, latch0) end
    if off == 0x05 then return stat_byte(stat1, fifo1, latch1) end
    if off == 0x08 then return pop_byte(fifo0, 0) end
    if off == 0x09 then return pop_byte(fifo1, 1) end
    if off == 0x0C then return 0 end
    if off == 0x0E then return rldr & 255 end
    if off == 0x0F then return (rldr >> 8) & 255 end
    if off == 0x10 then
        local v = tcr & 255
        if prt_pending then
            v = v | 0x40
        end
        prt_pending = false
        return v
    end
    if off == 0x34 then
        return itc & 255
    end
    return 0
end

function interrupt(cycles)
    if frozen then
        return false
    end
    service_tx(cycles)
    dma_step(DMA_BURST)
    local vec = asci_vector()
    if vec ~= nil then
        return vec
    end
    if prt_pending and (tcr & 0x10) ~= 0 then
        prt_pending = false
        prt_delivered = prt_delivered + 1
        return VEC_PRT0
    end
    return false
end
