// MSYS2 UCRT64, GCC x64. Set HDR to the FFmpeg 8 include directory.
// gcc -I "$HDR" -O2 -Wall -Wextra -municode -static-libgcc -s -o VideoCompress.exe VideoCompress.c

#include <windows.h>
#include <stdio.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavutil/hwcontext.h>
#include <libavutil/opt.h>
#include "../OBSFFmpeg.h"

#define AVFILTER_API(X) \
    X(av_buffersink_get_frame) \
    X(av_buffersink_get_time_base) \
    X(av_buffersrc_add_frame_flags) \
    X(av_buffersrc_close) \
    X(avfilter_get_by_name) \
    X(avfilter_graph_alloc) \
    X(avfilter_graph_config) \
    X(avfilter_graph_create_filter) \
    X(avfilter_graph_free) \
    X(avfilter_link)
#define AVUTIL_API(X) \
    X(av_buffer_unref) \
    X(av_calloc) \
    X(av_dict_copy) \
    X(av_dict_free) \
    X(av_dict_set) \
    X(av_frame_alloc) \
    X(av_frame_copy_props) \
    X(av_frame_free) \
    X(av_frame_move_ref) \
    X(av_frame_unref) \
    X(av_free) \
    X(av_hwdevice_ctx_create) \
    X(av_hwframe_transfer_data) \
    X(av_log_set_level) \
    X(av_opt_set) \
    X(av_opt_set_int) \
    X(av_rescale) \
    X(av_rescale_q)
#define AVFORMAT_API(X) \
    X(av_find_best_stream) \
    X(av_guess_format) \
    X(av_guess_frame_rate) \
    X(av_guess_sample_aspect_ratio) \
    X(av_interleaved_write_frame) \
    X(av_read_frame) \
    X(av_write_trailer) \
    X(avformat_alloc_output_context2) \
    X(avformat_close_input) \
    X(avformat_find_stream_info) \
    X(avformat_free_context) \
    X(avformat_new_stream) \
    X(avformat_open_input) \
    X(avformat_query_codec) \
    X(avformat_write_header) \
    X(avio_closep) \
    X(avio_open)
#define AVCODEC_API(X) \
    X(av_codec_iterate) \
    X(av_codec_is_decoder) \
    X(av_packet_alloc) \
    X(av_packet_free) \
    X(av_packet_move_ref) \
    X(av_packet_rescale_ts) \
    X(av_packet_unref) \
    X(avcodec_alloc_context3) \
    X(avcodec_default_get_format) \
    X(avcodec_find_encoder_by_name) \
    X(avcodec_free_context) \
    X(avcodec_get_hw_config) \
    X(avcodec_open2) \
    X(avcodec_parameters_copy) \
    X(avcodec_parameters_from_context) \
    X(avcodec_parameters_to_context) \
    X(avcodec_receive_frame) \
    X(avcodec_receive_packet) \
    X(avcodec_send_frame) \
    X(avcodec_send_packet)

static struct {
    AVFILTER_API(DECLARE_API)
    AVUTIL_API(DECLARE_API)
    AVFORMAT_API(DECLARE_API)
    AVCODEC_API(DECLARE_API)
} ff;

static int load_ffmpeg(void)
{
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    LOAD_API(L"avfilter-11.dll", AVFILTER_API);
    LOAD_API(L"avutil-60.dll", AVUTIL_API);
    LOAD_API(L"avformat-62.dll", AVFORMAT_API);
    LOAD_API(L"avcodec-62.dll", AVCODEC_API);
    return 1;
}

enum { STARTING = -1, FINISHING = -2 };

enum { QUEUE_SIZE = 8 };

typedef struct {
    AVFrame *frame;
    AVPacket *audio;
} Item;

typedef struct {
    HANDLE worker, stop, space, ready;
    Item items[QUEUE_SIZE];
    unsigned next;
} Queue;

typedef struct {
    Queue queue;
    AVFormatContext *in, *out;
    AVCodecContext *dec, *enc;
    AVFilterGraph *graph;
    AVFilterContext *source, *sink;
    AVFrame *decoded, *software, *filtered;
    AVPacket *packet, *encoded;
    AVStream *video, *result;
    AVRational input_time_base;
    AVStream **audio;
    unsigned stream_count;
    enum AVPixelFormat hw_format;
    int crf, height, fps;
    int64_t end_pts, frames;
    HANDLE cancel;
    volatile LONG *percent, *hundredths;
    LONG last_progress;
    int64_t first_pts, duration_us;
} Job;

static int cancelled(Job *j)
{
    return WaitForSingleObject(j->cancel, 0) != WAIT_TIMEOUT;
}

static enum AVPixelFormat choose_format(AVCodecContext *dec, const enum AVPixelFormat *formats)
{
    Job *j = dec->opaque;
    for (const enum AVPixelFormat *p = formats; *p != AV_PIX_FMT_NONE; ++p)
        if (*p == j->hw_format) return *p;
    return ff.avcodec_default_get_format(dec, formats);
}

static int open_decoder(Job *j, int hardware)
{
    const AVCodec *codec = NULL;
    int index = ff.av_find_best_stream(j->in, AVMEDIA_TYPE_VIDEO, -1, -1, &codec, 0);
    if (index < 0) return -1;
    j->video = j->in->streams[index];
    AVCodecContext *dec = NULL;
    j->hw_format = AV_PIX_FMT_NONE;
    if (hardware) {
        const enum AVHWDeviceType devices[] = {
            AV_HWDEVICE_TYPE_CUDA, AV_HWDEVICE_TYPE_D3D11VA, AV_HWDEVICE_TYPE_DXVA2
        };
        for (size_t n = 0; !dec && n < sizeof(devices) / sizeof(devices[0]); ++n) {
            void *cursor = NULL;
            const AVCodec *candidate;
            while (!dec && (candidate = ff.av_codec_iterate(&cursor))) {
                if (candidate->id != codec->id || !ff.av_codec_is_decoder(candidate)) continue;
                const AVCodecHWConfig *cfg;
                for (int i = 0; (cfg = ff.avcodec_get_hw_config(candidate, i)); ++i) {
                    if (cfg->device_type != devices[n] ||
                        !(cfg->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) continue;
                    AVBufferRef *device = NULL;
                    if (ff.av_hwdevice_ctx_create(&device, devices[n], NULL, NULL, 0) < 0) break;
                    codec = candidate;
                    dec = ff.avcodec_alloc_context3(codec);
                    if (!dec) {
                        ff.av_buffer_unref(&device);
                        return -1;
                    }
                    dec->hw_device_ctx = device;
                    j->hw_format = cfg->pix_fmt;
                    dec->opaque = j;
                    dec->get_format = choose_format;
                    break;
                }
            }
        }
    }
    if (!dec) dec = ff.avcodec_alloc_context3(codec);
    j->dec = dec;
    if (!dec || ff.avcodec_parameters_to_context(dec, j->video->codecpar) < 0) return -1;
    dec->pkt_timebase = j->video->time_base;
    return ff.avcodec_open2(dec, codec, NULL);
}

static int open_output(Job *j, const AVOutputFormat *fmt, const char *path)
{
    if (ff.avformat_alloc_output_context2(&j->out, fmt, NULL, path) < 0) return -1;
    const AVCodec *codec = ff.avcodec_find_encoder_by_name("libx264");
    if (!codec) return -1;
    j->result = ff.avformat_new_stream(j->out, NULL);
    AVCodecContext *enc = j->enc = ff.avcodec_alloc_context3(codec);
    if (!enc || !j->result) return -1;
    enc->height = j->height ? j->height : j->dec->height & ~1;
    enc->width = 2 * ff.av_rescale(j->dec->width, enc->height, 2LL * j->dec->height);
    if (enc->width < 2 || enc->height < 2) return -1;
    int direct_hw = j->hw_format != AV_PIX_FMT_NONE && !j->fps &&
                    enc->width == j->dec->width && enc->height == j->dec->height &&
                    j->video->codecpar->format == AV_PIX_FMT_YUV420P;
    enc->pix_fmt = direct_hw ? AV_PIX_FMT_NV12 : AV_PIX_FMT_YUV420P;
    enc->framerate = j->fps ? (AVRational){j->fps, 1} : ff.av_guess_frame_rate(j->in, j->video, NULL);
    enc->time_base = j->fps ? av_inv_q(enc->framerate) : j->video->time_base;
    enc->sample_aspect_ratio = ff.av_guess_sample_aspect_ratio(j->in, j->video, NULL);
    enc->color_primaries = j->dec->color_primaries;
    enc->color_trc = j->dec->color_trc;
    enc->colorspace = j->dec->colorspace;
    enc->color_range = j->dec->color_range;
    enc->max_b_frames = 0;
    if (fmt->flags & AVFMT_GLOBALHEADER) enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if (ff.av_opt_set(enc->priv_data, "preset", "veryfast", 0) < 0 ||
        ff.av_opt_set_int(enc->priv_data, "crf", j->crf, 0) < 0 ||
        ff.avcodec_open2(enc, codec, NULL) < 0 ||
        ff.avcodec_parameters_from_context(j->result->codecpar, enc) < 0) return -1;
    j->result->time_base = enc->time_base;
    j->duration_us = j->video->duration > 0
        ? ff.av_rescale_q(j->video->duration, j->video->time_base, AV_TIME_BASE_Q)
        : j->in->duration;
    j->result->avg_frame_rate = enc->framerate;
    j->stream_count = j->in->nb_streams;
    j->audio = ff.av_calloc(j->stream_count, sizeof(*j->audio));
    if (!j->audio) return -1;
    for (unsigned i = 0; i < j->stream_count; ++i) {
        AVStream *src = j->in->streams[i];
        if (src->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) continue;
        if (ff.avformat_query_codec(fmt, src->codecpar->codec_id, FF_COMPLIANCE_NORMAL) == 0) continue;
        AVStream *dst = j->audio[i] = ff.avformat_new_stream(j->out, NULL);
        if (!dst || ff.avcodec_parameters_copy(dst->codecpar, src->codecpar) < 0) return -1;
        dst->codecpar->codec_tag = 0;
        dst->time_base = src->time_base;
        dst->disposition = src->disposition;
        ff.av_dict_copy(&dst->metadata, src->metadata, 0);
    }
    if (ff.avio_open(&j->out->pb, path, AVIO_FLAG_WRITE) < 0) return -1;
    AVDictionary *opts = NULL;
    if (!strcmp(fmt->name, "mov") || !strcmp(fmt->name, "mp4"))
        ff.av_dict_set(&opts, "movflags", "+faststart", 0);
    int rc = ff.avformat_write_header(j->out, &opts);
    ff.av_dict_free(&opts);
    return rc;
}

static int open_filters(Job *j, AVFrame *f)
{
    char args[256];
    AVRational tb = j->input_time_base, sar = j->enc->sample_aspect_ratio;
    if (!sar.num || !sar.den) sar = (AVRational){1,1};
    snprintf(args, sizeof(args), "video_size=%dx%d:pix_fmt=%d:time_base=%d/%d:pixel_aspect=%d/%d", f->width, f->height, f->format, tb.num, tb.den, sar.num, sar.den);
    j->graph = ff.avfilter_graph_alloc();
    if (!j->graph || ff.avfilter_graph_create_filter(&j->source, ff.avfilter_get_by_name("buffer"), "input", args, NULL, j->graph) < 0) return -1;
    AVFilterContext *last = j->source, *node;
    if (j->fps) {
        snprintf(args, sizeof(args), "fps=%d", j->fps);
        if (ff.avfilter_graph_create_filter(&node, ff.avfilter_get_by_name("fps"), "fps", args, NULL, j->graph) < 0 || ff.avfilter_link(last, 0, node, 0) < 0) return -1;
        last = node;
    }
    snprintf(args, sizeof(args), "%d:%d", j->enc->width, j->enc->height);
    if (ff.avfilter_graph_create_filter(&node, ff.avfilter_get_by_name("scale"), "scale", args, NULL, j->graph) < 0 ||
        ff.avfilter_link(last, 0, node, 0) < 0) return -1;
    last = node;
    if (ff.avfilter_graph_create_filter(&node, ff.avfilter_get_by_name("format"), "format", j->enc->pix_fmt == AV_PIX_FMT_NV12 ? "pix_fmts=nv12" : "pix_fmts=yuv420p", NULL, j->graph) < 0 || ff.avfilter_link(last, 0, node, 0) < 0 || ff.avfilter_graph_create_filter(&j->sink, ff.avfilter_get_by_name("buffersink"), "sink", NULL, NULL, j->graph) < 0 || ff.avfilter_link(node, 0, j->sink, 0) < 0)
            return -1;
    return ff.avfilter_graph_config(j->graph, NULL);
}

static int encode(Job *j, AVFrame *f)
{
    if (ff.avcodec_send_frame(j->enc, f) < 0) return -1;
    AVPacket *p = j->encoded;
    int rc;
    while ((rc = ff.avcodec_receive_packet(j->enc, p)) >= 0) {
        if (cancelled(j)) return -1;
        int64_t pts = p->pts;
        p->stream_index = j->result->index;
        ff.av_packet_rescale_ts(p, j->enc->time_base, j->result->time_base);
        if (ff.av_interleaved_write_frame(j->out, p) < 0) return -1;
        j->frames++;
        if (j->percent && pts != AV_NOPTS_VALUE && j->duration_us > 0) {
            if (j->first_pts == AV_NOPTS_VALUE) j->first_pts = pts;
            int64_t elapsed = ff.av_rescale_q(pts - j->first_pts, j->enc->time_base, AV_TIME_BASE_Q);
            int64_t value = ff.av_rescale(elapsed, 10000, j->duration_us);
            if (value > j->last_progress) {
                j->last_progress = (LONG)min(value, 9999);
                if (j->hundredths) InterlockedExchange(j->hundredths, j->last_progress);
                InterlockedExchange(j->percent, j->last_progress / 100);
            }
        }
    }
    return rc == AVERROR_EOF || rc == AVERROR(EAGAIN) ? 0 : -1;
}

static int filter(Job *j, AVFrame *f)
{
    if (f) {
        if (!j->graph && !j->fps && f->format == j->enc->pix_fmt &&
            f->width == j->enc->width && f->height == j->enc->height) {
            f->pict_type = AV_PICTURE_TYPE_NONE;
            return encode(j, f);
        }
        if (!j->graph && open_filters(j, f) < 0) return -1;
        if (ff.av_buffersrc_add_frame_flags(j->source, f, 0) < 0) return -1;
    } else {
        if (!j->graph) return 0;
        if (ff.av_buffersrc_close(j->source, j->end_pts, 0) < 0) return -1;
    }
    int rc;
    while ((rc = ff.av_buffersink_get_frame(j->sink, j->filtered)) >= 0) {
        AVFrame *out = j->filtered;
        AVRational tb = ff.av_buffersink_get_time_base(j->sink);
        out->pts = ff.av_rescale_q(out->pts, tb, j->enc->time_base);
        out->duration = ff.av_rescale_q(out->duration, tb, j->enc->time_base);
        out->pict_type = AV_PICTURE_TYPE_NONE;
        if (cancelled(j) || encode(j, out) < 0) return -1;
        ff.av_frame_unref(out);
    }
    return rc == AVERROR_EOF || rc == AVERROR(EAGAIN) ? 0 : -1;
}

static int write_item(Job *j, Item item)
{
    if (item.frame) return filter(j, item.frame);
    return ff.av_interleaved_write_frame(j->out, item.audio);
}

static DWORD WINAPI encode_worker(void *arg)
{
    Job *j = arg;
    Queue *q = &j->queue;
    HANDLE wait[] = {j->cancel, q->stop, q->ready};
    for (unsigned i = 0; ; i = (i + 1) % QUEUE_SIZE) {
        if (WaitForMultipleObjects(3, wait, FALSE, INFINITE) != WAIT_OBJECT_0 + 2) return 1;
        Item *item = &q->items[i];
        if (!item->frame && !item->audio) return 0;
        int rc = write_item(j, *item);
        ff.av_frame_free(&item->frame);
        ff.av_packet_free(&item->audio);
        if (rc < 0 || !ReleaseSemaphore(q->space, 1, NULL)) return 1;
    }
}

static int start_queue(Job *j)
{
    Queue *q = &j->queue;
    q->stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    q->space = CreateSemaphoreW(NULL, QUEUE_SIZE, QUEUE_SIZE, NULL);
    q->ready = CreateSemaphoreW(NULL, 0, QUEUE_SIZE, NULL);
    if (!q->stop || !q->space || !q->ready) return -1;
    q->worker = CreateThread(NULL, 0, encode_worker, j, 0, NULL);
    return q->worker ? 0 : -1;
}

static int submit(Job *j, AVFrame *frame, AVPacket *audio)
{
    Queue *q = &j->queue;
    if (!q->worker) return write_item(j, (Item){frame, audio});

    // The encoder can fail while the decoder is waiting for a free slot.
    HANDLE wait[] = {j->cancel, q->worker, q->space};
    if (WaitForMultipleObjects(3, wait, FALSE, INFINITE) != WAIT_OBJECT_0 + 2) return -1;
    Item *item = &q->items[q->next];
    if (frame) {
        item->frame = ff.av_frame_alloc();
        if (!item->frame) return -1;
        ff.av_frame_move_ref(item->frame, frame);
    } else if (audio) {
        item->audio = ff.av_packet_alloc();
        if (!item->audio) return -1;
        ff.av_packet_move_ref(item->audio, audio);
    }
    q->next = (q->next + 1) % QUEUE_SIZE;
    return ReleaseSemaphore(q->ready, 1, NULL) ? 0 : -1;
}

static int drain_queue(Job *j)
{
    if (!j->queue.worker) return 0;
    // An empty slot marks EOF after all queued audio and video.
    DWORD code;
    if (submit(j, NULL, NULL) < 0 || WaitForSingleObject(j->queue.worker, INFINITE) != WAIT_OBJECT_0)
        return -1;
    return GetExitCodeThread(j->queue.worker, &code) && code == 0 ? 0 : -1;
}

static void close_queue(Queue *q)
{
    if (q->worker) {
        SetEvent(q->stop);
        WaitForSingleObject(q->worker, INFINITE);
        CloseHandle(q->worker);
        for (int i = 0; i < QUEUE_SIZE; ++i) {
            ff.av_frame_free(&q->items[i].frame);
            ff.av_packet_free(&q->items[i].audio);
        }
    }
    if (q->stop) CloseHandle(q->stop);
    if (q->space) CloseHandle(q->space);
    if (q->ready) CloseHandle(q->ready);
}

static int decode(Job *j, AVPacket *p)
{
    if (ff.avcodec_send_packet(j->dec, p) < 0) return -1;
    int rc;
    while ((rc = ff.avcodec_receive_frame(j->dec, j->decoded)) >= 0) {
        AVFrame *f = j->decoded;
        if (f->format == j->hw_format) {
            if (ff.av_hwframe_transfer_data(j->software, f, 0) < 0 ||
                ff.av_frame_copy_props(j->software, f) < 0) return -1;
            f = j->software;
        }
        int64_t duration = f->duration;
        if (duration <= 0) {
            AVRational rate = ff.av_guess_frame_rate(j->in, j->video, f);
            duration = rate.num > 0 ? ff.av_rescale_q(1, av_inv_q(rate), j->input_time_base) : 1;
        }
        f->pts = f->best_effort_timestamp == AV_NOPTS_VALUE ? j->end_pts : f->best_effort_timestamp;
        j->end_pts = f->pts + duration;
        if (submit(j, f, NULL) < 0) return -1;
        ff.av_frame_unref(j->decoded);
        ff.av_frame_unref(j->software);
    }
    return rc == AVERROR_EOF || rc == AVERROR(EAGAIN) ? 0 : -1;
}

static int compress_video(Job *j, const char *input, const char *output, const AVOutputFormat *fmt, int hardware)
{
    AVDictionary *opts = NULL;
    ff.av_dict_set(&opts, "protocol_whitelist", "file", 0);
    int rc = ff.avformat_open_input(&j->in, input, NULL, &opts);
    ff.av_dict_free(&opts);
    if (rc < 0 || ff.avformat_find_stream_info(j->in, NULL) < 0 || open_decoder(j, hardware) < 0 || j->dec->height <= 0 || j->dec->width <= 0 || open_output(j, fmt, output) < 0) return -1;
    AVPacket *p = j->packet = ff.av_packet_alloc();
    j->encoded = ff.av_packet_alloc();
    j->decoded = ff.av_frame_alloc();
    j->software = ff.av_frame_alloc();
    j->filtered = ff.av_frame_alloc();
    if (!p || !j->encoded || !j->decoded || !j->software || !j->filtered) return -1;
    j->input_time_base = j->video->time_base;
    if (j->hw_format != AV_PIX_FMT_NONE && start_queue(j) < 0) return -1;
    while ((rc = ff.av_read_frame(j->in, p)) >= 0) {
        if (cancelled(j) || (p->flags & AV_PKT_FLAG_CORRUPT)) return -1;
        int i = p->stream_index;
        if (i == j->video->index) {
            if (decode(j, p) < 0) return -1;
        } else if ((unsigned)i < j->stream_count && j->audio[i]) {
            AVStream *dst = j->audio[i];
            ff.av_packet_rescale_ts(p, j->in->streams[i]->time_base, dst->time_base);
            p->stream_index = dst->index;
            if (submit(j, NULL, p) < 0) return -1;
        }
        ff.av_packet_unref(p);
    }
    if (rc != AVERROR_EOF || (j->in->pb && j->in->pb->error < 0) ||
        decode(j, NULL) < 0 || drain_queue(j) < 0 || filter(j, NULL) < 0 || encode(j, NULL) < 0 ||
        !j->frames || cancelled(j)) return -1;
    if (j->percent) InterlockedExchange(j->percent, FINISHING);
    if (ff.av_write_trailer(j->out) < 0 || j->out->pb->error < 0) return -1;
    return ff.avio_closep(&j->out->pb);
}

static void cleanup(Job *j)
{
    close_queue(&j->queue);
    ff.av_packet_free(&j->packet);
    ff.av_packet_free(&j->encoded);
    ff.av_frame_free(&j->decoded);
    ff.av_frame_free(&j->software);
    ff.av_frame_free(&j->filtered);
    ff.avfilter_graph_free(&j->graph);
    ff.avcodec_free_context(&j->dec);
    ff.avcodec_free_context(&j->enc);
    ff.av_free(j->audio);
    ff.avformat_close_input(&j->in);
    if (j->out) {
        ff.avio_closep(&j->out->pb);
        ff.avformat_free_context(j->out);
    }
}

static int utf8(const wchar_t *src, char *dst)
{
    return WideCharToMultiByte(CP_UTF8, 0, src, -1, dst, 32768, NULL, NULL);
}

int wmain(int argc, wchar_t **argv)
{
    if (argc < 8 || argc > 9 || !load_ffmpeg()) return 1;
    ff.av_log_set_level(AV_LOG_QUIET);
    int crf = _wtoi(argv[3]), height = _wtoi(argv[4]), fps = _wtoi(argv[5]);
    if (crf < 1 || crf > 51 || height < 0 || height > 2160 || fps < 0 || fps > 60) return 1;
    char input[32768], path[32768];
    wchar_t temp[32768];
    if (!utf8(argv[1], input) || !utf8(argv[2], path) || !_wcsicmp(argv[1], argv[2])) return 1;
    const AVOutputFormat *fmt = ff.av_guess_format(NULL, path, NULL);
    if (!fmt || (strcmp(fmt->name, "mov") && strcmp(fmt->name, "mp4") && strcmp(fmt->name, "matroska") && strcmp(fmt->name, "flv") && strcmp(fmt->name, "mpegts"))) return 1;
    if (swprintf(temp, 32768, L"%ls.%lu.tmp", argv[2], GetCurrentProcessId()) < 0 || !utf8(temp, path))
        return 1;
    HANDLE cancel = OpenEventW(SYNCHRONIZE, FALSE, argv[7]);
    if (!cancel)
        return 1;
    HANDLE file = CreateFileW(temp, GENERIC_WRITE, 0, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) {
        CloseHandle(cancel);
        return 1;
    }
    CloseHandle(file);
    HANDLE mapping = argc >= 9 ? OpenFileMappingW(FILE_MAP_WRITE, FALSE, argv[8]) : NULL;
    // Older Lua scripts allocate just one LONG for whole percentages.
    LONG *progress = mapping ? MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, 2 * sizeof(LONG)) : NULL;
    LONG *hundredths = progress ? progress + 1 : NULL;
    if (mapping && !progress) progress = MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, sizeof(LONG));
    if (mapping) CloseHandle(mapping);
    int ok = 0;
    for (int hw = !!_wtoi(argv[6]); hw >= 0; --hw) {
        if (WaitForSingleObject(cancel, 0) != WAIT_TIMEOUT) break;
        if (progress) InterlockedExchange(progress, STARTING);
        if (hundredths) InterlockedExchange(hundredths, STARTING);
        Job j = {.crf = crf, .height = height, .fps = fps, .cancel = cancel,
                 .percent = progress, .hundredths = hundredths, .last_progress = STARTING,
                 .first_pts = AV_NOPTS_VALUE, .hw_format = AV_PIX_FMT_NONE};
        int rc = compress_video(&j, input, path, fmt, hw);
        int retry = j.hw_format != AV_PIX_FMT_NONE && !cancelled(&j);
        cleanup(&j);
        if (rc >= 0 && !cancelled(&j)) {
            ok = MoveFileExW(temp, argv[2], MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
            break;
        }
        if (!retry)
            break;
    }
    if (!ok) DeleteFileW(temp);
    if (progress) UnmapViewOfFile(progress);
    CloseHandle(cancel);
    return ok ? 0 : 1;
}
