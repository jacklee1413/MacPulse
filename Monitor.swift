import Foundation
import AppKit
import Darwin

let thermalTitles = ["正常", "轻度升温", "较高", "严重"]
func fmt(_ x: Double, _ unit: String = "", digits: Int = 1) -> String {
    x.isFinite && x >= 0 ? String(format:"%.*f", digits, x) + unit : "—"
}
// A 24-hour axis must distinguish midnight from noon regardless of the Mac's
// date preferences. Format in the user's current time zone.
func clockText(_ t:Date, day:Bool=false, seconds:Bool=true) -> String {
    let c=Calendar.autoupdatingCurrent.dateComponents([.month,.day,.hour,.minute,.second],from:t)
    let prefix=day ? String(format:"%02d/%02d ",c.month ?? 0,c.day ?? 0) : ""
    let suffix=seconds ? String(format:":%02d",c.second ?? 0) : ""
    return prefix+String(format:"%02d:%02d",c.hour ?? 0,c.minute ?? 0)+suffix
}
func size(_ x:Double) -> String { x >= 1024 ? fmt(x/1024," GB") : fmt(x," MB",digits:0) }
func rpm(_ x: Double) -> String { fmt(x, digits: 0) }
func temp(_ x: Double) -> String { x > 0 ? fmt(x,"°C") : "—" }
func wattsText(_ x: Double) -> String { x > 0 ? fmt(x," W", digits:x < 1 ? 2 : 1) : "—" }

// ps reports CPU time relative to one logical core, including across threads.
// Keep this conversion separate from the measured system-wide tick delta.
struct CPUScale {
    let cores:Int
    static let system=CPUScale(cores:ProcessInfo.processInfo.processorCount)
    func share(_ single:Double) -> Double? {
        guard cores>0, single.isFinite, single>=0 else {return nil}
        let percent=single/Double(cores)
        return percent<=100 ? percent:nil
    }
    func shareText(_ single:Double) -> String {
        guard let value=share(single) else {return "—"}
        return value>0 && value<0.1 ? "<0.1%":fmt(value,"%")
    }
    var explanation:String {
        guard cores>0 else {return tr("单核 100% 表示用满一个核心，整机占比暂不可用。","100% means one busy core. Total share unavailable.")}
        return tr("单核 100% 表示用满 1 核，约占这台 \(cores) 核 Mac 的 \(shareText(100))。","One full core (100%) uses \(shareText(100)) of \(cores) cores.")
    }
}

// XNU exports a dispatch pressure flag, not a percentage of allocated RAM.
enum MemoryPressure:UInt32,Codable {
    case normal=1, warning=2, critical=4
    static func read() -> Self? {
        var level:UInt32=0
        var bytes=MemoryLayout.size(ofValue:level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",&level,&bytes,nil,0)==0,
              bytes==MemoryLayout<UInt32>.size else {return nil}
        return Self(rawValue:level)
    }
    var title:String {
        switch self {case .normal:return "正常";case .warning:return "偏高";case .critical:return "紧张"}
    }
    var advice:String {
        switch self {
        case .normal:return tr("内存够用，无需清理。","Memory pressure is normal. No action needed.")
        case .warning:return tr("可以关闭暂时不用的标签页或应用。","Close unused tabs or apps to free memory.")
        case .critical:return tr("请先保存工作，再退出不需要的应用。","Save your work, then quit apps you no longer need.")
        }
    }
}

struct FanValue: Equatable, Codable {
    let actual, target: Double
    var state: String {
        if actual < 0 { return "无法读取" }
        if actual == 0 { return target > 0 ? "等待起转" : "已停转" }
        if target == 0 { return "减速中" }
        return "转动中"
    }
    var lagging: Bool { actual >= 0 && target >= 1000 && actual < 0.7*target }
}
struct Point: Identifiable, Codable {
    let at: Date
    let peak, median, cpu, gpu, used, systemW, cpuW, gpuW: Double
    let rpm1, rpm2, target1, target2: Double
    let heat, fanCount, count, plugged, charging: Int
    // Optional so saved 2.0 events remain readable.
    let cpuPeak, gpuPeak: Double?
    let cpuMean, gpuMean, batteryMean, batteryPercent: Double?
    let cpuSensors, gpuSensors, batterySensors: Int?
    let leftDuctC, rightDuctC: Double?
    var hasDuctReading:Bool {leftDuctC != nil || rightDuctC != nil}
    static let memoryGB=Double(ProcessInfo.processInfo.physicalMemory)/1_073_741_824
    static func percent(used:Double,total:Double)->Double? {
        guard total.isFinite,total>0,used.isFinite,used>=0,used<=total else {return nil}
        return 100*used/total
    }
    var memoryPercent:Double? { Self.percent(used:used,total:Self.memoryGB) }
    let gpuState: Int?
    let pressure: MemoryPressure?
    let memoryBreakdown:MemoryBreakdown?
    var id: Date { at }
    var fans: [FanValue] {
        Array([FanValue(actual:rpm1,target:target1),FanValue(actual:rpm2,target:target2)].prefix(max(0,fanCount)))
    }
    static func capture() -> Point { Point(pulseDashboardSample(),pressure:MemoryPressure.read()) }
    init(_ value: PulseData, at date: Date = Date(),pressure:MemoryPressure? = nil) {
        self.pressure=pressure
        memoryBreakdown=MemoryBreakdown(value.memory,used:value.ramGB,total:Self.memoryGB)
        at=date;peak=value.peak;median=value.median;cpu=value.cpu;gpu=value.gpu;used=value.ramGB
        systemW=value.systemW;cpuW=value.cpuW;gpuW=value.gpuW
        rpm1=value.rpm1;rpm2=value.rpm2;target1=value.target1;target2=value.target2
        heat=max(0,min(3,Int(value.thermal)));fanCount=Int(value.fans);count=Int(value.sensorCount)
        plugged=Int(value.external);charging=Int(value.charging)
        func zone(_ t:Double,_ count:Int32)->Double? {
            count>0 && t>5 && t<125 ? t:nil
        }
        leftDuctC=zone(value.leftDuctC,value.fans)
        rightDuctC=zone(value.rightDuctC,value.fans)
        cpuMean=zone(value.cpuMean,value.cpuSensors)
        gpuMean=zone(value.gpuMean,value.gpuSensors)
        batteryMean=value.batteryMean<90 ? zone(value.batteryMean,value.batterySensors):nil
        cpuSensors=cpuMean == nil ? nil:Int(value.cpuSensors)
        gpuSensors=gpuMean == nil ? nil:Int(value.gpuSensors)
        batterySensors=batteryMean == nil ? nil:Int(value.batterySensors)
        batteryPercent=(0...100).contains(value.batteryPercent) ? value.batteryPercent:nil
        cpuPeak=value.cpuPeak > 0 ? value.cpuPeak : nil
        gpuPeak=value.gpuPeak > 0 ? value.gpuPeak : nil
        gpuState=value.gpuState > 0 ? Int(value.gpuState) : nil
    }
    var battery: String {
        if plugged < 0 { return "供电未知" }
        if plugged == 0 { return "电池供电" }
        return charging == 1 ? "接电 · 充电中" : "已接电"
    }
}
struct Item: Identifiable,Codable {
    let id: String
    var cpu=0.0, mb=0.0, count=0
    var name: String {
        let name=(id as NSString).lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)):name
    }
}
struct Sample:Codable {
    let point: Point
    let apps: [Item]
    let appsAt: Date
    var cpuLeader:Item? {apps.max(by:{$0.cpu<$1.cpu})}
    init(point: Point,apps: [Item],appsAt:Date?=nil) {
        self.point=point; self.apps=apps; self.appsAt=appsAt ?? point.at
    }
    init() {
        point=Point.capture()
        appsAt=Date()
        apps=Self.processes()
    }
    static func processes() -> [Item] {
        let p=Process(), pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:"/bin/ps")
        // comm is the executable, not argv, so document names and command arguments are excluded.
        // LaunchServices may give a menu-bar app the C locale. Darwin ps then
        // prints Chinese path bytes in vis notation. Request literal UTF-8 and decimal dots.
        p.environment=["LC_ALL":"en_US.UTF-8"]
        p.arguments=["-Aww","-o","%cpu=,rss=,comm="]
        p.standardOutput=pipe
        do { try p.run() } catch { return [] }
        let result=Self.group(pipe.fileHandleForReading)
        p.waitUntilExit()
        return p.terminationStatus == 0 ? result : []
    }
    static func group(_ text:String) -> [Item] {
        var grouped=[String:Item]()
        text.enumerateLines { line,_ in accumulate(line,into:&grouped) }
        return Array(grouped.values)
    }
    // Bound the live ps buffer. Split on byte 10 before decoding, so a chunk
    // boundary in a multibyte filename never changes the application identity.
    static func group(_ handle:FileHandle) -> [Item] {
        var grouped=[String:Item](),tail=[UInt8]()
        while let chunk=try? handle.read(upToCount:16384),!chunk.isEmpty {
            chunk.withUnsafeBytes { (raw:UnsafeRawBufferPointer) in
                let buf=raw.bindMemory(to:UInt8.self)
                var start=0
                for i in buf.indices where buf[i]==10 {
                    if tail.isEmpty {parse(buf[start..<i],into:&grouped)}
                    else {
                        tail.append(contentsOf:buf[start..<i])
                        accumulate(String(decoding:tail,as:UTF8.self),into:&grouped)
                        tail.removeAll(keepingCapacity:true)
                    }
                    start=i+1
                }
                if start<buf.count {tail.append(contentsOf:buf[start...])}
            }
        }
        if !tail.isEmpty {accumulate(String(decoding:tail,as:UTF8.self),into:&grouped)}
        return Array(grouped.values)
    }
    private static func parse(_ b:Slice<UnsafeBufferPointer<UInt8>>,into grouped:inout [String:Item]){
        var i=b.startIndex,end=b.endIndex
        func slow(){accumulate(String(decoding:b,as:UTF8.self),into:&grouped)}
        func skip(){while i<end && (b[i]==32 || b[i]==9){i+=1}}
        func number()->Double? {
            skip()
            var x=0.0,div=1.0,decimal=false
            let start=i
            while i<end {
                let a=b[i]
                if a==46 && !decimal {decimal=true}
                else if a>=48 && a<=57 {x=x*10+Double(a-48);if decimal{div*=10}}
                else {break}
                i+=1
            }
            guard i>start,i<end,(b[i]==32 || b[i]==9),x.isFinite,div.isFinite else{return nil}
            return x/div
        }
        guard let cpu=number(),let kb=number() else {slow();return}
        skip()
        let start=i
        while end>start && (b[end-1]==32 || b[end-1]==9 || b[end-1]==13){end-=1}
        guard end>start else{return}
        var cut=end,escaped=false
        while i+4<end {
            if b[i]==77 && b[i+1]==45 {escaped=true}
            if b[i]==46 && b[i+1]==97 && b[i+2]==112 && b[i+3]==112 && b[i+4]==47 {
                cut=i+4;break
            }
            i+=1
        }
        if escaped || (b[end-1]==101 && b[start..<end].suffix(20).elementsEqual("/Helpers/CheckEngine".utf8)) {slow();return}
        let id=String(decoding:b[start..<cut],as:UTF8.self)
        var item=grouped[id] ?? Item(id:id)
        item.cpu+=cpu;item.mb+=kb/1024;item.count+=1
        grouped[id]=item
    }
    private static func accumulate(_ line:String,into grouped:inout [String:Item]) {
            let f=line.split(maxSplits:2,whereSeparator:{$0.isWhitespace})
            guard f.count==3,let cpu=Double(f[0]),cpu.isFinite,cpu>=0,
                  let kb=Double(f[1]),kb.isFinite,kb>=0 else {return}
            let path=processLabel(String(f[2]).trimmingCharacters(in:.whitespaces))
            let key=path.range(of:".app/").map{String(path[..<path.index(before:$0.upperBound)])} ?? path
            let id=path.hasSuffix("/Helpers/CheckEngine") ? "脉温验机" : key
            var x=grouped[id] ?? Item(id:id)
            x.cpu+=cpu; x.mb+=kb/1024; x.count+=1
            grouped[id]=x
    }
}

struct Event: Identifiable,Codable {
    var id=UUID()
    let kind: String
    var title: String
    var point: Point
    var lead: String
    var started, ended: Date?
    var gpuLimit:ClockLimit?
    var cpuLimit:ClockLimit?
    var top:TopApps?
    var limit:ClockLimit? {cpuLimit ?? gpuLimit}
}
struct Notice: Identifiable,Codable {
    let id, title: String
    let memory: Bool
    var appID:String {
        guard let separator=id.lastIndex(of:"·") else{return id}
        return String(id[..<separator])
    }
}

enum Storage {
    static var base: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("org.macpulse.monitor",isDirectory:true)
    }
    static func create(_ folder: URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,
                                               attributes:[.posixPermissions:0o700])
    }
    static func save(_ events:[Event], to folder: URL) throws {
        try create(folder)
        let path=folder.appendingPathComponent("events.json")
        try JSONEncoder().encode(events).write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
    }
}

final class Monitor: ObservableObject {
    let ssd:SSDMonitor
    var relay:((String)->Void)?
    var comparison=Comparison()
    var detailsVisible=false
    var dashboardVisible=false
    var eventVersion=0
    func compare(_ command:String){
        if let relay {relay(command);return}
        objectWillChange.send()
        comparison.handle(command,history:history,now:Date(),testing:inspectionActive())
    }
    func display(_ frame:PanelFrame) {
        if let points=frame.history {history=points;recentTops=frame.tops ?? [:]}
        if let s=frame.sample {
            if let last=history.last, s.point.at<last.at || s.point.at.timeIntervalSince(last.at)>15 {history=[];recentTops=[:]}
            if history.last?.at != s.point.at {history.append(s.point)}
            recentTops[s.point.at]=TopApps(s)
            while let first=history.first,s.point.at.timeIntervalSince(first.at)>1800 {
                recentTops[first.at]=nil;history.removeFirst()
            }
        }
        if frame.history != nil || frame.full {trail=DayTrail(frame.tail)}
        else {trail.refreshTail(frame.tail)}
        if let list=frame.events {events=list}
        comparison=frame.comparison;trends=frame.trends;front=frame.front
        fanWarnings=frame.fans;notices=frame.notices;storageWarning=frame.warning
        trailUnavailable=frame.unavailable;expanding=frame.expanding
        ssd.display(frame.ssd,busy:frame.polling)
        sample=frame.sample
    }
    private(set) var trends:Trends
    var inspectionActive:()->Bool = {false}
    var onTrend:((Int)->Void)?
    private var lastHeatNotice:Date?
    private var burst=BurstPolicy()
    private var extra:Timer?
    let graphics=ClockTracker(.gpu),processor=ClockTracker(.cpu)
    private var limitsDirty=false
    @Published var sample: Sample?
    private(set) var history=[Point]()
    // Hold only the aligned top three alongside the in-memory 30-minute plot.
    private(set) var recentTops=[Date:TopApps]()
    // Both mutations are synchronized with a published sample on the main queue.
    private(set) var trail=DayTrail()
    @Published private(set) var trailUnavailable=false
    private var trailStore:TrailStore?
    private var cacheEpoch=0
    private var keepFullDay=false
    @Published private(set) var expanding=false
    func expandDay(){
        if let relay {relay("day");return}
        guard let store=trailStore,!keepFullDay,!trailUnavailable else{return}
        keepFullDay=true
        let epoch=cacheEpoch,now=sample?.point.at ?? Date()
        expanding=true
        writer.async { [weak self] in
            let rows=try? store.load(now:now)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.cacheEpoch==epoch else{return}
                if let rows { self.trail.mergeOlder(rows) }
                else {self.trailUnavailable=true}
                self.expanding=false
            }
        }
    }
    func shrinkDay(){
        cacheEpoch+=1;keepFullDay=false;expanding=false
        if trailStore != nil && !trailUnavailable {trail.trimCache()}
    }
    @Published var notices=[Notice]()
    @Published var events=[Event]()
    @Published var front=""
    @Published var storageWarning=""
    @Published var fanWarnings=[String]()
    private var since=[String:Date](),fanSince=[Int:Date]()
    private var activeRise: UUID?
    private var timer: Timer?
    private let sampler=DispatchQueue(label:"org.macpulse.monitor.sampler",qos:.utility)
    private let processes=DispatchQueue(label:"org.macpulse.monitor.processes",qos:.utility)
    private var collecting=false
    private var latestApps: (date: Date, items: [Item])?
    private let writer=DispatchQueue(label:"org.macpulse.monitor.writer",qos:.utility)
    private var busy=false
    private let folder: URL?
    static let retention = 240
    init(start: Bool = true, folder: URL? = Storage.base, now:Date=Date()) {
        self.folder=folder
        trends=Trends(folder:folder,now:now)
        ssd=SSDMonitor(folder:folder)
        if let folder {
            do {
                let store=try TrailStore(folder:folder)
                trail=try store.load(now:now,limit:DayTrail.hotCount)
                trailStore=store
            } catch { trailUnavailable=true }
        }
        if let url=folder?.appendingPathComponent("events.json"), FileManager.default.fileExists(atPath:url.path) {
            do { events=Array(try JSONDecoder().decode([Event].self, from:Data(contentsOf:url)).prefix(Self.retention)) }
            catch { storageWarning="记录文件无法读取，旧文件保留，本次只在内存中记录。" }
        }
        graphics.onLimit={ [weak self] group,checkpoint in
            self?.saveLimit(group,chip:.gpu,checkpoint:checkpoint)
        }
        processor.onLimit={ [weak self] group,checkpoint in
            self?.saveLimit(group,chip:.cpu,checkpoint:checkpoint)
        }
        if start {
            processor.start(previous:events.compactMap(\.cpuLimit).max{$0.through<$1.through})
            graphics.start(previous:events.compactMap(\.gpuLimit).max{$0.through<$1.through})
            tick()
            let t=Timer(timeInterval:5,repeats:true){ [weak self] _ in self?.tick() }
            t.tolerance=0.25;timer=t
            RunLoop.main.add(t,forMode:.common)
        }
    }
    deinit { timer?.invalidate() }
    func tick(){
        if let relay {relay("tick");return}
        ssd.poll()
        guard !busy else {return}; busy=true
        let last=sample?.point
        let age=latestApps.map{Date().timeIntervalSince($0.date)} ?? 100
        // The graph still samples every five seconds. Low-load dashboard
        // rankings have a visible timestamp. A spike requests fresh attribution.
        let maxAge:TimeInterval=dashboardVisible ? 8:13
        if detailsVisible || inspectionActive() || age<0 || age>=maxAge || last.map(needsRanking) == true {
            requestRanking()
        }
        sampler.async { [weak self] in
            let point=Point.capture()
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                let active=NSWorkspace.shared.frontmostApplication
                if active?.bundleIdentifier != Bundle.main.bundleIdentifier {
                    self.front=active?.bundleURL?.path ?? ""
                }
                let apps=self.latestApps.flatMap { abs(point.at.timeIntervalSince($0.date))<17 ? $0.items : nil }
                if self.needsRanking(point),abs(point.at.timeIntervalSince(self.latestApps?.date ?? .distantPast))>2 {self.requestRanking()}
                self.update(Sample(point:point,apps:apps ?? [],appsAt:self.latestApps?.date))
            }
        }
    }
    private func needsRanking(_ p:Point)->Bool {
        p.pressure != .normal || p.cpu>=35 || p.gpu>=60 || p.heat>0 || p.peak>=75
    }
    func requestRanking(){
        // A slow process listing must never delay a temperature reading.
        if !collecting {
            collecting=true
            processes.async { [weak self] in
                let at=Date(), items=Sample.processes()
                DispatchQueue.main.async { [weak self] in
                    guard let self else {return}
                    self.collecting=false
                    self.latestApps=(at,items)
                    // Replace the previous list even when the new ps sample finishes second.
                    self.attachApps(items,at:at)
                }
            }
        }
    }
    // The process list can finish just after the temperature. Only backfill
    // records from that sample, never a previous spike or an older event.
    private var rankedAt:Date?
    private func updateNotices(_ s:Sample){
        // A cached app list cannot supply additional evidence of sustained use.
        guard abs(s.appsAt.timeIntervalSince(s.point.at))<=2,rankedAt != s.appsAt else{return}
        let now=s.appsAt
        if let rankedAt, !(0...18).contains(now.timeIntervalSince(rankedAt)) {since.removeAll();notices=[]}
        rankedAt=now
        var next=[String:Date](),ns=[Notice]()
        let existing=Set(notices.map(\.id))
        for a in s.apps where a.id != front && a.id != "脉温验机" {
            for (kind,high) in [("CPU",a.cpu>=50),("内存",a.mb>=2048)] where high {
                let key=a.id+"·"+kind,start=since[key] ?? now
                next[key]=start
                if now.timeIntervalSince(start)>=29.5 {
                    let label=a.name+" · "+(kind=="CPU" ? "单核 "+fmt(a.cpu,"%")+" ≈ 占整机 "+CPUScale.system.shareText(a.cpu) : "驻留 "+size(a.mb))
                    ns.append(.init(id:key,title:label,memory:kind=="内存"))
                    if !existing.contains(key){record(kind,label,s)}
                }
            }
        }
        since=next
        notices=ns.sorted { $0.memory == $1.memory ? $0.title<$1.title : !$0.memory }
    }
    func attachApps(_ items:[Item],at:Date) {
        guard let point=sample?.point,abs(point.at.timeIntervalSince(at))<=2 else {return}
        let updated=Sample(point:point,apps:items,appsAt:at)
        sample=updated
        let previous=events.first?.id
        updateNotices(updated)
        if previous != events.first?.id {saveEvents()}
        guard let top=TopApps(updated) else {return}
        recentTops[point.at]=top
        trail.attach(updated)
        var changed=false
        for i in events.indices where events[i].point.at==point.at && events[i].top != top {
            events[i].top=top
            events[i].lead=leader(updated)
            changed=true
        }
        if changed {saveEvents()}
    }
    func last(_ seconds: TimeInterval) -> [Point] {
        guard let now=sample?.point.at else { return [] }
        return history.filter { now.timeIntervalSince($0.at) <= seconds }
    }
    var average: Double {
        let values=last(300).map(\.peak).filter {$0>0}
        return values.isEmpty ? -1 : values.reduce(0,+)/Double(values.count)
    }
    func saveEvents() {
        eventVersion &+= 1
        limitsDirty=false
        guard let folder,storageWarning.isEmpty else {return}
        let copy=events
        writer.async { [weak self] in
            do {try Storage.save(copy,to:folder)}
            catch { DispatchQueue.main.async { [weak self] in self?.storageWarning="记录保存失败，本次只在内存中记录。" } }
        }
    }
    private func persist(_ minute:TrailMinute) {
        guard let store=trailStore,let end=trail.end else {return}
        writer.async { [weak self] in
            do {try store.save(minute,through:end)}
            catch { DispatchQueue.main.async { [weak self] in self?.trailUnavailable=true } }
        }
    }
    private func saveTrends() {
        guard let folder,!trends.unavailable else {return}
        let snapshot=trends.archive
        writer.async { [weak self] in
            do {try snapshot.save(folder)}
            catch {DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
                self?.trends.storageFailed()
            }}
        }
    }
    func setTrends(_ enabled:Bool) {
        if let relay {relay(enabled ? "resume":"clear");return}
        guard !trends.unavailable,enabled != trends.archive.enabled else {return}
        objectWillChange.send()
        trends.reset(enabled:enabled)
        saveTrends()
    }
    func flush(){
        ssd.flush()
        if limitsDirty {saveEvents()}
        if let current=trail.minutes.last {persist(current)}
        writer.sync {}
    }
    private func saveLimit(_ group:ClockLimit,chip:Chip,checkpoint:Bool){
        guard let s=sample else {return}
        let title="本段累计 "+group.duration
        if let i=events.firstIndex(where:{$0.id==group.id}) {
            if events[i].limit?.windows != group.windows {
                if chip == .cpu {events[i].cpuLimit=group}else{events[i].gpuLimit=group}
                events[i].title=title
                events[i].point=s.point
                events[i].lead=leader(s)
                events[i].top=TopApps(s)
                limitsDirty=true
            }
        } else {
            let e=Event(id:group.id,kind:chip.event,title:title,point:s.point,lead:leader(s),
                        gpuLimit:chip == .gpu ? group:nil,cpuLimit:chip == .cpu ? group:nil,top:TopApps(s))
            events.insert(e,at:0)
            if events.count>Self.retention {events.removeLast()}
            limitsDirty=true
        }
        if checkpoint && limitsDirty {saveEvents()}
    }
    private func leader(_ s:Sample) -> String {
        guard abs(s.appsAt.timeIntervalSince(s.point.at))<=2 else {return "—"}
        return s.cpuLeader.map{"\($0.name) \(fmt($0.cpu,"%"))"} ?? "—"
    }
    private func record(_ kind:String,_ label:String,_ s:Sample) {
        events.insert(Event(kind:kind,title:label,point:s.point,lead:leader(s),top:TopApps(s)),at:0)
        if events.count > Self.retention { events.removeLast(events.count - Self.retention) }
    }
    func mark(_ label:String){
        if let relay {relay("mark:"+label);return}
        guard let s=sample else {return}
        record("体感",label,s);saveEvents()
    }
    var onReading: ((Point,[String],[Notice])->Void)?
    func update(_ s: Sample) {
        busy=false
        let p=s.point,old=sample?.point,now=p.at,previous=events.first?.id
        let gap=old.map{now.timeIntervalSince($0.at)} ?? 0
        if gap>15 || gap<0 {
            since.removeAll(); notices=[]; rankedAt=nil; fanSince.removeAll(); history.removeAll(); recentTops.removeAll()
            activeRise=nil
        }
        sample=s
        if let closed=trail.record(s) {
            persist(closed)
            if !keepFullDay && trailStore != nil && !trailUnavailable {trail.trimCache()}
        }
        recentTops[p.at]=TopApps(s)
        history.append(p)
        comparison.update(history,testing:inspectionActive())
        while let first=history.first,now.timeIntervalSince(first.at)>1800 {
            recentTops[first.at]=nil
            history.removeFirst()
        }
        updateNotices(s)
        var lag=[String]()
        for i in 0..<2 {
            guard i < p.fans.count, p.fans[i].lagging else {fanSince.removeValue(forKey:i);continue}
            if fanSince[i]==nil {fanSince[i]=now}
            if now.timeIntervalSince(fanSince[i] ?? now)>=29.5 {
                let msg="风扇 \(i+1) 持续低于目标转速"
                lag.append(msg)
                if !fanWarnings.contains(msg){record("转速",msg,s)}
            }
        }
        fanWarnings=lag
        onReading?(p,lag,notices)
        let outcome=trends.observe(p,testing:inspectionActive())
        if outcome.save {saveTrends()}
        if let delta=outcome.alert {
            if lastHeatNotice.map({now.timeIntervalSince($0)>=3600 || now<$0}) ?? true {
                lastHeatNotice=now;onTrend?(delta)
            }
        }
        if timer != nil, !inspectionActive(), !ProcessInfo.processInfo.isLowPowerModeEnabled,
           burst.arm(p,previous:old) {
            extra?.invalidate()
            let wake=Timer(timeInterval:2.5,repeats:false){ [weak self] _ in self?.tick() }
            wake.tolerance=0.1;extra=wake;RunLoop.main.add(wake,forMode:.common)
        }
        // Retain the hottest snapshot in each rise, including its own synchronized context.
        var revised=false
        if let rise=activeRise,let i=events.firstIndex(where:{$0.id==rise}) {
            if p.peak <= 0 {
                activeRise=nil
            } else if p.peak<70 {
                events[i].ended=now;activeRise=nil;revised=true
            } else if p.peak > events[i].point.peak {
                var event=events.remove(at:i)
                event.point=p;event.title="本段最高 "+temp(p.peak);event.lead=leader(s);event.top=TopApps(s)
                events.insert(event,at:0);revised=true
            }
        } else { activeRise=nil }
        if p.peak>=75 && activeRise==nil {
            record("温度","本段最高 "+temp(p.peak),s)
            events[0].started=now;activeRise=events[0].id
        }
        if let old,old.heat != p.heat {
            record("系统","热状态 · "+thermalTitles[p.heat],s)
        } else if old == nil && p.heat>=2 {record("系统","热状态 · "+thermalTitles[p.heat],s)}
        if revised || events.first?.id != previous { saveEvents() }
    }
}

// Fixed thresholds temporarily increase sampling during a load spike.
struct BurstPolicy {
    private var began:Date?,lastArm:Date?
    mutating func arm(_ p:Point,previous:Point?)->Bool {
        if let began,p.at<began {self.began=nil;lastArm=nil}
        let age=began.map{p.at.timeIntervalSince($0)} ?? 1000
        if age>=600,let previous,(0...12).contains(p.at.timeIntervalSince(previous.at)),
           (p.cpu>=85 && previous.cpu>=0 && previous.cpu<65 || p.heat>=2 && previous.heat<2 ||
            p.pressure == .critical && previous.pressure != .critical) {began=p.at}
        guard let began,p.at.timeIntervalSince(began)<19,
              (lastArm.map{p.at.timeIntervalSince($0)>=4} ?? true) else{return false}
        lastArm=p.at
        return true
    }
}
