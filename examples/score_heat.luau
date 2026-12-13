local Rules = require("../src/server/Simulation/Rules")

local rows = {
    { id = 1, kos = 4, points = 0, inHeat = true, connected = true, entered = true },
    { id = 2, kos = 4, points = 0, inHeat = true, connected = true, entered = true },
    { id = 3, kos = 1, points = 0, inHeat = true, connected = true, entered = true },
    { id = 4, kos = 0, points = 0, inHeat = true, connected = true, entered = true },
}

for _, row in ipairs(Rules.placeHeat(rows)) do
    print(string.format("Pilot %d: place %d, %d KOs, %d points", row.id, row.lastPlace, row.kos, row.points))
end

local winners = Rules.winners(rows)
assert(#winners == 2 and winners[1].id == 1 and winners[2].id == 2)
print("Cup leaders: pilots 1 and 2")
