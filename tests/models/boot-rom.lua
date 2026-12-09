-- tests/models/boot-rom.lua
--
-- Copyright (c) December 2026 Phillip Stevens (feilipu)
--
-- Flash and SRAM model for the sector-0 boot ROM.
-- Physical 0x00000-0x7FFFF is the SST39SF040. Physical 0x80000-0xFFFFF
-- is SRAM. The CPU MMU matches the SC131: CBAR selects the windows,
-- BBR translates the bank, and CBR translates common.
--
-- MK_BOOT_IMAGE is the flash file. MK_BOOT_PAYLOAD is the XMODEM file.
-- MK_BOOT_MODE is boot, can, bad, or xmodem. Cold boot does not read
-- the serial line. A flash test starts at PC 0x0003. The proof file
-- records erases and programs.

local proof_path = os.getenv("MK_BOOT_PROOF") or "./proof.txt"
local image_path = os.getenv("MK_BOOT_IMAGE")
local payload_path = os.getenv("MK_BOOT_PAYLOAD")
local mode = os.getenv("MK_BOOT_MODE") or "boot"
local key = os.getenv("MK_BOOT_KEY") or ""
local id_m = tonumber(os.getenv("MK_BOOT_ID_M") or "BF", 16)
local id_d = tonumber(os.getenv("MK_BOOT_ID_D") or "B7", 16)
local fail_prog = tonumber(os.getenv("MK_BOOT_FAIL_PROG") or "", 16)
local fail_used = false

local CBAR = 0xF0
local CBR = 0x00
local BBR = 0x00
-- Reset leaves the I/O base at 0. Cold boot programs it. A flash test
-- starts at 0x0003, which is the running machine, so the base is 0xC0.
local ICR = 0x00
if mode ~= "boot" then
    ICR = 0xC0
end
local loading = true
local mem = {}
local orig0 = {}
local rx = {}
local tx = {}
local sst_state = "idle"
local erases = {}
local programs = {}
local bad_prog = 0
local sector0_erase = 0
local high_erase = 0
local snap = nil
local saw_c = 0
local c_count = 0
local pkt_i = 1
local eot_sent = false
local bad_sent = false
local last_cycles = 0
local last_pc = -1
local wrote = false
local saw_ram = false

local sar_l, sar_h, sar_b = 0, 0, 0
local dar_l, dar_h, dar_b = 0, 0, 0
local bcr_l, bcr_h = 0, 0

local function hex(value, width)
    return string.format("%0" .. width .. "X", value & ((1 << (width * 4)) - 1))
end

local function bxor(a, b)
    local result = 0
    local bitv = 1
    a = a & 255
    b = b & 255
    for _ = 1, 8 do
        if (a % 2) ~= (b % 2) then
            result = result + bitv
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bitv = bitv * 2
    end
    return result
end

local function xor16(a, b)
    local result = 0
    local bitv = 1
    for _ = 1, 16 do
        if (a % 2) ~= (b % 2) then
            result = result + bitv
        end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        bitv = bitv * 2
    end
    return result
end

local function crc16(bytes, init)
    local crc = init & 65535
    for i = 1, #bytes do
        crc = xor16(crc, (bytes[i] * 256) & 65535)
        for _ = 1, 8 do
            local shifted = (crc * 2) & 65535
            if crc >= 32768 then
                crc = xor16(shifted, 0x1021)
            else
                crc = shifted
            end
        end
    end
    return crc & 65535
end

local function mem_byte(phys)
    if sst_state == "id" then
        if phys == 0 then
            return id_m
        end
        if phys == 1 then
            return id_d
        end
    end
    local value = mem[phys]
    if value ~= nil then
        return value
    end
    if phys < 0x80000 then
        return 0xFF
    end
    return 0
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

local function load_file(path)
    if path == nil or path == "" then
        return
    end
    local handle = io.open(path, "rb")
    if handle == nil then
        io.stderr:write("boot image open failed\n")
        return
    end
    local data = handle:read("*a")
    handle:close()
    for i = 1, #data do
        mem[i - 1] = data:byte(i)
    end
end

local function remember_sector0()
    for addr = 0, 0x0FFF do
        orig0[addr] = mem_byte(addr)
    end
end

local function rx_push(byte)
    rx[#rx + 1] = byte & 255
end

local function queue_packet(num, data)
    local crc = crc16(data, 0)
    rx_push(0x01)
    rx_push(num)
    rx_push(bxor(num, 0xFF))
    for i = 1, #data do
        rx_push(data[i])
    end
    rx_push((crc >> 8) & 255)
    rx_push(crc & 255)
end

local function payload_bytes()
    if payload_path == nil or payload_path == "" then
        return {}
    end
    local handle = io.open(payload_path, "rb")
    if handle == nil then
        return {}
    end
    local data = handle:read("*a")
    handle:close()
    local out = {}
    for i = 1, #data do
        out[i] = data:byte(i)
    end
    return out
end

local payload = nil

local function next_transfer()
    if mode == "can" then
        rx_push(0x18)
        return
    end
    if mode == "bad" then
        if bad_sent then
            rx_push(0x18)
            return
        end
        bad_sent = true
        local data = {}
        for i = 1, 128 do
            data[i] = 0xA5
        end
        queue_packet(1, data)
        -- Flip the stored CRC so the block is rejected.
        rx[#rx] = bxor(rx[#rx], 0xFF)
        return
    end
    if mode ~= "xmodem" then
        return
    end
    if payload == nil then
        payload = payload_bytes()
    end
    local start = (pkt_i - 1) * 128 + 1
    if start > #payload then
        if not eot_sent then
            rx_push(0x04)
            eot_sent = true
        end
        return
    end
    local data = {}
    for i = 1, 128 do
        data[i] = payload[start + i - 1] or 0x1A
    end
    queue_packet(pkt_i & 255, data)
end

local function note_tx(byte)
    tx[#tx + 1] = byte
    io.write(string.char(byte))
    io.flush()
    if byte == string.byte("C") then
        saw_c = saw_c + 1
        c_count = c_count + 1
        if eot_sent then
            -- A new receive starts after a program failure retry.
            pkt_i = 1
            eot_sent = false
        end
        next_transfer()
    elseif byte == 0x06 and mode == "xmodem" then
        pkt_i = pkt_i + 1
    end
end

local function sst(phys, value)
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
        local sector = phys & 0xFFF000
        if sector < 0x1000 then
            sector0_erase = sector0_erase + 1
        end
        if sector >= 0x80000 then
            high_erase = high_erase + 1
        end
        for addr = sector, sector + 0x0FFF do
            mem[addr] = 0xFF
        end
        erases[#erases + 1] = sector
        if snap == nil then
            snap = {}
            for addr = 0, 255 do
                snap[addr + 1] = mem_byte(0x81000 + addr)
            end
        end
        sst_state = "idle"
    elseif sst_state == "prog" then
        if fail_prog ~= nil and phys == fail_prog and not fail_used then
            fail_used = true
        else
            mem[phys] = value
        end
        programs[#programs + 1] = phys
        if phys < 0x1000 or phys >= 0x80000 then
            bad_prog = bad_prog + 1
        end
        sst_state = "idle"
    elseif value == 0xF0 and phys == 0x5555 then
        sst_state = "idle"
    else
        sst_state = "idle"
    end
end

local function sector0_diff()
    local count = 0
    for addr = 0, 0x0FFF do
        if mem_byte(addr) ~= (orig0[addr] or 0xFF) then
            count = count + 1
        end
    end
    return count
end

local function hex_bytes(base, count)
    local parts = {}
    for addr = 0, count - 1 do
        parts[#parts + 1] = hex(mem_byte(base + addr), 2)
    end
    return table.concat(parts)
end

local function write_proof()
    local handle = io.open(proof_path, "w")
    if handle == nil then
        return
    end
    handle:write(string.format("CYCLES=%d\n", last_cycles))
    handle:write(string.format("SAW_C=%d\n", saw_c))
    handle:write(string.format("ERASES=%d\n", #erases))
    handle:write(string.format("PROGRAMS=%d\n", #programs))
    handle:write(string.format("BAD_PROG=%d\n", bad_prog))
    handle:write(string.format("SECTOR0_ERASE=%d\n", sector0_erase))
    handle:write(string.format("HIGH_ERASE=%d\n", high_erase))
    handle:write(string.format("SECTOR0_DIFF=%d\n", sector0_diff()))
    handle:write(string.format("SAW_RAM=%d\n", saw_ram and 1 or 0))
    local list = {}
    for i = 1, #erases do
        list[i] = hex(erases[i], 5)
    end
    handle:write("ERASE_AT=" .. table.concat(list, ",") .. "\n")
    if #programs > 0 then
        local lo = programs[1]
        local hi = programs[1]
        for i = 2, #programs do
            if programs[i] < lo then lo = programs[i] end
            if programs[i] > hi then hi = programs[i] end
        end
        handle:write(string.format("PROG_LO=%s\n", hex(lo, 5)))
        handle:write(string.format("PROG_HI=%s\n", hex(hi, 5)))
    end
    if snap ~= nil then
        local parts = {}
        for i = 1, #snap do
            parts[i] = hex(snap[i], 2)
        end
        handle:write("SNAP=" .. table.concat(parts) .. "\n")
    end
    handle:write("TX=")
    for i = 1, #tx do
        handle:write(hex(tx[i], 2))
    end
    handle:write("\n")
    handle:write("RAM81000=" .. hex_bytes(0x81000, 16) .. "\n")
    handle:write("COMMON=" .. hex_bytes(0xFF000, 8) .. "\n")
    handle:write("SHELL=" .. hex_bytes(0x81000, 8) .. "\n")
    handle:write(string.format("BANK90=%02X\n", mem_byte(0x90000)))
    handle:write(string.format("BANKF0=%02X\n", mem_byte(0xF0000)))
    handle:write("FLASH256=" .. hex_bytes(0x1000, 256) .. "\n")
    handle:close()
    wrote = true
end

local function ensure()
    if not loading then
        return
    end
    loading = false
    if image_path ~= nil and image_path ~= "" then
        mem = {}
        load_file(image_path)
    end
    remember_sector0()
    if key ~= "" then
        rx_push(string.byte(key, 1))
    end
end

local function internal_offset(port)
    port = port & 255
    if (port & 0xC0) ~= (ICR & 0xC0) then
        return nil
    end
    return port & 0x3F
end

function memory_read(addr, typ, cycles)
    last_cycles = cycles or last_cycles
    ensure()
    local logical = addr & 0xFFFF
    if typ == ticks.MEM_TYPE_INST then
        local phys = translate(logical)
        if phys >= 0x80000 and phys < 0x81000 then
            saw_ram = true
        end
        -- ticks stops when PC becomes -end, before that opcode is fetched.
        -- 0x1000 is the payload entry, after the boot decision.
        if logical == 0x1000 or mem_byte(phys) == 0x76 or logical == last_pc then
            write_proof()
        end
        last_pc = logical
    end
    return mem_byte(translate(logical))
end

function memory_write(addr, value, typ, cycles)
    last_cycles = cycles or last_cycles
    value = value & 255
    if typ == ticks.MEM_TYPE_INST and loading then
        mem[addr & 0xFFFFF] = value
        return 0
    end
    ensure()
    if typ == ticks.MEM_TYPE_INST then
        mem[addr & 0xFFFFF] = value
        return 0
    end
    local phys = translate(addr & 0xFFFF)
    if phys >= 0x80000 then
        mem[phys] = value
        return 0
    end
    sst(phys, value)
    return 0
end

function io_in(port, cycles)
    last_cycles = cycles or last_cycles
    port = port & 255
    local off = internal_offset(port)
    if off == 0x04 then
        local stat = 0x02
        if #rx > 0 then
            stat = stat + 0x80
        end
        return stat
    end
    if off == 0x08 then
        if #rx == 0 then
            return 0
        end
        return table.remove(rx, 1)
    end
    if off == 0x30 then
        return 0
    end
    if off == 0x38 then
        return CBR & 255
    end
    if off == 0x39 then
        return BBR & 255
    end
    if off == 0x3A then
        return CBAR & 255
    end
    return 0
end

function io_out(port, value, cycles)
    last_cycles = cycles or last_cycles
    port = port & 255
    value = value & 255
    -- burn_fail signals here. The following halt is the -end address and is not fetched.
    if port == 1 and value == 0xE5 then
        write_proof()
        return 0
    end
    local off = internal_offset(port)
    if off == nil and port == 0x3F then
        ICR = value
        return 0
    end
    if off == 0x3F or port == 0x3F then
        ICR = value
        return 0
    end
    if off == 0x3A then
        CBAR = value
        return 0
    end
    if off == 0x38 then
        CBR = value
        return 0
    end
    if off == 0x39 then
        BBR = value
        if value == 0 and saw_ram then
            write_proof()
        end
        return 0
    end
    if off == 0x06 then
        note_tx(value)
        write_proof()
        return 0
    end
    if off == 0x20 then sar_l = value return 0 end
    if off == 0x21 then sar_h = value return 0 end
    if off == 0x22 then sar_b = value return 0 end
    if off == 0x23 then dar_l = value return 0 end
    if off == 0x24 then dar_h = value return 0 end
    if off == 0x25 then dar_b = value return 0 end
    if off == 0x26 then bcr_l = value return 0 end
    if off == 0x27 then bcr_h = value return 0 end
    if off == 0x30 and (value & 0x40) ~= 0 then
        local src = sar_l + sar_h * 256 + sar_b * 65536
        local dst = dar_l + dar_h * 256 + dar_b * 65536
        local count = bcr_l + bcr_h * 256
        if count == 0 then
            count = 65536
        end
        for i = 0, count - 1 do
            mem[dst + i] = mem_byte(src + i)
        end
        return 0
    end
    return 0
end
