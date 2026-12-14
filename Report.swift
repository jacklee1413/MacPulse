import Foundation

// The check helper emits fixed, locale-independent columns and never records app names.
enum CheckPhase: String, CaseIterable {
    case idle, medium, cpu, mixed, recovery, baseline, gpu, cool
    var code: String {rawValue}
    var title:String {
        switch self {
        case .idle,.baseline:return "基线"
        case .medium:return "中等负载"
        case .cpu:return "CPU 高负载"
        case .gpu:return "单独 GPU"
        case .mixed:return "CPU + GPU"
        case .cool:return "间隔降温"
        case .recovery:return "停止后降温"
        }
    }
}

enum CheckPlan: String,CaseIterable {
    case thermal="散热验机", graphics="GPU 对照"
    var steps:[CheckPhase] {
        self == .thermal ? [.idle,.medium,.cpu,.mixed,.recovery]:[.baseline,.gpu,.cool,.mixed,.recovery]
    }
    var edges:[Int] { self == .thermal ? [0,300,600,1200,1800,2400]:[0,180,660,900,1500,1800] }
    var duration:Int {edges[5]}
    var title:String {"\(rawValue) · \(duration/60) 分钟"}
    var argument:String {self == .thermal ? "--run-40-min":"--gpu-30-min"}
    func at(_ seconds:Int)->CheckPhase {
        let i=steps.indices.last(where:{edges[$0]<=seconds}) ?? 0
        return steps[i]
    }
}

struct CheckRow {
    let timestamp: String
    let elapsed: Double
    let phase: CheckPhase
    let peak, median, cpu, gpu, ram, fan1, target1, fan2, target2: Double
    let heat: Int
    let cpuW, gpuW, systemW, workers, duty, packets, batches: Double
    let sensorCount: Int
    let cpuPeak,gpuPeak,state,timed,execution,other,pacing,totalBatches: Double
    let asleep:Int

    init?(_ line: Substring) {
        let c = line.split(separator: ",", omittingEmptySubsequences: false)
        guard [23,31,32].contains(c.count), let part = CheckPhase(rawValue:String(c[2])),
              let secs = Double(c[1]), secs.isFinite, (0...2410).contains(secs),
              let thermal = Int(c[12]), (0...3).contains(thermal),
              let count = Int(c[20]), c[0].count <= 32 else { return nil }
        let v = c.dropFirst(3).compactMap { Double($0) }
        guard v.count == c.count-3, v.allSatisfy({ $0.isFinite && abs($0) < 1e10 }) else { return nil }
        timestamp = String(c[0]); elapsed = secs; phase = part
        peak = v[0]; median = v[1]; cpu = v[2]; gpu = v[3]; ram = v[4]
        fan1 = v[5]; target1 = v[6]; fan2 = v[7]; target2 = v[8]; heat = thermal
        cpuW = v[10]; gpuW = v[11]; systemW = v[12]
        workers = v[13]; duty = v[14]; packets = v[15]; batches = v[16]
        sensorCount = count
        asleep=c.count==32 ? (Int(c[31]) ?? -2) : -1
        guard (-1...1).contains(asleep) else {return nil}
        if v.count>=28 {
            cpuPeak=v[20];gpuPeak=v[21];state=v[22];timed=v[23]
            execution=v[24];other=v[25];pacing=v[26];totalBatches=v[27]
            guard timed>=0,timed<=totalBatches, timed==0 || (execution>0 && other>=0 && pacing>=0) else {return nil}
        } else {
            cpuPeak = -1;gpuPeak = -1;state = -1;timed=0;execution = -1;other = -1;pacing = -1;totalBatches=0
        }
    }
}

private extension Array where Element == CheckRow {
    func mean(_ field: KeyPath<CheckRow, Double>) -> Double {
        let v = map { $0[keyPath: field] }.filter { $0 >= 0 }
        return v.isEmpty ? -1 : v.reduce(0,+) / Double(v.count)
    }
    func high(_ field: KeyPath<CheckRow, Double>) -> Double {
        map { $0[keyPath: field] }.max() ?? -1
    }
}
private func htmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}
private func number(_ value: Double, _ unit: String = "", _ decimals: Int = 1) -> String {
    value >= 0 ? String(format: "%.*f", decimals, value) + unit : "—"
}

/// Per-batch durations must be weighted by measured completions, not by the number
/// of sampling intervals. A slower interval contributes fewer batches.
struct MetalWindow {
    let speed,execution,other,pacing,coverage:Double
    let timed,total:Double
    let mode:Int?
    init(_ rows:[CheckRow]) {
        let n=rows.reduce(0.0){$0+$1.timed}
        let all=rows.reduce(0.0){$0+$1.totalBatches}
        timed=n;total=all
        coverage=all>0 ? n/all : 0
        func average(_ key:KeyPath<CheckRow,Double>)->Double {
            guard n>0 else {return -1}
            return rows.reduce(0.0){$0+$1.timed*$1[keyPath:key]}/n
        }
        execution=average(\.execution)
        other=average(\.other)
        pacing=average(\.pacing)
        speed=rows.mean(\.batches)
        var counts=[Int:Int]()
        for r in rows where r.state>0 && r.state<100 && r.batches>0 {
            counts[Int(r.state),default:0]+=1
        }
        mode=counts.keys.sorted().max {counts[$0,default:0] < counts[$1,default:0]}
    }
    var usable:Bool {coverage>=0.98 && execution>0 && speed>0}
}

struct CheckReport {
    static let filename = "散热验机报告.html"
    let rows: [CheckRow]
    let status: String
    let invalidRows: Int
    let context:String
    var plan: CheckPlan {rows.first?.phase == .baseline ? .graphics:.thermal}

    init(directory: URL, fallback: String = "未取得完成标记") throws {
        let csv = try String(contentsOf: directory.appendingPathComponent("samples.csv"), encoding: .utf8)
        let lines = csv.split(whereSeparator: \.isNewline).dropFirst()
        rows = lines.compactMap { CheckRow($0) }
        invalidRows = lines.count - rows.count
        let note=directory.appendingPathComponent("条件说明.txt")
        context=(try? String(contentsOf:note,encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        status = (try? String(contentsOf: directory.appendingPathComponent("status.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? fallback
    }

    var complete: Bool {
        let profile=plan
        guard status == "完成", invalidRows == 0, rows.count == profile.duration/2+1,
              let first = rows.first, first.elapsed < 1, let last = rows.last, abs(last.elapsed-Double(profile.duration))<2,
              rows.allSatisfy({ $0.peak > 0 && $0.sensorCount > 0 && $0.fan1 >= 0 && $0.fan2 >= 0 &&
                                 $0.target1 >= 0 && $0.target2 >= 0 && $0.heat < 2 && $0.gpu >= 0 }),
              rows.dropFirst().allSatisfy({ $0.cpu >= 0 }),
              rows.enumerated().allSatisfy({ index,row in row.phase == profile.at(max(0,index*2-1)) }),
              group(.mixed).contains(where: { $0.workers > 0 && $0.packets > 0 && $0.duty > 0 && $0.batches > 0 }),
              zip(rows,rows.dropFirst()).allSatisfy({ a,b in b.elapsed > a.elapsed && b.elapsed-a.elapsed < 5 })
        else { return false }
        if profile == .graphics {
            return group(.gpu).allSatisfy{$0.workers==0} &&
                group(.gpu).contains{$0.duty>0 && $0.batches>0 && $0.timed>0} &&
                group(.mixed).contains{$0.timed>0} &&
                rows.filter{[CheckPhase.baseline,.cool,.recovery].contains($0.phase)}.allSatisfy{$0.duty==0 && $0.workers==0}
        }
        return group(.cpu).contains { $0.workers > 0 && $0.packets > 0 }
    }

    func group(_ p: CheckPhase) -> [CheckRow] { rows.filter { $0.phase == p } }

    func matchedWindows(_ phase:CheckPhase)->(MetalWindow,MetalWindow)? {
        let g=group(phase)
        guard let step=plan.steps.firstIndex(of:phase),
              g.count==(plan.edges[step+1]-plan.edges[step])/2,
              let first=g.first,first.duty==85,
              g.allSatisfy({$0.workers==first.workers && $0.duty==first.duty &&
                            $0.batches>0 && $0.timed>0 && $0.phase==phase && $0.asleep==first.asleep})
        else {return nil}
        let a=MetalWindow(Array(g.prefix(30))), b=MetalWindow(Array(g.suffix(30)))
        return a.usable && b.usable ? (a,b):nil
    }

    private func timingSection()->String {
        let phases:[CheckPhase]=plan == .graphics ? [.gpu,.mixed]:[.mixed]
        guard rows.contains(where:{$0.timed>0}) else {
            return "<p>本次无逐批 Metal 时间戳，无法区分 GPU 执行与程序等待。</p>"
        }
        var lines="",notes=""
        func percent(_ a:Double,_ b:Double)->String {
            guard a>0,b>=0 else {return "—"}
            return String(format:"%+.1f%%",(b/a-1)*100)
        }
        func signed(_ x:Double)->String {String(format:"%+.1f",x)}
        for phase in phases {
            let g=group(phase)
            let all=MetalWindow(g)
            guard !g.isEmpty else {continue}
            let windows=[("首分钟",Array(g.prefix(30))),("末分钟",Array(g.suffix(30))),("全段",g)]
            for (part,chunk) in windows {
                if part != "全段" && (g.count < 60 || matchedWindows(phase)==nil) {continue}
                let w=MetalWindow(chunk)
                let fields=[number(w.speed),number(w.execution),number(w.other),number(w.pacing),
                            w.mode.map{"P\($0)"} ?? "—",number(chunk.mean(\.gpuW)),number(chunk.mean(\.peak))]
                lines+="<tr><th>\(phase.title) · \(part)</th><td>"+fields.joined(separator:"</td><td>")+"</td></tr>"
            }
            let states=Set(g.map(\.asleep))
            let display=states.count>1 ? "屏幕状态有变化" : (states.first==1 ? "熄屏" : states.first==0 ? "亮屏":"未逐行记录屏幕状态")
            let timed="\(display)，有效计时 \(number(all.timed,"",0)) / \(number(all.total," 批",0))。"
            guard let (a,b)=matchedWindows(phase) else {
                notes+="<p>\(phase.title)　\(timed)记录不足或测试条件有变，略过首尾比较。</p>"
                continue
            }
            let split=g.count/2
            let first=MetalWindow(Array(g.prefix(split))),last=MetalWindow(Array(g.suffix(split)))
            let speed=percent(a.speed,b.speed)
            let exec=percent(a.execution,b.execution)
            notes+="<p><b>\(phase.title)</b>　末分钟相对首分钟，批次速度 \(speed)，每批 GPU 执行用时 \(exec)。"
            notes+="每批用时变化分为 GPU 执行 \(signed(b.execution-a.execution)) μs、提交与等待等 \(signed(b.other-a.other)) μs、主动间隔 \(signed(b.pacing-a.pacing)) μs。"
            notes+="按前后半段比较，速度变化 \(percent(first.speed,last.speed))，执行用时变化 \(percent(first.execution,last.execution))。\(timed)</p>"
            if let state=all.mode {
                let left=g.prefix(split).filter{Int($0.state)==state}
                let right=g.suffix(split).filter{Int($0.state)==state}
                if left.count>=30 && right.count>=30 {
                    let before=MetalWindow(left),after=MetalWindow(right)
                    if before.usable && after.usable {
                        notes+="<p class=\"muted\">只选常见档位 P\(state) 占主导的区间，前半段 \(left.count) 个、后半段 \(right.count) 个。GPU 每批执行从 \(number(before.execution)) 变为 \(number(after.execution)) μs（\(percent(before.execution,after.execution))）。各区间内仍可能切换档位。</p>"
                    }
                }
            }
        }
        let displayStates=Set(rows.filter{$0.phase == .gpu || $0.phase == .mixed}.map(\.asleep))
        if plan == .graphics && (displayStates.count != 1 || displayStates.contains(-1)) {
            notes+="<p><b>两段屏幕状态不同或缺少记录。</b>请分别查看每段趋势，不把两段速度差归因于 CPU 负载。</p>"
        } else if plan == .graphics,complete,matchedWindows(.gpu) != nil,matchedWindows(.mixed) != nil {
            let a=MetalWindow(group(.gpu)),b=MetalWindow(Array(group(.mixed).prefix(240)))
            if a.usable && b.usable {
                notes+="<p><b>相同时长对照</b>　各取前 8 分钟，叠加 CPU 任务后批次速度变化 \(percent(a.speed,b.speed))，GPU 每批执行用时变化 \(percent(a.execution,b.execution))。两段先后执行，起始温度和其他程序可能不同。</p>"
            }
        }
        return """
        <section><h2>GPU 处理速度与每批耗时</h2>
        <div class="scroll"><table><thead><tr><th>负载 · 区间</th><th>批/秒</th><th>执行 μs</th><th>其他 μs</th><th>间隔 μs</th><th>常见档位</th><th>GPU W</th><th>芯片 °C</th></tr></thead>
        <tbody>\(lines)</tbody></table></div>\(notes)
        <p class="muted">执行取 Metal 命令缓冲区起止时间差。其他含命令构建、提交、排队、等待完成及线程调度。间隔为负载控制主动等待的实际时间。三项按有计时的批次数加权。每秒批次越多越快，执行耗时越短越快。首末分钟各 30 个区间，两端计时覆盖需达到 98%。</p>
        <p class="muted">每个采样区间只取 GPU 活跃时间最长的 P 档，表中显示最常见的档位。档位无法直接换算成实测 MHz。芯片温度取最高测点均值。利用率涵盖系统全部图形活动，速度变化不能单独证明热降频或硬件故障。</p></section>
        """
    }

    private func timingCharts()->String {
        guard rows.contains(where:{$0.timed>0}) else {return ""}
        let speedLimit=max(100,ceil(rows.high(\.batches)/200)*200)
        let durationLimit=max(100,ceil(max(rows.high(\.execution),rows.high(\.other),rows.high(\.pacing))/200)*200)
        let throughput=chart("Metal 处理速度","批/秒",speedLimit,[(\.batches,"每秒完成批次","#234eb0")])
        let split=chart("每批用时","μs",durationLimit,
            [(\.execution,"GPU 执行","#06767c"),(\.other,"提交与等待等","#c3480c"),(\.pacing,"主动间隔","#7152b4")])
        return throughput+split
    }

    private func observedRise(_ threshold: Double) -> String {
        guard let sample=rows.first(where:{$0.peak >= threshold}) else {
            return "采样中最高测点未达到 \(number(threshold,"°C"))。"
        }
        let reading = htmlEscape(String(sample.timestamp.dropFirst(11).prefix(8)))
        let heat = ["正常","轻度升温","较高","严重"][sample.heat]
        return "\(reading) 首次采到 \(number(threshold,"°C")) 以上，处于\(sample.phase.title)阶段。最高测点 \(number(sample.peak,"°C"))，测点中位数 \(number(sample.median,"°C"))，整机 CPU \(number(sample.cpu,"%"))，GPU \(number(sample.gpu,"%"))，估算整机功耗 \(number(sample.systemW," W"))，热状态\(heat)。"
    }

    private func demandNote() -> String {
        let initial=group(plan.steps[0])
        guard !initial.isEmpty else {return "没有基线记录。"}
        let a=initial.mean(\.target1), b=initial.mean(\.target2)
        guard let start=rows.first(where:{$0.target1>a+300 && $0.target2>b+300}) else {
            return "未观察到两只风扇目标同时比基线高 300 RPM。"
        }
        let follow=rows.first { r in
            r.elapsed>=start.elapsed && r.target1>a+300 && r.target2>b+300 &&
                abs(r.fan1-r.target1)<=max(300,0.15*r.target1) &&
                abs(r.fan2-r.target2)<=max(300,0.15*r.target2)
        }
        let time=htmlEscape(String(start.timestamp.dropFirst(11).prefix(8)))
        let response=follow.map{"约 "+number($0.elapsed-start.elapsed," 秒",0)+" 后，两只风扇均在跟随容差内。"} ?? "未观察到两只风扇同时跟上目标。"
        return "\(time) 首次观察到两路目标都提高到基线以上，要求 \(number(start.target1,"",0)) / \(number(start.target2," RPM",0))。"+response
    }

    private func fanNote(_ id: Int, _ actual: KeyPath<CheckRow, Double>,
                         _ target: KeyPath<CheckRow, Double>) -> String {
        var streak = 0, longest = 0
        var maximumError: Double = 0
        let initial = group(plan.steps[0]).mean(target)
        var raised = 0, tracked = 0
        for x in rows {
            let a = x[keyPath: actual], t = x[keyPath: target]
            guard a >= 0 && t >= 0 else { streak = 0; continue }
            if t >= 1000 && t > initial + 300 {
                raised += 1
                maximumError = max(maximumError,abs(a-t))
                if abs(a-t) <= max(300,t*0.15) { tracked += 1 }
            }
            streak = (t >= 1000 && a < t*0.7) ? streak+1 : 0
            longest = max(longest,streak)
        }
        let track = raised == 0 ? "缺少提速样本，无法评价提速响应。" :
            "目标提速后，\(tracked) / \(raised) 次采样跟随目标。最大瞬时偏差 \(number(maximumError," RPM",0))。"
        let flag = longest >= 8 ? "有连续 \(longest) 次低于目标的 70%，建议复查。" : ""
        return "<p><b>风扇 \(id)</b>　实际最高 \(number(rows.high(actual)," RPM",0))，目标最高 \(number(rows.high(target)," RPM",0))。\(track)\(flag)</p>"
    }

    private func performance() -> String {
        let active = group(.cpu).filter { $0.workers > 0 && $0.packets > 0 }
        let byCount: [Double:[CheckRow]] = Dictionary(grouping:active) { $0.workers }
        var matched = [CheckRow]()
        for bucket in byCount.values {
            if bucket.count > matched.count ||
                (bucket.count == matched.count && bucket[0].workers > matched[0].workers) {
                matched = bucket
            }
        }
        let mixed = group(.mixed)
        let gpu = mixed.filter { $0.batches > 0 }
        let gpuText = "混合阶段有 \(gpu.count) 个区间实际完成 Metal 计算，平均 \(number(gpu.mean(\.batches))) 批/秒。"
        guard matched.count >= 60, let start=matched.first, let end=matched.last else {
            return "相同工作线程数下的首尾样本不足，不能判断持续速度。"+gpuText
        }
        let a=Array(matched.prefix(30)).mean(\.packets), b=Array(matched.suffix(30)).mean(\.packets)
        let diff = String(format:"%+.1f%%",(b/a-1)*100)
        return "CPU 使用 \(Int(start.workers)) 个工作线程时（第 \(Int(start.elapsed)) 至 \(Int(end.elapsed)) 秒内共 \(matched.count) 次），前段 \(number(a,"",0)) 包/秒，后段 \(number(b,"",0)) 包/秒，变化 \(diff)。"+gpuText
    }

    private func graphicsSpeed() -> String {
        let group=group(.mixed)
        guard group.count==300, let first=group.first,group.allSatisfy({$0.asleep==first.asleep}),
              first.duty>0, first.workers>0,
              group.allSatisfy({$0.duty==first.duty && $0.workers==first.workers && $0.batches>0})
        else {return "混合负载样本不足或测试条件有变，不能直接比较首尾速度。"}
        let begin=Array(group.prefix(30)), end=Array(group.suffix(30))
        let a=begin.mean(\.batches), b=end.mean(\.batches)
        let diff=String(format:"%+.1f%%",(b/a-1)*100)
        return "混合负载首末分钟，Metal 从 \(number(a)) 变为 \(number(b)) 批/秒（\(diff)），GPU 利用率从 \(number(begin.mean(\.gpu),"%")) 变为 \(number(end.mean(\.gpu),"%"))，GPU 估算功耗从 \(number(begin.mean(\.gpuW)," W")) 变为 \(number(end.mean(\.gpuW)," W"))。系统调度、功耗策略、其他图形任务都可能影响批次速度，仅据此不能判断硬件故障。"
    }

    private func coolingNote() -> String {
        let recovery=group(.recovery)
        guard !recovery.isEmpty else {return "没有降温阶段记录。"}
        let normal=recovery.first(where:{$0.heat == 0})
        let stop=Double(plan.edges[4])
        let response=rows.allSatisfy{$0.heat==0} ? "全程系统热状态正常。" :
            (normal.map { "停止负载后约 \(Int(($0.elapsed-stop).rounded())) 秒首次记录到正常热状态。" } ?? "降温阶段尚未记录到正常热状态。")
        let end=recovery.filter{$0.elapsed>Double(plan.duration-59)}
        let activity=recovery.filter{$0.cpu >= 10}.count
        return response+"降温期间有 \(activity) 次整机 CPU 占用达到 10% 或以上，末分钟 CPU 平均值 \(number(end.mean(\.cpu),"%"))。测试线程已停止工作，其他应用、显示和环境仍会影响回落。"
    }

    private func chart(_ title: String, _ unit: String, _ maxY: Double,
                       _ series: [(KeyPath<CheckRow, Double>,String,String)]) -> String {
        let width=920.0, h=148.0
        let duration=Double(plan.duration)
        func pos(_ elapsed: Double) -> Double { 52+elapsed/duration*width }
        var plot = ""
        for i in 0...4 {
            let yy=12+h*Double(i)/4
            let val=Int((maxY*(1-Double(i)/4)).rounded())
            plot += #"<line x1="52" x2="972" y1="\#(yy)" y2="\#(yy)" class="grid"/><text x="44" y="\#(yy+4)" text-anchor="end">\#(val)</text>"#
        }
        for sec in plan.edges {
            let x=pos(Double(sec))
            plot += #"<line x1="\#(x)" y1="12" x2="\#(x)" y2="160" class="grid"/><text x="\#(x)" y="181" text-anchor="middle">\#(sec/60)</text>"#
        }
        var legend=""
        for (field,label,color) in series {
            var path = "", started=false, lastTime = -1.0
            for r in rows {
                let n=r[keyPath:field]
                if n<0 { started=false; continue }
                let pen = started && r.elapsed-lastTime < 5 ? "L":"M"
                let xx=pos(r.elapsed), yy=12+(1-min(n/maxY,1))*h
                path += pen+String(format:"%.1f,%.1f",xx,yy)
                started=true;lastTime=r.elapsed
            }
            let dash = label.contains("目标") ? "stroke-dasharray=\"5 4\"" : ""
            plot += #"<path fill="none" stroke="\#(color)" stroke-width="1.8" \#(dash) d="\#(path)"/>"#
            legend += "<span style=\"color:\(color)\">\(label)</span>"
        }
        return """
        <section class="trend"><h3>\(title) · \(unit)</h3><div class="legend">\(legend)<span>时间（分钟）</span></div>
        <svg viewBox="0 0 1000 190" role="img" aria-label="\(title)随时间变化">\(plot)</svg></section>
        """
    }

    func write(to folder: URL) throws -> URL {
        guard let first=rows.first, let last=rows.last else { throw CocoaError(.fileReadCorruptFile) }
        let c = complete
        let heading = c ? "五阶段已记录" : "测试未完整结束"
        let peak = rows.max { $0.peak < $1.peak }!
        let high = rows.map(\.heat).max() ?? 0
        let heatLabel = ["正常","轻度升温","较高","严重"][high]
        let startDate = htmlEscape(first.timestamp)
        let endDate = htmlEscape(last.timestamp)
        let baseline = group(plan.steps[0]).filter { $0.elapsed > Double(plan.edges[1]-59) }.mean(\.peak)
        let tail = group(.recovery).filter { $0.elapsed > Double(plan.duration-59) }.mean(\.peak)
        let delta = baseline>0 && tail>0 && c ? String(format:"%+.1f°C",tail-baseline) : "—"
        let tags = (plan == .graphics ? [1,3,5]:[1,5,10]).map { minute -> String in
            let time = Double(plan.edges[4]+minute*60)
            let window = group(.recovery).filter { $0.elapsed > time-9 && $0.elapsed <= time+1 }
            return "\(minute) 分钟 \(number(window.mean(\.peak),"°C"))"
        }.joined(separator:"　·　")
        let stageRows = plan.steps.map { p -> String in
            let g = group(p)
            let stats = [number(g.mean(\.peak)),number(g.high(\.peak)),number(g.mean(\.median)),
                         number(g.mean(\.cpu)),number(g.mean(\.gpu)),number(g.high(\.fan1),"",0),
                         number(g.high(\.fan2),"",0),number(g.mean(\.systemW)),number(g.mean(\.cpuW)),number(g.mean(\.gpuW))]
            return "<tr><th>\(p.title)</th><td>\(g.count)</td><td>"+stats.joined(separator:"</td><td>")+"</td></tr>"
        }.joined()
        let tempChart = chart("芯片温度","°C",max(100,ceil(peak.peak/10)*10),[(\.peak,"最高测点","#c3480c"),(\.median,"测点中位数","#06767c")])
        let fansChart = chart("风扇转速","RPM",max(3000,ceil(max(rows.high(\.fan1),rows.high(\.fan2),rows.high(\.target1),rows.high(\.target2))/1000)*1000),
            [(\.fan1,"风扇 1","#015b98"),(\.fan2,"风扇 2","#a33d78"),(\.target1,"目标 1","#5d96cb"),(\.target2,"目标 2","#d789ae")])
        let loadChart = chart("负载","%",100,[(\.cpu,"整机 CPU","#066986"),(\.gpu,"GPU 瞬时","#7152b4")])
        let wattsNote = rows.high(\.cpuW)<0 ? "本次没有可靠的 CPU 独立功耗读数。" : ""
        let shortfall = group(.cpu).filter { $0.workers > 0 && $0.packets > 0 }.count
        let mixed = group(.mixed).filter { $0.workers > 0 && $0.packets > 0 && $0.batches > 0 }.count
        let testPhases:[CheckPhase]=plan == .graphics ? [.gpu,.mixed]:[.cpu,.mixed]
        let effort = testPhases.map { phase -> String in
            let g=group(phase)
            guard !g.isEmpty else {return phase.title+"无记录"}
            let maxThreads=g.high(\.workers)
            let less=g.filter{$0.workers<maxThreads || (phase != .cpu && $0.duty < 85)}.count
            let prefix=phase == .gpu ? "单独 GPU 未加 CPU 计算线程":phase.title+" 最多 "+number(maxThreads,"",0)+" 个 CPU 计算线程"
            return prefix+"，较低负载 "+String(less)+"/"+String(g.count)+" 个区间"
        }.joined(separator:"。")
        let title=plan == .graphics ? "GPU 对照报告":"散热验机报告"
        let contextNote=context.isEmpty ? "" : "<p><b>复核说明</b>　"+htmlEscape(String(context.prefix(1600)))+"</p>"
        let cpuSection=plan == .graphics ? "" : """
        <h2>持续工作能力</h2><p>\(performance())</p>
        <p class="muted">CPU 阶段有 \(shortfall) 个区间完成计算，混合阶段有 \(mixed) 个区间同时完成 CPU 和 GPU 计算。速度取 CPU 阶段出现次数最多的有效线程数，各取最早和最晚 30 个采样区间。</p>
        """
        let html = """
        <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <title>脉温 · \(title)</title>
        <style>
        *{box-sizing:border-box}body{margin:0 auto;max-width:1100px;padding:32px 24px;color:#1b2c3d;font:15px/1.65 -apple-system,BlinkMacSystemFont,sans-serif;font-variant-numeric:tabular-nums}
        h1,h2,h3,p{margin:0 0 8px}h1{font-size:28px}h2{margin-top:26px;font-size:20px}h3{font-size:16px}small,.muted{color:#506073;font-size:13px}
        .head,.legend,.gridstat{display:flex;align-items:baseline;flex-wrap:wrap;gap:6px 20px}.head{justify-content:space-between;border-bottom:2px solid #16657a}
        .gridstat{padding:16px 20px;background:#eef6f7;margin:18px 0;justify-content:space-between;border-radius:12px}.big{font-size:23px;font-weight:650;display:block}
        .scroll{overflow:auto}table{font-size:13px;border-collapse:collapse;width:100%;white-space:nowrap}td,th{text-align:right;padding:8px 5px;border-bottom:1px solid #d9e0e4}th:first-child{text-align:left}
        .legend{font-size:13px;font-weight:550}svg{display:block;width:100%}text{fill:#546371;font-size:13px}.grid{stroke:#dbe1e6}section{break-inside:avoid}.trend{margin-top:24px}
        @media print{body{padding:0;font-size:12px}td,th{font-size:10px;padding:5px 3px}.trends{break-before:page}.scroll{overflow:visible}}
        </style>
        <header class="head"><h1>脉温 · \(title)</h1><b>\(heading)</b></header>
        <p class="muted">\(startDate) — \(endDate)　·　\(rows.count) 次采样　·　\(htmlEscape(status))</p>
        \(contextNote)
        <div class="gridstat"><div>最高测点峰值<strong class="big">\(number(peak.peak,"°C"))</strong></div><div>最重系统热状态<strong class="big">\(heatLabel)</strong></div><div>基线末分钟<strong class="big">\(number(baseline,"°C"))</strong></div><div>降温末分钟<strong class="big">\(number(tail,"°C"))</strong></div><div>相对基线<strong class="big">\(delta)</strong></div></div>
        <p>最高读数出现在\(peak.phase.title)阶段（\(htmlEscape(peak.timestamp))）。实测风扇 \(number(peak.fan1,"",0)) / \(number(peak.fan2," RPM",0))，当时目标 \(number(peak.target1,"",0)) / \(number(peak.target2," RPM",0))。</p>
        <p>\(observedRise(75))</p>
        <p>结束负载后的最高测点均值（各取前 10 秒）　\(tags)</p>
        <p class="muted">\(coolingNote())</p>
        \(timingSection())
        <h2>阶段对照</h2><div class="scroll"><table>
        <thead><tr><th>阶段</th><th>样本</th><th>平均 °C</th><th>峰值 °C</th><th>中位 °C</th><th>CPU %</th><th>GPU %</th><th>风扇 1</th><th>风扇 2</th><th>整机 W</th><th>CPU W</th><th>GPU W</th></tr></thead>
        <tbody>\(stageRows)</tbody></table></div>
        <p class="muted">平均和峰值按每次芯片最高测点计算，中位列为每次测点中位数的均值。CPU、GPU 和估算功耗取有效样本平均，风扇取阶段实际峰值 RPM。— 表示缺少有效数据。\(wattsNote)</p>
        <h2>风扇跟随</h2>
        <p>\(demandNote())</p>
        \(fanNote(1,\.fan1,\.target1))\(fanNote(2,\.fan2,\.target2))
        <p class="muted">仅统计目标至少 1000 RPM 且比基线均值高 300 RPM 以上的样本。跟随容差取目标的 15% 和 300 RPM 中的较大值。短时偏差可由启动和调速引起。</p>
        \(cpuSection)
        <p>\(graphicsSpeed())</p>
        <p>\(effort)。</p>
        <p class="muted">原始数据见同目录 samples.csv。测试采用保守的自适应减载，以上规则仅用于复查。芯片测点不代表外壳温度。本报告不能替代 Apple 诊断。</p>
        <div class="trends">\(timingCharts())\(tempChart)\(fansChart)\(loadChart)</div></html>
        """
        let output = folder.appendingPathComponent(Self.filename)
        try html.write(to: output, atomically: true, encoding: .utf8)
        return output
    }
}
#if REPORT
@main struct WriteReport {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory: true)
        let result = try CheckReport(directory:folder)
        print(try result.write(to:folder).path, result.rows.count, result.complete)
    }
}
#endif
