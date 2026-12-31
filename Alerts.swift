import AppKit
import SwiftUI

// Detection, advice and presentation all stay on this Mac.
enum Risk: String, Codable, CaseIterable {
    case memory, thermal, fan, smart, media, backgroundCPU, warmer, battery
    var title:String {
        switch self {
        case .battery:return tr("电池建议检修","Battery service recommended")
        case .warmer:return tr("相近负载下持续偏热","Persistently warmer at similar load")
        case .memory:return tr("系统内存压力升高","Memory pressure")
        case .thermal:return tr("系统热压力升高","Thermal pressure")
        case .fan:return tr("风扇持续低于目标转速","Fan below target speed")
        case .smart:return tr("SSD 发出 SMART 警告","SSD SMART warning")
        case .media:return tr("SSD 介质错误增加","SSD media errors increased")
        case .backgroundCPU:return tr("后台 CPU 持续高占用","High background CPU")
        }
    }
    var advice:String {
        switch self {
        case .warmer:return tr("检查通风，核对应用排名。调整一项后，在相近负载下复查 5 分钟。","Check airflow and app rankings. Make one change and compare after 5 minutes at similar load.")
        case .battery:return tr("在系统设置的电池健康中核对检修建议。","Review Battery Health in System Settings.")
        case .memory:return tr("先保存工作，关闭暂时不用的标签页或应用。","Save your work and close unused tabs or apps.")
        case .thermal:return tr("暂停高负载任务，检查通风情况。","Pause heavy tasks and check airflow.")
        case .fan:return tr("降低负载，在散热页对照实际和目标转速。","Reduce load and check fan speeds in Thermal.")
        case .smart,.media:return tr("先备份重要文件，再到 SSD 页检查详情。","Back up important files and review the SSD panel.")
        case .backgroundCPU:return tr("到应用页看 CPU 排名，确认后台任务是否还需要。","Check CPU rankings in Apps before stopping any work.")
        }
    }
}
struct Signal:Codable {
    let risk:Risk
    let critical:Bool
    let value:String
    init(_ risk:Risk,_ critical:Bool,_ value:String){
        self.risk=risk;self.critical=critical;self.value=value
    }
}

struct AlertRules {
    private var previous:Date?
    private var firstWarning:Date?
    private var active=[Risk:Bool]()
    private var lastSent=[Risk:Date]()
    private var drive:String?
    private var priorErrors:UInt64?
    private var warning:UInt32=0

    // A critical escalation always wins, including during a warning cooldown.
    mutating func sample(_ p:Point, fans:[String], cpuBusy:Bool) -> [Signal] {
        let now=p.at
        if let last=previous, !(0...15).contains(now.timeIntervalSince(last)) {
            firstWarning=nil;active.removeAll()
            if now<last {lastSent.removeAll()}
        }
        previous=now
        var conditions=[Signal]()
        if p.pressure == .critical || p.pressure == .warning {
            if firstWarning==nil {firstWarning=now}
            let urgent=p.pressure == .critical
            if urgent || now.timeIntervalSince(firstWarning ?? now)>=15 {
                conditions.append(Signal(.memory,urgent,urgent ? tr("紧张","Critical"):tr("偏高","Elevated")))
            }
        } else {firstWarning=nil}
        if p.heat>=2 {
            let peak=p.peak.isFinite && (5...125).contains(p.peak) ? Int(p.peak.rounded()):nil
            conditions.append(Signal(.thermal,p.heat==3,peak.map{String($0)+"°C"} ?? ""))
        }
        if !fans.isEmpty {conditions.append(Signal(.fan,false,"≥ 30 s"))}
        if cpuBusy {conditions.append(Signal(.backgroundCPU,false,"≥ 30 s"))}
        var result=[Signal](), next=[Risk:Bool]()
        for signal in conditions {
            let k=signal.risk
            next[k]=signal.critical
            let escalation=active[k]==false && signal.critical
            let recent=lastSent[k].map{now.timeIntervalSince($0)<600} ?? false
            if escalation || (active[k]==nil && (signal.critical || !recent)) {
                result.append(signal);lastSent[k]=now
            }
        }
        active=next
        return result.sorted{$0.critical && !$1.critical}
    }
    mutating func disk(_ status:SSDStatus) -> [Signal] {
        guard status.fault==nil,let h=status.history else {return []}
        let d=h.latest
        if d.drive != drive {
            priorErrors=h.baseline.mediaErrors;warning=0;drive=d.drive
        }
        var out=[Signal]()
        if d.warning != 0 && d.warning != warning {out.append(Signal(.smart,true,"SMART"))}
        if let old=priorErrors,d.mediaErrors>old {out.append(Signal(.media,true,"+"+String(d.mediaErrors-old)))}
        priorErrors=d.mediaErrors;warning=d.warning
        return out
    }
}

struct AlertEntry:Identifiable,Codable {
    var id=UUID(), at=Date()
    let signals:[Signal]
    var heading:String {signals.map{$0.risk.title+($0.risk == .warmer ? " "+$0.value:"")}.joined(separator:" · ")}
    var summary:String {signals.map{ $0.risk.title+($0.value.isEmpty ? "":" · "+$0.value) }.joined(separator:"\n")}
}
final class AlertPanel:NSPanel {
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
    init() {
        super.init(contentRect:NSRect(x:0,y:0,width:362,height:108),
                   styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        level = .statusBar
        isReleasedWhenClosed=false
        backgroundColor = .clear
        isOpaque=false
        hasShadow=true
        ignoresMouseEvents=true
        hidesOnDeactivate=false
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
    }
}
struct AlertCard:View {
    let entry:AlertEntry
    var demo=false
    var body:some View {
        let urgent=entry.signals.contains{$0.critical}
        HStack(alignment:.top,spacing:12) {
            Image(systemName:urgent ? "exclamationmark.triangle.fill":"bell.fill")
                .font(.title2).foregroundStyle(urgent ? Color.red:Color.orange)
            VStack(alignment:.leading,spacing:4) {
                Text(demo ? tr("脉温 · 提醒预览","HeatTrail · Preview"):tr("脉温 · 设备提醒","HeatTrail · Device alert"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(entry.heading).font(.headline).lineLimit(2)
                Text(entry.signals.first?.risk.advice ?? "").lineLimit(2)
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }.padding(14).frame(width:362,alignment:.leading)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
    }
}

@MainActor final class AlertCenter:ObservableObject {
    static let shared=AlertCenter()
    @Published private(set) var entries=[AlertEntry]()
    @Published var enabled=true { didSet {if !enabled {hide();rules=AlertRules()} } }
    @Published var includeCPU=false
    var relay:((String)->Void)?
    func display(_ list:[AlertEntry]){entries=list}
    #if CHECK
    func insertDemo(_ entry:AlertEntry){entries=[entry]}
    #endif
    private var rules=AlertRules()
    private var toast:AlertPanel?
    private var dismissal:Task<Void,Never>?
    private var shown:AlertEntry?
    private func hide() {
        dismissal?.cancel();dismissal=nil
        toast?.orderOut(nil);toast?.contentView=nil;toast=nil;shown=nil
    }
    func preview(){
        guard shown==nil else {return}
        show(AlertEntry(signals:[Signal(.memory,false,"")]),demo:true)
    }
    private func show(_ entry:AlertEntry,demo:Bool=false){
        let mouse=NSEvent.mouseLocation
        guard let bounds=(NSScreen.screens.first{$0.frame.contains(mouse)} ?? NSScreen.main)?.visibleFrame else {return}
        var display=entry
        if let current=shown,current.id != entry.id {
            let extra=current.signals.filter{prior in !entry.signals.contains{$0.risk==prior.risk}}
            display=AlertEntry(signals:(entry.signals+extra).sorted{$0.critical && !$1.critical})
        }
        hide()
        if !demo {shown=display}
        let panel=AlertPanel()
        // A background warning should not initialize the detailed SwiftUI renderer.
        let size=NSSize(width:362,height:120)
        let view=NSVisualEffectView(frame:NSRect(origin:.zero,size:size))
        view.material = .popover;view.state = .active;view.wantsLayer=true
        view.layer?.cornerRadius=15;view.layer?.masksToBounds=true
        func label(_ text:String,_ y:CGFloat,_ height:CGFloat,_ font:NSFont,_ color:NSColor){
            let field=NSTextField(wrappingLabelWithString:text)
            field.frame=NSRect(x:15,y:y,width:332,height:height)
            field.font=font;field.textColor=color;field.maximumNumberOfLines=2
            field.lineBreakMode = .byTruncatingTail
            view.addSubview(field)
        }
        label(demo ? tr("脉温 · 提醒预览","HeatTrail · Preview"):tr("脉温 · 设备提醒","HeatTrail · Device alert"),
              88,18,.systemFont(ofSize:12,weight:.medium),.secondaryLabelColor)
        label(display.heading,50,36,.systemFont(ofSize:14,weight:.semibold),
              display.signals.contains{$0.critical} ? .systemRed:.labelColor)
        label(display.signals.first?.risk.advice ?? "",10,36,.systemFont(ofSize:13),.labelColor)
        panel.contentView=view
        panel.setFrame(NSRect(x:bounds.maxX-size.width-16,y:bounds.maxY-size.height-12,
                              width:size.width,height:size.height).integral,display:true)
        panel.orderFrontRegardless()
        toast=panel
        dismissal=Task { [weak self] in
            try? await Task.sleep(nanoseconds:9_000_000_000)
            if !Task.isCancelled {self?.hide()}
        }
    }
    func sample(_ p:Point, fans:[String], notices:[Notice]){
        guard enabled else {return}
        receive(rules.sample(p,fans:fans,cpuBusy:includeCPU && notices.contains{!$0.memory}))
    }
    func serviceBattery(){
        if enabled {receive([Signal(.battery,false,"")])}
    }
    func warmer(_ delta:Int){
        guard enabled else {return}
        receive([Signal(.warmer,false,"+"+String(delta)+"°C")])
    }
    func disk(_ state:SSDStatus){
        if enabled {receive(rules.disk(state))}
    }
    private func receive(_ signals:[Signal]){
        guard !signals.isEmpty else {return}
        let entry=AlertEntry(signals:signals)
        entries.insert(entry,at:0)
        if entries.count>12 {entries.removeLast()}
        show(entry)
    }
}

struct AlertSettings:View {
    @ObservedObject var center:AlertCenter
    let close:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Label(tr("监测提醒","Monitoring alerts"),systemImage:"bell.badge").font(.title3.bold())
                Spacer()
                Button(tr("返回","Back"),action:close)
            }
            HStack {
                Toggle(tr("屏幕提醒","Screen alerts"),isOn:Binding(get:{center.enabled},set:{center.enabled=$0;center.relay?($0 ? "enable":"disable")})).toggleStyle(.switch)
                Spacer()
                Button(tr("预览提醒","Preview alert")){center.preview()}.disabled(!center.enabled)
            }
            Text(tr("系统热压力较高、内存紧张或 SSD 警告会立即提醒。内存偏高持续 15 秒、风扇转速偏低持续 30 秒也会提醒。",
                    "Alerts for serious heat, critical memory pressure or SSD issues. Elevated memory pressure needs 15 s, low fan speed 30 s."))
                .foregroundStyle(.secondary).font(.callout)
            Toggle(tr("也提醒后台应用持续占用 CPU（单核 50% 达 30 秒）","Include background CPU (50% of one core for 30 s)"),isOn:Binding(get:{center.includeCPU},set:{center.includeCPU=$0;center.relay?($0 ? "cpuOn":"cpuOff")}))
                .disabled(!center.enabled)
            Divider()
            Label(tr("仅在这台 Mac 上记录","Records stay on this Mac"),systemImage:"lock.shield")
                .fontWeight(.semibold)
            Text(tr("查看「趋势」中的健康报告，了解异常依据和复查方法。提醒设置仅在本次运行生效。",
                    "Open the health report in Trends to review the evidence and next steps. Alert settings last for this session."))
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text(tr("本次运行 · 最近 12 条","This session · Last 12 alerts")).bold()
            if center.entries.isEmpty {
                Label(tr("还没有提醒","No alerts yet"),systemImage:"checkmark.circle").foregroundStyle(.secondary)
            } else {
                ForEach(center.entries){entry in
                    VStack(alignment:.leading,spacing:5){
                        HStack(alignment:.top) {
                            Text(entry.summary).fontWeight(.semibold)
                            Spacer()
                            Text(clockText(entry.at)).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(entry.signals,id:\.risk){s in Text(s.risk.advice).font(.callout)}
                    }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                        .background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                }
            }
        }
        .fixedSize(horizontal:false,vertical:true).padding(16)
    }
}
