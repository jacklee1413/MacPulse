#if CHECK
import Foundation
enum TrendChecks {
    static func run() throws {
        let folder=try SSDChecks.temporary()
        defer {try? FileManager.default.removeItem(at:folder)}
        let base=Date(timeIntervalSince1970:1_800_000_000)
        let zone=TimeZone(secondsFromGMT:0)!
        func point(_ day:Int,_ second:Int,_ temp:Double=55,_ cpu:Double=12,_ power:Int32=1,
                   _ pressure:MemoryPressure? = .normal)->Point {
            var v=Checks.data(peak:temp)
            v.cpu=cpu;v.external=power
            return Point(v,at:base.addingTimeInterval(Double(day*86400+second)),pressure:pressure)
        }
        var t=Trends(folder:nil,now:base,zone:zone)
        func feed(_ day:Int,_ minutes:Int,_ temp:Double=55,_ cpu:Double=12,_ power:Int32=1,
                  _ testing:Bool=false,_ start:Int=0)->[Int] {
            var alerts=[Int]()
            for s in stride(from:start,through:start+minutes*60,by:5) {
                if let d=t.observe(point(day,s,temp,cpu,power),testing:testing).alert {alerts.append(d)}
            }
            return alerts
        }
        precondition(feed(0,15).isEmpty)
        precondition(feed(1,15,85).isEmpty && t.comparison?.reference==nil)
        let hist=t.archive
        precondition(hist.days.count==2)
        try hist.save(folder)
        t=Trends(folder:folder,now:point(2,0).at,zone:zone)
        precondition(!t.unavailable && t.archive.days.count==2)
        precondition(feed(2,4,85).isEmpty && t.streak==4 && t.comparison?.reference==70)
        precondition(feed(2,3,85,12,1,false,240)==[15])
        precondition(feed(2,2,85,12,1,false,420).isEmpty)
        precondition(feed(2,6,60,12,1,false,540).isEmpty && t.streak==0)
        precondition(t.recentChange != nil && t.recentChange! < -19)
        precondition(feed(2,6,85,12,1,false,900).isEmpty)
        precondition(feed(3,6,90,75).isEmpty && t.comparison?.reference==nil)
        precondition(feed(4,6,90,12,0).isEmpty && t.comparison?.reference==nil)
        precondition(feed(5,6,90,12,1,true).isEmpty && t.comparison==nil && t.archive.days[t.today]==nil)
        precondition(feed(6,6,-1).isEmpty && t.comparison==nil)
        precondition(feed(7,2,95).isEmpty && feed(7,3,95,12,1,false,360).isEmpty && t.streak==3)
        for s in stride(from:0,through:60,by:5) {
            _=t.observe(point(8,s,50,12,1,nil),testing:false)
        }
        precondition(t.archive.days[t.today]?.pressureKnown==0)
        for s in stride(from:0,through:60,by:5) {
            _=t.observe(point(9,s,50,12,1,.critical),testing:false)
        }
        precondition(t.archive.days[t.today]?.pressured==1)
        for day in 10...29 {_=feed(day,1)}
        precondition(t.archive.days.count==14 && t.archive.days.keys.min()==t.today-13)
        try t.archive.save(folder)
        let file=folder.appendingPathComponent(TrendArchive.filename)
        let contents=try Data(contentsOf:file)
        let json=String(decoding:contents,as:UTF8.self)
        precondition(!json.contains("app") && !json.contains("drive") && !json.contains("path"))
        let mode=try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? NSNumber
        precondition(mode?.intValue==0o600)
        print("14 daily summaries, one power/load band per day:",contents.count,"bytes")
        let back=point(27,0).at
        t=Trends(folder:folder,now:back,zone:zone)
        _=feed(27,1)
        precondition(t.clockBehind && t.archive.days.count==14 && t.comparison==nil)
        t=Trends(folder:folder,now:point(60,0).at,zone:zone)
        precondition(t.archive.days.isEmpty)
        let bad=Data("unreadable".utf8)
        try bad.write(to:file)
        let broken=Monitor(start:false,folder:folder,now:base)
        for s in stride(from:0,through:65,by:5) {broken.update(Sample(point:point(0,s),apps:[]))}
        broken.flush()
        let saved=try Data(contentsOf:file)
        precondition(broken.trends.unavailable && saved==bad)
        let root=folder.appendingPathComponent("monitor")
        let m=Monitor(start:false,folder:root,now:base)
        var callbacks=[Int]()
        m.onTrend={callbacks.append($0)}
        for day in 0...2 {
            for s in stride(from:0,through:900,by:5) {
                m.update(Sample(point:point(day,s,day==2 ? 80:60),apps:[]))
            }
        }
        m.flush()
        precondition(callbacks==[20] && m.trends.archive.days.count==3)
        let before=m.trail.minutes.count
        m.setTrends(false)
        m.flush()
        let empty=try TrendArchive.load(root)
        precondition(!empty.enabled && empty.days.isEmpty && m.trail.minutes.count==before)
        print("Daily reference, score, recovery, rate limits, sleep, hardware test, rotation, clock reversal, privacy and pause OK")
    }
}
#endif
