// Single read-only check. No app list, names, serial numbers or networking.
#import "Bridge.h"
#import <Foundation/Foundation.h>
#import <sys/sysctl.h>
#import <unistd.h>

static NSString *property(const char *key) {
    char value[128]={0};
    size_t n=sizeof(value)-1;
    if(sysctlbyname(key,value,&n,NULL,0))return @"unknown";
    NSString *s=[NSString stringWithUTF8String:value];
    return s?:@"unknown";
}
static NSString *state(double v) {
    return isfinite(v)&&v>=0 ? @"reported":@"unknown";
}
int main(void){@autoreleasepool{
    gpuClockRead();cpuClockRead();pulseSample();
    sleep(2);
    CPUClockData cpu=cpuClockRead();
    GPUClockData gpu=gpuClockRead();
    PulseData p=pulseDashboardSample();
    SSDData ssd=ssdRead();
    NSOperatingSystemVersion os=NSProcessInfo.processInfo.operatingSystemVersion;
    NSDictionary *summary=@{
        @"model":property("hw.model"), @"chip":property("machdep.cpu.brand_string"),
        @"macOS":[NSString stringWithFormat:@"%ld.%ld.%ld",(long)os.majorVersion,(long)os.minorVersion,(long)os.patchVersion],
        @"temperature":p.sensorCount>0 && p.peak>0 ? @"reported":@"unknown",
        @"cpu_temperature":p.cpuSensors>0 ? @"reported":@"unknown",
        @"gpu_temperature":p.gpuSensors>0 ? @"reported":@"unknown",
        @"battery_temperature":p.batterySensors>0 ? @"reported":@"unknown",
        @"ssd_smart":ssd.valid ? @"reported":@"unknown",
        @"ssd_power_on_hours":ssd.valid && ssd.hasPowerOnHours ? @"reported":@"unknown",
        @"fan_count":p.fans>=0 ? @(p.fans):@"unknown",
        @"fan_1_actual_target":p.fans>0?state(MIN(p.rpm1,p.target1)):@"n/a",
        @"fan_2_actual_target":p.fans>1?state(MIN(p.rpm2,p.target2)):@"n/a",
        @"cpu_frequency":state(cpu.activeMHz), @"cpu_limit_signal":state(cpu.limitedSeconds),
        @"gpu_frequency":state(gpu.activeMHz), @"gpu_thermal_counter":state(gpu.limitedSeconds)
    };
    NSData *json=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:nil];
    if(!json)return 1;
    fwrite(json.bytes,1,json.length,stdout);
    puts("");
    return 0;
}}

