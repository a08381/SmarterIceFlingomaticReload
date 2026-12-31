local _G = GLOBAL
local call = _G.pcall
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
local irrigate_farm_soil = GetModConfigData("irrigate_farm_soil")
if irrigate_farm_soil == nil then
    irrigate_farm_soil = true
end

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

local FARM_PLANT_MUST_TAGS = { "farm_plant" }
local FARM_PLANT_NOTAGS = { "FX", "NOCLICK", "DECOR", "INLIMBO", "burnt", "weed", "farm_plant_killjoy", "waxedplant" }
local DEFAULT_NONEMERGENCY_FIREONLY_TAGS = { "fire", "smolder" }
local TILE_IRRIGATION_COOLDOWN = 4 -- 高于 1.2s 光速弹道与休眠延迟(1~2s)，防止单块耕地连发

local FASTBALL_VANILLA_RANGE = 15
local FASTBALL_VANILLA_RANGE_SQ = FASTBALL_VANILLA_RANGE * FASTBALL_VANILLA_RANGE
local FASTBALL_FLIGHT_FRAMES = 36 -- 36 * FRAMES = 1.2s (< 2s 去重冷却，恒定弧顶 ~5.96)
local FASTBALL_GRAVITY = 25
local FASTBALL_LAUNCH_Y = 2.5 -- prefabs/waterprojectiles.lua snowball_fn 默认 launchoffset.y

local fd_refs_initialized = false
local function InitFireDetectorRefs()
    if fd_refs_initialized then
        return
    end
    fd_refs_initialized = true

    local ok, FireDetector = call(_G.require, "components/firedetector")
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

local function OnIrrigatedTileTimeOut(inst, self, tile_key)
    if self.irrigatedTiles ~= nil then
        self.irrigatedTiles[tile_key] = nil
    end
end

local function RegisterIrrigatedTile(inst, self, tile_key)
    if self.irrigatedTiles == nil then
        self.irrigatedTiles = {}
    end
    if self.irrigatedTiles[tile_key] ~= nil then
        self.irrigatedTiles[tile_key]:Cancel()
    end
    self.irrigatedTiles[tile_key] = inst:DoTaskInTime(TILE_IRRIGATION_COOLDOWN, OnIrrigatedTileTimeOut, self, tile_key)
end

local function IsGrowingFarmCrop(ent)
    if ent == nil or not ent:IsValid() then
        return false
    end
    if ent.components == nil or ent.components.farmsoildrinker == nil then
        return false
    end
    -- 已成熟（full/oversized）与已腐烂（rotten）均有 pickable 组件，无需再浇水
    if ent.components.pickable ~= nil then
        return false
    end
    if ent:HasTag("weed") or ent:HasTag("farm_plant_killjoy") or ent:HasTag("waxedplant") then
        return false
    end
    if ent.components.growable ~= nil and ent.components.growable.GetCurrentStageData ~= nil then
        local stage_data = ent.components.growable:GetCurrentStageData()
        if stage_data ~= nil and (stage_data.name == "full" or stage_data.name == "rotten") then
            return false
        end
    end
    return true
end

local function FindDryFarmTileTarget(inst, self)
    if not irrigate_farm_soil or self.fireOnly or inst:GetCurrentPlatform() ~= nil then
        return nil
    end
    if _G.TheWorld == nil or _G.TheWorld.Map == nil or _G.TheWorld.components == nil then
        return nil
    end
    if _G.TheWorld.state ~= nil and _G.TheWorld.state.israining then
        return nil
    end
    local farming_manager = _G.TheWorld.components.farming_manager
    if farming_manager == nil then
        return nil
    end

    local x, y, z = inst.Transform:GetWorldPosition()
    local ents = _G.TheSim:FindEntities(x, y, z, self.range, FARM_PLANT_MUST_TAGS, FARM_PLANT_NOTAGS)
    if ents == nil or #ents == 0 then
        return nil
    end

    local world_map = _G.TheWorld.Map
    local farm_tile_id = _G.WORLD_TILES ~= nil and _G.WORLD_TILES.FARMING_SOIL or nil
    local range_sq = self.range * self.range
    local checked_tiles = {}

    for _, v in ipairs(ents) do
        if IsGrowingFarmCrop(v) then
            local ex, ey, ez = v.Transform:GetWorldPosition()
            local tx, ty = world_map:GetTileCoordsAtPoint(ex, ey, ez)
            if tx ~= nil and ty ~= nil then
                local tile_key = tx .. ":" .. ty
                if not checked_tiles[tile_key] then
                    checked_tiles[tile_key] = true
                    if (self.irrigatedTiles == nil or self.irrigatedTiles[tile_key] == nil)
                        and (farm_tile_id == nil or world_map:GetTileAtPoint(ex, ey, ez) == farm_tile_id)
                        and not farming_manager:IsSoilMoistAtPoint(ex, ey, ez)
                    then
                        local cx, cy, cz = world_map:GetTileCenterPoint(tx, ty)
                        local target_pos
                        if cx ~= nil and cz ~= nil then
                            local dx = cx - x
                            local dz = cz - z
                            if dx * dx + dz * dz <= range_sq then
                                target_pos = _G.Vector3(cx, 0, cz)
                            end
                        end
                        if target_pos == nil then
                            target_pos = _G.Vector3(ex, 0, ez)
                        end
                        return v, target_pos, tile_key
                    end
                end
            end
        end
    end

    return nil
end

local function HookWateryProtectionSoilMoisture(inst, only_from_firesuppressor)
    if not irrigate_farm_soil or inst == nil or inst.components == nil or inst.components.wateryprotection == nil then
        return
    end
    local wp = inst.components.wateryprotection
    if wp._smarter_flingomatic_soil_hooked then
        return
    end
    wp._smarter_flingomatic_soil_hooked = true

    local old_onspread = wp.onspreadprotectionfn
    wp.onspreadprotectionfn = function(source, x, y, z)
        if old_onspread ~= nil then
            old_onspread(source, x, y, z)
        end
        if only_from_firesuppressor then
            local cp = source ~= nil and source.components ~= nil and source.components.complexprojectile or nil
            if cp == nil or cp.attacker == nil or cp.attacker.prefab ~= "firesuppressor" then
                return
            end
        end
        -- 仅在原版或其他模组未设置 addwetness 时补耕地湿度，避免重复加湿，且不打湿玩家/物品/生物
        if (wp.addwetness == nil or wp.addwetness == 0)
            and _G.TheWorld ~= nil
            and _G.TheWorld.components ~= nil
            and _G.TheWorld.components.farming_manager ~= nil
        then
            local water_amount = _G.TUNING.WATERINGCAN_WATER_AMOUNT or 25
            _G.TheWorld.components.farming_manager:AddSoilMoistureAtPoint(x, y, z, water_amount)
        end
    end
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

    local cp = projectile.components.complexprojectile
    if cp == nil then
        return
    end

    local dx = targetpos.x - x
    local dz = targetpos.z - z
    local rangesq = dx * dx + dz * dz

    if rangesq <= FASTBALL_VANILLA_RANGE_SQ then
        -- 15 格内 100% 保留原版高抛弹道
        local speed = easing.linear(rangesq, 15, 3, FASTBALL_VANILLA_RANGE_SQ)
        cp.usehigharc = true
        cp:SetHorizontalSpeed(speed)
        cp:SetGravity(-FASTBALL_GRAVITY)
        cp:Launch(targetpos, inst, inst)
    else
        -- 15 格以上锁定 36 帧（1.2s）光速弹道，保持弧顶 ~5.96 不出镜头
        local frames = FASTBALL_FLIGHT_FRAMES
        local flight_time = frames * _G.FRAMES
        local g = FASTBALL_GRAVITY
        local launch_y = y + ((cp.launchoffset ~= nil and cp.launchoffset.y) or FASTBALL_LAUNCH_Y)
        local dist = math.sqrt(rangesq)
        local vx = dist / flight_time
        local vy = 0.5 * g * flight_time - launch_y / flight_time
        local speed = math.sqrt(vx * vx + vy * vy)
        local d_crit = flight_time * math.sqrt(math.max(0, vy * (g * flight_time - vy)))

        cp.usehigharc = (dist <= d_crit)
        cp:SetHorizontalSpeed(speed)
        cp:SetGravity(-g)
        cp:Launch(targetpos, inst, inst)
        -- 抵消 ComplexProjectile:OnUpdate 前向欧拉 1 帧过冲，确保远距离精准落地
        cp:SetGravity(-g * frames / (frames - 1))
    end
end

local function onbuilt(inst)
    -- 原版 firesuppressor 已监听 onbuilt 并播放 firesupressor_craft 音效，此处不重复播放
    if inst.components.machine ~= nil then
        inst.components.machine:TurnOff()
    end
end

local function TryReactivateEmergencyMode(inst)
    if inst == nil or inst._smarter_flingomatic_removing or not inst:IsValid()
        or inst:HasTag("burnt") or inst:IsInLimbo()
    then
        return
    end
    local machine = inst.components.machine
    local fueled = inst.components.fueled
    local firedetector = inst.components.firedetector
    if machine == nil or fueled == nil or firedetector == nil then
        return
    end
    if machine:IsOn() or inst.on then
        return
    end
    if fueled:IsEmpty() or inst:HasTag("fueldepleted") then
        return
    end
    if firedetector.detectTask == nil and not firedetector:IsEmergency() then
        firedetector:ActivateEmergencyMode(_G.POPULATING)
    end
end

local function TryRefillFromContainer(inst)
    if inst == nil or inst._smarter_flingomatic_removing or not inst:IsValid()
        or inst:HasTag("burnt") or inst:IsInLimbo()
    then
        return 0
    end
    local machine = inst.components.machine
    local fueled = inst.components.fueled
    if machine == nil or fueled == nil or machine:IsOn() or inst.on then
        return 0
    end
    local fuel_added = AddFuel(inst)
    if fuel_added > 0 then
        fueled:DoDelta(fuel_added)
    end
    TryReactivateEmergencyMode(inst)
    return fuel_added
end

local function OnAddFuel(inst)
    inst.SoundEmitter:PlaySound("dontstarve_DLC001/common/machine_fuel")
    TryReactivateEmergencyMode(inst)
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

local function CheckTargetScoreActive(target)
    if not target:IsValid() then
        return 0
    elseif target.components.burnable ~= nil then
        if target.components.burnable:IsBurning() then
            return 10, true -- Burning, highest priority so no need to keep testing others
        elseif target.components.burnable:IsSmoldering() then
            return 9 -- Smoldering
        end
    end
    if target.components.witherable == nil or target.components.witherable:IsProtected() then
        return 0
    elseif target.components.witherable:CanWither() then
        return 8 -- Withering
    elseif target.components.witherable:CanRejuvenate() then
        return 7 -- Withered but can be rejuvenated
    end
    return 0
end

local function LookForFiresAndFirestartersWithIrrigation(inst, self, force)
    if not force and inst.sg ~= nil and inst.sg:HasStateTag("busy") then
        return
    end
    local x, y, z = inst.Transform:GetWorldPosition()
    local ents = _G.TheSim:FindEntities(x, y, z, self.range, nil, NOTAGS, (self.fireOnly and DEFAULT_NONEMERGENCY_FIREONLY_TAGS) or NONEMERGENCYTAGS)
    local target = nil
    local targetscore = 0
    for _, v in ipairs(ents) do
        if not self.detectedItems[v] then
            local score, force_hit = CheckTargetScoreActive(v)
            if force_hit then
                target = v
                break
            elseif score > targetscore then
                targetscore = score
                target = v
            end
        end
    end
    if target ~= nil then
        SafeRegisterDetectedItem(inst, self, target)
        if self.onfindfire ~= nil then
            self.onfindfire(inst, target:GetPosition())
        end
        return
    end

    -- 仅在无明火/冒烟/枯萎目标时，才主动灌溉干涸耕地（救火优先级始终最高）
    local crop, target_pos, tile_key = FindDryFarmTileTarget(inst, self)
    if crop ~= nil and target_pos ~= nil and tile_key ~= nil then
        RegisterIrrigatedTile(inst, self, tile_key)
        if self.onfindfire ~= nil then
            self.onfindfire(inst, target_pos)
        end
    end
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

    if target ~= nil then
        return target, nil, nil
    end

    -- 无火情与枯萎时，最低优先级回退至干涸耕地检测
    return FindDryFarmTileTarget(inst, self)
end

local function LookForFireEmergencies(inst, self, force)
    if not force and inst.sg ~= nil and inst.sg:HasStateTag("busy") then
        return
    end
    local target, target_pos, tile_key = DetectFireEmergency(inst, self)
    if target ~= nil then
        if tile_key ~= nil then
            RegisterIrrigatedTile(inst, self, tile_key)
        else
            SafeRegisterDetectedItem(inst, self, target)
        end
        if self.emergencyShutdownTask ~= nil then
            self.emergencyShutdownTask:Cancel()
            self.emergencyShutdownTask = nil
            self.emergencyShutdownTime = nil
        end
        if self.onfindfire ~= nil then
            self.onfindfire(inst, target_pos or target:GetPosition())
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
    if firecount == 0 and FindDryFarmTileTarget(inst, self) ~= nil then
        firecount = firecount + 1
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
    self.irrigatedTiles = {}

    local old_OnRemoveFromEntity = self.OnRemoveFromEntity
    function self:OnRemoveFromEntity()
        if self.irrigatedTiles ~= nil then
            for k, task in pairs(self.irrigatedTiles) do
                task:Cancel()
                self.irrigatedTiles[k] = nil
            end
        end
        if old_OnRemoveFromEntity ~= nil then
            old_OnRemoveFromEntity(self)
        end
    end

    if irrigate_farm_soil then
        function self:Activate(randomizedStartTime)
            SafeCancel(self.inst, self)
            self.detectTask = self.inst:DoPeriodicTask(
                self.detectPeriod,
                LookForFiresAndFirestartersWithIrrigation,
                randomizedStartTime and TURN_ON_DELAY + math.random() * self.detectPeriod or TURN_ON_DELAY,
                self
            )
        end
    end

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
            elseif irrigate_farm_soil and self.emergencyBurnt == nil then
                LookForFiresAndFirestartersWithIrrigation(self.inst, self, true)
            elseif old_DetectFire ~= nil then
                old_DetectFire(self)
            end
        end
    end

    -- 若有其他先加载的 PostInit 已提前令雪球机进入待机警戒或常规开机模式，则切换到新版周期任务
    if self.emergencyBurnt ~= nil and not self.emergency and self.detectTask ~= nil then
        self:ActivateEmergencyMode(_G.POPULATING)
    elseif irrigate_farm_soil and self.emergencyBurnt == nil and not self.emergency and self.detectTask ~= nil then
        self:Activate(_G.POPULATING)
    end
end

local function OnOpen(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_open")
end

local function OnClose(inst)
    inst.SoundEmitter:PlaySound("dontstarve/wilson/chest_close")
    TryRefillFromContainer(inst)
end

local helper_scale_patched = false

local function AddFiresuppressorFn(inst)
    if _G.TheWorld.ismastersim then
        PatchFireDetectorInstance(inst.components.firedetector, inst)

        inst:ListenForEvent("onbuilt", onbuilt)
        inst:ListenForEvent("onremove", function(target)
            target._smarter_flingomatic_removing = true
        end)

        if inst.components.fueled ~= nil then
            inst.components.fueled:SetTakeFuelFn(OnAddFuel)
        end

        inst:ListenForEvent("onfueldsectionchanged", function(target, data)
            if data ~= nil and data.newsection ~= nil and data.newsection > 0 then
                TryReactivateEmergencyMode(target)
            end
        end)

        if fuel_inv_enabled and inst.components.container == nil then
            inst:AddComponent("container")
            inst.components.container:WidgetSetup("firesuppressor")
            inst.components.container.onopenfn = OnOpen
            inst.components.container.onclosefn = OnClose
            inst.components.container.skipclosesnd = true
            inst.components.container.skipopensnd = true

            inst:ListenForEvent("machineturnedoff", function(target)
                TryRefillFromContainer(target)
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

        if irrigate_farm_soil then
            HookWateryProtectionSoilMoisture(inst, false)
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

if irrigate_farm_soil then
    AddPrefabPostInit("snowball", function(inst)
        if not _G.TheWorld.ismastersim then
            return
        end
        HookWateryProtectionSoilMoisture(inst, true)
    end)
end

if detect_range ~= 1 then
    AddPrefabPostInit("firesuppressor_placer", function(inst)
        inst.Transform:SetScale(PLACER_SCALE, PLACER_SCALE, PLACER_SCALE)

        if inst.components.placer ~= nil and inst.components.placer.linked ~= nil then
            local s = 1 / PLACER_SCALE
            local scaled = false
            for _, v in ipairs(inst.components.placer.linked) do
                if v ~= nil and v:IsValid() and v.Transform ~= nil and v.AnimState ~= nil
                    and v.entity:GetParent() == inst
                    and (v.AnimState:IsCurrentAnimation("idle_off")
                        or (v.AnimState.GetBuild ~= nil and v.AnimState:GetBuild() == "firefighter"))
                then
                    v.Transform:SetScale(s, s, s)
                    scaled = true
                    break
                end
            end
            if not scaled then
                local v = inst.components.placer.linked[1]
                if v ~= nil and v:IsValid() and v.Transform ~= nil and v.entity:GetParent() == inst then
                    v.Transform:SetScale(s, s, s)
                end
            end
        end
    end)
end
