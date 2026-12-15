-- Graph model and tile layout, no drawing (graphview.lua draws it).
-- One tile per connected group of addons; fixed positions inside a tile (two
-- side by side, star, ring, grid): a force-directed layout moves and overlaps.

local CD = ConflictDetector
local Sources = CD.Sources

local Graph = {}
CD.Graph = Graph

Graph.NODE_W = 196
Graph.NODE_H = 64
Graph.TILE_PAD = 22
Graph.TILE_HEADER = 24
Graph.TILE_GAP = 12
Graph.MAX_RING = 8
Graph.EDGE_ROOM = 130 -- room for an edge label between two nodes
Graph.GRID_GAP_X = 110
Graph.GRID_GAP_Y = 80

-- From most to least severe.
Graph.KIND_CONFLICT  = "conflict"
Graph.KIND_MASKED    = "masked"
Graph.KIND_BASE      = "base"
Graph.KIND_IDENTICAL = "identical"

local function newNode(source)
    return { source = source, edges = {}, masked = false, won = 0, lost = 0 }
end

-- Model being built: one node per source, one edge per pair of sources.
local function newBuilder()
    local model = { nodes = {}, edges = {}, groups = {} }
    local nodeOf, edgeOf = {}, {}

    local function node(source)
        local n = nodeOf[source]
        if n == nil then
            n = newNode(source)
            nodeOf[source] = n
            model.nodes[#model.nodes + 1] = n
        end
        return n
    end

    local function edge(s1, s2)
        if s1.uid > s2.uid then s1, s2 = s2, s1 end
        local key = s1.uid .. ":" .. s2.uid
        local e = edgeOf[key]
        if e == nil then
            local a, b = node(s1), node(s2)
            e = {
                a = a, b = b,
                conflictFiles = 0, winsA = 0, winsB = 0, unknown = 0,
                baseFiles = 0, baseWinsA = 0, baseWinsB = 0, baseEntries = {},
                identical = 0,
            }
            edgeOf[key] = e
            model.edges[#model.edges + 1] = e
            a.edges[#a.edges + 1] = e
            b.edges[#b.edges + 1] = e
        end
        return e
    end

    return model, edge
end

local function addPairs(edge, result)
    for _, pair in ipairs(result.pairs) do
        local e = edge(pair.a, pair.b)
        e.pair = pair
        e.family = pair.family
        e.masked = pair.masked
        e.conflictFiles = pair.conflictFiles
        e.winsA = pair.wins[e.a.source] or 0
        e.winsB = pair.wins[e.b.source] or 0
        e.unknown = pair.unknownWinner
    end
end

local function addBase(edge, entry)
    local baseCopy
    for _, copy in ipairs(entry.copies) do
        if copy.source.kind == Sources.KIND_BASE then baseCopy = copy end
    end
    if baseCopy == nil then return end

    local seen = {}
    for _, copy in ipairs(entry.copies) do
        local source = copy.source
        if source ~= baseCopy.source and not seen[source] and copy.variant ~= baseCopy.variant then
            seen[source] = true
            local e = edge(source, baseCopy.source)
            e.baseFiles = e.baseFiles + 1
            e.baseEntries[#e.baseEntries + 1] = entry
            local winner
            if entry.activeVariant == copy.variant then
                winner = source
            elseif entry.activeVariant == baseCopy.variant then
                winner = baseCopy.source
            end
            if winner == e.a.source then
                e.baseWinsA = e.baseWinsA + 1
            elseif winner == e.b.source then
                e.baseWinsB = e.baseWinsB + 1
            end
        end
    end
end

local function addDuplicates(edge, result)
    for _, entry in ipairs(result.duplicates) do
        local list, seen = {}, {}
        for _, copy in ipairs(entry.copies) do
            if not seen[copy.source] then
                seen[copy.source] = true
                list[#list + 1] = copy.source
            end
        end
        for i = 1, #list do
            for j = i + 1, #list do
                local e = edge(list[i], list[j])
                e.identical = e.identical + 1
            end
        end
    end
end

-- The most severe content decides the kind. Arrows start from the loaded copy.
local function classifyEdge(e)
    if e.conflictFiles > 0 then
        e.kind = Graph.KIND_CONFLICT
        e.arrowToB = e.winsA > 0
        e.arrowToA = e.winsB > 0
        e.a.won, e.a.lost = e.a.won + e.winsA, e.a.lost + e.winsB
        e.b.won, e.b.lost = e.b.won + e.winsB, e.b.lost + e.winsA
    elseif e.masked ~= nil then
        e.kind = Graph.KIND_MASKED
        e.arrowToA = e.masked.source == e.a.source
        e.arrowToB = e.masked.source == e.b.source
    elseif e.baseFiles > 0 then
        e.kind = Graph.KIND_BASE
        e.arrowToB = e.baseWinsA > 0
        e.arrowToA = e.baseWinsB > 0
        e.a.won, e.a.lost = e.a.won + e.baseWinsA, e.a.lost + e.baseWinsB
        e.b.won, e.b.lost = e.b.won + e.baseWinsB, e.b.lost + e.baseWinsA
    else
        e.kind = Graph.KIND_IDENTICAL
    end
end

function Graph.Build(result, showDuplicates)
    local model, edge = newBuilder()

    addPairs(edge, result)
    for _, entry in ipairs(result.overrides) do addBase(edge, entry) end
    for _, entry in ipairs(result.conflicts) do
        if entry.overridesBase then addBase(edge, entry) end
    end
    if showDuplicates then addDuplicates(edge, result) end

    for _, e in ipairs(model.edges) do classifyEdge(e) end

    local maskedSet = {}
    for _, source in ipairs(result.masked) do maskedSet[source] = true end
    for _, n in ipairs(model.nodes) do
        n.masked = maskedSet[n.source] == true
        if n.masked then
            n.status = "masked"
        elseif n.won > 0 and n.lost == 0 then
            n.status = "loaded"
        elseif n.won > 0 then
            n.status = "partial"
        end
    end

    Graph.FindGroups(model)
    return model
end

-- Connected groups, most severe first.
function Graph.FindGroups(model)
    local groupOf = {}
    for _, start in ipairs(model.nodes) do
        if groupOf[start] == nil then
            local group = { nodes = {}, edges = {}, conflictFiles = 0, masked = 0, baseFiles = 0, identical = 0 }
            local stack = { start }
            groupOf[start] = group
            while #stack > 0 do
                local n = table.remove(stack)
                group.nodes[#group.nodes + 1] = n
                if n.masked then group.masked = group.masked + 1 end
                for _, e in ipairs(n.edges) do
                    local other = e.a == n and e.b or e.a
                    if groupOf[other] == nil then
                        groupOf[other] = group
                        stack[#stack + 1] = other
                    end
                end
            end
            model.groups[#model.groups + 1] = group
        end
    end

    for _, e in ipairs(model.edges) do
        local group = groupOf[e.a]
        group.edges[#group.edges + 1] = e
        group.conflictFiles = group.conflictFiles + e.conflictFiles
        group.baseFiles = group.baseFiles + e.baseFiles
        group.identical = group.identical + e.identical
    end

    table.sort(model.groups, function(g1, g2)
        if g1.conflictFiles ~= g2.conflictFiles then return g1.conflictFiles > g2.conflictFiles end
        if g1.masked ~= g2.masked then return g1.masked > g2.masked end
        if g1.baseFiles ~= g2.baseFiles then return g1.baseFiles > g2.baseFiles end
        if g1.identical ~= g2.identical then return g1.identical > g2.identical end
        return #g1.nodes > #g2.nodes
    end)

    for i, group in ipairs(model.groups) do group.index = i end
end

local function weight(e)
    return e.conflictFiles * 1000 + (e.masked and 500 or 0) + e.baseFiles * 10 + e.identical
end

-- Breadth-first from the most connected node, heaviest edges first, so
-- neighbors end up side by side on a ring or a grid.
local function orderNodes(group)
    local start = group.nodes[1]
    for _, n in ipairs(group.nodes) do
        if #n.edges > #start.edges then start = n end
    end

    local order, seen, queue = {}, { [start] = true }, { start }
    while #queue > 0 do
        local n = table.remove(queue, 1)
        order[#order + 1] = n
        local edges = {}
        for _, e in ipairs(n.edges) do edges[#edges + 1] = e end
        table.sort(edges, function(e1, e2) return weight(e1) > weight(e2) end)
        for _, e in ipairs(edges) do
            local other = e.a == n and e.b or e.a
            if not seen[other] then
                seen[other] = true
                queue[#queue + 1] = other
            end
        end
    end
    return order
end

local function ring(nodes, cx, cy, centers)
    local count = #nodes
    local sin = math.sin(math.pi / count)
    local rx = (Graph.NODE_W + Graph.EDGE_ROOM) / (2 * sin)
    local ry = math.max(rx * 0.6, Graph.NODE_H + 60)
    if count == 3 then rx = math.max(rx, 185) end
    for i, n in ipairs(nodes) do
        local angle = -math.pi / 2 + (i - 1) * 2 * math.pi / count
        centers[n] = { cx + math.cos(angle) * rx, cy + math.sin(angle) * ry }
    end
end

local function grid(nodes, maxWidth, centers)
    local cellW = Graph.NODE_W + Graph.GRID_GAP_X
    local cellH = Graph.NODE_H + Graph.GRID_GAP_Y
    local cols = math.max(1, math.floor((maxWidth - 2 * Graph.TILE_PAD + Graph.GRID_GAP_X) / cellW))
    cols = math.min(cols, #nodes)
    for i, n in ipairs(nodes) do
        local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
        -- Odd rows shift by half a cell so vertical edges miss the nodes below.
        local shift = 0
        if row % 2 == 1 and cols > 1 and cols < #nodes
            and (cols - 1) * cellW + cellW / 2 + Graph.NODE_W + 2 * Graph.TILE_PAD <= maxWidth then
            shift = cellW / 2
        end
        centers[n] = { col * cellW + shift, row * cellH }
    end
end

local function tileWidth(nodes, centers)
    local minX, maxX = math.huge, -math.huge
    for _, n in ipairs(nodes) do
        minX = math.min(minX, centers[n][1])
        maxX = math.max(maxX, centers[n][1])
    end
    return maxX - minX + Graph.NODE_W + 2 * Graph.TILE_PAD
end

-- Sets node.x, node.y (inside the tile) and group.w, group.h. A tile wider
-- than maxWidth falls back to the grid, down to a single column.
function Graph.LayoutGroup(group, maxWidth)
    local nodes = orderNodes(group)
    local count = #nodes
    local centers = {}

    -- Only a pure star: an edge between two outer nodes would cross the hub.
    local hub
    if count >= 4 and count <= Graph.MAX_RING + 1 then
        for _, n in ipairs(nodes) do
            if #n.edges == count - 1 and #group.edges == count - 1 then hub = n break end
        end
    end

    if count == 1 then
        centers[nodes[1]] = { 0, 0 }
    elseif count == 2 then
        centers[nodes[1]] = { 0, 0 }
        centers[nodes[2]] = { Graph.NODE_W + Graph.EDGE_ROOM + 20, 0 }
    elseif hub ~= nil then
        local others = {}
        for _, n in ipairs(nodes) do
            if n ~= hub then others[#others + 1] = n end
        end
        centers[hub] = { 0, 0 }
        ring(others, 0, 0, centers)
        for _, n in ipairs(others) do
            local c = centers[n]
            if math.abs(c[1]) < Graph.NODE_W + 40 and math.abs(c[2]) < Graph.NODE_H + 60 then
                c[2] = (c[2] < 0 and -1 or 1) * (Graph.NODE_H + 60)
            end
        end
    elseif count <= Graph.MAX_RING then
        ring(nodes, 0, 0, centers)
    else
        grid(nodes, maxWidth, centers)
    end

    if count >= 2 and tileWidth(nodes, centers) > maxWidth then
        centers = {}
        grid(nodes, maxWidth, centers)
    end

    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    for _, n in ipairs(nodes) do
        local c = centers[n]
        minX = math.min(minX, c[1] - Graph.NODE_W / 2)
        maxX = math.max(maxX, c[1] + Graph.NODE_W / 2)
        minY = math.min(minY, c[2] - Graph.NODE_H / 2)
        maxY = math.max(maxY, c[2] + Graph.NODE_H / 2)
    end

    for _, n in ipairs(nodes) do
        local c = centers[n]
        n.x = math.floor(c[1] - Graph.NODE_W / 2 - minX + Graph.TILE_PAD)
        n.y = math.floor(c[2] - Graph.NODE_H / 2 - minY + Graph.TILE_PAD + Graph.TILE_HEADER)
        n.w, n.h = Graph.NODE_W, Graph.NODE_H
    end

    group.w = math.ceil(maxX - minX + 2 * Graph.TILE_PAD)
    group.h = math.ceil(maxY - minY + 2 * Graph.TILE_PAD + Graph.TILE_HEADER)
end

Graph.MAX_STRETCH = 1.6

-- Spacing grows at most MAX_STRETCH times; the rest is split on both sides.
local function widenTile(group, newW)
    local pad = Graph.TILE_PAD
    local span = group.w - 2 * pad - Graph.NODE_W -- first to last node center
    local newSpan = newW - 2 * pad - Graph.NODE_W
    local factor = 1
    if span > 0 then factor = math.min(Graph.MAX_STRETCH, newSpan / span) end
    local offset = (newSpan - span * factor) / 2
    for _, n in ipairs(group.nodes) do
        local center = n.x - pad
        n.x = math.floor(pad + offset + center * factor)
    end
    group.w = newW
end

-- Flows the tiles in rows, then widens each row to the full width.
-- Returns the total height.
function Graph.LayoutTiles(model, width)
    local rows, row = {}
    local x, y, rowH = 0, 0, 0
    for _, group in ipairs(model.groups) do
        Graph.LayoutGroup(group, width)
        if row == nil or (x > 0 and x + group.w > width) then
            if row ~= nil then y = y + rowH + Graph.TILE_GAP end
            x, rowH = 0, 0
            row = { used = 0 }
            rows[#rows + 1] = row
        end
        group.x, group.y = x, y
        row[#row + 1] = group
        x = x + group.w + Graph.TILE_GAP
        row.used = x - Graph.TILE_GAP
        rowH = math.max(rowH, group.h)
    end

    for _, r in ipairs(rows) do
        local extra = width - r.used
        if extra > 0 then
            local tilesW = r.used - (#r - 1) * Graph.TILE_GAP
            local left = 0
            for _, group in ipairs(r) do
                local newW = math.floor(group.w + extra * group.w / tilesW)
                group.x = left
                widenTile(group, newW)
                left = left + newW + Graph.TILE_GAP
            end
        end
    end
    return y + rowH
end
