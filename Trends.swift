import Foundation
import SwiftUI

// Long-term aggregates have no process, device or user identifier.
struct TrendBin:Codable {
    var minutes=0
    var total=0.0
    var cpuSum:Double?
    var gpuSum:Double?
    var valid:Bool {
        guard (1...1600).contains(minutes),total.isFinite,(5.0...125.0).contains(total/Double(minutes)) else {return false}
        if let cpuSum,let gpuSum {return (0...100.001).contains(cpuSum/Double(minutes)) && (0...100.001).contains(gpuSum/Double(minutes))}
        return cpuSum==nil && gpuSum==nil
    }
}
struct TrendDay:Codable {
    var bins=[Int:TrendBin]()
    var minutes=0, pressureKnown=0, pressured=0, hot=0
    var valid:Bool {
        guard (1...1600).contains(minutes),(0...minutes).contains(pressureKnown),
              (0...pressureKnown).contains(pressured),(0...minutes).contains(hot),
              bins.count<=18,bins.allSatisfy({(0..<18).contains($0.key) && $0.value.valid}) else {return false}
        return bins.values.reduce(0){$0+$1.minutes}<=minutes
    }
}
struct TrendArchive:Codable {
    let version:Int
    var days:[Int:TrendDay]
    var lastMinute:Int?
    var enabled:Bool
    static let filename="trend-days-v1.json"
    static func load(_ folder:URL) throws -> Self {
        let file=folder.appendingPathComponent(filename)
        let meta=try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard meta.isRegularFile==true, meta.isSymbolicLink != true, (1...131072).contains(meta.fileSize ?? 0) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let archive=try JSONDecoder().decode(Self.self,from:Data(contentsOf:file))
        guard archive.version==1,archive.days.count<=14,
              archive.days.allSatisfy({(0...200000).contains($0.key) && $0.value.valid}),
              (0...300000000).contains(archive.lastMinute ?? 0) else {throw CocoaError(.fileReadCorruptFile)}
        return archive
    }
    func save(_ folder:URL)throws {
        try Storage.create(folder)
        let file=folder.appendingPathComponent(Self.filename)
        let data=try JSONEncoder().encode(self)
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}

private struct TrendMinute:Codable {
    let stamp:Int, day:Int
    let first:Date
    var last:Date
    var samples=0, readings=0, pressureKnown=0, pressured=0, hot=0
    var cpu=0.0,gpu=0.0,temp=0.0
    var power:Int
    init(_ p:Point,day:Int){
        stamp=TrailMinute.key(p.at);first=p.at;last=p.at;power=p.plugged;self.day=day
    }
    mutating func add(_ p:Point) {
        if samples>0 && p.at.timeIntervalSince(last)<3 {return}
        last=p.at;samples+=1
        if power != p.plugged {power = -1}
        if p.pressure != nil {
            pressureKnown+=1
            if p.pressure != .normal {pressured+=1}
        }
        if p.heat>=2 {hot+=1}
        guard p.count>0,(5.0...125.0).contains(p.peak),(0.0...100.0).contains(p.cpu),
              (0.0...100.0).contains(p.gpu) else {return}
        cpu+=p.cpu;gpu+=p.gpu;temp+=p.peak;readings+=1
    }
    var complete:Bool {samples>=9 && last.timeIntervalSince(first)>=40}
    var bin:Int? {
        guard readings>=9,(0...1).contains(power) else {return nil}
        func band(_ sum:Double)->Int {let mean=sum/Double(readings);return mean<20 ? 0:(mean<60 ? 1:2)}
        return power*9+band(cpu)*3+band(gpu)
    }
}
struct TrendMatch:Codable {
    let minute:Int
    let measured:Double
    let reference:Double?
    let days:Int
    let minutes:Int
    var delta:Double? {reference.map{measured-$0}}
    var elevated:Bool {measured>=75 && (delta ?? 0)>=10}
}

struct Trends:Codable {
    private(set) var archive=TrendArchive(version:1,days:[:],enabled:true)
    private var current:TrendMinute?
    private var last:Date?
    private(set) var today:Int
    private(set) var comparison:TrendMatch?
    private(set) var streak=0
    private(set) var unavailable=false
    private var lastAlert:Date?
    private var recent=[Double]()
    private(set) var lastBin:Int?
    var recentChange:Double? {
        guard recent.count==10 else {return nil}
        return (recent.suffix(5).reduce(0,+)-recent.prefix(5).reduce(0,+))/5
    }
    private var lastSaved:Int?
    var clockBehind:Bool {archive.days.keys.contains(where:{$0>today})}
    private var calendar:Calendar
    static func day(_ date:Date,_ calendar:Calendar)->Int {
        let parts=calendar.dateComponents([.year,.month,.day],from:date)
        var utc=Calendar(identifier:.gregorian)
        utc.timeZone=TimeZone(secondsFromGMT:0)!
        return Int((utc.date(from:parts) ?? date).timeIntervalSince1970/86400)
    }
    init(folder:URL?,now:Date,zone:TimeZone = .autoupdatingCurrent) {
        calendar=Calendar(identifier:.gregorian);calendar.timeZone=zone
        today=Self.day(now,calendar)
        guard let folder, FileManager.default.fileExists(atPath:folder.appendingPathComponent(TrendArchive.filename).path) else {return}
        do {
            archive=try TrendArchive.load(folder)
            if !archive.days.keys.contains(where:{$0>today}) {prune()}
        } catch {unavailable=true}
    }
    private mutating func prune(){
        archive.days=archive.days.filter{$0.key<=today && $0.key>today-14}
        if archive.days.isEmpty {archive.lastMinute=nil}
    }
    mutating func storageFailed(){unavailable=true}
    mutating func reset(enabled:Bool) {
        archive=TrendArchive(version:1,days:[:],enabled:enabled)
        clearRun();last=nil;lastAlert=nil;lastSaved=nil
    }
    private mutating func clearRun(){
        current=nil;comparison=nil;streak=0;recent.removeAll();lastBin=nil
    }
    // A minute is evaluated against completed earlier days. Today's activity
    // cannot move its own reference. Every load class needs independent coverage.
    private mutating func finish(_ m:TrendMinute,now:Date)->Int? {
        guard m.complete, m.stamp > (archive.lastMinute ?? -1), m.day<=today,m.day>today-14 else {
            clearRun();return nil
        }
        archive.lastMinute=m.stamp
        var row=archive.days[m.day] ?? TrendDay()
        guard row.minutes<1600 else {clearRun();return nil}
        row.minutes+=1
        if m.pressureKnown>=9 {
            row.pressureKnown+=1
            if m.pressured>=3 {row.pressured+=1}
        }
        if m.hot>=3 {row.hot+=1}
        var alert:Int?
        if let key=m.bin {
            let average=m.temp/Double(m.readings)
            var bin=row.bins[key] ?? TrendBin()
            // Pre-upgrade bins keep their valid temperature totals. Never invent their missing inputs.
            if bin.minutes==0 || (bin.cpuSum != nil && bin.gpuSum != nil) {
                bin.cpuSum=(bin.cpuSum ?? 0)+m.cpu/Double(m.readings)
                bin.gpuSum=(bin.gpuSum ?? 0)+m.gpu/Double(m.readings)
            }
            bin.minutes+=1;bin.total+=average;row.bins[key]=bin
            let bins=archive.days.compactMap{ $0.key<m.day ? $0.value.bins[key]:nil }
            let n=bins.reduce(0){$0+$1.minutes}
            let ref:Double? = bins.count>=2 && n>=30 ? bins.reduce(0){$0+$1.total}/Double(n):nil
            let match=TrendMatch(minute:m.stamp,measured:average,reference:ref,days:bins.count,minutes:n)
            if comparison?.minute != m.stamp-1 {streak=0;recent.removeAll()}
            if lastBin != key {recent.removeAll()}
            lastBin=key;recent.append(average)
            if recent.count>10 {recent.removeFirst()}
            comparison=match
            streak=match.elevated ? streak+1:0
            if streak==5,now.timeIntervalSince(lastAlert ?? .distantPast)>=3600 {
                alert=Int((match.delta ?? 0).rounded())
                lastAlert=now
            }
        } else {clearRun()}
        archive.days[m.day]=row
        return alert
    }
    // Outputs are consumed on the main queue. The small immutable snapshot
    // goes to Monitor's existing serial writer only at minute boundaries.
    mutating func observe(_ p:Point,testing:Bool)->(save:Bool,alert:Int?) {
        let key=TrailMinute.key(p.at)
        let gap=last.map{p.at.timeIntervalSince($0)}
        var save=false
        if gap==nil || current?.stamp != key {
            let day=Self.day(p.at,calendar)
            if day != today || gap==nil || clockBehind {
                // A clock rollback must not erase previously collected days.
                if archive.days.keys.contains(where:{$0>day}) {
                    today=day;clearRun();return (false,nil)
                }
                today=day;prune();save=true
            }
        }
        last=p.at
        if testing || !archive.enabled {
            clearRun();return (save,nil)
        }
        if let gap, gap>15 || gap<0 {
            clearRun()
            if gap<0 {lastAlert=nil}
        }
        var alert:Int?
        if let m=current, m.stamp != key {
            if m.stamp+1==key {alert=finish(m,now:p.at)} else {clearRun()}
            current=nil
            if let done=archive.lastMinute,done != lastSaved {
                lastSaved=done;save=true
            }
        }
        if current==nil {current=TrendMinute(p,day:today)}
        current?.add(p)
        return (save,alert)
    }
}

struct TrendPane:View {
    @ObservedObject var monitor:Monitor
    @ObservedObject var job:Inspection
    @ObservedObject var ssd:SSDMonitor
    let point:Point
    let openReport:()->Void
    @State private var details=false
    @State private var memory=true
    @State private var confirm=false
    @State private var selected:Int?
    private var state:Trends {monitor.trends}
    private var enabled:Bool {state.archive.enabled}
    private var current:TrendDay {state.archive.days[state.today] ?? TrendDay()}
    private var suggestion:String {
        switch ssd.status.review {
        case .warning,.newMediaErrors:return Risk.smart.advice
        default:break
        }
        if point.pressure == .critical {return Risk.memory.advice}
        if point.heat>=2 {return Risk.thermal.advice}
        if !monitor.fanWarnings.isEmpty {return Risk.fan.advice}
        if job.active {return tr("验机中，暂停积累日常样本。即时提醒仍有效。","Test in progress. Trend sampling paused. Live alerts remain active.")}
        if point.pressure == .warning {
            return tr("打开「应用」按内存排序，关闭不用的标签页。观察 5 分钟，看压力是否回落。",
                      "Sort Apps by memory. Close unused tabs and check pressure again in 5 minutes.")
        }
        if state.streak>=5 {return Risk.warmer.advice}
        if state.streak>0 {
            return tr("先保持负载不变。若温差持续 5 分钟，检查通风和后台任务。",
                      "Hold the load steady. If the gap lasts 5 minutes, check airflow and background work.")
        }
        if current.pressureKnown>=10 && current.pressured*5>=current.pressureKnown {
            return tr("今天至少 20% 的有效分钟出现内存压力。下次高负载时，对照应用页的内存排名。","Memory pressure appeared in at least 20% of measured minutes today. Review memory rankings at the next spike.")
        }
        if current.minutes>=10 && current.hot*5>=current.minutes {
            return tr("今天至少 20% 的有效分钟出现较高热压力。用 24 小时峰值查找同一时段的高负载任务。","Thermal pressure affected at least 20% of measured minutes today. Check the app rankings at peaks in 24h.")
        }
        if monitor.notices.contains(where:{!$0.memory}) {return Risk.backgroundCPU.advice}
        if point.peak<=0 || point.pressure==nil {
            return tr("部分读数缺失，先检查散热页。","Some readings are missing. Check Thermal first.")
        }
        return tr("当前没有需要立即处理的压力信号。做完一次调整后，在相近负载下复查温差。","No immediate pressure signal. Recheck the gap under similar load after making a change.")
    }
    private var explanation:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(tr("如何比较","About this comparison")).font(.headline)
            Text(tr("每分钟取芯片最高测点的平均值。只和此前日期相同供电、CPU 和 GPU 相近的样本对比，至少要覆盖 2 天、合计 30 分钟。","Minute averages use the hottest sensor in each reading. Match power and CPU/GPU bands across at least 2 prior days and 30 minutes."))
            Text(tr("连续 5 分钟都达到 75°C 且比平时高至少 10°C 才提醒。温差无法单独证明故障。",
                    "Alerts after 5 minutes each averaging at least 75°C and 10°C above usual. A gap alone cannot diagnose a fault."))
            Text(tr("调整前后各观察 5 分钟。供电和负载档位保持相同时会显示前后温差。","Observe 5 minutes before and after a change. The temperature gap appears when load and power stay in the same bands."))
            Text(tr("压力图按有效分钟统计，每分钟至少 3 次压力读数偏高才计入。每日仅保存数字汇总，保留今天及此前 13 天，仅保存在本机。","Pressure minutes require at least three elevated readings. Only aggregate numbers are saved for today and 13 prior days. They stay on this Mac."))
            Divider()
            if state.unavailable {
                Text(tr("汇总不可写，原文件已保留。","Summary unavailable. Original file retained."))
            } else {
                Button(enabled ? tr("清空并暂停跨天统计","Clear and pause trends"):tr("重新积累","Resume")){
                    details=false
                    if enabled {confirm=true} else {monitor.setTrends(true)}
                }
            }
        }.font(.callout).fixedSize(horizontal:false,vertical:true).padding(14).frame(width:315)
    }
    private func ratio(_ d:TrendDay?)->Double? {
        guard let d else {return nil}
        let n=memory ? d.pressureKnown:d.minutes
        return n>0 ? Double(memory ? d.pressured:d.hot)/Double(n):nil
    }
    private func stamp(_ day:Int)->String {
        let date=Date(timeIntervalSince1970:Double(day)*86400)
        var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!
        return String(format:"%02d/%02d",c.component(.month,from:date),c.component(.day,from:date))
    }
    private func legend(_ day:Int)->String {
        let d=state.archive.days[day]
        guard let d,let share=ratio(d) else {return stamp(day)+tr("  无样本","  No data")}
        let n=memory ? d.pressureKnown:d.minutes
        let high=memory ? d.pressured:d.hot
        return stamp(day)+"   "+String(high)+" / "+String(n)+tr(" 分钟  ·  "," min  ·  ")+fmt(share*100,"%")
    }
    private var chart:some View {
        let end=state.today
        let focus=max(end-13,min(end,selected ?? end))
        return VStack(alignment:.leading,spacing:6){
            HStack {
                Text(tr("近 14 天","14 days")).fontWeight(.semibold)
                Spacer()
                Picker("",selection:$memory){
                    Text(tr("内存压力","Memory")).tag(true)
                    Text(tr("热压力","Thermal")).tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:174)
            }
            HStack(alignment:.bottom,spacing:4) {
                ForEach((end-13)...end,id:\.self) {day in
                    let value=ratio(state.archive.days[day])
                    Button {selected=day} label:{
                        ZStack(alignment:.bottom){
                            RoundedRectangle(cornerRadius:4).fill(day==focus ? Color.accentColor.opacity(0.16):Color.secondary.opacity(0.07))
                            if let value {
                                RoundedRectangle(cornerRadius:3).fill(value>0 ? Color.orange:Color.teal)
                                    .frame(height:max(3,42*value)).padding(.horizontal,3)
                            } else {Text("·").foregroundStyle(.tertiary)}
                        }.frame(height:42).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(legend(day)).accessibilityLabel(legend(day))
                }
            }
            HStack {Text(stamp(end-13));Spacer();Text(legend(focus)).fontWeight(.medium);Spacer();Text(tr("今天","Today"))}
                .font(.caption)
            Text(tr("点选一天查看压力分钟占比。短绿线表示 0，圆点表示缺测。","Select a day for its share of pressure minutes. Teal is zero. A dot means no data."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var comparison:some View {
        if let m=state.comparison,!job.active {
            HStack {
                Text(tr("上一分钟均温","Last min avg")).foregroundStyle(.secondary)
                Text(temp(m.measured)).bold()
                Spacer()
                if let ref=m.reference,let delta=m.delta {
                    Text(tr("相近负载","Similar load")).foregroundStyle(.secondary)
                    Text(temp(ref))
                    Text(String(format:"%+.1f°C",delta)).bold().foregroundStyle(m.elevated ? Color.orange:Color.teal)
                }
            }.font(.callout)
            Text(m.days==0 ? tr("正在积累相近负载下的温度记录","Collecting temperature readings at this load") :
                 tr("供电与 CPU、GPU 档位匹配 \(m.days) 天 · \(m.minutes) 分钟","Same power and CPU/GPU bands · \(m.days) days · \(m.minutes) min"))
                .font(.caption).foregroundStyle(.secondary)
            if let delta=state.recentChange {
                Label(tr("近 5 分钟对比前 5 分钟  ","Last 5 min vs previous 5  ")+String(format:"%+.1f°C",delta),systemImage:abs(delta)<0.05 ? "arrow.right":(delta>0 ? "arrow.up.right":"arrow.down.right"))
                    .font(.callout).fontWeight(.medium)
            }
            if m.reference==nil {
                Text(tr("至少需要此前 2 天合计 30 分钟的相近样本。","Need 30 matching minutes across at least 2 earlier days.")).font(.caption)
            }
        } else {
            Text(tr("等待完整的一分钟采样，缺测和验机时段不作温差比较。","Waiting for a full minute. Gaps and hardware tests are excluded.")).font(.callout)
        }
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:10){
                HStack {
                    Label(tr("本机建议","On this Mac"),systemImage:"waveform.path.ecg").fontWeight(.semibold)
                    Spacer()
                    Button(action:openReport) {
                        Label(tr("健康报告","Health report"),systemImage:"doc.text.magnifyingglass")
                    }.controlSize(.small)
                    .buttonStyle(.borderedProminent).tint(.teal)
                    Button(tr("说明与设置","About & settings")){details=true}
                        .buttonStyle(.link).font(.caption).popover(isPresented:$details){explanation}
                }
                Text(suggestion).font(.callout).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(9)
                    .background(Color.teal.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                if enabled {
                    comparison
                    Divider()
                    chart
                }
                if state.clockBehind {
                    Text(tr("本机日期早于部分记录，已暂停跨天统计。","Clock predates saved history. Trends paused.")).foregroundStyle(.orange)
                }
                if state.unavailable {
                    Text(tr("汇总文件不可用，已停止写入。请检查本机存储。","Cannot use the summary file. Writes paused. Check local storage."))
                        .foregroundStyle(.orange)
                } else if !enabled {
                    Button(tr("跨天统计已暂停 · 重新积累","Daily trends paused · Resume")) {monitor.setTrends(true)}
                }
            }.padding(.trailing,8).padding(.vertical,3)
        }.frame(height:294)
        .alert(tr("清空并暂停跨天统计？","Clear and pause daily trends?"),isPresented:$confirm){
                        Button(tr("取消","Cancel"),role:.cancel){}
                        Button(tr("清空并暂停","Clear & pause"),role:.destructive){monitor.setTrends(false)}
                    } message:{Text(tr("仅清除本机跨天汇总。24 小时记录和即时提醒保留。","Only daily summaries will be cleared. The 24-hour history and immediate alerts remain."))}
    }
}
