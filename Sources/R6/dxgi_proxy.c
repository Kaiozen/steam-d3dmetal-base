/*
 * Steam Overlay <-> CrossOver D3DMetal DXGI object proxy R6
 *
 * Unlike R4, this NEVER rewrites D3DMetal/Wine COM object vtable pointers.
 * It returns separate PE proxy COM objects whose methods live in this DLL's
 * executable .text and forward to the untouched real DXGI factory/swapchain.
 * This gives Valve GameOverlayRenderer64 hookable PE entrypoints while keeping
 * the real D3DMetal objects and vtables unchanged.
 */

typedef unsigned char BYTE;
typedef unsigned short WORD;
typedef unsigned int UINT;
typedef unsigned long DWORD;
typedef unsigned long ULONG;
typedef long LONG;
typedef long HRESULT;
typedef int BOOL;
typedef void *HANDLE;
typedef void *HMODULE;
typedef void *FARPROC;
typedef const char *LPCSTR;
typedef unsigned short WCHAR;
typedef const WCHAR *LPCWSTR;
typedef void *LPVOID;
typedef long long LONG_PTR;
typedef struct GUID { unsigned int Data1; unsigned short Data2; unsigned short Data3; unsigned char Data4[8]; } GUID;
typedef const GUID *REFIID;
typedef const GUID *REFGUID;
typedef struct LUID_ { DWORD LowPart; LONG HighPart; } LUID;

#define WINAPI __stdcall
#define TRUE 1
#define FALSE 0
#define S_OK ((HRESULT)0)
#define E_FAIL ((HRESULT)0x80004005L)
#define E_NOINTERFACE ((HRESULT)0x80004002L)
#define SUCCEEDED(hr) ((HRESULT)(hr) >= 0)
#define DLL_PROCESS_ATTACH 1
#define GENERIC_WRITE 0x40000000UL
#define FILE_SHARE_READ 0x00000001UL
#define FILE_SHARE_WRITE 0x00000002UL
#define OPEN_ALWAYS 4UL
#define FILE_ATTRIBUTE_NORMAL 0x00000080UL
#define FILE_END 2UL
#define INVALID_HANDLE_VALUE ((HANDLE)(LONG_PTR)-1)

__declspec(dllimport) HMODULE WINAPI LoadLibraryW(LPCWSTR name);
__declspec(dllimport) FARPROC WINAPI GetProcAddress(HMODULE mod, LPCSTR name);
__declspec(dllimport) HANDLE WINAPI CreateFileA(LPCSTR,DWORD,DWORD,LPVOID,DWORD,DWORD,HANDLE);
__declspec(dllimport) DWORD WINAPI SetFilePointer(HANDLE,long,long*,DWORD);
__declspec(dllimport) BOOL WINAPI WriteFile(HANDLE,const void*,DWORD,DWORD*,LPVOID);
__declspec(dllimport) BOOL WINAPI CloseHandle(HANDLE);
__declspec(dllimport) BOOL WINAPI DisableThreadLibraryCalls(HMODULE);
/*
 * R6: do NOT import the Win32 Interlocked* entrypoints.
 * This CrossOver/Wine build exposes those KERNEL32 symbols as unimplemented
 * stubs, while Windows compilers normally emit them as CPU intrinsics.
 * Clang's __sync builtins lower directly to lock-prefixed x86-64 instructions.
 */
static LONG atomic_cmpxchg(volatile LONG *p, LONG exchange, LONG compare)
{
    return __sync_val_compare_and_swap(p, compare, exchange);
}
static LONG atomic_inc(volatile LONG *p)
{
    return __sync_add_and_fetch(p, 1);
}
static LONG atomic_dec(volatile LONG *p)
{
    return __sync_sub_and_fetch(p, 1);
}

static const WCHAR real_dxgi_name[] = {
    'd','x','g','i','_','d','3','d','m','e','t','a','l','_','r','e','a','l','.','d','l','l',0
};

static HMODULE g_real_mod;
static HRESULT (WINAPI *g_CreateDXGIFactory)(REFIID, void **);
static HRESULT (WINAPI *g_CreateDXGIFactory1)(REFIID, void **);
static HRESULT (WINAPI *g_CreateDXGIFactory2)(UINT, REFIID, void **);

static void log_line(const char *s)
{
    static const char path[] = "C:\\SteamOverlayProxy-R6.log";
    HANDLE h = CreateFileA(path, GENERIC_WRITE, FILE_SHARE_READ|FILE_SHARE_WRITE, 0, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
    DWORD n = 0, len = 0;
    if (h == INVALID_HANDLE_VALUE) return;
    while (s[len]) ++len;
    SetFilePointer(h, 0, 0, FILE_END);
    if (len) WriteFile(h, s, len, &n, 0);
    WriteFile(h, "\r\n", 2, &n, 0);
    CloseHandle(h);
}

static int guid_eq(REFIID a, const GUID *b)
{
    const BYTE *x=(const BYTE*)a, *y=(const BYTE*)b;
    UINT i;
    if (!a) return 0;
    for (i=0;i<16;i++) if (x[i]!=y[i]) return 0;
    return 1;
}

static const GUID IID_IUnknown_       = {0x00000000,0x0000,0x0000,{0xc0,0x00,0x00,0x00,0x00,0x00,0x00,0x46}};
static const GUID IID_IDXGIObject_    = {0xae02eedb,0xc735,0x4690,{0x8d,0x52,0x5a,0x8d,0xc2,0x02,0x13,0xaa}};
static const GUID IID_IDXGIFactory_   = {0x7b7166ec,0x21c7,0x44ae,{0xb2,0x1a,0xc9,0xae,0x32,0x1a,0xe3,0x69}};
static const GUID IID_IDXGIFactory1_  = {0x770aae78,0xf26f,0x4dba,{0xa8,0x29,0x25,0x3c,0x83,0xd1,0xb3,0x87}};
static const GUID IID_IDXGIFactory2_  = {0x50c83a1c,0xe072,0x4c48,{0x87,0xb0,0x36,0x30,0xfa,0x36,0xa6,0xd0}};
static const GUID IID_IDXGIFactory3_  = {0x25483823,0xcd46,0x4c7d,{0x86,0xca,0x47,0xaa,0x95,0xb8,0x37,0xbd}};
static const GUID IID_IDXGIFactory4_  = {0x1bc6ea02,0xef36,0x464f,{0xbf,0x0c,0x21,0xca,0x39,0xe5,0x16,0x8a}};
static const GUID IID_IDXGIFactory5_  = {0x7632e1f5,0xee65,0x4dca,{0x87,0xfd,0x84,0xcd,0x75,0xf8,0x83,0x8d}};
static const GUID IID_IDXGIFactory6_  = {0xc1b6694f,0xff09,0x44a9,{0xb0,0x3c,0x77,0x90,0x0a,0x0a,0x1d,0x17}};
static const GUID IID_IDXGIFactory7_  = {0xa4966eed,0x76db,0x44da,{0x84,0xc1,0xee,0x9a,0x7a,0xfb,0x20,0xa8}};
static const GUID IID_IDXGIDeviceSubObject_ = {0x3d3e0379,0xf9de,0x4d58,{0xbb,0x6c,0x18,0xd6,0x29,0x92,0xf1,0xa6}};
static const GUID IID_IDXGISwapChain_ = {0x310d36a0,0xd2e7,0x4c0a,{0xaa,0x04,0x6a,0x9d,0x23,0xb8,0x88,0x6a}};
static const GUID IID_IDXGISwapChain1_= {0x790a45f7,0x0d42,0x4876,{0x98,0x3a,0x0a,0x55,0xcf,0xe6,0xf4,0xaa}};
static const GUID IID_IDXGISwapChain2_= {0xa8be2ac4,0x199f,0x4946,{0xb3,0x31,0x79,0x59,0x9f,0xb9,0x8d,0xe7}};
static const GUID IID_IDXGISwapChain3_= {0x94d99bdb,0xf1f8,0x4ab0,{0xb2,0x36,0x7d,0xa0,0x17,0x0e,0xda,0xb1}};
static const GUID IID_IDXGISwapChain4_= {0x3d585d5a,0xbd4a,0x489e,{0xb1,0xf4,0x3d,0xbc,0xb6,0x45,0x2f,0xfb}};

static int factory_iid_level(REFIID iid)
{
    if (guid_eq(iid,&IID_IUnknown_) || guid_eq(iid,&IID_IDXGIObject_) || guid_eq(iid,&IID_IDXGIFactory_)) return 0;
    if (guid_eq(iid,&IID_IDXGIFactory1_)) return 1;
    if (guid_eq(iid,&IID_IDXGIFactory2_)) return 2;
    if (guid_eq(iid,&IID_IDXGIFactory3_)) return 3;
    if (guid_eq(iid,&IID_IDXGIFactory4_)) return 4;
    if (guid_eq(iid,&IID_IDXGIFactory5_)) return 5;
    if (guid_eq(iid,&IID_IDXGIFactory6_)) return 6;
    if (guid_eq(iid,&IID_IDXGIFactory7_)) return 7;
    return -1;
}
static int swap_iid_level(REFIID iid)
{
    if (guid_eq(iid,&IID_IUnknown_) || guid_eq(iid,&IID_IDXGIObject_) || guid_eq(iid,&IID_IDXGIDeviceSubObject_) || guid_eq(iid,&IID_IDXGISwapChain_)) return 0;
    if (guid_eq(iid,&IID_IDXGISwapChain1_)) return 1;
    if (guid_eq(iid,&IID_IDXGISwapChain2_)) return 2;
    if (guid_eq(iid,&IID_IDXGISwapChain3_)) return 3;
    if (guid_eq(iid,&IID_IDXGISwapChain4_)) return 4;
    return -1;
}

#define MAX_FACTORY_PROXY 16
#define MAX_SWAP_PROXY 64

struct factory_proxy { void **vtbl; void *real; volatile LONG refs; volatile LONG used; int level; };
struct swap_proxy { void **vtbl; void *real; volatile LONG refs; volatile LONG used; int level; };
static struct factory_proxy g_fp[MAX_FACTORY_PROXY];
static struct swap_proxy g_sp[MAX_SWAP_PROXY];

static void *g_factory_vtbl[32];
static void *g_swap_vtbl[41];

#define REALVT(obj) (*(void***)(obj))
#define FP_REAL(p,i,type) ((type)REALVT((p)->real)[i])
#define SP_REAL(p,i,type) ((type)REALVT((p)->real)[i])

static ULONG real_addref(void *obj) { return ((ULONG (WINAPI*)(void*))REALVT(obj)[1])(obj); }
static ULONG real_release(void *obj) { return ((ULONG (WINAPI*)(void*))REALVT(obj)[2])(obj); }
static HRESULT real_qi(void *obj, REFIID iid, void **out) { return ((HRESULT (WINAPI*)(void*,REFIID,void**))REALVT(obj)[0])(obj,iid,out); }

static struct factory_proxy *wrap_factory(void *real);
static struct swap_proxy *wrap_swap(void *real);

/* ---------- Factory proxy ---------- */
static HRESULT WINAPI fp_QI(struct factory_proxy *p, REFIID iid, void **out)
{
    int req;
    if (!out) return E_FAIL;
    *out = 0;
    req = factory_iid_level(iid);
    if (req >= 0 && req <= p->level) {
        real_addref(p->real);
        atomic_inc(&p->refs);
        *out = p;
        return S_OK;
    }
    return real_qi(p->real, iid, out);
}
static ULONG WINAPI fp_AddRef(struct factory_proxy *p)
{
    real_addref(p->real);
    return (ULONG)atomic_inc(&p->refs);
}
static ULONG WINAPI fp_Release(struct factory_proxy *p)
{
    LONG n;
    real_release(p->real);
    n=atomic_dec(&p->refs);
    if (!n) { p->real=0; p->level=0; p->vtbl=0; atomic_cmpxchg(&p->used,0,1); }
    return (ULONG)(n<0?0:n);
}
static HRESULT WINAPI fp_SetPrivateData(struct factory_proxy*p, REFGUID g, UINT s, const void*d){return FP_REAL(p,3,HRESULT(WINAPI*)(void*,REFGUID,UINT,const void*))(p->real,g,s,d);} 
static HRESULT WINAPI fp_SetPrivateDataInterface(struct factory_proxy*p, REFGUID g, const void*u){return FP_REAL(p,4,HRESULT(WINAPI*)(void*,REFGUID,const void*))(p->real,g,u);} 
static HRESULT WINAPI fp_GetPrivateData(struct factory_proxy*p, REFGUID g, UINT*s, void*d){return FP_REAL(p,5,HRESULT(WINAPI*)(void*,REFGUID,UINT*,void*))(p->real,g,s,d);} 
static HRESULT WINAPI fp_GetParent(struct factory_proxy*p, REFIID iid, void**out)
{
    void *r=0; struct factory_proxy *w; HRESULT hr=FP_REAL(p,6,HRESULT(WINAPI*)(void*,REFIID,void**))(p->real,iid,&r);
    if(SUCCEEDED(hr)&&r&&out&&factory_iid_level(iid)>=0){w=wrap_factory(r);*out=w?(void*)w:r;} else if(out)*out=r; return hr;
} 
static HRESULT WINAPI fp_EnumAdapters(struct factory_proxy*p, UINT i, void**out){return FP_REAL(p,7,HRESULT(WINAPI*)(void*,UINT,void**))(p->real,i,out);} 
static HRESULT WINAPI fp_MakeWindowAssociation(struct factory_proxy*p, void*h, UINT f){return FP_REAL(p,8,HRESULT(WINAPI*)(void*,void*,UINT))(p->real,h,f);} 
static HRESULT WINAPI fp_GetWindowAssociation(struct factory_proxy*p, void**h){return FP_REAL(p,9,HRESULT(WINAPI*)(void*,void**))(p->real,h);} 
static HRESULT WINAPI fp_CreateSwapChain(struct factory_proxy*p, void*dev, void*desc, void**out)
{
    void *r=0; struct swap_proxy *w; HRESULT hr=FP_REAL(p,10,HRESULT(WINAPI*)(void*,void*,void*,void**))(p->real,dev,desc,&r);
    if (SUCCEEDED(hr)&&r&&out) { w=wrap_swap(r); *out=w?(void*)w:r; if(w) log_line("R6 wrapped IDXGISwapChain from CreateSwapChain"); }
    else if(out) *out=r;
    return hr;
}
static HRESULT WINAPI fp_CreateSoftwareAdapter(struct factory_proxy*p, HMODULE m, void**out){return FP_REAL(p,11,HRESULT(WINAPI*)(void*,HMODULE,void**))(p->real,m,out);} 
static HRESULT WINAPI fp_EnumAdapters1(struct factory_proxy*p, UINT i, void**out){return FP_REAL(p,12,HRESULT(WINAPI*)(void*,UINT,void**))(p->real,i,out);} 
static BOOL WINAPI fp_IsCurrent(struct factory_proxy*p){return FP_REAL(p,13,BOOL(WINAPI*)(void*))(p->real);} 
static BOOL WINAPI fp_IsWindowedStereoEnabled(struct factory_proxy*p){return FP_REAL(p,14,BOOL(WINAPI*)(void*))(p->real);} 
static HRESULT WINAPI fp_CreateSwapChainForHwnd(struct factory_proxy*p, void*dev, void*hwnd, const void*desc, const void*fs, void*restrict_out, void**out)
{
    void *r=0; struct swap_proxy *w; HRESULT hr=FP_REAL(p,15,HRESULT(WINAPI*)(void*,void*,void*,const void*,const void*,void*,void**))(p->real,dev,hwnd,desc,fs,restrict_out,&r);
    if(SUCCEEDED(hr)&&r&&out){w=wrap_swap(r);*out=w?(void*)w:r;if(w)log_line("R6 wrapped IDXGISwapChain from CreateSwapChainForHwnd");} else if(out)*out=r; return hr;
}
static HRESULT WINAPI fp_CreateSwapChainForCoreWindow(struct factory_proxy*p, void*dev, void*window, const void*desc, void*restrict_out, void**out)
{
    void *r=0; struct swap_proxy *w; HRESULT hr=FP_REAL(p,16,HRESULT(WINAPI*)(void*,void*,void*,const void*,void*,void**))(p->real,dev,window,desc,restrict_out,&r);
    if(SUCCEEDED(hr)&&r&&out){w=wrap_swap(r);*out=w?(void*)w:r;if(w)log_line("R6 wrapped IDXGISwapChain from CreateSwapChainForCoreWindow");} else if(out)*out=r; return hr;
}
static HRESULT WINAPI fp_GetSharedResourceAdapterLuid(struct factory_proxy*p, HANDLE h, LUID*l){return FP_REAL(p,17,HRESULT(WINAPI*)(void*,HANDLE,LUID*))(p->real,h,l);} 
static HRESULT WINAPI fp_RegisterStereoStatusWindow(struct factory_proxy*p, void*h, UINT m, DWORD*c){return FP_REAL(p,18,HRESULT(WINAPI*)(void*,void*,UINT,DWORD*))(p->real,h,m,c);} 
static HRESULT WINAPI fp_RegisterStereoStatusEvent(struct factory_proxy*p, HANDLE h, DWORD*c){return FP_REAL(p,19,HRESULT(WINAPI*)(void*,HANDLE,DWORD*))(p->real,h,c);} 
static void WINAPI fp_UnregisterStereoStatus(struct factory_proxy*p, DWORD c){FP_REAL(p,20,void(WINAPI*)(void*,DWORD))(p->real,c);} 
static HRESULT WINAPI fp_RegisterOcclusionStatusWindow(struct factory_proxy*p, void*h, UINT m, DWORD*c){return FP_REAL(p,21,HRESULT(WINAPI*)(void*,void*,UINT,DWORD*))(p->real,h,m,c);} 
static HRESULT WINAPI fp_RegisterOcclusionStatusEvent(struct factory_proxy*p, HANDLE h, DWORD*c){return FP_REAL(p,22,HRESULT(WINAPI*)(void*,HANDLE,DWORD*))(p->real,h,c);} 
static void WINAPI fp_UnregisterOcclusionStatus(struct factory_proxy*p, DWORD c){FP_REAL(p,23,void(WINAPI*)(void*,DWORD))(p->real,c);} 
static HRESULT WINAPI fp_CreateSwapChainForComposition(struct factory_proxy*p, void*dev, const void*desc, void*restrict_out, void**out)
{
    void *r=0; struct swap_proxy *w; HRESULT hr=FP_REAL(p,24,HRESULT(WINAPI*)(void*,void*,const void*,void*,void**))(p->real,dev,desc,restrict_out,&r);
    if(SUCCEEDED(hr)&&r&&out){w=wrap_swap(r);*out=w?(void*)w:r;if(w)log_line("R6 wrapped IDXGISwapChain from CreateSwapChainForComposition");} else if(out)*out=r; return hr;
}
static UINT WINAPI fp_GetCreationFlags(struct factory_proxy*p){return FP_REAL(p,25,UINT(WINAPI*)(void*))(p->real);} 
static HRESULT WINAPI fp_EnumAdapterByLuid(struct factory_proxy*p, LUID l, REFIID iid, void**out){return FP_REAL(p,26,HRESULT(WINAPI*)(void*,LUID,REFIID,void**))(p->real,l,iid,out);} 
static HRESULT WINAPI fp_EnumWarpAdapter(struct factory_proxy*p, REFIID iid, void**out){return FP_REAL(p,27,HRESULT(WINAPI*)(void*,REFIID,void**))(p->real,iid,out);} 
static HRESULT WINAPI fp_CheckFeatureSupport(struct factory_proxy*p, UINT feat, void*data, UINT sz){return FP_REAL(p,28,HRESULT(WINAPI*)(void*,UINT,void*,UINT))(p->real,feat,data,sz);} 
static HRESULT WINAPI fp_EnumAdapterByGpuPreference(struct factory_proxy*p, UINT i, int pref, REFIID iid, void**out){return FP_REAL(p,29,HRESULT(WINAPI*)(void*,UINT,int,REFIID,void**))(p->real,i,pref,iid,out);} 
static HRESULT WINAPI fp_RegisterAdaptersChangedEvent(struct factory_proxy*p, HANDLE h, DWORD*c){return FP_REAL(p,30,HRESULT(WINAPI*)(void*,HANDLE,DWORD*))(p->real,h,c);} 
static HRESULT WINAPI fp_UnregisterAdaptersChangedEvent(struct factory_proxy*p, DWORD c){return FP_REAL(p,31,HRESULT(WINAPI*)(void*,DWORD))(p->real,c);} 

/* ---------- Swapchain proxy ---------- */
static HRESULT WINAPI sp_QI(struct swap_proxy*p, REFIID iid, void**out)
{
    int req;
    if(!out)return E_FAIL; *out=0; req=swap_iid_level(iid);
    if(req>=0&&req<=p->level){real_addref(p->real);atomic_inc(&p->refs);*out=p;return S_OK;}
    return real_qi(p->real,iid,out);
}
static ULONG WINAPI sp_AddRef(struct swap_proxy*p){real_addref(p->real);return (ULONG)atomic_inc(&p->refs);} 
static ULONG WINAPI sp_Release(struct swap_proxy*p){LONG n;real_release(p->real);n=atomic_dec(&p->refs);if(!n){p->real=0;p->level=0;p->vtbl=0;atomic_cmpxchg(&p->used,0,1);}return (ULONG)(n<0?0:n);} 
static HRESULT WINAPI sp_SetPrivateData(struct swap_proxy*p,REFGUID g,UINT s,const void*d){return SP_REAL(p,3,HRESULT(WINAPI*)(void*,REFGUID,UINT,const void*))(p->real,g,s,d);} 
static HRESULT WINAPI sp_SetPrivateDataInterface(struct swap_proxy*p,REFGUID g,const void*u){return SP_REAL(p,4,HRESULT(WINAPI*)(void*,REFGUID,const void*))(p->real,g,u);} 
static HRESULT WINAPI sp_GetPrivateData(struct swap_proxy*p,REFGUID g,UINT*s,void*d){return SP_REAL(p,5,HRESULT(WINAPI*)(void*,REFGUID,UINT*,void*))(p->real,g,s,d);} 
static HRESULT WINAPI sp_GetParent(struct swap_proxy*p,REFIID iid,void**out)
{
    void *r=0; struct factory_proxy *w; HRESULT hr=SP_REAL(p,6,HRESULT(WINAPI*)(void*,REFIID,void**))(p->real,iid,&r);
    if(SUCCEEDED(hr)&&r&&out&&factory_iid_level(iid)>=0){w=wrap_factory(r);*out=w?(void*)w:r;} else if(out)*out=r; return hr;
} 
static HRESULT WINAPI sp_GetDevice(struct swap_proxy*p,REFIID iid,void**out){return SP_REAL(p,7,HRESULT(WINAPI*)(void*,REFIID,void**))(p->real,iid,out);} 
static HRESULT WINAPI sp_Present(struct swap_proxy*p,UINT sync,UINT flags){return SP_REAL(p,8,HRESULT(WINAPI*)(void*,UINT,UINT))(p->real,sync,flags);} 
static HRESULT WINAPI sp_GetBuffer(struct swap_proxy*p,UINT i,REFIID iid,void**out){return SP_REAL(p,9,HRESULT(WINAPI*)(void*,UINT,REFIID,void**))(p->real,i,iid,out);} 
static HRESULT WINAPI sp_SetFullscreenState(struct swap_proxy*p,BOOL f,void*out){return SP_REAL(p,10,HRESULT(WINAPI*)(void*,BOOL,void*))(p->real,f,out);} 
static HRESULT WINAPI sp_GetFullscreenState(struct swap_proxy*p,BOOL*f,void**out){return SP_REAL(p,11,HRESULT(WINAPI*)(void*,BOOL*,void**))(p->real,f,out);} 
static HRESULT WINAPI sp_GetDesc(struct swap_proxy*p,void*d){return SP_REAL(p,12,HRESULT(WINAPI*)(void*,void*))(p->real,d);} 
static HRESULT WINAPI sp_ResizeBuffers(struct swap_proxy*p,UINT c,UINT w,UINT h,int fmt,UINT flags){return SP_REAL(p,13,HRESULT(WINAPI*)(void*,UINT,UINT,UINT,int,UINT))(p->real,c,w,h,fmt,flags);} 
static HRESULT WINAPI sp_ResizeTarget(struct swap_proxy*p,const void*d){return SP_REAL(p,14,HRESULT(WINAPI*)(void*,const void*))(p->real,d);} 
static HRESULT WINAPI sp_GetContainingOutput(struct swap_proxy*p,void**out){return SP_REAL(p,15,HRESULT(WINAPI*)(void*,void**))(p->real,out);} 
static HRESULT WINAPI sp_GetFrameStatistics(struct swap_proxy*p,void*s){return SP_REAL(p,16,HRESULT(WINAPI*)(void*,void*))(p->real,s);} 
static HRESULT WINAPI sp_GetLastPresentCount(struct swap_proxy*p,UINT*c){return SP_REAL(p,17,HRESULT(WINAPI*)(void*,UINT*))(p->real,c);} 
static HRESULT WINAPI sp_GetDesc1(struct swap_proxy*p,void*d){return SP_REAL(p,18,HRESULT(WINAPI*)(void*,void*))(p->real,d);} 
static HRESULT WINAPI sp_GetFullscreenDesc(struct swap_proxy*p,void*d){return SP_REAL(p,19,HRESULT(WINAPI*)(void*,void*))(p->real,d);} 
static HRESULT WINAPI sp_GetHwnd(struct swap_proxy*p,void**h){return SP_REAL(p,20,HRESULT(WINAPI*)(void*,void**))(p->real,h);} 
static HRESULT WINAPI sp_GetCoreWindow(struct swap_proxy*p,REFIID iid,void**out){return SP_REAL(p,21,HRESULT(WINAPI*)(void*,REFIID,void**))(p->real,iid,out);} 
static HRESULT WINAPI sp_Present1(struct swap_proxy*p,UINT s,UINT f,const void*params){return SP_REAL(p,22,HRESULT(WINAPI*)(void*,UINT,UINT,const void*))(p->real,s,f,params);} 
static BOOL WINAPI sp_IsTemporaryMonoSupported(struct swap_proxy*p){return SP_REAL(p,23,BOOL(WINAPI*)(void*))(p->real);} 
static HRESULT WINAPI sp_GetRestrictToOutput(struct swap_proxy*p,void**out){return SP_REAL(p,24,HRESULT(WINAPI*)(void*,void**))(p->real,out);} 
static HRESULT WINAPI sp_SetBackgroundColor(struct swap_proxy*p,const void*c){return SP_REAL(p,25,HRESULT(WINAPI*)(void*,const void*))(p->real,c);} 
static HRESULT WINAPI sp_GetBackgroundColor(struct swap_proxy*p,void*c){return SP_REAL(p,26,HRESULT(WINAPI*)(void*,void*))(p->real,c);} 
static HRESULT WINAPI sp_SetRotation(struct swap_proxy*p,int r){return SP_REAL(p,27,HRESULT(WINAPI*)(void*,int))(p->real,r);} 
static HRESULT WINAPI sp_GetRotation(struct swap_proxy*p,int*r){return SP_REAL(p,28,HRESULT(WINAPI*)(void*,int*))(p->real,r);} 
static HRESULT WINAPI sp_SetSourceSize(struct swap_proxy*p,UINT w,UINT h){return SP_REAL(p,29,HRESULT(WINAPI*)(void*,UINT,UINT))(p->real,w,h);} 
static HRESULT WINAPI sp_GetSourceSize(struct swap_proxy*p,UINT*w,UINT*h){return SP_REAL(p,30,HRESULT(WINAPI*)(void*,UINT*,UINT*))(p->real,w,h);} 
static HRESULT WINAPI sp_SetMaximumFrameLatency(struct swap_proxy*p,UINT m){return SP_REAL(p,31,HRESULT(WINAPI*)(void*,UINT))(p->real,m);} 
static HRESULT WINAPI sp_GetMaximumFrameLatency(struct swap_proxy*p,UINT*m){return SP_REAL(p,32,HRESULT(WINAPI*)(void*,UINT*))(p->real,m);} 
static HANDLE WINAPI sp_GetFrameLatencyWaitableObject(struct swap_proxy*p){return SP_REAL(p,33,HANDLE(WINAPI*)(void*))(p->real);} 
static HRESULT WINAPI sp_SetMatrixTransform(struct swap_proxy*p,const void*m){return SP_REAL(p,34,HRESULT(WINAPI*)(void*,const void*))(p->real,m);} 
static HRESULT WINAPI sp_GetMatrixTransform(struct swap_proxy*p,void*m){return SP_REAL(p,35,HRESULT(WINAPI*)(void*,void*))(p->real,m);} 
static UINT WINAPI sp_GetCurrentBackBufferIndex(struct swap_proxy*p){return SP_REAL(p,36,UINT(WINAPI*)(void*))(p->real);} 
static HRESULT WINAPI sp_CheckColorSpaceSupport(struct swap_proxy*p,int c,UINT*s){return SP_REAL(p,37,HRESULT(WINAPI*)(void*,int,UINT*))(p->real,c,s);} 
static HRESULT WINAPI sp_SetColorSpace1(struct swap_proxy*p,int c){return SP_REAL(p,38,HRESULT(WINAPI*)(void*,int))(p->real,c);} 
static HRESULT WINAPI sp_ResizeBuffers1(struct swap_proxy*p,UINT n,UINT w,UINT h,int fmt,UINT flags,const UINT*masks,void*const*queues){return SP_REAL(p,39,HRESULT(WINAPI*)(void*,UINT,UINT,UINT,int,UINT,const UINT*,void*const*))(p->real,n,w,h,fmt,flags,masks,queues);} 
static HRESULT WINAPI sp_SetHDRMetaData(struct swap_proxy*p,int t,UINT sz,void*data){return SP_REAL(p,40,HRESULT(WINAPI*)(void*,int,UINT,void*))(p->real,t,sz,data);} 

static void init_vtables(void)
{
    g_factory_vtbl[0]=(void*)fp_QI; g_factory_vtbl[1]=(void*)fp_AddRef; g_factory_vtbl[2]=(void*)fp_Release;
    g_factory_vtbl[3]=(void*)fp_SetPrivateData; g_factory_vtbl[4]=(void*)fp_SetPrivateDataInterface; g_factory_vtbl[5]=(void*)fp_GetPrivateData; g_factory_vtbl[6]=(void*)fp_GetParent;
    g_factory_vtbl[7]=(void*)fp_EnumAdapters; g_factory_vtbl[8]=(void*)fp_MakeWindowAssociation; g_factory_vtbl[9]=(void*)fp_GetWindowAssociation; g_factory_vtbl[10]=(void*)fp_CreateSwapChain; g_factory_vtbl[11]=(void*)fp_CreateSoftwareAdapter;
    g_factory_vtbl[12]=(void*)fp_EnumAdapters1; g_factory_vtbl[13]=(void*)fp_IsCurrent; g_factory_vtbl[14]=(void*)fp_IsWindowedStereoEnabled; g_factory_vtbl[15]=(void*)fp_CreateSwapChainForHwnd; g_factory_vtbl[16]=(void*)fp_CreateSwapChainForCoreWindow;
    g_factory_vtbl[17]=(void*)fp_GetSharedResourceAdapterLuid; g_factory_vtbl[18]=(void*)fp_RegisterStereoStatusWindow; g_factory_vtbl[19]=(void*)fp_RegisterStereoStatusEvent; g_factory_vtbl[20]=(void*)fp_UnregisterStereoStatus;
    g_factory_vtbl[21]=(void*)fp_RegisterOcclusionStatusWindow; g_factory_vtbl[22]=(void*)fp_RegisterOcclusionStatusEvent; g_factory_vtbl[23]=(void*)fp_UnregisterOcclusionStatus; g_factory_vtbl[24]=(void*)fp_CreateSwapChainForComposition;
    g_factory_vtbl[25]=(void*)fp_GetCreationFlags; g_factory_vtbl[26]=(void*)fp_EnumAdapterByLuid; g_factory_vtbl[27]=(void*)fp_EnumWarpAdapter; g_factory_vtbl[28]=(void*)fp_CheckFeatureSupport; g_factory_vtbl[29]=(void*)fp_EnumAdapterByGpuPreference;
    g_factory_vtbl[30]=(void*)fp_RegisterAdaptersChangedEvent; g_factory_vtbl[31]=(void*)fp_UnregisterAdaptersChangedEvent;

    g_swap_vtbl[0]=(void*)sp_QI; g_swap_vtbl[1]=(void*)sp_AddRef; g_swap_vtbl[2]=(void*)sp_Release; g_swap_vtbl[3]=(void*)sp_SetPrivateData; g_swap_vtbl[4]=(void*)sp_SetPrivateDataInterface; g_swap_vtbl[5]=(void*)sp_GetPrivateData; g_swap_vtbl[6]=(void*)sp_GetParent; g_swap_vtbl[7]=(void*)sp_GetDevice;
    g_swap_vtbl[8]=(void*)sp_Present; g_swap_vtbl[9]=(void*)sp_GetBuffer; g_swap_vtbl[10]=(void*)sp_SetFullscreenState; g_swap_vtbl[11]=(void*)sp_GetFullscreenState; g_swap_vtbl[12]=(void*)sp_GetDesc; g_swap_vtbl[13]=(void*)sp_ResizeBuffers; g_swap_vtbl[14]=(void*)sp_ResizeTarget; g_swap_vtbl[15]=(void*)sp_GetContainingOutput; g_swap_vtbl[16]=(void*)sp_GetFrameStatistics; g_swap_vtbl[17]=(void*)sp_GetLastPresentCount;
    g_swap_vtbl[18]=(void*)sp_GetDesc1; g_swap_vtbl[19]=(void*)sp_GetFullscreenDesc; g_swap_vtbl[20]=(void*)sp_GetHwnd; g_swap_vtbl[21]=(void*)sp_GetCoreWindow; g_swap_vtbl[22]=(void*)sp_Present1; g_swap_vtbl[23]=(void*)sp_IsTemporaryMonoSupported; g_swap_vtbl[24]=(void*)sp_GetRestrictToOutput; g_swap_vtbl[25]=(void*)sp_SetBackgroundColor; g_swap_vtbl[26]=(void*)sp_GetBackgroundColor; g_swap_vtbl[27]=(void*)sp_SetRotation; g_swap_vtbl[28]=(void*)sp_GetRotation;
    g_swap_vtbl[29]=(void*)sp_SetSourceSize; g_swap_vtbl[30]=(void*)sp_GetSourceSize; g_swap_vtbl[31]=(void*)sp_SetMaximumFrameLatency; g_swap_vtbl[32]=(void*)sp_GetMaximumFrameLatency; g_swap_vtbl[33]=(void*)sp_GetFrameLatencyWaitableObject; g_swap_vtbl[34]=(void*)sp_SetMatrixTransform; g_swap_vtbl[35]=(void*)sp_GetMatrixTransform; g_swap_vtbl[36]=(void*)sp_GetCurrentBackBufferIndex; g_swap_vtbl[37]=(void*)sp_CheckColorSpaceSupport; g_swap_vtbl[38]=(void*)sp_SetColorSpace1; g_swap_vtbl[39]=(void*)sp_ResizeBuffers1; g_swap_vtbl[40]=(void*)sp_SetHDRMetaData;
}

static int upgrade_factory_real(void **preal)
{
    static const GUID *ids[7]={&IID_IDXGIFactory7_,&IID_IDXGIFactory6_,&IID_IDXGIFactory5_,&IID_IDXGIFactory4_,&IID_IDXGIFactory3_,&IID_IDXGIFactory2_,&IID_IDXGIFactory1_};
    static const int levels[7]={7,6,5,4,3,2,1};
    int i; void *q=0;
    for(i=0;i<7;i++) if(SUCCEEDED(real_qi(*preal,ids[i],&q))&&q){real_release(*preal);*preal=q;return levels[i];}
    return 0;
}
static int upgrade_swap_real(void **preal)
{
    static const GUID *ids[4]={&IID_IDXGISwapChain4_,&IID_IDXGISwapChain3_,&IID_IDXGISwapChain2_,&IID_IDXGISwapChain1_};
    static const int levels[4]={4,3,2,1};
    int i; void *q=0;
    for(i=0;i<4;i++) if(SUCCEEDED(real_qi(*preal,ids[i],&q))&&q){real_release(*preal);*preal=q;return levels[i];}
    return 0;
}
static struct factory_proxy *wrap_factory(void *real)
{
    int i, level;
    if(!real)return 0;
    level=upgrade_factory_real(&real);
    for(i=0;i<MAX_FACTORY_PROXY;i++) if(atomic_cmpxchg(&g_fp[i].used,1,0)==0){g_fp[i].vtbl=g_factory_vtbl;g_fp[i].real=real;g_fp[i].refs=1;g_fp[i].level=level;log_line("R6 factory proxy created");return &g_fp[i];}
    log_line("ERROR R6 factory proxy pool exhausted"); return 0;
}
static struct swap_proxy *wrap_swap(void *real)
{
    int i, level;
    if(!real)return 0;
    level=upgrade_swap_real(&real);
    for(i=0;i<MAX_SWAP_PROXY;i++) if(atomic_cmpxchg(&g_sp[i].used,1,0)==0){g_sp[i].vtbl=g_swap_vtbl;g_sp[i].real=real;g_sp[i].refs=1;g_sp[i].level=level;log_line("R6 swapchain proxy created");return &g_sp[i];}
    log_line("ERROR R6 swap proxy pool exhausted"); return 0;
}

static void ensure_real(void)
{
    if(g_real_mod)return;
    g_real_mod=LoadLibraryW(real_dxgi_name);
    if(!g_real_mod){log_line("ERROR R6 loading dxgi_d3dmetal_real.dll");return;}
    g_CreateDXGIFactory=(HRESULT(WINAPI*)(REFIID,void**))GetProcAddress(g_real_mod,"CreateDXGIFactory");
    g_CreateDXGIFactory1=(HRESULT(WINAPI*)(REFIID,void**))GetProcAddress(g_real_mod,"CreateDXGIFactory1");
    g_CreateDXGIFactory2=(HRESULT(WINAPI*)(UINT,REFIID,void**))GetProcAddress(g_real_mod,"CreateDXGIFactory2");
    log_line("R6 real D3DMetal DXGI loaded");
}

__declspec(dllexport) HRESULT WINAPI CreateDXGIFactory(REFIID iid, void **out)
{
    HRESULT hr; void *real=0; struct factory_proxy *p;
    ensure_real(); if(!g_CreateDXGIFactory)return E_FAIL; hr=g_CreateDXGIFactory(iid,&real); if(!SUCCEEDED(hr)||!real){if(out)*out=real;return hr;}
    p=wrap_factory(real); if(!p){if(out)*out=real;return hr;} if(out)*out=p; return hr;
}
__declspec(dllexport) HRESULT WINAPI CreateDXGIFactory1(REFIID iid, void **out)
{
    HRESULT hr; void *real=0; struct factory_proxy *p;
    ensure_real(); if(!g_CreateDXGIFactory1)return E_FAIL; hr=g_CreateDXGIFactory1(iid,&real); if(!SUCCEEDED(hr)||!real){if(out)*out=real;return hr;}
    p=wrap_factory(real); if(!p){if(out)*out=real;return hr;} if(out)*out=p; return hr;
}
__declspec(dllexport) HRESULT WINAPI CreateDXGIFactory2(UINT flags, REFIID iid, void **out)
{
    HRESULT hr; void *real=0; struct factory_proxy *p;
    ensure_real(); if(!g_CreateDXGIFactory2)return E_FAIL; hr=g_CreateDXGIFactory2(flags,iid,&real); if(!SUCCEEDED(hr)||!real){if(out)*out=real;return hr;}
    p=wrap_factory(real); if(!p){if(out)*out=real;return hr;} if(out)*out=p; return hr;
}

BOOL WINAPI DllMain(HMODULE module, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if(reason==DLL_PROCESS_ATTACH){DisableThreadLibraryCalls(module);init_vtables();log_line("R6 dxgi object proxy attached");ensure_real();}
    return TRUE;
}
