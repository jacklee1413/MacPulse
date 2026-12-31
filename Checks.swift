#if CHECK
import Foundation
import SwiftUI
import AppKit

@main struct Checks {
    static func data(peak:Double = 43.6) -> PulseData {
        var v=PulseData()
        v.batteryPercent = -1
        v.peak=peak;v.median=38.1;v.cpu=6.8;v.gpu=32;v.ramGB=20.6
        v.thermal=0;v.fans=2;v.rpm1=2316;v.target1=2317;v.rpm2=2501;v.target2=2502
        v.cpuW = -1;v.gpuW=0.6;v.systemW=9.8;v.external=1;v.charging=0;v.sensorCount=42
        return v
    }
    static func fixture(_ folder:URL)throws {
        var csv="header\n"
        for t in stride(from:0,through:2400,by:2) {
            let p=CheckPlan.thermal.at(max(t-1,0))
            let cpu=p == .cpu || p == .mixed
            let gpu=p == .mixed
            let fan=cpu ? 5100 : 0
            let row="2026-01-01T00:00:00Z,\(t),\(p.code),\(cpu ? 79 : 40),38,12,17,22,\(fan),\(fan),\(fan),\(fan),0,-1,1,8,\(cpu ? 8 : 0),\(gpu ? 85 : 0),\(cpu ? 200 : 0),\(gpu ? 42 : 0),42,1,0\n"
            csv+=row
        }
        let f=folder.appendingPathComponent("samples.csv"), flag=folder.appendingPathComponent("status.txt")
        try csv.write(to:f,atomically:true,encoding:.utf8)
        let noStatus=try CheckReport(directory:folder)
        precondition(!noStatus.complete)
        try "完成".write(to:flag,atomically:true,encoding:.utf8)
        let full=try CheckReport(directory:folder)
        precondition(full.complete && full.group(.idle).count == 151)
        let page=try String(contentsOf:full.write(to:folder),encoding:.utf8)
        precondition(page.contains("五阶段已记录") && page.contains("300 个区间同时完成") && page.contains("CPU 独立功耗"))
        try String(csv.prefix(300)).write(to:f,atomically:true,encoding:.utf8)
        let partial=try CheckReport(directory:folder)
        precondition(!partial.complete)
        precondition(CheckRow("2026,abc,other") == nil)
    }
    static func gpuFixture(_ folder:URL)throws {
        let plan=CheckPlan.graphics
        precondition(plan.at(179) == .baseline && plan.at(180) == .gpu && plan.at(660) == .cool)
        precondition(plan.at(900) == .mixed && plan.at(1500) == .recovery && plan.duration==1800)
        var csv="header\n"
        for t in stride(from:0,through:1800,by:2) {
            let phase=plan.at(max(0,t-1))
            let gpu=phase == .mixed || phase == .gpu
            let cpu=phase == .mixed
            let work=cpu ? "7,85,200,1000":gpu ? "0,85,0,1000":"0,0,0,0"
            let timed=gpu ? "10,2000,700,130,170,2000":"1,0,-1,-1,-1,0"
            csv+="2026-02-01T00:00:00Z,\(t),\(phase.code),\(gpu ? 78:40),38,12,17,22,3000,3000,3000,3000,0,-1,1,8,\(work),42,1,0,-1,-1,\(timed),0\n"
        }
        let f=folder.appendingPathComponent("samples.csv")
        try csv.write(to:f,atomically:true,encoding:.utf8)
        try "完成".write(to:folder.appendingPathComponent("status.txt"),atomically:true,encoding:.utf8)
        let r=try CheckReport(directory:folder)
        precondition(r.complete && r.group(.gpu).count==240 && r.group(.mixed).count==300)
        precondition(r.plan == .graphics && r.matchedWindows(.gpu)?.0.execution==700)
        let page=try String(contentsOf:r.write(to:folder),encoding:.utf8)
        precondition(page.contains("GPU 对照报告") && page.contains("相同时长对照") && !page.contains("CPU 阶段有"))
        let sleep=csv.replacingOccurrences(of:",2000,0\n",with:",2000,1\n")
        let mismatch=zip(csv.split(separator:"\n"),sleep.split(separator:"\n")).map{ old,new in
            old.contains(",mixed,") ? String(new):String(old)
        }.joined(separator:"\n")
        try mismatch.write(to:f,atomically:true,encoding:.utf8)
        let dark=try CheckReport(directory:folder)
        let darkText=try String(contentsOf:dark.write(to:folder),encoding:.utf8)
        precondition(dark.complete && !darkText.contains("相同时长对照") && darkText.contains("两段屏幕状态不同"))
        let malformed=csv.replacingOccurrences(of:",2000,700,130",with:",2001,700,130")
        try malformed.write(to:f,atomically:true,encoding:.utf8)
        let bad=try CheckReport(directory:folder)
        precondition(!bad.complete && bad.invalidRows==540)
        let altered=csv.replacingOccurrences(of:",0,85,0,1000,",with:",0,65,0,1000,")
        try altered.write(to:f,atomically:true,encoding:.utf8)
        let adaptive=try CheckReport(directory:folder)
        precondition(adaptive.complete && adaptive.matchedWindows(.gpu)==nil)
        let x=CheckRow("2026,2,gpu,70,60,0,50,12,0,0,0,0,0,-1,1,8,0,85,0,50,42,1,0,-1,-1,4,100,900,50,80,100")!
        let y=CheckRow("2026,4,gpu,70,60,0,50,12,0,0,0,0,0,-1,1,8,0,85,0,100,42,1,0,-1,-1,5,200,600,20,20,200")!
        let w=MetalWindow([x,y])
        precondition(w.execution==700 && w.other==30 && w.pacing==40 && w.usable)
        print("30 分钟阶段、计时覆盖、加权耗时、无效数据及减载回归通过。")
    }
    static func cpuTests(_ folder:URL)throws {
        let t:Int64=24_000_000
        let idle=cpuCoreEvaluate(2,[t,t,0,0],[1344,4380],2)
        let cool=cpuCoreEvaluate(2,[0,t,t,0],[1344,4380],2)
        let fast=cpuCoreEvaluate(2,[0,0,t/2,3*t/2],[1308,4608],2)
        precondition(idle.activeTicks==0 && cool.activeTicks==t && fast.activeTicks==2*t)
        precondition(cpuCoreEvaluate(2,[0,0,t,t],[4608,1308],2).activeTicks<0)
        precondition(cpuCoreEvaluate(2,[0,0,t,0],[1344,4380],2).activeTicks<0)
        precondition(cpuCoreEvaluate(2,[0,-1,t,t],[1344,4380],2).activeTicks<0)
        var cores=Array(repeating:idle,count:15)
        var signals=Array(repeating:CPUTrigger(inactive:2*t,active:0),count:27)
        func eval()->CPUClockData {cpuClockEvaluate(2,cores,5,signals,27)}
        precondition(eval().activeMHz==0 && eval().limitedSeconds==0)
        cores[0]=cool
        let light=eval()
        precondition(light.activeMHz==1344 && light.superMHz==0 && light.limitedSeconds==0)
        cores[14]=fast
        let normal=eval()
        precondition(normal.performanceMHz==1344 && normal.superMHz==3783 && normal.activeMHz==2970)
        precondition(cpuClockEvaluate(2,nil,5,signals,27).limitedSeconds==0)
        precondition(cpuClockEvaluate(2,cores,5,signals,26).limitedSeconds == -1)
        precondition(cpuClockEvaluate(10,cores,5,signals,27).seconds == -1)
        signals[0]=CPUTrigger(inactive:0,active:0)
        let missing=eval()
        precondition(missing.activeMHz==2970 && missing.limitedSeconds == -1)
        signals[0]=CPUTrigger(inactive:t*7/4,active:t/4)
        let one=eval()
        precondition(one.limitedSeconds==0.25 && one.upperSeconds==0.25)
        signals[26]=CPUTrigger(inactive:3*t/2,active:t/2)
        let multi=eval()
        precondition(multi.limitedSeconds==0.5 && multi.upperSeconds==0.75)
        signals[1]=CPUTrigger(inactive:0,active:2*t)
        precondition(eval().limitedSeconds==2 && eval().upperSeconds==2)
        let path=folder.appendingPathComponent("cpu")
        let m=Monitor(start:false,folder:path),c=m.processor
        let now=Date()
        func push(_ v:CPUClockData,_ offset:Double){
            c.accept(ClockSample(v),at:now.addingTimeInterval(offset))
        }
        m.update(Sample(point:Point(data(),at:now),apps:[]))
        push(light,0)
        precondition(c.reading.status=="未见" && c.reading.totalText=="0 秒" && m.events.isEmpty)
        push(one,2);push(multi,4);push(one,6)
        precondition(c.reading.status=="有触发" && c.reading.latestText=="≥1.00 秒")
        precondition(c.reading.recent?.windows==3 && c.reading.totalUpper==1.25)
        precondition(m.events.count==1 && m.events.first?.cpuLimit?.seconds==1)
        precondition(m.graphics.reading.total==0 && m.events.first?.gpuLimit==nil)
        push(missing,8)
        precondition(c.reading.status=="未知" && c.reading.total==1 && c.reading.gaps)
        push(one,40)
        precondition(c.reading.mhz==nil && c.reading.limited==nil && c.reading.total==1)
        push(one,42);push(normal,44)
        precondition(c.reading.total==1.25 && c.reading.latestText=="250 毫秒")
        m.graphics.accept(ClockSample(GPUClockData(seconds:2,activeMHz:1282,limitedSeconds:0.18,primary:9)),at:now)
        m.flush()
        let restored=Monitor(start:false,folder:path)
        precondition(restored.events.count==3 && restored.events.first?.gpuLimit?.seconds==0.18)
        precondition(restored.events.last?.cpuLimit?.upperSeconds==1.25)
        let past=ClockActivity(recent:restored.events.last?.cpuLimit)
        precondition(past.totalText=="—" && past.latestText=="≥1.00 秒")
        print("CPU 双组驻留、轻载/空闲、计数缺失、重叠时长上下界、分段、休眠间隔及 CPU/GPU 独立重载通过。")
    }

    static func gpuTests(_ folder:URL)throws {
        var weights=[Double](repeating:0,count:16)
        weights[1]=338;weights[2]=486
        var ticks=[Int64](repeating:0,count:16)
        ticks[0]=24_000_000;ticks[1]=18_000_000;ticks[2]=6_000_000
        let active=gpuClockEvaluate(2,ticks,weights,6_000_000,42_000_000,0)
        precondition(active.activeMHz==375 && active.primary==1 && active.limitedSeconds==0.25)
        ticks[15]=1
        precondition(gpuClockEvaluate(2,ticks,weights,0,48_000_000,0).activeMHz == -1)
        ticks[15]=0
        let missing=gpuClockEvaluate(2,ticks,weights,-1,0,0)
        precondition(missing.limitedSeconds == -1 && missing.activeMHz==375)
        precondition(gpuClockEvaluate(12,ticks,weights,0,0,0).seconds == -1)
        let idle=gpuClockEvaluate(2,[48_000_000]+[Int64](repeating:0,count:15),weights,0,48_000_000,0)
        let cool=gpuClockEvaluate(2,ticks,weights,0,48_000_000,0)
        let test=folder.appendingPathComponent("gpu")
        let m=Monitor(start:false,folder:test),g=m.graphics
        let base=Date()
        m.update(Sample(point:Point(data(),at:base),apps:[]))
        func push(_ v:GPUClockData,_ t:Double){g.accept(ClockSample(v),at:base.addingTimeInterval(t))}
        push(idle,0);precondition(g.reading.frequency=="空闲" && !g.reading.detected)
        push(cool,2);precondition(g.reading.total==0 && m.events.isEmpty)
        push(active,4);push(active,6)
        precondition(g.reading.detected && g.reading.total==0.5 && g.reading.recent?.seconds==0.5)
        precondition(m.events.count==1 && m.events.first?.gpuLimit?.windows==2)
        push(cool,8);push(active,10)
        precondition(g.reading.total==0.75 && g.reading.recent?.seconds==0.25 && m.events.count==2)
        push(missing,12);precondition(g.reading.status=="未知" && g.reading.total==0.75)
        push(active,72);precondition(g.reading.limited==nil && g.reading.gaps && g.reading.total==0.75)
        push(active,74);push(cool,76)
        precondition(!g.reading.detected && g.reading.total==1 && m.events.count==3)
        m.flush()
        let loaded=Monitor(start:false,folder:test)
        precondition(loaded.events.count==3 && loaded.events.last?.gpuLimit?.seconds==0.5)
        let restored=ClockActivity(recent:loaded.events.first?.gpuLimit)
        precondition(restored.total==0 && restored.latestText=="250 毫秒" && restored.totalText=="—")
        precondition(limitDuration(0.00012)=="<1 毫秒" && limitDuration(9.7316)=="9.73 秒")
        print("GPU 空闲、驻留加权、未知档、计时、分段、缺失、休眠与保存重载通过。")
    }
    static func replay(_ dir:URL)throws {
        let table=try String(contentsOf:dir.appendingPathComponent("频率表.txt"),encoding:.utf8)
        var values=[Double](repeating:0,count:16)
        for item in table.split(whereSeparator: \.isWhitespace) where item.first=="P" {
            let pair=item.split(separator:"=")
            if pair.count==2,let index=Int(pair[0].dropFirst()),(1...15).contains(index),let f=Double(pair[1]) {
                values[index]=f
            }
        }
        let csv=try String(contentsOf:dir.appendingPathComponent("驻留.csv"),encoding:.utf8)
        var g=ClockActivity(),n=0,hits=0
        var active=[0.0,0.0],sum=[0.0,0.0]
        for row in csv.split(whereSeparator:\.isNewline).dropFirst(){
            let v=row.split(separator:",").compactMap{Double($0)}
            precondition(v.count==25)
            let ticks=v[9...].map{Int64($0)}
            let r=gpuClockEvaluate(v[2],ticks,values,Int64(v[6]),Int64(v[7]),Int64(v[8]))
            precondition(abs(r.activeMHz-v[3])<0.001 || (r.activeMHz==0 && v[3]<0))
            g.consume(ClockSample(r),at:Date(timeIntervalSince1970:v[0]))
            n+=1
            if g.detected {hits+=1}
            if (91...330).contains(n) || (451...750).contains(n) {
                let section=n<400 ? 0:1
                let weight=Double(ticks.dropFirst().reduce(Int64(0),+))
                sum[section]+=r.activeMHz*weight;active[section]+=weight
            }
        }
        let f0=sum[0]/active[0],f1=sum[1]/active[1]
        print("本机常亮复测回放",n,hits,g.totalText,f0,f1)
        precondition(n==902 && hits==52 && !g.gaps && abs(g.total-9.7315986667)<0.000001)
        precondition(abs(f0-1612.95366)<1 && abs(f1-1007.42116)<1)
    }
    static func resourceTests() throws {
        let scale=CPUScale(cores:15)
        precondition(scale.shareText(40.3)=="2.7%" && scale.shareText(100)=="6.7%")
        precondition(scale.shareText(225)=="15.0%" && scale.shareText(1500)=="100.0%")
        precondition(scale.shareText(0.1)=="<0.1%" && scale.shareText(0)=="0.0%")
        precondition(CPUScale(cores:8).share(200)==25 && CPUScale(cores:0).share(40)==nil)
        for bad in [Double.nan, .infinity,-1,1600] {precondition(scale.share(bad)==nil)}
        let items=Sample.group("110.0 4096 /Demo.app/Contents/First\n115.0 1024 /Demo.app/Contents/Second\n40.3 223232 WindowServer\n-1 10 invalid\n")
        let s=Sample(point:Point(data(),pressure:.normal),apps:items)
        precondition(items.count==2 && s.cpuLeader?.count==2 && s.cpuLeader?.cpu==225)
        precondition(s.cpuLeader?.mb==5 && s.point.cpu==6.8 && s.point.pressure == .normal)
        for (flag,title) in [(UInt32(1),"正常"),(2,"偏高"),(4,"紧张")] {
            let state=MemoryPressure(rawValue:flag)
            precondition(state?.title==title)
            let encoded=try JSONEncoder().encode(Point(data(),pressure:state))
            let decoded=try JSONDecoder().decode(Point.self,from:encoded)
            precondition(decoded.pressure==state)
        }
        precondition(MemoryPressure(rawValue:0)==nil && MemoryPressure(rawValue:3)==nil)
        let legacy=try JSONEncoder().encode(Point(data()))
        precondition(!String(decoding:legacy,as:UTF8.self).contains("pressure"))
        let oldPoint=try JSONDecoder().decode(Point.self,from:legacy)
        precondition(oldPoint.pressure==nil)
        print("单核与整机 CPU 折算、合并进程、内存压力、未知值、旧版读取通过。")
    }
    static func trailTests(_ directory:URL) throws {
        let root=directory.appendingPathComponent("history-test")
        let now=Date(timeIntervalSince1970:1_800_000_000)
        let first=TrailMinute.key(now)
        func sample(_ offset:Double,_ temp:Double,_ cpu:Double,_ name:String) -> Sample {
            var p=data(peak:temp)
            p.cpu=cpu
            let items=[Item(id:"/Private/Path/\(name).app",cpu:90,mb:114,count:1),
                       Item(id:"/Tools/Render.app",cpu:38,mb:122,count:2),
                       Item(id:"/Tools/Viewer.app",cpu:40,mb:222,count:1),
                       Item(id:"/Tools/Other.app",cpu:12,mb:18,count:1)]
            return Sample(point:Point(p,at:now.addingTimeInterval(offset)),apps:items)
        }
        var day=DayTrail()
        for i in 0...1500 {
            _=day.record(sample(Double(i*60),i==82 ? 88:43,i==121 ? 97:11,"Demo"))
        }
        precondition(day.minutes.count==1440 && day.minutes.first?.id==first+61)
        precondition(day.maximum(false)?.id==first+82 && day.maximum(true)?.id==first+121)
        _=day.record(sample(1505*60,0,-1,"Unknown"))
        precondition(day.minutes.last?.heat==nil && day.minutes.last?.load==nil)
        precondition(day.adjacent(first+1505,forward:false,cpuMode:true)==first+1500)
        _=day.record(sample(1502*60,65,10,"Time change"))
        precondition(day.minutes.last?.id==first+1502 && Set(day.minutes.map(\.id)).count==day.minutes.count)
        let m=Monitor(start:false,folder:root,now:now)
        let initial=sample(0,79,80,"Render A")
        m.update(initial)
        let over=sample(5,90,60,"Render B")
        m.update(Sample(point:over.point,apps:initial.apps,appsAt:now))
        precondition(m.events.first?.lead=="—" && m.trail.minutes.first?.heat?.top==nil)
        m.attachApps(over.apps,at:now.addingTimeInterval(2))
        precondition(m.events.first?.top==nil)
        m.attachApps(over.apps,at:now.addingTimeInterval(5.1))
        let top=m.events.first!.top!
        precondition(top.rows.map(\.name)==["Render B","Viewer","Render"])
        precondition(m.trail.minutes.first?.heat?.top==top)
        precondition(m.trail.minutes.first?.load?.top?.rows.first?.name=="Render A")
        m.update(sample(10,62,19,"Idle"))
        m.update(sample(3660,58,20,"Next hour"))
        m.flush()
        let later=Monitor(start:false,folder:root,now:now.addingTimeInterval(3661))
        precondition(!later.trailUnavailable && later.trail.minutes.count==2)
        precondition(later.events.first?.top==top && later.events.first?.ended==now.addingTimeInterval(10))
        precondition(later.trail.adjacent(first,forward:true,cpuMode:false)==first+61)
        precondition(later.trail.minutes.first?.heat?.top==top)
        let saved=try Data(contentsOf:root.appendingPathComponent("events.json"))
        let savedTrail=try Data(contentsOf:root.appendingPathComponent("history.sqlite"))
        for bytes in [saved,savedTrail] {
            let raw=String(decoding:bytes,as:UTF8.self)
            precondition(!raw.contains("Private") && !raw.contains(".app") && !raw.contains("Other"))
        }
        let expired=Monitor(start:false,folder:root,now:now.addingTimeInterval(86400))
        precondition(expired.trail.minutes.count==1 && expired.trail.minutes.first?.id==first+61)
        var old=m.events[0]
        old.top=nil
        let raw=try JSONEncoder().encode(old)
        let decoded=try JSONDecoder().decode(Event.self,from:raw)
        precondition(decoded.top==nil && decoded.lead==old.lead)
        let damaged=directory.appendingPathComponent("bad-trail")
        try Storage.create(damaged)
        let file=damaged.appendingPathComponent("history.sqlite")
        let garbage=Data("invalid history file".utf8)
        try garbage.write(to:file)
        let bad=Monitor(start:false,folder:damaged,now:now)
        bad.update(initial);bad.flush()
        let untouched=try Data(contentsOf:file)
        precondition(bad.trailUnavailable && untouched==garbage && bad.trail.minutes.count==1)
        InterfaceLanguage.shared.select(english:true)
        precondition(ui("24 小时")=="24 hours" && ui("等待起转")=="Starting")
        precondition(ui("风扇持续未跟上目标")=="Fans remained below target")
        precondition(decoded.displayTitle.hasPrefix("Peak ") && CheckPlan.graphics.displayName=="GPU comparison · 30 min")
        precondition(displayDuration(0.09)=="90 ms" && displayDuration(65)=="1m 5s")
        InterfaceLanguage.shared.select(english:false)
        precondition(decoded.displayTitle==decoded.title && ui("散热")=="散热")
        print("24h retention, separate peaks, app timing, gaps, clock change, reload, privacy, legacy events, corruption and languages OK")
    }

    static func dashboardTests() throws {
        let now=Date()
        let old=Point(data(),at:now)
        let raw=try JSONEncoder().encode(old)
        let restored=try JSONDecoder().decode(Point.self,from:raw)
        precondition(restored.cpuMean==nil && restored.batteryMean==nil && restored.gpuMean==nil)
        precondition(MenuGrid(old,now:now).cpu=="—" && MenuGrid(old,now:now).battery=="—")
        precondition(!restored.hasDuctReading)
        var air=data(peak:52.5)
        air.leftDuctC=35.25;air.rightDuctC=37.625
        let both=Point(air,at:now)
        let saved=try JSONDecoder().decode(Point.self,from:JSONEncoder().encode(both))
        precondition(saved.leftDuctC==35.25 && saved.rightDuctC==37.625 && saved.hasDuctReading)
        precondition(saved.peak==52.5 && saved.fans==old.fans)
        air.leftDuctC = .nan
        precondition(Point(air).leftDuctC==nil && Point(air).rightDuctC==37.625)
        air.leftDuctC=36.375;air.rightDuctC = -1
        precondition(Point(air).leftDuctC==36.375 && Point(air).rightDuctC==nil)
        air.fans=0;air.rightDuctC=34
        precondition(!Point(air).hasDuctReading)
        air.fans=2;air.leftDuctC=0;air.rightDuctC=125
        precondition(!Point(air).hasDuctReading)
        print("左右风道、旧事件、单侧缺测、哨兵值、无风扇机型及转速隔离通过。")
        precondition(Point.percent(used:13.4,total:16)==83.75)
        precondition(Point.percent(used:2,total:0)==nil && Point.percent(used:0,total:16)==0)
        precondition(Point.percent(used:17,total:16)==nil && Point.percent(used:.nan,total:16)==nil)
        var v=data(peak:70.1)
        v.cpuMean=49.5;v.cpuPeak=56.7;v.cpuSensors=53
        v.gpuMean=45.2;v.gpuPeak=47.4;v.gpuSensors=42
        v.batteryMean=30.3;v.batterySensors=6;v.batteryPercent=0
        v.ramGB=Point.memoryGB*0.85
        let p=Point(v,at:now,pressure:.normal)
        let decoded=try JSONDecoder().decode(Point.self,from:JSONEncoder().encode(p))
        precondition(decoded.cpuMean==49.5 && decoded.cpuSensors==53 && decoded.batteryPercent==0)
        precondition(decoded.gpuMean==45.2 && decoded.batteryMean==30.3 && decoded.peak==70.1)
        let grid=MenuGrid(decoded,now:now)
        precondition(grid.cpu=="50°" && grid.gpu=="45°" && grid.battery=="30°" && grid.memory=="85%")
        precondition(MenuReading.title(p,now:now)=="70°C" && p.pressure == .normal)
        let stale=MenuGrid(p,now:now.addingTimeInterval(17))
        precondition([stale.cpu,stale.gpu,stale.battery,stale.memory].allSatisfy{$0=="—"})
        precondition(MenuGrid(nil).battery=="…")
        v.gpuMean = .nan;v.cpuSensors=0;v.batteryMean=999;v.batteryPercent=105;v.ramGB = -1
        let missing=Point(v)
        precondition(missing.cpuMean==nil && missing.gpuMean==nil && missing.memoryPercent==nil)
        precondition(missing.batteryMean==nil && missing.batteryPercent==nil)
        precondition(grid.charge==0 && stale.charge==nil && MenuGrid(missing).charge==nil)
        precondition(Point.percent(used:30,total:48)==62.5)
        let monitor=Monitor(start:false,folder:nil)
        let editor=Item(id:"/Local/Editor.app",cpu:37,mb:100,count:1)
        monitor.update(Sample(point:p,apps:[editor]))
        var hot=data(peak:52)
        hot.gpuMean=83;hot.gpuPeak=85;hot.gpuSensors=2
        let next=Point(hot,at:now.addingTimeInterval(5))
        monitor.update(Sample(point:next,apps:[editor],appsAt:now))
        precondition(monitor.recentTops[next.at]==nil)
        monitor.attachApps([Item(id:"/Local/Video.app",cpu:200,mb:100,count:1)],at:now.addingTimeInterval(6))
        precondition(monitor.recentTops[next.at]?.rows.first?.name=="Video" && monitor.recentTops[now]?.rows.first?.name=="Editor")
        let zones=ThermalWindow(values:monitor.last(300),combined:false)
        precondition(zones.peak?.at==next.at && zones.nearest(now.addingTimeInterval(3.5))==next.at)
        precondition(ThermalWindow(values:monitor.last(300),combined:true).peak?.at==now)
        precondition(zones.nearest(now.addingTimeInterval(-10))==nil && ThermalWindow(values:[missing],combined:false).peak==nil)
        monitor.update(Sample(point:Point(hot,at:now.addingTimeInterval(25)),apps:[]))
        precondition(monitor.history.count==1 && monitor.recentTops.isEmpty)
        print("双行温度、内存比例、缺测与旧记录、分区和综合峰值、拖选时间、应用对齐及断档清理通过。")
    }

    @MainActor static func logic() throws {
        try dashboardTests()
        try resourceTests()
        // macOS may spell TMPDIR via /var. SQLite's NOFOLLOW also rejects
        // symlinks in parent components, so resolve only the system temp root.
        guard let resolved=realpath(FileManager.default.temporaryDirectory.path,nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(resolved) }
        let folder=URL(fileURLWithPath:String(cString:resolved),isDirectory:true)
            .appendingPathComponent(UUID().uuidString,isDirectory:true)
        try Storage.create(folder)
        defer {try? FileManager.default.removeItem(at:folder)}
        try trailTests(folder)
        try SamplingChecks.run(folder.appendingPathComponent("trace"))
        let m=Monitor(start:false,folder:folder)
        let base=Date()
        let initial=Point(data(),at:base)
        precondition(MenuReading.title(initial,now:base)=="44°C")
        precondition(MenuReading.title(nil)=="…°C")
        precondition(MenuReading.title(initial,now:base.addingTimeInterval(17))=="—°C")
        precondition(MenuReading.title(Point(data(peak:-1)))=="—°C")
        let demo=Sample.group("60.0 1048576 /Some/App A.app/Contents/MacOS/A\n10.0 2097152 /Some/App A.app/Contents/Frameworks/Sub.app/Contents/MacOS/Sub\n")
        precondition(demo.count==1 && demo.first?.name=="App A" && demo.first?.cpu==70 && demo.first?.mb==3072)
        func feed(_ t:Int,_ reading:PulseData){
            m.update(Sample(point:Point(reading,at:base.addingTimeInterval(Double(t))),apps:demo))
        }
        feed(0,data());precondition(m.notices.isEmpty)
        for t in stride(from:5,through:30,by:5){feed(t,data())}
        precondition(m.notices.count==2 && m.events.count==2)
        precondition(m.notices.first?.title.contains("≈ 占整机")==true)
        feed(35,data(peak:76.6))
        precondition(m.events.first?.kind=="温度" && m.events.first?.point.peak==76.6)
        feed(40,data(peak:77));precondition(m.events.count==3)
        precondition(m.events.first?.point.peak==77 && m.events.first?.started==base.addingTimeInterval(35))
        feed(45,data(peak:69))
        precondition(m.events.first?.ended==base.addingTimeInterval(45))
        m.mark("键盘区 · 偏暖")
        m.flush()
        let restored=Monitor(start:false,folder:folder)
        precondition(restored.events.count==4 && restored.events.first?.point.rpm1==2316)
        let persisted=try String(contentsOf:folder.appendingPathComponent("events.json"),encoding:.utf8)
        precondition(!persisted.contains("Contents") && !persisted.contains("/Some"))
        feed(80,data());precondition(m.notices.isEmpty && m.history.count==1)
        m.front=demo[0].id
        var off=data();off.rpm1=0;off.target1=0
        for t in stride(from:85,through:120,by:5){feed(t,off)}
        precondition(m.notices.isEmpty && m.fanWarnings.isEmpty)
        precondition(m.sample?.point.fans[0].state=="已停转")
        off.rpm1 = -1;feed(125,off)
        precondition(m.sample?.point.fans[0].state=="无法读取")
        off.rpm1=0;off.target1=2400
        for t in stride(from:130,through:160,by:5){feed(t,off)}
        precondition(m.fanWarnings.count==1)
        off.rpm1=2380;feed(165,off);precondition(m.fanWarnings.isEmpty)
        off.fans=0;feed(170,off);precondition(m.sample!.point.fans.isEmpty)
        off.peak = -1;feed(190,off);precondition(m.average < 0)
        m.flush()
        try fixture(folder)
        try gpuFixture(folder)
        try gpuTests(folder)
        try cpuTests(folder)
        print("应用分组、持续提醒、休眠间隙、体感、记录重载、风扇缺失与停转、报告完整性测试通过。")
    }
    static func argsForTrends()->Bool {CommandLine.arguments.contains("--preview-trends")}
    @MainActor static func preview(_ folder: URL, bundle: URL) throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let m=Monitor(start:false,folder:nil), job=Inspection(root:folder,bundle:bundle)
        let now=Calendar.current.date(from:DateComponents(year:2026,month:12,day:15,hour:15,minute:6,second:24))!
        let dark=CommandLine.arguments.contains("--preview-dark")
        let missing=CommandLine.arguments.contains("--preview-missing")
        let english=CommandLine.arguments.contains("--preview-en")
        NSApp.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        InterfaceLanguage.shared.select(english:english)
        // A synthetic multi-day fixture only for the explicit trend preview.
        if argsForTrends() {
            let start=Date(timeIntervalSince1970:floor(now.timeIntervalSince1970/60)*60-600)
            for day in (0...13).reversed() where day != 8 {
                for tick in 0..<(day==0 ? 120:181) {
                    let at=start.addingTimeInterval(Double(tick*5-day*86400))
                    var p=data(peak:day==0 ? (tick<60 ? 64:57):Double(51+day%4))
                    p.cpu=12;p.gpu=32
                    let elevated=tick/12<(day==0 ? 1:day*7%11)
                    m.update(Sample(point:Point(p,at:at,pressure:elevated ? .warning:.normal),apps:[]))
                }
            }
        }
        for i in 0..<1434 where !argsForTrends() && !(210...500).contains(i) && !(990...1080).contains(i) {
            let x=Double(i)
            let rising=(700...805).contains(i) || (1290...1360).contains(i)
            let t=44+sin(x/55)*3+sin(x/16)*3+abs(sin(x/4))*4+(rising ? 18.0:0.0)
            var p=data(peak:t)
            p.cpu=5+abs(sin(x/35))*9+(rising ? 32:0)
            let item=Item(id:rising ? "Video Export":"WindowServer",cpu:rising ? 128:17,mb:235,count:1)
            m.update(Sample(point:Point(p,at:now.addingTimeInterval(Double(i-1439)*60)),apps:[item]))
        }
        for i in 0...60 where !argsForTrends() || i==60 {
            let x=Double(i)
            func pulse(_ t:Double,_ width:Double)->Double { exp(-pow((x-t)/width,2)) }
            let wave=15*pulse(10,2.2)+12*pulse(15,3.2)+26*pulse(33,4.6)+17*pulse(50,2.7)
            var d=data(peak:55+wave+1.8*sin(x*0.6))
            d.median=45+0.7*wave+sin(x*0.36)
            d.cpu=18.6+wave*1.5
            d.gpu=32+wave*1.3
            d.gpuState=6
            d.cpuMean=49.5+wave+1.1*sin(x*1.39)
            d.cpuPeak=d.cpuMean+7.2;d.cpuSensors=53
            d.gpuMean=45.2+wave*0.46+0.8*sin(x*0.76)
            d.gpuPeak=d.gpuMean+2.2;d.gpuSensors=42
            d.batteryMean=32.0+0.4*x/60;d.batterySensors=6;d.batteryPercent=100
            d.leftDuctC=36.3;d.rightDuctC=36.8
            if CommandLine.arguments.contains("--preview-one-duct") {d.rightDuctC = -1}
            d.ramGB=31.1
            if i==60 {
                d.cpuMean=49.5;d.cpuPeak=56.7;d.gpuMean=45.2;d.gpuPeak=47.4
                d.peak=55.8;d.cpu=18.6;d.gpu=32
            }
            if missing {
                d.cpuSensors=0;d.gpuSensors=0;d.cpuPeak = -1;d.gpuPeak = -1
                d.batterySensors=0;d.batteryPercent = -1;d.fans=0;d.ramGB = -1
            }
            let spike=(31...35).contains(i)
            if spike {d.target1=3120;d.rpm1=3022;d.target2=3300;d.rpm2=3211}
            let items=[Item(id:"WindowServer",cpu:40.3,mb:218,count:1),
                       Item(id:tr("示例浏览器","Demo Browser"),cpu:15.6,mb:1536,count:7),
                       Item(id:tr("视频播放器","Media Player"),cpu:spike ? 241.5:4.8,mb:640,count:2),
                       Item(id:tr("文本编辑","Text Editor"),cpu:1.2,mb:78,count:1)]
            let sampleTime=argsForTrends() ? Date(timeIntervalSince1970:floor(now.timeIntervalSince1970/60)*60):now.addingTimeInterval(Double(5*(i-60)))
            m.update(Sample(point:Point(d,at:sampleTime,pressure:.normal),apps:items))
        }
        m.mark("底壳中上部 · 偏暖")
        let cpu=CPUClockData(seconds:2,activeMHz:2874,performanceMHz:2346,superMHz:3930,
                             limitedSeconds:0,upperSeconds:0,performanceCores:10,superCores:5)
        var prior=cpu
        prior.limitedSeconds=0.125;prior.upperSeconds=0.25
        m.processor.accept(ClockSample(prior),at:now.addingTimeInterval(-2))
        m.processor.accept(ClockSample(cpu),at:now)
        let demo=GPUClockData(seconds:2,activeMHz:1282,limitedSeconds:0.18,primary:9)
        m.graphics.accept(ClockSample(demo),at:now.addingTimeInterval(-2))
        m.graphics.accept(ClockSample(GPUClockData(seconds:2,activeMHz:1015,limitedSeconds:0,primary:6)),at:now)
        if CommandLine.arguments.contains("--preview-empty") {
            var stable = SSDHistory(SSDChecks.fixture(now.addingTimeInterval(-7200), 11, hours: 19))
            try stable.accept(SSDChecks.fixture(now, 11)) { _,_ in fatalError() }
            m.ssd.showFixture(stable)
        } else if missing {
            m.ssd.showFixture(SSDHistory(SSDChecks.fixture(now, 11, hours: nil)))
        } else if dark {
            var alert = SSDHistory(SSDChecks.fixture(now.addingTimeInterval(-7200), 11))
            try alert.accept(SSDChecks.fixture(now, 11, errors: 1, warning: 4)) { _,_ in fatalError() }
            m.ssd.showFixture(alert)
        } else {
            m.ssd.showFixture(SSDChecks.demo(now))
        }
        let grid=MenuGrid(m.sample?.point,now:now)
        var bar=grid.image()
        precondition(bar.isTemplate && bar.size.height==20)
        if dark {
            let lightBar=NSImage(size:bar.size)
            lightBar.lockFocus()
            bar.draw(at:.zero,from:.zero,operation:.sourceOver,fraction:1)
            NSColor.white.setFill()
            NSRect(origin:.zero,size:bar.size).fill(using:.sourceAtop)
            lightBar.unlockFocus()
            bar=lightBar
        }
        let img=NSImage(size:NSSize(width:bar.size.width+24,height:32))
        img.lockFocus()
        (dark ? NSColor.darkGray:NSColor(white:0.93,alpha:1)).setFill()
        NSRect(origin:.zero,size:img.size).fill()
        bar.draw(at:NSPoint(x:12,y:6),from:.zero,operation:.sourceOver,fraction:1)
        img.unlockFocus()
        let bitmap=NSBitmapImageRep(data:img.tiffRepresentation!)!
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("菜单栏.png"))
        for (pane,review) in Pane.allCases.map({($0,false)})+[(Pane.heat,true)] {
            if argsForTrends() && pane != .trends {continue}
            let cursor=review ? ThermalWindow(values:m.last(300),combined:false).peak?.at:nil
            let content=Panel(monitor:m,job:job,pane:pane,focus:cursor,onClose:{})
            let host=NSHostingView(rootView:content.background(Color(nsColor:.windowBackgroundColor)).environment(\.colorScheme,dark ? .dark:.light))
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:478,height:600),styleMask:[.borderless],backing:.buffered,defer:false)
            window.backgroundColor=NSColor.windowBackgroundColor
            window.contentView=host
            let size=host.fittingSize
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date().addingTimeInterval(0.1))
            let rect=host.bounds
            print(pane.rawValue,rect)
            precondition(rect.width>=470 && rect.height>300 && rect.height<=708)
            guard let rep=host.bitmapImageRepForCachingDisplay(in:rect) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:rect,to:rep)
            let png=rep.representation(using:.png,properties:[:])!
            try png.write(to:folder.appendingPathComponent((review ? "峰值回看":pane.rawValue)+".png"))
            if pane == .heat && !review && CommandLine.arguments.contains("--preview-gestures") {
                // Synthetic events are delivered only to this local fixture window.
                // A user session, accessibility permissions and global input are unnecessary.
                window.setFrameOrigin(NSPoint(x:-12000,y:-12000))
                window.orderFrontRegardless()
                let number=window.windowNumber
                func drag(_ start:CGFloat,_ end:CGFloat,_ y:CGFloat,save name:String) throws -> Data {
                    let events:[(NSEvent.EventType,CGFloat)] = start == end
                        ? [(.leftMouseDown,start),(.leftMouseUp,start)]
                        : [(.leftMouseDown,start),(.leftMouseDragged,end),(.leftMouseUp,end)]
                    for (type,x) in events {
                        let location=NSPoint(x:x,y:rect.height-y)
                        let event=NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],
                            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:number,
                            context:nil,eventNumber:0,clickCount:1,pressure:1)!
                        NSApp.postEvent(event,atStart:false)
                    }
                    let mask:NSEvent.EventTypeMask=[.leftMouseDown,.leftMouseDragged,.leftMouseUp]
                    while let event=NSApp.nextEvent(matching:mask,until:.distantPast,inMode:.default,dequeue:true) {
                        window.sendEvent(event)
                    }
                    RunLoop.current.run(until:Date().addingTimeInterval(0.3))
                    host.layoutSubtreeIfNeeded()
                    let capture=host.bitmapImageRepForCachingDisplay(in:rect)!
                    host.cacheDisplay(in:rect,to:capture)
                    let snapshot=capture.representation(using:.png,properties:[:])!
                    try snapshot.write(to:folder.appendingPathComponent(name+".png"))
                    return snapshot
                }
                let peak=try drag(390,390,460,save:"点峰值")
                let earlier=try drag(250,149,387,save:"拖选")
                let live=try drag(430,430,460,save:"回到现在")
                guard peak != earlier,peak != png,earlier != png,live==png else {
                    print("回看或返回实时的图像未按预期变化，请检查当前系统上的按钮位置和测试截图。")
                    throw NSError(domain:"HeatTrail.GestureCheck",code:1)
                }
                print("回看峰值、拖选和返回实时的模拟鼠标事件检查通过。")
                return
            }
        }
    }
    @MainActor static func main() throws {
        let args=CommandLine.arguments
        if args.count==3 && args[1]=="--quit-fixture" {HealthChecks.quitFixture(args[2]);return}
        if args.count==1 {try logic();try SSDChecks.run();try AlertChecks.run();try TrendChecks.run();try HealthChecks.run();return}
        if args[1]=="--health-preview" && args.count==3 {try HealthChecks.preview(URL(fileURLWithPath:args[2]));return}
        if args[1]=="--alert-preview" && args.count==3 {
            try AlertChecks.preview(URL(fileURLWithPath:args[2]))
            return
        }
        if args[1]=="--ssd-live" {try SSDChecks.live();return}
        if args[1]=="--replay-clock" && args.count==3 {
            try replay(URL(fileURLWithPath:args[2]));return
        }
        if ["--preview-trends","--preview", "--preview-one-duct", "--preview-gestures","--preview-en", "--preview-empty", "--preview-dark", "--preview-missing"].contains(args[1]) && args.count==4 {
            try preview(URL(fileURLWithPath:args[2]),bundle:URL(fileURLWithPath:args[3]));return
        }
        if (args[1]=="--check-stop" || args[1]=="--gpu-stop") && args.count==4 {
            let plan:CheckPlan=args[1]=="--gpu-stop" ? .graphics:.thermal
            let root=URL(fileURLWithPath:args[2]), app=URL(fileURLWithPath:args[3])
            let job=Inspection(root:root,bundle:app)
            precondition(job.latest==nil && job.ready)
            let p=Point(pulseSample())
            guard job.blocker(p)==nil else {print(job.blocker(p) ?? "");exit(3)}
            job.begin(p,plan:plan)
            guard job.active else {print(job.result);exit(4)}
            RunLoop.main.run(until:Date().addingTimeInterval(5))
            let phase=job.latestReading?.phase
            job.stop()
            let until=Date().addingTimeInterval(8)
            while job.active && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.1))}
            precondition(!job.active && phase == plan.steps.first && job.latest != nil && job.latest==job.lastReport())
            let r=try CheckReport(directory:job.runFolder!)
            precondition(!r.complete && !r.rows.isEmpty && r.rows.allSatisfy{$0.phase == plan.steps.first && $0.workers==0 && $0.duty==0})
            print("启动、基线读取、停止和最近报告重新定位通过",job.result,r.rows.count)
            return
        }
        if args[1]=="--report" && args.count==3 {
            let url=URL(fileURLWithPath:args[2])
            let r=try CheckReport(directory:url)
            print(try r.write(to:url).path,r.rows.count,r.status,r.complete)
            return
        }
        if args[1]=="--history-read" {
            let file=Storage.base.appendingPathComponent("events.json")
            let before=try Data(contentsOf:file)
            let events=try JSONDecoder().decode([Event].self,from:before)
            let decoded=try JSONDecoder().decode([Event].self,from:JSONEncoder().encode(events))
            precondition(events.map(\.id)==decoded.map(\.id))
            print("只读历史与内存重编码通过",events.count)
            return
        }
        if args[1]=="--live" {
            _=Sample();Thread.sleep(forTimeInterval:2);let s=Sample(),p=s.point
            print("内存压力",p.pressure?.title ?? "未知","核数",CPUScale.system.cores)
            if let item=s.apps.first(where:{$0.name=="WindowServer"}) {
                print("WindowServer 单核",fmt(item.cpu,"%"),"约占整机",CPUScale.system.shareText(item.cpu),"驻留",size(item.mb))
            }
            print("左风道附近",temp(p.leftDuctC ?? -1),"右风道附近",temp(p.rightDuctC ?? -1))
            print("均温与测点",temp(p.cpuMean ?? -1),p.cpuSensors ?? 0,temp(p.gpuMean ?? -1),p.gpuSensors ?? 0,temp(p.batteryMean ?? -1),p.batterySensors ?? 0,"电量",fmt(p.batteryPercent ?? -1,"%"),"内存",fmt(p.memoryPercent ?? -1,"%"))
            print("芯片",p.peak,p.median,"读数",p.count,"CPU/GPU",p.cpu,p.gpu,"应用数",s.apps.count,"风扇",p.fans,"功耗",p.systemW,p.cpuW,p.gpuW)
            precondition(p.peak>5 && p.median>5 && p.peak>=p.median && p.cpu>=0 && p.gpu>=0 && p.fans.count==2 && p.fans.allSatisfy{$0.actual>=0&&$0.target>=0} && !s.apps.isEmpty)
            return
        }
        exit(64)
    }
}
#endif
