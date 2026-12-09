local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end
local function lrequire_common(name)
    local key = _dir .. "common/" .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. "common/" .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local ScreenBase     = lrequire_common("screen_base")
local MenuHelper     = lrequire_common("menu_helper")
local GenProgress    = lrequire_common("gen_progress")
local BoardZoom      = lrequire_common("board_zoom")
local BridgesBoard   = lrequire("board")
local BridgesBoardWidget = lrequire("board_widget")

local DeviceScreen = Device.screen

local GRID_SIZES = { 7, 9, 11 }

local GAME_RULES_EN = _([[
Bridges (Hashi) — Rules

Connect all islands with bridges so the entire network is linked.

Rules:
• Each island shows a number — exactly that many bridge segments must connect to it.
• Bridges run horizontally or vertically between islands.
• Up to two bridges may connect any pair of islands.
• Bridges cannot cross each other.
• All islands must form one connected network.

Tap an island to select it, then tap another island in the same row or column to toggle bridges between them (0→1→2→0).

Hexagons (menu, Board): bridges run along the three directions of the grid, so an island can be joined to up to six others.
]])

local GAME_RULES_FR = [[
Ponts (Hashi) — Règles

Reliez toutes les îles avec des ponts de façon à ce que le réseau entier soit connecté.

Règles :
• Chaque île affiche un chiffre — exactement ce nombre de segments de ponts doit s'y connecter.
• Les ponts sont horizontaux ou verticaux entre deux îles.
• Jusqu'à deux ponts peuvent relier une même paire d'îles.
• Les ponts ne peuvent pas se croiser.
• Toutes les îles doivent former un réseau connecté unique.

Appuyez sur une île pour la sélectionner, puis sur une autre île de la même ligne ou colonne pour alterner les ponts entre elles (0→1→2→0).

Hexagones (menu, Plateau) : les ponts suivent les trois directions de la grille, donc une île peut être reliée à six autres au plus.
]]

local BridgesScreen = ScreenBase:extend{}

-- The unit is a bridge between two islands, so a hint names both ends rather
-- than one cell. A "mistake" is a pair carrying more bridges than the
-- solution (possibly a bridge that should not be there at all).
function BridgesScreen:describeHintStep(step, level)
    if step.kind == "mistake" then
        if level == 1 then
            return T(_("Too many bridges between R%1C%2 and R%3C%4. Tap Hint again to fix it."),
                     step.r, step.c, step.r2, step.c2)
        end
        return T(_("Fixed the bridges between R%1C%2 and R%3C%4."), step.r, step.c, step.r2, step.c2)
    end
    if level == 1 then
        return T(_("A bridge is missing between R%1C%2 and R%3C%4. Tap Hint again to build it."),
                 step.r, step.c, step.r2, step.c2)
    end
    return T(_("Built the bridge between R%1C%2 and R%3C%4."), step.r, step.c, step.r2, step.c2)
end

function BridgesScreen:init()
    local state = self.plugin:loadState()
    self.board  = self:newBoard()
    if not self.board:load(state) then
        local diff = self.plugin:getSetting("difficulty", "easy")
        GenProgress.run(function(on_progress) self.board:generate(diff, on_progress) end)
    end
    ScreenBase.init(self)
end

-- An empty board of the size and grid chosen in the menu; in the Daily
-- Challenge, the day's grid (the same for everyone; see dailyPick).
function BridgesScreen:newBoard()
    return BridgesBoard:new{
        n    = self.plugin:getSetting("grid_n", 7),
        grid = self:dailyPick({ "square", "hex" }) or self.plugin:getSetting("grid", "square"),
    }
end

function BridgesScreen:serializeState()
    return self.board:serialize()
end

function BridgesScreen:buildLayout()
    local is_landscape = self:isLandscape()

    local title_bar = self:buildTitleBar(_("Bridges"), function()
        return {
            { text = _("New game"),            callback = function() self:onNewGame() end },
            self:makeDailyButtonConfig(),
            { text = self:getGridButtonText(), callback = function() self:openGridMenu() end },
            { text = T(_("Board: %1"), self.board.grid == "hex" and _("Hexagons") or _("Squares")),
              callback = function() self:openBoardMenu() end },
            { text = self:getDiffButtonText(), callback = function() self:openDifficultyMenu() end },
            self:makeRulesButtonConfig(GAME_RULES_EN, GAME_RULES_FR),
        }
    end)

    self.status_text:setMaxWidth(self:getControlsWidth())
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        self:buildActionBar({
            { text = _("Check"), callback = function() self:onCheck() end },
            { text = _("Hint"),  callback = function() self:onHint() end },
            { text = _("Reset"), callback = function() self:onReset() end },
        }),
    }

    local frame_pad   = Size.padding.large
    local frame_extra = 2 * (frame_pad + Size.border.window)
    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    local function makeWidget(scale)
        return BridgesBoardWidget.forBoard(self.board, {
            max_size    = math.floor((math.min(budget_w, budget_h) - frame_extra) * scale),
            onTapAction = function(r, c) self:onTapCell(r, c) end,
        })
    end
    local bw = makeWidget(1)
    self.board_widget = bw
    -- The larger grids in landscape have cells under 7 mm.
    BoardZoom.attach(self, bw, {
        cell   = bw.layout and 2 * bw.layout.hw or bw.cell,
        build  = makeWidget,
        -- Hexagons are placed by HexWidgetBase's cellCenter.
        locate = not bw.layout and function(big, r, c)
            return (c - 1) * big.cell, (r - 1) * big.cell, big.cell, big.cell
        end or nil,
    })
    local board_frame = FrameContainer:new{
        padding = frame_pad,
        margin  = 0,
        self.board_widget,
    }

    if is_landscape then
        local content = HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        }
        self:buildLandscapeLayout(title_bar, content)
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

-- ---------------------------------------------------------------------------
-- Tap handling — two-tap select-then-bridge
-- ---------------------------------------------------------------------------

function BridgesScreen:onTapCell(r, c)
    local board = self.board

    -- Find if an island is near this cell
    local tapped_idx = nil
    local best_dist  = math.huge
    for i, isl in ipairs(board.islands) do
        local dr = isl.r - r
        local dc = isl.c - c
        local d  = dr*dr + dc*dc
        if d < best_dist then
            best_dist = d
            tapped_idx = i
        end
    end

    if not tapped_idx then return end

    if board.selected == nil then
        -- First tap: select this island
        board.selected = tapped_idx
        self.plugin:saveState(board:serialize())
        self.board_widget:refresh(self)
        self:updateStatus()
        return
    end

    if board.selected == tapped_idx then
        -- Deselect
        board.selected = nil
        self.plugin:saveState(board:serialize())
        self.board_widget:refresh(self)
        self:updateStatus()
        return
    end

    -- Second tap: attempt to toggle bridge between selected and tapped
    local sel = board.selected
    board.selected = nil

    local changed, why = board:tapBridge(sel, tapped_idx)
    if why == "cross" then
        self.board_widget:refresh(self)
        self:updateStatus(_("Bridges cannot cross."))
    elseif changed then
        self.plugin:saveState(board:serialize())
        self.board_widget:refresh(self)
        if board:checkWin() then
            self:updateStatus(_("Solved! All islands connected!"))
        else
            self:updateStatus()
        end
    else
        -- Not a valid pair — just select the new island
        board.selected = tapped_idx
        self.board_widget:refresh(self)
        self:updateStatus()
    end
end

function BridgesScreen:onNewGame()
    local diff = self.plugin:getSetting("difficulty", "easy")
    self.board = self:newBoard()
    GenProgress.run(function(on_progress) self.board:generate(diff, on_progress) end)
    self.plugin:saveState(self.board:serialize())
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function BridgesScreen:onReset()
    for _, b in ipairs(self.board.bridges) do
        b.count = 0
    end
    self.board.selected = nil
    self.plugin:saveState(self.board:serialize())
    self.board_widget:refresh(self)
    self:updateStatus()
end

function BridgesScreen:onCheck()
    if self.board:checkWin() then
        self:updateStatus(_("Solved! All islands connected!"))
    else
        -- Count satisfied islands
        local ok = 0
        local total = #self.board.islands
        for i, isl in ipairs(self.board.islands) do
            if self.board:getIslandDegree(i) == isl.value then
                ok = ok + 1
            end
        end
        self:updateStatus(T(_("Islands satisfied: %1/%2"), ok, total))
    end
    self.board_widget:refresh(self)
end

function BridgesScreen:openGridMenu()
    local sizes = {}
    for _, sz in ipairs(GRID_SIZES) do
        sizes[#sizes+1] = { id = sz, text = sz .. "\xC3\x97" .. sz }
    end
    MenuHelper.openSizeMenu{
        title     = _("Select size"),
        sizes     = sizes,
        current   = self.plugin:getSetting("grid_n", 7),
        parent    = self,
        on_select = function(sz)
            if sz ~= self.board.n then
                self.plugin:saveSetting("grid_n", sz)
                self:onNewGame()
            end
        end,
    }
end

function BridgesScreen:openBoardMenu()
    MenuHelper.openPickerMenu{
        title      = _("Board"),
        items      = { { id = "square", text = _("Squares") }, { id = "hex", text = _("Hexagons") } },
        current_id = self.board.grid,
        parent     = self,
        on_select  = function(id)
            if id ~= self.board.grid then
                self.plugin:saveSetting("grid", id)
                self:onNewGame()
            end
        end,
    }
end

function BridgesScreen:openDifficultyMenu()
    MenuHelper.openDifficultyMenu{
        current   = self.plugin:getSetting("difficulty", "easy"),
        parent    = self,
        on_select = function(id)
            self.plugin:saveSetting("difficulty", id)
            if self.diff_button then
                self.diff_button:setText(self:getDiffButtonText(), self.diff_button.width)
            end
            self:onNewGame()
        end,
    }
end

function BridgesScreen:updateStatus(msg)
    local status
    if msg then
        status = msg
    elseif self.board:checkWin() then
        status = _("Solved! All islands connected!")
    elseif self.board.selected then
        local isl = self.board.islands[self.board.selected]
        status = T(_("Island selected: needs %1 bridges"), isl.value)
    else
        local total = #self.board.islands
        local sat = 0
        for i, isl in ipairs(self.board.islands) do
            if self.board:getIslandDegree(i) == isl.value then sat = sat + 1 end
        end
        local diff  = self.plugin:getSetting("difficulty", "easy")
        local label = MenuHelper.DIFFICULTY_LABELS[diff] or diff
        status = self:joinStatus(
            T("%1×%1", self.board.n),
            label,
            T(_("Islands: %1/%2"), sat, total))
    end
    ScreenBase.updateStatus(self, status)
    -- Every move, hint, undo and reveal ends here, so the bar follows the board.
    self:refreshActionBar()
end

-- Records (game-common's puzzle_stats.lua): nil until the player solves the
-- puzzle. No clock: counts only. A hint keeps it out of the records.
function BridgesScreen:solveRecord()
    local b = self.board
    if not b:checkWin() then return nil end
    return { size = T("%1×%1", b.n), level = b.difficulty }
end

function BridgesScreen:isRoundOver()
    return self.board:checkWin()
end

function BridgesScreen:getGridButtonText()
    return T(_("Size: %1"), self.board.n .. "\xC3\x97" .. self.board.n)
end

function BridgesScreen:getDiffButtonText()
    local diff  = self.plugin:getSetting("difficulty", "easy")
    local label = MenuHelper.DIFFICULTY_LABELS[diff] or diff
    return T(_("Difficulty: %1"), label)
end

return BridgesScreen
