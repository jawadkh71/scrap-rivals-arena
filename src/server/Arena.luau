local Rules = if script then require(script.Parent.Simulation.Rules) else require("./Simulation/Rules")
local Motion = if script then require(script.Parent.Simulation.Motion) else require("./Simulation/Motion")
local Combat = if script then require(script.Parent.Simulation.Combat) else require("./Simulation/Combat")
local Arena = {}
Arena.__index = Arena

local function ordered(map)
	local list = {}
	for _, value in pairs(map) do table.insert(list,value) end
	table.sort(list,function(a,b) return a.id < b.id end)
	return list
end

local function count(map)
	local n = 0
	for _ in pairs(map) do n += 1 end
	return n
end

local function defaultBuild()
	return {chassis="Standard",weapon="Piston",utility="Guard"}
end

function Arena.new(deps)
	local self = setmetatable({},Arena)
	self.deps, self.config = deps, deps.config
	self.clock = deps.clock or function() return workspace:GetServerTimeNow() end
	self.vector = deps.vector or Vector3.new
	self.isVector = deps.isVector or function(v) return typeof(v)=="Vector3" end
	self.now,self.phase,self.deadline,self.heat,self.cup = self.clock(),"Waiting",0,0,"lobby"
	self.actors,self.rows,self.events,self.rate,self.danger = {},{},{},{},{}
	self.serial,self.lifeSerial,self.result = 0,0,""
	self.combat = Combat.new(self)
	if not deps.wallDistance then
		self.ray = RaycastParams.new()
		self.ray.FilterType = Enum.RaycastFilterType.Include
		self.ray.FilterDescendantsInstances = if typeof(deps.obstacles)=="Instance" then {deps.obstacles} else deps.obstacles
		self.ray.IgnoreWater = true
	end
	if not deps.test then
		local physics = game:GetService("PhysicsService")
		if not physics:IsCollisionGroupRegistered("SRRobots") then physics:RegisterCollisionGroup("SRRobots") end
		physics:CollisionGroupSetCollidable("SRRobots","SRRobots",false)
	end
	return self
end

function Arena:wallDistance(origin, delta)
	if delta.Magnitude < 0.0001 then return nil end
	if self.deps.wallDistance then return self.deps.wallDistance(origin,delta) end
	local hit = workspace:Raycast(origin,delta,self.ray)
	return if hit then hit.Distance else nil
end

function Arena:clear(a,b)
	return self:wallDistance(a,b-a)==nil
end

function Arena:queue(kind, player, data)
	self.serial += 1
	table.insert(self.events,{kind=kind,player=player,data=data,time=self.clock(),serial=self.serial})
end

function Arena:join(player)
	self:queue("join",player)
end

function Arena:leave(player)
	self:queue("leave",player)
end

function Arena:canEdit(player)
	local actor = self.actors[player.UserId]
	return actor ~= nil and actor.player == player and (self.phase=="Waiting" or self.phase=="Pit")
end

function Arena:refresh(player)
	self:queue("refresh",player)
end

function Arena:practice(player, enabled)
	if type(enabled)=="boolean" then self:queue("practice",player,enabled) end
end

function Arena:action(player, packet)
	local actor = self.actors[player.UserId]
	if not actor or actor.player ~= player then return false end
	local t = self.clock()
	local bucket = self.rate[actor.id]
	bucket.tokens = math.min(10,bucket.tokens+math.max(0,t-bucket.t)*8)
	bucket.t = t
	if bucket.tokens < 1 then return false end
	bucket.tokens -= 1
	if not Rules.validPacket(packet,self.isVector) then return false end
	self:queue("action",player,packet)
	return true
end

function Arena:track(actor,event)
	if actor and actor.player and self.deps.track then self.deps.track(actor.player,event) end
end

function Arena:fx(kind,actor,extra)
	local data = extra or {}
	data.id, data.life, data.heat, data.cup = actor.id,actor.life,self.heat,self.cup
	data.practice = actor.mode=="practice" or actor.mode=="target"
	data.practiceOwner = if data.practice then (if actor.owner then actor.owner.id else actor.id) else nil
	data.position = data.position or (actor.motion and actor.motion.position)
	data.direction = data.direction or (actor.root and self:facing(actor))
	self.deps.emit(kind,data)
end

function Arena:attribute(actor,key,value)
	if actor.model then actor.model:SetAttribute(key,value) end
end

function Arena:facing(actor)
	return actor.root.CFrame.LookVector
end

function Arena:opponents(actor)
	if actor.mode=="practice" then
		return if actor.target and actor.target.alive then {actor.target} else {}
	elseif actor.mode=="target" then
		return if actor.owner and actor.owner.alive then {actor.owner} else {}
	elseif actor.mode~="arena" or self.phase~="Heat" then return {} end
	local available = {}
	for _,other in ipairs(ordered(self.actors)) do
		if other~=actor and other.mode=="arena" and other.alive then table.insert(available,other) end
	end
	return available
end

function Arena:closeLife(actor)
	self.combat:reset(actor)
	if actor.deathConnection then actor.deathConnection:Disconnect() end
	actor.deathConnection = nil
	if actor.model then actor.model:Destroy() end
	actor.model,actor.root,actor.humanoid,actor.alive = nil,nil,nil,false
	actor.patchAt,actor.boostUntil,actor.guardUntil,actor.protectedUntil = nil,0,0,0
end

function Arena:removeTarget(actor)
	if actor.target then self:closeLife(actor.target) end
	actor.target = nil
end

function Arena:spawn(actor, cf, mode, build, now)
	self:closeLife(actor)
	self.lifeSerial += 1
	actor.mode,actor.life,actor.seq,actor.build = mode,self.lifeSerial,0,table.clone(build)
	actor.respawnAt,actor.credit = 0,{resolved=false}
	local model = self.deps.spawn(actor.player,actor.build,cf)
	actor.model = model
	actor.root = assert(model:FindFirstChild("HumanoidRootPart"),"robot missing root")
	actor.humanoid = assert(model:FindFirstChildOfClass("Humanoid"),"robot missing Humanoid")
	actor.motion = Motion.start(actor.root.Position,now)
	actor.furthestSafe = actor.motion.position
	actor.safeFrame = cf
	local chassis = self.config.Parts[actor.build.chassis]
	actor.hp,actor.maxHp,actor.speed,actor.alive = chassis.hp,chassis.hp,chassis.speed,true
	actor.humanoid.BreakJointsOnDeath = false
	actor.humanoid.MaxHealth,actor.humanoid.Health = actor.hp,actor.hp
	actor.humanoid.WalkSpeed = if mode=="countdown" or mode=="target" then 0 else chassis.speed
	actor.humanoid.UseJumpPower = true
	actor.humanoid.JumpPower = if mode=="countdown" or mode=="target" then 0 else 43
	actor.protectedUntil = if mode=="arena" then now+self.config.Match.protection else 0
	for _,part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") then part.CollisionGroup = "SRRobots" end
	end
	if mode=="target" then
		actor.root.Anchored = true
		actor.humanoid.DisplayName = "PRACTICE TARGET"
	elseif mode=="countdown" then
		actor.root.Anchored = true
	end
	self:attribute(actor,"SRProtectedUntil",actor.protectedUntil)
	self:attribute(actor,"SRGuardUntil",0)
	self:attribute(actor,"SRLife",actor.life)
	self:attribute(actor,"SRArenaMode",mode)
	self:attribute(actor,"SRUserId",actor.id)
	local life = actor.life
	actor.deathConnection = actor.humanoid.Died:Connect(function()
		if actor.alive and actor.life==life and actor.player then self:queue("death",actor.player,life) end
	end)
	self:fx("Spawn",actor,{duration=math.max(0,actor.protectedUntil-now)})
end

function Arena:health(actor)
	-- A logical lethal hit is resolved by the central simulation; Humanoid death
	-- or a reset arriving alongside it only queues another life-scoped observation.
	actor.humanoid.Health = math.max(0.01, actor.hp)
end

function Arena:boost(actor, aim, bonus)
	local flat = self.vector(aim.X,0,aim.Z)
	if flat.Magnitude < 0.01 then
		local forward = self:facing(actor)
		flat = self.vector(forward.X,0,forward.Z)
	end
	if flat.Magnitude < 0.01 then return end
	actor.humanoid.WalkSpeed = actor.speed+bonus
	local wanted = flat.Unit*(actor.speed+bonus)
	local v = actor.root.AssemblyLinearVelocity
	actor.root:ApplyImpulse(self.vector(wanted.X-v.X,0,wanted.Z-v.Z)*actor.root.AssemblyMass)
end

function Arena:engage(actor,now)
	if actor.mode=="arena" then
		actor.engagedUntil = math.max(actor.engagedUntil or 0,now+2.25)
	end
end

function Arena:interaction(source,victim)
	if source.mode~="arena" or victim.mode~="arena" then return end
	local from,to = self.rows[source.id],self.rows[victim.id]
	from.interacted,to.interacted,from.madeHit,to.tookHit = true,true,true,true
	if not from.firstAttack then
		from.firstAttack = true
		self:track(source,"FirstAttack")
	end
end

function Arena:resolve(actor,now,cause)
	if not actor.alive or actor.credit.resolved then return end
	local attacker = Rules.credit(actor.credit,now,self.config.Match.credit)
	local competitive = actor.mode=="arena" and self.phase=="Heat" and now < self.deadline
	if competitive then
		local row = if attacker then self.rows[attacker] else nil
		if row and row.inHeat and self.actors[attacker] and self.actors[attacker].mode=="arena" then
			row.kos += 1
			row.totalKos += 1
			row.koInvolved,self.rows[actor.id].koInvolved = true,true
			if not row.firstKO then row.firstKO=true self:track(self.actors[attacker],"FirstKnockout") end
		else
			attacker = nil
		end
		table.insert(self.danger,{position=actor.motion.position,t=now})
		if #self.danger > 24 then table.remove(self.danger,1) end
	end
	if competitive or actor.mode=="practice" or actor.mode=="target" then
		self:fx("KO",actor,{target=actor.id,killer=attacker,cause=cause})
	end
	self:closeLife(actor)
	actor.respawnAt = now+self.config.Match.respawn
end

function Arena:chooseSpawn(actor,now)
	local best,high = self.deps.spawns[1],-math.huge
	local positions = {}
	for _,other in ipairs(ordered(self.actors)) do
		if actor~=other and other.alive and (other.mode=="arena" or other.mode=="countdown") then
			table.insert(positions,other.motion.position)
		end
	end
	for _, cf in ipairs(self.deps.spawns) do
		local pos = cf.Position
		local closest, exposed, danger = 150,0,0
		for _,other in ipairs(positions) do
			local d = (pos-other).Magnitude
			closest = math.min(closest,d)
			if d<60 and self:clear(pos,other) then exposed += (60-d)*0.35 end
		end
		for _, hit in ipairs(self.danger) do
			if now-hit.t<10 then danger += math.max(0,20-(pos-hit.position).Magnitude)*(1-(now-hit.t)/10) end
		end
		local score = closest-exposed-danger
		if score > high then best,high = cf,score end
	end
	return best
end

function Arena:garage(actor,now)
	self:removeTarget(actor)
	self:spawn(actor,self.deps.bay(actor.player),"garage",self.deps.getBuild(actor.player) or defaultBuild(),now)
end

function Arena:trainingTarget(actor,now)
	local cf = self.deps.practiceTarget(actor.player)
	local target = actor.target or {id=-1500000000-actor.life,owner=actor,weaponReady=0,utilityReady=0}
	actor.target = target
	local build = {chassis="Standard",weapon="Rivet",utility="None",finish="Porcelain"}
	self:spawn(target,cf,"target",build,now)
	target.weaponReady = now+3.2
end

function Arena:training(actor,now)
	local cf = self.deps.practiceSpawn(actor.player)
	self:spawn(actor,cf,"practice",self.deps.getBuild(actor.player) or defaultBuild(),now)
	if not actor.target then self:trainingTarget(actor,now) end
end

function Arena:canPractice(actor)
	if self.phase=="Waiting" or self.phase=="Results" then return true end
	if self.phase=="Pit" then return false end
	local row = self.rows[actor.id]
	return not row or not row.admitted
end

function Arena:movement(actor,now)
	if not actor.alive or not actor.root or actor.mode=="target" then return 0 end
	local pos = actor.root.Position
	if actor.root.Parent==nil or not actor.model.Parent or actor.humanoid.Health <= 0 then
		-- Died is monitored at the server timestamp. The fallback covers removal
		-- or missed death notifications while the network owner resets.
		return 0, "reset"
	end
	if actor.mode=="garage" then
		local cf = self.deps.bay(actor.player)
		if (pos-cf.Position).Magnitude>58 or pos.Y < -4 or math.abs(pos.Z-62)>20 or math.abs(pos.X)>54 then
			actor.model:PivotTo(cf)
		end
		actor.motion.position=actor.root.Position
		return 0
	end
	if actor.mode=="countdown" then return 0 end
	if pos.Y < -8 then return 0,"out of bounds" end
	local validNumber = Rules.finite(pos.X) and Rules.finite(pos.Y) and Rules.finite(pos.Z)
	local inBounds = validNumber and pos.Y >= -4 and pos.Y < 19
	if actor.mode=="arena" then
		inBounds = inBounds and math.abs(pos.X)<51 and math.abs(pos.Z)<38
	else
		local start = self.deps.practiceSpawn(actor.player).Position
		inBounds = inBounds and pos.X>=start.X-7 and pos.X<=start.X+27 and math.abs(pos.Z-start.Z)<6.4
	end
	local before = actor.motion.position
	local floorDistance = if inBounds then self:wallDistance(pos,self.vector(0,-12,0)) else nil
	local grounded = floorDistance~=nil and floorDistance<=5
	local speed = actor.speed
	if actor.boostUntil>now then speed += self.config.Parts.Boost.bonusSpeed end
	actor.humanoid.WalkSpeed = speed
	local blocked = inBounds and not self:clear(before,pos)
	local valid,moved = Motion.sample(actor.motion,pos,now,speed,grounded,blocked,inBounds)
	if not valid then
		actor.motion.position = actor.furthestSafe
		actor.root.AssemblyLinearVelocity = self.vector(0,0,0)
		actor.root.AssemblyAngularVelocity = self.vector(0,0,0)
		actor.model:PivotTo(actor.safeFrame)
		if actor.motion.rejected==1 or actor.motion.rejected%100==0 then
			local report = self.deps.diagnose or warn or print
			report("Scrap Rivals corrected movement",actor.id,actor.motion.rejected)
		end
		return 0
	end
	if grounded then actor.furthestSafe,actor.safeFrame = pos,actor.model:GetPivot() end
	return moved
end

local function newRow(player)
	return {id=player.UserId,name=player.DisplayName or player.Name,connected=true,admitted=false,entered=false,
		inHeat=false,points=0,kos=0,totalKos=0,completed=0,active=0,totalActive=0,earned=0,interacted=false}
end

function Arena:award(row,stage,amount,stats)
	local actor = self.actors[row.id]
	if actor and row.connected then
		row.earned += amount
		self.deps.grant(actor.player,self.cup,stage,amount,stats)
	end
end

function Arena:settleInterruptedHeat(row)
	if self.phase~="Heat" or not row or not row.inHeat or not row.admitted or row.heatSettled then return end
	row.heatSettled=true
	if row.kos>0 then
		-- A departed pilot cannot finish this heat after rejoining. Its unique
		-- stage ID can atomically commit verified KOs without currency or a
		-- completed-heat statistic, before the profile is released.
		self:award(row,self.heat,0,{knockouts=row.kos})
	end
end

function Arena:beginCup(now)
	self.rows,self.danger,self.result = {},{},""
	self.cup = if self.deps.guid then self.deps.guid() else game:GetService("HttpService"):GenerateGUID(false)
	self.heat = 0
	for _,actor in ipairs(ordered(self.actors)) do
		self.rows[actor.id] = newRow(actor.player)
		self:track(actor,"CupStart")
	end
	self:countdown(now)
end

function Arena:countdown(now)
	self.phase,self.deadline,self.heat = "Countdown",now+self.config.Match.countdown,self.heat+1
	for _, row in pairs(self.rows) do
		row.inHeat,row.admitted,row.kos,row.active,row.interacted = false,false,0,0,false
		row.heatSettled=false
	end
	for _, actor in ipairs(ordered(self.actors)) do
		local row = self.rows[actor.id] or newRow(actor.player)
		self.rows[actor.id]=row
		row.admitted,row.connected = true,true
		self:removeTarget(actor)
		self:spawn(actor,self:chooseSpawn(actor,now),"countdown",self.deps.getBuild(actor.player) or defaultBuild(),now)
	end
end

function Arena:startHeat(now)
	self.phase,self.deadline = "Heat",now+self.config.Match.heat
	for _,actor in ipairs(ordered(self.actors)) do
		local row = self.rows[actor.id]
		if row and row.admitted and row.connected then
			row.entered,row.inHeat = true,true
			actor.engagedUntil,actor.weaponReady,actor.utilityReady = 0,now,now
			if not actor.alive then self:spawn(actor,self:chooseSpawn(actor,now),"arena",actor.build,now) end
			actor.mode,actor.protectedUntil = "arena",now+self.config.Match.protection
			actor.root.Anchored = false
			actor.humanoid.WalkSpeed,actor.humanoid.JumpPower = actor.speed,43
			actor.motion = Motion.start(actor.root.Position,now)
			self:attribute(actor,"SRProtectedUntil",actor.protectedUntil)
			self:attribute(actor,"SRArenaMode","arena")
			self:fx("Spawn",actor,{duration=self.config.Match.protection})
			self:track(actor,"HeatStart")
		end
	end
end

function Arena:finishHeat(now)
	local placements = Rules.placeHeat(self.rows)
	for _,row in ipairs(placements) do
		if row.connected and row.admitted and not row.heatSettled then
			row.heatSettled=true
			row.completed += 1
			self:award(row,self.heat,Rules.heatPay(row.active,row.interacted,row.kos),{heats=1,knockouts=row.kos,bestHeat=row.kos})
			self:track(self.actors[row.id],"HeatResult")
		end
	end
	if self.heat==3 then
		self:finishCup(now,"Complete")
	else
		self.phase,self.deadline = "Pit",now+self.config.Match.pit
		for _,actor in ipairs(ordered(self.actors)) do
			local row = self.rows[actor.id]
			if row then row.admitted = true end
			self:garage(actor,now)
		end
	end
end

function Arena:finishCup(now,reason,remaining)
	if self.phase=="Results" then return end
	if reason~="Complete" and self.phase=="Heat" then
		for _,row in ipairs(ordered(self.rows)) do
			self:settleInterruptedHeat(row)
		end
	end
	local winners = if reason=="Complete" then Rules.winners(self.rows) else {}
	local top = {}
	local names = {}
	for _,winner in ipairs(winners) do top[winner.id]=true table.insert(names,winner.name) end
	if reason=="Complete" then
		self.result = if #winners==1 then names[1].." wins the Cup" else "Cup draw · "..table.concat(names," / ")
		for _,row in ipairs(ordered(self.rows)) do
			if row.entered and row.connected then
				self:award(row,4,Rules.finishPay(row.completed,row.totalActive),{
					wins=if top[row.id] and #winners==1 then 1 else 0,
					draws=if top[row.id] and #winners>1 then 1 else 0,bestCup=row.points})
			end
		end
	elseif reason=="Forfeit" then
		self.result = "Forfeit · "..remaining.name
		self:award(remaining,4,0,{forfeits=1})
	else
		self.result = "No Contest"
	end
	self.phase,self.deadline = "Results",now+self.config.Match.results
	for _,actor in ipairs(ordered(self.actors)) do
		self:track(actor,"CupResult")
		self:garage(actor,now)
		self:fx("Cup",actor,{result=self.result})
	end
end

function Arena:checkMembership(now)
	if self.phase=="Waiting" then
		if count(self.actors)<2 then self.deadline=0
		elseif self.deadline==0 then self.deadline=now+8 end
		return
	end
	if self.phase=="Results" then return end
	local remaining = {}
	for _,actor in ipairs(ordered(self.actors)) do
		local row = self.rows[actor.id]
		if self.phase=="Pit" then table.insert(remaining,row or {entered=false})
		elseif row and row.connected and row.admitted then table.insert(remaining,row) end
	end
	if #remaining<2 then
		self:finishCup(now,if #remaining==1 and Rules.qualifiesForfeit(remaining[1]) then "Forfeit" else "No Contest",remaining[1])
	end
end

function Arena:transition(now)
	if self.phase=="Waiting" then
		if count(self.actors)>=2 then self:beginCup(now) else self.deadline=0 end
	elseif self.phase=="Countdown" then self:startHeat(now)
	elseif self.phase=="Heat" then self:finishHeat(now)
	elseif self.phase=="Pit" then self:countdown(now)
	elseif self.phase=="Results" then
		self.phase,self.deadline,self.cup,self.heat,self.result,self.rows = "Waiting",0,"lobby",0,"",{}
		if count(self.actors)>=2 then self:beginCup(now) end
	end
end

function Arena:movePlayers(now)
	for _,actor in ipairs(ordered(self.actors)) do
		local moved,cause = self:movement(actor,now)
		actor.sampleMovement=moved
		if cause and actor.alive then
			self.serial += 1
			table.insert(self.events,{kind="death",player=actor.player,data=actor.life,time=now,serial=self.serial})
		end
	end
end

function Arena:respawn(now)
	for _,actor in ipairs(ordered(self.actors)) do
		if not actor.alive and actor.respawnAt and now>=actor.respawnAt then
			if actor.mode=="arena" and self.phase=="Heat" then
				self:spawn(actor,self:chooseSpawn(actor,now),"arena",actor.build,now)
			elseif actor.mode=="practice" and self:canPractice(actor) then self:training(actor,now)
			elseif actor.mode=="garage" then self:garage(actor,now) end
		end
		if actor.mode=="practice" and actor.target then
			local target = actor.target
			if not target.alive and now>=target.respawnAt then self:trainingTarget(actor,now) end
			if target.alive and actor.alive and now>=target.weaponReady then
				local delta=actor.motion.position-target.motion.position
				if delta.Magnitude>0.1 and self:clear(target.motion.position,actor.motion.position) then
					self.combat:action(target,"Weapon",delta.Unit,now)
				end
				target.weaponReady=now+3.2
			end
		end
	end
end

function Arena:accrue(from,to)
	if self.phase~="Heat" or to<=from then return end
	local present = 0
	for _,row in pairs(self.rows) do
		if row.admitted and row.connected then present += 1 end
	end
	if present<2 then return end
	for _,actor in ipairs(ordered(self.actors)) do
		local row=self.rows[actor.id]
		if row and row.admitted and actor.mode=="arena" and actor.alive and actor.motion.invalidUntil<=from then
			local validUntil=actor.engagedUntil or 0
			if (actor.sampleMovement or 0)>0.035 then
				for _,other in ipairs(self:opponents(actor)) do
					local range=(other.motion.position-actor.motion.position).Magnitude
					local previousDistance = if actor.previousSample then (other.motion.position-actor.previousSample).Magnitude else range
					if (range<=46 and self:clear(actor.motion.position,other.motion.position)) or previousDistance-range>0.025 then
						validUntil=math.max(validUntil,to+0.7)
						actor.engagedUntil=validUntil
						break
					end
				end
			end
			local delta=math.max(0,math.min(to,validUntil)-from)
			row.active+=delta
			row.totalActive+=delta
		end
	end
end

function Arena:apply(event)
	local p,eventTime = event.player,event.time
	local actor = self.actors[p.UserId]
	if event.kind=="join" then
		if actor or count(self.actors)>=6 then return end
		actor={player=p,id=p.UserId,life=0,weaponReady=0,utilityReady=0}
		self.actors[p.UserId]=actor
		self.rate[p.UserId]={t=eventTime,tokens=10}
		if self.phase~="Waiting" and self.phase~="Results" then
			local row=self.rows[actor.id]
			if row then row.connected,row.admitted=true,self.phase=="Pit" end
		end
		self:garage(actor,eventTime)
		return
	end
	if not actor or actor.player~=p then return end
	local row=self.rows[actor.id]
	if event.kind=="leave" then
		if actor.alive then self:resolve(actor,eventTime,"left") end
		self:settleInterruptedHeat(row)
		self:removeTarget(actor)
		self:closeLife(actor)
		if row then row.connected,row.admitted=false,false end
		self.actors[actor.id],self.rate[actor.id]=nil,nil
	elseif event.kind=="death" then
		if actor.life==event.data and actor.alive then self:resolve(actor,eventTime,"reset") end
	elseif event.kind=="practice" then
		if self:canPractice(actor) and event.data and actor.mode~="practice" then self:training(actor,eventTime)
		elseif actor.mode=="practice" and not event.data then self:garage(actor,eventTime) end
	elseif event.kind=="refresh" then
		if self:canEdit(p) then
			local build = self.deps.getBuild(p)
			if self.deps.redress and actor.alive and build then
				local chassis = self.config.Parts[build.chassis]
				self.combat:reset(actor)
				self.deps.redress(actor.model,build)
				actor.build = table.clone(build)
				actor.hp = math.max(1,chassis.hp-(actor.maxHp-actor.hp))
				actor.maxHp,actor.speed = chassis.hp,chassis.speed
				actor.humanoid.MaxHealth,actor.humanoid.WalkSpeed = chassis.hp,chassis.speed
				self:health(actor)
			elseif actor.mode=="practice" then self:training(actor,eventTime) else self:garage(actor,eventTime) end
		end
	elseif event.kind=="action" then
		local pkt=event.data
		if not actor.alive or (actor.mode~="practice" and (actor.mode~="arena" or self.phase~="Heat")) then return end
		if pkt.cup~=self.cup or pkt.heat~=self.heat or pkt.life~=actor.life or pkt.seq<=actor.seq then return end
		actor.seq=pkt.seq
		self.combat:action(actor,pkt.kind,pkt.aim.Unit,eventTime)
	end
end

local priority={join=1,refresh=2,practice=3,action=4,death=5,leave=6}
function Arena:step(now)
	now=now or self.clock()
	if now<self.now then return end
	for _,actor in pairs(self.actors) do actor.previousSample=actor.motion and actor.motion.position end
	self:movePlayers(now)
	local events=self.events
	self.events={}
	table.sort(events,function(a,b)
		if a.time~=b.time then return a.time<b.time end
		if priority[a.kind]~=priority[b.kind] then return priority[a.kind]<priority[b.kind] end
		if a.player.UserId~=b.player.UserId then return a.player.UserId<b.player.UserId end
		return a.serial<b.serial
	end)
	local cursor=self.now
	-- After large server stalls the match clock still expires, but no more than
	-- 0.4 s of engagement can be inferred from one replicated position sample.
	local activeStart=math.max(cursor,now-0.4)
	local function advance(t,exclusive)
		local prior=math.max(cursor,activeStart)
		if t>prior then self:accrue(prior,t) end
		self.combat:advance(t,exclusive)
		cursor=math.max(cursor,t)
	end
	local i=1
	while true do
		local event=events[i]
		local boundary=if self.deadline>0 then self.deadline else math.huge
		if boundary<=now and (not event or event.time>=boundary) then
			-- Scoring is half-open. A leave observed exactly on the boundary
			-- affects final membership but cannot produce an exit knockout.
			advance(boundary,true)
			local j=i
			while events[j] and events[j].time==boundary do
				if events[j].kind=="leave" then
					self:apply(events[j])
					events[j].handled=true
				end
				j+=1
			end
			self:checkMembership(boundary)
			if self.deadline==boundary then self:transition(boundary) end
		elseif event and event.time<=now then
			if event.handled then i+=1 continue end
			event.time=math.max(cursor,event.time)
			advance(event.time)
			if event.kind=="leave" then
				-- Resolve every equal-time exit while all damage-credit records
				-- are still present, then disconnect the exiting participants.
				local j=i
				while events[j] and events[j].time==event.time and events[j].kind=="leave" do
					local departing=self.actors[events[j].player.UserId]
					if departing and departing.player==events[j].player then self:resolve(departing,event.time,"left") end
					j+=1
				end
			end
			self:apply(event)
			i+=1
		else break end
	end
	while i<=#events do table.insert(self.events,events[i]) i+=1 end
	advance(now)
	self:checkMembership(now)
	self:respawn(now)
	self.now=now
end

function Arena:snapshot(player)
	local actor=self.actors[player.UserId]
	local row=self.rows[player.UserId]
	local sorted,places=Rules.ranked(self.rows,"points")
	local rows={}
	for _,r in ipairs(sorted) do
		table.insert(rows,{id=r.id,name=r.name,kos=r.kos,totalKos=r.totalKos,points=r.points,left=not r.connected,
			entered=r.entered,inHeat=r.inHeat,place=places[r.id],heatPlace=r.lastPlace})
	end
	local playing=actor and actor.mode=="arena" and self.phase=="Heat" or false
	local practice=actor and actor.mode=="practice" or false
	local message=""
	if practice then message="Practice lane · training target · no competitive rewards"
	elseif self.phase=="Waiting" then message="Win the Cup across 3 heats. Earn parts. Rebuild your robot."
	elseif self.phase=="Results" then message=self.result
	elseif (not row or not row.admitted) and self.phase~="Pit" then
		message=if self.heat==3 then "Final heat underway. Enter the next Cup." else "Enter at the next pit. Practice while you wait."
	elseif self.phase=="Pit" then message="Tune your build before the next heat."
	end
	return {phase=self.phase,deadline=self.deadline,cup=self.cup,heat=self.heat,rows=rows,
		life=if actor then actor.life else 0,playing=playing,practice=practice,inArena=playing,
		practiceAvailable=actor~=nil and self:canPractice(actor),build=if actor then actor.build else defaultBuild(),
		hp=if actor and actor.alive then actor.hp else 0,maxHp=if actor then actor.maxHp else 100,
		weaponReady=if actor then actor.weaponReady else 0,utilityReady=if actor then actor.utilityReady else 0,
		protectedUntil=if actor then actor.protectedUntil else 0,guardUntil=if actor then actor.guardUntil else 0,
		active=if row then row.active else 0,earned=if row then row.earned else 0,result=self.result,
		respawnAt=if actor then actor.respawnAt else 0,message=message}
end

function Arena:destroy()
	for _,actor in pairs(self.actors) do self:removeTarget(actor) self:closeLife(actor) end
	table.clear(self.actors)
	table.clear(self.events)
end

return Arena
