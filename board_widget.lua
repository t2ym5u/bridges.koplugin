local Blitbuffer   = require("ffi/blitbuffer")
local Font         = require("ui/font")
local Geom         = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderText   = require("ui/rendertext")
local UIManager    = require("ui/uimanager")

local C_BG         = Blitbuffer.COLOR_WHITE
local C_ISLAND     = Blitbuffer.COLOR_BLACK
local C_ISLAND_SEL = Blitbuffer.COLOR_GRAY_4
local C_ISLAND_NUM = Blitbuffer.COLOR_WHITE
local C_BRIDGE     = Blitbuffer.COLOR_BLACK
local C_GRID       = Blitbuffer.COLOR_GRAY_E

-- ---------------------------------------------------------------------------
-- BridgesBoardWidget
-- A custom (non-GridWidgetBase) widget — islands at arbitrary cells, bridges
-- drawn as horizontal/vertical lines.
-- ---------------------------------------------------------------------------

local BridgesBoardWidget = InputContainer:extend{
    board      = nil,
    size_ratio = 0.82,
    max_size   = nil,   -- side in pixels; overrides size_ratio when set
    onTapAction = nil,  -- function(r, c)
}

function BridgesBoardWidget:init()
    local n   = self.board and self.board.n or 7
    self.n    = n

    local Screen = require("device").screen
    local min_dim = math.min(Screen:getWidth(), Screen:getHeight())
    self.size     = math.floor(min_dim * (self.size_ratio or 0.82))
    if self.max_size then
        self.size = math.max(n, math.floor(self.max_size))
    end
    self.cell     = self.size / n

    -- Island radius ≈ 38% of cell, bridgeline width ≈ 6% of cell
    self.island_r  = math.max(4, math.floor(self.cell * 0.38))
    self.line_w    = math.max(2, math.floor(self.cell * 0.06))

    -- Font for island numbers: the largest whose digit fits inside the
    -- island. Font:getFace scales its size by DPI, so a size derived from
    -- pixels is divided back first; the fit is then measured, not assumed.
    local scale = Screen:scaleBySize(1000) / 1000
    local fit_w = self.island_r * 1.3
    local fit_h = self.island_r * 1.1
    local fsize = math.max(6, math.floor(self.island_r * 1.4 / scale))
    while fsize > 6 do
        local m = RenderText:sizeUtf8Text(0, math.huge, Font:getFace("cfont", fsize), "8", true, false)
        if m.x <= fit_w and (m.y_top + m.y_bottom) <= fit_h then break end
        fsize = fsize - 1
    end
    self.num_face = Font:getFace("cfont", fsize)

    self.dimen      = Geom:new{ w = self.size, h = self.size }
    self.paint_rect = Geom:new{ x=0, y=0, w=self.size, h=self.size }

    self.ges_events = {
        Tap = {
            GestureRange:new{
                ges   = "tap",
                range = function() return self.paint_rect end,
            }
        },
    }
end

-- Convert pixel (px, py) relative to widget origin to nearest grid cell (r, c)
function BridgesBoardWidget:getCellFromPoint(px, py)
    local c = math.min(self.n, math.max(1, math.floor(px / self.cell) + 1))
    local r = math.min(self.n, math.max(1, math.floor(py / self.cell) + 1))
    return r, c
end

-- Centre pixel of cell (r, c) relative to widget origin
function BridgesBoardWidget:cellCenter(r, c)
    return math.floor((c - 0.5) * self.cell),
           math.floor((r - 0.5) * self.cell)
end

function BridgesBoardWidget:onTap(_, ges)
    if not (ges and ges.pos) then return false end
    local rect = self.paint_rect
    local px   = ges.pos.x - rect.x
    local py   = ges.pos.y - rect.y
    if px < 0 or py < 0 or px > rect.w or py > rect.h then return false end
    local r, c = self:getCellFromPoint(px, py)
    if self.onTapAction then self.onTapAction(r, c) end
    return true
end

-- `parent` is the screen: UIManager repaints top-level widgets only, so
-- marking the board itself dirty would refresh the old pixels.
function BridgesBoardWidget:refresh(parent)
    local rect = self.paint_rect
    UIManager:setDirty(parent or self, function()
        return "ui", Geom:new{ x=rect.x, y=rect.y, w=rect.w, h=rect.h }
    end)
end

function BridgesBoardWidget:paintTo(bb, x, y)
    if not self.board then return end
    self.paint_rect = Geom:new{ x=x, y=y, w=self.dimen.w, h=self.dimen.h }

    local n    = self.n
    local cell = self.cell
    -- Display setting: thick lines (game_display.lua, loaded by the screen).
    local lineWidth = require("game_display").lineWidth
    local lw   = lineWidth(self.line_w)
    local dot  = lineWidth(1)
    local ir   = self.island_r
    local board = self.board

    -- Background
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, C_BG)

    -- Light grid dots / guidelines
    for r = 1, n do
        for c = 1, n do
            local cx, cy = self:cellCenter(r, c)
            bb:paintRect(x + cx, y + cy, dot, dot, C_GRID)
        end
    end

    -- Draw bridges
    for _, b in ipairs(board.bridges) do
        if b.count > 0 then
            local a = board.islands[b.i1]
            local bx = board.islands[b.i2]
            local ax, ay = self:cellCenter(a.r, a.c)
            local bxx, by = self:cellCenter(bx.r, bx.c)
            ax, ay = x + ax, y + ay
            bxx, by = x + bxx, y + by

            if b.count == 1 then
                -- Single line
                if a.r == bx.r then
                    -- Horizontal
                    local x1 = math.min(ax, bxx) + ir
                    local x2 = math.max(ax, bxx) - ir
                    if x2 > x1 then
                        bb:paintRect(x1, ay - math.floor(lw/2), x2 - x1, lw, C_BRIDGE)
                    end
                else
                    -- Vertical
                    local y1 = math.min(ay, by) + ir
                    local y2 = math.max(ay, by) - ir
                    if y2 > y1 then
                        bb:paintRect(ax - math.floor(lw/2), y1, lw, y2 - y1, C_BRIDGE)
                    end
                end
            else
                -- Double line (two parallel lines, offset ± gap)
                local gap = math.max(2, math.floor(lw * 1.5))
                if a.r == bx.r then
                    -- Horizontal double
                    local x1 = math.min(ax, bxx) + ir
                    local x2 = math.max(ax, bxx) - ir
                    if x2 > x1 then
                        bb:paintRect(x1, ay - gap - math.floor(lw/2), x2 - x1, lw, C_BRIDGE)
                        bb:paintRect(x1, ay + gap - math.floor(lw/2), x2 - x1, lw, C_BRIDGE)
                    end
                else
                    -- Vertical double
                    local y1 = math.min(ay, by) + ir
                    local y2 = math.max(ay, by) - ir
                    if y2 > y1 then
                        bb:paintRect(ax - gap - math.floor(lw/2), y1, lw, y2 - y1, C_BRIDGE)
                        bb:paintRect(ax + gap - math.floor(lw/2), y1, lw, y2 - y1, C_BRIDGE)
                    end
                end
            end
        end
    end

    -- Draw islands
    for i, isl in ipairs(board.islands) do
        local cx, cy = self:cellCenter(isl.r, isl.c)
        cx, cy = x + cx, y + cy

        local is_sel = (board.selected == i)
        local bg_col = is_sel and C_ISLAND_SEL or C_ISLAND
        bb:paintCircle(cx, cy, ir, bg_col)

        -- Show remaining needed connections
        local placed = board:getIslandDegree(i)
        local remaining = isl.value - placed
        local label = tostring(isl.value)
        if remaining ~= 0 then
            label = tostring(isl.value)
        end

        local m = RenderText:sizeUtf8Text(0, math.huge, self.num_face, label, true, false)
        local tx = cx - math.floor(m.x / 2)
        local ty = cy + math.floor((m.y_top - m.y_bottom) / 2)
        RenderText:renderUtf8Text(bb, tx, ty, self.num_face, label, true, false, C_ISLAND_NUM)
    end
end

-- ---------------------------------------------------------------------------
-- BridgesHexWidget -- the same game on a board of hexagons: islands at cell
-- centres, bridges along the three axes (straight lines between centres),
-- a faint dot at every empty cell centre.
-- ---------------------------------------------------------------------------

local HexGrid       = require("hex_grid")
local HexWidgetBase = require("hex_widget_base")

local BridgesHexWidget = HexWidgetBase:extend{
    board       = nil,
    onTapAction = nil,
}

function BridgesHexWidget:init()
    self.rows, self.cols = self.board.n, self.board.n
    HexWidgetBase.init(self)
    local s = self.layout.s
    self.island_r = math.max(4, math.floor(s * 0.66))
    self.line_w   = math.max(2, math.floor(s * 0.10))
    local Screen = require("device").screen
    local scale = Screen:scaleBySize(1000) / 1000
    local fsize = math.max(6, math.floor(self.island_r * 1.4 / scale))
    while fsize > 6 do
        local m = RenderText:sizeUtf8Text(0, math.huge, Font:getFace("cfont", fsize), "8", true, false)
        if m.x <= self.island_r * 1.3 and (m.y_top + m.y_bottom) <= self.island_r * 1.1 then break end
        fsize = fsize - 1
    end
    self.num_face = Font:getFace("cfont", fsize)
end

function BridgesHexWidget:onCellTap(r, c)
    if self.onTapAction then self.onTapAction(r, c) end
end

function BridgesHexWidget:refresh(parent)
    HexWidgetBase.refresh(self, parent)
end

function BridgesHexWidget:paintTo(bb, x, y)
    self:beginPaint(bb, x, y, C_BG)
    local board, n = self.board, self.board.n
    local ir, lw = self.island_r, self:lineWidth(self.line_w)
    local dot = math.max(1, math.floor(self.layout.s * 0.08))
    for r = 1, n do
        for c = 1, n do
            local cx, cy = self:cellCenter(r, c)
            bb:paintRect(x + math.floor(cx) - dot, y + math.floor(cy) - dot, 2 * dot, 2 * dot, C_GRID)
        end
    end
    for _, b in ipairs(board.bridges) do
        if b.count > 0 then
            local a, z = board.islands[b.i1], board.islands[b.i2]
            local ax, ay = self:cellCenter(a.r, a.c)
            local zx, zy = self:cellCenter(z.r, z.c)
            local dx, dy = zx - ax, zy - ay
            local len = math.sqrt(dx * dx + dy * dy)
            local ux, uy = dx / len, dy / len
            -- From island edge to island edge.
            local x1, y1 = x + ax + ux * ir, y + ay + uy * ir
            local x2, y2 = x + zx - ux * ir, y + zy - uy * ir
            if b.count == 1 then
                HexGrid.paintSegment(bb, x1, y1, x2, y2, lw, C_BRIDGE)
            else
                local gap = math.max(2, lw * 1.5)
                local px, py = -uy * gap, ux * gap
                HexGrid.paintSegment(bb, x1 + px, y1 + py, x2 + px, y2 + py, lw, C_BRIDGE)
                HexGrid.paintSegment(bb, x1 - px, y1 - py, x2 - px, y2 - py, lw, C_BRIDGE)
            end
        end
    end
    for i, isl in ipairs(board.islands) do
        local cx, cy = self:cellCenter(isl.r, isl.c)
        cx, cy = math.floor(x + cx + 0.5), math.floor(y + cy + 0.5)
        bb:paintCircle(cx, cy, ir, board.selected == i and C_ISLAND_SEL or C_ISLAND)
        local label = tostring(isl.value)
        local m = RenderText:sizeUtf8Text(0, math.huge, self.num_face, label, true, false)
        RenderText:renderUtf8Text(bb, cx - math.floor(m.x / 2), cy + math.floor((m.y_top - m.y_bottom) / 2),
            self.num_face, label, true, false, C_ISLAND_NUM)
    end
end

-- The widget for a board: hexagons or squares.
function BridgesBoardWidget.forBoard(board, opts)
    opts.board = board
    if board.grid == "hex" then
        opts.max_width, opts.max_height = opts.max_size, opts.max_size
        return BridgesHexWidget:new(opts)
    end
    return BridgesBoardWidget:new(opts)
end

return BridgesBoardWidget
