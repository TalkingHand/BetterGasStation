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

-- the rest of what single player can show: engine running, a pump that never had power, full bags
local function more()
	removePumps(); setRange(4); setPower(true)
	local cx, cy = T.cx, T.cy
	local cap = gasPart():getContainerCapacity()
	setTank(cap - 10)
	local pump = addPump(cx, cy + 3, 200)
	-- engine running: the real engine if the debug call exists, else only our reason order
	local started = false
	pcall(function() T.vehicle:engineDoRunning() end)
	waitTicks(10)
	started = T.vehicle:isEngineStarted()
	log("engine started by engineDoRunning:", started)
	local want = M().txt("Unavailable", getText("ContextMenu_VehicleRefuelFromPump"), M().txt("ReasonEngine"))
	if started then
		local r, g = partMenu()
		check(r == nil and g ~= nil and g.name == want, "engine running: greyed with reason (real engine)", g and g.name)
		pcall(function() T.vehicle:engineDoShuttingDown() end)
		pcall(function() T.vehicle:shutOff() end)
		waitTicks(10)
		log("engine after shut down:", T.vehicle:isEngineStarted())
	else
		local fake = { isEngineStarted = function() return true end }
		local reason = M().blockReason(fake, gasPart(), M().scan(T.vehicle))
		check(reason == M().txt("ReasonEngine"), "engine running: reason (stand-in vehicle)", reason)
	end
	removePumps()

	-- a pump that never had power has no amount yet: "unknown"
	setPower(false)
	local sq = getCell():getGridSquare(math.floor(p():getX()) - 2, math.floor(p():getY()) - 2, 0)
	local fresh = IsoObject.new(getCell(), sq, PUMP_SPRITE)
	sq:AddTileObject(fresh)
	T.pumps[#T.pumps + 1] = fresh
	local info = pumpMenu(fresh)
	check(info and info.name == M().txt("PumpInfo", M().txt("Unknown")), "never powered pump: unknown", info and info.name)
	setPower(true)
	info = pumpMenu(fresh)
	log("same pump with power:", info and info.name)
	check(info and info.name ~= M().txt("PumpInfo", M().txt("Unknown")), "powered: the game rolls an amount", info and info.name)
	removePumps()

	-- (full inventory greyed fill: not checked; adding 200 sledgehammers did not fill the
	-- test character's inventory, hasFullInventory stayed false)
end

------------------------------------------------------------------ real mouse + Workshop shots
-- only with ARGS realclick=1 (tests/tools/uitest.sh starts the clicker)

local clickId = 0
local function requestClick(button, x, y)
	clickId = clickId + 1
	local w = getFileWriter("bgs_click_req.txt", true, false)
	w:write(clickId .. " " .. button .. " " .. math.floor(x) .. " " .. math.floor(y) .. " "
		.. getCore():getScreenWidth() .. " " .. getCore():getScreenHeight() .. "\n")
	w:close()
	return clickId
end
local function clickDone(id)
	local r = getFileReader("bgs_click_done.txt", false)
	if not r then return nil end
	local line = r:readLine()
	r:close()
	if not line then return nil end
	local doneId, rest = line:match("^(%d+)%s+(.*)$")
	if tonumber(doneId) ~= id then return nil end
	return rest
end
local function click(button, x, y)
	local id = requestClick(button, x, y)
	local res
	waitUntil(function() res = clickDone(id); return res ~= nil end, 900, "click " .. button)
	log("click", button, math.floor(x), math.floor(y), "->", res)
	return res and string.sub(res, 1, 2) == "ok"
end

-- UI pixel of a world point (zoomed), then corrected by where the cursor really lands
local function screenOf(x, y, z)
	local sx, sy = ISCoordConversion.ToScreen(x, y, z or 0)
	local zoom = getCore():getZoom(0)
	return sx / zoom, sy / zoom
end
-- moves the real cursor until the game says it is over tile (x, y): the first guess from
-- ToScreen can be off by a few tiles, so correct by the tile the game reports under the cursor
local function pointAt(x, y, z)
	local sx, sy = screenOf(x, y, z)
	for _ = 1, 6 do
		if not click("move", sx, sy) then return nil end
		waitTicks(5)
		local mx, my = getMouseX(), getMouseY()
		local wx = screenToIsoX(0, mx, my, z or 0)
		local wy = screenToIsoY(0, mx, my, z or 0)
		log("cursor", math.floor(mx), math.floor(my), "over", string.format("%.2f %.2f", wx, wy), "want", x, y)
		if math.floor(wx) == math.floor(x) and math.floor(wy) == math.floor(y) then return mx, my end
		local ax, ay = screenOf(x, y, z)
		local bx, by = screenOf(wx, wy, z)
		sx, sy = mx + (ax - bx), my + (ay - by)
	end
	return sx, sy
end

local function shot(name)
	pcall(function() UIManager.getDebugConsole():setVisible(false) end)
	waitTicks(3)
	local file = "pzt_bettergasstation_" .. name .. "_" .. getTimestamp() .. ".png"
	getCore():TakeFullScreenshot(file)
	log("screenshot", file)
	waitTicks(20)
end

local CELLS = { { 14, 23 }, { 14, 33 }, { 13, 42 }, { 21, 22 }, { 28, 23 } }
local function isRealPump(obj)
	local s = obj:getSprite()
	local n = s and s:getName()
	return n and (string.find(n, "location_shop_gas2go_01_1", 1, true) or string.find(n, "location_shop_fossoil_01_1", 1, true)) and true or false
end
local function scanPumps(x0, y0, r)
	local found = {}
	for y = y0 - r, y0 + r do
		for x = x0 - r, x0 + r do
			local sq = getCell():getGridSquare(x, y, 0)
			local objs = sq and sq:getObjects()
			if objs then
				for i = 0, objs:size() - 1 do
					if isRealPump(objs:get(i)) then found[#found + 1] = objs:get(i) end
				end
			end
		end
	end
	return found
end

local function findStation()
	for _, c in ipairs(CELLS) do
		for _, off in ipairs({ { 64, 64 }, { 192, 64 }, { 64, 192 }, { 192, 192 } }) do
			local x, y = c[1] * 256 + off[1], c[2] * 256 + off[2]
			PZTest.teleport(x, y, 0)
			waitTicks(240)
			local found = scanPumps(x, y, 70)
			log("station search", x, y, "pumps", #found)
			if #found > 0 then return found end
		end
	end
	return {}
end

local function showcase()
	if PZTest.arg("realclick") ~= "1" then log("showcase skipped (no realclick)"); return end
	if T.vehicle then pcall(function() T.vehicle:permanentlyRemove() end); T.vehicle = nil end
	removePumps(); setRange(4); setPower(true)
	setOpt("FuelStationGasInfinite", false)
	local pumps = findStation()
	if not check(#pumps > 0, "real gas station found") then return end
	clearZombies()
	local pump = pumps[1]
	local px, py = pump:getSquare():getX(), pump:getSquare():getY()
	log("using pump", pump:getSprite():getName(), px, py, "units", pump:getPipedFuelAmount())
	if pump:getPipedFuelAmount() < 300 then pump:setPipedFuelAmount(1840) end
	for _, o in ipairs(pumps) do if o:getPipedFuelAmount() <= 0 then o:setPipedFuelAmount(900) end end

	-- park a car with its fuel cap 3-4 tiles from the pump (vanilla: too far)
	local car
	-- first the spot that fits the station the search finds (a car made after removing another
	-- one did not show on screen, 2026-11-15)
	for _, off in ipairs({ { 0, -4 }, { 4, 0 }, { -4, 0 }, { 0, 4 }, { 5, 0 }, { -5, 0 }, { 0, 5 }, { 0, -5 }, { 5, 2 }, { -5, 2 }, { 2, 5 }, { 2, -5 }, { 6, 0 }, { 0, 6 }, { -6, 0 }, { 0, -6 } }) do
		for _, dir in ipairs({ IsoDirections.N, IsoDirections.E }) do
			local sq = getCell():getGridSquare(px + off[1], py + off[2], 0)
			if sq and sq:isFree(false) then
				car = addVehicleDebug("Base.CarNormal", dir, nil, sq)
				waitTicks(20)
				if car then
					T.vehicle = car
					local cx, cy = tankCenter()
					local d = 99
					for _, o in ipairs(pumps) do
						local s2 = o:getSquare()
						d = math.min(d, math.max(math.abs(cx - s2:getX()), math.abs(cy - s2:getY())))
					end
					log("car try", off[1], off[2], tostring(dir), "cap dist", d)
					if d >= 3 and d <= 4 and M().vanillaGetNearbyFuelPump(car) == nil then break end
					car:permanentlyRemove(); car = nil; T.vehicle = nil
					waitTicks(5)
				end
			end
		end
		if car then break end
	end
	if not check(car ~= nil, "car parked 3-4 tiles from the pump") then return end
	waitTicks(60)
	local part = gasPart()
	setTank(math.floor(part:getContainerCapacity() * 0.2))
	log("car at", car:getX(), car:getY(), "pump", px, py)
	check(M().vanillaGetNearbyFuelPump(car) == nil and ISVehiclePartMenu.getNearbyFuelPump(car) ~= nil, "vanilla misses, mod finds (real station)")

	-- stand between pump and car, cans in the bags
	inv():clear()
	makeCan(nil); makeCan(nil); makeCan(4)
	-- stand next to the pump, on the side away from the car
	local cx, cy = tankCenter()
	local best, bestD
	for _, o in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }) do
		local sq = getCell():getGridSquare(px + o[1], py + o[2], 0)
		local d = (px + o[1] - cx) ^ 2 + (py + o[2] - cy) ^ 2
		if sq and sq:isFree(false) and (not bestD or d > bestD) then best, bestD = o, d end
	end
	best = best or { -1, 0 }
	PZTest.teleport(px + best[1] + 0.5, py + best[2] + 0.5, 0)
	waitTicks(60)
	pcall(function() UIManager.getDebugConsole():setVisible(false) end)
	shot("overview")
	-- clean menus for the shots: no debug entries
	getDebugOptions():setBoolean("UI.HideDebugContextMenuOptions", true)

	-- 1: real right-click on the pump
	local sx, sy = pointAt(px + 0.5, py + 0.5, 0)
	if sx and click("right", sx, sy) then
		waitTicks(20)
		local ctx = getPlayerContextMenu and getPlayerContextMenu(0) or ISContextMenu.get(0, 0, 0)
		local names = {}
		local infoOk, fillOk = false, false
		for _, o in ipairs(ctx.options or {}) do
			names[#names + 1] = tostring(o.name)
			if o.name and string.find(o.name, (M().txt("PumpInfo", "")), 1, true) then infoOk = true end
			if o.param1 == M().onFillCans then fillOk = true end
		end
		log("real pump menu:", table.concat(names, " | "))
		check(infoOk and fillOk, "real right-click on pump: info and fill all", table.concat(names, " | "))
		shot("pump_menu")
		ctx:closeAll()
		waitTicks(10)
	end

	-- 2: real right-click on the car body (the cursor over its ground tile, then a little up)
	sx, sy = pointAt(car:getX(), car:getY(), 0)
	if sx and click("right", sx, sy - 25) then
		waitTicks(20)
		local ctx = getPlayerContextMenu and getPlayerContextMenu(0) or ISContextMenu.get(0, 0, 0)
		local names, ok = {}, false
		for _, o in ipairs(ctx.options or {}) do
			names[#names + 1] = tostring(o.name)
			if o.onSelect == ISVehiclePartMenu.onPumpGasoline then ok = o.name == M().refuelLabel(part, ISVehiclePartMenu.getNearbyFuelPump(car)) end
		end
		log("real car menu:", table.concat(names, " | "))
		check(ok, "real right-click on car: refuel label with amounts", table.concat(names, " | "))
		shot("car_menu")
		ctx:closeAll()
		waitTicks(10)
	end

	-- 3: the radial menu outside the car
	ISVehicleMenu.showRadialMenuOutside(p())
	waitTicks(20)
	shot("car_radial")
	local menu = getPlayerRadialMenu(0)
	if menu then menu:undisplay() end
	waitTicks(10)

	-- 4: fill all from the pump, halo with the amount left
	M().onFillCans(p(), pump)
	waitUntil(function()
		local q = queue()
		return #q == 0
	end, 6000, "showcase fill")
	shot("fill_done")
	inv():clear()
	getDebugOptions():setBoolean("UI.HideDebugContextMenuOptions", false)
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
	{ "more", more },
	{ "showcase", showcase },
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
		r.co = coroutine.create(sc[2] or function() PZTest.fail("scenario " .. tostring(sc[1]) .. ": function is nil (defined below the scenario list?)") end)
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
