-- Offline repeat-Cup exercise. Runs the production simulation against six
-- scripted actors. The adapter measures neither Roblox physics nor replication.
local H = require("./arena_harness")
local e=H.new(6)
local effects, kinds, metrics = 0, {}, {}
local analyticsCount=0
e.arena.deps.track=function() analyticsCount+=1 end
e.arena.deps.emit=function(k)
	effects+=1
	kinds[k]=(kinds[k] or 0)+1
end
local function aliveConnections()
	local n=0
	for _,a in pairs(e.arena.actors) do if a.deathConnection then n+=1 end end
	return n
end
local function heapKiB()
	collectgarbage("collect")
	return gcinfo()
end
local rewards={}
e.arena.deps.grant=function(p,c,stage)
	local key=c.."/"..stage.."/"..p.UserId
	assert(not rewards[key])
	rewards[key]=true
end
local grad={"Piston","Rivet","Cannon","Cleaver","Rivet","Piston"}
for i=1,6 do
	e.builds[i]={chassis=if i==3 then "Skimmer" else "Standard",weapon=grad[i],
		utility=if i==3 then "Guard" elseif i==4 then "Patch" else "Guard",finish="Porcelain"}
end
e:start()
local highShots, highTimers, ticks, cups, samples=0,0,0,0,0
local lastPhase, start=e.arena.phase,os.clock()
local histogram=table.create(2000,0)
local maxMs,totalMs=0,0
while cups<5 do
	ticks+=1
	if e.arena.phase=="Heat" and ticks%5==0 then
		for i=1,6 do
			local a=e.arena.actors[i]
			local rivals=e.arena:opponents(a)
			if a.alive and #rivals>0 then
				local target=rivals[(i+math.floor(ticks/60))%#rivals+1]
				local toward=target.motion.position-a.motion.position
				if toward.Magnitude>0.01 then
					local move=toward.Unit
					if toward.Magnitude>5 then a.root.Position+=move*0.72 end
					e:attack(i,if ticks%65==0 then "Utility" else "Weapon",move)
				end
			end
		end
	end
	local t=os.clock()
	e:step(1/30)
	if ticks%6==0 then
		for _,p in pairs(e.players) do e.arena:snapshot(p) end
		samples+=6
	end
	local ms=(os.clock()-t)*1000
	totalMs+=ms
	maxMs=math.max(maxMs,ms)
	local bin=math.clamp(math.ceil(ms*100),1,#histogram)
	histogram[bin]+=1
	highShots=math.max(highShots,#e.arena.combat.shots)
	highTimers=math.max(highTimers,#e.arena.combat.pending)
	if lastPhase~="Results" and e.arena.phase=="Results" then
		cups+=1
		assert(#e.arena.combat.shots==0 and #e.arena.combat.pending==0)
		assert(aliveConnections()==6)
		table.clear(rewards)
		table.insert(metrics,math.floor(heapKiB()))
	end
	lastPhase=e.arena.phase
end
assert((kinds.KO or 0)>50 and (kinds.Hit or 0)>100)
local accrued,p95=0,0
for i,n in ipairs(histogram) do
	accrued+=n
	if accrued>=ticks*0.95 then p95=i/100 break end
end
print(("Five three-heat Cups | ticks %d | snapshots %d | CPU loop %.3fs | mean step + snapshot %.4f ms | p95 <= %.2f ms | max %.3f ms"):format(ticks,samples,os.clock()-start,totalMs/ticks,p95,maxMs))
print(("FX %d | hits %d | KOs %d | peak simultaneous projectiles %d | peak windup/repair timers %d | end-of-Cup connections 6 | harness-inclusive post-GC KiB %s"):format(effects,kinds.Hit or 0,kinds.KO or 0,highShots,highTimers,table.concat(metrics,", ")))
e.arena:destroy()
assert(aliveConnections()==0 and #e.arena.combat.shots==0 and #e.arena.combat.pending==0)
