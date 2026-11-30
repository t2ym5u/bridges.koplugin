local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

package.preload["gettext"] = function()
    return setmetatable({}, { __call = function(_, s) return s end })
end
package.path = DIR .. "common/?.lua;" .. DIR .. "?.lua;" .. package.path

-- Bridges on a board of hexagons: islands join along the three axes, two
-- bridges cross where they share a cell, every level stays in its tier
-- range with exactly one answer, and saves keep the grid.
describe("Bridges on hexagons", function()
    local Board, Topology

    setup(function()
        Board = dofile(DIR .. "board.lua")
        Topology = require("grid_topology")
    end)

    local function hexBoard(n, d, seed)
        math.randomseed(seed)
        local b = Board:new{ n = n, grid = "hex" }
        b:generate(d)
        return b
    end

    it("joins islands along the hex axes only, past empty cells", function()
        local topo = Topology.new{ kind = "hex", rows = 5, cols = 5 }
        -- (3,1) -> E (3,5); (3,1) -> SE: row 3 is odd, SE of (3,1) is (4,1).
        local islands = {
            { r = 3, c = 1, value = 1 }, { r = 3, c = 5, value = 1 },
            { r = 4, c = 1, value = 1 }, { r = 1, c = 3, value = 1 },
        }
        local edges = Board._buildEdges(islands, 5, topo)
        local have = {}
        for _, e in ipairs(edges) do have[e.i1 .. "-" .. e.i2] = #e.cells end
        assert.are.equal(3, have["1-2"])     -- three cells between them
        assert.are.equal(0, have["1-3"])     -- neighbours along SE
        assert.is_nil(have["1-4"])           -- not on a common axis
    end)

    it("two bridges on different axes through one cell cross", function()
        local topo = Topology.new{ kind = "hex", rows = 5, cols = 5 }
        -- E-W through row 3, and the SW axis from (1,4) through (3,3).
        local islands = {
            { r = 3, c = 1, value = 1 }, { r = 3, c = 5, value = 1 },
            { r = 1, c = 4, value = 1 }, { r = 5, c = 2, value = 1 },
        }
        local edges, cross = Board._buildEdges(islands, 5, topo)
        local k12, k34
        for k, e in ipairs(edges) do
            if e.i1 == 1 and e.i2 == 2 then k12 = k end
            if e.i1 == 3 and e.i2 == 4 then k34 = k end
        end
        assert.is_not_nil(k12)
        assert.is_not_nil(k34)
        assert.are.same({ k34 }, cross[k12])
    end)

    for _, n in ipairs({ 7, 9, 11 }) do
        it(n .. "x" .. n .. ": every level in its range, one answer, by logic", function()
            for _, d in ipairs({ "easy", "medium", "hard" }) do
                local lv = Board.HEX_LEVELS[d](n)
                for seed = 1, 3 do
                    local b = hexBoard(n, d, seed)
                    local edges, cross = Board._buildEdges(b.islands, n, b.topo)
                    local solved, t2, _, t3 = Board._logicSolve(b.islands, edges, cross, 3)
                    assert.is_true(solved, d .. " seed " .. seed)
                    assert.is_true(t2 >= lv.t2[1] and t2 <= lv.t2[2], d .. " t2 " .. t2)
                    assert.is_true(t3 >= lv.t3[1] and t3 <= lv.t3[2], d .. " t3 " .. t3)
                    assert.are.equal(1, Board._countSolutions(b.islands, edges, cross, 2, 2e6))
                end
            end
        end)
    end

    it("the solution wins, and a save keeps the grid", function()
        local b = hexBoard(9, "medium", 4)
        local want = {}
        for _, s in ipairs(b.solution_bridges) do want[s.i1 * 1000 + s.i2] = s.count end
        for _, sl in ipairs(b.bridges) do sl.count = want[sl.i1 * 1000 + sl.i2] or 0 end
        assert.is_true(b:checkWin())
        local b2 = Board:new()
        assert.is_true(b2:load(b:serialize()))
        assert.are.equal("hex", b2.grid)
        assert.is_true(b2:checkWin())
        local old = Board:new{ n = 7 }
        old:generate("easy")
        local data = old:serialize()
        assert.is_nil(data.grid)
        local b3 = Board:new{ grid = "hex" }
        assert.is_true(b3:load(data))
        assert.are.equal("square", b3.grid)
    end)
end)
