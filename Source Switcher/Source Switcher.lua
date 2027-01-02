local obs = obslua
local ffi = require("ffi")

ffi.cdef[[
    typedef void* HWND;
    typedef void* HANDLE;
    typedef int BOOL;
    typedef unsigned long DWORD;
    typedef unsigned short wchar_t;
    int MultiByteToWideChar(unsigned int, DWORD, const char*, int, unsigned short*, int);
    DWORD GetWindowThreadProcessId(HWND hWnd, DWORD* lpdwProcessId);
    void* OpenProcess(DWORD dwDesiredAccess, BOOL bInheritHandle, DWORD dwProcessId);
    BOOL QueryFullProcessImageNameW(void* hProcess, DWORD dwFlags, wchar_t* lpExeName, DWORD* lpdwSize);
    int WideCharToMultiByte(unsigned int CodePage, DWORD dwFlags, const wchar_t* lpWideCharStr, int cchWideChar, char* lpMultiByteStr, int cbMultiByte, const char* lpDefaultChar, BOOL* lpUsedDefaultChar);
    BOOL CloseHandle(HANDLE hObject);
    void* GetForegroundWindow(void);
    unsigned long long GetTickCount64(void);
]]

local user32 = ffi.load("user32")
local kernel32 = ffi.load("kernel32")

local PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
local NULL_HANDLE = ffi.cast("HANDLE", 0)
local INVALID_HANDLE_VALUE = ffi.cast("HANDLE", -1)
local NULL_HWND = ffi.cast("HWND", 0)
local RESET_DELAY_MS = 3000
local DISPLAY_CHECK_TIMEOUT_MS = 3000
local SCENE_EVENT_DEBOUNCE_MS = 200
local LOCALE_BASENAME = "Source Switcher"
local default_loc = nil
local current_loc = nil
local game_sources_str = ""
local display_source_name = ""
local window_sources_str = ""
local switcher_enabled = false
local stretch_enabled = false
local display_check_enabled = false
local active = false
local games = {}
local display_item = nil
local window_items = {}
local capture_changed = false
local reset_started = nil
local cancel_display_check
local last_foreground_hwnd = nil
local blacklist = {}
local blacklist_str_val = ""
local blacklist_active = false
local scene_blacklist = {}
local scene_blacklist_str_val = ""
local hidden_games_by_scene = {}
local current_scene_name_cache = ""
local current_scene_uuid_cache = ""
local obs_fully_loaded = false
local initialized = false
local display_check_pending = nil
local scene_change_callback = nil
local scene_change_connected = false
local scene_sources_signals = {}
local needs_refresh = false
local needs_display_check = false
local collection_changed = false
local collection_changed_at = 0
local last_scene_refresh_ms = 0
local current_scene_handler = nil
local current_scene_source_ref = nil
local scene_item_modified_cb = nil

-- The native callback only marks the scene dirty while OBS holds its lock.
ffi.cdef[[
    void *LoadLibraryW(const unsigned short*);
    void *GetProcAddress(void*, const char*);
    int FreeLibrary(void*);
    typedef void *(*watch_fn)(const char*);
    typedef int (*changed_fn)(void*);
    typedef void (*unwatch_fn)(void*);
]]
local watch_module, watch, changed, unwatch, scene_watch

local function load_scene_watch()
    local path = (script_path():match("(.*[/\\])") or "") .. "SceneWatch.dll"
    local wide = ffi.new("unsigned short[?]", #path + 1)
    if kernel32.MultiByteToWideChar(65001, 0, path, -1, wide, #path + 1) ~= 0 then
        watch_module = kernel32.LoadLibraryW(wide)
    end
    if watch_module ~= nil then
        local a = kernel32.GetProcAddress(watch_module, "watch_scene")
        local b = kernel32.GetProcAddress(watch_module, "scene_changed")
        local c = kernel32.GetProcAddress(watch_module, "unwatch_scene")
        if a ~= nil and b ~= nil and c ~= nil then
            watch = ffi.cast("watch_fn", a)
            changed = ffi.cast("changed_fn", b)
            unwatch = ffi.cast("unwatch_fn", c)
            return
        end
    end
    obs.script_log(obs.LOG_WARNING, "SceneWatch.dll unavailable, using Lua scene signals")
end

local function now_ms()
    return tonumber(kernel32.GetTickCount64())
end

local function is_valid_handle(h)
    return h ~= nil and h ~= NULL_HANDLE and h ~= INVALID_HANDLE_VALUE
end

local function is_valid_hwnd(h)
    return h ~= nil and h ~= NULL_HWND
end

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

local function get_canvas_size()
    local vi = obs.obs_video_info()
    if not obs.obs_get_video_info(vi) then
        return 1920, 1080
    end
    return vi.base_width, vi.base_height
end

local function get_current_scene_name()
    local src = obs.obs_frontend_get_current_scene()
    if src == nil then return nil end
    local name = obs.obs_source_get_name(src)
    obs.obs_source_release(src)
    return name
end

local function get_current_scene_uuid()
    local src = obs.obs_frontend_get_current_scene()
    if src == nil then return nil end
    local uuid = obs.obs_source_get_uuid and obs.obs_source_get_uuid(src) or nil
    obs.obs_source_release(src)
    return uuid
end

local function current_scene_key()
    if current_scene_uuid_cache ~= "" then
        return current_scene_uuid_cache
    end
    return current_scene_name_cache
end

local function retain_sceneitem(item)
    if item and obs.obs_sceneitem_addref then
        obs.obs_sceneitem_addref(item)
    end
    return item
end

local function release_sceneitem(item)
    if item and obs.obs_sceneitem_addref and obs.obs_sceneitem_release then
        pcall(obs.obs_sceneitem_release, item)
    end
end

local function apply_stretch_to_item(item)
    if item == nil then return end
    local canvas_w, canvas_h = get_canvas_size()
    obs.obs_sceneitem_set_bounds_type(item, obs.OBS_BOUNDS_STRETCH)
    local bounds = obs.vec2()
    bounds.x = canvas_w
    bounds.y = canvas_h
    obs.obs_sceneitem_set_bounds(item, bounds)
    obs.obs_sceneitem_set_bounds_alignment(item, 0)
    local pos = obs.vec2()
    pos.x = 0
    pos.y = 0
    obs.obs_sceneitem_set_pos(item, pos)
    local scale = obs.vec2()
    scale.x = 1
    scale.y = 1
    obs.obs_sceneitem_set_scale(item, scale)
    obs.obs_sceneitem_set_rot(item, 0)
end

local function set_visible(item, visible)
    if item and obs.obs_sceneitem_visible(item) ~= visible then
        obs.obs_sceneitem_set_visible(item, visible)
    end
end

local function quoted_name(str, pos)
    local start = str:match('^%s*"()', pos)
    if not start then return end
    local cursor = start
    while true do
        local quote = str:find('"', cursor, true)
        if not quote then return end
        if str:sub(quote + 1, quote + 1) ~= '"' then
            local after = str:match("^%s*,()", quote + 1) or str:match("^%s*()$", quote + 1)
            if after then return str:sub(start, quote - 1):gsub('""', '"'), after end
            return
        end
        cursor = quote + 2
    end
end

local function parse_names(str)
    local names, seen = {}, {}
    local pos = 1
    while pos <= #str do
        local name, after = quoted_name(str, pos)
        if not name then
            name, after = str:match("^([^,]*),?()", pos)
            name = name:match("^%s*(.-)%s*$")
        end
        pos = after
        if name ~= "" and not seen[name] then
            seen[name] = true
            table.insert(names, name)
        end
    end
    return names
end

local function source_names(str, items, kind)
    -- Preserve exact names from single-source configurations.
    local exact = items[str] and obs.obs_sceneitem_get_source(items[str])
    if exact and obs.obs_source_get_id(exact) == kind then return {str} end
    return parse_names(str)
end

local function get_process_name_from_hwnd(hwnd)
    if not is_valid_hwnd(hwnd) then return nil end
    local pid = ffi.new("DWORD[1]")
    user32.GetWindowThreadProcessId(hwnd, pid)
    if pid[0] == 0 then return nil end
    local hProcess = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid[0])
    if not is_valid_handle(hProcess) then return nil end
    local EXE_PATH_CHARS = 32767
    local exePathW = ffi.new("wchar_t[?]", EXE_PATH_CHARS)
    local dwSize = ffi.new("DWORD[1]", EXE_PATH_CHARS)
    local success = kernel32.QueryFullProcessImageNameW(hProcess, 0, exePathW, dwSize)
    kernel32.CloseHandle(hProcess)
    if success == 0 or dwSize[0] == 0 then return nil end
    local chars = tonumber(dwSize[0])
    local utf8_size = kernel32.WideCharToMultiByte(65001, 0, exePathW, chars, nil, 0, nil, nil)
    if not utf8_size or utf8_size <= 0 then return nil end
    local utf8_buf = ffi.new("char[?]", utf8_size + 1)
    kernel32.WideCharToMultiByte(65001, 0, exePathW, chars, utf8_buf, utf8_size, nil, nil)
    local path = ffi.string(utf8_buf, utf8_size)
    local name = path:match("([^\\]+)$")
    return name and name:lower() or nil
end

local function get_window_source_process(source)
    if not source then return nil end
    local settings = obs.obs_source_get_settings(source)
    if not settings then return nil end
    local window_val = obs.obs_data_get_string(settings, "window")
    obs.obs_data_release(settings)
    if not window_val or window_val == "" then return nil end
    local process = window_val:match(":([^:]+)$")
    if process then
        return process:lower()
    else
        return window_val:lower()
    end
end

local function set_game_visible(game, visible)
    local key = current_scene_key()
    local hidden = hidden_games_by_scene[key]
    if visible then
        if hidden then
            hidden[game.name] = nil
            if not next(hidden) then hidden_games_by_scene[key] = nil end
        end
    elseif obs.obs_sceneitem_visible(game.item) then
        hidden = hidden or {}
        hidden[game.name] = true
        hidden_games_by_scene[key] = hidden
    end
    set_visible(game.item, visible)
end

local function apply_visibility_state(process)
    if not active then
        local hidden = hidden_games_by_scene[current_scene_key()]
        for _, game in ipairs(games) do
            if blacklist_active then
                set_game_visible(game, false)
            elseif hidden and hidden[game.name] then
                set_game_visible(game, true)
            end
        end
        return
    end

    -- A late hook during a focus change belongs to the same reset.
    local winner
    for _, game in ipairs(games) do
        if game.captured then
            winner = game
            break
        end
    end
    if not winner then reset_started = nil end
    local can_capture = not blacklist_active and not reset_started
    if not can_capture then winner = nil end
    for _, game in ipairs(games) do
        local visible = can_capture and (not winner or winner == game)
        set_game_visible(game, visible)
        if visible and stretch_enabled and (winner or not display_item) then
            apply_stretch_to_item(game.item)
        end
    end

    local show_display = not winner
    for _, window in pairs(window_items) do
        local visible = not winner and window.process == process
        set_visible(window.item, visible)
        if visible then
            show_display = false
            if stretch_enabled then apply_stretch_to_item(window.item) end
        end
    end
    set_visible(display_item, show_display)
    if display_item and show_display and stretch_enabled and (not can_capture or #games == 0) then
        apply_stretch_to_item(display_item)
    end
end

local function connect_game(game)
    game.on_hooked = function()
        game.captured = true
        capture_changed = true
    end
    game.on_unhooked = function()
        game.captured = false
        capture_changed = true
    end
    obs.signal_handler_connect(game.handler, "hooked", game.on_hooked)
    obs.signal_handler_connect(game.handler, "unhooked", game.on_unhooked)
    if obs.obs_source_get_width(game.source) > 0 and obs.obs_source_get_height(game.source) > 0 then
        game.captured = true
    end
end

local function start_reset()
    if not reset_started and #games > 0 then
        reset_started = now_ms()
    end
end

local function check_reset_timeout()
    if not reset_started or now_ms() - reset_started < RESET_DELAY_MS then return end
    reset_started = nil
    for _, game in ipairs(games) do
        game.captured = false
    end
    capture_changed = true
end

local function clear_games()
    for _, game in ipairs(games) do
        if game.on_hooked then
            obs.signal_handler_disconnect(game.handler, "hooked", game.on_hooked)
            obs.signal_handler_disconnect(game.handler, "unhooked", game.on_unhooked)
        end
        release_sceneitem(game.item)
        obs.obs_source_release(game.source)
    end
    games = {}
    reset_started = nil
    capture_changed = false
end

local function clear_window_sources_data()
    for source, data in pairs(scene_sources_signals) do
        local handler = obs.obs_source_get_signal_handler(source)
        if handler then
            obs.signal_handler_disconnect(handler, "update", data.cb)
            obs.signal_handler_disconnect(handler, "rename", data.cb)
        end
        if data.ref then
            pcall(obs.obs_source_release, data.ref)
        end
    end
    scene_sources_signals = {}
    for _, window in pairs(window_items) do
        release_sceneitem(window.item)
    end
    window_items = {}
end

local function teardown_active_switcher()
    clear_games()
    clear_window_sources_data()
    release_sceneitem(display_item)
    active = false
    blacklist_active = false
    display_item = nil
end

local function on_scene_item_modified(cd)
    needs_refresh = true
    needs_display_check = true
end

local function disconnect_scene_signals()
    if scene_watch ~= nil then unwatch(scene_watch); scene_watch = nil end
    if current_scene_handler and scene_item_modified_cb then
        obs.signal_handler_disconnect(current_scene_handler, "item_add", scene_item_modified_cb)
        obs.signal_handler_disconnect(current_scene_handler, "item_remove", scene_item_modified_cb)
    end
    current_scene_handler = nil
    scene_item_modified_cb = nil
    if current_scene_source_ref then
        pcall(obs.obs_source_release, current_scene_source_ref)
        current_scene_source_ref = nil
    end
end

local function connect_scene_signals(scene)
    disconnect_scene_signals()
    local source = obs.obs_scene_get_source(scene)
    if not source then return end
    if watch and obs.obs_source_get_uuid then
        scene_watch = watch(obs.obs_source_get_uuid(source))
        if scene_watch ~= nil then return end
    end
    local ref = obs.obs_source_get_ref and obs.obs_source_get_ref(source) or nil
    if not ref then return end
    local handler = obs.obs_source_get_signal_handler(source)
    if not handler then
        pcall(obs.obs_source_release, ref)
        return
    end
    current_scene_source_ref = ref
    current_scene_handler = handler
    scene_item_modified_cb = on_scene_item_modified
    obs.signal_handler_connect(current_scene_handler, "item_add", scene_item_modified_cb)
    obs.signal_handler_connect(current_scene_handler, "item_remove", scene_item_modified_cb)
end

local function init_switcher_items(scene)
    connect_scene_signals(scene)
    -- Lua enumeration retains each item until sceneitem_list_release. Lookups
    -- by name alone return borrowed items that can disappear during a refresh.
    local enum_items = obs.obs_scene_enum_items(scene)
    if not enum_items then active = false; return end
    local items = {}
    for _, item in ipairs(enum_items) do
        local source = obs.obs_sceneitem_get_source(item)
        if source then
            local name = obs.obs_source_get_name(source)
            if name and not items[name] then items[name] = item end
        end
    end
    for _, name in ipairs(source_names(game_sources_str, items, "game_capture")) do
        local item = items[name]
        local source = item and obs.obs_sceneitem_get_source(item)
        if source and obs.obs_source_get_id(source) == "game_capture" then
            local handler = obs.obs_source_get_signal_handler(source)
            local ref = handler and obs.obs_source_get_ref(source)
            if ref then
                table.insert(games, { name = name, item = retain_sceneitem(item), source = ref, handler = handler })
            end
        end
    end
    if not active then obs.sceneitem_list_release(enum_items); return end
    for _, item in ipairs(enum_items) do
        local source = obs.obs_sceneitem_get_source(item)
        if source and not scene_sources_signals[source] then
            local handler = obs.obs_source_get_signal_handler(source)
            local ref = handler and obs.obs_source_get_ref(source)
            if ref then
                local cb = function() needs_refresh = true end
                obs.signal_handler_connect(handler, "update", cb)
                obs.signal_handler_connect(handler, "rename", cb)
                scene_sources_signals[source] = { cb = cb, ref = ref }
            end
        end
    end
    for _, name in ipairs(source_names(window_sources_str, items, "window_capture")) do
        local item = items[name]
        local source = item and obs.obs_sceneitem_get_source(item)
        if source and obs.obs_source_get_id(source) == "window_capture" then
            local process = get_window_source_process(source)
            if process then
                window_items[name] = { item = retain_sceneitem(item), process = process }
            end
        end
    end
    if #games == 0 and not next(window_items) then
        active = false
    elseif display_source_name ~= "" then
        display_item = retain_sceneitem(items[display_source_name])
    end
    obs.sceneitem_list_release(enum_items)
end

local function update_blacklist(blacklist_str)
    blacklist = {}
    blacklist_str_val = blacklist_str or ""
    if blacklist_str and blacklist_str ~= "" then
        for name in string.gmatch(blacklist_str, "[^,]+") do
            local trimmed = name:match("^%s*(.-)%s*$")
            if trimmed and trimmed ~= "" then
                blacklist[trimmed:lower()] = true
            end
        end
    end
end

local function update_scene_blacklist(str)
    scene_blacklist = {}
    scene_blacklist_str_val = str or ""
    for _, name in ipairs(parse_names(scene_blacklist_str_val)) do
        scene_blacklist[name] = true
    end
end

local function is_current_scene_blacklisted()
    if next(scene_blacklist) == nil then return false end
    local name = get_current_scene_name()
    if not name then return false end
    return scene_blacklist[name] == true
end

local function refresh_switcher()
    cancel_display_check()
    disconnect_scene_signals()
    teardown_active_switcher()
    current_scene_name_cache = get_current_scene_name() or ""
    current_scene_uuid_cache = get_current_scene_uuid() or ""
    local src = obs.obs_frontend_get_current_scene()
    if not src then return end
    local scene = obs.obs_scene_from_source(src)
    if not scene then obs.obs_source_release(src); return end
    active = switcher_enabled and not is_current_scene_blacklisted()
    init_switcher_items(scene)
    obs.obs_source_release(src)
    if active then
        for _, game in ipairs(games) do
            connect_game(game)
        end
        start_reset()
    end
    last_foreground_hwnd = user32.GetForegroundWindow()
    local process = get_process_name_from_hwnd(last_foreground_hwnd)
    blacklist_active = blacklist[process] == true
    apply_visibility_state(process)
end

cancel_display_check = function()
    if not display_check_pending then return end
    local pending = display_check_pending
    display_check_pending = nil
    for _, source in pairs(pending.sources) do
        obs.obs_source_dec_showing(source)
        obs.obs_source_release(source)
    end
end

local function check_display_source()
    cancel_display_check()
    if not display_check_enabled then return end
    local current = obs.obs_frontend_get_current_scene()
    if not current then return end
    local scene = obs.obs_scene_from_source(current)
    local items = scene and obs.obs_scene_enum_items(scene)
    obs.obs_source_release(current)
    if not items then return end
    local sources = {}
    for _, item in ipairs(items) do
        local source = obs.obs_sceneitem_get_source(item)
        if source and obs.obs_source_get_id(source) == "monitor_capture" then
            local name = obs.obs_source_get_name(source)
            if name and not sources[name] then
                -- win-capture checks obs_source_showing. Leave scene visibility untouched.
                local ref = obs.obs_source_get_ref(source)
                if ref then
                    obs.obs_source_inc_showing(ref)
                    sources[name] = ref
                end
            end
        end
    end
    obs.sceneitem_list_release(items)
    if next(sources) then display_check_pending = {sources = sources, start_time = now_ms()} end
end

local function tick_display_check()
    if not display_check_pending then return end
    local pending = display_check_pending
    local expired = now_ms() - pending.start_time >= DISPLAY_CHECK_TIMEOUT_MS
    for name, source in pairs(pending.sources) do
        if obs.obs_source_get_width(source) > 0 and obs.obs_source_get_height(source) > 0 then
            pending.sources[name] = nil
            obs.obs_source_dec_showing(source)
            obs.obs_source_release(source)
        elseif expired and obs.obs_frontend_open_source_properties then
            obs.obs_frontend_open_source_properties(source)
        end
    end
    if expired or not next(pending.sources) then cancel_display_check() end
end

local function handle_scene_identity_change()
    local old_name = current_scene_name_cache
    local old_uuid = current_scene_uuid_cache
    local new_name = get_current_scene_name() or ""
    local new_uuid = get_current_scene_uuid() or ""
    if new_uuid == "" and new_name == old_name then
        new_uuid = old_uuid
    end
    if new_name == old_name and new_uuid == old_uuid then
        return
    end

    local old_blacklisted = scene_blacklist[old_name] == true
    local new_blacklisted = scene_blacklist[new_name] == true
    current_scene_name_cache = new_name
    current_scene_uuid_cache = new_uuid

    local uuid_known = old_uuid ~= "" and new_uuid ~= ""
    local refresh
    if uuid_known then
        refresh = new_uuid ~= old_uuid or old_blacklisted ~= new_blacklisted
    else
        refresh = new_name ~= old_name or old_blacklisted ~= new_blacklisted
    end

    if refresh then
        needs_refresh = true
        needs_display_check = true
    end
end

local function on_scene_changed(event, data)
    if event == obs.OBS_FRONTEND_EVENT_FINISHED_LOADING then
        obs_fully_loaded = true
        if not initialized then
            initialized = true
            collection_changed = false
            needs_refresh = false
            needs_display_check = false
            refresh_switcher()
            check_display_source()
        end
    elseif event == obs.OBS_FRONTEND_EVENT_SCENE_CHANGED then
        if initialized then
            last_scene_refresh_ms = now_ms()
            collection_changed = false
            needs_refresh = false
            needs_display_check = false
            refresh_switcher()
            check_display_source()
        end
    elseif event == obs.OBS_FRONTEND_EVENT_SCENE_LIST_CHANGED then
        if initialized then
            handle_scene_identity_change()
        end
    elseif event == obs.OBS_FRONTEND_EVENT_SCENE_COLLECTION_CHANGED then
        local now = now_ms()
        if now - last_scene_refresh_ms > SCENE_EVENT_DEBOUNCE_MS then
            collection_changed = true
            collection_changed_at = now
        end
    elseif event == obs.OBS_FRONTEND_EVENT_EXIT then
        if scene_change_connected and scene_change_callback then
            pcall(obs.obs_frontend_remove_event_callback, scene_change_callback)
            scene_change_connected = false
            scene_change_callback = nil
        end
    end
end
function script_tick(seconds)
    if scene_watch ~= nil and changed(scene_watch) ~= 0 then
        needs_refresh = true
        needs_display_check = true
        cancel_display_check()
    end
    tick_display_check()
    if not obs_fully_loaded then
        return
    end
    if not initialized then
        initialized = true
        collection_changed = false
        needs_refresh = false
        needs_display_check = false
        refresh_switcher()
        check_display_source()
        return
    end
    if collection_changed then
        if now_ms() - collection_changed_at >= SCENE_EVENT_DEBOUNCE_MS then
            collection_changed = false
            needs_refresh = false
            needs_display_check = false
            refresh_switcher()
            check_display_source()
        end
    elseif needs_refresh then
        needs_refresh = false
        refresh_switcher()
        if needs_display_check then
            needs_display_check = false
            check_display_source()
        end
    end
    if not active and #games == 0 then return end
    check_reset_timeout()
    local current_hwnd = user32.GetForegroundWindow()
    local focus_changed = current_hwnd ~= last_foreground_hwnd
    if focus_changed or capture_changed then
        local process = get_process_name_from_hwnd(current_hwnd)
        if is_valid_hwnd(current_hwnd) and not process and focus_changed and not capture_changed then return end
        if process or not is_valid_hwnd(current_hwnd) then
            last_foreground_hwnd = current_hwnd
        end
        capture_changed = false
        blacklist_active = blacklist[process] == true
        if active and (focus_changed or blacklist_active) then
            start_reset()
        end
        apply_visibility_state(process)
    end
end

function script_load(settings)
    load_scene_watch()
    init_locale()
    if settings then
        game_sources_str = obs.obs_data_get_string(settings, "game_source") or ""
        display_source_name = obs.obs_data_get_string(settings, "display_source") or ""
        window_sources_str = obs.obs_data_get_string(settings, "window_sources") or ""
        switcher_enabled = obs.obs_data_get_bool(settings, "switcher_enabled")
        stretch_enabled = obs.obs_data_get_bool(settings, "stretch_enabled")
        display_check_enabled = obs.obs_data_get_bool(settings, "display_check_enabled")
        update_blacklist(obs.obs_data_get_string(settings, "blacklist"))
        update_scene_blacklist(obs.obs_data_get_string(settings, "scene_blacklist"))
    end
    initialized = false
    local probe_scene = obs.obs_frontend_get_current_scene()
    if probe_scene then
        obs.obs_source_release(probe_scene)
        obs_fully_loaded = true
    else
        obs_fully_loaded = false
    end
    if not scene_change_connected then
        scene_change_callback = on_scene_changed
        obs.obs_frontend_add_event_callback(scene_change_callback)
        scene_change_connected = true
    end
end

function script_save(settings)
    obs.obs_data_set_string(settings, "game_source", game_sources_str)
    obs.obs_data_set_string(settings, "display_source", display_source_name)
    obs.obs_data_set_string(settings, "window_sources", window_sources_str)
    obs.obs_data_set_bool(settings, "switcher_enabled", switcher_enabled)
    obs.obs_data_set_bool(settings, "stretch_enabled", stretch_enabled)
    obs.obs_data_set_bool(settings, "display_check_enabled", display_check_enabled)
    obs.obs_data_set_string(settings, "blacklist", blacklist_str_val)
    obs.obs_data_set_string(settings, "scene_blacklist", scene_blacklist_str_val)
end

function script_update(settings)
    if not settings then return end
    local was_switcher_enabled = switcher_enabled
    local new_game_sources = obs.obs_data_get_string(settings, "game_source") or ""
    local new_display_name = obs.obs_data_get_string(settings, "display_source") or ""
    local new_window_sources = obs.obs_data_get_string(settings, "window_sources") or ""
    local new_blacklist_str = obs.obs_data_get_string(settings, "blacklist") or ""
    local new_scene_blacklist_str = obs.obs_data_get_string(settings, "scene_blacklist") or ""
    local new_switcher = obs.obs_data_get_bool(settings, "switcher_enabled")
    local new_stretch = obs.obs_data_get_bool(settings, "stretch_enabled")
    local new_display_check = obs.obs_data_get_bool(settings, "display_check_enabled")
    local current_scene_name = get_current_scene_name() or current_scene_name_cache
    local current_scene_was_blacklisted = scene_blacklist[current_scene_name] == true
    local current_scene_blacklist_changed = false
    local needs_heavy_reinit = false
    if new_game_sources ~= game_sources_str then
        game_sources_str = new_game_sources
        needs_heavy_reinit = true
    end
    local display_changed = new_display_name ~= display_source_name
    if display_changed then
        display_source_name = new_display_name
        needs_heavy_reinit = true
    end
    if new_window_sources ~= window_sources_str then
        window_sources_str = new_window_sources
        needs_heavy_reinit = true
    end
    if new_blacklist_str ~= blacklist_str_val then
        update_blacklist(new_blacklist_str)
        needs_heavy_reinit = true
    end
    if new_scene_blacklist_str ~= scene_blacklist_str_val then
        update_scene_blacklist(new_scene_blacklist_str)
        needs_heavy_reinit = true
        current_scene_blacklist_changed = current_scene_was_blacklisted ~= (scene_blacklist[current_scene_name] == true)
    end
    if new_switcher ~= switcher_enabled then
        switcher_enabled = new_switcher
        needs_heavy_reinit = true
    end
    if new_stretch ~= stretch_enabled then
        stretch_enabled = new_stretch
        needs_heavy_reinit = true
    end
    local check_changed = new_display_check ~= display_check_enabled
    if check_changed then
        display_check_enabled = new_display_check
        cancel_display_check()
    end
    local switched_off = was_switcher_enabled and not switcher_enabled
    local switched_on = (not was_switcher_enabled) and switcher_enabled
    if initialized and (switched_off or needs_heavy_reinit) then
        refresh_switcher()
    end
    if initialized and (check_changed or display_changed or switched_on or current_scene_blacklist_changed) then
        check_display_source()
    end
end

function script_defaults(settings)
    obs.obs_data_set_default_bool(settings, "switcher_enabled", false)
    obs.obs_data_set_default_bool(settings, "stretch_enabled", false)
    obs.obs_data_set_default_bool(settings, "display_check_enabled", false)
end

function script_unload()
    if scene_change_connected and scene_change_callback then
        pcall(obs.obs_frontend_remove_event_callback, scene_change_callback)
        scene_change_connected = false
        scene_change_callback = nil
    end
    cancel_display_check()
    disconnect_scene_signals()
    teardown_active_switcher()
    if watch_module ~= nil then kernel32.FreeLibrary(watch_module); watch_module = nil end
    if default_loc then pcall(obs.obs_data_release, default_loc); default_loc = nil end
    if current_loc then pcall(obs.obs_data_release, current_loc); current_loc = nil end
end

function script_properties()
    init_locale()
    local props = obs.obs_properties_create()
    obs.obs_properties_add_text(props, "script_description_text", getString("ScriptDescription"), obs.OBS_TEXT_INFO)
    local g_switcher_toggles = obs.obs_properties_create()
    obs.obs_properties_add_bool(g_switcher_toggles, "switcher_enabled", getString("SwitcherEnabled"))
    obs.obs_properties_add_bool(g_switcher_toggles, "stretch_enabled", getString("StretchEnabled"))
    obs.obs_properties_add_bool(g_switcher_toggles, "display_check_enabled", getString("DisplayCheckEnabled"))
    obs.obs_properties_add_group(props, "group_switcher_toggles", getString("GroupSwitcherManagement"), obs.OBS_GROUP_NORMAL, g_switcher_toggles)
    local g_switcher = obs.obs_properties_create()
    local function add_field(name, key)
        local field = obs.obs_properties_add_text(g_switcher, name, getString(key), obs.OBS_TEXT_DEFAULT)
        obs.obs_property_set_long_description(field, getString(key .. "Hint"))
    end

    add_field("display_source", "DisplaySource")
    add_field("game_source", "GameSources")
    add_field("window_sources", "WindowSources")
    add_field("blacklist", "Blacklist")
    add_field("scene_blacklist", "SceneBlacklist")
    obs.obs_properties_add_group(props, "group_switcher", getString("GroupSwitcherSettings"), obs.OBS_GROUP_NORMAL, g_switcher)
    return props
end
