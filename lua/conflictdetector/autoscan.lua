-- Silent scan after joining a map, and a notification for NEW problems only.
-- data/conflictdetector/seen.json keeps the problems of the last scan:
-- "pair:<id a>|<id b>|<kind>" and "base:<lua path>".

local CD = ConflictDetector
local T = CD.T
local AutoScan = {}
CD.AutoScan = AutoScan

AutoScan.CONVAR = "conflictdetector_autoscan"
AutoScan.SEEN_PATH = "conflictdetector/seen.json"
AutoScan.SEEN_VERSION = 1

local AUTOSCAN_DELAY = 10 -- seconds after InitPostEntity, once the map has loaded
local NOTIFY_LENGTH = 10

local autoscanConVar = CreateClientConVar(AutoScan.CONVAR, "1", true, false, T("help.autoscan"), 0, 1)

-- Same as CD.Ignored.PairKey, which may be missing: a module created while
-- the game runs is only loaded after a map change.
local function pairKey(pair)
    if CD.Ignored ~= nil then return CD.Ignored.PairKey(pair) end
    local function id(source)
        if source.kind == CD.Sources.KIND_WORKSHOP then
            if source.wsid ~= nil then return "ws:" .. tostring(source.wsid) end
            return "title:" .. string.lower(source.title or source.name or "?")
        end
        return "dir:" .. string.lower(source.luaRoot or source.name or "?")
    end
    local a, b = id(pair.a), id(pair.b)
    if a > b then a, b = b, a end
    return a .. "|" .. b
end

-- Ignored pairs are not in result.pairs, so a pair that comes back is new.
function AutoScan.ProblemIds(result)
    local ids = {}
    for _, pair in ipairs(result.pairs) do
        ids["pair:" .. pairKey(pair) .. "|" .. pair.adviceKind] = true
    end
    for _, entry in ipairs(result.overrides) do
        ids["base:" .. entry.key] = true
    end
    return ids
end

function AutoScan.LoadSeen()
    local json = file.Read(AutoScan.SEEN_PATH, "DATA")
    if json == nil then return nil end
    local data = util.JSONToTable(json, false, true) -- ids stay strings
    if not istable(data) or data.version ~= AutoScan.SEEN_VERSION or not istable(data.ids) then
        return nil
    end
    local set = {}
    for _, id in ipairs(data.ids) do
        if isstring(id) then set[id] = true end
    end
    return set
end

function AutoScan.SaveSeen(ids)
    local list = {}
    for id in pairs(ids) do list[#list + 1] = id end
    table.sort(list)
    file.CreateDir("conflictdetector")
    file.Write(AutoScan.SEEN_PATH, util.TableToJSON({ version = AutoScan.SEEN_VERSION, ids = list }))
end

function AutoScan.IsEnabled()
    return autoscanConVar ~= nil and autoscanConVar:GetBool()
end

hook.Add("ConflictDetector.ScanFinished", "ConflictDetector.AutoScanCompare", function(result, options)
    local current = AutoScan.ProblemIds(result)
    local seen = AutoScan.LoadSeen() or {}
    AutoScan.SaveSeen(current)

    if not options.auto then return end

    local newCount = 0
    for id in pairs(current) do
        if not seen[id] then newCount = newCount + 1 end
    end
    if newCount == 0 then return end

    local text = T("notify.new", newCount)
    notification.AddLegacy(text, NOTIFY_HINT, NOTIFY_LENGTH)
    CD.Report.Info(text)
end)

-- So that a pair shown again is not announced as new at the next scan.
hook.Add("ConflictDetector.IgnoredChanged", "ConflictDetector.AutoScanSeen", function(result)
    if result.demo or result ~= CD.LastResult then return end
    AutoScan.SaveSeen(AutoScan.ProblemIds(result))
end)

hook.Add("InitPostEntity", "ConflictDetector.AutoScan", function()
    if not AutoScan.IsEnabled() then return end
    timer.Simple(AUTOSCAN_DELAY, function()
        if not AutoScan.IsEnabled() then return end
        CD.StartScan({ silent = true, auto = true })
    end)
end)
