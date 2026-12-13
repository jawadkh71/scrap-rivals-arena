-- Platform adapters for the real Arena, Combat, Motion and Rules modules.
-- Nothing here is mounted into the place or reachable via a RemoteEvent.
local Arena = require("../src/server/Arena")
local Config = require("../src/shared/Config")
local H = {}
local vec = {}
local function V(x,y,z) return setmetatable({X=x,Y=y,Z=z},vec) end
function vec.__index(a,k)
	if k=="Magnitude" then return math.sqrt(a.X*a.X+a.Y*a.Y+a.Z*a.Z) end
	if k=="Unit" then return a*(1/a.Magnitude) end
	return vec[k]
end
function vec:Dot(b) return self.X*b.X+self.Y*b.Y+self.Z*b.Z end
function vec.__add(a,b) return V(a.X+b.X,a.Y+b.Y,a.Z+b.Z) end
function vec.__sub(a,b) return V(a.X-b.X,a.Y-b.Y,a.Z-b.Z) end
function vec.__mul(a,b) return V(a.X*b,a.Y*b,a.Z*b) end
H.V=V
local function frame(x,y,z,sign) return {Position=V(x,y,z),LookVector=V(sign or 1,0,0)} end
local function spawn(_,_,cf)
	local event={}
	function event:Connect(callback)
		self.callback=callback
		return {Disconnect=function() self.callback=nil end}
	end
	local root={Position=cf.Position,CFrame=cf,Parent=true,AssemblyLinearVelocity=V(0,0,0),AssemblyMass=1}
	function root:ApplyImpulse(delta) self.AssemblyLinearVelocity+=delta end
	local hum={Died=event}
	local model={Parent=true}
	function model:FindFirstChild() return root end
	function model:FindFirstChildOfClass() return hum end
	function model:GetDescendants() return {} end
	function model:SetAttribute(k,v) self[k]=v end
	function model:Destroy() self.Parent=nil root.Parent=nil end
	function model:GetPivot() return {Position=root.Position,LookVector=root.CFrame.LookVector} end
	function model:PivotTo(target) root.CFrame=target root.Position=target.Position end
	return model
end

function H.new(num)
	local env={now=100, players={},awards={},effects={},analytics={},builds={},wall=nil,cups=0}
	local starts={frame(-3,3,0,1),frame(3,3,0,-1),frame(0,3,7),frame(0,3,-7),frame(-8,3,7),frame(8,3,-7)}
	env.arena=Arena.new({config=Config,test=true,clock=function() return env.now end,vector=V,
		isVector=function(v) return getmetatable(v)==vec end,
		spawn=spawn,redress=function(model,build) model.currentFinish=build.finish end,
		spawns=starts,bay=function(p) return frame((p.UserId-1)*4,3,62) end,
		practiceSpawn=function(p) return frame(75,3,-33+(p.UserId-1)*13) end,
		practiceTarget=function(p) return frame(94,3,-33+(p.UserId-1)*13,-1) end,
		getBuild=function(p) return env.builds[p.UserId] or {chassis="Standard",weapon="Piston",utility="Guard",finish="Porcelain"} end,
		grant=function(p,cup,stage,amount,stats)
			table.insert(env.awards,{id=p.UserId,cup=cup,stage=stage,amount=amount,stats=stats})
		end,
		guid=function() env.cups+=1 return "test-"..env.cups end,
		emit=function(k,d) table.insert(env.effects,{k,d}) end,
		track=function(p,k) table.insert(env.analytics,{p.UserId,k}) end,
		wallDistance=function(o,d)
			if d.Y < 0 and d.X==0 and d.Z==0 and o.Y>=0 and o.Y<=-d.Y then return o.Y end
			if env.wall and d.X~=0 then
				local t=(env.wall-o.X)/d.X
				if t>=0 and t<=1 then return d.Magnitude*t end
			end
			return nil
		end})
	function env:add(id)
		local p={UserId=id,DisplayName="Pilot "..id,Name="Pilot"..id}
		self.players[id]=p
		self.arena:join(p)
		return p
	end
	function env:step(dt) self.now+=dt or 0 self.arena:step(self.now) end
	function env:untilTime(t,dt)
		if self.now>t then return end
		dt=dt or 0.05
		while self.now+dt<t do self:step(dt) end
		self:step(t-self.now)
	end
	function env:start()
		self:step()
		self:step(8)
		self:step(3)
		assert(self.arena.phase=="Heat")
	end
	function env:attack(id,kind,aim,overrides)
		local p=self.players[id]
		local a=self.arena.actors[id]
		local pkt={kind=kind or "Weapon",heat=self.arena.heat,cup=self.arena.cup,life=a.life,seq=a.seq+1,aim=aim or V(1,0,0)}
		for k,v in pairs(overrides or {}) do pkt[k]=v end
		return self.arena:action(p,pkt)
	end
	function env:place(id,x,z,look)
		local a=self.arena.actors[id]
		a.model:PivotTo(frame(x,3,z,look))
		a.motion.position=a.root.Position
		a.furthestSafe,a.safeFrame=a.root.Position,a.model:GetPivot()
	end
	function env:awarded(id,stage)
		for _,grant in ipairs(self.awards) do if grant.id==id and grant.stage==stage then return grant end end
	end
	for i=1,num or 0 do env:add(i) end
	return env
end

return H
