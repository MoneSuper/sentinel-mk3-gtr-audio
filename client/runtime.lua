local client = { limiter = {}, models = {} }
M3GTRHeatClient = client

function client.nativeBool(value)
    return value == true or (type(value) == 'number' and value ~= 0)
end

function client.finite(value)
    return type(value) == 'number' and value == value and math.abs(value) < math.huge
end

function client.clamp(value, lower, upper)
    return math.max(lower, math.min(upper, value))
end

function client.setting(value, fallback, lower, upper)
    value = tonumber(value)
    return client.clamp(client.finite(value) and value or fallback, lower, upper)
end

local lastTimer, epoch = 0, 0
function client.now()
    local timer = GetGameTimer() & 0xFFFFFFFF
    if timer < lastTimer then epoch = epoch + 0x100000000 end
    lastTimer = timer
    return epoch + timer
end

local receivedModels = false
local listeners = {}

function client.onModelsChanged(listener)
    listeners[#listeners + 1] = listener
    if receivedModels then
        listener(client.models)
    elseif #listeners == 1 then
        CreateThread(function()
            while not receivedModels do
                TriggerServerEvent('m3gtrheat:requestGearshiftModels')
                Wait(3000)
            end
        end)
    end
end

RegisterNetEvent('m3gtrheat:gearshiftModels', function(list)
    if source ~= 65535 or type(list) ~= 'table' then return end
    local nextModels = {}
    for _, hash in ipairs(list) do
        if client.finite(hash) and hash >= -0x80000000 and hash <= 0xFFFFFFFF and hash % 1 == 0 then
            nextModels[hash & 0xFFFFFFFF] = true
        end
    end
    receivedModels, client.models = true, nextModels
    for _, listener in ipairs(listeners) do listener(nextModels) end
end)
