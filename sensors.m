#include <math.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
extern CFTypeRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern void IOHIDEventSystemClientSetMatching(CFTypeRef,CFDictionaryRef);
extern CFArrayRef IOHIDEventSystemClientCopyServices(CFTypeRef);
extern CFTypeRef IOHIDServiceClientCopyProperty(CFTypeRef,CFStringRef);
extern CFTypeRef IOHIDServiceClientCopyEvent(CFTypeRef,int,int,int);
extern double IOHIDEventGetFloatValue(CFTypeRef,int);
#import "Bridge.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <sys/sysctl.h>

// Incremental means use valid probes only. Keep the original HID peak and
// median separate so alarms, comparisons and the check engine stay comparable.
static void addReading(double t, double *mean, int *count, double *peak) {
    if (!isfinite(t) || t<=5 || t>=125) return;
    (*count)++;
    *mean += (t-*mean) / *count;
    if (peak) *peak=MAX(*peak,t);
}

static void temperatures(PulseData *r){
 static CFTypeRef c;
 if(!c){c=IOHIDEventSystemClientCreate(NULL);if(!c)return;
 IOHIDEventSystemClientSetMatching(c,(__bridge CFDictionaryRef)@{@"PrimaryUsagePage":@65280,@"PrimaryUsage":@5});}
 NSMutableArray<NSNumber *> *ts=[NSMutableArray array];
 for(id s in CFBridgingRelease(IOHIDEventSystemClientCopyServices(c))){
 CFTypeRef service=(__bridge CFTypeRef)s;
 NSString *name=CFBridgingRelease(IOHIDServiceClientCopyProperty(service,CFSTR("Product")));
 CFTypeRef e=IOHIDServiceClientCopyEvent(service,15,0,0);
 if(e){double t=IOHIDEventGetFloatValue(e,15<<16);CFRelease(e);
 #ifdef TEST
 NSLog(@"%@ %.1f",name,t);
 #endif
 if(t>5&&t<125) {
    if (![name isKindOfClass:NSString.class]) continue;
    BOOL cpu=[name containsString:@"CPU"], gpu=[name containsString:@"GPU"];
    if(cpu && !gpu) addReading(t,&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
    if(gpu && !cpu) addReading(t,&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
    if([name.lowercaseString isEqualToString:@"gas gauge battery"] && t<90)
        addReading(t,&r->batteryMean,&r->batterySensors,NULL);
    if(cpu||gpu||[name containsString:@"PMU tdie"])[ts addObject:@(t)];
 }}
 }if(!ts.count){CFRelease(c);c=NULL;return;}
 [ts sortUsingSelector:@selector(compare:)];
 r->peak=ts.lastObject.doubleValue;
 r->sensorCount=(int)ts.count;
 r->median=(ts[ts.count/2].doubleValue+ts[(ts.count-1)/2].doubleValue)/2;
}
#import <mach/mach.h>
static host_t metricsHost(void) {
    static host_t host; static dispatch_once_t once;
    dispatch_once(&once, ^{host=mach_host_self();});
    return host;
}
double usage(void){
 host_cpu_load_info_data_t c;
 mach_msg_type_number_t n=HOST_CPU_LOAD_INFO_COUNT;
 if(host_statistics(metricsHost(),HOST_CPU_LOAD_INFO,(host_info_t)&c,&n)!=KERN_SUCCESS)return -1;
 static unsigned prev[4];static int ready;
 double total=0,idle=0;
 for(int i=0;i<4;i++){unsigned d=c.cpu_ticks[i]-prev[i];prev[i]=c.cpu_ticks[i];total+=d;if(i==CPU_STATE_IDLE)idle=d;}
 double result=ready&&total?100*(1-idle/total):-1;ready=1;return result;
}
static PulseMemoryData memorySnapshot(void){
 vm_statistics64_data_t v;mach_msg_type_number_t n=HOST_VM_INFO64_COUNT;
 if(host_statistics64(metricsHost(),HOST_VM_INFO64,(host_info64_t)&v,&n)!=KERN_SUCCESS)
     return (PulseMemoryData){-1,-1,-1};
 double gibPerPage=vm_page_size/1073741824.;
 return (PulseMemoryData){fmax(0.,(double)v.internal_page_count-v.purgeable_count)*gibPerPage,
                          v.wire_count*gibPerPage,v.compressor_page_count*gibPerPage};
}
static double usedMemory(PulseMemoryData data){
 return data.privateGB<0 ? -1 : data.privateGB+data.wiredGB+data.compressedGB;
}
double ram(void){return usedMemory(memorySnapshot());}

// Read only. FNum is authoritative. Never turn a connection error into zero RPM.
static io_connect_t port;
static double smcValue(const char *key) {
    // Serial sampling lane. Reuse only the SMC type and byte count; never a value.
    static struct KeyInfo { uint32_t code,bytes; char tag[5]; } info[128];
    if(!port){
        memset(info,0,sizeof(info));
        io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
        if(!s)return -1;
        kern_return_t kr=IOServiceOpen(s,mach_task_self(),0,&port);
        IOObjectRelease(s);
        if(kr!=KERN_SUCCESS){port=0;return -1;}
    }
    unsigned char in[80]={0},out[80]={0};
    for(int i=0;i<4;i++)in[i]=key[3-i];
    uint32_t n=0;char tag[5]={0};
    // Read metadata (9), then read bytes (5). Both return the 80-byte AppleSMC payload.
    uint32_t code; memcpy(&code,in,4);
    unsigned slot=(code ^ (code>>8) ^ (code>>16) ^ (code>>24)) & 127;
    struct KeyInfo *entry=&info[slot];
    for(unsigned k=0;k<128;k++){
        entry=&info[(slot+k)&127];
        if(!entry->bytes || entry->code==code)break;
    }
    BOOL cached=entry->bytes && entry->code==code;
    if(cached){
        n=entry->bytes; memcpy(tag,entry->tag,5); memcpy(in+28,&n,4);
    }
    for(int step=cached?1:0;step<2;step++){
        in[42]=step?5:9;
        size_t len=sizeof(out);memset(out,0,len);
        if(IOConnectCallStructMethod(port,2,in,sizeof(in),out,&len)!=KERN_SUCCESS){
            IOServiceClose(port);port=0;return -1;
        }
        if(len!=sizeof(out)||out[40]!=0){if(cached)entry->bytes=0;return -1;}
        if(!step){
            memcpy(&n,out+28,4);
            if(n==0||n>4)return -1;
            for(int i=0;i<4;i++)tag[i]=out[35-i];
            memcpy(in+28,&n,4);
        }
    }
    if(!cached){
        entry->code=code;entry->bytes=n;memcpy(entry->tag,tag,5);
    }
    if(n==1&&!strcmp(tag,"ui8 "))return out[48];
    if(n==2&&!strcmp(tag,"fpe2"))return (out[48]*256+out[49])/4.;
    if(n==4&&!strcmp(tag,"flt ")){
        float x;memcpy(&x,out+48,4);
        return isfinite(x)&&x>=0&&x<30000?x:-1;
    }
    return -1;
}

static id property(const char *driver,CFStringRef key) {
    io_registry_entry_t obj=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching(driver));
    if(!obj)return nil;
    CFTypeRef v=IORegistryEntryCreateCFProperty(obj,key,kCFAllocatorDefault,0);
    IOObjectRelease(obj);
    return CFBridgingRelease(v);
}
static double numeric(id n){
    return [n isKindOfClass:NSNumber.class]? [n doubleValue] : -1;
}

// IOReport is optional. The energy channels are cumulative counters with per-channel units.
static void watts(PulseData *r){
    static CFTypeRef sub;static CFMutableDictionaryRef channels;
    static CFDictionaryRef last;static double previous;
    static CFDictionaryRef (*samples)(CFTypeRef,CFDictionaryRef,void *);
    static CFDictionaryRef (*delta)(CFDictionaryRef,CFDictionaryRef,void *);
    static CFStringRef (*name)(CFDictionaryRef),(*unit)(CFDictionaryRef);
    static int64_t (*val)(CFDictionaryRef,int);
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *lib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LAZY|RTLD_LOCAL);
        if(!lib)return;
        CFMutableDictionaryRef (*group)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t)=dlsym(lib,"IOReportCopyChannelsInGroup");
        CFTypeRef (*subscribe)(CFAllocatorRef,CFMutableDictionaryRef,CFMutableDictionaryRef *,uint64_t,CFTypeRef)=dlsym(lib,"IOReportCreateSubscription");
        samples=dlsym(lib,"IOReportCreateSamples");delta=dlsym(lib,"IOReportCreateSamplesDelta");
        name=dlsym(lib,"IOReportChannelGetChannelName");unit=dlsym(lib,"IOReportChannelGetUnitLabel");
        val=dlsym(lib,"IOReportSimpleGetIntegerValue");
        if(!group||!subscribe||!samples||!delta||!name||!unit||!val)return;
        CFMutableDictionaryRef available=group(CFSTR("Energy Model"),NULL,0,0,0);
        if(!available)return;
        CFMutableDictionaryRef req=CFDictionaryCreateMutableCopy(NULL,0,available);
        CFRelease(available);
        if(!req)return;
        // Keep only channels consumed below, never the whole registry for each tick.
        NSMutableArray *wanted=[NSMutableArray array];
        for(NSDictionary *entry in ((__bridge NSDictionary *)req)[@"IOReportChannels"]){
            NSString *key=(__bridge NSString *)name((__bridge CFDictionaryRef)entry);
            if([key isEqual:@"CPU Energy"] || [key isEqual:@"GPU Energy"])[wanted addObject:entry];
        }
        if(wanted.count){
            NSMutableDictionary *selected=[(__bridge NSDictionary *)req mutableCopy];
            selected[@"IOReportChannels"]=wanted;
            CFRelease(req);
            req=(__bridge_retained CFMutableDictionaryRef)selected;
        }
        sub=subscribe(NULL,req,&channels,0,NULL);CFRelease(req);
    });
    if(!sub||!channels)return;
    double now=CACurrentMediaTime(), dt=now-previous;
    CFDictionaryRef cur=samples(sub,channels,NULL);
    if(!cur)return;
    if(last&&dt>0.1&&dt<20){
        NSDictionary *diff=CFBridgingRelease(delta(last,cur,NULL));
        for(NSDictionary *c in diff[@"IOReportChannels"]){
            CFDictionaryRef ch=(__bridge CFDictionaryRef)c;
            NSString *k=(__bridge NSString *)name(ch);
            BOOL cpu=[k isEqualToString:@"CPU Energy"];
            if(!cpu&&![k isEqualToString:@"GPU Energy"])continue;
            NSString *u=(__bridge NSString *)unit(ch);
            double f=[u isEqualToString:@"mJ"]?1e-3:
                  ([u isEqualToString:@"uJ"]||[u isEqualToString:@"µJ"]||[u isEqualToString:@"μJ"])?1e-6:
                   [u isEqualToString:@"nJ"]?1e-9:[u isEqualToString:@"J"]?1:0;
            if(!f)continue;
            double w=val(ch,0)*f/dt;
            if(w>0&&w<500){if(cpu)r->cpuW=w;else r->gpuW=w;}
        }
    }
    if(last)CFRelease(last);last=cur;previous=now;
}

// Dominant active state only. The P-state count need not match the clock table.
static int gpuState(void) {
    static CFTypeRef sub;
    static CFMutableDictionaryRef list;
    static CFDictionaryRef last;
    static CFDictionaryRef (*sample)(CFTypeRef,CFDictionaryRef,void *);
    static CFDictionaryRef (*delta)(CFDictionaryRef,CFDictionaryRef,void *);
    static CFStringRef (*name)(CFDictionaryRef),(*label)(CFDictionaryRef,int);
    static int (*count)(CFDictionaryRef);
    static int64_t (*timeIn)(CFDictionaryRef,int);
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *lib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LAZY|RTLD_LOCAL);
        if(!lib)return;
        CFMutableDictionaryRef (*group)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t)=dlsym(lib,"IOReportCopyChannelsInGroup");
        CFTypeRef (*subscribe)(CFAllocatorRef,CFMutableDictionaryRef,CFMutableDictionaryRef *,uint64_t,CFTypeRef)=dlsym(lib,"IOReportCreateSubscription");
        sample=dlsym(lib,"IOReportCreateSamples");delta=dlsym(lib,"IOReportCreateSamplesDelta");
        name=dlsym(lib,"IOReportChannelGetChannelName");label=dlsym(lib,"IOReportStateGetNameForIndex");
        count=dlsym(lib,"IOReportStateGetCount");timeIn=dlsym(lib,"IOReportStateGetResidency");
        if(!group||!subscribe||!sample||!delta||!name||!label||!count||!timeIn)return;
        CFMutableDictionaryRef req=group(CFSTR("GPU Stats"),CFSTR("GPU Performance States"),0,0,0);
        if(!req)return;
        sub=subscribe(NULL,req,&list,0,NULL);CFRelease(req);
    });
    if(!sub||!list)return -1;
    CFDictionaryRef cur=sample(sub,list,NULL);
    if(!cur)return -1;
    int state=-1;
    if(last){
        NSDictionary *diff=CFBridgingRelease(delta(last,cur,NULL));
        for(NSDictionary *c in diff[@"IOReportChannels"]){
            CFDictionaryRef ch=(__bridge CFDictionaryRef)c;
            if(![(__bridge NSString *)name(ch) isEqualToString:@"GPUPH"])continue;
            int n=count(ch);
            int64_t longest=0;
            for(int j=0;j<n&&n<100;j++){
                NSString *s=(__bridge NSString *)label(ch,j);
                if(s.length<2||![s hasPrefix:@"P"])continue;
                int index=[[s substringFromIndex:1] intValue];
                int64_t span=timeIn(ch,j);
                if(index>0&&index<100&&span>longest){state=index;longest=span;}
            }
        }
        CFRelease(last);
    }
    last=cur;return state;
}

// Single serial sampling lane, both for the app and the separate check process.
PulseData pulseSample(void){
    @autoreleasepool {
        PulseData r={.peak=-1,.median=-1,.rpm1=-1,.rpm2=-1,.target1=-1,.target2=-1,
                     .cpuW=-1,.gpuW=-1,.systemW=-1,.gpu=-1,.fans=-1,.cpuPeak=-1,.gpuPeak=-1,.gpuState=-1};
        r.cpu=usage();r.memory=memorySnapshot();r.ramGB=usedMemory(r.memory);temperatures(&r);
        r.thermal=(int)NSProcessInfo.processInfo.thermalState;
        int n=(int)smcValue("FNum");r.fans=n>=0&&n<=8?n:-1;
        if(r.fans>0){r.rpm1=smcValue("F0Ac");r.target1=smcValue("F0Tg");}
        if(r.fans>1){r.rpm2=smcValue("F1Ac");r.target2=smcValue("F1Tg");}
        NSDictionary *stats=property("AGXAccelerator",CFSTR("PerformanceStatistics"));
        if([stats isKindOfClass:NSDictionary.class]){
            double g=numeric(stats[@"Device Utilization %"]);
            if(g>=0&&g<=100)r.gpu=g;
        }
        r.external=(int)numeric(property("AppleSmartBattery",CFSTR("ExternalConnected")));
        r.charging=(int)numeric(property("AppleSmartBattery",CFSTR("IsCharging")));
        r.lidClosed=(int)numeric(property("IOPMrootDomain",CFSTR("AppleClamshellState")));
        NSDictionary *bat=property("AppleSmartBattery",CFSTR("PowerTelemetryData"));
        if([bat isKindOfClass:NSDictionary.class]){
            double mW=numeric(bat[@"SystemLoad"]);if(mW>0&&mW<500000)r.systemW=mW/1000.;
        }
        double ps=smcValue("PSTR");
        if(ps>0.05&&ps<500)r.systemW=ps;
        watts(&r);r.gpuState=gpuState();
        return r;
    }
}
// Model-specific SMC probe families checked against the local read-only
// inventory and iSMC's per-chip mapping (see README). Never assign the PMU
// envelope to CPU or GPU. Do not blend aliases or mix HID and SMC in a zone.
static void readGroup(const char *prefix,const char *suffixes,double *mean,int *count,double *peak) {
    char key[5]={prefix[0],prefix[1],prefix[2],0,0};
    for(const char *s=suffixes;*s;s++){
        key[3]=*s;
        addReading(smcValue(key),mean,count,peak);
    }
}

static void zones(PulseData *r) {
    static BOOL pro, m3;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        char brand[128]={0};
        size_t len=sizeof(brand);
        if(sysctlbyname("machdep.cpu.brand_string",brand,&len,NULL,0)==0) {
            pro=strcmp(brand,"Apple M5 Pro")==0;
            m3=strcmp(brand,"Apple M3")==0;
        }
    });
    if (!r->cpuSensors) {
        if (pro) {
            // The 15-core bin has five active Super cores. Tm0y and Tm2T
            // duplicate Tp0a. Exclude aggregate channels from the mean.
            readGroup("Tp0",NSProcessInfo.processInfo.processorCount==15 ?
                      "048CGKORUXadgjm":"048CGKORUXadgjmpuy",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
            readGroup("Tm0","048CGKORUXadgjmpu",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
            readGroup("Tm1","EIMQUYcgkosx",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
            readGroup("Tm2","159DHLPjn",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
        } else if(m3) {
            // Base M3 only. One channel per group, not a per-core attribution.
            readGroup("Tp0","159DHLPTXbfjnrvz",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
            readGroup("Te0","5L",&r->cpuMean,&r->cpuSensors,&r->cpuPeak);
        }
    }
    if (!r->gpuSensors) {
        if(pro) {
            readGroup("Tg0","8CORUXadgj",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
            readGroup("Tg1","26IMQUYckox",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
            readGroup("Tg2","9DPTXbfjnr",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
            readGroup("Tg3","BFRVZdhltx",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
            readGroup("Tg4","3",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
        } else if(m3) {
            readGroup("Tg0","DPXbjv",&r->gpuMean,&r->gpuSensors,&r->gpuPeak);
        }
    }
    double present=numeric(property("AppleSmartBattery",CFSTR("BatteryInstalled")));
    if(present==1){
        double pct=numeric(property("AppleSmartBattery",CFSTR("CurrentCapacity")));
        double max=numeric(property("AppleSmartBattery",CFSTR("MaxCapacity")));
        if(max>0 && pct>=0 && pct<=max) r->batteryPercent=100*pct/max;
        if(!r->batterySensors) {
            for(int i=1;i<=2;i++){
                double t=smcValue(i==1?"TB1T":"TB2T");
                if(t<90) addReading(t,&r->batteryMean,&r->batterySensors,NULL);
            }
        }
    }
}

PulseData pulseDashboardSample(void) {
    @autoreleasepool {
        PulseData r=pulseSample();
        r.batteryPercent=-1;
        zones(&r);
        // Airflow wall probes. Fan indices do not identify the left/right side.
        // Keep these independent of chip alarms and the load test's pulseSample().
        r.leftDuctC  = r.fans > 0 ? smcValue("TaLW") : -1;
        r.rightDuctC = r.fans > 0 ? smcValue("TaRW") : -1;
        return r;
    }
}
#ifdef PROBE
int main(void){for(int i=0;i<3;i++){
    PulseData p=pulseSample();
    printf("Hot %.2f median %.2f n %d cpu %.2f gpu %.2f mem %.2f therm %d fans %d %.0f/%.0f %.0f/%.0f watts %.3f %.3f %.3f ac %d charging %d lid %d\n",p.peak,p.median,p.sensorCount,p.cpu,p.gpu,p.ramGB,p.thermal,p.fans,p.rpm1,p.target1,p.rpm2,p.target2,p.cpuW,p.gpuW,p.systemW,p.external,p.charging,p.lidClosed);
    if(i<2)sleep(1);
}return 0;}
#endif
