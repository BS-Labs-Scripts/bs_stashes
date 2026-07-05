Config = Config or {}

Config.TableName = 'bs_stashes'
Config.DebugZones = false

Config.Commands = {
    create = 'createstash',
    remove = 'removestash',
    menu = 'stashui',
    restricted = false, -- set this to 'group.admin' (or another ACE principal) when you want to lock it down
    removeDistance = 3.0,
}

Config.DefaultStash = {
    label = 'Custom Stash',
    slots = 50,
    maxWeight = 100000,
}

Config.Zone = {
    size = vec3(1.4, 1.4, 2.2),
    distance = 2.0,
    openBuffer = 1.0,
}

Config.Target = {
    icon = 'fas fa-box-open',
}

Config.TextUI = {
    open = '[E] Open %s',
    placement = 'Aim where you want the stash. [E] Confirm  [Left/Right] Rotate  [Backspace] Cancel',
}

Config.Placement = {
    maxDistance = 20.0,
    fallbackDistance = 2.0,
    rotateStep = 5.0,
    confirmKey = 38, -- E
    cancelKey = 177, -- Backspace
    rotateLeftKey = 174, -- Left Arrow
    rotateRightKey = 175, -- Right Arrow
    previewAlpha = 175,
    defaultPropModel = 'prop_box_wood02a_pu',
    marker = {
        type = 1,
        colour = { 52, 211, 153, 125 },
    },
}

Config.Refrigerator = {
    frozenDuration = 315360000, -- 10 years; used as a safe placeholder while decay is paused
}
