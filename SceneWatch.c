// Build for Source Switcher. Smart File Organizer also links this file into SFOHelper.dll.
// gcc -std=c11 -O2 -Wall -Wextra -Werror -shared -static-libgcc -s -o SceneWatch.dll SceneWatch.c
#include <windows.h>
#include <stdlib.h>

typedef void (*Callback)(void *, void *);
typedef void (*Subscribe)(void *, const char *, Callback, void *);
typedef struct {
    void *source, *handler;
    void (*release)(void *);
    Subscribe disconnect;
    volatile LONG dirty;
} Watch;

// item_remove runs under the scene lock. Never call Lua or another OBS API here.
static void changed(void *param, void *cd)
{
    (void)cd;
    InterlockedExchange(&((Watch *)param)->dirty, 1);
}

__declspec(dllexport) Watch *watch_scene(const char *uuid)
{
    HMODULE obs = GetModuleHandleW(L"obs.dll");
    if (!obs || !uuid || !*uuid) return NULL;
    void *(*lookup)(const char *) = (void *)GetProcAddress(obs, "obs_get_source_by_uuid");
    void *(*handler)(void *) = (void *)GetProcAddress(obs, "obs_source_get_signal_handler");
    void (*release)(void *) = (void *)GetProcAddress(obs, "obs_source_release");
    Subscribe connect_fn = (void *)GetProcAddress(obs, "signal_handler_connect");
    Subscribe disconnect_fn = (void *)GetProcAddress(obs, "signal_handler_disconnect");
    if (!lookup || !handler || !release || !connect_fn || !disconnect_fn) return NULL;
    Watch *w = calloc(1, sizeof(*w));
    if (!w) return NULL;
    w->source = lookup(uuid);
    if (!w->source || !(w->handler = handler(w->source))) {
        if (w->source) release(w->source);
        free(w);
        return NULL;
    }
    w->release = release;
    w->disconnect = disconnect_fn;
    connect_fn(w->handler, "item_add", changed, w);
    connect_fn(w->handler, "item_remove", changed, w);
    return w;
}

__declspec(dllexport) int scene_changed(Watch *w)
{
    return w && InterlockedExchange(&w->dirty, 0);
}

__declspec(dllexport) void unwatch_scene(Watch *w)
{
    if (!w) return;
    w->disconnect(w->handler, "item_add", changed, w);
    w->disconnect(w->handler, "item_remove", changed, w);
    w->release(w->source);
    free(w);
}
