#if CHECK
import Foundation
import SwiftUI
import AppKit
enum AlertChecks {
    @MainActor static func run() throws {
        let now=Date(timeIntervalSince1970:1_800_000_000)
        var rules=AlertRules()
        func feed(_ t:Double,_ mem:MemoryPressure?=nil,_ heat:Int32=0,_ fan:Bool=false,_ cpu:Bool=false)->[Risk] {
            var v=Checks.data(peak:97);v.thermal=heat
            let p=Point(v,at:now.addingTimeInterval(t),pressure:mem)
            return rules.sample(p,fans:fan ? ["private fan label"]:[],cpuBusy:cpu).map(\.risk)
        }
        precondition(feed(0,.normal).isEmpty && feed(5,.warning).isEmpty)
        precondition(feed(15,.warning).isEmpty && feed(20,.warning)==[.memory])
        precondition(feed(25,.warning).isEmpty && feed(30,.critical)==[.memory])
        precondition(feed(35,.critical).isEmpty && feed(40,nil,2)==[.thermal])
        precondition(feed(45,nil,3)==[.thermal] && feed(50,nil,3).isEmpty)
        precondition(feed(55).isEmpty && feed(60,nil,2).isEmpty)
        precondition(feed(65,.warning).isEmpty && feed(1000,.warning).isEmpty)
        precondition(feed(1005,.normal,0,true,true)==[.fan,.backgroundCPU])
        precondition(feed(1010,.normal,0,true,true).isEmpty)
        precondition(feed(1015,.critical,3).count==2)
        var h=SSDHistory(SSDChecks.fixture(now,0,errors:3))
        precondition(rules.disk(SSDStatus(history:h)).isEmpty)
        h.latest=SSDChecks.fixture(now,0,errors:4,warning:1)
        precondition(rules.disk(SSDStatus(history:h)).map(\.risk)==[.smart,.media])
        precondition(rules.disk(SSDStatus(history:h)).isEmpty)
        var through=[Signal](), pipeline=AlertRules()
        let monitor=Monitor(start:false,folder:nil)
        monitor.onReading={p,f,_ in through += pipeline.sample(p,fans:f,cpuBusy:false)}
        for i in 0...7 {
            var v=Checks.data();v.rpm1=0;v.thermal=2
            monitor.update(Sample(point:Point(v,at:now.addingTimeInterval(Double(i*5)),pressure:.critical),
                                  apps:[Item(id:"/Private/SECRET.app",cpu:200,mb:8000,count:1)]))
        }
        precondition(through.map(\.risk)==[.memory,.thermal,.fan])
        let folder=try SSDChecks.temporary()
        defer {try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("rows")
        let fixture=String(repeating:" ",count:16374)+"1.0 2048 脉温.app/Contents/A\n2.0 4096 脉温.app/Contents/B"
        try fixture.write(to:file,atomically:true,encoding:.utf8)
        let stream=try FileHandle(forReadingFrom:file)
        defer {try? stream.close()}
        let rows=Sample.group(stream)
        precondition(rows.count==1 && rows[0].name=="脉温" && rows[0].mb==6 && rows[0].cpu==3)
        let center=AlertCenter()
        center.enabled=false
        center.warmer(17)
        precondition(center.entries.isEmpty)
        print("Local alerts, disabled alerts, privacy and chunked parsing OK")
    }
    @MainActor static func preview(_ folder:URL)throws {
        _=NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        func render<V:View>(_ view:V,_ name:String)throws {
            let host=NSHostingView(rootView:view.background(Color(nsColor:.windowBackgroundColor)))
            let panel=AlertPanel()
            precondition(!panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
            panel.contentView=host
            let size=host.fittingSize
            panel.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until:Date().addingTimeInterval(0.1))
            precondition(!panel.isVisible && host.bounds.height>65 && host.bounds.width<=480)
            guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {throw CocoaError(.fileWriteUnknown)}
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            print(name,host.bounds.size)
            panel.contentView=nil
        }
        for en in [false,true] {
            InterfaceLanguage.shared.select(english:en)
            let suffix=en ? "-en":"-zh"
            let center=AlertCenter()
            let entry=AlertEntry(signals:[Signal(.memory,true,tr("紧张","Critical")),Signal(.thermal,true,"98°C")])
            center.insertDemo(entry)
            try render(AlertCard(entry:entry),"alert"+suffix)
            try render(AlertSettings(center:center,close:{}).frame(width:478),"settings"+suffix)
        }
    }
}
#endif
