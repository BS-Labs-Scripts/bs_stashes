fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'bs_stashes'
author 'bs_stashes'
description 'Place custom ox_inventory stashes anywhere with optional props and E/target interactions'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'shared/config.lua'
}

client_scripts {
    'client/main.lua'
}

ui_page 'web/index.html'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua'
}

files {
    'sql/install.sql',
    'web/index.html',
    'web/styles.css',
    'web/app.js'
}

dependencies {
    'ox_lib',
    'ox_inventory',
    'ox_target',
    'oxmysql'
}
