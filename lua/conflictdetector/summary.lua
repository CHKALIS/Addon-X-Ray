-- Groups conflicting files by pair of addons and words the advice.
-- A conflict pairs the addon providing the active copy (the "owner") with each
-- addon whose copy differs; a masked addon is paired with its main provider.
-- The base game stays in its own section.

local CD = ConflictDetector
local Sources = CD.Sources
local Scanner = CD.Scanner

local Summary = {}
CD.Summary = Summary

-- Sharing this much of the smaller one's Lua files => two versions of one addon.
Summary.FAMILY_RATIO = 0.8
Summary.FAMILY_MIN_SHARED = 3

local function titleOf(source)
    return source.title or source.name
end

local function normalizeTitle(title)
    local t = string.lower(title)
    t = string.gsub(t, "[%p%c]", " ")
    t = string.gsub(t, "%s+", " ")
    return string.match(t, "^%s*(.-)%s*$")
end

-- "Wiremod" / "Wiremod Canary": one title contains the other.
local function similarTitles(a, b)
    local na, nb = normalizeTitle(a), normalizeTitle(b)
    if #na < 4 or #nb < 4 then return na == nb end
    return string.find(na, nb, 1, true) ~= nil or string.find(nb, na, 1, true) ~= nil
end

-- True if the path shows through the addon's title, i.e. the addon wins it.
local function winsPath(source, key)
    return source.kind == Sources.KIND_WORKSHOP and source.visible ~= nil and source.visible[key] == true
end

-- When several copies hold the active content, the one that wins the path
-- through its title is the real provider, else a non-Workshop copy.
-- nil if the active copy is unknown or the base game's.
local function findOwner(entry)
    if entry.activeVariant == nil then return nil end

    local active = {}
    for _, copy in ipairs(entry.copies) do
        if copy.variant == entry.activeVariant then
            active[#active + 1] = copy.source
        end
    end

    local owner = active[1]
    if #active > 1 then
        owner = nil
        for _, source in ipairs(active) do
            if winsPath(source, entry.key) then
                owner = source
                break
            end
        end
        if owner == nil then
            for _, source in ipairs(active) do
                if source.kind ~= Sources.KIND_WORKSHOP then
                    owner = source
                    break
                end
            end
        end
        owner = owner or active[1]
    end

    if owner == nil or owner.kind == Sources.KIND_BASE then return nil end
    return owner
end

local function getPair(state, a, b)
    if a.uid > b.uid then a, b = b, a end
    local key = a.uid .. ":" .. b.uid
    local pair = state.byKey[key]
    if pair == nil then
        pair = { a = a, b = b, conflictFiles = 0, files = {}, wins = {}, unknownWinner = 0, shared = 0 }
        state.byKey[key] = pair
        state.list[#state.list + 1] = pair
    end
    return pair
end

-- Counts the file once per pair; returns the pair the first time only.
local function countFile(state, counted, a, b, entry)
    local pair = getPair(state, a, b)
    if counted[pair] then return nil end
    counted[pair] = true
    pair.conflictFiles = pair.conflictFiles + 1
    pair.files[#pair.files + 1] = entry
    return pair
end

local function addConflictPairs(state, entry)
    local owner = findOwner(entry)
    local counted = {}

    if owner ~= nil then
        for _, copy in ipairs(entry.copies) do
            local source = copy.source
            if source ~= owner and source.kind ~= Sources.KIND_BASE and copy.variant ~= entry.activeVariant then
                local pair = countFile(state, counted, owner, source, entry)
                if pair ~= nil then
                    pair.wins[owner] = (pair.wins[owner] or 0) + 1
                end
            end
        end
        return
    end

    -- Winner unknown: every two addon copies with different content.
    local copies = entry.copies
    for i = 1, #copies do
        for j = i + 1, #copies do
            local c1, c2 = copies[i], copies[j]
            if c1.source.kind ~= Sources.KIND_BASE and c2.source.kind ~= Sources.KIND_BASE
                and c1.source ~= c2.source and c1.variant ~= c2.variant then
                local pair = countFile(state, counted, c1.source, c2.source, entry)
                if pair ~= nil then
                    pair.unknownWinner = pair.unknownWinner + 1
                end
            end
        end
    end
end

local function providerOf(index, key, masked)
    for _, copy in ipairs(index[key]) do
        if copy.source ~= masked and winsPath(copy.source, key) then
            return copy.source
        end
    end
    for _, copy in ipairs(index[key]) do
        if copy.source ~= masked and copy.source.kind == Sources.KIND_FOLDER then
            return copy.source
        end
    end
    return nil
end

-- The main provider of the masked addon's files gets the pair; the others
-- are only counted.
local function addMaskedPair(state, index, masked)
    local count, total = {}, 0

    for key in pairs(masked.keys) do
        total = total + 1
        local provider = providerOf(index, key, masked)
        if provider ~= nil then
            count[provider] = (count[provider] or 0) + 1
        end
    end

    local main, best, others = nil, 0, 0
    for source, n in pairs(count) do
        if n > best then main, best = source, n end
    end
    if main == nil then return end
    for source in pairs(count) do
        if source ~= main then others = others + 1 end
    end

    local pair = getPair(state, main, masked)
    pair.masked = { source = masked, by = main, count = best, total = total, others = others }
end

local function countShared(pair)
    local small, big = pair.a, pair.b
    if (small.fileCount or 0) > (big.fileCount or 0) then small, big = big, small end

    local shared = 0
    for key in pairs(small.keys) do
        if big.keys[key] then shared = shared + 1 end
    end
    return shared, math.max(1, small.fileCount or 0)
end

-- Built when displayed, so the advice follows the current language.
local function maskedSentence(m)
    local who, by = titleOf(m.source), titleOf(m.by)
    if m.count >= m.total then
        return CD.T("advice.masked_all", who, by, m.total)
    end
    return CD.T("advice.masked_part", who, by, m.count, m.total, m.others)
end

local function winnerSentences(pair, parts)
    local wa, wb = pair.wins[pair.a] or 0, pair.wins[pair.b] or 0
    if wa > 0 and wb > 0 then
        parts[#parts + 1] = CD.T("advice.win_both", titleOf(pair.a), wa, titleOf(pair.b), wb)
    elseif wa > 0 or wb > 0 then
        local winner = wa > 0 and pair.a or pair.b
        local key = pair.unknownWinner > 0 and "advice.win_some" or "advice.win_all"
        parts[#parts + 1] = CD.T(key, titleOf(winner), math.max(wa, wb))
    end
    if pair.unknownWinner > 0 then
        parts[#parts + 1] = CD.T("advice.win_unknown", pair.unknownWinner)
    end
end

-- Also the tag of the pair.
local function adviceKind(pair)
    if pair.family then return "family" end
    if pair.masked ~= nil then return "masked" end
    return "conflict"
end

-- Most important sentence first.
function Summary.AdviceParts(pair)
    local parts = {}
    local kind = pair.adviceKind

    if kind == "family" then
        parts[#parts + 1] = CD.T("advice.family")
        if pair.conflictFiles > 0 then winnerSentences(pair, parts) end
        if pair.masked ~= nil then parts[#parts + 1] = maskedSentence(pair.masked) end
    elseif kind == "masked" then
        parts[#parts + 1] = maskedSentence(pair.masked)
        if pair.conflictFiles > 0 then winnerSentences(pair, parts) end
    else
        parts[#parts + 1] = CD.T("advice.conflict")
        winnerSentences(pair, parts)
    end
    return parts
end

function Summary.Advice(pair)
    return (string.gsub(table.concat(Summary.AdviceParts(pair), " "), "%s+", " "))
end

-- Most conflicting files first, then masked pairs, then most shared files.
local function comparePairs(p1, p2)
    if p1.conflictFiles ~= p2.conflictFiles then return p1.conflictFiles > p2.conflictFiles end
    local m1, m2 = p1.masked ~= nil, p2.masked ~= nil
    if m1 ~= m2 then return m1 end
    if p1.shared ~= p2.shared then return p1.shared > p2.shared end
    return p1.a.uid < p2.a.uid or (p1.a.uid == p2.a.uid and p1.b.uid < p2.b.uid)
end

function Summary.Build(result, index, sources)
    for i, source in ipairs(sources) do
        source.uid = i
    end

    local state = { byKey = {}, list = {} }

    for _, entry in ipairs(result.conflicts) do
        addConflictPairs(state, entry)
        Scanner.CheckBudget()
    end

    for _, masked in ipairs(result.masked) do
        addMaskedPair(state, index, masked)
        Scanner.CheckBudget()
    end

    for _, pair in ipairs(state.list) do
        local shared, smallCount = countShared(pair)
        pair.shared = shared
        pair.family = similarTitles(titleOf(pair.a), titleOf(pair.b))
            or (shared >= Summary.FAMILY_MIN_SHARED and shared >= Summary.FAMILY_RATIO * smallCount)
        pair.adviceKind = adviceKind(pair)
        Scanner.CheckBudget()
    end

    table.sort(state.list, comparePairs)
    return state.list
end
