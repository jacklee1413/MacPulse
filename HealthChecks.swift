#if CHECK
import AppKit
import SwiftUI
enum HealthChecks {
    static let now=Date(timeIntervalSince1970:1_799_956_800)
    static let encoded="M-iM-#M^^M-dM-9M-&"
    static func fixture()->Monitor {
        let m=Monitor(start:false,folder:nil,now:now)
        let loads=[21,34,23,33,22,32,21,34,23,33,22,32,21,34]
        for (i,load) in loads.enumerated(){
            let date=now.addingTimeInterval(Double((i-13)*86400-900))
            for k in 0...180 {
                let delta=Double(i%3-1)*0.5
                let value=i==13 ? (k<120 ? 72.0:66.0):32.0+Double(load)+delta
                var v=Checks.data(peak:value)
                v.cpu=Double(load);v.gpu=29
                m.update(Sample(point:Point(v,at:date.addingTimeInterval(Double(k*5)),
                    pressure:k<12*(i<7 ? 4:1) ? .warning:.normal),
                    apps:[Item(id:"/Users/FIXTURE-PRIVATE/Editor.app",cpu:22,mb:1200,count:1)]))
            }
        }
        m.ssd.showFixture(SSDHistory(SSDChecks.fixture(now,0,drive:"SECRET-SSD")))
        return m
    }
    static func quickFixture(_ pressure:MemoryPressure = .normal,delay:Double=0,external:Int32=0,charging:Int32=0,
                             previewHistory:Bool=false,reference:Date=now)->Monitor {
        let m=Monitor(start:false,folder:nil,now:reference)
        for k in (previewHistory ? -145:0)...4 {
            var v=Checks.data(peak:k<0 ? 40:[55.0,70,76,62,48][k])
            v.batteryPercent=80;v.external=external;v.charging=charging
            v.cpu=(0..<3).contains(k) ? 89:10
            if previewHistory {
                if k<0 {v.gpu=28}
                v.cpuMean=v.peak+2*sin(Double(k));v.cpuSensors=6;v.cpuPeak=v.cpuMean+1
                v.gpuMean=38+4*cos(Double(k)*0.5);v.gpuSensors=3;v.gpuPeak=v.gpuMean+0.8
                v.batteryMean=28;v.batterySensors=2;v.leftDuctC=29;v.rightDuctC=30
            }
            let time=reference.addingTimeInterval(Double(k-4)*5)
            m.update(Sample(point:Point(v,at:time,pressure:pressure),
                apps:[Item(id:"/tmp/Editor.app",cpu:99,mb:2048,count:1),Item(id:"/tmp/Canvas.app",cpu:5,mb:4567,count:1)],
                appsAt:time.addingTimeInterval(delay)))
        }
        m.ssd.showFixture(SSDHistory(SSDChecks.fixture(reference,0)))
        return m
    }
    static func quickTests(){
        let m=quickFixture()
        let good=QuickSummary(m,battery:.normal,now:now)
        precondition(good.state == .good && good.rows[3].contains("电池供电"))
        precondition(QuickSummary(m,battery:.unknown,now:now).state == .partial)
        precondition(QuickSummary(m,battery:.service,now:now).state == .attention)
        precondition(QuickSummary(m,battery:.normal,now:now.addingTimeInterval(17)).state == .pending)
        let paused=QuickSummary(quickFixture(external:1),battery:.normal,now:now)
        precondition(paused.state == .good && paused.rows[3].contains("未充电"))
        precondition(QuickSummary(quickFixture(external:1,charging:1),battery:.normal,now:now).rows[3].contains("正在充电"))
        let p=quickFixture(.warning)
        precondition(QuickSummary(p,battery:.normal,now:now).state == .attention)
        m.ssd.showFixture(SSDHistory(SSDChecks.fixture(now,0,warning:1)))
        precondition(QuickSummary(m,battery:.normal,now:now).state == .attention)
        for (text,expected) in [("Good",BatteryHealth.normal),("Service Recommended",.service),("Other",.unknown)] {
            let data=try! JSONSerialization.data(withJSONObject:["SPPowerDataType":[["sppower_battery_health_info":["sppower_battery_health":text]]]])
            precondition(BatteryHealth.parse(data)==expected)
        }
        print("QUICK OK · 速览、掉线、供电、电池健康、SSD 状态")
    }
    static func quickRegressions() {
        let m=Monitor(start:false,folder:nil,now:now)
        for k in 0...6 {
            var v=Checks.data(peak:56)
            v.cpu = k==4 || k==5 ? 92:9
            v.gpu = k==6 ? 94:10
            m.update(Sample(point:Point(v,at:now.addingTimeInterval(Double(k-6)*5),
                                         pressure:k==0 ? .warning:.normal),
                            apps:[Item(id:"/tmp/Editor.app",cpu:99,mb:2048,count:1)]))
        }
        precondition(m.history.count==7 && m.history.last?.gpu==94)
        precondition(m.history.first?.pressure == .warning)
        precondition(m.sample?.point.fresh(at:now.addingTimeInterval(-1)) == nil)

        let healthy=quickFixture()
        healthy.ssd.showFixture(SSDChecks.demo(now))
        let summary=QuickSummary(healthy,battery:.normal,now:now)
        precondition(summary.state == .partial && summary.title.contains("异常关机") && summary.rows[4].contains("异常关机"))
        print("QUICK REGRESSIONS OK · GPU and RAM history, stale and future samples, unsafe shutdown")
    }
    static func performanceChecks() throws {
        let key=TrailMinute.key(now)
        let rows=(1...11).reversed().map { back -> TrailMinute in
            let date=Date(timeIntervalSince1970:Double(key-back)*60+10)
            var values=Checks.data(peak:50)
            values.cpu = back==1 ? 98:10
            values.gpu = back==1 ? 99:24
            var row=TrailMinute(id:key-back)
            row.include(Sample(point:Point(values,at:date,pressure:.normal),
                               apps:[Item(id:"/tmp/FIXTURE-PRIVATE.app",cpu:81)]))
            values.cpu=2;values.gpu=back==1 ? 99:28;values.peak=38
            row.include(Sample(point:Point(values,at:date.addingTimeInterval(5),pressure:.normal),apps:[]))
            return row
        }
        var gapped=rows[0]
        gapped.hasGap=true
        var current=rows[1]
        current=TrailMinute(id:key,heat:current.heat,load:current.load,gpuPeak:100)
        let reading=PerformanceReading(DayTrail([gapped]+rows.dropFirst()+[current]),now:now)
        precondition(reading.peak==99)
        precondition(reading.cpu == .init(used:10,minutes:10) && reading.cpu?.spare==90)
        precondition(reading.gpu == .init(used:28,minutes:10))
        precondition(reading.basis == .paired && reading.overall == .init(used:28,minutes:10))

        let alternating=(1...10).reversed().map { back -> TrailMinute in
            let date=Date(timeIntervalSince1970:Double(key-back)*60+10)
            var v=Checks.data(peak:47)
            v.cpu=back==1 ? 93:10
            v.gpu=back==2 ? 96:10
            var row=TrailMinute(id:key-back)
            row.include(Sample(point:Point(v,at:date,pressure:.normal),apps:[]))
            return row
        }
        let joint=PerformanceReading(DayTrail(alternating),now:now)
        precondition(joint.cpu?.used==10 && joint.gpu?.used==10)
        precondition(joint.basis == .paired && joint.overall == .init(used:93,minutes:10))
        var cpuOnly=alternating
        for i in cpuOnly.indices {cpuOnly[i].gpuPeak=nil}
        let provisional=PerformanceReading(DayTrail(cpuOnly),now:now)
        precondition(provisional.basis == .cpu && provisional.overall?.spare==90)
        precondition(provisional.coverage.contains("GPU 采样不足"))
        var gpuOnly=alternating
        for i in gpuOnly.indices {gpuOnly[i].load=nil}
        let graphics=PerformanceReading(DayTrail(gpuOnly),now:now)
        precondition(graphics.basis == .gpu && graphics.overall?.spare==90)

        var disjoint=cpuOnly
        disjoint += gpuOnly.map { row in
            var earlier=TrailMinute(id:row.id-15)
            earlier.gpuPeak=row.gpuPeak
            return earlier
        }
        disjoint.sort{$0.id<$1.id}
        let noOverlap=PerformanceReading(DayTrail(disjoint),now:now)
        precondition(noOverlap.cpu != nil && noOverlap.gpu != nil && noOverlap.overall==nil && noOverlap.basis == .insufficient)

        precondition(PerformanceReading(DayTrail(Array(rows.suffix(9))),now:now).cpu==nil)
        let legacy=try JSONDecoder().decode(TrailMinute.self,from:Data(#"{"id":333}"#.utf8))
        precondition(legacy.gpuPeak==nil)
        let previous=try JSONDecoder().decode(TrailMinute.self,from:Data(#"{"id":334,"gpuPeak":72,"alertDelta":15,"vector":{"cpu":10,"gpu":0,"temp":78,"power":0,"pressure":false}}"#.utf8))
        precondition(previous.gpuPeak==72 && previous.id==334)
        let stored=String(decoding:try JSONEncoder().encode(previous),as:UTF8.self)
        precondition(!stored.contains("vector") && !stored.contains("alertDelta"))
        print("PERFORMANCE OK · paired, provisional, disjoint, legacy minutes and clean new records")
    }
    @MainActor static func optimizationChecks() throws {
        let origin=now
        func series(_ seconds:Int,_ change:Bool=false)->[Point] {
            stride(from:0,through:seconds,by:5).map { t in
                let adjusted=change && t>seconds/2
                var v=Checks.data(peak:adjusted ? 44:65)
                v.cpu=adjusted ? 20:40;v.gpu=adjusted ? 12:85;v.ramGB=adjusted ? 8:12
                return Point(v,at:origin.addingTimeInterval(Double(t)),pressure:adjusted ? .normal:.warning)
            }
        }
        let pre=series(60),last=pre.last!
        precondition(LiveLoad(last,now:last.at).value==85)
        precondition(LiveLoad(last,now:last.at.addingTimeInterval(18)).value==nil)
        var invalid=Checks.data();invalid.gpu = -1
        let missing=LiveLoad(Point(invalid,at:now),now:now)
        precondition(missing.value==nil && missing.cpu==7)
        for duration in [60,300] {
            var c=Comparison()
            let full=series(2*duration,true),start=full[duration/5].at
            let part=Array(full.prefix(duration/5+1))
            c.handle("base"+String(duration),history:part,now:start,testing:false)
            precondition(c.before?.cpu==40 && c.before?.gpu==85 && c.before?.used==12)
            c.handle("start",history:part,now:start,testing:false)
            let saved=c
            c.update(full,testing:false)
            precondition(!c.running && c.after?.cpu==20 && c.after?.gpu==12 && c.after?.used==8)
            precondition(c.after?.pressure==1 && c.before?.pressure==2)
            c=saved;c.update(full,testing:true)
            precondition(c.interrupted && c.after==nil)
            c=saved
            var gap=full;gap.remove(at:gap.count-5)
            c.update(gap,testing:false)
            precondition(c.interrupted && c.after==nil)
            c.reset();precondition(c.before==nil && c.after==nil)
        }
        let m=Monitor(start:false,folder:nil,now:origin)
        for p in pre {m.update(Sample(point:p,apps:[]))}
        precondition(Tuning(m,now:last.at).title.contains("内存"))
        let gpu=Monitor(start:false,folder:nil,now:origin)
        for p in pre {
            var v=Checks.data();v.gpu=82
            gpu.update(Sample(point:Point(v,at:p.at,pressure:.normal),apps:[]))
        }
        precondition(Tuning(gpu,now:last.at).title.contains("GPU"))
        let graph=TemperatureGraph(frame:NSRect(x:0,y:0,width:434,height:98))
        graph.update(ThermalWindow(values:pre,combined:true),last.at,5,nil)
        var picked:Date?
        graph.selectPoint={picked=$0}
        graph.select(graph.bounds.width-6);precondition(picked==last.at)
        graph.select(28);precondition(picked==nil)
        graph.update(ThermalWindow(values:pre,combined:false),last.at,30,nil)
        graph.select(graph.bounds.width-6);precondition(picked==nil)
        let frame=PanelFrame(m,initial:true,deep:false,eventsChanged:true)
        let transfer=try JSONEncoder().encode(frame)
        let clone=Monitor(start:false,folder:nil,now:origin)
        clone.display(try JSONDecoder().decode(PanelFrame.self,from:transfer))
        precondition(clone.history.count==pre.count && clone.sample?.point.pressure == .warning)
        print("Optimization checks OK · live, missing, stale, 60s / 300s baseline, repeat, gap, inspection, recommendations and viewer transport")
    }
    static func memoryChecks() throws {
        precondition(Item(id:"/System/Library/WebContent/com.apple.WebKit.WebContent").name=="com.apple.WebKit.WebContent")
        precondition(Item(id:"/Applications/Editor.app").name=="Editor")
        let alert=Notice(id:"/Applications/Editor·Work.app·内存",title:"Editor",memory:true)
        precondition(alert.appID=="/Applications/Editor·Work.app")
        precondition(MemorySource("/System/Applications/Siri AI.app") == .system)
        precondition(MemorySource("/System/Library/CoreServices/Finder.app") == .system)
        precondition(MemorySource("/usr/libexec/mds_stores") == .system)
        precondition(MemorySource("/System/Applications/Mail.app") == .apps)
        precondition(MemorySource("/System/Cryptexes/App/System/Applications/Safari.app") == .apps)
        precondition(MemorySource("/Applications/Editor.app") == .apps)
        precondition(MemorySource("/opt/homebrew/bin/python3") == .other)
        let items = [
            Item(id:"/System/Applications/Siri AI.app",mb:300),
            Item(id:"/Applications/Editor.app",mb:600),
            Item(id:"/opt/bin/tool",mb:100)
        ]
        let sums=ResidentBreakdown(items)
        precondition(sums.total==1000 && sums.share(.system)==30 && sums.share(.apps)==60 && sums.share(.other)==10)
        precondition(ResidentBreakdown([]).share(.system)==nil)
        let raw=PulseMemoryData(privateGB:20,wiredGB:5,compressedGB:4)
        let physical=MemoryBreakdown(raw,used:29,total:48)
        precondition(physical?.used==29 && physical?.wired==5)
        precondition(MemoryBreakdown(raw,used:30,total:48)==nil)
        precondition(MemoryBreakdown(raw,used:29,total:16)==nil)
        var v=Checks.data()
        v.ramGB=Point.memoryGB*0.5
        v.memory=PulseMemoryData(privateGB:v.ramGB*0.6,wiredGB:v.ramGB*0.3,compressedGB:v.ramGB*0.1)
        let point=Point(v,at:now,pressure:.normal)
        let encoded=try JSONEncoder().encode(point)
        var old=try JSONSerialization.jsonObject(with:encoded) as! [String:Any]
        old.removeValue(forKey:"memoryBreakdown")
        let decoded=try JSONDecoder().decode(Point.self,from:JSONSerialization.data(withJSONObject:old))
        precondition(point.memoryBreakdown != nil && decoded.memoryBreakdown == nil && point.used==decoded.used)
        print("MEMORY OK · system and app selection, wired and process shares, missing and legacy readings")
    }
    @MainActor static func checkAdvice(){
        func testID(_ path:String,_ bundle:String="test.app")->QuitIdentity {
            QuitIdentity(path:path,bundle:bundle,pid:12345,launched:now)
        }
        let editor=testID("/Applications/Test Editor.app")
        precondition(editor.eligible)
        for path in ["/System/Applications/Siri AI.app","/System/Library/CoreServices/Finder.app","/usr/libexec/mds","/bin/sh","Editor.app","/System/Applications/Unknown.app"] {
            precondition(!testID(path).eligible)
        }
        for bundle in ["com.apple.campo","com.apple.finder","com.apple.systempreferences","org.macpulse.monitor",""] {
            precondition(!testID(editor.path,bundle).eligible)
        }
        let system=ProcessReview(item:Item(id:"/System/Applications/Siri AI.app"),target:nil,recentFront:false,pressure:.critical,sampled:now)
        precondition(system.siri && system.title.contains("保留"))
        let recent=ProcessReview(item:Item(id:editor.path),target:editor,recentFront:true,pressure:.warning,sampled:now)
        precondition(recent.title.contains("保留"))
        let quiet=ProcessReview(item:Item(id:editor.path),target:editor,recentFront:false,pressure:.warning,sampled:now)
        precondition(quiet.title.contains("可退出"))
        print("Process advice OK · foreground caution and protected components")
    }

    // Explicit integration mode. Only an isolated fixture with a known bundle is eligible.
    @MainActor static func quitFixture(_ path:String) {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        precondition(path.hasPrefix("/private/tmp/pulse307.") && path.hasSuffix("/PulseQuitFixture.app"))
        guard let (target,app)=QuitIdentity.lookup(path),target.bundle=="local.heattrail.tests.quitfixture" else{fatalError("Missing fixture")}
        let stale=QuitIdentity(path:path,bundle:target.bundle,pid:target.pid,launched:target.launched.addingTimeInterval(-2))
        precondition(stale.request() == .changed && !app.isTerminated)
        precondition(target.request() == .requested)
        for _ in 0..<40 where !app.isTerminated {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
        precondition(app.isTerminated)
        print("QUIT OK · stale target refused, fixture exited normally")
    }

    @MainActor static func run() throws {
        InterfaceLanguage.shared.select(english:false)
        quickTests()
        quickRegressions()
        try performanceChecks()
        try optimizationChecks()
        try memoryChecks()
        checkAdvice()
        let encodedPath="/Applications/"+encoded+".app/Contents/MacOS/"+encoded
        let path="/Applications/飞书.app/Contents/MacOS/飞书"
        precondition(processLabel(encodedPath)==path)
        precondition(processLabel("M-pM^_M^XM^@")=="😀")
        for plain in ["飞书","M-Tools","M-iM-#","M-#M^^","M-77","M-dM-AB","WorkBuddy","Xcode 27"] {
            precondition(processLabel(plain)==plain)
        }
        let items=Sample.group("20 2048 "+encodedPath+"\n80 1024 "+path+"\n")
        precondition(items.count==1 && items[0].name=="飞书" && items[0].cpu==100 && items[0].id=="/Applications/飞书.app")
        precondition(eventText("内存",encoded+" · 驻留 2.0 GB")=="飞书 · 驻留 2.0 GB")
        precondition(eventText("体感",encoded)==encoded)
        InterfaceLanguage.shared.select(english:true)
        precondition(eventText("内存",encoded+" · 驻留 2.0 GB")=="飞书 · RSS 2.0 GB")
        InterfaceLanguage.shared.select(english:false)
        let m=fixture()
        let legacy=try JSONDecoder().decode(TrendBin.self,from:Data(#"{"minutes":10,"total":600}"#.utf8))
        precondition(legacy.valid)
        let report=HealthReport(m,testing:false,now:now)
        precondition(report.text.contains("前 7 天") && report.text.contains("降低了 6.0°C"))
        for privateData in ["FIXTURE-PRIVATE","SECRET-SSD","Editor","/Users/","http:","https:"] {precondition(!report.text.contains(privateData))}
        let root=try SSDChecks.temporary()
        defer {try? FileManager.default.removeItem(at:root)}
        let saved=try report.save(to:root)
        let second=try report.save(to:root)
        let raw=try String(contentsOf:saved,encoding:.utf8)
        let attrs=try FileManager.default.attributesOfItem(atPath:saved.path)
        precondition(saved != second && raw==report.text && (attrs[.posixPermissions] as? NSNumber)?.intValue==0o600)
        let stale=HealthReport(m,testing:false,now:now.addingTimeInterval(180))
        precondition(stale.temperature=="—" && stale.heading.contains("等待读数"))
        let new=Monitor(start:false,folder:nil,now:now)
        precondition(HealthReport(new,testing:false,now:now).pressure=="—")
        new.update(Sample(point:Point(Checks.data(),at:now,pressure:.critical),apps:[]))
        precondition(HealthReport(new,testing:false,now:now).heading==Risk.memory.title)
        print("Chinese process display, cold start, stale data, escalation and private export OK")
    }
    @MainActor static func preview(_ folder:URL)throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let m=fixture()
        func paint<V:View>(_ view:V,_ name:String)throws {
            let host=NSHostingView(rootView:view.background(Color(nsColor:.windowBackgroundColor)))
            let panel=AlertPanel()
            panel.contentView=host
            panel.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date().addingTimeInterval(0.18))
            precondition(!panel.isVisible)
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            print(name,host.bounds.size)
            panel.contentView=nil
        }
        for english in [false,true] {
            InterfaceLanguage.shared.select(english:english)
            let stamp=Date()
            let demo=quickFixture(previewHistory:true,reference:stamp)
            let q=QuickView(demo,health:.normal)
            let panel=AlertPanel()
            panel.setContentSize(QuickView.dimensions);panel.contentView=q
            q.render(.normal,now:stamp)
            q.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible)
            let bmp=q.bitmapImageRepForCachingDisplay(in:q.bounds)!
            q.cacheDisplay(in:q.bounds,to:bmp)
            try bmp.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(english ? "status-en.png":"status.png"))
            panel.contentView=nil
            let d=Dashboard(demo)
            panel.setContentSize(Dashboard.dimensions);panel.contentView=d
            d.layoutSubtreeIfNeeded()
            let img=d.bitmapImageRepForCachingDisplay(in:d.bounds)!
            d.cacheDisplay(in:d.bounds,to:img)
            try img.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(english ? "dash-en.png":"dash.png"))
            panel.contentView=nil
            let example=ProcessReview(item:Item(id:"/System/Applications/Siri AI.app",mb:97,count:1),target:nil,recentFront:false,pressure:.normal,sampled:stamp)
            try paint(ProcessAdvicePane(review:example,close:{}).frame(width:478,height:450),english ? "advice-en":"advice-zh")
            let fake=QuitIdentity(path:"/Applications/Editor.app",bundle:"test.app",pid:99999,launched:stamp)
            let app=ProcessReview(item:Item(id:fake.path,mb:3150,count:3),target:fake,recentFront:false,pressure:.warning,sampled:stamp)
            try paint(ProcessAdvicePane(review:app,close:{}).frame(width:478,height:450),english ? "exit-en":"exit-zh")
            try paint(PerformancePane(monitor:demo,close:{}).frame(width:478,height:650),english ? "performance-en":"performance-zh")
            var trial=Comparison()
            trial.before=LoadWindow(end:stamp.addingTimeInterval(-120),cpu:21,gpu:51,used:29.5,temperature:60,pressure:2,power:1)
            trial.after=LoadWindow(end:stamp,cpu:15,gpu:26,used:27.2,temperature:51,pressure:1,power:1)
            demo.comparison=trial
            try paint(PerformancePane(monitor:demo,close:{}).frame(width:478,height:708),english ? "results-en":"results-zh")
            var memorySample=Checks.data()
            let total=Point.memoryGB
            memorySample.memory=PulseMemoryData(privateGB:total*0.43,wiredGB:total*0.11,compressedGB:total*0.09)
            memorySample.ramGB=total*0.63
            let memoryMonitor=Monitor(start:false,folder:nil,now:stamp)
            let sample=Sample(point:Point(memorySample,at:stamp,pressure:.normal),apps:[
                Item(id:"/System/Applications/Siri AI.app",mb:278),
                Item(id:"/System/Library/CoreServices/Finder.app",mb:221),
                Item(id:"/Applications/Editor.app",mb:3490),
                Item(id:"/System/Applications/Mail.app",mb:1250),
                Item(id:"/opt/bin/worker",mb:750)
            ])
            try paint(AppsPane(monitor:memoryMonitor,sample:sample,sort:.constant(1),background:.constant(false),memorySource:.constant(nil),select:{_ in})
                .padding(12).frame(width:478),english ? "memory-en":"memory-zh")
            let r=HealthReport(m,testing:false,now:now,demo:true)
            if !english {_=try r.save(to:folder)}
            try paint(HealthReportView(report:r,refresh:{},close:{}).frame(height:708),english ? "en":"zh")
            let event=Event(kind:"内存",title:encoded+" · 驻留 2.0 GB",point:m.sample!.point,lead:encoded+" 22%")
            try paint(EventRow(e:event).padding(14).frame(width:478),english ? "name-en":"name-zh")
        }
    }
}
#endif

#if CHECK
enum SamplingChecks {
    @MainActor static func run(_ folder:URL)throws {
        let t=Date(timeIntervalSince1970:1_800_000_000)
        var policy=BurstPolicy()
        var hot=Checks.data();hot.cpu=93
        let low=Point(Checks.data(),at:t)
        let high=Point(hot,at:t.addingTimeInterval(5))
        precondition(policy.arm(high,previous:low))
        precondition(!policy.arm(Point(hot,at:t.addingTimeInterval(7)),previous:high))
        precondition(!policy.arm(Point(hot,at:t.addingTimeInterval(30)),previous:Point(Checks.data(),at:t.addingTimeInterval(25))))
        var signals=[Int]()
        let monitor=Monitor(start:false,folder:folder,now:t)
        monitor.onTrend={signals.append($0)}
        for i in 0...1560 {
            let dt=t.addingTimeInterval(Double(i*5))
            let v=Checks.data(peak:(360..<420).contains(i) ? 81:51)
            monitor.update(Sample(point:Point(v,at:dt,pressure:.normal),apps:[]))
        }
        monitor.flush()
        precondition(signals.isEmpty && monitor.trail.minutes.count==120)
        monitor.expandDay()
        let stop=Date().addingTimeInterval(3)
        while monitor.expanding && Date()<stop {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        precondition(monitor.trail.minutes.count==131 && !monitor.expanding)
        precondition(monitor.trail.minutes[32].heat?.temperature==81)
        monitor.shrinkDay()
        precondition(monitor.trail.minutes.count==120)
        monitor.setTrends(false)
        for i in 1561...1584 {
            monitor.update(Sample(point:Point(Checks.data(peak:86),at:t.addingTimeInterval(Double(i*5)),pressure:.normal),apps:[]))
        }
        precondition(signals.isEmpty)
        monitor.flush()
        let lines=" 1.5 1000 /Applications/飞书.app/Contents/MacOS/test\n35.4 3290 /Applications/飞书.app/Contents/Helpers/Helper.app/a\n 3 921 /Applications/X.app/Contents/Helpers/CheckEngine\n 10.4 234 \(HealthChecks.encoded).app/Contents/MacOS/X\n"
        let file=folder.appendingPathComponent("parser.txt")
        try lines.write(to:file,atomically:true,encoding:.utf8)
        let f=try FileHandle(forReadingFrom:file);defer{try? f.close()}
        let a=Sample.group(f),b=Sample.group(lines)
        precondition(a.count==b.count && a.allSatisfy{x in b.contains{$0.id==x.id && $0.cpu==x.cpu && $0.mb==x.mb}})
        print("Fixed burst thresholds, pause, 24h reload, temperature peaks and fast parser OK")
    }
}
#endif
