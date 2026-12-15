-- Language choice. Texts live in lang/<code>.lua; English is the fallback per key.

local CD = ConflictDetector
local Lang = {}
CD.Lang = Lang

local STRINGS = {}
Lang.STRINGS = STRINGS

-- font: CJK only. Families shipped with Windows 10/11; Meiryo is an optional
-- Windows feature, so it is avoided.
Lang.LANGUAGES = {
    { code = "en",    name = "English",              script = "latin1" },
    { code = "en-pt", name = "Pirate English",       script = "latin1" },
    { code = "fr",    name = "Français",             script = "latin1" },
    { code = "de",    name = "Deutsch",              script = "latin1" },
    { code = "es",    name = "Español",              script = "latin1" },
    { code = "it",    name = "Italiano",             script = "latin1" },
    { code = "pt",    name = "Português (Brasil)",   script = "latin1" },
    { code = "pt-pt", name = "Português (Portugal)", script = "latin1" },
    { code = "nl",    name = "Nederlands",           script = "latin1" },
    { code = "da",    name = "Dansk",                script = "latin1" },
    { code = "no",    name = "Norsk",                script = "latin1" },
    { code = "sv",    name = "Svenska",              script = "latin1" },
    { code = "fi",    name = "Suomi",                script = "latin1" },
    { code = "et",    name = "Eesti",                script = "latinext" },
    { code = "lt",    name = "Lietuvių",             script = "latinext" },
    { code = "pl",    name = "Polski",               script = "latinext" },
    { code = "cs",    name = "Čeština",              script = "latinext" },
    { code = "sk",    name = "Slovenčina",           script = "latinext" },
    { code = "hr",    name = "Hrvatski",             script = "latinext" },
    { code = "hu",    name = "Magyar",               script = "latinext" },
    { code = "tr",    name = "Türkçe",               script = "latinext" },
    { code = "vi",    name = "Tiếng Việt",           script = "vietnamese" },
    { code = "el",    name = "Ελληνικά",             script = "greek" },
    { code = "ru",    name = "Русский",              script = "cyrillic" },
    { code = "uk",    name = "Українська",           script = "cyrillic" },
    { code = "bg",    name = "Български",            script = "cyrillic" },
    { code = "he",    name = "עברית",                script = "hebrew" },
    { code = "th",    name = "ไทย",                  script = "thai" },
    { code = "zh",    name = "简体中文",              script = "cjk", font = "Microsoft YaHei UI" },
    { code = "zh-tw", name = "繁體中文",              script = "cjk", font = "Microsoft JhengHei UI" },
    { code = "ja",    name = "日本語",                script = "cjk", font = "Yu Gothic UI" },
    { code = "ko",    name = "한국어",                script = "cjk", font = "Malgun Gothic" },
}

local INFO = {}
for _, lang in ipairs(Lang.LANGUAGES) do
    INFO[lang.code] = lang
    include("conflictdetector/lang/" .. lang.code .. ".lua")
end

-- Scripts the default Derma fonts can draw. Windows was checked in game;
-- Mac is a guess; on Linux the wiki (FontData) says fonts are capped at 0xFF.
-- A player can still force a language with conflictdetector_language.
local SCRIPT_SUPPORT = {
    windows = { latin1 = true, latinext = true, vietnamese = true, greek = true,
                cyrillic = true, hebrew = true, thai = true, cjk = true },
    osx     = { latin1 = true, latinext = true, greek = true, cyrillic = true },
    linux   = { latin1 = true },
}

-- Never used, even when forced: the game draws Hebrew left to right (reversed).
local BROKEN_SCRIPTS = { hebrew = true }

function Lang.Platform()
    if system.IsWindows() then return "windows" end
    if system.IsOSX() then return "osx" end
    return "linux"
end

function Lang.ScriptSupported(script)
    return not BROKEN_SCRIPTS[script] and SCRIPT_SUPPORT[Lang.Platform()][script] == true
end

function Lang.Usable(code)
    return code ~= nil and INFO[code] ~= nil and not BROKEN_SCRIPTS[INFO[code].script]
end

Lang.CONVAR = "conflictdetector_language"

local languageConVar
local forcedConVar -- nil while the convar's own help text is being translated

-- "pt-PT" -> "pt-pt" (own file), "pt-BR" -> "pt".
local function codeOf(value)
    local full = string.lower(value or "")
    if STRINGS[full] ~= nil then return full end
    local code = string.match(full, "^(%a+)")
    if code ~= nil and STRINGS[code] ~= nil then return code end
    return nil
end

function Lang.Forced()
    local code = forcedConVar ~= nil and codeOf(forcedConVar:GetString()) or nil
    if not Lang.Usable(code) then return nil end
    return code
end

-- The wiki (Addon_Localization) stores the game language in gmod_language.
function Lang.GameLanguage()
    languageConVar = languageConVar or GetConVar("gmod_language")
    return languageConVar ~= nil and codeOf(languageConVar:GetString()) or "en"
end

local override

-- Runs fn(...) with every CD.T in language `code`; returns like pcall.
function Lang.WithLanguage(code, fn, ...)
    local previous = override
    override = code
    local results = { pcall(fn, ...) }
    override = previous
    return unpack(results)
end

function Lang.Current()
    if override ~= nil then return override end
    local forced = Lang.Forced()
    if forced ~= nil then return forced end
    local code = Lang.GameLanguage()
    if not Lang.ScriptSupported(INFO[code].script) then return "en" end
    return code
end

function Lang.FontFamily()
    return INFO[Lang.Current()].font
end

function Lang.Format(code, key, ...)
    local text = (STRINGS[code] or STRINGS.en)[key] or STRINGS.en[key]
    if text == nil then return key end
    if select("#", ...) > 0 then
        return string.format(text, ...)
    end
    return text
end

function CD.T(key, ...)
    return Lang.Format(Lang.Current(), key, ...)
end

-- The report footer stays in English whatever the language.
function CD.TEnglish(key, ...)
    return Lang.Format("en", key, ...)
end

local codes = {}
for _, lang in ipairs(Lang.LANGUAGES) do
    if Lang.Usable(lang.code) then codes[#codes + 1] = lang.code end
end
Lang.CODES = table.concat(codes, ", ")

forcedConVar = CreateClientConVar(Lang.CONVAR, "auto", true, false, CD.T("help.language", Lang.CODES))

-- "0,4 s" in French; "< 0,1 s" below the smallest value shown.
function CD.FormatSeconds(seconds, decimals)
    decimals = decimals or 1
    local smallest = 10 ^ -decimals
    local function number(v)
        local text = string.format("%." .. decimals .. "f", v)
        return (string.gsub(text, "%.", CD.T("num.decimal"))) .. " s"
    end
    if seconds < smallest then return CD.T("num.below", number(smallest)) end
    return number(seconds)
end
