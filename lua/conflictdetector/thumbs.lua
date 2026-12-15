-- Workshop preview images, loaded in the background. Method from the wiki's
-- steamworks.Download example: FileInfo -> previewid -> Download -> AddonMaterial.
-- It downloads the preview image only, never the addon.
-- data/conflictdetector/thumbs.json remembers each addon's "updated" value and
-- .cache path, so the next session needs no request.

local CD = ConflictDetector
local Thumbs = {}
CD.Thumbs = Thumbs

Thumbs.MAX_IN_FLIGHT = 3
Thumbs.TIMEOUT = 20 -- no answer while Steam is offline, for instance
Thumbs.PATH = "conflictdetector/thumbs.json"
Thumbs.VERSION = 1

local materials = {} -- wsid or demo path -> IMaterial | false (unavailable)
local queued = {}    -- wsid -> request, queued or in flight
local queue = {}
local inFlight = {}
local diskIndex      -- "ws_<wsid>" -> "updated\npath"
local diskDirty = false

local function loadIndex()
    if diskIndex ~= nil then return end
    diskIndex = {}
    local json = file.Read(Thumbs.PATH, "DATA")
    if json == nil then return end
    local data = util.JSONToTable(json, false, true)
    if istable(data) and data.version == Thumbs.VERSION and istable(data.items) then
        for key, value in pairs(data.items) do
            if isstring(key) and isstring(value) then diskIndex[key] = value end
        end
    end
end

local function saveIndex()
    if not diskDirty then return end
    diskDirty = false
    file.CreateDir("conflictdetector")
    file.Write(Thumbs.PATH, util.TableToJSON({ version = Thumbs.VERSION, items = diskIndex }))
end

local function loadCached(path)
    if not isstring(path) or path == "" then return nil end
    if not file.Exists(path, "GAME") then return nil end
    local mat = AddonMaterial(path)
    if mat == nil or mat:IsError() then return nil end
    return mat
end

local function finish(request, mat)
    if request.done then return end
    request.done = true
    materials[request.wsid] = mat or false
    queued[request.wsid] = nil

    if mat ~= nil and request.path ~= nil then
        diskIndex["ws_" .. request.wsid] = tostring(request.updated) .. "\n" .. request.path
        diskDirty = true
    end
end

local function start(request)
    request.started = SysTime()
    inFlight[#inFlight + 1] = request

    steamworks.FileInfo(request.wsid, function(data)
        if request.done then return end
        if not istable(data) or data.error ~= nil or data.previewid == nil or data.previewid == 0 then
            finish(request, nil)
            return
        end
        steamworks.Download(tostring(data.previewid), true, function(path)
            if request.done then return end
            local mat
            if isstring(path) then
                mat = AddonMaterial(path)
                if mat ~= nil and mat:IsError() then mat = nil end
            end
            request.path = path
            finish(request, mat)
        end)
    end)
end

-- Called every frame by the graph view while it is visible.
function Thumbs.Pump()
    local now = SysTime()
    for i = #inFlight, 1, -1 do
        local request = inFlight[i]
        if not request.done and now - request.started > Thumbs.TIMEOUT then
            finish(request, nil)
        end
        if request.done then table.remove(inFlight, i) end
    end

    while #queue > 0 and #inFlight < Thumbs.MAX_IN_FLIGHT do
        start(table.remove(queue, 1))
    end

    saveIndex()
end

-- Point sampling by default (wiki), so the demo's pixel art stays sharp.
local function demoMaterial(path)
    local mat = materials[path]
    if mat == nil then
        mat = Material(path)
        if mat == nil or mat:IsError() then mat = false end
        materials[path] = mat
    end
    return mat or nil
end

local function fromDisk(source)
    loadIndex()
    local stored = diskIndex["ws_" .. source.wsid]
    if stored == nil then return nil end
    local updated, path = string.match(stored, "^([^\n]*)\n(.*)$")
    if updated ~= tostring(source.updated) then return nil end
    return loadCached(path)
end

-- nil while loading or when unavailable: the caller draws a default icon.
function Thumbs.Get(source)
    if source.demoIcon ~= nil then return demoMaterial(source.demoIcon) end
    if source.kind ~= CD.Sources.KIND_WORKSHOP or source.wsid == nil then return nil end
    local wsid = source.wsid

    local mat = materials[wsid]
    if mat ~= nil then return mat or nil end
    if queued[wsid] ~= nil then return nil end

    mat = fromDisk(source)
    if mat ~= nil then
        materials[wsid] = mat
        return mat
    end

    local request = { wsid = wsid, updated = source.updated }
    queued[wsid] = request
    queue[#queue + 1] = request
    return nil
end
