-- tests/models/boot-loader.lua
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
-- Flash and SRAM model for the boot-loader image.
--
-- Ticks does not model Z180 DMA. This script is the memory model: 512 KB
-- of read-only flash at physical 0x00000 and 512 KB of SRAM at 0x80000.
-- The MMU matches the emulator: physical A19-A12 is (base + logical page)
-- mod 256, and A11-A0 pass through. Common 0 uses base 0, the bank window
-- uses BBR, and Common Area 1 uses CBR.
--
-- MK_BANK_LOADER_BACKEND=model owns memory. MK_BANK_LOADER_BACKEND=native records the
-- same I/O and fetch stream and lets the built-in Z180 MMU own memory.

local backend = os.getenv("MK_BANK_LOADER_BACKEND") or "model"
local model = backend == "model"
local proof_path = os.getenv("MK_BANK_LOADER_PROOF") or "./proof.txt"

local CBAR = 0xF0
local CBR = 0x00
local BBR = 0x00
local ICR = 0x00

local mem = {}
local flash_writes = 0
local last_inst = 0
local committed = false
local fetches = {}
local flash_fetch_after = 0
local bbr_log = {}
local commit_sums = nil
local pristine = nil
local tx = {}

local OFF_ITC = 0x34
local OFF_CBR = 0x38
local OFF_BBR = 0x39
local OFF_CBAR = 0x3A
local OFF_ICR = 0x3F

local function env_num(name)
    local text = os.getenv(name)
    if text == nil or text == "" then
        return nil
    end
    return tonumber(text, 10)
end

local sys_lo = env_num("MK_SYS_LO") or 0
local sys_hi = env_num("MK_SYS_HI") or 0
local app_lo = env_num("MK_APP_LO") or 0
local app_hi = env_num("MK_APP_HI") or 0
local sys_entry = env_num("MK_SYS_ENTRY")
local app_entry = env_num("MK_APP_ENTRY")
local bbr_commit = env_num("MK_BBR_COMMIT")
local sym_flash = env_num("MK_SYS_FLASH_SUM")
local sym_ram = env_num("MK_SYS_RAM_SUM")
local sym_app_flash = env_num("MK_APP_FLASH_SUM")
local sym_app_ram = env_num("MK_APP_RAM_SUM")
local sys_probe = env_num("MK_SYS_PROBE")
local app_probe = env_num("MK_APP_PROBE")

local function hex(value, width)
    local mask = (1 << (width * 4)) - 1
    return string.format("%0" .. width .. "X", value & mask)
end

local function translate(logical)
    logical = logical & 0xFFFF
    local page = logical >> 12
    local ba = CBAR & 0x0F
    local ca = (CBAR >> 4) & 0x0F
    local base = 0
    if page < ba then
        base = 0
    elseif page < ca then
        base = BBR
    else
        base = CBR
    end
    return (((base + page) & 0xFF) << 12) | (logical & 0x0FFF)
end

local function phys_window(bbr, logical)
    local page = (logical >> 12) & 0x0F
    return (((bbr + page) & 0xFF) << 12) | (logical & 0x0FFF)
end

local function mem_byte(phys)
    return mem[phys] or 0
end

local function word_common(logical)
    local lo = mem_byte(translate(logical))
    local hi = mem_byte(translate((logical + 1) & 0xFFFF))
    return lo | (hi << 8)
end

local function take_range(bbr, lo, hi)
    local out = {}
    if hi <= lo then
        return out
    end
    for addr = lo, hi - 1 do
        out[#out + 1] = mem_byte(phys_window(bbr, addr))
    end
    return out
end

local function hex_bytes(bytes)
    local parts = {}
    for i = 1, #bytes do
        parts[i] = hex(bytes[i], 2)
    end
    return table.concat(parts)
end

local function mismatch(left, right)
    local count = 0
    local n = #left
    if #right < n then
        n = #right
    end
    if #left ~= #right then
        count = count + math.abs(#left - #right)
    end
    for i = 1, n do
        if left[i] ~= right[i] then
            count = count + 1
        end
    end
    return count
end

local function internal_offset(port)
    port = port & 255
    if (port & 0xC0) ~= (ICR & 0xC0) then
        return nil
    end
    return port & 0x3F
end

local function note_bbr(value, cycles)
    local pc = (last_inst - 2) & 0xFFFF
    local entry = {
        pc = pc,
        val = value & 255,
        cyc = cycles,
        last = last_inst & 0xFFFF,
    }
    bbr_log[#bbr_log + 1] = entry
    if bbr_commit ~= nil and pc == bbr_commit and (value & 255) == 0x80 then
        committed = true
    end
    if model and bbr_commit ~= nil and pc == bbr_commit and (value & 255) == 0x80 then
        commit_sums = {
            sys_flash = word_common(sym_flash or 0),
            sys_ram = word_common(sym_ram or 0),
            app_flash = word_common(sym_app_flash or 0),
            app_ram = word_common(sym_app_ram or 0),
        }
        pristine = {
            sys_flash = take_range(0x00, sys_lo, sys_hi),
            sys_sram = take_range(0x80, sys_lo, sys_hi),
            app_flash = take_range(0x00, app_lo, app_hi),
            app_sram = take_range(0x90, app_lo, app_hi),
        }
    end
end

local function write_proof(cycles)
    local f = io.open(proof_path, "w")
    if f == nil then
        io.stderr:write("proof file open failed\n")
        return
    end
    f:write("BACKEND=" .. backend .. "\n")
    f:write(string.format("CYCLES=%d\n", cycles))
    f:write(string.format("FLASH_WRITES=%d\n", flash_writes))
    f:write(string.format("FLASH_FETCH_AFTER=%d\n", flash_fetch_after))
    f:write(string.format("CBAR=%s CBR=%s BBR=%s ICR=%s\n",
        hex(CBAR, 2), hex(CBR, 2), hex(BBR, 2), hex(ICR, 2)))
    f:write(string.format("BBR_LOG=%d\n", #bbr_log))
    for i = 1, #bbr_log do
        local e = bbr_log[i]
        f:write(string.format("BBR pc=%s val=%s cyc=%d last=%s\n",
            hex(e.pc, 4), hex(e.val, 2), e.cyc, hex(e.last, 4)))
    end
    if commit_sums ~= nil then
        f:write(string.format(
            "COMMIT pc=%s val=80 sys_flash=%s sys_ram=%s app_flash=%s app_ram=%s\n",
            hex(bbr_commit, 4),
            hex(commit_sums.sys_flash, 4),
            hex(commit_sums.sys_ram, 4),
            hex(commit_sums.app_flash, 4),
            hex(commit_sums.app_ram, 4)))
    else
        f:write("COMMIT missing\n")
    end
    if pristine ~= nil then
        f:write(string.format("SYS_MISMATCH=%d\n", mismatch(pristine.sys_flash, pristine.sys_sram)))
        f:write(string.format("APP_MISMATCH=%d\n", mismatch(pristine.app_flash, pristine.app_sram)))
        f:write("SYS_FLASH=" .. hex_bytes(pristine.sys_flash) .. "\n")
        f:write("SYS_SRAM=" .. hex_bytes(pristine.sys_sram) .. "\n")
        f:write("APP_FLASH=" .. hex_bytes(pristine.app_flash) .. "\n")
        f:write("APP_SRAM=" .. hex_bytes(pristine.app_sram) .. "\n")
    else
        f:write("SYS_MISMATCH=missing\n")
        f:write("APP_MISMATCH=missing\n")
    end
    if model and sys_probe ~= nil then
        f:write(string.format("FINAL_SYS_FLASH=%s\n", hex(mem_byte(phys_window(0x00, sys_probe)), 2)))
        f:write(string.format("FINAL_SYS_SRAM=%s\n", hex(mem_byte(phys_window(0x80, sys_probe)), 2)))
    end
    if model and app_probe ~= nil then
        f:write(string.format("FINAL_APP_FLASH=%s\n", hex(mem_byte(phys_window(0x00, app_probe)), 2)))
        f:write(string.format("FINAL_APP_SRAM=%s\n", hex(mem_byte(phys_window(0x90, app_probe)), 2)))
    end
    f:write(string.format("FETCHES=%d\n", #fetches))
    for i = 1, #fetches do
        local e = fetches[i]
        if e.phys == nil then
            f:write(string.format("FETCH log=%s bbr=%s\n", hex(e.log, 4), hex(e.bbr, 2)))
        else
            f:write(string.format("FETCH log=%s phys=%s bbr=%s\n",
                hex(e.log, 4), hex(e.phys, 5), hex(e.bbr, 2)))
        end
    end
    f:write("TX=" .. #tx .. "\n")
    f:close()
end

function memory_read(addr, typ, cycles)
    local logical = addr & 0xFFFF
    if typ == ticks.MEM_TYPE_INST then
        last_inst = logical
        if committed and logical < 0xF000 and #fetches < 80 then
            local phys = nil
            if model then
                phys = translate(logical)
                if phys < 0x80000 then
                    flash_fetch_after = flash_fetch_after + 1
                end
            end
            fetches[#fetches + 1] = { log = logical, phys = phys, bbr = BBR }
        elseif committed and model and typ == ticks.MEM_TYPE_INST and logical < 0xF000 then
            if translate(logical) < 0x80000 then
                flash_fetch_after = flash_fetch_after + 1
            end
        end
    end
    if not model then
        return nil
    end
    return mem_byte(translate(logical))
end

function memory_write(addr, value, typ, cycles)
    value = value & 255
    if not model then
        return -1
    end
    if typ == ticks.MEM_TYPE_INST then
        mem[addr & 0xFFFFF] = value
        return 0
    end
    local phys = translate(addr & 0xFFFF)
    if phys < 0x80000 then
        flash_writes = flash_writes + 1
        return 0
    end
    mem[phys] = value
    return 0
end

function io_in(port, cycles)
    port = port & 255
    if port == 0xC4 then
        return 0x02
    end
    -- Ticks does not implement ITC. The reset value is 0. 0xFF would set
    -- the TRAP bit after the page-zero test's xor $80 and skip the reset.
    local off = internal_offset(port)
    if off == OFF_ITC then
        return 0
    end
    if not model then
        return nil
    end
    if off == OFF_CBR then
        return CBR & 255
    end
    if off == OFF_BBR then
        return BBR & 255
    end
    if off == OFF_CBAR then
        return CBAR & 255
    end
    if off == OFF_ICR then
        return ICR & 255
    end
    return 0xFF
end

function io_out(port, value, cycles)
    port = port & 255
    value = value & 255
    local off = internal_offset(port)
    if off == OFF_ICR then
        ICR = value
        if not model then
            return -1
        end
        return 0
    end
    if off == OFF_CBAR then
        CBAR = value
        if not model then
            return -1
        end
        return 0
    end
    if off == OFF_CBR then
        CBR = value
        if not model then
            return -1
        end
        return 0
    end
    if off == OFF_BBR then
        BBR = value
        note_bbr(value, cycles)
        if not model then
            return -1
        end
        return 0
    end
    if port == 0xC6 then
        tx[#tx + 1] = value
        io.write(string.char(value))
        io.flush()
        if value == 10 then
            write_proof(cycles)
        end
        return 0
    end
    if not model then
        return -1
    end
    return 0
end
