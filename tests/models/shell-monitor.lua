-- tests/models/shell-monitor.lua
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
-- Host card and console for the SC131 shell.
-- z88dk-ticks moves Z180 DMA0 bytes in its private memory and times
-- the channel. This file owns the CPU's 1 MB table. A channel start
-- mirrors that span here. DMA and MMU register writes return -1 so
-- ticks stays in step.

local CHAR_T = 3520

local IL = 0
local STAT_IE = 0
local STAT1_IE = 0
local CNTLA1 = 0
local CNTLB1 = 0
local TCR = 0
local RLDR = 0
local BBR = 0
local CBR = 0
local CBAR = 0xF0
local ICR = 0
local mem = {}
-- Standalone flash proof. The shell runs from flash at BBR 0, so a
-- write below 0x80000 is an SST command or data byte. The monitor
-- image supplies sector 0 and the shell; the test writes 0x10000.
local flash_on = os.getenv("MK_MON_FLASH") == "1"
local sst_state = "idle"
local sst_erases = 0
local sst_progs = 0
local sst_erase_at = nil
local sst_prog_lo = nil
local sst_prog_hi = nil
local flash_fail = tonumber(os.getenv("MK_MON_FLASH_FAIL") or "", 16)
local flash_fail_used = false
local flash_dump = os.getenv("MK_MON_FLASH_DUMP") or ""
local flash_id_m = 0xBF
local flash_id_d = 0xB7
local sar_l, sar_h, sar_b = 0, 0, 0
local dar_l, dar_h, dar_b = 0, 0, 0
local bcr_l, bcr_h = 0, 0
local dmode = 0
local next_prt = nil
local tx = {}
local tx1 = {}
local fifo = {}
local fifo1 = {}
local asci1_prog_logged = false
local asci1_rx_logged = false
local asci1_cpm_logged = false
local asci1_mirror_logged = false
local asci1_shell_queued = false
local sectors = {}
local selected = false
local phase = "idle"
local cmd = {}
local resp = {}
local resp_i = 0
local wdata = false
local wseen = false
local wcount = 0
local wbuf = {}
local wlba = 0
local idle_clocks = 0
local saw_stop = false

local script = {
    "cpm 0",
    "cpm SYS 8",
    "cpm 1",
    "zzz",
    "disk",
    "ls NOSUCH.COM",
    "help",
    "banks",
    "format yes",   -- GPT card: empty retype line aborts
    "format yes",   -- GPT card: mistyped retype line aborts
    "format yes",   -- GPT card: retyped yes proceeds
    "format yes",   -- MBR now: formats without asking
    "mkcpm SYS",
    "xget HELLO.COM",
    "xget SPIN.COM",
    "xget HELLO.COM",
    "xget RET.COM",
    "cd SYS",
    "pwd",
    "cd P",
    "pwd",
    "cd ..",
    "pwd",
    "cd .",
    "pwd",
    "cd A",
    "pwd",
    "xget MD5.COM",
    "ls",
    "ls *.COM",
    "ls MD5.COM",
    "cp MD5.COM MD5B.COM",
    "ls MD5B.COM",
    "cp MD5.COM MD5B.COM",
    "mv MD5B.COM MD5C.COM",
    "ls MD5C.COM",
    "rm MD5C.COM",
    "ls *.COM",
    "cp MD5.COM ../B/MD5D.COM",
    "cd ../B",
    "ls MD5D.COM",
    "rm MD5D.COM",
    "cd ../A",
    "ls *.H",
    "cd ../..",
    "pwd",
    "cd /SYS/B",
    "pwd",
    "cd ../a",
    "pwd",
    "cd ../..",
    "pwd",
    "ls .",
    "cd SYS/A",
    "pwd",
    "ls ..",
    "cd .",
    "pwd",
    "cd",
    "pwd",
    "xget BIG.BIN",
    "ls BIG.BIN",
    "rm BIG.BIN",
    "ls HELLO.COM",
    "xget EXACT.BIN",
    "ls EXACT.BIN",
    "rm EXACT.BIN",
    "ls RET.COM",
    "cp *.COM .",
    "cp *.COM /SYS/B",
    "cp *.* /SYS/B",
    "cd /SYS/B",
    "ls",
    "cp /SYS/A/* .",
    "ls MD5.COM",
    "cp H?LLO.COM .",
    "cd /SYS/A",
    "cp MD5.COM ..",
    "cd ..",
    "ls MD5.COM",
    "rm MD5.COM",
    "cd B",
    "mv *.COM ../C",
    "ls *.COM",
    "cd ../C",
    "ls *.COM",
    "rm *.COM",
    "ls *.COM",
    "cd",
    "cpm SYS 1",
    "md 1 0",
    "md 1 66",
    "banks",
    "cd SYS",
    "cpm . 1",
    "cd",
    "rmb 1",
    "banks",
    "mkcpm ALT",
    "cpm ALT 1",
    "cpm 1",
    "cpm SYS 2",
    "halt",
}
local script_env = os.getenv("MK_MON_SCRIPT")
if script_env and script_env ~= "" then
    script = {}
    for line in string.gmatch(script_env, "[^|]+") do
        script[#script + 1] = line
    end
end
local script_i = 1
local gpt_answers = { "", "no", "yes" }
local gpt_ask = 0
local xgot = 0
local cpm_stage = 0
local xstate = "idle"
local rot = 0

local function rev(b)
    local r = 0
    for _ = 1, 8 do
        r = (r << 1) | (b & 1)
        b = b >> 1
    end
    return r & 255
end

local function push_rx(b)
    fifo[#fifo + 1] = b & 255
end

local function push_rx1(b)
    fifo1[#fifo1 + 1] = b & 255
end

local function queue_line(text)
    for i = 1, #text do
        push_rx(string.byte(text, i))
    end
    push_rx(10)
end

local function queue_line1(text)
    for i = 1, #text do
        push_rx1(string.byte(text, i))
    end
    push_rx1(10)
end

local function crc16_xmodem(s)
    local crc = 0
    for i = 1, #s do
        crc = crc ~ (string.byte(s, i) << 8)
        for _ = 1, 8 do
            local top = (crc & 0x8000) ~= 0
            crc = (crc << 1) & 0xFFFF
            if top then
                crc = crc ~ 0x1021
            end
        end
    end
    return crc
end

local function packet_seq(data, seq)
    local body = data .. string.rep("\0", 128 - #data)
    local crc = crc16_xmodem(body)
    local comp = (255 - seq) & 255
    return string.char(1, seq & 255, comp) .. body
        .. string.char((crc >> 8) & 255, crc & 255)
end

local function packet_crc(data)
    return packet_seq(data, 1)
end

local hello_crc = packet_crc(string.char(0xC3, 0x00, 0x00))
local spin_crc = packet_crc(string.char(0xFB, 0x18, 0xFE))
local ret_crc = packet_crc(string.char(0xC9))
local md5_crc = packet_crc(string.char(0xC9))
local xfers = {
    { hello_crc },
    { spin_crc },
    { hello_crc },
    { ret_crc },
    { md5_crc },
}
local big = {}
for seq = 1, 5 do
    local bytes = {}
    for i = 0, 127 do
        local n = (seq - 1) * 128 + i
        bytes[#bytes + 1] = string.char((n * 137 + 17) & 255)
    end
    big[seq] = packet_seq(table.concat(bytes), seq)
end
xfers[6] = big
local exact = {}
for seq = 1, 4 do
    local bytes = {}
    for i = 0, 127 do
        local n = (seq - 1) * 128 + i
        bytes[#bytes + 1] = string.char((n * 137 + 17) & 255)
    end
    exact[seq] = packet_seq(table.concat(bytes), seq)
end
xfers[7] = exact
-- A standalone flash proof supplies its own first transfer. An empty
-- file is an empty list; the first C sends EOT.
local xfer0 = os.getenv("MK_MON_XFER0")
if xfer0 and xfer0 ~= "" then
    local handle = io.open(xfer0, "rb")
    if handle ~= nil then
        local data = handle:read("*a")
        handle:close()
        if #data == 0 then
            xfers[1] = {}
        else
            local list = {}
            local seq = 1
            for at = 1, #data, 128 do
                list[#list + 1] = packet_seq(data:sub(at, at + 127), seq)
                seq = seq + 1
            end
            xfers[1] = list
        end
    end
end
local xfer = nil
local xfer_i = 1

local function be32(b1, b2, b3, b4)
    return ((b1 << 24) | (b2 << 16) | (b3 << 8) | b4) & 0xFFFFFFFF
end

local function zeros(n)
    return string.rep("\0", n)
end

local function csd_bytes()
    local csd = zeros(16)
    local b = { string.byte(csd, 1, 16) }
    b[1] = 0x40
    b[10] = 65
    local out = {}
    for i = 1, 16 do
        out[i] = string.char(b[i])
    end
    return table.concat(out)
end

local function sector_bytes(lba)
    local s = sectors[lba]
    if s == nil then
        return zeros(512)
    end
    return s
end

local function start_resp(bytes)
    resp = {}
    for i = 1, #bytes do
        resp[i] = string.byte(bytes, i)
    end
    resp_i = 1
    phase = "resp"
    wdata = false
end

local function on_command()
    local code = cmd[1] & 0x3F
    local arg = be32(cmd[2], cmd[3], cmd[4], cmd[5])
    if code == 0 then
        if idle_clocks < 10 or not saw_stop then
            start_resp(string.rep(string.char(0xFF), 9))
        else
            start_resp(string.char(0xFF, 0x01))
        end
    elseif code == 8 then
        start_resp(string.char(0xFF, 0x01, 0x00, 0x00, 0x01, 0xAA))
    elseif code == 55 or code == 41 then
        start_resp(string.char(0xFF, code == 55 and 0x01 or 0x00))
    elseif code == 58 then
        start_resp(string.char(0xFF, 0x00, 0xC0, 0xFF, 0x80, 0x00))
    elseif code == 9 then
        start_resp(string.char(0xFF, 0x00, 0xFE) .. csd_bytes() .. string.char(0xFF, 0xFF))
    elseif code == 17 then
        start_resp(string.char(0xFF, 0x00, 0xFE) .. sector_bytes(arg) .. string.char(0xFF, 0xFF))
    elseif code == 24 then
        start_resp(string.char(0xFF, 0x00))
        wdata = true
        wseen = false
        wcount = 0
        wbuf = {}
        wlba = arg
    else
        start_resp(string.char(0xFF, 0x04))
    end
end

local function card_byte(mosi)
    if phase == "resp" then
        local b = resp[resp_i] or 0xFF
        if resp_i <= #resp then
            resp_i = resp_i + 1
        end
        if resp_i > #resp then
            phase = wdata and "wdata" or "idle"
        end
        return b
    end
    if phase == "wdata" then
        if not wseen then
            if mosi == 0xFE then
                wseen = true
                wcount = 0
            end
            return 0xFF
        end
        if wcount < 512 then
            wbuf[wcount + 1] = string.char(mosi)
            wcount = wcount + 1
            return 0xFF
        end
        if wcount < 514 then
            wcount = wcount + 1
            return 0xFF
        end
        sectors[wlba] = table.concat(wbuf)
        phase = "idle"
        wdata = false
        return 0x05
    end
    if phase == "idle" and (mosi & 0xC0) == 0x40 then
        cmd = { mosi }
        phase = "cmd"
        return 0xFF
    end
    if phase == "cmd" then
        cmd[#cmd + 1] = mosi
        if #cmd == 6 then
            on_command()
        end
        return 0xFF
    end
    return 0xFF
end

local function dump_card_to(path)
    if path == nil or path == "" then
        return
    end
    local f = io.open(path, "wb")
    if f == nil then
        return
    end
    local keys = {}
    for k in pairs(sectors) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local b0 = k & 255
        local b1 = (k >> 8) & 255
        local b2 = (k >> 16) & 255
        local b3 = (k >> 24) & 255
        f:write(string.char(b0, b1, b2, b3))
        f:write(sectors[k])
    end
    f:close()
end

local function dump_card()
    dump_card_to(os.getenv("MK_MON_CARD"))
end

-- Card state at the last refused retype. Proves the aborted gate left the
-- sector writes absent; the confirming format only runs after this dump.
local function dump_card_abort()
    local base = os.getenv("MK_MON_CARD")
    if base == nil or base == "" then
        return
    end
    dump_card_to(base .. ".abort")
end

local function tail_is(s)
    local n = #tx
    local m = #s
    if n < m then
        return false
    end
    for i = 1, m do
        if tx[n - m + i] ~= string.byte(s, i) then
            return false
        end
    end
    return true
end

local function note_tx(value)
    tx[#tx + 1] = value
    local n = #tx
    if value == 10 then
        if tail_is("aborts.\n") then
            gpt_ask = gpt_ask + 1
            queue_line(gpt_answers[gpt_ask] or "")
        elseif tail_is("chip.\n") then
            queue_line(os.getenv("MK_MON_FLASH_ANSWER") or "yes")
        elseif tail_is("format aborted\n") then
            dump_card_abort()
        end
    end
    -- CRC only. A NAK does not start a checksum block.
    -- One transfer is a list of packets. The sequence byte starts at 1.
    if value == 0x43 and (xstate == "idle" or xstate == "need")
            and tail_is("Waiting for XMODEM\nC") then
        xfer = xfers[xgot + 1] or xfers[1]
        xfer_i = 1
        if #xfer == 0 then
            push_rx(0x04)
            xstate = "eot"
            return
        end
        local pkt = xfer[xfer_i]
        for i = 1, #pkt do
            push_rx(string.byte(pkt, i))
        end
        xstate = "sent"
        return
    end
    if value == 0x06 and xstate == "sent" then
        if xfer_i < #xfer then
            xfer_i = xfer_i + 1
            local pkt = xfer[xfer_i]
            for i = 1, #pkt do
                push_rx(string.byte(pkt, i))
            end
            return
        end
        push_rx(0x04)
        xstate = "eot"
        return
    end
    if value == 0x06 and xstate == "eot" then
        xgot = xgot + 1
        xstate = "idle"
        return
    end
    if n >= 3 and tx[n - 2] == 10 and tx[n] == string.byte(">") then
        local letter = tx[n - 1]
        if letter == string.byte("A") or letter == string.byte("B") then
            if cpm_stage == 0 then
                cpm_stage = 1
                local n1 = #tx1
                local split = true
                if n1 >= 3 and tx1[n1 - 2] == 10 and tx1[n1] == string.byte(">") then
                    local letter = tx1[n1 - 1]
                    if letter == string.byte("A") or letter == string.byte("B") then
                        split = false
                    end
                end
                if n1 >= 2 and tx1[n1 - 1] == 10 then
                    local letter = tx1[n1]
                    if letter == string.byte("A") or letter == string.byte("B") then
                        split = false
                    end
                end
                if split then
                    io.stderr:write("IOBYTE TTY OK\n")
                else
                    io.stderr:write("IOBYTE TTY FAIL\n")
                end
                queue_line("B:")
                push_rx1(0x20)
                push_rx1(0x1C)
            elseif cpm_stage == 1 then
                cpm_stage = 2
                queue_line("MD5")
            elseif cpm_stage == 2 then
                cpm_stage = 3
                queue_line("exit")
            elseif cpm_stage == 3 then
                cpm_stage = 4
                queue_line("MD5")
            elseif cpm_stage == 4 then
                cpm_stage = 5
                queue_line("exit")
            elseif cpm_stage == 5 then
                cpm_stage = 6
                queue_line("MD5")
            elseif cpm_stage == 6 then
                cpm_stage = 7
                queue_line("exit")
            elseif cpm_stage >= 7 then
                if rot == 0 then
                    rot = 1
                    push_rx(0x1E)
                    push_rx(0x0D)
                elseif rot == 1 then
                    rot = 2
                    push_rx(0x1B)
                elseif rot == 2 then
                    -- Bank 1 has no saved stack, so it prints a prompt.
                    -- Bank 2 resumes on the first 0x1D and reads the second.
                    rot = 4
                    push_rx(0x1D)
                    push_rx(0x1D)
                end
            end
        end
    end
    if n >= 3 and tx[n - 2] == 10 and tx[n - 1] == string.byte(">") and tx[n] == string.byte(" ") then
        if rot == 4 then
            -- Resume bank 2, then bank 1, then return to the shell.
            rot = 8
            push_rx(0x1B)
            push_rx(0x1B)
            push_rx(0x1B)
            return
        end
        if script_i <= #script and xstate == "idle" then
            local line = script[script_i]
            script_i = script_i + 1
            if not asci1_shell_queued then
                asci1_shell_queued = true
                queue_line1(line)
            else
                queue_line(line)
            end
        end
    end
end

-- Ticks writes its private 1 MB. The CPU reads mem, so the same span
-- is mirrored here when channel 0 starts.
local function mirror_dma(value)
    if (value & 0x10) ~= 0 or (value & 0x40) == 0 then
        return
    end
    local sm = (dmode >> 2) & 3
    local dm = (dmode >> 4) & 3
    if sm == 3 or dm == 3 then
        return
    end
    local n = (bcr_h * 256) + bcr_l
    if n == 0 then
        n = 65536
    end
    local function bump(addr, mode)
        if mode == 0 then
            return (addr + 1) & 0xFFFFF
        end
        if mode == 1 then
            return (addr - 1) & 0xFFFFF
        end
        return addr
    end
    local src = ((sar_b & 15) * 65536) + (sar_h * 256) + sar_l
    local dst = ((dar_b & 15) * 65536) + (dar_h * 256) + dar_l
    for _ = 1, n do
        mem[dst] = mem[src] or 0
        src = bump(src, sm)
        dst = bump(dst, dm)
    end
end

local function note_dma(off, value)
    if off == 0x20 then sar_l = value
    elseif off == 0x21 then sar_h = value
    elseif off == 0x22 then sar_b = value
    elseif off == 0x23 then dar_l = value
    elseif off == 0x24 then dar_h = value
    elseif off == 0x25 then dar_b = value
    elseif off == 0x26 then bcr_l = value
    elseif off == 0x27 then bcr_h = value
    elseif off == 0x31 then dmode = value
    elseif off == 0x30 then mirror_dma(value)
    end
end

local function internal_off(port)
    if (port & 0xC0) ~= (ICR & 0xC0) then
        return nil
    end
    return port & 0x3F
end

function io_out(port, value, cycles)
    port = port & 255
    value = value & 255
    local off = internal_off(port)
    if off == 0x39 then
        BBR = value
        return -1
    end
    if off == 0x38 then
        CBR = value
        return -1
    end
    if off == 0x3A then
        CBAR = value
        return -1
    end
    if off == 0x3F then
        ICR = value
        return -1
    end
    if (port >= 0xE0 and port <= 0xE7) or port == 0xF0 or port == 0xF1 or port == 0xF2 then
        if off ~= nil then
            note_dma(off, value)
        end
        return -1
    end
    if port == 0xF3 then
        IL = value
        return 0
    end
    if port == 0xF9 or port == 0x39 then
        BBR = value
        return 0
    end
    if port == 0xC1 then
        CNTLA1 = value
        if not asci1_prog_logged and CNTLA1 == 0x65 and CNTLB1 == 0x01 then
            asci1_prog_logged = true
            io.stderr:write("ASCI1 PROG 65 01\n")
        end
        return 0
    end
    if port == 0xC3 then
        CNTLB1 = value
        if not asci1_prog_logged and CNTLA1 == 0x65 and CNTLB1 == 0x01 then
            asci1_prog_logged = true
            io.stderr:write("ASCI1 PROG 65 01\n")
        end
        return 0
    end
    if port == 0xC4 then
        STAT_IE = value & 0x09
        return 0
    end
    if port == 0xC5 then
        STAT1_IE = value & 0x09
        return 0
    end
    if port == 0xC6 then
        note_tx(value)
        io.write(string.char(value))
        io.flush()
        if value == 10 then
            local n = #tx
            if n >= 5 and tx[n - 4] == string.byte("H") and tx[n - 3] == string.byte("A")
                and tx[n - 2] == string.byte("L") and tx[n - 1] == string.byte("T") then
                dump_card()
            end
        end
        return 0
    end
    if port == 0xC7 then
        tx1[#tx1 + 1] = value
        if not asci1_mirror_logged and #tx1 >= 8 then
            local n = #tx1
            if tx1[n] == 10 and tx1[n - 1] == string.byte("1")
                and tx1[n - 2] == string.byte(" ")
                and tx1[n - 3] == string.byte("k")
                and tx1[n - 4] == string.byte("n")
                and tx1[n - 5] == string.byte("a")
                and tx1[n - 6] == string.byte("B")
                and tx1[n - 7] == 10 then
                local same = #tx == #tx1
                if same then
                    for i = 1, #tx do
                        if tx[i] ~= tx1[i] then
                            same = false
                            break
                        end
                    end
                end
                asci1_mirror_logged = true
                if same then
                    io.stderr:write("ASCI1 MIRROR OK\n")
                else
                    io.stderr:write(string.format("ASCI1 MIRROR FAIL %d %d\n", #tx, #tx1))
                end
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
            next_prt = cycles + ((RLDR + 1) * 20)
        end
        return 0
    end
    if port == 0x0C then
        selected = value == 0x08
        if not selected then
            phase = "idle"
            wdata = false
        end
        return 0
    end
    if port == 0xCB and selected then
        return 0
    end
    if port == 0xCA and selected and (value & 0x30) ~= 0 then
        return 0
    end
    return 0
end

function io_in(port, cycles)
    port = port & 255
    local off = internal_off(port)
    if off == 0x38 or off == 0x39 or off == 0x3A or off == 0x3F then
        return nil
    end
    if port == 0xF3 then
        return IL & 255
    end
    if port == 0xF9 or port == 0x39 then
        return BBR & 255
    end
    if port == 0xC1 then
        return CNTLA1
    end
    if port == 0xC3 then
        return CNTLB1
    end
    if port == 0xC4 then
        local v = (STAT_IE & 0x09) | 0x02
        if #fifo > 0 then
            v = v | 0x80
        end
        return v
    end
    if port == 0xC5 then
        local v = (STAT1_IE & 0x09) | 0x02
        if #fifo1 > 0 then
            v = v | 0x80
        end
        return v
    end
    if port == 0xC8 then
        if #fifo == 0 then
            return 0
        end
        return table.remove(fifo, 1)
    end
    if port == 0xC9 then
        if #fifo1 == 0 then
            return 0
        end
        if not asci1_rx_logged then
            asci1_rx_logged = true
            io.stderr:write("ASCI1 RX OK\n")
        end
        if BBR ~= 0 and not asci1_cpm_logged then
            asci1_cpm_logged = true
            io.stderr:write("ASCI1 CPM OK\n")
        end
        return table.remove(fifo1, 1)
    end
    if port == 0xD0 then
        return TCR & 255
    end
    if port == 0xCC or port == 0xCD then
        return 0
    end
    if (port >= 0xE0 and port <= 0xE7) or port == 0xF0 or port == 0xF1 or port == 0xF2 then
        return nil
    end
    if port == 0xCA then
        return 0
    end
    if port == 0xCB and selected then
        return 0
    end
    return 0
end

-- The CPU writes the mirrored byte to TRDR, then starts TE.
-- io_out sees them as two calls. Remember the last TRDR and exchange on TE.
local last_trdr = 0xFF

local function preload_fat32()
    local function sector_from(bytes)
        local n = #bytes
        if n < 512 then
            bytes = bytes .. zeros(512 - n)
        end
        return bytes:sub(1, 512)
    end
    local mbr = { string.byte(zeros(512), 1, 512) }
    -- Slot 0 is a dead 0x0C entry; the protective entry sits in slot 1,
    -- pinning the any-slot $EE gate (a slot-0-only reader reports no FAT).
    mbr[451] = 0x0C
    mbr[467] = 0xEE
    mbr[511] = 0x55
    mbr[512] = 0xAA
    local mbr_s = {}
    for i = 1, 512 do
        mbr_s[i] = string.char(mbr[i] or 0)
    end
    sectors[0] = sector_from(table.concat(mbr_s))
    local function store(lba, bytes)
        local s = {}
        for i = 1, 512 do
            s[i] = string.char(bytes[i] or 0)
        end
        sectors[lba] = sector_from(table.concat(s))
    end
    local gpt = { string.byte(zeros(512), 1, 512) }
    local esig = "EFI PART"
    for i = 1, 8 do
        gpt[i] = string.byte(esig, i)
    end
    gpt[73] = 2
    gpt[85] = 128
    -- A walker-valid header: HeaderSize 92, one entry, array at LBA 2.
    gpt[13] = 92
    gpt[81] = 1
    store(1, gpt)
    local ent = { string.byte(zeros(512), 1, 512) }
    local guid = {
        0xA2, 0xA0, 0xD0, 0xEB, 0xE5, 0xB9, 0x33, 0x44,
        0x87, 0xC0, 0x68, 0xB6, 0xB7, 0x26, 0x99, 0xC7,
    }
    for i = 1, 16 do
        ent[i] = guid[i]
    end
    ent[34] = 0x08
    store(2, ent)
    local vbr = { string.byte(zeros(512), 1, 512) }
    vbr[1] = 0xEB
    vbr[2] = 0x3C
    vbr[3] = 0x90
    vbr[12] = 0x00
    vbr[13] = 0x02
    -- Walker-valid BPB: 1 sector per cluster, 32 reserved, 2 FATs.
    -- FATSz32 is 1 and the root cluster is 2, so disk can mount this
    -- volume. The root LBA is 2048 + 32 + 2 = 2082.
    vbr[14] = 0x01
    vbr[15] = 0x20
    vbr[16] = 0x00
    vbr[17] = 0x02
    vbr[37] = 1
    vbr[45] = 2
    local sig = "FAT32   "
    for i = 1, 8 do
        vbr[82 + i] = string.byte(sig, i)
    end
    vbr[511] = 0x55
    vbr[512] = 0xAA
    local vbr_s = {}
    for i = 1, 512 do
        vbr_s[i] = string.char(vbr[i] or 0)
    end
    sectors[2048] = sector_from(table.concat(vbr_s))
end

preload_fat32()

local load_card = os.getenv("MK_MON_CARD_LOAD")
if load_card and load_card ~= "" then
    sectors = {}
    local f = io.open(load_card, "rb")
    if f then
        while true do
            local h = f:read(4)
            if h == nil or #h < 4 then break end
            local b1, b2, b3, b4 = string.byte(h, 1, 4)
            local lba = b1 | (b2 << 8) | (b3 << 16) | (b4 << 24)
            local d = f:read(512)
            if d == nil or #d < 512 then break end
            sectors[lba] = d
        end
        f:close()
    end
end

local prev_out = io_out
function io_out(port, value, cycles)
    port = port & 255
    value = value & 255
    if port == 0xCB then
        last_trdr = value
    end
    if port == 0xCA and (value & 0x10) ~= 0 then
        local mosi = rev(last_trdr)
        if selected then
            if mosi == 0xFD then
                saw_stop = true
            end
            card_byte(mosi)
        elseif mosi == 0xFF then
            idle_clocks = idle_clocks + 1
        end
    end
    if port == 0xCA and selected and (value & 0x20) ~= 0 then
        local miso = card_byte(0xFF)
        last_trdr = rev(miso)
    end
    return prev_out(port, value, cycles)
end

local prev_in = io_in
function io_in(port, cycles)
    if (port & 255) == 0xCB and selected then
        return last_trdr & 255
    end
    return prev_in(port, cycles)
end

local function phys_of(addr)
    local la = addr & 65535
    local page = la >> 12
    local ba = CBAR & 15
    local ca = CBAR >> 4
    local base = 0
    if page >= ca then
        base = CBR
    elseif page >= ba then
        base = BBR
    end
    return ((base + page) & 255) * 4096 + (la & 4095)
end

local function mem_store(phys, value)
    mem[phys & 1048575] = value & 255
end

local function flash_write_stats()
    if flash_dump == "" then
        return
    end
    local handle = io.open(flash_dump, "w")
    if handle == nil then
        return
    end
    handle:write(string.format("ERASES=%d\n", sst_erases))
    handle:write(string.format("PROGS=%d\n", sst_progs))
    if sst_erase_at ~= nil then
        handle:write(string.format("ERASE_AT=%06X\n", sst_erase_at))
    end
    if sst_prog_lo ~= nil then
        handle:write(string.format("PROG_LO=%06X\n", sst_prog_lo))
        handle:write(string.format("PROG_HI=%06X\n", sst_prog_hi))
    end
    local base = sst_erase_at or 0x10000
    local parts = {}
    for i = 0, 0xFFF do
        parts[#parts + 1] = string.format("%02X", mem[base + i] or 0)
    end
    handle:write("SECTOR=" .. table.concat(parts) .. "\n")
    handle:close()
end

-- sst_write. The SST command set, driven by writes below 0x80000.
local function sst_write(phys, value)
    if sst_state == "idle" and phys == 0x5555 and value == 0xAA then
        sst_state = "aa"
    elseif sst_state == "aa" and phys == 0x2AAA and value == 0x55 then
        sst_state = "55"
    elseif sst_state == "55" and phys == 0x5555 and value == 0x80 then
        sst_state = "e80"
    elseif sst_state == "55" and phys == 0x5555 and value == 0xA0 then
        sst_state = "prog"
    elseif sst_state == "55" and phys == 0x5555 and value == 0x90 then
        sst_state = "id"
    elseif sst_state == "55" and phys == 0x5555 and value == 0xF0 then
        sst_state = "idle"
    elseif sst_state == "e80" and phys == 0x5555 and value == 0xAA then
        sst_state = "e55"
    elseif sst_state == "e55" and phys == 0x2AAA and value == 0x55 then
        sst_state = "e30"
    elseif sst_state == "e30" and value == 0x30 then
        local sec = phys & ~0xFFF
        for i = sec, sec + 0xFFF do
            mem[i] = 0xFF
        end
        sst_erases = sst_erases + 1
        sst_erase_at = sec
        sst_state = "idle"
        flash_write_stats()
    elseif sst_state == "prog" then
        if flash_fail ~= nil and phys == flash_fail and not flash_fail_used then
            flash_fail_used = true
        else
            mem[phys] = value
        end
        sst_progs = sst_progs + 1
        if sst_prog_lo == nil or phys < sst_prog_lo then
            sst_prog_lo = phys
        end
        if sst_prog_hi == nil or phys > sst_prog_hi then
            sst_prog_hi = phys
        end
        sst_state = "idle"
        flash_write_stats()
    elseif value == 0xF0 and phys == 0x5555 then
        sst_state = "idle"
    else
        sst_state = "idle"
    end
end

function memory_write(addr, value, typ, cycles)
    value = value & 255
    if typ == ticks.MEM_TYPE_INST or typ == ticks.MEM_TYPE_PHYSICAL then
        mem_store(addr, value)
        return 0
    end
    local phys = phys_of(addr)
    if flash_on and phys < 0x80000 then
        sst_write(phys, value)
        return 0
    end
    mem_store(phys, value)
    return 0
end

function memory_read(addr, typ, cycles)
    local p = addr
    if typ ~= ticks.MEM_TYPE_PHYSICAL then
        p = phys_of(addr)
    end
    if flash_on and sst_state == "id" and p < 0x80000 then
        if p == 0 then
            return flash_id_m
        end
        if p == 1 then
            return flash_id_d
        end
    end
    return mem[p & 1048575] or 0
end

function interrupt(cycles)
    local period = (RLDR + 1) * 20
    if period < 20 then
        period = 20
    end
    if next_prt ~= nil and cycles >= next_prt then
        next_prt = next_prt + period
        return (IL & 0xE0) | 0x04
    end
    if (STAT_IE & 0x08) ~= 0 and #fifo > 0 then
        return (IL & 0xE0) | 0x0E
    end
    if (STAT1_IE & 0x08) ~= 0 and #fifo1 > 0 then
        return (IL & 0xE0) | 0x10
    end
    return false
end
