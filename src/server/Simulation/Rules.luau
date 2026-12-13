-- Pure rules shared by the live simulation and the command-line scenarios.
local Rules = {}

function Rules.finite(value)
	return type(value) == "number" and value == value and math.abs(value) < math.huge
end

function Rules.ranked(rows, field)
	local sorted = {}
	for _, row in pairs(rows) do table.insert(sorted, row) end
	table.sort(sorted, function(a, b)
		return a[field] > b[field] or (a[field] == b[field] and a.id < b.id)
	end)
	local places = {}
	local place = 0
	for i, row in ipairs(sorted) do
		if i == 1 or row[field] ~= sorted[i - 1][field] then place = i end
		places[row.id] = place
	end
	return sorted, places
end

function Rules.placeHeat(rows)
	local entered = {}
	for _, row in pairs(rows) do
		if row.inHeat then table.insert(entered, row) end
	end
	local sorted, places = Rules.ranked(entered, "kos")
	for _, row in ipairs(sorted) do
		row.lastPlace = places[row.id]
		if row.kos > 0 then row.points += math.max(0, 4 - row.lastPlace) end
	end
	return sorted
end

function Rules.winners(rows)
	local eligible = {}
	for _, row in pairs(rows) do
		if row.connected and row.entered then table.insert(eligible, row) end
	end
	local ranked, places = Rules.ranked(eligible, "points")
	local winners = {}
	for _, row in ipairs(ranked) do
		if places[row.id] == 1 then table.insert(winners, row) end
	end
	return winners
end

function Rules.heatPay(active, interaction, kos)
	if active < 20 or not interaction then return 0 end
	return math.floor(30 * math.min(active, 90) / 90 + 1e-8) + math.min(6, 2 * kos)
end

function Rules.finishPay(completed, active)
	return if completed >= 2 and active >= 90 then 15 else 0
end

function Rules.qualifiesForfeit(row)
	return row ~= nil and row.entered and row.connected and row.totalActive >= 20
		and row.madeHit and row.tookHit and row.koInvolved == true
end

function Rules.credit(life, now, window)
	if life.resolved then return nil end
	life.resolved = true
	if life.attacker and now - life.hitAt <= window then return life.attacker end
	return nil
end

-- A ray against a fixed-radius torso sphere. Returns distance to first contact,
-- including a hit when a fast projectile crosses an entire rig in one step.
function Rules.firstContact(origin, unit, length, centre, radius)
	local offset = centre - origin
	local distanceSquared = offset:Dot(offset)
	local radiusSquared = radius * radius
	if distanceSquared <= radiusSquared then return 0 end
	local along = offset:Dot(unit)
	if along <= 0 then return nil end
	local perpendicular = distanceSquared - along * along
	if perpendicular > radiusSquared then return nil end
	local first = along - math.sqrt(math.max(0, radiusSquared - perpendicular))
	return if first <= length then first else nil
end

function Rules.inCone(origin, unit, target, range, halfAngle)
	local delta = target - origin
	local distance = delta.Magnitude
	return distance <= range and (distance < 0.001 or delta:Dot(unit) / distance >= math.cos(math.rad(halfAngle)))
end

local actionKeys = {kind=true, cup=true, heat=true, life=true, seq=true, aim=true}
function Rules.validPacket(packet, isVector)
	if type(packet) ~= "table" then return false end
	for key in pairs(packet) do
		if not actionKeys[key] then return false end
	end
	if packet.kind ~= "Weapon" and packet.kind ~= "Utility" then return false end
	if type(packet.cup) ~= "string" or #packet.cup > 80 then return false end
	for _, key in ipairs({"life", "heat", "seq"}) do
		local value = packet[key]
		if not Rules.finite(value) or value < 0 or value > 2147483647 or value % 1 ~= 0 then return false end
	end
	local aim = packet.aim
	if not isVector(aim) or not Rules.finite(aim.X) or not Rules.finite(aim.Y) or not Rules.finite(aim.Z) then return false end
	return aim.Magnitude >= 0.85 and aim.Magnitude <= 1.15
end

return Rules
