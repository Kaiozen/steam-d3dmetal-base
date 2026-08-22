#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define PMON_MAGIC   0x504D4F4Eu
#define PMON_VERSION 4u

static const WCHAR kSteamExe[] =
    L"C:\\Program Files (x86)\\Steam\\steam.exe";

static const WCHAR kSteamDir[] =
    L"C:\\Program Files (x86)\\Steam";

static const WCHAR kCompatDir[] =
    L"C:\\Program Files (x86)\\Steam\\PerfMonCompat";

static const WCHAR kHelperDos[] =
    L"C:\\Program Files (x86)\\Steam\\PerfMonCompat\\telemetry-helper-portable";

static const WCHAR kTelemetryDos[] =
    L"C:\\Program Files (x86)\\Steam\\PerfMonCompat\\telemetry.bin";

static const WCHAR kErrorLogDos[] =
    L"C:\\Program Files (x86)\\Steam\\PerfMonCompat\\portable-launcher-error.txt";

static const WCHAR kWindowFixExe[] =
    L"C:\\windows\\UniversalGameWindowFix.exe";

static const WCHAR kWindowsDir[] =
    L"C:\\windows";

typedef char * (CDECL *PFN_WINE_GET_UNIX_FILE_NAME)(LPCWSTR);
typedef LONG (WINAPI *PFN_WINE_UNIX_SPAWNVP)(char * const argv[], int wait);

static void write_error(const char *where, DWORD code)
{
    FILE *f = _wfopen(kErrorLogDos, L"w");
    if (!f) return;

    fprintf(f, "Steam D3DMetal Portable Launcher R1\n");
    fprintf(f, "stage=%s\n", where ? where : "unknown");
    fprintf(f, "code=0x%08lX\n", (unsigned long)code);
    fclose(f);
}

static void show_error(const WCHAR *message)
{
    MessageBoxW(
        NULL,
        message,
        L"Steam D3DMetal PerfMon",
        MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}

static int telemetry_is_fresh(DWORD max_age_ms)
{
    HANDLE h = CreateFileW(
        kTelemetryDos,
        GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        NULL);

    if (h == INVALID_HANDLE_VALUE)
        return 0;

    uint32_t header[2] = {0, 0};
    DWORD got = 0;
    BOOL ok = ReadFile(h, header, sizeof(header), &got, NULL);

    FILETIME write_time = {0};
    BOOL got_time = GetFileTime(h, NULL, NULL, &write_time);
    CloseHandle(h);

    if (!ok || got != sizeof(header) ||
        header[0] != PMON_MAGIC ||
        header[1] != PMON_VERSION ||
        !got_time) {
        return 0;
    }

    FILETIME now_ft;
    GetSystemTimeAsFileTime(&now_ft);

    ULARGE_INTEGER now, then;
    now.LowPart = now_ft.dwLowDateTime;
    now.HighPart = now_ft.dwHighDateTime;
    then.LowPart = write_time.dwLowDateTime;
    then.HighPart = write_time.dwHighDateTime;

    if (now.QuadPart < then.QuadPart)
        return 1;

    ULONGLONG age_100ns = now.QuadPart - then.QuadPart;
    ULONGLONG max_age_100ns =
        (ULONGLONG)max_age_ms * 10000ULL;

    return age_100ns <= max_age_100ns;
}

static char *join_unix_path(const char *dir, const char *leaf)
{
    size_t a = strlen(dir);
    size_t b = strlen(leaf);
    int slash = (a > 0 && dir[a - 1] != '/');

    char *out = HeapAlloc(
        GetProcessHeap(),
        0,
        a + (slash ? 1 : 0) + b + 1);

    if (!out)
        return NULL;

    memcpy(out, dir, a);

    size_t pos = a;
    if (slash)
        out[pos++] = '/';

    memcpy(out + pos, leaf, b);
    out[pos + b] = 0;
    return out;
}

static int ensure_helper_running(void)
{
    /*
      A live helper updates telemetry every 500 ms.
      If the snapshot is <= 1500 ms old, do nothing.
    */
    if (telemetry_is_fresh(1500))
        return 1;

    HMODULE kernel32 = GetModuleHandleA("KERNEL32");
    HMODULE ntdll = GetModuleHandleA("ntdll.dll");

    if (!kernel32 || !ntdll) {
        write_error("GetModuleHandle", GetLastError());
        return 0;
    }

    PFN_WINE_GET_UNIX_FILE_NAME wine_get_unix_file_name =
        (PFN_WINE_GET_UNIX_FILE_NAME)
        GetProcAddress(kernel32, "wine_get_unix_file_name");

    PFN_WINE_UNIX_SPAWNVP wine_unix_spawnvp =
        (PFN_WINE_UNIX_SPAWNVP)
        GetProcAddress(ntdll, "__wine_unix_spawnvp");

    if (!wine_get_unix_file_name || !wine_unix_spawnvp) {
        write_error("Wine private export lookup", GetLastError());
        return 0;
    }

    /*
      Resolve C: through the CURRENT bottle. There is no bottle name,
      Unix prefix path, username, or CrossOver path compiled into this EXE.
    */
    char *helper_unix =
        wine_get_unix_file_name(kHelperDos);

    char *compat_unix =
        wine_get_unix_file_name(kCompatDir);

    if (!helper_unix || !compat_unix) {
        if (helper_unix)
            HeapFree(GetProcessHeap(), 0, helper_unix);
        if (compat_unix)
            HeapFree(GetProcessHeap(), 0, compat_unix);

        write_error("wine_get_unix_file_name", GetLastError());
        return 0;
    }

    char *telemetry_unix =
        join_unix_path(compat_unix, "telemetry.bin");

    if (!telemetry_unix) {
        HeapFree(GetProcessHeap(), 0, helper_unix);
        HeapFree(GetProcessHeap(), 0, compat_unix);

        write_error("join_unix_path", ERROR_NOT_ENOUGH_MEMORY);
        return 0;
    }

    /*
      Wine itself exposes __wine_unix_spawnvp specifically for launching
      a Unix-side process from a Windows/Wine process.

      wait=FALSE detaches through Wine's double-fork path, so the helper is
      independent of this tiny bootstrap EXE.
    */
    char *argv[3];
    argv[0] = helper_unix;
    argv[1] = telemetry_unix;
    argv[2] = NULL;

    LONG status = wine_unix_spawnvp(argv, FALSE);

    HeapFree(GetProcessHeap(), 0, telemetry_unix);
    HeapFree(GetProcessHeap(), 0, compat_unix);
    HeapFree(GetProcessHeap(), 0, helper_unix);

    if (status != 0) {
        write_error("__wine_unix_spawnvp", (DWORD)status);
        return 0;
    }

    /*
      Wait briefly for a CURRENT snapshot before starting Steam. This avoids
      gameoverlayui64.exe seeing an old copied telemetry.bin after a bottle
      duplication.
    */
    for (int i = 0; i < 50; ++i) {
        Sleep(100);

        if (telemetry_is_fresh(1000))
            return 1;
    }

    write_error("telemetry startup timeout", WAIT_TIMEOUT);
    return 0;
}

static int launch_window_fix(void)
{
    DWORD attrs = GetFileAttributesW(kWindowFixExe);
    if (attrs == INVALID_FILE_ATTRIBUTES ||
        (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
        write_error("UniversalGameWindowFix.exe missing", ERROR_FILE_NOT_FOUND);
        return 0;
    }

    WCHAR cmdline[512];
    _snwprintf(
        cmdline,
        sizeof(cmdline) / sizeof(cmdline[0]) - 1,
        L"\"%ls\"",
        kWindowFixExe);
    cmdline[sizeof(cmdline) / sizeof(cmdline[0]) - 1] = 0;

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;

    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);

    BOOL ok = CreateProcessW(
        kWindowFixExe,
        cmdline,
        NULL,
        NULL,
        FALSE,
        CREATE_NO_WINDOW,
        NULL,
        kWindowsDir,
        &si,
        &pi);

    if (!ok) {
        write_error("CreateProcessW UniversalGameWindowFix.exe", GetLastError());
        return 0;
    }

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 1;
}

static int launch_steam(void)
{
    WCHAR cmdline[1024];

    _snwprintf(
        cmdline,
        sizeof(cmdline) / sizeof(cmdline[0]) - 1,
        L"\"%ls\" -no-dwrite",
        kSteamExe);

    cmdline[
        sizeof(cmdline) / sizeof(cmdline[0]) - 1
    ] = 0;

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;

    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);

    BOOL ok = CreateProcessW(
        kSteamExe,
        cmdline,
        NULL,
        NULL,
        FALSE,
        0,
        NULL,
        kSteamDir,
        &si,
        &pi);

    if (!ok) {
        write_error("CreateProcessW steam.exe", GetLastError());
        return 0;
    }

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 1;
}

int WINAPI wWinMain(
    HINSTANCE instance,
    HINSTANCE prev,
    PWSTR cmdline,
    int show)
{
    (void)instance;
    (void)prev;
    (void)cmdline;
    (void)show;

    /*
      Serialize two accidental double-clicks. The second launcher waits for
      the first to publish telemetry, then sees the snapshot as fresh.
    */
    HANDLE mutex = CreateMutexW(
        NULL,
        TRUE,
        L"Local\\SteamD3DMetalPerfMonPortableLauncherR1");

    if (mutex &&
        GetLastError() == ERROR_ALREADY_EXISTS) {
        WaitForSingleObject(mutex, 7000);
    }

    int helper_ok = ensure_helper_running();

    if (mutex) {
        ReleaseMutex(mutex);
        CloseHandle(mutex);
    }

    if (!helper_ok) {
        show_error(
            L"The bottle-local PerfMon helper could not start.\n\n"
            L"Steam was not launched so this bottle does not enter a "
            L"partial/broken state.\n\n"
            L"See PerfMonCompat\\portable-launcher-error.txt.");
        return 2;
    }

    if (!launch_window_fix()) {
        show_error(
            L"The Mac window helper could not start.\n\n"
            L"Steam was not launched so the full fix stays together.\n\n"
            L"See PerfMonCompat\\portable-launcher-error.txt.");
        return 3;
    }

    if (!launch_steam()) {
        show_error(
            L"The helpers started, but Steam could not be launched.\n\n"
            L"See PerfMonCompat\\portable-launcher-error.txt.");
        return 4;
    }

    DeleteFileW(kErrorLogDos);
    return 0;
}
