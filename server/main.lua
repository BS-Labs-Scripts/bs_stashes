local tableName = Config.TableName
local stashes = {}
local stashesByName = {}

local function notify(source, description, notifyType)
    lib.notify(source, {
        description = description,
        type = notifyType or 'inform',
    })
end

local function trim(value)
    if type(value) ~= 'string' then return value end
    return (value:gsub('^%s*(.-)%s*$', '%1'))
end

local function isInteractionMode(mode)
    return mode == 'e' or mode == 'target' or mode == 'both'
end

local function copyVectorData(x, y, z)
    return {
        x = x + 0.0,
        y = y + 0.0,
        z = z + 0.0,
    }
end

local function toClientStash(stash)
    return {
        id = stash.id,
        label = stash.label,
        slots = stash.slots,
        maxWeight = stash.maxWeight,
        interactionMode = stash.interactionMode,
        coords = copyVectorData(stash.coords.x, stash.coords.y, stash.coords.z),
        heading = stash.heading,
        zoneSize = copyVectorData(stash.zoneSize.x, stash.zoneSize.y, stash.zoneSize.z),
        distance = stash.distance,
        propModel = stash.propModel,
        hasPasscode = stash.passcode and stash.passcode ~= '',
        isRefrigerator = stash.isRefrigerator == true,
    }
end

local function getAllClientStashes()
    local data = {}

    for _, stash in pairs(stashes) do
        data[#data + 1] = toClientStash(stash)
    end

    table.sort(data, function(left, right)
        return left.id < right.id
    end)

    return data
end

local function registerInventoryStash(stash)
    exports.ox_inventory:RegisterStash(
        stash.name,
        stash.label,
        stash.slots,
        stash.maxWeight,
        nil,
        nil,
        vec3(stash.coords.x, stash.coords.y, stash.coords.z)
    )
end

local function syncStashes(target)
    TriggerClientEvent('bs_stashes:client:syncStashes', target or -1, getAllClientStashes())
end

local function isRefrigeratorInventory(inventoryId)
    if not inventoryId then return false end

    local stash = stashesByName[tostring(inventoryId)]
    return stash and stash.isRefrigerator == true or false
end

local function freezeDecayMetadata(metadata, now)
    if type(metadata) ~= 'table' then return end

    local durability = metadata.durability

    if type(durability) ~= 'number' or durability <= 100 or durability <= now or metadata.fridgeDecayRemaining then
        return
    end

    local updated = table.clone(metadata)
    updated.fridgeDecayRemaining = math.max(0, math.floor(durability - now))
    updated.fridgeStoredAt = now
    updated.durability = now + Config.Refrigerator.frozenDuration

    return updated
end

local function unfreezeDecayMetadata(metadata, now)
    if type(metadata) ~= 'table' then return end

    local remaining = metadata.fridgeDecayRemaining

    if type(remaining) ~= 'number' then
        return
    end

    local updated = table.clone(metadata)
    updated.fridgeDecayRemaining = nil
    updated.fridgeStoredAt = nil
    updated.durability = remaining > 0 and (now + remaining) or 0

    return updated
end

local function updateSlotRefrigeration(inventoryId, slotId, shouldFreeze)
    if not inventoryId or type(slotId) ~= 'number' then return end

    local slot = exports.ox_inventory:GetSlot(inventoryId, slotId)
    if not slot or not slot.metadata then return end

    local now = os.time()
    local metadata = shouldFreeze and freezeDecayMetadata(slot.metadata, now) or unfreezeDecayMetadata(slot.metadata, now)

    if metadata then
        exports.ox_inventory:SetMetadata(inventoryId, slotId, metadata)
    end
end

local function queueRefrigerationUpdate(inventoryId, slotId, shouldFreeze)
    if not inventoryId or type(slotId) ~= 'number' then return end

    SetTimeout(0, function()
        updateSlotRefrigeration(inventoryId, slotId, shouldFreeze)
    end)
end

local function getSlotId(slotData)
    if type(slotData) == 'table' then
        return slotData.slot
    end

    return tonumber(slotData)
end

local function normaliseRow(row)
    return {
        id = tonumber(row.id),
        name = row.stash_name,
        label = row.label,
        slots = tonumber(row.slots),
        maxWeight = tonumber(row.max_weight),
        interactionMode = row.interaction_mode or 'target',
        coords = copyVectorData(tonumber(row.coords_x), tonumber(row.coords_y), tonumber(row.coords_z)),
        heading = tonumber(row.heading) or 0.0,
        zoneSize = copyVectorData(tonumber(row.zone_width), tonumber(row.zone_length), tonumber(row.zone_height)),
        distance = tonumber(row.distance) or Config.Zone.distance,
        propModel = row.prop_model,
        passcode = row.passcode,
        isRefrigerator = tonumber(row.is_refrigerator) == 1,
    }
end

local function ensureSchema()
    MySQL.query.await(([[
        CREATE TABLE IF NOT EXISTS `%s` (
            `id` INT UNSIGNED NOT NULL AUTO_INCREMENT,
            `stash_name` VARCHAR(80) NOT NULL,
            `label` VARCHAR(80) NOT NULL,
            `slots` INT NOT NULL,
            `max_weight` INT NOT NULL,
            `interaction_mode` VARCHAR(10) NOT NULL DEFAULT 'target',
            `coords_x` DOUBLE NOT NULL,
            `coords_y` DOUBLE NOT NULL,
            `coords_z` DOUBLE NOT NULL,
            `heading` FLOAT NOT NULL DEFAULT 0,
            `zone_width` FLOAT NOT NULL DEFAULT 1.4,
            `zone_length` FLOAT NOT NULL DEFAULT 1.4,
            `zone_height` FLOAT NOT NULL DEFAULT 2.2,
            `distance` FLOAT NOT NULL DEFAULT 2.0,
            `prop_model` VARCHAR(80) DEFAULT NULL,
            `passcode` VARCHAR(24) DEFAULT NULL,
            `is_refrigerator` TINYINT(1) NOT NULL DEFAULT 0,
            `created_by` VARCHAR(80) DEFAULT NULL,
            `created_at` TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `stash_name` (`stash_name`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ]]):format(tableName))

    local passcodeColumn = MySQL.query.await(('SHOW COLUMNS FROM `%s` LIKE ?'):format(tableName), { 'passcode' })

    if not passcodeColumn or not passcodeColumn[1] then
        MySQL.query.await(('ALTER TABLE `%s` ADD COLUMN `passcode` VARCHAR(24) DEFAULT NULL AFTER `prop_model`'):format(tableName))
    end

    local refrigeratorColumn = MySQL.query.await(('SHOW COLUMNS FROM `%s` LIKE ?'):format(tableName), { 'is_refrigerator' })

    if not refrigeratorColumn or not refrigeratorColumn[1] then
        MySQL.query.await(('ALTER TABLE `%s` ADD COLUMN `is_refrigerator` TINYINT(1) NOT NULL DEFAULT 0 AFTER `passcode`'):format(tableName))
    end
end

local function loadStashes()
    stashes = {}
    stashesByName = {}

    local rows = MySQL.query.await(('SELECT * FROM `%s` ORDER BY `id` ASC'):format(tableName)) or {}

    for i = 1, #rows do
        local stash = normaliseRow(rows[i])
        stashes[stash.id] = stash
        stashesByName[stash.name] = stash
        registerInventoryStash(stash)
    end
end

local function getCreatorIdentifier(source)
    return GetPlayerIdentifierByType(source, 'license')
        or GetPlayerIdentifierByType(source, 'discord')
        or GetPlayerName(source)
        or ('player:%s'):format(source)
end

local function buildUniqueStashName(source)
    return ('custom_stash_%s_%s_%s'):format(source, os.time(), math.random(1000, 9999))
end

local function validatePayload(payload)
    if type(payload) ~= 'table' then
        return false, 'Invalid stash payload.'
    end

    local label = trim(payload.label)
    local slots = math.floor(tonumber(payload.slots) or 0)
    local maxWeight = math.floor(tonumber(payload.maxWeight) or 0)
    local heading = tonumber(payload.heading) or 0.0
    local interactionMode = payload.interactionMode
    local coords = payload.coords or {}
    local zoneSize = payload.zoneSize or {}
    local propModel = trim(payload.propModel)
    local passcode = trim(payload.passcode)
    local isRefrigerator = payload.isRefrigerator == true
    local distance = tonumber(payload.distance) or Config.Zone.distance

    if not label or label == '' then
        return false, 'You need to enter a stash label.'
    end

    if slots < 1 then
        return false, 'Slots must be at least 1.'
    end

    if maxWeight < 1 then
        return false, 'Max weight must be at least 1.'
    end

    if not isInteractionMode(interactionMode) then
        interactionMode = 'target'
    end

    local x = tonumber(coords.x)
    local y = tonumber(coords.y)
    local z = tonumber(coords.z)

    if not x or not y or not z then
        return false, 'Invalid stash coordinates.'
    end

    local zoneWidth = tonumber(zoneSize.x) or Config.Zone.size.x
    local zoneLength = tonumber(zoneSize.y) or Config.Zone.size.y
    local zoneHeight = tonumber(zoneSize.z) or Config.Zone.size.z

    if distance <= 0 then
        distance = Config.Zone.distance
    end

    if zoneWidth <= 0 or zoneLength <= 0 or zoneHeight <= 0 then
        return false, 'Zone size must be greater than 0.'
    end

    if passcode and passcode ~= '' and #passcode < 4 then
        return false, 'Passcode must be at least 4 characters.'
    end

    return true, {
        label = label,
        slots = slots,
        maxWeight = maxWeight,
        interactionMode = interactionMode,
        coords = copyVectorData(x, y, z),
        heading = heading,
        zoneSize = copyVectorData(zoneWidth, zoneLength, zoneHeight),
        distance = distance,
        propModel = propModel ~= '' and propModel or nil,
        passcode = passcode ~= '' and passcode or nil,
        isRefrigerator = isRefrigerator,
    }
end

local function getClosestStash(coords, maxDistance)
    local closest
    local closestDistance

    for _, stash in pairs(stashes) do
        local stashCoords = vec3(stash.coords.x, stash.coords.y, stash.coords.z)
        local distance = #(coords - stashCoords)

        if distance <= maxDistance and (not closestDistance or distance < closestDistance) then
            closest = stash
            closestDistance = distance
        end
    end

    return closest, closestDistance
end

local function canPlayerReachStash(source, stash)
    local ped = GetPlayerPed(source)

    if ped == 0 then
        return false, nil, Config.Zone.distance
    end

    local coords = GetEntityCoords(ped)
    local stashCoords = vec3(stash.coords.x, stash.coords.y, stash.coords.z)
    local maxDistance = (stash.distance or Config.Zone.distance) + (Config.Zone.openBuffer or 0.0)
    local distance = #(coords - stashCoords)

    return distance <= maxDistance, distance, maxDistance
end

lib.callback.register('bs_stashes:server:getStashes', function()
    return getAllClientStashes()
end)

lib.callback.register('bs_stashes:server:createStash', function(source, payload)
    local success, data = validatePayload(payload)

    if not success then
        return false, data
    end

    local stashName = buildUniqueStashName(source)
    local createdBy = getCreatorIdentifier(source)

    local insertId = MySQL.insert.await(
        ('INSERT INTO `%s` (`stash_name`, `label`, `slots`, `max_weight`, `interaction_mode`, `coords_x`, `coords_y`, `coords_z`, `heading`, `zone_width`, `zone_length`, `zone_height`, `distance`, `prop_model`, `passcode`, `is_refrigerator`, `created_by`) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'):format(tableName),
        {
            stashName,
            data.label,
            data.slots,
            data.maxWeight,
            data.interactionMode,
            data.coords.x,
            data.coords.y,
            data.coords.z,
            data.heading,
            data.zoneSize.x,
            data.zoneSize.y,
            data.zoneSize.z,
            data.distance,
            data.propModel,
            data.passcode,
            data.isRefrigerator and 1 or 0,
            createdBy,
        }
    )

    if not insertId then
        return false, 'Unable to save the stash.'
    end

    local stash = {
        id = insertId,
        name = stashName,
        label = data.label,
        slots = data.slots,
        maxWeight = data.maxWeight,
        interactionMode = data.interactionMode,
        coords = data.coords,
        heading = data.heading,
        zoneSize = data.zoneSize,
        distance = data.distance,
        propModel = data.propModel,
        passcode = data.passcode,
        isRefrigerator = data.isRefrigerator,
    }

    stashes[stash.id] = stash
    stashesByName[stash.name] = stash
    registerInventoryStash(stash)
    syncStashes()

    return true, toClientStash(stash)
end)

lib.callback.register('bs_stashes:server:requestOpenStash', function(source, stashId, passcode)
    stashId = tonumber(stashId)

    if not stashId then
        return false, 'Invalid stash.'
    end

    local stash = stashes[stashId]

    if not stash then
        return false, 'That stash no longer exists.'
    end

    local canReach, _, maxDistance = canPlayerReachStash(source, stash)

    if not canReach then
        return false, ('Move within %.1fm of this stash before opening it.'):format(maxDistance)
    end

    if stash.passcode and stash.passcode ~= '' then
        passcode = trim(passcode)

        if not passcode or passcode == '' then
            return false, 'You need the stash passcode.'
        end

        if passcode ~= stash.passcode then
            return false, 'Incorrect passcode.'
        end
    end

    local opened = exports.ox_inventory:forceOpenInventory(source, 'stash', stash.name)

    if not opened then
        return false, 'Unable to open that stash right now.'
    end

    return true
end)

lib.addCommand(Config.Commands.create, {
    help = 'Start placing a custom stash',
    restricted = Config.Commands.restricted,
}, function(source)
    if source == 0 then
        return print(('^1[%s]^0 %s must be used in-game.'):format(GetCurrentResourceName(), Config.Commands.create))
    end

    TriggerClientEvent('bs_stashes:client:startPlacement', source)
end)

lib.addCommand(Config.Commands.menu, {
    help = 'Open the BS stashes directory',
    restricted = Config.Commands.restricted,
}, function(source)
    if source == 0 then
        return print(('^1[%s]^0 %s must be used in-game.'):format(GetCurrentResourceName(), Config.Commands.menu))
    end

    TriggerClientEvent('bs_stashes:client:openStashUi', source)
end)

lib.addCommand(Config.Commands.remove, {
    help = 'Remove the nearest custom stash',
    restricted = Config.Commands.restricted,
}, function(source)
    if source == 0 then
        return print(('^1[%s]^0 %s must be used in-game.'):format(GetCurrentResourceName(), Config.Commands.remove))
    end

    local ped = GetPlayerPed(source)
    if ped == 0 then return end

    local coords = GetEntityCoords(ped)
    local stash = getClosestStash(coords, Config.Commands.removeDistance)

    if not stash then
        notify(source, ('Move within %.1fm of the stash you want to remove.'):format(Config.Commands.removeDistance), 'error')
        return
    end

    MySQL.query.await(('DELETE FROM `%s` WHERE `id` = ?'):format(tableName), { stash.id })
    MySQL.query.await('DELETE FROM `ox_inventory` WHERE `owner` = ? AND `name` = ?', { '', stash.name })

    stashes[stash.id] = nil
    stashesByName[stash.name] = nil
    syncStashes()
    notify(source, ('Removed stash "%s".'):format(stash.label), 'success')
end)

exports.ox_inventory:registerHook('createItem', function(payload)
    if not isRefrigeratorInventory(payload.inventoryId) then
        return payload.metadata
    end

    return freezeDecayMetadata(payload.metadata, os.time()) or payload.metadata
end, {
    inventoryFilter = { '^custom_stash_' }
})

exports.ox_inventory:registerHook('swapItems', function(payload)
    local fromIsRefrigerator = isRefrigeratorInventory(payload.fromInventory)
    local toIsRefrigerator = isRefrigeratorInventory(payload.toInventory)
    local destinationInventory = payload.toInventory == 'newdrop' and payload.dropId or payload.toInventory

    if fromIsRefrigerator == toIsRefrigerator then
        return true
    end

    local fromSlotId = getSlotId(payload.fromSlot)
    local toSlotId = getSlotId(payload.toSlot)

    if payload.action == 'swap' then
        queueRefrigerationUpdate(payload.fromInventory, fromSlotId, fromIsRefrigerator)
        queueRefrigerationUpdate(payload.toInventory, toSlotId, toIsRefrigerator)
        return true
    end

    if payload.action == 'move' or payload.action == 'stack' then
        queueRefrigerationUpdate(destinationInventory, toSlotId, toIsRefrigerator)
    end

    return true
end, {
    inventoryFilter = { '^custom_stash_' }
})

CreateThread(function()
    Wait(500)
    ensureSchema()
    loadStashes()
    syncStashes()
end)
