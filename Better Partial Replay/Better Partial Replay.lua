local ffi = require("ffi")
local OBS = obslua
local M = {}

local LOCALE_NAME = "Better Partial Replay"
local UI_MAX_SECONDS = 3600
local DEFAULT_DURATIONS = { 30, 60, 120 }

M.MAX_CLIP_SECONDS = 3600
M.HOTKEY_KEYS = { "bpr_hotkey_1", "bpr_hotkey_2", "bpr_hotkey_3", "bpr_hotkey_main" }
M.MAIN_HOTKEY_INDEX = 4
M.MAIN_CAPTURE_SLOT = 0

M.cfg = {
  enabled = true,
  no_overlap = true,
  clip1_seconds = 30,
  clip2_seconds = 60,
  clip3_seconds = 120,
}

M.init_ok = false
M.init_errors = {}

M.max_time_usec, M.max_size_bytes = 0, 0
M.retiring = {}

M.shm = {
  bridge_handle = nil, bridge_view = nil, bridge_hdr = nil,
  notify_handle = nil, notify_view = nil, notify_hdr = nil,
}

M.default_loc = nil
M.current_loc = nil
M.locale_loaded = false
M.state_check_accum = 0

M.hotkey_ids = {}
M.hotkey_cbs = {}
M.hotkey_desc_cache = {}
M.events = {}
M.frontend_cb = nil
M.frontend_cb_registered = false
M.unloaded = false

local SFO_BRIDGE_NAME = "Local\\OBS_SFO_Bridge_v1"
local SFO_BRIDGE_HEADER = 8
local SFO_BRIDGE_SLOT = 1024
local SFO_BRIDGE_SLOTS = 128
local SFO_BRIDGE_TOTAL = SFO_BRIDGE_HEADER + SFO_BRIDGE_SLOT * SFO_BRIDGE_SLOTS
local NOTIFY_NAME = "Local\\OBS_BPR_Notify_v1"
local NOTIFY_HEADER = 8
local NOTIFY_SLOT = 1024
local NOTIFY_SLOTS = 128
local NOTIFY_TOTAL = NOTIFY_HEADER + NOTIFY_SLOT * NOTIFY_SLOTS
local NOTIFY_PAYLOAD_MAX = NOTIFY_SLOT - 8

local FALLBACK_EN = {
  ScriptDescription = " ",
  GroupControl = "Partial replay control",
  Enabled = "Enable partial replay",
  ResetAfterSave = "Prevent overlap between buffers",
  GroupLengths = "Partial replay length settings",
  Clip1 = "Partial replay 1 (seconds)",
  Clip2 = "Partial replay 2 (seconds)",
  Clip3 = "Partial replay 3 (seconds)",
  LengthsInfo = "Set a length shorter than the main replay buffer. Zero and lengths at or above the buffer length disable that hotkey.",
  HotkeySave = "Save partial replay %d (%s)",
  HotkeySaveMain = "Save main replay buffer (%s)",
  Disabled = "disabled",
  FullBuffer = "full buffer",
  SecondsFormat = "%d sec",
}

function M.init_locale()
  if M.locale_loaded then return end
  M.locale_loaded = true
  if OBS == nil then return end
  local sp = nil
  if type(_G.script_path) == "function" then
    pcall(function() sp = _G.script_path() end)
  end
  if not sp or sp == "" then sp = M.script_path_debug or nil end
  local dir = ""
  if sp and sp ~= "" then dir = sp:match("^(.*[\\/])") or "" end
  if dir == "" then
    local ok, d = pcall(M.script_dir)
    if ok and d then dir = d end
  end
  if dir == "" then return end
  local loc_dir = dir .. "locale/"
  local lang = "en-US"
  if OBS.obs_get_locale then
    pcall(function() lang = OBS.obs_get_locale() or lang end)
  end
  if OBS.obs_data_create_from_json_file then
    pcall(function()
      M.default_loc = OBS.obs_data_create_from_json_file(loc_dir .. "en-US " .. LOCALE_NAME .. ".json")
      M.current_loc = OBS.obs_data_create_from_json_file(loc_dir .. tostring(lang) .. " " .. LOCALE_NAME .. ".json")
        or OBS.obs_data_create_from_json_file(loc_dir .. tostring(lang):sub(1, 2) .. " " .. LOCALE_NAME .. ".json")
    end)
  end
end

function M.getString(key)
  M.init_locale()
  local value = nil
  if OBS ~= nil and OBS.obs_data_get_string then
    if M.current_loc ~= nil then
      local ok, v = pcall(OBS.obs_data_get_string, M.current_loc, key)
      if ok and v ~= nil and v ~= "" then value = v end
    end
    if (value == nil or value == "") and M.default_loc ~= nil then
      local ok, v = pcall(OBS.obs_data_get_string, M.default_loc, key)
      if ok and v ~= nil and v ~= "" then value = v end
    end
  end
  if value == nil or value == "" then value = FALLBACK_EN[key] or key end
  return value
end

function M.tr(key, ...)
  local value = M.getString(key)
  if select("#", ...) > 0 then
    local ok, formatted = pcall(string.format, value, ...)
    if ok then return formatted end
    return value
  end
  return value
end

function M.cstr(ptr)
  if ptr == nil then return "<null>" end
  local ok, s = pcall(ffi.string, ptr)
  if ok then return s end
  return "<invalid>"
end

local CDEF = [[
typedef void* HANDLE;
typedef unsigned long DWORD;
typedef int BOOL;
typedef unsigned short wchar_t;
typedef const unsigned short* LPCWSTR;
typedef size_t SIZE_T;

typedef struct obs_output obs_output_t;
typedef struct obs_encoder obs_encoder_t;
typedef struct obs_data obs_data_t;
typedef struct obs_data_array obs_data_array_t;
typedef struct video_t video_t;
typedef struct audio_t audio_t;

struct video_output_info {
    const char *name;
    int format;
    uint32_t fps_num;
    uint32_t fps_den;
    uint32_t width;
    uint32_t height;
    size_t cache_size;
    int colorspace;
    int range;
};

struct encoder_packet;
struct encoder_packet_time;

typedef void (*rbp_packet_cb_t)(obs_output_t *output, struct encoder_packet *pkt,
                                struct encoder_packet_time *pkt_time, void *param);

bool obs_frontend_replay_buffer_active(void);
obs_output_t *obs_frontend_get_replay_buffer_output(void);
void obs_output_add_packet_callback(obs_output_t *output, rbp_packet_cb_t cb, void *param);
void obs_output_remove_packet_callback(obs_output_t *output, rbp_packet_cb_t cb, void *param);
void obs_output_release(obs_output_t *output);
bool obs_output_active(obs_output_t *output);
obs_data_t *obs_output_get_settings(obs_output_t *output);
uint32_t obs_output_get_width(obs_output_t *output);
uint32_t obs_output_get_height(obs_output_t *output);
obs_encoder_t *obs_output_get_video_encoder(obs_output_t *output);
obs_encoder_t *obs_output_get_audio_encoder(obs_output_t *output, size_t idx);

const char *obs_encoder_get_codec(obs_encoder_t *encoder);
const char *obs_encoder_get_name(obs_encoder_t *encoder);
obs_data_t *obs_encoder_get_settings(obs_encoder_t *encoder);
bool obs_encoder_get_extra_data(obs_encoder_t *encoder, uint8_t **data, size_t *size);
uint32_t obs_encoder_get_sample_rate(obs_encoder_t *encoder);
size_t obs_encoder_get_frame_size(obs_encoder_t *encoder);
uint32_t obs_encoder_get_priming_samples(obs_encoder_t *encoder);
const char *obs_data_get_string(obs_data_t *data, const char *name);
int64_t obs_data_get_int(obs_data_t *data, const char *name);
bool obs_data_get_bool(obs_data_t *data, const char *name);
void obs_data_release(obs_data_t *data);

bool obs_initialized(void);
float obs_get_video_hdr_nominal_peak_level(void);
bool obs_get_video_info(void *info);
video_t *obs_get_video(void);
audio_t *obs_get_audio(void);
const struct video_output_info *video_output_get_info(const video_t *video);
size_t audio_output_get_channels(const audio_t *audio);
uint64_t os_gettime_ns(void);
void bfree(void *ptr);
char *os_generate_formatted_filename(const char *extension, bool space, const char *format);

HANDLE CreateFileMappingW(HANDLE hFile, void *lpAttributes, DWORD flProtect, DWORD dwMaximumSizeHigh, DWORD dwMaximumSizeLow, LPCWSTR lpName);
HANDLE OpenFileMappingW(DWORD dwDesiredAccess, BOOL bInheritHandle, LPCWSTR lpName);
void *MapViewOfFile(HANDLE hFileMappingObject, DWORD dwDesiredAccess, DWORD dwFileOffsetHigh, DWORD dwFileOffsetLow, SIZE_T dwNumberOfBytesToMap);
BOOL UnmapViewOfFile(void *lpBaseAddress);
BOOL CloseHandle(HANDLE hObject);

typedef struct {
    int bitrate, sampleRate, frameSize, priming, channels;
    char name[256];
} BprAudio;
typedef struct {
    int64_t press;
    int slot, seconds, protect, audio_count;
    int width, height, fpsNum, fpsDen, bitrate, primaries, transfer, colorspace, range, chromaLocation;
    uint32_t codecTag;
    int peak;
    BprAudio audio[6];
    const uint8_t *extra[7];
    uint32_t size[7];
    char path[2048], options[2048], muxer[16], codec[16], audio_codec[16];
} BprRequest;
typedef struct {
    int slot, seconds, status;
    char path[2048];
} BprResult;

const char *bpr_init(size_t request, size_t result, size_t audio);
void *bpr_callback(void);
void *bpr_create(int64_t max_time, int64_t max_size);
int bpr_request(void *engine, const BprRequest *q);
void *obs_output_get_signal_handler(obs_output_t *output);
void bpr_watch(void *engine, void *handler, int enable);
int bpr_poll(void *engine, BprResult *out);
void bpr_stop(void *engine);
int bpr_finished(void *engine, int wait);
void bpr_destroy(void *engine);
]]

function M.try_load(names)
  local last_err = nil
  for _, name in ipairs(names) do
    local ok, lib = pcall(ffi.load, name)
    if ok then return lib, name end
    last_err = lib
  end
  return nil, tostring(last_err)
end

function M.script_dir()
  local sp = nil
  if type(_G.script_path) == "function" then
    pcall(function() sp = _G.script_path() end)
  end
  if not sp then
    local info = debug.getinfo(1, "S")
    if info and info.source and info.source:sub(1, 1) == "@" then
      sp = info.source:sub(2)
    end
  end
  if not sp or sp == "" then return "" end
  return sp:match("^(.*[\\/])") or ""
end

function M.win_wide(s)
  local b = ffi.new("unsigned short[?]", #s + 1)
  for i = 1, #s do b[i - 1] = s:byte(i) end
  b[#s] = 0
  return b
end

function M.shm_open_bridge()
  local S = M.shm
  if S.bridge_view ~= nil then return true end
  if M.C_k32 == nil then return false end
  local h = M.C_k32.CreateFileMappingW(ffi.cast("HANDLE", -1), nil, 0x04, 0,
    SFO_BRIDGE_TOTAL, M.win_wide(SFO_BRIDGE_NAME))
  if h == nil or h == ffi.cast("HANDLE", 0) then return false end
  local v = M.C_k32.MapViewOfFile(h, 0x000F001F, 0, 0, SFO_BRIDGE_TOTAL)
  if v == nil then
    M.C_k32.CloseHandle(h)
    return false
  end
  S.bridge_handle, S.bridge_view = h, v
  S.bridge_hdr = ffi.cast("unsigned int*", v)
  return true
end

function M.shm_open_notify()
  local S = M.shm
  if S.notify_view ~= nil then return true end
  if M.C_k32 == nil then return false end
  local h = M.C_k32.CreateFileMappingW(ffi.cast("HANDLE", -1), nil, 0x04, 0,
    NOTIFY_TOTAL, M.win_wide(NOTIFY_NAME))
  if h == nil or h == ffi.cast("HANDLE", 0) then return false end
  local v = M.C_k32.MapViewOfFile(h, 0x000F001F, 0, 0, NOTIFY_TOTAL)
  if v == nil then
    M.C_k32.CloseHandle(h)
    return false
  end
  S.notify_handle, S.notify_view = h, v
  S.notify_hdr = ffi.cast("unsigned int*", v)
  return true
end

function M.shm_close_all()
  local S = M.shm
  if S.bridge_view ~= nil and M.C_k32 ~= nil then pcall(M.C_k32.UnmapViewOfFile, S.bridge_view) end
  if S.bridge_handle ~= nil and M.C_k32 ~= nil then pcall(M.C_k32.CloseHandle, S.bridge_handle) end
  if S.notify_view ~= nil and M.C_k32 ~= nil then pcall(M.C_k32.UnmapViewOfFile, S.notify_view) end
  if S.notify_handle ~= nil and M.C_k32 ~= nil then pcall(M.C_k32.CloseHandle, S.notify_handle) end
  S.bridge_handle, S.bridge_view, S.bridge_hdr = nil, nil, nil
  S.notify_handle, S.notify_view, S.notify_hdr = nil, nil, nil
end

function M.shm_bridge_write(path)
  local S = M.shm
  if S.bridge_view == nil and not M.shm_open_bridge() then return false end
  if path == nil or path == "" then return false end
  local len = #path
  if len > SFO_BRIDGE_SLOT - 4 then return false end
  local hdr = S.bridge_hdr
  local ws, rs = hdr[0], hdr[1]
  if ws - rs >= SFO_BRIDGE_SLOTS then return false end
  local idx = ws % SFO_BRIDGE_SLOTS
  local slot = ffi.cast("unsigned char*", S.bridge_view) + SFO_BRIDGE_HEADER + idx * SFO_BRIDGE_SLOT
  ffi.cast("unsigned int*", slot)[0] = len
  ffi.copy(slot + 4, path, len)
  hdr[0] = ws + 1
  return true
end

function M.shm_notify_write(path, duration_sec)
  local S = M.shm
  if S.notify_view == nil and not M.shm_open_notify() then return false end
  if path == nil or path == "" then return false end
  local plen = #path
  if plen > NOTIFY_PAYLOAD_MAX then return false end
  local hdr = S.notify_hdr
  local ws = hdr[0]

  local idx = ws % NOTIFY_SLOTS
  local slot = ffi.cast("unsigned char*", S.notify_view) + NOTIFY_HEADER + idx * NOTIFY_SLOT
  ffi.cast("unsigned int*", slot)[0] = math.floor(tonumber(duration_sec) or 0)
  ffi.cast("unsigned int*", slot + 4)[0] = plen
  ffi.copy(slot + 8, path, plen)
  hdr[0] = ws + 1
  return true
end

function M.now_ns()
  return tonumber(M.C_obs.os_gettime_ns())
end

function M.now_us()
  return math.floor(M.now_ns() / 1000)
end

function M.data_str(data, key)
  local p = M.C_obs.obs_data_get_string(data, key)
  if p == nil then return "" end
  return ffi.string(p)
end

function M.data_int(data, key)
  return tonumber(M.C_obs.obs_data_get_int(data, key)) or 0
end

function M.data_bool(data, key)
  return M.C_obs.obs_data_get_bool(data, key) == true
end

function M.get_encoder_extra_data(enc)
  local C_obs = M.C_obs
  local pdata = ffi.new("uint8_t*[1]")
  local psize = ffi.new("size_t[1]")
  local ok = C_obs.obs_encoder_get_extra_data(enc, pdata, psize)
  if ok and pdata[0] ~= nil and tonumber(psize[0]) > 0 then
    return ffi.string(pdata[0], tonumber(psize[0]))
  end
  return ""
end

function M.encoder_bitrate(enc)
  local s = M.C_obs.obs_encoder_get_settings(enc)
  if s == nil then return 0 end
  local b = M.data_int(s, "bitrate")
  M.C_obs.obs_data_release(s)
  return b
end

function M.encoder_codec_tag(enc)
  local s = M.C_obs.obs_encoder_get_settings(enc)
  local v = 0
  if s ~= nil then
    v = M.data_int(s, "codec_type")
    M.C_obs.obs_data_release(s)
  end
  v = v % 4294967296
  local b0 = v % 256
  local b1 = math.floor(v / 256) % 256
  local b2 = math.floor(v / 65536) % 256
  local b3 = math.floor(v / 16777216) % 256
  return b0 * 16777216 + b1 * 65536 + b2 * 256 + b3
end

function M.is_one_of(value, list)
  for _, candidate in ipairs(list) do
    if value == candidate then return true end
  end
  return false
end

function M.refresh_limits(out)
  local R = M
  if out == nil then return end
  local s = R.C_obs.obs_output_get_settings(out)
  if s ~= nil then
    R.max_time_usec = R.data_int(s, "max_time_sec") * 1000000
    R.max_size_bytes = R.data_int(s, "max_size_mb") * 1024 * 1024
    R.C_obs.obs_data_release(s)
  end
  R.main_limit_sec = math.floor(R.max_time_usec / 1000000)
  if R.update_hotkey_descriptions then
    R.update_hotkey_descriptions()
  end
end

local muxers = { flv = "flv", mkv = "matroska", mp4 = "mp4", mov = "mov", ts = "mpegts", m3u8 = "hls" }
local extensions = { mpegts = "ts", hls = "m3u8", hybrid_mp4 = "mp4", hybrid_mov = "mov",
  fragmented_mp4 = "mp4", fragmented_mov = "mov" }

local function recording_format()
  if not OBS or not OBS.obs_frontend_get_profile_config or not OBS.config_get_string then return end
  local cfg = OBS.obs_frontend_get_profile_config()
  if not cfg then return end
  local mode = OBS.config_get_string(cfg, "Output", "Mode") or ""
  local section = mode:lower() == "advanced" and "AdvOut" or "SimpleOutput"
  return OBS.config_get_string(cfg, section, "RecFormat2")
end

function M.container_settings(extension, settings)
  local ext = extensions[extension] or extension
  if ext == "mp4" or ext == "mov" then
    local ok, format = pcall(recording_format)
    if not ok or not format then format = extension end
    if not settings:find("movflags%s*=") then
      if format == "hybrid_" .. ext then
        settings = "movflags=hybrid_fragmented+frag_keyframe+delay_moov " .. settings
      elseif format == "fragmented_" .. ext then
        settings = "movflags=frag_keyframe+empty_moov+delay_moov " .. settings
      end
    end
  end
  return ext, settings
end

function M.describe_streams(out)
  local R = M
  local obs = R.C_obs
  local info = { audio = {}, audio_codec = "", muxer_settings = "" }

  if out == nil then return nil, "no-output" end
  local s = obs.obs_output_get_settings(out)
  if s == nil then return nil, "no-output-settings" end
  local ext = R.data_str(s, "extension"):lower()
  info.muxer_settings = R.data_str(s, "muxer_settings")
  obs.obs_data_release(s)

  info.container, info.muxer_settings = R.container_settings(ext, info.muxer_settings)
  if not muxers[info.container] then
    return nil, "container-" .. (ext ~= "" and ext or "unknown")
  end

  local venc = obs.obs_output_get_video_encoder(out)
  if venc == nil then return nil, "no-video-encoder" end
  local vcodec = R.cstr(obs.obs_encoder_get_codec(venc))
  local vcodec_l = vcodec:lower()
  if not R.is_one_of(vcodec_l, { "h264", "hevc", "av1" }) then
    return nil, "video-codec-" .. (vcodec_l ~= "" and vcodec_l or "unknown")
  end

  local vi = obs.video_output_get_info(obs.obs_get_video())
  if vi == nil then return nil, "no-video-info" end

  local w = tonumber(obs.obs_output_get_width(out)) or 0
  local h = tonumber(obs.obs_output_get_height(out)) or 0
  local fps_num = tonumber(vi.fps_num) or 0
  local fps_den = tonumber(vi.fps_den) or 0
  if w <= 0 or h <= 0 or fps_num <= 0 or fps_den <= 0 then
    return nil, "bad-video-geometry"
  end

  local primaries, transfer, space = 1, 1, 1
  local cs = tonumber(vi.colorspace) or 0
  if cs == 1 then
    primaries, transfer, space = 6, 6, 6
  elseif cs == 0 or cs == 2 then
    primaries, transfer, space = 1, 1, 1
  elseif cs == 3 then
    primaries, transfer, space = 1, 13, 1
  elseif cs == 4 or cs == 5 then
    primaries, transfer, space = 9, cs == 4 and 16 or 18, 9
  else
    return nil, "colorspace-" .. tostring(cs)
  end

  local range = (tonumber(vi.range) == 2) and 2 or 1

  local fmt = tonumber(vi.format) or 0
  local chroma = 0
  if fmt == 1 or fmt == 2 or fmt == 17 or fmt == 18 then
    chroma = (space == 9) and 3 or 1
  elseif fmt == 12 or fmt == 19 or fmt == 22 or fmt == 24 then
    chroma = 1
  elseif fmt == 10 or fmt == 20 or fmt == 21 then
    chroma = 2
  end

  info.video = {
    codec = vcodec_l,
    extradata = R.get_encoder_extra_data(venc),
    bitrate = R.encoder_bitrate(venc),
    width = w,
    height = h,
    fpsNum = fps_num,
    fpsDen = fps_den,
    primaries = primaries,
    transfer = transfer,
    colorspace = space,
    range = range,
    chromaLocation = chroma,
    codecTag = R.encoder_codec_tag(venc),
    peak = cs == 4 and math.floor(obs.obs_get_video_hdr_nominal_peak_level()) or cs == 5 and 1000 or 0,
  }

  local channels = tonumber(obs.audio_output_get_channels(obs.obs_get_audio())) or 0
  for i = 0, 5 do
    local aenc = obs.obs_output_get_audio_encoder(out, i)
    if aenc == nil then break end
    local acodec = R.cstr(obs.obs_encoder_get_codec(aenc)):lower()
    if i == 0 then
      info.audio_codec = acodec
      if not R.is_one_of(acodec, { "aac", "opus" }) then
        return nil, "audio-codec-" .. (acodec ~= "" and acodec or "unknown")
      end
    end
    info.audio[#info.audio + 1] = {
      name = R.cstr(obs.obs_encoder_get_name(aenc)),
      extradata = R.get_encoder_extra_data(aenc),
      bitrate = R.encoder_bitrate(aenc),
      sampleRate = tonumber(obs.obs_encoder_get_sample_rate(aenc)) or 0,
      frameSize = tonumber(obs.obs_encoder_get_frame_size(aenc)) or 0,
      priming = tonumber(obs.obs_encoder_get_priming_samples(aenc)) or 0,
      channels = channels,
    }
  end

  return info, nil
end

function M.slot_is_valid(slot)
  local R = M
  local d = tonumber(R.cfg["clip" .. tostring(slot) .. "_seconds"]) or 0
  d = math.floor(d + 0.5)
  if d <= 0 then
    return false, d, string.format("клип %d отключён: длительность %d сек (нужно > 0)", slot, d)
  end
  local limit = math.floor((R.max_time_usec or 0) / 1000000)
  if limit <= 0 then limit = math.floor(tonumber(R.main_limit_sec) or 0) end
  if limit > 0 and d >= limit then
    return false, d, string.format("клип %d отключён: %d сек >= основного буфера (%d сек)", slot, d, limit)
  end
  return true, d, nil
end

function M.hotkey_value_label(slot)
  local ok, d = M.slot_is_valid(slot)
  if ok then return M.tr("SecondsFormat", d) end
  return M.tr("Disabled")
end

function M.hotkey_description(slot)
  local ok, s = pcall(string.format, M.getString("HotkeySave"), slot, M.hotkey_value_label(slot))
  if ok then return s end
  return string.format("Save partial replay %d (%s)", slot, M.hotkey_value_label(slot))
end

function M.main_buffer_limit_seconds()
  local R = M
  local limit = math.floor((tonumber(R.max_time_usec) or 0) / 1000000)
  if limit <= 0 then limit = math.floor(tonumber(R.main_limit_sec) or 0) end
  if limit < 0 then limit = 0 end
  return limit
end

function M.main_hotkey_label()
  local limit = M.main_buffer_limit_seconds()
  if limit > 0 then return M.tr("SecondsFormat", limit) end

  return M.tr("FullBuffer")
end

function M.main_hotkey_description()
  local label = M.main_hotkey_label()
  local ok, s = pcall(string.format, M.getString("HotkeySaveMain"), label)
  if ok then return s end
  return string.format("Save main replay buffer (%s)", label)
end

function M.update_hotkey_descriptions()
  local R = M
  if OBS == nil or OBS.obs_hotkey_set_description == nil then return end
  if R.hotkey_ids == nil then return end
  for slot = 1, 3 do
    local id = R.hotkey_ids[slot]
    if id ~= nil then
      local desc = R.hotkey_description(slot)
      if R.hotkey_desc_cache[slot] ~= desc then
        local ok = pcall(OBS.obs_hotkey_set_description, id, desc)
        if ok then
          R.hotkey_desc_cache[slot] = desc
        end
      end
    end
  end
  local main_idx = R.MAIN_HOTKEY_INDEX
  local main_id = R.hotkey_ids[main_idx]
  if main_id ~= nil then
    local desc = R.main_hotkey_description()
    if R.hotkey_desc_cache[main_idx] ~= desc then
      local ok = pcall(OBS.obs_hotkey_set_description, main_id, desc)
      if ok then
        R.hotkey_desc_cache[main_idx] = desc
      end
    end
  end
end

local video_info = ffi.new("uint64_t[64]")
local function video_ready()
  return M.C_obs.obs_initialized() and M.C_obs.obs_get_video_info(video_info)
end

function M.build_output_paths(out, dur, slot, container)
  if not video_ready() then return nil, "video-inactive" end
  local R = M
  if out == nil then return nil, "no-output" end
  local s = R.C_obs.obs_output_get_settings(out)
  if s == nil then return nil, "no-output-settings" end
  local dir = R.data_str(s, "directory")
  local ext = container or R.data_str(s, "extension"):lower()
  ext = extensions[ext] or ext
  local format = R.data_str(s, "format")
  local allow_spaces = R.data_bool(s, "allow_spaces")
  R.C_obs.obs_data_release(s)
  if dir == "" then return nil, "no-output-directory" end
  if ext == "" then return nil, "no-output-extension" end
  if format == "" then format = "%CCYY-%MM-%DD %hh-%mm-%ss" end
  local filename = nil
  if R.C_obs.os_generate_formatted_filename ~= nil then
    local is_main = (slot == nil) or (tonumber(slot) == R.MAIN_CAPTURE_SLOT)
    local fmt = format
    if not is_main then
      fmt = format .. "_" .. tostring(math.floor(tonumber(dur) or 0)) .. "s"
    end
    local p = R.C_obs.os_generate_formatted_filename(ext, allow_spaces, fmt)
    if p ~= nil then
      local ok, str = pcall(ffi.string, p)
      pcall(function() R.C_obs.bfree(p) end)
      if ok then filename = str end
    end
  end
  if filename == nil or filename == "" then return nil, "filename-generate-failed" end
  filename = filename:gsub("\\", "/")
  if filename:find(":", 1, true) or filename:sub(1,1) == "/" then return nil, "absolute-path" end
  for part in filename:gmatch("[^/]+") do
    if part:match("^[%. ]+$") then return nil, "invalid-path" end
  end
  local last = dir:sub(-1)
  if last ~= "/" and last ~= "\\" then dir = dir .. "/" end
  return dir .. filename
end

local function put(buf, str)
  if #str >= ffi.sizeof(buf) then error("field too long: " .. #str) end
  ffi.copy(buf, str, #str)
end

function M.submit(engine, streams, path, slot, seconds, press)
  local q = ffi.new("BprRequest")
  q.press, q.slot, q.seconds = press, slot, seconds
  q.protect = M.cfg.no_overlap and 1 or 0
  local v = streams.video
  put(q.path, path)
  put(q.muxer, muxers[streams.container])
  put(q.options, streams.muxer_settings)
  put(q.codec, v.codec)
  put(q.audio_codec, streams.audio_codec)
  for _, k in ipairs({"width","height","fpsNum","fpsDen","bitrate","primaries","transfer",
                      "colorspace","range","chromaLocation","codecTag"}) do
    q[k] = v[k]
  end
  q.peak = v.peak or 0
  q.audio_count = #streams.audio
  for i = 0, #streams.audio do
    local track = i == 0 and v or streams.audio[i]
    if i > 0 then
      local a = q.audio[i-1]
      put(a.name, track.name)
      for _, k in ipairs({"bitrate","sampleRate","frameSize","priming","channels"}) do
        a[k] = track[k]
      end
    end
    q.extra[i], q.size[i] = track.extradata, #track.extradata
  end
  return M.C_bridge.bpr_request(engine, q)
end

local function request(slot)
  if M.unloaded or not M.init_ok or not M.cfg.enabled then return end
  if not M.active then return end
  local press = M.now_us()
  local seconds = M.main_buffer_limit_seconds()
  if slot ~= M.MAIN_CAPTURE_SLOT then
    local valid, d = M.slot_is_valid(slot)
    if not valid then return end
    seconds = d
  end
  local out = M.active.out
  if not video_ready() or not M.C_obs.obs_output_active(out) then
    return
  end
  local streams = M.describe_streams(out)
  if not streams then return end
  local path = M.build_output_paths(out, seconds, slot, streams.container)
  if not path then return end
  M.submit(M.active.engine, streams, path, slot, seconds, press)
end

function M.on_hotkey_for(slot)
  return function(pressed)
    if pressed then pcall(request, slot) end
  end
end
M.on_main_hotkey = M.on_hotkey_for(M.MAIN_CAPTURE_SLOT)

local function results(a)
  local r = a.result
  while M.C_bridge.bpr_poll(a.engine, r) ~= 0 do
    if r.status == 1 then
      local path = ffi.string(r.path)
      M.shm_bridge_write(path)
      M.shm_notify_write(path, r.slot == 0 and 0 or r.seconds)
    end
  end
end

function M.detach()
  local a = M.active
  if not a then return end
  M.C_obs.obs_output_remove_packet_callback(a.out, M.bridge_cb, a.engine)
  M.C_bridge.bpr_watch(a.engine, a.handler, 0)
  M.active = nil
  M.C_bridge.bpr_stop(a.engine)
  M.retiring[#M.retiring+1] = a
  M.C_obs.obs_output_release(a.out)
  a.out = nil
end

local function collect(wait)
  for i = #M.retiring,1,-1 do
    local a = M.retiring[i]
    if M.C_bridge.bpr_finished(a.engine,wait and 1 or 0) ~= 0 then
      results(a)
      M.C_bridge.bpr_destroy(a.engine)
      table.remove(M.retiring,i)
    end
  end
end

function M.check_state()
  local out
  if video_ready() and M.C_fe.obs_frontend_replay_buffer_active() then
    out = M.C_fe.obs_frontend_get_replay_buffer_output()
  end
  if M.active and M.active.out == out then
    M.C_obs.obs_output_release(out)
    return
  end
  M.detach()
  if out == nil then return end
  M.refresh_limits(out)
  local engine = M.C_bridge.bpr_create(M.max_time_usec,M.max_size_bytes)
  if engine == nil then
    M.C_obs.obs_output_release(out)
    return
  end
  local a = {engine=engine, out=out, result=ffi.new("BprResult")}
  a.handler = M.C_obs.obs_output_get_signal_handler(out)
  M.C_bridge.bpr_watch(engine, a.handler, 1)
  M.C_obs.obs_output_add_packet_callback(out,M.bridge_cb,engine)
  M.active = a
end

function script_description()
  if not M.init_ok then return table.concat(M.init_errors, "\n") end
  M.init_locale()
  return M.getString("ScriptDescription")
end

function script_defaults(settings)
  if OBS == nil then return end
  OBS.obs_data_set_default_bool(settings, "enabled", true)
  OBS.obs_data_set_default_bool(settings, "no_overlap", true)
  OBS.obs_data_set_default_int(settings, "clip1_seconds", DEFAULT_DURATIONS[1])
  OBS.obs_data_set_default_int(settings, "clip2_seconds", DEFAULT_DURATIONS[2])
  OBS.obs_data_set_default_int(settings, "clip3_seconds", DEFAULT_DURATIONS[3])
end

function script_properties()
  M.init_locale()
  local props = OBS.obs_properties_create()
  local control = OBS.obs_properties_create()
  OBS.obs_properties_add_bool(control, "enabled", M.tr("Enabled"))
  OBS.obs_properties_add_bool(control, "no_overlap", M.tr("ResetAfterSave"))
  OBS.obs_properties_add_group(props, "group_control", M.tr("GroupControl"), OBS.OBS_GROUP_NORMAL, control)
  local lengths = OBS.obs_properties_create()
  OBS.obs_properties_add_int(lengths, "clip1_seconds", M.tr("Clip1"), 0, UI_MAX_SECONDS, 1)
  OBS.obs_properties_add_int(lengths, "clip2_seconds", M.tr("Clip2"), 0, UI_MAX_SECONDS, 1)
  OBS.obs_properties_add_int(lengths, "clip3_seconds", M.tr("Clip3"), 0, UI_MAX_SECONDS, 1)
  OBS.obs_properties_add_text(lengths, "lengths_info", M.tr("LengthsInfo"), OBS.OBS_TEXT_INFO)
  OBS.obs_properties_add_group(props, "group_lengths", M.tr("GroupLengths"), OBS.OBS_GROUP_NORMAL, lengths)
  return props
end

function M.clamp_clip_seconds(v, fallback)
  v = tonumber(v)
  if v == nil then v = fallback end
  v = math.floor(v + 0.5)
  if v < 0 then v = 0 end
  if v > M.MAX_CLIP_SECONDS then v = M.MAX_CLIP_SECONDS end
  return v
end

function M.apply_settings(settings)
  local R = M
  if settings == nil then return end

  R.cfg.enabled = OBS.obs_data_get_bool(settings, "enabled") == true
  R.cfg.no_overlap = OBS.obs_data_get_bool(settings, "no_overlap") == true
  R.cfg.clip1_seconds = M.clamp_clip_seconds(OBS.obs_data_get_int(settings, "clip1_seconds"), DEFAULT_DURATIONS[1])
  R.cfg.clip2_seconds = M.clamp_clip_seconds(OBS.obs_data_get_int(settings, "clip2_seconds"), DEFAULT_DURATIONS[2])
  R.cfg.clip3_seconds = M.clamp_clip_seconds(OBS.obs_data_get_int(settings, "clip3_seconds"), DEFAULT_DURATIONS[3])
  R.update_hotkey_descriptions()
end

function script_update(settings)
  if not M.init_ok or not settings then return end
  M.apply_settings(settings)
  if not M.cfg.enabled then M.detach() end
  M.state_check_accum = 1
end

function M.register_frontend_events()
  local R = M
  if R.frontend_cb_registered then return end
  if OBS == nil or OBS.obs_frontend_add_event_callback == nil then
    return
  end
  local cb = R.frontend_cb
  if cb == nil then
    cb = function(event) M.on_frontend_event(event) end
    R.frontend_cb = cb
  end
  local ok = pcall(OBS.obs_frontend_add_event_callback, cb)
  if ok then
    R.frontend_cb_registered = true
  end
end

function M.unregister_frontend_events()
  local R = M
  if not R.frontend_cb_registered then return end
  R.frontend_cb_registered = false
  if R.frontend_cb ~= nil and OBS ~= nil and OBS.obs_frontend_remove_event_callback ~= nil then
    pcall(OBS.obs_frontend_remove_event_callback, R.frontend_cb)
  end
end

function M.on_frontend_event(event)
  if M.unloaded or not M.init_ok then return end
  if event == OBS.OBS_FRONTEND_EVENT_REPLAY_BUFFER_STOPPED then
    M.detach()
  elseif event == OBS.OBS_FRONTEND_EVENT_REPLAY_BUFFER_STARTED then
    M.state_check_accum = 1
  end
end

function script_load(settings)
  if not M.init_ok then return end
  M.unloaded = false
  script_update(settings)

  pcall(function()
    if OBS ~= nil and OBS.obs_hotkey_register_frontend ~= nil then
      local function register_hotkey(index, key, desc, cb)
        local id = OBS.obs_hotkey_register_frontend(key, desc, cb)
        M.hotkey_ids[index] = id
        M.hotkey_cbs[index] = cb
        M.hotkey_desc_cache[index] = desc
        if settings ~= nil and OBS.obs_data_get_array ~= nil then
          local saved_arr = OBS.obs_data_get_array(settings, key)
          if saved_arr ~= nil then
            if OBS.obs_hotkey_load ~= nil then
              pcall(OBS.obs_hotkey_load, id, saved_arr)
            end
            OBS.obs_data_array_release(saved_arr)
          end
        end
      end
      for slot = 1, 3 do
        local key = M.HOTKEY_KEYS[slot]
        register_hotkey(slot, key, M.hotkey_description(slot), M.on_hotkey_for(slot))
      end
      local main_idx = M.MAIN_HOTKEY_INDEX
      local main_key = M.HOTKEY_KEYS[main_idx]
      register_hotkey(main_idx, main_key, M.main_hotkey_description(), M.on_main_hotkey)
    end
  end)

  M.register_frontend_events()
end

function script_save(settings)
  if not M.init_ok or settings == nil or OBS == nil then return end
  pcall(function()
    local R = M
    OBS.obs_data_set_bool(settings, "enabled", R.cfg.enabled == true)
    OBS.obs_data_set_bool(settings, "no_overlap", R.cfg.no_overlap == true)
    OBS.obs_data_set_int(settings, "clip1_seconds", R.cfg.clip1_seconds)
    OBS.obs_data_set_int(settings, "clip2_seconds", R.cfg.clip2_seconds)
    OBS.obs_data_set_int(settings, "clip3_seconds", R.cfg.clip3_seconds)
    for slot = 1, #R.HOTKEY_KEYS do
      local id = R.hotkey_ids[slot]
      local key = R.HOTKEY_KEYS[slot]
      if id ~= nil and OBS.obs_hotkey_save ~= nil and OBS.obs_data_set_array ~= nil then
        local arr = OBS.obs_hotkey_save(id)
        if arr ~= nil then
          OBS.obs_data_set_array(settings, key, arr)
          OBS.obs_data_array_release(arr)
        end
      end
    end
  end)
end

function script_tick(delta)
  if not M.init_ok or M.unloaded then return end
  if not M.cfg.enabled and #M.retiring == 0 then return end
  if #M.retiring > 0 then collect(false) end
  M.state_check_accum = M.state_check_accum + delta
  if M.cfg.enabled and M.state_check_accum >= 0.25 then
    M.state_check_accum = 0
    M.check_state()
  end
  if M.active then results(M.active) end
end

function script_unload()
  if OBS and OBS.obs_data_release then
    if M.current_loc then pcall(OBS.obs_data_release, M.current_loc) end
    if M.default_loc then pcall(OBS.obs_data_release, M.default_loc) end
    M.current_loc, M.default_loc = nil, nil
  end
  if not M.init_ok or M.unloaded then return end
  M.unloaded = true
  M.unregister_frontend_events()
  M.detach()
  collect(true)
  M.shm_close_all()
  pcall(function()
    if OBS ~= nil and OBS.obs_hotkey_unregister ~= nil then
      for slot = 1, #M.HOTKEY_KEYS do
        local id = M.hotkey_ids[slot]
        if id ~= nil then
          OBS.obs_hotkey_unregister(id)
          M.hotkey_ids[slot] = nil
        end
      end
    end
  end)
  M.hotkey_cbs = {}
  M.hotkey_desc_cache = {}
  M.frontend_cb = nil
end

M.lib_names = {}

function M.init()
  local ok_cdef, err_cdef = pcall(ffi.cdef, CDEF)
  if not ok_cdef then
    table.insert(M.init_errors, "ffi.cdef failed: " .. tostring(err_cdef))
    return
  end

  if ffi.os ~= "Windows" then
    table.insert(M.init_errors, "Better Partial Replay requires Windows (ffi.os=" .. tostring(ffi.os) .. ")")
    return
  end

  local obs_lib, obs_name = M.try_load({ "obs", "obs.dll" })
  local fe_lib, fe_name = M.try_load({ "obs-frontend-api", "obs-frontend-api.dll" })
  local avf_lib, avf_name = M.try_load({ "avformat-62", "avformat-62.dll" })
  local avc_lib, avc_name = M.try_load({ "avcodec-62", "avcodec-62.dll" })
  local avu_lib, avu_name = M.try_load({ "avutil-60", "avutil-60.dll" })
  local k32_lib, k32_name = M.try_load({ "kernel32", "kernel32.dll" })

  M.C_obs, M.C_fe = obs_lib, fe_lib
  M.C_avf, M.C_avc, M.C_avu = avf_lib, avc_lib, avu_lib
  M.C_k32 = k32_lib
  M.lib_names = { obs = obs_name, fe = fe_name, avf = avf_name, avc = avc_name, avu = avu_name, k32 = k32_name }

  if not obs_lib then table.insert(M.init_errors, "cannot load obs: " .. tostring(obs_name)) end
  if not fe_lib then table.insert(M.init_errors, "cannot load obs-frontend-api: " .. tostring(fe_name)) end
  if not avf_lib then table.insert(M.init_errors, "cannot load avformat-62: " .. tostring(avf_name)) end
  if not avc_lib then table.insert(M.init_errors, "cannot load avcodec-62: " .. tostring(avc_name)) end
  if not avu_lib then table.insert(M.init_errors, "cannot load avutil-60: " .. tostring(avu_name)) end
  if not k32_lib then table.insert(M.init_errors, "cannot load kernel32: " .. tostring(k32_name)) end

  local bridge_lib, bridge_name = nil, nil
  local dir = M.script_dir()
  if dir ~= "" then
    bridge_lib, bridge_name = M.try_load({ dir .. "BPRHelper.dll" })
  end
  M.C_bridge = bridge_lib
  M.lib_names.bridge = bridge_name
  if not bridge_lib then
    table.insert(M.init_errors, "cannot load BPRHelper.dll (keep it next to the .lua script): " .. tostring(bridge_name))
  end
  if #M.init_errors > 0 then return end

  local ok, err = pcall(function()
    local issue = bridge_lib.bpr_init(ffi.sizeof("BprRequest"),ffi.sizeof("BprResult"),ffi.sizeof("BprAudio"))
    if issue ~= nil then error(ffi.string(issue)) end
    assert(bridge_lib.bpr_watch ~= nil)
    M.bridge_cb = ffi.cast("rbp_packet_cb_t", bridge_lib.bpr_callback())
  end)
  if not ok then table.insert(M.init_errors,tostring(err)) end
  M.init_ok = ok
end

M.init()
