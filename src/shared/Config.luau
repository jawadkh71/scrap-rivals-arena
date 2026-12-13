local Config = {}

Config.Match = {heat = 90, countdown = 3, pit = 15, results = 8, respawn = 3, protection = 1.25, assistAngle = 7, credit = 8}
Config.PowerBudget = 10
Config.Parts = {
	Standard = {name="Standard", category="chassis", power=2, price=0, hp=100, speed=16, note="Balanced frame. No specialist bonus."},
	Bulwark = {name="Bulwark", category="chassis", power=4, price=180, hp=140, speed=13, note="Heavy armor trades pursuit speed for staying power."},
	Skimmer = {name="Skimmer", category="chassis", power=3, price=240, hp=82, speed=20, note="Fast flanker with a lighter hull."},
	Piston = {name="Piston", category="weapon", power=3, price=0, damage=32, windup=0.22, recovery=0.78, range=8, angle=28, note="Quick jab. Step sideways to evade its narrow arc."},
	Rivet = {name="Rivet Gun", category="weapon", power=3, price=0, damage=20, windup=0.18, recovery=0.72, range=52, angle=0, projectileSpeed=54, note="Fast straight rivet. Lead a moving rival."},
	Cleaver = {name="Cleaver", category="weapon", power=5, price=60, damage=44, windup=0.52, recovery=1.12, range=8.5, angle=62, note="Broad sweep. A miss leaves a long opening."},
	Cannon = {name="Cannon", category="weapon", power=5, price=300, damage=55, windup=0.48, recovery=1.65, range=62, angle=0, projectileSpeed=38, note="Heavy direct hit. Its slow shell is easy to sidestep."},
	Guard = {name="Guard Pulse", category="utility", power=2, price=0, cooldown=7, duration=1.4, reduction=0.62, note="Absorbs part of incoming damage during the pulse."},
	Boost = {name="Boost", category="utility", power=3, price=180, cooldown=6, duration=0.85, bonusSpeed=13, note="Burst of movement. The hull stays vulnerable."},
	Patch = {name="Patch Kit", category="utility", power=3, price=300, cooldown=9, duration=1.7, heal=24, note="Delayed repair. Any incoming damage interrupts it."},
}
Config.Order = {chassis={"Standard","Bulwark","Skimmer"},weapon={"Piston","Rivet","Cleaver","Cannon"},utility={"Guard","Boost","Patch","None"}}
Config.FinishOrder = {"Porcelain","Oxide","Cobalt","Brass","Carbon","Enamel"}

function Config.power(build)
	local n = 0
	for _, key in ipairs({"chassis","weapon","utility"}) do
		local item = Config.Parts[build[key]]
		if item then n += item.power end
	end
	return n
end

function Config.validateBuild(build, owned, finishPack)
	if type(build) ~= "table" or type(owned) ~= "table" then return false,"Choose a complete build." end
	for _, key in ipairs({"chassis","weapon","utility"}) do
		local id = build[key]
		if key ~= "utility" or id ~= "None" then
			local part = Config.Parts[id]
			if not part or part.category ~= key then return false,"Choose a valid "..key.."." end
			if not owned[id] then return false,part.name.." is locked." end
		end
	end
	if not table.find(Config.FinishOrder,build.finish) then return false,"Choose a valid finish." end
	if build.finish ~= "Porcelain" and build.finish ~= "Oxide" and not finishPack then return false,"This finish requires the Finish Pack." end
	local used = Config.power(build)
	if used > Config.PowerBudget then return false,("Uses %d/10 power. Fit a lighter part or remove the utility."):format(used) end
	return true, ("%d/10 power"):format(used)
end

function Config.spec(id)
	local p = Config.Parts[id]
	if not p then return "Empty socket • 0 power" end
	if p.category == "chassis" then return ("%d HP  •  %d studs/s"):format(p.hp,p.speed) end
	if p.category == "weapon" then
		local reach = p.projectileSpeed and ("%d studs/s"):format(p.projectileSpeed) or ("%d° arc"):format(p.angle*2)
		return ("%d damage  •  %g studs  •  %s\n%gs windup  /  %gs recovery"):format(p.damage,p.range,reach,p.windup,p.recovery)
	end
	local benefit = id=="Guard" and ("−%d%% damage"):format(math.round(p.reduction*100)) or id=="Boost" and ("+%d studs/s"):format(p.bonusSpeed) or ("+%d HP"):format(p.heal)
	return ("%s  •  %gs window  /  %gs cooldown"):format(benefit,p.duration,p.cooldown)
end

return Config
