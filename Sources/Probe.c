#include "Probe.h"
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <net/if.h>
#include <net/if_types.h>
#include <net/route.h>
#include <stdlib.h>
#include <string.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>

static void battery(SystemStats *s) {
    s->battery = -1;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return;
    CFArrayRef list = IOPSCopyPowerSourcesList(info);
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        CFDictionaryRef d = IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(list, i));
        if (!d) continue;
        CFStringRef type = CFDictionaryGetValue(d, CFSTR(kIOPSTypeKey));
        if (!type || !CFEqual(type, CFSTR(kIOPSInternalBatteryType))) continue;
        CFNumberRef now = CFDictionaryGetValue(d, CFSTR(kIOPSCurrentCapacityKey));
        CFNumberRef max = CFDictionaryGetValue(d, CFSTR(kIOPSMaxCapacityKey));
        int a = 0, b = 0;
        if (now && max && CFNumberGetValue(now,kCFNumberIntType,&a) &&
            CFNumberGetValue(max,kCFNumberIntType,&b) && b > 0 && a >= 0 && a <= b)
            s->battery = (100*a + b/2)/b;
        s->charging = CFDictionaryGetValue(d, CFSTR(kIOPSIsChargingKey)) == kCFBooleanTrue;
        CFStringRef state = CFDictionaryGetValue(d, CFSTR(kIOPSPowerSourceStateKey));
        s->plugged = state && CFEqual(state, CFSTR(kIOPSACPowerValue));
        break;
    }
    if (list) CFRelease(list);
    CFRelease(info);
}

SystemStats systemStats(void) {
    SystemStats s = { .swap = UINT64_MAX };
    host_t host = mach_host_self();
    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &n) == KERN_SUCCESS) {
        s.busy = (uint64_t)cpu.cpu_ticks[CPU_STATE_USER] + cpu.cpu_ticks[CPU_STATE_SYSTEM]
            + cpu.cpu_ticks[CPU_STATE_NICE];
        s.kernel = cpu.cpu_ticks[CPU_STATE_SYSTEM];
        s.idle = cpu.cpu_ticks[CPU_STATE_IDLE];
    }
    vm_statistics64_data_t vm;
    n = HOST_VM_INFO64_COUNT;
    size_t len = sizeof s.total;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &n) == KERN_SUCCESS) {
        sysctlbyname("hw.memsize", &s.total, &len, NULL, 0);
        uint64_t anon = vm.internal_page_count;
        if (anon >= vm.purgeable_count) anon -= vm.purgeable_count;
        s.wired = vm.wire_count * vm_page_size;
        s.compressed = vm.compressor_page_count * vm_page_size;
        s.used = (anon + vm.wire_count + vm.compressor_page_count) * vm_page_size;
    }
    mach_port_deallocate(mach_task_self(), host);
    struct xsw_usage swap;
    len = sizeof swap;
    if (!sysctlbyname("vm.swapusage", &swap, &len, NULL, 0)) s.swap = swap.xsu_used;
    len = sizeof s.pressure;
    sysctlbyname("kern.memorystatus_vm_pressure_level", &s.pressure, &len, NULL, 0);
    struct statfs fs;
    if (!statfs("/System/Volumes/Data", &fs) || !statfs("/", &fs)) {
        s.freeDisk = fs.f_bavail * fs.f_bsize;
        s.diskSize = fs.f_blocks * fs.f_bsize;
    }
    battery(&s);
    return s;
}

double secondsPerTick(void) {
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    return (double)t.numer / t.denom / 1e9;
}

int taskStats(TaskStats *rows, int capacity, int *visible) {
    int pids[8192], count = proc_listallpids(pids, sizeof pids), n = 0;
    *visible = count;
    for (int i = 0; i < count && i < 8192 && n < capacity; i++) {
        struct rusage_info_v4 r;
        if (pids[i] <= 0 || proc_pid_rusage(pids[i], RUSAGE_INFO_V4, (rusage_info_t*)&r)) continue;
        TaskStats *row = rows + n++;
        row->pid = pids[i];
        row->birth = r.ri_proc_start_abstime;
        row->cpu = r.ri_user_time + r.ri_system_time;
        row->footprint = r.ri_phys_footprint;
        row->readBytes = r.ri_diskio_bytesread;
        row->writeBytes = r.ri_diskio_byteswritten;
        row->name[0] = 0;
        proc_name(pids[i], row->name, sizeof row->name);
    }
    return n;
}

int linkStats(LinkStats *rows, int capacity) {
    int mib[] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t size = 0;
    if (sysctl(mib,6,NULL,&size,NULL,0) || !size) return -1;
    char *buf = malloc(size);
    if (!buf || sysctl(mib,6,buf,&size,NULL,0)) { free(buf); return -1; }
    int n = 0;
    for (size_t i = 0; i + sizeof(struct if_msghdr) <= size && n < capacity;) {
        struct if_msghdr2 *m = (void *)(buf+i);
        if (!m->ifm_msglen || i + m->ifm_msglen > size) break;
        i += m->ifm_msglen;
        if (m->ifm_type != RTM_IFINFO2 || m->ifm_msglen < sizeof *m ||
            m->ifm_data.ifi_type != IFT_ETHER || !(m->ifm_flags & IFF_UP)) continue;
        char name[IF_NAMESIZE];
        if (!if_indextoname(m->ifm_index,name) || strncmp(name,"en",2)) continue;
        strlcpy(rows[n].name,name,sizeof rows[n].name);
        rows[n].incoming = m->ifm_data.ifi_ibytes;
        rows[n++].outgoing = m->ifm_data.ifi_obytes;
    }
    free(buf);
    return n;
}

#include <IOKit/IOKitLib.h>

static bool number(CFTypeRef value, uint64_t *out) {
    return value && CFGetTypeID(value) == CFNumberGetTypeID()
        && CFNumberGetValue(value, kCFNumberSInt64Type, out);
}

// Match the driver once per disk, not each APFS volume or partition.
int deviceStats(DeviceStats *rows, int capacity) {
    io_iterator_t drivers;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"), &drivers) != KERN_SUCCESS) return -1;
    int count = 0;
    io_registry_entry_t driver;
    while (count < capacity && (driver = IOIteratorNext(drivers))) {
        DeviceStats row = {0};
        CFTypeRef stats = IORegistryEntryCreateCFProperty(driver, CFSTR("Statistics"), NULL, 0);
        bool valid = stats && CFGetTypeID(stats) == CFDictionaryGetTypeID()
            && number(CFDictionaryGetValue(stats, CFSTR("Bytes (Read)")), &row.readBytes)
            && number(CFDictionaryGetValue(stats, CFSTR("Bytes (Write)")), &row.writeBytes);
        if (stats) CFRelease(stats);
        io_iterator_t media;
        if (valid && IORegistryEntryGetChildIterator(driver, kIOServicePlane, &media) == KERN_SUCCESS) {
            io_registry_entry_t child;
            while ((child = IOIteratorNext(media))) {
                int before = count;
                CFTypeRef name = IORegistryEntryCreateCFProperty(child, CFSTR("BSD Name"), NULL, 0);
                if (name && CFGetTypeID(name) == CFStringGetTypeID()
                    && IORegistryEntryGetRegistryEntryID(child, &row.registryID) == KERN_SUCCESS
                    && CFStringGetCString(name, row.name, sizeof row.name, kCFStringEncodingUTF8)) {
                    CFTypeRef size = IORegistryEntryCreateCFProperty(child, CFSTR("Size"), NULL, 0);
                    if (size) { number(size, &row.size); CFRelease(size); }
                    rows[count++] = row;
                }
                if (name) CFRelease(name);
                IOObjectRelease(child);
                if (count != before) break;
            }
            IOObjectRelease(media);
        }
        IOObjectRelease(driver);
    }
    IOObjectRelease(drivers);
    return count;
}
