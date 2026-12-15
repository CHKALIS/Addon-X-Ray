-- "Copy report": a text summary of the last scan for the clipboard, in the
-- window's language or in English. At most MAX_CHARS characters (one Discord
-- message): fewer files per pair first, then fewer pairs.

local CD = ConflictDetector
local Sources = CD.Sources

local CopyReport = {}
CD.CopyReport = CopyReport

CopyReport.MAX_CHARS = 2000
local FILE_STEPS = { 10, 5, 3, 1, 0 } -- files per pair, tried in turn

local T = CD.T

local function charCount(text)
    local _, continuation = string.gsub(text, "[\128-\191]", "")
    return #text - continuation
end

local function firstChars(text, count)
    local out, n = {}, 0
    for c in string.gmatch(text, "[%z\1-\127\194-\244][\128-\191]*") do
        if n >= count then break end
        n = n + 1
        out[n] = c
    end
    return table.concat(out)
end

-- Names without Workshop IDs: they are on the pair's line.
local function activeText(entry)
    if entry.activeVariant == nil then return T("ui.file_unknown") end
    local names, seen = {}, {}
    for _, copy in ipairs(entry.copies) do
        if copy.variant == entry.activeVariant and not seen[copy.source] then
            seen[copy.source] = true
            names[#names + 1] = copy.source.kind == Sources.KIND_BASE and Sources.Label(copy.source) or copy.source.name
        end
    end
    return T("ui.file_active", table.concat(names, ", "))
end

local function fileLines(out, entries, limit, indent)
    for i, entry in ipairs(entries) do
        if i > limit then
            out[#out + 1] = indent .. T("graph.more_files", #entries - limit)
            break
        end
        out[#out + 1] = indent .. "- " .. entry.path .. " - " .. activeText(entry)
    end
end

local function dateText(time)
    if time == nil then return "?" end
    -- "*t" only: the wiki warns some format flags crash the game on Windows.
    local d = os.date("*t", time)
    return string.format("%04d-%02d-%02d %02d:%02d", d.year, d.month, d.day, d.hour, d.min)
end

local function build(result, fileLimit, pairLimit)
    local stats = result.stats
    local out = {}
    out[#out + 1] = T("report.title", CD.VERSION) .. " (" .. dateText(result.finishedAt) .. ")"
    out[#out + 1] = T("clear.checked", stats.workshopMounted, stats.folders, result.fileCount or 0)
    out[#out + 1] = T("ui.counters", #result.pairs, #result.conflicts, #result.masked, #result.overrides)

    if #result.pairs == 0 and #result.overrides == 0 then
        out[#out + 1] = ""
        out[#out + 1] = T("clear.title")
    end

    for i, pair in ipairs(result.pairs) do
        if i > pairLimit then
            out[#out + 1] = ""
            out[#out + 1] = T("copy.more_pairs", #result.pairs - pairLimit)
            break
        end
        out[#out + 1] = ""
        out[#out + 1] = string.format("%d. [%s] %s %s %s", i, CD.Report.PairTag(pair),
            Sources.Label(pair.a), T("report.vs"), Sources.Label(pair.b))
        out[#out + 1] = "   " .. T("report.pair_counts", pair.conflictFiles, pair.shared)
        out[#out + 1] = "   " .. CD.Summary.Advice(pair)
        if fileLimit > 0 and #pair.files > 0 then
            fileLines(out, pair.files, fileLimit, "   ")
        end
    end

    if #result.overrides > 0 then
        out[#out + 1] = ""
        out[#out + 1] = T("report.overrides", #result.overrides)
        if fileLimit > 0 then fileLines(out, result.overrides, fileLimit, "") end
    end

    local ignored = result.ignoredPairs or {}
    if #ignored > 0 then
        out[#out + 1] = ""
        out[#out + 1] = T("copy.ignored", #ignored)
    end

    out[#out + 1] = ""
    out[#out + 1] = CD.TEnglish("copy.footer", CD.WORKSHOP_ID)
    return table.concat(out, "\n")
end

local function fit(result, withFiles)
    local pairCount = #result.pairs
    for _, limit in ipairs(FILE_STEPS) do
        if withFiles or limit == 0 then
            local text = build(result, limit, pairCount)
            if charCount(text) <= CopyReport.MAX_CHARS then return text end
        end
    end
    for pairLimit = pairCount - 1, 1, -1 do
        local text = build(result, 0, pairLimit)
        if charCount(text) <= CopyReport.MAX_CHARS then return text end
    end
    -- Very long addon names: cut, keeping the footer.
    local footer = "\n" .. CD.TEnglish("copy.footer", CD.WORKSHOP_ID)
    local body = build(result, 0, 1)
    return firstChars(body, CopyReport.MAX_CHARS - charCount(footer) - 4) .. "\n..." .. footer
end

function CopyReport.Build(result, withFiles, code)
    local ok, text = CD.Lang.WithLanguage(code or CD.Lang.Current(), fit, result, withFiles)
    if not ok then
        ErrorNoHalt(tostring(text) .. "\n")
        return nil
    end
    return text
end

function CopyReport.Copy(result, withFiles, code)
    if result == nil then return false end
    local text = CopyReport.Build(result, withFiles, code)
    if text == nil then return false end
    SetClipboardText(text)
    return true
end
