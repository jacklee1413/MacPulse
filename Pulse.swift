import SwiftUI
import Charts
import AppKit

enum Pane: String,CaseIterable {
    case heat="散热", apps="应用", events="记录", day="24 小时", check="验机"
}

struct Stat:View {
    var title:String
    var value:String
    var tint:Color
    init(_ title:String,_ value:String,_ tint:Color){self.title=title;self.value=value;self.tint=tint}
    var body:some View{
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            Text(value).font(.system(size:20,weight:.semibold,design:.rounded))
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
        .background(tint.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
    }
}

struct ThermalPlot: View {
    let values:[Point]
    let minutes:Int
    let end:Date
    var body:some View {
        Chart {
            ForEach(values.filter{$0.median>0}){ p in
                LineMark(x:.value(tr("时间","Time"),p.at),y:.value(tr("中位 °C","Median °C"),p.median),series:.value(tr("类型","Series"),tr("中位数","Median")))
                    .foregroundStyle(.teal).lineStyle(StrokeStyle(lineWidth:1.4,dash:[4,3]))
            }
            ForEach(values.filter{$0.peak>0}){ p in
                LineMark(x:.value(tr("时间","Time"),p.at),y:.value(tr("最高 °C","Peak °C"),p.peak),series:.value(tr("类型","Series"),tr("最高","Peak")))
                    .foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth:2))
            }
        }
        .chartXScale(domain:end.addingTimeInterval(Double(-minutes*60))...end,
                     range:.plotDimension(startPadding:20,endPadding:20))
        .chartYScale(domain:0...max(100,ceil((values.map(\.peak).max() ?? 0)/10)*10))
        .chartXAxis{
            AxisMarks(values:.automatic(desiredCount:5)) { value in
                AxisGridLine()
                if let time=value.as(Date.self) {
                    AxisValueLabel {Text(clockText(time,seconds:false)).fixedSize()}
                }
            }
        }
        .chartYAxis{
            AxisMarks(values:.automatic(desiredCount:4)) { _ in AxisGridLine();AxisValueLabel() }
        }
        .frame(height:88)
    }
}

struct ClockReadout:View {
    @ObservedObject var tracker:ClockTracker
    @State private var details=false
    private var r:ClockActivity {tracker.reading}
    private var isCPU:Bool {tracker.chip == .cpu}
    private var tint:Color {isCPU ? .teal:.blue}
    private var statusColor:Color {r.limited==nil ? .secondary : r.detected ? .orange:.teal}
    private var caption:String {
        let label=isCPU ? tr("限频信号","Limit"):tr("热降频","Throttle")
        guard r.interval>0 else {return label}
        let interval=fmt(r.interval,"",digits:0)
        return tr("近 \(interval) 秒"+label,label+" · "+interval+"s")
    }

    private func metric(_ name:String,_ value:String,_ color:Color)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(color)
        }.lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine)
    }
    private var explanation:some View {
        VStack(alignment:.leading,spacing:8) {
            Label(isCPU ? tr("CPU 频率与限频信号","CPU frequency and limit signals"):tr("GPU 频率与热降频","GPU frequency and thermal throttling"),systemImage:"waveform.path").font(.headline)
            if isCPU {
                Text(tr("按各核心在不同频率档位的活跃时间加权，排除休眠与空闲。这里显示区间均频。","Each core is weighted by its active time at each clock speed. Idle and sleep intervals are excluded."))
                Text(tr("仅在系统报告 CPU 限频信号时计时。轻载变频不计入。触发原因可能包括功耗限制，单凭信号无法确认过热或性能损失。","Only CPU limit signals count. Power limits can trigger them too. A signal alone cannot prove overheating or reduced performance."))
                Text(tr("多路信号可能重叠。≥ 表示至少触发了这么久。","Signals may overlap. ≥ marks the minimum confirmed duration."))
            } else {
                Text(tr("频率按 GPU 活跃期间各档位的停留时间加权。空闲时没有活跃频率，— 表示缺少有效读数。","GPU clocks are averaged over active time. Idle means no active work. A dash means no reading."))
                Text(tr("只有系统热管理计数增加才记为热降频。轻载降档不会计入。","The timer uses the GPU thermal counter. Lower clocks under light load do not count."))
            }
            if let n=r.limited {
                let span=fmt(r.interval,tr(" 秒"," s"))
                Text(tr("最近 "+span+"内"+(isCPU ? "触发 ":"限频 "),"Last "+span+" · ")+displayDuration(n,r.upper,detail:true))
                    .fontWeight(.medium)
            } else {
                Text(r.interval==0 ? tr("正在采集第一段数据。","Collecting the first interval."):tr("暂时无法读取限频计数。","Limit counter unavailable.")).foregroundStyle(.secondary)
            }
            if let g=r.recent {
                Text(tr("最近一次 · ","Last seen · ")+clockText(g.through,day:true))
                Text(tr("相邻 \(g.windows) 个采样区间合为一段，累计 ","\(g.windows) consecutive intervals · ")+displayDuration(g.seconds,g.upperSeconds,detail:true))
            }
            if r.totalUpper>r.total {
                Text(tr("本次启动累计 ","Session total ")+displayDuration(r.total,r.totalUpper,detail:true))
            }
            Text(tr("本次启动累计只计算脉温启动后的有效采样。最近一段可来自上次运行，详情见「记录」。","Session totals cover valid intervals since launch. The last event may be from a previous session. See Events for details."))
                .foregroundStyle(.secondary)
            if r.gaps {Text(tr("有采样缺口，缺失时间未计入。","Sampling gaps were excluded.")).foregroundStyle(.orange)}
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
            .frame(width:314,alignment:.leading).padding(14)
    }
    private func group(_ name:String,_ count:Int32?,_ freq:Double?)->some View {
        HStack(spacing:6){
            Text(ui(name)+((count ?? 0)>0 ? " × \(count ?? 0)":"")).foregroundStyle(.secondary)
            Text(ui(freq.map(ClockActivity.frequencyText) ?? "—")).fontWeight(.medium)
        }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
            .lineLimit(1).accessibilityElement(children:.combine)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            HStack(spacing:8) {
                metric(tracker.chip.rawValue+tr(" 活跃均频"," clock"),ui(r.frequency),tint)
                metric(caption,ui(r.status),statusColor)
                metric(r.detected ? tr("本段累计","This run"):tr("最近一段","Last run"),r.recent.map{displayDuration($0.seconds,$0.upperSeconds)} ?? "—",.primary)
                metric(tr("本次启动累计","Session total"),r.observed>0 ? displayDuration(r.total,r.totalUpper) : "—",.primary)
                Button {details=true} label:{
                    Image(systemName:r.gaps ? "info.circle.fill":"info.circle")
                        .foregroundStyle(r.gaps ? Color.orange:Color.secondary)
                }.buttonStyle(.plain).accessibilityLabel(tracker.chip.rawValue+tr(" 频率和限频计时说明"," frequency and limit timing"))
                    .popover(isPresented:$details){explanation}
            }
            if isCPU {
                HStack(spacing:8){
                    group("性能核",r.cpu?.performanceCores,r.cpu?.performanceMHz)
                    group("超级核",r.cpu?.superCores,r.cpu?.superMHz)
                }.padding(.trailing,22)
            }
        }.padding(.vertical,8).padding(.horizontal,10)
            .background(tint.opacity(0.065),in:RoundedRectangle(cornerRadius:10))
    }
}

struct ThermalPane:View {
    @ObservedObject var monitor:Monitor
    let p:Point
    @State private var minutes=5
    @State private var marked=false
    private var values:[Point]{monitor.last(Double(minutes*60))}
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:9){
                HStack(spacing:3){ Image(systemName:"minus").foregroundStyle(.orange);Text(tr("最高","Peak")) }
                HStack(spacing:3){ Image(systemName:"ellipsis").foregroundStyle(.teal);Text(tr("中位 ","Median ")+temp(p.median)) }
                Spacer()
                Text(tr("5 分钟均值 ","5m avg ")+temp(monitor.average)).foregroundStyle(.secondary)
                Picker(tr("范围","Range"),selection:$minutes){
                    Text(tr("5 分","5m")).tag(5);Text(tr("30 分","30m")).tag(30)
                }.labelsHidden().pickerStyle(.segmented).frame(width:105)
            }.font(.caption)
            .help(tr("橙线是每次最高测点，绿线是所有有效读数的中位数。5 分钟内的最高测点取均值。","Orange shows the hottest reading, green the median. The average uses the last five minutes of peak readings."))
            ThermalPlot(values:values,minutes:minutes,end:p.at)
            HStack(spacing:10){
                if p.cpuPeak != nil || p.gpuPeak != nil {
                    Text("CPU "+temp(p.cpuPeak ?? -1))
                    Text("GPU "+temp(p.gpuPeak ?? -1))
                } else {
                    Text(tr("芯片综合测点 · 无 CPU / GPU 分区读数","Chip sensors only · no CPU/GPU split")).foregroundStyle(.secondary)
                }
                Spacer()
                Text(p.gpuState.map{tr("GPU 档位 P\($0)","GPU state P\($0)")} ?? tr("GPU 档位 —","GPU state —")).fontWeight(.medium)
            }.font(.caption)
                .help(tr("显示采样区间内 GPU 活跃时间最长的档位。档位不等同于工作频率。未标明 CPU 或 GPU 的测点只计入整机统计。","The most active GPU performance state can span several clock speeds. Unlabelled sensors count only in the chip total."))
            HStack{
                Label(tr("风扇","Fans"),systemImage:"fan").font(.headline)
                Spacer()
                Text(tr("系统自动调速 · RPM","System controlled · RPM")).font(.caption).foregroundStyle(.secondary)
            }
            if p.fans.isEmpty {
                Text(p.fanCount==0 ? tr("这台 Mac 未配备风扇","No fans reported on this Mac") : tr("转速暂不可用，无法判断是否停转。","No fan reading. Fan motion is unknown."))
                    .foregroundStyle(.secondary).frame(height:62)
            } else {
                Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:8) {
                    ForEach(p.fans.indices,id:\.self) { i in
                        let f=p.fans[i]
                        GridRow{
                            Text(tr("风扇 \(i+1)","Fan \(i+1)")).fontWeight(.medium)
                            Text(ui(f.state)).foregroundStyle(f.actual>0 ? Color.teal : Color.secondary)
                            Spacer()
                            Text(tr("实际","Actual")).foregroundStyle(.secondary)
                            Text(rpm(f.actual)).fontWeight(.semibold).frame(minWidth:38,alignment:.trailing)
                            Text(tr("目标","Target")).foregroundStyle(.secondary)
                            Text(rpm(f.target)).frame(minWidth:38,alignment:.trailing)
                        }
                    }
                }.font(.system(size:13)).padding(10).frame(maxWidth:.infinity)
                    .background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:10))
            }
            if let w=monitor.fanWarnings.first {
                Label(eventText("转速",w),systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            }
            HStack {
                Text(tr("估算功耗","Est. power")).foregroundStyle(.secondary)
                Spacer()
                Text(tr("整机 ","Mac ")+wattsText(p.systemW))
                Spacer()
                Text("CPU "+wattsText(p.cpuW))
                Spacer()
                Text("GPU "+wattsText(p.gpuW))
            }.font(.callout)
                .help(tr("整机为系统电源遥测。CPU 和 GPU 由能耗计数推算，无法可靠读取时显示 —。不同来源不可直接相加。","System power comes from telemetry. CPU and GPU estimates use energy counters. The three values are not additive. A dash means data is unavailable."))
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:3){
                    Text(tr("\(p.count) 条测点读数 · \(p.battery)","\(p.count) readings · \(ui(p.battery))")).foregroundStyle(.secondary)
                    Text(marked ? tr("体感已标记，可在「记录」查看。","Saved. See Events.") : tr("芯片读数不代表键盘或底壳温度。","Chip readings do not measure the case.")).foregroundStyle(.secondary)
                }.font(.caption)
                Spacer()
                Menu {
                    ForEach(["键盘区","底壳中上部","掌托"],id:\.self){ part in
                        Menu(ui(part)){
                            ForEach(["不明显","偏暖","有点烫","烫得不适"],id:\.self){ feeling in
                                Button(ui(feeling)){
                                    monitor.mark(part+" · "+feeling);marked=true
                                    DispatchQueue.main.asyncAfter(deadline:.now()+4){marked=false}
                                }
                            }
                        }
                    }
                } label: {Label(tr("标记体感","Add note"),systemImage:"hand.point.up.left")}
                .fixedSize().help(tr("保存最近一次采样和你选择的位置、体感。","Save the latest readings, location and how it feels."))
            }
        }
    }
}

struct PressureBadge:View {
    let pressure:MemoryPressure?
    @State private var details=false
    private var tint:Color {
        switch pressure {
        case .normal:return .green
        case .warning:return .orange
        case .critical:return .red
        case nil:return .secondary
        }
    }
    var body:some View {
        Button {details=true} label:{
            HStack(spacing:4) {
                Image(systemName:"memorychip")
                Text(tr("内存压力 · ","Memory · ")+(pressure.map{ui($0.title)} ?? tr("未知","Unknown"))).foregroundStyle(.primary)
                Image(systemName:"info.circle").font(.caption)
            }.foregroundStyle(tint)
        }.buttonStyle(.plain).font(.callout).help(tr("查看内存压力和处理建议","View memory pressure and advice"))
            .popover(isPresented:$details){
                VStack(alignment:.leading,spacing:8) {
                    Text(tr("内存压力 · ","Memory pressure · ")+(pressure.map{ui($0.title)} ?? tr("未知","Unknown"))).font(.headline)
                    Text(pressure?.advice ?? tr("暂时无法读取系统压力。可在「活动监视器」的「内存」页核对。","Pressure unavailable. Check Memory in Activity Monitor."))
                    Text(tr("这里显示 macOS 报告的内存压力。即使已用内存很多，系统也可能仍有充足余量。","macOS measures pressure. High usage can coexist with plenty of available memory."))
                    Text(tr("应用的驻留内存包含共享页，多个进程可能重复计算。","Resident memory can double-count shared pages across processes.")).foregroundStyle(.secondary)
                }.frame(width:280,alignment:.leading).fixedSize(horizontal:false,vertical:true).padding(14)
            }
    }
}

struct AppsPane:View{
    @ObservedObject var monitor:Monitor
    let sample:Sample
    @Binding var sort:Int
    @Binding var background:Bool
    private let scale=CPUScale.system
    private var apps:[Item] {
        sample.apps.filter{!background || $0.id != monitor.front}
            .sorted{sort==0 ? $0.cpu>$1.cpu : $0.mb>$1.mb}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                Picker(tr("排序","Sort"),selection:$sort){
                    Text(tr("CPU 排名","CPU")).tag(0);Text(tr("内存排名","Memory")).tag(1)
                }.pickerStyle(.segmented).labelsHidden().frame(width:200)
                Spacer()
                Toggle(tr("仅看非前台","Background only"),isOn:$background).toggleStyle(.checkbox)
            }
            if sample.apps.isEmpty {Text(tr("无法读取应用列表。","No app readings available."))}
            else if let warning=monitor.notices.first(where:{$0.memory == (sort==1)}) {
                Text(tr("持续占用 · ","Sustained · ")+eventText(warning.memory ? "内存":"CPU",warning.title)).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(eventText(warning.memory ? "内存":"CPU",warning.title))
            } else {
                Text(sort==0 ? scale.explanation : (sample.point.pressure?.advice ?? tr("暂时无法读取系统内存压力。","Memory pressure unavailable.")))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing:6){
                Text(tr("应用或进程","App or process"));Spacer()
                Text(tr("单核 CPU","1 core")).frame(width:74,alignment:.trailing).help(tr("以一个核心为 100%，多线程可以超过 100%。","100% means one busy core. Multithreaded apps can exceed 100%."))
                Text(tr("占整机 CPU","Total CPU")).frame(width:78,alignment:.trailing).help(scale.explanation)
                Text(tr("驻留内存","Resident")).frame(width:80,alignment:.trailing).help(tr("进程当前驻留在物理内存中的容量，可能包含共享页。","Physical memory currently used. Shared pages may be included."))
            }.padding(.trailing,8).font(.caption).foregroundStyle(.secondary)
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(apps.prefix(80)){a in
                        HStack(spacing:6){
                            HStack(spacing:4) {
                                Text(ui(a.name)).truncationMode(.middle)
                                if a.count>1{Text("×\(a.count)").font(.caption).foregroundStyle(.secondary).fixedSize()}
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            Text(fmt(a.cpu,"%")).frame(width:74,alignment:.trailing)
                            Text(scale.shareText(a.cpu)).foregroundStyle(.teal).fontWeight(.semibold)
                                .frame(width:78,alignment:.trailing)
                            Text(size(a.mb)).frame(width:80,alignment:.trailing)
                        }.lineLimit(1).frame(height:28).help(a.id)
                            .accessibilityElement(children:.ignore)
                            .accessibilityLabel(tr("\(a.name)，\(a.count) 个进程，单核 CPU \(fmt(a.cpu,"%"))，约占整机 CPU \(scale.shareText(a.cpu))，驻留内存 \(size(a.mb))",
                                                    "\(a.name), \(a.count) processes, \(fmt(a.cpu,"%")) of one core, \(scale.shareText(a.cpu)) of total CPU, \(size(a.mb)) resident"))
                        Divider()
                    }
                }.padding(.trailing,8)
            }.frame(height:174)
            Text(sort==0
                 ? tr("多核工作时单核列可超过 100%。应用占比按核数折算，采样时段与顶部整机总用量不同。","Usage can exceed one core. Total CPU is estimated from core count. The system card uses a separate sampling window.")
                 : tr("驻留内存含共享页，多进程相加可能重复计算。判断内存是否够用，请看顶部的「内存压力」。","Resident memory can double-count shared pages. Check Memory pressure above to see if memory is tight."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                .help(tr("非前台连续约 30 秒，单核 CPU 达 50% 或驻留内存达 2 GB 时记录。","Logs background apps at 50% of one core or 2 GB of resident memory for about 30 seconds."))
        }
    }
}

struct EventRow:View {
    let e:Event
    private var p:Point { e.point }
    private var time:String {
        clockText(e.limit?.through ?? p.at,day:true)
    }
    private var tint:Color {
        ["温度","系统","转速",Chip.gpu.event,Chip.cpu.event].contains(e.kind) ? .orange : .teal
    }
    private var details:some View {
        VStack(alignment:.leading,spacing:4){
            if let g=e.limit {
                Text(tr("采样范围 \(clockText(g.from)) – \(clockText(g.through)) · \(g.windows) 个区间","Samples \(clockText(g.from)) – \(clockText(g.through)) · \(g.windows) intervals"))
                Text((e.cpuLimit == nil ? tr("实际限频 ","Throttled "):tr("信号时长 ","Limited "))+displayDuration(g.seconds,g.upperSeconds,detail:true)+tr(" · 末次活跃均频 "," · Last active clock ")+(g.lastMHz.map{fmt($0," MHz",digits:0)} ?? "—"))
                Text(tr("下方为附近的散热采样 · ","Nearby sample · ")+clockText(p.at))
            } else if let start=e.started {
                let end=e.ended.map{ tr("回落 ","Cooled ")+clockText($0) } ?? tr("尚无回落记录","No recovery recorded")
                Text(tr("开始 ","Start ")+clockText(start)+tr(" · 峰值 "," · Peak ")+clockText(p.at)+" · "+end)
            }
            Text(tr("芯片最高 ","Peak ")+temp(p.peak)+tr(" · 中位 "," · Median ")+temp(p.median)+" · "+ui(thermalTitles[p.heat]))
            Text(tr("整机 CPU ","Total CPU ")+fmt(p.cpu,"%")+" · GPU "+fmt(p.gpu,"%")+tr(" · 整机 "," · Mac ")+wattsText(p.systemW))
            if let pressure=p.pressure {Text(tr("内存压力 · ","Pressure · ")+ui(pressure.title)+tr(" · 已用 "," · Used ")+fmt(p.used," GB"))}
            ForEach(p.fans.indices,id:\.self) { index in
                let fan=p.fans[index]
                Text(tr("风扇 \(index+1)　实测 \(rpm(fan.actual)) / 目标 \(rpm(fan.target)) RPM","Fan \(index+1)  actual \(rpm(fan.actual)) / target \(rpm(fan.target)) RPM"))
            }
            if let top=e.top {Rankings(top:top).foregroundStyle(.primary)}
            else {Text(tr("CPU 占用首位（单核） · ","Top CPU (1 core) · ")+e.lead).lineLimit(1)}
        }.font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            .padding(.top,4)
    }
    var body:some View {
        DisclosureGroup {
            details
        } label: {
            HStack(spacing:8) {
                Text(ui(e.kind)).foregroundStyle(tint)
                Text(e.displayTitle).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(time).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct EventsPane:View {
    @ObservedObject var monitor:Monitor
    @State private var filter=0
    private var selected:[Event] {
        monitor.events.filter{e in
            if filter==0{return true}
            let resources=["CPU","内存"].contains(e.kind)
            return filter==1 ? !resources : resources
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Picker(tr("查看","View"),selection:$filter) {
                Text(tr("全部","All")).tag(0);Text(tr("散热与体感","Heat & notes")).tag(1);Text(tr("应用占用","App usage")).tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    if selected.isEmpty {
                        Text(tr("暂无这类记录","No matching events")).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:180)
                    }
                    ForEach(selected){e in
                        EventRow(e:e)
                        Divider()
                    }
                }.padding(.trailing,6)
            }.frame(height:237)
            Text(tr("本机保留 240 条。达到 75°C 后记录本段最高值，低于 70°C 结束。应用提醒独立记录，同一时刻出现的应用不一定是热源。","Last 240 events on this Mac. Heat events start at 75°C and end below 70°C. A busy app may be unrelated to the heat."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct CheckPane:View{
    @ObservedObject var job:Inspection
    let point:Point
    @State private var confirm=false
    @State private var diagnostics=false
    @State private var selected:CheckPlan = .thermal
    private var plan:CheckPlan {job.active ? job.plan:selected}
    private func stageRow(_ index:Int)->some View {
        let step=plan.steps[index]
        let end=plan.edges[index+1]
        let minutes=(end-plan.edges[index])/60
        let done=job.active && job.seconds>=end
        let current=job.active && !done && job.stage==step
        let symbol=done ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "\(index+1).circle"
        let color:Color=done ? .green : current ? .blue : .secondary
        return HStack {
            Image(systemName:symbol).foregroundStyle(color)
            Text(ui(step.title))
            Spacer()
            if current {Text(tr("进行中","Running")).foregroundStyle(.blue).font(.caption)}
            Text(tr("\(minutes) 分钟","\(minutes) min")).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var planProgress:some View {
        if job.active {
            ProgressView(value:Double(job.seconds),total:Double(plan.duration))
        } else {
            Picker(tr("选择测试","Choose a test"),selection:$selected){
                ForEach(CheckPlan.allCases,id:\.self){ Text($0.displayName).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
        }
        VStack(spacing:8){
            ForEach(0..<5,id:\.self){ i in stageRow(i) }
        }.padding(12).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:12))
    }
    private var activityText:String? {
        guard let row=job.latestReading,row.phase==job.stage,row.execution>0 else {return nil}
        return tr("每秒 \(rpm(row.batches)) 批 · GPU 执行 \(rpm(row.execution)) μs/批 · 其他 \(rpm(row.other)) μs/批","\(rpm(row.batches)) batches/s · GPU \(rpm(row.execution)) μs/batch · Other \(rpm(row.other)) μs/batch")
    }
    private var intro:String {
        plan == .graphics ? tr("比较单独 GPU 与混合负载，分开记录每批执行、提交等待和主动间隔。请保持两段的屏幕状态和后台任务一致。","Compare GPU-only and mixed work. Keep the display and background tasks consistent. Execution, waiting and pacing are timed separately.") : tr("每 2 秒记录温度、CPU、GPU、功耗与转速。自动控制负载，风扇由系统管理。仅限开盖且接电的双风扇机型。","Logs temperature, CPU, GPU, power and fan speeds every 2 seconds. Requires two fans, AC power and an open lid. macOS controls the fans.")
    }
    @ViewBuilder private var instructions:some View {
        if job.active {
            if let text=activityText {Text(text).font(.caption)}
            Text(tr("保持开盖、接电和通风。若异常发烫、有异味或异响，请立即停止。","Keep the lid open, power connected and vents clear. Stop immediately for unusual heat, smells or noises."))
                .font(.callout).fixedSize(horizontal:false,vertical:true)
        } else {
            Text(intro).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let reason=job.blocker(point) { Text(reason).font(.caption).foregroundStyle(.orange) }
            if !job.result.isEmpty { Text(job.result).font(.callout).lineLimit(2) }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            planProgress
            instructions
            HStack{
                if !job.active {
                    Button(tr("开始验机…","Start test…")){confirm=true}
                        .buttonStyle(.borderedProminent).disabled(job.blocker(point) != nil)
                }
                Spacer()
                Button(tr("最近报告","Last report")){job.openReport()}.disabled(job.latest==nil)
                Button(tr("记录目录","Show folder")){job.openFolder()}
            }
            HStack{
                Text(tr("报告只保存在本机，不自动发送。","Reports stay local. No automatic uploads.")).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Apple 诊断步骤","Apple Diagnostics")){diagnostics=true}.buttonStyle(.link)
            }.font(.caption)
            .popover(isPresented:$diagnostics,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:10){
                    Label(tr("Apple 诊断 · Apple 芯片 Mac","Apple Diagnostics · Apple silicon"),systemImage:"stethoscope").font(.headline)
                    if job.active {Text(tr("当前验机尚未结束，请先等待或停止。","Wait for the test to finish or stop it first.")).foregroundStyle(.orange)}
                    Text(tr("1. 保存工作，记下步骤，接好电源，拔掉不必要的外设。","1. Save your work and these steps. Connect power and disconnect unnecessary peripherals."))
                    Text(tr("2. 正常关机。按住电源键，看到“选项”后松开。","2. Shut down. Hold the power button until Options appears, then release."))
                    Text(tr("3. 按住 ⌘D，直到重启。按屏幕指引完成诊断。","3. Hold ⌘D until the Mac restarts. Follow the instructions."))
                    Text(tr("4. 拍下结果。若有参考代码，一并记录。","4. Save the result and any reference codes."))
                    Text(tr("Apple 诊断独立运行，无需导入脉温数据。本窗口不会执行关机。","Apple Diagnostics runs separately. This panel will not shut down your Mac."))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack{
                        Link(tr("Apple 官方说明","Apple instructions"),destination:URL(string:tr("https://support.apple.com/zh-cn/102550","https://support.apple.com/en-us/102550"))!)
                        Spacer()
                        Button(tr("知道了","Done")){diagnostics=false}
                    }
                }.frame(width:300,alignment:.leading).fixedSize(horizontal:false,vertical:true).padding(16)
            }
        }
        .alert(tr("开始\(plan.title)？","Start \(plan.displayName)?"),isPresented:$confirm) {
            Button(tr("取消","Cancel"),role:.cancel){}
            Button(tr("开始测试","Start test")){job.begin(point,plan:selected)}
        } message:{
            Text(tr("请保存工作，接好电源，开盖放在通风硬桌上。CPU 和 GPU 将分阶段加压，电脑会升温并可能产生风扇声。可随时停止。断电、合盖、热压力较高或关键传感器失效时将自动停止。","Save your work. Connect power, open the lid and use a hard, ventilated surface. CPU and GPU load will increase in stages. Expect heat and fan noise. You can stop at any time. The test stops if power disconnects, the lid closes, thermal pressure is high or key sensors fail."))
        }
    }
}

struct Panel:View {
    @ObservedObject private var language=InterfaceLanguage.shared
    @ObservedObject var monitor:Monitor
    @ObservedObject var job:Inspection
    @State var pane:Pane = .heat
    @State private var background=true
    @State private var appSort=0
    var onClose:(()->Void)? = nil
    private var availableHeight:CGFloat {
        let h=(NSScreen.main?.visibleFrame.height ?? 800)-72
        return min(max(h,330),770)
    }
    var body:some View {
        ViewThatFits(in:.vertical) {
            bodyContent
            ScrollView {bodyContent}
        }
        .frame(width:478).frame(maxHeight:availableHeight)
        .monospacedDigit()
        .id(language.english)
    }
    var bodyContent:some View {
        VStack(alignment:.leading,spacing:10){
            if let s=monitor.sample {
                let p=s.point
                HStack {
                    Label(tr("脉温","HeatTrail"),systemImage:"waveform.path.ecg").font(.title2.bold())
                    Spacer()
                    PressureBadge(pressure:p.pressure)
                    Divider().frame(height:14)
                    Label(tr("热状态 · ","Thermal · ")+ui(thermalTitles[p.heat]),systemImage:p.heat==0 ? "checkmark.circle.fill":"thermometer.medium")
                        .font(.callout).foregroundStyle(p.heat>0 ? Color.orange : .green)
                    if let close=onClose {
                        Button(action:close){ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help(tr("收起面板（Esc）","Hide panel (Esc)")).accessibilityLabel(tr("收起面板","Hide panel"))
                    }
                }
                if p.peak<=0 {
                    HStack {
                        Label(tr("暂时读不到温度，正自动重试。","Temperature unavailable. Retrying automatically."),systemImage:"thermometer.medium")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(tr("重试","Retry")){monitor.tick()}
                    }
                }
                if job.active {
                    HStack {
                        Text(ui(job.stage.title)+tr(" · 剩余 "," · Left ")+job.remaining)
                        Spacer()
                        Button(job.stopping ? tr("停止中…","Stopping…") : tr("停止验机","Stop test"),role:.destructive){job.stop()}.disabled(job.stopping)
                    }.padding(8).background(.orange.opacity(0.11),in:RoundedRectangle(cornerRadius:8))
                }
                HStack(spacing:7){
                    Stat(tr("芯片最高测点","Hottest sensor"),temp(p.peak),.orange)
                    Stat(tr("整机 CPU · \(CPUScale.system.cores) 核","CPU · \(CPUScale.system.cores) cores"),fmt(p.cpu,"%"),.teal)
                        .help(tr("所有核心合计的忙碌时间占比，100% 表示全部用满。","Busy time across all cores. 100% means all cores are busy."))
                    Stat(tr("GPU 瞬时","GPU now"),fmt(p.gpu,"%",digits:0),.blue)
                    Stat(tr("内存 / \(ProcessInfo.processInfo.physicalMemory>>30) GB","RAM / \(ProcessInfo.processInfo.physicalMemory>>30) GB"),fmt(p.used," GB"),.indigo)
                }
                Button {
                    appSort=0
                    background=false
                    pane = .apps
                } label:{
                    HStack(spacing:6) {
                        Text(tr("CPU 占用最高","Top CPU")).foregroundStyle(.secondary).fixedSize()
                        if let item=s.cpuLeader {
                            Text(ui(item.name)).fontWeight(.medium).truncationMode(.middle)
                            Spacer(minLength:4)
                            Text(tr("单核 ","1 core ")+fmt(item.cpu,"%")).fixedSize()
                            Text(tr("≈ 占整机 ","≈ Total ")+CPUScale.system.shareText(item.cpu)).fontWeight(.semibold)
                                .foregroundStyle(.teal).fixedSize()
                        } else {
                            Spacer()
                            Text(tr("应用数据暂不可用","App data unavailable")).foregroundStyle(.secondary)
                        }
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1).font(.callout).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("查看所有应用，包括前台应用。","Show all apps, including the foreground app. ")+CPUScale.system.explanation)
                VStack(spacing:6){
                    ClockReadout(tracker:monitor.processor)
                    ClockReadout(tracker:monitor.graphics)
                }
                Picker(tr("查看","View"),selection:$pane){
                    ForEach(Pane.allCases,id:\.self){i in Text(ui(i.rawValue)).tag(i)}
                }.labelsHidden().pickerStyle(.segmented)
                Group {
                    switch pane {
                    case .heat:ThermalPane(monitor:monitor,p:p)
                    case .apps:AppsPane(monitor:monitor,sample:s,sort:$appSort,background:$background)
                    case .events:EventsPane(monitor:monitor)
                    case .day:HistoryPane(monitor:monitor)
                    case .check:CheckPane(job:job,point:p)
                    }
                }.frame(minHeight:310,alignment:.top)
                if !monitor.storageWarning.isEmpty {Text(ui(monitor.storageWarning)).font(.caption).foregroundStyle(.orange)}
                Divider()
                HStack {
                    Button(tr("活动监视器","Activity Monitor")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app"))
                    }
                    Spacer()
                    Button(language.english ? "中文":"EN") {
                        language.select(english:!language.english)
                    }.buttonStyle(.link).help(tr("切换至英文界面","Switch to Simplified Chinese"))
                    Spacer()
                    LoginControl()
                    Spacer()
                    Text(clockText(p.at)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("退出脉温","Quit")){NSApp.terminate(nil)}.disabled(job.active)
                        .help(tr("验机时请先停止测试。","Stop the test before quitting."))
                }
            } else {
                ProgressView(tr("读取传感器…","Reading sensors…")).frame(maxWidth:.infinity,minHeight:150)
                HStack {
                    Button(tr("重新读取","Retry")){monitor.tick()}
                    Spacer()
                    if let close=onClose {Button(tr("收起","Close"),action:close)}
                }
            }
        }.padding(16).fixedSize(horizontal:false,vertical:true)
    }
}
