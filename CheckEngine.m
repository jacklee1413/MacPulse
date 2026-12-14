// Companion executable. No fan writes. Every load worker needs a fresh sensor heartbeat.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <stdatomic.h>
#import <unistd.h>
#import <signal.h>
#import <simd/simd.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <pthread.h>
#import <math.h>
#import "Bridge.h"

static volatile sig_atomic_t cancelled;
static _Atomic int budget, mixGPU, quit, failed;
static _Atomic unsigned long long work, heartbeat;
static const char *thermalNames[]={"idle","medium","cpu","mixed","recovery"};
static const char *compareNames[]={"baseline","gpu","cool","mixed","recovery"};
static const int thermalEdges[]={0,300,600,1200,1800,2400};
static const int compareEdges[]={0,180,660,900,1500,1800};
static const int *edges=thermalEdges;
static const char **phaseName=thermalNames;
static bool compare=false;
// All fields for an interval are transferred together, so time and batch counts agree.
typedef struct {
    uint64_t batches,timed;
    double execUS,otherUS,pacingUS;
} MetalStats;
static MetalStats timings;
static pthread_mutex_t timedLock=PTHREAD_MUTEX_INITIALIZER;
static MetalStats collect(void){
    pthread_mutex_lock(&timedLock);
    MetalStats t=timings;
    timings=(MetalStats){0};
    pthread_mutex_unlock(&timedLock);
    return t;
}
static void selectPlan(bool gpu){
    compare=gpu;edges=gpu?compareEdges:thermalEdges;phaseName=gpu?compareNames:thermalNames;
}

static uint64_t nowNS(void){return clock_gettime_nsec_np(CLOCK_MONOTONIC);}
static void interrupt(int sig){(void)sig;cancelled=1;}
static bool validLease(void){return !quit&&!cancelled&&nowNS()<atomic_load(&heartbeat);}
static int phase(int seconds){
    int i=0;while(i<4&&seconds>=edges[i+1])i++;return i;
}
static void disableLoad(void){atomic_store(&budget,0);atomic_store(&mixGPU,0);atomic_store(&heartbeat,0);}
static BOOL canStart(PulseData d){
    return d.external==1 && d.lidClosed==0 && d.thermal<2 && d.fans==2 &&
      d.peak>5 && d.peak<90 && d.rpm1>=0 && d.rpm2>=0 && d.target1>=0 && d.target2>=0 && d.gpu>=0;
}

// Fixed-size vector work packets, identical per worker across phases.
static void compute(int index){
    simd_float4 a={0.1f,0.2f,0.3f,0.4f},b=1-a,c=a,d=b;
    volatile float checksum=0;
    while(!quit){
        if(index>=budget||!validLease()){usleep(20000);continue;}
        for(int i=0;i<100000;i++){
            a=a*0.999991f+b*0.000008f;
            b=b*0.999993f+c*0.000006f;
            c=c*0.999992f+d*0.000007f;
            d=d*0.999994f+a*0.000005f;
        }
        checksum=a.x+b.y+c.z+d.w;
        a.x=0.25f+0.05f*checksum;
        atomic_fetch_add(&work,1);
    }
}

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline;
static id<MTLBuffer> buffer;
static BOOL prepareGPU(void){
    device=MTLCreateSystemDefaultDevice();
    if(!device)return NO;
    NSString *source=@"#include <metal_stdlib>\nusing namespace metal;\n"
    "kernel void pulse(device float4 *out [[buffer(0)]],uint id [[thread_position_in_grid]]) {"
    "float4 x=float4(float(id%1021)*.0009f,.23f,.59f,.71f);"
    "for(int i=0;i<512;++i){x=fract(x*1.0741f+x.yzwx*0.7271f+0.01f);}"
    "out[id]=x;}";
    NSError *err=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:source options:nil error:&err];
    if(!lib){fprintf(stderr,"Metal: %s\n",err.localizedDescription.UTF8String);return NO;}
    pipeline=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"pulse"] error:&err];
    queue=[device newCommandQueue];buffer=[device newBufferWithLength:262144*16 options:MTLResourceStorageModePrivate];
    return pipeline&&buffer&&queue;
}
static void graphics(void){
    while(!quit){
        int duty=mixGPU;
        if(duty<1||!validLease()){usleep(20000);continue;}
        @autoreleasepool {
            uint64_t before=nowNS();
            id<MTLCommandBuffer> cmd=[queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder=[cmd computeCommandEncoder];
            if(!encoder){failed=1;break;}
            [encoder setComputePipelineState:pipeline];
            [encoder setBuffer:buffer offset:0 atIndex:0];
            [encoder dispatchThreads:MTLSizeMake(262144,1,1) threadsPerThreadgroup:MTLSizeMake(128,1,1)];
            [encoder endEncoding];[cmd commit];[cmd waitUntilCompleted];
            if(cmd.status!=MTLCommandBufferStatusCompleted){failed=1;break;}
            uint64_t completed=nowNS();
            double microseconds=(completed-before)/1e3;
            double gpu=(cmd.GPUEndTime-cmd.GPUStartTime)*1e6;
            if(duty<100)usleep((useconds_t)MIN(50000,microseconds*(100.-duty)/duty));
            double pacing=(nowNS()-completed)/1e3;
            pthread_mutex_lock(&timedLock);
            timings.batches++;
            if(cmd.GPUStartTime>0&&isfinite(gpu)&&gpu>0&&gpu<=microseconds){
                timings.timed++;
                timings.execUS+=gpu;
                timings.otherUS+=microseconds-gpu;
                timings.pacingUS+=pacing;
            }
            pthread_mutex_unlock(&timedLock);
        }
    }
}
static int limitAt(int stage, int cores){
    if(compare&&stage!=3)return 0;
    if(stage==1)return MAX(1,cores/3);
    if(stage==2)return MAX(1,cores-2);
    if(stage==3)return MAX(1,cores/2);
    return 0;
}
static int gpuLimit(int stage){return (stage==3||(compare&&stage==1))?85:0;}
static NSString *problem(PulseData d){
    if(d.external!=1)return @"外接电源已断开或无法确认供电";
    if(d.lidClosed!=0)return @"屏幕已合上或无法确认开盖";
    if(d.thermal>=2)return @"macOS 报告较高或严重热压力";
    if(compare&&d.peak>=95)return @"达到 GPU 对照停止线 95°C";
    if(d.peak<5||d.fans!=2||d.rpm1<0||d.rpm2<0||d.target1<0||d.target2<0||d.gpu<0)return @"必要的传感器不可用";
    if(d.peak>=105)return @"达到本测试的保守停止线 105°C";
    if(failed)return @"Metal 计算失败";
    return nil;
}

static int run(void){
    // Working directory is a fresh, private report folder chosen by the parent.
    int fd=open("samples.csv",O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if(fd<0)return 9;
    FILE *log=fdopen(fd,"w");
    if(!log){close(fd);return 9;}
    setvbuf(log,NULL,_IOLBF,0);
    fprintf(log,"timestamp,seconds,phase,peak_C,median_C,cpu_pct,gpu_pct,ram_GiB,fan1_rpm,target1_rpm,fan2_rpm,target2_rpm,thermal,cpu_W,gpu_W,system_W,cpu_workers,gpu_duty,cpu_packets_s,gpu_batches_s,sensors,AC,charging,cpu_peak_C,gpu_peak_C,gpu_active_state,metal_timed,metal_exec_us,metal_other_us,metal_pacing_us,metal_batches,display_asleep\n");
    pid_t owner=getppid();
    int cores=(int)MIN(16,NSProcessInfo.processInfo.activeProcessorCount);
    dispatch_group_t jobs=dispatch_group_create();
    // Dedicated threads avoid exhausting a shared dispatch pool during the timed phases.
    for(int i=0;i<cores;i++){
        dispatch_group_enter(jobs);
        [NSThread detachNewThreadWithBlock:^{compute(i);dispatch_group_leave(jobs);}];
    }
    dispatch_group_enter(jobs);
    [NSThread detachNewThreadWithBlock:^{graphics();dispatch_group_leave(jobs);}];
    dispatch_group_enter(jobs);
    [NSThread detachNewThreadWithBlock:^{
        while(!quit){
            if(getppid()!=owner||access("STOP",F_OK)==0||cancelled){
                cancelled=1;disableLoad();break;
            }
            usleep(100000);
        }
        dispatch_group_leave(jobs);
    }];
    IOPMAssertionID assertion=0;
    IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,kIOPMAssertionLevelOn,CFSTR("脉温 · 受控验机"),&assertion);
    NSISO8601DateFormatter *iso=[NSISO8601DateFormatter new];
    iso.timeZone=NSTimeZone.localTimeZone;
    uint64_t start=nowNS(),prev=start;
    int lastStage=-1,bad1=0,bad2=0,hot=0;
    NSString *reason=nil;
    const int end=edges[5];
    for(int tick=0;tick<=end/2;tick++){@autoreleasepool{
        uint64_t due=start+tick*2000000000ull;
        while(!cancelled&&nowNS()<due)usleep(20000);
        if(cancelled){reason=@"手动停止或监护进程已退出";break;}
        uint64_t now=nowNS();double elapsed=(now-start)/1e9,dt=(now-prev)/1e9;
        if(dt>4.5||elapsed>end+4){reason=@"采样中断，停止负载";break;}
        prev=now;
        int stage=phase((int)elapsed);
        PulseData d=pulseSample();
        unsigned long long ops=atomic_exchange(&work,0);
        MetalStats t=collect();
        int n=budget,g=mixGPU;
        int interval=lastStage<0?stage:lastStage;
        NSString *stamp=[iso stringFromDate:NSDate.date];
        CGDirectDisplayID display=CGMainDisplayID();
        int asleep=display==kCGNullDirectDisplay ? -1 : (CGDisplayIsAsleep(display)?1:0);
        fprintf(log,"%s,%.3f,%s,%.2f,%.2f,%.2f,%.2f,%.2f,%.0f,%.0f,%.0f,%.0f,%d,%.4f,%.4f,%.3f,%d,%d,%.2f,%.2f,%d,%d,%d,%.2f,%.2f,%d,%llu,%.3f,%.3f,%.3f,%llu,%d\n",
            stamp.UTF8String,elapsed,phaseName[interval],d.peak,d.median,d.cpu,d.gpu,d.ramGB,
            d.rpm1,d.target1,d.rpm2,d.target2,d.thermal,d.cpuW,d.gpuW,d.systemW,n,g,tick?ops/dt:0,tick?t.batches/dt:0,d.sensorCount,d.external,d.charging,
            d.cpuPeak,d.gpuPeak,d.gpuState,t.timed,t.timed?t.execUS/t.timed:-1,t.timed?t.otherUS/t.timed:-1,t.timed?t.pacingUS/t.timed:-1,t.batches,asleep);
        if(tick%15==0||stage!=lastStage){
            printf("%s %.0fs %s  %.1f C  CPU %.1f%%  GPU %.0f%%  %.0f/%.0f  %.0f/%.0f  thermal %d  W %.2f/%.2f/%.2f\n",
                   stamp.UTF8String,elapsed,phaseName[stage],d.peak,d.cpu,d.gpu,d.rpm1,d.target1,d.rpm2,d.target2,d.thermal,d.cpuW,d.gpuW,d.systemW);fflush(stdout);
        }
        reason=problem(d);
        if(ferror(log))reason=@"写入采样失败";
        if(nowNS()-now>3000000000ull)reason=@"传感器响应超时";
        if(tick>0&&d.cpu<0)reason=@"CPU 采样中断";
        if(stage==1&&lastStage==0&&d.peak>=80)reason=@"基线温度偏高，未启动负载";
        if(compare&&(stage==1||stage==3)&&stage!=lastStage&&d.peak>=70)reason=@"阶段开始前温度较高，对照停止";
        bad1=(d.target1>1000&&d.rpm1<d.target1*.5)?bad1+1:0;
        bad2=(d.target2>1000&&d.rpm2<d.target2*.5)?bad2+1:0;
        if(MAX(bad1,bad2)>=(compare?5:8))reason=@"风扇持续未跟上目标";
        hot=d.peak>=100?hot+1:0;
        if(hot>=4)reason=@"多次达到本测试停止线 100°C";
        if(reason||tick==end/2||cancelled)break;
        int full=limitAt(stage,cores),gpuFull=gpuLimit(stage);
        if(stage!=lastStage){n=full;g=gpuFull;}
        // Back off before the abort limits. A zero budget is a real pause.
        if(d.peak>=(compare?93:98)){n=0;g=0;}
        else if(d.peak>=(compare?91:93)){n=MAX(0,n-2);g=MAX(0,g-15);}
        else if(d.peak<(compare?86:88)){n=MIN(full,n+1);g=MIN(gpuFull,g+5);}
        n=MIN(full,n);g=MIN(gpuFull,g);
        lastStage=stage;
        if(!cancelled){
            budget=n;mixGPU=g;
            heartbeat=MIN(now+4500000000ull,start+(uint64_t)edges[stage+1]*1000000000ull);
        }
    }}
    disableLoad();quit=1;
    if(assertion)IOPMAssertionRelease(assertion);
    dispatch_group_wait(jobs,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC));
    if(cancelled&&!reason)reason=@"用户已停止";
    if(fclose(log)!=0&&!reason)reason=@"记录未写完";
    NSString *state=reason?:@"完成";
    [state writeToFile:@"status.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    printf("%s\n",state.UTF8String);
    return reason?2:0;
}
int main(int argc,const char *argv[]){@autoreleasepool{
    if(argc!=2)return 64;
    if(!strcmp(argv[1],"--selftest")){
        NSCAssert(phase(299)==0&&phase(300)==1&&phase(600)==2&&phase(1200)==3&&phase(1800)==4,@"phase");
        NSCAssert(!validLease()&&limitAt(0,15)==0&&limitAt(4,15)==0,@"isolation");
        PulseData fake={.external=1,.peak=45,.fans=2};
        NSCAssert(canStart(fake)&&!problem(fake),@"preflight");
        fake.thermal=2;NSCAssert(problem(fake)!=nil,@"thermal stop");
        fake.thermal=0;fake.peak=105;NSCAssert(problem(fake)!=nil,@"temperature stop");
        fake.peak=40;fake.rpm1=-1;NSCAssert(problem(fake)!=nil,@"sensor stop");
        selectPlan(true);
        NSCAssert(phase(179)==0&&phase(180)==1&&phase(660)==2&&phase(900)==3&&phase(1500)==4&&edges[5]==1800,@"gpu plan");
        NSCAssert(limitAt(1,15)==0&&gpuLimit(1)==85&&limitAt(3,15)==7&&gpuLimit(3)==85,@"matched gpu");
        for(int i=0;i<5;i+=2)NSCAssert(!limitAt(i,15)&&!gpuLimit(i),@"cooling");
        fake.rpm1=0;fake.peak=95;NSCAssert(problem(fake)!=nil,@"gpu stop");
        puts("phase, lease and stop tests OK");return 0;
    }
    selectPlan(!strcmp(argv[1],"--gpu-30-min"));
    if(!compare&&strcmp(argv[1],"--preflight")&&strcmp(argv[1],"--run-40-min"))return 64;
    signal(SIGTERM,interrupt);signal(SIGINT,interrupt);signal(SIGHUP,interrupt);
    signal(SIGPIPE,SIG_IGN);
    PulseData d=pulseSample();
    if(!canStart(d)){fprintf(stderr,"preflight failed %.1f C AC %d lid %d fan count %d GPU %.0f\n",d.peak,d.external,d.lidClosed,d.fans,d.gpu);return 3;}
    if(!prepareGPU()){fprintf(stderr,"Metal unavailable\n");return 4;}
    printf("preflight OK %.1f C, %.0f/%.0f %.0f/%.0f, %s\n",d.peak,d.rpm1,d.target1,d.rpm2,d.target2,device.name.UTF8String);fflush(stdout);
    if(!strcmp(argv[1],"--preflight"))return 0;
    // Per-user advisory lock prevents overlapping runs, even in different folders.
    NSURL *tmp=NSFileManager.defaultManager.temporaryDirectory;
    int lock=open([[tmp URLByAppendingPathComponent:@"org.macpulse.monitor.check.lock"] fileSystemRepresentation],O_RDWR|O_CREAT|O_NOFOLLOW,0600);
    if(lock<0||flock(lock,LOCK_EX|LOCK_NB)!=0){fprintf(stderr,"check busy\n");return 5;}
    return run();
}}

