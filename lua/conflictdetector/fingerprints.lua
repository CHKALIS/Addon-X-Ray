-- Lua fingerprints ("size:crc") of every Workshop addon: from the cache, else
-- by opening the .gma, else through steamworks.DownloadUGC.

local CD = ConflictDetector
local Gma = CD.Gma
local Cache = CD.Cache
local Scanner = CD.Scanner
local Report = CD.Report
local T = CD.T

local Fingerprints = {}
CD.Fingerprints = Fingerprints

Fingerprints.MAX_IN_FLIGHT = 4
Fingerprints.UGC_TIMEOUT = 30 -- seconds

-- Loose file (folder addon, base game, GAME resolution), or nil if unreadable.
function Fingerprints.Loose(path, pathId)
    local f = file.Open(path, "rb", pathId)
    if f ~= nil then
        local size = f:Size()
        local data = ""
        if size > 0 then
            data = f:Read(size)
        end
        f:Close()
        if data ~= nil then return Gma.Fingerprint(data) end
    end

    -- file.Open may not handle every path id (e.g. "LUA").
    local data = file.Read(path, pathId)
    if data ~= nil then return Gma.Fingerprint(data) end
    return nil
end

local function accept(source, fingerprints, method, cache)
    source.fingerprints = fingerprints
    source.method = method
    Cache.Put(cache, source.wsid, source.updated, fingerprints)
end

-- Works for the .gma files kept in garrysmod/cache/workshop/ (old .bin addons,
-- addons downloaded from servers).
local function tryDirect(source, cache)
    if not isstring(source.file) or source.file == "" then return false end

    for _, pathId in ipairs({ "MOD", "GAME" }) do
        local f = file.Open(source.file, "rb", pathId)
        if f ~= nil then
            local fingerprints, reason = Gma.ReadLuaFingerprints(f)
            f:Close()
            if fingerprints ~= nil then
                accept(source, fingerprints, "file", cache)
                return true
            end
            source.failReason = T("reason.invalid_gma", reason)
            return false
        end
    end
    return false
end

-- Fills the cache or direct read; returns the sources left for DownloadUGC.
local function readLocal(sources, cache, stats)
    local canUGC = steamworks ~= nil and steamworks.DownloadUGC ~= nil
    local queue = {}

    for i, source in ipairs(sources) do
        local cached = Cache.Get(cache, source.wsid, source.updated)
        if cached ~= nil then
            source.fingerprints = cached
            source.method = "cache"
            stats.fromCache = stats.fromCache + 1
        elseif tryDirect(source, cache) then
            stats.fromFile = stats.fromFile + 1
        elseif source.failReason == nil then
            if not source.downloaded then
                source.failReason = T("reason.not_downloaded")
            elseif not canUGC then
                source.failReason = T("reason.no_ugc")
            elseif not isstring(source.wsid) or source.wsid == "0" then
                source.failReason = T("reason.no_wsid")
            else
                queue[#queue + 1] = source
            end
        end

        Report.Progress("progress.cache", i, #sources)
        Scanner.CheckBudget()
    end
    return queue
end

-- Only for mounted addons that are already downloaded: it never starts a real
-- download. The callback's File must be read right away: it is closed
-- afterwards and its path cannot be reopened (measured in game).
local function readWithUGC(queue, cache, stats)
    local inFlight, nextIndex, done = 0, 1, 0
    local requests = {}

    local function finish(request)
        request.finished = true
        inFlight = inFlight - 1
        done = done + 1
    end

    while nextIndex <= #queue or inFlight > 0 do
        while inFlight < Fingerprints.MAX_IN_FLIGHT and nextIndex <= #queue do
            local source = queue[nextIndex]
            nextIndex = nextIndex + 1

            local request = { source = source, start = SysTime(), finished = false }
            requests[#requests + 1] = request
            inFlight = inFlight + 1

            steamworks.DownloadUGC(source.wsid, function(_, f)
                if request.finished then return end -- timed out
                finish(request)

                local t0 = SysTime()
                if f == nil then
                    source.failReason = T("reason.ugc_no_file")
                else
                    local fingerprints, reason = Gma.ReadLuaFingerprints(f)
                    if fingerprints ~= nil then
                        accept(source, fingerprints, "DownloadUGC", cache)
                        stats.fromUGC = stats.fromUGC + 1
                    else
                        source.failReason = T("reason.invalid_gma", reason)
                    end
                end
                stats.ugcMaxMs = math.max(stats.ugcMaxMs, (SysTime() - t0) * 1000)
            end)
        end

        Scanner.WaitFrame()

        local now = SysTime()
        for _, request in ipairs(requests) do
            if not request.finished and now - request.start > Fingerprints.UGC_TIMEOUT then
                finish(request)
                request.source.failReason = T("reason.ugc_timeout", Fingerprints.UGC_TIMEOUT)
            end
        end

        if #queue > 0 then
            Report.Progress("progress.ugc", done, #queue)
        end
    end
end

-- Sets source.fingerprints or source.failReason. Runs inside the scan job.
function Fingerprints.FetchAll(sources, cache, stats)
    stats.fromCache, stats.fromFile, stats.fromUGC, stats.ugcMaxMs = 0, 0, 0, 0
    readWithUGC(readLocal(sources, cache, stats), cache, stats)
end
