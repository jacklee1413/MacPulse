#pragma once
typedef struct { double privateGB, wiredGB, compressedGB; } PulseMemoryData;
typedef struct {
    double peak, median, cpu, ramGB, gpu;
    double rpm1, target1, rpm2, target2;
    double cpuW, gpuW, systemW;
    int sensorCount, fans, thermal, external, charging, lidClosed;
    double cpuPeak, gpuPeak;
    int gpuState;
    double cpuMean, gpuMean, batteryMean, batteryPercent;
    int cpuSensors, gpuSensors, batterySensors;
    double leftDuctC, rightDuctC;
    PulseMemoryData memory;
} PulseData;
PulseData pulseSample(void);
PulseData pulseDashboardSample(void);
double usage(void), ram(void);

// A negative reading is unavailable. Zero MHz denotes a fully idle GPU.
typedef struct {
    double seconds, activeMHz, limitedSeconds;
    int primary;
} GPUClockData;
GPUClockData gpuClockRead(void);
void gpuClockReset(void);
GPUClockData gpuClockEvaluate(double seconds, const long long *ticks, const double *table,
                              long long limited, long long normal, long long off);

// Active residency is weighted by core time. Trigger counters may overlap.
typedef struct { double weightedMHz; long long activeTicks; } CPUCoreSample;
typedef struct { long long inactive, active; } CPUTrigger;
typedef struct {
    double seconds, activeMHz, performanceMHz, superMHz, limitedSeconds, upperSeconds;
    int performanceCores, superCores;
} CPUClockData;
CPUClockData cpuClockRead(void);
void cpuClockReset(void);
CPUCoreSample cpuCoreEvaluate(double seconds, const long long *ticks, const double *table, int n);
CPUClockData cpuClockEvaluate(double seconds, const CPUCoreSample *cores, int perCluster,
                             const CPUTrigger *triggers, int count);

// Identifier is a truncated digest. The serial number never leaves the reader.
typedef struct {
    unsigned long long identity[2], unsafeShutdowns, mediaErrors, powerCycles, powerOnHours;
    unsigned int warning;
    int valid, hasPowerOnHours;
} SSDData;
SSDData ssdRead(void);
