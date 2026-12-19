#include "../Sources/Probe.h"
#include <stdio.h>
#include <libproc.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <mach/mach_time.h>

static TaskStats findLilt(void) {
    static TaskStats tasks[8192];
    int visible;
    int count = taskStats(tasks,8192,&visible);
    for(int i=0;i<count;i++) if (!strcmp(tasks[i].name,"Lilt")) return tasks[i];
    fprintf(stderr,"Launch Lilt first.\n");
    exit(1);
}

static uint64_t childTicks(int pid) {
    struct rusage_info_v4 sample;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t*)&sample)) exit(1);
    return sample.ri_child_user_time + sample.ri_child_system_time;
}

int main(void) {
    TaskStats a = findLilt();
    uint64_t children = childTicks(a.pid);
    uint64_t start = mach_absolute_time();
    sleep(90);
    TaskStats b = findLilt();
    if (a.birth != b.birth || a.pid != b.pid || b.cpu < a.cpu) return 1;
    double usage = 100.0*(b.cpu-a.cpu)/(mach_absolute_time()-start);
    printf("90-second CPU %.3f%% of one core, footprint %.1f MiB\n",usage,b.footprint/1048576.);
    double helpers = 100.0*(childTicks(b.pid)-children)/(mach_absolute_time()-start);
    printf("Exited children %.3f%%, combined %.3f%% of one core\n",helpers,usage+helpers);
    return usage + helpers > 1;
}
