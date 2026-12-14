import SwiftUI
import Charts
import AppKit

enum Pane: String,CaseIterable {
    case heat="散热", apps="应用", events="记录", check="验机"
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
                LineMark(x:.value("时间",p.at),y:.value("中位 °C",p.median),series:.value("类型","中位数"))
                    .foregroundStyle(.teal).lineStyle(StrokeStyle(lineWidth:1.4,dash:[4,3]))
            }
            ForEach(values.filter{$0.peak>0}){ p in
                LineMark(x:.value("时间",p.at),y:.value("最高 °C",p.peak),series:.value("类型","最高"))
                    .foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth:2))
            }
        }
        .chartXScale(domain:end.addingTimeInterval(Double(-minutes*60))...end)
        .chartYScale(domain:0...max(100,ceil((values.map(\.peak).max() ?? 0)/10)*10))
        .chartXAxis{
            AxisMarks(values:.automatic(desiredCount:5)) { _ in
                AxisGridLine();AxisValueLabel(format:.dateTime.hour(.twoDigits(amPM:.omitted)).minute())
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
        let label=isCPU ? "限频信号":"热降频"
        return r.interval>0 ? "近 \(fmt(r.interval,"",digits:0)) 秒"+label:label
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
            Label(isCPU ? "CPU 频率与限频信号":"GPU 频率与热降频",systemImage:"waveform.path").font(.headline)
            if isCPU {
                Text("按各核心在不同频率档位的活跃时间加权，排除休眠与空闲。这里显示区间均频。")
                Text("仅在系统报告 CPU 限频信号时计时。轻载变频不计入。触发原因可能包括功耗限制，单凭信号无法确认过热或性能损失。")
                Text("多路信号可能重叠。≥ 表示至少触发了这么久。")
            } else {
                Text("频率按 GPU 活跃期间各档位的停留时间加权。空闲时没有活跃频率，— 表示缺少有效读数。")
                Text("只有系统热管理计数增加才记为热降频。轻载降档不会计入。")
            }
            if let n=r.limited {
                Text("最近 \(fmt(r.interval," 秒"))内"+(isCPU ? "触发 ":"限频 ")+limitText(n,r.upper,detail:true))
                    .fontWeight(.medium)
            } else {
                Text(r.interval==0 ? "正在采集第一段数据。":"暂时无法读取限频计数。").foregroundStyle(.secondary)
            }
            if let g=r.recent {
                Text("最近一次 · "+g.through.formatted(date:.numeric,time:.standard))
                Text("相邻 \(g.windows) 个采样区间合为一段，累计 "+limitText(g.seconds,g.upperSeconds,detail:true))
            }
            if r.totalUpper>r.total {
                Text("本次启动累计 "+limitText(r.total,r.totalUpper,detail:true))
            }
            Text("本次启动累计只计算脉温启动后的有效采样。最近一段可来自上次运行，详情见「记录」。")
                .foregroundStyle(.secondary)
            if r.gaps {Text("有采样缺口，缺失时间未计入。").foregroundStyle(.orange)}
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
            .frame(width:314,alignment:.leading).padding(14)
    }
    private func group(_ name:String,_ count:Int32?,_ freq:Double?)->some View {
        HStack(spacing:6){
            Text(name+((count ?? 0)>0 ? " × \(count ?? 0)":"")).foregroundStyle(.secondary)
            Text(freq.map(ClockActivity.frequencyText) ?? "—").fontWeight(.medium)
        }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
            .lineLimit(1).accessibilityElement(children:.combine)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            HStack(spacing:8) {
                metric(tracker.chip.rawValue+" 活跃均频",r.frequency,tint)
                metric(caption,r.status,statusColor)
                metric(r.detected ? "本段累计":"最近一段",r.latestText,.primary)
                metric("本次启动累计",r.totalText,.primary)
                Button {details=true} label:{
                    Image(systemName:r.gaps ? "info.circle.fill":"info.circle")
                        .foregroundStyle(r.gaps ? Color.orange:Color.secondary)
                }.buttonStyle(.plain).accessibilityLabel(tracker.chip.rawValue+" 频率和限频计时说明")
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
                HStack(spacing:3){ Image(systemName:"minus").foregroundStyle(.orange);Text("最高") }
                HStack(spacing:3){ Image(systemName:"ellipsis").foregroundStyle(.teal);Text("中位 "+temp(p.median)) }
                Spacer()
                Text("5 分钟均值 "+temp(monitor.average)).foregroundStyle(.secondary)
                Picker("范围",selection:$minutes){
                    Text("5 分").tag(5);Text("30 分").tag(30)
                }.labelsHidden().pickerStyle(.segmented).frame(width:105)
            }.font(.caption)
            .help("橙线是每次最高测点，绿线是所有有效读数的中位数。5 分钟内的最高测点取均值。")
            ThermalPlot(values:values,minutes:minutes,end:p.at)
            HStack(spacing:10){
                if p.cpuPeak != nil || p.gpuPeak != nil {
                    Text("CPU "+temp(p.cpuPeak ?? -1))
                    Text("GPU "+temp(p.gpuPeak ?? -1))
                } else {
                    Text("芯片综合测点 · 无 CPU / GPU 分区读数").foregroundStyle(.secondary)
                }
                Spacer()
                Text(p.gpuState.map{"GPU 档位 P\($0)"} ?? "GPU 档位 —").fontWeight(.medium)
            }.font(.caption)
                .help("显示采样区间内 GPU 活跃时间最长的档位。档位不等同于工作频率。未标明 CPU 或 GPU 的测点只计入整机统计。")
            HStack{
                Label("风扇",systemImage:"fan").font(.headline)
                Spacer()
                Text("系统自动调速 · RPM").font(.caption).foregroundStyle(.secondary)
            }
            if p.fans.isEmpty {
                Text(p.fanCount==0 ? "这台 Mac 未配备风扇" : "转速暂不可用，无法判断是否停转。")
                    .foregroundStyle(.secondary).frame(height:62)
            } else {
                Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:8) {
                    ForEach(p.fans.indices,id:\.self) { i in
                        let f=p.fans[i]
                        GridRow{
                            Text("风扇 \(i+1)").fontWeight(.medium)
                            Text(f.state).foregroundStyle(f.actual>0 ? Color.teal : Color.secondary)
                            Spacer()
                            Text("实际").foregroundStyle(.secondary)
                            Text(rpm(f.actual)).fontWeight(.semibold).frame(minWidth:38,alignment:.trailing)
                            Text("目标").foregroundStyle(.secondary)
                            Text(rpm(f.target)).frame(minWidth:38,alignment:.trailing)
                        }
                    }
                }.font(.system(size:13)).padding(10).frame(maxWidth:.infinity)
                    .background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:10))
            }
            if let w=monitor.fanWarnings.first {
                Label(w,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            }
            HStack {
                Text("估算功耗").foregroundStyle(.secondary)
                Spacer()
                Text("整机 "+wattsText(p.systemW))
                Spacer()
                Text("CPU "+wattsText(p.cpuW))
                Spacer()
                Text("GPU "+wattsText(p.gpuW))
            }.font(.callout)
                .help("整机为系统电源遥测。CPU 和 GPU 由能耗计数推算，无法可靠读取时显示 —。不同来源不可直接相加。")
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:3){
                    Text("\(p.count) 条测点读数 · \(p.battery)").foregroundStyle(.secondary)
                    Text(marked ? "体感已标记，可在「记录」查看。" : "芯片读数不代表键盘或底壳温度。").foregroundStyle(.secondary)
                }.font(.caption)
                Spacer()
                Menu {
                    ForEach(["键盘区","底壳中上部","掌托"],id:\.self){ part in
                        Menu(part){
                            ForEach(["不明显","偏暖","有点烫","烫得不适"],id:\.self){ feeling in
                                Button(feeling){
                                    monitor.mark(part+" · "+feeling);marked=true
                                    DispatchQueue.main.asyncAfter(deadline:.now()+4){marked=false}
                                }
                            }
                        }
                    }
                } label: {Label("标记体感",systemImage:"hand.point.up.left")}
                .fixedSize().help("保存最近一次采样和你选择的位置、体感。")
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
                Text("内存压力 · "+(pressure?.title ?? "未知")).foregroundStyle(.primary)
                Image(systemName:"info.circle").font(.caption)
            }.foregroundStyle(tint)
        }.buttonStyle(.plain).font(.callout).help("查看内存压力和处理建议")
            .popover(isPresented:$details){
                VStack(alignment:.leading,spacing:8) {
                    Text("内存压力 · "+(pressure?.title ?? "未知")).font(.headline)
                    Text(pressure?.advice ?? "暂时无法读取系统压力。可在「活动监视器」的「内存」页核对。")
                    Text("这里显示 macOS 报告的内存压力。即使已用内存很多，系统也可能仍有充足余量。")
                    Text("应用的驻留内存包含共享页，多个进程可能重复计算。").foregroundStyle(.secondary)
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
                Picker("排序",selection:$sort){
                    Text("CPU 排名").tag(0);Text("内存排名").tag(1)
                }.pickerStyle(.segmented).labelsHidden().frame(width:200)
                Spacer()
                Toggle("仅看非前台",isOn:$background).toggleStyle(.checkbox)
            }
            if sample.apps.isEmpty {Text("无法读取应用列表。")}
            else if let warning=monitor.notices.first(where:{$0.memory == (sort==1)}) {
                Text("持续占用 · "+warning.title).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(warning.title)
            } else {
                Text(sort==0 ? scale.explanation : (sample.point.pressure?.advice ?? "暂时无法读取系统内存压力。"))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing:6){
                Text("应用或进程");Spacer()
                Text("单核 CPU").frame(width:74,alignment:.trailing).help("以一个核心为 100%，多线程可以超过 100%。")
                Text("占整机 CPU").frame(width:78,alignment:.trailing).help(scale.explanation)
                Text("驻留内存").frame(width:80,alignment:.trailing).help("进程当前驻留在物理内存中的容量，可能包含共享页。")
            }.padding(.trailing,8).font(.caption).foregroundStyle(.secondary)
            ScrollView{
                LazyVStack(spacing:0){
                    ForEach(apps.prefix(80)){a in
                        HStack(spacing:6){
                            HStack(spacing:4) {
                                Text(a.name).truncationMode(.middle)
                                if a.count>1{Text("×\(a.count)").font(.caption).foregroundStyle(.secondary).fixedSize()}
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            Text(fmt(a.cpu,"%")).frame(width:74,alignment:.trailing)
                            Text(scale.shareText(a.cpu)).foregroundStyle(.teal).fontWeight(.semibold)
                                .frame(width:78,alignment:.trailing)
                            Text(size(a.mb)).frame(width:80,alignment:.trailing)
                        }.lineLimit(1).frame(height:28).help(a.id)
                            .accessibilityElement(children:.ignore)
                            .accessibilityLabel("\(a.name)，\(a.count) 个进程，单核 CPU \(fmt(a.cpu,"%"))，约占整机 CPU \(scale.shareText(a.cpu))，驻留内存 \(size(a.mb))")
                        Divider()
                    }
                }.padding(.trailing,8)
            }.frame(height:174)
            Text(sort==0
                 ? "多核工作时单核列可超过 100%。应用占比按核数折算，采样时段与顶部整机总用量不同。"
                 : "驻留内存含共享页，多进程相加可能重复计算。判断内存是否够用，请看顶部的「内存压力」。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                .help("非前台连续约 30 秒，单核 CPU 达 50% 或驻留内存达 2 GB 时记录。")
        }
    }
}

struct EventRow:View {
    let e:Event
    private var p:Point { e.point }
    private var time:String {
        let format=Date.FormatStyle.dateTime.month(.twoDigits).day(.twoDigits)
            .hour(.twoDigits(amPM:.omitted)).minute().second()
        return (e.limit?.through ?? p.at).formatted(format)
    }
    private var tint:Color {
        ["温度","系统","转速",Chip.gpu.event,Chip.cpu.event].contains(e.kind) ? .orange : .teal
    }
    private var details:some View {
        VStack(alignment:.leading,spacing:4){
            if let g=e.limit {
                Text("采样范围 \(clockText(g.from)) – \(clockText(g.through)) · \(g.windows) 个区间")
                Text((e.cpuLimit == nil ? "实际限频 ":"信号时长 ")+limitText(g.seconds,g.upperSeconds,detail:true)+" · 末次活跃均频 "+(g.lastMHz.map{fmt($0," MHz",digits:0)} ?? "—"))
                Text("下方为附近的散热采样 · "+clockText(p.at))
            } else if let start=e.started {
                let end=e.ended.map{ "回落 "+clockText($0) } ?? "尚无回落记录"
                Text("开始 "+clockText(start)+" · 峰值 "+clockText(p.at)+" · "+end)
            }
            Text("芯片最高 "+temp(p.peak)+" · 中位 "+temp(p.median)+" · "+thermalTitles[p.heat])
            Text("整机 CPU "+fmt(p.cpu,"%")+" · GPU "+fmt(p.gpu,"%")+" · 整机 "+wattsText(p.systemW))
            if let pressure=p.pressure {Text("内存压力 · "+pressure.title+" · 已用 "+fmt(p.used," GB"))}
            ForEach(p.fans.indices,id:\.self) { index in
                let fan=p.fans[index]
                Text("风扇 \(index+1)　实测 \(rpm(fan.actual)) / 目标 \(rpm(fan.target)) RPM")
            }
            Text("CPU 占用首位（单核） · "+e.lead).lineLimit(1)
        }.font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            .padding(.top,4)
    }
    var body:some View {
        DisclosureGroup {
            details
        } label: {
            HStack(spacing:8) {
                Text(e.kind).foregroundStyle(tint)
                Text(e.title).lineLimit(1).truncationMode(.middle)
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
            Picker("查看",selection:$filter) {
                Text("全部").tag(0);Text("散热与体感").tag(1);Text("应用占用").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    if selected.isEmpty {
                        Text("暂无这类记录").foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:180)
                    }
                    ForEach(selected){e in
                        EventRow(e:e)
                        Divider()
                    }
                }.padding(.trailing,6)
            }.frame(height:237)
            Text("本机保留 240 条。达到 75°C 后记录本段最高值，低于 70°C 结束。应用提醒独立记录，同一时刻出现的应用不一定是热源。")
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
            Text(step.title)
            Spacer()
            if current {Text("进行中").foregroundStyle(.blue).font(.caption)}
            Text("\(minutes) 分钟").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var planProgress:some View {
        if job.active {
            ProgressView(value:Double(job.seconds),total:Double(plan.duration))
        } else {
            Picker("选择测试",selection:$selected){
                ForEach(CheckPlan.allCases,id:\.self){ Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
        }
        VStack(spacing:8){
            ForEach(0..<5,id:\.self){ i in stageRow(i) }
        }.padding(12).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:12))
    }
    private var activityText:String? {
        guard let row=job.latestReading,row.phase==job.stage,row.execution>0 else {return nil}
        return "每秒 \(rpm(row.batches)) 批 · GPU 执行 \(rpm(row.execution)) μs/批 · 其他 \(rpm(row.other)) μs/批"
    }
    private var intro:String {
        plan == .graphics ? "比较单独 GPU 与混合负载，分开记录每批执行、提交等待和主动间隔。请保持两段的屏幕状态和后台任务一致。" : "每 2 秒记录温度、CPU、GPU、功耗与转速。自动控制负载，风扇由系统管理。仅限开盖且接电的双风扇机型。"
    }
    @ViewBuilder private var instructions:some View {
        if job.active {
            if let text=activityText {Text(text).font(.caption)}
            Text("保持开盖、接电和通风。若异常发烫、有异味或异响，请立即停止。")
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
                    Button("开始验机…"){confirm=true}
                        .buttonStyle(.borderedProminent).disabled(job.blocker(point) != nil)
                }
                Spacer()
                Button("最近报告"){job.openReport()}.disabled(job.latest==nil)
                Button("记录目录"){job.openFolder()}
            }
            HStack{
                Text("报告只保存在本机，不自动发送。").foregroundStyle(.secondary)
                Spacer()
                Button("Apple 诊断步骤"){diagnostics=true}.buttonStyle(.link)
            }.font(.caption)
            .popover(isPresented:$diagnostics,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:10){
                    Label("Apple 诊断 · Apple 芯片 Mac",systemImage:"stethoscope").font(.headline)
                    if job.active {Text("当前验机尚未结束，请先等待或停止。").foregroundStyle(.orange)}
                    Text("1. 保存工作，记下步骤，接好电源，拔掉不必要的外设。")
                    Text("2. 正常关机。按住电源键，看到“选项”后松开。")
                    Text("3. 按住 ⌘D，直到重启。按屏幕指引完成诊断。")
                    Text("4. 拍下结果。若有参考代码，一并记录。")
                    Text("Apple 诊断独立运行，无需导入脉温数据。本窗口不会执行关机。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack{
                        Link("Apple 官方说明",destination:URL(string:"https://support.apple.com/zh-cn/102550")!)
                        Spacer()
                        Button("知道了"){diagnostics=false}
                    }
                }.frame(width:300,alignment:.leading).fixedSize(horizontal:false,vertical:true).padding(16)
            }
        }
        .alert("开始\(plan.title)？",isPresented:$confirm) {
            Button("取消",role:.cancel){}
            Button("开始测试"){job.begin(point,plan:selected)}
        } message:{
            Text("请保存工作，接好电源，开盖放在通风硬桌上。CPU 和 GPU 将分阶段加压，电脑会升温并可能产生风扇声。可随时停止。断电、合盖、热压力较高或关键传感器失效时将自动停止。")
        }
    }
}

struct Panel:View {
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
    }
    var bodyContent:some View {
        VStack(alignment:.leading,spacing:10){
            if let s=monitor.sample {
                let p=s.point
                HStack {
                    Label("脉温",systemImage:"waveform.path.ecg").font(.title2.bold())
                    Spacer()
                    PressureBadge(pressure:p.pressure)
                    Divider().frame(height:14)
                    Label("热状态 · "+thermalTitles[p.heat],systemImage:p.heat==0 ? "checkmark.circle.fill":"thermometer.medium")
                        .font(.callout).foregroundStyle(p.heat>0 ? Color.orange : .green)
                    if let close=onClose {
                        Button(action:close){ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help("收起面板（Esc）").accessibilityLabel("收起面板")
                    }
                }
                if p.peak<=0 {
                    HStack {
                        Label("暂时读不到温度，正自动重试。",systemImage:"thermometer.medium")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重试"){monitor.tick()}
                    }
                }
                if job.active {
                    HStack {
                        Text(job.stage.title+" · 剩余 "+job.remaining)
                        Spacer()
                        Button(job.stopping ? "停止中…" : "停止验机",role:.destructive){job.stop()}.disabled(job.stopping)
                    }.padding(8).background(.orange.opacity(0.11),in:RoundedRectangle(cornerRadius:8))
                }
                HStack(spacing:7){
                    Stat("芯片最高测点",temp(p.peak),.orange)
                    Stat("整机 CPU · \(CPUScale.system.cores) 核",fmt(p.cpu,"%"),.teal)
                        .help("所有核心合计的忙碌时间占比，100% 表示全部用满。")
                    Stat("GPU 瞬时",fmt(p.gpu,"%",digits:0),.blue)
                    Stat("内存 / \(ProcessInfo.processInfo.physicalMemory>>30) GB",fmt(p.used," GB"),.indigo)
                }
                Button {
                    appSort=0
                    background=false
                    pane = .apps
                } label:{
                    HStack(spacing:6) {
                        Text("CPU 占用最高").foregroundStyle(.secondary).fixedSize()
                        if let item=s.cpuLeader {
                            Text(item.name).fontWeight(.medium).truncationMode(.middle)
                            Spacer(minLength:4)
                            Text("单核 "+fmt(item.cpu,"%")).fixedSize()
                            Text("≈ 占整机 "+CPUScale.system.shareText(item.cpu)).fontWeight(.semibold)
                                .foregroundStyle(.teal).fixedSize()
                        } else {
                            Spacer()
                            Text("应用数据暂不可用").foregroundStyle(.secondary)
                        }
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1).font(.callout).contentShape(Rectangle())
                }.buttonStyle(.plain).help("查看所有应用，包括前台应用。"+CPUScale.system.explanation)
                VStack(spacing:6){
                    ClockReadout(tracker:monitor.processor)
                    ClockReadout(tracker:monitor.graphics)
                }
                Picker("查看",selection:$pane){
                    ForEach(Pane.allCases,id:\.self){i in Text(i.rawValue).tag(i)}
                }.labelsHidden().pickerStyle(.segmented)
                Group {
                    switch pane {
                    case .heat:ThermalPane(monitor:monitor,p:p)
                    case .apps:AppsPane(monitor:monitor,sample:s,sort:$appSort,background:$background)
                    case .events:EventsPane(monitor:monitor)
                    case .check:CheckPane(job:job,point:p)
                    }
                }.frame(minHeight:310,alignment:.top)
                if !monitor.storageWarning.isEmpty {Text(monitor.storageWarning).font(.caption).foregroundStyle(.orange)}
                Divider()
                HStack {
                    Button("活动监视器") {
                        NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app"))
                    }
                    Spacer()
                    LoginControl()
                    Spacer()
                    Text(clockText(p.at)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("退出脉温"){NSApp.terminate(nil)}.disabled(job.active)
                        .help("验机时请先停止测试。")
                }
            } else {
                ProgressView("读取传感器…").frame(maxWidth:.infinity,minHeight:150)
                HStack {
                    Button("重新读取"){monitor.tick()}
                    Spacer()
                    if let close=onClose {Button("收起",action:close)}
                }
            }
        }.padding(16).fixedSize(horizontal:false,vertical:true)
    }
}
