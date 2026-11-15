-- Better Gas Station in-game test (pzt TEST_FILES only, not shipped). One client, every scenario.
-- BGSTest.start() runs the scenarios as coroutines on one top-level OnTick; BGSTest.poll() re-queues
-- itself until done. Results: "[BGSTest] PASS/FAIL"; failures also "[PZTest] FAIL". No error().

BGSTest = BGSTest or {}
local T = BGSTest
local M = function() return BetterGasStation end

local function log(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
	print("[BGSTest] " .. table.concat(parts, " "))
end

T.pass, T.fail = 0, 0
local function check(ok, label, extra)
	if ok then T.pass = T.pass + 1 else T.fail = T.fail + 1 end
	log(ok and "PASS" or "FAIL", T.scenario or "", label, extra ~= nil and tostring(extra) or "")
	if not ok and PZTest and PZTest.fail then PZTest.fail("BGSTest " .. tostring(T.scenario) .. " " .. label .. " " .. tostring(extra or "")) end
	return ok
end

local function p() return getPlayer() end
local function inv() return p():getInventory() end
local function queue() return ISTimedActionQueue.getTimedActionQueue(p()).queue end
local function yield() coroutine.yield() end
local function waitTicks(n) for _ = 1, n do yield() end end
local function waitUntil(fn, ticks, label)
	for _ = 1, ticks do
		local ok, res = pcall(fn)
		if ok and res then return true end
		yield()
	end
	if label then log("timeout:", label, ticks) end
	return false
end
local function waitQueue(ticks, label)
	local quiet = 0
	return waitUntil(function()
		if #queue() == 0 then quiet = quiet + 1 else quiet = 0 end
		return quiet > 20
	end, ticks, label)
end

-- protected test character, re-set every frame by the driver (no ghost mode: it zeroes the
-- carry capacity, which the fill amounts depend on)
local function protect()
	local pl = p()
	if not pl then return end
	pl:setGodMod(true)
	pl:setInvisible(true)
	pl:setZombiesDontAttack(true)
end
local function unprotect()
	local pl = p()
	pl:setGodMod(false); pl:setInvisible(false); pl:setZombiesDontAttack(false)
end
local function clearZombies()
	local list = getCell():getZombieList()
	for i = list:size() - 1, 0, -1 do
		local z = list:get(i)
		if z and z:DistTo(p()) < 80 then z:removeFromSquare(); z:removeFromWorld() end
	end
end

local function setOpt(name, value)
	local o = getSandboxOptions():getOptionByName(name)
	if not o then log("no sandbox option", name); return end
	o:setValue(value)
	getSandboxOptions():toLua()
end
local function setRange(r)
	SandboxVars.BetterGasStation = SandboxVars.BetterGasStation or {}
	SandboxVars.BetterGasStation.PumpRange = r
end

------------------------------------------------------------------ world

local PUMP_SPRITE = "location_shop_gas2go_01_12"
T.pumps = T.pumps or {}

local function removePumps()
	for _, o in ipairs(T.pumps) do
		local sq = o:getSquare()
		if sq then pcall(function() sq:transmitRemoveItemFromSquare(o) end) end
	end
	T.pumps = {}
end

local function addPump(x, y, units)
	local sq = getCell():getGridSquare(x, y, 0)
	if not sq then log("no square for pump", x, y); return nil end
	local o = IsoObject.new(getCell(), sq, PUMP_SPRITE)
	sq:AddTileObject(o)
	o:setPipedFuelAmount(units + 1)
	o:setPipedFuelAmount(units)
	T.pumps[#T.pumps + 1] = o
	return o
end

local function tankCenter()
	local part = T.vehicle:getPartById("GasTank")
	local c = T.vehicle:getAreaCenter(part:getArea())
	return math.floor(c:getX()), math.floor(c:getY())
end

-- power on/off through the sandbox grid shut-off (hasGridPower = SandboxOptions.doesPowerGridExist)
local function setPower(on)
	setOpt("ElecShutModifier", on and 2147483647 or -1)
	setOpt("AllowExteriorGenerator", false)
end

local function pumpMenu(pump)
	local ctx = ISContextMenu.get(0, 100, 100)
	M().onFillWorldObjectContextMenu(0, ctx, { pump }, false)
	local info, fill
	for _, o in ipairs(ctx.options) do
		if o.param1 == M().onFillCans then fill = o end
		if o.name and string.find(o.name, (M().txt("PumpInfo", "")), 1, true) then info = o end
		if T.verbose then log("pump menu option", o.name, o.onSelect, o.param1) end
	end
	ctx:setVisible(false)
	return info, fill, ctx
end

local function partMenu()
	local ctx = ISContextMenu.get(0, 100, 100)
	ISVehicleMenu.FillPartMenu(0, ctx, nil, T.vehicle)
	local refuel, grey
	local base = getText("ContextMenu_VehicleRefuelFromPump")
	for _, o in ipairs(ctx.options) do
		if o.onSelect == ISVehiclePartMenu.onPumpGasoline then refuel = o
		elseif o.name and string.sub(o.name, 1, #base) == base then grey = o end
	end
	ctx:setVisible(false)
	return refuel, grey
end

local function fakeSlice()
	local s = { slices = {} }
	s.addSlice = ISRadialMenu.addSlice
	s.setSliceText = ISRadialMenu.setSliceText
	ISVehicleMenu.FillPartMenu(0, nil, s, T.vehicle)
	local refuel, grey
	local base = getText("ContextMenu_VehicleRefuelFromPump")
	for _, sl in ipairs(s.slices) do
		if sl.command[1] == ISVehiclePartMenu.onPumpGasoline then refuel = sl
		elseif sl.text and string.sub(sl.text, 1, #base) == base then grey = sl end
	end
	return refuel, grey
end

local function gasPart() return T.vehicle:getPartById("GasTank") end
local function setTank(l)
	gasPart():setContainerContentAmount(l)
end

------------------------------------------------------------------ scenarios

local function setup()
	protect(); clearZombies()
	p():setTimedActionInstantCheat(false)
	inv():clear()
	check(M() ~= nil and ISVehiclePartMenu.getNearbyFuelPump ~= M().vanillaGetNearbyFuelPump and M().vanillaGetNearbyFuelPump ~= nil, "installed (lookup replaced)")
	setOpt("FuelStationGasInfinite", false)
	setPower(true)
	local px, py = math.floor(p():getX()), math.floor(p():getY())
	log("player at", px, py, "outside", tostring(p():getCurrentSquare() and p():getCurrentSquare():isOutside()))
	local sq = getCell():getGridSquare(px + 4, py, 0)
	T.vehicle = addVehicleDebug("Base.CarNormal", IsoDirections.E, nil, sq)
	waitTicks(30)
	if not check(T.vehicle ~= nil and gasPart() ~= nil, "test car with gas tank") then return false end
	local cx, cy = tankCenter()
	T.cx, T.cy = cx, cy
	log("tank center", cx, cy, "capacity", gasPart():getContainerCapacity())
	-- power check result on the pump's ground
	local probe = getCell():getGridSquare(cx, cy, 0)
	log("grid power on", tostring(probe:hasGridPower()))
	check(probe:hasGridPower(), "grid power can be switched on")
	setPower(false)
	check(not probe:hasGridPower(), "grid power can be switched off")
	setPower(true)
	return true
end

-- feature 1: range, nearest pump with fuel, vanilla misses 3 tiles
local function range()
	removePumps(); setRange(4)
	local cx, cy = T.cx, T.cy
	local a = addPump(cx, cy + 3, 100)
	check(T.vehicle and M().vanillaGetNearbyFuelPump(T.vehicle) == nil, "vanilla misses pump at 3 tiles")
	check(ISVehiclePartMenu.getNearbyFuelPump(T.vehicle) == a, "found at 3 tiles (range 4)")
	setRange(2)
	local s = M().scan(T.vehicle)
	check(s.best == nil and s.farDist == 3, "range 2: not found, far distance 3", tostring(s.farDist))
	setRange(4)
	-- nearest with fuel: empty one at 2, full ones at 3 and 4
	local e = addPump(cx + 2, cy, 0)
	local b = addPump(cx - 4, cy, 50)
	check(ISVehiclePartMenu.getNearbyFuelPump(T.vehicle) == a, "empty nearer pump skipped, nearest with fuel picked")
	removePumps()
	b = addPump(cx - 4, cy, 50)
	check(ISVehiclePartMenu.getNearbyFuelPump(T.vehicle) == b, "pump at 4 tiles found")
	removePumps()
end

-- features 2 and 3: labels and reasons, context menu and radial
local function menus()
	removePumps(); setRange(4); setPower(true)
	local cx, cy = T.cx, T.cy
	local cap = gasPart():getContainerCapacity()
	setTank(cap - 10)
	local pump = addPump(cx, cy + 3, 200)
	local refuel, grey = partMenu()
	check(refuel ~= nil and grey == nil, "refuel option shown", refuel and refuel.name)
	local want = M().txt("RefuelLabel", getText("ContextMenu_VehicleRefuelFromPump"), 10, cap - 10, cap, "200 L")
	check(refuel and refuel.name == want, "label with amounts", refuel and refuel.name)
	local rs = fakeSlice()
	check(rs ~= nil and rs.text == want, "radial label with amounts", rs and rs.text)

	-- pump short of fuel: +amount = units * 1.25
	pump:setPipedFuelAmount(4)
	refuel = partMenu()
	check(refuel and string.find(refuel.name, "+5 L", 1, true) ~= nil, "pump-limited amount (4 units = 5 L)", refuel and refuel.name)
	pump:setPipedFuelAmount(200)

	local function reason(label, key, ...)
		local r, g = partMenu()
		local want2 = M().txt("Unavailable", getText("ContextMenu_VehicleRefuelFromPump"), M().txt(key, ...))
		check(r == nil and g ~= nil and g.notAvailable and g.name == want2, label, g and g.name)
		local _, gs = fakeSlice()
		check(gs ~= nil and gs.text == want2 and gs.command[1] == nil, label .. " (radial)", gs and gs.text)
	end

	setTank(cap)
	reason("tank full", "ReasonTankFull", cap, cap)
	setTank(cap - 10)
	setPower(false)
	reason("no power", "ReasonNoPower")
	setPower(true)
	pump:setPipedFuelAmount(0)
	reason("pump empty", "ReasonEmpty")
	removePumps()
	addPump(cx, cy + 7, 200)
	reason("too far", "ReasonTooFar", 7, 4)
	removePumps()
	addPump(cx, cy + 15, 200)
	local r3, g3 = partMenu()
	check(r3 == nil and g3 == nil, "no pump near: nothing added")
	removePumps()
end

local function makeCan(free)
	local can = inv():AddItem("Base.PetrolCan")
	local fc = can:getFluidContainer()
	fc:Empty()
	if free and free < fc:getCapacity() then fc:addFluid(Fluid.Petrol, fc:getCapacity() - free) end
	return can
end

-- features 2 and 4: pump right-click info and fill all cans
local function pumpCans()
	removePumps(); setPower(true)
	inv():clear()
	local px, py = math.floor(p():getX()), math.floor(p():getY())
	local pump = addPump(px - 2, py - 2, 123)
	local info, fill = pumpMenu(pump)
	check(info and info.name == M().txt("PumpInfo", "123 L"), "pump info line", info and info.name)
	check(fill == nil, "no fill option without cans")

	local c1 = makeCan(nil)
	local cap = c1:getFluidContainer():getCapacity()
	local c2 = makeCan(nil)
	local c3 = makeCan(2)          -- holds petrol, 2 L free
	local bottle = inv():AddItem("Base.WaterBottle")
	if bottle:getFluidContainer() then bottle:getFluidContainer():Empty() end
	log("can capacity", cap)
	info, fill = pumpMenu(pump)
	check(fill ~= nil and fill.name == M().txt("FillCans", 3), "fill option counts 3 petrol cans, not the bottle", fill and fill.name)
	check(#M().fillableCans(p()) == 3, "fillable list = 3")

	-- the pump has less than the cans need: 2 + cap + (5) ; last can capped
	local units = 2 + cap + 5
	pump:setPipedFuelAmount(units)
	local plan, total = M().planFill(pump, M().fillableCans(p()), p())
	check(#plan == 3 and total == units, "plan stops at the pump amount", #plan .. " " .. total)
	if fill then
		M().onFillCans(p(), pump)
		waitQueue(4000, "fill cans")
	end
	local got = c1:getFluidContainer():getAmount() + c2:getFluidContainer():getAmount() + c3:getFluidContainer():getAmount()
	local expected = (cap - 2) + units
	check(math.abs(got - expected) < 0.5, "cans got exactly what the pump had", got .. " vs " .. expected)
	check(pump:getPipedFuelAmount() == 0, "pump at 0", pump:getPipedFuelAmount())
	check(bottle:getFluidContainer() == nil or bottle:getFluidContainer():isEmpty(), "water bottle untouched")

	-- no power: info only
	pump:setPipedFuelAmount(50)
	inv():clear(); makeCan(nil)
	setPower(false)
	info, fill = pumpMenu(pump)
	check(info ~= nil and fill == nil, "no power: info, no fill option")
	setPower(true)
	-- infinite
	setOpt("FuelStationGasInfinite", true)
	info = pumpMenu(pump)
	check(info and info.name == M().txt("PumpInfo", M().txt("Unlimited")), "infinite shown", info and info.name)
	setOpt("FuelStationGasInfinite", false)
	inv():clear()
	removePumps()
end

-- the real vanilla refuel through our pump choice, 3 tiles away
local function refuel()
	removePumps(); setRange(4); setPower(true)
	local cx, cy = T.cx, T.cy
	local cap = gasPart():getContainerCapacity()
	setTank(cap - 5)
	local pump = addPump(cx, cy + 3, 40)
	ISVehiclePartMenu.onPumpGasoline(p(), gasPart())
	waitQueue(3000, "refuel")
	check(math.abs(gasPart():getContainerContentAmount() - cap) < 0.5, "tank filled", gasPart():getContainerContentAmount() .. "/" .. cap)
	check(pump:getPipedFuelAmount() == 36, "pump down by 5 L / 1.25 = 4 units", pump:getPipedFuelAmount())
	removePumps()
end

local function cleanup()
	removePumps()
	if T.vehicle then pcall(function() T.vehicle:permanentlyRemove() end) end
	T.vehicle = nil
	setRange(4)
	inv():clear()
	unprotect()
end

local SCENARIOS = {
	{ "setup", function() if not setup() then T.abort = true end end },
	{ "range", range },
	{ "menus", menus },
	{ "pumpCans", pumpCans },
	{ "refuel", refuel },
	{ "cleanup", cleanup },
}

T.done = true
local function onTick()
	local r = T.run
	if not r or r.finished then return end
	if r.idx < #SCENARIOS then protect() end
	if not r.co then
		r.idx = r.idx + 1
		local sc = SCENARIOS[r.idx]
		if T.abort and sc and sc[1] ~= "cleanup" then r.idx = #SCENARIOS; sc = SCENARIOS[r.idx] end
		-- start("a,b"): only those scenarios (setup and cleanup always run)
		while sc and r.only and sc[1] ~= "setup" and sc[1] ~= "cleanup" and not string.find("," .. r.only .. ",", "," .. sc[1] .. ",", 1, true) do
			r.idx = r.idx + 1; sc = SCENARIOS[r.idx]
		end
		if not sc then
			T.scenario = "summary"
			log("SUMMARY pass=" .. T.pass .. " fail=" .. T.fail)
			r.finished = true
			return
		end
		T.scenario = sc[1]
		log("scenario", sc[1])
		r.co = coroutine.create(sc[2])
	end
	local ok, err = coroutine.resume(r.co)
	if not ok then check(false, "scenario error", err) end
	if not ok or coroutine.status(r.co) == "dead" then r.co = nil end
end
Events.OnTick.Add(onTick)

function T.start(only)
	T.pass, T.fail, T.abort = 0, 0, false
	T.run = { idx = 0, startedAt = getTimestamp(), only = only }
	log("started")
end

function T.poll()
	local r = T.run
	if not r then return end
	if r.finished then
		log("done pass=" .. T.pass .. " fail=" .. T.fail)
		return
	end
	if getTimestamp() - r.startedAt > 900 then
		check(false, "overall timeout")
		r.finished = true
		return
	end
	log("running", T.scenario, "pass=" .. T.pass, "fail=" .. T.fail)
	PZTest.step("wait 60")
	PZTest.step("lua BGSTest.poll()")
end

-- debug helper: what the pump menu adds for one empty can
function T.dbg()
	local B = BetterGasStation
	local pl = getPlayer()
	local inv = pl:getInventory()
	inv:clear()
	local c = inv:AddItem("Base.PetrolCan"); c:getFluidContainer():Empty()
	local o = addPump(math.floor(pl:getX()) - 2, math.floor(pl:getY()) - 2, 50)
	local ctx = ISContextMenu.get(0, 100, 100)
	local ok, err = pcall(B.onFillWorldObjectContextMenu, 0, ctx, { o }, false)
	log("dbg pcall", ok, err, "power", B.hasPower(o), "cans", #B.fillableCans(pl), "full", pl:hasFullInventory())
	for i, v in ipairs(ctx.options) do log("dbg opt", i, v.name, v.onSelect, v.param1, B.onFillCans) end
	ctx:setVisible(false)
	removePumps(); inv:clear()
end
