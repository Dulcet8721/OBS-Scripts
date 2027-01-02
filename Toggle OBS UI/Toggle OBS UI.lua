local obs = obslua
local ffi = require("ffi")

ffi.cdef[[
    int MultiByteToWideChar(unsigned int, unsigned long, const char*, int, unsigned short*, int);
    void *LoadLibraryW(const unsigned short*);
    void *GetProcAddress(void*, const char*);
    int FreeLibrary(void*);
    typedef void (*toggle_ui_fn)(int);
    typedef void (*cancel_ui_fn)(void);
]]

local kernel32 = ffi.load("kernel32")
local module, toggle, cancel
local LOCALE_BASENAME = "Toggle OBS UI"
local default_loc, current_loc
local script_window_enabled = false
local script_ui_hotkey_id = obs.OBS_INVALID_HOTKEY_ID

local function getString(key)
    local str = current_loc and obs.obs_data_get_string(current_loc, key) or ""
    if str == "" and default_loc then
        str = obs.obs_data_get_string(default_loc, key)
    end
    return (str ~= "") and str or key
end

local function init_locale()
    if default_loc then return end
    local dir = script_path():match("(.*[/\\])") or ""
    local loc_dir = dir .. "locale/"
    local lang = obs.obs_get_locale()
    default_loc = obs.obs_data_create_from_json_file(loc_dir .. "en-US " .. LOCALE_BASENAME .. ".json")
    current_loc = obs.obs_data_create_from_json_file(loc_dir .. lang .. " " .. LOCALE_BASENAME .. ".json")
        or obs.obs_data_create_from_json_file(loc_dir .. lang:sub(1, 2) .. " " .. LOCALE_BASENAME .. ".json")
end

function script_description()
    init_locale()
    return getString("ScriptDescription")
end

local function is_valid_hotkey(id)
    return id ~= nil and id ~= obs.OBS_INVALID_HOTKEY_ID
end

local function load_module()
    local path = (script_path():match("(.*[/\\])") or "") .. "ToggleUI.dll"
    local wide = ffi.new("unsigned short[?]", #path + 1)
    if kernel32.MultiByteToWideChar(65001, 0, path, -1, wide, #path + 1) == 0 then return end
    module = kernel32.LoadLibraryW(wide)
    if module == nil then return end
    local proc = kernel32.GetProcAddress(module, "toggle_obs_ui")
    if proc ~= nil then toggle = ffi.cast("toggle_ui_fn", proc) end
    local stop = kernel32.GetProcAddress(module, "cancel_obs_ui")
    if stop ~= nil then cancel = ffi.cast("cancel_ui_fn", stop) end
end

local function toggle_obs_ui(pressed)
    if pressed and toggle then toggle(script_window_enabled and 1 or 0) end
end

function script_load(settings)
    init_locale()
    load_module()
    if not toggle then
        obs.script_log(obs.LOG_ERROR, "Toggle OBS UI: unable to load ToggleUI.dll")
    end
    if settings then
        script_window_enabled = obs.obs_data_get_bool(settings, "script_window_enabled")
    end
    script_ui_hotkey_id = obs.obs_hotkey_register_frontend("toggle_obs_ui", getString("HotkeyToggleOBSUI"), toggle_obs_ui)
    if settings and is_valid_hotkey(script_ui_hotkey_id) then
        local arr = obs.obs_data_get_array(settings, "toggle_obs_ui")
        if arr then
            obs.obs_hotkey_load(script_ui_hotkey_id, arr)
            obs.obs_data_array_release(arr)
        end
    end
end

function script_save(settings)
    obs.obs_data_set_bool(settings, "script_window_enabled", script_window_enabled)
    if is_valid_hotkey(script_ui_hotkey_id) then
        local arr = obs.obs_hotkey_save(script_ui_hotkey_id)
        obs.obs_data_set_array(settings, "toggle_obs_ui", arr)
        obs.obs_data_array_release(arr)
    end
end

function script_update(settings)
    if not settings then return end
    script_window_enabled = obs.obs_data_get_bool(settings, "script_window_enabled")
end

function script_defaults(settings)
    obs.obs_data_set_default_bool(settings, "script_window_enabled", false)
end

function script_unload()
    if cancel then cancel(); cancel = nil end
    toggle = nil
    if module ~= nil then kernel32.FreeLibrary(module); module = nil end
    if default_loc then pcall(obs.obs_data_release, default_loc); default_loc = nil end
    if current_loc then pcall(obs.obs_data_release, current_loc); current_loc = nil end
end

function script_properties()
    init_locale()
    local props = obs.obs_properties_create()
    obs.obs_properties_add_text(props, "script_description_text", getString("ScriptDescription"), obs.OBS_TEXT_INFO)
    local g_hotkeys = obs.obs_properties_create()
    obs.obs_properties_add_bool(g_hotkeys, "script_window_enabled", getString("ScriptWindowEnabled"))
    obs.obs_properties_add_group(props, "group_hotkeys", getString("GroupHotkeys"), obs.OBS_GROUP_NORMAL, g_hotkeys)
    return props
end
