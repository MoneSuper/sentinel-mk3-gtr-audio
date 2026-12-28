local client = M3GTRHeatClient
local audio = {
    auxiliary = { path = 'DLC_M3GTRHEAT/M3GTRHEAT_AUX', ready = false },
    effects = { path = 'DLC_M3GTRHEAT/M3GTRHEAT_FX', ready = false },
}
client.audio = audio

local owned = {}
local stopping = false

function audio.request(bank, now)
    if stopping then return false end
    if bank.ready then return true end
    if bank.retryAt and now < bank.retryAt then return false end
    bank.started = bank.started or now
    bank.requested = true
    bank.ready = client.nativeBool(RequestScriptAudioBank(bank.path, false))
    if bank.ready then
        bank.started, bank.retryAt = nil, nil
    elseif now - bank.started >= 5000 then
        bank.started, bank.retryAt = nil, now + 30000
        print(('[m3gtrheat] Could not load %s. Retrying in 30 seconds.'):format(bank.path))
    end
    return bank.ready
end

function audio.play(vehicle, event, soundset)
    if stopping then return end
    local id = GetSoundId()
    if type(id) ~= 'number' or id < 0 then return end
    owned[id] = true
    PlaySoundFromEntity(id, event, vehicle, soundset, false, 0)
    return id
end

function audio.playEffect(vehicle, event)
    if not audio.effects.ready then return end
    return audio.play(vehicle, event, 'm3gtrheat_fx')
end

function audio.finished(id)
    return not owned[id] or client.nativeBool(HasSoundFinished(id))
end

function audio.release(id, finished)
    if not owned[id] then return end
    owned[id] = nil
    if not finished then StopSound(id) end
    ReleaseSoundId(id)
end

AddEventHandler('onClientResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    stopping = true
    for id in pairs(owned) do audio.release(id) end
    for _, bank in ipairs({ audio.auxiliary, audio.effects }) do
        if bank.requested then ReleaseNamedScriptAudioBank(bank.path) end
    end
end)
