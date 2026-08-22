#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <mach/host_info.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/processor_info.h>
#include <mach/vm_statistics.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <unistd.h>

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

typedef struct CpuTicks {
    uint64_t user;
    uint64_t system;
    uint64_t nice;
    uint64_t idle;
} CpuTicks;

static volatile sig_atomic_t g_stop = 0;
static CpuTicks g_prev[MAX_CPUS];
static int g_have_prev = 0;
static io_service_t g_agx = IO_OBJECT_NULL;

static void on_signal(int sig)
{
    (void)sig;
    g_stop = 1;
}

static uint64_t now_ns(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (uint64_t)tv.tv_sec * 1000000000ull +
           (uint64_t)tv.tv_usec * 1000ull;
}

static int cf_u64(CFTypeRef obj, uint64_t *out)
{
    if (!obj || !out || CFGetTypeID(obj) != CFNumberGetTypeID())
        return 0;

    int64_t v = 0;
    if (!CFNumberGetValue((CFNumberRef)obj, kCFNumberSInt64Type, &v))
        return 0;

    if (v < 0)
        return 0;

    *out = (uint64_t)v;
    return 1;
}

static int gpu_open_service(void)
{
    if (g_agx != IO_OBJECT_NULL)
        return 1;

    CFMutableDictionaryRef matching = IOServiceMatching("AGXAccelerator");
    if (!matching)
        return 0;

    g_agx = IOServiceGetMatchingService(kIOMainPortDefault, matching);
    return g_agx != IO_OBJECT_NULL;
}

static int sample_gpu_iokit(TelemetrySnapshot *s)
{
    if (!gpu_open_service())
        return 0;

    CFTypeRef prop = IORegistryEntryCreateCFProperty(
        g_agx,
        CFSTR("PerformanceStatistics"),
        kCFAllocatorDefault,
        0);

    if (!prop) {
        IOObjectRelease(g_agx);
        g_agx = IO_OBJECT_NULL;

        if (!gpu_open_service())
            return 0;

        prop = IORegistryEntryCreateCFProperty(
            g_agx,
            CFSTR("PerformanceStatistics"),
            kCFAllocatorDefault,
            0);
    }

    if (!prop)
        return 0;

    if (CFGetTypeID(prop) != CFDictionaryGetTypeID()) {
        CFRelease(prop);
        return 0;
    }

    CFDictionaryRef d = (CFDictionaryRef)prop;

    uint64_t util = 0;
    uint64_t alloc = 0;
    uint64_t inuse = 0;

    int got_util = cf_u64(
        CFDictionaryGetValue(d, CFSTR("Device Utilization %")),
        &util);

    int got_alloc = cf_u64(
        CFDictionaryGetValue(d, CFSTR("Alloc system memory")),
        &alloc);

    int got_inuse = cf_u64(
        CFDictionaryGetValue(d, CFSTR("In use system memory")),
        &inuse);

    CFRelease(prop);

    if (got_util) {
        if (util > 100) util = 100;
        s->gpu_util_pct = (double)util;
    }

    if (got_alloc)
        s->gpu_alloc_bytes = alloc;

    if (got_inuse)
        s->gpu_inuse_bytes = inuse;

    return got_util || got_alloc || got_inuse;
}

static void sample_cpu(TelemetrySnapshot *s)
{
    natural_t cpu_count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t info_count = 0;

    kern_return_t kr = host_processor_info(
        mach_host_self(),
        PROCESSOR_CPU_LOAD_INFO,
        &cpu_count,
        &info,
        &info_count);

    if (kr != KERN_SUCCESS || !info)
        return;

    if (cpu_count > MAX_CPUS)
        cpu_count = MAX_CPUS;

    s->cpu_count = (uint32_t)cpu_count;

    processor_cpu_load_info_data_t *load =
        (processor_cpu_load_info_data_t *)info;

    uint64_t total_busy_delta = 0;
    uint64_t total_all_delta = 0;

    for (natural_t i = 0; i < cpu_count; ++i) {
        CpuTicks cur;
        cur.user   = load[i].cpu_ticks[CPU_STATE_USER];
        cur.system = load[i].cpu_ticks[CPU_STATE_SYSTEM];
        cur.nice   = load[i].cpu_ticks[CPU_STATE_NICE];
        cur.idle   = load[i].cpu_ticks[CPU_STATE_IDLE];

        if (g_have_prev) {
            uint64_t du = cur.user   - g_prev[i].user;
            uint64_t ds = cur.system - g_prev[i].system;
            uint64_t dn = cur.nice   - g_prev[i].nice;
            uint64_t di = cur.idle   - g_prev[i].idle;

            uint64_t busy = du + ds + dn;
            uint64_t all = busy + di;

            double pct = all
                ? 100.0 * (double)busy / (double)all
                : 0.0;

            if (pct < 0.0) pct = 0.0;
            if (pct > 100.0) pct = 100.0;

            s->cpu_core_pct[i] = pct;
            total_busy_delta += busy;
            total_all_delta += all;
        }

        g_prev[i] = cur;
    }

    if (g_have_prev && total_all_delta) {
        s->cpu_total_pct =
            100.0 * (double)total_busy_delta /
            (double)total_all_delta;

        if (s->cpu_total_pct < 0.0)
            s->cpu_total_pct = 0.0;
        if (s->cpu_total_pct > 100.0)
            s->cpu_total_pct = 100.0;
    }

    g_have_prev = 1;

    vm_deallocate(
        mach_task_self(),
        (vm_address_t)info,
        (vm_size_t)info_count * sizeof(integer_t));
}

static double detect_cpu_frequency_mhz(void)
{
    uint64_t hz = 0;
    size_t sz = sizeof(hz);

    if (sysctlbyname("hw.cpufrequency", &hz, &sz, NULL, 0) == 0 && hz)
        return (double)hz / 1000000.0;

    hz = 0;
    sz = sizeof(hz);
    if (sysctlbyname("hw.cpufrequency_max", &hz, &sz, NULL, 0) == 0 && hz)
        return (double)hz / 1000000.0;

    char brand[256] = {0};
    sz = sizeof(brand);

    if (sysctlbyname("machdep.cpu.brand_string",
                     brand, &sz, NULL, 0) == 0) {
        if (strstr(brand, "Apple M5 Pro"))
            return 4600.0;
    }

    return 0.0;
}

static void sample_ram(TelemetrySnapshot *s)
{
    uint64_t memsize = 0;
    size_t sz = sizeof(memsize);

    if (sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0) == 0)
        s->ram_total_bytes = memsize;

    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;

    if (host_statistics64(
            mach_host_self(),
            HOST_VM_INFO64,
            (host_info64_t)&vm,
            &count) == KERN_SUCCESS) {

        vm_size_t page = 0;
        host_page_size(mach_host_self(), &page);

        uint64_t used_pages =
            (uint64_t)vm.active_count +
            (uint64_t)vm.inactive_count +
            (uint64_t)vm.wire_count +
            (uint64_t)vm.compressor_page_count;

        s->ram_used_bytes =
            used_pages * (uint64_t)page;

        if (s->ram_total_bytes &&
            s->ram_used_bytes > s->ram_total_bytes) {
            s->ram_used_bytes = s->ram_total_bytes;
        }
    }
}

/*
  This file is an IPC snapshot, not durable user data.
  Atomic rename prevents torn reads; fsync is intentionally omitted so
  PerfMon telemetry never forces storage flushes twice per second.
*/
static int write_atomic(const char *path,
                        const TelemetrySnapshot *s)
{
    char tmp[4096];
    snprintf(tmp, sizeof(tmp), "%s.tmp", path);

    FILE *f = fopen(tmp, "wb");
    if (!f)
        return 0;

    size_t wrote = fwrite(s, 1, sizeof(*s), f);

    if (fclose(f) != 0 || wrote != sizeof(*s)) {
        unlink(tmp);
        return 0;
    }

    if (rename(tmp, path) != 0) {
        unlink(tmp);
        return 0;
    }

    return 1;
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr,
                "usage: %s /path/to/telemetry.bin\n",
                argv[0]);
        return 2;
    }

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);
    signal(SIGHUP, on_signal);

    fprintf(stderr,
            "PerfMonCompat telemetry helper R1.7 starting "
            "(direct IOKit AGX, no ioreg subprocess)\n");
    fflush(stderr);

    const char *out = argv[1];
    double cpu_freq = detect_cpu_frequency_mhz();

    TelemetrySnapshot last_gpu;
    memset(&last_gpu, 0, sizeof(last_gpu));

    unsigned tick = 0;

    while (!g_stop) {
        TelemetrySnapshot s;
        memset(&s, 0, sizeof(s));

        s.magic = PMON_MAGIC;
        s.version = PMON_VERSION;
        s.timestamp_ns = now_ns();
        s.cpu_performance_pct = 100.0;
        s.cpu_frequency_mhz = cpu_freq;

        sample_cpu(&s);
        sample_ram(&s);

        /*
          One direct IOKit GPU sample per second is enough for Steam's
          performance overlay and keeps host telemetry work tiny.
          The intervening 500 ms snapshot reuses the last GPU sample.
        */
        if ((tick % 2u) == 0u ||
            last_gpu.gpu_alloc_bytes == 0) {

            if (sample_gpu_iokit(&s)) {
                last_gpu.gpu_util_pct = s.gpu_util_pct;
                last_gpu.gpu_alloc_bytes = s.gpu_alloc_bytes;
                last_gpu.gpu_inuse_bytes = s.gpu_inuse_bytes;
            } else {
                s.gpu_util_pct = last_gpu.gpu_util_pct;
                s.gpu_alloc_bytes = last_gpu.gpu_alloc_bytes;
                s.gpu_inuse_bytes = last_gpu.gpu_inuse_bytes;
            }
        } else {
            s.gpu_util_pct = last_gpu.gpu_util_pct;
            s.gpu_alloc_bytes = last_gpu.gpu_alloc_bytes;
            s.gpu_inuse_bytes = last_gpu.gpu_inuse_bytes;
        }

        if (!write_atomic(out, &s)) {
            fprintf(stderr,
                    "warning: failed to publish telemetry snapshot\n");
            fflush(stderr);
        }

        ++tick;
        usleep(500000);
    }

    if (g_agx != IO_OBJECT_NULL) {
        IOObjectRelease(g_agx);
        g_agx = IO_OBJECT_NULL;
    }

    fprintf(stderr,
            "PerfMonCompat telemetry helper R1.7 exiting\n");
    fflush(stderr);

    return 0;
}
