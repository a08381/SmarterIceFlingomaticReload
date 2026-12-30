local _G = GLOBAL
local debug = _G.debug
local easing = require("easing")

_G.TUNING.EMERGENCY_BURNT_NUMBER = 1
_G.TUNING.EMERGENCY_BURNING_NUMBER = 1 -- number of fires to maintain warning level one automatically
_G.TUNING.EMERGENCY_RESPONSE_TIME = 3 -- BURNT_NUMBER structures must burn within this time period to trigger flingomatic emergency response

if GetModConfigData("turn_on_time") == 1 then
    _G.TUNING.EMERGENCY_WARNING_TIME = 0.1 -- minimum length of warning period
elseif GetModConfigData("turn_on_time") == 2 then
    _G.TUNING.EMERGENCY_WARNING_TIME = 1 -- minimum length of warning period
end

if GetModConfigData("emergency_time") ~= 30 then
    _G.TUNING.EMERGENCY_SHUT_OFF_TIME = GetModConfigData("emergency_time") -- stay on for this length of time
end

if GetModConfigData("fuel_time") ~= 1 then
    _G.TUNING.FIRESUPPRESSOR_MAX_FUEL_TIME = 480 * 5 * GetModConfigData("fuel_time")
end

local fuel_inv_enabled = GetModConfigData("fuel_inv")

if fuel_inv_enabled then
    local containers = require("containers")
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
        return item ~= nil and (
            item.prefab == "opalpreciousgem"
            or item:HasTag(_G.FUELTYPE.BURNABLE .. "_fuel")
            or item:HasTag(_G.FUELTYPE.CHEMICAL .. "_fuel")
        )
    end

    containers.MAXITEMSLOTS = math.max(
        containers.MAXITEMSLOTS,
        params.firesuppressor.widget.numslots or (params.firesuppressor.widget.slotpos and #params.firesuppressor.widget.slotpos or 0)
    )
end

local detect_range = GetModConfigData("detect_range")
local PLACER_SCALE = 1.55
if detect_range ~= 1 then
    _G.TUNING.FIRE_DETECTOR_RANGE = 15 * detect_range
    PLACER_SCALE = 1.55 * (detect_range ^ 0.5)
end

local activate_delay_mode = GetModConfigData("activate_delay_mode")

----------------------------------------------------------------------
--------------------- compatiblize other mods ------------------------
----------------------------------------------------------------------
local whitelist_for_ice_flingomatic = {
    "nightlight",
    "pigtorch",
}

-- For the mod of [DST]Musha
local Musha_list = {
    "forge_musha",
}
if _G.KnownModIndex ~= nil and _G.KnownModIndex:IsModEnabled("workshop-439115156") then
    for _, v in ipairs(Musha_list) do
        table.insert(whitelist_for_ice_flingomatic, v)
    end
end

-- Add 'DONOTDETECTFIRE' tag
for _, v in ipairs(whitelist_for_ice_flingomatic) do
    AddPrefabPostInit(v, function(inst)
        inst:AddTag("DONOTDETECTFIRE")
    end)
end
----------------------------------------------------------------------

local function getval(fn, path)
    if type(fn) ~= "function" or type(path) ~= "string" then
        return nil
    end

    local val = fn
    local i
    for entry in path:gmatch("[^%.]+") do
        if type(val) ~= "function" then
            return nil
        end
        i = 1
        while true do
            local name, value = debug.getupvalue(val, i)
            if name == entry then
                val = value
                break
            elseif name == nil then
                return nil
            end
            i = i + 1
        end
    end
    return val, i
end

local function setval(fn, name, newfn)
    if type(fn) ~= "function" then
        return false
    end

    local i = 1
    while true do
        local k = debug.getupvalue(fn, i)
        if k == name then
            debug.setupvalue(fn, i, newfn)
            return true
        elseif k == nil then
            return false
        end
        i = i + 1
    end
end

local function InsertUnique(tbl, val)
    for _, existing in ipairs(tbl) do
        if existing == val then
            return
        end
    end
    table.insert(tbl, val)
end

local function AddFuel(inst)
    local fuel_added = 0
    if inst ~= nil and inst.components ~= nil and inst.components.fueled ~= nil and inst.components.container ~= nil then
        local fueled = inst.components.fueled
        local container = inst.components.container
        local fuel2add = fueled.maxfuel - fueled.currentfuel
        if fuel2add <= 0 then
            return 0
        end

        -- 实时判断容器中是否存在彩虹宝石，避免读档丢失 tag
        if container:Has("opalpreciousgem", 1, false) then
            return fuel2add
        end

        if not container:IsEmpty() then
            for slot = 1, container:GetNumSlots() do
                if fuel2add <= 0 then
                    break
                end

                local item = container:GetItemInSlot(slot)
                if item ~= nil and item.components ~= nil and item.components.fuel ~= nil
                    and fueled:CanAcceptFuelItem(item)
                then
                    local fuelvalue = fueled.bonusmult * item.components.fuel.fuelvalue
                    if fuelvalue > 0 then
                        local amount_needed = math.floor(fuel2add / fuelvalue)
                        if amount_needed > 0 then
                            local amount_taken = 1
                            if item.components.stackable ~= nil then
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
        end
    end
    return fuel_added
end

local FIRESUPRESSOR_IGNORE_TAGS = { "campfire", "explosive", "lighter", "DONOTDETECTFIRE" }
local DEFAULT_NOTAGS = { "FX", "NOCLICK", "DECOR", "INLIMBO", "burnt", "player", "monster", "shadow_fire", "gestaltflame" }
local DEFAULT_EMERGENCYTAGS = { "structure", "wall", "tree", "pickable", "witherable", "readyforharvest", "notreadyforharvest" }
local DEFAULT_NONEMERGENCYTAGS = { "witherable", "fire", "smolder" }
local DEFAULT_TURN_ON_DELAY = 13 * _G.FRAMES

local NOTAGS = nil
local EMERGENCYTAGS = nil
local NONEMERGENCYTAGS = nil
local VanillaCancel = nil
local VanillaRegisterDetectedItem = nil
local VanillaOnEndEmergency = nil
local TURN_ON_DELAY = nil

local DELAYMODETAG = { "TriggerDelayMode" }
local delayTriggerDetectRange = 5

local fd_refs_initialized = false
local function InitFireDetectorRefs()
    if fd_refs_initialized then
        return
    end
    fd_refs_initialized = true

    local ok, FireDetector = pcall(_G.require, "components/firedetector")
    if ok and type(FireDetector) == "table" then
        NOTAGS = getval(FireDetector.ActivateEmergencyMode, "OnDetectEmergencyTargets.NOTAGS")
            or getval(FireDetector.Activate, "LookForFiresAndFirestarters.NOTAGS")
            or getval(FireDetector.DetectFire, "LookForFireEmergencies.DetectFireEmergency.NOTAGS")
        EMERGENCYTAGS = getval(FireDetector.ActivateEmergencyMode, "OnDetectEmergencyTargets.EMERGENCYTAGS")
        NONEMERGENCYTAGS = getval(FireDetector.Activate, "LookForFiresAndFirestarters.NONEMERGENCYTAGS")
        VanillaCancel = getval(FireDetector.Activate, "Cancel")
            or getval(FireDetector.ActivateEmergencyMode, "Cancel")
        TURN_ON_DELAY = getval(FireDetector.Activate, "TURN_ON_DELAY")
        VanillaRegisterDetectedItem = getval(FireDetector.DetectFire, "LookForFireEmergencies.RegisterDetectedItem")
            or getval(FireDetector.Activate, "LookForFiresAndFirestarters.RegisterDetectedItem")
        VanillaOnEndEmergency = getval(FireDetector.DetectFire, "LookForFireEmergencies.OnEndEmergency")
            or getval(FireDetector.ResetEmergencyCooldown, "OnEndEmergency")
    end

    if type(NOTAGS) ~= "table" then
        NOTAGS = {}
        for _, tag in ipairs(DEFAULT_NOTAGS) do
            table.insert(NOTAGS, tag)
        end
    end
    -- 在共享 NOTAGS 表上原地去重追加标签，不篡改任何类方法或 upvalue 链
    for _, tag in ipairs(FIRESUPRESSOR_IGNORE_TAGS) do
        InsertUnique(NOTAGS, tag)
    end

    if type(EMERGENCYTAGS) ~= "table" then
        EMERGENCYTAGS = DEFAULT_EMERGENCYTAGS
    end
    if type(NONEMERGENCYTAGS) ~= "table" then
        NONEMERGENCYTAGS = DEFAULT_NONEMERGENCYTAGS
    end
    if type(TURN_ON_DELAY) ~= "number" then
        TURN_ON_DELAY = DEFAULT_TURN_ON_DELAY
    end
end

AddSimPostInit(InitFireDetectorRefs)

local function SafeCancel(inst, self)
    if VanillaCancel ~= nil then
        return VanillaCancel(inst, self)
    end
    if self.detectTask ~= nil then
        self.detectTask:Cancel()
        self.detectTask = nil
    end
    if self.emergencyShutdownTask ~= nil then
        self.emergencyShutdownTask:Cancel()
        self.emergencyShutdownTask = nil
        self.emergencyShutdownTime = nil
    end
    if self.emergencyWatched ~= nil then
        for k, v in pairs(self.emergencyWatched) do
            inst:RemoveEventCallback("onburnt", v.onburnt, k)
            inst:RemoveEventCallback("onremove", v.onremove, k)
        end
        self.emergencyWatched = nil
    end
    self.emergencyBurnt = nil
    self.emergencyLevel = 0
    self.emergency = false
    self.warningStartTime = nil
end

local function OnDetectedItemTimeOut(inst, self, target)
    self.detectedItems[target] = nil
end

local function SafeRegisterDetectedItem(inst, self, target)
    if VanillaRegisterDetectedItem ~= nil then
        return VanillaRegisterDetectedItem(inst, self, target)
    end
    self.detectedItems[target] = inst:DoTaskInTime(2, OnDetectedItemTimeOut, self, target)
end

local function SafeOnEndEmergency(inst, self)
    if VanillaOnEndEmergency ~= nil then
        return VanillaOnEndEmergency(inst, self)
    end
    SafeCancel(inst, self)
    if self.onendemergency ~= nil then
        self.onendemergency(inst, self.emergencyLevel)
    end
end

-- Called from stategraph
local function LaunchProjectile(inst, targetpos)
    local x, y, z = inst.Transform:GetWorldPosition()

    local projectile = _G.SpawnPrefab("snowball")
    projectile.Transform:SetPosition(x, y, z)

    -- V2C: scale the launch speed based on distance
    --      because 15 does not reach our max range.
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
    -- 原版 firesuppressor 已监听 onbuilt 并播放 firesupressor_craft 音效，此处不重复播放
    if inst.components.machine ~= nil then
        inst.components.machine:TurnOff()
    end
end

local function OnAddFuel(inst)
    inst.SoundEmitter:PlaySound("dontstarve_DLC001/common/machine_fuel")
end

local function CheckTargetScoreEmergency(target)
    if not target:IsValid() then
        return 0
    elseif target.components.burnable ~= nil then
        if target.components.burnable:IsBurning() then
            return 10, true -- Burning, highest priority so no need to keep testing others
        elseif target.components.burnable:IsSmoldering() then
            return 9 -- Smoldering
        end
    end
    if _G.TheWorld.state.temperature < _G.TUNING.MIN_PLANT_WITHER_TEMP
        or _G.TheWorld.state.israining
        or target.components.witherable == nil
        or target.components.witherable:IsProtected()
    then
        return 0
    elseif target.components.witherable:CanWither() then
        return 8 -- Withering
    elseif target.components.witherable:CanRejuvenate() then
        return 7 -- Withered but can be rejuvenated
    end
    return 0
end

local BOAT_FIRE_TAGS = { "fire", "smolder" }
local function DetectFireEmergency(inst, self)
    local x, y, z = inst.Transform:GetWorldPosition()
    local target = nil
    local targetscore = 0

    if inst:GetCurrentPlatform() ~= nil then
        -- 船上与待机扫描保持一致：同时响应起火与冒烟（起火优先），不响应枯萎
        local ents = _G.TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, BOAT_FIRE_TAGS)

        for _, v in ipairs(ents) do
            if not self.detectedItems[v] and v:IsValid() then
                if v:HasTag("fire") or (v.components.burnable ~= nil and v.components.burnable:IsBurning()) then
                    target = v
                    break
                elseif target == nil and (v:HasTag("smolder") or (v.components.burnable ~= nil and v.components.burnable:IsSmoldering())) then
                    target = v
                end
            end
        end
    else
        local ents = _G.TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, NONEMERGENCYTAGS)

        for _, v in ipairs(ents) do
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

local function LookForFireEmergencies(inst, self, force)
    if not force and inst.sg ~= nil and inst.sg:HasStateTag("busy") then
        return
    end
    local target = DetectFireEmergency(inst, self)
    if target ~= nil then
        SafeRegisterDetectedItem(inst, self, target)
        if self.emergencyShutdownTask ~= nil then
            self.emergencyShutdownTask:Cancel()
            self.emergencyShutdownTask = nil
            self.emergencyShutdownTime = nil
        end
        if self.onfindfire ~= nil then
            self.onfindfire(inst, target:GetPosition())
        end
    elseif self.emergencyShutdownTask == nil then
        self.emergencyShutdownTask = inst:DoTaskInTime(self.emergencyShutdownPeriod, SafeOnEndEmergency, self)
        self.emergencyShutdownTime = _G.GetTime() + self.emergencyShutdownPeriod
    end
end

local function EmergencyResponse(inst, self, target)
    if target ~= nil and self.emergencyWatched ~= nil and self.emergencyWatched[target] ~= nil then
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
            if self.trapTarget == nil
                or not self.trapTarget:IsValid()
                or self.trapTarget.entity:GetParent() ~= nil
                or not inst:IsNear(self.trapTarget, self.delayModeDetectRange)
            then
                local x, y, z = inst.Transform:GetWorldPosition()
                local ents = _G.TheSim:FindEntities(x, y, z, self.delayModeDetectRange, nil, NOTAGS, DELAYMODETAG)

                self.trapTarget = nil
                for _, v in ipairs(ents) do
                    if v:IsValid() and v.entity:GetParent() == nil then
                        self.trapTarget = v
                        break
                    end
                end
            end

            if self.trapTarget ~= nil then
                activate_delay = self.activate_delay_mode
            end
        end

        if self.warningStartTime ~= nil and
            #self.emergencyBurnt >= self.emergencyLevelMax and
            _G.GetTime() - self.warningStartTime > activate_delay and
            DetectFireEmergency(inst, self) ~= nil
        then
            SafeCancel(inst, self)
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
    local ents
    if inst:GetCurrentPlatform() ~= nil then
        ents = _G.TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, EMERGENCYTAGS)
    else
        ents = _G.TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, NONEMERGENCYTAGS)
    end
    local firecount = 0
    for _, v in ipairs(ents) do
        if not v:IsValid() then
            -- Just in case didn't clean up properly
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
                if v.components.burnable:IsBurning() or v.components.burnable:IsSmoldering() then
                    firecount = firecount + 1
                end
            end

            if inst:GetCurrentPlatform() == nil
                and _G.TheWorld.state.temperature >= _G.TUNING.MIN_PLANT_WITHER_TEMP
                and not _G.TheWorld.state.israining
            then
                if v.components.witherable ~= nil and not v.components.witherable:IsProtected() then
                    if v.components.witherable:CanWither() or v.components.witherable:CanRejuvenate() then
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

local function PatchFireDetectorInstance(self, inst)
    if self == nil or self._smarter_flingomatic_patched then
        return
    end
    inst = inst or self.inst
    if inst == nil or inst.prefab ~= "firesuppressor" then
        return
    end

    InitFireDetectorRefs()
    self._smarter_flingomatic_patched = true

    self.activate_delay_mode = activate_delay_mode
    self.delayModeDetectRange = delayTriggerDetectRange
    self.trapTarget = nil

    -- 仅在雪球机组件实例上覆写实例方法，零污染 FireDetector 类原型，不误伤其他消防实体
    function self:ActivateEmergencyMode(randomizedStartTime)
        SafeCancel(self.inst, self)
        self.emergencyBurnt = {}
        self.emergencyWatched = {}
        self.detectTask = self.inst:DoPeriodicTask(
            self.detectPeriod,
            OnDetectEmergencyTargets,
            randomizedStartTime and math.random() * self.detectPeriod or 0,
            self
        )
    end

    function self:RaiseEmergencyLevel(numlevels)
        if self.emergencyBurnt ~= nil then
            for i = 1, math.min(numlevels or 1, self.emergencyLevelMax - #self.emergencyBurnt) do
                table.insert(self.emergencyBurnt, 0)
            end
            self:ResetEmergencyCooldown()
            EmergencyResponse(self.inst, self)
        end
    end

    function self:LowerEmergencyLevel(numlevels)
        if self.emergencyBurnt ~= nil then
            for i = math.min(#self.emergencyBurnt, numlevels or 1), 1, -1 do
                table.remove(self.emergencyBurnt)
            end
            self:ResetEmergencyCooldown()
            EmergencyResponse(self.inst, self)
        end
    end

    function self:Deactivate()
        if self.emergency then
            SafeCancel(self.inst, self)
            if self.onendemergency ~= nil then
                self.onendemergency(self.inst, self.emergencyLevel)
            end
        elseif self.emergencyBurnt == nil then
            SafeCancel(self.inst, self)
        elseif #self.emergencyBurnt > 0 then
            self.emergencyBurnt = {}
            EmergencyResponse(self.inst, self)
        end
    end

    local old_DetectFire = self.DetectFire
    function self:DetectFire()
        if self.detectTask ~= nil then
            if self.emergency then
                LookForFireEmergencies(self.inst, self, true)
            elseif old_DetectFire ~= nil then
                old_DetectFire(self)
            end
        end
    end

    -- 若有其他先加载的 PostInit 已提前令雪球机进入待机警戒模式，则切换到新版周期任务
    if self.emergencyBurnt ~= nil and not self.emergency and self.detectTask ~= nil then
        self:ActivateEmergencyMode(_G.POPULATING)
    end
end

local function OnOpen(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_open")
end

local function OnClose(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_close")
end

local helper_scale_patched = false

local function AddFiresuppressorFn(inst)
    if _G.TheWorld.ismastersim then
        PatchFireDetectorInstance(inst.components.firedetector, inst)

        inst:ListenForEvent("onbuilt", onbuilt)

        if inst.components.fueled ~= nil then
            inst.components.fueled:SetTakeFuelFn(OnAddFuel)
        end

        if fuel_inv_enabled and inst.components.container == nil then
            inst:AddComponent("container")
            inst.components.container:WidgetSetup("firesuppressor")
            inst.components.container.onopenfn = OnOpen
            inst.components.container.onclosefn = OnClose
            inst.components.container.skipclosesnd = true
            inst.components.container.skipopensnd = true

            inst:ListenForEvent("machineturnedoff", function(target)
                local fuel_added = AddFuel(target)
                if fuel_added > 0 and target.components.fueled ~= nil then
                    target.components.fueled:DoDelta(fuel_added)
                end
            end)

            if inst.components.workable ~= nil then
                local old_onfinish = inst.components.workable.onfinish
                inst.components.workable:SetOnFinishCallback(function(target, worker)
                    if target.components.container ~= nil then
                        target.components.container:DropEverything()
                    end
                    if old_onfinish ~= nil then
                        old_onfinish(target, worker)
                    end
                end)
            end
        end

        if detect_range ~= 1 then
            inst.LaunchProjectile = LaunchProjectile
        end
    end

    if detect_range ~= 1
        and not helper_scale_patched
        and inst.components.deployhelper ~= nil
        and type(inst.components.deployhelper.onenablehelper) == "function"
    then
        if getval(inst.components.deployhelper.onenablehelper, "PLACER_SCALE") ~= nil then
            setval(inst.components.deployhelper.onenablehelper, "PLACER_SCALE", PLACER_SCALE)
            helper_scale_patched = true
        end
    end
end

local function AddTagToTrap(inst)
    if not _G.TheWorld.ismastersim then
        return
    end

    inst:AddTag("TriggerDelayMode")
end

local function AddFireDetectorFn(self, inst)
    if not _G.TheWorld.ismastersim then
        return
    end
    inst = inst or self.inst
    if inst == nil or inst.prefab ~= "firesuppressor" then
        return
    end

    PatchFireDetectorInstance(self, inst)
end

AddComponentPostInit("firedetector", AddFireDetectorFn)
AddPrefabPostInit("firesuppressor", AddFiresuppressorFn)
AddPrefabPostInit("trap", AddTagToTrap)

if detect_range ~= 1 then
    AddPrefabPostInit("firesuppressor_placer", function(inst)
        inst.Transform:SetScale(PLACER_SCALE, PLACER_SCALE, PLACER_SCALE)

        if inst.components.placer ~= nil and inst.components.placer.linked ~= nil then
            local s = 1 / PLACER_SCALE
            for _, v in ipairs(inst.components.placer.linked) do
                if v ~= nil and v:IsValid() and v.AnimState ~= nil
                    and v.entity:GetParent() == inst.entity
                    and v.AnimState:GetBuild() == "firefighter"
                then
                    v.Transform:SetScale(s, s, s)
                    break
                end
            end
        end
    end)
end
