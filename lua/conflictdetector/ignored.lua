-- "Ignore this pair". A pair is ignored with its conflicting files of that
-- moment: a new conflicting file (or a new masking) brings it back.
-- data/conflictdetector/ignored.json:
-- { version, pairs = { ["<id a>|<id b>"] = { files = { path... }, masked, titles } } }
-- Titles only make the file readable.

local CD = ConflictDetector
local Sources = CD.Sources

local Ignored = {}
CD.Ignored = Ignored

Ignored.PATH = "conflictdetector/ignored.json"
Ignored.VERSION = 1

-- Also the ids of the problems seen by autoscan.lua.
function Ignored.SourceId(source)
    if source.kind == Sources.KIND_WORKSHOP then
        if source.wsid ~= nil then return "ws:" .. tostring(source.wsid) end
        return "title:" .. string.lower(source.title or source.name or "?")
    end
    return "dir:" .. string.lower(source.luaRoot or source.name or "?")
end

function Ignored.PairKey(pair)
    local a, b = Ignored.SourceId(pair.a), Ignored.SourceId(pair.b)
    if a > b then a, b = b, a end
    return a .. "|" .. b
end

local store          -- key -> { files = set of paths, masked, titles }
local demoStore = {} -- never saved: trying the buttons in the demo leaves ignored.json alone

local function load()
    if store ~= nil then return store end
    store = {}
    local json = file.Read(Ignored.PATH, "DATA")
    if json == nil then return store end
    local data = util.JSONToTable(json, false, true) -- keys stay strings
    if not istable(data) or data.version ~= Ignored.VERSION or not istable(data.pairs) then
        return store
    end
    for key, record in pairs(data.pairs) do
        if isstring(key) and istable(record) and istable(record.files) then
            local files = {}
            for _, path in ipairs(record.files) do
                if isstring(path) then files[path] = true end
            end
            store[key] = {
                files = files,
                masked = record.masked == true,
                titles = istable(record.titles) and record.titles or {},
            }
        end
    end
    return store
end

local function save()
    local out = {}
    for key, record in pairs(load()) do
        local files = table.GetKeys(record.files)
        table.sort(files)
        out[key] = { files = files, masked = record.masked, titles = record.titles }
    end
    file.CreateDir("conflictdetector")
    file.Write(Ignored.PATH, util.TableToJSON({ version = Ignored.VERSION, pairs = out }))
end

local function storeOf(result)
    if result.demo then return demoStore end
    return load()
end

local function stillIgnored(record, pair)
    for _, entry in ipairs(pair.files) do
        if not record.files[entry.key] then return false end
    end
    return pair.masked == nil or record.masked
end

-- Returns shown, ignored; forgets (and saves) the pairs that came back.
local function splitPairs(result, allPairs)
    local records = storeOf(result)
    local shown, ignored = {}, {}
    local dropped = false
    for _, pair in ipairs(allPairs) do
        local key = Ignored.PairKey(pair)
        local record = records[key]
        if record ~= nil and stillIgnored(record, pair) then
            ignored[#ignored + 1] = pair
        else
            if record ~= nil then
                records[key] = nil
                dropped = true
            end
            shown[#shown + 1] = pair
        end
    end
    if dropped and not result.demo then save() end
    return shown, ignored
end

local function entriesOf(pairList)
    local set = {}
    for _, pair in ipairs(pairList) do
        for _, entry in ipairs(pair.files) do set[entry] = true end
    end
    return set
end

-- A file is hidden only when every pair about it is ignored. Replaced base
-- game files cannot be ignored: they move to the overrides instead.
local function splitFiles(full, shown, ignored)
    local inShown, inIgnored = entriesOf(shown), entriesOf(ignored)
    local conflicts, overrides = {}, {}
    for _, entry in ipairs(full.overrides) do overrides[#overrides + 1] = entry end

    local moved = false
    for _, entry in ipairs(full.conflicts) do
        if inShown[entry] or not inIgnored[entry] then
            conflicts[#conflicts + 1] = entry
        elseif entry.overridesBase then
            overrides[#overrides + 1] = entry
            moved = true
        end
    end
    if moved then
        table.sort(overrides, function(e1, e2) return e1.key < e2.key end)
    end
    return conflicts, overrides
end

local function visibleMasked(full, ignored)
    local hidden = {}
    for _, pair in ipairs(ignored) do
        if pair.masked ~= nil then hidden[pair.masked.source] = true end
    end
    local masked = {}
    for _, source in ipairs(full.masked) do
        if not hidden[source] then masked[#masked + 1] = source end
    end
    return masked
end

-- Filters the result in place, so every reader sees only what is shown.
-- result.full keeps the complete lists to filter again after a change.
function Ignored.Apply(result)
    local full = result.full
    if full == nil then
        full = {
            pairs = result.pairs,
            conflicts = result.conflicts,
            masked = result.masked,
            overrides = result.overrides,
        }
        result.full = full
    end

    local shown, ignored = splitPairs(result, full.pairs)
    result.pairs = shown
    result.ignoredPairs = ignored
    result.conflicts, result.overrides = splitFiles(full, shown, ignored)
    result.masked = visibleMasked(full, ignored)
end

local function changed(result)
    if not result.demo then save() end
    Ignored.Apply(result)
    hook.Run("ConflictDetector.IgnoredChanged", result)
end

function Ignored.Ignore(result, pair)
    local files = {}
    for _, entry in ipairs(pair.files) do files[entry.key] = true end
    storeOf(result)[Ignored.PairKey(pair)] = {
        files = files,
        masked = pair.masked ~= nil,
        titles = { pair.a.title or pair.a.name, pair.b.title or pair.b.name },
    }
    changed(result)
end

function Ignored.Unignore(result, pair)
    storeOf(result)[Ignored.PairKey(pair)] = nil
    changed(result)
end
