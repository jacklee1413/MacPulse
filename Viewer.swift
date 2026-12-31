import AppKit
import SwiftUI
import Combine

// The menu process owns all sampling, history and writes. One short-lived
// renderer receives local snapshots on inherited pipes only while in use.
extension CPUClockData: @retroactive Codable {
    public func encode(to encoder:Encoder)throws {
        var a=encoder.unkeyedContainer()
        for x in [seconds,activeMHz,performanceMHz,superMHz,limitedSeconds,upperSeconds] {try a.encode(x)}
        try a.encode(performanceCores);try a.encode(superCores)
    }
    public init(from decoder:Decoder)throws {
        var a=try decoder.unkeyedContainer()
        self.init(seconds:try a.decode(Double.self),activeMHz:try a.decode(Double.self),
             performanceMHz:try a.decode(Double.self),superMHz:try a.decode(Double.self),
             limitedSeconds:try a.decode(Double.self),upperSeconds:try a.decode(Double.self),
             performanceCores:try a.decode(Int32.self),superCores:try a.decode(Int32.self))
    }
}

struct PanelFrame:Codable {
    let sample:Sample?
    let history:[Point]?
    let tops:[Date:TopApps]?
    let tail:[TrailMinute]
    let full:Bool
    let events:[Event]?
    let notices:[Notice]
    let fans:[String]
    let warning,front:String
    let unavailable,expanding:Bool
    let comparison:Comparison
    let trends:Trends
    let ssd:SSDStatus
    let polling:Bool
    let entries:[AlertEntry]
    let enabled,cpuAlerts:Bool
    @MainActor init(_ m:Monitor,initial:Bool,deep:Bool,eventsChanged:Bool){
        sample=m.sample;history=initial ? m.history:nil;tops=initial ? m.recentTops:nil
        full=initial || deep
        tail=full ? m.trail.minutes:Array(m.trail.minutes.suffix(2))
        events=initial || eventsChanged ? m.events:nil
        notices=m.notices;fans=m.fanWarnings;warning=m.storageWarning;front=m.front
        unavailable=m.trailUnavailable;expanding=m.expanding
        comparison=m.comparison;trends=m.trends;ssd=m.ssd.status;polling=m.ssd.reading
        let a=AlertCenter.shared
        entries=a.entries;enabled=a.enabled;cpuAlerts=a.includeCPU
    }
}
struct ViewPacket:Codable {
    var frame:PanelFrame?
    var cpu,gpu:ClockActivity?
    var action:String?
    var anchor:NSRect?
    var screen:NSRect?
    var english:Bool?
}

// Newline-delimited JSON. Encoding, decoding and blocking pipe writes are
// isolated from both AppKit run loops. No file, socket listener or URL.
final class PanelPipe {
    let input,output:FileHandle
    private let writer=DispatchQueue(label:"local.heattrail.panel.writer",qos:.userInitiated)
    init(_ input:FileHandle,_ output:FileHandle){
        self.input=input;self.output=output
        _=fcntl(output.fileDescriptor,F_SETNOSIGPIPE,1)
    }
    func send(_ packet:ViewPacket,done:(@MainActor ()->Void)?=nil){
        writer.async { [output] in
            autoreleasepool {
                let encoder=JSONEncoder()
                encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity:"+Inf",negativeInfinity:"-Inf",nan:"NaN")
                if var data=try? encoder.encode(packet) {
                    data.append(10);try? output.write(contentsOf:data)
                }
            }
            if let done {DispatchQueue.main.async{done()}}
        }
    }
    func listen(_ receive:@escaping @MainActor (ViewPacket?)->Void){
        DispatchQueue.global(qos:.userInitiated).async { [input] in
            let decoder=JSONDecoder()
            decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity:"+Inf",negativeInfinity:"-Inf",nan:"NaN")
            var line=Data()
            while true {
                let chunk=autoreleasepool{input.availableData}
                if chunk.isEmpty {break}
                line.append(chunk)
                if line.count>16*1024*1024 {break}
                while let end=line.firstIndex(of:10) {
                    if let packet=try? decoder.decode(ViewPacket.self,from:line[..<end]) {
                        DispatchQueue.main.async {receive(packet)}
                    }
                    line.removeSubrange(...end)
                }
            }
            DispatchQueue.main.async{receive(nil)}
        }
    }
}

@MainActor final class PanelHost {
    private let process=Process()
    private let monitor:Monitor
    private var link:PanelPipe?
    private var timer:Timer?
    private var lastPoint,lastApps:Date?
    private var previousSSD:SSDHistory?
    private var polling=false
    private var lastEvents = -1
    private var wasExpanding=false
    private var sending=false,waiting=false
    private var initialized=false
    private(set) var testing=false
    private(set) var visible=true
    var onExit:(()->Void)?
    var onTest:((Bool)->Void)?
    var onProbe:((String)->Void)?
    private var probe=false
    init(_ monitor:Monitor){self.monitor=monitor}
    func launch(performance:Bool,anchor:NSRect?,bounds:NSRect,probe:Bool=false,route:String="details")throws {
        guard let url=Bundle.main.executableURL else{throw CocoaError(.fileNoSuchFile)}
        self.probe=probe
        let down=Pipe(),up=Pipe()
        process.executableURL=url
        process.arguments=probe ? ["--panel-child","--probe-panel"]:["--panel-child"]
        process.standardInput=down;process.standardOutput=up
        process.terminationHandler={ [weak self] _ in DispatchQueue.main.async {self?.ended()} }
        try process.run()
        let link=PanelPipe(up.fileHandleForReading,down.fileHandleForWriting)
        self.link=link
        link.listen{[weak self] value in
            guard let action=value?.action else{return}
            self?.handle(action)
        }
        monitor.detailsVisible=true
        monitor.processor.detailVisible=true;monitor.graphics.detailVisible=true
        monitor.processor.refreshIfStale();monitor.graphics.refreshIfStale()
        monitor.requestRanking()
        send(force:true,command:performance ? "performance":route,anchor:anchor,bounds:bounds)
        let t=Timer(timeInterval:2,repeats:true){[weak self] _ in
            Task { @MainActor in self?.send() }
        }
        timer=t;RunLoop.main.add(t,forMode:.common)
    }
    func send(force:Bool=false,command:String?=nil,anchor:NSRect?=nil,bounds:NSRect?=nil){
        guard let link else{return}
        if sending && command==nil {waiting = waiting || force;return}
        let m=monitor
        let update = force || !initialized || m.sample?.point.at != lastPoint || m.sample?.appsAt != lastApps ||
            wasExpanding != m.expanding || lastEvents != m.eventVersion || previousSSD != m.ssd.status.history || polling != m.ssd.reading
        var frame:PanelFrame?
        if update {
            frame=PanelFrame(m,initial:!initialized,deep:wasExpanding && !m.expanding,eventsChanged:lastEvents != m.eventVersion)
            lastPoint=m.sample?.point.at;lastApps=m.sample?.appsAt;lastEvents=m.eventVersion
            wasExpanding=m.expanding;initialized=true;previousSSD=m.ssd.status.history;polling=m.ssd.reading
        }
        sending=true
        link.send(ViewPacket(frame:frame,cpu:m.processor.reading,gpu:m.graphics.reading,action:command,
                             anchor:anchor,screen:bounds,english:InterfaceLanguage.shared.english)){[weak self] in
            guard let self else{return}
            self.sending=false
            if self.waiting {self.waiting=false;self.send(force:true)}
        }
    }
    private func handle(_ action:String){
        let a=AlertCenter.shared
        switch action {
        case "quit":
            if !testing && !monitor.inspectionActive() {NSApp.terminate(nil)}
            return
        case "base60","base300","start","reset":monitor.compare(action)
        case "day":monitor.expandDay()
        case "resume","clear":monitor.setTrends(action=="resume")
        case "enable","disable":a.enabled=action=="enable"
        case "cpuOn","cpuOff":a.includeCPU=action=="cpuOn"
        case "tick":monitor.tick()
        case "ssd":monitor.ssd.poll(force:true)
        case "english","chinese":InterfaceLanguage.shared.select(english:action=="english")
        case "testing","finished":testing=action=="testing";onTest?(testing)
        case "hidden":visible=false;return
        case "shown":visible=true;return
        default:
            if action.hasPrefix("mark:"),action.count<=80 {monitor.mark(String(action.dropFirst(5)))}
            else if probe {onProbe?(action);return}
            else {return}
        }
        send(force:true)
    }
    func stop(){link?.send(ViewPacket(action:"end"))}
    private func ended(){
        timer?.invalidate();timer=nil;link=nil
        monitor.detailsVisible=false
        monitor.processor.detailVisible=false;monitor.graphics.detailVisible=false
        monitor.shrinkDay()
        if testing {testing=false;onTest?(false)}
        onExit?()
    }
}

@MainActor final class DetailApp:NSObject,NSApplicationDelegate {
    private let link=PanelPipe(.standardInput,.standardOutput)
    private let model=Monitor(start:false,folder:nil)
    private let job=Inspection()
    private var panel:ReadingsPanel?
    private var tokens=Set<AnyCancellable>()
    private var ending=false
    private let probe=CommandLine.arguments.contains("--probe-panel")
    private var initial=true
    func applicationDidFinishLaunching(_ notification:Notification){
        let relay:(String)->Void={ [weak self] cmd in self?.tell(cmd) }
        model.relay=relay
        model.ssd.requestPoll={relay("ssd")}
        model.inspectionActive={ [weak self] in self?.job.active ?? false }
        AlertCenter.shared.relay=relay
        job.$active.dropFirst().sink { [weak self] active in
            relay(active ? "testing":"finished")
            if !active,self?.panel?.isVisible==false {DispatchQueue.main.async{self?.finish()}}
        }.store(in:&tokens)
        link.listen { [weak self] in self?.receive($0) }
    }
    private func tell(_ s:String){link.send(ViewPacket(action:s))}
    private func receive(_ packet:ViewPacket?){
        guard !ending else{return}
        guard let p=packet,p.action != "end" else {finish();return}
        if let cpu=p.cpu,cpu.at != model.processor.reading.at {model.processor.display(cpu)}
        if let gpu=p.gpu,gpu.at != model.graphics.reading.at {model.graphics.display(gpu)}
        if let f=p.frame {
            model.display(f)
            let a=AlertCenter.shared
            a.display(f.entries)
            if initial {
                a.enabled=f.enabled;a.includeCPU=f.cpuAlerts
                if let en=p.english,en != InterfaceLanguage.shared.english {InterfaceLanguage.shared.select(english:en)}
                InterfaceLanguage.shared.$english.dropFirst().sink { [weak self] en in self?.tell(en ? "english":"chinese") }.store(in:&tokens)
                initial=false
            }
        }
        switch p.action {
        case let action? where ["details","performance","show","cpu","alerts"].contains(action) || Pane(rawValue:action) != nil:
            if let screen=p.screen {show(p.action ?? "details",anchor:p.anchor,bounds:screen)}
        case "hide":panel?.orderOut(nil)
        case "probeBase" where probe:tell("base60")
        case "probeStart" where probe:tell("start")
        default:break
        }
    }
    private func show(_ route:String,anchor:NSRect?,bounds:NSRect){
        let window:ReadingsPanel
        if let panel {window=panel}
        else {
            window=ReadingsPanel(contentRect:NSRect(x:0,y:0,width:478,height:650),styleMask:[.borderless],backing:.buffered,defer:false)
            window.title="脉温 HeatTrail"
            window.level = .floating;window.isReleasedWhenClosed=false;window.isMovableByWindowBackground=true
            window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=true;window.hidesOnDeactivate=false
            window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            let root=Panel(monitor:model,job:job,pane:route=="cpu" ? .apps:(Pane(rawValue:route) ?? .heat),background:route != "cpu",showAlerts:route=="alerts",showPerformance:route=="performance",onClose:{[weak self] in self?.panel?.orderOut(nil)})
                .frame(maxHeight:.infinity,alignment:.top)
                .background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:16))
                .clipShape(RoundedRectangle(cornerRadius:16))
            let view=NSHostingView(rootView:root);view.sizingOptions=[]
            window.contentView=view
            window.didHide={ [weak self] in
                guard let self,!self.ending else{return}
                self.tell("hidden")
                if !self.job.active {DispatchQueue.main.async{self.finish()}}
            }
            panel=window
        }
        window.anchorFrame=anchor
        let h=min(job.active ? 760.0:708.0,max(320.0,bounds.height-30))
        let x=max(bounds.minX+6,min((anchor?.midX ?? bounds.midX)-239,bounds.maxX-484))
        window.setFrame(NSRect(x:x,y:bounds.maxY-h-6,width:478,height:h).integral,display:true)
        if probe {
            if let v=window.contentView {
                v.layoutSubtreeIfNeeded()
                if let b=v.bitmapImageRepForCachingDisplay(in:v.bounds){v.cacheDisplay(in:v.bounds,to:b)}
            }
            tell("rendered")
        } else {
            NSApp.activate();window.makeKeyAndOrderFront(nil);window.orderFrontRegardless()
            window.watchOutsideClicks();tell("shown")
        }
    }
    private func finish(){
        guard !ending else{return};ending=true
        job.quitSafely();panel?.orderOut(nil);NSApp.terminate(nil)
    }
    func applicationDidResignActive(_ notification:Notification) {
        panel?.dismissFromOutside(at:NSEvent.pressedMouseButtons == 0 ? nil:NSEvent.mouseLocation)
    }
    func applicationWillTerminate(_ notification:Notification){if !ending {job.quitSafely()}}
}
