// MSYS2 UCRT64, GCC x64. Set HDR to the FFmpeg 8 include directory.
// gcc -I "$HDR" -O2 -Wall -Wextra -municode -static-libgcc -s -o MediaInfo.exe MediaInfo.c

#include <windows.h>
#include <libavformat/avformat.h>
#include <libavutil/dict.h>
#include "../OBSFFmpeg.h"

#define AVUTIL_API(X) \
    X(av_log_set_level) \
    X(av_dict_free) \
    X(av_dict_set)
#define AVFORMAT_API(X) \
    X(avformat_close_input) \
    X(avformat_find_stream_info) \
    X(avformat_open_input)

static struct {
    AVUTIL_API(DECLARE_API)
    AVFORMAT_API(DECLARE_API)
} ff;

static int load_ffmpeg(void)
{
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    LOAD_API(L"avutil-60.dll", AVUTIL_API);
    LOAD_API(L"avformat-62.dll", AVFORMAT_API);
    return 1;
}

int wmain(int argc, wchar_t **argv)
{
    char path[32768];
    if (argc != 2 || !load_ffmpeg() || !WideCharToMultiByte(CP_UTF8,0,argv[1],-1,path,sizeof(path),NULL,NULL))
        return 0;
    AVFormatContext *in = NULL;
    ff.av_log_set_level(AV_LOG_QUIET);
    AVDictionary *opts = NULL;
    ff.av_dict_set(&opts,"protocol_whitelist","file",0);
    ff.av_dict_set(&opts,"format_whitelist","mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,mpegts,flv,hls",0);
    int rc = ff.avformat_open_input(&in,path,NULL,&opts);
    ff.av_dict_free(&opts);
    if (rc < 0) return 0;
    if (in->duration <= 0) ff.avformat_find_stream_info(in,NULL);
    int64_t duration = in->duration;
    ff.avformat_close_input(&in);
    return duration > 0 && duration < 2000000000LL*1000 ? (int)(duration/1000) : 0;
}
