local H = require("./arena_harness")
local Rules = require("../src/server/Simulation/Rules")
local Motion = require("../src/server/Simulation/Motion")
local V = H.V
local passed=0
local function test(name,fn)
	local ok,err=pcall(fn)
	if not ok then error(name.." — "..tostring(err),0) end
	passed+=1
	print("PASS",name)
end
local function duel()
	local e=H.new(2)
	e:start()
	e:place(1,-3,0,1)
	e:place(2,3,0,-1)
	return e
end
local function row(id,kos)
	return {id=id,kos=kos,points=0,inHeat=true,connected=true,entered=true}
end

test("Shared heat ranks skip places; zero knockouts earn zero",function()
	local r={row(1,4),row(2,4),row(3,1),row(4,0)}
	Rules.placeHeat(r)
	assert(r[1].points==3 and r[2].points==3 and r[3].points==1 and r[4].points==0)
	local empty={row(1,0),row(2,0)}
	Rules.placeHeat(empty)
	assert(empty[1].points==0 and empty[2].points==0)
end)

test("Cup draw only includes connected participants who entered",function()
	local r={row(1,0),row(2,0),row(3,0),row(4,0)}
	r[1].points,r[2].points,r[3].points,r[4].points=3,3,10,10
	r[3].connected=false
	r[4].entered=false
	local top=Rules.winners(r)
	assert(#top==2 and top[1].id==1 and top[2].id==2)
end)

test("Same-time protected attack ends shield before windup; cooldown gates repeats",function()
	local e=duel()
	e:attack(1)
	e:attack(2,"Weapon",V(-1,0,0))
	e:step()
	assert(e.arena.actors[1].protectedUntil==0)
	assert(e.arena.actors[2].protectedUntil==0)
	e:attack(1)
	e:step(0.22)
	assert(e.arena.actors[1].hp==68 and e.arena.actors[2].hp==68)
	assert(#e.arena.combat.pending==0)
end)

test("Protected target and wall obstruct melee; missing commits recovery",function()
	local e=duel()
	e:attack(1)
	e:step(0.4)
	assert(e.arena.actors[2].hp==100)
	e:step(1)
	e.wall=0
	e:attack(1)
	e:step(0.4)
	assert(e.arena.actors[2].hp==100)
	assert(e.arena.actors[1].weaponReady>e.now)
end)

test("Swept rivet and cannon stop at first opponent or cover",function()
	for _,item in ipairs({"Rivet","Cannon"}) do
		local e=duel()
		local first=e.arena.actors[1]
		first.build.weapon=item
		e:step(1.3)
		e:attack(1)
		e:step(1)
		assert(e.arena.actors[2].hp==100-e.arena.config.Parts[item].damage)
		e:step(3)
		e.wall=0
		e:attack(1)
		e:step(1)
		assert(e.arena.actors[2].hp==100-e.arena.config.Parts[item].damage)
	end
end)

test("Protected body does not stop a projectile reaching an exposed opponent",function()
	local e=H.new(3)
	e:start()
	e:place(1,-12,0,1)
	e:place(2,-4,0,-1)
	e:place(3,6,0,-1)
	e.arena.actors[1].build.weapon="Rivet"
	e.arena.actors[3].protectedUntil=0
	e:attack(1)
	e:step(1)
	assert(e.arena.actors[2].hp==100 and e.arena.actors[3].hp==80)
end)

test("Guard reduces damage, Patch interrupts or heals, Boost changes physical motion",function()
	local e=duel()
	e:step(1.3)
	e:attack(2,"Utility",V(-1,0,0))
	e:attack(1)
	e:step(0.3)
	local target=e.arena.actors[2]
	assert(target.hp==88)
	target.build.utility="Patch"
	e:step(7.5)
	e:attack(2,"Utility",V(-1,0,0))
	e:attack(1)
	e:step(2)
	assert(target.hp==56 and target.patchAt==nil)
	e:step(8)
	e:attack(2,"Utility",V(-1,0,0))
	e:step(2)
	assert(target.hp==80)
	e.arena.actors[1].build.utility="Boost"
	e:attack(1,"Utility")
	e:step()
	assert(e.arena.actors[1].root.AssemblyLinearVelocity.X>16)
end)

test("Cleaver broad arc hits each victim once; narrow Piston misses lateral rival",function()
	local e=duel()
	e:place(1,0,0,1)
	e:place(2,4,5,-1)
	e:step(1.3)
	e:attack(1)
	e:step(0.6)
	assert(e.arena.actors[2].hp==100)
	e:step(1)
	e.arena.actors[1].build.weapon="Cleaver"
	e:attack(1)
	e:step(1)
	assert(e.arena.actors[2].hp==56)
end)

test("Damage attribution resolves only once across death/reset/leave; same-tick forfeit once",function()
	local e=duel()
	e:step(1.3)
	e:attack(1)
	e:attack(2,"Weapon",V(-1,0,0))
	e:step(0.4)
	e.arena.rows[1].totalActive=20
	local life=e.arena.actors[2].life
	e.arena:queue("death",e.players[2],life)
	e.arena:leave(e.players[2])
	e:step()
	assert(e.arena.rows[1].kos==1 and e.arena.phase=="Results")
	assert(e:awarded(1,4).stats.forfeits==1 and e:awarded(1,4).amount==0 and #e.awards==2)
	assert(e:awarded(1,1).stats.knockouts==1 and not e:awarded(1,1).stats.heats and e:awarded(1,1).amount==0)
end)

test("Simultaneous credited exits yield No Contest and both frozen rows",function()
	local e=duel()
	e:step(1.3)
	e:attack(1)
	e:attack(2,"Weapon",V(-1,0,0))
	e:step(0.4)
	e.arena:leave(e.players[2])
	e.arena:leave(e.players[1])
	e:step()
	assert(e.arena.result=="No Contest" and #e.awards==2)
	assert(e.arena.rows[1].kos==1 and e.arena.rows[2].kos==1)
	for id=1,2 do
		local g=e:awarded(id,1)
		assert(g.amount==0 and g.stats.knockouts==1 and not g.stats.heats and not g.stats.wins)
	end
end)

test("Late and stale snapshots, oversized/spammed/NaN packets produce no strikes",function()
	local e=duel()
	assert(not e:attack(1,"Bad"))
	assert(not e:attack(1,"Weapon",V(0/0,0,0)))
	assert(not e:attack(1,nil,nil,{extra=string.rep("x",10000)}))
	assert(not e:attack(1,nil,nil,{cup=string.rep("x",81)}))
	e:attack(1,nil,nil,{cup="previous"})
	e:attack(1,nil,nil,{life=0})
	e:attack(1,nil,nil,{heat=2})
	e:step()
	assert(e.arena.actors[1].seq==0)
	local accepted=0
	for i=1,100 do if e:attack(1,nil,nil,{seq=i}) then accepted+=1 end end
	assert(accepted<=3)
	e:step()
	assert(#e.arena.combat.pending<=1)
end)

test("Respawn preserves utility recovery, resets health and rejects previous life",function()
	local e=duel()
	e:step(1.3)
	e:attack(2,"Utility",V(-1,0,0))
	e:step()
	local target=e.arena.actors[2]
	local oldLife,ready=target.life,target.utilityReady
	e.arena:queue("death",e.players[2],oldLife)
	e:step(3.1)
	assert(target.alive and target.life~=oldLife and target.hp==target.maxHp and target.utilityReady==ready)
	e:attack(2,nil,nil,{life=oldLife})
	e.arena:queue("death",e.players[2],oldLife)
	e:step()
	assert(target.alive and target.seq==0)
end)

test("Impossible movement is corrected before attacks; bounded budget rejects gradual speed excess",function()
	local e=duel()
	e:step(1.3)
	local a=e.arena.actors[1]
	local old=a.root.Position
	a.root.Position=V(39,3,0)
	e:attack(1)
	e:step(0.03)
	assert(a.root.Position.X==old.X and #e.arena.combat.pending==0 and a.motion.rejected==1)
	local m=Motion.start(V(0,3,0),0)
	local saw=false
	for i=1,100 do
		local ok=Motion.sample(m,V(0.8*i,3,0),i/30,16,true,false,true)
		if not ok then saw=true break end
	end
	assert(saw)
end)

test("Aim assistance respects forward facing, narrow cone, range and cover",function()
	local e=duel()
	e:step(1.3)
	local a=e.arena.actors[1]
	local delta=V(1,0,0.06).Unit
	local spec=e.arena.config.Parts.Rivet
	assert(e.arena.combat:aim(a,delta,spec,e.now).Z==0)
	e.wall=0
	assert(e.arena.combat:aim(a,delta,spec,e.now)==delta)
	e.wall=nil
	e:place(1,-3,0,-1)
	assert(e.arena.combat:aim(a,delta,spec,e.now)==delta)
	e:place(1,-3,0,1)
	e:place(2,80,0)
	assert(e.arena.combat:aim(a,delta,spec,e.now)==delta)
end)

test("At-deadline attacks/resets and post-deadline projectile impacts cannot score",function()
	local e=duel()
	local a,b=e.arena.actors[1],e.arena.actors[2]
	a.build.weapon="Cannon"
	e:step(89.7)
	e:attack(1)
	e:step(0.1)
	e.now=e.arena.deadline
	b.credit.attacker,b.credit.hitAt=1,e.now-1
	e.arena:queue("death",e.players[2],b.life)
	e:attack(1)
	e:step()
	assert(e.arena.phase=="Pit" and e.arena.rows[1].kos==0 and e:awarded(1,1).amount==0)
	assert(#e.arena.combat.pending==0 and #e.arena.combat.shots==0)
end)

test("Six participants complete three full heats, deduped stage submissions and automatic rematch",function()
	local e=H.new(6)
	e:start()
	for heat=1,3 do
		e:untilTime(e.arena.deadline,0.2)
		if heat<3 then
			assert(e.arena.phase=="Pit")
			e:step(15)
			e:step(3)
			assert(e.arena.phase=="Heat")
		end
	end
	assert(e.arena.phase=="Results" and #e.awards==24)
	for i=1,6 do
		assert(e:awarded(i,4).stats.draws==1 and e:awarded(i,4).amount==0)
	end
	e:step(8)
	assert(e.arena.phase=="Countdown" and e.cups==2 and #e.awards==24)
end)

test("Personal reward thresholds, knockout cap, completed heats and interrupted heat",function()
	assert(Rules.heatPay(19.99,true,3)==0 and Rules.heatPay(90,false,3)==0)
	assert(Rules.heatPay(90,true,9)==36 and Rules.heatPay(20,true,0)==6)
	assert(Rules.finishPay(2,90)==15 and Rules.finishPay(1,100)==0 and Rules.finishPay(3,89.9)==0)
	local e=duel()
	e:step(1.3)
	e:attack(1)
	e:step(0.3)
	for i=1,160 do
		local a=e.arena.actors[1]
		local shift=if math.floor((i-1)/10)%2==0 then 0.18 else -0.18
		a.root.Position=a.root.Position+V(0,0,shift)
		e:step(0.2)
	end
	assert(e.arena.rows[1].active>=30 and e.arena.rows[2].active==0)
	e:untilTime(e.arena.deadline,0.25)
	assert(e:awarded(1,1).amount>=10 and e:awarded(2,1).amount==0)
	e:step(15) e:step(3)
	e.arena:leave(e.players[2])
	e:step()
	assert(e:awarded(2,2)==nil and e:awarded(1,2)==nil and e:awarded(1,1)~=nil)
end)

test("Late join, pit entry, frozen leaver score, rejoin and final-heat waiting",function()
	local e=H.new(3)
	e:start()
	e.arena.rows[1].kos=3
	e.arena:leave(e.players[1])
	e:step()
	e:add(1)
	e:add(4)
	e:step()
	assert(e.arena.rows[1].kos==3 and not e.arena.rows[1].admitted and not e.arena.rows[4])
	e:step(90)
	assert(e.arena.rows[1].points==3 and e:awarded(1,1).stats.knockouts==3 and e:awarded(1,1).amount==0 and e.arena.rows[1].admitted)
	local settlements=0
	for _,record in ipairs(e.awards) do if record.id==1 and record.stage==1 then settlements+=1 end end
	assert(settlements==1)
	e:step(15) e:step(3)
	assert(e.arena.rows[4].entered and e.arena.rows[4].points==0)
	e:step(90) e:step(15) e:step(3)
	e:add(5)
	e:step()
	e:step(90)
	assert(not e.arena.rows[5] and not e:awarded(5,4))
end)

test("Practice uses real combat, pays nothing, enters Cup only on countdown, locks build",function()
	local e=H.new(1)
	e:step()
	e.builds[1]={chassis="Bulwark",weapon="Rivet",utility="Guard",finish="Oxide"}
	e.arena:practice(e.players[1],true)
	e:step()
	local a=e.arena.actors[1]
	assert(a.mode=="practice" and a.hp==140)
	e:attack(1)
	e:step(1)
	assert(a.target.hp==80 and #e.awards==0)
	e:add(2) e:step() e:step(8)
	assert(e.arena.phase=="Countdown" and not e.arena:canEdit(e.players[1]) and not a.target)
	e.builds[1]={chassis="Skimmer",weapon="Cannon",utility="None",finish="Porcelain"}
	e.arena:refresh(e.players[1])
	e:step(3)
	assert(a.build.chassis=="Bulwark" and a.hp==140)
	e:step(90)
	local sameLife=a.life
	e.arena:refresh(e.players[1])
	e:step()
	assert(a.build.chassis=="Skimmer" and a.hp==82 and e.arena:canEdit(e.players[1]) and a.life==sameLife)
end)

test("Sub-frame pre-deadline impact counts; a deadline departure cannot win",function()
	local e=duel()
	local deadline=e.arena.deadline
	local b=e.arena.actors[2]
	b.hp=10
	e.now=deadline-e.arena.config.Parts.Piston.windup-0.000001
	e:attack(1)
	e.now=deadline
	e:step()
	assert(e.arena.phase=="Pit" and e.arena.rows[1].kos==1 and e.arena.rows[1].points==3)
	e:step(15) e:step(3) e:step(90) e:step(15) e:step(3)
	e.now=e.arena.deadline
	e.arena:leave(e.players[1])
	e:step()
	assert(e.arena.result=="No Contest" and e:awarded(1,4)==nil)
end)

test("Expired reset credit and insufficient personal forfeit qualification",function()
	local e=duel()
	e:step(1.3)
	e:attack(1)
	e:attack(2,"Weapon",V(-1,0,0))
	e:step(0.4)
	e:step(8.1)
	e.arena:queue("death",e.players[2],e.arena.actors[2].life)
	e:step()
	assert(e.arena.rows[1].kos==0)
	local r=e.arena.rows[1]
	r.koInvolved,r.totalActive=true,19.99
	e.arena:leave(e.players[2])
	e:step()
	assert(e.arena.result=="No Contest" and #e.awards==0)
end)

test("Respawn prefers greater separation and avoids recent local damage",function()
	local e=duel()
	local a=e.arena.actors[1]
	e:place(2,2,0,-1)
	local best=e.arena:chooseSpawn(a,e.now)
	assert((best.Position-e.arena.actors[2].motion.position).Magnitude>10)
	table.insert(e.arena.danger,{t=e.now,position=best.Position})
	assert(e.arena:chooseSpawn(a,e.now)~=best)
end)

test("Full active Cup, legitimate winner, all stages and exact Scrap amounts",function()
	local e=duel()
	for round=1,3 do
		for i=1,2 do
			local r=e.arena.rows[i]
			r.active,r.interacted,r.totalActive=90,true,round*90
		end
		e.arena.rows[1].kos=1
		e:step(90)
		assert(e:awarded(1,round).amount==32 and e:awarded(2,round).amount==30)
		if round<3 then e:step(15) e:step(3) end
	end
	assert(e:awarded(1,4).stats.wins==1 and e:awarded(2,4).stats.wins==0)
	assert(e:awarded(1,4).amount==15 and e:awarded(2,4).amount==15)
	assert(e.arena:snapshot(e.players[1]).earned==111)
end)

test("Exact deadline exit preserves recorded KOs once while other contestants settle their completed heat",function()
	local e=H.new(3)
	e:start()
	local r=e.arena.rows[1]
	r.kos,r.totalKos,r.interacted,r.active=2,2,true,70
	e.arena.rows[2].kos,e.arena.rows[2].interacted,e.arena.rows[2].active=1,true,42
	e.now=e.arena.deadline
	e.arena:leave(e.players[1])
	e.arena:leave(e.players[1])
	e:step()
	assert(e.arena.phase=="Pit")
	local departing=e:awarded(1,1)
	assert(departing.amount==0 and departing.stats.knockouts==2 and not departing.stats.heats and not departing.stats.bestHeat)
	assert(e:awarded(2,1).amount==16 and e:awarded(2,1).stats.heats==1)
	assert(e.arena.rows[1].points==3 and not e.arena.rows[1].connected)
	e:add(1)
	e:step()
	assert(e.arena.rows[1].totalKos==2 and #e.awards==3)
end)

test("Two swept contacts at the same simulation limit both apply before later input",function()
	local e=duel()
	local a,b=e.arena.actors[1],e.arena.actors[2]
	a.protectedUntil,b.protectedUntil=0,0
	local function shot(actor,dir,id)
		return {actor=actor,life=actor.life,serial=id,item="Rivet",origin=actor.motion.position,
			aim=dir,distance=0,launch=0,speed=1,range=16,damage=20}
	end
	e.arena.combat.shots={shot(a,V(1,0,0),1),shot(b,V(-1,0,0),2)}
	local contact=Rules.firstContact(a.motion.position,V(1,0,0),16,b.motion.position,2.1)
	e.arena.combat:advance(contact)
	assert(a.hp==80 and b.hp==80 and #e.arena.combat.shots==0)
end)

print(("Arena scenarios passed: %d"):format(passed))
