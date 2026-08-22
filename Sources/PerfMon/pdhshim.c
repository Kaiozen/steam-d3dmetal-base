#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <dxgi1_4.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PMON_MAGIC   0x504D4F4Eu
#define PMON_VERSION 4u
#define MAX_CPUS     64

typedef struct TelemetrySnapshot {
    uint32_t magic;
    uint32_t version;
    uint32_t cpu_count;
    uint32_t reserved;
    uint64_t timestamp_ns;
    double cpu_total_pct;
    double cpu_core_pct[MAX_CPUS];
    double cpu_performance_pct;
    double cpu_frequency_mhz;
    double gpu_util_pct;
    uint64_t gpu_alloc_bytes;
    uint64_t gpu_inuse_bytes;
    uint64_t ram_used_bytes;
    uint64_t ram_total_bytes;
} TelemetrySnapshot;

typedef enum CounterKind {
    CK_UNKNOWN = 0,
    CK_CPU_FREQUENCY,
    CK_CPU_UTILITY,
    CK_CPU_PERFORMANCE,
    CK_GPU_DEDICATED,
    CK_GPU_SHARED,
    CK_GPU_RUNNING
} CounterKind;

struct ShimQuery;

typedef struct ShimCounter {
    uint32_t magic;
    CounterKind kind;
    struct ShimQuery *query;
    struct ShimCounter *next;
} ShimCounter;

typedef struct ShimQuery {
    uint32_t magic;
    DWORD_PTR user_data;
    ShimCounter *counters;
    TelemetrySnapshot snap;

    /*
      Windows' GPU Engine\Running Time is a cumulative active-time counter.
      Steam asks us for it as PDH_FMT_LARGE (64-bit integer), then derives
      utilization from deltas.  Keep a per-query synthetic 100ns clock.
    */
    uint64_t gpu_running_100ns;
    uint64_t gpu_last_timestamp_ns;
} ShimQuery;

#define QUERY_MAGIC   0x51525931u
#define COUNTER_MAGIC 0x43545231u

static HINSTANCE g_module = NULL;
static char g_telemetry_path[MAX_PATH * 2];
static char g_log_path[MAX_PATH * 2];
static char g_budget_path[MAX_PATH * 2];
static char g_luid_path[MAX_PATH * 2];
static LONG g_paths_ready = 0;
static uint64_t g_gpu_budget_bytes = 0;
static uint32_t g_luid_high = 0;
static uint32_t g_luid_low = 0x000003F1u;
static LONG g_luid_ready = 0;

static void init_paths(void)
{
    if (InterlockedCompareExchange(&g_paths_ready, 1, 0) != 0) return;

    char path[MAX_PATH * 2];
    DWORD n = GetModuleFileNameA(g_module, path, (DWORD)sizeof(path));
    if (!n || n >= sizeof(path)) {
        lstrcpynA(g_telemetry_path, "C:\\Program Files (x86)\\Steam\\PerfMonCompat\\telemetry.bin",
                  (int)sizeof(g_telemetry_path));
        lstrcpynA(g_log_path, "C:\\Program Files (x86)\\Steam\\PerfMonCompat\\pdhshim.log",
                  (int)sizeof(g_log_path));
        lstrcpynA(g_budget_path, "C:\\Program Files (x86)\\Steam\\PerfMonCompat\\gpu-budget.txt",
                  (int)sizeof(g_budget_path));
        lstrcpynA(g_luid_path, "C:\\Program Files (x86)\\Steam\\PerfMonCompat\\adapter-luid.txt",
                  (int)sizeof(g_luid_path));
        return;
    }

    char *slash = strrchr(path, '\\');
    if (!slash) slash = strrchr(path, '/');
    if (slash) *slash = '\0';

    _snprintf(g_telemetry_path, sizeof(g_telemetry_path) - 1,
              "%s\\PerfMonCompat\\telemetry.bin", path);
    _snprintf(g_log_path, sizeof(g_log_path) - 1,
              "%s\\PerfMonCompat\\pdhshim.log", path);
    _snprintf(g_budget_path, sizeof(g_budget_path) - 1,
              "%s\\PerfMonCompat\\gpu-budget.txt", path);
    _snprintf(g_luid_path, sizeof(g_luid_path) - 1,
              "%s\\PerfMonCompat\\adapter-luid.txt", path);
    g_telemetry_path[sizeof(g_telemetry_path) - 1] = 0;
    g_log_path[sizeof(g_log_path) - 1] = 0;
    g_budget_path[sizeof(g_budget_path) - 1] = 0;
    g_luid_path[sizeof(g_luid_path) - 1] = 0;
}

static void shim_log(const char *msg)
{
    init_paths();
    FILE *f = fopen(g_log_path, "ab");
    if (!f) return;
    SYSTEMTIME st;
    GetLocalTime(&st);
    fprintf(f, "%04u-%02u-%02u %02u:%02u:%02u  %s\r\n",
            st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, msg);
    fclose(f);
}

typedef HRESULT (STDMETHODCALLTYPE *PFN_ADAPTER_GETDESC)(
    IDXGIAdapter *, DXGI_ADAPTER_DESC *);

typedef HRESULT (STDMETHODCALLTYPE *PFN_ADAPTER_GETDESC1)(
    IDXGIAdapter1 *, DXGI_ADAPTER_DESC1 *);

typedef HRESULT (STDMETHODCALLTYPE *PFN_ADAPTER_QUERY_VIDEO_MEMORY_INFO)(
    IDXGIAdapter3 *,
    UINT,
    DXGI_MEMORY_SEGMENT_GROUP,
    DXGI_QUERY_VIDEO_MEMORY_INFO *);

typedef struct AdapterVtableHooks {
    void **vtbl;
    PFN_ADAPTER_GETDESC get_desc;
    PFN_ADAPTER_GETDESC1 get_desc1;
    PFN_ADAPTER_QUERY_VIDEO_MEMORY_INFO query_mem;
} AdapterVtableHooks;

#define MAX_ADAPTER_VTABLES 4
static AdapterVtableHooks g_adapter_hooks[MAX_ADAPTER_VTABLES];
static LONG g_adapter_hook_count = 0;

static void load_gpu_budget(void)
{
    if (g_gpu_budget_bytes)
        return;

    init_paths();

    FILE *f = fopen(g_budget_path, "rb");
    if (!f)
        return;

    unsigned long long v = 0;
    if (fscanf(f, "%llu", &v) == 1 && v > 0)
        g_gpu_budget_bytes = (uint64_t)v;

    fclose(f);
}

static AdapterVtableHooks *find_adapter_hooks(void **vtbl)
{
    LONG count = g_adapter_hook_count;
    if (count > MAX_ADAPTER_VTABLES)
        count = MAX_ADAPTER_VTABLES;

    for (LONG i = 0; i < count; ++i) {
        if (g_adapter_hooks[i].vtbl == vtbl)
            return &g_adapter_hooks[i];
    }

    return NULL;
}

static AdapterVtableHooks *get_adapter_hooks(void **vtbl)
{
    AdapterVtableHooks *r = find_adapter_hooks(vtbl);
    if (r)
        return r;

    LONG index = InterlockedIncrement(&g_adapter_hook_count) - 1;
    if (index < 0 || index >= MAX_ADAPTER_VTABLES)
        return NULL;

    g_adapter_hooks[index].vtbl = vtbl;
    return &g_adapter_hooks[index];
}

static int patch_vtable_slot(
    void **vtbl,
    size_t index,
    void *hook,
    void **original)
{
    if (!vtbl || !hook || !original)
        return 0;

    if (vtbl[index] == hook)
        return 1;

    DWORD old_protect = 0;

    if (!VirtualProtect(
            &vtbl[index],
            sizeof(void *),
            PAGE_EXECUTE_READWRITE,
            &old_protect)) {
        return 0;
    }

    if (!*original)
        *original = vtbl[index];

    vtbl[index] = hook;

    DWORD ignored = 0;
    VirtualProtect(
        &vtbl[index],
        sizeof(void *),
        old_protect,
        &ignored);

    return 1;
}

static void normalize_desc(DXGI_ADAPTER_DESC *d)
{
    load_gpu_budget();

    if (!d || !g_gpu_budget_bytes)
        return;

    d->DedicatedVideoMemory = (SIZE_T)g_gpu_budget_bytes;

    /*
      Apple Silicon is unified-memory hardware.  Steam currently adds
      D3DMetal's DedicatedVideoMemory and SharedSystemMemory, double-counting
      the same Metal working-set ceiling.  Present one GPU budget, not two.
    */
    d->DedicatedSystemMemory = 0;
    d->SharedSystemMemory = 0;
}

static void normalize_desc1(DXGI_ADAPTER_DESC1 *d)
{
    load_gpu_budget();

    if (!d || !g_gpu_budget_bytes)
        return;

    d->DedicatedVideoMemory = (SIZE_T)g_gpu_budget_bytes;
    d->DedicatedSystemMemory = 0;
    d->SharedSystemMemory = 0;
}

static HRESULT STDMETHODCALLTYPE hook_adapter_get_desc(
    IDXGIAdapter *self,
    DXGI_ADAPTER_DESC *desc)
{
    void **vtbl = *(void ***)self;
    AdapterVtableHooks *r = find_adapter_hooks(vtbl);

    if (!r || !r->get_desc)
        return E_FAIL;

    HRESULT hr = r->get_desc(self, desc);

    if (SUCCEEDED(hr))
        normalize_desc(desc);

    return hr;
}

static HRESULT STDMETHODCALLTYPE hook_adapter_get_desc1(
    IDXGIAdapter1 *self,
    DXGI_ADAPTER_DESC1 *desc)
{
    void **vtbl = *(void ***)self;
    AdapterVtableHooks *r = find_adapter_hooks(vtbl);

    if (!r || !r->get_desc1)
        return E_FAIL;

    HRESULT hr = r->get_desc1(self, desc);

    if (SUCCEEDED(hr))
        normalize_desc1(desc);

    return hr;
}

static HRESULT STDMETHODCALLTYPE hook_adapter_query_video_memory_info(
    IDXGIAdapter3 *self,
    UINT node_index,
    DXGI_MEMORY_SEGMENT_GROUP group,
    DXGI_QUERY_VIDEO_MEMORY_INFO *info)
{
    void **vtbl = *(void ***)self;
    AdapterVtableHooks *r = find_adapter_hooks(vtbl);

    if (!r || !r->query_mem)
        return E_FAIL;

    HRESULT hr = r->query_mem(
        self,
        node_index,
        group,
        info);

    if (FAILED(hr) || !info)
        return hr;

    load_gpu_budget();

    if (!g_gpu_budget_bytes)
        return hr;

    if (group == DXGI_MEMORY_SEGMENT_GROUP_LOCAL) {
        info->Budget = g_gpu_budget_bytes;

        if (info->CurrentUsage > g_gpu_budget_bytes)
            info->CurrentUsage = g_gpu_budget_bytes;

        info->AvailableForReservation = g_gpu_budget_bytes;

        if (info->CurrentReservation > g_gpu_budget_bytes)
            info->CurrentReservation = g_gpu_budget_bytes;
    } else {
        /*
          There is no distinct second VRAM pool on this unified-memory GPU.
          Prevent consumers from counting the same Metal budget twice.
        */
        info->Budget = 0;
        info->CurrentUsage = 0;
        info->AvailableForReservation = 0;
        info->CurrentReservation = 0;
    }

    return hr;
}

static int patch_adapter_interface(
    void *iface,
    int has_desc1,
    int has_query_mem)
{
    if (!iface)
        return 0;

    void **vtbl = *(void ***)iface;
    AdapterVtableHooks *r = get_adapter_hooks(vtbl);

    if (!r)
        return 0;

    int ok = 1;

    /*
      IDXGIAdapter inherited vtable:
        8  GetDesc
      IDXGIAdapter1:
        10 GetDesc1
      IDXGIAdapter3:
        14 QueryVideoMemoryInfo
    */
    if (!patch_vtable_slot(
            vtbl,
            8,
            (void *)hook_adapter_get_desc,
            (void **)&r->get_desc)) {
        ok = 0;
    }

    if (has_desc1) {
        if (!patch_vtable_slot(
                vtbl,
                10,
                (void *)hook_adapter_get_desc1,
                (void **)&r->get_desc1)) {
            ok = 0;
        }
    }

    if (has_query_mem) {
        if (!patch_vtable_slot(
                vtbl,
                14,
                (void *)hook_adapter_query_video_memory_info,
                (void **)&r->query_mem)) {
            ok = 0;
        }
    }

    return ok;
}

typedef HRESULT (WINAPI *PFN_CREATE_DXGI_FACTORY)(
    REFIID,
    void **);

typedef HRESULT (STDMETHODCALLTYPE *PFN_FACTORY_ENUM_ADAPTERS)(
    IDXGIFactory *,
    UINT,
    IDXGIAdapter **);

typedef struct FactoryVtableHooks {
    void **vtbl;
    PFN_FACTORY_ENUM_ADAPTERS enum_adapters;
} FactoryVtableHooks;

#define MAX_FACTORY_VTABLES 4

static FactoryVtableHooks g_factory_hooks[MAX_FACTORY_VTABLES];
static LONG g_factory_hook_count = 0;

static PFN_CREATE_DXGI_FACTORY g_real_create_dxgi_factory = NULL;
static LONG g_gameoverlay_dxgi_iat_state = 0;
/*
  0 = not installed
  1 = installed
 -1 = attempted but unavailable at that moment
*/

static FactoryVtableHooks *find_factory_hooks(void **vtbl)
{
    LONG count = g_factory_hook_count;

    if (count > MAX_FACTORY_VTABLES)
        count = MAX_FACTORY_VTABLES;

    for (LONG i = 0; i < count; ++i) {
        if (g_factory_hooks[i].vtbl == vtbl)
            return &g_factory_hooks[i];
    }

    return NULL;
}

static FactoryVtableHooks *get_factory_hooks(void **vtbl)
{
    FactoryVtableHooks *r = find_factory_hooks(vtbl);

    if (r)
        return r;

    LONG index = InterlockedIncrement(&g_factory_hook_count) - 1;

    if (index < 0 || index >= MAX_FACTORY_VTABLES)
        return NULL;

    g_factory_hooks[index].vtbl = vtbl;
    return &g_factory_hooks[index];
}

static void remember_adapter_luid(IDXGIAdapter *adapter)
{
    if (!adapter)
        return;

    DXGI_ADAPTER_DESC d;
    ZeroMemory(&d, sizeof(d));

    if (SUCCEEDED(IDXGIAdapter_GetDesc(adapter, &d))) {
        g_luid_high = (uint32_t)d.AdapterLuid.HighPart;
        g_luid_low = (uint32_t)d.AdapterLuid.LowPart;
        InterlockedExchange(&g_luid_ready, 1);
    }
}

static void patch_adapter_family(IDXGIAdapter *adapter)
{
    if (!adapter)
        return;

    /*
      Learn the LUID from the exact adapter Steam is actually using. This
      removes the public installer's old external DXGI probe dependency.
    */
    remember_adapter_luid(adapter);

    /*
      Patch the exact adapter object returned to Steam, not a separate factory
      instance created by the shim.
    */
    patch_adapter_interface(
        adapter,
        0,
        0);

    IDXGIAdapter1 *adapter1 = NULL;

    HRESULT hr = IDXGIAdapter_QueryInterface(
        adapter,
        &IID_IDXGIAdapter1,
        (void **)&adapter1);

    if (SUCCEEDED(hr) && adapter1) {
        patch_adapter_interface(
            adapter1,
            1,
            0);

        IDXGIAdapter3 *adapter3 = NULL;

        hr = IDXGIAdapter1_QueryInterface(
            adapter1,
            &IID_IDXGIAdapter3,
            (void **)&adapter3);

        if (SUCCEEDED(hr) && adapter3) {
            patch_adapter_interface(
                adapter3,
                1,
                1);

            IDXGIAdapter3_Release(adapter3);
        }

        IDXGIAdapter1_Release(adapter1);
    }
}

static HRESULT STDMETHODCALLTYPE hook_factory_enum_adapters(
    IDXGIFactory *self,
    UINT adapter_index,
    IDXGIAdapter **out_adapter)
{
    void **vtbl = *(void ***)self;
    FactoryVtableHooks *r = find_factory_hooks(vtbl);

    if (!r || !r->enum_adapters)
        return E_FAIL;

    HRESULT hr = r->enum_adapters(
        self,
        adapter_index,
        out_adapter);

    if (SUCCEEDED(hr) &&
        out_adapter &&
        *out_adapter) {
        patch_adapter_family(*out_adapter);
    }

    return hr;
}

static int patch_factory_interface(IDXGIFactory *factory)
{
    if (!factory)
        return 0;

    void **vtbl = *(void ***)factory;
    FactoryVtableHooks *r = get_factory_hooks(vtbl);

    if (!r)
        return 0;

    /*
      IDXGIFactory vtable:
        0-2 IUnknown
        3-6 IDXGIObject
        7   EnumAdapters
    */
    return patch_vtable_slot(
        vtbl,
        7,
        (void *)hook_factory_enum_adapters,
        (void **)&r->enum_adapters);
}

static HRESULT WINAPI hook_create_dxgi_factory(
    REFIID riid,
    void **out_factory)
{
    if (!g_real_create_dxgi_factory)
        return E_FAIL;

    HRESULT hr = g_real_create_dxgi_factory(
        riid,
        out_factory);

    if (SUCCEEDED(hr) &&
        out_factory &&
        *out_factory) {
        /*
          EnumAdapters is inherited at the same slot for newer factory
          interfaces, so patching the returned factory base layout is enough.
        */
        patch_factory_interface(
            (IDXGIFactory *)*out_factory);
    }

    return hr;
}

static int patch_gameoverlay_create_dxgi_factory_iat(void)
{
    HMODULE module = GetModuleHandleA("gameoverlayui.dll");

    if (!module)
        return 0;

    BYTE *base = (BYTE *)module;

    IMAGE_DOS_HEADER *dos =
        (IMAGE_DOS_HEADER *)base;

    if (dos->e_magic != IMAGE_DOS_SIGNATURE)
        return 0;

    IMAGE_NT_HEADERS *nt =
        (IMAGE_NT_HEADERS *)(base + dos->e_lfanew);

    if (nt->Signature != IMAGE_NT_SIGNATURE)
        return 0;

    IMAGE_DATA_DIRECTORY *dir =
        &nt->OptionalHeader
            .DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];

    if (!dir->VirtualAddress ||
        !dir->Size) {
        return 0;
    }

    IMAGE_IMPORT_DESCRIPTOR *imp =
        (IMAGE_IMPORT_DESCRIPTOR *)
        (base + dir->VirtualAddress);

    for (; imp->Name; ++imp) {
        const char *dll_name =
            (const char *)(base + imp->Name);

        if (_stricmp(dll_name, "dxgi.dll") != 0)
            continue;

        if (!imp->OriginalFirstThunk ||
            !imp->FirstThunk) {
            return 0;
        }

        IMAGE_THUNK_DATA *names =
            (IMAGE_THUNK_DATA *)
            (base + imp->OriginalFirstThunk);

        IMAGE_THUNK_DATA *iat =
            (IMAGE_THUNK_DATA *)
            (base + imp->FirstThunk);

        for (; names->u1.AddressOfData;
             ++names, ++iat) {

            if (IMAGE_SNAP_BY_ORDINAL(
                    names->u1.Ordinal)) {
                continue;
            }

            IMAGE_IMPORT_BY_NAME *by_name =
                (IMAGE_IMPORT_BY_NAME *)
                (base + names->u1.AddressOfData);

            if (strcmp(
                    (const char *)by_name->Name,
                    "CreateDXGIFactory") != 0) {
                continue;
            }

            PFN_CREATE_DXGI_FACTORY current =
                (PFN_CREATE_DXGI_FACTORY)
                (ULONG_PTR)iat->u1.Function;

            if (current ==
                hook_create_dxgi_factory) {
                InterlockedExchange(
                    &g_gameoverlay_dxgi_iat_state,
                    1);
                return 1;
            }

            DWORD old_protect = 0;

            if (!VirtualProtect(
                    &iat->u1.Function,
                    sizeof(iat->u1.Function),
                    PAGE_READWRITE,
                    &old_protect)) {
                return 0;
            }

            g_real_create_dxgi_factory =
                current;

            iat->u1.Function =
                (ULONG_PTR)
                hook_create_dxgi_factory;

            DWORD ignored = 0;

            VirtualProtect(
                &iat->u1.Function,
                sizeof(iat->u1.Function),
                old_protect,
                &ignored);

            InterlockedExchange(
                &g_gameoverlay_dxgi_iat_state,
                1);

            return 1;
        }
    }

    return 0;
}

static void ensure_gameoverlay_dxgi_iat_hook(void)
{
    if (g_gameoverlay_dxgi_iat_state == 1)
        return;

    if (patch_gameoverlay_create_dxgi_factory_iat()) {
        InterlockedExchange(
            &g_gameoverlay_dxgi_iat_state,
            1);
    } else {
        InterlockedExchange(
            &g_gameoverlay_dxgi_iat_state,
            -1);
    }
}

static int snapshot_read(TelemetrySnapshot *out)
{
    init_paths();
    FILE *f = fopen(g_telemetry_path, "rb");
    if (!f) return 0;
    TelemetrySnapshot temp;
    size_t got = fread(&temp, 1, sizeof(temp), f);
    fclose(f);
    if (got != sizeof(temp) || temp.magic != PMON_MAGIC || temp.version != PMON_VERSION)
        return 0;
    if (temp.cpu_count > MAX_CPUS) temp.cpu_count = MAX_CPUS;
    *out = temp;
    return 1;
}

static void query_accept_snapshot(ShimQuery *q, const TelemetrySnapshot *temp)
{
    if (!q || !temp) return;

    if (q->gpu_last_timestamp_ns != 0 &&
        temp->timestamp_ns > q->gpu_last_timestamp_ns) {

        uint64_t delta_ns = temp->timestamp_ns - q->gpu_last_timestamp_ns;

        double pct = temp->gpu_util_pct;
        if (pct < 0.0) pct = 0.0;
        if (pct > 100.0) pct = 100.0;

        /*
          1 counter unit = 100 ns of GPU active time.
          active_100ns = elapsed_ns / 100 * utilization_fraction
                       = elapsed_ns * pct / 10000.
        */
        double add = ((double)delta_ns * pct) / 10000.0;
        if (add > 0.0)
            q->gpu_running_100ns += (uint64_t)(add + 0.5);
    }

    q->gpu_last_timestamp_ns = temp->timestamp_ns;
    q->snap = *temp;
}

static CounterKind identify_counter(const char *path)
{
    if (!path) return CK_UNKNOWN;

    if (strstr(path, "\\Processor Information(") || strstr(path, "\\Processor Information(*)")) {
        if (strstr(path, "\\Processor Frequency")) return CK_CPU_FREQUENCY;
        if (strstr(path, "\\% Processor Utility")) return CK_CPU_UTILITY;
        if (strstr(path, "\\% Processor Performance")) return CK_CPU_PERFORMANCE;
    }

    if (strstr(path, "\\GPU Adapter Memory(") || strstr(path, "\\GPU Adapter Memory(*)")) {
        if (strstr(path, "\\Dedicated Usage")) return CK_GPU_DEDICATED;
        if (strstr(path, "\\Shared Usage")) return CK_GPU_SHARED;
    }

    if ((strstr(path, "\\GPU Engine(") || strstr(path, "\\GPU Engine(*)")) &&
        strstr(path, "\\Running Time")) {
        return CK_GPU_RUNNING;
    }

    return CK_UNKNOWN;
}

static const char *kind_name(CounterKind kind)
{
    switch (kind) {
        case CK_CPU_FREQUENCY:   return "CPU Frequency";
        case CK_CPU_UTILITY:     return "CPU Utility";
        case CK_CPU_PERFORMANCE: return "CPU Performance";
        case CK_GPU_DEDICATED:   return "GPU Dedicated Usage";
        case CK_GPU_SHARED:      return "GPU Shared Usage";
        case CK_GPU_RUNNING:     return "GPU Running Time";
        default:                 return "UNKNOWN";
    }
}

static double counter_value_double(const TelemetrySnapshot *s, CounterKind kind, uint32_t index, int total)
{
    switch (kind) {
        case CK_CPU_FREQUENCY:
            return s->cpu_frequency_mhz;
        case CK_CPU_UTILITY:
            if (total || index >= s->cpu_count) return s->cpu_total_pct;
            return s->cpu_core_pct[index];
        case CK_CPU_PERFORMANCE:
            return s->cpu_performance_pct;
        case CK_GPU_DEDICATED:
            /* Apple Silicon uses unified memory.  We map current AGX "in use"
               memory to Windows' Dedicated Usage so Steam's VRAM field remains useful. */
            return (double)s->gpu_inuse_bytes;
        case CK_GPU_SHARED:
            /* Avoid double-counting unified memory. */
            return 0.0;
        case CK_GPU_RUNNING:
            /*
              Fallback used only if a caller explicitly requests a floating-point
              value. Steam's observed path requests PDH_FMT_LARGE and is handled
              as cumulative 100ns active time in PdhGetFormattedCounterArrayA.
            */
            return s->gpu_util_pct;
        default:
            return 0.0;
    }
}

static void set_fmt_value(PDH_FMT_COUNTERVALUE *dst, DWORD fmt, double value)
{
    ZeroMemory(dst, sizeof(*dst));
    dst->CStatus = ERROR_SUCCESS;

    if (fmt & PDH_FMT_LARGE) {
        if (value < 0.0) value = 0.0;
        dst->largeValue = (LONGLONG)(value + 0.5);
    } else if (fmt & PDH_FMT_LONG) {
        dst->longValue = (LONG)(value + (value >= 0.0 ? 0.5 : -0.5));
    } else {
        dst->doubleValue = value;
    }
}

static DWORD cpu_item_count(const TelemetrySnapshot *s)
{
    DWORD n = s->cpu_count;
    if (n == 0 || n > MAX_CPUS) n = 1;
    return n + 1; /* all logical CPUs plus _Total */
}


static void load_adapter_luid(void)
{
    if (g_luid_ready != 0)
        return;

    /*
      Backward-compatible fallback for old bottles that already have the
      adapter-luid.txt file. New installs do not need it.
    */
    init_paths();

    FILE *f = fopen(g_luid_path, "rb");
    if (f) {
        unsigned int high = 0;
        unsigned int low = 0;

        if (fscanf(f, "%x %x", &high, &low) == 2) {
            g_luid_high = (uint32_t)high;
            g_luid_low = (uint32_t)low;
        }

        fclose(f);
    }

    /*
      D3DMetal's long-standing synthetic adapter LUID is 0:0x3F1. Keep that
      as the initial instance name so Steam can enumerate GPU counters even
      before its first DXGI EnumAdapters call. remember_adapter_luid() replaces
      this value with the actual adapter LUID as soon as Steam exposes it.
    */
    InterlockedExchange(&g_luid_ready, 1);
}

static void gpu_instance_name(CounterKind kind, char *out, size_t out_size)
{
    load_adapter_luid();

    if (kind == CK_GPU_RUNNING) {
        _snprintf(
            out,
            out_size,
            "pid_0_luid_0x%08X_0x%08X_phys_0_eng_0_engtype_3D",
            g_luid_high,
            g_luid_low);
    } else {
        _snprintf(
            out,
            out_size,
            "luid_0x%08X_0x%08X_phys_0",
            g_luid_high,
            g_luid_low);
    }

    if (out_size)
        out[out_size - 1] = 0;
}

static size_t name_storage_needed(CounterKind kind, DWORD count)
{
    size_t bytes = 0;
    if (kind == CK_CPU_FREQUENCY || kind == CK_CPU_UTILITY || kind == CK_CPU_PERFORMANCE) {
        for (DWORD i = 0; i + 1 < count; ++i) {
            char name[32];
            _snprintf(name, sizeof(name), "0,%lu", (unsigned long)i);
            bytes += strlen(name) + 1;
        }
        bytes += strlen("_Total") + 1;
    } else {
        char name[128];
        gpu_instance_name(kind, name, sizeof(name));
        bytes += strlen(name) + 1;
    }
    return bytes;
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved)
{
    (void)reserved;

    if (reason == DLL_PROCESS_ATTACH) {
        g_module = hinst;
        DisableThreadLibraryCalls(hinst);

        /*
          gameoverlayui.dll imports this PDH shim and also imports exactly
          CreateDXGIFactory from dxgi.dll. Patch only that IAT entry as early
          as possible. This is a pointer swap only: no logging, allocation,
          LoadLibrary, COM creation, or disk I/O under the loader lock.
        */
        ensure_gameoverlay_dxgi_iat_hook();
    }

    return TRUE;
}

__declspec(dllexport)
PDH_STATUS WINAPI PdhOpenQueryA(LPCSTR data_source, DWORD_PTR user_data, PDH_HQUERY *out_query)
{
    (void)data_source;
    if (!out_query) return PDH_INVALID_ARGUMENT;

    ShimQuery *q = (ShimQuery *)calloc(1, sizeof(*q));
    if (!q) return PDH_MEMORY_ALLOCATION_FAILURE;

    q->magic = QUERY_MAGIC;
    q->user_data = user_data;
    q->snap.magic = PMON_MAGIC;
    q->snap.version = PMON_VERSION;
    q->snap.cpu_count = 1;
    q->snap.cpu_performance_pct = 100.0;

    TelemetrySnapshot initial;
    if (snapshot_read(&initial)) {
        q->gpu_last_timestamp_ns = initial.timestamp_ns;
        q->snap = initial;
    }

    *out_query = (PDH_HQUERY)q;

    /*
      DllMain normally installs the exact gameoverlayui.dll IAT hook before
      Steam can call CreateDXGIFactory. Retry here only as a fallback.
    */
    ensure_gameoverlay_dxgi_iat_hook();

    if (g_gameoverlay_dxgi_iat_state == 1) {
        char line[256];

        load_gpu_budget();

        _snprintf(
            line,
            sizeof(line),
            "DXGI CreateDXGIFactory IAT hook active: budget=%llu bytes",
            (unsigned long long)g_gpu_budget_bytes);

        line[sizeof(line) - 1] = 0;
        shim_log(line);
    } else {
        shim_log(
            "DXGI CreateDXGIFactory IAT hook NOT active");
    }

    shim_log("PdhOpenQueryA: query opened");
    return ERROR_SUCCESS;
}

__declspec(dllexport)
PDH_STATUS WINAPI PdhAddEnglishCounterA(PDH_HQUERY hquery, LPCSTR path,
                                         DWORD_PTR user_data, PDH_HCOUNTER *out_counter)
{
    (void)user_data;
    ShimQuery *q = (ShimQuery *)hquery;
    if (!q || q->magic != QUERY_MAGIC) return PDH_INVALID_HANDLE;
    if (!path || !out_counter) return PDH_INVALID_ARGUMENT;

    CounterKind kind = identify_counter(path);
    if (kind == CK_UNKNOWN) {
        char line[1024];
        _snprintf(line, sizeof(line), "PdhAddEnglishCounterA: unsupported: %s", path);
        shim_log(line);
        *out_counter = NULL;
        return PDH_CSTATUS_NO_COUNTER;
    }

    ShimCounter *c = (ShimCounter *)calloc(1, sizeof(*c));
    if (!c) return PDH_MEMORY_ALLOCATION_FAILURE;
    c->magic = COUNTER_MAGIC;
    c->kind = kind;
    c->query = q;
    c->next = q->counters;
    q->counters = c;

    *out_counter = (PDH_HCOUNTER)c;

    char line[256];
    _snprintf(line, sizeof(line), "PdhAddEnglishCounterA: accepted %s", kind_name(kind));
    shim_log(line);
    return ERROR_SUCCESS;
}

__declspec(dllexport)
PDH_STATUS WINAPI PdhCollectQueryData(PDH_HQUERY hquery)
{
    ShimQuery *q = (ShimQuery *)hquery;
    if (!q || q->magic != QUERY_MAGIC) return PDH_INVALID_HANDLE;

    TelemetrySnapshot temp;
    if (snapshot_read(&temp))
        query_accept_snapshot(q, &temp);

    return ERROR_SUCCESS;
}

__declspec(dllexport)
PDH_STATUS WINAPI PdhGetFormattedCounterArrayA(PDH_HCOUNTER hcounter, DWORD fmt,
                                                LPDWORD buffer_size, LPDWORD item_count,
                                                PPDH_FMT_COUNTERVALUE_ITEM_A buffer)
{
    ShimCounter *c = (ShimCounter *)hcounter;
    if (!c || c->magic != COUNTER_MAGIC) return PDH_INVALID_HANDLE;
    if (!buffer_size || !item_count) return PDH_INVALID_ARGUMENT;

    /*
      The counter belongs to a query, but Valve calls CollectQueryData on the query
      before reading.  For simplicity and robustness, read the shared snapshot again
      here so the values stay fresh even if call ordering changes.
    */
    TelemetrySnapshot s;
    ZeroMemory(&s, sizeof(s));
    s.magic = PMON_MAGIC;
    s.version = PMON_VERSION;
    s.cpu_count = 1;
    s.cpu_performance_pct = 100.0;
    snapshot_read(&s);

    DWORD count = 1;
    if (c->kind == CK_CPU_FREQUENCY || c->kind == CK_CPU_UTILITY || c->kind == CK_CPU_PERFORMANCE)
        count = cpu_item_count(&s);

    size_t names_bytes = name_storage_needed(c->kind, count);
    size_t needed = sizeof(PDH_FMT_COUNTERVALUE_ITEM_A) * (size_t)count + names_bytes;

    *item_count = count;

    if (!buffer || *buffer_size < needed) {
        *buffer_size = (DWORD)needed;
        return PDH_MORE_DATA;
    }

    ZeroMemory(buffer, needed);
    char *name_out = (char *)(buffer + count);

    if (c->kind == CK_CPU_FREQUENCY || c->kind == CK_CPU_UTILITY || c->kind == CK_CPU_PERFORMANCE) {
        for (DWORD i = 0; i < count; ++i) {
            int total = (i == count - 1);
            char name[32];
            if (total) {
                lstrcpyA(name, "_Total");
            } else {
                _snprintf(name, sizeof(name), "0,%lu", (unsigned long)i);
                name[sizeof(name) - 1] = 0;
            }

            size_t len = strlen(name) + 1;
            memcpy(name_out, name, len);
            buffer[i].szName = name_out;
            name_out += len;

            double value = counter_value_double(&s, c->kind, i, total);
            set_fmt_value(&buffer[i].FmtValue, fmt, value);
        }
    } else {
        char name[128];
        gpu_instance_name(c->kind, name, sizeof(name));

        size_t len = strlen(name) + 1;
        memcpy(name_out, name, len);
        buffer[0].szName = name_out;

        double value;

        if (c->kind == CK_GPU_RUNNING && (fmt & PDH_FMT_LARGE) && c->query) {
            /*
              Steam requested Running Time as PDH_FMT_LARGE.  Return the
              cumulative 100ns active-time counter, not an instantaneous percent.
            */
            value = (double)c->query->gpu_running_100ns;
        } else {
            value = counter_value_double(&s, c->kind, 0, 1);
        }

        set_fmt_value(&buffer[0].FmtValue, fmt, value);

    }

    *buffer_size = (DWORD)needed;
    return ERROR_SUCCESS;
}

__declspec(dllexport)
PDH_STATUS WINAPI PdhCloseQuery(PDH_HQUERY hquery)
{
    ShimQuery *q = (ShimQuery *)hquery;
    if (!q || q->magic != QUERY_MAGIC) return PDH_INVALID_HANDLE;

    ShimCounter *c = q->counters;
    while (c) {
        ShimCounter *next = c->next;
        c->magic = 0;
        free(c);
        c = next;
    }

    q->magic = 0;
    free(q);
    shim_log("PdhCloseQuery: query closed");
    return ERROR_SUCCESS;
}
