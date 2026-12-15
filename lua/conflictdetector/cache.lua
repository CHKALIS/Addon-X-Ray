-- data/conflictdetector/cache.json: Lua fingerprints per Workshop addon, valid
-- while its wsid and "updated" value are unchanged.
-- { version, addons = { ["ws_<wsid>"] = "<updated>\n<path>\t<size:crc>\n..." } }
-- One string per addon: util.JSONToTable refuses more than 15,000 keys by
-- default (wiki). The "ws_" prefix keeps the keys from turning into numbers.

local CD = ConflictDetector
local Cache = {}
CD.Cache = Cache

Cache.DIR = "conflictdetector"
Cache.PATH = "conflictdetector/cache.json"

Cache.VERSION = 1 -- bump when the fingerprint format changes

local function newCache()
    return { version = Cache.VERSION, addons = {} }
end

local function keyOf(wsid)
    return "ws_" .. wsid
end

-- Floating .gma files may have wsid 0.
local function isCacheable(wsid, updated)
    return isstring(wsid) and wsid ~= "" and wsid ~= "0" and updated ~= nil
end

function Cache.Load()
    local json = file.Read(Cache.PATH, "DATA")
    if json == nil or json == "" then return newCache() end

    local data = util.JSONToTable(json, false, true)
    if not istable(data) or data.version ~= Cache.VERSION or not istable(data.addons) then
        return newCache()
    end
    return data
end

function Cache.Get(cache, wsid, updated)
    if not isCacheable(wsid, updated) then return nil end

    local blob = cache.addons[keyOf(wsid)]
    if not isstring(blob) then return nil end

    local fingerprints = {}
    local first = true
    for text in string.gmatch(blob, "[^\n]+") do
        if first then
            if text ~= tostring(updated) then return nil end
            first = false
        else
            local path, fingerprint = string.match(text, "^(.-)\t(.+)$")
            if path == nil then return nil end
            fingerprints[path] = fingerprint
        end
    end
    if first then return nil end
    return fingerprints
end

function Cache.Put(cache, wsid, updated, fingerprints)
    if not isCacheable(wsid, updated) then return end

    local lines = { tostring(updated) }
    for path, fingerprint in pairs(fingerprints) do
        lines[#lines + 1] = path .. "\t" .. fingerprint
    end
    cache.addons[keyOf(wsid)] = table.concat(lines, "\n")
end

-- Drops the addons that are no longer installed.
function Cache.Save(cache, presentWsids)
    local kept = newCache()
    for key, blob in pairs(cache.addons) do
        if presentWsids[string.sub(key, 4)] then
            kept.addons[key] = blob
        end
    end

    file.CreateDir(Cache.DIR)
    return file.Write(Cache.PATH, util.TableToJSON(kept))
end

function Cache.Clear()
    if file.Exists(Cache.PATH, "DATA") then
        return file.Delete(Cache.PATH)
    end
    return true
end
