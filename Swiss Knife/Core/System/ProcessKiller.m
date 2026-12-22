#import "ProcessKiller.h"

#import <sys/sysctl.h>
#import <sys/types.h>
#import <signal.h>
#import <unistd.h>
#import <stdlib.h>
#import <string.h>

BOOL SKKillProcessNamed(NSString *name, int signal)
{
    const char *target = name.UTF8String;
    if (!target || !*target) return NO;

    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t length = 0;
    if (sysctl(mib, 4, NULL, &length, NULL, 0) != 0 || length == 0) {
        return NO;
    }

    struct kinfo_proc *processes = malloc(length);
    if (!processes) return NO;

    BOOL killedAny = NO;
    if (sysctl(mib, 4, processes, &length, NULL, 0) == 0) {
        int count = (int)(length / sizeof(struct kinfo_proc));
        pid_t selfPID = getpid();
        for (int i = 0; i < count; i++) {
            const char *comm = processes[i].kp_proc.p_comm;
            if (strncmp(comm, target, sizeof(processes[i].kp_proc.p_comm)) != 0) continue;
            pid_t pid = processes[i].kp_proc.p_pid;
            if (pid <= 1 || pid == selfPID) continue;
            if (kill(pid, signal) == 0) {
                killedAny = YES;
            }
        }
    }

    free(processes);
    return killedAny;
}
