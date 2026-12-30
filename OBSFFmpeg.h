// MSYS2 UCRT64, GCC x64. Include from MediaInfo.c or VideoCompress.c with gcc -I "$HDR" -municode.

#pragma once
#include <windows.h>
#include <stdio.h>

static HMODULE obs_library(const wchar_t *name)
{
    wchar_t path[32768];
    DWORD n = GetCurrentDirectoryW(32768, path);
    if (!n || n >= 32768 || swprintf(path + n, 32768 - n, L"\\%ls", name) < 0) return NULL;
    return LoadLibraryExW(path, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
}

#define DECLARE_API(name) __typeof__(&name) name;
#define RESOLVE_API(name) do { \
    FARPROC address = GetProcAddress(module, #name); \
    if (!address) return 0; \
    memcpy(&ff.name, &address, sizeof(address)); \
} while (0);
#define LOAD_API(dll, symbols) do { \
    HMODULE module = obs_library(dll); \
    if (!module) return 0; \
    symbols(RESOLVE_API) \
} while (0)
