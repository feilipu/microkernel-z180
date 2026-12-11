-- tests/models/storage-system.lua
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
-- Host model for the storage-system drives and consoles.
--
-- z88dk-ticks moves Z180 DMA0 bytes. This script owns the 1 MB, the
-- MMU, PRT0, both ASCI ports, and the FAT16 RAM disk. A DSTAT start
-- returns -1 so ticks copies the bytes. dma_done clears the busy flag.
-- Writes land in a sparse overlay on the immutable image. After both consoles
-- have armed PORT_WAIT, and the phase is no longer the flood, one
-- byte is injected on each port 30 PRT periods later.
--
-- ticks enables inside EI and can strike the next instruction. A real
-- Z180 samples after that instruction. PORT_HOLD drops one poll so
-- ret or reti finishes before the strike. One poll only.

local CHAR0_T = 3520
local FIFO_MAX = tonumber(os.getenv("MK_FIFO_MAX") or "") or 4
local PRT_DIV = 20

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
local OFF_DCNTL = 0x32
local OFF_CNTR = 0x0A
local OFF_TRDR = 0x0B

local icr = 0
local cbar = 0xF0
local cbr = 0
local bbr = 0
local sealed = false

local mem = {}

-- A plan image is larger than the 64 KB ticks loader. Fill physical
-- memory here. The loader then rewrites the low 64 KB from the file
-- it was given, which is the same prefix. The names live in this
-- block so they do not stay in the main chunk.
do
    local plan_image = os.getenv("MK_PLAN_IMAGE")
    if plan_image and plan_image ~= "" then
        local pf = io.open(plan_image, "rb")
        if pf == nil then
            error("missing plan image " .. plan_image)
        end
        local raw = pf:read("*a")
        pf:close()
        for i = 1, #raw do
            mem[i - 1] = raw:byte(i)
        end
    end
end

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

local bcr_l, bcr_h = 0, 0
local sar_l, sar_h, sar_b = 0, 0, 0
local dar_l, dar_h, dar_b = 0, 0, 0
local dmode = 0
local dma_on = false
local dma_runs = 0
local dma_bytes = 0
local dmode_bad = 0
local dmode_burst = 0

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

-- Product shell run. Unset during the storage proof, so this block
-- never injects a key and never prints a console byte for that run.
local prod_on = os.getenv("MK_PRODUCT_SHELL") == "1"

-- Product flash proof. The shell reads the card through CSI/O and
-- programs the SST part one 512-byte chunk at a time. Other proofs
-- leave the gate unset, so CNTR still looks like a missing card and
-- a write below 0x80000 still does not stick.
local flash_on = os.getenv("MK_FLASH_PROOF") == "1"
-- Product port proof. shell_bind writes TCB_SHELL to PORT_TASK0. A
-- redirected write puts the shell on ASCI1 instead, as a bind would.
local bind_on = os.getenv("MK_FLASH_BIND") == "1"
local bind_p0 = tonumber(os.getenv("MK_FLASH_BIND_P0") or "", 16)
local bind_p1 = tonumber(os.getenv("MK_FLASH_BIND_P1") or "", 16)
local bind_shell = tonumber(os.getenv("MK_FLASH_BIND_SHELL") or "", 16)
local bind_state = 0
local bind_done = false
-- The product disk thread bit-bangs CSI/O. The storage proof does not,
-- and a missing card there stays a removed card. The flash proof and
-- the product shell both need the sector image.
local card_on = flash_on or prod_on
local card_sectors = {}
local card_phase = "idle"
local card_cmd = {}
local card_resp = {}
local card_resp_i = 1
local card_sel = false
local card_wdata = false
local card_wseen = false
local card_wcount = 0
local card_wbuf = {}
local card_wlba = 0
local idle_clocks = 0
local saw_stop = false
local last_trdr = 0xFF
local sst = "idle"
local sst_erases = 0
local sst_progs = 0
local sst_s0_erase = 0
local sst_s0_prog = 0
local sst_high = 0
local sector0 = nil
local flash_dumped = false

-- Kernel-fault probes for the product proofs. All are unset in the
-- ordinary storage and product runs.
--   MK_CHAIN_MODE=kill   build a cyclic console chain of cold client
--                        TCBs at the FN_CLEAR syscall, then let the
--                        kill search it. Do not name a TCB that can
--                        still be on a ready list.
--   MK_CHAIN_MODE=ready  put a READY non-owner node at the head of the
--                        console chain just before product line
--                        MK_CHAIN_AT. The shell must already be the
--                        blocked head, the scheduler must have left
--                        it, and in_kernel must be clear. MK_CHAIN_PX
--                        and MK_CHAIN_KERN are those two words.
--   MK_STACK_LOG=path    track the lowest stack byte written per task
--                        and write the high-water mark to that file.
local probe = {
    mode = os.getenv("MK_CHAIN_MODE") or "",
    at = tonumber(os.getenv("MK_CHAIN_AT") or "", 10) or 0,
    head = tonumber(os.getenv("MK_CHAIN_HEAD") or "", 16),
    tail = tonumber(os.getenv("MK_CHAIN_TAIL") or "", 16),
    list = os.getenv("MK_CHAIN_LIST") or "",
    cq0 = tonumber(os.getenv("MK_CHAIN_CQ0") or "", 16),
    slot = tonumber(os.getenv("MK_CHAIN_SLOT") or "", 16),
    link = tonumber(os.getenv("MK_CHAIN_LINK") or "", 16) or 10,
    cur = tonumber(os.getenv("MK_CHAIN_PX") or "", 16),
    kern = tonumber(os.getenv("MK_CHAIN_KERN") or "", 16),
    done = false,
    armed = false,
    log = os.getenv("MK_STACK_LOG") or "",
    px = tonumber(os.getenv("MK_STACK_PX") or "", 16),
    tcb = {},
    top = {},
    low = {},
    fair_log = os.getenv("MK_FAIR_LOG") or "",
    fair_index = tonumber(os.getenv("MK_FAIR_INDEX") or "", 16),
    fair_arm_at = tonumber(os.getenv("MK_FAIR_ARM") or "", 10) or 0,
    fair_lo = 0,
    fair_armed = false,
    fair_items = {},
}
for part in string.gmatch(os.getenv("MK_STACK_CFG") or "", "[^;]+") do
    local name, tcb, top = string.match(part, "([^:]+):([^:]+):([^:]+)")
    if name ~= nil then
        probe.tcb[name] = tonumber(tcb, 16)
        probe.top[name] = tonumber(top, 16)
    end
end
for item in string.gmatch(os.getenv("MK_FAIR_ITEMS") or "", "[^,]+") do
    local addr = tonumber(item, 16)
    if addr ~= nil then
        probe.fair_items[#probe.fair_items + 1] = { addr = addr, count = 0 }
    end
end

local function probe_w16(phys, value)
    mem[phys] = value & 255
    mem[phys + 1] = (value >> 8) & 255
end

local function probe_stack_flush()
    if probe.log == "" then
        return
    end
    local f = io.open(probe.log, "w")
    if f == nil then
        return
    end
    for name, top in pairs(probe.top) do
        local low = probe.low[name]
        if low ~= nil then
            f:write(string.format("%s=%d top=%04X low=%04X\n",
                name, top - low, top, low))
        end
    end
    f:close()
end

local function probe_fair_flush()
    if probe.fair_log == "" then
        return
    end
    local f = io.open(probe.fair_log, "w")
    if f == nil then
        return
    end
    for _, item in ipairs(probe.fair_items) do
        f:write(string.format("%04X=%d\n", item.addr, item.count))
    end
    f:close()
end

local function probe_fair_word(word)
    if not probe.fair_armed then
        return
    end
    for _, item in ipairs(probe.fair_items) do
        if item.addr == word then
            item.count = item.count + 1
            probe_fair_flush()
            return
        end
    end
end

local function probe_chain_kill()
    if probe.cq0 == nil or probe.head == nil then
        return
    end
    probe_w16(probe.cq0, probe.head)
    local node = probe.head
    for item in string.gmatch(probe.list, "[^,]+") do
        local nxt = tonumber(item, 16) or 0
        probe_w16(0xF0000 + node + probe.link, nxt)
        node = nxt
    end
end

local function probe_chain_ready()
    if probe.cq0 == nil or probe.head == nil or probe.tail == nil then
        return
    end
    probe_w16(probe.cq0, probe.head)
    probe_w16(0xF0000 + probe.head + probe.link, probe.tail)
    mem[0xF0000 + probe.head + 5] = 0
end

if flash_on then
    local image = os.getenv("MK_FLASH_IMAGE") or ""
    local rawf = io.open(image, "rb")
    if rawf == nil then
        error("missing flash card " .. image)
    end
    local raw = rawf:read("*a")
    rawf:close()
    local at = 1
    local lba = 0
    while at <= #raw do
        local chunk = raw:sub(at, at + 511)
        if #chunk < 512 then
            chunk = chunk .. string.rep("\0", 512 - #chunk)
        end
        card_sectors[lba] = chunk
        lba = lba + 1
        at = at + 512
    end
end

local function rev(b)
    local r = 0
    for _ = 1, 8 do
        r = (r << 1) | (b & 1)
        b = b >> 1
    end
    return r & 255
end

local function card_sector(lba)
    return card_sectors[lba] or string.rep("\0", 512)
end

local function card_start(bytes)
    card_resp = {}
    for i = 1, #bytes do
        card_resp[i] = bytes:byte(i)
    end
    card_resp_i = 1
    card_phase = "resp"
    card_wdata = false
end

local function card_be32(b1, b2, b3, b4)
    return ((b1 << 24) | (b2 << 16) | (b3 << 8) | b4) & 0xFFFFFFFF
end

local function card_csd()
    local b = {}
    for i = 1, 16 do
        b[i] = 0
    end
    b[1] = 0x40
    b[10] = 65
    local out = {}
    for i = 1, 16 do
        out[i] = string.char(b[i])
    end
    return table.concat(out)
end

local function card_command()
    local code = card_cmd[1] & 0x3F
    local arg = card_be32(card_cmd[2], card_cmd[3], card_cmd[4], card_cmd[5])
    if code == 0 then
        if idle_clocks < 10 or not saw_stop then
            card_start(string.rep(string.char(0xFF), 9))
        else
            card_start(string.char(0xFF, 0x01))
        end
    elseif code == 8 then
        card_start(string.char(0xFF, 0x01, 0x00, 0x00, 0x01, 0xAA))
    elseif code == 55 or code == 41 then
        card_start(string.char(0xFF, code == 55 and 0x01 or 0x00))
    elseif code == 58 then
        card_start(string.char(0xFF, 0x00, 0xC0, 0xFF, 0x80, 0x00))
    elseif code == 9 then
        card_start(string.char(0xFF, 0x00, 0xFE) .. card_csd() .. string.char(0xFF, 0xFF))
    elseif code == 17 then
        card_start(string.char(0xFF, 0x00, 0xFE) .. card_sector(arg) .. string.char(0xFF, 0xFF))
    elseif code == 24 then
        card_start(string.char(0xFF, 0x00))
        card_wdata = true
        card_wseen = false
        card_wcount = 0
        card_wbuf = {}
        card_wlba = arg
    else
        card_start(string.char(0xFF, 0x04))
    end
end

local function card_byte(mosi)
    if card_phase == "resp" then
        local b = card_resp[card_resp_i] or 0xFF
        if card_resp_i <= #card_resp then
            card_resp_i = card_resp_i + 1
        end
        if card_resp_i > #card_resp then
            card_phase = card_wdata and "wdata" or "idle"
        end
        return b
    end
    if card_phase == "wdata" then
        if not card_wseen then
            if mosi == 0xFE then
                card_wseen = true
                card_wcount = 0
            end
            return 0xFF
        end
        if card_wcount < 512 then
            card_wbuf[card_wcount + 1] = string.char(mosi)
            card_wcount = card_wcount + 1
            return 0xFF
        end
        if card_wcount < 514 then
            card_wcount = card_wcount + 1
            return 0xFF
        end
        card_sectors[card_wlba] = table.concat(card_wbuf)
        card_phase = "idle"
        card_wdata = false
        return 0x05
    end
    if card_phase == "idle" and (mosi & 0xC0) == 0x40 then
        card_cmd = { mosi }
        card_phase = "cmd"
        return 0xFF
    end
    if card_phase == "cmd" then
        card_cmd[#card_cmd + 1] = mosi
        if #card_cmd == 6 then
            card_command()
        end
        return 0xFF
    end
    return 0xFF
end

local function flash_cntr(value)
    if (value & 0x10) ~= 0 then
        local mosi = rev(last_trdr)
        if card_sel then
            if mosi == 0xFD then
                saw_stop = true
            end
            card_byte(mosi)
        elseif mosi == 0xFF then
            idle_clocks = idle_clocks + 1
        end
    end
    if card_sel and (value & 0x20) ~= 0 then
        last_trdr = rev(card_byte(0xFF))
    end
end

local function sst_erase(phys)
    local sec = phys & ~0xFFF
    if sec < 0x1000 then
        sst_s0_erase = sst_s0_erase + 1
    end
    if sec >= 0x80000 then
        sst_high = sst_high + 1
        return
    end
    for i = sec, sec + 4095 do
        mem[i] = 0xFF
    end
    sst_erases = sst_erases + 1
end

local function sst_program(phys, value)
    if phys < 0x1000 then
        sst_s0_prog = sst_s0_prog + 1
    end
    if phys >= 0x80000 then
        sst_high = sst_high + 1
        return
    end
    local old = mem[phys]
    if old == nil then
        old = 0xFF
    end
    mem[phys] = old & value
    sst_progs = sst_progs + 1
end

-- AA, 55, then the action at 0x5555. Sector erase sends that action
-- as 0x80 and a second unlock before 0x30. A data write after 0xA0
-- is the programmed byte. 0xF0 leaves the part in read mode.
local function sst_accept(phys, value)
    if phys >= 0x80000 then
        sst_high = sst_high + 1
        sst = "idle"
        return
    end
    if phys == 0x5555 and value == 0xF0 then
        sst = "idle"
        return
    end
    if phys == 0x5555 and value == 0xAA and (sst == "idle" or sst == "erase_setup") then
        sst = (sst == "erase_setup") and "erase_aa" or "aa"
        return
    end
    if phys == 0x2AAA and value == 0x55 and sst == "aa" then
        sst = "unlock"
        return
    end
    if phys == 0x2AAA and value == 0x55 and sst == "erase_aa" then
        sst = "erase_u"
        return
    end
    if phys == 0x5555 and sst == "unlock" then
        if value == 0x80 then
            sst = "erase_setup"
        elseif value == 0xA0 then
            sst = "program"
        elseif value == 0x90 then
            sst = "id"
        else
            sst = "idle"
        end
        return
    end
    if sst == "erase_u" and value == 0x30 then
        sst_erase(phys)
        sst = "idle"
        return
    end
    if sst == "program" then
        sst_program(phys, value)
        sst = "idle"
        return
    end
    sst = "idle"
end

local function save_sector0()
    if sector0 ~= nil then
        return
    end
    local parts = {}
    for i = 0, 4095 do
        parts[i + 1] = string.char(mem[i] or 0)
    end
    sector0 = table.concat(parts)
    local path = os.getenv("MK_FLASH_DUMP")
    if path == nil or path == "" then
        return
    end
    local f = io.open(path .. ".s0", "wb")
    if f == nil then
        return
    end
    f:write(sector0)
    f:close()
end

local function flash_dump()
    if flash_dumped then
        return
    end
    flash_dumped = true
    local path = os.getenv("MK_FLASH_DUMP") or ""
    io.stderr:write(string.format(
        "FLASH_RESET erases=%d progs=%d s0e=%d s0p=%d high=%d\n",
        sst_erases, sst_progs, sst_s0_erase, sst_s0_prog, sst_high))
    if path == "" then
        return
    end
    local f = io.open(path, "wb")
    if f ~= nil then
        local parts = {}
        for i = 0, 0x20FFF do
            parts[i + 1] = string.char(mem[i] or 0)
        end
        f:write(table.concat(parts))
        f:close()
    end
    local s = io.open(path .. ".stat", "w")
    if s ~= nil then
        s:write(string.format("S0_ERASE=%d\n", sst_s0_erase))
        s:write(string.format("S0_PROG=%d\n", sst_s0_prog))
        s:write(string.format("HIGH=%d\n", sst_high))
        s:write(string.format("ERASES=%d\n", sst_erases))
        s:write(string.format("PROGS=%d\n", sst_progs))
        s:write("RESET=1\n")
        s:close()
    end
end

local mark_cycle = {}
local mark_delivered = {}
local mark_value = 0

local banner_on = false
local frozen = false
local hold_suppress = false
local last_pc = 0

local proof_path = os.getenv("MK_DRIVES_CONSOLES_PROOF") or "./host-io.txt"
local fat_path = os.getenv("MK_DRIVES_CONSOLES_FAT") or "./fat16.bin"
local progress_path = (proof_path:match("^(.*)/") or ".") .. "/progress.txt"

local fat_file = io.open(fat_path, "rb")
if fat_file == nil then
    error("missing FAT image " .. fat_path)
end
local fat = fat_file:read("*a")
fat_file:close()

-- Product reads go through CSI/O, not the proof disk port. The flash
-- proof already filled card_sectors from its own image.
if prod_on and not flash_on then
    local at = 1
    local lba = 0
    while at <= #fat do
        local chunk = fat:sub(at, at + 511)
        if #chunk < 512 then
            chunk = chunk .. string.rep("\0", 512 - #chunk)
        end
        card_sectors[lba] = chunk
        at = at + 512
        lba = lba + 1
    end
end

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

local function has_bytes(buf, a, b, c)
    for i = 1, #buf - 2 do
        if buf[i] == a and buf[i + 1] == b and buf[i + 2] == c then
            return 1
        end
    end
    return 0
end

local function dma_len()
    local n = (bcr_h * 256) + bcr_l
    if n == 0 then
        n = 65536
    end
    return n
end

local function dma_bump(addr, mode)
    if mode == 0 then
        return (addr + 1) & 0xFFFFF
    end
    if mode == 1 then
        return (addr - 1) & 0xFFFFF
    end
    return addr
end

-- Ticks cycle-steal writes its private 1 MB. The CPU reads this table.
-- A channel-0 memory span is copied here when the channel starts.
local function copy_channel0()
    local sm = (dmode >> 2) & 3
    local dm = (dmode >> 4) & 3
    if sm == 3 or dm == 3 then
        return
    end
    local src = ((sar_b & 15) * 65536) + (sar_h * 256) + sar_l
    local dst = ((dar_b & 15) * 65536) + (dar_h * 256) + dar_l
    local n = dma_len()
    for _ = 1, n do
        mem[dst] = mem[src] or 0
        src = dma_bump(src, sm)
        dst = dma_bump(dst, dm)
    end
end

-- DWE0 is bit 0x10. A start has that bit clear and DE0 set.
-- Ticks moves the bytes. This count is the programmed length.
local function arm_dma(value)
    if (value & 0x10) ~= 0 then
        return nil
    end
    if (value & 0x40) == 0 then
        dma_on = false
        return nil
    end
    local n = dma_len()
    dma_runs = dma_runs + 1
    dma_bytes = dma_bytes + n
    -- Bit 1 is the Z180 memory-to-memory burst. The product uses it for
    -- the exclusivity-sensitive copies; any other mode bit is a fault.
    if (dmode & ~0x02) ~= 0 then
        dmode_bad = dmode_bad + 1
    end
    if (dmode & 0x02) ~= 0 then
        dmode_burst = dmode_burst + 1
        dma_on = false
    else
        dma_on = true
    end
    copy_channel0()
    return n
end

local function note_progress(cycles)
    local f = io.open(progress_path, "w")
    if f == nil then
        return
    end
    f:write(string.format(
        "phase=%d cycles=%d flood=%d del0=%d dma_on=%s runs=%d bytes=%d burst=%d dbad=%d ovrn0=%d prt=%d reads=%d writes=%d wait=%d inj=%s pc=%04X bbr=%02X\n",
        phase, cycles, flood_i, delivered0, tostring(dma_on), dma_runs, dma_bytes, dmode_burst, dmode_bad, ovrn0, prt_delivered, disk_reads, disk_writes, wait_mask, tostring(injected), last_pc, bbr))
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
    if not injected and both_at ~= nil and phase ~= PHASE_FLOOD and cycles >= both_at + INJECT_PERIODS * prt_period() then
        push_fifo(fifo0, 0x41, 0)
        push_fifo(fifo1, 0x42, 1)
        injected = true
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
    f:write(string.format("DMODE_BURST=%d\n", dmode_burst))
    f:write(string.format("PHASE=%d\n", phase))
    f:write(string.format("PRT_DELIVERED=%d\n", prt_delivered))
    f:write(string.format("PRT_EDGES=%d\n", prt_edges))
    f:write(string.format("WAIT_CYCLES=%d\n", wait_cycles))
    f:write(string.format("READ_BYTES=%d\n", read_bytes))
    f:write(string.format("DISK_READS=%d\n", disk_reads))
    f:write(string.format("DISK_WRITES=%d\n", disk_writes))
    f:write(string.format("INJECTED=%d\n", injected and 1 or 0))
    f:write(string.format("WAIT_MASK=%d\n", wait_mask))
    local mark_last = -1
    for _, cyc in pairs(mark_cycle) do
        if cyc > mark_last then
            mark_last = cyc
        end
    end
    f:write(string.format("MARK_LAST=%d\n", mark_last))
    f:write(string.format("MARK=%d\n", mark_value))
    f:write(string.format("RTS=%d\n", ((cntla0 & 0x10) ~= 0) and 1 or 0))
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

local cpu_fetch = false

function memory_read(addr, typ, cycles)
    if typ == ticks.MEM_TYPE_INST then
        cpu_fetch = true
        local pc = addr & 0xFFFF
        if flash_on then
            save_sector0()
            if pc == 0 and sst_erases > 0 then
                flash_dump()
            end
            -- The product flash command is a jump to ROM 0x0003.
            -- system-raw.bin does not contain the burner.
            -- The reset stub falls through 0x0002 into out0 at 0x0003,
            -- so only a fetch that did not follow 0x0002 is the jump.
            if pc == 0x0003 and last_pc ~= 0x0002 then
                error("rom flash entry")
            end
        end
        last_pc = pc
    end
    if typ == ticks.MEM_TYPE_PHYSICAL then
        return mem_byte(addr)
    end
    if probe.mode == "kill" and probe.armed and not probe.done
            and typ ~= ticks.MEM_TYPE_INST and probe.cq0 ~= nil
            and (addr & 0xFFFF) == ((probe.cq0 - 0xF0000) & 0xFFFF) then
        probe.done = true
        probe_chain_kill()
    end
    local phys = translate(addr)
    if flash_on and sst == "id" then
        if phys == 0 then
            return 0xBF
        end
        if phys == 1 then
            return 0xB7
        end
    end
    return mem_byte(phys)
end

function memory_write(addr, value, typ, cycles)
    value = value & 255
    if typ == ticks.MEM_TYPE_INST or typ == ticks.MEM_TYPE_PHYSICAL then
        mem[addr & 0xFFFFF] = value
        return 0
    end
    local phys = translate(addr & 0xFFFF)
    if probe.fair_log ~= "" and probe.fair_index ~= nil then
        if phys == probe.fair_index then
            probe.fair_lo = value
        elseif phys == probe.fair_index + 1 then
            probe_fair_word(((value & 255) << 8) | probe.fair_lo)
        end
    end
    if probe.mode == "kill" and not probe.done and probe.slot ~= nil
            and phys == probe.slot and value == 16 then
        probe.armed = true
    end
    if probe.log ~= "" and phys >= 0xFE000 and phys < 0xFF000 then
        local logical = phys - 0xF0000
        local cur = (mem[probe.px] or 0) | ((mem[probe.px + 1] or 0) << 8)
        for name, tcb in pairs(probe.tcb) do
            local top = probe.top[name]
            -- The kernel leaves only the 2-byte hardware return PC on a
            -- task stack, so the window includes the top of the stack.
            if cur == tcb and logical >= top - 128 and logical <= top - 1 then
                local low = probe.low[name]
                if low == nil or logical < low then
                    probe.low[name] = logical
                    probe_stack_flush()
                end
            end
        end
    end
    -- Product bank 0 is flash. A stack push there does not stick.
    -- The flash proof accepts an SST command and still drops the rest.
    if flash_on and cpu_fetch and phys < 0x80000 then
        sst_accept(phys, value)
        return 0
    end
    if prod_on and cpu_fetch and phys < 0x80000 then
        return 0
    end
    if bind_on and not bind_done and bind_p0 ~= nil
            and bind_p1 ~= nil and bind_shell ~= nil then
        if bind_state == 0 and phys == bind_p0
                and value == (bind_shell & 0xFF) then
            bind_state = 1
            mem[bind_p1] = value
            return 0
        end
        if bind_state == 1 and phys == bind_p0 + 1
                and value == ((bind_shell >> 8) & 0xFF) then
            mem[bind_p1 + 1] = value
            mem[bind_p0] = 0
            mem[bind_p0 + 1] = 0
            bind_state = 0
            bind_done = true
            return 0
        end
    end
    mem[phys] = value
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
    if port == PORT_HOLD then
        hold_suppress = true
        return 0
    end
    if port == PORT_OFF then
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

    if card_on and port == 0x0C then
        card_sel = value == 0x08
        if not card_sel then
            card_phase = "idle"
            card_wdata = false
        end
        return 0
    end
    local off = ioff(port)
    if off == nil then
        return 0
    end
    if off == OFF_ICR then
        icr = value
        return -1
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
    if off == OFF_SAR0L or off == OFF_SAR0H or off == OFF_SAR0B
        or off == OFF_DAR0L or off == OFF_DAR0H or off == OFF_DAR0B
        or off == OFF_BCR0L or off == OFF_BCR0H or off == OFF_DCNTL then
        if off == OFF_BCR0L then bcr_l = value end
        if off == OFF_BCR0H then bcr_h = value end
        if off == OFF_SAR0L then sar_l = value end
        if off == OFF_SAR0H then sar_h = value end
        if off == OFF_SAR0B then sar_b = value end
        if off == OFF_DAR0L then dar_l = value end
        if off == OFF_DAR0H then dar_h = value end
        if off == OFF_DAR0B then dar_b = value end
        return -1
    end
    if off == OFF_DMODE then
        dmode = value
        return -1
    end
    if off == OFF_DSTAT then
        if arm_dma(value) ~= nil then
            note_progress(cycles)
        end
        return -1
    end
    if off == OFF_CNTR then
        if card_on then
            flash_cntr(value)
            return 0
        end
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
        if card_on then
            last_trdr = value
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
        capture_tx(tx0, value)
        arm_tdre(0, cycles)
        if banner_on or frozen or prod_on then
            local ch = string.char(value)
            io.write(ch)
            if value == 10 then io.flush() end
        end
        return 0
    end
    if off == 0x07 then
        capture_tx(tx1, value)
        arm_tdre(1, cycles)
        local log = os.getenv("MK_TX1_LOG")
        if prod_on and log and log ~= "" then
            local lf = io.open(log, "ab")
            if lf ~= nil then
                lf:write(string.char(value & 255))
                lf:close()
            end
        end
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
    if (off >= OFF_SAR0L and off <= OFF_DMODE) or off == OFF_DCNTL then
        return nil
    end
    if off == OFF_CNTR then
        if card_on then
            return 0
        end
        return cntr & 255
    end
    if off == OFF_TRDR then
        if card_on and card_sel then
            return last_trdr & 255
        end
        return trdr & 255
    end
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

function dma_done(channel, cycles)
    if channel == 0 then
        dma_on = false
    end
end

-- A segment is a shell line. `|` separates segments.
-- `^1D` is raw bytes and has no CR. A client steps the port with the
-- `^1C` prefix. `@1` selects the port for this segment and the ones
-- after it. `!1:Q` pushes bytes on that port and does not wait.
-- The shell starts on port 0. Ctrl-] is 0x1D.
-- The parser and the key state live in this function. The main chunk
-- is already at Lua's 200-local limit.
local product_keys = (function()
    local function parse_hex(s)
        if #s == 0 or (#s % 2) ~= 0 or s:find("[^0-9A-Fa-f]") then
            error("bad hex " .. s)
        end
        local bytes = {}
        for i = 1, #s, 2 do
            bytes[#bytes + 1] = tonumber(s:sub(i, i + 1), 16)
        end
        return bytes
    end

    local function bytes_of(text, cr)
        local bytes = {}
        for i = 1, #text do
            bytes[i] = text:byte(i)
        end
        if cr then
            bytes[#bytes + 1] = 13
        end
        return bytes
    end

    local function port_of(digit, what)
        local port = tonumber(digit)
        if port == nil or port < 0 or port > 1 then
            error("bad port in " .. what)
        end
        return port
    end

    local function parse_prod_lines(spec)
        local items = {}
        local cur = 0
        for line in string.gmatch(spec, "[^|]+") do
            if line:sub(1, 1) == "~" then
                -- ~trigger:bytes. Wait for the console tail to match the
                -- trigger, then stream bytes at the console pace. XMODEM
                -- prints "with CRCs" and later sends its C poll; the
                -- trigger ends at that C so the RIDEL purge does not eat
                -- the packet. A leading ^ on the bytes means raw hex.
                local rest = line:sub(2)
                local colon = rest:find(":", 1, true)
                if colon == nil then
                    error("bad stream " .. line)
                end
                local trig = bytes_of(rest:sub(1, colon - 1), false)
                local data = rest:sub(colon + 1)
                local bytes
                if data:sub(1, 1) == "^" then
                    bytes = parse_hex(data:sub(2))
                else
                    bytes = bytes_of(data, false)
                end
                items[#items + 1] = { port = cur, trigger = trig,
                                      bytes = bytes, stream = true }
            elseif line:sub(1, 1) == "!" then
                local port = port_of(line:sub(2, 2), line)
                local rest = line:sub(3)
                local bytes
                if rest:sub(1, 1) == ":" then
                    bytes = bytes_of(rest:sub(2), false)
                elseif rest:sub(1, 1) == "^" then
                    bytes = parse_hex(rest:sub(2))
                else
                    error("bad side poke " .. line)
                end
                items[#items + 1] = { port = port, bytes = bytes, side = true }
            else
                local port = cur
                if line:sub(1, 1) == "@" then
                    port = port_of(line:sub(2, 2), line)
                    cur = port
                    line = line:sub(3)
                end
                local bytes
                if line:sub(1, 1) == "^" then
                    bytes = parse_hex(line:sub(2))
                else
                    bytes = bytes_of(line, true)
                end
                items[#items + 1] = { port = port, bytes = bytes, side = false }
            end
        end
        return items
    end

    local stream_chunk = tonumber(os.getenv("MK_STREAM_CHUNK") or "") or 134
    local stream_gap = tonumber(os.getenv("MK_STREAM_GAP") or "") or 0
    local prod_spec = "help|banks|cpm 0|banks|cpm 0|rmb 0|banks"
    local prod_line_env = os.getenv("MK_PRODUCT_LINES")
    if prod_line_env and prod_line_env ~= "" then
        prod_spec = prod_line_env
    end
    local prod_items = parse_prod_lines(prod_spec)
    local prod_i = 1
    local prod_n = 1
    local prod_wait = true
    local prod_mark = 0
    local prod_next = 0

    local function tail_is(buf, text)
        local n = #text
        if #buf < n then
            return false
        end
        local base = #buf - n
        for i = 1, n do
            local want = text
            if type(text) == "table" then
                want = text[i]
            else
                want = text:byte(i)
            end
            if buf[base + i] ~= want then
                return false
            end
        end
        return true
    end

    local function txbuf(port)
        if port == 1 then
            return tx1
        end
        return tx0
    end

    local function fifo_of(port)
        if port == 1 then
            return fifo1
        end
        return fifo0
    end

    -- Shell prompt is the two bytes "> ". A lone ">" is the first
    -- half of that prompt. The CCP prompt is a drive letter or a
    -- digit, then ">". The flash confirm line ends at "chip.\n".
    local function prompt_ready(buf, mark)
        if #buf < mark + 2 then
            return false
        end
        local last = buf[#buf]
        local prev = buf[#buf - 1]
        local shell_prompt = last == 0x20 and prev == 0x3E
        local prev_ccp = (prev >= 0x30 and prev <= 0x39)
            or (prev >= 0x41 and prev <= 0x50)
        local ccp_prompt = last == 0x3E and prev_ccp
        local retype = flash_on and tail_is(buf, "chip.\n")
        return shell_prompt or ccp_prompt or retype
    end

    local function watch_port()
        if prod_i > #prod_items then
            return 0
        end
        local item = prod_items[prod_i]
        if item.side then
            return 0
        end
        return item.port
    end

    local function product_keys(cycles)
        if prod_i > #prod_items then
            return
        end
        if prod_wait then
            local item = prod_items[prod_i]
            if item.trigger ~= nil then
                if tail_is(txbuf(item.port), item.trigger) then
                    prod_wait = false
                    prod_n = 1
                    prod_next = cycles
                end
            elseif prompt_ready(txbuf(watch_port()), prod_mark) then
                prod_wait = false
                prod_n = 1
                prod_next = cycles
            end
            return
        end
        if probe.mode == "ready" and not probe.done and prod_i == probe.at then
            -- The shell's state byte is BLOCKED and it is the chain
            -- head as soon as arm_conin returns, still inside the
            -- syscall. Planting then nests the key into that syscall
            -- and the shell restarts. Wait until the scheduler has
            -- left the shell and in_kernel is clear.
            local tail = probe.tail or 0
            local state = mem[0xF0000 + tail + 5] or 0
            local cq = probe.cq0 or 0
            local head = (mem[cq] or 0) + 256 * (mem[cq + 1] or 0)
            local cur = 0
            local kern = 1
            if probe.cur ~= nil then
                cur = (mem[probe.cur] or 0) + 256 * (mem[probe.cur + 1] or 0)
            end
            if probe.kern ~= nil then
                kern = mem[probe.kern] or 0
            end
            if state ~= 1 or head ~= tail or kern ~= 0 or cur == tail then
                return
            end
            probe.done = true
            probe_chain_ready()
        end
        if probe.fair_log ~= "" and not probe.fair_armed
                and probe.fair_arm_at > 0 and prod_i == probe.fair_arm_at then
            probe.fair_armed = true
            probe_fair_flush()
        end
        while prod_i <= #prod_items and prod_items[prod_i].side do
            local item = prod_items[prod_i]
            local fifo = fifo_of(item.port)
            for i = 1, #item.bytes do
                push_fifo(fifo, item.bytes[i], item.port)
            end
            prod_i = prod_i + 1
            prod_n = 1
        end
        if prod_i > #prod_items then
            return
        end
        local item = prod_items[prod_i]
        local fifo = fifo_of(item.port)
        if cycles < prod_next or #fifo > 0 then
            return
        end
        push_fifo(fifo, item.bytes[prod_n], item.port)
        local sent = prod_n
        prod_n = prod_n + 1
        if item.stream and stream_gap > 0 and stream_chunk > 0
                and (sent % stream_chunk) == 0 then
            -- Give the receiver's PACOK/CCTRLC poll time to finish before
            -- the next block starts. The real sender waits for the ACK.
            prod_next = cycles + stream_gap
        else
            prod_next = cycles + CHAR0_T
        end
        if prod_n > #item.bytes then
            prod_i = prod_i + 1
            prod_n = 1
            prod_wait = true
            prod_mark = #txbuf(watch_port())
        end
    end

    return product_keys
end)()

function interrupt(cycles)
    if frozen then
        return false
    end
    if prod_on then
        product_keys(cycles)
    end
    service_tx(cycles)
    if hold_suppress then
        hold_suppress = false
        return false
    end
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
