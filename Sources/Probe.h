#pragma once
#include <stdint.h>

typedef struct {
    uint64_t busy, kernel, idle, used, wired, compressed, total, swap, freeDisk, diskSize;
    int pressure, battery, charging, plugged;
} SystemStats;

typedef struct {
    int pid;
    uint64_t birth, cpu, footprint, readBytes, writeBytes;
    char name[128];
} TaskStats;

typedef struct {
    char name[32];
    uint64_t incoming, outgoing;
} LinkStats;

SystemStats systemStats(void);
int taskStats(TaskStats *rows, int capacity, int *visible);
int linkStats(LinkStats *rows, int capacity);
double secondsPerTick(void);

typedef struct {
    uint64_t registryID, readBytes, writeBytes, size;
    char name[64];
} DeviceStats;

int deviceStats(DeviceStats *rows, int capacity);
