// Read-only GPU sampler shared by the app and the independent comparison probe.
#import "Bridge.h"
// Raw 24 MHz residency counters are retained for independent recomputation.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <unistd.h>
#import <time.h>

static NSData *entry(const char *node, CFStringRef key) {
    io_registry_entry_t obj=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceNameMatching(node));
    if(!obj)return nil;
    id data=CFBridgingRelease(IORegistryEntryCreateCFProperty(obj,key,kCFAllocatorDefault,0));
    IOObjectRelease(obj);
    return [data isKindOfClass:NSData.class] ? data:nil;
}
static uint32_t word(NSData *data,NSUInteger offset) {
    uint32_t x=0;
    if(data.length>=offset+4)[data getBytes:&x range:NSMakeRange(offset,4)];
    return CFSwapInt32LittleToHost(x);
}
static double mhz[16];
static BOOL loadTable(void) {
    NSData *v=entry("pmgr",CFSTR("voltage-states9"));
    NSData *sgx=entry("sgx",CFSTR("perf-states"));
    unsigned n=word(entry("sgx",CFSTR("perf-state-count")),0);
    unsigned copies=word(entry("sgx",CFSTR("perf-state-table-count")),0);
    unsigned active=word(entry("sgx",CFSTR("gpu-num-perf-states")),0);
    if(n<2||n>16||copies<1||copies>8||active+1!=n||v.length!=n*8||sgx.length!=n*8*copies||
       word(entry("sgx",CFSTR("gpu-perf-base-pstate")),0)!=1||word(v,0)!=0)return NO;
    for(unsigned i=0;i<n;i++){
        uint32_t f=word(v,8*i);
        for(unsigned j=0;j<copies;j++)if(word(sgx,8*(i+n*j))!=f)return NO;
        mhz[i]=f/1e6;
        if(i && (mhz[i]<50||mhz[i]>4000||mhz[i]<=mhz[i-1]))return NO;
    }
#ifndef GPU_LIBRARY
    fprintf(stderr,"pmgr + sgx x%u verified, %u active states (MHz)",copies,active);
    for(unsigned i=1;i<n;i++)fprintf(stderr," P%u=%.3f",i,mhz[i]);
    fprintf(stderr,"\n");
#endif
    return YES;
}
typedef struct {int64_t ticks[16],normal;BOOL ok;} State;
static CFStringRef (*label)(CFDictionaryRef,int);
static int (*count)(CFDictionaryRef);
static int64_t (*timeIn)(CFDictionaryRef,int);
static State readState(CFDictionaryRef ch,BOOL thermal) {
    State state={0};
    if(!ch||count(ch)!=(thermal?17:16))return state;
    for(int j=0;j<count(ch);j++){
        NSString *s=(__bridge NSString *)label(ch,j);
        NSString *expected=j==16?@"NO_CLTM":j?[NSString stringWithFormat:@"P%d",j]:@"OFF";
        int64_t span=timeIn(ch,j);
        if(![s isEqual:expected] || span<0 || span>200000000)return (State){0};
        if(j<16)state.ticks[j]=span;else state.normal=span;
    }
    state.ok=YES;return state;
}
static uint64_t ns(void){return clock_gettime_nsec_np(CLOCK_MONOTONIC);}

// IOReport timestamps count 24 MHz ticks. Do not turn an unknown state, a
// suspended process or a missing channel into a clean zero-second reading.
GPUClockData gpuClockEvaluate(double seconds,const long long *ticks,const double *table,
                              long long limited,long long normal,long long off) {
    GPUClockData r={.seconds=-1,.activeMHz=-1,.limitedSeconds=-1,.primary=-1};
    if(!isfinite(seconds)||seconds<.25||seconds>6)return r;
    r.seconds=seconds;
    const double hz=24000000.;
    if(limited>=0 && normal>=0 && off>=0 && limited<200000000 && normal<200000000 && off<200000000 &&
       fabs((limited+normal+off)/hz-seconds)<.20)r.limitedSeconds=limited/hz;
    if(!ticks||ticks[0]<0||ticks[0]>200000000)return r;
    long long active=0, longest=0;
    double sum=0;
    BOOL mapped=table!=NULL;
    int primary=-1;
    for(int j=1;j<=15;j++){
        long long span=ticks[j];
        if(span<0||span>200000000)return r;
        if(span==0)continue;
        active+=span;
        if(span>longest){primary=j;longest=span;}
        if(!table||!isfinite(table[j])||table[j]<=0||table[j]>4000)mapped=NO;
        else sum+=span*table[j];
    }
    if(fabs((active+ticks[0])/hz-seconds)>=.20)return r;
    r.primary=primary;
    if(!active)r.activeMHz=0;
    else if(mapped)r.activeMHz=sum/active;
    return r;
}

// Called only on the GPU sampler's serial queue. Reuse one subscription and
// advance the baseline even for a rejected interval.
static CFDictionaryRef (*sample)(CFTypeRef,CFDictionaryRef,void *);
static CFDictionaryRef (*delta)(CFDictionaryRef,CFDictionaryRef,void *);
static CFStringRef (*name)(CFDictionaryRef),(*unit)(CFDictionaryRef);
static CFTypeRef sub;
static CFMutableDictionaryRef list;
static CFDictionaryRef last;
static uint64_t prev;
static BOOL mapped;
static int prepareClock(void){
    mapped=loadTable();
    void *lib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LAZY|RTLD_LOCAL);
    if(!lib)return 3;
    CFMutableDictionaryRef (*group)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t)=dlsym(lib,"IOReportCopyChannelsInGroup");
    CFTypeRef (*subscribe)(CFAllocatorRef,CFMutableDictionaryRef,CFMutableDictionaryRef *,uint64_t,CFTypeRef)=dlsym(lib,"IOReportCreateSubscription");
    sample=dlsym(lib,"IOReportCreateSamples");
    delta=dlsym(lib,"IOReportCreateSamplesDelta");
    name=dlsym(lib,"IOReportChannelGetChannelName");unit=dlsym(lib,"IOReportChannelGetUnitLabel");
    label=dlsym(lib,"IOReportStateGetNameForIndex");count=dlsym(lib,"IOReportStateGetCount");
    timeIn=dlsym(lib,"IOReportStateGetResidency");
    if(!group||!subscribe||!sample||!delta||!name||!unit||!label||!count||!timeIn)return 4;
    CFMutableDictionaryRef req=group(CFSTR("GPU Stats"),NULL,0,0,0);
    if(!req)return 5;
    // Keep only channels consumed below, never the whole registry for each tick.
    NSMutableArray *wanted=[NSMutableArray array];
    for(NSDictionary *entry in ((__bridge NSDictionary *)req)[@"IOReportChannels"]){
        NSString *key=(__bridge NSString *)name((__bridge CFDictionaryRef)entry);
        if([key isEqual:@"GPUPH"] || [key isEqual:@"GPU_CLTM"])[wanted addObject:entry];
    }
    if(wanted.count){
        NSMutableDictionary *selected=[(__bridge NSDictionary *)req mutableCopy];
        selected[@"IOReportChannels"]=wanted;
        CFRelease(req);
        req=(__bridge_retained CFMutableDictionaryRef)selected;
    }
    sub=subscribe(NULL,req,&list,0,NULL);CFRelease(req);
    if(!sub||!list)return 6;
    return 0;
}
void gpuClockReset(void){
    if(last)CFRelease(last);
    last=NULL;prev=0;
}
#ifndef GPU_LIBRARY
static State lastGPU,lastCLTM;
static double lastEpoch;
#endif
GPUClockData gpuClockRead(void){@autoreleasepool{
    static dispatch_once_t once;
    static int setup;
    dispatch_once(&once,^{ setup=prepareClock(); });
    GPUClockData missing={.seconds=-1,.activeMHz=-1,.limitedSeconds=-1,.primary=-1};
    if(setup)return missing;
    CFDictionaryRef cur=sample(sub,list,NULL);
    if(!cur){gpuClockReset();return missing;}
    uint64_t t=ns();
#ifndef GPU_LIBRARY
    lastEpoch=NSDate.date.timeIntervalSince1970;
#endif
    if(!last){last=cur;prev=t;missing.seconds=0;return missing;}
    double dt=(t-prev)/1e9;prev=t;
    NSDictionary *diff=CFBridgingRelease(delta(last,cur,NULL));
    CFRelease(last);last=cur;
    State gpu={0},cltm={0};
    for(NSDictionary *c in diff[@"IOReportChannels"]){
        CFDictionaryRef ch=(__bridge CFDictionaryRef)c;
        NSString *key=(__bridge NSString *)name(ch);
        if(![key isEqual:@"GPUPH"]&&![key isEqual:@"GPU_CLTM"])continue;
        if(![(__bridge NSString *)unit(ch) isEqual:@"24Mticks"])continue;
        if([key isEqual:@"GPUPH"])gpu=readState(ch,NO);
        else cltm=readState(ch,YES);
    }
    int64_t limited=0;
    for(int j=1;j<=15;j++)limited+=cltm.ticks[j];
#ifndef GPU_LIBRARY
    lastGPU=gpu;lastCLTM=cltm;
#endif
    return gpuClockEvaluate(dt,gpu.ok?gpu.ticks:NULL,mapped?mhz:NULL,
                            cltm.ok?limited:-1,cltm.normal,cltm.ticks[0]);
}}

#ifndef GPU_LIBRARY
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=2)return 64;
    int loops=atoi(argv[1]);
    if(loops<1||loops>930)return 2;
    pid_t owner=getppid();
    setvbuf(stdout,NULL,_IOLBF,0);
    if(gpuClockRead().seconds!=0||!mapped)return 7;
    uint64_t start=prev;
    puts("end_unix,end_monotonic,dt,active_MHz,active_pct,unmapped_ticks,cltm_state_ticks,no_cltm_ticks,cltm_off_ticks,off_ticks,p1,p2,p3,p4,p5,p6,p7,p8,p9,p10,p11,p12,p13,p14,p15");
    for(int i=1;i<=loops;i++){@autoreleasepool{
        uint64_t due=start+2000000000ull*i,now=ns();
        while(now<due){usleep((useconds_t)MIN((due-now)/1000+1,200000ull));now=ns();}
        if(getppid()!=owner)return 8;
        GPUClockData d=gpuClockRead();
        State gpu=lastGPU,cltm=lastCLTM;
        if(!gpu.ok||d.seconds<1||d.seconds>3)return 10;
        int64_t active=0,unknown=0,limited=0;
        for(int j=1;j<=15;j++){
            active+=gpu.ticks[j];limited+=cltm.ticks[j];
            if(!mhz[j])unknown+=gpu.ticks[j];
        }
        int64_t all=active+gpu.ticks[0];
        if(!all)return 10;
        BOOL ok=d.limitedSeconds>=0;
        printf("%.6f,%.6f,%.6f,%.3f,%.4f,%lld,%lld,%lld,%lld",lastEpoch,prev/1e9,d.seconds,d.activeMHz>0?d.activeMHz:-1.,100.*active/all,unknown,ok?limited:-1,ok?cltm.normal:-1,ok?cltm.ticks[0]:-1);
        for(int j=0;j<=15;j++)printf(",%lld",gpu.ticks[j]);
        puts("");
    }}
    gpuClockReset();return 0;
}}
#endif
