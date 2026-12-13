local Rules = if script then require(script.Parent.Rules) else require("./Rules")
local Combat = {}
Combat.__index = Combat

function Combat.new(host)
	return setmetatable({host=host, pending={}, shots={}, serial=0}, Combat)
end

function Combat:reset(actor)
	for i = #self.pending, 1, -1 do
		if self.pending[i].actor == actor then table.remove(self.pending, i) end
	end
	for i = #self.shots, 1, -1 do
		local shot = self.shots[i]
		if shot.actor == actor then
			self.host:fx("Impact", actor, {shot=shot.serial,position=shot.origin+shot.aim*shot.distance,item=shot.item})
			table.remove(self.shots, i)
		end
	end
end

function Combat:targets(actor)
	return self.host:opponents(actor)
end

function Combat:aim(actor, requested, spec, now)
	local origin = actor.motion.position
	local bestDot = math.cos(math.rad(self.host.config.Match.assistAngle))
	local best = requested
	for _, other in ipairs(self:targets(actor)) do
		local delta = other.motion.position - origin
		if delta.Magnitude > 0.01 and delta.Magnitude <= spec.range and other.protectedUntil <= now then
			local unit = delta.Unit
			local dot = unit:Dot(requested)
			if dot > bestDot and unit:Dot(self.host:facing(actor)) > 0 and self.host:clear(origin, other.motion.position) then
				bestDot, best = dot, unit
			end
		end
	end
	return best
end

function Combat:schedule(actor, action, now, aim, item)
	self.serial += 1
	table.insert(self.pending, {actor=actor,life=actor.life,action=action,time=now,aim=aim,item=item,serial=self.serial})
end

function Combat:action(actor, kind, aim, now)
	local host = self.host
	if not actor.alive or now < actor.motion.invalidUntil then return false end
	if kind == "Weapon" then
		if now < actor.weaponReady then return false end
		local item = actor.build.weapon
		local spec = host.config.Parts[item]
		actor.protectedUntil = 0
		host:attribute(actor, "SRProtectedUntil", 0)
		local direction = self:aim(actor, aim, spec, now)
		actor.weaponReady = now + spec.windup + spec.recovery
		self:schedule(actor, "strike", now+spec.windup, direction, item)
		host:fx("Windup", actor, {item=item,direction=direction,duration=spec.windup})
		for _, other in ipairs(self:targets(actor)) do
			if Rules.inCone(actor.motion.position,direction,other.motion.position,spec.range,math.max(spec.angle or 0,12))
				and host:clear(actor.motion.position,other.motion.position) then
				host:engage(actor, now)
				break
			end
		end
		return true
	end
	local item = actor.build.utility
	local spec = host.config.Parts[item]
	if not spec or item == "None" or now < actor.utilityReady then return false end
	if item == "Patch" and actor.hp >= actor.maxHp then return false end
	actor.utilityReady = now + spec.cooldown
	if item == "Guard" then
		actor.guardUntil = now + spec.duration
		host:attribute(actor, "SRGuardUntil", actor.guardUntil)
	elseif item == "Boost" then
		actor.boostUntil = now + spec.duration
		host:boost(actor, aim, spec.bonusSpeed)
	elseif item == "Patch" then
		actor.patchAt = now + spec.duration
		self:schedule(actor,"repair",actor.patchAt,aim,item)
	end
	host:fx(item,actor,{item=item,direction=aim,duration=spec.duration})
	return true
end

function Combat:damage(source, victim, amount, now)
	local host = self.host
	if not source.alive or not victim.alive or victim.protectedUntil > now or source.protectedUntil > now then return end
	if source.motion.invalidUntil > now then return end
	local blocked = victim.guardUntil > now
	if blocked then
		amount = math.max(1,math.floor(amount*(1-host.config.Parts.Guard.reduction)+0.5))
		host:engage(victim,now)
	end
	if victim.patchAt then
		victim.patchAt = nil
		host:fx("Interrupted",victim,{item="Patch"})
	end
	victim.hp = math.max(0,victim.hp-amount)
	victim.credit.attacker, victim.credit.hitAt = source.id, now
	host:health(victim)
	host:engage(source,now)
	host:interaction(source,victim)
	host:fx(if blocked then "Block" else "Hit",source,{target=victim.id,position=victim.motion.position,amount=amount})
	if victim.hp <= 0 then host:resolve(victim,now,"knockout") end
end

function Combat:release(event)
	local host, actor, now = self.host, event.actor, event.time
	if not actor.alive or actor.life ~= event.life or actor.motion.invalidUntil > now then return end
	local spec = host.config.Parts[event.item]
	if event.action == "repair" then
		if actor.patchAt ~= now then return end
		actor.patchAt = nil
		actor.hp = math.min(actor.maxHp,actor.hp+spec.heal)
		host:health(actor)
		host:fx("Repair",actor,{item=event.item,amount=spec.heal})
	elseif spec.projectileSpeed and spec.projectileSpeed > 0 then
		local shot = {actor=actor,serial=event.serial,item=event.item,life=event.life,origin=actor.motion.position,
			aim=event.aim,distance=0,launch=now,speed=spec.projectileSpeed,range=spec.range,damage=spec.damage}
		table.insert(self.shots,shot)
		host:fx("Shot",actor,{shot=shot.serial,item=shot.item,direction=shot.aim,projectileSpeed=shot.speed,range=shot.range,duration=shot.range/shot.speed})
	else
		host:fx("Swing",actor,{item=event.item,direction=event.aim,duration=spec.recovery})
		for _, other in ipairs(self:targets(actor)) do
			if Rules.inCone(actor.motion.position,event.aim,other.motion.position,spec.range,spec.angle)
				and host:clear(actor.motion.position,other.motion.position) then
				self:damage(actor,other,spec.damage,now)
			end
		end
	end
end

function Combat:nextImpact(shot, untilTime)
	local start = shot.origin + shot.aim * shot.distance
	local reach = math.clamp((untilTime-shot.launch)*shot.speed,shot.distance,shot.range)
	local length = reach - shot.distance
	if length <= 0 then
		if shot.distance >= shot.range then return shot.launch+shot.range/shot.speed,nil,start end
		return nil
	end
	local wall = self.host:wallDistance(start,shot.aim*length)
	local nearest = wall or (length+1)
	local target = nil
	for _, other in ipairs(self:targets(shot.actor)) do
		local distance = Rules.firstContact(start,shot.aim,length,other.motion.position,2.1)
		local when = if distance then shot.launch + (shot.distance+distance)/shot.speed else 0
		if distance and distance < nearest and other.protectedUntil <= when then
			nearest, target = distance, other
		end
	end
	if nearest <= length then
		return shot.launch + (shot.distance+nearest)/shot.speed, target, start+shot.aim*nearest
	end
	if reach == shot.range then return shot.launch+shot.range/shot.speed,nil,start+shot.aim*length end
	return nil
end

-- Windups, repairs and swept contacts form one timeline. Ties use the serial
-- assigned to the accepted action; target ties use ascending participant ID.
function Combat:advance(untilTime, exclusive)
	while true do
		local earliest, serial, release, index, target, position
		for i, event in ipairs(self.pending) do
			if (event.time < untilTime or not exclusive and event.time == untilTime)
				and (not earliest or event.time < earliest or (event.time==earliest and event.serial<serial)) then
				earliest,serial,release,index = event.time,event.serial,true,i
			end
		end
		for i, shot in ipairs(self.shots) do
			local t, hit, where = self:nextImpact(shot,untilTime)
			if t and (not exclusive or t<untilTime) and (not earliest or t < earliest or (t==earliest and shot.serial<serial)) then
				earliest,serial,release,index,target,position = t,shot.serial,false,i,hit,where
			end
		end
		if not earliest then break end
		-- Keep each unconsumed sweep intact until all contacts at this
		-- timestamp are resolved. Advancing every shot to a shared endpoint
		-- here would erase another shot's zero-remaining-length contact.
		-- During this interval rigs retain their sampled centres; deaths can
		-- remove targets, and newly released shots start at their own launch.
		if release then
			self:release(table.remove(self.pending,index))
		else
			local shot = table.remove(self.shots,index)
			self.host:fx("Impact",shot.actor,{shot=shot.serial,item=shot.item,position=position})
			if target then self:damage(shot.actor,target,shot.damage,earliest) end
		end
	end
	for _, shot in ipairs(self.shots) do
		shot.distance = math.clamp((untilTime-shot.launch)*shot.speed,shot.distance,shot.range)
	end
end

return Combat
