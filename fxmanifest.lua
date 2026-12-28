fx_version 'cerulean'
game 'gta5'

author 'MoneSuper'
description 'Sentinel Mk3 GTR native engine and exhaust audio for FiveM'
version '1.0.0'

shared_script 'shared/config.lua'
server_script 'server/models.lua'
client_scripts {
    'client/runtime.lua',
    'client/audio.lua',
    'client/gearshift.lua',
    'client/top_speed_limiter.lua',
}

files {
    'audioconfig/m3gtrheat_game.dat151.rel',
    'audioconfig/m3gtrheat_sounds.dat54.rel',
    'audioconfig/m3gtrheat_fx.dat54.rel',
    'audioconfig/m3gtrheat_amp.dat10.rel',
    'sfx/dlc_m3gtrheat/m3gtrheat.awc',
    'sfx/dlc_m3gtrheat/m3gtrheat_npc.awc',
    'sfx/dlc_m3gtrheat/m3gtrheat_aux.awc',
    'sfx/dlc_m3gtrheat/m3gtrheat_fx.awc',
}

data_file 'AUDIO_GAMEDATA' 'audioconfig/m3gtrheat_game.dat'
data_file 'AUDIO_SOUNDDATA' 'audioconfig/m3gtrheat_sounds.dat'
data_file 'AUDIO_SOUNDDATA' 'audioconfig/m3gtrheat_fx.dat'
data_file 'AUDIO_SYNTHDATA' 'audioconfig/m3gtrheat_amp.dat'
data_file 'AUDIO_WAVEPACK' 'sfx/dlc_m3gtrheat'
