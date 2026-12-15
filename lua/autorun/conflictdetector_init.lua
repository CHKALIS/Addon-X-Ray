-- Addon X-Ray (Conflict Detector). Client-side only: the server just sends the files.

-- Load order matters: each module may use the ones above it.
local MODULES = {
    "conflictdetector/lang.lua",
    "conflictdetector/report.lua",
    "conflictdetector/scanner.lua",
    "conflictdetector/sources.lua",
    "conflictdetector/gma.lua",
    "conflictdetector/cache.lua",
    "conflictdetector/fingerprints.lua",
    "conflictdetector/analyzer.lua",
    "conflictdetector/summary.lua",
    "conflictdetector/ignored.lua",
    "conflictdetector/commands.lua",
    "conflictdetector/autoscan.lua",
    "conflictdetector/copyreport.lua",
    "conflictdetector/widgets.lua",
    "conflictdetector/graph.lua",
    "conflictdetector/thumbs.lua",
    "conflictdetector/graphview.lua",
    "conflictdetector/ui.lua",
    "conflictdetector/demo.lua",
    "conflictdetector/fonttest.lua",
}

-- Included by lang.lua; only lua/autorun/ is sent to clients automatically.
local LANGUAGE_FILES = {
    "conflictdetector/lang/en.lua",
    "conflictdetector/lang/en-pt.lua",
    "conflictdetector/lang/fr.lua",
    "conflictdetector/lang/de.lua",
    "conflictdetector/lang/es.lua",
    "conflictdetector/lang/it.lua",
    "conflictdetector/lang/pt.lua",
    "conflictdetector/lang/pt-pt.lua",
    "conflictdetector/lang/nl.lua",
    "conflictdetector/lang/da.lua",
    "conflictdetector/lang/no.lua",
    "conflictdetector/lang/sv.lua",
    "conflictdetector/lang/fi.lua",
    "conflictdetector/lang/et.lua",
    "conflictdetector/lang/lt.lua",
    "conflictdetector/lang/pl.lua",
    "conflictdetector/lang/cs.lua",
    "conflictdetector/lang/sk.lua",
    "conflictdetector/lang/hr.lua",
    "conflictdetector/lang/hu.lua",
    "conflictdetector/lang/tr.lua",
    "conflictdetector/lang/vi.lua",
    "conflictdetector/lang/el.lua",
    "conflictdetector/lang/ru.lua",
    "conflictdetector/lang/uk.lua",
    "conflictdetector/lang/bg.lua",
    "conflictdetector/lang/he.lua",
    "conflictdetector/lang/th.lua",
    "conflictdetector/lang/zh.lua",
    "conflictdetector/lang/zh-tw.lua",
    "conflictdetector/lang/ja.lua",
    "conflictdetector/lang/ko.lua",
}

if SERVER then
    for _, path in ipairs(MODULES) do
        AddCSLuaFile(path)
    end
    for _, path in ipairs(LANGUAGE_FILES) do
        AddCSLuaFile(path)
    end
    return
end

ConflictDetector = ConflictDetector or {}
ConflictDetector.VERSION = "1.1.0"
ConflictDetector.WORKSHOP_ID = "3854435353"

for _, path in ipairs(MODULES) do
    include(path)
end
