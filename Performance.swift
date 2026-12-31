import SwiftUI

struct PerformanceReading {
    struct Usage: Equatable {
        let used:Int
        let minutes:Int
        var spare:Int {100-used}
        var headline:String {tr("已用 \(used)% · 余量 \(spare)%","\(used)% used · \(spare)% spare")}
    }
    static let window=60
    static let minimum=10
    enum Basis:Equatable {
        case paired,cpu,gpu,insufficient

        var title:String {
            switch self {
            case .paired:return tr("CPU 与 GPU 同分钟的较高负载","Higher CPU/GPU load per matched minute")
            case .cpu:return tr("暂按 CPU 估算 · GPU 采样不足","CPU estimate · GPU samples pending")
            case .gpu:return tr("暂按 GPU 估算 · CPU 采样不足","GPU estimate · CPU samples pending")
            case .insufficient:return tr("等待 CPU 和 GPU 的有效采样","Waiting for matched CPU and GPU samples")
            }
        }
    }
    let cpu,gpu,overall:Usage?
    let basis:Basis
    let peak:Int?

    init(_ trail:DayTrail,now:Date=Date()) {
        let end=TrailMinute.key(now)
        let rows=trail.minutes.reversed().drop(while:{$0.id>=end})
            .prefix(while:{$0.id>=end-Self.window}).filter{$0.hasGap != true}
        func reading(_ values:[Double])->Usage? {
            let valid=values.filter{(0...100).contains($0)}.sorted()
            guard valid.count>=Self.minimum else{return nil}
            let rank=(valid.count*9+9)/10
            return Usage(used:Int(valid[rank-1].rounded()),minutes:valid.count)
        }
        cpu=reading(rows.compactMap{$0.load?.cpu})
        gpu=reading(rows.compactMap(\.gpuPeak))
        let sameMinute=rows.compactMap{row -> Double? in
            guard let cpu=row.load?.cpu,let gpu=row.gpuPeak,
                  (0...100).contains(cpu),(0...100).contains(gpu) else {return nil}
            return max(cpu,gpu)
        }
        peak=sameMinute.max().map{Int($0.rounded())}
        if let paired=reading(sameMinute) {overall=paired;basis = .paired}
        else if let cpu,gpu==nil {overall=cpu;basis = .cpu}
        else if let gpu,cpu==nil {overall=gpu;basis = .gpu}
        else {overall=nil;basis = .insufficient}
    }

    var coverage:String {
        guard let overall else {return basis.title}
        return basis.title+tr(" · \(overall.minutes) 个有效分钟"," · \(overall.minutes) valid minutes")
    }
}

struct PerformancePane:View {
    @ObservedObject var monitor:Monitor
    var openMemory:()->Void = {}
    var openCPU:()->Void = {}
    var close:()->Void
    var body:some View {
        let now=Date()
        let snapshot=PerformanceReading(monitor.trail,now:now)
        let live=LiveLoad(monitor.sample?.point,now:now)
        let tip=Tuning(monitor,now:now)
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                HStack {
                    Button(action:close) { Label(tr("返回","Back"),systemImage:"chevron.left") }
                    Spacer()
                    Button(tr("CPU 排名","CPU ranking"),action:openCPU)
                    Button(tr("内存排名","Memory ranking"),action:openMemory)
                }
                VStack(alignment:.leading,spacing:6){
                    HStack {
                        Text(tr("实时负载","Live load")).font(.headline)
                        Spacer()
                        Text(live.title).font(.headline)
                    }
                    if let v=live.value {ProgressView(value:Double(v),total:100).tint(.teal)}
                    Text("CPU "+(live.cpu.map{String($0)+"%"} ?? "—")+"   ·   GPU "+(live.gpu.map{String($0)+"%"} ?? "—")+tr("   ·   取两者较高值","   ·   Higher of the two")).font(.caption)
                    Divider()
                    Label(tr("优化建议","Suggestions"),systemImage:"lightbulb").font(.headline)
                    Text(tip.title).fontWeight(.medium)
                    Text(verbatim:tip.detail).font(.callout).foregroundStyle(.secondary)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.teal.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                ComparisonView(monitor:monitor)
                Divider()
                HStack {
                    Text(tr("近 60 分钟 · 历史峰值","Last hour · Peaks")).font(.headline)
                    Spacer()
                    Text(snapshot.peak.map{String($0)+"%"} ?? "—").font(.headline)
                }
                Text(tr("较高负载（P90） ","High load (P90) ")+(snapshot.overall.map{String($0.used)+"%"} ?? "—"))
                Text(snapshot.coverage).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("CPU P90  "+(snapshot.cpu.map{String($0.used)+"%"} ?? "—"))
                    Spacer()
                    Text("GPU P90  "+(snapshot.gpu.map{String($0.used)+"%"} ?? "—"))
                }.font(.callout)
                Text(tr("峰值取已结束、无已知断档的同分钟 CPU 和 GPU 最高读数。P90 是每分钟峰值的第 90 百分位，至少需 10 分钟。余量只反映计算负载，不能预测可提速多少。","Peak uses matched, completed minutes without known gaps. P90 uses minute peaks and needs 10 valid minutes. Spare capacity does not predict speedup."))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(16).fixedSize(horizontal:false,vertical:true)
        }
    }
}
