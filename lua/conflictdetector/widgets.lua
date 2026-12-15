-- Colors, fonts and Derma helpers shared by the list and the graph.

local CD = ConflictDetector
local W = {}
CD.Widgets = W

-- Text colors keep at least 4.5:1 (WCAG) on their background.
W.COLOR_BG         = Color(30, 31, 35)
W.COLOR_HEADER     = Color(45, 47, 53)
W.COLOR_CARD       = Color(44, 46, 52)
W.COLOR_TEXT       = Color(238, 238, 238)  -- ~14:1 on COLOR_CARD
W.COLOR_DIM        = Color(190, 190, 195)  -- ~8:1 on COLOR_CARD
W.COLOR_BADGE_WARN = Color(240, 180, 40)   -- with black text, ~11:1
W.COLOR_BADGE_BAD  = Color(190, 40, 40)    -- with white text, ~6:1
W.COLOR_BADGE_GOOD = Color(30, 115, 50)    -- with white text, ~6:1
W.COLOR_BLACK      = Color(0, 0, 0)
W.COLOR_WHITE      = Color(255, 255, 255)

local DEFAULT_FONTS = { normal = "DermaDefault", bold = "DermaDefaultBold", large = "DermaLarge" }
local DEFAULT_OF = {}  -- CJK font name -> default font of the same role
W.FONT       = DEFAULT_FONTS.normal
W.FONT_BOLD  = DEFAULT_FONTS.bold
W.FONT_LARGE = DEFAULT_FONTS.large

-- Tahoma has no CJK characters, so Windows mixes fallback fonts of different
-- weights. Each CJK language gets one family with all its characters.
-- The wiki (surface.CreateFont) says to create a font only once, never in a hook.
local createdFamilies = {}

-- `size` is the line height: 13 (and 32) scaled by the family's line height
-- over Tahoma's (Roboto's), so the glyphs match the default fonts.
local CJK_SIZES = {
    ["Microsoft YaHei UI"]    = { 14, 35 },
    ["Microsoft JhengHei UI"] = { 14, 35 },
    ["Yu Gothic UI"]          = { 14, 36 },
    ["Malgun Gothic"]         = { 14, 36 },
}

local function cjkFonts(family, allowCreate)
    local base = "ConflictDetector." .. string.gsub(family, "[^%w]", "")
    local fonts = { normal = base .. ".Normal", bold = base .. ".Bold", large = base .. ".Large" }
    if createdFamilies[family] then return fonts end
    if not allowCreate then return nil end
    createdFamilies[family] = true
    local sizes = CJK_SIZES[family]
    surface.CreateFont(fonts.normal, { font = family, size = sizes[1], weight = 500, extended = true })
    surface.CreateFont(fonts.bold,   { font = family, size = sizes[1], weight = 700, extended = true })
    surface.CreateFont(fonts.large,  { font = family, size = sizes[2], weight = 500, extended = true })
    return fonts
end

W.CJKFonts = cjkFonts

-- On macOS and Linux the wiki says `font` is a file name; CJK languages fall
-- back to English there anyway.
function W.UpdateFonts(allowCreate)
    local fonts
    local family = CD.Lang.FontFamily()
    if family ~= nil and system.IsWindows() then
        fonts = cjkFonts(family, allowCreate)
    end
    fonts = fonts or DEFAULT_FONTS
    W.FONT, W.FONT_BOLD, W.FONT_LARGE = fonts.normal, fonts.bold, fonts.large
    if fonts ~= DEFAULT_FONTS then
        DEFAULT_OF[fonts.normal] = DEFAULT_FONTS.normal
        DEFAULT_OF[fonts.bold] = DEFAULT_FONTS.bold
        DEFAULT_OF[fonts.large] = DEFAULT_FONTS.large
    end
end

local REPLACED = {}

-- U+1100-U+D7FF, U+F900-U+FFEF or any 4-byte sequence. Greek, Cyrillic, Thai
-- stay below U+1100 and Tahoma draws them.
function W.HasCJK(text)
    if text == nil or text == "" then return false end
    for b1, b2, b3 in string.gmatch(text, "([\225-\239])([\128-\191])([\128-\191])") do
        local cp = (string.byte(b1) - 224) * 4096 + (string.byte(b2) - 128) * 64 + (string.byte(b3) - 128)
        if (cp >= 0x1100 and cp <= 0xD7FF) or (cp >= 0xF900 and cp <= 0xFFEF) then
            return true
        end
    end
    return string.find(text, "[\240-\244]") ~= nil
end

-- CJK fonts have narrow spaces and Latin letters, so a text without CJK
-- characters (title, addon names, paths) keeps the default font.
function W.FontFor(text, font)
    local default = DEFAULT_OF[font]
    if default == nil or text == nil or text == "" or W.HasCJK(text) then return font end
    return default
end

-- Gives the CJK fonts to the stock Derma panels under root (buttons, tabs,
-- checkboxes, headers).
function W.ApplyFonts(root)
    if W.FONT == DEFAULT_FONTS.normal or not IsValid(root) then return end
    REPLACED[DEFAULT_FONTS.normal] = W.FONT
    REPLACED[DEFAULT_FONTS.bold] = W.FONT_BOLD
    REPLACED[DEFAULT_FONTS.large] = W.FONT_LARGE
    local function walk(panel)
        if panel.GetFont ~= nil and panel.SetFont ~= nil then
            local replacement = REPLACED[panel:GetFont()]
            local text = panel.GetText ~= nil and panel:GetText() or ""
            if replacement ~= nil and (text == "" or W.HasCJK(text)) then
                panel:SetFont(replacement)
            end
        end
        for _, child in ipairs(panel:GetChildren()) do walk(child) end
    end
    walk(root)
end

W.UpdateFonts(true)

-- Icons checked in the game's VPK. The text carries the meaning, not the color.
W.BADGES = {
    family    = { icon = "icon16/page_white_stack.png", bg = W.COLOR_BADGE_WARN, fg = W.COLOR_BLACK },
    masked    = { icon = "icon16/eye.png",              bg = W.COLOR_BADGE_WARN, fg = W.COLOR_BLACK },
    conflict  = { icon = "icon16/exclamation.png",      bg = W.COLOR_BADGE_BAD,  fg = W.COLOR_WHITE },
    active    = { icon = "icon16/tick.png",             bg = W.COLOR_BADGE_GOOD, fg = W.COLOR_WHITE },
    hidden    = { icon = "icon16/cancel.png",           bg = W.COLOR_BADGE_WARN, fg = W.COLOR_BLACK },
    base      = { icon = "icon16/controller.png",       bg = W.COLOR_BADGE_WARN, fg = W.COLOR_BLACK },
    identical = { icon = "icon16/page_white_text.png",  bg = W.COLOR_DIM,        fg = W.COLOR_BLACK },
}

W.REDUCE_MOTION_CONVAR = "conflictdetector_reducemotion"
local reduceMotionConVar = CreateClientConVar(W.REDUCE_MOTION_CONVAR, "0", true, false, CD.T("help.reducemotion"), 0, 1)

function W.ReduceMotion()
    return reduceMotionConVar ~= nil and reduceMotionConVar:GetBool()
end

function W.NoPaint() end

function W.Label(parent, text, font, color)
    local l = vgui.Create("DLabel", parent)
    -- The font follows the text, also when it changes later.
    l.cdFont = font or W.FONT
    local baseSetText = l.SetText
    l.SetText = function(self, value)
        self:SetFont(W.FontFor(value, self.cdFont))
        baseSetText(self, value)
    end
    l:SetTextColor(color or W.COLOR_TEXT)
    l:SetText(text)
    return l
end

function W.WrappedLabel(parent, text, font, color)
    local l = W.Label(parent, text, font, color)
    l:Dock(TOP)
    l:SetWrap(true)
    l:SetAutoStretchVertical(true)
    return l
end

-- Think: as tall as the visible children plus fitPadding. Checked every frame
-- because wrapped labels grow one frame after their text is set.
function W.FitChildren(self)
    local bottom = 0
    for _, child in ipairs(self:GetChildren()) do
        if child:IsVisible() then
            local _, y = child:GetPos()
            bottom = math.max(bottom, y + child:GetTall())
        end
    end
    bottom = bottom + (self.fitPadding or 0)
    if self:GetTall() ~= bottom then
        self:SetTall(bottom)
        self:InvalidateParent()
        if IsValid(self.fitScroll) then self.fitScroll:InvalidateLayout() end
    end
end

-- On the tabs' light gray background, text gets under 3:1 contrast.
function W.TextCard(parent, text, font, color)
    local card = vgui.Create("DPanel", parent)
    card:Dock(TOP)
    card:DockPadding(8, 6, 8, 0)
    card.fitPadding = 6
    card.Think = W.FitChildren
    card.Paint = function(_, w, h) draw.RoundedBox(4, 0, 0, w, h, W.COLOR_CARD) end
    local l = W.WrappedLabel(card, text, font, color)
    return card, l
end

-- For texts refreshed every frame.
function W.SetText(l, text)
    if l.shownText ~= text then
        l.shownText = text
        l:SetText(text)
    end
end

function W.Badge(parent, style, text)
    local b = vgui.Create("DPanel", parent)
    b.Paint = function(_, w, h)
        draw.RoundedBox(4, 0, 0, w, h, style.bg)
    end

    local icon = vgui.Create("DImage", b)
    icon:SetImage(style.icon)
    icon:SetSize(16, 16)
    icon:Dock(LEFT)
    icon:DockMargin(4, 3, 4, 3)

    local l = W.Label(b, text, W.FONT_BOLD, style.fg)
    l:SizeToContents()
    l:Dock(FILL)

    b:SetWide(l:GetWide() + 32)
    b:SetTall(22)
    return b
end

function W.OpenWorkshopPage(wsid)
    if wsid ~= nil then
        steamworks.ViewFile(tostring(wsid)) -- the wiki wants a string
    end
end

-- The wiki warns Material() is expensive while rendering.
local materials = {}
function W.Icon(path)
    local m = materials[path]
    if m == nil then
        m = Material(path)
        materials[path] = m
    end
    return m
end

local function utf8Chars(text)
    local chars = {}
    for c in string.gmatch(text, "[%z\1-\127\194-\244][\128-\191]*") do
        chars[#chars + 1] = c
    end
    return chars
end

-- Returns the text, cut with "..." to fit, and whether it was cut.
function W.FitText(text, font, maxWidth)
    surface.SetFont(font)
    if surface.GetTextSize(text) <= maxWidth then return text, false end

    local chars = utf8Chars(text)
    local lo, hi = 0, #chars
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if surface.GetTextSize(table.concat(chars, "", 1, mid) .. "...") <= maxWidth then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return table.concat(chars, "", 1, lo) .. "...", true
end

-- "Show in the list": under 2 pulses per second (WCAG 2.3.1 allows 3 flashes),
-- then a steady outline, so nothing depends on catching the animation.
W.ATTENTION_TIME   = 1.6
W.ATTENTION_PULSES = 3
W.COLOR_ATTENTION  = Color(255, 220, 60)

-- 0..1 while pulsing, nil otherwise.
function W.AttentionLevel(panel)
    local start = panel.attentionStart
    if start == nil then return nil end
    if W.ReduceMotion() then
        panel.attentionStart = nil
        return nil
    end
    local t = RealTime() - start
    if t < 0 then return 0 end
    if t >= W.ATTENTION_TIME then
        panel.attentionStart = nil
        return nil
    end
    return 0.5 - 0.5 * math.cos(2 * math.pi * W.ATTENTION_PULSES * t / W.ATTENTION_TIME)
end

-- Call at the end of Paint.
function W.PaintAttention(panel, w, h)
    local c = W.COLOR_ATTENTION
    local level = W.AttentionLevel(panel)
    if level ~= nil and level > 0 then
        surface.SetDrawColor(c.r, c.g, c.b, 45 * level)
        surface.DrawRect(0, 0, w, h)
        surface.SetDrawColor(c.r, c.g, c.b, 255 * level)
        surface.DrawOutlinedRect(0, 0, w, h, 4)
    end
    if panel.highlight then
        surface.SetDrawColor(c.r, c.g, c.b, 255)
        surface.DrawOutlinedRect(0, 0, w, h, 2)
    end
end

function W.FileRow(parent, text, height)
    local row = vgui.Create("DPanel", parent)
    row:Dock(TOP)
    row:SetTall(height)
    row.Paint = W.PaintAttention
    local l = W.Label(row, text, W.FONT, W.COLOR_DIM)
    l:Dock(FILL)
    l:DockMargin(4, 0, 4, 0)
    row.label = l
    return row
end

local COLOR_GOOD_STRIPE = Color(60, 170, 90)

-- "*t" only: the wiki warns some os.date flags crash the game on Windows.
function W.FormatTime(time)
    if time == nil then return "?" end
    local d, now = os.date("*t", time), os.date("*t")
    if d.year == now.year and d.month == now.month and d.day == now.day then
        return CD.T("ui.date_today", d.hour, d.min)
    end
    return CD.T("ui.date_other", d.year, d.month, d.day, d.hour, d.min)
end

-- Duplicates do not count.
function W.HasProblems(result)
    return #result.pairs > 0 or #result.overrides > 0 or #result.conflicts > 0 or #result.masked > 0
end

local function checkRow(parent, icon, text)
    local row = vgui.Create("DPanel", parent)
    row.Paint = W.NoPaint
    row:Dock(TOP)
    row:DockMargin(0, 4, 0, 0)
    row.Think = W.FitChildren
    local img = vgui.Create("DImage", row)
    img:SetImage(icon)
    img:SetSize(16, 16)
    img:SetPos(0, 0)
    local l = W.WrappedLabel(row, text, W.FONT, W.COLOR_TEXT)
    l:DockMargin(24, 1, 0, 0)
    return row
end

-- Drawn: a scaled 16 px icon would be blurry.
local function paintCheck(x, y, size)
    draw.RoundedBox(size / 2, x, y, size, size, COLOR_GOOD_STRIPE)
    surface.SetDrawColor(255, 255, 255, 255)
    local x1, y1 = x + size * 0.27, y + size * 0.52
    local x2, y2 = x + size * 0.43, y + size * 0.68
    local x3, y3 = x + size * 0.74, y + size * 0.34
    for k = -2, 2 do
        surface.DrawLine(x1, y1 + k, x2, y2 + k)
        surface.DrawLine(x2, y2 + k, x3, y3 + k)
    end
end

-- "No conflict" card. scroll (optional) is refreshed when the card grows.
function W.AllClear(parent, result, scroll)
    local T = CD.T
    local stats = result.stats
    local card = vgui.Create("DPanel", parent)
    card:Dock(TOP)
    card:DockPadding(84, 18, 18, 0)
    card.fitPadding = 18
    card.fitScroll = scroll
    card.Think = W.FitChildren
    card.Paint = function(_, w, h)
        draw.RoundedBox(6, 0, 0, w, h, W.COLOR_CARD)
        draw.RoundedBox(6, 0, 0, 6, h, COLOR_GOOD_STRIPE)
        paintCheck(22, 18, 48)
    end

    W.WrappedLabel(card, T("clear.title"), W.FONT_LARGE, W.COLOR_TEXT)
    local sub = W.WrappedLabel(card, T("clear.checked", stats.workshopMounted, stats.folders, result.fileCount or 0), W.FONT, W.COLOR_DIM)
    sub:DockMargin(0, 6, 0, 0)
    W.WrappedLabel(card, T("clear.when", W.FormatTime(result.finishedAt)), W.FONT, W.COLOR_DIM)

    local list = vgui.Create("DPanel", card)
    list.Paint = W.NoPaint
    list:Dock(TOP)
    list:DockMargin(0, 12, 0, 0)
    list.Think = W.FitChildren
    checkRow(list, "icon16/tick.png", T("clear.no_conflict"))
    checkRow(list, "icon16/tick.png", T("clear.no_masked"))
    checkRow(list, "icon16/tick.png", T("clear.no_base"))
    if #result.duplicates > 0 then
        checkRow(list, "icon16/page_white_text.png", T("clear.duplicates", #result.duplicates))
    else
        checkRow(list, "icon16/tick.png", T("clear.no_duplicates"))
    end
    if #result.skipped > 0 then
        checkRow(list, "icon16/error.png", T("clear.skipped", #result.skipped))
    end
    if result.ignoredPairs ~= nil and #result.ignoredPairs > 0 then
        checkRow(list, "icon16/bell_delete.png", T("clear.ignored", #result.ignoredPairs))
    end

    local footer = W.WrappedLabel(card, CD.AutoScan.IsEnabled() and T("clear.next_auto") or T("clear.next_manual"), W.FONT, W.COLOR_DIM)
    footer:DockMargin(0, 12, 0, 0)
    return card
end
