local resourceName = GetCurrentResourceName()
local stashes = {}
local placementState
local activePromptStashId
local activeTextUiOwner
local activeTextUiText
local stashUiOpen = false

local function notify(description, notifyType)
    lib.notify({
        description = description,
        type = notifyType or 'inform',
    })
end

local function deleteEntitySafe(entity)
    if entity and entity ~= 0 and DoesEntityExist(entity) then
        SetEntityAsMissionEntity(entity, true, true)
        DeleteEntity(entity)
    end
end

local function trim(value)
    if type(value) ~= 'string' then return value end
    return (value:gsub('^%s*(.-)%s*$', '%1'))
end

local function getModelHash(model)
    if not model or model == '' then return nil end

    local modelHash = type(model) == 'number' and model or joaat(model)

    if not IsModelInCdimage(modelHash) or not IsModelValid(modelHash) then
        return nil
    end

    return modelHash
end

local function openStash(stash)
    if not stash or not stash.id then return end

    local passcode

    if stash.hasPasscode then
        local input = lib.inputDialog(('Open %s'):format(stash.label), {
            {
                type = 'input',
                label = 'Passcode',
                required = true,
                password = true,
                minLength = 4,
                maxLength = 24,
            }
        })

        if not input then return end

        passcode = trim(input[1])

        if not passcode or passcode == '' then
            notify('You need to enter the passcode.', 'error')
            return
        end
    end

    local success, response = lib.callback.await('bs_stashes:server:requestOpenStash', false, stash.id, passcode)

    if not success then
        notify(response or 'Unable to open that stash.', 'error')
    end
end

local function round(value, precision)
    local power = 10 ^ (precision or 0)
    return math.floor((value * power) + 0.5) / power
end

local function getStashDistance(stash)
    if not stash or not cache or not cache.ped then return nil end

    local playerCoords = GetEntityCoords(cache.ped)
    local stashCoords = vec3(stash.coords.x + 0.0, stash.coords.y + 0.0, stash.coords.z + 0.0)

    return #(playerCoords - stashCoords)
end

local function getStashUiPayload()
    local data = {}
    local summary = {
        total = 0,
        locked = 0,
        refrigerated = 0,
        nearby = 0,
    }

    for _, stash in pairs(stashes) do
        local playerDistance = getStashDistance(stash) or 0.0
        local maxOpenDistance = (stash.distance or Config.Zone.distance) + (Config.Zone.openBuffer or 0.0)
        local isNearby = playerDistance <= maxOpenDistance

        summary.total = summary.total + 1

        if stash.hasPasscode then
            summary.locked = summary.locked + 1
        end

        if stash.isRefrigerator then
            summary.refrigerated = summary.refrigerated + 1
        end

        if isNearby then
            summary.nearby = summary.nearby + 1
        end

        data[#data + 1] = {
            id = stash.id,
            label = stash.label,
            slots = stash.slots,
            maxWeight = stash.maxWeight,
            interactionMode = stash.interactionMode,
            coords = {
                x = round(stash.coords.x, 2),
                y = round(stash.coords.y, 2),
                z = round(stash.coords.z, 2),
            },
            heading = round(stash.heading or 0.0, 1),
            zoneSize = {
                x = round(stash.zoneSize.x, 2),
                y = round(stash.zoneSize.y, 2),
                z = round(stash.zoneSize.z, 2),
            },
            distance = round(stash.distance or Config.Zone.distance, 1),
            openDistance = round(maxOpenDistance, 1),
            playerDistance = round(playerDistance, 1),
            propModel = stash.propModel,
            hasPasscode = stash.hasPasscode == true,
            isRefrigerator = stash.isRefrigerator == true,
            canOpen = isNearby,
        }
    end

    table.sort(data, function(left, right)
        return (left.playerDistance or 0) < (right.playerDistance or 0)
    end)

    return data, summary
end

local function sendStashUiData()
    if not stashUiOpen then return end

    local data, summary = getStashUiPayload()

    SendNUIMessage({
        action = 'setStashes',
        stashes = data,
        summary = summary,
        commands = {
            create = Config.Commands.create,
            remove = Config.Commands.remove,
            menu = Config.Commands.menu,
        },
    })
end

local function closeStashUi(force)
    if not force and not stashUiOpen then return end

    stashUiOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'close' })
end

local function openStashUi()
    if placementState then
        notify('Finish or cancel the current stash placement first.', 'error')
        return
    end

    stashUiOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'open' })
    sendStashUiData()
end

local function getZoneCenterCoords(coords, zoneSize)
    return vec3(coords.x + 0.0, coords.y + 0.0, coords.z + ((zoneSize.z or Config.Zone.size.z) / 2))
end

local function hideOwnedTextUi(owner)
    if owner and activeTextUiOwner ~= owner then return end
    if not activeTextUiText then return end

    local isOpen, currentText = lib.isTextUIOpen()

    if isOpen and currentText == activeTextUiText then
        lib.hideTextUI()
    end

    activeTextUiOwner = nil
    activeTextUiText = nil
end

local function showOwnedTextUi(owner, text)
    if activeTextUiOwner == owner and activeTextUiText == text then return end

    if activeTextUiText then
        hideOwnedTextUi()
    end

    lib.showTextUI(text)
    activeTextUiOwner = owner
    activeTextUiText = text
end

local function clearPlacementState()
    if placementState and placementState.previewEntity then
        deleteEntitySafe(placementState.previewEntity)
    end

    placementState = nil
    hideOwnedTextUi('placement')
end

local function clearTextPrompt()
    activePromptStashId = nil
    hideOwnedTextUi('stash')
end

local function cleanupStash(stash)
    if stash.targetZoneId then
        exports.ox_target:removeZone(stash.targetZoneId, true)
        stash.targetZoneId = nil
    end

    if stash.promptZone then
        stash.promptZone:remove()
        stash.promptZone = nil
    end

    if stash.propEntity then
        deleteEntitySafe(stash.propEntity)
        stash.propEntity = nil
    end
end

local function normaliseStash(stash)
    stash.coords = vec3(stash.coords.x + 0.0, stash.coords.y + 0.0, stash.coords.z + 0.0)
    stash.zoneSize = vec3(stash.zoneSize.x + 0.0, stash.zoneSize.y + 0.0, stash.zoneSize.z + 0.0)
    stash.distance = (stash.distance or Config.Zone.distance) + 0.0
    stash.heading = (stash.heading or 0.0) + 0.0
    return stash
end

local function spawnStashProp(stash)
    if not stash.propModel or stash.propModel == '' then return end

    local modelHash = getModelHash(stash.propModel)
    if not modelHash then return end

    lib.requestModel(modelHash)

    local entity = CreateObjectNoOffset(
        modelHash,
        stash.coords.x,
        stash.coords.y,
        stash.coords.z,
        false,
        false,
        false
    )

    if not entity or entity == 0 then return end

    SetEntityHeading(entity, stash.heading)
    PlaceObjectOnGroundProperly(entity)
    FreezeEntityPosition(entity, true)
    SetEntityAsMissionEntity(entity, true, true)
    stash.propEntity = entity
    SetModelAsNoLongerNeeded(modelHash)
end

local function createTargetZone(stash)
    if stash.interactionMode == 'e' then return end

    stash.targetZoneId = exports.ox_target:addBoxZone({
        name = ('%s_target_%s'):format(resourceName, stash.id),
        coords = getZoneCenterCoords(stash.coords, stash.zoneSize),
        size = stash.zoneSize,
        rotation = stash.heading,
        debug = Config.DebugZones,
        options = {
            {
                name = ('%s_open_%s'):format(resourceName, stash.id),
                icon = Config.Target.icon,
                label = ('Open %s'):format(stash.label),
                distance = stash.distance,
                onSelect = function()
                    openStash(stash)
                end,
            }
        }
    })
end

local function createPromptZone(stash)
    if stash.interactionMode == 'target' then return end

    stash.promptZone = lib.zones.box({
        coords = getZoneCenterCoords(stash.coords, stash.zoneSize),
        size = stash.zoneSize,
        rotation = stash.heading,
        debug = Config.DebugZones,
        onEnter = function()
            if placementState then return end
            activePromptStashId = stash.id
            showOwnedTextUi('stash', Config.TextUI.open:format(stash.label))
        end,
        onExit = function()
            if activePromptStashId == stash.id then
                clearTextPrompt()
            end
        end,
        inside = function()
            if placementState then return end

            if activePromptStashId ~= stash.id then
                activePromptStashId = stash.id
                showOwnedTextUi('stash', Config.TextUI.open:format(stash.label))
            end

            if IsControlJustReleased(0, 38) then
                openStash(stash)
            end
        end,
    })
end

local function rebuildStashes(data)
    clearTextPrompt()

    for _, stash in pairs(stashes) do
        cleanupStash(stash)
    end

    stashes = {}

    for i = 1, #(data or {}) do
        local stash = normaliseStash(data[i])
        stashes[stash.id] = stash
        spawnStashProp(stash)
        createTargetZone(stash)
        createPromptZone(stash)
    end

    sendStashUiData()
end

local function drawPlacementMarker(coords)
    local marker = Config.Placement.marker
    local colour = marker.colour
    local size = Config.Zone.size

    DrawMarker(
        marker.type,
        coords.x,
        coords.y,
        coords.z + 0.03,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        placementState.heading,
        size.x,
        size.y,
        0.15,
        colour[1],
        colour[2],
        colour[3],
        colour[4],
        false,
        false,
        0,
        false,
        false,
        false,
        false
    )
end

local function getFallbackPlacementCoords()
    local fallback = GetOffsetFromEntityInWorldCoords(cache.ped, 0.0, Config.Placement.fallbackDistance, 0.0)
    local foundGround, groundZ = GetGroundZFor_3dCoord(fallback.x, fallback.y, fallback.z + 2.0, false)

    return vec3(
        fallback.x + 0.0,
        fallback.y + 0.0,
        (foundGround and groundZ or fallback.z) + 0.0
    )
end

local function resolvePlacementCoords()
    local fallbackCoords = placementState.stableCoords or getFallbackPlacementCoords()
    local hit, entityHit, endCoords = lib.raycast.fromCamera(511, 4, Config.Placement.maxDistance)

    if not hit then
        return fallbackCoords
    end

    local targetCoords = vec3(endCoords.x + 0.0, endCoords.y + 0.0, endCoords.z + 0.0)
    local foundGround, groundZ = GetGroundZFor_3dCoord(targetCoords.x, targetCoords.y, targetCoords.z + 2.0, false)

    if foundGround then
        targetCoords = vec3(targetCoords.x, targetCoords.y, groundZ + 0.0)
    elseif not placementState.useProp then
        return fallbackCoords
    end

    if not placementState.useProp and entityHit and entityHit ~= 0 and placementState.stableCoords then
        local movedDistance = #(targetCoords - placementState.stableCoords)

        if movedDistance > 2.0 then
            return placementState.stableCoords
        end
    end

    placementState.stableCoords = targetCoords
    return targetCoords
end

local function ensurePreviewEntity()
    if not placementState.useProp then return true end
    if placementState.previewEntity and DoesEntityExist(placementState.previewEntity) then return true end

    local modelHash = getModelHash(placementState.propModel)
    if not modelHash then return false end

    lib.requestModel(modelHash)

    local entity = CreateObjectNoOffset(
        modelHash,
        placementState.coords.x,
        placementState.coords.y,
        placementState.coords.z,
        false,
        false,
        false
    )

    if not entity or entity == 0 then
        return false
    end

    SetEntityAlpha(entity, Config.Placement.previewAlpha, false)
    SetEntityHeading(entity, placementState.heading)
    SetEntityAsMissionEntity(entity, true, true)
    FreezeEntityPosition(entity, true)
    SetEntityInvincible(entity, true)
    SetEntityCollision(entity, false, false)
    pcall(function()
        SetEntityCompletelyDisableCollision(entity, true, false)
    end)

    placementState.previewEntity = entity
    SetModelAsNoLongerNeeded(modelHash)
    return true
end

local function updatePlacementPreview(coords)
    placementState.coords = vec3(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)

    if not placementState.useProp then return true end
    if not ensurePreviewEntity() then return false end

    SetEntityCoordsNoOffset(
        placementState.previewEntity,
        placementState.coords.x,
        placementState.coords.y,
        placementState.coords.z,
        false,
        false,
        false
    )
    SetEntityHeading(placementState.previewEntity, placementState.heading)
    PlaceObjectOnGroundProperly(placementState.previewEntity)
    SetEntityAlpha(placementState.previewEntity, Config.Placement.previewAlpha, false)
    placementState.coords = GetEntityCoords(placementState.previewEntity)
    return true
end

local function getPlacementSetup()
    local input = lib.inputDialog('Create Custom Stash', {
        {
            type = 'select',
            label = 'Interaction',
            required = true,
            default = 'target',
            options = {
                { value = 'e', label = 'E Interaction' },
                { value = 'target', label = '3rd Eye' },
                { value = 'both', label = 'Both' },
            }
        },
        {
            type = 'checkbox',
            label = 'Use placeable prop',
            checked = false,
            description = 'Turn this on if you want a prop preview and a placed stash object.',
        },
        {
            type = 'input',
            label = 'Prop model (optional)',
            placeholder = Config.Placement.defaultPropModel,
            description = 'Only used when placeable prop is enabled. Leave blank to use the default prop.',
        },
    })

    if not input then return end

    local propModel = trim(input[3])

    return {
        interactionMode = input[1],
        useProp = input[2] == true,
        propModel = propModel ~= '' and propModel or Config.Placement.defaultPropModel,
    }
end

local function getStashSettings()
    while true do
        local input = lib.inputDialog('Stash Settings', {
            {
                type = 'input',
                label = 'Stash label',
                required = true,
                default = Config.DefaultStash.label,
                maxLength = 60,
            },
            {
                type = 'number',
                label = 'Slots',
                required = true,
                default = Config.DefaultStash.slots,
                min = 1,
            },
            {
                type = 'number',
                label = 'Max weight',
                required = true,
                default = Config.DefaultStash.maxWeight,
                min = 1,
            },
            {
                type = 'input',
                label = 'Passcode (optional)',
                password = true,
                minLength = 4,
                maxLength = 24,
                description = 'Leave blank if you do not want this stash locked.',
            },
            {
                type = 'input',
                label = 'Confirm passcode',
                password = true,
                minLength = 4,
                maxLength = 24,
            },
            {
                type = 'checkbox',
                label = 'Refrigerator (optional)',
                checked = false,
                description = 'Stops ox_inventory decay/degrade timers while items stay inside this stash.',
            },
        })

        if not input then return end

        local passcode = trim(input[4])
        local confirmPasscode = trim(input[5])
        local invalidPasscode

        if (passcode and passcode ~= '') or (confirmPasscode and confirmPasscode ~= '') then
            if passcode ~= confirmPasscode then
                notify('The passcodes do not match.', 'error')
                invalidPasscode = true
            elseif #passcode < 4 then
                notify('The passcode must be at least 4 characters.', 'error')
                invalidPasscode = true
            end
        else
            passcode = nil
        end

        if not invalidPasscode then
            return {
                label = trim(input[1]),
                slots = math.floor(tonumber(input[2]) or 0),
                maxWeight = math.floor(tonumber(input[3]) or 0),
                passcode = passcode,
                isRefrigerator = input[6] == true,
            }
        end
    end
end

local function finishPlacement()
    local coords = placementState.useProp and GetEntityCoords(placementState.previewEntity) or placementState.coords
    local payload = getStashSettings()

    if not payload then
        clearPlacementState()
        return
    end

    payload.coords = {
        x = coords.x + 0.0,
        y = coords.y + 0.0,
        z = coords.z + 0.0,
    }
    payload.heading = placementState.heading
    payload.interactionMode = placementState.interactionMode
    payload.propModel = placementState.useProp and placementState.propModel or nil
    payload.passcode = payload.passcode
    payload.isRefrigerator = payload.isRefrigerator == true
    payload.zoneSize = {
        x = Config.Zone.size.x,
        y = Config.Zone.size.y,
        z = Config.Zone.size.z,
    }
    payload.distance = Config.Zone.distance

    clearPlacementState()

    local success, response = lib.callback.await('bs_stashes:server:createStash', false, payload)

    if not success then
        notify(response or 'Unable to create the stash.', 'error')
        return
    end

    notify(('Created stash "%s". Use /%s to view it.'):format(response.label or payload.label, Config.Commands.menu), 'success')
end

local function startPlacement(setup)
    if placementState then
        notify('Finish or cancel the current stash placement first.', 'error')
        return
    end

    if setup.useProp and not getModelHash(setup.propModel) then
        notify('That prop model is invalid.', 'error')
        return
    end

    local startCoords = getFallbackPlacementCoords()

    placementState = {
        coords = vec3(startCoords.x + 0.0, startCoords.y + 0.0, startCoords.z + 0.0),
        stableCoords = vec3(startCoords.x + 0.0, startCoords.y + 0.0, startCoords.z + 0.0),
        heading = GetEntityHeading(cache.ped),
        interactionMode = setup.interactionMode,
        useProp = setup.useProp,
        propModel = setup.propModel,
        previewEntity = nil,
    }

    if placementState.useProp and not ensurePreviewEntity() then
        clearPlacementState()
        notify('Unable to create the preview prop.', 'error')
        return
    end

    showOwnedTextUi('placement', Config.TextUI.placement)

    while placementState do
        Wait(0)

        DisableControlAction(0, 24, true)
        DisableControlAction(0, 25, true)

        if IsControlJustPressed(0, Config.Placement.rotateLeftKey) then
            placementState.heading = (placementState.heading + Config.Placement.rotateStep) % 360.0
        elseif IsControlJustPressed(0, Config.Placement.rotateRightKey) then
            placementState.heading = (placementState.heading - Config.Placement.rotateStep) % 360.0
        end

        local previewCoords = resolvePlacementCoords()

        if not updatePlacementPreview(previewCoords) then
            clearPlacementState()
            notify('Unable to update the preview prop.', 'error')
            return
        end

        if not placementState.useProp then
            drawPlacementMarker(placementState.coords)
        end

        if IsControlJustReleased(0, Config.Placement.cancelKey) then
            clearPlacementState()
            notify('Stash placement cancelled.', 'error')
            return
        end

        if IsControlJustReleased(0, Config.Placement.confirmKey) then
            finishPlacement()
            return
        end
    end
end

RegisterNetEvent('bs_stashes:client:startPlacement', function()
    local setup = getPlacementSetup()
    if not setup then return end
    startPlacement(setup)
end)

RegisterNetEvent('bs_stashes:client:openStashUi', function()
    openStashUi()
end)

RegisterNetEvent('bs_stashes:client:syncStashes', function(data)
    rebuildStashes(data or {})
end)

RegisterNUICallback('close', function(_, cb)
    closeStashUi()
    cb({ ok = true })
end)

RegisterNUICallback('refresh', function(_, cb)
    cb({ ok = true })

    CreateThread(function()
        local data = lib.callback.await('bs_stashes:server:getStashes', false)
        rebuildStashes(data or {})
    end)
end)

RegisterNUICallback('trackStash', function(data, cb)
    local stash = stashes[tonumber(data and data.id)]

    if not stash then
        notify('That stash no longer exists.', 'error')
        cb({ ok = false })
        return
    end

    SetNewWaypoint(stash.coords.x + 0.0, stash.coords.y + 0.0)
    notify(('GPS set to "%s".'):format(stash.label), 'success')
    sendStashUiData()
    cb({ ok = true })
end)

RegisterNUICallback('openStash', function(data, cb)
    local stash = stashes[tonumber(data and data.id)]

    if not stash then
        notify('That stash no longer exists.', 'error')
        cb({ ok = false })
        return
    end

    local distance = getStashDistance(stash) or 999999.0
    local maxDistance = (stash.distance or Config.Zone.distance) + (Config.Zone.openBuffer or 0.0)

    if distance > maxDistance then
        notify(('Move within %.1fm of this stash before opening it.'):format(maxDistance), 'error')
        sendStashUiData()
        cb({ ok = false })
        return
    end

    closeStashUi()
    cb({ ok = true })

    SetTimeout(100, function()
        openStash(stash)
    end)
end)

CreateThread(function()
    Wait(0)
    closeStashUi(true)
end)

CreateThread(function()
    Wait(500)
    closeStashUi(true)

    local data = lib.callback.await('bs_stashes:server:getStashes', false)
    rebuildStashes(data or {})
end)

CreateThread(function()
    while true do
        if stashUiOpen then
            sendStashUiData()
            Wait(1000)
        else
            Wait(750)
        end
    end
end)

AddEventHandler('onResourceStop', function(stoppedResource)
    if stoppedResource ~= resourceName then return end

    clearPlacementState()
    clearTextPrompt()
    closeStashUi(true)

    for _, stash in pairs(stashes) do
        cleanupStash(stash)
    end
end)
