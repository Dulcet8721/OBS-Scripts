local ffi = require("ffi")
ffi.cdef[[unsigned long GetCurrentProcessId(void);]]
local ipc_suffix = "_" .. tostring(ffi.C.GetCurrentProcessId())
local obs = obslua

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
    DWORD GetLastError(void);
    DWORD GetFileAttributesW(const wchar_t*);
    uint64_t GetTickCount64(void);
    BOOL CreatePipe(HANDLE*, HANDLE*, void*, DWORD);
    BOOL PeekNamedPipe(HANDLE, void*, DWORD, DWORD*, DWORD*, DWORD*);
    BOOL ReadFile(HANDLE, void*, DWORD, DWORD*, void*);
    BOOL TerminateProcess(HANDLE, UINT);
    BOOL DeleteFileW(const wchar_t*);
    BOOL MoveFileExW(const wchar_t*, const wchar_t*, DWORD);
    BOOL InitializeProcThreadAttributeList(void*, DWORD, DWORD, size_t*);
    BOOL UpdateProcThreadAttribute(void*, DWORD, size_t, void*, size_t, void*, void*);
    void DeleteProcThreadAttributeList(void*);
    typedef struct { STARTUPINFOW base; void* attributes; } EFCStartup;
    typedef struct { DWORD size; void* descriptor; BOOL inherit; } EFCSecurity;
    BOOL CloseHandle(HANDLE);
    typedef size_t SIZE_T;
    HANDLE CreateFileMappingW(HANDLE, void*, DWORD, DWORD, DWORD, const wchar_t*);
    void* MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, SIZE_T);
    BOOL UnmapViewOfFile(void*);
    HANDLE LoadLibraryW(const wchar_t*);
    void* GetProcAddress(HANDLE, const char*);
    BOOL FreeLibrary(HANDLE);
    typedef void (*efc_progress_fn)(const char*, const char*, const char*, const char*, int);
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

local function valid_exe(path)
    if not path or not path:lower():match('[/\\]ffmpeg%.exe$') or path:find('"', 1, true) then return false end
    local attrs = kernel32.GetFileAttributesW(utf8_to_wide(path))
    return attrs ~= 0xffffffff and bit.band(attrs, 16) == 0
end

local function find_ffmpeg()
    local dir = script_path():match("(.*[/\\])") or ""
    if valid_exe(dir .. "ffmpeg.exe") then return dir .. "ffmpeg.exe" end
    for folder in (os.getenv("PATH") or ""):gmatch("[^;]+") do
        local path = folder:gsub('"', '') .. "\\ffmpeg.exe"
        if valid_exe(path) then return path end
    end
    return ""
end

local encoders = {
    {id = "libx264", label = "x264", crf = "crf_value", default = 26, max = 51, options = "-preset veryfast -bf 0"},
    {id = "libsvtav1", label = "SVT-AV1", crf = "av1_crf", default = 48, max = 63, options = "-preset 8"}
}
local ffmpeg_path, encoder = "", encoders[1]
local checked_path, available, probe_job
local hw_priority = { "cuda", "qsv", "d3d11va", "dxva2" }
local hw_cache = {}
local LOCALE_BASENAME = "External FFmpeg Compress"
local default_loc = nil
local current_loc = nil
local input_file = ""
local crf_values = {}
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

local EFC_NOTIFY_NAME = "Local\\OBS_EFC_Notify_v1" .. ipc_suffix
local EFC_NOTIFY_HEADER = 8
local EFC_NOTIFY_SLOT = 1024
local EFC_NOTIFY_SLOTS = 128
local EFC_NOTIFY_TOTAL = EFC_NOTIFY_HEADER + EFC_NOTIFY_SLOT * EFC_NOTIFY_SLOTS
local EFC_NOTIFY_PAYLOAD_MAX = EFC_NOTIFY_SLOT - 8
local efc_notify_handle, efc_notify_view, efc_notify_hdr = nil, nil, nil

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

local function efc_notify_open()
    if efc_notify_view then return true end
    efc_notify_handle = kernel32.CreateFileMappingW(ffi.cast("HANDLE", -1), nil, 0x04, 0, EFC_NOTIFY_TOTAL, utf8_to_wide(EFC_NOTIFY_NAME))
    if efc_notify_handle == nil or efc_notify_handle == ffi.cast("HANDLE", 0) then
        efc_notify_handle = nil
        return false
    end
    efc_notify_view = kernel32.MapViewOfFile(efc_notify_handle, 0x000F001F, 0, 0, EFC_NOTIFY_TOTAL)
    if efc_notify_view == nil then
        kernel32.CloseHandle(efc_notify_handle)
        efc_notify_handle = nil
        return false
    end
    efc_notify_hdr = ffi.cast("unsigned int*", efc_notify_view)
    return true
end

local function efc_notify_close()
    if efc_notify_view then kernel32.UnmapViewOfFile(efc_notify_view); efc_notify_view = nil end
    if efc_notify_handle then kernel32.CloseHandle(efc_notify_handle); efc_notify_handle = nil end
    efc_notify_hdr = nil
end

local function efc_notify_write(path)
    if not efc_notify_view or not efc_notify_hdr then
        if not efc_notify_open() then return end
    end
    path = tostring(path or "")
    local plen = #path
    if plen == 0 or plen > EFC_NOTIFY_PAYLOAD_MAX then return end
    local ws = efc_notify_hdr[0]
    local idx = ws % EFC_NOTIFY_SLOTS
    local slot = ffi.cast("unsigned char*", efc_notify_view) + EFC_NOTIFY_HEADER + idx * EFC_NOTIFY_SLOT
    ffi.cast("unsigned int*", slot)[0] = 0
    ffi.cast("unsigned int*", slot + 4)[0] = plen
    ffi.copy(slot + 8, path, plen)
    efc_notify_hdr[0] = ws + 1
end

local function spawn(exe, args)
    local wide = utf8_to_wide(exe)
    local cmd = utf8_to_wide('"' .. exe .. '" ' .. args)
    if not wide or not cmd or ffi.sizeof(cmd) > 65534 then return end
    local pipe = ffi.new("HANDLE[2]")
    local sa = ffi.new("EFCSecurity")
    sa.size, sa.inherit = ffi.sizeof(sa), 1
    if kernel32.CreatePipe(pipe, pipe + 1, sa, 65536) == 0 then return end
    local si, pi = ffi.new("EFCStartup"), ffi.new("PROCESS_INFORMATION")
    si.base.cb, si.base.dwFlags = ffi.sizeof(si), 0x100
    si.base.hStdOutput, si.base.hStdError = pipe[1], pipe[1]
    -- Only pass the FFmpeg output pipe to the child process.
    local size = ffi.new("size_t[1]")
    kernel32.InitializeProcThreadAttributeList(nil, 1, 0, size)
    local attr = ffi.new("uint8_t[?]", tonumber(size[0]))
    local ok = false
    if kernel32.InitializeProcThreadAttributeList(attr, 1, 0, size) ~= 0 then
        si.attributes = attr
        if kernel32.UpdateProcThreadAttribute(attr, 0, 0x20002, pipe + 1, ffi.sizeof("HANDLE"), nil, nil) ~= 0 then
            ok = kernel32.CreateProcessW(wide, cmd, nil, nil, 1, CREATE_NO_WINDOW + 0x80000,
                nil, nil, ffi.cast("STARTUPINFOW*", si), pi) ~= 0
        end
        kernel32.DeleteProcThreadAttributeList(attr)
    end
    kernel32.CloseHandle(pipe[1])
    if not ok then kernel32.CloseHandle(pipe[0]); return end
    kernel32.CloseHandle(pi.hThread)
    return {process = pi.hProcess, pipe = pipe[0], buffer = ffi.new("char[8192]"), count = ffi.new("DWORD[1]")}
end

local function read_output(job)
    local parts = {}
    while kernel32.PeekNamedPipe(job.pipe, nil, 0, nil, job.count, nil) ~= 0 and job.count[0] > 0 do
        local n = math.min(8192, tonumber(job.count[0]))
        if kernel32.ReadFile(job.pipe, job.buffer, n, job.count, nil) == 0 or job.count[0] == 0 then break end
        parts[#parts+1] = ffi.string(job.buffer, job.count[0])
        if #parts == 16 then break end
    end
    return table.concat(parts)
end

local function close_process(job)
    kernel32.CloseHandle(job.pipe)
    kernel32.CloseHandle(job.process)
end

local function stop_process(job)
    kernel32.TerminateProcess(job.process, 1)
    kernel32.WaitForSingleObject(job.process, 2000)
end

-- Keep waits out of script_properties: OBS also needs the Lua mutex for video ticks.
local function cancel_probe()
    if not probe_job then return end
    kernel32.TerminateProcess(probe_job.process, 1)
    close_process(probe_job)
    probe_job = nil
end

local function probe(request, device)
    local args = "-hide_banner -encoders"
    if device then
        args = "-hide_banner -nostdin -loglevel quiet -init_hw_device " .. device ..
            " -f lavfi -i nullsrc -t 0.1 -f null -"
    end
    local job = spawn(request.path, args)
    if not job then return false end
    job.request, job.device, job.output = request, device, ""
    job.deadline = tonumber(kernel32.GetTickCount64()) + 5000
    probe_job = job
    return true
end

local function poll_probe()
    local job = probe_job
    if not job then return end
    job.output = job.output .. read_output(job)
    local state = kernel32.WaitForSingleObject(job.process, 0)
    if state == 258 and tonumber(kernel32.GetTickCount64()) < job.deadline and #job.output < 1048576 then return end
    local request = job.request
    local output
    if state == 0 then
        local code = ffi.new("DWORD[1]")
        if kernel32.GetExitCodeProcess(job.process, code) ~= 0 and code[0] == 0 then
            output = job.output .. read_output(job)
        end
        close_process(job)
        probe_job = nil
    else
        cancel_probe()
    end
    if request.path ~= ffmpeg_path or request.input ~= input_file or request.codec ~= encoder.id then return end
    if job.device then
        if output then table.insert(request.devices, job.device) end
    else
        -- This snapshot is for the properties UI only. Recheck even at the same path.
        checked_path, available = request.path, {}
        local found = false
        for _, codec in ipairs(encoders) do
            available[codec.id] = output ~= nil and output:find("%s" .. codec.id .. "%s") ~= nil
            if available[codec.id] then found = true end
        end
        if found and use_hw_accel and not hw_cache[request.path] then
            request.devices = {}
            request.index = 0
        end
    end
    -- Probe sequentially without blocking OBS. Only cache a completed scan.
    if request.devices then
        while request.index < #hw_priority do
            request.index = request.index + 1
            if probe(request, hw_priority[request.index]) then return end
        end
        hw_cache[request.path] = request.devices
    end
    if not available[encoder.id] then
        for _, codec in ipairs(encoders) do
            if available[codec.id] then
                encoder = codec
                if global_settings then obs.obs_data_set_string(global_settings, "encoder", codec.id) end
                break
            end
        end
    end
    if update_ui then update_ui(getString("GroupCompress"), "", "", "", -4) end
    return available[encoder.id]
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

local function show_in_explorer(path)
    local si, pi = ffi.new("STARTUPINFOW"), ffi.new("PROCESS_INFORMATION")
    si.cb = ffi.sizeof(si)
    local command = 'explorer.exe /select,"' .. path:gsub("/", "\\") .. '"'
    if kernel32.CreateProcessW(nil, utf8_to_wide(command), nil, nil, 0, CREATE_NO_WINDOW, nil, nil, si, pi) ~= 0 then
        kernel32.CloseHandle(pi.hThread)
        kernel32.CloseHandle(pi.hProcess)
    end
end

local function start_attempt(job, hw)
    local accel = hw and (" -hwaccel " .. hw) or ""
    local cmd = '-hide_banner -nostdin -nostats -progress pipe:1 -y' .. accel ..
        ' -i "' .. job.input .. '" -map 0:V:0 -map 0:a? -c:a copy ' .. job.options ..
        ' -f ' .. job.muxer .. ' "' .. job.temp .. '"'
    local process = spawn(job.exe, cmd)
    if not process then return false end
    job.process, job.pipe, job.buffer, job.count = process.process, process.pipe, process.buffer, process.count
    job.hw, job.pending, job.duration = hw, "", nil
    job.progress[0], job.progress[1] = -1, -1
    job.sample, job.speed = nil, nil
    return true
end

local function next_attempt(job)
    while job.attempt <= #job.devices do
        job.attempt = job.attempt + 1
        if start_attempt(job, job.devices[job.attempt]) then return true end
    end
    return false
end

local function parse_output(job)
    -- FFmpeg may split a progress line across two pipe reads.
    local data = job.pending .. read_output(job)
    local last = 1
    for line, pos in data:gmatch("([^\r\n]*)[\r\n]()") do
        last = pos
        local h, m, sec = line:match("^%s*Duration: (%d+):(%d+):([%d%.]+)")
        if h then
            job.duration = (tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec)) * 1000000
        end
        local us = tonumber(line:match("^out_time_us=(%d+)"))
        if us and job.duration and job.duration > 0 then
            local progress = math.min(9999, math.floor(us * 10000 / job.duration))
            job.progress[0], job.progress[1] = math.floor(progress / 100), progress
        elseif line == "progress=end" or line:find("Starting second pass: moving the moov atom", 1, true) then
            job.progress[0] = -2
        end
    end
    job.pending = data:sub(last):sub(-4096)
end

local formats = {mp4="mp4", mov="mov", mkv="matroska", ts="mpegts", flv="flv"}

local function compress_file(ready)
    if comp_state then
        if not comp_state.cancelling and kernel32.TerminateProcess(comp_state.process, 1) ~= 0 then
            comp_state.cancelling = true
            display_progress()
        end
        return false
    end
    local path = input_file
    if not path or path:find('"', 1, true) then return false end
    local dir, name = path:match("^(.*[/\\])([^/\\]+)$")
    local ext = path:lower():match("%.([%w]+)$")
    if not dir or not formats[ext] then return false end
    local attrs = kernel32.GetFileAttributesW(utf8_to_wide(path))
    if attrs == 0xffffffff or bit.band(attrs, 16) ~= 0 then return false end
    if not ready then
        if probe_job then cancel_probe() end
        if valid_exe(ffmpeg_path) then
            probe({path = ffmpeg_path, input = path, codec = encoder.id})
        end
        return false
    end
    local options = string.format("-c:v %s %s -crf %d -pix_fmt yuv420p",
        encoder.id, encoder.options, crf_values[encoder.crf] or encoder.default)
    if use_resolution then options = options .. " -vf scale=-2:" .. resolution_value end
    if use_fps then options = options .. " -r " .. fps_value end
    if ext ~= "mp4" and ext ~= "mkv" then
        name, ext = name .. ".mp4", "mp4"
    end
    if ext == "mp4" then options = options .. " -movflags +faststart" end
    local output = dir .. "Compressed " .. name
    -- Replace a previous result only after the new container is complete.
    local temp = dir .. "EFC-" .. kernel32.GetCurrentProcessId() .. "-" .. tostring(obs.os_gettime_ns()) .. ".tmp"
    local job = {exe = ffmpeg_path, input = path, output = output, temp = temp, options = options,
                 muxer = formats[ext], progress = {}, started = tonumber(kernel32.GetTickCount64())}
    job.devices = use_hw_accel and hw_cache[ffmpeg_path] or {}
    job.attempt = 0
    if not next_attempt(job) then
        obs.script_log(obs.LOG_WARNING, "External FFmpeg Compress: unable to start FFmpeg")
        return false
    end
    comp_state = job
    if global_settings then obs.obs_data_set_string(global_settings, "input_file", "") end
    input_file = ""
    return true
end

local function close_job()
    local job = comp_state
    close_process(job)
    kernel32.DeleteFileW(utf8_to_wide(job.temp))
    comp_state = nil
    display_progress()
end

function script_tick(seconds)
    if poll_probe() and not comp_state then compress_file(true) end
    local job = comp_state
    if not job then return end
    parse_output(job)
    if kernel32.WaitForSingleObject(job.process, 0) == 258 then
        display_progress()
        return
    end
    local code = ffi.new("DWORD[1]")
    local success = kernel32.GetExitCodeProcess(job.process, code) ~= 0 and code[0] == 0
    if not success and job.hw and not job.cancelling then
        local old = {process = job.process, pipe = job.pipe}
        if next_attempt(job) then
            close_process(old)
            return
        end
    end
    local path = job.output
    if success and not job.cancelling then
        success = kernel32.MoveFileExW(utf8_to_wide(job.temp), utf8_to_wide(path), 9) ~= 0
    else
        success = false
    end
    close_job()
    if not success then
        if not job.cancelling then
            obs.script_log(obs.LOG_WARNING, "External FFmpeg Compress: unable to save the compressed file")
        end
        return
    end
    efc_notify_write(path)
    if open_in_explorer then show_in_explorer(path) end
end

function script_load(settings)
    checked_path, hw_cache = nil, {}
    init_locale()
    local dir = script_path():match("(.*[/\\])") or ""
    ui_module = kernel32.LoadLibraryW(utf8_to_wide(dir .. "EFCProgress.dll"))
    if ui_module ~= nil then
        local proc = kernel32.GetProcAddress(ui_module, "efc_progress")
        if proc ~= nil then update_ui = ffi.cast("efc_progress_fn", proc) end
    end
    if not update_ui then
        obs.script_log(obs.LOG_WARNING, "External FFmpeg Compress: EFCProgress.dll unavailable")
    end
    if not obs.obs_data_has_user_value(settings, "ffmpeg_path") then
        obs.obs_data_set_string(settings, "ffmpeg_path", find_ffmpeg())
    end
    script_update(settings)
    efc_notify_open()
end

function script_save(settings)
    for key, value in pairs(crf_values) do
        obs.obs_data_set_int(settings, key, value)
    end
    obs.obs_data_set_bool(settings, "use_hw_accel", use_hw_accel)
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
    ffmpeg_path = obs.obs_data_get_string(settings, "ffmpeg_path")
    local selected = obs.obs_data_get_string(settings, "encoder")
    encoder = encoders[1]
    for _, codec in ipairs(encoders) do
        if codec.id == selected then encoder = codec end
        local value = obs.obs_data_get_int(settings, codec.crf)
        crf_values[codec.crf] = value >= 1 and value <= codec.max and value or codec.default
    end
    input_file = obs.obs_data_get_string(settings, "input_file")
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
    obs.obs_data_set_default_string(settings, "encoder", encoders[1].id)
    for _, codec in ipairs(encoders) do
        obs.obs_data_set_default_int(settings, codec.crf, codec.default)
    end
    obs.obs_data_set_default_bool(settings, "use_hw_accel", true)
    obs.obs_data_set_default_int(settings, "resolution_value", 1080)
    obs.obs_data_set_default_bool(settings, "use_resolution", false)
    obs.obs_data_set_default_int(settings, "fps_value", 60)
    obs.obs_data_set_default_bool(settings, "use_fps", false)
    obs.obs_data_set_default_bool(settings, "open_in_explorer", true)
end

function script_unload()
    cancel_probe()
    if comp_state then
        stop_process(comp_state)
        close_job()
    end
    efc_notify_close()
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
    local tools = obs.obs_properties_create()
    local path_prop = obs.obs_properties_add_path(tools, "ffmpeg_path", getString("FFmpegPath"),
        obs.OBS_PATH_FILE, "FFmpeg (ffmpeg.exe)", nil)
    obs.obs_properties_add_group(props, "group_ffmpeg", "FFmpeg", obs.OBS_GROUP_NORMAL, tools)
    local g_compress = obs.obs_properties_create()
    obs.obs_properties_add_path(g_compress, "input_file", getString("InputFile"), obs.OBS_PATH_FILE, getString("VideoFilesFilter"), nil)
    obs.obs_properties_add_bool(g_compress, "use_hw_accel", getString("UseHWDecoding"))
    local codecs = obs.obs_properties_add_list(g_compress, "encoder", getString("Encoder"),
        obs.OBS_COMBO_TYPE_LIST, obs.OBS_COMBO_FORMAT_STRING)
    local warning = obs.obs_properties_add_text(g_compress, "ffmpeg_missing", getString("MissingEncoder"), obs.OBS_TEXT_INFO)
    local sliders = {}
    for _, codec in ipairs(encoders) do
        sliders[codec.id] = obs.obs_properties_add_int_slider(g_compress, codec.crf, getString("CRFValue"), 1, codec.max, 1)
    end
    local function show_crf(settings)
        local selected = obs.obs_data_get_string(settings, "encoder")
        for id, slider in pairs(sliders) do
            obs.obs_property_set_visible(slider, id == selected)
        end
        return true
    end
    local function refresh_encoders(settings)
        local path = obs.obs_data_get_string(settings, "ffmpeg_path")
        if probe_job and probe_job.request.path ~= path then cancel_probe() end
        local supported = checked_path == path and available or nil
        obs.obs_property_list_clear(codecs)
        local first
        for _, codec in ipairs(encoders) do
            if not supported or supported[codec.id] then
                obs.obs_property_list_add_string(codecs, codec.label, codec.id)
                first = first or codec.id
            end
        end
        obs.obs_property_set_visible(warning, not first)
        return show_crf(settings)
    end
    if global_settings then refresh_encoders(global_settings) end
    obs.obs_property_set_modified_callback(path_prop, function(_, _, settings)
        return refresh_encoders(settings)
    end)
    obs.obs_property_set_modified_callback(codecs, function(_, _, settings) return show_crf(settings) end)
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
    obs.obs_properties_add_button(g_compress, "compress_button", button, function() return compress_file(false) end)
    refresh_needed = true
    obs.obs_properties_add_group(props, "group_compress", getString("GroupCompress"), obs.OBS_GROUP_NORMAL, g_compress)
    return props
end
