-- Console output. Colors only reinforce the text (tags in capitals, "<== ACTIVE").

local CD = ConflictDetector
local T = CD.T
local Report = {}
CD.Report = Report

local COLOR_TAG    = Color(80, 180, 255)
local COLOR_TEXT   = Color(225, 225, 225)
local COLOR_DIM    = Color(160, 160, 160)
local COLOR_TITLE  = Color(255, 255, 255)
local COLOR_BAD    = Color(255, 110, 110)
local COLOR_WARN   = Color(255, 190, 60)
local COLOR_GOOD   = Color(110, 220, 110)

local TAG = "[Addon X-Ray] "

local PROGRESS_INTERVAL = 1 -- seconds between two progress lines
local lastProgress = 0
local silent = false

-- { phase = lang key, done, total }, read by the window even in silent mode.
Report.progress = nil

function Report.SetSilent(value)
    silent = value and true or false
end

local function line(...)
    MsgC(...)
    MsgC("\n")
end

function Report.Info(text)
    if silent then return end
    line(COLOR_TAG, TAG, COLOR_TEXT, text)
end

-- Printed even in silent mode.
function Report.Error(text)
    line(COLOR_TAG, TAG, COLOR_BAD, text)
end

function Report.Progress(phase, done, total)
    Report.progress = { phase = phase, done = done, total = total }
    if silent then return end

    local now = SysTime()
    if done < total and now - lastProgress < PROGRESS_INTERVAL then return end
    lastProgress = now
    line(COLOR_TAG, TAG, COLOR_DIM, string.format("%s: %d/%d", T(phase), done, total))
end

-- Same letter = identical content.
local function variantLetter(v)
    if v <= 26 then return string.char(64 + v) end
    return "#" .. v
end

local function header(text, color)
    line(color, "\n---- " .. text .. " ----")
end

local function printEntry(entry)
    line(COLOR_TITLE, "  " .. entry.path)

    local active = entry.activeVariant
    local activeCount = 0
    for _, copy in ipairs(entry.copies) do
        if active ~= nil and copy.variant == active then
            activeCount = activeCount + 1
        end
    end

    for _, copy in ipairs(entry.copies) do
        local label = "      [" .. variantLetter(copy.variant) .. "] " .. CD.Sources.Label(copy.source)
        if copy.unreadable then
            line(COLOR_TEXT, label, COLOR_WARN, "  " .. T("entry.unreadable"))
        elseif active ~= nil and copy.variant == active then
            local marker = activeCount > 1 and T("entry.active_identical") or T("entry.active")
            line(COLOR_TEXT, label, COLOR_GOOD, "  " .. marker)
        else
            line(COLOR_TEXT, label)
        end
    end

    if active == nil then
        line(COLOR_WARN, "      " .. T("entry.unknown"))
    end
    if entry.overridesBase then
        line(COLOR_DIM, "      " .. T("entry.also_base"))
    end
end

function Report.PairTag(pair)
    local key = "tag." .. pair.adviceKind
    local color = pair.adviceKind == "conflict" and COLOR_BAD or COLOR_WARN
    return T(key), color
end

local function printEntries(title, entries, color)
    header(title, color)
    if #entries == 0 then
        line(COLOR_GOOD, "  " .. T("report.none"))
    end
    for _, entry in ipairs(entries) do
        printEntry(entry)
    end
end

function Report.Print(result)
    local sep = string.rep("=", 72)
    local stats = result.stats

    line(COLOR_TAG, "\n" .. sep)
    line(COLOR_TAG, " " .. T("report.title", CD.VERSION))
    line(COLOR_TAG, sep)
    line(COLOR_WARN, " " .. T("report.reliability"))
    line(COLOR_DIM, " " .. T("report.context", game.SinglePlayer() and T("context.sp") or T("context.mp")))
    line(COLOR_DIM, " " .. T("report.scanned", #result.sources, stats.workshopScanned, stats.folders,
        result.fileCount, result.uniquePaths))
    line(COLOR_DIM, " " .. T("report.ignored", stats.notMounted, stats.noLua, #result.skipped))
    line(COLOR_DIM, " " .. T("report.gma", stats.fromCache, stats.fromFile, stats.fromUGC, math.floor(stats.ugcMaxMs)))
    line(COLOR_DIM, " " .. T("report.took", CD.FormatSeconds(result.elapsed, 2), result.frames))

    header(T("report.pairs", #result.pairs), COLOR_TITLE)
    if #result.pairs == 0 then
        line(COLOR_GOOD, "  " .. T("report.no_pairs"))
    end
    for i, pair in ipairs(result.pairs) do
        local tag, tagColor = Report.PairTag(pair)
        line(COLOR_TEXT, string.format("  %d. ", i), tagColor, "[" .. tag .. "] ",
            COLOR_TITLE, CD.Sources.Label(pair.a), COLOR_DIM, "  " .. T("report.vs") .. "  ",
            COLOR_TITLE, CD.Sources.Label(pair.b))
        line(COLOR_DIM, "      " .. T("report.pair_counts", pair.conflictFiles, pair.shared))
        line(tagColor, "      -> " .. CD.Summary.Advice(pair))
    end

    local ignored = result.ignoredPairs or {}
    if #ignored > 0 then
        header(T("ui.section_ignored", #ignored), COLOR_DIM)
        for _, pair in ipairs(ignored) do
            line(COLOR_DIM, "  " .. CD.Sources.Label(pair.a) .. "  " .. T("report.vs") .. "  " .. CD.Sources.Label(pair.b))
        end
        line(COLOR_DIM, "  " .. T("ui.ignored_help"))
    end

    line(COLOR_DIM, "\n " .. T("report.details"))

    printEntries(T("report.conflicts", #result.conflicts), result.conflicts, COLOR_BAD)
    printEntries(T("report.overrides", #result.overrides), result.overrides, COLOR_WARN)

    if #result.masked > 0 then
        header(T("report.masked", #result.masked), COLOR_BAD)
        line(COLOR_DIM, "  " .. T("report.masked_help"))
        for _, source in ipairs(result.masked) do
            line(COLOR_TEXT, "  " .. CD.Sources.Label(source),
                COLOR_DIM, "  - " .. T("report.masked_count", source.luaCount or 0))
        end
    end

    if #result.skipped > 0 then
        header(T("report.skipped", #result.skipped), COLOR_WARN)
        for _, info in ipairs(result.skipped) do
            line(COLOR_TEXT, "  " .. T("label.workshop", info.name, info.wsid or "?"))
            line(COLOR_DIM, "      " .. info.reason)
        end
    end

    -- Listed by conflictdetector_duplicates only.
    header(T("report.duplicates", #result.duplicates), COLOR_DIM)
    if #result.duplicates > 0 then
        line(COLOR_DIM, "  " .. T("report.duplicates_hint"))
    end

    line(COLOR_TAG, "\n" .. sep)
    line(COLOR_TITLE, " " .. T("report.summary", #result.pairs, #result.conflicts, #result.overrides,
        #result.masked, #result.duplicates, #result.skipped))
    line(COLOR_TAG, sep)
end

function Report.PrintSources(result)
    header(T("sources.base_header"), COLOR_TAG)
    for _, source in ipairs(result.sources) do
        if source.kind ~= CD.Sources.KIND_WORKSHOP then
            line(COLOR_TEXT, "  " .. CD.Sources.Label(source),
                COLOR_DIM, "  - " .. T("sources.files", source.fileCount or 0))
        end
    end

    header(T("sources.addons", #result.catalog), COLOR_TAG)
    for _, entry in ipairs(result.catalog) do
        local label = "  " .. T("label.workshop", entry.title, entry.wsid or "?")
        local source = entry.source

        if source == nil then
            line(COLOR_TEXT, label, COLOR_WARN, "  - " .. T("status.not_mounted"))
        elseif source.status == "scanned" then
            -- "won": files seen through the addon's title, i.e. the ones it really provides.
            local won = source.visibleCount ~= nil
                and T("sources.won", source.visibleCount)
                or T("sources.won_unknown", tostring(source.titleNote))
            local color = source.visibleCount == 0 and COLOR_WARN or COLOR_GOOD
            line(COLOR_TEXT, label, color, "  - " .. T("sources.line",
                source.luaCount or 0, won, tostring(source.method)))
        else
            line(COLOR_TEXT, label, COLOR_WARN, "  - " .. tostring(source.statusText))
        end
    end
end

function Report.PrintDuplicates(result)
    header(T("report.duplicates_list", #result.duplicates), COLOR_DIM)
    for _, entry in ipairs(result.duplicates) do
        local names = {}
        for i, copy in ipairs(entry.copies) do
            names[i] = CD.Sources.Label(copy.source)
        end
        line(COLOR_TITLE, "  " .. entry.path)
        line(COLOR_DIM, "      " .. table.concat(names, ", "))
    end
end
