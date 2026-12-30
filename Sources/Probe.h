// Shared C struct layouts. Sources/Probe.swift fills them in. The Swift app
// imports them, and blood/core/src/probe.blood mirrors them with @repr(C).
#pragma once
#include <stdint.h>

typedef struct {
    uint64_t busy, kernel, idle, used, wired, compressed, total, swap, freeDisk, diskSize;
    int battery, charging, plugged;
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

typedef struct {
    uint64_t registryID, readBytes, writeBytes, size;
    char name[64];
} DeviceStats;
