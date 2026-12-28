local client = M3GTRHeatClient
local audio = client.audio
local limiter = client.limiter
local nitrousStateKey = M3GTRHeat.nitrousStateKey
local finite, nativeBool, setting = client.finite, client.nativeBool, client.setting
local resource = GetCurrentResourceName()
local active, candidate, stopped = nil, nil, false
local ceilingObservation
local lostCeiling
local lastApproachCut
local lastTick, rearmAt = nil, 0
local voice, nextAudioAttempt = nil, 0
local freeRevModes = { stationary = true, first_gear_redline = true, airborne = true }

local settings = M3GTRHeat.topSpeedLimiter or {}
local minRpm = setting(settings.minRpm, 0.90, 0.5, 1.0)
local minSpeed = setting(settings.minSpeed, 30, 10, 150)
local minThrottle = setting(settings.minThrottle, 0.9, 0.5, 1)
local estimateFraction = setting(settings.minimumEstimateFraction, 0.85, 0.5, 1.2)
local plateauMs = setting(settings.plateauMs, 1400, 500, 10000)
local speedRange = setting(settings.plateauSpeedRange, 0.35, 0.05, 2)
local releaseDrop = setting(settings.releaseSpeedDrop, 1.5, 0.3, 5)
local rearmMs = setting(settings.rearmMs, 1000, 250, 10000)
local maxPitch = setting(settings.maxPitch, 5, 0, 15)
local soundEvent = type(settings.soundEvent) == 'string' and settings.soundEvent or 'M3GTRHEAT_LIMITER_CLICK'
local stationary = M3GTRHeat.stationaryLimiter or {}
local maxEntrySpeed = setting(stationary.maxEntrySpeed, 0.25, 0, 0.5)
local maxActiveSpeed = setting(stationary.maxActiveSpeed, 0.50, maxEntrySpeed, 0.75)
local stationaryThrottle = setting(stationary.minThrottle, 0.95, 0.9, 1)
local stationaryRpm = setting(stationary.minRpm, 0.94, 0.90, 1)
local stationaryDwell = setting(stationary.dwellMs, 0, 0, 1500)
local stationaryCycle = setting(stationary.cycleMs, 85, 70, 600)
local stationaryCut = setting(stationary.cutMs, 35, 20, stationaryCycle - 35)
local stationaryDrop = setting(stationary.rpmDrop, 0.04, 0.01, 0.2)
local popEveryCycles = math.floor(setting(stationary.popEveryCycles, 1, 1, 12))
local moving = M3GTRHeat.movingLimiter or {}
local movingThrottle = setting(moving.minThrottle, 0.95, 0.9, 1)
local movingRpm = setting(moving.minRpm, 0.94, 0.90, 1)
local movingCycle = setting(moving.cycleMs, 85, 70, 600)
local movingCut = setting(moving.cutMs, 35, 20, movingCycle - 35)
local movingDrop = setting(moving.rpmDrop, 0.04, 0.01, 0.2)

local topEnabled = settings.enabled == true
local stationaryEnabled = stationary.enabled == true
local movingEnabled = moving.enabled == true

if not topEnabled and not stationaryEnabled and not movingEnabled then return end

local function stopVoice()
    if voice then audio.release(voice) end
    voice = nil
end

local function click(vehicle, now)
    stopVoice()
    if now < nextAudioAttempt or not audio.request(audio.effects, now) then return end
    voice = audio.playEffect(vehicle, soundEvent)
    if not voice then nextAudioAttempt = now + 1000 end
end

local function clear(now, speedDropped)
    lostCeiling = speedDropped and active or nil
    if active and active.mode == 'top_speed' then rearmAt = now + rearmMs end
    active, candidate = nil, nil
    limiter.stationaryVehicle = nil
    limiter.movingVehicle = nil
    limiter.topSpeedVehicle = nil
    stopVoice()
end

local function canObserveCeiling(vehicle, gear, highGear, speed, throttle, nearRedline)
    if throttle < minThrottle or highGear <= 1 or gear ~= highGear or speed < minSpeed then return false end
    if math.abs(GetEntityPitch(vehicle)) > maxPitch then return false end
    local estimate = GetVehicleEstimatedMaxSpeed(vehicle)
    if not finite(estimate) then return false end
    return nearRedline == true or (estimate > 0 and speed >= estimate * estimateFraction)
end

local frame = {}

local function sample(now)
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if not vehicle or vehicle == 0 or not nativeBool(DoesEntityExist(vehicle)) then return nil end
    if GetPedInVehicleSeat(vehicle, -1) ~= ped then return nil end
    local model = GetEntityModel(vehicle) & 0xFFFFFFFF
    if not client.models[model] then return nil end
    if not nativeBool(NetworkGetEntityIsNetworked(vehicle)) then return nil end
    if not nativeBool(NetworkHasControlOfEntity(vehicle)) then return nil end
    if nativeBool(IsEntityDead(ped)) or nativeBool(IsEntityDead(vehicle)) then return nil end
    if not nativeBool(GetIsVehicleEngineRunning(vehicle)) or GetVehicleEngineHealth(vehicle) <= 300 then return nil end
    if nativeBool(IsPauseMenuActive()) or nativeBool(IsNuiFocused()) then return nil end
    local nitrous = nitrousStateKey and Entity(vehicle).state[nitrousStateKey]
    if type(nitrous) == 'table' and nitrous.active == true then
        rearmAt = now + rearmMs
        return nil, 100
    end
    local airborne = movingEnabled and nativeBool(IsEntityInAir(vehicle))
    if not airborne and not nativeBool(IsVehicleOnAllWheels(vehicle)) then return nil, 0 end
    local speed, rpm = GetEntitySpeed(vehicle), GetVehicleCurrentRpm(vehicle)
    if not finite(speed) or speed < 0 or not finite(rpm) then return nil end
    local throttle, gear = GetControlNormal(0, 71), GetVehicleCurrentGear(vehicle)
    if not finite(throttle) then return nil end
    local netId = NetworkGetNetworkIdFromEntity(vehicle)
    if active and active.vehicle == vehicle and active.pedalCut and not nativeBool(IsControlEnabled(0, 71)) then
        throttle = GetDisabledControlNormal(0, 71)
        if not finite(throttle) then return nil end
    end
    local continuing = active and active.mode == 'stationary' and active.vehicle == vehicle
    local atRest = stationaryEnabled and speed <= (continuing and maxActiveSpeed or maxEntrySpeed)
    local mode, ceilingEligible, highGear = airborne and 'airborne' or 'stationary', false, nil
    if airborne or atRest then
        if not nativeBool(IsControlEnabled(0, 71)) then
            if not continuing or not active.pedalCut then return nil end
        end
        if throttle < stationaryThrottle then return nil, 0 end
        if gear < 0 then return nil end
    else
        if continuing and not (movingEnabled and gear == 1) then
            return nil, 0
        end
        if not topEnabled and not movingEnabled then return nil end
        if GetControlNormal(0, 72) > 0.05 then return nil, 0 end
        if GetEntitySpeedVector(vehicle, true).y <= 0 then return nil end
        local fullPedal = movingEnabled and throttle >= movingThrottle
        local continuingCeiling = active and active.mode == 'top_speed' and active.vehicle == vehicle
        highGear = GetVehicleHighGear(vehicle)
        if topEnabled then
            ceilingEligible = canObserveCeiling(vehicle, gear, highGear, speed, throttle, fullPedal and rpm >= movingRpm or continuingCeiling)
        end
        local holdingRoadRedline = active and active.mode == 'road_redline' and active.vehicle == vehicle
        local roadRedline = topEnabled and speed >= minSpeed and gear > 1 and gear == highGear
            and movingEnabled and throttle >= stationaryThrottle and (rpm >= stationaryRpm or holdingRoadRedline)
        local forwardGear = movingEnabled and gear >= 1 and speed > maxActiveSpeed
        if movingEnabled and gear == 1 and speed > maxEntrySpeed then
            if throttle < stationaryThrottle then return nil, 0 end
            mode = 'first_gear_redline'
        elseif roadRedline then mode = 'road_redline'
        elseif ceilingEligible and active and active.mode == 'top_speed' then mode = 'top_speed'
        elseif forwardGear and throttle >= movingThrottle then mode = 'redline'
        elseif ceilingEligible then mode = 'top_speed'
        else return nil, 0 end
    end
    frame.vehicle, frame.model, frame.netId, frame.gear = vehicle, model, netId, gear
    frame.speed, frame.rpm, frame.mode = speed, rpm, mode
    frame.ceilingEligible, frame.lowerGear = ceilingEligible, highGear and gear < highGear
    return frame
end

local function sameDrive(entry, data)
    return entry.vehicle == data.vehicle and entry.model == data.model
        and entry.netId == data.netId and entry.gear == data.gear
end

local function matching(entry, data)
    return sameDrive(entry, data) and entry.mode == data.mode
end

local function plateauHeld(entry, speed, now)
    if not entry.since or math.max(entry.high, speed) - math.min(entry.low, speed) > speedRange then
        entry.since, entry.low, entry.high = now, speed, speed
    else
        entry.low, entry.high = math.min(entry.low, speed), math.max(entry.high, speed)
    end
    return now - entry.since >= plateauMs
end

local function transitionMode(data, now)
    local firstGear = data.mode == 'first_gear_redline'
    if not active and data.mode == 'airborne' and lastApproachCut and sameDrive(lastApproachCut, data)
        and now >= lastApproachCut.started and now - lastApproachCut.started < stationaryCycle then
        active = lastApproachCut
    end
    if lastApproachCut and (not sameDrive(lastApproachCut, data) or data.mode ~= 'redline'
        or data.rpm <= movingRpm - movingDrop - 0.03) then
        lastApproachCut = nil
    end
    if active and active.mode ~= data.mode and sameDrive(active, data) then
        local sharedPulse = freeRevModes[data.mode] and freeRevModes[active.mode]
        if (data.mode == 'airborne' or sharedPulse) and active.entryRpm >= stationaryRpm then
            if active.mode == 'redline' then
                active.started = active.started + active.lastCycle * movingCycle
                active.lastCycle = 0
                limiter.movingVehicle = nil
                limiter.stationaryVehicle = data.vehicle
            end
            active.mode, active.pedalCut = data.mode, false
            if firstGear then active.speed, active.acceleratingInFirst = data.speed, false end
        elseif data.mode == 'road_redline' and (active.mode == 'top_speed' or active.mode == 'airborne') then
            active.mode, active.entryRpm = data.mode, math.min(1, data.rpm)
        end
    end
    if active and not matching(active, data) then
        if not sameDrive(active, data) then ceilingObservation = nil end
        clear(now)
        return data.mode == 'road_redline' or data.mode == 'airborne' or firstGear
    end
    return true
end

local function observingPlateau(data, now)
    if data.mode == 'road_redline' or (active and active.mode == 'top_speed') then
        ceilingObservation = nil
    elseif data.ceilingEligible and now >= rearmAt and data.rpm <= 1.05 and
        (data.rpm >= minRpm or (active and active.mode == 'redline' and active.entryRpm >= minRpm
            and data.rpm >= active.entryRpm - movingDrop - 0.01)) then
        if not ceilingObservation or not sameDrive(ceilingObservation, data) then
            ceilingObservation = { vehicle = data.vehicle, netId = data.netId, model = data.model,
                gear = data.gear }
        end
        if plateauHeld(ceilingObservation, data.speed, now) then
            if active then clear(now) end
            data.mode = 'top_speed'
            ceilingObservation = nil
        elseif data.mode == 'top_speed' then
            return true
        end
    else
        ceilingObservation = nil
    end
    return false
end

local function applyPulse(data, now, oneShot)
    local redline = data.mode == 'redline'
    local firstGear = data.mode == 'first_gear_redline'
    local elapsed = now - active.started
    if oneShot and elapsed >= movingCut then
        clear(now)
        return 0
    end
    local period = redline and movingCycle or stationaryCycle
    local cycle, phase = math.floor(elapsed / period), elapsed % period
    local cutting = phase < (redline and movingCut or stationaryCut)
    if redline and cutting and cycle ~= active.lastCycle then
        if data.rpm < movingRpm then clear(now); return 0 end
        active.entryRpm = math.min(1, data.rpm)
    end
    limiter.topSpeedVehicle = (data.ceilingEligible or data.mode == 'road_redline') and active.vehicle or nil
    if data.mode == 'stationary' then
        active.pedalCut = cutting
        if cutting then DisableControlAction(0, 71, true) end
    end
    if cutting then
        if oneShot then lastApproachCut = active end
        if firstGear and cycle ~= active.lastCycle then
            active.acceleratingInFirst = data.lowerGear and data.speed > active.speed + 0.02
            active.speed = data.speed
        end
        if not (firstGear and active.acceleratingInFirst) then
            local targetRpm = active.entryRpm - (redline and movingDrop or stationaryDrop)
            SetVehicleCurrentRpm(active.vehicle, math.min(data.rpm, targetRpm))
        end
        if cycle ~= active.lastCycle then
            click(active.vehicle, now)
            if redline or cycle % popEveryCycles == 0 then
                TriggerEvent(redline and 'm3gtrheat:movingLimiterPop' or 'm3gtrheat:stationaryLimiterPop', active.vehicle, data.mode)
            end
        end
        active.lastCycle = cycle
    end
    return 0
end

local function tick(now)
    if lastTick and now - lastTick > 500 then
        lastApproachCut = nil
        clear(now)
        ceilingObservation = nil
        rearmAt, nextAudioAttempt = now + rearmMs, now
    end
    lastTick = now
    if not next(client.models) then return 250 end
    local data, pollMs = sample(now)
    if not data then
        lastApproachCut, ceilingObservation = nil, nil
        clear(now)
        return pollMs or 150
    end
    if lostCeiling then
        if data.mode ~= 'road_redline' and data.mode ~= 'airborne' and sameDrive(lostCeiling, data)
            and data.speed < lostCeiling.speed - 0.1 then
            return 0
        end
        lostCeiling = nil
    end
    if not transitionMode(data, now) or observingPlateau(data, now) then return 0 end

    local redline = data.mode == 'redline'
    local oneShot = redline and (data.lowerGear or data.ceilingEligible)
    if active then
        local drop = redline and movingDrop or stationaryDrop
        if data.rpm < active.entryRpm - drop - 0.05 or data.rpm > 1.05 then
            clear(now); return 0
        end
        if active.mode == 'top_speed' and data.speed < active.speed - releaseDrop then clear(now, true); return 0 end
        if active.mode == 'top_speed' and data.speed > active.speed + releaseDrop then clear(now); return 0 end
    else
        if oneShot and lastApproachCut then return 0 end
        if data.mode == 'top_speed' and now < rearmAt then return 100 end
        local threshold = data.mode == 'top_speed' and minRpm or redline and movingRpm or stationaryRpm
        if data.rpm < threshold or data.rpm > 1.05 then
            clear(now)
            return data.mode == 'top_speed' and 100 or 0
        end
        if not candidate or not matching(candidate, data) then
            candidate = {
                vehicle = data.vehicle, netId = data.netId, model = data.model,
                gear = data.gear, mode = data.mode, since = now,
            }
        end
        if not redline and data.mode ~= 'top_speed' and now - candidate.since < stationaryDwell then
            return 0
        end
        active = candidate
        active.speed = data.speed
        active.since = nil
        if redline then
            limiter.movingVehicle = data.vehicle
        else
            limiter.stationaryVehicle = data.vehicle
        end
        active.started, active.lastCycle, active.entryRpm = now, -1, math.min(1, data.rpm)
        candidate = nil
    end

    return applyPulse(data, now, oneShot)
end

client.onModelsChanged(function(models)
    if active and not models[active.model] then clear(client.now()) end
    if candidate and not models[candidate.model] then candidate = nil end
    if ceilingObservation and not models[ceilingObservation.model] then ceilingObservation = nil end
    if lastApproachCut and not models[lastApproachCut.model] then lastApproachCut = nil end
    if lostCeiling and not models[lostCeiling.model] then lostCeiling = nil end
end)

CreateThread(function()
    while not stopped do Wait(tick(client.now())) end
end)

AddEventHandler('onClientResourceStop', function(name)
    if name == resource then
        stopped = true
        clear(client.now())
    end
end)
