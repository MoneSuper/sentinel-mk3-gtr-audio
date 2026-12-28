local config = M3GTRHeat
local client = M3GTRHeatClient
local limiter = client.limiter
local clamp, setting, nativeBool = client.clamp, client.setting, client.nativeBool
local audio = client.audio
local auxiliary, effects = audio.auxiliary, audio.effects

local tracked, sounds = {}, {}
local gearboxSounds = {}
local popSounds = {}
local hasModels = false
local nextDiscovery = 0
local distanceSquared = setting(config.audibleDistance, 45, 0, 1000) ^ 2
local pollInterval = math.floor(setting(config.pollIntervalMs, 80, 1, 10000))
local discoveryInterval = setting(config.discoveryIntervalMs, 750, 1, 60000)
local maxTracked = math.floor(setting(config.maxTrackedVehicles, 16, 0, 256))
local warmupMs = setting(config.trackingWarmupMs, 400, 0, 60000)
local shiftCooldown = setting(config.shiftCooldownMs, 220, 0, 60000)

local popConfig = config.pops or {}
local drivingLimiterInterval = setting(popConfig.drivingLimiterIntervalMs, 500, 0, 10000)
local requestedPopDb = setting(popConfig.volumeDb, 0, -12, 6)
local popGainDb = requestedPopDb < 0 and math.ceil(requestedPopDb - 0.5) or math.floor(requestedPopDb + 0.5)
local popEvent = popGainDb == 0 and 'POP'
    or ('POP_GAIN_%s%d'):format(popGainDb < 0 and 'M' or 'P', math.abs(popGainDb))
local popMinRpm = setting(popConfig.minRpm, 0.55, 0.3, 1.0)
local popMinThrottle = setting(popConfig.minThrottle, 0.35, 0.15, 1.0)
local popReleaseThrottle = setting(popConfig.releaseThrottle, 0.1, 0.0, popMinThrottle - 0.05)
local popCooldownMs = setting(popConfig.cooldownMs, 700, 250, 10000)
local popBurstCount = math.floor(setting(popConfig.burstCount, 3, 1, 4))
local popBurstIntervalMs = setting(popConfig.burstIntervalMs, 120, 80, 1000)

local tuning = config.gearbox or {}
local boostDb = setting(tuning.volumeDb, 0, -12, 12)
local boostGain = 10.0 ^ (boostDb / 20.0)
local fadeInMs = setting(tuning.fadeInMs, 1200, 0, 60000)
local fadeOutMs = setting(tuning.fadeOutMs, 350, 0, 60000)
local minimumSpeed = setting(tuning.minimumSpeed, 0.5, 0, 100)
local speedSpan = math.max(0.001, setting(tuning.fullVolumeSpeed, 2, 0, 100) - minimumSpeed)
local rpmPerSpeed = setting(tuning.finalDriveRatio, 3.16, 0.01, 100) * 60.0
    / (2.0 * math.pi * setting(tuning.effectiveWheelRadius, 0.3305, 0.01, 10))
local filterRate = -2.0 * math.pi * setting(tuning.rpmFilterHz, 2, 0, 100) / 1000.0
local gearGains = { [0] = setting(tuning.reverseGain, 0.65, 0, 1) }
local referenceRpm = { [0] = setting(tuning.reverseReferenceRpm, 4500, 1, 100000) }
local forwardRpm = type(tuning.referenceRpm) == 'table' and tuning.referenceRpm or {}
local forwardGains = type(tuning.gearGains) == 'table' and tuning.gearGains or {}
for gear = 1, math.min(#forwardRpm, 6) do
    referenceRpm[gear] = setting(forwardRpm[gear], 4500, 1, 100000)
    gearGains[gear] = setting(forwardGains[gear], 0, 0, 1)
end
local pitchScaleByModel = {}
if type(tuning.pitchScaleByModel) == 'table' then
    for model, value in pairs(tuning.pitchScaleByModel) do
        local scale = tonumber(value)
        if type(model) == 'string' and model:match('^[%w_]+$') and client.finite(scale) then
            pitchScaleByModel[joaat(model:lower()) & 0xFFFFFFFF] = clamp(scale, 0.5, 2.0)
        end
    end
end

local function stopNativeSound(voices, vehicle)
    local entry = voices[vehicle]
    if not entry then return end
    audio.release(entry.id)
    voices[vehicle] = nil
end

local function cleanOneShots(voices, now, timeout)
    for vehicle, entry in pairs(voices) do
        local finished = audio.finished(entry.id)
        if finished or now - entry.started > timeout then
            audio.release(entry.id, finished)
            voices[vehicle] = nil
        end
    end
end

local function cancelPopBurst(previous)
    previous.popRemaining, previous.nextPopAt, previous.popExpires = 0, nil, nil
end

local function resetPops(vehicle, previous)
    stopNativeSound(popSounds, vehicle)
    if previous then
        cancelPopBurst(previous)
        previous.popArmed, previous.popThrottle, previous.popRpm = false, nil, nil
    end
end

local function forgetVehicle(vehicle)
    stopNativeSound(sounds, vehicle)
    stopNativeSound(gearboxSounds, vehicle)
    stopNativeSound(popSounds, vehicle)
    tracked[vehicle] = nil
end

local function vehicleDistanceSquared(vehicle, playerPosition)
    local offset = GetEntityCoords(vehicle, false) - playerPosition
    return offset.x * offset.x + offset.y * offset.y + offset.z * offset.z
end

local function nearer(a, b)
    if a.distance == b.distance then return a.vehicle < b.vehicle end
    return a.distance < b.distance
end

local function discover(now, playerPosition)
    local candidates = {}
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        if nativeBool(DoesEntityExist(vehicle)) then
            local model = GetEntityModel(vehicle) & 0xFFFFFFFF
            if client.models[model] then
                local distance = vehicleDistanceSquared(vehicle, playerPosition)
                if distance <= distanceSquared then
                    candidates[#candidates + 1] = { vehicle = vehicle, distance = distance, model = model }
                end
            end
        end
    end
    if #candidates > maxTracked then table.sort(candidates, nearer) end
    local found = {}
    for index = 1, math.min(#candidates, maxTracked) do
        local item = candidates[index]
        local vehicle = item.vehicle
        found[vehicle] = true
        if tracked[vehicle] and tracked[vehicle].model ~= item.model then forgetVehicle(vehicle) end
        if not tracked[vehicle] then
            tracked[vehicle] = {
                model = item.model, gear = GetVehicleCurrentGear(vehicle),
                warmupUntil = now + warmupMs, lastShift = now,
            }
        end
    end
    for vehicle in pairs(tracked) do
        if not found[vehicle] then forgetVehicle(vehicle) end
    end
end

local function playShift(vehicle, up, now)
    if not auxiliary.ready then return end
    stopNativeSound(sounds, vehicle)
    local id = audio.play(vehicle, up and 'UPSHIFT' or 'DOWNSHIFT', 'm3gtrheat_gearshifts')
    if not id then return end
    sounds[vehicle] = { id = id, started = now }
end

local function isReversing(gear, throttle, forwardSpeed)
    return gear < 0 or (gear == 0 and (forwardSpeed < -0.1 or throttle < -0.1))
end

local function beginPopBurst(previous, now, reason)
    if (previous.popRemaining or 0) > 0 then return end
    if previous.lastPopBurst and now - previous.lastPopBurst < popCooldownMs then return end
    previous.lastPopBurst = now
    if not effects.ready then return end
    previous.popReason = reason
    previous.popRemaining, previous.nextPopAt = popBurstCount, now
    previous.popExpires = now + (popBurstCount - 1) * popBurstIntervalMs + 500
end

local function playPopHit(vehicle, now, event, reason)
    stopNativeSound(popSounds, vehicle)
    local id = audio.playEffect(vehicle, 'M3GTRHEAT_' .. event)
    if not id then return false end
    popSounds[vehicle] = { id = id, started = now }
    TriggerEvent('m3gtrheat:popPlayed', vehicle, reason)
    return true
end

local function playPendingPop(vehicle, previous, now)
    if (previous.popRemaining or 0) <= 0 or now < previous.nextPopAt then return end
    if now > previous.popExpires or not playPopHit(vehicle, now, popEvent, previous.popReason) then
        cancelPopBurst(previous)
        return
    end
    previous.popRemaining = previous.popRemaining - 1
    previous.nextPopAt = now + popBurstIntervalMs
end

local function playLimiterPop(vehicle, reason)
    if not config.popsEnabled then return end
    local now = client.now()
    if not tracked[vehicle] and hasModels then discover(now, GetEntityCoords(PlayerPedId(), false)) end
    local previous = tracked[vehicle]
    if not previous or not audio.request(effects, now) then return end
    cancelPopBurst(previous)
    local driving = reason == 'moving_limiter' or reason == 'top_speed_limiter'
    local last = previous.lastDrivingLimiterPop
    if driving and last and now >= last and now - last < drivingLimiterInterval then return end
    if playPopHit(vehicle, now, 'STATIONARY_POP', reason) and driving then
        previous.lastDrivingLimiterPop = now
    end
end

AddEventHandler('m3gtrheat:stationaryLimiterPop', function(vehicle, mode)
    if limiter.stationaryVehicle == vehicle then
        local reason = mode == 'airborne' and 'airborne_limiter'
            or mode == 'first_gear_redline' and 'first_gear_limiter'
            or limiter.topSpeedVehicle == vehicle and 'top_speed_limiter' or 'stationary_limiter'
        playLimiterPop(vehicle, reason)
    end
end)

AddEventHandler('m3gtrheat:movingLimiterPop', function(vehicle)
    if limiter.topSpeedVehicle == vehicle then
        playLimiterPop(vehicle, 'top_speed_limiter')
    elseif limiter.movingVehicle == vehicle then
        playLimiterPop(vehicle, 'moving_limiter')
    end
end)

local function updatePops(vehicle, gear, now, previous, throttle, forwardSpeed)
    if isReversing(gear, throttle, forwardSpeed) then
        resetPops(vehicle, previous)
        return
    end
    local rpm = clamp(GetVehicleCurrentRpm(vehicle), 0.0, 1.0)
    throttle = clamp(throttle, 0.0, 1.0)
    local topSpeedCut = limiter.topSpeedVehicle == vehicle
    if limiter.stationaryVehicle == vehicle or topSpeedCut then
        throttle = math.max(GetControlNormal(0, 71), GetDisabledControlNormal(0, 71))
    end
    if rpm < 0.25 or now < previous.warmupUntil then
        cancelPopBurst(previous)
        previous.popArmed = false
    else
        if throttle >= popMinThrottle and (topSpeedCut or
            (previous.popThrottle and previous.popThrottle < popMinThrottle)) then
            cancelPopBurst(previous)
        end
        local release = previous.popArmed and previous.popThrottle
            and previous.popThrottle > popReleaseThrottle and throttle <= popReleaseThrottle
        local recentHighRpm = math.max(previous.popRpm or 0.0, rpm) >= popMinRpm
        local lift = release and recentHighRpm
        local shift = previous.gear >= 1 and gear >= 1 and previous.gear ~= gear
            and previous.popRpm ~= nil and recentHighRpm
        if release then previous.popArmed = false end
        if lift or shift then
            beginPopBurst(previous, now, lift and shift and 'lift+shift' or lift and 'lift' or 'shift')
        end
        if rpm >= popMinRpm and throttle >= popMinThrottle then previous.popArmed = true end
        playPendingPop(vehicle, previous, now)
    end
    previous.popRpm, previous.popThrottle = rpm, throttle
end

local function advanceGearboxGain(entry, now)
    local progress = entry.fadeDuration <= 0 and 1.0
        or clamp((now - entry.fadeStarted) / entry.fadeDuration, 0.0, 1.0)
    entry.gain = entry.fadeStartGain + (entry.targetGain - entry.fadeStartGain) * progress
end

local function updateGearbox(vehicle, gear, now, previous, throttle, forwardSpeed)
    if not auxiliary.ready or gear < 0 or (gear > 0 and #referenceRpm == 0) then
        stopNativeSound(gearboxSounds, vehicle)
        return
    end
    local reverse = gear == 0
    local speed = reverse and -forwardSpeed or GetEntitySpeed(vehicle)
    if speed <= minimumSpeed or (reverse and not tuning.reverseEnabled) then
        stopNativeSound(gearboxSounds, vehicle)
        previous.shaftRpm, previous.shaftUpdated = nil, nil
        return
    end
    local selectedGear = math.min(gear, #referenceRpm)
    local gearGain = gearGains[selectedGear]
    local speedGain = clamp((speed - minimumSpeed) / speedSpan, 0.0, 1.0)
    local targetGain = gearGain * speedGain
    local entry = gearboxSounds[vehicle]
    if entry and ((entry.gear == 0) ~= reverse) then
        stopNativeSound(gearboxSounds, vehicle)
        entry = nil
    end
    if previous.reverseProfile ~= reverse then
        previous.shaftRpm, previous.shaftUpdated = nil, nil
        previous.reverseProfile = reverse
    end
    if entry then advanceGearboxGain(entry, now) end
    local retained = entry
    if entry and (audio.finished(entry.id) or (gearGain > 0.0 and entry.gear ~= selectedGear)) then
        stopNativeSound(gearboxSounds, vehicle)
        entry = nil
    end
    if not entry then
        if targetGain <= 0.0 then return end
        local id = audio.play(vehicle, reverse and 'REVERSE' or 'GEAR_' .. selectedGear, 'm3gtrheat_gearbox')
        if not id then return end
        entry = {
            id = id, gear = selectedGear,
            gain = retained and retained.gain or 0.0,
            fadeStartGain = retained and retained.fadeStartGain or 0.0,
            targetGain = retained and retained.targetGain or 0.0,
            fadeStarted = retained and retained.fadeStarted or now,
            fadeDuration = retained and retained.fadeDuration or 0,
        }
        gearboxSounds[vehicle] = entry
    end
    if targetGain ~= entry.targetGain then
        entry.fadeStartGain = entry.gain
        entry.targetGain = targetGain
        entry.fadeStarted = now
        entry.fadeDuration = targetGain > entry.gain and fadeInMs or fadeOutMs
        advanceGearboxGain(entry, now)
    end
    if targetGain <= 0.0 and entry.gain <= 0.0 then
        stopNativeSound(gearboxSounds, vehicle)
        return
    end
    local shaftRpm = speed * rpmPerSpeed * (pitchScaleByModel[previous.model] or 1.0)
    local dt = previous.shaftUpdated and clamp(now - previous.shaftUpdated, 0, 500) or 0
    local alpha = 1.0 - math.exp(filterRate * dt)
    previous.shaftRpm = previous.shaftRpm and previous.shaftRpm + alpha * (shaftRpm - previous.shaftRpm) or shaftRpm
    previous.shaftUpdated = now
    local toneRatio = previous.shaftRpm / referenceRpm[entry.gear]
    local load = clamp(reverse and math.abs(throttle) or throttle, 0.0, 1.0)
    SetVariableOnSound(entry.id, 'm3gtrheat_tone_pitch', clamp(toneRatio, 0.05, 4.0))
    SetVariableOnSound(entry.id, 'm3gtrheat_noise_pitch', clamp(0.9 + 0.1 * toneRatio, 0.9, 1.1))
    SetVariableOnSound(entry.id, 'm3gtrheat_load', load)
    SetVariableOnSound(entry.id, 'm3gtrheat_gain', clamp(entry.gain * boostGain, 0.0, 4.0))
end

if not config.gearshiftsEnabled and not config.gearboxEnabled and not config.popsEnabled then return end

client.onModelsChanged(function(models)
    hasModels = next(models) ~= nil
    for vehicle, previous in pairs(tracked) do
        if not models[previous.model] then forgetVehicle(vehicle) end
    end
    nextDiscovery = 0
end)

local function updateVehicle(vehicle, previous, position, now)
    if not nativeBool(DoesEntityExist(vehicle)) or (GetEntityModel(vehicle) & 0xFFFFFFFF) ~= previous.model
        or vehicleDistanceSquared(vehicle, position) > distanceSquared then
        forgetVehicle(vehicle)
        return
    end

    local gear = GetVehicleCurrentGear(vehicle)
    if not nativeBool(GetIsVehicleEngineRunning(vehicle)) then
        previous.gear = gear
        previous.warmupUntil = now + warmupMs
        previous.shaftRpm, previous.shaftUpdated = nil, nil
        stopNativeSound(sounds, vehicle)
        stopNativeSound(gearboxSounds, vehicle)
        resetPops(vehicle, previous)
        return
    end

    if config.gearshiftsEnabled and previous.gear >= 1 and gear >= 1 and previous.gear ~= gear
        and now >= previous.warmupUntil and now - previous.lastShift >= shiftCooldown then
        playShift(vehicle, gear > previous.gear, now)
        previous.lastShift = now
    end
    if config.popsEnabled or config.gearboxEnabled then
        local throttle = GetVehicleThrottleOffset(vehicle)
        local forwardSpeed = gear == 0 and GetEntitySpeedVector(vehicle, true).y
        if config.popsEnabled then updatePops(vehicle, gear, now, previous, throttle, forwardSpeed) end
        if config.gearboxEnabled then updateGearbox(vehicle, gear, now, previous, throttle, forwardSpeed) end
    end
    previous.gear = gear
end

CreateThread(function()
    while true do
        local now = client.now()
        if hasModels and (next(tracked) or now >= nextDiscovery) then
            local position = GetEntityCoords(PlayerPedId(), false)
            if now >= nextDiscovery then
                discover(now, position)
                nextDiscovery = now + discoveryInterval
            end
            if next(tracked) then
                if config.gearshiftsEnabled or config.gearboxEnabled then audio.request(auxiliary, now) end
                if config.popsEnabled then audio.request(effects, now) end
            end
            for vehicle, previous in pairs(tracked) do
                updateVehicle(vehicle, previous, position, now)
            end
        end
        cleanOneShots(sounds, now, 3000)
        cleanOneShots(popSounds, now, 1500)
        Wait(hasModels and pollInterval or 1000)
    end
end)
