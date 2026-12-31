import SwiftUI
import AppKit

struct PressureWindow {
    let high,total,days:Int
    var fraction:Double? {total>0 ? Double(high)/Double(total):nil}
    var adequate:Bool {days>=3 && total>=60}
    init(_ rows:[Int:TrendDay],through end:Int,memory:Bool) {
        var n=0,h=0,d=0
        for key in (end-6)...end {
            guard let row=rows[key] else {continue}
            let count=memory ? row.pressureKnown:row.minutes
            if count==0 {continue}
            n+=count;h+=memory ? row.pressured:row.hot;d+=1
        }
        total=n;high=h;days=d
    }
    var text:String {
        guard let fraction else {return "—"}
        return fmt(100*fraction,"%")+"  ·  "+String(high)+"/"+String(total)+tr(" 分"," min")
    }
}

struct HealthReport {
    struct Section {
        let name,detail:String
        let icon:String
        init(_ name:String,_ detail:String,_ icon:String){self.name=name;self.detail=detail;self.icon=icon}
    }
    let timestamp:String
    let heading:String
    let action:String
    let priority:Bool
    let temperature:String
    let pressure:String
    let heat:String
    let sections:[Section]
    let demo:Bool
    var title:String {tr("脉温 · 健康报告","HeatTrail · Health report")}
    var note:String {tr("仅汇总本机已采到的读数。缺测不计为正常，温差不能确定故障原因。","Based on observed readings only. Gaps are unknown. Temperature alone cannot establish a fault.")}
    init(_ monitor:Monitor,testing:Bool,now:Date=Date(),demo:Bool=false) {
        self.demo=demo
        let stamp=DateFormatter()
        stamp.locale=Locale(identifier:"en_US_POSIX")
        stamp.dateFormat="yyyy-MM-dd HH:mm:ss Z"
        timestamp=stamp.string(from:now)
        let p=monitor.sample?.point
        let fresh=p.flatMap{(0...15).contains(now.timeIntervalSince($0.at)) ? $0:nil}
        temperature=temp(fresh?.peak ?? -1)
        pressure=fresh?.pressure.map{ui($0.title)} ?? "—"
        heat=fresh.map{ui(thermalTitles[$0.heat])} ?? "—"
        let disk=monitor.ssd.status
        let review:SSDReview=disk.history.map{ (0...150).contains(now.timeIntervalSince($0.latest.at)) ? disk.review:.unavailable } ?? .unavailable
        let trend=monitor.trends
        let archive=trend.archive
        let historyOK=archive.enabled && !trend.clockBehind && !trend.unavailable
        let rows=historyOK ? archive.days:[:]
        let end=trend.today
        let ram=PressureWindow(rows,through:end,memory:true)
        let hot=PressureWindow(rows,through:end,memory:false)
        let oldRAM=PressureWindow(rows,through:end-7,memory:true)
        let oldHeat=PressureWindow(rows,through:end-7,memory:false)
        let compare=historyOK && !testing && fresh != nil && trend.comparison?.minute==TrailMinute.key(now)-1
        var focus:Risk?
        if review == .warning || review == .newMediaErrors {focus = .smart}
        else if fresh?.pressure == .critical {focus = .memory}
        else if (fresh?.heat ?? 0)>=2 {focus = .thermal}
        else if fresh != nil && !monitor.fanWarnings.isEmpty {focus = .fan}
        else if fresh?.pressure == .warning {focus = .memory}
        else if compare && trend.streak>=5 {focus = .warmer}
        else if fresh != nil && monitor.notices.contains(where:{!$0.memory}) {focus = .backgroundCPU}
        priority=focus != nil
        if let focus {
            if focus == .smart,let h=disk.history {heading=review.title;action=review.guidance(h)}
            else {heading=focus.title;action=focus.advice}
        } else if fresh==nil {
            heading=tr("等待读数更新","Waiting for fresh readings")
            action=tr("当前采样已过期或缺失。等待读数恢复后刷新报告。","Current readings are missing or stale. Refresh when sampling resumes.")
        } else if testing {
            heading=tr("验机进行中","Hardware test in progress")
            action=tr("本次负载不计入日常比较。请在验机结束后复查。","Test load is excluded from daily comparisons. Refresh after testing.")
        } else if ram.adequate && (ram.fraction ?? 0)>=0.2 {
            heading=tr("近期内存压力频繁","Frequent memory pressure")
            action=tr("在下次卡顿时查看内存排名，先关闭不用的标签页，再对照压力变化。","Check memory rankings at the next slowdown. Close unused tabs and recheck pressure.")
        } else if hot.adequate && (hot.fraction ?? 0)>=0.2 {
            heading=tr("近期热压力频繁","Frequent thermal pressure")
            action=tr("查看 24 小时温度峰值对应的任务，优先错开高负载任务再复查。","Review the tasks at temperature peaks and stagger heavy jobs before checking again.")
        } else if fresh?.pressure==nil || (fresh?.peak ?? -1)<=0 {
            heading=tr("部分指标缺失","Some metrics unavailable")
            action=tr("先在散热页核对传感器读数，暂不判断总体状态。","Check sensor readings in Cooling before assessing overall health.")
        } else {
            heading=tr("当前未见明显压力","No clear pressure signal now")
            action=tr("保持当前使用方式。如有卡顿，先查看对应时段的温度峰值和应用排名。","No immediate change needed. If performance drops, check peaks and app rankings at that time.")
        }
        var parts=[Section]()
        let check:String
        if compare,let change=trend.recentChange {
            let verb=change<0 ? tr("降低了 ","fell by "):tr("升高了 ","rose by ")
            check=abs(change)<0.05 ? tr("同档负载下，前后两个 5 分钟的均温基本一致。","Mean temperature held steady across two comparable 5-minute windows.") :
                tr("同档负载下，近 5 分钟均温比前 5 分钟","At similar load, the 5-min mean ")+verb+fmt(abs(change),"°C")
        } else {
            check=tr("一次只调一项。调整前后各观察 5 分钟，保持供电与负载档位相同，再刷新报告。","Change one thing. Keep power and load comparable for 5 minutes before and after, then refresh.")
        }
        parts.append(Section(tr("调整后复查","Recheck after a change"),check,"arrow.left.arrow.right"))
        func pressureLine(_ recent:PressureWindow,_ old:PressureWindow)->String {
            var result=tr("近 7 天  ","Last 7 days  ")+recent.text
            if recent.adequate,old.adequate,let a=recent.fraction,let b=old.fraction {
                result+="\n"+tr("前 7 天  ","Prior 7 days  ")+old.text+tr("  ·  变化 ","  ·  Change ")+String(format:"%+.1f",100*(a-b))+tr(" 个百分点"," pp")
            } else {result+="\n"+tr("两期各满 3 天、60 分钟再比较。","Need 3 days and 60 min in each period.")}
            return result
        }
        if historyOK {
            parts.append(Section(tr("内存压力分钟占比","Memory pressure minutes"),pressureLine(ram,oldRAM),"memorychip"))
            parts.append(Section(tr("热压力分钟占比","Thermal pressure minutes"),pressureLine(hot,oldHeat),"thermometer.medium"))
        }
        var devices=review.title
        if let h=disk.history,review != .unavailable {devices+="\n"+review.guidance(h)}
        if fresh != nil && !monitor.fanWarnings.isEmpty {devices+="\n"+Risk.fan.title+" · "+Risk.fan.advice}
        else if let fans=fresh?.fans,!fans.isEmpty {
            devices+="\n"+tr("风扇实测 ","Fans ")+fans.map{rpm($0.actual)}.joined(separator:" / ")+" RPM"
        } else {devices+="\n"+tr("没有可用的风扇转速读数。","No fan readings available.")}
        parts.append(Section(tr("SSD 与风扇","SSD & fans"),devices,"internaldrive"))
        sections=parts
    }
    var text:String {
        let banner=demo ? tr("模拟数据 · ","Simulated · "):""
        let metrics=tr("芯片最高 ","Chip peak ")+temperature+tr("  ·  内存压力 ","  ·  Memory pressure ")+pressure+tr("  ·  热状态 ","  ·  Thermal state ")+heat
        let header=[banner+title,timestamp,heading,action,metrics].joined(separator:"\n")
        return ([header]+sections.map{$0.name+"\n"+$0.detail}+[note]).joined(separator:"\n\n")+"\n"
    }
    func save(to base:URL)throws->URL {
        let folder=base.appendingPathComponent("本机健康报告",isDirectory:true)
        try Storage.create(folder)
        let attrs=try folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard attrs.isDirectory==true,attrs.isSymbolicLink != true else {throw CocoaError(.fileWriteNoPermission)}
        let prefix=demo ? "模拟本机健康报告":"脉温健康报告-"+String(timestamp.prefix(10))+"-"+String(UUID().uuidString.prefix(8))
        let file=folder.appendingPathComponent(prefix+".txt")
        let bytes=Data(text.utf8)
        try bytes.write(to:file,options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        return file
    }
}

struct HealthReportView:View {
    let report:HealthReport
    let refresh,close:()->Void
    @State private var saved:URL?
    @State private var failed=false
    private func metric(_ label:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size:16,weight:.semibold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(9)
            .background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(report.title,systemImage:"waveform.path.ecg").font(.title3.bold())
                Spacer()
                Button(tr("刷新","Refresh")){saved=nil;failed=false;refresh()}
                Button(tr("返回","Back"),action:close)
            }
            HStack {
                Text(report.timestamp)
                Spacer()
                Label(report.demo ? tr("模拟数据","Simulated"):tr("仅本机","On device"),systemImage:"lock.fill")
                    .foregroundStyle(Color.teal)
            }.font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:7) {
                    VStack(alignment:.leading,spacing:6){
                        Label(report.heading,systemImage:report.priority ? "exclamationmark.triangle.fill":"stethoscope")
                            .font(.headline).foregroundStyle(report.priority ? Color.orange:Color.teal)
                        Text(report.action).fixedSize(horizontal:false,vertical:true)
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background((report.priority ? Color.orange:Color.teal).opacity(0.1),in:RoundedRectangle(cornerRadius:12))
                    HStack(spacing:7) {
                        metric(tr("芯片最高","Chip peak"),report.temperature)
                        metric(tr("内存压力","Memory pressure"),report.pressure)
                        metric(tr("热状态","Thermal state"),report.heat)
                    }
                    ForEach(report.sections.indices,id:\.self){ i in
                        let part=report.sections[i]
                        HStack(alignment:.top,spacing:9){
                            Image(systemName:part.icon).foregroundStyle(.teal).frame(width:22)
                            VStack(alignment:.leading,spacing:4) {
                                Text(part.name).fontWeight(.semibold)
                                Text(part.detail).font(.callout).fixedSize(horizontal:false,vertical:true)
                            }
                        }
                        Divider()
                    }
                    Text(report.note).foregroundStyle(.secondary).font(.caption)
                }.padding(.trailing,8).padding(.vertical,2)
            }
            HStack {
                Text(tr("不含应用名、路径和设备标识","No app names, paths or device IDs")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let saved {
                    Button(tr("在访达中显示","Show in Finder")){NSWorkspace.shared.activateFileViewerSelecting([saved])}
                } else {
                    if failed {Text(tr("保存失败","Save failed")).foregroundStyle(.orange)}
                    Button(tr("保存到本机","Save locally")){
                        do {saved=try report.save(to:Storage.base);failed=false} catch {failed=true}
                    }.buttonStyle(.borderedProminent).tint(.teal).disabled(report.demo)
                }
            }
        }.padding(16).frame(width:478).monospacedDigit()
    }
}
