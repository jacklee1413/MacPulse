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
    BOOL cpu=[name containsString:@"CPU"], gpu=[name containsString:@"GPU"];
    if(cpu)r->cpuPeak=MAX(r->cpuPeak,t);
    if(gpu)r->gpuPeak=MAX(r->gpuPeak,t);
    if(cpu||gpu||[name containsString:@"PMU tdie"])[ts addObject:@(t)];
 }}
 }if(!ts.count){CFRelease(c);c=NULL;return;}
 [ts sortUsingSelector:@selector(compare:)];
 r->peak=ts.lastObject.doubleValue;
 r->sensorCount=(int)ts.count;
 r->median=(ts[ts.count/2].doubleValue+ts[(ts.count-1)/2].doubleValue)/2;
}
#import <mach/mach.h>
double usage(void){
 host_cpu_load_info_data_t c;
 mach_msg_type_number_t n=HOST_CPU_LOAD_INFO_COUNT;
 if(host_statistics(mach_host_self(),HOST_CPU_LOAD_INFO,(host_info_t)&c,&n)!=KERN_SUCCESS)return -1;
 static unsigned prev[4];static int ready;
 double total=0,idle=0;
 for(int i=0;i<4;i++){unsigned d=c.cpu_ticks[i]-prev[i];prev[i]=c.cpu_ticks[i];total+=d;if(i==CPU_STATE_IDLE)idle=d;}
 double result=ready&&total?100*(1-idle/total):-1;ready=1;return result;
}
double ram(void){
 vm_statistics64_data_t v;mach_msg_type_number_t n=HOST_VM_INFO64_COUNT;
 if(host_statistics64(mach_host_self(),HOST_VM_INFO64,(host_info64_t)&v,&n)!=KERN_SUCCESS)return -1;
 return ((double)v.internal_page_count-v.purgeable_count+v.wire_count+v.compressor_page_count)*vm_page_size/1073741824.;
}

// Read only. FNum is authoritative. Never turn a connection error into zero RPM.
static io_connect_t port;
static double smcValue(const char *key) {
    if(!port){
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
    for(int step=0;step<2;step++){
        in[42]=step?5:9;
        size_t len=sizeof(out);memset(out,0,len);
        if(IOConnectCallStructMethod(port,2,in,sizeof(in),out,&len)!=KERN_SUCCESS){
            IOServiceClose(port);port=0;return -1;
        }
        if(len!=sizeof(out)||out[40]!=0)return -1;
        if(!step){
            memcpy(&n,out+28,4);
            if(n==0||n>4)return -1;
            for(int i=0;i<4;i++)tag[i]=out[35-i];
            memcpy(in+28,&n,4);
        }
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
        r.cpu=usage();r.ramGB=ram();temperatures(&r);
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
#ifdef PROBE
int main(void){for(int i=0;i<3;i++){
    PulseData p=pulseSample();
    printf("Hot %.2f median %.2f n %d cpu %.2f gpu %.2f mem %.2f therm %d fans %d %.0f/%.0f %.0f/%.0f watts %.3f %.3f %.3f ac %d charging %d lid %d\n",p.peak,p.median,p.sensorCount,p.cpu,p.gpu,p.ramGB,p.thermal,p.fans,p.rpm1,p.target1,p.rpm2,p.target2,p.cpuW,p.gpuW,p.systemW,p.external,p.charging,p.lidClosed);
    if(i<2)sleep(1);
}return 0;}
#endif
