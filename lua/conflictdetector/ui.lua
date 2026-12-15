-- The window: a common header, then the Graph and List tabs. It only reads
-- CD.LastResult and Report.progress, so closing it never stops a scan.
-- The main menu's "Problems" panel is out of reach: the wiki says FireProblem
-- only exists in the menu state, which cannot talk to the client.

local CD = ConflictDetector
local T = CD.T
local W = CD.Widgets
local Sources = CD.Sources

local UI = {}
CD.UI = UI

local MAX_SECTION_ROWS = 150 -- conflictdetector_duplicates lists them all
local ROW_HEIGHT = 18
local IGNORE_BUTTON_WIDTH = 250 -- longest translation with its icon
local RESTORE_SCROLL_FRAMES = 30
local COPY_BUTTON_WIDTH = 170
local COPIED_SECONDS = 2

-- data/conflictdetector/prefs.json: only "rating link hidden" for now.
local PREFS_PATH = "conflictdetector/prefs.json"
local prefs

local function loadPrefs()
    if prefs ~= nil then return prefs end
    prefs = {}
    local json = file.Read(PREFS_PATH, "DATA")
    local data = json ~= nil and util.JSONToTable(json, false, true) or nil
    if istable(data) then prefs.rateHidden = data.rateHidden == true end
    return prefs
end

local function savePrefs()
    file.CreateDir("conflictdetector")
    file.Write(PREFS_PATH, util.TableToJSON({ version = 1, rateHidden = loadPrefs().rateHidden == true }))
end

-- Only after a scan that found a pair (ignored ones count), never in the
-- demo, never once hidden, never as a popup.
local function showRating(result)
    if result == nil or result.demo or loadPrefs().rateHidden then return false end
    local found = result.full ~= nil and result.full.pairs or result.pairs
    return #found > 0
end

local function fitButton(button, text, extra)
    surface.SetFont(W.FontFor(text, W.FONT))
    button:SetWide(surface.GetTextSize(text) + extra)
end

local function rightBadge(row, style, text)
    local b = W.Badge(row, style, text)
    b:Dock(RIGHT)
    b:DockMargin(6, 1, 6, 1)
end

-- Icon, name, status badges and Workshop page button.
local function addonRow(card, pair, source)
    local row = vgui.Create("DPanel", card)
    row.Paint = W.NoPaint
    row:Dock(TOP)
    row:DockMargin(0, 4, 0, 0)
    row:SetTall(24)

    local isWorkshop = source.kind == Sources.KIND_WORKSHOP

    local icon = vgui.Create("DImage", row)
    icon:SetImage(isWorkshop and "icon16/world.png" or "icon16/folder.png")
    icon:SetSize(16, 16)
    icon:Dock(LEFT)
    icon:DockMargin(0, 4, 6, 4)

    -- A Workshop source without wsid only exists in the demo: no button.
    if isWorkshop and source.wsid ~= nil then
        local button = vgui.Create("DButton", row)
        button:SetText(T("ui.workshop_page"))
        button:SetImage("icon16/world_go.png")
        button:SetWide(150)
        button:Dock(RIGHT)
        button:SetTooltip(T("label.workshop", source.name, source.wsid))
        button.DoClick = function()
            W.OpenWorkshopPage(source.wsid)
        end
    elseif not isWorkshop then
        local note = W.Label(row, T("ui.local_folder"), W.FONT, W.COLOR_DIM)
        note:SizeToContents()
        note:Dock(RIGHT)
    end

    local otherWins = pair.wins[source == pair.a and pair.b or pair.a] or 0
    local wins = pair.wins[source] or 0
    if wins > 0 then
        local text = T("ui.active")
        if otherWins > 0 then text = text .. ": " .. wins end
        rightBadge(row, W.BADGES.active, text)
    end
    if pair.masked ~= nil and pair.masked.source == source then
        rightBadge(row, W.BADGES.hidden, T("ui.masked"))
    end

    local name = W.Label(row, Sources.Label(source), W.FONT_BOLD, W.COLOR_TEXT)
    name:Dock(FILL)
end

local function activeText(entry)
    if entry.activeVariant == nil then return T("ui.file_unknown") end
    local names = {}
    for _, copy in ipairs(entry.copies) do
        if copy.variant == entry.activeVariant then
            names[#names + 1] = Sources.Label(copy.source)
        end
    end
    return T("ui.file_active", table.concat(names, ", "))
end

-- File list built on first open. card.SetFilesOpen lets the graph open it.
local function filesToggle(card, pair, bar)
    local list = vgui.Create("DPanel", card)
    list.Paint = W.NoPaint
    list:Dock(TOP)
    list:DockMargin(16, 2, 0, 0)
    list:SetVisible(false)
    list.Think = W.FitChildren
    list.fitScroll = card.fitScroll

    local button = vgui.Create("DButton", bar)
    button:SetText(T("ui.show_files", #pair.files))
    button:SetImage("icon16/magnifier.png")
    button:SetWide(260)
    button:Dock(LEFT)

    card.fileRows = {}
    card.SetFilesOpen = function(open)
        if open and not list.built then
            list.built = true
            for i, entry in ipairs(pair.files) do
                card.fileRows[i] = W.FileRow(list, entry.path .. "   -   " .. activeText(entry), ROW_HEIGHT)
            end
        end
        list:SetVisible(open)
        W.ApplyFonts(list)
        button:SetText(open and T("ui.hide_files") or T("ui.show_files", #pair.files))
        card:InvalidateLayout()
    end

    button.DoClick = function()
        card.SetFilesOpen(not list:IsVisible())
    end
end

local function pairCard(scroll, pair)
    local card = vgui.Create("DPanel")
    scroll:AddItem(card)
    card:Dock(TOP)
    card:DockMargin(0, 0, 0, 8)
    card:DockPadding(10, 8, 10, 8)
    card.fitPadding = 8
    card.fitScroll = scroll
    card.Think = W.FitChildren
    card.Paint = function(self, w, h)
        draw.RoundedBox(4, 0, 0, w, h, W.COLOR_CARD)
        W.PaintAttention(self, w, h)
    end

    local top = vgui.Create("DPanel", card)
    top.Paint = W.NoPaint
    top:Dock(TOP)
    top:SetTall(22)

    W.Badge(top, W.BADGES[pair.adviceKind], CD.Report.PairTag(pair)):Dock(LEFT)

    local counts = W.Label(top, T("ui.pair_counts", pair.conflictFiles, pair.shared), W.FONT, W.COLOR_DIM)
    counts:Dock(FILL)
    counts:DockMargin(10, 0, 0, 0)

    addonRow(card, pair, pair.a)
    addonRow(card, pair, pair.b)

    for i, sentence in ipairs(CD.Summary.AdviceParts(pair)) do
        local l = W.WrappedLabel(card, sentence, i == 1 and W.FONT_BOLD or W.FONT, i == 1 and W.COLOR_TEXT or W.COLOR_DIM)
        l:DockMargin(0, i == 1 and 8 or 2, 0, 0)
    end

    local bar = vgui.Create("DPanel", card)
    bar.Paint = W.NoPaint
    bar:Dock(TOP)
    bar:DockMargin(0, 6, 0, 0)
    bar:SetTall(22)

    if CD.Ignored ~= nil then
        local ignore = vgui.Create("DButton", bar)
        ignore:SetText(T("ui.ignore_pair"))
        ignore:SetImage("icon16/bell_delete.png")
        ignore:SetWide(IGNORE_BUTTON_WIDTH)
        ignore:Dock(RIGHT)
        ignore.DoClick = function()
            if CD.LastResult ~= nil then CD.Ignored.Ignore(CD.LastResult, pair) end
        end
    end

    if #pair.files > 0 then
        filesToggle(card, pair, bar)
    end
    return card
end

local function collapsedSection(scroll, title, padding)
    local cat = vgui.Create("DCollapsibleCategory")
    scroll:AddItem(cat)
    cat:Dock(TOP)
    cat:DockMargin(0, 0, 0, 6)
    cat:SetLabel(title)

    local content = vgui.Create("DPanel")
    content.Paint = function(_, w, h)
        draw.RoundedBox(0, 0, 0, w, h, W.COLOR_CARD)
    end
    content:DockPadding(8, padding, 8, padding)
    return cat, content
end

local function ignoredRow(content, pair)
    local row = vgui.Create("DPanel", content)
    row.Paint = W.NoPaint
    row:Dock(TOP)
    row:DockMargin(0, 6, 0, 0)
    row:SetTall(22)

    local again = vgui.Create("DButton", row)
    again:SetText(T("ui.unignore_pair"))
    again:SetImage("icon16/arrow_undo.png")
    again:SetWide(IGNORE_BUTTON_WIDTH)
    again:Dock(RIGHT)
    again.DoClick = function()
        if CD.LastResult ~= nil then CD.Ignored.Unignore(CD.LastResult, pair) end
    end

    W.Badge(row, W.BADGES[pair.adviceKind], CD.Report.PairTag(pair)):Dock(LEFT)

    local names = W.Label(row, Sources.Label(pair.a) .. "  /  " .. Sources.Label(pair.b), W.FONT, W.COLOR_TEXT)
    names:Dock(FILL)
    names:DockMargin(10, 0, 8, 0)
end

local function ignoredSection(scroll, result)
    local ignored = result.ignoredPairs or {}
    if #ignored == 0 or CD.Ignored == nil then return end

    local cat, content = collapsedSection(scroll, T("ui.section_ignored", #ignored), 6)
    content.fitPadding = 6
    content.fitScroll = scroll
    content.Think = W.FitChildren

    W.WrappedLabel(content, T("ui.ignored_help"), W.FONT, W.COLOR_DIM)
    for _, pair in ipairs(ignored) do
        ignoredRow(content, pair)
    end

    -- First guess; FitChildren corrects it once the text has wrapped.
    content:SetTall(44 + #ignored * 28)
    cat:SetContents(content)
    cat:SetExpanded(false)
end

-- Returns the category and its rows, in the order of `rows`.
local function section(scroll, title, rows)
    local cat, content = collapsedSection(scroll, title, 4)
    local panels = {}
    for i, text in ipairs(rows) do
        panels[i] = W.FileRow(content, text, ROW_HEIGHT)
        panels[i].label:SetTextColor(W.COLOR_TEXT)
    end
    content:SetTall(#rows * ROW_HEIGHT + 8)

    cat:SetContents(content)
    cat:SetExpanded(false)
    return cat, panels
end

local function copyNames(entry)
    local names = {}
    for i, copy in ipairs(entry.copies) do
        names[i] = Sources.Label(copy.source)
    end
    return table.concat(names, ", ")
end

local function bottomSections(frame, scroll, result)
    ignoredSection(scroll, result)

    local rows = {}
    for _, entry in ipairs(result.overrides) do
        rows[#rows + 1] = entry.path .. "   -   " .. activeText(entry)
    end
    local cat, panels = section(scroll, T("ui.section_overrides", #result.overrides), rows)
    frame.overridesSection = cat
    for i, entry in ipairs(result.overrides) do
        frame.rowByEntry[entry] = panels[i]
    end

    rows = {}
    for i, entry in ipairs(result.duplicates) do
        if i > MAX_SECTION_ROWS then
            rows[#rows + 1] = T("ui.more", #result.duplicates - MAX_SECTION_ROWS)
            break
        end
        rows[#rows + 1] = entry.path .. "   -   " .. copyNames(entry)
    end
    section(scroll, T("ui.section_duplicates", #result.duplicates), rows)

    rows = {}
    for _, info in ipairs(result.skipped) do
        rows[#rows + 1] = T("label.workshop", info.name, info.wsid or "?") .. "   -   " .. info.reason
    end
    section(scroll, T("ui.section_skipped", #result.skipped), rows)
end

local function buildList(frame, result)
    local scroll = frame.scroll
    scroll:Clear()
    frame.cardByPair = {}
    frame.rowByEntry = {}
    frame.focus = nil

    if result == nil then
        local card = W.TextCard(nil, T("ui.no_scan"), W.FONT_BOLD, W.COLOR_TEXT)
        scroll:AddItem(card)
        card:Dock(TOP)
        card.fitScroll = scroll
        return
    end

    if not W.HasProblems(result) then
        local card = W.AllClear(nil, result, scroll)
        scroll:AddItem(card)
        card:Dock(TOP)
        card:DockMargin(0, 0, 0, 8)
    end

    for _, pair in ipairs(result.pairs) do
        frame.cardByPair[pair] = pairCard(scroll, pair)
    end

    bottomSections(frame, scroll, result)
end

function UI.Refresh()
    local frame = UI.frame
    if not IsValid(frame) then return end

    local result = CD.LastResult
    frame.shownResult = result

    if result == nil then
        frame.lastScan:SetText("")
        frame.counters:SetText("")
    else
        local stats = result.stats
        frame.lastScan:SetText(T("ui.last_scan", CD.FormatSeconds(result.elapsed, 1), stats.workshopMounted, stats.folders, stats.fromCache))
        frame.counters:SetText(T("ui.counters", #result.pairs, #result.conflicts, #result.masked, #result.overrides))
    end

    buildList(frame, result)
    frame.graph:SetResult(result)
    frame.rate:SetVisible(showRating(result))
    frame:InvalidateLayout()
    W.ApplyFonts(frame)
end

-- "Show in the list" from the graph: switch tabs, open what is needed, wait
-- for the layout to settle, then scroll to the target and make it pulse.
local SCROLL_TIME = 0.45
local MAX_SETTLE_FRAMES = 60

local function clearHighlight(panel)
    panel.highlight, panel.attentionStart = false, nil
end

local function clearHighlights(frame)
    for _, card in pairs(frame.cardByPair) do
        if IsValid(card) then
            clearHighlight(card)
            for _, row in ipairs(card.fileRows or {}) do clearHighlight(row) end
        end
    end
    for _, row in pairs(frame.rowByEntry) do
        if IsValid(row) then clearHighlight(row) end
    end
end

local function canvasY(frame, panel)
    local canvas = frame.scroll:GetCanvas()
    local y = 0
    while IsValid(panel) and panel ~= canvas do
        y = y + panel:GetY()
        panel = panel:GetParent()
    end
    return y
end

local function focus(frame, scrollTo, pulse)
    frame.sheet:SwitchToName(T("ui.tab_list"))
    for _, p in ipairs(pulse) do p.highlight = true end
    frame.focus = { target = scrollTo, pulse = pulse, frames = 0, stable = 0 }
end

-- Cards fit their height over a few frames and a section may still be
-- expanding: wait until the target's position and the list height hold still.
local function updateFocus(frame)
    local f = frame.focus
    if f == nil then return end
    if not IsValid(f.target) then frame.focus = nil return end

    local y = canvasY(frame, f.target)
    local key = y .. ":" .. frame.scroll:GetCanvas():GetTall()
    f.frames = f.frames + 1
    if key == f.lastKey then f.stable = f.stable + 1 else f.stable = 0 end
    f.lastKey = key
    if f.stable < 2 and f.frames < MAX_SETTLE_FRAMES then return end

    frame.focus = nil
    local wanted = math.max(0, y - math.floor(frame.scroll:GetTall() / 3))
    if W.ReduceMotion() then
        frame.scroll:GetVBar():SetScroll(wanted)
        return
    end
    frame.scroll:GetVBar():AnimateTo(wanted, SCROLL_TIME, 0, -1)
    local start = RealTime() + SCROLL_TIME
    for _, p in ipairs(f.pulse) do
        if IsValid(p) then p.attentionStart = start end
    end
end

-- A link about a single file targets that file's row.
function UI.ShowPairInList(pair)
    local frame = UI.frame
    if not IsValid(frame) or frame.cardByPair == nil then return end
    local card = frame.cardByPair[pair]
    if not IsValid(card) then return end

    clearHighlights(frame)
    if card.SetFilesOpen ~= nil then card.SetFilesOpen(true) end
    local pulse, target = { card }, card
    if #pair.files == 1 and IsValid(card.fileRows[1]) then
        target = card.fileRows[1]
        pulse[2] = target
    end
    focus(frame, target, pulse)
end

function UI.ShowEntriesInList(entries)
    local frame = UI.frame
    if not IsValid(frame) or frame.rowByEntry == nil then return end

    clearHighlights(frame)
    local rows = {}
    for _, entry in ipairs(entries) do
        local row = frame.rowByEntry[entry]
        if IsValid(row) then rows[#rows + 1] = row end
    end
    if IsValid(frame.overridesSection) then frame.overridesSection:SetExpanded(true) end
    if #rows == 0 then
        frame.sheet:SwitchToName(T("ui.tab_list"))
        return
    end
    focus(frame, rows[1], rows)
end

local function updateStatus(frame)
    local running = CD.Scanner.IsRunning()
    frame.scanButton:SetEnabled(not running)
    W.SetText(frame.scanButton, running and T("ui.scanning") or T("ui.scan"))

    local progress = CD.Report.progress
    if running and progress ~= nil and progress.total > 0 then
        W.SetText(frame.status, T("ui.progress", T(progress.phase), progress.done, progress.total))
        frame.progress:SetFraction(progress.done / progress.total)
    elseif running then
        W.SetText(frame.status, T("ui.scanning"))
        frame.progress:SetFraction(0)
    else
        W.SetText(frame.status, T("ui.ready"))
        frame.progress:SetFraction(CD.LastResult ~= nil and 1 or 0)
    end

    if not running and frame.shownResult ~= CD.LastResult then
        UI.Refresh()
    end

    frame.copyButton:SetEnabled(CD.LastResult ~= nil and not running and CD.CopyReport ~= nil)
    local showCopied = frame.copiedUntil ~= nil and SysTime() < frame.copiedUntil
    if frame.copied:IsVisible() ~= showCopied then
        frame.copied:SetVisible(showCopied)
        frame.counters:SetVisible(not showCopied)
        frame.countersRow:InvalidateLayout()
    end

    -- Keeps the list in place while the rebuilt cards take their height.
    if frame.restoreScroll ~= nil then
        frame.scroll:GetVBar():SetScroll(frame.restoreScroll)
        frame.restoreFrames = frame.restoreFrames - 1
        if frame.restoreFrames <= 0 then frame.restoreScroll = nil end
    end
end

hook.Add("ConflictDetector.IgnoredChanged", "ConflictDetector.UI", function(result)
    local frame = UI.frame
    if not IsValid(frame) or result ~= CD.LastResult then return end
    local scroll = frame.scroll:GetVBar():GetScroll()
    UI.Refresh()
    frame.restoreScroll = scroll
    frame.restoreFrames = RESTORE_SCROLL_FRAMES
end)

local function buildHeader(frame)
    local header = vgui.Create("DPanel", frame)
    header.Paint = W.NoPaint
    header:Dock(TOP)
    header:SetTall(56)

    local scanButton = vgui.Create("DButton", header)
    scanButton:SetImage("icon16/magnifier.png")
    scanButton:SetWide(180)
    scanButton:Dock(LEFT)
    scanButton:DockMargin(0, 6, 0, 6)
    scanButton.DoClick = function()
        CD.StartScan({ silent = true })
    end
    frame.scanButton = scanButton

    local right = vgui.Create("DPanel", header)
    right.Paint = W.NoPaint
    right:Dock(FILL)
    right:DockMargin(10, 0, 0, 0)

    frame.status = W.Label(right, "", W.FONT_BOLD, W.COLOR_TEXT)
    frame.status:Dock(TOP)
    frame.status:SetTall(18)

    frame.progress = vgui.Create("DProgress", right)
    frame.progress:Dock(TOP)
    frame.progress:SetTall(12)
    frame.progress:DockMargin(0, 1, 0, 1)

    frame.lastScan = W.Label(right, "", W.FONT, W.COLOR_DIM)
    frame.lastScan:Dock(TOP)
    frame.lastScan:SetTall(18)

    local note = vgui.Create("DPanel", frame)
    note.Paint = W.NoPaint
    note:Dock(TOP)
    note:SetTall(20)
    note:DockMargin(0, 4, 0, 0)
    local info = vgui.Create("DImage", note)
    info:SetImage("icon16/information.png")
    info:SetSize(16, 16)
    info:Dock(LEFT)
    info:DockMargin(0, 2, 6, 2)
    W.Label(note, T("ui.reliability"), W.FONT, W.COLOR_DIM):Dock(FILL)

    return header
end

local function openCopyMenu(frame)
    local menu = DermaMenu()
    local function choose(withFiles, code)
        if CD.CopyReport ~= nil and CD.CopyReport.Copy(CD.LastResult, withFiles, code) then
            frame.copiedUntil = SysTime() + COPIED_SECONDS
        end
    end
    menu:AddOption(T("ui.copy_summary"), function() choose(false) end)
    menu:AddOption(T("ui.copy_with_files"), function() choose(true) end)
    -- Hebrew falls back to English, so it also gets the first two only.
    if CD.Lang.Current() ~= "en" then
        menu:AddSpacer()
        menu:AddOption(T("ui.copy_summary_en"), function() choose(false, "en") end)
        menu:AddOption(T("ui.copy_with_files_en"), function() choose(true, "en") end)
    end
    W.ApplyFonts(menu)
    menu:Open()
end

-- "Report copied" replaces the counters for a moment: side by side they
-- do not fit in most languages.
local function buildCountersRow(frame)
    local row = vgui.Create("DPanel", frame)
    row.Paint = W.NoPaint
    row:Dock(TOP)
    row:SetTall(22)
    row:DockMargin(0, 4, 0, 4)
    frame.countersRow = row

    local copy = vgui.Create("DButton", row)
    copy:SetText(T("ui.copy_report"))
    copy:SetImage("icon16/page_copy.png")
    copy:SetWide(COPY_BUTTON_WIDTH)
    copy:Dock(RIGHT)
    copy.DoClick = function() openCopyMenu(frame) end
    frame.copyButton = copy

    local copied = vgui.Create("DPanel", row)
    copied.Paint = W.NoPaint
    copied:Dock(FILL)
    copied:SetVisible(false)
    local tick = vgui.Create("DImage", copied)
    tick:SetImage("icon16/tick.png")
    tick:SetSize(16, 16)
    tick:Dock(LEFT)
    tick:DockMargin(0, 3, 4, 3)
    W.Label(copied, T("ui.copied"), W.FONT, W.COLOR_TEXT):Dock(FILL)
    frame.copied = copied

    frame.counters = W.Label(row, "", W.FONT_BOLD, W.COLOR_TEXT)
    frame.counters:Dock(FILL)
end

local function convarCheckBox(frame, text, convar, value, margin)
    local box = vgui.Create("DCheckBoxLabel", frame)
    box:Dock(BOTTOM)
    box:DockMargin(0, margin, 0, 0)
    box:SetText(text)
    box:SetTextColor(W.COLOR_TEXT)
    box:SetConVar(convar)
    box:SetValue(value)
end

local function buildRating(frame)
    local rate = vgui.Create("DPanel", frame)
    rate.Paint = W.NoPaint
    rate:Dock(BOTTOM)
    rate:DockMargin(0, 6, 0, 0)
    rate:SetTall(22)
    rate:SetVisible(false)
    frame.rate = rate

    local rateButton = vgui.Create("DButton", rate)
    rateButton:SetText(T("ui.rate"))
    rateButton:SetImage("icon16/star.png")
    fitButton(rateButton, T("ui.rate"), 44)
    rateButton:Dock(LEFT)
    rateButton.DoClick = function()
        W.OpenWorkshopPage(CD.WORKSHOP_ID)
    end

    local hide = vgui.Create("DButton", rate)
    hide:SetText(T("ui.rate_hide"))
    hide:SetImage("icon16/cross.png")
    fitButton(hide, T("ui.rate_hide"), 44)
    hide:Dock(LEFT)
    hide:DockMargin(8, 0, 0, 0)
    hide.DoClick = function()
        loadPrefs().rateHidden = true
        savePrefs()
        rate:SetVisible(false)
        frame:InvalidateLayout()
    end
end

-- Tab names double as SwitchToName keys.
local function buildTabs(frame)
    local sheet = vgui.Create("DPropertySheet", frame)
    sheet:Dock(FILL)
    frame.sheet = sheet

    local graphHolder = vgui.Create("DPanel", sheet)
    graphHolder.Paint = W.NoPaint
    graphHolder:DockPadding(4, 4, 4, 4)
    frame.graph = CD.GraphView.Create(graphHolder)
    frame.graph.panel:Dock(FILL)
    sheet:AddSheet(T("ui.tab_graph"), graphHolder, "icon16/chart_organisation.png")

    local listHolder = vgui.Create("DPanel", sheet)
    listHolder.Paint = W.NoPaint
    listHolder:DockPadding(4, 4, 4, 4)
    frame.scroll = vgui.Create("DScrollPanel", listHolder)
    frame.scroll:Dock(FILL)
    sheet:AddSheet(T("ui.tab_list"), listHolder, "icon16/application_view_list.png")
end

function UI.Open()
    if IsValid(UI.frame) then
        UI.frame:MakePopup()
        UI.frame:MoveToFront()
        return
    end

    W.UpdateFonts(true)
    local frame = vgui.Create("DFrame")
    UI.frame = frame
    frame:SetTitle(T("ui.title") .. " v" .. CD.VERSION)
    frame:SetSize(math.min(1100, ScrW() - 40), math.min(720, ScrH() - 40))
    frame:SetSizable(true)
    -- Two columns of bubbles next to the explanation panel: with one, some
    -- lines would run through bubbles.
    frame:SetMinWidth(math.min(900, ScrW() - 40))
    frame:SetMinHeight(440)
    frame:Center()
    frame:DockPadding(10, 32, 10, 10)
    frame.Paint = function(_, w, h)
        draw.RoundedBox(6, 0, 0, w, h, W.COLOR_BG)
        draw.RoundedBox(6, 0, 0, w, 24, W.COLOR_HEADER)
    end

    local header = buildHeader(frame)
    buildCountersRow(frame)
    convarCheckBox(frame, T("ui.autoscan"), CD.AutoScan.CONVAR, CD.AutoScan.IsEnabled(), 8)
    convarCheckBox(frame, T("ui.reducemotion"), W.REDUCE_MOTION_CONVAR, W.ReduceMotion(), 6)
    buildRating(frame)
    buildTabs(frame)

    -- Not the DFrame's own Think: overriding it breaks dragging and resizing.
    header.Think = function()
        updateStatus(frame)
        updateFocus(frame)
    end

    frame:MakePopup()
    UI.Refresh()
    updateStatus(frame)
    W.ApplyFonts(frame)
end

concommand.Add("conflictdetector_menu", function()
    UI.Open()
end, nil, T("help.menu"))

-- The wiki wants tool categories added from AddToolMenuCategories and
-- options from PopulateToolMenu (Sandbox and derived gamemodes).
hook.Add("AddToolMenuCategories", "ConflictDetector.ToolCategory", function()
    spawnmenu.AddToolCategory("Utilities", "ConflictDetector", T("ui.menu_category"))
end)

hook.Add("PopulateToolMenu", "ConflictDetector.ToolMenu", function()
    spawnmenu.AddToolMenuOption("Utilities", "ConflictDetector", "conflictdetector_panel",
        T("ui.menu_name"), nil, nil, function(panel)
            panel:Help(T("ui.menu_help"))
            panel:Button(T("ui.menu_open"), "conflictdetector_menu")
            -- Narrow panel: short checkbox labels, details below.
            panel:CheckBox(T("ui.autoscan_short"), CD.AutoScan.CONVAR)
            panel:Help(T("ui.autoscan_help"))
            panel:CheckBox(T("ui.reducemotion_short"), W.REDUCE_MOTION_CONVAR)
            panel:Help(T("ui.reducemotion_help"))
            W.UpdateFonts(false) -- inside a hook: no font creation
            W.ApplyFonts(panel)
        end)
end)

-- Context menu (C) icon. width, height and onewindow come from Sandbox's
-- contextmenu.lua, which opens a small DFrame we replace with our window.
-- The game ships only two 64 px icons, hence the scaled silkicon fallback.
local DESKTOP_ICON = "conflictdetector/icon64.png"
local DESKTOP_ICON_FALLBACK = "icon16/chart_organisation.png"

list.Set("DesktopWindows", "ConflictDetector", {
    title     = T("ui.desktop_title"),
    icon      = file.Exists("materials/" .. DESKTOP_ICON, "GAME") and DESKTOP_ICON or DESKTOP_ICON_FALLBACK,
    width     = 300,
    height    = 100,
    onewindow = false,
    init      = function(_, window)
        window:Remove()
        UI.Open()
    end,
})
