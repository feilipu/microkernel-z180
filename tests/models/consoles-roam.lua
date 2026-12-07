-- tests/models/consoles-roam.lua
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
-- Host model for the consoles-roam proof.
--
-- This model owns DMA0. Do not return -1 for those registers.
-- z88dk-ticks does not move bytes for Z180 DMA, and a lua memory hook
-- replaces the built-in MMU. This script owns the 1 MB, the MMU, PRT0,
-- both ASCI ports, DMA0, and the FAT16 RAM disk. Cycle-steal (DMODE
-- bit MMOD clear) copies a few bytes per interrupt poll. Writes land
-- in a sparse overlay on the immutable image.
--
-- ASCI0 starts on bank 1. After four 'A' bytes, inject Ctrl-^ '2'.
-- After that bank has kept running and four 'B' bytes have left the
-- UART, inject Ctrl-^ '1'. After the console is back, inject
-- Ctrl-^ 'S' to drop to the shell bank, drive its line editor, start
-- a guest on bank 5, attach to it, roam back, and end through the
-- shell. Snapshots are taken in the PORT_EVT handler, which runs
-- before the guest flushes saved output.

local CHAR0_T = 3520
local FIFO_MAX = 4
local PRT_DIV = 20
local DMA_BURST = 4

-- Vectors are IL plus the Z180 offset. IL starts at 0 so a resume
-- that forgets to rewrite it cannot hit the handlers by accident.
local IL_PRT = 4
local IL_ASCI0 = 0x0E
local IL_ASCI1 = 0x10

local PORT_OFF = 0x20
local PORT_HOLD = 0x21
local PORT_PHASE = 0x22
local PORT_STOP = 0x23
local PORT_WAIT = 0x24
local PORT_AS = 0x25
local PORT_BS = 0x26
local PORT_EVT = 0x27
local PORT_BANNER = 0x28
local PORT_DISK_E = 0x30
local PORT_DISK_D = 0x31
local PORT_DISK_C = 0x32
local PORT_DISK_B = 0x33
local PORT_DISK_L = 0x34
local PORT_DISK_H = 0x35
local PORT_DISK_CMD = 0x36
local PORT_MARK = 0x37

local PHASE_FLOOD = 2
local PHASE_COM = 6
local INJECT_PERIODS = 30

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
local OFF_CNTR = 0x0A
local OFF_TRDR = 0x0B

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
local il_reg = 0
local itc = 0
local tdre0_until = 0
local tdre1_until = 0
local asci_turn = 0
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
local next_flood = nil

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

local cntr = 0
local trdr = 0

local disk_e, disk_d, disk_c, disk_b = 0, 0, 0, 0
local disk_l, disk_h = 0, 0
local disk_status = 1
local disk_reads = 0
local disk_writes = 0
local disk_overlay = {}

local wait_mask = 0
local both_at = nil
local injected = false
local com_injected = false
local tx0 = {}
local tx1 = {}
local max_cycles = 0

local stage = 0
local quiesce_at = 0
local quiesce_n = 0
local last_as = 0
local last_bs = 0
local mark_value = 0
local snap_away_as = nil
local snap_away_tx = nil
local snap_back_as = nil
local snap_back_tx = nil
local evt_away = nil
local evt_back = nil
-- Flush-inject probe. MK_ROAM_FLUSH_INJECT=1 sends the Ctrl-^ S pair
-- after the reattach flush has emitted its first byte, to exercise the
-- pair machine during the flush instead of after it quiesces.
local flush_inject = os.getenv("MK_ROAM_FLUSH_INJECT") == "1"
local flush_injected = false
local back_tx0 = nil
local relog_bank = nil
local evts = {}
local tx_mark = 0
local shell_seen = 0
local started_bank = 0
local g_base = nil
local g_ready = 0

local mark_cycle = {}
local mark_delivered = {}

local banner_on = false
local frozen = false
local last_pc = 0

local proof_path = os.getenv("MK_ROAM_PROOF") or "./host-io.txt"
local fat_path = os.getenv("MK_ROAM_FAT") or "./fat16.bin"
local progress_path = (proof_path:match("^(.*)/") or ".") .. "/progress.txt"

local fat_file = io.open(fat_path, "rb")
if fat_file == nil then
    error("missing FAT image " .. fat_path)
end
local fat = fat_file:read("*a")
fat_file:close()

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

local function fat_byte(lba, i)
    local off = lba * 512 + i
    local over = disk_overlay[off]
    if over ~= nil then
        return over
    end
    if off < 0 or off >= #fat then
        return nil
    end
    return fat:byte(off + 1)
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

local function tdre_ready(which, cycles)
    if which == 0 then
        return cycles >= tdre0_until
    end
    return cycles >= tdre1_until
end

local function arm_tdre(which, cycles)
    local until_c = cycles + CHAR0_T
    if which == 0 then
        tdre0_until = until_c
    else
        tdre1_until = until_c
    end
end

-- TDRE stays clear for one character time after a TDR write. The
-- driver then queues and sets TIE, and the TX interrupt drains it.
local function stat_byte(ie, fifo, latch, which, cycles)
    local v = ie & 0x09
    if tdre_ready(which, cycles) then
        v = v | 0x02
    end
    if #fifo > 0 then
        v = v | 0x80
    end
    if latch then
        v = v | 0x40
    end
    return v
end

local function capture_tx(buf, value)
    buf[#buf + 1] = value & 255
end

local function longest_run(buf, byte)
    local best, cur = 0, 0
    for i = 1, #buf do
        if buf[i] == byte then
            cur = cur + 1
            if cur > best then
                best = cur
            end
        else
            cur = 0
        end
    end
    return best
end

local function count_byte(buf, byte)
    local n = 0
    for i = 1, #buf do
        if buf[i] == byte then
            n = n + 1
        end
    end
    return n
end

local function inject_pair(a, b)
    if #fifo0 ~= 0 then
        return false
    end
    push_fifo(fifo0, a, 0)
    push_fifo(fifo0, b, 0)
    return true
end

local function has_bytes(buf, a, b, c)
    for i = 1, #buf - 2 do
        if buf[i] == a and buf[i + 1] == b and buf[i + 2] == c then
            return 1
        end
    end
    return 0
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
        "phase=%d cycles=%d flood=%d del0=%d dma_on=%s runs=%d bytes=%d ovrn0=%d prt=%d reads=%d writes=%d wait=%d inj=%s pc=%04X bbr=%02X stage=%d tx0=%d evts=%s lastA=%d lastB=%d\n",
        phase, cycles, flood_i, delivered0, tostring(dma_on), dma_runs, dma_bytes, ovrn0, prt_delivered, disk_reads, disk_writes, wait_mask, tostring(injected), last_pc, bbr, stage, #tx0, table.concat(evts, ","), last_as, last_bs))
    f:close()
end

local function service_tx(cycles)
    -- ASCI0 only. Bit 4 of CNTLA0 is /RTS high: the sender stops.
    if phase == PHASE_FLOOD and (cntla0 & 0x10) == 0 and next_flood ~= nil and cycles >= next_flood then
        local n = (cycles - next_flood) // CHAR0_T + 1
        if n > 4 then
            n = 4
        end
        for _ = 1, n do
            push_fifo(fifo0, flood_i & 255, 0)
            flood_i = flood_i + 1
        end
        next_flood = next_flood + n * CHAR0_T
    end
    -- Ctrl-^ is 0x1E. Digits select a bank, S drops to the shell.
    -- The shell is line-driven: the model queues a line after its
    -- prompt appears, then waits for the reply further down tx0.
    local function tx_has(pat, from)
        local s = {}
        for i = 1, #tx0 do
            s[i] = string.char(tx0[i])
        end
        local body = table.concat(s)
        local at = string.find(body, pat, from or 1, true)
        return at
    end
    if stage == 0 and count_byte(tx0, 0x41) >= 4 and inject_pair(0x1E, string.byte("2")) then
        stage = 1
        injected = true
        note_progress(cycles)
    elseif stage == 1 and evt_away == 2 and count_byte(tx0, 0x42) >= 16
        and snap_away_as ~= nil and last_as >= snap_away_as + 4
        and inject_pair(0x1E, string.byte("1")) then
        stage = 2
        note_progress(cycles)
    elseif stage == 2 and evt_back == 1 and #fifo0 == 0 then
        if flush_inject and not flush_injected and back_tx0 ~= nil
            and #tx0 > back_tx0 then
            -- Inject onto the reattach flush: it has emitted a byte and
            -- has not quiesced. A lost pair fails the ROAM> stage below.
            if inject_pair(0x1E, string.byte("S")) then
                flush_injected = true
                stage = 3
                tx_mark = #tx0
                note_progress(cycles)
            end
        -- Wait for the reattach flush to drain before roaming on: an
        -- inject into a flushing console can lose the lead-in pair.
        elseif #tx0 ~= quiesce_n then
            quiesce_n = #tx0
            quiesce_at = cycles
        elseif cycles - quiesce_at > 200000 then
            if inject_pair(0x1E, string.byte("S")) then
                stage = 3
                tx_mark = #tx0
                note_progress(cycles)
            end
        end

    elseif stage == 3 and #fifo0 == 0 and tx_has("ROAM> ", tx_mark) then
        -- The shell auto-starts a guest on attach; no line to type.
        shell_seen = 1
        stage = 4
        tx_mark = #tx0
        note_progress(cycles)
    elseif stage == 4 and #fifo0 == 0 then
        local at = tx_has("START 5", tx_mark)
        if at ~= nil then
            started_bank = 5
            tx_mark = #tx0
            if inject_pair(0x1E, string.byte("5")) then
                stage = 5
                g_base = count_byte(tx0, 0x47)
                note_progress(cycles)
            end
        end
    elseif stage == 5 and g_base ~= nil and count_byte(tx0, 0x47) >= g_base + 8 then
        g_ready = 1
        stage = 6
        note_progress(cycles)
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
    if (dmode & 0x02) ~= 0 then
        while dma_byte() do
        end
        dma_finish()
        note_progress(cycles)
        return
    end
    dma_on = true
    dstat = dstat | 0x40
    note_progress(cycles)
end

local function disk_read()
    local lba = disk_e + disk_d * 256 + disk_c * 65536 + disk_b * 16777216
    local buf = disk_l + disk_h * 256
    for i = 0, 511 do
        local b = fat_byte(lba, i)
        if b == nil then
            disk_status = 1
            return
        end
        mem[translate((buf + i) & 0xFFFF)] = b
    end
    disk_status = 0
    disk_reads = disk_reads + 1
end

local function disk_write()
    local lba = disk_e + disk_d * 256 + disk_c * 65536 + disk_b * 16777216
    local buf = disk_l + disk_h * 256
    if lba < 0 or (lba + 1) * 512 > #fat then
        disk_status = 1
        return
    end
    for i = 0, 511 do
        disk_overlay[lba * 512 + i] = mem_byte(translate((buf + i) & 0xFFFF))
    end
    disk_status = 0
    disk_writes = disk_writes + 1
end

local function note_cycles(cycles)
    if cycles > max_cycles then
        max_cycles = cycles
    end
end

local function write_proof()
    local wait_cycles = -1
    if mark_cycle[1] ~= nil and mark_cycle[2] ~= nil then
        wait_cycles = mark_cycle[2] - mark_cycle[1]
    end
    local read_bytes = -1
    if mark_delivered[3] ~= nil and mark_delivered[4] ~= nil then
        read_bytes = mark_delivered[4] - mark_delivered[3]
    end
    local f = io.open(proof_path, "w")
    if f == nil then
        return
    end
    f:write(string.format("RLDR=%d\n", rldr & 65535))
    f:write(string.format("TCR=%02X\n", tcr & 255))
    f:write(string.format("CNTLA0=%02X\n", cntla0 & 255))
    f:write(string.format("CNTLB0=%02X\n", cntlb0 & 255))
    f:write(string.format("CNTLB1=%02X\n", cntlb1 & 255))
    f:write(string.format("TX0_A=%d\n", longest_run(tx0, 0x41)))
    f:write(string.format("TX1_A=%d\n", longest_run(tx1, 0x41)))
    f:write(string.format("TX0_COM=%d\n", has_bytes(tx0, 0x43, 0x4F, 0x4D)))
    f:write(string.format("TX1_COM=%d\n", has_bytes(tx1, 0x43, 0x4F, 0x4D)))
    f:write(string.format("TX0_N=%d\n", #tx0))
    f:write(string.format("TX1_N=%d\n", #tx1))
    f:write(string.format("MAX_CYCLES=%d\n", max_cycles))
    f:write(string.format("DELIVERED0=%d\n", delivered0))
    local dir = proof_path:match("^(.*)/") or "."
    local function write_tx(name, buf)
        local out = io.open(dir .. "/" .. name, "wb")
        if out == nil then
            return
        end
        local parts = {}
        for i = 1, #buf do
            parts[i] = string.char(buf[i])
        end
        out:write(table.concat(parts))
        out:close()
    end
    write_tx("tx0.bin", tx0)
    write_tx("tx1.bin", tx1)
    f:write(string.format("HOST_OVRN0=%d\n", ovrn0))
    f:write(string.format("HOST_OVRN1=%d\n", ovrn1))
    f:write(string.format("FLOOD=%d\n", flood_i))
    f:write(string.format("DMA_RUNS=%d\n", dma_runs))
    f:write(string.format("DMA_BYTES=%d\n", dma_bytes))
    f:write(string.format("DMODE=%d\n", dmode & 255))
    f:write(string.format("DMODE_BAD=%d\n", dmode_bad))
    f:write(string.format("PHASE=%d\n", phase))
    f:write(string.format("PRT_DELIVERED=%d\n", prt_delivered))
    f:write(string.format("PRT_EDGES=%d\n", prt_edges))
    f:write(string.format("WAIT_CYCLES=%d\n", wait_cycles))
    f:write(string.format("READ_BYTES=%d\n", read_bytes))
    f:write(string.format("DISK_READS=%d\n", disk_reads))
    f:write(string.format("DISK_WRITES=%d\n", disk_writes))
    f:write(string.format("INJECTED=%d\n", injected and 1 or 0))
    f:write(string.format("FLUSH_INJECT=%d\n", flush_injected and 1 or 0))
    f:write(string.format("WAIT_MASK=%d\n", wait_mask))
    local mark_last = -1
    for _, cyc in pairs(mark_cycle) do
        if cyc > mark_last then
            mark_last = cyc
        end
    end
    f:write(string.format("MARK_LAST=%d\n", mark_last))
    f:write(string.format("RTS=%d\n", ((cntla0 & 0x10) ~= 0) and 1 or 0))
    local function n_or(v)
        if v == nil then
            return -1
        end
        return v
    end
    f:write(string.format("SNAP_AWAY_AS=%d\n", n_or(snap_away_as)))
    f:write(string.format("SNAP_AWAY_TX=%d\n", n_or(snap_away_tx)))
    f:write(string.format("SNAP_BACK_AS=%d\n", n_or(snap_back_as)))
    f:write(string.format("SNAP_BACK_TX=%d\n", n_or(snap_back_tx)))
    f:write(string.format("EVT_AWAY=%d\n", n_or(evt_away)))
    f:write(string.format("EVT_BACK=%d\n", n_or(evt_back)))
    f:write(string.format("RELOG_BANK=%d\n", n_or(relog_bank)))
    f:write(string.format("SHELL=%d\n", shell_seen))
    f:write(string.format("STARTED=%d\n", started_bank))
    f:write(string.format("G_READY=%d\n", g_ready))
    f:write(string.format("G_COUNT=%d\n", count_byte(tx0, 0x47)))
    local evs = {}
    for i = 1, #evts do
        evs[i] = tostring(evts[i])
    end
    f:write(string.format("EVTS=%s\n", table.concat(evs, ",")))
    f:write(string.format("LAST_AS=%d\n", last_as))
    f:write(string.format("LAST_BS=%d\n", last_bs))
    f:write(string.format("MARK=%d\n", mark_value))
    f:write(string.format("STAGE=%d\n", stage))
    -- Task bytes only: the shell and guest report strings live in
    -- the same stream and contribute As of their own.
    local task_n = { [0x41] = 0, [0x42] = 0 }
    do
        local i = 1
        local function skip(lit)
            for k = 1, #lit do
                if tx0[i + k - 1] ~= lit:byte(k) then
                    return false
                end
            end
            i = i + #lit
            return true
        end
        while i <= #tx0 do
            if skip("ROAM> ") or skip("START 5\n") or skip("PASS\n") then
            elseif tx0[i] == 0x41 or tx0[i] == 0x42 then
                task_n[tx0[i]] = task_n[tx0[i]] + 1
                i = i + 1
            else
                i = i + 1
            end
        end
    end
    f:write(string.format("A_COUNT=%d\n", task_n[0x41]))
    f:write(string.format("B_COUNT=%d\n", task_n[0x42]))
    f:close()
end

local function vec_of(off)
    return (il_reg + off) & 255
end

-- RX on a port wins over TX on that same port: one vector, and the
-- ISR takes the byte before it looks at TDRE. Two ready ports alternate
-- so a long ASCI0 burst cannot starve ASCI1.
local function port_ready(which, cycles)
    local fifo = which == 0 and fifo0 or fifo1
    local stat = which == 0 and stat0 or stat1
    if #fifo > 0 and (stat & 0x08) ~= 0 then
        return true
    end
    local tie = (stat & 0x01) ~= 0
    return tie and tdre_ready(which, cycles)
end

local function asci_vector(cycles)
    local r0 = port_ready(0, cycles)
    local r1 = port_ready(1, cycles)
    if r0 and r1 then
        if asci_turn == 0 then
            asci_turn = 1
            return vec_of(IL_ASCI0)
        end
        asci_turn = 0
        return vec_of(IL_ASCI1)
    end
    if r0 then
        return vec_of(IL_ASCI0)
    end
    if r1 then
        return vec_of(IL_ASCI1)
    end
    return nil
end

function memory_read(addr, typ, cycles)
    if typ == ticks.MEM_TYPE_INST then
        last_pc = addr & 0xFFFF
    end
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
    mem[translate(addr & 0xFFFF)] = value
    return 0
end

function io_out(port, value, cycles)
    port = lo(port)
    value = value & 255
    note_cycles(cycles)
    if port == PORT_STOP then
        if not frozen then
            service_tx(cycles)
            frozen = true
            write_proof()
            note_progress(cycles)
        end
        return 0
    end
    if not frozen then
        service_tx(cycles)
    end
    if port == PORT_OFF or port == PORT_HOLD then
        return 0
    end
    if port == PORT_PHASE then
        phase = value
        if value == PHASE_FLOOD and next_flood == nil then
            next_flood = cycles
        end
        -- Both COM consoles read a one-character line. Two bytes fit
        -- the FIFO. The earlier A/B inject has already been consumed.
        if value == PHASE_COM and not com_injected then
            push_fifo(fifo0, 0x5A, 0)
            push_fifo(fifo0, 0x0D, 0)
            push_fifo(fifo1, 0x5A, 1)
            push_fifo(fifo1, 0x0D, 1)
            com_injected = true
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_BANNER then
        banner_on = value ~= 0
        return 0
    end
    if port == PORT_WAIT then
        wait_mask = value
        if (value & 3) == 3 and both_at == nil then
            both_at = cycles
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_AS then
        last_as = value
        return 0
    end
    if port == PORT_BS then
        last_bs = value
        return 0
    end
    if port == PORT_EVT then
        if value >= 0x80 then
            relog_bank = value
        elseif value >= 1 and value <= 7 then
            evts[#evts + 1] = value
            if value == 2 and snap_away_tx == nil then
                snap_away_as = last_as
                snap_away_tx = #tx0
                evt_away = value
            elseif value == 1 and snap_away_tx ~= nil and snap_back_tx == nil then
                snap_back_as = last_as
                snap_back_tx = #tx0
                back_tx0 = #tx0
                evt_back = value
            end
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_MARK then
        mark_value = value
        if value == 1 or value == 2 then
            mark_cycle[value] = cycles
        elseif value == 3 or value == 4 then
            mark_delivered[value] = delivered0
        end
        note_progress(cycles)
        return 0
    end
    if port == PORT_DISK_E then disk_e = value; return 0 end
    if port == PORT_DISK_D then disk_d = value; return 0 end
    if port == PORT_DISK_C then disk_c = value; return 0 end
    if port == PORT_DISK_B then disk_b = value; return 0 end
    if port == PORT_DISK_L then disk_l = value; return 0 end
    if port == PORT_DISK_H then disk_h = value; return 0 end
    if port == PORT_DISK_CMD then
        if value == 1 then
            disk_read()
        elseif value == 2 then
            disk_write()
        else
            disk_status = 1
        end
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
    if off == OFF_CNTR then
        cntr = value
        -- A programmed RE or TE finishes before the next instruction.
        -- TRDR stays 0, which mirrors to 0, so the card looks removed.
        if (cntr & 0x30) ~= 0 then
            cntr = cntr & (~0x30)
            trdr = 0
        end
        return 0
    end
    if off == OFF_TRDR then
        trdr = value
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
        -- The proof banner is direct TDR after PORT_BANNER. It is the
        -- host report, not a guest console byte, so it stays out of tx0.
        if not banner_on then
            capture_tx(tx0, value)
        end
        arm_tdre(0, cycles)
        if banner_on or frozen then
            local ch = string.char(value)
            io.write(ch)
            if value == 10 then io.flush() end
        end
        return 0
    end
    if off == 0x07 then
        capture_tx(tx1, value)
        arm_tdre(1, cycles)
        return 0
    end
    if off == 0x33 then
        il_reg = value
        return 0
    end
    if off == 0x34 then
        itc = value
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
    return 0
end

function io_in(port, cycles)
    port = lo(port)
    if not frozen then
        service_tx(cycles)
    end
    if port == PORT_DISK_CMD then
        return disk_status & 255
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
    if off == OFF_CNTR then return cntr & 255 end
    if off == OFF_TRDR then return trdr & 255 end
    if off == 0x00 then return cntla0 & 255 end
    if off == 0x01 then return cntla1 & 255 end
    if off == 0x02 then return cntlb0 & 255 end
    if off == 0x03 then return cntlb1 & 255 end
    if off == 0x04 then return stat_byte(stat0, fifo0, latch0, 0, cycles) end
    if off == 0x05 then return stat_byte(stat1, fifo1, latch1, 1, cycles) end
    if off == 0x33 then return il_reg & 255 end
    if off == 0x34 then return itc & 255 end
    if off == 0x08 then return pop_byte(fifo0, 0) end
    if off == 0x09 then return pop_byte(fifo1, 1) end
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
    return 0
end

function interrupt(cycles)
    if frozen then
        return false
    end
    service_tx(cycles)
    dma_step(DMA_BURST)
    local vec = asci_vector(cycles)
    if vec ~= nil then
        return vec
    end
    if prt_pending and (tcr & 0x10) ~= 0 then
        prt_pending = false
        prt_delivered = prt_delivered + 1
        if prt_delivered % 256 == 0 then
            note_progress(cycles)
        end
        return vec_of(IL_PRT)
    end
    return false
end
