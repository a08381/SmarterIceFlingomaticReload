_G = GLOBAL
local TheNet = _G.TheNet
local debug = _G.debug

_G.TUNING.EMERGENCY_BURNT_NUMBER = 1
_G.TUNING.EMERGENCY_BURNING_NUMBER = 1 -- number of fires to maintain warning level one automatically
_G.TUNING.EMERGENCY_RESPONSE_TIME = 3 -- BURNT_NUMBER structures must burn within this time period to trigger flingomatic emergency response

if GetModConfigData("turn_on_time") == 1 then
    _G.TUNING.EMERGENCY_WARNING_TIME = 0.1   -- minimum length of warning period
elseif GetModConfigData("turn_on_time") == 2 then
    _G.TUNING.EMERGENCY_WARNING_TIME = 1   -- minimum length of warning period
end

if GetModConfigData("emergency_time") ~= 30 then
    _G.TUNING.EMERGENCY_SHUT_OFF_TIME = GetModConfigData("emergency_time") -- stay on for this length of time
end

if GetModConfigData("fuel_time") ~= 1 then
    _G.TUNING.FIRESUPPRESSOR_MAX_FUEL_TIME = 480*5*GetModConfigData("fuel_time")
end

if GetModConfigData("fuel_inv") then

    local containers = require "containers"

    local params = containers.params

    params.firesuppressor =
    {
        widget =
        {
            slotpos = {},
            animbank = "ui_fish_box_5x4",
            animbuild = "ui_fish_box_5x4",
            pos = _G.Vector3(0, 220, 0),
            side_align_tip = 160,
        },
        type = "chest",
    }

    for y = 2.5, -0.5, -1 do
        for x = -1, 3 do
            table.insert(params.firesuppressor.widget.slotpos, _G.Vector3(75 * x - 75 * 2 + 75, 75 * y - 75 * 2 + 75, 0))
        end
    end

    function params.firesuppressor.itemtestfn(container, item, slot)
        return item and item.prefab == "opalpreciousgem" or item:HasTag(_G.FUELTYPE.BURNABLE .. "_fuel") or
            item:HasTag(_G.FUELTYPE.CHEMICAL .. "_fuel")
    end

    containers.MAXITEMSLOTS = math.max(containers.MAXITEMSLOTS, params.firesuppressor.widget.numslots or (params.firesuppressor.widget.slotpos and #params.firesuppressor.widget.slotpos or 0))

end

local detect_range = GetModConfigData("detect_range")
local PLACER_SCALE = 1.55
if detect_range ~= 1 then
    _G.TUNING.FIRE_DETECTOR_RANGE = 15*detect_range
    PLACER_SCALE = 1.55*(detect_range ^ 0.5)
end

local activate_delay_mode = GetModConfigData("activate_delay_mode")

----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
---------------------compatiblize other mods--------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
whitelist_for_ice_flingomatic = {
    "nightlight",
    "pigtorch",
}

--For the mod of [DST]Musha
local Musha_list = {
    "forge_musha",
}
if GLOBAL.KnownModIndex:IsModEnabled("workshop-439115156") then
    for k, v in pairs(Musha_list) do
        table.insert(whitelist_for_ice_flingomatic, v)
    end
end


-- Add 'DONOTDETECTFIRE' tag
for k, v in pairs(whitelist_for_ice_flingomatic) do
    AddPrefabPostInit(v, function(inst)
        inst:AddTag("DONOTDETECTFIRE")
    end)
end
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
--------------------------------End-----------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------

local function DebugPrint(sth)
    print("[DEBUG][SmarterIceFlingomaticReload] "..sth)
end

local function getval(fn, path)
    if fn == nil or type(fn)~="function" then return end
    local val = fn
    local i
    for entry in path:gmatch("[^%.]+") do
        i = 1
        while true do
            local name, value = debug.getupvalue(val, i)
            if name == entry then
                val = value
                break
            elseif name == nil then
                return
            end
            i = i + 1
        end
    end
    return val, i
end

local function setval(fn, name, newfn)
    if fn == nil or type(fn)~="function" then return end
    local i = 1
    while true do
        local k, v = debug.getupvalue(fn, i)
        if k == name then
            break
        elseif k == nil then
            return
        end
        i = i + 1
    end
    debug.setupvalue(fn, i, newfn)
end


local function AddFuel(inst)
    local fuel_added = 0
    if inst and inst.components and inst.components.fueled and inst.components.container then
        if inst:HasTag("INFINITE_FUEL") then
            fuel_added = inst.components.fueled.maxfuel - inst.components.fueled.currentfuel
            return fuel_added
        end
        if not inst.components.container:IsEmpty() then
            local fuel2add = inst.components.fueled.maxfuel - inst.components.fueled.currentfuel
            for slot = 1, inst.components.container:GetNumSlots() do
                local item = inst.components.container:GetItemInSlot(slot)
                if item and item.components and item.components.fuel then
                    local fuelvalue = inst.components.fueled.bonusmult * item.components.fuel.fuelvalue
                    local amount_needed = math.floor(fuel2add / fuelvalue)
                    if amount_needed <= 0 then
                        return fuel_added
                    end
                    local amount_taken = 1

                    if item.components.stackable then
                        local stack_size = item.components.stackable:StackSize()
                        amount_taken = math.min(amount_needed, stack_size)
                        item.components.stackable:Get(amount_taken):Remove()
                    else
                        item:Remove()
                    end

                    local fuel_in_this_slot = amount_taken * fuelvalue
                    fuel_added = fuel_added + fuel_in_this_slot
                    fuel2add = fuel2add - fuel_in_this_slot
                end
            end
        end
    end
    return fuel_added
end

local NOTAGS = nil
local EMERGENCYTAGS = nil
local NONEMERGENCYTAGS = nil

local LookForFireEmergencies = nil
local Cancel = nil
local TURN_ON_DELAY = nil
local DELAYMODETAG = {"TriggerDelayMode"}
local delayTriggerDetectRange = 5

local easing = require("easing")

--Called from stategraph
local function LaunchProjectile(inst, targetpos)
    local x, y, z = inst.Transform:GetWorldPosition()

    local projectile = _G.SpawnPrefab("snowball")
    projectile.Transform:SetPosition(x, y, z)

    --V2C: scale the launch speed based on distance
    --     because 15 does not reach our max range.
    local dx = targetpos.x - x
    local dz = targetpos.z - z
    local rangesq = dx * dx + dz * dz
    local maxrange = _G.TUNING.FIRE_DETECTOR_RANGE
    local speed = easing.linear(rangesq, maxrange, 3, maxrange * maxrange)
    projectile.components.complexprojectile:SetHorizontalSpeed(speed)
    projectile.components.complexprojectile:SetGravity(-25)
    projectile.components.complexprojectile:Launch(targetpos, inst, inst)
end

local function onbuilt(inst)
    inst.SoundEmitter:PlaySound("dontstarve_DLC001/common/firesupressor_craft")
    if inst.components.machine ~= nil then
        inst.components.machine:TurnOff()
    end
end

local function OnAddFuel(inst)
    inst.SoundEmitter:PlaySound("dontstarve_DLC001/common/machine_fuel")
    --[[
    if inst.on == false then
        inst.components.machine:TurnOn()
    end
    ]]
end

local function CheckTargetScoreEmergency(target)
    if not target:IsValid() then
        return 0
    elseif target.components.burnable ~= nil then
        if target.components.burnable:IsBurning() then
            return 10, true --Burning, highest priority so no need to keep testing others
        elseif target.components.burnable:IsSmoldering() then
            return 9 --Smoldering
        end
    end
    if _G.TheWorld.state.temperature < _G.TUNING.MIN_PLANT_WITHER_TEMP or _G.TheWorld.state.israining or target.components.witherable == nil or target.components.witherable:IsProtected() then
        return 0
    elseif target.components.witherable:CanWither() then
        return 8 --Withering
    elseif target.components.witherable:CanRejuvenate() then
        return 7 --Withered but can be rejuvenated
    end
    return 0
end

local FIRE_TAGS = { "fire" }
local function DetectFireEmergency(inst, self)
    local x, y, z = inst.Transform:GetWorldPosition()
    local ents = nil

    local target = nil
    local targetscore = 0

    if inst:GetCurrentPlatform() ~= nil then
        ents = TheSim:FindEntities(x, y, z, self.range, FIRE_TAGS, NOTAGS)

        for i, v in ipairs(ents) do
            if not self.detectedItems[v] and v:IsValid() then
                target = v
                break
            end
        end
    else
        ents = TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, NONEMERGENCYTAGS)

        for i, v in ipairs(ents) do
            if not self.detectedItems[v] and v:IsValid() then
                local score, force = CheckTargetScoreEmergency(v)
                if force then
                    target = v
                    break
                elseif score > targetscore then
                    targetscore = score
                    target = v
                end
            end
        end
    end

    return target
end


local function EmergencyResponse(inst, self, target)
    if target ~= nil then
        inst:RemoveEventCallback("onburnt", self.emergencyWatched[target].onburnt, target)
        inst:RemoveEventCallback("onremove", self.emergencyWatched[target].onremove, target)
        self.emergencyWatched[target] = nil
    end
    if self.emergencyBurnt ~= nil then
        if target ~= nil then
            if #self.emergencyBurnt < self.emergencyLevelMax then
                table.insert(self.emergencyBurnt, 0)
            end
            self:ResetEmergencyCooldown()
        else
            local t = _G.GetTime() - self.emergencyResponsePeriod
            while #self.emergencyBurnt > 0 and self.emergencyBurnt[1] <= t do
                table.remove(self.emergencyBurnt, 1)
            end
        end

        local activate_delay = _G.TUNING.EMERGENCY_WARNING_TIME

        if self.activate_delay_mode ~= 0 then
            if self.trapTarget == nil or not self.trapTarget:IsValid() or self.trapTarget.entity:GetParent() ~= nil then
                local x, y, z = inst.Transform:GetWorldPosition()
                local ents = TheSim:FindEntities(x, y, z, self.delayModeDetectRange, nil, NOTAGS, DELAYMODETAG)

                local move_away = true

                for i,v in ipairs(ents) do
                    if v:IsValid() and v.entity:GetParent() == nil then
                        self.trapTarget = v
                        move_away = false
                        break
                    end
                end

                if move_away then
                    self.trapTarget = nil
                end
            end

            if self.trapTarget ~= nil then
                activate_delay = self.activate_delay_mode
            end
        end

        if self.warningStartTime ~= nil and
            #self.emergencyBurnt >= self.emergencyLevelMax and
            _G.GetTime() - self.warningStartTime > activate_delay and
            DetectFireEmergency(inst, self) ~= nil then
            Cancel(inst, self)
            self.emergencyLevel = self.emergencyLevelMax
            self.emergency = true
            self.detectTask = inst:DoPeriodicTask(self.detectPeriod, LookForFireEmergencies, TURN_ON_DELAY, self)
            if self.onbeginemergency ~= nil then
                self.onbeginemergency(inst, self.emergencyLevel)
            end
        elseif #self.emergencyBurnt > 0 then
            if self.emergencyLevel <= 0 then
                self.emergencyLevel = #self.emergencyBurnt
                self.warningStartTime = _G.GetTime()
                if self.onbeginwarning ~= nil then
                    self.onbeginwarning(inst, self.emergencyLevel)
                end
            elseif self.emergencyLevel ~= #self.emergencyBurnt then
                self.emergencyLevel = #self.emergencyBurnt
                if self.onupdatewarning ~= nil then
                    self.onupdatewarning(inst, self.emergencyLevel)
                end
            end
        elseif self.emergencyLevel > 0 then
            self.emergencyLevel = 0
            self.warningStartTime = nil
            if self.onendwarning ~= nil then
                self.onendwarning(inst, self.emergencyLevel)
            end
        end
    end
end

local function OnDetectEmergencyTargets(inst, self)
    local x, y, z = inst.Transform:GetWorldPosition()
    local ents = nil
    if inst:GetCurrentPlatform() then
        ents = TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, EMERGENCYTAGS)
    else
        ents = TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, NONEMERGENCYTAGS)
    end
    local firecount = 0
    for i, v in ipairs(ents) do
        if not v:IsValid() then
            --Just in case didn't clean up properly
            if self.emergencyWatched[v] ~= nil then
                inst:RemoveEventCallback("onburnt", self.emergencyWatched[v].onburnt, v)
                inst:RemoveEventCallback("onremove", self.emergencyWatched[v].onremove, v)
                self.emergencyWatched[v] = nil
            end

        else
            if v.components.burnable ~= nil then
                if self.emergencyWatched[v] == nil then
                    self.emergencyWatched[v] =
                    {
                        onburnt = function()
                            EmergencyResponse(inst, self, v)
                        end,
                        onremove = function()
                            self.emergencyWatched[v] = nil
                        end,
                    }
                    inst:ListenForEvent("onburnt", self.emergencyWatched[v].onburnt, v)
                    inst:ListenForEvent("onremove", self.emergencyWatched[v].onremove, v)
                end
                if v.components.burnable:IsBurning() then
                    firecount = firecount + 1
                elseif v.components.burnable:IsSmoldering() then
                    firecount = firecount + 1
                end
            end

            if inst:GetCurrentPlatform() == nil and _G.TheWorld.state.temperature > _G.TUNING.MIN_PLANT_WITHER_TEMP and not _G.TheWorld.state.israining then
                if v.components.witherable ~= nil and not v.components.witherable:IsProtected() then 
                    if v.components.witherable:CanWither() then
                        firecount = firecount + 1
                    elseif v.components.witherable:CanRejuvenate() then
                        firecount = firecount + 1
                    end
                end
            end
        end
    end
    if firecount >= self.emergencyLevelFireThreshold and self.emergencyBurnt ~= nil then
        if self.emergencyLevel < math.min(1, self.emergencyLevelMax) then
            table.insert(self.emergencyBurnt, 0)
            self:ResetEmergencyCooldown()
        elseif self.emergencyLevel == 1 then
            self:ResetEmergencyCooldown()
        end
    end
    EmergencyResponse(inst, self)
end

local function OnOpen(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_open")
end

local function OnClose(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_close")

    if not inst.components.container:IsEmpty() and inst.components.container:Has("opalpreciousgem", 1, false) then
        inst:AddTag("INFINITE_FUEL")
    else
        if inst:HasTag("INFINITE_FUEL") then
            inst:RemoveTag("INFINITE_FUEL")
        end
    end
end

local function AddFiresuppressorFn(inst)

    if TheNet and TheNet:GetIsServer() then

        inst:ListenForEvent("onbuilt", onbuilt)

        inst.components.fueled:SetTakeFuelFn(OnAddFuel)

        if GetModConfigData("fuel_inv") then
            inst:AddComponent("container")
            inst.components.container:WidgetSetup("firesuppressor")
            inst.components.container.onopenfn = OnOpen
            inst.components.container.onclosefn = OnClose
            inst.components.container.skipclosesnd = true
            inst.components.container.skipopensnd = true

            inst:ListenForEvent("machineturnedoff", function()
                local fuel_added = AddFuel(inst)
                inst.components.fueled:DoDelta(fuel_added)
            end)

            inst:ListenForEvent("onremove", function(inst)
                if inst.components.container then
                    inst.components.container:DropEverything()
                end
            end)
        end
    end

    if detect_range ~= 1 then
        inst.LaunchProjectile = LaunchProjectile
        if inst.components.deployhelper ~= nil then
            setval(inst.components.deployhelper.onenablehelper, "PLACER_SCALE", PLACER_SCALE)
        end
    end
end

local function AddTagToTrap(inst)

    if not TheNet or not TheNet:GetIsServer() then return end

    inst:AddTag("TriggerDelayMode")
end

local function AddFireDetectorFn(inst)

    if not TheNet or not TheNet:GetIsServer() then return end

    inst.activate_delay_mode = activate_delay_mode
    inst.delayModeDetectRange = delayTriggerDetectRange
    inst.trapTarget = nil

    if NOTAGS == nil then
        local FIRESUPRESSOR_IGNORE_TAGS = { "campfire", "explosive", "lighter", "DONOTDETECTFIRE" }
        NOTAGS = getval(inst.ActivateEmergencyMode, "OnDetectEmergencyTargets.NOTAGS")
        EMERGENCYTAGS = getval(inst.ActivateEmergencyMode, "OnDetectEmergencyTargets.EMERGENCYTAGS")
        NONEMERGENCYTAGS = getval(inst.Activate, "LookForFiresAndFirestarters.NONEMERGENCYTAGS")

        for k, v in pairs(FIRESUPRESSOR_IGNORE_TAGS) do
            table.insert(NOTAGS, v)
        end

        LookForFireEmergencies = getval(inst.DetectFire, "LookForFireEmergencies")
        Cancel = getval(inst.Activate, "Cancel")
        TURN_ON_DELAY = getval(inst.Activate, "TURN_ON_DELAY")
    end
    
    setval(LookForFireEmergencies, "DetectFireEmergency", DetectFireEmergency)
    setval(inst.RaiseEmergencyLevel, "EmergencyResponse", EmergencyResponse)
    setval(inst.LowerEmergencyLevel, "EmergencyResponse", EmergencyResponse)
    setval(inst.Deactivate, "EmergencyResponse", EmergencyResponse)
    setval(inst.ActivateEmergencyMode, "OnDetectEmergencyTargets", OnDetectEmergencyTargets)
end

AddComponentPostInit("firedetector", AddFireDetectorFn)
AddPrefabPostInit("firesuppressor", AddFiresuppressorFn)
AddPrefabPostInit("trap", AddTagToTrap)

if detect_range ~= 1 then

    AddPrefabPostInit("firesuppressor_placer", function(inst)
        inst:DoTaskInTime(0, function()

            inst.Transform:SetScale(PLACER_SCALE, PLACER_SCALE, PLACER_SCALE)
        
            for k, v in pairs(inst.components.placer.linked) do
                v:Remove()
                inst.components.placer.linked[k] = nil
            end

            --Show the flingo placer on top of the flingo range ground placer

            local placer2 = _G.CreateEntity()

            --[[Non-networked entity]]
            placer2.entity:SetCanSleep(false)
            placer2.persists = false

            placer2.entity:AddTransform()
            placer2.entity:AddAnimState()

            placer2:AddTag("CLASSIFIED")
            placer2:AddTag("NOCLICK")
            placer2:AddTag("placer")

            local s = 1 / PLACER_SCALE
            placer2.Transform:SetScale(s, s, s)

            placer2.AnimState:SetBank("firefighter")
            placer2.AnimState:SetBuild("firefighter")
            placer2.AnimState:PlayAnimation("idle_off")
            placer2.AnimState:SetLightOverride(1)

            placer2.entity:SetParent(inst.entity)

            inst.components.placer:LinkEntity(placer2)
        end)
    end)
end
