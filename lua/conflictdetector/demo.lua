-- Development only: a fake result for the Workshop screenshots, without
-- anyone's real addons. Every addon is invented; their pictures are not in
-- the Workshop package (the graph then draws its default icon).
-- conflictdetector_demo exists only once conflictdetector_dev is 1, and
-- checks it again on each run. Nothing is saved and ScanFinished is not run.

local CD = ConflictDetector
local T = CD.T
local Sources = CD.Sources

local Demo = {}
CD.Demo = Demo

Demo.CONVAR = "conflictdetector_dev"
Demo.COMMAND = "conflictdetector_demo"

local devConVar = CreateClientConVar(Demo.CONVAR, "0", true, false, T("help.dev"), 0, 1)

local ICONS = "conflictdetector/demo/"

-- files: path -> content id (same id = same content); wins: paths whose copy
-- the game loads. The "Fixed" pack wins nothing, so it is entirely masked.
local STP_FILES = {
    "weapons/gmod_tool/stools/super_weld.lua",
    "weapons/gmod_tool/stools/super_rope.lua",
    "weapons/gmod_tool/stools/super_axis.lua",
    "weapons/gmod_tool/stools/super_slider.lua",
    "autorun/supertoolpack_init.lua",
    "autorun/client/supertoolpack_menu.lua",
    "supertoolpack/core.lua",
    "supertoolpack/net.lua",
    "supertoolpack/presets.lua",
    "supertoolpack/util.lua",
}
local STP_SAME = {
    ["supertoolpack/presets.lua"] = true,
    ["supertoolpack/util.lua"] = true,
    ["autorun/client/supertoolpack_menu.lua"] = true,
}

local function addons()
    local stp, stpFixed = {}, {}
    for _, rel in ipairs(STP_FILES) do
        stp[rel] = "stp"
        stpFixed[rel] = STP_SAME[rel] and "stp" or "fixed"
    end

    local list = {
        { name = "Super Tool Pack",         icon = "f06", files = stp,      wins = STP_FILES },
        { name = "Super Tool Pack (Fixed)", icon = "f20", files = stpFixed, wins = {} },
        {
            name = "Better Physgun", icon = "f05",
            files = {
                ["autorun/client/physgun_beam.lua"] = "better",
                ["autorun/physgun_config.lua"]      = "better",
                ["autorun/betterphysgun_init.lua"]  = "better",
                ["betterphysgun/main.lua"]          = "better",
            },
            wins = { "autorun/client/physgun_beam.lua", "autorun/betterphysgun_init.lua", "betterphysgun/main.lua" },
        },
        {
            name = "Physgun Plus", icon = "f12",
            files = {
                ["autorun/client/physgun_beam.lua"] = "plus",
                ["autorun/physgun_config.lua"]      = "plus",
                ["physgunplus/core.lua"]            = "plus",
                ["physgunplus/settings.lua"]        = "plus",
            },
            wins = { "autorun/physgun_config.lua", "physgunplus/core.lua", "physgunplus/settings.lua" },
        },
    }

    -- No shared file: they only make the counts realistic.
    local fillers = { "Neon Signs", "Pocket Radio", "Simple HUD", "Map Markers", "Prop Painter", "Weather Box" }
    for _, name in ipairs(fillers) do
        local id = string.lower(string.gsub(name, " ", ""))
        local rel = "autorun/" .. id .. ".lua"
        list[#list + 1] = { name = name, files = { [rel] = id }, wins = { rel } }
    end
    return list
end

local function fingerprint(rel, contentId)
    local crc = util.CRC(rel .. "|" .. contentId)
    return (string.len(rel) * 37 + string.len(contentId) * 101) .. ":" .. crc
end

-- Built like commands.lua's scanJob builds a real one.
local function buildResult()
    local startTime = SysTime()
    local sources, catalog, winner = {}, {}, {}

    for _, addon in ipairs(addons()) do
        local source = {
            kind     = Sources.KIND_WORKSHOP,
            name     = addon.name,
            luaRoot  = "lua/",
            demo     = true,
            status   = "scanned",
            fingerprints = {},
        }
        if addon.icon ~= nil then
            source.demoIcon = ICONS .. addon.icon .. ".png"
        end

        for rel, contentId in pairs(addon.files) do
            source.fingerprints[rel] = fingerprint(rel, contentId)
        end
        source.luaCount = table.Count(source.fingerprints)

        -- What GAME and the title search path would show.
        source.visible, source.visibleCount = {}, 0
        for _, rel in ipairs(addon.wins) do
            winner[string.lower(rel)] = source.fingerprints[rel]
            source.visible[string.lower(rel)] = true
            source.visibleCount = source.visibleCount + 1
        end

        sources[#sources + 1] = source
        catalog[#catalog + 1] = { title = source.name, source = source }
    end

    local index, fileCount = CD.Analyzer.BuildIndex(sources)
    local result = CD.Analyzer.Analyze(index, function(rel)
        return winner[string.lower(rel)]
    end)
    result.masked = CD.Analyzer.FindMasked(sources)
    result.pairs = CD.Summary.Build(result, index, sources)

    result.sources   = sources
    result.skipped   = {}
    result.stats     = {
        workshopMounted = #sources, notMounted = 0, noLua = 0, folders = 0,
        workshopScanned = #sources, fromCache = #sources, fromFile = 0, fromUGC = 0, ugcMaxMs = 0,
    }
    result.catalog   = catalog
    result.fileCount = fileCount
    result.elapsed   = SysTime() - startTime
    result.frames    = 1
    result.finishedAt = os.time()
    result.demo      = true
    if CD.Ignored ~= nil then CD.Ignored.Apply(result) end
    return result
end

function Demo.Show()
    if not devConVar:GetBool() then
        CD.Report.Info(T("demo.disabled"))
        return
    end
    if CD.Scanner.IsRunning() then
        CD.Report.Info(T("demo.busy"))
        return
    end

    -- The analysis reports its progress to the console.
    CD.Report.SetSilent(true)
    local ok, result = pcall(buildResult)
    CD.Report.SetSilent(false)
    CD.Report.progress = nil
    if not ok then
        ErrorNoHalt(tostring(result) .. "\n")
        return
    end

    CD.LastResult = result
    CD.UI.Open()
    CD.UI.Refresh()
    CD.Report.Info(T("demo.shown"))
end

local registered = false
local function register()
    if registered then return end
    registered = true
    concommand.Add(Demo.COMMAND, Demo.Show, nil, T("help.demo"))
end

if devConVar:GetBool() then register() end
cvars.AddChangeCallback(Demo.CONVAR, function(_, _, new)
    if tonumber(new) == 1 then register() end
end, "ConflictDetector.Demo")
