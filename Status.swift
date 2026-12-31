import AppKit

enum BatteryHealth:Equatable {
    case unknown, normal, service
    static func parse(_ data:Data)->Self {
        guard let root=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let rows=root["SPPowerDataType"] as? [[String:Any]] else {return .unknown}
        for row in rows {
            guard let info=row["sppower_battery_health_info"] as? [String:Any],
                  let state=info["sppower_battery_health"] as? String else {continue}
            switch state.lowercased() {
            case "good","normal","正常":return .normal
            case "poor","service recommended","service battery","replace now","replace soon","建议维修":return .service
            default:break
            }
        }
        return .unknown
    }
    // Keep only the condition, never a power report, identifier or serial number.
    static func read()->Self {
        let task=Process(),pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/sbin/system_profiler")
        task.arguments=["SPPowerDataType","-json","-timeout","5"]
        task.standardOutput=pipe;task.standardError=FileHandle.nullDevice
        do {try task.run()} catch {return .unknown}
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus==0 ? parse(data):.unknown
    }
}

struct QuickSummary {
    enum State {case pending,partial,good,attention}
    var state=State.pending
    var title=tr("正在检查","Checking")
    var advice=tr("等待读数，暂时无法判断。","Waiting for fresh readings.")
    let rows:[String]
    init(_ m:Monitor,battery:BatteryHealth,now:Date=Date()){
        let p=m.sample?.point.fresh(at:now)
        let unknown=tr("暂无读数","Unavailable")
        let thermal=p?.heat
        let fan = !m.fanWarnings.isEmpty && p != nil
        let hot=(thermal ?? 0)>=2
        let fair=thermal==1
        let heat=fan ? tr("风扇转速偏低","Fan lag"):hot ? tr("热压力高","High thermal pressure"):fair ? tr("热压力略高","Elevated"):thermal==0 ? tr("热压力正常","Normal"):unknown
        let memory=p?.pressure.map{tr($0.title,$0 == .normal ? "Normal":$0 == .critical ? "Critical":"Elevated")} ?? unknown
        let health=battery == .normal ? tr("正常","Normal"):battery == .service ? tr("建议检修","Service recommended"):unknown
        var power=unknown
        if let p,p.plugged>=0 {
            if p.plugged==0 {power=tr("电池供电","On battery")}
            else if p.charging==1 {power=tr("正在充电","Charging")}
            else if p.charging==0 {power=(p.batteryPercent ?? -1)>=100 ? tr("已充满","Fully charged"):tr("已接电，未充电","Plugged in, not charging")}
            else {power=tr("已接电，充电状态未知","Plugged in, status unknown")}
            if let percent=p.batteryPercent {power+=" · "+fmt(percent,"%",digits:0)}
        }
        let disk=m.ssd.status
        let fresh=disk.history.map{(0...150).contains(now.timeIntervalSince($0.latest.at))} ?? false
        let storage:String
        var diskRisk=false,verified=false,shutdownLogged=false
        switch fresh ? disk.review:.unavailable {
        case .warning,.newMediaErrors:storage=tr("有警告，建议备份","Warning · Back up");diskRisk=true
        case .priorMediaErrors:storage=tr("曾有介质错误","Past media errors");diskRisk=true
        case .newShutdown:storage=tr("有新增异常关机记录","New unsafe shutdown");shutdownLogged=true
        case .baseline,.noSignal:storage=tr("未见 SMART 警告","No SMART warning");verified=true
        default:storage=unknown
        }
        rows=[heat,memory,health,power,storage]
        state = .attention
        if hot || fan {
            title=fan ? tr("风扇转速偏低","Fan running slowly"):tr("电脑偏热","Thermal pressure is high")
            advice=tr("先暂停重任务，检查通风。","Pause heavy work and check ventilation.")
        } else if diskRisk {
            title=tr("请检查 SSD","Check your SSD");advice=Risk.smart.advice
        } else if battery == .service {
            title=tr("电池建议检修","Check your battery");advice=Risk.battery.advice
        } else if let pressure=p?.pressure,pressure != .normal {
            title=tr("内存压力偏高","Memory pressure is high");advice=pressure.advice
        } else if let p {
            if fair {
                title=tr("留意散热","Watch for heat")
                advice=tr("热压力略高，留意是否回落。","Thermal pressure is slightly elevated.")
            } else if shutdownLogged {
                state = .partial
                title=tr("留意异常关机记录","Review unsafe shutdown")
                advice=tr("可在详细数据的 SSD 页查看。","See SSD in Details.")
            } else {
                let complete=verified && thermal==0 && p.peak>0 && p.pressure != nil && battery == .normal && p.batteryPercent != nil && (p.plugged==0 || (p.plugged==1 && p.charging>=0))
                state=complete ? .good:.partial
                title=complete ? tr("目前正常","All clear"):tr("已检查项未见异常","No issues in available checks")
                advice = !fresh || !verified ? tr("请查看下方各项状态，SSD 信息有限。","SSD information is limited. See below."):
                    !complete ? tr("部分数据缺失，暂不能全面判断。","Some readings are missing."):
                    p.plugged==1 && p.charging==0 && (p.batteryPercent ?? 100)<100 ? tr("接电未充可能与优化充电或负载有关。","Charging may pause due to settings or load."):tr("暂时无需处理。","No action needed.")
            }
        } else {state = .pending}
    }

}

extension Point {
    func fresh(at date:Date)->Point? {(0..<16).contains(date.timeIntervalSince(at)) ? self:nil}
}

@MainActor final class QuickView:NSView {
    override var isFlipped:Bool {true}
    static let dimensions=NSSize(width:398,height:414)
    private let monitor:Monitor
    private let heading=NSTextField(labelWithString:""),sub=NSTextField(labelWithString:"")
    private var values=[NSTextField]()
    private let overallUsage=NSTextField(labelWithString:""),usageCoverage=NSTextField(labelWithString:"")
    private let historyLabel=NSTextField(labelWithString:"")
    var onDetails:((Bool)->Void)?
    required init?(coder:NSCoder){fatalError()}
    init(_ m:Monitor,health:BatteryHealth){
        monitor=m
        super.init(frame:NSRect(origin:.zero,size:Self.dimensions))
        func label(_ field:NSTextField,_ x:Int,_ y:Int,_ width:Int,_ height:Int,_ size:CGFloat,_ bold:Bool=false) {
            field.frame=NSRect(x:x,y:y,width:width,height:height)
            field.font=NSFont.systemFont(ofSize:size,weight:bold ? .semibold:.regular)
            field.textColor=bold ? .labelColor:.secondaryLabelColor
            addSubview(field)
        }
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
        let brand=tr("脉温   /   本机监测","HeatTrail   /   Monitor")
        label(NSTextField(labelWithString:version.map{brand+" · "+$0} ?? brand),22,18,231,20,13,true)
        label(heading,21,49,358,34,23,true)
        label(sub,22,85,358,23,14)
        for (i,name) in [tr("散热","Thermal"),tr("内存压力","Memory"),tr("电池健康","Battery"),tr("供电与充电","Power"),"SSD"].enumerated(){
            label(NSTextField(labelWithString:name),22,121+29*i,110,21,14)
            let field=NSTextField(labelWithString:"")
            field.alignment = .right
            label(field,131,121+29*i,245,21,14,true);values.append(field)
        }
        func button(_ title:String,_ x:Int,_ y:Int,_ width:Int,_ action:Selector) {
            let b=NSButton(title:title,target:self,action:action)
            b.frame=NSRect(x:x,y:y,width:width,height:32);addSubview(b)
        }
        button(tr("详细数据 ›","Details ›"),262,10,122,#selector(openDetail))
        label(NSTextField(labelWithString:tr("整机实时负载","Live system load")),22,275,220,21,13,true)
        button(tr("优化与对比 ›","Optimize ›"),257,267,127,#selector(openPerformance))
        label(overallUsage,22,304,354,24,16,true)
        label(usageCoverage,22,332,354,20,12)
        label(historyLabel,22,374,354,22,13,true)
        render(health)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect:bounds,xRadius:16,yRadius:16).fill()
        NSColor.separatorColor.setFill()
        NSRect(x:22,y:111,width:354,height:1).fill()
        NSRect(x:22,y:362,width:354,height:1).fill()
        NSRect(x:22,y:262,width:354,height:1).fill()
    }
    @objc private func openDetail(){onDetails?(false)}
    @objc private func openPerformance(){onDetails?(true)}
    func render(_ battery:BatteryHealth,now:Date=Date()){
        let report=QuickSummary(monitor,battery:battery,now:now)
        heading.stringValue=report.title
        heading.textColor=report.state == .good ? .systemGreen:report.state == .attention ? .systemOrange:.labelColor
        sub.stringValue=report.advice
        for (field,value) in zip(values,report.rows){field.stringValue=value}
        let utilization=PerformanceReading(monitor.trail,now:now)
        let live=LiveLoad(monitor.sample?.point,now:now)
        overallUsage.stringValue=live.title
        usageCoverage.stringValue=tr("取最新 CPU 与 GPU 读数中较高的一项","Higher of the latest CPU and GPU readings")
        let peak=utilization.peak.map{String($0)+"%"} ?? "—"
        let p90=utilization.basis == .paired ? utilization.overall.map{String($0.used)+"%"} ?? "—":"—"
        historyLabel.stringValue=tr("近 60 分钟    峰值 ","Last hour    Peak ")+peak+tr("    ·    较高负载 ","    ·    High ")+p90+" (P90)"
    }
}
