local resourceName = GetCurrentResourceName()
local modelEvent = 'm3gtrheat:gearshiftModels'
local config = M3GTRHeat
local helpersEnabled = config.gearshiftsEnabled or config.gearboxEnabled or config.popsEnabled
    or (config.topSpeedLimiter and config.topSpeedLimiter.enabled == true)
    or (config.stationaryLimiter and config.stationaryLimiter.enabled == true)
    or (config.movingLimiter and config.movingLimiter.enabled == true)
local discover = helpersEnabled and config.autoDiscoverModels
local models, enabledModels = {}, {}
local signature
local rescanPending = false
local resourceModels, changedResources = {}, {}
local fullScan = true
local requestTimes = {}
local warnings = {}

local function warnOnce(key, message)
    if warnings[key] then return end
    warnings[key] = true
    print(('[m3gtrheat] %s'):format(message))
end

local function trim(value)
    return (value:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function numericHash(value)
    if type(value) ~= 'number' or value < -0x80000000 or value > 0xFFFFFFFF then return end
    local integer = math.tointeger(value)
    if integer then return integer & 0xFFFFFFFF end
end

local function modelHash(value)
    if type(value) == 'number' then return numericHash(value) end
    if type(value) == 'string' and value:match('^[%w_]+$') then
        return joaat(value:lower()) & 0xFFFFFFFF
    end
end

local function vehicleDefinitions(xml)
    xml = xml:gsub('<!%-%-.-%-%->', '')
    local stack, definitions = {}, {}
    local current
    local cursor = 1
    while true do
        local first, last, closing, tag, tail = xml:find('<(%/?)([%w_:]+)(.-)>', cursor)
        if not first then break end
        if closing == '/' then
            if stack[#stack] ~= tag then return nil end
            if current and #stack >= 3 and stack[#stack - 1] == 'Item'
                and stack[#stack - 2] == 'InitDatas' then
                if tag == 'modelName' or tag == 'audioNameHash' then
                    current[tag] = trim(xml:sub(cursor, first - 1)):lower()
                end
            end
            if tag == 'Item' and stack[#stack - 1] == 'InitDatas' then
                if current and current.modelName then
                    definitions[#definitions + 1] = current
                end
                current = nil
            end
            stack[#stack] = nil
        elseif not tail:match('/%s*$') then
            if tag == 'Item' and stack[#stack] == 'InitDatas' then current = {} end
            stack[#stack + 1] = tag
        end
        cursor = last + 1
    end
    if #stack > 0 then return nil end
    return definitions
end

local function pathIsSafe(path)
    return type(path) == 'string' and not path:find('..', 1, true)
        and not path:find(':', 1, true) and not path:find('@', 1, true)
        and path:sub(1, 1) ~= '/' and path:sub(1, 1) ~= '\\'
end

local function globMatches(name, glob)
    local pattern = glob:gsub('([%^%$%(%)%%%.%[%]%+%-])', '%%%1')
        :gsub('%*', '.*'):gsub('%?', '.')
    return name:match('^' .. pattern .. '$') ~= nil
end

local function expandPath(resource, path)
    if not pathIsSafe(path) then return {} end
    path = path:gsub('\\', '/'):gsub('^%./', '')
    if not path:find('[%*%?]') then return { path } end
    if type(io.readdir) ~= 'function' then
        warnOnce(resource .. ':glob', resource .. ' uses wildcard vehicle metadata; add explicit models in shared/config.lua on this server build.')
        return {}
    end
    local segments, found = {}, {}
    for part in path:gmatch('[^/]+') do segments[#segments + 1] = part end
    local examined = 0
    local function list(relative)
        local ok, directory = pcall(io.readdir, '@' .. resource .. '/' .. relative)
        if not ok or not directory then return {} end
        local entries = {}
        pcall(function()
            for entry in directory:lines() do
                examined = examined + 1
                if examined > 5000 then break end
                if entry ~= '.' and entry ~= '..' and not entry:find('[/\\]') then
                    entries[#entries + 1] = entry
                end
            end
        end)
        directory:close()
        return entries
    end
    local function visit(prefix, index, depth)
        if depth > 8 or examined > 5000 or #found >= 256 then return end
        if index > #segments then found[#found + 1] = prefix return end
        local segment = segments[index]
        if segment == '**' then
            visit(prefix, index + 1, depth)
            for _, entry in ipairs(list(prefix)) do
                visit(prefix == '' and entry or prefix .. '/' .. entry, index, depth + 1)
            end
        elseif segment:find('[%*%?]') then
            for _, entry in ipairs(list(prefix)) do
                if globMatches(entry, segment) then
                    visit(prefix == '' and entry or prefix .. '/' .. entry, index + 1, depth + 1)
                end
            end
        else
            visit(prefix == '' and segment or prefix .. '/' .. segment, index + 1, depth + 1)
        end
    end
    visit('', 1, 0)
    if examined > 5000 or #found >= 256 then
        warnOnce(resource .. ':limit', resource .. ' vehicle metadata discovery limit reached; use explicit models in shared/config.lua.')
    end
    return found
end

local function collectFile(resource, file, assignments)
    local xml = LoadResourceFile(resource, file)
    if not xml then return end
    local definitions = vehicleDefinitions(xml)
    if not definitions then
        warnOnce(resource .. ':' .. file, 'Could not parse ' .. resource .. '/' .. file .. '. Check the vehicle metadata or set a model override.')
        return
    end
    for _, definition in ipairs(definitions) do
        local hash = modelHash(definition.modelName)
        if hash then
            assignments[#assignments + 1] = {
                hash = hash, name = definition.modelName, matches = definition.audioNameHash == 'm3gtrheat',
            }
        end
    end
end

local function collectResource(resource)
    if GetResourceState(resource) ~= 'started' then return end
    local loadedFiles, assignments = {}, {}
    for index = 0, GetNumResourceMetadata(resource, 'data_file') - 1 do
        if GetResourceMetadata(resource, 'data_file', index) == 'VEHICLE_METADATA_FILE' then
            local raw = GetResourceMetadata(resource, 'data_file_extra', index)
            local ok, path = pcall(json.decode, raw or '')
            if ok and type(path) == 'string' then
                for _, file in ipairs(expandPath(resource, path)) do
                    if not loadedFiles[file] then
                        loadedFiles[file] = true
                        collectFile(resource, file, assignments)
                    end
                end
            end
        end
    end
    if #assignments > 0 then return assignments end
end

local function updateDiscovery()
    local changed = fullScan
    if fullScan then
        resourceModels = {}
        for index = 0, GetNumResources() - 1 do
            local resource = GetResourceByFindIndex(index)
            if resource then resourceModels[resource] = collectResource(resource) end
        end
    else
        for resource in pairs(changedResources) do
            local assignments = collectResource(resource)
            if assignments or resourceModels[resource] then changed = true end
            resourceModels[resource] = assignments
        end
    end
    fullScan, changedResources = false, {}
    return changed
end

local function refreshModels()
    rescanPending = false
    if discover and not updateDiscovery() then return end

    local matches, other, enabled = {}, {}, {}
    for _, assignments in pairs(resourceModels) do
        for _, assignment in ipairs(assignments) do
            if assignment.matches then
                matches[assignment.hash] = assignment.name
            else
                other[assignment.hash] = true
            end
        end
    end
    for hash, name in pairs(matches) do
        if other[hash] then
            warnOnce('conflict:' .. hash, 'Multiple audio assignments found for ' .. name .. '. Set a model override to resolve the conflict.')
        else
            enabled[hash] = true
        end
    end
    if helpersEnabled then
        for name, value in pairs(config.models or {}) do
            local hash = modelHash(name)
            if hash then enabled[hash] = value == true end
        end
    end
    local nextModels = {}
    for hash, value in pairs(enabled) do
        if value then nextModels[#nextModels + 1] = hash end
    end
    table.sort(nextModels)
    local nextSignature = table.concat(nextModels, ',')
    if nextSignature ~= signature then
        signature, models, enabledModels = nextSignature, nextModels, enabled
        TriggerClientEvent(modelEvent, -1, models)
    end
end

local function queueRefresh(resource)
    if resource then
        changedResources[resource] = true
    else
        fullScan = true
    end
    if rescanPending then return end
    rescanPending = true
    SetTimeout(300, refreshModels)
end

if discover then
    AddEventHandler('onResourceStart', queueRefresh)
    AddEventHandler('onResourceStop', function(stopped)
        if stopped ~= resourceName then queueRefresh(stopped) end
    end)
    AddEventHandler('onResourceListRefresh', function() queueRefresh() end)
end

RegisterNetEvent('m3gtrheat:requestGearshiftModels', function()
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local now = os.time()
    if requestTimes[player] and now - requestTimes[player] < 2 then return end
    requestTimes[player] = now
    TriggerClientEvent(modelEvent, player, models)
end)
AddEventHandler('playerDropped', function()
    local player = tonumber(source)
    if player then requestTimes[player] = nil end
end)

exports('IsAudioModel', function(value)
    local hash = numericHash(value)
    return hash ~= nil and enabledModels[hash] == true
end)

queueRefresh()
