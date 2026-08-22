#define COBJMACROS
#define WIN32_LEAN_AND_MEAN

#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <objbase.h>
#include <stdio.h>
#include <wchar.h>

static const WCHAR kBootstrap[] =
    L"C:\\Program Files (x86)\\Steam\\Steam D3DMetal PerfMon.exe";

static const WCHAR kSteamExe[] =
    L"C:\\Program Files (x86)\\Steam\\steam.exe";

static int exists_file(const WCHAR *p)
{
    DWORD a = GetFileAttributesW(p);
    return a != INVALID_FILE_ATTRIBUTES &&
           !(a & FILE_ATTRIBUTE_DIRECTORY);
}

static void delete_if_exists(const WCHAR *p)
{
    if (!exists_file(p))
        return;

    wprintf(L"Removing source shortcut: %ls\n", p);

    if (!DeleteFileW(p)) {
        wprintf(L"WARNING: DeleteFile failed (%lu): %ls\n",
                GetLastError(), p);
    }
}

static int folder_path(int csidl, WCHAR *out, int count)
{
    HRESULT hr = SHGetFolderPathW(
        NULL,
        csidl,
        NULL,
        SHGFP_TYPE_CURRENT,
        out);

    if (FAILED(hr)) {
        out[0] = 0;
        return 0;
    }

    out[count - 1] = 0;
    return 1;
}

static void join2(
    WCHAR *out,
    int count,
    const WCHAR *a,
    const WCHAR *b)
{
    _snwprintf(out, count - 1, L"%ls\\%ls", a, b);
    out[count - 1] = 0;
}

static void remove_old_sources(void)
{
    WCHAR startmenu[MAX_PATH * 4] = {0};
    WCHAR programs[MAX_PATH * 4] = {0};
    WCHAR common_programs[MAX_PATH * 4] = {0};
    WCHAR desktop[MAX_PATH * 4] = {0};
    WCHAR common_desktop[MAX_PATH * 4] = {0};
    WCHAR p[MAX_PATH * 4];

    folder_path(CSIDL_STARTMENU, startmenu, ARRAYSIZE(startmenu));
    folder_path(CSIDL_PROGRAMS, programs, ARRAYSIZE(programs));
    folder_path(CSIDL_COMMON_PROGRAMS,
                common_programs,
                ARRAYSIZE(common_programs));
    folder_path(CSIDL_DESKTOPDIRECTORY,
                desktop,
                ARRAYSIZE(desktop));
    folder_path(CSIDL_COMMON_DESKTOPDIRECTORY,
                common_desktop,
                ARRAYSIZE(common_desktop));

    /*
      Exact roots revealed by CrossOver's cxmenu database:
      - current-user Start Menu root: PerfMon.lnk
      - current-user Start Menu\Programs\Steam: Steam.lnk
      - ProgramData Start Menu\Programs\Steam: Steam.lnk + Support Center.url
      - Public Desktop: Steam.lnk
    */

    if (startmenu[0]) {
        join2(p, ARRAYSIZE(p), startmenu, L"PerfMon.lnk");
        delete_if_exists(p);
    }

    if (programs[0]) {
        join2(p, ARRAYSIZE(p),
              programs,
              L"Steam\\Steam.lnk");
        delete_if_exists(p);

        join2(p, ARRAYSIZE(p),
              programs,
              L"Steam\\Steam Support Center.url");
        delete_if_exists(p);
    }

    if (common_programs[0]) {
        join2(p, ARRAYSIZE(p),
              common_programs,
              L"Steam\\Steam.lnk");
        delete_if_exists(p);

        join2(p, ARRAYSIZE(p),
              common_programs,
              L"Steam\\Steam Support Center.url");
        delete_if_exists(p);
    }

    if (desktop[0]) {
        join2(p, ARRAYSIZE(p), desktop, L"Steam.lnk");
        delete_if_exists(p);
    }

    if (common_desktop[0]) {
        join2(p, ARRAYSIZE(p), common_desktop, L"Steam.lnk");
        delete_if_exists(p);
    }
}

static int create_canonical_steam_shortcut(int vanilla)
{
    WCHAR programs[MAX_PATH * 4];
    WCHAR steam_dir[MAX_PATH * 4];
    WCHAR lnk[MAX_PATH * 4];

    if (!folder_path(
            CSIDL_PROGRAMS,
            programs,
            ARRAYSIZE(programs))) {
        printf("ERROR: could not resolve current-user Programs directory.\n");
        return 0;
    }

    join2(steam_dir, ARRAYSIZE(steam_dir), programs, L"Steam");
    CreateDirectoryW(steam_dir, NULL);

    join2(lnk, ARRAYSIZE(lnk), steam_dir, L"Steam.lnk");

    IShellLinkW *link = NULL;
    IPersistFile *persist = NULL;
    HRESULT hr;

    hr = CoCreateInstance(
        &CLSID_ShellLink,
        NULL,
        CLSCTX_INPROC_SERVER,
        &IID_IShellLinkW,
        (void **)&link);

    if (FAILED(hr) || !link) {
        printf("ERROR: CoCreateInstance failed: 0x%08lX\n",
               (unsigned long)hr);
        return 0;
    }

    hr = IShellLinkW_SetPath(link, vanilla ? kSteamExe : kBootstrap);

    if (SUCCEEDED(hr)) {
        /*
          CrossOver extracts the visible icon from Valve's real steam.exe,
          while execution goes through our bottle-local bootstrap.
        */
        hr = IShellLinkW_SetIconLocation(link, kSteamExe, 0);
    }

    if (SUCCEEDED(hr)) {
        hr = IShellLinkW_SetWorkingDirectory(
            link,
            L"C:\\Program Files (x86)\\Steam");
    }

    if (SUCCEEDED(hr)) {
        hr = IShellLinkW_SetDescription(link, L"Steam");
    }

    if (SUCCEEDED(hr)) {
        hr = IShellLinkW_QueryInterface(
            link,
            &IID_IPersistFile,
            (void **)&persist);
    }

    if (SUCCEEDED(hr) && persist)
        hr = IPersistFile_Save(persist, lnk, TRUE);

    if (persist)
        IPersistFile_Release(persist);

    IShellLinkW_Release(link);

    if (FAILED(hr)) {
        printf("ERROR: saving canonical Steam.lnk failed: 0x%08lX\n",
               (unsigned long)hr);
        return 0;
    }

    wprintf(L"Created ONE canonical Steam source shortcut:\n  %ls\n", lnk);
    return 1;
}

int wmain(int argc, WCHAR **argv)
{
    int vanilla = (argc > 1 && _wcsicmp(argv[1], L"--vanilla") == 0);
    HRESULT hr = CoInitializeEx(
        NULL,
        COINIT_APARTMENTTHREADED);

    if (FAILED(hr)) {
        printf("ERROR: CoInitializeEx failed: 0x%08lX\n",
               (unsigned long)hr);
        return 1;
    }

    remove_old_sources();

    if (!create_canonical_steam_shortcut(vanilla)) {
        CoUninitialize();
        return 2;
    }

    CoUninitialize();

    printf("\nSOURCE SHORTCUT CLEANUP COMPLETE\n");
    printf("Valve steam.exe was not modified.\n");
    printf("PerfMon runtime was not modified.\n");
    printf(vanilla ? "Steam shortcut now targets Valve steam.exe.\n" : "Steam shortcut now targets the bottle-local bootstrap.\n");

    return 0;
}
