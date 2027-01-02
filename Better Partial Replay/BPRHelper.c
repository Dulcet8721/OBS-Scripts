// MSYS2 UCRT64, GCC x64
// gcc -std=c11 -O2 -Wall -Wextra -Werror -shared -static-libgcc -s -o BPRHelper.dll BPRHelper.c

#include "BPRHelperABI.h"
#include <process.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define API __declspec(dllexport)
#define QSIZE 65536u
#define JOBS 8
#define BATCH 4096u
#define HISTORY 128
#define VIDEO 1
#define SECOND 1000000LL

typedef struct {
    int bitrate, sampleRate, frameSize, priming, channels;
    char name[256], codec[16];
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
    char path[2048], options[2048], muxer[16], codec[16];
} BprRequest;

typedef struct {
    int slot, seconds, status;
    char path[2048];
} BprResult;

typedef struct Job {
    BprRequest req;
    BprResult result;
    Packet *packets;
    unsigned count, epoch;
    int64_t submitted, start, end;
} Job;

typedef struct {
    Packet *data;
    unsigned cap, head, count, keys;
    int64_t bytes, last_video, latest_sys;
} Ring;

typedef struct {
    int64_t start, end;
} Interval;

typedef struct {
    Job *items[JOBS];
    unsigned head, count;
} Queue;

typedef struct {
    Packet *input;
    atomic_uint head, tail, dropped;
    atomic_bool stop, drained, cancel;
    atomic_uint progress;
    CONDITION_VARIABLE native_done;
    HANDLE ingest, writer, input_event, write_event;
    int64_t max_time, max_size;
    Ring ring;
    CRITICAL_SECTION lock;
    Queue requests, writes, results;
    unsigned epoch, jobs, saved;
    Interval history[HISTORY];
    _Atomic int64_t last_video_sys;
    int64_t native_pending;
    ULONGLONG native_deadline;
} Engine;

static INIT_ONCE init_once = INIT_ONCE_STATIC_INIT;
static const char *init_error;
static BOOL CALLBACK initialize(PINIT_ONCE once, PVOID param, PVOID *ctx)
{
    (void)once; (void)param; (void)ctx;
    init_error = resolve_libraries();
    return TRUE;
}

API const char *bpr_init(size_t request, size_t result, size_t audio)
{
    if (request != sizeof(BprRequest) || result != sizeof(BprResult) || audio != sizeof(BprAudio))
        return "DLL/Lua ABI mismatch";
    InitOnceExecuteOnce(&init_once, initialize, NULL, NULL);
    return init_error;
}

static int64_t now(void) { return os_gettime_ns() / 1000; }
static bool key(Packet *p) { return p->type == VIDEO && p->keyframe; }
static Packet *at(Ring *r, unsigned i) { return &r->data[(r->head+i) % r->cap]; }

static void push(Queue *q, Job *j)
{
    q->items[(q->head + q->count++) % JOBS] = j;
}

static Job *pop(Queue *q)
{
    if (!q->count) return NULL;
    Job *j = q->items[q->head];
    q->head = (q->head+1) % JOBS;
    --q->count;
    return j;
}

static void receive(void *out, Packet *p, void *time, void *data)
{
    (void)out; (void)time;
    Engine *e = data;
    if (!p || !p->data || !p->size) return;
    if (p->type == VIDEO) atomic_store_explicit(&e->last_video_sys, p->sys_dts_usec, memory_order_relaxed);
    unsigned t = e->tail, depth = t - e->head;
    if (depth >= QSIZE) { ++e->dropped; return; }
    obs_encoder_packet_ref(&e->input[t % QSIZE], p);
    e->tail = t+1;
    SetEvent(e->input_event);
}

API void *bpr_callback(void) { return (void *)receive; }

static void discard_front(Ring *r)
{
    Packet *p = at(r, 0);
    r->keys -= key(p);
    r->bytes -= p->size;
    obs_encoder_packet_release(p);
    r->head = (r->head+1) % r->cap;
    --r->count;
}

static void reset_ring(Engine *e)
{
    Ring *r = &e->ring;
    while (r->count) discard_front(r);
    r->latest_sys = 0;
    EnterCriticalSection(&e->lock);
    ++e->epoch;
    e->saved = 0;
    e->native_pending = 0;
    WakeAllConditionVariable(&e->native_done);
    LeaveCriticalSection(&e->lock);
}

static bool grow(Ring *r)
{
    unsigned cap = r->cap ? r->cap*2 : 4096;
    if (cap > 4194304) return false;
    Packet *buf = malloc(cap * sizeof(Packet));
    if (!buf) return false;
    for (unsigned i=0; i<r->count; i++) buf[i] = *at(r, i);
    free(r->data);
    r->data = buf;
    r->head = 0;
    r->cap = cap;
    return true;
}

static void consume(Engine *e, Packet *p)
{
    Ring *r = &e->ring;
    if (p->type == VIDEO && r->count && p->dts_usec < r->last_video)
        reset_ring(e);
    if (!r->count && !key(p)) { obs_encoder_packet_release(p); return; }
    while (r->keys > 2 &&
          ((e->max_time && p->dts_usec - at(r,0)->dts_usec > e->max_time) ||
           (e->max_size && r->bytes + (int64_t)p->size > e->max_size))) {
        do { discard_front(r); } while (!key(at(r,0)));
    }
    if (r->count == r->cap && !grow(r)) {
        reset_ring(e);
        obs_encoder_packet_release(p);
        return;
    }
    *at(r, r->count) = *p;
    ++r->count;
    r->keys += key(p);
    r->bytes += p->size;
    if (p->type == VIDEO) r->last_video = p->dts_usec;
    r->latest_sys = p->sys_dts_usec;
}

static void snapshot(Engine *e, Job *j)
{
    Ring *r = &e->ring;
    unsigned end = r->count;
    while (end > 1 && at(r,end-2)->sys_dts_usec >= j->req.press) --end;
    unsigned v = end;
    while (v && at(r,v-1)->type != VIDEO) --v;
    if (!v) { j->result.status = -1; return; }
    Packet *last = at(r,v-1);
    j->end = last->sys_dts_usec;
    j->start = j->req.seconds ? j->end - j->req.seconds*SECOND : at(r,0)->sys_dts_usec;
    unsigned first = v-1;
    while (first && (!key(at(r,first)) || at(r,first)->sys_dts_usec > j->start)) --first;
    j->packets = malloc((end-first)*sizeof(Packet));
    if (!j->packets) { j->result.status = -1; return; }
    for (unsigned i=first; i<end; ++i)
        obs_encoder_packet_ref(&j->packets[j->count++], at(r,i));
}

static void dispatch(Engine *e, bool stopping)
{
    for (;;) {
        EnterCriticalSection(&e->lock);
        Queue *q = &e->requests;
        Job *j = q->count ? q->items[q->head] : NULL;
        bool expired = j && now()-j->submitted > 15000000;
        if (j && (stopping || expired || e->ring.latest_sys >= j->req.press)) {
            pop(q);
            j->epoch = e->epoch;
        } else j = NULL;
        LeaveCriticalSection(&e->lock);
        if (!j) return;
        if (e->ring.latest_sys >= j->req.press || stopping) snapshot(e,j);
        else j->result.status = -1;
        EnterCriticalSection(&e->lock);
        push(&e->writes,j);
        LeaveCriticalSection(&e->lock);
        SetEvent(e->write_event);
    }
}

static unsigned __stdcall ingest_main(void *arg)
{
    Engine *e = arg;
    unsigned seen = 0;
    for (;;) {
        unsigned h = e->head, t = e->tail;
        if (h == t) {
            if (e->stop && h == e->tail) break;
            dispatch(e,false);
            WaitForSingleObject(e->input_event, 250);
            continue;
        }
        unsigned lost = e->dropped;
        if (lost != seen) {
            seen = lost;
            reset_ring(e);
            while (h != t) obs_encoder_packet_release(&e->input[h++ % QSIZE]);
            e->head = h;
        }
        for (unsigned n=0; h != t && n<BATCH; ++n) {
            consume(e, &e->input[h++ % QSIZE]);
            e->head = h;
            dispatch(e,false);
        }
    }
    dispatch(e,true);
    e->drained = true;
    SetEvent(e->write_event);
    while (e->ring.count) discard_front(&e->ring);
    free(e->ring.data);
    return 0;
}

static void remember(Engine *e, int64_t start, int64_t end)
{
    unsigned n = 0;
    for (unsigned i=0; i<e->saved; i++) {
        Interval a = e->history[i];
        if (a.end < start || a.start > end) e->history[n++] = a;
        else {
            if (a.start < start) start = a.start;
            if (a.end > end) end = a.end;
        }
    }
    if (n == HISTORY) {
        --n;
        memmove(e->history,e->history+1,n*sizeof(Interval));
    }
    e->history[n++] = (Interval){start,end};
    e->saved = n;
}

static void native_saving(void *data, void *params)
{
    (void)params;
    Engine *e = data;
    EnterCriticalSection(&e->lock);
    e->native_pending = atomic_load_explicit(&e->last_video_sys, memory_order_relaxed);
    e->native_deadline = GetTickCount64() + 5000;
    WakeAllConditionVariable(&e->native_done);
    LeaveCriticalSection(&e->lock);
}

static void native_saved(void *data, void *params)
{
    (void)params;
    Engine *e = data;
    EnterCriticalSection(&e->lock);
    if (e->native_pending) {
        remember(e,e->native_pending - e->max_time,e->native_pending);
        e->native_pending = 0;
        WakeAllConditionVariable(&e->native_done);
    }
    LeaveCriticalSection(&e->lock);
}

API void bpr_watch(Engine *e, void *handler, int enable)
{
    if (!handler) return;
    void (*watch)(void *, const char *, SignalCallback, void *) = enable ? signal_handler_connect : signal_handler_disconnect;
    watch(handler, "saving", native_saving, e);
    watch(handler, "saved", native_saved, e);
}

static unsigned select_start(Engine *e, Job *j)
{
    unsigned first = 0;
    if (j->req.protect) {
        // snapshot() already rounded the requested start down to a keyframe.
        int64_t start = j->packets[0].sys_dts_usec;
        int64_t boundary = INT64_MIN;
        EnterCriticalSection(&e->lock);
        // OBS only signals "saved" on success. Never commit an unconfirmed cut.
        while (j->epoch == e->epoch && e->native_pending && e->native_pending >= start &&
               e->native_pending - e->max_time <= j->end && !e->stop) {
            ULONGLONG tick = GetTickCount64();
            if (tick >= e->native_deadline) break;
            // Keep the timestamp for a late success, but don't wait again after expiry.
            if (!SleepConditionVariableCS(&e->native_done, &e->lock, (DWORD)(e->native_deadline - tick))) break;
        }
        if (j->epoch == e->epoch) {
            for (unsigned i = 0; i < e->saved; ++i) {
                Interval a = e->history[i];
                if (a.start <= j->end && a.end >= start && a.end > boundary)
                    boundary = a.end;
            }
        }
        LeaveCriticalSection(&e->lock);
        if (boundary >= j->end - 1) {
            j->result.status = 2;
            return 0;
        }
        // Keep the entire junction, even if the previous GOP partially repeats.
        if (boundary > start) {
            first = j->count - 1;
            while (first && (!key(&j->packets[first]) ||
                   j->packets[first].sys_dts_usec > boundary)) --first;
        }
    }
    j->start = j->packets[first].sys_dts_usec;
    return first;
}

static int reserve(const char *path)
{
    WCHAR w[2048];
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,path,-1,w,2048)) return -1;
    HANDLE h = CreateFileW(w,GENERIC_WRITE,FILE_SHARE_READ,NULL,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,NULL);
    if (h == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_FILE_EXISTS ? 0 : -1;
    CloseHandle(h);
    return 1;
}

static bool reserve_output(Job *j, char *media)
{
    char *path = j->result.path;
    const char *src = j->req.path, *ext = strrchr(src,'.');
    if (!ext) return false;
    const char *slash = strrchr(src,'/');
    if (slash && slash > src) {
        char dir[2048];
        snprintf(dir,sizeof(dir),"%.*s",(int)(slash-src),src);
        if (!os_file_exists(dir)) os_mkdirs(dir);
    }
    bool hls = !strcmp(j->req.muxer,"hls");
    for (int n=1; n<=10000; ++n) {
        int len = n == 1 ? snprintf(path,2048,"%s",src) :
            snprintf(path,2048,"%.*s_%d%s",(int)(ext-src),src,n,ext);
        if (len <= 0 || len >= 2040) return false;
        int ret = reserve(path);
        if (ret < 0) return false;
        if (!ret) continue;
        if (!hls) return true;
        char tmp[2052];
        snprintf(tmp,sizeof(tmp),"%s.tmp",path);
        snprintf(media,2048,"%.*s.ts",(int)(strrchr(path,'.')-path),path);
        ret = os_file_exists(tmp) ? 0 : reserve(media);
        if (ret > 0) return true;
        os_unlink(path);
        if (ret < 0) return false;
    }
    return false;
}

typedef struct {
    uint8_t *data;
    size_t size;
    int type;
} PacketSideData;

typedef struct {
    AVRational rgb[3][2], white[2], minimum, maximum;
    int has_primaries, has_luminance;
} MasteringDisplay;

static bool set_hdr(AVCodecParameters *p, int peak)
{
    enum {MASTERING_DISPLAY = 20, CONTENT_LIGHT = 22};
    PacketSideData *side = av_packet_side_data_new(&p->coded_side_data,
        &p->nb_coded_side_data, CONTENT_LIGHT, 2*sizeof(uint32_t), 0);
    if (!side) return false;
    uint32_t *light = (uint32_t *)side->data;
    light[0] = light[1] = peak;
    side = av_packet_side_data_new(&p->coded_side_data,
        &p->nb_coded_side_data, MASTERING_DISPLAY, sizeof(MasteringDisplay), 0);
    if (!side) return false;
    MasteringDisplay display = {
        .rgb = {{{17,25},{8,25}},{{53,200},{69,100}},{{3,20},{3,50}}},
        .white = {{3127,10000},{329,1000}},
        .minimum = {0,1}, .maximum = {peak,1},
        .has_primaries = 1, .has_luminance = 1
    };
    memcpy(side->data,&display,sizeof(display));
    return true;
}

static bool add_stream(AVFormatContext *ctx, BprRequest *q, int i, AVRational *tb)
{
    const AVCodecDescriptor *codec = avcodec_descriptor_get_by_name(i ? q->audio[i-1].codec : q->codec);
    AVStream *s = avformat_new_stream(ctx,NULL);
    if (!codec || !s || !s->codecpar) return false;
    AVCodecParameters *p = s->codecpar;
    p->codec_type = i ? 1 : 0;
    p->codec_id = codec->id;
    if (q->size[i]) {
        p->extradata = av_mallocz(q->size[i]+64);
        if (!p->extradata) return false;
        memcpy(p->extradata,q->extra[i],q->size[i]);
        p->extradata_size = q->size[i];
    }
    if (!i) {
        if (!strcmp(q->muxer,"mp4") || !strcmp(q->muxer,"mov")) p->codec_tag = q->codecTag;
        p->width = q->width;
        p->height = q->height;
        p->bit_rate = q->bitrate*1000LL;
        p->color_primaries = q->primaries;
        p->color_trc = q->transfer;
        p->color_space = q->colorspace;
        p->color_range = q->range;
        p->chroma_location = q->chromaLocation;
        if (q->peak > 0 && !set_hdr(p,q->peak)) return false;
        s->time_base = (AVRational){q->fpsDen,q->fpsNum};
        s->avg_frame_rate = (AVRational){q->fpsNum,q->fpsDen};
    } else {
        BprAudio *a = &q->audio[i-1];
        if (a->sampleRate <= 0 || a->channels <= 0) return false;
        if (*a->name) av_dict_set(&s->metadata,"title",a->name,0);
        s->time_base = (AVRational){1,a->sampleRate};
        p->bit_rate = a->bitrate*1000LL;
        p->sample_rate = a->sampleRate;
        p->frame_size = a->frameSize;
        p->initial_padding = a->priming;
        if (!strcmp(a->codec, "flac")) {
            p->bits_per_raw_sample = 16;
        } else if (!strcmp(a->codec, "alac")) {
            p->bits_per_raw_sample = 24;
        } else if (!strncmp(a->codec, "pcm_", 4)) {
            int bits = !strcmp(a->codec, "pcm_s16le") ? 16 : !strcmp(a->codec, "pcm_s24le") ? 24 : 32;
            p->bits_per_coded_sample = bits;
            p->bits_per_raw_sample = bits;
            p->block_align = a->channels * (bits / 8);
            p->bit_rate = (int64_t)a->sampleRate * p->block_align * 8;
        }
        if (a->channels == 5) av_channel_layout_from_mask(&p->ch_layout,0x10F);
        else av_channel_layout_default(&p->ch_layout,a->channels);
    }
    *tb = s->time_base;
    return true;
}

static int write_packets(Engine *e, AVFormatContext *ctx, Job *j, unsigned first, AVRational *tb)
{
    AVPacket *pkt = av_packet_alloc();
    if (!pkt) return -12;
    Packet *v = j->packets+first;
    int64_t presentation = v->dts_usec + av_rescale(v->pts-v->dts,SECOND,j->req.fpsNum);
    int64_t offset[7] = {v->pts};
    bool started[7] = {true};
    int ret = 0;
    for (unsigned k=first; k<j->count; k++) {
        if (e->cancel) { ret = -1; break; }
        Packet *p = j->packets+k;
        int i = 0;
        if (p->type != VIDEO) {
            if (p->track_idx >= (size_t)j->req.audio_count || p->dts_usec < v->dts_usec) continue;
            i = (int)p->track_idx+1;
            if (!started[i]) {
                offset[i] = p->dts - av_rescale(p->dts_usec-presentation,tb[i].den,SECOND);
                started[i] = true;
            }
        }
        AVRational out = ctx->streams[i]->time_base;
        int units = i ? j->req.audio[i-1].frameSize : 1;
        pkt->stream_index = i;
        pkt->data = p->data;
        pkt->size = (int)p->size;
        pkt->flags = p->keyframe ? 1 : 0;
        pkt->duration = av_rescale_q_rnd(units,tb[i],out,8197);
        pkt->pts = av_rescale_q_rnd((p->pts-offset[i])/tb[i].num,tb[i],out,8197);
        pkt->dts = av_rescale_q_rnd((p->dts-offset[i])/tb[i].num,tb[i],out,8197);
        ret = av_interleaved_write_frame(ctx,pkt);
        if (ret < 0) break;
        if (!(k % 64)) ++e->progress;
        if ((k-first+1)%BATCH == 0 && k+1 < j->count) SwitchToThread();
    }
    av_packet_free(&pkt);
    return ret;
}

static void write_clip(Engine *e, Job *j, unsigned first)
{
    BprRequest *q = &j->req;
    BprResult *r = &j->result;
    char media[2048] = {0};
    AVFormatContext *ctx = NULL;
    AVDictionary *opts = NULL;
    AVRational tb[7];
    int ret = 0;
    if (!reserve_output(j,media)) { j->result.status = -1; return; }
#define CHECK(call) do { ret = (call); if (ret < 0) goto cleanup; } while (0)
    CHECK(avformat_alloc_output_context2(&ctx,NULL,q->muxer,r->path));
    for (int i=0; i<=q->audio_count; ++i) {
        if (!add_stream(ctx,q,i,&tb[i])) { j->result.status = -1; goto cleanup; }
    }
    if (*media) {
        CHECK(av_dict_set(&opts,"hls_flags","single_file",0));
        CHECK(av_dict_set(&opts,"hls_playlist_type","vod",0));
        CHECK(av_dict_set(&opts,"hls_segment_filename",media,0));
    } else {
        CHECK(avio_open(&ctx->pb,r->path,2));
        if (*q->options) CHECK(av_dict_parse_string(&opts,q->options,"="," ",0));
    }
    CHECK(avformat_write_header(ctx,&opts));
    CHECK(write_packets(e,ctx,j,first,tb));
    CHECK(av_write_trailer(ctx));
cleanup:
    av_dict_free(&opts);
    if (ctx && ctx->pb && !*media) {
        int rc = avio_closep(&ctx->pb);
        if (ret >= 0 && rc < 0) ret = rc;
    }
    if (ctx) avformat_free_context(ctx);
    if (ret < 0 || r->status < 0 || !os_file_exists(r->path) || (*media && !os_file_exists(media))) {
        r->status = -1;
        os_unlink(r->path);
        if (*media) os_unlink(media);
    } else {
        r->status = 1;
    }
#undef CHECK
}

static unsigned __stdcall writer_main(void *arg)
{
    Engine *e = arg;
    SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_BELOW_NORMAL);
    for (;;) {
        EnterCriticalSection(&e->lock);
        Job *j = pop(&e->writes);
        bool done = e->drained;
        LeaveCriticalSection(&e->lock);
        if (!j) {
            if (done) return 0;
            WaitForSingleObject(e->write_event,INFINITE);
            continue;
        }
        BprResult *r = &j->result;
        if (e->cancel) r->status = -2;
        if (!r->status) {
            unsigned first = select_start(e,j);
            if (!r->status) write_clip(e,j,first);
            ++e->progress;
        }
        for (unsigned i=0; i<j->count; i++) obs_encoder_packet_release(j->packets+i);
        free(j->packets);
        EnterCriticalSection(&e->lock);
        if (r->status == 1 && j->epoch == e->epoch) remember(e,j->start,j->end);
        push(&e->results,j);
        LeaveCriticalSection(&e->lock);
    }
}

API int bpr_request(Engine *e, const BprRequest *q)
{
    if (e->stop || q->audio_count < 0 || q->audio_count > 6 ||
        q->fpsNum <= 0 || q->fpsDen <= 0 || !*q->path) return -1;
    size_t size = sizeof(Job);
    for (int i=0; i<=q->audio_count; ++i) {
        if (q->size[i] > 16777216 || (q->size[i] && !q->extra[i])) return -1;
        size += q->size[i];
    }
    Job *j = calloc(1,size);
    if (!j) return -2;
    j->submitted = now();
    j->req = *q;
    j->result.slot = q->slot;
    j->result.seconds = q->seconds;
    uint8_t *p = (uint8_t *)(j+1);
    for (int i=0; i<=q->audio_count; ++i) {
        if (q->size[i]) memcpy(p,q->extra[i],q->size[i]);
        j->req.extra[i] = p;
        p += q->size[i];
    }
    EnterCriticalSection(&e->lock);
    if (e->jobs == JOBS) {
        LeaveCriticalSection(&e->lock);
        free(j);
        return 0;
    }
    ++e->jobs;
    push(&e->requests,j);
    LeaveCriticalSection(&e->lock);
    SetEvent(e->input_event);
    return 1;
}

API int bpr_poll(Engine *e, BprResult *out)
{
    if (!TryEnterCriticalSection(&e->lock)) return 0;
    Job *j = pop(&e->results);
    if (j) --e->jobs;
    LeaveCriticalSection(&e->lock);
    if (!j) return 0;
    *out = j->result;
    free(j);
    return 1;
}

API void bpr_stop(Engine *e)
{
    EnterCriticalSection(&e->lock);
    e->stop = true;
    WakeAllConditionVariable(&e->native_done);
    LeaveCriticalSection(&e->lock);
    SetEvent(e->input_event);
}

API int bpr_finished(Engine *e, int wait)
{
    HANDLE handles[] = {e->ingest,e->writer};
    // Never unmap this DLL under a live worker. Only cancel a stalled writer
    // during unload, not a long export that is still making progress.
    for (;;) {
        unsigned before = e->progress;
        DWORD rc = WaitForMultipleObjects(2,handles,TRUE,wait ? (e->cancel ? 250 : 15000) : 0);
        if (rc != WAIT_TIMEOUT || !wait) return rc == WAIT_OBJECT_0;
        if (before == e->progress) {
            e->cancel = true;
            CancelSynchronousIo(e->writer);
        }
    }
}

static void cleanup(Engine *e)
{
    if (e->ingest) CloseHandle(e->ingest);
    if (e->writer) CloseHandle(e->writer);
    if (e->write_event) CloseHandle(e->write_event);
    if (e->input_event) CloseHandle(e->input_event);
    DeleteCriticalSection(&e->lock);
    free(e->input);
    free(e);
}

API void bpr_destroy(Engine *e)
{
    if (!bpr_finished(e,0)) return;
    while (e->results.count) free(pop(&e->results));
    cleanup(e);
}

API Engine *bpr_create(int64_t max_time, int64_t max_size)
{
    Engine *e = calloc(1,sizeof(Engine));
    if (!e) return NULL;
    InitializeCriticalSection(&e->lock);
    InitializeConditionVariable(&e->native_done);
    e->max_time = max_time > 0 ? max_time : 0;
    e->max_size = max_size > 0 ? max_size : 0;
    e->input = malloc(QSIZE*sizeof(Packet));
    e->input_event = CreateEventW(NULL,FALSE,FALSE,NULL);
    e->write_event = CreateEventW(NULL,FALSE,FALSE,NULL);
    if (!e->input || !e->input_event || !e->write_event) goto fail;
    e->writer = (HANDLE)_beginthreadex(NULL,0,writer_main,e,0,NULL);
    if (!e->writer) goto fail;
    e->ingest = (HANDLE)_beginthreadex(NULL,0,ingest_main,e,0,NULL);
    if (!e->ingest) {
        e->drained = true;
        SetEvent(e->write_event);
        WaitForSingleObject(e->writer,INFINITE);
        goto fail;
    }
    return e;
fail:
    cleanup(e);
    return NULL;
}
