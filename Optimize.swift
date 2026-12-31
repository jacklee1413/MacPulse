import SwiftUI

struct LiveLoad {
    let cpu,gpu:Int?
    init(_ point:Point?,now:Date=Date()){
        let p=point?.fresh(at:now)
        func read(_ v:Double?)->Int? {guard let v,(0...100).contains(v) else{return nil};return Int(v.rounded())}
        cpu=read(p?.cpu);gpu=read(p?.gpu)
    }
    var value:Int? {guard let cpu,let gpu else{return nil};return max(cpu,gpu)}
    var title:String {
        if let value {return tr("负载 \(value)%  ·  余量 \(100-value)%","Load \(value)%  ·  \(100-value)% spare")}
        if let cpu{return tr("仅 CPU \(cpu)% · GPU 缺测","CPU only \(cpu)% · GPU unavailable")}
        if let gpu{return tr("仅 GPU \(gpu)% · CPU 缺测","GPU only \(gpu)% · CPU unavailable")}
        return tr("等待读数更新","Waiting for fresh readings")
    }
}

// Equal-duration windows on a fixed five-second grid. Extra burst samples
// cannot overweight a spike. Reject lost coverage, sleep and clock changes.
struct LoadWindow:Codable {
    let end:Date
    let cpu,gpu,used,temperature:Double?
    let pressure:Int?
    let power:Int?
    static func read(_ points:[Point],end:Date,seconds:Int)->Self? {
        guard [60,300].contains(seconds) else{return nil}
        let start=end.addingTimeInterval(-Double(seconds))
        let rows=points.filter{$0.at>start && $0.at<=end}
        guard let first=rows.first,let last=rows.last,first.at.timeIntervalSince(start)<=7,
              end.timeIntervalSince(last.at)<=7,rows.count>=seconds/5-1,
              zip(rows,rows.dropFirst()).allSatisfy({(0.001...8).contains($1.at.timeIntervalSince($0.at))}) else{return nil}
        var chosen=[Point]()
        var index=0
        for tick in stride(from:5.0,through:Double(seconds),by:5) {
            let target=start.addingTimeInterval(tick)
            while index+1<rows.count && abs(rows[index+1].at.timeIntervalSince(target))<abs(rows[index].at.timeIntervalSince(target)) {index+=1}
            chosen.append(rows[index])
        }
        func mean(_ key:KeyPath<Point,Double>,_ range:ClosedRange<Double>)->Double? {
            let values=chosen.map{$0[keyPath:key]}
            guard values.allSatisfy({range.contains($0)}) else{return nil}
            return values.reduce(0,+)/Double(values.count)
        }
        let pressure=rows.compactMap{$0.pressure}.map{Int($0.rawValue)}
        let power=rows.allSatisfy{$0.plugged==first.plugged} && (0...1).contains(first.plugged) ? first.plugged:nil
        return Self(end:end,cpu:mean(\.cpu,0...100),gpu:mean(\.gpu,0...100),
                    used:mean(\.used,0...Point.memoryGB),temperature:mean(\.peak,5...125),
                    pressure:pressure.count==rows.count ? pressure.max():nil,power:power)
    }
}

struct Comparison:Codable {
    var seconds=60
    var before,after:LoadWindow?
    var started:Date?
    var interrupted=false
    var lastTest:Date?
    var running:Bool {started != nil}
    mutating func reset(){
        before=nil;after=nil;started=nil;interrupted=false
    }
    mutating func handle(_ action:String,history:[Point],now:Date,testing:Bool) {
        if action=="reset" {reset();return}
        guard !running else{return}
        guard !testing,let last=history.last,last.fresh(at:now) != nil else {interrupted=true;return}
        if action=="start",before != nil,after==nil {
            started=now;interrupted=false
        } else if ["base60","base300"].contains(action),before==nil {
            seconds=action=="base60" ? 60:300
            guard lastTest.map({last.at.timeIntervalSince($0)>Double(seconds)}) ?? true else {interrupted=true;return}
            before=LoadWindow.read(history,end:last.at,seconds:seconds)
            interrupted=before==nil
        }
    }
    mutating func update(_ history:[Point],testing:Bool){
        guard let p=history.last else{return}
        if testing {lastTest=p.at}
        guard let started else{return}
        let elapsed=p.at.timeIntervalSince(started)
        if testing || elapsed < 0 || elapsed>Double(seconds)+8 ||
            (history.count<2 && elapsed>8) {
            self.started=nil;interrupted=true;return
        }
        guard elapsed>=Double(seconds) else{return}
        after=LoadWindow.read(history,end:started.addingTimeInterval(Double(seconds)),seconds:seconds)
        self.started=nil;interrupted=after==nil
    }
}

struct Tuning {
    let title,detail:String
    init(_ m:Monitor,now:Date=Date()) {
        guard let p=m.sample?.point.fresh(at:now) else {
            title=tr("等待最新采样","Waiting for readings");detail=tr("数据过期，暂不判断。","The last reading is stale.");return
        }
        let window=LoadWindow.read(m.history,end:p.at,seconds:60)
        if m.inspectionActive(){
            title=tr("验机中","Test running");detail=tr("结束测试后再比较日常负载。","Compare normal usage after the test.")
        } else if p.heat>=2 || !m.fanWarnings.isEmpty {
            title=tr("优先检查散热","Check cooling")
            detail = !m.fanWarnings.isEmpty ? Risk.fan.advice:Risk.thermal.advice
        } else if p.pressure == .critical || p.pressure == .warning {
            title=tr("内存压力升高","Elevated memory pressure")
            detail=Risk.memory.advice+tr("稍后复查压力是否回落。"," Recheck pressure in a minute.")
        } else if let c=window?.cpu,c>=75 {
            title=tr("近 1 分钟 CPU 均值 ","1-min CPU mean ")+fmt(c,"%",digits:0)
            detail=tr("按 CPU 排名检查正在计算的任务，错开不着急的导出或编译。","Check CPU rankings. Stagger nonurgent exports or builds.")
        } else if let g=window?.gpu,g>=75 {
            title=tr("近 1 分钟 GPU 均值 ","1-min GPU mean ")+fmt(g,"%",digits:0)
            detail=tr("暂停一个不用的视频或动画再对比。CPU 排名无法确定 GPU 占用来源。","Pause an unused video or animation and compare. CPU rankings cannot attribute GPU load.")
        } else if let n=m.notices.first(where:{!$0.memory}) {
            title=tr("持续后台活动","Sustained background activity")
            detail=String(Item(id:n.appID).name.prefix(40))+tr(" 持续占用 CPU。请核对任务用途，勿强退系统服务。"," is using CPU. Check the task, leave system services running.")
        } else if window?.gpu==nil || window?.cpu==nil || p.pressure==nil {
            title=tr("暂不判断持续负载","More data needed")
            detail=tr("等待连续 1 分钟的 CPU、GPU 和有效内存压力读数。","Wait for a minute of CPU and GPU data and a memory pressure reading.")
        } else {
            title=tr("近期未见持续高负载","No sustained high load detected")
            detail=tr("内存压力正常，无需清理。若有卡顿，点「记录卡顿」保存当时的读数。","Normal memory pressure. No cleanup needed. Mark any slowdown to log the readings.")
        }
    }
}

struct ComparisonView:View {
    let monitor:Monitor
    @State private var duration=60
    private var state:Comparison {monitor.comparison}
    @ViewBuilder private func line(_ name:String,_ x:Double?,_ y:Double?,_ unit:String) -> some View {
        GridRow {
            Text(name).gridColumnAlignment(.leading)
            Text(x.map{fmt($0,unit)} ?? "—")
            Text(y.map{fmt($0,unit)} ?? "—")
            if let x,let y {
                let d=y-x
                Text(String(format:"%+.1f",abs(d)<0.05 ? 0:d)+(unit=="%" ? tr(" 点"," pp"):unit))
            } else { Text("—") }
        }
    }
    private func pressure(_ raw:Int?)->String {
        raw.flatMap{MemoryPressure(rawValue:UInt32($0))}.map{ui($0.title)} ?? "—"
    }
    var body:some View {
        let s=state
        VStack(alignment:.leading,spacing:9){
            HStack {
                Text(tr("优化前后对比","Before and after")).font(.headline)
                Spacer()
                if s.before != nil || s.interrupted {
                    Button(tr("重置","Reset")){monitor.compare("reset")}.controlSize(.small)
                }
            }
            if let a=s.before {
                let b=s.after
                Text(tr("每段 \(s.seconds/60) 分钟均值 · 调整前截至 ","\(s.seconds/60)-min means · Before ends ")+clockText(a.end)+(b.map{tr(" · 复测截至 "," · After ends ")+clockText($0.end)} ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
                Grid(alignment:.trailing,horizontalSpacing:15,verticalSpacing:6){
                    GridRow { Text(tr("指标","Metric"));Text(tr("调整前","Before"));Text(tr("复测","After"));Text(tr("变化","Change")) }.foregroundStyle(.secondary)
                    line("CPU",a.cpu,b?.cpu,"%")
                    line("GPU",a.gpu,b?.gpu,"%")
                    line(tr("内存","RAM"),a.used,b?.used," GiB")
                    line(tr("芯片温度","Chip"),a.temperature,b?.temperature,"°C")
                    GridRow {Text(tr("最高压力","RAM pressure"));Text(pressure(a.pressure));Text(pressure(b?.pressure));Text("—")}
                }.font(.callout).monospacedDigit()
                if let b {
                    if a.power==nil || b.power==nil || a.power != b.power {
                        Text(tr("供电不同或未知，结果仅供参考。","Power changed or unknown. Compare with caution.")).foregroundStyle(.orange)
                    }
                    Text(tr("变化 = 复测减调整前。CPU、GPU 用百分点。负载下降不等于任务提速，请对照相同任务的完成时间。","After minus before. CPU/GPU changes are in percentage points. Compare task duration to assess speed.")).font(.caption)
                } else if let start=s.started {
                    let progress=min(Double(s.seconds),max(0,(monitor.sample?.point.at ?? start).timeIntervalSince(start)))
                    ProgressView(value:progress,total:Double(s.seconds)).tint(.teal)
                    Text(tr("复测中 · 还需约 \(Int(ceil(Double(s.seconds)-progress))) 秒，可收起面板。","Measuring · about \(Int(ceil(Double(s.seconds)-progress))) s left. You can dismiss the panel."))
                } else {
                    Text(tr("只调整一项，保持供电和任务相近，再开始复测。","Change one thing, keep the workload and power similar, then measure again."))
                    Button(tr("开始复测","Start follow-up")){monitor.compare("start")}.buttonStyle(.borderedProminent)
                }
            } else {
                Text(tr("先保存最近一段读数，再调整一项。关闭面板后仍可复测，退出脉温后清除。","Capture the preceding interval, then make one change. Results last until the app quits."))
                HStack {
                    Picker("",selection:$duration){
                        Text(tr("1 分钟","1 min")).tag(60)
                        Text(tr("5 分钟","5 min")).tag(300)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:152)
                    Spacer()
                    Button(tr("记录调整前","Capture baseline")){monitor.compare("base"+String(duration))}.buttonStyle(.borderedProminent)
                }
            }
            if s.interrupted {
                Text(tr("采样不足或中断。请避开验机和休眠，等读数连续后重试。","Insufficient continuous data. Retry outside testing and sleep.")).foregroundStyle(.orange)
            }
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
}
