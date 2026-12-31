local obs = obslua
local ffi = require("ffi")

ffi.cdef[[
    typedef void* HANDLE;
    typedef int BOOL;
    typedef unsigned long DWORD;
    typedef unsigned int UINT;
    typedef unsigned short WORD;
    typedef unsigned char BYTE;
    typedef unsigned short wchar_t;

    typedef struct _STARTUPINFOW {
        DWORD cb;
        wchar_t* lpReserved;
        wchar_t* lpDesktop;
        wchar_t* lpTitle;
        DWORD dwX;
        DWORD dwY;
        DWORD dwXSize;
        DWORD dwYSize;
        DWORD dwXCountChars;
        DWORD dwYCountChars;
        DWORD dwFillAttribute;
        DWORD dwFlags;
        WORD wShowWindow;
        WORD cbReserved2;
        BYTE* lpReserved2;
        HANDLE hStdInput;
        HANDLE hStdOutput;
        HANDLE hStdError;
    } STARTUPINFOW;

    typedef struct _PROCESS_INFORMATION {
        HANDLE hProcess;
        HANDLE hThread;
        DWORD dwProcessId;
        DWORD dwThreadId;
    } PROCESS_INFORMATION;

    int MultiByteToWideChar(unsigned int CodePage, DWORD dwFlags, const char* lpMultiByteStr, int cbMultiByte, wchar_t* lpWideCharStr, int cchWideChar);
    BOOL CreateProcessW(const wchar_t* lpApplicationName, wchar_t* lpCommandLine, void* lpProcessAttributes, void* lpThreadAttributes, BOOL bInheritHandles, DWORD dwCreationFlags, void* lpEnvironment, const wchar_t* lpCurrentDirectory, STARTUPINFOW* lpStartupInfo, PROCESS_INFORMATION* lpProcessInformation);
    DWORD GetExitCodeProcess(HANDLE hProcess, DWORD* lpExitCode);
    DWORD WaitForSingleObject(HANDLE hHandle, DWORD dwMilliseconds);
    HANDLE GetModuleHandleA(const char*);
    DWORD GetModuleFileNameW(HANDLE, wchar_t*, DWORD);
    DWORD GetCurrentProcessId(void);
    uint64_t GetTickCount64(void);
    HANDLE CreateEventW(void*, BOOL, BOOL, const wchar_t*);
    BOOL SetEvent(HANDLE);
    BOOL CloseHandle(HANDLE);
    typedef size_t SIZE_T;
    HANDLE CreateFileMappingW(HANDLE, void*, DWORD, DWORD, DWORD, const wchar_t*);
    void* MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, SIZE_T);
    BOOL UnmapViewOfFile(void*);
    HANDLE LoadLibraryW(const wchar_t*);
    void* GetProcAddress(HANDLE, const char*);
    BOOL FreeLibrary(HANDLE);
    typedef void (*vc_progress_fn)(const char*, const char*, const char*, const char*, int);
]]

local kernel32 = ffi.load("kernel32")
local CREATE_NO_WINDOW = 0x08000000

local function utf8_to_wide(s)
    if not s or s == "" then return nil end
    local len = kernel32.MultiByteToWideChar(65001, 0, s, -1, nil, 0)
    if not len or len <= 0 then return nil end
    local buf = ffi.new("wchar_t[?]", len)
    if kernel32.MultiByteToWideChar(65001, 0, s, -1, buf, len) == 0 then return nil end
    return buf
end

local function obs_directory()
    local module = kernel32.GetModuleHandleA("obs.dll")
    if module == nil then return nil end
    local path = ffi.new("wchar_t[32768]")
    local n = kernel32.GetModuleFileNameW(module, path, 32768)
    if n == 0 or n >= 32768 then return nil end
    for i = n-1, 0, -1 do
        if path[i] == 92 or path[i] == 47 then
            path[i] = 0
            return path
        end
    end
end

local LOCALE_BASENAME = "Video Compress"
local default_loc = nil
local current_loc = nil
local input_file = ""
local crf_value = 26
local use_hw_accel = true
local resolution_value = 1080
local use_resolution = false
local fps_value = 60
local use_fps = false
local open_in_explorer = true
local global_settings = nil
local comp_state = nil
local ui_module, update_ui
local refresh_needed = false

local VC_NOTIFY_NAME = "Local\\OBS_VC_Notify_v1"
local VC_NOTIFY_HEADER = 8
local VC_NOTIFY_SLOT = 1024
local VC_NOTIFY_SLOTS = 128
local VC_NOTIFY_TOTAL = VC_NOTIFY_HEADER + VC_NOTIFY_SLOT * VC_NOTIFY_SLOTS
local VC_NOTIFY_PAYLOAD_MAX = VC_NOTIFY_SLOT - 8
local vc_notify_handle, vc_notify_view, vc_notify_hdr = nil, nil, nil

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

local function vc_notify_open()
    if vc_notify_view then return true end
    vc_notify_handle = kernel32.CreateFileMappingW(ffi.cast("HANDLE", -1), nil, 0x04, 0, VC_NOTIFY_TOTAL, utf8_to_wide(VC_NOTIFY_NAME))
    if vc_notify_handle == nil or vc_notify_handle == ffi.cast("HANDLE", 0) then
        vc_notify_handle = nil
        return false
    end
    vc_notify_view = kernel32.MapViewOfFile(vc_notify_handle, 0x000F001F, 0, 0, VC_NOTIFY_TOTAL)
    if vc_notify_view == nil then
        kernel32.CloseHandle(vc_notify_handle)
        vc_notify_handle = nil
        return false
    end
    vc_notify_hdr = ffi.cast("unsigned int*", vc_notify_view)
    return true
end

local function vc_notify_close()
    if vc_notify_view then kernel32.UnmapViewOfFile(vc_notify_view); vc_notify_view = nil end
    if vc_notify_handle then kernel32.CloseHandle(vc_notify_handle); vc_notify_handle = nil end
    vc_notify_hdr = nil
end

local function vc_notify_write(path)
    if not vc_notify_view or not vc_notify_hdr then
        if not vc_notify_open() then return end
    end
    path = tostring(path or "")
    local plen = #path
    if plen == 0 or plen > VC_NOTIFY_PAYLOAD_MAX then return end
    local ws = vc_notify_hdr[0]
    local idx = ws % VC_NOTIFY_SLOTS
    local slot = ffi.cast("unsigned char*", vc_notify_view) + VC_NOTIFY_HEADER + idx * VC_NOTIFY_SLOT
    ffi.cast("unsigned int*", slot)[0] = 0
    ffi.cast("unsigned int*", slot + 4)[0] = plen
    ffi.copy(slot + 8, path, plen)
    vc_notify_hdr[0] = ws + 1
end

local function launch(exe, command, directory)
    local si, pi = ffi.new("STARTUPINFOW"), ffi.new("PROCESS_INFORMATION")
    si.cb = ffi.sizeof(si)
    if kernel32.CreateProcessW(utf8_to_wide(exe), utf8_to_wide(command), nil, nil, 0,
        CREATE_NO_WINDOW, nil, directory, si, pi) == 0 then return end
    kernel32.CloseHandle(pi.hThread)
    return pi.hProcess
end

local function format_time(seconds)
    local minutes = math.floor(seconds / 60)
    if minutes >= 60 then
        return string.format("%d:%02d:%02d", math.floor(minutes / 60), minutes % 60, seconds % 60)
    end
    return string.format("%02d:%02d", minutes, seconds % 60)
end

local function remaining_time(job, progress, now)
    if not job.sample or progress < job.sample then
        job.speed = nil
        job.sample, job.sample_time = progress, now
    end
    local interval = now - job.sample_time
    if interval >= 1000 and progress > job.sample then
        local speed = (progress - job.sample) / interval
        job.speed = job.speed and job.speed * 0.8 + speed * 0.2 or speed
        job.sample, job.sample_time = progress, now
    end
    if not job.speed or interval > 5000 then return "—" end
    local seconds = math.ceil((10000 - progress) / job.speed / 1000)
    return "≈ " .. format_time(math.max(1, seconds))
end

local function display_progress()
    if not update_ui then return end
    local value, label = 0, ""
    if comp_state then
        local now = tonumber(kernel32.GetTickCount64())
        local elapsed = math.floor((now - comp_state.started) / 1000)
        value = comp_state.cancelling and -3 or tonumber(comp_state.progress[0])
        if value == comp_state.last_value and elapsed == comp_state.last_second and not refresh_needed then return end
        comp_state.last_value, comp_state.last_second = value, elapsed
        if value == -3 then
            label = getString("Cancelling")
        elseif value == -2 then
            label = getString("Finalizing")
        elseif value == -1 then
            label = getString("Compressing")
        else
            label = getString("Compressing") .. "  " .. value .. "%"
        end
        label = label .. "     " .. getString("Elapsed") .. " " .. format_time(elapsed)
        if value >= 0 then
            local progress = tonumber(comp_state.progress[1])
            if progress < 0 then progress = value * 100 end
            label = label .. "     " .. getString("Remaining") .. " " .. remaining_time(comp_state, progress, now)
        else
            comp_state.sample, comp_state.speed = nil, nil
        end
    end
    refresh_needed = false
    update_ui(getString("GroupCompress"), getString("CompressButton"), getString("Cancel"), label, value)
end

local function compress_file()
    if comp_state then
        if not comp_state.cancelling and kernel32.SetEvent(comp_state.stop) ~= 0 then
            comp_state.cancelling = true
            display_progress()
        end
        return false
    end
    if not input_file or input_file:find('"', 1, true) then return false end
    local dir, name = input_file:match("^(.*[/\\])([^/\\]+)$")
    if not dir then return false end
    local bin = obs_directory()
    if not bin or kernel32.GetModuleHandleA("avformat-62.dll") == nil then return false end
    local exe = (script_path():match("(.*[/\\])") or "") .. "VideoCompress.exe"
    local output = dir .. "Compressed " .. name
    local event = "Local\\VideoCompress_" .. kernel32.GetCurrentProcessId() .. "_" .. tostring(obs.os_gettime_ns())
    local stop = kernel32.CreateEventW(nil, 1, 0, utf8_to_wide(event))
    if stop == nil then return false end
    local mapping_name = event .. "_progress"
    local size = ffi.sizeof("int32_t[2]")
    local mapping = kernel32.CreateFileMappingW(ffi.cast("HANDLE", -1), nil, 4, 0, size, utf8_to_wide(mapping_name))
    local view = mapping ~= nil and kernel32.MapViewOfFile(mapping, 6, 0, 0, size) or nil
    if view == nil then
        if mapping ~= nil then kernel32.CloseHandle(mapping) end
        kernel32.CloseHandle(stop)
        return false
    end
    local progress = ffi.cast("volatile int32_t*", view)
    progress[0], progress[1] = -1, -1
    local cmd = string.format('"%s" "%s" "%s" %d %d %d %d "%s" "%s"', exe, input_file, output,
        crf_value, use_resolution and resolution_value or 0, use_fps and fps_value or 0,
        use_hw_accel and 1 or 0, event, mapping_name)
    local process = launch(exe, cmd, bin)
    if process == nil then
        kernel32.UnmapViewOfFile(view)
        kernel32.CloseHandle(mapping)
        kernel32.CloseHandle(stop)
        return false
    end
    comp_state = { process = process, output = output, stop = stop, mapping = mapping,
                   progress = progress, view = view, started = tonumber(kernel32.GetTickCount64()) }
    if global_settings then obs.obs_data_set_string(global_settings, "input_file", "") end
    input_file = ""
    return true
end

local function close_job()
    kernel32.UnmapViewOfFile(comp_state.view)
    kernel32.CloseHandle(comp_state.mapping)
    kernel32.CloseHandle(comp_state.process)
    kernel32.CloseHandle(comp_state.stop)
    comp_state = nil
    display_progress()
end

function script_tick(seconds)
    if not comp_state then return end
    if kernel32.WaitForSingleObject(comp_state.process, 0) == 258 then
        display_progress()
        return
    end
    local code = ffi.new("DWORD[1]")
    local success = kernel32.GetExitCodeProcess(comp_state.process, code) ~= 0 and code[0] == 0
    local path = comp_state.output
    close_job()
    if not success then return end
    vc_notify_write(path)
    if open_in_explorer then
        local h = launch(nil, 'explorer.exe /select,"' .. path:gsub("/", "\\") .. '"', nil)
        if h ~= nil then kernel32.CloseHandle(h) end
    end
end

function script_load(settings)
    init_locale()
    local dir = script_path():match("(.*[/\\])") or ""
    ui_module = kernel32.LoadLibraryW(utf8_to_wide(dir .. "VCProgress.dll"))
    if ui_module ~= nil then
        local proc = kernel32.GetProcAddress(ui_module, "vc_progress")
        if proc ~= nil then update_ui = ffi.cast("vc_progress_fn", proc) end
    end
    if not update_ui then
        obs.script_log(obs.LOG_WARNING, "Video Compress: VCProgress.dll unavailable")
    end
    script_update(settings)
    vc_notify_open()
end

function script_save(settings)
    obs.obs_data_set_bool(settings, "use_hw_accel", use_hw_accel)
    obs.obs_data_set_int(settings, "crf_value", crf_value)
    obs.obs_data_set_bool(settings, "use_resolution", use_resolution)
    obs.obs_data_set_int(settings, "resolution_value", resolution_value)
    obs.obs_data_set_bool(settings, "use_fps", use_fps)
    obs.obs_data_set_int(settings, "fps_value", fps_value)
    obs.obs_data_set_bool(settings, "open_in_explorer", open_in_explorer)
end

function script_update(settings)
    if not settings then return end
    obs.obs_data_addref(settings)
    if global_settings then
        obs.obs_data_release(global_settings)
    end
    global_settings = settings
    input_file = obs.obs_data_get_string(settings, "input_file")
    if obs.obs_data_has_user_value(settings, "crf_value") then
        crf_value = obs.obs_data_get_int(settings, "crf_value")
    end
    use_hw_accel = obs.obs_data_get_bool(settings, "use_hw_accel")
    if obs.obs_data_has_user_value(settings, "resolution_value") then
        resolution_value = obs.obs_data_get_int(settings, "resolution_value")
    end
    use_resolution = obs.obs_data_get_bool(settings, "use_resolution")
    if obs.obs_data_has_user_value(settings, "fps_value") then
        fps_value = obs.obs_data_get_int(settings, "fps_value")
    end
    use_fps = obs.obs_data_get_bool(settings, "use_fps")
    open_in_explorer = obs.obs_data_get_bool(settings, "open_in_explorer")
end

function script_defaults(settings)
    obs.obs_data_set_default_int(settings, "crf_value", 26)
    obs.obs_data_set_default_bool(settings, "use_hw_accel", true)
    obs.obs_data_set_default_int(settings, "resolution_value", 1080)
    obs.obs_data_set_default_bool(settings, "use_resolution", false)
    obs.obs_data_set_default_int(settings, "fps_value", 60)
    obs.obs_data_set_default_bool(settings, "use_fps", false)
    obs.obs_data_set_default_bool(settings, "open_in_explorer", true)
end

function script_unload()
    if comp_state then
        kernel32.SetEvent(comp_state.stop)
        close_job()
    end
    vc_notify_close()
    update_ui = nil
    if ui_module ~= nil then kernel32.FreeLibrary(ui_module); ui_module = nil end
    if global_settings then pcall(obs.obs_data_release, global_settings); global_settings = nil end
    if default_loc then pcall(obs.obs_data_release, default_loc); default_loc = nil end
    if current_loc then pcall(obs.obs_data_release, current_loc); current_loc = nil end
end

function script_properties()
    init_locale()
    local props = obs.obs_properties_create()
    obs.obs_properties_add_text(props, "script_description_text", getString("ScriptDescription"), obs.OBS_TEXT_INFO)
    local g_compress = obs.obs_properties_create()
    obs.obs_properties_add_path(g_compress, "input_file", getString("InputFile"), obs.OBS_PATH_FILE, getString("VideoFilesFilter"), nil)
    obs.obs_properties_add_bool(g_compress, "use_hw_accel", getString("UseHWDecoding"))
    obs.obs_properties_add_int_slider(g_compress, "crf_value", getString("CRFValue"), 1, 51, 1)
    local res_list = obs.obs_properties_add_list(g_compress, "resolution_value", getString("Resolution"), obs.OBS_COMBO_TYPE_LIST, obs.OBS_COMBO_FORMAT_INT)
    obs.obs_property_list_add_int(res_list, "144p", 144)
    obs.obs_property_list_add_int(res_list, "240p", 240)
    obs.obs_property_list_add_int(res_list, "360p", 360)
    obs.obs_property_list_add_int(res_list, "480p", 480)
    obs.obs_property_list_add_int(res_list, "720p", 720)
    obs.obs_property_list_add_int(res_list, "1080p", 1080)
    obs.obs_property_list_add_int(res_list, "1440p", 1440)
    obs.obs_property_list_add_int(res_list, "2160p", 2160)
    obs.obs_properties_add_bool(g_compress, "use_resolution", getString("UseResolution"))
    obs.obs_properties_add_int_slider(g_compress, "fps_value", getString("FPSValue"), 10, 60, 1)
    obs.obs_properties_add_bool(g_compress, "use_fps", getString("UseFPS"))
    obs.obs_properties_add_bool(g_compress, "open_in_explorer", getString("OpenInExplorer"))
    local button = comp_state and getString("Cancel") or getString("CompressButton")
    if not update_ui then button = getString("CompressButton") .. " / " .. getString("Cancel") end
    obs.obs_properties_add_button(g_compress, "compress_button", button, compress_file)
    refresh_needed = true
    obs.obs_properties_add_group(props, "group_compress", getString("GroupCompress"), obs.OBS_GROUP_NORMAL, g_compress)
    return props
end
