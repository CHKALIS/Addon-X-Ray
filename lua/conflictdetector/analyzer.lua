-- Path index, content comparison and classification of every shared path.

local CD = ConflictDetector
local Sources = CD.Sources
local Scanner = CD.Scanner
local Report = CD.Report
local Fingerprints = CD.Fingerprints

local Analyzer = {}
CD.Analyzer = Analyzer

local KIND_ORDER = {
    [Sources.KIND_BASE]     = 1,
    [Sources.KIND_FOLDER]   = 2,
    [Sources.KIND_WORKSHOP] = 3,
}

local function compareCopies(a, b)
    local ka, kb = KIND_ORDER[a.source.kind], KIND_ORDER[b.source.kind]
    if ka ~= kb then return ka < kb end
    return string.lower(a.source.name) < string.lower(b.source.name)
end

local function addCopy(index, source, rel, fp)
    local key = string.lower(rel)
    local copies = index[key]
    if copies == nil then
        copies = {}
        index[key] = copies
    end

    -- A source's files are added together: the same source again means the
    -- same file with another casing.
    local last = copies[#copies]
    if last ~= nil and last.source == source then return false end

    copies[#copies + 1] = { source = source, rel = rel, fp = fp }
    source.keys[key] = true
    return true
end

-- index[lowercased path relative to lua/] = { { source, rel, fp }, ... }.
-- Loose files get their fingerprint later, only if the path is shared.
function Analyzer.BuildIndex(sources)
    local index = {}
    local totalFiles = 0

    for i, source in ipairs(sources) do
        source.fileCount = 0
        source.keys = {}

        local function add(rel, fp)
            if addCopy(index, source, rel, fp) then
                source.fileCount = source.fileCount + 1
            end
        end

        if source.kind == Sources.KIND_WORKSHOP then
            for rel, fp in pairs(source.fingerprints) do
                add(rel, fp)
            end
            Scanner.CheckBudget()
        else
            Scanner.WalkSource(source, add)
        end

        totalFiles = totalFiles + source.fileCount
        Report.Progress("progress.index", i, #sources)
    end

    return index, totalFiles
end

local function copyFingerprint(copy)
    if copy.fp == nil then
        copy.fp = Fingerprints.Loose(copy.source.luaRoot .. copy.rel, copy.source.pathId)
    end
    return copy.fp
end

-- What the game really loads decides the winner; no ordering rule is assumed.
local function effectiveFingerprint(rel)
    return Fingerprints.Loose("lua/" .. rel, "GAME") or Fingerprints.Loose(rel, "LUA")
end

-- Same content => same variant number. Unreadable copies get their own.
-- Returns fingerprint -> variant.
local function assignVariants(copies)
    local variantOf = {}
    local count = 0

    for _, copy in ipairs(copies) do
        local fp = copyFingerprint(copy)
        if fp == nil then
            count = count + 1
            copy.variant = count
            copy.unreadable = true
        else
            local v = variantOf[fp]
            if v == nil then
                count = count + 1
                v = count
                variantOf[fp] = v
            end
            copy.variant = v
        end
    end

    return variantOf
end

-- "conflicts": 2+ contents among addons; "overrides": addons agree but differ
-- from the base game; "duplicates": all identical.
local function classify(copies)
    local base, addonVariants, count = nil, {}, 0
    for _, copy in ipairs(copies) do
        if copy.source.kind == Sources.KIND_BASE then
            base = copy
        elseif not addonVariants[copy.variant] then
            addonVariants[copy.variant] = true
            count = count + 1
        end
    end

    if count >= 2 then
        return "conflicts", base ~= nil
    elseif base ~= nil and not addonVariants[base.variant] then
        return "overrides"
    end
    return "duplicates"
end

-- resolve(rel) -> fingerprint replaces the GAME lookup; only demo.lua passes one.
function Analyzer.Analyze(index, resolve)
    resolve = resolve or effectiveFingerprint

    local keys, uniquePaths = {}, 0
    for key, copies in pairs(index) do
        uniquePaths = uniquePaths + 1
        if #copies >= 2 then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)

    local result = { conflicts = {}, overrides = {}, duplicates = {}, uniquePaths = uniquePaths }

    for i, key in ipairs(keys) do
        local copies = index[key]
        table.sort(copies, compareCopies)

        local variantOf = assignVariants(copies)
        local category, overridesBase = classify(copies)
        local entry = { key = key, path = "lua/" .. copies[1].rel, copies = copies }

        if category ~= "duplicates" then
            entry.overridesBase = overridesBase
            local effective = resolve(copies[1].rel)
            entry.activeVariant = effective ~= nil and variantOf[effective] or nil
        end

        local bucket = result[category]
        bucket[#bucket + 1] = entry

        Report.Progress("progress.compare", i, #keys)
        Scanner.CheckBudget()
    end

    return result
end

-- A title search path only lists the files the addon wins, so an addon whose
-- .gma has Lua files but whose title shows none of them loads no Lua at all.
function Analyzer.FindMasked(sources)
    local masked = {}
    for _, source in ipairs(sources) do
        if source.kind == Sources.KIND_WORKSHOP and source.visibleCount == 0
            and (source.luaCount or 0) > 0 then
            masked[#masked + 1] = source
        end
    end
    return masked
end
