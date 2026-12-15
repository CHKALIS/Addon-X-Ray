-- Development only: shows which characters the window's fonts can draw on
-- this platform, to fill SCRIPT_SUPPORT in lang.lua. Missing glyphs cannot
-- be detected from Lua: the result is read on screen. Hebrew: the W-shaped
-- letter of "שלום" must be on the right. Thai: in "ที่" both marks sit above
-- the first letter. Registered like conflictdetector_demo.

local CD = ConflictDetector
local T = CD.T
local Lang = CD.Lang
local W = CD.Widgets

local FontTest = {}
CD.FontTest = FontTest

FontTest.COMMAND = "conflictdetector_fonttest"

local SCRIPT_SAMPLES = {
    { script = "latin1",     text = "Latin-1: élève ñ ü ß ã ç à ô å ø æ" },
    { script = "latinext",   text = "Latin Extended-A: łódź ąę ğ ş ı İ / čřžůě / őű / ėųį / õš" },
    { script = "vietnamese", text = "Vietnamese: Kiểm tra phông chữ - ơ ư đ ạ ế ộ ữ ỳ" },
    { script = "greek",      text = "Greek: Έλεγχος γραμματοσειράς - ΣΩΔΦ σωδφ ά ί ώ" },
    { script = "cyrillic",   text = "Cyrillic: Проверка шрифта ЁЖЩЫЭЮЯ / Ґ Є І Ї ґ є і ї" },
    { script = "hebrew",     text = "Hebrew: שלום - בדיקת גופן 123 Addon X-Ray" },
    { script = "thai",       text = "Thai: ที่ ทดสอบแบบอักษร ปลั๊กอิน" },
    { script = "cjk",        text = "CJK: 检查字体 冲突 / 檢查字型 衝突 / フォントの確認 / 글꼴 확인", font = "Microsoft YaHei UI" },
}

-- The wiki says never to create a font twice, nor inside drawing hooks.
local FONT_TAHOMA = "ConflictDetector.FontTest.Tahoma"
local fontsCreated = false
local function createFonts()
    if fontsCreated then return end
    fontsCreated = true
    surface.CreateFont(FONT_TAHOMA, { font = "Tahoma", size = 13, extended = true })
end

local DRAWN = {
    { font = "DermaDefault",     label = "DermaDefault",     h = 18 },
    { font = "DermaDefaultBold", label = "DermaDefaultBold", h = 18 },
    { font = "DermaLarge",       label = "DermaLarge",       h = 36 },
    { font = FONT_TAHOMA,        label = "Tahoma, extended", h = 18 },
}

local function cjkLines(family)
    if family == nil or not system.IsWindows() then return {} end
    local fonts = W.CJKFonts(family, true)
    return {
        { font = fonts.normal, label = family,             h = 18 },
        { font = fonts.bold,   label = family .. ", bold", h = 18 },
        { font = fonts.large,  label = family .. ", large", h = 40 },
    }
end

local LABEL_W = 170
local HEADER_H = 20
local DLABEL_H = 18

local function addRow(scroll, header, sample, family)
    local lines = {}
    for _, line in ipairs(DRAWN) do lines[#lines + 1] = line end
    for _, line in ipairs(cjkLines(family)) do lines[#lines + 1] = line end
    local height = 0
    for _, line in ipairs(lines) do height = height + line.h end

    local row = vgui.Create("DPanel")
    row:Dock(TOP)
    row:DockMargin(0, 0, 0, 6)
    row:SetTall(HEADER_H + DLABEL_H + height + 8)
    row.Paint = function(_, w, h)
        draw.RoundedBox(4, 0, 0, w, h, W.COLOR_CARD)
        draw.SimpleText(header, "DermaDefaultBold", 8, 4, W.COLOR_TEXT)
        draw.SimpleText("DermaDefault (DLabel)", "DermaDefault", 8, HEADER_H + 2, W.COLOR_DIM)
        local y = HEADER_H + DLABEL_H
        for _, line in ipairs(lines) do
            draw.SimpleText(line.label, "DermaDefault", 8, y + 2, W.COLOR_DIM)
            draw.SimpleText(sample, line.font, LABEL_W, y + 2, W.COLOR_TEXT)
            y = y + line.h
        end
    end

    local label = vgui.Create("DLabel", row)
    label:SetFont("DermaDefault")
    label:SetTextColor(W.COLOR_TEXT)
    label:SetText(sample)
    label:SetPos(LABEL_W, HEADER_H + 2)
    label:SizeToContents()

    scroll:AddItem(row)
end

local function yesNo(value)
    return value and T("fonttest.yes") or T("fonttest.no")
end

local devConVar = GetConVar(CD.Demo.CONVAR)

function FontTest.Open()
    if not devConVar:GetBool() then
        CD.Report.Info(T("fonttest.disabled"))
        return
    end
    createFonts()

    local frame = vgui.Create("DFrame")
    frame:SetTitle(T("fonttest.title"))
    frame:SetSize(math.min(1100, ScrW() - 40), math.min(800, ScrH() - 40))
    frame:SetSizable(true)
    frame:Center()
    frame:MakePopup()

    local gameLanguage = GetConVar("gmod_language")
    local info = W.Label(frame, T("fonttest.info", Lang.Platform(),
        gameLanguage ~= nil and gameLanguage:GetString() or "?", Lang.Current()), "DermaDefault", W.COLOR_TEXT)
    info:Dock(TOP)
    info:DockMargin(0, 0, 0, 6)

    local scroll = vgui.Create("DScrollPanel", frame)
    scroll:Dock(FILL)

    for _, language in ipairs(Lang.LANGUAGES) do
        local code = language.code
        local header = T("fonttest.row", code, language.script, yesNo(Lang.ScriptSupported(language.script)))
        local sample = language.name .. " - " .. Lang.Format(code, "ui.scan")
            .. " - " .. Lang.Format(code, "clear.title")
            .. " - " .. Lang.Format(code, "graph.status_masked")
        addRow(scroll, header, sample, language.font)
    end

    for _, item in ipairs(SCRIPT_SAMPLES) do
        local header = T("fonttest.row", "-", item.script, yesNo(Lang.ScriptSupported(item.script)))
        addRow(scroll, header, item.text, item.font)
    end
end

local registered = false
local function register()
    if registered then return end
    registered = true
    concommand.Add(FontTest.COMMAND, FontTest.Open, nil, T("help.fonttest"))
end

if devConVar:GetBool() then register() end
cvars.AddChangeCallback(CD.Demo.CONVAR, function(_, _, new)
    if tonumber(new) == 1 then register() end
end, "ConflictDetector.FontTest")
