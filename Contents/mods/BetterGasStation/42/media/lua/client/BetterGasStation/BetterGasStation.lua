-- Better Gas Station: wider pump search, fuel amounts in the menus, the reason when refuelling
-- is not possible, and filling every petrol can at once.
-- Client only. The server rebuilds ISRefuelFromGasPump / ISTakeFuel from the pump object the
-- client sends and checks neither the distance nor the power, so choosing the pump here is enough.

require "Vehicles/ISUI/ISVehicleMenu"
require "Vehicles/ISUI/ISVehiclePartMenu"
require "TimedActions/ISTakeFuel"
require "Vehicles/TimedActions/ISRefuelFromGasPump"

BetterGasStation = BetterGasStation or {}
local BGS = BetterGasStation

local MOD = "BetterGasStation"
local function log(msg) print("[" .. MOD .. "] " .. msg) end

-- How far past the pump range we still look, to tell "too far" from "no pump here".
BGS.FAR_EXTRA = 6

---------------------------------------------------------------- settings and helpers

function BGS.range()
	local t = SandboxVars and SandboxVars.BetterGasStation
	local r = tonumber(t and t.PumpRange) or 4
	r = math.floor(r)
	if r < 1 then r = 1 elseif r > 20 then r = 20 end
	return r
end

-- arguments go in as strings: a Lua number reaches the translator as a Double ("10.0")
local function txt(key, ...)
	local args = { ... }
	for i = 1, select("#", ...) do args[i] = tostring(args[i]) end
	return getText("IGUI_BetterGasStation_" .. key, unpack(args))
end
BGS.txt = txt

local function round(x) return math.floor((x or 0) + 0.5) end

local function infinite() return SandboxVars and SandboxVars.FuelStationGasInfinite == true end

-- A pump: a tile whose sprite has the fuelAmount property (vanilla pumps), or any object that
-- reports piped fuel (pumps added by other mods keep it in mod data).
function BGS.isPump(obj)
	if not obj then return false end
	local spr = obj:getSprite()
	if spr and spr:getProperties() and spr:getProperties():has("fuelAmount") then return true end
	return obj:getPipedFuelAmount() > 0
end

function BGS.hasPower(pump)
	local sq = pump and pump:getSquare()
	if not sq then return false end
	return (SandboxVars.AllowExteriorGenerator and sq:haveElectricity()) or sq:hasGridPower()
end

-- Units the pump reports (1 unit = 1 litre in a can, ISTakeFuel). nil when the pump was never
-- powered: the game only rolls its starting amount once it has power.
function BGS.pumpUnits(pump)
	local n = pump:getPipedFuelAmount()
	if n > 0 then return n end
	if pump:hasModData() and pump:getModData().fuelAmount ~= nil then return 0 end
	if BGS.hasPower(pump) then return 0 end
	return nil
end

function BGS.formatPump(pump)
	if infinite() then return txt("Unlimited") end
	local n = BGS.pumpUnits(pump)
	if n == nil then return txt("Unknown") end
	return txt("Litres", round(n))
end

-- litres one pump unit puts into a vehicle tank (ISRefuelFromGasPump:getDuration)
local function litresPerUnit()
	local jc = Vehicles and Vehicles.JerryCanLitres or 10
	return jc / 8
end

---------------------------------------------------------------- pump search (feature 1)

local function gasTankSquare(vehicle)
	local part = vehicle:getPartById("GasTank")
	if not part then return nil end
	local c = vehicle:getAreaCenter(part:getArea())
	if not c then return nil end
	return getCell():getGridSquare(c:getX(), c:getY(), vehicle:getZ())
end

-- Looks around the fuel cap. Missing (unloaded) squares are skipped, not a reason to give up.
-- Returns { best = pump to use or nil, bestDist, inRange = any pump in range, fuelInRange,
--           farDist = distance of the nearest pump outside the range, range }
function BGS.scan(vehicle)
	local res = { range = BGS.range() }
	local sq = vehicle and gasTankSquare(vehicle)
	if not sq then return res end
	local x0, y0, z = sq:getX(), sq:getY(), sq:getZ()
	local R = res.range
	local far = R + BGS.FAR_EXTRA
	local cell = getCell()
	local bestScore
	for dy = -far, far do
		for dx = -far, far do
			local s = cell:getGridSquare(x0 + dx, y0 + dy, z)
			local objs = s and s:getObjects()
			if objs then
				for i = 0, objs:size() - 1 do
					local obj = objs:get(i)
					if BGS.isPump(obj) then
						local d = math.max(math.abs(dx), math.abs(dy))
						if d <= R then
							res.inRange = true
							if obj:getPipedFuelAmount() > 0 then
								res.fuelInRange = true
								-- powered pumps first, then the nearest
								local score = (BGS.hasPower(obj) and 0 or 1000) + dx * dx + dy * dy
								if not bestScore or score < bestScore then
									bestScore, res.best, res.bestDist = score, obj, d
								end
							end
						elseif not res.farDist or d < res.farDist then
							res.farDist = d
						end
					end
				end
			end
		end
	end
	return res
end

---------------------------------------------------------------- vehicle menu (features 2, 3)

-- what the vanilla refuel would add: min(free tank, pump units * litres per unit)
function BGS.refuelAmount(part, pump)
	local free = part:getContainerCapacity() - part:getContainerContentAmount()
	if infinite() then return math.max(0, free) end
	local avail = pump:getPipedFuelAmount() * litresPerUnit()
	return math.max(0, math.min(free, avail))
end

function BGS.refuelLabel(part, pump)
	return txt("RefuelLabel", getText("ContextMenu_VehicleRefuelFromPump"),
		round(BGS.refuelAmount(part, pump)),
		round(part:getContainerContentAmount()), round(part:getContainerCapacity()),
		BGS.formatPump(pump))
end

-- Why the vanilla refuel option is missing for this tank, or nil when there is no pump close
-- enough to be worth a word (or nothing is wrong).
function BGS.blockReason(vehicle, part, scan)
	scan = scan or BGS.scan(vehicle)
	if not scan.inRange and not scan.farDist then return nil end
	local amount, cap = part:getContainerContentAmount(), part:getContainerCapacity()
	if amount >= cap then
		return txt("ReasonTankFull", round(amount), round(cap))
	end
	if not scan.inRange then
		return txt("ReasonTooFar", scan.farDist, scan.range)
	end
	if not scan.fuelInRange then
		return txt("ReasonEmpty")
	end
	if vehicle:isEngineStarted() then
		return txt("ReasonEngine")
	end
	if not BGS.hasPower(scan.best) then
		return txt("ReasonNoPower")
	end
	return nil
end

local function isGasPart(part)
	return part:isContainer() and part:getContainerContentType() == "Gasoline"
end

local function findContextOption(context, part)
	for _, opt in ipairs(context.options or {}) do
		if opt.onSelect == ISVehiclePartMenu.onPumpGasoline and opt.param1 == part then return opt end
	end
end

local function findSlice(slice, part)
	for i, s in ipairs(slice.slices or {}) do
		local c = s.command
		if c and c[1] == ISVehiclePartMenu.onPumpGasoline and c[3] == part then return i end
	end
end

function BGS.decoratePartMenu(playerIndex, context, slice, vehicle)
	local playerObj = getSpecificPlayer(playerIndex)
	if not playerObj or not vehicle or playerObj:DistToProper(vehicle) >= 4 then return end
	local scan
	for i = 0, vehicle:getPartCount() - 1 do
		local part = vehicle:getPartByIndex(i)
		if part and isGasPart(part) then
			scan = scan or BGS.scan(vehicle)
			if slice then
				local idx = findSlice(slice, part)
				if idx and scan.best then
					slice:setSliceText(idx, BGS.refuelLabel(part, scan.best))
				elseif not idx then
					local reason = BGS.blockReason(vehicle, part, scan)
					if reason then
						slice:addSlice(txt("Unavailable", getText("ContextMenu_VehicleRefuelFromPump"), reason),
							getTexture("media/ui/vehicles/vehicle_refuel_from_pump.png"))
					end
				end
			elseif context then
				local opt = findContextOption(context, part)
				if opt and scan.best then
					opt.name = BGS.refuelLabel(part, scan.best)
				elseif not opt then
					local reason = BGS.blockReason(vehicle, part, scan)
					if reason then
						local o = context:addOption(getText("ContextMenu_VehicleRefuelFromPump"), nil, nil)
						o.notAvailable = true
						local tip = ISWorldObjectContextMenu.addToolTip()
						tip.description = reason
						o.toolTip = tip
						o.name = txt("Unavailable", getText("ContextMenu_VehicleRefuelFromPump"), reason)
					end
				end
				context:setWidth(context:calcWidth())
			end
		end
	end
end

---------------------------------------------------------------- pump right-click (features 2, 4)

-- petrol containers to fill: empty ones meant for petrol, or ones that already hold petrol
function BGS.isFillableCan(item)
	local fc = item:getFluidContainer()
	if not fc or fc:isInputLocked() or item:isBroken() then return false end
	if fc:isEmpty() then return item:hasTag(ItemTag.PETROL) end
	return fc:contains(Fluid.Petrol) and fc:getFreeCapacity() > 0
end

function BGS.fillableCans(playerObj)
	local list = playerObj:getInventory():getAllEvalRecurse(BGS.isFillableCan)
	local out = {}
	for i = 0, list:size() - 1 do out[#out + 1] = list:get(i) end
	-- fullest first, so a short pump tops up cans rather than leaving several half empty
	table.sort(out, function(a, b)
		return a:getFluidContainer():getFreeCapacity() < b:getFluidContainer():getFreeCapacity()
	end)
	return out
end

-- {item, litres} for each can, as far as the pump goes
function BGS.planFill(pump, cans, playerObj)
	local left = infinite() and math.huge or pump:getPipedFuelAmount()
	local weightLeft = playerObj and (playerObj:getFreeInventoryCapacity() / ZomboidGlobals.EquippedOrWornEncumbranceMultiplier) or math.huge
	local plan, total = {}, 0
	for _, item in ipairs(cans) do
		if left <= 0 or weightLeft <= 0 then break end
		local want = math.floor(item:getFluidContainer():getFreeCapacity())
		local n = math.min(want, left, math.floor(weightLeft))
		if n > 0 then
			plan[#plan + 1] = { item = item, litres = n }
			total = total + n
			left = left - n
			weightLeft = weightLeft - n
		end
	end
	return plan, total
end

function BGS.onFillCans(playerObj, pump)
	local plan = BGS.planFill(pump, BGS.fillableCans(playerObj), playerObj)
	if #plan == 0 then return end
	if not pump:getSquare() or not luautils.walkAdj(playerObj, pump:getSquare(), true) then return end
	local inv = playerObj:getInventory()
	for _, p in ipairs(plan) do
		local item = p.item
		local home = item:getContainer()
		if home and not home:isInCharacterInventory(playerObj) then home = nil end
		ISWorldObjectContextMenu.transferIfNeeded(playerObj, item)
		ISInventoryPaneContextMenu.equipWeapon(item, false, false, playerObj:getPlayerNum())
		local action = ISTakeFuel:new(playerObj, pump, item)
		-- every can is queued now, while the pump still shows its full amount: cap each one to
		-- its share so the last can does not take fuel the pump no longer has
		if action.amount and p.litres < action.amount then
			action.amount = p.litres
			action.itemTarget = action.itemStart + p.litres
			action.maxTime = action:getDuration()
		end
		ISTimedActionQueue.add(action)
		if home and home ~= inv then
			ISTimedActionQueue.add(ISInventoryTransferUtil.newInventoryTransferAction(playerObj, item, inv, home))
		end
	end
end

local function findPump(worldobjects)
	local seen = {}
	for _, wo in ipairs(worldobjects or {}) do
		local sq = wo.getSquare and wo:getSquare()
		if sq and not seen[sq] then
			seen[sq] = true
			local objs = sq:getObjects()
			for i = 0, objs:size() - 1 do
				local obj = objs:get(i)
				if BGS.isPump(obj) then return obj end
			end
		end
	end
end

function BGS.onFillWorldObjectContextMenu(playerNum, context, worldobjects, test)
	if test then return end
	local playerObj = getSpecificPlayer(playerNum)
	local pump = findPump(worldobjects)
	if not playerObj or not pump then return end

	-- an information line (normal text, does nothing when clicked)
	local info = context:addOption(txt("PumpInfo", BGS.formatPump(pump)), nil, nil)
	info.iconTexture = getTexture("media/ui/vehicles/vehicle_refuel_from_pump.png")
	local tip = ISWorldObjectContextMenu.addToolTip()
	tip.description = BGS.hasPower(pump) and txt("PumpPowered") or txt("ReasonNoPower")
	info.toolTip = tip

	if not BGS.hasPower(pump) or pump:getPipedFuelAmount() <= 0 then return end
	local cans = BGS.fillableCans(playerObj)
	if #cans == 0 then return end
	local plan, total = BGS.planFill(pump, cans, playerObj)
	local opt = context:addGetUpOption(txt("FillCans", #cans), playerObj, BGS.onFillCans, pump)
	local t = ISWorldObjectContextMenu.addToolTip()
	local need = 0
	for _, c in ipairs(cans) do need = need + c:getFluidContainer():getFreeCapacity() end
	t.description = txt("FillCansTip", #cans, round(need), BGS.formatPump(pump))
	if #plan < #cans or total < round(need) then
		t.description = t.description .. " <LINE> " .. txt("FillCansPartial", #plan, round(total))
	end
	opt.toolTip = t
	if #plan == 0 or playerObj:hasFullInventory() then
		opt.notAvailable = true
		if playerObj:hasFullInventory() then t.description = getText("ContextMenu_FullInventory") end
	end
end

---------------------------------------------------------------- amount left after each fill (2, 4)

local function haloLeft(character, pump, estimate)
	if not character or not pump or not character:isLocalPlayer() then return end
	local text
	if infinite() then
		text = txt("Unlimited")
	else
		local n = pump:getPipedFuelAmount()
		-- multiplayer: the server's new amount may not have reached us yet
		if estimate and estimate < n then n = estimate end
		text = txt("Litres", round(math.max(0, n)))
	end
	HaloTextHelper.addGoodText(character, txt("PumpLeft", text))
end

---------------------------------------------------------------- install

function BGS.install()
	if BGS.installed then return end
	BGS.installed = true

	-- feature 1: a pure lookup, replaced; vanilla and other mods call it through the table
	BGS.vanillaGetNearbyFuelPump = ISVehiclePartMenu.getNearbyFuelPump
	ISVehiclePartMenu.getNearbyFuelPump = function(vehicle)
		local s = BGS.scan(vehicle)
		return s.best
	end

	local origFill = ISVehicleMenu.FillPartMenu
	ISVehicleMenu.FillPartMenu = function(playerIndex, context, slice, vehicle, ...)
		local r = origFill(playerIndex, context, slice, vehicle, ...)
		local ok, err = pcall(BGS.decoratePartMenu, playerIndex, context, slice, vehicle)
		if not ok then log("menu error: " .. tostring(err)) end
		return r
	end

	local origStart = ISTakeFuel.start
	ISTakeFuel.start = function(self, ...)
		self.bgsEstimate = self.fuelStation and self.amount and (self.fuelStation:getPipedFuelAmount() - self.amount)
		return origStart(self, ...)
	end
	local origPerform = ISTakeFuel.perform
	ISTakeFuel.perform = function(self, ...)
		local r = origPerform(self, ...)
		pcall(haloLeft, self.character, self.fuelStation, self.bgsEstimate)
		return r
	end

	local origRefuelStart = ISRefuelFromGasPump.start
	ISRefuelFromGasPump.start = function(self, ...)
		self.bgsEstimate = self.pumpTarget
		return origRefuelStart(self, ...)
	end
	local origRefuelPerform = ISRefuelFromGasPump.perform
	ISRefuelFromGasPump.perform = function(self, ...)
		local r = origRefuelPerform(self, ...)
		pcall(haloLeft, self.character, self.fuelStation, self.bgsEstimate and math.ceil(self.bgsEstimate))
		return r
	end

	log("installed (pump range " .. BGS.range() .. ")")
end

-- registered at file level through the table, so a Lua reload (pzt live) replaces it
Events.OnFillWorldObjectContextMenu.Add(function(...) return BGS.onFillWorldObjectContextMenu(...) end)

-- after every file has loaded, so a vehicle mod that replaces ISVehicleMenu.lua is wrapped too
Events.OnGameStart.Add(BGS.install)
