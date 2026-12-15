-- The "Graph" tab: tiles drawn by hand (graph.lua gives the positions), an
-- explanation panel and a legend. Nothing is told by color alone: every edge
-- has a line style and a text label, arrows start from the loaded copy, a
-- masked addon is hatched and has a "does nothing" status.

local CD = ConflictDetector
local T = CD.T
local W = CD.Widgets
local Graph = CD.Graph
local Sources = CD.Sources

local GraphView = {}
CD.GraphView = GraphView

local COLOR_TILE        = Color(38, 40, 45)
local COLOR_TILE_LINE   = Color(70, 72, 80)
local COLOR_NODE        = Color(56, 59, 66)
local COLOR_NODE_MASKED = Color(46, 46, 49)
local COLOR_HATCH       = Color(85, 85, 90)
local COLOR_THUMB_BG    = Color(28, 29, 32)
local COLOR_LABEL_BG    = Color(22, 23, 26)
local COLOR_HOVER       = Color(255, 255, 255)
local COLOR_SELECT      = Color(255, 220, 60)
local COLOR_TOOLTIP     = Color(15, 15, 18, 240)

-- dash = { dash, gap }
local STYLES = {
    conflict  = { color = Color(235, 80, 80),   width = 3, dash = nil },
    masked    = { color = Color(240, 180, 40),  width = 2, dash = nil },
    base      = { color = Color(240, 150, 60),  width = 2, dash = { 8, 6 } },
    identical = { color = Color(150, 150, 155), width = 1, dash = { 2, 4 } },
}

-- Appearance animation, once per scan result: tiles fade in, lines are traced
-- from the loaded copy, then masked addons fade to their final look. Only
-- fades and growing lines (no flashing); skipped with reduced motion.
local ANIM_FADE_END   = 0.3
local ANIM_TRACE_END  = 0.9
local ANIM_LABEL_FROM = 0.6
local ANIM_MASK_END   = 1.2

local THUMB = 48
local DETAIL_THUMB = 96
local ARROW = 11
local MAX_DETAIL_FILES = 12

local function nodeName(n)
    local source = n.source
    if source.kind == Sources.KIND_BASE then return T("graph.base_name") end
    return source.title or source.name
end

local function nodeKind(n)
    local source = n.source
    if source.kind == Sources.KIND_WORKSHOP then
        if source.wsid == nil then return T("graph.kind_workshop_noid") end
        return T("graph.kind_workshop", source.wsid)
    end
    if source.kind == Sources.KIND_FOLDER then return T("graph.kind_folder") end
    return T("graph.kind_base")
end

local STATUS = {
    masked  = { key = "graph.status_masked",  icon = "icon16/cancel.png" },
    loaded  = { key = "graph.status_loaded",  icon = "icon16/tick.png" },
    partial = { key = "graph.status_partial", icon = "icon16/tick.png" },
}

local function edgeLines(e)
    local lines = {}
    if e.kind == Graph.KIND_CONFLICT then
        lines[1] = T("graph.files", e.conflictFiles)
        if e.arrowToA and e.arrowToB then
            lines[2] = T("graph.rel_mixed")
        elseif e.arrowToA or e.arrowToB then
            lines[2] = T("graph.rel_overwrites")
        else
            lines[2] = T("graph.rel_unknown")
        end
        if e.family then lines[3] = T("graph.rel_family") end
    elseif e.kind == Graph.KIND_MASKED then
        lines[1] = T("graph.masked_files", e.masked.count, e.masked.total)
        lines[2] = T("graph.rel_masks")
    elseif e.kind == Graph.KIND_BASE then
        lines[1] = T("graph.files", e.baseFiles)
        lines[2] = (e.arrowToA or e.arrowToB) and T("graph.rel_overwrites") or T("graph.rel_unknown")
    else
        lines[1] = T("graph.files", e.identical)
        lines[2] = T("graph.rel_identical")
    end
    -- "4 file(s) - 459 identical"
    if e.kind ~= Graph.KIND_IDENTICAL and e.identical > 0 then
        lines[1] = T("graph.with_identical", lines[1], e.identical)
    end
    return lines
end

local function groupTitle(group)
    local what
    if group.conflictFiles > 0 then
        what = T("graph.tile_conflicts", group.conflictFiles)
    elseif group.masked > 0 then
        what = T("graph.tile_masked", group.masked)
    elseif group.baseFiles > 0 then
        what = T("graph.tile_base", group.baseFiles)
    else
        what = T("graph.tile_identical", group.identical)
    end
    if group.identical > 0 and (group.conflictFiles > 0 or group.masked > 0 or group.baseFiles > 0) then
        what = T("graph.with_identical", what, group.identical)
    end
    return T("graph.tile", group.index, what)
end

-- Where a ray from the center of a box leaves it.
local function boxExit(cx, cy, hw, hh, dx, dy)
    local tx = dx ~= 0 and hw / math.abs(dx) or math.huge
    local ty = dy ~= 0 and hh / math.abs(dy) or math.huge
    local t = math.min(tx, ty)
    return cx + dx * t, cy + dy * t
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function segmentDistance(px, py, x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 0 then t = clamp(((px - x1) * dx + (py - y1) * dy) / len2, 0, 1) end
    local qx, qy = x1 + dx * t - px, y1 + dy * t - py
    return math.sqrt(qx * qx + qy * qy)
end

-- Parallel 1-pixel lines. Only the part between distances s0 and s1 from
-- (x1, y1) is drawn; dashes keep their place while a line is being traced.
local function drawLine(x1, y1, x2, y2, style, s0, s1)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return end
    s0 = math.max(0, s0 or 0)
    s1 = math.min(len, s1 or len)
    if s1 - s0 < 0.5 then return end
    local ux, uy = dx / len, dy / len
    local nx, ny = -uy, ux

    surface.SetDrawColor(style.color.r, style.color.g, style.color.b, 255)
    local half = (style.width - 1) / 2
    for k = -half, half do
        local ox, oy = nx * k, ny * k
        if style.dash == nil then
            surface.DrawLine(x1 + ux * s0 + ox, y1 + uy * s0 + oy, x1 + ux * s1 + ox, y1 + uy * s1 + oy)
        else
            local on, off = style.dash[1], style.dash[2]
            local pos = 0
            while pos < s1 do
                local a, b = math.max(pos, s0), math.min(pos + on, s1)
                if b > a then
                    surface.DrawLine(x1 + ux * a + ox, y1 + uy * a + oy, x1 + ux * b + ox, y1 + uy * b + oy)
                end
                pos = pos + on + off
            end
        end
    end
end

local function drawArrow(tipX, tipY, ux, uy, color)
    local bx, by = tipX - ux * ARROW, tipY - uy * ARROW
    local nx, ny = -uy * ARROW * 0.55, ux * ARROW * 0.55
    local p1 = { x = tipX, y = tipY }
    local p2 = { x = bx + nx, y = by + ny }
    local p3 = { x = bx - nx, y = by - ny }
    -- The wiki wants clockwise vertices (positive area with y down).
    local area = (p2.x - p1.x) * (p3.y - p1.y) - (p3.x - p1.x) * (p2.y - p1.y)
    if area < 0 then p2, p3 = p3, p2 end
    draw.NoTexture()
    surface.SetDrawColor(color.r, color.g, color.b, 255)
    surface.DrawPoly({ p1, p2, p3 })
end

local function drawHatch(x, y, w, h, alpha)
    surface.SetDrawColor(COLOR_HATCH.r, COLOR_HATCH.g, COLOR_HATCH.b, alpha or 255)
    for i = -h, w, 10 do
        local t0, t1 = math.max(0, -i), math.min(h, w - i)
        if t0 < t1 then
            surface.DrawLine(x + i + t0, y + h - t0, x + i + t1, y + h - t1)
        end
    end
end

-- dimmed: boolean, or 0..1 during the animation.
local function drawThumb(source, x, y, size, dimmed)
    if dimmed == true then dimmed = 1 elseif not dimmed then dimmed = 0 end
    local mat = CD.Thumbs.Get(source)
    if mat ~= nil then
        surface.SetMaterial(mat)
        local c = 255 - 145 * dimmed
        surface.SetDrawColor(c, c, c, 255)
        surface.DrawTexturedRect(x, y, size, size)
        return
    end

    surface.SetDrawColor(COLOR_THUMB_BG.r, COLOR_THUMB_BG.g, COLOR_THUMB_BG.b, 255)
    surface.DrawRect(x, y, size, size)
    local path = "icon16/world.png"
    if source.kind == Sources.KIND_FOLDER then
        path = "icon16/folder.png"
    elseif source.kind == Sources.KIND_BASE then
        path = "icon16/controller.png"
    end
    surface.SetMaterial(W.Icon(path))
    surface.SetDrawColor(255, 255, 255, 255 - 115 * dimmed)
    local s = size >= 64 and 32 or 16
    surface.DrawTexturedRect(x + (size - s) / 2, y + (size - s) / 2, s, s)
end

-- Once per layout, not every frame.
local function computeGeometry(model)
    for _, group in ipairs(model.groups) do
        for _, n in ipairs(group.nodes) do
            n.ax, n.ay = group.x + n.x, group.y + n.y
            n.cx, n.cy = n.ax + n.w / 2, n.ay + n.h / 2
            local maxW = n.w - THUMB - 22
            n.nameFont = W.FontFor(nodeName(n), W.FONT_BOLD)
            n.kindFont = W.FontFor(nodeKind(n), W.FONT)
            n.shortName, n.cut = W.FitText(nodeName(n), n.nameFont, maxW)
            n.kindText = W.FitText(nodeKind(n), n.kindFont, maxW)
        end
    end

    surface.SetFont(W.FONT_BOLD)
    for _, e in ipairs(model.edges) do
        local a, b = e.a, e.b
        local dx, dy = b.cx - a.cx, b.cy - a.cy
        local len = math.sqrt(dx * dx + dy * dy)
        if len < 1 then len, dx, dy = 1, 1, 0 end
        e.ux, e.uy = dx / len, dy / len
        e.x1, e.y1 = boxExit(a.cx, a.cy, a.w / 2 + 3, a.h / 2 + 3, e.ux, e.uy)
        e.x2, e.y2 = boxExit(b.cx, b.cy, b.w / 2 + 3, b.h / 2 + 3, -e.ux, -e.uy)

        e.lines = edgeLines(e)
        local lw, lh = 0, 0
        for _, text in ipairs(e.lines) do
            local tw, th = surface.GetTextSize(text)
            lw, lh = math.max(lw, tw), lh + th
        end
        e.lw, e.lh = lw + 12, lh + 6
        e.lx = math.floor((e.x1 + e.x2) / 2 - e.lw / 2)
        e.ly = math.floor((e.y1 + e.y2) / 2 - e.lh / 2)
    end
end

-- Labels first, then nodes, then lines.
local function hitTest(model, x, y)
    for _, e in ipairs(model.edges) do
        if x >= e.lx and x <= e.lx + e.lw and y >= e.ly and y <= e.ly + e.lh then return e end
    end
    for _, n in ipairs(model.nodes) do
        if x >= n.ax and x <= n.ax + n.w and y >= n.ay and y <= n.ay + n.h then return n end
    end
    for _, e in ipairs(model.edges) do
        if segmentDistance(x, y, e.x1, e.y1, e.x2, e.y2) <= 5 then return e end
    end
    return nil
end

-- trace: 0..1 while animating. The line grows from the loaded copy (both ends
-- when each side wins a part), the arrow head riding on its tip.
local function paintEdge(e, hovered, selected, trace)
    local style = STYLES[e.kind]
    trace = trace or 1
    if trace <= 0 then return end
    local dx, dy = e.x2 - e.x1, e.y2 - e.y1
    local len = math.sqrt(dx * dx + dy * dy)
    local done = len * trace

    local fromA = e.arrowToB or not e.arrowToA
    local fromB = e.arrowToA
    local outline = (selected or hovered) and { color = selected and COLOR_SELECT or COLOR_HOVER, width = style.width + 4 } or nil
    local parts = {}
    if trace >= 1 then
        parts[1] = { 0, len }
    else
        if fromA then parts[#parts + 1] = { 0, done } end
        if fromB then parts[#parts + 1] = { len - done, len } end
    end

    for _, part in ipairs(parts) do
        if outline ~= nil then drawLine(e.x1, e.y1, e.x2, e.y2, outline, part[1], part[2]) end
    end
    for _, part in ipairs(parts) do
        drawLine(e.x1, e.y1, e.x2, e.y2, style, part[1], part[2])
    end
    if e.arrowToB then drawArrow(e.x1 + e.ux * done, e.y1 + e.uy * done, e.ux, e.uy, style.color) end
    if e.arrowToA then drawArrow(e.x2 - e.ux * done, e.y2 - e.uy * done, -e.ux, -e.uy, style.color) end
end

local function paintEdgeLabel(e, hovered, selected)
    local style = STYLES[e.kind]
    draw.RoundedBox(4, e.lx, e.ly, e.lw, e.lh, COLOR_LABEL_BG)
    local outline = selected and COLOR_SELECT or (hovered and COLOR_HOVER or style.color)
    surface.SetDrawColor(outline.r, outline.g, outline.b, 255)
    surface.DrawOutlinedRect(e.lx, e.ly, e.lw, e.lh, selected and 2 or 1)

    local y = e.ly + 3
    for i, text in ipairs(e.lines) do
        local _, th = draw.SimpleText(text, i == 1 and W.FONT_BOLD or W.FONT, e.lx + e.lw / 2, y,
            i == 1 and W.COLOR_TEXT or W.COLOR_DIM, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP)
        y = y + th
    end
end

-- maskLevel: 0..1 while a masked node fades to its final look.
local function paintNode(n, hovered, selected, maskLevel)
    local x, y, w, h = n.ax, n.ay, n.w, n.h
    local m = n.masked and (maskLevel or 1) or 0
    if m >= 1 then
        draw.RoundedBox(6, x, y, w, h, COLOR_NODE_MASKED)
    else
        draw.RoundedBox(6, x, y, w, h, COLOR_NODE)
        if m > 0 then
            draw.RoundedBox(6, x, y, w, h, Color(COLOR_NODE_MASKED.r, COLOR_NODE_MASKED.g, COLOR_NODE_MASKED.b, 255 * m))
        end
    end
    if m > 0 then drawHatch(x + 2, y + 2, w - 4, h - 4, 255 * m) end

    drawThumb(n.source, x + 8, y + 8, THUMB, m)

    local tx = x + THUMB + 16
    draw.SimpleText(n.shortName, n.nameFont or W.FONT_BOLD, tx, y + 7, W.COLOR_TEXT)
    draw.SimpleText(n.kindText, n.kindFont or W.FONT, tx, y + 23, W.COLOR_DIM)

    local status = STATUS[n.status]
    if status ~= nil and (not n.masked or m > 0) then
        local previous = surface.GetAlphaMultiplier()
        if n.masked and m < 1 then surface.SetAlphaMultiplier(previous * m) end
        surface.SetMaterial(W.Icon(status.icon))
        surface.SetDrawColor(255, 255, 255, 255)
        surface.DrawTexturedRect(tx, y + 40, 16, 16)
        draw.SimpleText(T(status.key), W.FONT_BOLD, tx + 20, y + 41, W.COLOR_TEXT)
        surface.SetAlphaMultiplier(previous)
    end

    if selected then
        surface.SetDrawColor(COLOR_SELECT.r, COLOR_SELECT.g, COLOR_SELECT.b, 255)
        surface.DrawOutlinedRect(x - 3, y - 3, w + 6, h + 6, 3)
    elseif hovered then
        surface.SetDrawColor(COLOR_HOVER.r, COLOR_HOVER.g, COLOR_HOVER.b, 255)
        surface.DrawOutlinedRect(x - 1, y - 1, w + 2, h + 2, 1)
    end
end

-- Rebuilding the same result (duplicates option, window reopened) does not
-- replay the animation.
local animated = setmetatable({}, { __mode = "k" })

local function smooth(v)
    v = clamp(v, 0, 1)
    return v * v * (3 - 2 * v)
end

-- Starts on the first paint, so it is seen even if the List tab was shown
-- first. SysTime: the wiki advises it for real-world timing.
local function animTime(view)
    if view.animPending then
        view.animPending = false
        animated[view.result] = true
        if not W.ReduceMotion() then view.animStart = SysTime() end
    end
    if view.animStart == nil then return nil end
    local t = SysTime() - view.animStart
    if t >= ANIM_MASK_END or W.ReduceMotion() then
        view.animStart = nil
        return nil
    end
    return t
end

local function withAlpha(alpha, fn, ...)
    if alpha <= 0 then return end
    local previous = surface.GetAlphaMultiplier()
    surface.SetAlphaMultiplier(previous * alpha)
    fn(...)
    surface.SetAlphaMultiplier(previous)
end

local function paintTile(group)
    draw.RoundedBox(6, group.x, group.y, group.w, group.h, COLOR_TILE)
    surface.SetDrawColor(COLOR_TILE_LINE.r, COLOR_TILE_LINE.g, COLOR_TILE_LINE.b, 255)
    surface.DrawOutlinedRect(group.x, group.y, group.w, group.h, 1)
    draw.SimpleText(group.title, W.FontFor(group.title, W.FONT_BOLD), group.x + 10, group.y + 6, W.COLOR_TEXT)
end

local function paintCanvas(view, w)
    local model = view.model
    if model == nil then return end

    local t = animTime(view)
    local fade, trace, labels, mask = 1, nil, 1, nil
    if t ~= nil then
        fade   = smooth(t / ANIM_FADE_END)
        trace  = smooth((t - ANIM_FADE_END) / (ANIM_TRACE_END - ANIM_FADE_END))
        labels = smooth((t - ANIM_LABEL_FROM) / (ANIM_TRACE_END - ANIM_LABEL_FROM))
        mask   = smooth((t - ANIM_TRACE_END) / (ANIM_MASK_END - ANIM_TRACE_END))
    end

    for _, group in ipairs(model.groups) do
        withAlpha(fade, paintTile, group)
    end
    for _, e in ipairs(model.edges) do
        paintEdge(e, view.hovered == e, view.selected == e, trace)
    end
    for _, n in ipairs(model.nodes) do
        withAlpha(fade, paintNode, n, view.hovered == n, view.selected == n, mask)
    end
    for _, e in ipairs(model.edges) do
        withAlpha(labels, paintEdgeLabel, e, view.hovered == e, view.selected == e)
    end

    local hovered = view.hovered
    if hovered ~= nil and hovered.cut then
        local mx, my = view.canvas:CursorPos()
        local full = nodeName(hovered)
        local font = W.FontFor(full, W.FONT)
        surface.SetFont(font)
        local tw, th = surface.GetTextSize(full)
        local bx = clamp(mx + 14, 0, math.max(0, w - tw - 12))
        draw.RoundedBox(4, bx, my + 18, tw + 12, th + 8, COLOR_TOOLTIP)
        draw.SimpleText(full, font, bx + 6, my + 22, W.COLOR_TEXT)
    end
end

local function actionButton(parent, text, icon, onClick, margin)
    local button = vgui.Create("DButton", parent)
    button:SetText(text)
    button:SetImage(icon)
    button:Dock(TOP)
    button:DockMargin(0, margin or 4, 0, 0)
    button:SetTall(24)
    button.DoClick = onClick
end

local function workshopButton(parent, n)
    if n.source.kind ~= Sources.KIND_WORKSHOP or n.source.wsid == nil then return end
    actionButton(parent, T("graph.workshop_of", n.shortName), "icon16/world_go.png",
        function() W.OpenWorkshopPage(n.source.wsid) end)
end

local function heading(parent, text)
    local l = W.WrappedLabel(parent, text, W.FONT_BOLD, W.COLOR_TEXT)
    l:DockMargin(0, 10, 0, 2)
    return l
end

local function paragraph(parent, text)
    local l = W.WrappedLabel(parent, text, W.FONT, W.COLOR_DIM)
    l:DockMargin(0, 2, 0, 0)
    return l
end

local function thumbPanel(parent, n, size)
    local p = vgui.Create("DPanel", parent)
    p:SetSize(size, size)
    p.Paint = function(_, w, h)
        drawThumb(n.source, 0, 0, w, n.masked)
        if n.masked then drawHatch(0, 0, w, h) end
    end
    return p
end

local function edgeHeader(parent, e)
    local row = vgui.Create("DPanel", parent)
    row.Paint = W.NoPaint
    row:Dock(TOP)
    row:SetTall(64)
    local left = thumbPanel(row, e.a, 64)
    left:Dock(LEFT)
    local right = thumbPanel(row, e.b, 64)
    right:Dock(LEFT)
    right:DockMargin(8, 0, 0, 0)
end

-- Each explainer adds sentences to "what happens", "consequence", "what to do".
local function explainConflict(e, what, cons, todo)
    local A, B = nodeName(e.a), nodeName(e.b)
    if e.arrowToA and e.arrowToB then
        what[#what + 1] = T("explain.what_mixed", A, B, e.conflictFiles, e.winsA, A, e.winsB, B)
        cons[#cons + 1] = e.family and T("explain.cons_family_mixed") or T("explain.cons_mixed")
    elseif e.arrowToA or e.arrowToB then
        local winner = e.arrowToB and A or B
        local loser = e.arrowToB and B or A
        what[#what + 1] = T("explain.what_conflict", A, B, e.conflictFiles, winner)
        cons[#cons + 1] = e.family and T("explain.cons_family", loser) or T("explain.cons_conflict", winner, loser, loser)
    else
        what[#what + 1] = T("explain.what_conflict_unknown", A, B, e.conflictFiles)
        cons[#cons + 1] = T("explain.cons_unknown")
    end
    if e.unknown > 0 and (e.arrowToA or e.arrowToB) then
        what[#what + 1] = T("explain.what_unknown", e.unknown)
    end
    todo[#todo + 1] = e.family and T("explain.todo_family") or T("explain.todo_conflict")
end

local function explainMasked(e, what, cons, todo)
    local m = e.masked
    local who, by = m.source.title or m.source.name, m.by.title or m.by.name
    if m.count >= m.total then
        what[#what + 1] = T("advice.masked_all", who, by, m.total)
    else
        what[#what + 1] = T("advice.masked_part", who, by, m.count, m.total, m.others)
    end
    cons[#cons + 1] = T("explain.cons_masked", who)
    if not e.family then todo[#todo + 1] = T("explain.todo_masked", who, by) end
end

local function explainBase(e, what, cons, todo)
    local addon = e.a.source.kind == Sources.KIND_BASE and e.b or e.a
    local addonWins = addon == e.a and e.baseWinsA or e.baseWinsB
    local baseWins = addon == e.a and e.baseWinsB or e.baseWinsA
    local name = nodeName(addon)
    if addonWins > 0 then
        what[#what + 1] = T("explain.what_base_addon", name, addonWins)
        cons[#cons + 1] = T("explain.cons_base")
    end
    if baseWins > 0 then
        what[#what + 1] = T("explain.what_base_base", name, baseWins)
        cons[#cons + 1] = T("explain.cons_base_ignored", name)
    end
    if addonWins == 0 and baseWins == 0 then
        what[#what + 1] = T("explain.what_base_unknown", name, e.baseFiles)
    end
    todo[#todo + 1] = T("explain.todo_base", name)
end

local function explainEdge(e)
    local what, cons, todo = {}, {}, {}

    if e.kind == Graph.KIND_CONFLICT then explainConflict(e, what, cons, todo) end
    if e.masked ~= nil then explainMasked(e, what, cons, todo) end
    if e.kind == Graph.KIND_BASE then explainBase(e, what, cons, todo) end

    if e.kind == Graph.KIND_IDENTICAL then
        what[#what + 1] = T("explain.what_identical", nodeName(e.a), nodeName(e.b), e.identical)
        cons[#cons + 1] = T("explain.cons_identical")
        todo[#todo + 1] = T("explain.todo_identical")
    elseif e.identical > 0 then
        what[#what + 1] = T("explain.what_identical_extra", e.identical)
        cons[#cons + 1] = T("explain.cons_identical_extra")
    end

    for _, n in ipairs({ e.a, e.b }) do
        if n.source.kind == Sources.KIND_FOLDER and e.kind ~= Graph.KIND_IDENTICAL then
            todo[#todo + 1] = T("explain.folder_note", nodeName(n))
        end
    end

    return what, cons, todo
end

local function edgeTag(e)
    if e.family then return "family" end
    if e.kind == Graph.KIND_CONFLICT then return "conflict" end
    if e.kind == Graph.KIND_MASKED then return "masked" end
    if e.kind == Graph.KIND_BASE then return "base" end
    return "identical"
end

local TAG_TEXT = {
    family = "tag.family", conflict = "tag.conflict", masked = "tag.masked",
    base = "graph.tag_base", identical = "graph.tag_identical",
}

local function edgeButtons(view, content, e)
    workshopButton(content, e.a)
    workshopButton(content, e.b)

    if e.pair ~= nil and #e.pair.files > 0 then
        actionButton(content, T("graph.show_in_list", #e.pair.files), "icon16/application_view_list.png",
            function() CD.UI.ShowPairInList(e.pair) end)
    end

    -- Only pairs of addons can be ignored, not base game links.
    if e.pair ~= nil and view.result ~= nil and CD.Ignored ~= nil then
        actionButton(content, T("ui.ignore_pair"), "icon16/bell_delete.png",
            function() CD.Ignored.Ignore(view.result, e.pair) end)
    end

    if #e.baseEntries > 0 then
        actionButton(content, T("graph.show_in_list", #e.baseEntries), "icon16/application_view_list.png",
            function() CD.UI.ShowEntriesInList(e.baseEntries) end)
    end
end

local function fillEdgeDetails(view, content, e)
    edgeHeader(content, e)

    local title = W.WrappedLabel(content, nodeName(e.a) .. "  /  " .. nodeName(e.b), W.FONT_BOLD, W.COLOR_TEXT)
    title:DockMargin(0, 8, 0, 4)

    local tagRow = vgui.Create("DPanel", content)
    tagRow.Paint = W.NoPaint
    tagRow:Dock(TOP)
    tagRow:SetTall(22)
    local tag = edgeTag(e)
    W.Badge(tagRow, W.BADGES[tag], T(TAG_TEXT[tag])):Dock(LEFT)

    local what, cons, todo = explainEdge(e)
    heading(content, T("graph.what"))
    for _, s in ipairs(what) do paragraph(content, s) end
    heading(content, T("graph.consequence"))
    for _, s in ipairs(cons) do paragraph(content, s) end
    heading(content, T("graph.todo"))
    for _, s in ipairs(todo) do paragraph(content, s) end

    edgeButtons(view, content, e)

    if #e.baseEntries > 0 then
        heading(content, T("graph.files_list"))
        for i, entry in ipairs(e.baseEntries) do
            if i > MAX_DETAIL_FILES then
                paragraph(content, T("graph.more_files", #e.baseEntries - MAX_DETAIL_FILES))
                break
            end
            paragraph(content, entry.path)
        end
    end
end

local function nodeExplanation(n)
    if n.source.kind == Sources.KIND_BASE then return "explain.node_base" end
    if n.status == "masked" then return "explain.node_masked" end
    if n.status == "loaded" then return "explain.node_loaded" end
    if n.status == "partial" then return "explain.node_partial" end
    if n.won == 0 and n.lost == 0 then return "explain.node_neutral" end
    return "explain.node_lost"
end

local function fillNodeDetails(view, content, n)
    local top = vgui.Create("DPanel", content)
    top.Paint = W.NoPaint
    top:Dock(TOP)
    top:SetTall(DETAIL_THUMB)
    thumbPanel(top, n, DETAIL_THUMB):Dock(LEFT)

    local title = W.WrappedLabel(content, nodeName(n), W.FONT_BOLD, W.COLOR_TEXT)
    title:DockMargin(0, 8, 0, 0)
    paragraph(content, nodeKind(n))

    heading(content, T("graph.what"))
    paragraph(content, T(nodeExplanation(n)))

    workshopButton(content, n)

    heading(content, T("graph.links"))
    for _, e in ipairs(n.edges) do
        local other = e.a == n and e.b or e.a
        local otherName = W.FitText(nodeName(other), W.FONT, 140) -- first value only
        actionButton(content, T("graph.link_line", otherName, table.concat(e.lines, ", ")),
            "icon16/arrow_right.png", function() view:Select(e) end, 3)
    end
end

local VIEW = {}
VIEW.__index = VIEW

function VIEW:RefreshDetails()
    local scroll = self.details
    scroll:Clear()

    local content = vgui.Create("DPanel")
    scroll:AddItem(content)
    content.Paint = W.NoPaint
    content:Dock(TOP)
    content:DockPadding(10, 10, 10, 10)
    content.fitPadding = 10
    content.fitScroll = scroll
    content.Think = W.FitChildren

    local s = self.selected
    if s == nil then
        heading(content, T("graph.help_title"))
        paragraph(content, T("graph.help"))
    elseif s.edges ~= nil then
        fillNodeDetails(self, content, s)
    else
        fillEdgeDetails(self, content, s)
    end
    W.ApplyFonts(content)
end

function VIEW:Select(item)
    self.selected = item
    self:RefreshDetails()
end

-- Survives a rebuild of the model.
local function itemKey(item)
    if item == nil then return nil end
    if item.edges ~= nil then return "n:" .. item.source.uid end
    return "e:" .. item.a.source.uid .. ":" .. item.b.source.uid
end

-- The duplicates option must always have a visible effect, even when the
-- identical files only add up on existing links.
local function duplicatesNote(model, result)
    if #result.duplicates == 0 then return T("graph.dup_none") end
    local count = 0
    for _, e in ipairs(model.edges) do
        if e.identical > 0 then count = count + 1 end
    end
    return T("graph.dup_summary", #result.duplicates, count)
end

function VIEW:BuildModel(result, keep)
    self.model = Graph.Build(result, self.showDuplicates)
    for _, group in ipairs(self.model.groups) do
        group.title = groupTitle(group)
    end
    for _, item in ipairs(self.model.nodes) do
        if itemKey(item) == keep then self.selected = item end
    end
    for _, item in ipairs(self.model.edges) do
        if itemKey(item) == keep then self.selected = item end
    end

    if not W.HasProblems(result) then
        W.AllClear(self.clearHolder, result) -- already mentions the ignored pairs
        self.clearHolder.fitPadding = 8
    elseif result.ignoredPairs ~= nil and #result.ignoredPairs > 0 then
        self.ignoredNote:SetText(T("graph.ignored_note", #result.ignoredPairs))
        self.ignoredNote:SetVisible(true)
    end
    if self.showDuplicates then
        self.dupNote:SetText(duplicatesNote(self.model, result))
        self.dupNote:SetVisible(true)
    end
end

-- Keeps the selected node or edge when it still exists.
function VIEW:SetResult(result)
    local keep = result == self.result and itemKey(self.selected) or nil
    if result ~= self.result then self.animStart = nil end
    self.animPending = result ~= nil and not animated[result]
    self.result = result
    self.selected, self.hovered = nil, nil
    self.model = nil
    self.layoutWidth = nil
    self.messageCard:SetVisible(false)
    self.dupNote:SetVisible(false)
    self.ignoredNote:SetVisible(false)
    for _, child in ipairs(self.clearHolder:GetChildren()) do child:Remove() end
    self.clearHolder.fitPadding = 0

    if result == nil then
        self.message:SetText(T("ui.no_scan"))
        self.messageCard:SetVisible(true)
    else
        self:BuildModel(result, keep)
    end

    -- Nothing to draw: no explanation panel, legend or empty canvas.
    local empty = self.model == nil or #self.model.nodes == 0
    self.side:SetVisible(not empty)
    self.legend:SetVisible(not empty)
    self.scroll:SetVisible(not empty)
    self.panel:InvalidateLayout()
    self:RefreshDetails()
end

function VIEW:Layout()
    local width = self.scroll:GetCanvas():GetWide()
    if self.model == nil or width <= 0 or width == self.layoutWidth then return end
    self.layoutWidth = width
    local height = Graph.LayoutTiles(self.model, width)
    computeGeometry(self.model)
    local widest = width
    for _, group in ipairs(self.model.groups) do
        widest = math.max(widest, group.x + group.w)
    end
    self.canvas:SetSize(widest, height + 4)
    self.scroll:InvalidateLayout()
end

local function legend(view, parent)
    local bar = vgui.Create("DPanel", parent)
    view.legend = bar
    bar:Dock(BOTTOM)
    bar:DockMargin(0, 6, 0, 0)
    bar:SetTall(44)
    bar.Paint = function(self, w, h)
        draw.RoundedBox(4, 0, 0, w, h, COLOR_TILE)
        local items = {
            { style = STYLES.conflict, text = T("graph.legend_conflict"), arrow = true },
            { style = STYLES.masked, text = T("graph.legend_masked") },
            { style = STYLES.base, text = T("graph.legend_base") },
            { style = STYLES.identical, text = T("graph.legend_identical") },
            { hatch = true, text = T("graph.legend_hatch") },
        }
        surface.SetFont(W.FONT)
        local x, y = 8, 4
        for _, item in ipairs(items) do
            local tw = surface.GetTextSize(item.text)
            local itemW = 34 + tw + 18
            if x > 8 and x + itemW > w then x, y = 8, y + 18 end
            if item.hatch then
                surface.SetDrawColor(COLOR_NODE_MASKED.r, COLOR_NODE_MASKED.g, COLOR_NODE_MASKED.b, 255)
                surface.DrawRect(x, y + 2, 28, 12)
                drawHatch(x, y + 2, 28, 12)
            else
                drawLine(x, y + 8, x + 28, y + 8, item.style)
                if item.arrow then drawArrow(x + 30, y + 8, 1, 0, item.style.color) end
            end
            draw.SimpleText(item.text, W.FONT, x + 36, y + 1, W.COLOR_TEXT)
            x = x + itemW
        end
        if self:GetTall() ~= y + 22 then self:SetTall(y + 22) end
    end
end

-- On a dark card: on the tab's light gray background the text got only
-- 1.5:1 to 2.8:1 contrast (11.7:1 and 7.3:1 here).
local function topBar(view, root)
    local top = vgui.Create("DPanel", root)
    top:Dock(TOP)
    top:DockMargin(0, 2, 0, 6)
    top:DockPadding(8, 6, 8, 0)
    top.fitPadding = 6
    top.Think = W.FitChildren
    top.Paint = function(_, w, h) draw.RoundedBox(4, 0, 0, w, h, W.COLOR_CARD) end

    local dup = vgui.Create("DCheckBoxLabel", top)
    dup:Dock(TOP)
    dup:SetText(T("graph.show_duplicates"))
    dup:SetTextColor(W.COLOR_TEXT)
    dup:SetValue(false)
    dup.OnChange = function(_, value)
        view.showDuplicates = value and true or false
        if view.result ~= nil then view:SetResult(view.result) end
    end

    view.dupNote = W.WrappedLabel(top, "", W.FONT, W.COLOR_DIM)
    view.dupNote:DockMargin(22, 4, 0, 0)
    view.dupNote:SetVisible(false)

    view.ignoredNote = W.WrappedLabel(top, "", W.FONT, W.COLOR_TEXT)
    view.ignoredNote:DockMargin(0, 6, 0, 0)
    view.ignoredNote:SetVisible(false)
end

local function createCanvas(view, root)
    view.scroll = vgui.Create("DScrollPanel", root)
    view.scroll:Dock(FILL)

    local canvas = vgui.Create("DPanel")
    view.scroll:AddItem(canvas)
    canvas:SetPos(0, 0)
    canvas:SetMouseInputEnabled(true)
    view.canvas = canvas

    canvas.Paint = function(_, w, h) paintCanvas(view, w, h) end
    canvas.Think = function()
        view:Layout()
        CD.Thumbs.Pump()
    end
    canvas.OnCursorMoved = function(self, x, y)
        if view.model == nil then return end
        local hit = hitTest(view.model, x, y)
        view.hovered = hit
        self:SetCursor(hit ~= nil and "hand" or "arrow")
    end
    canvas.OnCursorExited = function()
        view.hovered = nil
    end
    canvas.OnMousePressed = function(self, code)
        if code ~= MOUSE_LEFT or view.model == nil then return end
        local x, y = self:CursorPos()
        view:Select(hitTest(view.model, x, y))
    end
end

-- Returns the view: view.panel is the root panel, view:SetResult(result) rebuilds it.
function GraphView.Create(parent)
    local view = setmetatable({ showDuplicates = false }, VIEW)

    local root = vgui.Create("DPanel", parent)
    root.Paint = W.NoPaint
    view.panel = root

    topBar(view, root)

    view.clearHolder = vgui.Create("DPanel", root)
    view.clearHolder.Paint = W.NoPaint
    view.clearHolder:Dock(TOP)
    view.clearHolder:SetTall(0)
    view.clearHolder.Think = W.FitChildren

    legend(view, root)

    local side = vgui.Create("DPanel", root)
    side:Dock(RIGHT)
    side:SetWide(280)
    side:DockMargin(8, 0, 0, 0)
    side.Paint = function(_, w, h) draw.RoundedBox(4, 0, 0, w, h, W.COLOR_CARD) end
    view.side = side
    view.details = vgui.Create("DScrollPanel", side)
    view.details:Dock(FILL)

    -- Created before the FILL panel so that it is docked first.
    view.messageCard, view.message = W.TextCard(root, "", W.FONT_BOLD, W.COLOR_TEXT)
    view.messageCard:DockMargin(0, 0, 0, 8)
    view.messageCard:SetVisible(false)

    createCanvas(view, root)

    view:RefreshDetails()
    return view
end
