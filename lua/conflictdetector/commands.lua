-- CD.StartScan and the console commands. CD.LastResult holds the last
-- finished scan and survives a Lua refresh.

local CD = ConflictDetector
local T = CD.T
local Report = CD.Report
local Scanner = CD.Scanner

local function scanJob()
    local startTime = SysTime()
    local cache = CD.Cache.Load()

    local sources, stats, catalog = CD.Sources.Collect()
    local workshop = CD.Sources.Workshop(sources)
    CD.Fingerprints.FetchAll(workshop, cache, stats)

    local skipped = {}
    sources = CD.Sources.Finalize(sources, skipped, stats)
    stats.workshopScanned = #CD.Sources.Workshop(sources)

    -- Saved now: reading the .gma files is the expensive part.
    local present = {}
    for _, source in ipairs(workshop) do
        if source.wsid ~= nil then present[source.wsid] = true end
    end
    CD.Cache.Save(cache, present)

    local index, fileCount = CD.Analyzer.BuildIndex(sources)
    local result = CD.Analyzer.Analyze(index)
    result.masked = CD.Analyzer.FindMasked(sources)
    result.pairs = CD.Summary.Build(result, index, sources)
    -- Guarded: a module created while the game runs is only loaded after a map change.
    if CD.Ignored ~= nil then CD.Ignored.Apply(result) end

    result.sources   = sources
    result.skipped   = skipped
    result.stats     = stats
    result.catalog   = catalog
    result.fileCount = fileCount
    result.elapsed   = SysTime() - startTime
    return result
end

-- options: silent (errors only), print (full report), auto (scan on map join).
-- Returns false if a scan is already running.
function CD.StartScan(options)
    options = options or {}
    if Scanner.IsRunning() then
        if not options.silent then Report.Info(T("scan.running")) end
        return false
    end

    Report.SetSilent(options.silent)
    Report.progress = nil
    Report.Info(T("scan.started"))

    local function reset()
        Report.SetSilent(false)
        Report.progress = nil
    end

    Scanner.Start(scanJob,
        function(result)
            reset()
            result.frames = Scanner.GetFramesUsed()
            result.finishedAt = os.time()
            CD.LastResult = result
            if options.print then Report.Print(result) end
            hook.Run("ConflictDetector.ScanFinished", result, options)
        end,
        function(trace)
            reset()
            Report.Error(T("scan.failed"))
            ErrorNoHalt(trace .. "\n")
            hook.Run("ConflictDetector.ScanFailed", trace, options)
        end)
    return true
end

local function withLastResult(show)
    return function()
        if CD.LastResult == nil then
            Report.Info(T("scan.none"))
            return
        end
        show(CD.LastResult)
    end
end

-- Help texts use the language active when the addon loads.
concommand.Add("conflictdetector_scan", function()
    CD.StartScan({ print = true })
end, nil, T("help.scan"))

concommand.Add("conflictdetector_duplicates", withLastResult(Report.PrintDuplicates), nil, T("help.duplicates"))
concommand.Add("conflictdetector_sources", withLastResult(Report.PrintSources), nil, T("help.sources"))

concommand.Add("conflictdetector_clearcache", function()
    if Scanner.IsRunning() then
        Report.Info(T("cache.busy"))
        return
    end
    if CD.Cache.Clear() then
        Report.Info(T("cache.cleared", "data/" .. CD.Cache.PATH))
    else
        Report.Error(T("cache.failed", "data/" .. CD.Cache.PATH))
    end
end, nil, T("help.clearcache"))
