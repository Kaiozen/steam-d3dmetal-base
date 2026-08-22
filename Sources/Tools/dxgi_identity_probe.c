#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <dxgi.h>
#include <stdio.h>
#include <stdint.h>

int main(void)
{
    IDXGIFactory *factory = NULL;
    IDXGIAdapter *adapter = NULL;
    HRESULT hr = CreateDXGIFactory(&IID_IDXGIFactory, (void **)&factory);

    if (FAILED(hr) || !factory) {
        printf("ERROR=CreateDXGIFactory:0x%08lX\n", (unsigned long)hr);
        return 1;
    }

    hr = IDXGIFactory_EnumAdapters(factory, 0, &adapter);
    if (FAILED(hr) || !adapter) {
        printf("ERROR=EnumAdapters:0x%08lX\n", (unsigned long)hr);
        IDXGIFactory_Release(factory);
        return 2;
    }

    DXGI_ADAPTER_DESC d;
    ZeroMemory(&d, sizeof(d));
    hr = IDXGIAdapter_GetDesc(adapter, &d);

    if (FAILED(hr)) {
        printf("ERROR=GetDesc:0x%08lX\n", (unsigned long)hr);
        IDXGIAdapter_Release(adapter);
        IDXGIFactory_Release(factory);
        return 3;
    }

    printf("LUID=%08X %08X\n",
           (uint32_t)d.AdapterLuid.HighPart,
           (uint32_t)d.AdapterLuid.LowPart);
    printf("DEDICATED=%llu\n", (unsigned long long)d.DedicatedVideoMemory);
    printf("SHARED=%llu\n", (unsigned long long)d.SharedSystemMemory);

    IDXGIAdapter_Release(adapter);
    IDXGIFactory_Release(factory);
    return 0;
}
