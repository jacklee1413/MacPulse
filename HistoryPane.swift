import SwiftUI

struct Rankings: View {
    let top:TopApps
    var body:some View {
        VStack(spacing:4) {
            HStack {
                Text(tr("CPU 前三 · ","Top CPU · ")+clockText(top.at))
                Spacer()
                Text(tr("单核","1 core")).frame(width:62,alignment:.trailing)
                Text(tr("占整机","Total")).frame(width:60,alignment:.trailing)
                Text(tr("驻留内存","Memory")).frame(width:75,alignment:.trailing)
            }.font(.caption).foregroundStyle(.secondary)
            ForEach(top.rows.indices,id:\.self) { i in
                let row=top.rows[i]
                HStack {
                    Text(ui(processLabel(row.name))).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(fmt(row.cpu,"%")).frame(width:62,alignment:.trailing)
                    Text(CPUScale.system.shareText(row.cpu)).foregroundStyle(.teal)
                        .frame(width:60,alignment:.trailing)
                    Text(size(row.mb)).frame(width:75,alignment:.trailing)
                }.font(.callout)
            }
        }.lineLimit(1).minimumScaleFactor(0.8)
    }
}

struct HistoryPane: View {
    @ObservedObject var monitor:Monitor
    @State private var cpuMode=false
    @State private var cursor:Int?
    @State private var followPeak=true
    private var trail:DayTrail {monitor.trail}
    private var end:Int {trail.end ?? TrailMinute.key(Date())}
    private var start:Int {end-DayTrail.capacity+1}
    private var key:Int {
        let focus=cursor ?? (followPeak ? trail.maximum(cpuMode)?.id : nil) ?? end
        return max(start,min(focus,end))
    }
    private var moment:TrailMoment? {
        let selected=key
        return trail.minutes.last(where:{$0.id==selected})?.moment(cpuMode)
    }
    private var color:Color {cpuMode ? .teal:.orange}

    private func stamp(_ id:Int) -> String {
        clockText(Date(timeIntervalSince1970:Double(id)*60),seconds:false)
    }
    private var chart: some View {
        GeometryReader { geo in
            let width=max(geo.size.width,1)
            let height=geo.size.height
            let points=trail.minutes
            let span=CGFloat(DayTrail.capacity)
            let offset=start
            let position=key
            let cpu=cpuMode
            let selected=moment?.value(cpuMode:cpu)
            let tint=color
            let ceiling=cpu ? 100.0 : max(100,(points.compactMap{$0.heat?.temperature}.max() ?? 0).rounded(.up))
            Canvas { context, _ in
                // Take the largest reading in each pixel. A line would bridge sleep gaps.
                var columns=Array(repeating:-1.0,count:max(1,Int(width.rounded(.up))))
                for minute in points {
                    guard let value=minute.moment(cpu)?.value(cpuMode:cpu) else {continue}
                    let x=Int(CGFloat(minute.id-offset)*width/span)
                    if columns.indices.contains(x) {columns[x]=max(columns[x],value)}
                }
                for i in 0...4 {
                    let x=width*CGFloat(i)/4
                    context.fill(Path(CGRect(x:x,y:0,width:1,height:height)),with:.color(.secondary.opacity(0.18)))
                }
                for i in columns.indices where columns[i]>=0 {
                    let h=max(2,height*CGFloat(columns[i]/ceiling))
                    let box=CGRect(x:CGFloat(i),y:height-h,width:1,height:h)
                    context.fill(Path(box),with:.color(tint.opacity(0.82)))
                }
                let x=min(width-1,CGFloat(position-offset)*width/span)
                context.fill(Path(CGRect(x:x,y:0,width:1,height:height)),with:.color(.primary.opacity(0.7)))
                if let selected {
                    let y=height*(1-CGFloat(selected/ceiling))
                    let marker=Path(ellipseIn:CGRect(x:x-3.5,y:y-3.5,width:7,height:7))
                    context.fill(marker,with:.color(tint))
                    context.stroke(marker,with:.color(.primary),lineWidth:1.5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { value in
                let minute=Int((value.location.x/width*span).rounded(.down))
                cursor=offset+max(0,min(DayTrail.capacity-1,minute))
            })
            .accessibilityLabel(tr("过去 24 小时，每分钟峰值","Last 24 hours, one peak per minute"))
            .accessibilityValue(stamp(key))
            .accessibilityAdjustableAction { direction in
                let forward=direction == .increment
                if let next=trail.adjacent(key,forward:forward,cpuMode:cpuMode) {cursor=next}
            }
        }.frame(height:68)
            .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:6))
    }

    private func step(_ forward:Bool) -> some View {
        let next=trail.adjacent(key,forward:forward,cpuMode:cpuMode)
        return Button {cursor=next} label:{
            Image(systemName:forward ? "chevron.right":"chevron.left")
        }.disabled(next == nil)
            .accessibilityLabel(forward ? tr("下一条","Next reading"):tr("上一条","Previous reading"))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                if monitor.expanding {ProgressView().controlSize(.small)}
                Picker(tr("每分钟峰值","Minute peak"),selection:$cpuMode) {
                    Text(tr("温度","Temperature")).tag(false)
                    Text(tr("整机 CPU","Total CPU")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:202)
                Spacer()
                Button(tr("最高","Peak")) {cursor=nil;followPeak=true}
                    .foregroundStyle(cursor==nil && followPeak ? color:Color.primary)
                    .disabled(trail.maximum(cpuMode)==nil)
                Button(tr("最新","Latest")) {cursor=nil;followPeak=false}
                    .foregroundStyle(cursor==nil && !followPeak ? color:Color.primary)
            }
            VStack(spacing:3) {
                chart
                HStack {
                    Text(stamp(start));Spacer();Text(stamp(start+360));Spacer()
                    Text(stamp(start+720));Spacer();Text(stamp(start+1080));Spacer();Text(stamp(end))
                }.font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing:6) {
                step(false)
                Text(moment.map{clockText($0.at,day:true)} ?? stamp(key))
                    .fontWeight(.medium)
                step(true)
                Spacer()
                if let m=moment {
                    Text(temp(m.temperature)).foregroundStyle(.orange)
                    Text("CPU "+fmt(m.cpu,"%")).foregroundStyle(.teal)
                    Text("GPU "+fmt(m.gpu,"%",digits:0))
                }
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.78).controlSize(.small)
            if let m=moment {
                if !m.fans.isEmpty {
                    Text(tr("风扇实际 / 目标 · ","Fan actual / target · ")+m.fans.map{rpm($0.actual)+" / "+rpm($0.target)}.joined(separator:"   ·   ")+" RPM")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let top=m.top {Rankings(top:top)}
                else {Text(tr("该时刻没有同步的应用数据。","No matching app sample.")).foregroundStyle(.secondary)}
            } else {
                Text(tr("该分钟没有有效读数，可用左右键查看附近记录。","No reading this minute. Use the arrows to find a nearby sample."))
                    .foregroundStyle(.secondary).frame(minHeight:54)
            }
            Text(monitor.trailUnavailable
                ? tr("历史文件不可用，旧数据已保留。当前记录可能无法保存。","History file unavailable. New readings may not be saved.")
                : tr("拖动选分钟，左右按钮逐条看。空白表示缺测。应用排名仅供排查，不能确定热源。","Drag to select a minute. Gaps indicate missing readings. App rankings alone cannot establish the cause."))
                .foregroundStyle(monitor.trailUnavailable ? Color.orange:Color.secondary)
                .font(.caption).fixedSize(horizontal:false,vertical:true)
        }
    }
}
