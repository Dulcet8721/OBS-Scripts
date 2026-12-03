local obs = obslua
local LOCALE_NAME = "Notifier"
local SFO_STATUS_NAME = "Local\\OBS_SFO_Status_v1"
local SFO_STATUS_SIZE = 16
local SFO_MOVED_NAME = "Local\\OBS_SFO_Moved_v1"
local SFO_MOVED_HEADER = 8
local SFO_MOVED_SLOT = 2048
local SFO_MOVED_SLOTS = 128
local SFO_MOVED_TOTAL = SFO_MOVED_HEADER + SFO_MOVED_SLOT * SFO_MOVED_SLOTS
local SFO_MOVED_PAYLOAD_MAX = SFO_MOVED_SLOT - 12
local PR_NOTIFY_NAME = "Local\\OBS_PR_Notify_v1"
local PR_NOTIFY_HEADER = 8
local PR_NOTIFY_SLOT = 1024
local PR_NOTIFY_SLOTS = 128
local PR_NOTIFY_TOTAL = PR_NOTIFY_HEADER + PR_NOTIFY_SLOT * PR_NOTIFY_SLOTS
local PR_NOTIFY_PAYLOAD_MAX = PR_NOTIFY_SLOT - 8
local TR_NOTIFY_NAME = "Local\\OBS_TR_Notify_v1"
local TR_NOTIFY_HEADER = 8
local TR_NOTIFY_SLOT = 1024
local TR_NOTIFY_SLOTS = 128
local TR_NOTIFY_TOTAL = TR_NOTIFY_HEADER + TR_NOTIFY_SLOT * TR_NOTIFY_SLOTS
local TR_NOTIFY_PAYLOAD_MAX = TR_NOTIFY_SLOT - 8
local EFC_NOTIFY_NAME = "Local\\OBS_EFC_Notify_v1"
local EFC_NOTIFY_HEADER = 8
local EFC_NOTIFY_SLOT = 1024
local EFC_NOTIFY_SLOTS = 128
local EFC_NOTIFY_TOTAL = EFC_NOTIFY_HEADER + EFC_NOTIFY_SLOT * EFC_NOTIFY_SLOTS
local EFC_NOTIFY_PAYLOAD_MAX = EFC_NOTIFY_SLOT - 8
local TR_STATUS_NAME = "Local\\OBS_TR_Status_v1"
local TR_STATUS_SIZE = 16
local PR_STATUS_NAME = "Local\\OBS_PR_Status_v1"
local PR_STATUS_SIZE = 16
local UTF8_CP = 65001
local WND_CLASS_NAME = "NotifierAlertBox"
local WND_TITLE_NAME = "NotifierAlert"

local CONFIG = {
    visual_enabled = true,
    sound_enabled = true,
    show_meta_line = true,
    scale = 100,
    position = "top_right",
    duration = 3.0,
    sound_file = "",
    sound_volume = 100
}

local STATE = {
    sfo_moved_rs = nil,
    pr_notify_rs = nil,
    tr_notify_rs = nil,
    efc_notify_rs = nil,
    pending = {},
    alert_queue = {},
    active_alert = nil,
    sound_deadline = 0,
    sound_files = {},
    sound_cache = nil,
    event_callback = nil,
    exiting = false,
    popup_hwnd = nil,
    popup_hinstance = nil,
    popup_class_atom = nil,
    title_font = nil,
    body_font = nil,
    meta_font = nil,
    alpha_value = 0,
    alpha_ramp = 0,
    popup_deadline = 0,
    heading_text = "",
    body_text = "",
    meta_text = "",
    lang_is_ru = false,
    fonts_need_refresh = false,
    active_scale = nil,
    active_show_meta = nil,
    active_visual = nil,
    backbuffer_dc = nil,
    backbuffer_bitmap = nil,
    backbuffer_prev = nil,
    backbuffer_w = 0,
    backbuffer_h = 0
}

local ffi = require("ffi")

ffi.cdef[[
    typedef void* HANDLE;
    typedef void* HWND;
    typedef void* HINSTANCE;
    typedef void* HDC;
    typedef void* HFONT;
    typedef void* HGDIOBJ;
    typedef void* HBRUSH;
    typedef void* HICON;
    typedef void* HCURSOR;
    typedef void* HBITMAP;
    typedef unsigned long DWORD;
    typedef int BOOL;
    typedef unsigned int UINT;
    typedef long LONG;
    typedef int64_t LONG_PTR;
    typedef uint64_t UINT_PTR;
    typedef UINT_PTR WPARAM;
    typedef LONG_PTR LPARAM;
    typedef LONG_PTR LRESULT;
    typedef unsigned short ATOM;
    typedef unsigned char BYTE;
    typedef DWORD COLORREF;
    typedef const char* LPCSTR;
    typedef const unsigned short* LPCWSTR;
    typedef unsigned short wchar_t;
    typedef size_t SIZE_T;
    int MultiByteToWideChar(UINT CodePage, DWORD dwFlags, const char* lpMultiByteStr, int cbMultiByte, unsigned short* lpWideCharStr, int cchWideChar);
    int WideCharToMultiByte(UINT CodePage, DWORD dwFlags, const unsigned short* lpWideCharStr, int cchWideChar, char* lpMultiByteStr, int cbMultiByte, const char* lpDefaultChar, int* lpUsedDefaultChar);
    HANDLE CreateFileMappingW(HANDLE, void*, DWORD, DWORD, DWORD, LPCWSTR);
    HANDLE OpenFileMappingW(DWORD, BOOL, LPCWSTR);
    void* MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, SIZE_T);
    BOOL UnmapViewOfFile(void*);
    BOOL CloseHandle(HANDLE);
    HANDLE CreateFileW(const wchar_t*, DWORD, DWORD, void*, DWORD, DWORD, HANDLE);
    BOOL ReadFile(HANDLE, void*, DWORD, DWORD*, void*);
    BOOL SetFilePointerEx(HANDLE, int64_t, int64_t*, DWORD);
    typedef LRESULT (*WNDPROC)(HWND, UINT, WPARAM, LPARAM);
    typedef struct tagWNDCLASSEXA {
        UINT cbSize;
        UINT style;
        WNDPROC lpfnWndProc;
        int cbClsExtra;
        int cbWndExtra;
        HINSTANCE hInstance;
        HICON hIcon;
        HCURSOR hCursor;
        HBRUSH hbrBackground;
        LPCSTR lpszMenuName;
        LPCSTR lpszClassName;
        HICON hIconSm;
    } WNDCLASSEXA;
    ATOM RegisterClassExA(const WNDCLASSEXA* lpwcx);
    BOOL UnregisterClassA(LPCSTR lpClassName, HINSTANCE hInstance);
    HWND CreateWindowExA(DWORD, LPCSTR, LPCSTR, DWORD, int, int, int, int, HWND, void*, HINSTANCE, void*);
    BOOL DestroyWindow(HWND);
    BOOL ShowWindow(HWND, int);
    BOOL ShowWindowAsync(HWND, int);
    BOOL SetLayeredWindowAttributes(HWND, COLORREF, BYTE, DWORD);
    BOOL SetWindowPos(HWND, HWND, int, int, int, int, UINT);
    LRESULT DefWindowProcA(HWND, UINT, WPARAM, LPARAM);
    BOOL IsWindow(HWND);
    HDC GetDC(HWND);
    int ReleaseDC(HWND, HDC);
    HINSTANCE GetModuleHandleA(LPCSTR);
    int GetSystemMetrics(int);
    HWND FindWindowA(LPCSTR, LPCSTR);
    BOOL PostMessageA(HWND, UINT, WPARAM, LPARAM);
    typedef struct tagRECT { LONG left, top, right, bottom; } RECT;
    BOOL GetClientRect(HWND, RECT*);
    HDC CreateCompatibleDC(HDC);
    HBITMAP CreateCompatibleBitmap(HDC, int, int);
    BOOL DeleteDC(HDC);
    BOOL BitBlt(HDC, int, int, int, int, HDC, int, int, DWORD);
    HFONT CreateFontA(int, int, int, int, int, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, LPCSTR);
    HGDIOBJ SelectObject(HDC, HGDIOBJ);
    BOOL DeleteObject(HGDIOBJ);
    int SetBkMode(HDC, int);
    COLORREF SetTextColor(HDC, COLORREF);
    int DrawTextW(HDC, LPCWSTR, int, RECT*, UINT);
    int DrawTextA(HDC, LPCSTR, int, RECT*, UINT);
    HBRUSH CreateSolidBrush(COLORREF);
    int FillRect(HDC, const RECT*, HBRUSH);
    BOOL PlaySoundW(LPCWSTR, HINSTANCE, DWORD);
    typedef struct {
        DWORD dwFileAttributes;
        DWORD ftCreationTime_L; DWORD ftCreationTime_H;
        DWORD ftLastAccessTime_L; DWORD ftLastAccessTime_H;
        DWORD ftLastWriteTime_L; DWORD ftLastWriteTime_H;
        DWORD nFileSizeHigh;
        DWORD nFileSizeLow;
        DWORD dwReserved0;
        DWORD dwReserved1;
        unsigned short cFileName[260];
        unsigned short cAlternateFileName[14];
    } WIN32_FIND_DATAW;
    HANDLE FindFirstFileW(LPCWSTR, void*);
    BOOL FindNextFileW(HANDLE, void*);
    BOOL FindClose(HANDLE);
]]

local kernel32 = ffi.load("kernel32")
local user32 = ffi.load("user32")
local gdi32 = ffi.load("gdi32")
local winmm = ffi.load("winmm")

local function rgb(r, g, b)
    return (b * 65536) + (g * 256) + r
end

local WIN = {
    WS_POPUP = 0x80000000,
    WS_EX_TOPMOST = 0x00000008,
    WS_EX_TOOLWINDOW = 0x00000080,
    WS_EX_NOACTIVATE = 0x08000000,
    WS_EX_LAYERED = 0x00080000,
    WS_EX_TRANSPARENT = 0x00000020,
    SW_HIDE = 0,
    SW_SHOWNOACTIVATE = 4,
    SWP_NOACTIVATE = 0x0010,
    SWP_ASYNCWINDOWPOS = 0x4000,
    LWA_ALPHA = 0x00000002,
    SM_CXSCREEN = 0,
    SM_CYSCREEN = 1,
    FW_BOLD = 700,
    DEFAULT_CHARSET = 1,
    OUT_DEFAULT_PRECIS = 0,
    CLIP_DEFAULT_PRECIS = 0,
    CLEARTYPE_QUALITY = 5,
    DEFAULT_PITCH = 0,
    DT_CENTER = 0x00000001,
    DT_VCENTER = 0x00000004,
    DT_SINGLELINE = 0x00000020,
    TRANSPARENT = 1,
    SND_FILENAME = 0x00020000,
    SND_ASYNC = 0x0001,
    SND_NODEFAULT = 0x0002,
    SND_MEMORY = 0x0004,
    CS_HREDRAW = 0x0002,
    CS_VREDRAW = 0x0001,
    BG_COLOR = rgb(30, 30, 30),
    MAIN_COLOR = rgb(255, 255, 255),
    SUB_COLOR = rgb(200, 200, 200),
    STRIPE_COLOR = rgb(115, 180, 0),
    SRCCOPY = 0x00CC0020,
    WM_CLOSE = 0x0010
}

local PANEL_W = 350
local PANEL_H = 100
local LEGACY_PANEL_H = 80
local PANEL_INSET = 16
local ALPHA_STEP = 10
local ALPHA_LIMIT = 240
local TICK_MS = 10
local HEADING_PX = -18
local BODY_PX = -16
local META_PX = -14
local STRIPE_PX = 5
local CENTER_TEXT = WIN.DT_CENTER + WIN.DT_VCENTER + WIN.DT_SINGLELINE

local function timestamp_ms()
    if obs.os_gettime_ns then
        local v = tonumber(obs.os_gettime_ns())
        if v then
            return v / 1000000
        end
    end
    return os.time() * 1000
end

local default_loc = nil
local current_loc = nil
local locale_initialized = false

local function load_locale_file(path)
    if not obs.obs_data_create_from_json_file then return nil end
    local ok, data = pcall(obs.obs_data_create_from_json_file, path)
    return ok and data or nil
end

local function init_locale()
    if locale_initialized then return end
    locale_initialized = true
    local source = type(script_path) == "function" and script_path() or nil
    local dir = source and source:match("(.*[/\\])") or ""
    local loc_dir = dir .. "locale/"
    local lang = "en-US"
    if obs.obs_get_locale then
        lang = obs.obs_get_locale() or lang
    end
    STATE.lang_is_ru = tostring(lang):sub(1, 2):lower() == "ru"
    default_loc = load_locale_file(loc_dir .. "en-US " .. LOCALE_NAME .. ".json")
    current_loc = load_locale_file(loc_dir .. tostring(lang) .. " " .. LOCALE_NAME .. ".json")
        or load_locale_file(loc_dir .. tostring(lang):sub(1, 2) .. " " .. LOCALE_NAME .. ".json")
end

local function getString(key)
    init_locale()
    local value = current_loc and obs.obs_data_get_string(current_loc, key) or ""
    if value == "" and default_loc then
        value = obs.obs_data_get_string(default_loc, key)
    end
    return value ~= "" and value or key
end

local function normalize_slashes(p)
    return (tostring(p or ""):gsub("\\", "/"))
end

local function dirname(p)
    p = normalize_slashes(p)
    return p:match("^(.*)/[^/]*$") or "."
end

local function basename(p)
    p = normalize_slashes(p)
    return p:match("([^/]+)$") or p
end

local function output_directory(output)
    if not output then return nil end
    local settings = obs.obs_output_get_settings(output)
    if not settings then return nil end
    local dir = obs.obs_data_get_string(settings, "directory")
    obs.obs_data_release(settings)
    if dir == "" then return nil end
    return dir
end

local function replay_directory()
    local out = obs.obs_frontend_get_replay_buffer_output()
    if not out then return nil end
    local dir = output_directory(out)
    obs.obs_output_release(out)
    return dir
end

local function recording_directory()
    local out = obs.obs_frontend_get_recording_output()
    if not out then return nil end
    local dir = output_directory(out)
    obs.obs_output_release(out)
    return dir
end

local function profile_recording_directory()
    if not obs.obs_frontend_get_profile_config or not obs.config_get_string then return nil end
    local config = obs.obs_frontend_get_profile_config()
    if not config then return nil end
    local mode = obs.config_get_string(config, "Output", "Mode") or ""
    local dir = nil
    if mode:lower() == "advanced" then
        local rt = obs.config_get_string(config, "AdvOut", "RecType") or ""
        if rt ~= "Standard" then
            dir = obs.config_get_string(config, "AdvOut", "FFFilePath")
        else
            dir = obs.config_get_string(config, "AdvOut", "RecFilePath")
        end
    else
        dir = obs.config_get_string(config, "SimpleOutput", "FilePath")
    end
    if dir == "" then dir = nil end
    return dir
end

local function root_folder_basename(media_type, file_path)
    local dir = nil
    if media_type == "screenshot" then
        dir = profile_recording_directory() or recording_directory()
    elseif media_type == "recording" then
        dir = recording_directory()
    else
        dir = replay_directory()
    end
    if not dir or dir == "" then
        dir = dirname(file_path)
    end
    dir = normalize_slashes(dir):gsub("/+$", "")
    return basename(dir)
end

local function replay_max_duration()
    local out = obs.obs_frontend_get_replay_buffer_output()
    if not out then return nil end
    local settings = obs.obs_output_get_settings(out)
    local v = settings and tonumber(obs.obs_data_get_int(settings, "max_time_sec")) or 0
    if settings then obs.obs_data_release(settings) end
    obs.obs_output_release(out)
    if v and v > 0 then return v end
    return nil
end

local function bridge_wide(s)
    local b = ffi.new("unsigned short[?]", #s + 1)
    for i = 1, #s do
        b[i-1] = s:byte(i)
    end
    b[#s] = 0
    return b
end

local function wide(s)
    if not s or s == "" then return nil end
    local len = kernel32.MultiByteToWideChar(UTF8_CP, 0, s, -1, nil, 0)
    if not len or len <= 0 then return nil end
    local buf = ffi.new("unsigned short[?]", len)
    if kernel32.MultiByteToWideChar(UTF8_CP, 0, s, -1, buf, len) == 0 then return nil end
    return buf
end

local GENERIC_READ = 0x80000000
local FILE_SHARE_READ = 0x00000001
local OPEN_EXISTING = 3
local IMAGE_HEADER_MAX = 262144

local function file_size(path)
    local w = wide(path)
    if not w then return nil end
    local dat = ffi.new("WIN32_FIND_DATAW")
    local h = kernel32.FindFirstFileW(w, dat)
    if h == nil or h == ffi.cast("HANDLE", -1) or h == ffi.cast("HANDLE", 0) then return nil end
    kernel32.FindClose(h)
    return tonumber(dat.nFileSizeHigh) * 4294967296 + tonumber(dat.nFileSizeLow)
end

local function read_file_header(path, nbytes)
    local w = wide(path)
    if not w then return nil end
    local h = kernel32.CreateFileW(w, GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, 0, nil)
    if h == nil or h == ffi.cast("HANDLE", -1) or h == ffi.cast("HANDLE", 0) then return nil end
    local buf = ffi.new("unsigned char[?]", nbytes)
    local read = ffi.new("DWORD[1]")
    local ok = kernel32.ReadFile(h, buf, nbytes, read, nil)
    kernel32.CloseHandle(h)
    if ok == 0 or read[0] == 0 then return nil end
    return buf, tonumber(read[0])
end

local function image_resolution(path)
    if not path or path == "" then return nil end
    local buf, n = read_file_header(path, IMAGE_HEADER_MAX)
    if not buf or not n or n < 24 then return nil end
    local png_sig = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A }
    for i = 1, 8 do
        if buf[i-1] ~= png_sig[i] then
            png_sig = nil
            break
        end
    end
    if png_sig and n >= 24 then
        return string.format("%dx%d", buf[16] * 16777216 + buf[17] * 65536 + buf[18] * 256 + buf[19],
            buf[20] * 16777216 + buf[21] * 65536 + buf[22] * 256 + buf[23])
    end
    if buf[0] == 0x42 and buf[1] == 0x4D and n >= 26 then
        local function le32(off)
            local v = buf[off] + buf[off+1] * 256 + buf[off+2] * 65536 + buf[off+3] * 16777216
            if v >= 2147483648 then v = v - 4294967296 end
            return v
        end
        local wpx = le32(18)
        local hpx = le32(22)
        if wpx > 0 and hpx ~= 0 then
            return string.format("%dx%d", wpx, math.abs(hpx))
        end
        return nil
    end
    if buf[0] == 0xFF and buf[1] == 0xD8 then
        local pos = 2
        while pos + 9 <= n do
            if buf[pos] ~= 0xFF then
                pos = pos + 1
            else
                while buf[pos] == 0xFF do pos = pos + 1 end
                local marker = buf[pos]
                if marker == 0xD8 or (marker >= 0xD0 and marker <= 0xD7) or marker == 0x01 then
                    pos = pos + 1
                elseif marker == 0xDA or marker == 0xD9 then
                    return nil
                else
                    local seglen = buf[pos+1] * 256 + buf[pos+2]
                    if seglen < 2 then return nil end
                    local is_sof = (marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC)
                    if is_sof and pos + 8 <= n then
                        local hpx = buf[pos+4] * 256 + buf[pos+5]
                        local wpx = buf[pos+6] * 256 + buf[pos+7]
                        if wpx > 0 and hpx > 0 then
                            return string.format("%dx%d", wpx, hpx)
                        end
                        return nil
                    end
                    pos = pos + seglen + 1
                end
            end
        end
    end
    return nil
end

local MKV_SCAN_MAX = 524288
local VIDEO_DURATION_MIN = 0.2
local VIDEO_DURATION_MAX = 86400

local function video_duration_sec(d)
    if not d or d ~= d or d <= VIDEO_DURATION_MIN or d > VIDEO_DURATION_MAX then return nil end
    return d
end

local function mp4_video_duration(path)
    local w = wide(path)
    if not w then return nil end
    local h = kernel32.CreateFileW(w, GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, 0, nil)
    if h == nil or h == ffi.cast("HANDLE", -1) or h == ffi.cast("HANDLE", 0) then return nil end
    local result
    local ok, err = pcall(function()
        local newpos = ffi.new("int64_t[1]")
        local function read_at(off, buf, nbytes)
            if kernel32.SetFilePointerEx(h, off, newpos, 0) == 0 then return false end
            local got = ffi.new("DWORD[1]")
            if kernel32.ReadFile(h, buf, nbytes, got, nil) == 0 then return false end
            return got[0] == nbytes
        end
        local function u32be(b, o)
            return b[o] * 16777216 + b[o + 1] * 65536 + b[o + 2] * 256 + b[o + 3]
        end
        local function u64be(b, o)
            return u32be(b, o) * 4294967296 + u32be(b, o + 4)
        end
        local pos = 0
        while true do
            local hdr = ffi.new("unsigned char[8]")
            if not read_at(pos, hdr, 8) then break end
            local size = u32be(hdr, 0)
            local tag = ffi.string(hdr + 4, 4)
            if size == 1 then
                local ext = ffi.new("unsigned char[8]")
                if not read_at(pos + 8, ext, 8) then break end
                size = u64be(ext, 0)
            end
            if size == 0 then size = 8 end
            if tag == "moov" then
                local cpos = pos + 8
                while true do
                    local chdr = ffi.new("unsigned char[8]")
                    if not read_at(cpos, chdr, 8) then break end
                    local csize = u32be(chdr, 0)
                    local ctag = ffi.string(chdr + 4, 4)
                    if csize == 0 then csize = 8 end
                    if ctag == "mvhd" then
                        local v = ffi.new("unsigned char[40]")
                        if read_at(cpos + 8, v, 40) then
                            local ts, dur
                            if v[0] == 1 then
                                ts = u32be(v, 20)
                                dur = u64be(v, 24)
                            else
                                ts = u32be(v, 12)
                                dur = u32be(v, 16)
                            end
                            if ts and ts > 0 and dur and dur > 0 then
                                result = video_duration_sec(dur / ts)
                            end
                        end
                        break
                    end
                    cpos = cpos + csize
                end
                break
            end
            if size <= 0 then break end
            pos = pos + size
        end
    end)
    kernel32.CloseHandle(h)
    if not ok then
        return nil
    end
    return result
end

local function mkv_video_duration(path)
    local buf, n = read_file_header(path, MKV_SCAN_MAX)
    if not buf or not n or n < 32 then return nil end
    local timescale = 1000000
    local dur_units = nil
    for i = 0, n - 11 do
        if buf[i] == 0x2A and buf[i + 1] == 0xD7 and buf[i + 2] == 0xB1 then
            if buf[i + 3] == 0x83 then
                local ts = buf[i + 4] * 65536 + buf[i + 5] * 256 + buf[i + 6]
                if ts > 0 then timescale = ts end
            end
        elseif buf[i] == 0x44 and buf[i + 1] == 0x89 and (buf[i + 2] == 0x84 or buf[i + 2] == 0x88) then
            if buf[i + 2] == 0x84 then
                local fbuf = ffi.new("unsigned char[4]", { buf[i + 6], buf[i + 5], buf[i + 4], buf[i + 3] })
                local val = tonumber(ffi.cast("float*", fbuf)[0])
                if val and val == val and val > 0 then
                    dur_units = val
                end
            else
                local fbuf = ffi.new("unsigned char[8]", {
                    buf[i + 10], buf[i + 9], buf[i + 8], buf[i + 7],
                    buf[i + 6], buf[i + 5], buf[i + 4], buf[i + 3]
                })
                local val = tonumber(ffi.cast("double*", fbuf)[0])
                if val and val == val and val > 0 then
                    dur_units = val
                end
            end
        end
        if dur_units then break end
    end
    if not dur_units then return nil end
    return video_duration_sec(dur_units * timescale / 1000000000)
end

local function video_duration(path)
    if not path or path == "" then return nil end
    local ext = (path:match("%.([%w]+)$") or ""):lower()
    if ext == "mp4" or ext == "mov" or ext == "m4v" or ext == "m4a" then
        return mp4_video_duration(path)
    elseif ext == "mkv" or ext == "webm" then
        return mkv_video_duration(path)
    end
    return nil
end

local function fmt_num(v)
    local s = string.format("%.1f", v)
    if STATE.lang_is_ru then s = s:gsub("%.", ",") end
    return s
end

local function format_size(bytes)
    if not bytes or bytes <= 0 then return nil end
    if bytes >= 1073741824 then
        return fmt_num(bytes / 1073741824) .. " " .. getString("SizeGB")
    elseif bytes >= 1048576 then
        return fmt_num(bytes / 1048576) .. " " .. getString("SizeMB")
    elseif bytes >= 1024 then
        return fmt_num(bytes / 1024) .. " " .. getString("SizeKB")
    end
    return tostring(math.floor(bytes)) .. " " .. getString("SizeB")
end

local function format_duration(sec)
    sec = math.floor(tonumber(sec) or 0)
    if sec <= 0 then return nil end
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

local function build_meta(path, duration, resolution)
    local parts = {}
    if resolution and resolution ~= "" then
        parts[#parts + 1] = resolution
    end
    local dur_text = format_duration(duration)
    if dur_text then
        parts[#parts + 1] = dur_text
    end
    local size_text = format_size(file_size(path))
    if size_text then
        parts[#parts + 1] = size_text
    end
    if #parts == 0 then return "" end
    return table.concat(parts, getString("MetaSeparator"))
end

local function sfo_status_read()
    local h = kernel32.OpenFileMappingW(0x000F001F, 0, bridge_wide(SFO_STATUS_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then
        return {live = false, enabled = false}
    end
    local v = kernel32.MapViewOfFile(h, 0x000F001F, 0, 0, SFO_STATUS_SIZE)
    if v == nil then
        kernel32.CloseHandle(h)
        return {live = false, enabled = false}
    end
    local hdr = ffi.cast("unsigned int*", v)
    local version = tonumber(hdr[0])
    local enabled = tonumber(hdr[1])
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    if version ~= 1 then return { live = false, enabled = false } end
    return {live = true, enabled = enabled == 1}
end

local function pr_is_processing()
    local h = kernel32.OpenFileMappingW(0x0004, 0, bridge_wide(PR_STATUS_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then return false end
    local v = kernel32.MapViewOfFile(h, 0x0004, 0, 0, PR_STATUS_SIZE)
    if v == nil then
        kernel32.CloseHandle(h)
        return false
    end
    local hdr = ffi.cast("unsigned int*", v)
    local version = tonumber(hdr[0])
    local eff = tonumber(hdr[2])
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return version == 1 and eff == 1
end

local function tr_is_processing()
    local h = kernel32.OpenFileMappingW(0x0004, 0, bridge_wide(TR_STATUS_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then return false end
    local v = kernel32.MapViewOfFile(h, 0x0004, 0, 0, TR_STATUS_SIZE)
    if v == nil then
        kernel32.CloseHandle(h)
        return false
    end
    local hdr = ffi.cast("unsigned int*", v)
    local version = tonumber(hdr[0])
    local eff     = tonumber(hdr[2])
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return version == 1 and eff == 1
end

local function sfo_moved_read_new()
    local h = kernel32.OpenFileMappingW(0x000F001F, 0, bridge_wide(SFO_MOVED_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then
        STATE.sfo_moved_rs = nil
        return {}
    end
    local v = kernel32.MapViewOfFile(h, 0x000F001F, 0, 0, SFO_MOVED_TOTAL)
    if v == nil then
        kernel32.CloseHandle(h)
        return {}
    end
    local hdr = ffi.cast("unsigned int*", v)
    local ws = tonumber(hdr[0]) or 0
    local events = {}
    if STATE.sfo_moved_rs == nil then
        STATE.sfo_moved_rs = ws
    end
    if STATE.sfo_moved_rs > ws then
        STATE.sfo_moved_rs = ws
    end
    while STATE.sfo_moved_rs < ws do
        local idx = STATE.sfo_moved_rs % SFO_MOVED_SLOTS
        local slot = ffi.cast("unsigned char*", v) + SFO_MOVED_HEADER + idx * SFO_MOVED_SLOT
        local plen = tonumber(ffi.cast("unsigned int*", slot)[0])
        local ilen = tonumber(ffi.cast("unsigned int*", slot + 4)[0])
        local status = tonumber(ffi.cast("unsigned int*", slot + 8)[0])
        if plen > 0 and plen <= SFO_MOVED_PAYLOAD_MAX and ilen <= SFO_MOVED_PAYLOAD_MAX - plen then
            local pbuf = ffi.new("char[?]", plen)
            ffi.copy(pbuf, slot + 12, plen)
            local path = ffi.string(pbuf, plen)
            local info = ""
            if ilen > 0 then
                local ibuf = ffi.new("char[?]", ilen)
                ffi.copy(ibuf, slot + 12 + plen, ilen)
                info = ffi.string(ibuf, ilen)
            end
            events[#events + 1] = {path = path, info = info, status = status}
        end
        STATE.sfo_moved_rs = STATE.sfo_moved_rs + 1
    end
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return events
end

local function pr_notify_read_new()
    local h = kernel32.OpenFileMappingW(0x000F001F, 0, bridge_wide(PR_NOTIFY_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then
        STATE.pr_notify_rs = nil
        return {}
    end
    local v = kernel32.MapViewOfFile(h, 0x000F001F, 0, 0, PR_NOTIFY_TOTAL)
    if v == nil then
        kernel32.CloseHandle(h)
        return {}
    end
    local hdr = ffi.cast("unsigned int*", v)
    local ws = tonumber(hdr[0]) or 0
    local events = {}
    if STATE.pr_notify_rs == nil then
        STATE.pr_notify_rs = ws
    end
    if STATE.pr_notify_rs > ws then
        STATE.pr_notify_rs = ws
    end
    while STATE.pr_notify_rs < ws do
        local idx = STATE.pr_notify_rs % PR_NOTIFY_SLOTS
        local slot = ffi.cast("unsigned char*", v) + PR_NOTIFY_HEADER + idx * PR_NOTIFY_SLOT
        local dur = tonumber(ffi.cast("unsigned int*", slot)[0])
        local plen = tonumber(ffi.cast("unsigned int*", slot + 4)[0])
        if plen > 0 and plen <= PR_NOTIFY_PAYLOAD_MAX then
            local pbuf = ffi.new("char[?]", plen)
            ffi.copy(pbuf, slot + 8, plen)
            events[#events + 1] = {path = ffi.string(pbuf, plen), duration = dur}
        end
        STATE.pr_notify_rs = STATE.pr_notify_rs + 1
    end
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return events
end

local function tr_notify_read_new()
    local h = kernel32.OpenFileMappingW(0x000F001F, 0, bridge_wide(TR_NOTIFY_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then
        STATE.tr_notify_rs = nil
        return {}
    end
    local v = kernel32.MapViewOfFile(h, 0x000F001F, 0, 0, TR_NOTIFY_TOTAL)
    if v == nil then
        kernel32.CloseHandle(h)
        return {}
    end
    local hdr = ffi.cast("unsigned int*", v)
    local ws = tonumber(hdr[0]) or 0
    local events = {}
    if STATE.tr_notify_rs == nil then STATE.tr_notify_rs = ws end
    if STATE.tr_notify_rs > ws then STATE.tr_notify_rs = ws end
    while STATE.tr_notify_rs < ws do
        local idx = STATE.tr_notify_rs % TR_NOTIFY_SLOTS
        local slot = ffi.cast("unsigned char*", v) + TR_NOTIFY_HEADER + idx * TR_NOTIFY_SLOT
        local dur = tonumber(ffi.cast("unsigned int*", slot)[0])
        local plen = tonumber(ffi.cast("unsigned int*", slot + 4)[0])
        if plen > 0 and plen <= TR_NOTIFY_PAYLOAD_MAX then
            local pbuf = ffi.new("char[?]", plen)
            ffi.copy(pbuf, slot + 8, plen)
            events[#events + 1] = { path = ffi.string(pbuf, plen), duration = dur }
        end
        STATE.tr_notify_rs = STATE.tr_notify_rs + 1
    end
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return events
end

local function efc_notify_read_new()
    local h = kernel32.OpenFileMappingW(0x000F001F, 0, bridge_wide(EFC_NOTIFY_NAME))
    if h == nil or h == ffi.cast("HANDLE", 0) then
        STATE.efc_notify_rs = nil
        return {}
    end
    local v = kernel32.MapViewOfFile(h, 0x000F001F, 0, 0, EFC_NOTIFY_TOTAL)
    if v == nil then
        kernel32.CloseHandle(h)
        return {}
    end
    local hdr = ffi.cast("unsigned int*", v)
    local ws = tonumber(hdr[0]) or 0
    local events = {}
    if STATE.efc_notify_rs == nil then STATE.efc_notify_rs = ws end
    if STATE.efc_notify_rs > ws then STATE.efc_notify_rs = ws end
    while STATE.efc_notify_rs < ws do
        local idx = STATE.efc_notify_rs % EFC_NOTIFY_SLOTS
        local slot = ffi.cast("unsigned char*", v) + EFC_NOTIFY_HEADER + idx * EFC_NOTIFY_SLOT
        local dur = tonumber(ffi.cast("unsigned int*", slot)[0])
        local plen = tonumber(ffi.cast("unsigned int*", slot + 4)[0])
        if dur == 0 and plen > 0 and plen <= EFC_NOTIFY_PAYLOAD_MAX then
            local pbuf = ffi.new("char[?]", plen)
            ffi.copy(pbuf, slot + 8, plen)
            events[#events + 1] = { path = ffi.string(pbuf, plen) }
        end
        STATE.efc_notify_rs = STATE.efc_notify_rs + 1
    end
    kernel32.UnmapViewOfFile(v)
    kernel32.CloseHandle(h)
    return events
end

local function list_sound_files()
    local dir = (script_path():match("(.*[/\\])") or "") .. "notification sounds"
    local files = {}
    local pattern = dir .. "\\*.wav"
    local wsearch = wide(pattern)
    if not wsearch then return files end
    local data = ffi.new("WIN32_FIND_DATAW")
    local h = kernel32.FindFirstFileW(wsearch, data)
    if h == nil or h == ffi.cast("HANDLE", -1) or h == ffi.cast("HANDLE", 0) then
        return files
    end
    local function w2u(ptr, maxc)
        local n = 0
        while n < maxc and ptr[n] ~= 0 do
            n = n + 1
        end
        if n == 0 then return "" end
        local size = kernel32.WideCharToMultiByte(UTF8_CP, 0, ptr, n, nil, 0, nil, nil)
        if not size or size <= 0 then return "" end
        local buf = ffi.new("char[?]", size + 1)
        kernel32.WideCharToMultiByte(UTF8_CP, 0, ptr, n, buf, size, nil, nil)
        return ffi.string(buf, size)
    end
    repeat
        local name = w2u(data.cFileName, 260)
        if name ~= "" and name ~= "." and name ~= ".." then
            files[#files + 1] = name
        end
    until kernel32.FindNextFileW(h, data) == 0
    kernel32.FindClose(h)
    table.sort(files)
    return files
end

local function destroy_memdc()
    if STATE.backbuffer_prev and STATE.backbuffer_dc then
        pcall(gdi32.SelectObject, STATE.backbuffer_dc, STATE.backbuffer_prev)
    end
    STATE.backbuffer_prev = nil
    if STATE.backbuffer_bitmap then
        gdi32.DeleteObject(STATE.backbuffer_bitmap)
        STATE.backbuffer_bitmap = nil
    end
    if STATE.backbuffer_dc then
        gdi32.DeleteDC(STATE.backbuffer_dc)
        STATE.backbuffer_dc = nil
    end
    STATE.backbuffer_w = 0
    STATE.backbuffer_h = 0
end

local function paint_popup()
    if STATE.popup_hwnd == nil then return end
    if not user32.IsWindow(STATE.popup_hwnd) then return end
    if STATE.title_font == nil or STATE.body_font == nil or STATE.meta_font == nil then return end
    local hdc = user32.GetDC(STATE.popup_hwnd)
    if hdc == nil then return end
    local rect = ffi.new("RECT")
    user32.GetClientRect(STATE.popup_hwnd, rect)
    local w = rect.right
    local h = rect.bottom
    if STATE.backbuffer_dc == nil or STATE.backbuffer_w ~= w or STATE.backbuffer_h ~= h then
        destroy_memdc()
        STATE.backbuffer_dc = gdi32.CreateCompatibleDC(hdc)
        STATE.backbuffer_bitmap = gdi32.CreateCompatibleBitmap(hdc, w, h)
        if STATE.backbuffer_dc ~= nil and STATE.backbuffer_bitmap ~= nil then
            STATE.backbuffer_prev = gdi32.SelectObject(STATE.backbuffer_dc, STATE.backbuffer_bitmap)
            STATE.backbuffer_w = w
            STATE.backbuffer_h = h
        else
            destroy_memdc()
        end
    end
    local mdc = STATE.backbuffer_dc
    if mdc == nil then
        user32.ReleaseDC(STATE.popup_hwnd, hdc)
        return
    end
    local draw_scale = STATE.active_scale
    if draw_scale == nil then draw_scale = CONFIG.scale end
    local s = draw_scale / 100.0
    local stripe = math.floor(STRIPE_PX * s)
    local ok = pcall(function()
        local bg = gdi32.CreateSolidBrush(WIN.BG_COLOR)
        if bg ~= nil then
            user32.FillRect(mdc, rect, bg)
            gdi32.DeleteObject(bg)
        end
        local accent = gdi32.CreateSolidBrush(WIN.STRIPE_COLOR)
        if accent ~= nil then
            local ar = ffi.new("RECT", { 0, 0, stripe, h })
            user32.FillRect(mdc, ar, accent)
            gdi32.DeleteObject(accent)
        end
        local old = gdi32.SelectObject(mdc, STATE.title_font)
        gdi32.SetBkMode(mdc, WIN.TRANSPARENT)
        gdi32.SetTextColor(mdc, WIN.MAIN_COLOR)
        local title = STATE.heading_text
        if not title or title == "" then title = " " end
        local text_left = stripe + math.floor(9 * s)
        local text_right = w - math.floor(12 * s)
        local title_rect = ffi.new("RECT", {text_left, math.floor(8 * s), text_right, math.floor(38 * s)})
        local tw = wide(title)
        if tw then
            user32.DrawTextW(mdc, tw, -1, title_rect, CENTER_TEXT)
        else
            user32.DrawTextA(mdc, title, -1, title_rect, CENTER_TEXT)
        end
        gdi32.SelectObject(mdc, STATE.body_font)
        gdi32.SetTextColor(mdc, WIN.SUB_COLOR)
        local msg = STATE.body_text or ""
        if msg ~= "" then
            local msg_rect = ffi.new("RECT", {text_left, math.floor(38 * s), text_right, math.floor(64 * s)})
            local mw = wide(msg)
            if mw then
                user32.DrawTextW(mdc, mw, -1, msg_rect, CENTER_TEXT)
            else
                user32.DrawTextA(mdc, msg, -1, msg_rect, CENTER_TEXT)
            end
        end
        gdi32.SelectObject(mdc, STATE.meta_font)
        gdi32.SetTextColor(mdc, WIN.SUB_COLOR)
        local meta = STATE.meta_text or ""
        local show_meta = STATE.active_show_meta
        if show_meta == nil then show_meta = CONFIG.show_meta_line end
        if show_meta and meta ~= "" then
            local meta_rect = ffi.new("RECT", {text_left, math.floor(64 * s), text_right, h - math.floor(8 * s)})
            local tw2 = wide(meta)
            if tw2 then
                user32.DrawTextW(mdc, tw2, -1, meta_rect, CENTER_TEXT)
            else
                user32.DrawTextA(mdc, meta, -1, meta_rect, CENTER_TEXT)
            end
        end
        if old ~= nil then
            gdi32.SelectObject(mdc, old)
        end
        gdi32.BitBlt(hdc, 0, 0, w, h, mdc, 0, 0, WIN.SRCCOPY)
    end)
    user32.ReleaseDC(STATE.popup_hwnd, hdc)
    if not ok then return end
end

local function prepare_fonts()
    local s = CONFIG.scale / 100.0
    if STATE.title_font == nil then
        STATE.title_font = gdi32.CreateFontA(math.floor(HEADING_PX * s), 0, 0, 0, WIN.FW_BOLD, 0, 0, 0, WIN.DEFAULT_CHARSET, WIN.OUT_DEFAULT_PRECIS, WIN.CLIP_DEFAULT_PRECIS, WIN.CLEARTYPE_QUALITY, WIN.DEFAULT_PITCH, "Segoe UI")
    end
    if STATE.body_font == nil then
        STATE.body_font = gdi32.CreateFontA(math.floor(BODY_PX * s), 0, 0, 0, 400, 0, 0, 0, WIN.DEFAULT_CHARSET, WIN.OUT_DEFAULT_PRECIS, WIN.CLIP_DEFAULT_PRECIS, WIN.CLEARTYPE_QUALITY, WIN.DEFAULT_PITCH, "Segoe UI")
    end
    if STATE.meta_font == nil then
        STATE.meta_font = gdi32.CreateFontA(math.floor(META_PX * s), 0, 0, 0, 400, 0, 0, 0, WIN.DEFAULT_CHARSET, WIN.OUT_DEFAULT_PRECIS, WIN.CLIP_DEFAULT_PRECIS, WIN.CLEARTYPE_QUALITY, WIN.DEFAULT_PITCH, "Segoe UI")
    end
end

local function refresh_fonts()
    if STATE.title_font then
        gdi32.DeleteObject(STATE.title_font)
        STATE.title_font = nil
    end
    if STATE.body_font then
        gdi32.DeleteObject(STATE.body_font)
        STATE.body_font = nil
    end
    if STATE.meta_font then
        gdi32.DeleteObject(STATE.meta_font)
        STATE.meta_font = nil
    end
    prepare_fonts()
end

local function position_xy(scale)
    local w = math.floor(PANEL_W * scale)
    local h = math.floor((CONFIG.show_meta_line and PANEL_H or LEGACY_PANEL_H) * scale)
    local m = PANEL_INSET
    local sw = user32.GetSystemMetrics(WIN.SM_CXSCREEN)
    local sh = user32.GetSystemMetrics(WIN.SM_CYSCREEN)
    local x, y
    if CONFIG.position == "top_left" then
        x, y = m, m
    elseif CONFIG.position == "bottom_right" then
        x, y = sw - w - m, sh - h - m
    elseif CONFIG.position == "bottom_left" then
        x, y = m, sh - h - m
    else
        x, y = sw - w - m, m
    end
    return x, y, w, h
end

local function ensure_notification_class()
    if STATE.popup_class_atom then return end
    if STATE.popup_hinstance == nil then
        STATE.popup_hinstance = kernel32.GetModuleHandleA(nil)
    end
    local wc = ffi.new("WNDCLASSEXA")
    wc.cbSize = ffi.sizeof("WNDCLASSEXA")
    wc.style = WIN.CS_HREDRAW + WIN.CS_VREDRAW
    wc.lpfnWndProc = ffi.cast("WNDPROC", user32.DefWindowProcA)
    wc.hInstance = STATE.popup_hinstance
    wc.hbrBackground = nil
    wc.lpszClassName = WND_CLASS_NAME
    local atom = user32.RegisterClassExA(wc)
    if atom ~= 0 then
        STATE.popup_class_atom = atom
    else
        STATE.popup_class_atom = 1
    end
end

local function ensure_notification_window(allow_create)
    if STATE.popup_hwnd and user32.IsWindow(STATE.popup_hwnd) then
        return STATE.popup_hwnd
    end
    if STATE.popup_hwnd then
        STATE.popup_hwnd = nil
    end
    if allow_create ~= true then return nil end
    ensure_notification_class()
    local scale = CONFIG.scale / 100.0
    local x, y, w, h = position_xy(scale)
    local ex = WIN.WS_EX_TOPMOST + WIN.WS_EX_TOOLWINDOW + WIN.WS_EX_NOACTIVATE + WIN.WS_EX_LAYERED + WIN.WS_EX_TRANSPARENT
    STATE.popup_hwnd = user32.CreateWindowExA(ex, WND_CLASS_NAME, WND_TITLE_NAME, WIN.WS_POPUP, x, y, w, h, nil, nil, STATE.popup_hinstance, nil)
    if STATE.popup_hwnd == nil or STATE.popup_hwnd == ffi.cast("HWND", 0) then
        STATE.popup_hwnd = nil
        return nil
    end
    user32.SetLayeredWindowAttributes(STATE.popup_hwnd, 0, 0, WIN.LWA_ALPHA)
    return STATE.popup_hwnd
end

local function read_whole_file(path)
    local size = file_size(path)
    if not size or size < 44 or size > 67108864 then return nil end
    local w = wide(path)
    if not w then return nil end
    local h = kernel32.CreateFileW(w, GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING, 0, nil)
    if h == nil or h == ffi.cast("HANDLE", -1) or h == ffi.cast("HANDLE", 0) then return nil end
    local buf = ffi.new("unsigned char[?]", size)
    local read = ffi.new("DWORD[1]")
    local total = 0
    while total < size do
        read[0] = 0
        local ok = kernel32.ReadFile(h, ffi.cast("unsigned char*", buf) + total, size - total, read, nil)
        if ok == 0 or read[0] == 0 then break end
        total = total + tonumber(read[0])
    end
    kernel32.CloseHandle(h)
    if total ~= size then return nil end
    return buf, size
end

local function wav_parse(raw, size)
    if not raw or not size or size < 44 then return nil end
    if raw[0] ~= 0x52 or raw[1] ~= 0x49 or raw[2] ~= 0x46 or raw[3] ~= 0x46 then return nil end
    if raw[8] ~= 0x57 or raw[9] ~= 0x41 or raw[10] ~= 0x56 or raw[11] ~= 0x45 then return nil end
    local function u16(off)
        return raw[off] + raw[off + 1] * 256
    end
    local function u32(off)
        return raw[off] + raw[off + 1] * 256 + raw[off + 2] * 65536 + raw[off + 3] * 16777216
    end
    local format, channels, sample_rate, avg_bytes, bits = nil, nil, nil, nil, nil
    local data_off, data_len = nil, nil
    local pos = 12
    while pos + 8 <= size do
        local id = ffi.string(raw + pos, 4)
        local chunk_size = u32(pos + 4)
        local body = pos + 8
        if body + chunk_size > size then return nil end
        if id == "fmt " and chunk_size >= 16 then
            format = u16(body)
            channels = u16(body + 2)
            sample_rate = u32(body + 4)
            avg_bytes = u32(body + 8)
            bits = u16(body + 14)
            if format == 0xFFFE and chunk_size >= 40 then
                format = u16(body + 24)
            end
        elseif id == "data" then
            data_off = body
            data_len = chunk_size
            break
        end
        pos = body + chunk_size + (chunk_size % 2)
    end
    if not format or not channels or not bits then return nil end
    if data_off == nil or data_len == nil or data_len == 0 then return nil end
    return {
        format = format,
        channels = channels,
        sample_rate = sample_rate,
        avg_bytes = avg_bytes,
        bits = bits,
        data_off = data_off,
        data_len = data_len
    }
end

local function wav_duration_seconds(raw, size)
    local info = wav_parse(raw, size)
    if not info then return nil end
    local byte_rate = info.avg_bytes
    if not byte_rate or byte_rate <= 0 then
        local bytes = math.floor(info.bits / 8)
        if bytes < 1 or not info.sample_rate or info.sample_rate <= 0 then return nil end
        byte_rate = info.sample_rate * info.channels * bytes
    end
    if byte_rate <= 0 then return nil end
    local duration = info.data_len / byte_rate
    if duration <= 0 or duration > 86400 then return nil end
    return duration
end

local function wav_apply_volume(raw, size, percent)
    if not raw or not size or size < 44 then return nil end
    local pct = tonumber(percent) or 100
    if pct == 100 then return raw end
    local info = wav_parse(raw, size)
    if not info then return nil end
    local format = info.format
    local channels = info.channels
    local bits = info.bits
    local data_off = info.data_off
    local data_len = info.data_len
    if channels < 1 then return nil end
    if bits % 8 ~= 0 then return nil end
    local bytes = math.floor(bits / 8)
    if bytes < 1 then return nil end
    local frame = channels * bytes
    if frame < 1 then return nil end
    data_len = data_len - (data_len % frame)
    if data_len == 0 then return nil end
    if not ((format == 1 and (bytes == 1 or bytes == 2 or bytes == 3 or bytes == 4))
        or (format == 3 and (bytes == 4 or bytes == 8))) then
        return nil
    end
    local gain = pct / 100.0
    local out = ffi.new("unsigned char[?]", size)
    ffi.copy(out, raw, size)
    local base = out + data_off
    if format == 1 then
        if bytes == 1 then
            local p = ffi.cast("uint8_t*", base)
            for i = 0, data_len - 1 do
                local v = math.floor((p[i] - 128) * gain + 128 + 0.5)
                if v < 0 then v = 0 elseif v > 255 then v = 255 end
                p[i] = v
            end
        elseif bytes == 2 then
            local p = ffi.cast("int16_t*", base)
            for i = 0, data_len / 2 - 1 do
                local v = math.floor(p[i] * gain + 0.5)
                if v > 32767 then v = 32767 elseif v < -32768 then v = -32768 end
                p[i] = v
            end
        elseif bytes == 3 then
            for i = 0, data_len / 3 - 1 do
                local off = data_off + i * 3
                local v = out[off] + out[off + 1] * 256 + out[off + 2] * 65536
                if v >= 8388608 then v = v - 16777216 end
                v = math.floor(v * gain + 0.5)
                if v > 8388607 then v = 8388607 elseif v < -8388608 then v = -8388608 end
                if v < 0 then v = v + 16777216 end
                out[off] = v % 256
                out[off + 1] = math.floor(v / 256) % 256
                out[off + 2] = math.floor(v / 65536) % 256
            end
        else
            local p = ffi.cast("int32_t*", base)
            for i = 0, data_len / 4 - 1 do
                local v = math.floor(p[i] * gain + 0.5)
                if v > 2147483647 then v = 2147483647 elseif v < -2147483648 then v = -2147483648 end
                p[i] = v
            end
        end
    elseif bytes == 4 then
        local p = ffi.cast("float*", base)
        for i = 0, data_len / 4 - 1 do
            local v = p[i] * gain
            if v > 1 then v = 1 elseif v < -1 then v = -1 end
            p[i] = v
        end
    else
        local p = ffi.cast("double*", base)
        for i = 0, data_len / 8 - 1 do
            local v = p[i] * gain
            if v > 1 then v = 1 elseif v < -1 then v = -1 end
            p[i] = v
        end
    end
    return out
end

local function clear_sound_cache(stop)
    if stop and winmm then pcall(winmm.PlaySoundW, nil, nil, 0) end
    STATE.sound_cache = nil
end

local function ensure_sound_cache()
    if CONFIG.sound_file == "" then
        if STATE.sound_cache then clear_sound_cache(true) end
        return nil
    end
    local dir = (script_path():match("(.*[/\\])") or "") .. "notification sounds\\"
    local full = dir .. CONFIG.sound_file
    local cache = STATE.sound_cache
    if cache and cache.path == full then
        if cache.volume == CONFIG.sound_volume then return cache end
        if winmm then pcall(winmm.PlaySoundW, nil, nil, 0) end
        local scaled = wav_apply_volume(cache.raw, cache.size, CONFIG.sound_volume)
        cache.data = scaled or cache.raw
        cache.volume = CONFIG.sound_volume
        return cache
    end
    if cache then clear_sound_cache(true) end
    local raw, size = read_whole_file(full)
    if not raw then return nil end
    local scaled = wav_apply_volume(raw, size, CONFIG.sound_volume)
    STATE.sound_cache = {path = full, raw = raw, size = size, data = scaled or raw, volume = CONFIG.sound_volume, duration = wav_duration_seconds(raw, size)}
    return STATE.sound_cache
end

local function play_alert()
    STATE.sound_deadline = 0
    if not CONFIG.sound_enabled then return end
    if winmm == nil then return end
    local cache = ensure_sound_cache()
    if not cache then return end
    local played = false
    pcall(function()
        played = winmm.PlaySoundW(ffi.cast("LPCWSTR", cache.data), nil, WIN.SND_MEMORY + WIN.SND_ASYNC + WIN.SND_NODEFAULT) ~= 0
    end)
    if not played then return end
    local duration = cache.duration
    if not duration or duration <= 0 then duration = CONFIG.duration end
    STATE.sound_deadline = timestamp_ms() + duration * 1000
end

local function enqueue_alert(title, body, meta)
    STATE.alert_queue[#STATE.alert_queue + 1] = {title = title or "", body = body or "", meta = meta or ""}
end

local function apply_alpha(v)
    user32.SetLayeredWindowAttributes(STATE.popup_hwnd, 0, v, WIN.LWA_ALPHA)
end

local function advance_queue()
    if STATE.exiting then return end
    if STATE.active_alert ~= nil then return end
    if #STATE.alert_queue == 0 then return end
    local item = table.remove(STATE.alert_queue, 1)
    STATE.heading_text = item.title
    STATE.body_text = item.body
    STATE.meta_text = item.meta or ""
    STATE.alpha_value = 0
    STATE.alpha_ramp = 1
    STATE.active_visual = CONFIG.visual_enabled
    STATE.active_alert = { visual_done = not STATE.active_visual }
    if not STATE.active_visual then
        pcall(play_alert)
        return
    end
    if STATE.fonts_need_refresh then
        local refreshed = pcall(refresh_fonts)
        if refreshed then STATE.fonts_need_refresh = false end
    end
    STATE.active_scale = CONFIG.scale
    STATE.active_show_meta = CONFIG.show_meta_line
    local ok = pcall(function()
        if ensure_notification_window() == nil then return end
        local scale = CONFIG.scale / 100.0
        local x, y, w, h = position_xy(scale)
        local topmost = ffi.cast("HWND", ffi.cast("intptr_t", -1))
        user32.SetWindowPos(STATE.popup_hwnd, topmost, x, y, w, h, WIN.SWP_NOACTIVATE + WIN.SWP_ASYNCWINDOWPOS)
        user32.ShowWindowAsync(STATE.popup_hwnd, WIN.SW_SHOWNOACTIVATE)
        user32.SetLayeredWindowAttributes(STATE.popup_hwnd, 0, 0, WIN.LWA_ALPHA)
        paint_popup()
    end)
    if not ok then STATE.active_alert.visual_done = true end
    pcall(play_alert)
    if not STATE.active_alert.visual_done then
        STATE.popup_deadline = timestamp_ms() + CONFIG.duration * 1000
    end
end

local function step_animation()
    if STATE.exiting then return end
    if STATE.active_alert == nil then
        advance_queue()
        return
    end
    local now = timestamp_ms()
    if STATE.active_alert.visual_done then
        if now >= STATE.sound_deadline then
            STATE.active_alert = nil
            advance_queue()
        end
        return
    end
    if STATE.popup_hwnd == nil or not user32.IsWindow(STATE.popup_hwnd) then
        STATE.active_alert.visual_done = true
        if now >= STATE.sound_deadline then
            STATE.active_alert = nil
            advance_queue()
        end
        return
    end
    if STATE.alpha_ramp > 0 then
        STATE.alpha_value = math.min(STATE.alpha_value + ALPHA_STEP, ALPHA_LIMIT)
        apply_alpha(STATE.alpha_value)
        paint_popup()
        if STATE.alpha_value >= ALPHA_LIMIT then
            STATE.alpha_ramp = 0
        end
    elseif STATE.alpha_ramp == 0 then
        if now >= STATE.popup_deadline then
            STATE.alpha_ramp = -1
        end
    else
        STATE.alpha_value = math.max(STATE.alpha_value - ALPHA_STEP, 0)
        if STATE.alpha_value <= 0 then
            apply_alpha(0)
            user32.ShowWindowAsync(STATE.popup_hwnd, WIN.SW_HIDE)
            STATE.alpha_ramp = 0
            STATE.active_alert.visual_done = true
            if now >= STATE.sound_deadline then
                STATE.active_alert = nil
                advance_queue()
            end
            return
        end
        apply_alpha(STATE.alpha_value)
    end
end

local function title_for_replay() return getString("Replay") end
local function title_for_recording() return getString("Recording") end
local function title_for_screenshot() return getString("Screenshot") end

local function title_for_partial(dur)
    local fmt = getString("PartialReplayFormat")
    return string.format(fmt, dur)
end

local function title_for_clip(dur)
    if dur and dur > 0 then
        local fmt = getString("ClipFormat")
        return string.format(fmt, dur)
    end
    return title_for_replay()
end

local function body_saved_to(folder)
    local fmt = getString("SavedToFormat")
    return string.format(fmt, folder or "?")
end

local function meta_for_media(media_type, path, nominal)
    if media_type == "screenshot" then
        return build_meta(path, nil, image_resolution(path))
    elseif media_type == "replay" then
        return build_meta(path, video_duration(path) or replay_max_duration() or nominal, nil)
    elseif media_type == "clip_tr" or media_type == "clip_pr" then
        return build_meta(path, video_duration(path) or nominal, nil)
    end
    return build_meta(path, video_duration(path), nil)
end

local function meta_for_final(pending, final_path)
    if pending == nil then return "" end
    return meta_for_media(pending.media_type, final_path, pending.nominal)
end

local function enqueue_pending(title, path, media_type, nominal)
    STATE.pending[path] = {title = title, media_type = media_type, nominal = nominal}
end

local function pending_moved_target(ev)
    if ev.status == 1 then
        local dir = dirname(ev.path)
        if dir and ev.info and ev.info ~= "" and basename(dir) ~= ev.info then
            return dir .. "/" .. ev.info .. "/" .. basename(ev.path)
        end
    end
    return ev.path
end

local function handle_obs_event(kind, path, media_type)
    if not path or path == "" then return end
    path = normalize_slashes(path)
    local sfo = sfo_status_read()
    if sfo.live and sfo.enabled then
        enqueue_pending(kind, path, media_type, nil)
    else
        local folder = root_folder_basename(media_type, path)
        enqueue_alert(kind, body_saved_to(folder), meta_for_media(media_type, path, nil))
    end
end

local function on_frontend_event(event)
    if STATE.exiting then return end
    if event == obs.OBS_FRONTEND_EVENT_REPLAY_BUFFER_SAVED then
        if pr_is_processing() then return end
        if tr_is_processing() then return end
        local path = obs.obs_frontend_get_last_replay()
        handle_obs_event(title_for_replay(), path, "replay")
    elseif event == obs.OBS_FRONTEND_EVENT_RECORDING_STOPPED then
        local path = obs.obs_frontend_get_last_recording()
        handle_obs_event(title_for_recording(), path, "recording")
    elseif event == obs.OBS_FRONTEND_EVENT_SCREENSHOT_TAKEN then
        local path = obs.obs_frontend_get_last_screenshot()
        handle_obs_event(title_for_screenshot(), path, "screenshot")
    elseif event == obs.OBS_FRONTEND_EVENT_EXIT then
        STATE.exiting = true
    end
end

local function resolve_pending_if_sfo_down()
    if next(STATE.pending) == nil then return end
    local sfo = sfo_status_read()
    if sfo.live and sfo.enabled then return end
    for path, info in pairs(STATE.pending) do
        local folder = root_folder_basename(info.media_type or "replay", path)
        enqueue_alert(info.title, body_saved_to(folder), meta_for_final(info, path))
    end
    STATE.pending = {}
end

local function process_sfo_moved_events()
    local events = sfo_moved_read_new()
    for _, ev in ipairs(events) do
        local key = normalize_slashes(ev.path)
        local pending = STATE.pending[key]
        if pending then
            local body
            if ev.status == 1 then
                body = body_saved_to(ev.info)
            else
                body = body_saved_to(ev.info ~= "" and ev.info or "OBS")
            end
            enqueue_alert(pending.title, body, meta_for_final(pending, pending_moved_target(ev)))
            STATE.pending[key] = nil
        end
    end
end

local function process_pr_notify_events()
    local events = pr_notify_read_new()
    for _, ev in ipairs(events) do
        local title
        if ev.duration and ev.duration > 0 then
            title = title_for_partial(ev.duration)
        else
            title = title_for_replay()
        end
        local sfo = sfo_status_read()
        if sfo.live and sfo.enabled then
            enqueue_pending(title, ev.path, "clip_pr", ev.duration)
        else
            local folder = root_folder_basename("replay", ev.path)
            enqueue_alert(title, body_saved_to(folder), meta_for_media("clip_pr", ev.path, ev.duration))
        end
    end
end

local function process_tr_notify_events()
    local events = tr_notify_read_new()
    for _, ev in ipairs(events) do
        local title = title_for_clip(ev.duration)
        local sfo = sfo_status_read()
        if sfo.live and sfo.enabled then
            enqueue_pending(title, ev.path, "clip_tr", ev.duration)
        else
            local folder = root_folder_basename("replay", ev.path)
            enqueue_alert(title, body_saved_to(folder), meta_for_media("clip_tr", ev.path, ev.duration))
        end
    end
end

local function process_efc_notify_events()
    local events = efc_notify_read_new()
    for _, ev in ipairs(events) do
        local title = getString("CompressionComplete")
        local folder = basename(dirname(ev.path))
        enqueue_alert(title, body_saved_to(folder), build_meta(ev.path, video_duration(ev.path), nil))
    end
end

local function read_settings(settings)
    if not settings then return end
    CONFIG.visual_enabled = obs.obs_data_get_bool(settings, "visual_enabled")
    CONFIG.sound_enabled = obs.obs_data_get_bool(settings, "sound_enabled")
    CONFIG.show_meta_line = obs.obs_data_get_bool(settings, "show_meta_line")
    CONFIG.scale = math.floor(obs.obs_data_get_double(settings, "scale"))
    CONFIG.position = obs.obs_data_get_string(settings, "position")
    if CONFIG.position == "" then
        CONFIG.position = "top_right"
    end
    CONFIG.duration = obs.obs_data_get_double(settings, "duration")
    CONFIG.sound_file = obs.obs_data_get_string(settings, "sound_file")
    local volume = obs.obs_data_get_double(settings, "sound_volume")
    if volume == 0 then volume = obs.obs_data_get_int(settings, "sound_volume") end
    if volume == 0 then volume = 100 end
    CONFIG.sound_volume = math.floor(volume / 10 + 0.5) * 10
    if CONFIG.sound_volume < 50 then CONFIG.sound_volume = 50 end
    if CONFIG.sound_volume > 300 then CONFIG.sound_volume = 300 end
    if CONFIG.sound_file ~= "" then
        local found = false
        for _, f in ipairs(STATE.sound_files) do
            if f == CONFIG.sound_file then
                found = true
                break
            end
        end
        if not found then
            CONFIG.sound_file = ""
        end
    end
    if CONFIG.sound_file == "" and #STATE.sound_files > 0 then
        CONFIG.sound_file = STATE.sound_files[1]
    end
end

local function preview_alert(props, p)
    if CONFIG.show_meta_line then
        enqueue_alert(getString("TestTitle"), getString("TestBody"), getString("AdditionalInfo"))
    else
        enqueue_alert(getString("TestTitle"), getString("TestBody"))
    end
    return false
end

function script_description()
    init_locale()
    return getString("ScriptDescription")
end

function script_defaults(settings)
    obs.obs_data_set_default_bool(settings, "visual_enabled", true)
    obs.obs_data_set_default_bool(settings, "sound_enabled", true)
    obs.obs_data_set_default_bool(settings, "show_meta_line", true)
    obs.obs_data_set_default_double(settings, "scale", 100.0)
    obs.obs_data_set_default_string(settings, "position", "top_right")
    obs.obs_data_set_default_double(settings, "duration", 3.0)
    obs.obs_data_set_default_string(settings, "sound_file", "")
    obs.obs_data_set_default_double(settings, "sound_volume", 100.0)
end

function script_properties()
    init_locale()
    local props = obs.obs_properties_create()
    local vis_group = obs.obs_properties_create()
    obs.obs_properties_add_bool(vis_group, "visual_enabled", getString("VisualEnabled"))
    obs.obs_properties_add_bool(vis_group, "show_meta_line", getString("ShowMetaLine"))
    obs.obs_properties_add_float_slider(vis_group, "scale", getString("Scale"), 100, 300, 10)
    local pos = obs.obs_properties_add_list(vis_group, "position", getString("Position"), obs.OBS_COMBO_TYPE_LIST, obs.OBS_COMBO_FORMAT_STRING)
    obs.obs_property_list_add_string(pos, getString("PosTopRight"), "top_right")
    obs.obs_property_list_add_string(pos, getString("PosTopLeft"), "top_left")
    obs.obs_property_list_add_string(pos, getString("PosBottomRight"), "bottom_right")
    obs.obs_property_list_add_string(pos, getString("PosBottomLeft"), "bottom_left")
    obs.obs_properties_add_float_slider(vis_group, "duration", getString("Duration"), 1, 10, 0.5)
    obs.obs_properties_add_group(props, "group_visual", getString("GroupVisual"), obs.OBS_GROUP_NORMAL, vis_group)
    local snd_group = obs.obs_properties_create()
    obs.obs_properties_add_bool(snd_group, "sound_enabled", getString("SoundEnabled"))
    STATE.sound_files = list_sound_files()
    local snd = obs.obs_properties_add_list(snd_group, "sound_file", getString("SoundFile"), obs.OBS_COMBO_TYPE_LIST, obs.OBS_COMBO_FORMAT_STRING)
    if #STATE.sound_files == 0 then
        obs.obs_property_list_add_string(snd, getString("NoSound"), "")
    else
        for _, f in ipairs(STATE.sound_files) do
            obs.obs_property_list_add_string(snd, f, f)
        end
    end
    obs.obs_properties_add_float_slider(snd_group, "sound_volume", getString("SoundVolume"), 50, 300, 10)
    obs.obs_properties_add_group(props, "group_sound", getString("GroupSound"), obs.OBS_GROUP_NORMAL, snd_group)
    obs.obs_properties_add_button(props, "test_btn", getString("TestButton"), preview_alert)
    return props
end

function script_load(settings)
    init_locale()
    STATE.exiting = false
    STATE.sound_files = list_sound_files()
    read_settings(settings)
    pcall(ensure_sound_cache)
    prepare_fonts()
    ensure_notification_class()
    pcall(function()
        local orphan = user32.FindWindowA(WND_CLASS_NAME, nil)
        if orphan ~= nil and orphan ~= ffi.cast("HWND", 0) then
            user32.DestroyWindow(orphan)
        end
    end)
    ensure_notification_window(true)
    STATE.fonts_need_refresh = false
    STATE.event_callback = function(event) pcall(on_frontend_event, event) end
    obs.obs_frontend_add_event_callback(STATE.event_callback)
    obs.timer_add(step_animation, TICK_MS)
end

function script_update(settings)
    STATE.sound_files = list_sound_files()
    local old_scale = CONFIG.scale
    read_settings(settings)
    if old_scale ~= CONFIG.scale then
        STATE.fonts_need_refresh = true
    end
    if STATE.active_alert == nil then
        pcall(ensure_notification_window, true)
    end
end

function script_save(settings)
    obs.obs_data_set_bool(settings, "visual_enabled", CONFIG.visual_enabled)
    obs.obs_data_set_bool(settings, "sound_enabled", CONFIG.sound_enabled)
    obs.obs_data_set_bool(settings, "show_meta_line", CONFIG.show_meta_line)
    obs.obs_data_set_double(settings, "scale", CONFIG.scale)
    obs.obs_data_set_string(settings, "position", CONFIG.position)
    obs.obs_data_set_double(settings, "duration", CONFIG.duration)
    obs.obs_data_set_string(settings, "sound_file", CONFIG.sound_file)
    obs.obs_data_set_double(settings, "sound_volume", CONFIG.sound_volume)
end

function script_tick(seconds)
    if STATE.exiting then return end
    pcall(process_pr_notify_events)
    pcall(process_tr_notify_events)
    pcall(process_efc_notify_events)
    pcall(process_sfo_moved_events)
    pcall(resolve_pending_if_sfo_down)
end

function script_unload()
    STATE.exiting = true
    pcall(obs.timer_remove, step_animation)
    if STATE.popup_hwnd and user32.IsWindow(STATE.popup_hwnd) then
        pcall(user32.ShowWindow, STATE.popup_hwnd, WIN.SW_HIDE)
    end
    pcall(destroy_memdc)
    if STATE.title_font then pcall(gdi32.DeleteObject, STATE.title_font) end
    if STATE.body_font then pcall(gdi32.DeleteObject, STATE.body_font) end
    if STATE.meta_font then pcall(gdi32.DeleteObject, STATE.meta_font) end
    if default_loc then pcall(obs.obs_data_release, default_loc); default_loc = nil end
    if current_loc then pcall(obs.obs_data_release, current_loc); current_loc = nil end
    STATE.popup_hwnd = nil
    STATE.title_font = nil
    STATE.body_font = nil
    STATE.popup_class_atom = nil
    STATE.popup_hinstance = nil
    STATE.pending = {}
    STATE.alert_queue = {}
    STATE.active_alert = nil
    pcall(clear_sound_cache, true)
end
