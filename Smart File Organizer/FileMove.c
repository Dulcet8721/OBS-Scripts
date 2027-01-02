// gcc -std=c11 -O2 -Wall -Wextra -Werror -shared -static-libgcc -s -o SFOHelper.dll FileMove.c ../SceneWatch.c
#include <windows.h>
#include <stdlib.h>
#include <wchar.h>

// A worker owns copies of its paths and a module reference. Never call Lua or
// libobs here. A blocked drive must not hold up video ticks or script unload.
typedef struct {
    volatile LONG refs, cancelled;
    HANDLE thread;
    HMODULE module;
    wchar_t *src, *dir, *dst, *media, *dest_media;
} Move;

enum { RETRY = 0, MOVED = 1, SKIP = 2, COLLISION = 3, ROLLBACK_FAILED = 4 };

static void release_move(Move *m)
{
    if (InterlockedDecrement(&m->refs)) return;
    free(m->src);
    free(m->dir);
    free(m->dst);
    free(m->media);
    free(m->dest_media);
    free(m);
}

static BOOL cancelled(Move *m)
{
    return InterlockedCompareExchange(&m->cancelled, 0, 0) != 0;
}

static BOOL unlocked(const wchar_t *path)
{
    HANDLE h = CreateFileW(path, GENERIC_READ, 0, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    CloseHandle(h);
    return TRUE;
}

static DWORD attempt(Move *m)
{
    if (cancelled(m) || !unlocked(m->src) || cancelled(m)) return RETRY;
    if (!m->dst) return MOVED;
    // The target is a single sanitized folder under the source directory.
    if (!CreateDirectoryW(m->dir, NULL) && GetLastError() != ERROR_ALREADY_EXISTS) return RETRY;
    if (cancelled(m)) return RETRY;
    if (m->media) {
        if (GetFileAttributesW(m->dst) != INVALID_FILE_ATTRIBUTES ||
            GetFileAttributesW(m->dest_media) != INVALID_FILE_ATTRIBUTES) return SKIP;
        if (!unlocked(m->media) || cancelled(m)) return RETRY;
        if (!MoveFileW(m->media, m->dest_media)) return RETRY;
        // Finish the pair or roll back even when unload races this operation.
        if (MoveFileW(m->src, m->dst)) return MOVED;
        return MoveFileW(m->dest_media, m->media) ? RETRY : ROLLBACK_FAILED;
    }
    if (MoveFileW(m->src, m->dst)) return MOVED;
    DWORD error = GetLastError();
    return error == ERROR_ALREADY_EXISTS || error == ERROR_FILE_EXISTS ? COLLISION : RETRY;
}

static DWORD WINAPI run_move(void *param)
{
    Move *m = param;
    HMODULE module = m->module;
    DWORD result = attempt(m);
    release_move(m);
    FreeLibraryAndExitThread(module, result);
}

__declspec(dllexport) Move *start_move(const wchar_t *src, const wchar_t *dir, const wchar_t *dst,
                                     const wchar_t *media, const wchar_t *dest_media)
{
    if (!src || (dst && !dir) || (media && (!dst || !dest_media))) return NULL;
    Move *m = calloc(1, sizeof(*m));
    if (!m) return NULL;
    m->refs = 1;
    m->src = _wcsdup(src);
    if (dst) {
        m->dir = _wcsdup(dir);
        m->dst = _wcsdup(dst);
    }
    if (media) {
        m->media = _wcsdup(media);
        m->dest_media = _wcsdup(dest_media);
    }
    if (!m->src || (dst && (!m->dir || !m->dst)) || (media && (!m->media || !m->dest_media)) ||
        !GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (LPCWSTR)run_move, &m->module)) {
        release_move(m);
        return NULL;
    }
    m->refs = 2;
    m->thread = CreateThread(NULL, 0, run_move, m, 0, NULL);
    if (!m->thread) {
        FreeLibrary(m->module);
        m->refs = 1;
        release_move(m);
        return NULL;
    }
    return m;
}

// -1 means pending. All other results consume the caller's reference.
__declspec(dllexport) int finish_move(Move *m, int cancel)
{
    DWORD result = RETRY;
    if (WaitForSingleObject(m->thread, 0) == WAIT_OBJECT_0) {
        GetExitCodeThread(m->thread, &result);
    } else {
        if (!cancel) return -1;
        InterlockedExchange(&m->cancelled, 1);
    }
    CloseHandle(m->thread);
    release_move(m);
    return (int)result;
}
