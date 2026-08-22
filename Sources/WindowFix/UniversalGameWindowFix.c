#define UNICODE
#define _UNICODE
#define _WIN32_WINNT 0x0601
#define WIN32_LEAN_AND_MEAN

#include <windows.h>
#include <wchar.h>

static BOOL excluded_exe(const WCHAR *name)
{
    static const WCHAR *skip[] = {
        L"explorer.exe", L"services.exe", L"rpcss.exe", L"plugplay.exe",
        L"svchost.exe", L"wineboot.exe", L"winedevice.exe", L"conhost.exe",
        L"start.exe", L"reg.exe", L"rundll32.exe",
        L"steam.exe", L"steamwebhelper.exe", L"steamservice.exe",
        L"steamerrorreporter.exe", L"gameoverlayui.exe", L"gameoverlayui64.exe",
        L"UniversalGameWindowFix.exe"
    };

    for (unsigned i = 0; i < sizeof(skip) / sizeof(skip[0]); ++i)
        if (_wcsicmp(name, skip[i]) == 0)
            return TRUE;

    return FALSE;
}

static BOOL get_process_name(DWORD pid, WCHAR *name, DWORD chars)
{
    HANDLE process;
    WCHAR path[32768];
    DWORD size = (DWORD)(sizeof(path) / sizeof(path[0]));
    WCHAR *base;

    process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process)
        return FALSE;

    if (!QueryFullProcessImageNameW(process, 0, path, &size)) {
        CloseHandle(process);
        return FALSE;
    }

    CloseHandle(process);

    base = wcsrchr(path, L'\\');
    if (!base)
        base = wcsrchr(path, L'/');
    base = base ? base + 1 : path;

    wcsncpy(name, base, chars - 1);
    name[chars - 1] = 0;
    return TRUE;
}

static BOOL CALLBACK patch_window(HWND hwnd, LPARAM unused)
{
    LONG_PTR style;
    LONG_PTR exstyle;
    LONG_PTR wanted;
    DWORD pid = 0;
    WCHAR classname[128] = {0};
    WCHAR process_name[MAX_PATH] = {0};
    RECT rect;

    (void)unused;

    if (!IsWindowVisible(hwnd))
        return TRUE;

    style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    exstyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);

    if (style & WS_CHILD)
        return TRUE;

    /* Leave borderless and exclusive/full-screen windows alone. */
    if ((style & WS_CAPTION) != WS_CAPTION)
        return TRUE;

    if ((exstyle & WS_EX_TOOLWINDOW) || (exstyle & WS_EX_NOACTIVATE))
        return TRUE;

    if (GetClassNameW(hwnd, classname, (int)(sizeof(classname) / sizeof(classname[0]))) &&
        _wcsicmp(classname, L"#32770") == 0)
        return TRUE;

    if (!GetWindowRect(hwnd, &rect))
        return TRUE;

    if ((rect.right - rect.left) < 320 || (rect.bottom - rect.top) < 180)
        return TRUE;

    GetWindowThreadProcessId(hwnd, &pid);
    if (pid && get_process_name(pid, process_name,
                                (DWORD)(sizeof(process_name) / sizeof(process_name[0]))) &&
        excluded_exe(process_name))
        return TRUE;

    wanted = style | WS_THICKFRAME | WS_MAXIMIZEBOX;
    if (wanted == style)
        return TRUE;

    SetLastError(0);
    if (!SetWindowLongPtrW(hwnd, GWL_STYLE, wanted) && GetLastError() != 0)
        return TRUE;

    SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                 SWP_NOACTIVATE | SWP_FRAMECHANGED);

    return TRUE;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous,
                    PWSTR command_line, int show_command)
{
    HANDLE mutex;

    (void)instance;
    (void)previous;
    (void)command_line;
    (void)show_command;

    mutex = CreateMutexW(NULL, FALSE,
                         L"Local\\CrossOverUniversalGameWindowFixV1");
    if (!mutex)
        return 1;

    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        return 0;
    }

    for (;;) {
        EnumWindows(patch_window, 0);
        Sleep(500);
    }

    return 0;
}
