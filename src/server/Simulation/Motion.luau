-- Token budgets tolerate packet bunching without gifting distance every sample.
local Motion = {}

function Motion.start(position, now)
	return {position=position, sampled=now, horizontal=4, vertical=8, airborne=0, rejected=0, invalidUntil=0}
end

function Motion.sample(state, position, now, speed, grounded, obstructed, inBounds)
	local dt = math.clamp(now - state.sampled, 0, 0.5)
	state.sampled = now
	local delta = position - state.position
	local horizontal = math.sqrt(delta.X * delta.X + delta.Z * delta.Z)
	local vertical = math.abs(delta.Y)
	local xyBudget = math.min(speed * 0.36 + 1.5, state.horizontal + (speed + 1.25) * dt)
	local yBudget = math.min(22, state.vertical + 78 * dt)
	local air = if grounded then 0 else state.airborne + dt
	local valid = inBounds and horizontal == horizontal and vertical == vertical
		and horizontal <= xyBudget and vertical <= yBudget and not obstructed and air < 1.65
	if not valid then
		state.rejected += 1
		state.invalidUntil = now + 0.24
		state.horizontal, state.vertical, state.airborne = 1.5, 4, 0
		return false, 0
	end
	state.horizontal, state.vertical, state.airborne = xyBudget-horizontal, yBudget-vertical, air
	state.position = position
	return true, horizontal
end

return Motion
