import AppKit
import Combine
import ServiceManagement

// Small independent backing images keep clock ticks from redrawing the plot
// and prevent transient GPU work surfaces in the default drawing path.
@MainActor class RasterView:NSView {
    func paint(_ rect:NSRect) {}
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder:NSCoder){fatalError()}
    override var wantsUpdateLayer:Bool {true}
    override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();needsDisplay=true}
    override func updateLayer() {
        autoreleasepool {
            let area=bounds
            guard area.width>0,area.height>0 else{return}
            let scale=min(2,window?.backingScaleFactor ?? 2)
            guard let bitmap=CGContext(data:nil,width:Int(ceil(area.width*scale)),height:Int(ceil(area.height*scale)),
                        bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else {return}
            bitmap.scaleBy(x:scale,y:-scale)
            bitmap.translateBy(x:-area.minX,y:-area.maxY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=NSGraphicsContext(cgContext:bitmap,flipped:true)
            paint(area)
            NSGraphicsContext.restoreGraphicsState()
            layer?.contentsScale=scale
            layer?.contents=bitmap.makeImage()
        }
    }
}

@MainActor private final class DashboardStrip:RasterView {
    weak var owner:Dashboard?
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func paint(_ rect:NSRect) {
        NSGraphicsContext.current?.cgContext.translateBy(x:0,y:-frame.minY)
        owner?.paint(frame)
    }
}

// Dates, never array indices, own selection.
@MainActor final class TemperatureGraph:RasterView {
    override var isFlipped:Bool {true}
    var data=ThermalWindow(values:[],combined:false)
    var minutes=5
    var end=Date()
    var selected:Date?
    var selectPoint:((Date?)->Void)?
    var inks:[NSColor] {data.combined ? [.systemOrange,.systemTeal]:Dashboard.inks}
    var fields:[(String,KeyPath<Point,Double?>)] {
        data.combined ? [(tr("最高","Peak"),\.usablePeak),(tr("中位","Median"),\.usableMedian)] :
          [("CPU",\.cpuMean),("GPU",\.gpuMean),(tr("电池","Battery"),\.batteryMean)]
    }
    var origin:Date {end.addingTimeInterval(-Double(minutes*60))}
    var plotWidth:CGFloat {max(1,bounds.width-34)}
    func select(_ x:CGFloat) {
        let stamp=origin.addingTimeInterval(Double(minutes*60)*min(1,max(0,(x-28)/plotWidth)))
        selectPoint?(data.nearest(stamp))
    }
    override func mouseDown(with e:NSEvent){select(convert(e.locationInWindow,from:nil).x)}
    override func mouseDragged(with e:NSEvent){mouseDown(with:e)}
    override var mouseDownCanMoveWindow:Bool {false}
    func update(_ window:ThermalWindow,_ time:Date,_ span:Int,_ focus:Date?) {
        data=window;end=time;minutes=span;selected=focus
        setAccessibilityElement(true);setAccessibilityRole(.image)
        setAccessibilityLabel(tr("温度趋势，近 \(span) 分钟","Temperature trend, last \(span) minutes"))
        setAccessibilityValue(fields.map{ name,key in name+" "+temp(window.values.compactMap{$0[keyPath:key]}.max() ?? -1)}.joined(separator:", "))
        needsDisplay=true
    }
    override func paint(_ rect:NSRect) {
        let points=data.values,series=fields,colors=inks
        var lo=20.0,hi=80.0,found=false
        for (_,key) in series {
            for p in points {if let v=p[keyPath:key] {lo=min(lo,floor(v/20)*20);hi=max(hi,ceil((v+2)/20)*20);found=true}}
        }
        let w=plotWidth,h=max(1,bounds.height-25),start=origin,span=Double(minutes*60)
        func x(_ t:Date)->CGFloat {28+w*t.timeIntervalSince(start)/span}
        func y(_ v:Double)->CGFloat {6+h*(hi-v)/(hi-lo)}
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:10),.foregroundColor:NSColor.secondaryLabelColor]
        func caption(_ s:String,_ px:CGFloat,_ py:CGFloat,_ align:CGFloat){
            let label=s as NSString
            label.draw(at:NSPoint(x:px-label.size(withAttributes:attrs).width*align,y:py-6),withAttributes:attrs)
        }
        for t in stride(from:lo,through:hi,by:20) {
            NSColor.separatorColor.setFill()
            NSRect(x:28,y:y(t),width:w,height:0.5).fill()
            caption(fmt(t,digits:0),22,y(t),1)
        }
        for i in 0...4 {
            let ratio=Double(i)/4
            let label=i==4 ? tr("现在","Now"):clockText(start.addingTimeInterval(span*ratio),seconds:minutes==5)
            caption(label,28+w*ratio,bounds.height-7,i==0 ? 0:(i==4 ? 1:0.5))
        }
        if let selected,selected>=start,selected<=end {
            NSColor.secondaryLabelColor.setFill()
            NSRect(x:x(selected),y:1,width:1,height:h+10).fill()
        }
        for (i,pair) in series.enumerated(){
            let path=NSBezierPath(),ink=colors[i]
            ink.set();path.lineWidth=1.8;path.lineJoinStyle = .round;path.lineCapStyle = .round
            var prior:Date?,last:NSPoint?,single=false,highlight:NSPoint?
            func dot(_ p:NSPoint,_ r:CGFloat){NSBezierPath(ovalIn:NSRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2)).fill()}
            for p in points {
                guard let value=p[keyPath:pair.1] else {
                    if single,let last {dot(last,2.5)}
                    prior=nil;last=nil;single=false;continue
                }
                let pos=NSPoint(x:x(p.at),y:y(value))
                if selected==p.at {highlight=pos}
                if let prior,p.at.timeIntervalSince(prior)<=15 {path.line(to:pos);single=false}
                else {
                    if single,let last {dot(last,2.5)}
                    path.move(to:pos);single=true
                }
                prior=p.at;last=pos
            }
            path.stroke()
            if let last {dot(last,2.5)}
            if let highlight {dot(highlight,5);NSColor.windowBackgroundColor.setFill();dot(highlight,2)}
        }
        if !found {caption(tr("暂无读数","No readings"),bounds.midX,bounds.midY,0.5)}
    }
}

// The first details page shares the menu's live monitor. Only deeper tabs
// request the independent SwiftUI viewer and its model snapshot.
@MainActor final class Dashboard:NSView {
    private var strips=[DashboardStrip]()
    private func invalidate(_ index:Int?=nil) {
        for (i,v) in strips.enumerated() where index==nil || i==index {v.needsDisplay=true}
    }
    override var wantsUpdateLayer:Bool {true}
    override func updateLayer(){layer?.backgroundColor=NSColor.windowBackgroundColor.cgColor}
    static let dimensions=NSSize(width:478,height:696)
    override var isFlipped:Bool {true}
    static var inks:[NSColor] {
        let dark=NSAppearance.currentDrawing().bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        return dark ? [.systemMint,.systemCyan,.systemOrange,.systemPurple] :
            [NSColor(srgbRed:0,green:0.46,blue:0.51,alpha:1),.systemBlue,
             NSColor(srgbRed:0.76,green:0.34,blue:0.02,alpha:1),.systemIndigo]
    }
    let graph=TemperatureGraph(frame:NSRect(x:18,y:374,width:442,height:93))
    private let m:Monitor
    private var tokens=Set<AnyCancellable>()
    private var actions=[()->Void]()
    private var zone=NSSegmentedControl(),duration=NSSegmentedControl()
    private var leader=NSButton(),peak=NSButton(),back=NSButton(),ranking=NSButton(),mark=NSButton(),pressure=NSButton()
    private var login=NSButton(),note=NSButton()
    private var selected:Date?
    private var marked=false
    private var pop:NSPopover?
    var navigate:((String)->Void)?
    required init?(coder:NSCoder){fatalError()}
    @discardableResult private func button(_ title:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ style:Bool=true,_ f:@escaping ()->Void)->NSButton {
        let b=NSButton(title:title,target:self,action:#selector(act(_:)))
        b.tag=actions.count;actions.append(f)
        b.bezelStyle = .rounded;b.isBordered=style
        b.font=NSFont.systemFont(ofSize:12,weight:style ? .regular:.medium)
        b.frame=NSRect(x:x,y:y,width:w,height:28)
        b.cell?.lineBreakMode = .byTruncatingMiddle
        addSubview(b);return b
    }
    @objc private func act(_ sender:NSButton){actions[sender.tag]()}
    private func segments(_ labels:[String],_ x:Int,_ y:Int,_ w:Int,_ action:Selector)->NSSegmentedControl {
        let c=NSSegmentedControl(labels:labels,trackingMode:.selectOne,target:self,action:action)
        c.segmentDistribution = .fillEqually;c.selectedSegment=0;c.font = .systemFont(ofSize:12)
        c.frame=NSRect(x:x,y:y,width:w,height:26)
        addSubview(c);return c
    }
    @objc private func change(_ sender:NSSegmentedControl){selected=nil;refresh()}
    @objc private func pane(_ sender:NSSegmentedControl){
        guard Pane.allCases.indices.contains(sender.selectedSegment) else{return}
        let pane=Pane.allCases[sender.selectedSegment]
        if pane != .heat {navigate?(pane.rawValue)}
    }
    private func info(_ b:NSButton,_ text:String) {
        pop?.close()
        let p=NSPopover(),controller=NSViewController()
        let field=NSTextField(wrappingLabelWithString:text)
        field.font = .systemFont(ofSize:13);field.preferredMaxLayoutWidth=308
        field.frame=NSRect(x:14,y:14,width:308,height:ceil(field.fittingSize.height)+6)
        controller.view=NSView(frame:NSRect(x:0,y:0,width:336,height:field.frame.height+28))
        controller.view.addSubview(field);p.contentViewController=controller;p.behavior = .transient
        pop=p;p.show(relativeTo:b.bounds,of:b,preferredEdge:.minY)
    }
    private func clockInfo(_ t:ClockTracker,_ sender:NSButton) {
        let r=t.reading
        var text=t.chip == .cpu ? tr("CPU 均频按各档活跃时间加权。仅统计系统限频信号，轻载降档不计。信号可能源自功耗限制，不能单独证明过热。≥ 表示重叠信号的时间下限。","CPU clocks are weighted by active time. Power limits may trigger a signal. This alone cannot establish overheating. ≥ indicates a lower bound for overlapping signals."):
            tr("GPU 均频按各档活跃时间加权。热管理计数增加才计为热降频，空闲和轻载降档不计入。","GPU clocks are weighted by active time. Only thermal counter increases count as throttling. Idle and low-power states are excluded.")
        if let value=r.limited {text+="\n\n"+fmt(r.interval,tr(" 秒内触发 "," s • "))+displayDuration(value,r.upper,detail:true)}
        if let g=r.recent {text+="\n"+clockText(g.through,day:true)+" · "+displayDuration(g.seconds,g.upperSeconds,detail:true)}
        text+="\n"+tr("本次启动累计 ","Session total ")+displayDuration(r.total,r.totalUpper,detail:true)
        text+="\n"+tr("最近一段可来自上次运行，详见记录。","Last run may predate launch. See Events.")
        if r.gaps {text+="\n"+tr("采样缺口未计入。","Sampling gaps were excluded.")}
        info(sender,text)
    }
    @objc private func saveNote(_ sender:NSMenuItem){
        guard let label=sender.representedObject as? String else{return}
        m.mark(label);marked=true;invalidate(3)
        DispatchQueue.main.asyncAfter(deadline:.now()+4){[weak self] in self?.marked=false;self?.invalidate(3)}
    }
    private func notes(){
        let menu=NSMenu()
        for part in ["键盘区","底壳中上部","掌托"] {
            let sub=NSMenu()
            for feeling in ["不明显","偏暖","有点烫","烫得不适"] {
                let item=sub.addItem(withTitle:ui(feeling),action:#selector(saveNote(_:)),keyEquivalent:"")
                item.target=self;item.representedObject=part+" · "+feeling
            }
            menu.addItem(withTitle:ui(part),action:nil,keyEquivalent:"").submenu=sub
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:note.bounds.height),in:note)
    }
    init(_ monitor:Monitor){
        m=monitor
        super.init(frame:NSRect(origin:.zero,size:Self.dimensions))
        wantsLayer=true
        layer?.cornerRadius=15
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Native buttons and selectors need no backing image beneath them.
        for (a,b) in [(0,155),(183,307),(341,374),(467,657)] as [(CGFloat,CGFloat)] {
            let part=DashboardStrip(frame:NSRect(x:0,y:a,width:478,height:b-a))
            part.owner=self;strips.append(part);addSubview(part)
        }
        let en=InterfaceLanguage.shared.english
        pressure=button("",191,5,133,false){ [weak self] in
            guard let self else{return}
            let advice=self.m.sample?.point.pressure?.advice ?? tr("暂时无法读取压力。","Pressure unavailable.")
            self.info(self.pressure,advice+tr("\n\n内存压力由 macOS 报告。高占用时也可以有足够余量。应用驻留内存可能重复统计共享页。","\n\nmacOS reports pressure. High usage can coexist with available memory. Resident sizes can double-count shared pages."))
        }
        button("✕",437,5,30,false){[weak self] in self?.window?.orderOut(nil)}.setAccessibilityLabel(tr("收起面板","Hide panel"))
        button(tr("24 小时记录","24h history"),8,34,120){[weak self] in self?.navigate?(Pane.day.rawValue)}
        mark=button(tr("记录卡顿","Mark slowdown"),209,34,127){[weak self] in
            self?.m.mark("卡顿");self?.navigate?(Pane.events.rawValue)
        }
        button(tr("优化与对比","Optimize"),338,34,133){[weak self] in self?.navigate?("performance")}
        leader=button("",12,155,454,false){[weak self] in self?.navigate?("cpu")}
        leader.alignment = .left;leader.toolTip=CPUScale.system.explanation
        for (i,t) in [m.processor,m.graphics].enumerated(){
            let b=button("ⓘ",432,i==0 ? 192:266,32,false){}
            b.setAccessibilityLabel(t.chip.rawValue+tr(" 频率和限频说明"," clock information"))
            actions[b.tag]={[weak self,weak b] in if let b {self?.clockInfo(t,b)}}
        }
        _=segments(Pane.allCases.map{$0 == .trends ? tr("趋势","Trends"):ui($0.rawValue)},10,311,458,#selector(pane(_:)))
        zone=segments([tr("分区","Zones"),tr("综合","Chip")],14,344,109,#selector(change(_:)))
        if let p=m.sample?.point,p.cpuMean==nil,p.gpuMean==nil,p.batteryMean==nil {zone.selectedSegment=1}
        duration=segments([tr("5 分","5m"),tr("30 分","30m")],359,344,104,#selector(change(_:)))
        graph.selectPoint={[weak self] at in
            guard let self,self.selected != at else{return}
            self.selected=at;self.refresh()
        }
        graph.toolTip=tr("点击或拖动，查看同期读数与应用。","Click or drag to inspect readings and apps.")
        addSubview(graph)
        ranking=button("",16,467,330,false){[weak self] in
            guard let self,let t=self.selected,let top=self.m.recentTops[t] else{return}
            let rows=top.rows.map{processLabel($0.name)+"   "+CPUScale.system.shareText($0.cpu)+"   "+size($0.mb)}
            self.info(self.ranking,tr("CPU 前三 · 占整机 · 驻留内存","Top CPU · total share · RSS")+"\n"+rows.joined(separator:"\n"))
        }
        ranking.alignment = .left
        peak=button("",249,467,217){[weak self] in self?.selected=self?.graph.data.peak?.at;self?.refresh()}
        back=button(tr("返回实时","Go live"),351,467,113){[weak self] in self?.selected=nil;self?.refresh()}
        note=button(tr("标记体感 ▾","Add note ▾"),344,618,124){[weak self] in self?.notes()}
        button(tr("活动监视器","Activity Monitor"),7,659,121){ NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Utilities/Activity Monitor.app")) }
        button(en ? "中文":"EN",130,659,42,false){[weak self] in
            InterfaceLanguage.shared.select(english:!en);self?.navigate?("reload")
        }
        button(tr("提醒","Alerts"),174,659,62){[weak self] in self?.navigate?("alerts")}
        login=NSButton(checkboxWithTitle:tr("登录自启","At login"),target:self,action:#selector(toggleLogin))
        login.font = .systemFont(ofSize:12);login.frame=NSRect(x:245,y:659,width:104,height:28)
        addSubview(login);syncLogin()
        button(tr("退出脉温","Quit"),380,659,92){NSApp.terminate(nil)}
        // Both counters normally arrive together. Commit one clock strip.
        Publishers.Merge(m.processor.$reading.dropFirst(),m.graphics.$reading.dropFirst())
            .debounce(for:.milliseconds(100),scheduler:RunLoop.main)
            .sink{[weak self] _ in self?.invalidate(1)}.store(in:&tokens)
        refresh()
    }
    override func viewDidChangeEffectiveAppearance(){
        super.viewDidChangeEffectiveAppearance()
        needsDisplay=true;invalidate();graph.needsDisplay=true
    }
    private func syncLogin(){
        let s=LoginSettings.shared;s.refresh()
        login.state=s.enabled ? .on:.off
        login.title=s.needsApproval ? tr("允许登录项","Allow login"):tr("登录自启","At login")
        login.toolTip=ui(s.message)
    }
    @objc private func toggleLogin(){
        let s=LoginSettings.shared
        if s.needsApproval {SMAppService.openSystemSettingsLoginItems()}
        else {s.set(login.state == .on)}
        syncLogin()
        if !s.message.isEmpty {info(login,ui(s.message))}
    }
    private var stamp:Date?,appsStamp:Date?
    func updateIfChanged(){
        guard let s=m.sample else{return}
        if stamp != s.point.at || mark.isEnabled != (s.point.fresh(at:Date()) != nil) {refresh()}
        else if appsStamp != s.appsAt {
            if selected != nil {refresh()}
            else {appsStamp=s.appsAt;refreshLeader(s)}
        }
    }
    private func refreshLeader(_ s:Sample){
        if let item=s.cpuLeader {
            leader.title=tr("CPU 最高 ","Top CPU ")+clockText(s.appsAt)+"    "+String(processLabel(item.name).prefix(19)) +
                "     "+tr("单核 ","1 core ")+fmt(item.cpu,"%")+tr("     ≈ 占整机 ","     ≈ Total ")+CPUScale.system.shareText(item.cpu)+"   ›"
        } else {leader.title=tr("应用数据暂不可用","App readings unavailable")}
    }
    func refresh(){
        guard let s=m.sample else{return}
        let p=s.point,span=duration.selectedSegment==1 ? 30:5
        stamp=p.at;appsStamp=s.appsAt
        let data=ThermalWindow(values:m.last(Double(span*60)),combined:zone.selectedSegment==1)
        if let t=selected,!data.values.contains(where:{$0.at==t}) {selected=nil}
        graph.update(data,p.at,span,selected)
        pressure.title=tr("内存压力 · ","RAM · ")+(p.pressure.map{ui($0.title)} ?? "—")+" ⓘ"
        pressure.contentTintColor=p.pressure == .normal ? .systemGreen:(p.pressure == .critical ? .systemRed:.secondaryLabelColor)
        mark.isEnabled=p.fresh(at:Date()) != nil
        note.isEnabled=mark.isEnabled
        refreshLeader(s)
        ranking.isHidden=selected==nil;back.isHidden=ranking.isHidden
        peak.isHidden=selected != nil || data.peak==nil
        if let t=selected {
            let top=m.recentTops[t]?.rows.first
            ranking.title=clockText(t)+"   "+(top.map{processLabel($0.name)+"    "+CPUScale.system.shareText($0.cpu)+" ▾"} ?? tr("无同步应用数据","No aligned app sample"))
            ranking.isEnabled=top != nil
        } else if let best=data.peak,let v=data.high(best) {
            let name=data.combined ? "":(best.cpuMean==v ? "CPU ":(best.gpuMean==v ? "GPU ":tr("电池 ","Battery ")))
            peak.title=tr("回看 ","Review ")+name+tr("峰值 ","peak ")+temp(v)
        }
        let summary=[tr("CPU 均温 ","CPU mean ")+temp(p.cpuMean ?? -1),tr("GPU 均温 ","GPU mean ")+temp(p.gpuMean ?? -1),
                     tr("电池 ","Battery ")+temp(p.batteryMean ?? -1),tr("内存 ","Memory ")+fmt(p.memoryPercent ?? -1,"%")]
        setAccessibilityLabel(summary.joined(separator:", "))
        if selected==nil {
            toolTip="CPU  "+String(p.cpuSensors ?? 0)+tr(" 个测点 · 最高 "," sensors · peak ")+temp(p.cpuPeak ?? -1)
                + "\nGPU  "+String(p.gpuSensors ?? 0)+tr(" 个测点 · 最高 "," sensors · peak ")+temp(p.gpuPeak ?? -1)
                + tr("\n风道测点与风扇编号无对应关系。估算功耗来自不同来源，不能直接相加。","\nDuct readings are independent of fan numbers. Power estimates are not additive.")
        }
        invalidate(0);invalidate(2);invalidate(3)
    }
    fileprivate func paint(_ dirty:NSRect) {
        guard let s=m.sample else{return}
        let p=s.point,inks=Self.inks
        let grey=NSColor.secondaryLabelColor
        func text(_ value:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ pt:CGFloat=12,_ weight:NSFont.Weight = .regular,_ ink:NSColor = .labelColor,_ align:NSTextAlignment = .left){
            let area=NSRect(x:x,y:y,width:w,height:pt+6)
            guard area.intersects(dirty) else{return}
            let style=NSMutableParagraphStyle();style.alignment=align;style.lineBreakMode = .byTruncatingTail
            let font=NSFont.monospacedDigitSystemFont(ofSize:pt,weight:weight)
            (value as NSString).draw(in:area,withAttributes:[.font:font,.foregroundColor:ink,.paragraphStyle:style])
        }
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ color:NSColor,_ radius:CGFloat=10){
            let area=NSRect(x:x,y:y,width:w,height:h)
            if area.intersects(dirty) {color.setFill();NSBezierPath(roundedRect:area,xRadius:radius,yRadius:radius).fill()}
        }

        if dirty.minY==183 {
            for (i,t) in [m.processor,m.graphics].enumerated(){
                let y:CGFloat=i==0 ? 185:259,r=t.reading,c=inks[i]
                box(12,y,454,i==0 ? 69:46,c.withAlphaComponent(0.075))
                let cols=[t.chip.rawValue+tr(" 活跃均频"," clock"),(r.interval>0 ? fmt(r.interval,tr(" 秒","s"),digits:0)+" ":"")+(i==0 ? tr("限频信号","Limit"):tr("热降频","Throttle")),
                          r.detected ? tr("本段累计","Current run"):tr("最近一段","Last run"),tr("本次启动累计","Session total")]
                let nums=[ui(r.frequency),ui(r.status),r.recent.map{displayDuration($0.seconds,$0.upperSeconds)} ?? "—",r.observed>0 ? displayDuration(r.total,r.totalUpper):"—"]
                for j in 0..<4 {
                    let x=22+105*CGFloat(j)
                    text(cols[j],x,y+5,103,11,.regular,grey)
                    text(nums[j],x,y+22,103,13,.semibold,j==0 ? c:(j==1 ? (r.detected ? .systemOrange:c):.labelColor))
                }
                if i==0 {
                    let groups=[("性能核",r.cpu?.performanceCores,r.cpu?.performanceMHz),("超级核",r.cpu?.superCores,r.cpu?.superMHz)]
                    for (k,g) in groups.enumerated(){
                        let count=(g.1 ?? 0)>0 ? " × "+String(g.1 ?? 0):""
                        text(ui(g.0)+count+"    "+ui(g.2.map(ClockActivity.frequencyText) ?? "—"),22+210*CGFloat(k),46+y,208,11,.medium)
                    }
                }
            }
            return
        }
        if dirty.minY==0 {
            text(tr("脉温","HeatTrail"),14,9,79,15,.bold)
            text(tr("最高 ","Peak ")+temp(p.peak),95,12,99,12,.medium)
            text(tr("热状态 · ","Heat · ")+ui(thermalTitles[p.heat]),324,12,112,12,.medium,p.heat==0 ? .systemGreen:(p.heat==3 ? .systemRed:.systemOrange),.center)
            text(clockText(p.at),142,42,70,11,.regular,grey)
            let labels=[tr("CPU 均温","CPU avg"),tr("GPU 均温","GPU avg"),tr("电池温度","Battery"),tr("内存占用","RAM used")]
            let vals=[temp(p.cpuMean ?? -1),temp(p.gpuMean ?? -1),temp(p.batteryMean ?? -1),fmt(p.memoryPercent ?? -1,"%")]
            let loads=[p.cpu,p.gpu,p.batteryPercent ?? -1,p.memoryPercent ?? -1]
            let extra=[tr("整机 ","Total ")+fmt(p.cpu,"%"),tr("瞬时 ","Load ")+fmt(p.gpu,"%",digits:0),tr("电量 ","Charge ")+fmt(loads[2],"%",digits:0),
                       fmt(p.memoryPercent == nil ? -1:p.used)+" / "+fmt(Point.memoryGB," GB",digits:0)]
            for i in 0..<4 {
                let x=12+115*CGFloat(i),c=inks[i]
                box(x,67,109,86,c.withAlphaComponent(0.09))
                text(labels[i],x+9,74,95,12,.medium)
                text(vals[i],x+9,94,96,20,.bold,c)
                text(extra[i],x+9,122,95,11,.medium)
                box(x+9,141,91,3,c.withAlphaComponent(0.17),1.5)
                if (0...100).contains(loads[i]) {box(x+9,141,91*loads[i]/100,3,c,1.5)}
            }
            return
        }
        if dirty.minY==341 {
            box(12,341,454,33,NSColor.controlBackgroundColor.withAlphaComponent(0.72))
            let fields=graph.fields,colors=graph.inks
            let focus=graph.data.values.first{$0.at==selected}
            let w=232/CGFloat(fields.count)
            for (i,f) in fields.enumerated() {
                let suffix=focus.map{" "+fmt($0[keyPath:f.1] ?? -1,"°")} ?? ""
                text("• "+f.0+suffix,123+w*CGFloat(i),350,w,focus==nil ? 12:10,.semibold,colors[i],.center)
            }
            return
        }
        if selected==nil {
            let hint=graph.data.combined ? tr("中位 ","Median ")+temp(p.median)+tr(" · 5 分均峰 "," · Avg ")+temp(m.average):tr("拖动曲线查看当时的应用","Drag to inspect apps")
            text(hint,22,475,228,11,.regular,grey)
        }
        text(tr("风扇","Fans"),16,505,75,13,.semibold)
        text((p.gpuState.map{"GPU P\($0)"} ?? "GPU —")+tr("    ·    系统自动调速    RPM","    ·    System controlled    RPM"),105,506,354,11,.regular,grey,.right)
        box(12,525,454,69,NSColor.controlBackgroundColor.withAlphaComponent(0.6))
        if p.hasDuctReading {
            text(tr("左风道附近    ","Left duct    ")+temp(p.leftDuctC ?? -1),23,529,214,12,.medium,inks[0])
            text(tr("右风道附近    ","Right duct    ")+temp(p.rightDuctC ?? -1),249,529,207,12,.medium,inks[0])
        }
        if p.fans.isEmpty {
            text(p.fanCount==0 ? tr("未配备风扇","No fans reported"):tr("转速暂不可用，无法判断是否停转。","Fan speed unavailable."),23,552,422,12,.medium,grey)
        }
        for (i,fan) in p.fans.prefix(2).enumerated(){
            let y=550+CGFloat(i*20)
            text(tr("风扇 ","Fan ")+String(i+1)+"      "+ui(fan.state),23,y,196,12,.medium)
            text(tr("实际    ","Actual    ")+rpm(fan.actual),248,y,105,12,.medium)
            text(tr("目标    ","Target    ")+rpm(fan.target),354,y,102,12,.regular,.labelColor,.right)
        }
        text(tr("估算功耗","Est. power"),16,600,90,12,.regular,grey)
        text(tr("整机 ","Mac ")+wattsText(p.systemW)+"       CPU "+wattsText(p.cpuW)+"       GPU "+wattsText(p.gpuW),103,600,355,12,.medium,.labelColor,.right)
        text(tr("\(p.count) 条测点读数 · ","\(p.count) readings · ")+ui(p.battery),16,620,325,11,.regular,grey)
        let warning=m.fanWarnings.first.map{eventText("转速",$0)} ?? (m.storageWarning.isEmpty ? nil:ui(m.storageWarning))
        let hint=marked ? tr("体感已标记，请查看记录。","Note saved. See Events."):tr("内部测点不代表键盘或外壳表面温度。","Internal sensors do not measure surface temperature.")
        text(warning ?? hint,16,637,325,11,.medium,warning==nil ? grey:.systemOrange)
        box(12,656,454,0.5,.separatorColor,0)
    }
}
