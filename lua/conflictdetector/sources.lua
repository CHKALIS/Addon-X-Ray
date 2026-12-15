-- Every place that can provide files under lua/: the base game, folder addons
-- and mounted Workshop addons.

local CD = ConflictDetector
local T = CD.T
local Sources = {}
CD.Sources = Sources

Sources.KIND_BASE     = "base"
Sources.KIND_FOLDER   = "folder"
Sources.KIND_WORKSHOP = "workshop"

-- "MOD" is strictly garrysmod/: it ignores addons and VPKs.
local function collectBase(sources)
    if file.IsDir("lua", "MOD") then
        sources[#sources + 1] = {
            kind    = Sources.KIND_BASE,
            name    = "Garry's Mod base game",
            pathId  = "MOD",
            luaRoot = "lua/",
        }
    end
end

local function readFolderTitle(dir)
    local json = file.Read("addons/" .. dir .. "/addon.json", "MOD")
    if json == nil then return nil end

    local data = util.JSONToTable(json)
    if istable(data) and isstring(data.title) and data.title ~= "" then
        return data.title
    end
    return nil
end

-- engine.GetAddons() does not list folder addons.
local function collectFolders(sources, stats)
    local _, dirs = file.Find("addons/*", "MOD")
    if dirs == nil then return end

    for _, dir in ipairs(dirs) do
        if file.IsDir("addons/" .. dir .. "/lua", "MOD") then
            local title = readFolderTitle(dir)
            sources[#sources + 1] = {
                kind    = Sources.KIND_FOLDER,
                title   = title or dir,
                name    = title and (title .. " (addons/" .. dir .. ")") or ("addons/" .. dir),
                pathId  = "MOD",
                luaRoot = "addons/" .. dir .. "/lua/",
            }
            stats.folders = stats.folders + 1
        end
        CD.Scanner.CheckBudget()
    end
end

-- The title doubles as a search path that shows the files the addon wins.
-- Returns nil, or the reason it cannot be used.
local function titleProblem(title, titleCount)
    if title == nil or title == "" then
        return T("title.none")
    elseif titleCount[title] > 1 then
        return T("title.shared", titleCount[title])
    end
    -- file.Find returns nil for an invalid search path (the title inside the
    -- .gma may differ from the Workshop one).
    local files, dirs = file.Find("*", title)
    if files == nil or (#files == 0 and #dirs == 0) then
        return T("title.unusable")
    end
    return nil
end

local function collectWorkshop(sources, stats, catalog)
    local addons = engine.GetAddons() or {}

    local titleCount = {}
    for _, addon in ipairs(addons) do
        if addon.mounted and isstring(addon.title) then
            titleCount[addon.title] = (titleCount[addon.title] or 0) + 1
        end
    end

    for _, addon in ipairs(addons) do
        local title = isstring(addon.title) and addon.title or nil
        -- The wiki shows wsid as a number; steamworks.* wants strings.
        local wsid = addon.wsid ~= nil and tostring(addon.wsid) or nil

        if not addon.mounted then
            stats.notMounted = stats.notMounted + 1
            catalog[#catalog + 1] = { title = title or "?", wsid = wsid }
        else
            stats.workshopMounted = stats.workshopMounted + 1

            local source = {
                kind       = Sources.KIND_WORKSHOP,
                name       = (title ~= nil and title ~= "") and title or T("label.untitled", tostring(wsid)),
                wsid       = wsid,
                file       = addon.file,
                updated    = addon.updated,
                downloaded = addon.downloaded == true,
                luaRoot    = "lua/",
            }
            source.titleNote = titleProblem(title, titleCount)
            if source.titleNote == nil then
                source.pathId = title
            end

            sources[#sources + 1] = source
            catalog[#catalog + 1] = { title = source.name, wsid = wsid, source = source }
        end

        CD.Scanner.CheckBudget()
    end
end

-- Returns sources, stats, and one catalog entry per addon of engine.GetAddons().
function Sources.Collect()
    local sources, catalog = {}, {}
    local stats = { workshopMounted = 0, notMounted = 0, noLua = 0, folders = 0 }

    collectBase(sources)
    collectFolders(sources, stats)
    collectWorkshop(sources, stats, catalog)

    return sources, stats, catalog
end

function Sources.Workshop(sources)
    local list = {}
    for _, source in ipairs(sources) do
        if source.kind == Sources.KIND_WORKSHOP then
            list[#list + 1] = source
        end
    end
    return list
end

-- Lowercased paths seen through the title, i.e. the files the addon wins.
local function countVisible(source)
    local visible, count = {}, 0
    CD.Scanner.WalkSource(source, function(rel)
        visible[string.lower(rel)] = true
        count = count + 1
    end)
    source.visible = visible
    source.visibleCount = count
end

-- After fingerprints.lua: drops unreadable or Lua-less Workshop addons and
-- returns the sources to index.
function Sources.Finalize(sources, skipped, stats)
    local kept = {}

    for _, source in ipairs(sources) do
        if source.kind ~= Sources.KIND_WORKSHOP then
            kept[#kept + 1] = source
        elseif source.fingerprints == nil then
            local reason = source.failReason or T("reason.unknown")
            source.status = "skipped"
            source.statusText = T("status.skipped", reason)
            skipped[#skipped + 1] = { name = source.name, wsid = source.wsid, reason = reason }
        else
            source.luaCount = table.Count(source.fingerprints)
            if source.luaCount == 0 then
                source.status = "no_lua"
                source.statusText = T("status.no_lua")
                stats.noLua = stats.noLua + 1
            else
                source.status = "scanned"
                kept[#kept + 1] = source
                if source.pathId ~= nil then
                    countVisible(source)
                end
            end
        end
        CD.Scanner.CheckBudget()
    end

    return kept
end

function Sources.Label(source)
    if source.kind == Sources.KIND_WORKSHOP then
        return T("label.workshop", source.name, source.wsid or "?")
    elseif source.kind == Sources.KIND_FOLDER then
        return T("label.folder", source.name)
    end
    return T("label.base")
end
