// M5 Pro: per-core performance states and SoC throttling signals are independent.
// A trigger gives its asserted time, not a thermal cause or lost CPU cycles.
#import "Bridge.h"
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <sys/sysctl.h>
#import <dlfcn.h>
#import <time.h>

enum { Clusters=3, MaxCores=18, MaxStates=32, Signals=27 };
static const double hz=24000000.;
static const CPUClockData missing={-1,-1,-1,-1,-1,-1,0,0};
static BOOL validWindow(double dt){return isfinite(dt) && dt>=.25 && dt<=6;}
static BOOL validTicks(long long t){return t>=0 && t<=200000000;}

// ticks starts with DOWN, IDLE. Both count towards coverage but not frequency.
CPUCoreSample cpuCoreEvaluate(double dt,const long long *ticks,const double *table,int n){
    const CPUCoreSample invalid={0,-1};
    if(!validWindow(dt)||!ticks||!table||n<2||n>MaxStates ||
       !validTicks(ticks[0])||!validTicks(ticks[1]))return invalid;
    CPUCoreSample core={0,0};
    for(int i=0;i<n;i++){
        long long span=ticks[i+2];
        double f=table[i];
        if(!validTicks(span)||!isfinite(f)||f<100||f>8000||(i&&f<=table[i-1]))return invalid;
        core.activeTicks+=span;
        core.weightedMHz+=f*span;
    }
    if(fabs((ticks[0]+ticks[1]+core.activeTicks)/hz-dt)>=.20)return invalid;
    return core;
}

CPUClockData cpuClockEvaluate(double dt,const CPUCoreSample *cores,int perCluster,
                              const CPUTrigger *triggers,int count){
    CPUClockData out=missing;
    if(!validWindow(dt))return out;
    out.seconds=dt;
    if(cores && (perCluster==5||perCluster==6)){
        double time[2]={0},sum[2]={0};
        BOOL complete=YES;
        for(int i=0;i<Clusters*perCluster;i++){
            int group=i>=2*perCluster;
            CPUCoreSample c=cores[i];
            if(!validTicks(c.activeTicks)||!isfinite(c.weightedMHz)||c.weightedMHz<0||
               c.weightedMHz>8000.*c.activeTicks){complete=NO;break;}
            time[group]+=c.activeTicks;
            sum[group]+=c.weightedMHz;
        }
        if(complete){
            out.performanceCores=2*perCluster;out.superCores=perCluster;
            out.performanceMHz=time[0]?sum[0]/time[0]:0;
            out.superMHz=time[1]?sum[1]/time[1]:0;
            double total=time[0]+time[1];
            out.activeMHz=total?(sum[0]+sum[1])/total:0;
        }
    }
    // The union of 27 overlapping signals is bounded by the longest signal
    // and the sum capped at the sample length. Never sum them as elapsed time.
    if(triggers && count==Signals){
        long long longest=0,sum=0;
        for(int i=0;i<count;i++){
            CPUTrigger t=triggers[i];
            if(!validTicks(t.active)||!validTicks(t.inactive)||
               fabs((t.active+t.inactive)/hz-dt)>=.20)return out;
            longest=MAX(longest,t.active);
            sum+=t.active;
        }
        out.limitedSeconds=MIN(dt,longest/hz);
        out.upperSeconds=MIN(dt,sum/hz);
    }
    return out;
}

static int number(const char *key){
    int x=0;size_t len=sizeof(x);
    return sysctlbyname(key,&x,&len,NULL,0)==0 && len==sizeof(x)?x:0;
}
static BOOL level(const char *key,const char *expected){
    char buf[64]={0};size_t n=sizeof(buf)-1;
    return !sysctlbyname(key,buf,&n,NULL,0) && !strcmp(buf,expected);
}
static NSData *property(io_registry_entry_t mgr,NSString *key){
    id data=CFBridgingRelease(IORegistryEntryCreateCFProperty(mgr,(__bridge CFStringRef)key,NULL,0));
    return [data isKindOfClass:NSData.class]?data:nil;
}
static uint32_t word(NSData *data,int i){
    uint32_t x=0;
    [data getBytes:&x range:NSMakeRange(8*i,4)];
    return CFSwapInt32LittleToHost(x);
}
static double table[Clusters][MaxStates];
static int sizes[Clusters],width;
static NSArray<NSArray<NSString *> *> *stateLabels;
static BOOL readTables(io_registry_entry_t mgr){
    NSData *map=property(mgr,@"acc-clusters");
    if(map.length!=8*Clusters)return NO;
    NSMutableArray *labels=[NSMutableArray array];
    for(int i=0;i<Clusters;i++){
        uint32_t tag=word(map,i);
        if((tag>>8)!=i)return NO;
        NSData *data=property(mgr,[NSString stringWithFormat:@"voltage-states%u-sram",tag&255]);
        if(data.length%8||data.length<16||data.length>MaxStates*8)return NO;
        int n=sizes[i]=(int)data.length/8;
        NSMutableArray *states=[NSMutableArray arrayWithObjects:@"DOWN",@"IDLE",nil];
        for(int j=0;j<n;j++){
            table[i][j]=word(data,j)/1000.; // kHz in this topology
            [states addObject:[NSString stringWithFormat:@"V%dP%d",j,n-1-j]];
        }
        [labels addObject:states];
    }
    stateLabels=labels;
    return YES;
}

static CFDictionaryRef (*sample)(CFTypeRef,CFDictionaryRef,void *);
static CFDictionaryRef (*delta)(CFDictionaryRef,CFDictionaryRef,void *);
static CFStringRef (*name)(CFDictionaryRef),(*unit)(CFDictionaryRef),(*label)(CFDictionaryRef,int);
static int (*countStates)(CFDictionaryRef);
static int64_t (*timeIn)(CFDictionaryRef,int);
static CFTypeRef subscription;
static CFMutableDictionaryRef channels;
static CFDictionaryRef last;
static uint64_t prev;
static NSDictionary<NSString *,NSNumber *> *coreKeys,*triggerKeys;
static BOOL mapped;

static BOOL prepare(void){
    width=number("hw.perflevel0.physicalcpu");
    if((width!=5&&width!=6)||number("hw.perflevel1.physicalcpu")!=width*2||
       number("hw.nperflevels")!=2||!level("hw.perflevel0.name","Super")||
       !level("hw.perflevel1.name","Performance"))return NO;
    io_registry_entry_t mgr=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceNameMatching("pmgr"));
    if(mgr){mapped=readTables(mgr);IOObjectRelease(mgr);}
    void *lib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LAZY|RTLD_LOCAL);
    if(!lib)return NO;
    CFMutableDictionaryRef (*group)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t)=dlsym(lib,"IOReportCopyChannelsInGroup");
    CFTypeRef (*subscribe)(CFAllocatorRef,CFMutableDictionaryRef,CFMutableDictionaryRef *,uint64_t,CFTypeRef)=dlsym(lib,"IOReportCreateSubscription");
    sample=dlsym(lib,"IOReportCreateSamples");delta=dlsym(lib,"IOReportCreateSamplesDelta");
    name=dlsym(lib,"IOReportChannelGetChannelName");unit=dlsym(lib,"IOReportChannelGetUnitLabel");
    label=dlsym(lib,"IOReportStateGetNameForIndex");countStates=dlsym(lib,"IOReportStateGetCount");
    timeIn=dlsym(lib,"IOReportStateGetResidency");
    if(!group||!subscribe||!sample||!delta||!name||!unit||!label||!countStates||!timeIn)return NO;
    NSMutableDictionary *core=[NSMutableDictionary dictionary],*trigger=[NSMutableDictionary dictionary];
    NSArray *types=@[@"ADCLK_TRIG",@"SW_TRIG",@"HW_TRIG",@"DITHER_TRIG",@"PPT_TRIG",
                     @"EXT_TRIG0",@"EXT_TRIG1",@"EXT_TRIG2",@"EXT_TRIG3"];
    for(NSString *prefix in @[@"MCPU0",@"MCPU1",@"PCPU"]){
        for(int j=0;j<width;j++)core[[prefix stringByAppendingFormat:@"%d",j]]=@(core.count);
        for(NSString *type in types)trigger[[prefix stringByAppendingFormat:@"_THROTTLE_%@",type]]=@(trigger.count);
    }
    coreKeys=core;triggerKeys=trigger;
    NSDictionary *cpu=CFBridgingRelease(group(CFSTR("CPU Stats"),CFSTR("CPU Core Performance States"),0,0,0));
    NSDictionary *soc=CFBridgingRelease(group(CFSTR("SoC Stats"),CFSTR("Events"),0,0,0));
    NSMutableDictionary *request=[cpu?:soc mutableCopy];
    NSMutableArray *selected=[NSMutableArray array];
    for(NSDictionary *c in cpu[@"IOReportChannels"]){
        NSString *k=(__bridge NSString *)name((__bridge CFDictionaryRef)c);
        if(k&&core[k])[selected addObject:c];
    }
    for(NSDictionary *c in soc[@"IOReportChannels"]){
        NSString *k=(__bridge NSString *)name((__bridge CFDictionaryRef)c);
        if(k&&trigger[k])[selected addObject:c];
    }
    if(!selected.count)return NO;
    request[@"IOReportChannels"]=selected;
    subscription=subscribe(NULL,(__bridge CFMutableDictionaryRef)request,&channels,0,NULL);
    return subscription && channels;
}

static CPUCoreSample readCore(CFDictionaryRef ch,int cluster,double dt){
    int n=sizes[cluster];
    if(countStates(ch)!=n+2)return (CPUCoreSample){0,-1};
    long long ticks[MaxStates+2];
    for(int i=0;i<n+2;i++){
        if(![(__bridge NSString *)label(ch,i) isEqual:stateLabels[cluster][i]])return (CPUCoreSample){0,-1};
        ticks[i]=timeIn(ch,i);
    }
    return cpuCoreEvaluate(dt,ticks,table[cluster],n);
}

// Accessed on the CPU tracker's serial queue only. Always rebase on wake.
void cpuClockReset(void){
    if(last)CFRelease(last);
    last=NULL;prev=0;
}
CPUClockData cpuClockRead(void){@autoreleasepool{
    static dispatch_once_t once;
    static BOOL ready;
    dispatch_once(&once,^{ready=prepare();});
    if(!ready)return missing;
    CFDictionaryRef cur=sample(subscription,channels,NULL);
    if(!cur){cpuClockReset();return missing;}
    uint64_t now=clock_gettime_nsec_np(CLOCK_MONOTONIC);
    if(!last){
        last=cur;prev=now;
        CPUClockData first=missing;first.seconds=0;return first;
    }
    double dt=(now-prev)/1e9;
    NSDictionary *diff=CFBridgingRelease(delta(last,cur,NULL));
    CFRelease(last);last=cur;prev=now;
    if(!diff||!validWindow(dt))return missing;
    CPUCoreSample cores[MaxCores]={0};
    CPUTrigger triggers[Signals]={0};
    unsigned coreMask=0,signalMask=0;
    BOOL coreOK=mapped,signalsOK=YES;
    for(NSDictionary *c in diff[@"IOReportChannels"]){
        CFDictionaryRef ch=(__bridge CFDictionaryRef)c;
        NSString *key=(__bridge NSString *)name(ch);
        if(!key||![(__bridge NSString *)unit(ch) isEqual:@"24Mticks"])continue;
        NSNumber *ci=coreKeys[key],*ti=triggerKeys[key];
        if(ci&&coreOK){
            int i=ci.intValue;
            if(coreMask&(1u<<i))coreOK=NO;
            coreMask|=1u<<i;
            cores[i]=readCore(ch,i/width,dt);
        }else if(ti&&signalsOK){
            int i=ti.intValue;
            if((signalMask&(1u<<i))||countStates(ch)!=2||
               ![(__bridge NSString *)label(ch,0) isEqual:@"INACT"]||
               ![(__bridge NSString *)label(ch,1) isEqual:@"ACT"]){signalsOK=NO;continue;}
            signalMask|=1u<<i;
            triggers[i]=(CPUTrigger){timeIn(ch,0),timeIn(ch,1)};
        }
    }
    return cpuClockEvaluate(dt,coreOK&&coreMask==(1u<<(width*Clusters))-1?cores:NULL,width,
                            signalsOK&&signalMask==(1u<<Signals)-1?triggers:NULL,Signals);
}}

