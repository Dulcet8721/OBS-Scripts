// MSYS2 UCRT64, GCC x64
// gcc -std=c11 -O2 -Wall -Wextra -Werror -shared -static-libgcc -s -o BPRHelper.dll BPRHelper.c

#pragma once
#include <windows.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct obs_encoder obs_encoder_t;
struct encoder_packet {
    uint8_t *data;
    size_t size;
    int64_t pts;
    int64_t dts;
    int32_t timebase_num;
    int32_t timebase_den;
    int type;
    uint8_t keyframe;
    int64_t dts_usec;
    int64_t sys_dts_usec;
    int priority;
    int drop_priority;
    size_t track_idx;
    obs_encoder_t *encoder;
};

typedef struct encoder_packet Packet;
_Static_assert(sizeof(Packet) == 88, "Expected Win64 encoder_packet");

typedef struct AVRational {
    int num; int den;
} AVRational;

typedef struct AVChannelLayout {
    int order;
    int nb_channels;
    union {uint64_t mask; void *map;} u;
    void *opaque;
} AVChannelLayout;

typedef struct AVDictionary AVDictionary;
typedef struct AVIOContext AVIOContext;
typedef struct AVCodec AVCodec;
typedef struct AVOutputFormat AVOutputFormat;
typedef struct AVCodecParameters AVCodecParameters;
typedef struct AVStream AVStream;
typedef struct AVFormatContext AVFormatContext;
typedef struct AVPacket AVPacket;
typedef struct AVCodecDescriptor AVCodecDescriptor;

struct AVCodecParameters {
    int codec_type;
    int codec_id;
    uint32_t codec_tag;
    uint8_t *extradata;
    int extradata_size;
    void *coded_side_data;
    int nb_coded_side_data;
    int format;
    int64_t bit_rate;
    int bits_per_coded_sample;
    int bits_per_raw_sample;
    int profile;
    int level;
    int width;
    int height;
    AVRational sample_aspect_ratio;
    AVRational framerate;
    int field_order;
    int color_range;
    int color_primaries;
    int color_trc;
    int color_space;
    int chroma_location;
    int video_delay;
    AVChannelLayout ch_layout;
    int sample_rate;
    int block_align;
    int frame_size;
    int initial_padding;
    int trailing_padding;
    int seek_preroll;
};

struct AVStream {
    void *av_class;
    int index;
    int id;
    AVCodecParameters *codecpar;
    void *priv_data;
    AVRational time_base;
    int64_t start_time;
    int64_t duration;
    int64_t nb_frames;
    int disposition;
    int discard;
    AVRational sample_aspect_ratio;
    AVDictionary *metadata;
    AVRational avg_frame_rate;
};

struct AVFormatContext {
    void *av_class;
    void *iformat;
    void *oformat;
    void *priv_data;
    AVIOContext *pb;
    int ctx_flags;
    unsigned int nb_streams;
    AVStream **streams;
    unsigned int nb_stream_groups;
    void *stream_groups;
    unsigned int nb_chapters;
    void *chapters;
    char *url;
    int64_t start_time;
    int64_t duration;
};

struct AVPacket {
    void *buf;
    int64_t pts;
    int64_t dts;
    uint8_t *data;
    int size;
    int stream_index;
    int flags;
    void *side_data;
    int side_data_elems;
    int64_t duration;
    int64_t pos;
    void *opaque;
    void *opaque_ref;
    AVRational time_base;
};

struct AVCodecDescriptor {
    int id;
    int type;
    const char *name;
    const char *long_name;
    int props;
    const char *const *mime_types;
    const void *profiles;
};

static void (*obs_encoder_packet_ref)(Packet *dst, Packet *src);
static void (*obs_encoder_packet_release)(Packet *pkt);
static uint64_t (*os_gettime_ns)(void);
typedef void (*SignalCallback)(void *, void *);
static void (*signal_handler_connect)(void *, const char *, SignalCallback, void *);
static void (*signal_handler_disconnect)(void *, const char *, SignalCallback, void *);
static int (*os_mkdirs)(const char *path);
static void *(*av_packet_side_data_new)(void **data, int *count, int type, size_t size, int flags);
static int (*os_unlink)(const char *path);
static bool (*os_file_exists)(const char *path);
static int (*avformat_alloc_output_context2)(AVFormatContext **ctx, const AVOutputFormat *oformat, const char *format_name, const char *filename);
static AVStream *(*avformat_new_stream)(AVFormatContext *s, const AVCodec *codec);
static int (*avio_open)(AVIOContext **s, const char *url, int flags);
static int (*avio_closep)(AVIOContext **s);
static int (*avformat_write_header)(AVFormatContext *s, AVDictionary **options);
static int (*av_interleaved_write_frame)(AVFormatContext *s, AVPacket *pkt);
static int (*av_write_trailer)(AVFormatContext *s);
static void (*avformat_free_context)(AVFormatContext *s);
static const AVCodecDescriptor *(*avcodec_descriptor_get_by_name)(const char *name);
static AVPacket *(*av_packet_alloc)(void);
static void (*av_packet_free)(AVPacket **pkt);
static int64_t (*av_rescale_q_rnd)(int64_t a, AVRational bq, AVRational cq, int rnd);
static int64_t (*av_rescale)(int64_t a, int64_t b, int64_t c);
static int (*av_dict_set)(AVDictionary **pm, const char *key, const char *value, int flags);
static int (*av_dict_parse_string)(AVDictionary **pm, const char *str, const char *key_val_sep, const char *pairs_sep, int flags);
static void (*av_dict_free)(AVDictionary **m);
static void *(*av_mallocz)(size_t size);
static void (*av_channel_layout_default)(AVChannelLayout *ch_layout, int nb_channels);
static int (*av_channel_layout_from_mask)(AVChannelLayout *ch_layout, uint64_t mask);

static const char *resolve_libraries(void)
{
    HMODULE lib;
#define RESOLVE(fn) do { fn = (void *)GetProcAddress(lib, #fn); if (!fn) return #fn; } while (0)
    lib = GetModuleHandleA("obs.dll");
    if (!lib) return "obs.dll";
    RESOLVE(obs_encoder_packet_ref);
    RESOLVE(obs_encoder_packet_release);
    RESOLVE(os_gettime_ns);
    RESOLVE(signal_handler_connect);
    RESOLVE(signal_handler_disconnect);
    RESOLVE(os_mkdirs);
    RESOLVE(os_unlink);
    RESOLVE(os_file_exists);
    lib = GetModuleHandleA("avformat-62.dll");
    if (!lib) return "avformat-62.dll";
    RESOLVE(avformat_alloc_output_context2);
    RESOLVE(avformat_new_stream);
    RESOLVE(avio_open);
    RESOLVE(avio_closep);
    RESOLVE(avformat_write_header);
    RESOLVE(av_interleaved_write_frame);
    RESOLVE(av_write_trailer);
    RESOLVE(avformat_free_context);
    lib = GetModuleHandleA("avcodec-62.dll");
    if (!lib) return "avcodec-62.dll";
    RESOLVE(avcodec_descriptor_get_by_name);
    RESOLVE(av_packet_side_data_new);
    RESOLVE(av_packet_alloc);
    RESOLVE(av_packet_free);
    lib = GetModuleHandleA("avutil-60.dll");
    if (!lib) return "avutil-60.dll";
    RESOLVE(av_rescale_q_rnd);
    RESOLVE(av_rescale);
    RESOLVE(av_dict_set);
    RESOLVE(av_dict_parse_string);
    RESOLVE(av_dict_free);
    RESOLVE(av_mallocz);
    RESOLVE(av_channel_layout_default);
    RESOLVE(av_channel_layout_from_mask);
#undef RESOLVE
    return NULL;
}
