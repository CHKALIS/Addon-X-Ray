-- Reads the file index of a .gma and fingerprints its Lua files.
-- An addon's title search path only shows the files it wins, so the losing
-- copies can only be seen in the .gma itself.

--[[ GMA layout (not on the wiki; from github.com/Facepunch/gmad), little-endian:
    "GMAD", version (1 byte), steamid (8), timestamp (8),
    required content: strings until an empty one (version > 1),
    name, description, author (strings), addon version (4),
    entries: number (4, 0 ends the list), path (string), size (8), crc (4),
    then the file data in entry order. Strings are null-terminated.
    The stored crc is often 0, so we compute our own. ]]

local CD = ConflictDetector
local Gma = {}
CD.Gma = Gma

local CHUNK = 65536
local MAX_STRING = 1048576  -- longer => corrupt file
local MAX_ENTRIES = 200000  -- more => corrupt file
local MAX_VERSION = 3

-- Buffered reader; r.base is the file offset of r.buf's first byte.
local function newReader(f)
    return { f = f, buf = "", pos = 1, base = 0 }
end

-- Buffers at least n unread bytes; false at end of file.
local function need(r, n)
    while #r.buf - r.pos + 1 < n do
        local more = r.f:Read(CHUNK)
        if more == nil or more == "" then return false end
        r.base = r.base + r.pos - 1
        r.buf = string.sub(r.buf, r.pos) .. more
        r.pos = 1
    end
    return true
end

local function tell(r)
    return r.base + r.pos - 1
end

local function readBytes(r, n)
    if not need(r, n) then return nil end
    local s = string.sub(r.buf, r.pos, r.pos + n - 1)
    r.pos = r.pos + n
    return s
end

local function readU8(r)
    if not need(r, 1) then return nil end
    local b = string.byte(r.buf, r.pos)
    r.pos = r.pos + 1
    return b
end

local function readU32(r)
    if not need(r, 4) then return nil end
    local b1, b2, b3, b4 = string.byte(r.buf, r.pos, r.pos + 3)
    r.pos = r.pos + 4
    return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

-- Exact below 2^53, far above any real size.
local function readU64(r)
    local low = readU32(r)
    local high = readU32(r)
    if low == nil or high == nil then return nil end
    return low + high * 4294967296
end

local function readCString(r)
    while true do
        local zero = string.find(r.buf, "\0", r.pos, true)
        if zero ~= nil then
            local s = string.sub(r.buf, r.pos, zero - 1)
            r.pos = zero + 1
            return s
        end
        if #r.buf - r.pos + 1 > MAX_STRING then return nil end
        if not need(r, #r.buf - r.pos + 2) then return nil end
    end
end

local function skipHeader(r)
    if readBytes(r, 4) ~= "GMAD" then
        return "not a GMA file (bad magic)"
    end

    local version = readU8(r)
    if version == nil or version > MAX_VERSION then
        return "unsupported GMA version " .. tostring(version)
    end

    if readBytes(r, 16) == nil then
        return "truncated header"
    end

    if version > 1 then
        repeat
            local s = readCString(r)
            if s == nil then return "truncated header" end
        until s == ""
    end

    local title = readCString(r)
    local description = readCString(r)
    local author = readCString(r)
    if title == nil or description == nil or author == nil or readU32(r) == nil then
        return "truncated header"
    end
    return nil
end

-- Returns entries ({ name, size, offset }) and the data start, or nil, reason.
-- Every read is bounds-checked: a corrupt file never throws.
local function parseIndex(f)
    f:Seek(0)
    local r = newReader(f)

    local problem = skipHeader(r)
    if problem ~= nil then return nil, problem end

    local entries = {}
    local offset = 0
    while true do
        local number = readU32(r)
        if number == nil then return nil, "truncated file index" end
        if number == 0 then break end

        local name = readCString(r)
        local size = readU64(r)
        local crc = readU32(r)
        if name == nil or size == nil or crc == nil then
            return nil, "truncated file index"
        end

        entries[#entries + 1] = { name = name, size = size, offset = offset }
        offset = offset + size

        if #entries > MAX_ENTRIES then
            return nil, "too many entries (corrupt file?)"
        end
    end

    local dataStart = tell(r)
    if dataStart + offset > f:Size() then
        return nil, "file data shorter than its index (truncated .gma)"
    end
    return entries, dataStart
end

function Gma.Fingerprint(data)
    return #data .. ":" .. util.CRC(data)
end

-- Path relative to lua/ (original casing) -> "size:crc", or nil, reason.
-- Also runs inside a DownloadUGC callback, where it must finish in one go:
-- CheckBudget does nothing outside the scan coroutine.
function Gma.ReadLuaFingerprints(f)
    local entries, dataStart = parseIndex(f)
    if entries == nil then return nil, dataStart end

    local fingerprints = {}
    for _, entry in ipairs(entries) do
        local lower = string.lower(entry.name)
        if string.sub(lower, 1, 4) == "lua/" and string.sub(lower, -4) == ".lua" then
            local data = ""
            if entry.size > 0 then
                f:Seek(dataStart + entry.offset)
                data = f:Read(entry.size)
            end
            if data == nil or #data ~= entry.size then
                return nil, "could not read " .. entry.name
            end

            fingerprints[string.sub(entry.name, 5)] = Gma.Fingerprint(data)
            CD.Scanner.CheckBudget()
        end
    end
    return fingerprints
end
