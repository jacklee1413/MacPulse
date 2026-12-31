import AppKit
import SwiftUI
import Combine
import ServiceManagement

enum MenuReading {
    static func title(_ p: Point?, now: Date = Date()) -> String {
        guard let p else { return "…°C" }
        guard abs(now.timeIntervalSince(p.at)) < 16, p.peak.isFinite, p.peak>0 else {return "—°C"}
        return fmt(p.peak,"°C",digits:0)
    }
}

// The two-row status image is a monochrome template. macOS supplies
// contrast for highlighted, light, dark and translucent menu bars.
struct MenuGrid:Equatable {
    let cpu,gpu,battery,memory,ramLabel:String
    let charge:Int?
    let warning,testing:Bool
    init(_ point:Point?, now:Date=Date(), warning:Bool=false, testing:Bool=false) {
        let p=point.flatMap{abs(now.timeIntervalSince($0.at)) < 16 ? $0:nil}
        let missing=point == nil ? "…":"—"
        func degrees(_ v:Double?)->String { v.map{fmt($0,"°",digits:0)} ?? missing }
        cpu=degrees(p?.cpuMean)
        gpu=degrees(p?.gpuMean)
        battery=degrees(p?.batteryMean)
        memory=p?.memoryPercent.map{fmt($0,"%",digits:0)} ?? missing
        charge=p?.batteryPercent.map{Int($0.rounded())}
        ramLabel=tr("内存","RAM")
        self.warning=warning
        self.testing=testing
    }
    var summary:String {
        let status=(testing ? tr("验机中，","Test running, "):"")+(warning ? tr("系统提醒，","Warning, "):"")
        return status+tr("CPU 均温 \(cpu)，GPU 均温 \(gpu)，电池 \(battery)，内存 \(memory)",
                         "CPU average \(cpu), GPU average \(gpu), battery \(battery), RAM \(memory)")
    }
    var width:CGFloat {warning || testing ? 121:111}
    func image()->NSImage {
        let image=NSImage(size:NSSize(width:width,height:20),flipped:false){ _ in
            let offset:CGFloat=warning || testing ? 10:0
            func text(_ string:String,_ left:CGFloat,_ mid:CGFloat,_ right:Bool=false,_ bold:Bool=false){
                let font=NSFont.monospacedDigitSystemFont(ofSize:9.5,weight:bold ? .semibold:.medium)
                let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:NSColor.black]
                let size=(string as NSString).size(withAttributes:attributes)
                (string as NSString).draw(at:NSPoint(x:left-(right ? size.width:0),y:mid-round(size.height/2)),withAttributes:attributes)
            }
            if warning { text("!",2,testing ? 15:10,false,true) }
            if testing { text("●",0,warning ? 5:10) }
            NSColor.black.withAlphaComponent(0.4).setFill()
            NSBezierPath(rect:NSRect(x:offset+53,y:1,width:1,height:18)).fill()
            text("CPU",offset,15); text(cpu,offset+49,15,true,true)
            text("GPU",offset,5); text(gpu,offset+49,5,true,true)
            NSColor.black.setStroke()
            let cell=NSBezierPath(roundedRect:NSRect(x:offset+59.5,y:11.5,width:14,height:7),xRadius:1.5,yRadius:1.5)
            cell.lineWidth=1.1
            cell.stroke()
            NSColor.black.setFill()
            if let charge,charge>0 {
                let fill=NSRect(x:offset+61,y:13,width:max(1,11*CGFloat(charge)/100),height:4)
                NSBezierPath(roundedRect:fill,xRadius:0.6,yRadius:0.6).fill()
            }
            NSBezierPath(roundedRect:NSRect(x:offset+75,y:13.5,width:1.5,height:3),xRadius:0.7,yRadius:0.7).fill()
            text(battery,offset+110,15,true,true)
            text(ramLabel,offset+58,5); text(memory,offset+110,5,true,true)
            return true
        }
        image.isTemplate=true
        return image
    }
}

@MainActor final class LoginSettings: ObservableObject {
    static let shared=LoginSettings()
    @Published private(set) var enabled=false
    @Published private(set) var needsApproval=false
    @Published private(set) var message=""
    private init() {refresh()}
    func refresh(){
        guard Bundle.main.bundleIdentifier=="org.macpulse.monitor" else {return}
        let status=SMAppService.mainApp.status
        enabled=status == .enabled
        needsApproval=status == .requiresApproval
    }
    func set(_ value:Bool){
        message=""
        refresh()
        if value == enabled && !needsApproval {return}
        do {
            if value {try SMAppService.mainApp.register()}
            else {try SMAppService.mainApp.unregister()}
        } catch {message=error.localizedDescription}
        refresh()
        if needsApproval {message="需要在系统设置的登录项中允许脉温。"}
        else if enabled == value {message=""}
    }
}

struct LoginControl: View {
    @ObservedObject private var login=LoginSettings.shared
    var body:some View {
        if login.needsApproval {
            Button(tr("允许登录项","Allow login item")){SMAppService.openSystemSettingsLoginItems()}
        } else {
            Toggle(tr("登录自启","At login"),isOn:Binding(get:{login.enabled},set:{login.set($0)}))
                .toggleStyle(.checkbox)
                .help(tr("登录 macOS 后在菜单栏显示温度，不会自动开始验机。","Show temperature after login. No load test will start."))
        }
        if !login.message.isEmpty {
            Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).help(ui(login.message))
        }
    }
}

// A real NSStatusBarButton owns the click target, independently of SwiftUI view updates.
final class ReadingsPanel:NSPanel {
    var didHide:(()->Void)?
    var anchorFrame:NSRect?
    weak var statusButton:NSStatusBarButton?
    private(set) var hiddenAt:TimeInterval?
    private(set) var outsideClicks:Any?
    override var canBecomeKey:Bool {true}
    override func cancelOperation(_ sender:Any?){orderOut(nil)}

    func watchOutsideClicks(){
        hiddenAt=nil
        guard outsideClicks == nil else {return}
        // Global mouse events go to other apps. In-app menus and popovers stay interactive.
        outsideClicks=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) {
            [weak self] event in
            self?.dismissFromOutside(at:event.locationInWindow)
        }
    }
    func dismissFromOutside(at point:NSPoint?){
        guard isVisible,attachedSheet == nil,NSApp.modalWindow == nil else {return}
        // The status button toggles on mouse-up. Hiding on mouse-down would reopen it.
        if let point,anchorFrame?.contains(point)==true {return}
        if let point,let button=statusButton,let bar=button.window,
           bar.convertToScreen(button.convert(button.bounds,to:nil)).contains(point) {return}
        orderOut(nil)
    }
    override func orderOut(_ sender:Any?){
        if let token=outsideClicks {
            outsideClicks=nil
            NSEvent.removeMonitor(token)
        }
        hiddenAt=ProcessInfo.processInfo.systemUptime
        super.orderOut(sender)
        didHide?()
    }
}

@MainActor final class MenuController:NSObject,NSApplicationDelegate {
    private let testing=CommandLine.arguments.contains("--verify-menu")
    private let measuring=CommandLine.arguments.contains("--measure-local")
    private lazy var root=measuring ? FileManager.default.temporaryDirectory.appendingPathComponent("HeatTrailProbe-"+UUID().uuidString):Storage.base
    private lazy var monitor=Monitor(folder:testing ? nil:root)
    private lazy var job=Inspection(root:root)
    private var viewer:PanelHost?
    private var externalTest=false
    private var inspecting:Bool {externalTest || job.active}
    private var battery=BatteryHealth.unknown
    private var readAfter=Date.distantPast
    private var readingBattery=false
    private var detailed=false
    private var performance=false
    private var quick:QuickView? {panel?.contentView as? QuickView}
    private func checkBattery(){
        guard !testing,!readingBattery,Date()>=readAfter else{return}
        readingBattery=true
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let value=BatteryHealth.read()
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                self.readingBattery=false
                self.readAfter=Date().addingTimeInterval(value == .unknown ? 900:3600)
                if !self.measuring && value == .service && self.battery != .service {AlertCenter.shared.serviceBattery()}
                self.battery=value;self.refreshButton()
            }
        }
    }
    // On-device regression run, isolated storage, no focus or user input.
    private func measureDashboard(){
        for sec in [6,8,10,22,34,40,60,80,100,106,120,123,145,152,180] {
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(sec)){[weak self] in
                guard let self else{return}
                if [6,40,120].contains(sec) {
                    let quick=self.createPanel()
                    self.panel=quick
                    if let q=quick.contentView as? QuickView {q.onDetails?(false)}
                }
                if sec==8,let v=self.panel?.contentView as? Dashboard,
                   let b=v.bitmapImageRepForCachingDisplay(in:v.bounds) {v.cacheDisplay(in:v.bounds,to:b)}
                if sec==145,let v=self.panel?.contentView as? Dashboard {v.graph.select(v.graph.bounds.maxX-6)}
                if [34,106,152].contains(sec){self.panel?.orderOut(nil)}
                print("DASH",sec,self.isOpen,self.panel?.contentView is Dashboard,self.refreshes,self.monitor.history.count,self.monitor.dashboardVisible)
                fflush(stdout)
                if sec==180 {NSApp.terminate(nil)}
            }
        }
    }
    private func measure(){
        let confirm=CommandLine.arguments.contains("--probe-details")
        let steps=confirm ? [5,10,15,19,24,30,32,36,41,44,50,55,60,65,70,74,79,82,90,100,110,120,130,140,148,154,160]:[5,10,15,19,24,30,35,40,45]
        for second in steps {
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(second)){[weak self] in
                guard let self else{return}
                if second==19 {
                    self.panel=self.createPanel()
                    if let q=self.quick,let rep=q.bitmapImageRepForCachingDisplay(in:q.bounds){
                        q.cacheDisplay(in:q.bounds,to:rep)
                    }
                }
                if second==30 {self.panel?.contentView=nil;self.panel=nil}
                if confirm {
                    if [32,65,148].contains(second){_ = self.openViewer(second != 32,probe:true)}
                    if second==70 {self.viewer?.send(command:"probeBase")}
                    if second==74 {self.viewer?.send(command:"probeStart")}
                    if [41,79,154].contains(second) {self.viewer?.send(command:"hide")}
                    let c=self.monitor.comparison
                    print("STAGE",second,"viewer",self.viewer != nil,"baseline",c.before != nil,"after",c.after != nil,"interrupted",c.interrupted)
                }
                var info=task_vm_info_data_t()
                let count=MemoryLayout<task_vm_info_data_t>.stride/MemoryLayout<integer_t>.stride
                var n=mach_msg_type_number_t(count)
                let result=withUnsafeMutablePointer(to:&info){ptr in
                    ptr.withMemoryRebound(to:integer_t.self,capacity:count) {
                        task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)
                    }
                }
                if result==KERN_SUCCESS {
                    print("MEASURE",second,info.resident_size,info.phys_footprint,self.refreshes,self.battery != .unknown,self.quick != nil)
                    fflush(stdout)
                }
                if second==steps.last {NSApp.terminate(nil)}
            }
        }
    }
    private var item:NSStatusItem!
    private var panel:ReadingsPanel?
    private var subscriptions=Set<AnyCancellable>()
    private var freshness:Timer?
    private var loginLaunch=false
    private var refreshes=0
    private var clicked=0
    private static let modeKey="PulseCompactMenu"
    private lazy var compact=testing ? false:UserDefaults.standard.bool(forKey:Self.modeKey)
    private var lastGrid:MenuGrid?
    private var isOpen:Bool {panel?.isVisible == true}

    func applicationWillFinishLaunching(_ notification:Notification) {
        let event=NSAppleEventManager.shared().currentAppleEvent
        loginLaunch=event?.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let args=CommandLine.arguments
        if args.contains("--enable-login"){LoginSettings.shared.set(true)}
        if args.contains("--check-login") {
            let settings=LoginSettings.shared
            print("enabled=\(settings.enabled) approval=\(settings.needsApproval) \(settings.message)")
            fflush(stdout)
            NSApp.terminate(nil);return
        }
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if let button=item.button {
            button.target=self
            button.action=#selector(togglePanel(_:))
            button.sendAction(on:[.leftMouseUp,.rightMouseUp])
            button.font=NSFont.monospacedDigitSystemFont(ofSize:13,weight:.medium)
            button.setAccessibilityLabel(tr("脉温 · 展开或收起散热面板","HeatTrail · Toggle thermal panel"))
            button.toolTip=nil
            button.isEnabled=true
        }
        item.isVisible=true
        refreshButton()
        if !testing && !measuring {
            monitor.inspectionActive={ [weak self] in self?.inspecting ?? false }
            monitor.onTrend={ delta in AlertCenter.shared.warmer(delta) }
            monitor.onReading={ point,fan,notices in
                AlertCenter.shared.sample(point,fans:fan,notices:notices)
            }
            monitor.ssd.$status.sink { status in AlertCenter.shared.disk(status) }.store(in:&subscriptions)
        }
        monitor.$sample.receive(on:RunLoop.main).sink { [weak self] value in
            guard let self else {return}
            if value != nil {self.refreshes+=1}
            self.refreshButton()
        }.store(in:&subscriptions)
        InterfaceLanguage.shared.$english.receive(on:RunLoop.main).sink { [weak self] _ in
            self?.refreshButton()
        }.store(in:&subscriptions)
        job.$active.receive(on:RunLoop.main).sink { [weak self] _ in self?.refreshButton() }.store(in:&subscriptions)
        let t=Timer(timeInterval:5,repeats:true){ [weak self] _ in
            Task { @MainActor in
                self?.refreshButton()
                self?.releaseHiddenPanel()
            }
        }
        freshness=t
        RunLoop.main.add(t,forMode:.common)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(woke),
            name:NSWorkspace.didWakeNotification,object:nil)
        if measuring {
            if args.contains("--probe-dashboard"){measureDashboard()}else{measure()}
            return
        }
        if testing {verifyInteraction();return}
        if !loginLaunch && !args.contains("--background") {
            DispatchQueue.main.async { [weak self] in self?.showPanel() }
        }
    }
    @objc private func woke(){
        refreshButton()
        monitor.processor.restart()
        monitor.graphics.restart()
        monitor.ssd.poll(force:true)
        monitor.tick()
    }
    // Discard only hidden SwiftUI controls. Sampling and alert state live outside the panel.
    private func releaseHiddenPanel(){
        guard !testing,!job.active,let p=panel,!p.isVisible,p.attachedSheet==nil,
              let at=p.hiddenAt,ProcessInfo.processInfo.systemUptime-at>=15 else {return}
        monitor.graphics.detailVisible=false;monitor.processor.detailVisible=false
        monitor.shrinkDay()
        p.contentView=nil
        panel=nil
    }
    private func refreshButton(){
        guard let button=item?.button else {return}
        let p=monitor.sample?.point
        checkBattery()
        if isOpen || measuring {
            quick?.render(battery)
            (panel?.contentView as? Dashboard)?.updateIfChanged()
        }
        let fresh=p?.fresh(at:Date())
        let liveWarning=fresh.map{$0.heat>=2 || $0.pressure == .critical || !monitor.fanWarnings.isEmpty} ?? false
        let warning=battery == .service || liveWarning
        if compact {
            let title=(inspecting ? "◉ " : "")+(warning ? "⚠︎ " : "")+MenuReading.title(p)
            if button.image != nil {button.image=nil; button.imagePosition = .noImage}
            if button.title != title {button.title=title}
            lastGrid=nil
            button.setAccessibilityValue(title)
        } else {
            let grid=MenuGrid(p,warning:warning,testing:inspecting)
            if grid != lastGrid {
                button.title=""
                button.imagePosition = .imageOnly
                button.image=grid.image()
                button.setAccessibilityValue(grid.summary)
                lastGrid=grid
            }
        }
        button.setAccessibilityLabel(tr("脉温 · 展开或收起散热面板","HeatTrail · Toggle thermal panel"))
    }
    private func setCompact(_ value:Bool) {
        compact=value
        if !testing {UserDefaults.standard.set(value,forKey:Self.modeKey)}
        refreshButton()
    }
    @objc private func switchMode(_ sender:NSMenuItem){setCompact(sender.tag==1)}
    @objc private func openPanelFromMenu(){showPanel()}
    @objc private func quitFromMenu(){if !inspecting {NSApp.terminate(nil)}}
    private func contextMenu(_ button:NSStatusBarButton){
        let menu=NSMenu()
        menu.autoenablesItems=false
        func add(_ title:String,_ action:Selector)->NSMenuItem{
            let row=menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            row.target=self
            return row
        }
        _=add(tr("打开脉温","Open HeatTrail"),#selector(openPanelFromMenu))
        menu.addItem(.separator())
        let full=add(tr("两行 · CPU、GPU、电池和内存","Two rows · CPU, GPU, battery and RAM"),#selector(switchMode(_:)))
        let small=add(tr("精简 · 芯片最高温","Compact · Chip peak"),#selector(switchMode(_:)))
        full.state=compact ? .off:.on
        small.tag=1
        small.state=compact ? .on:.off
        menu.addItem(.separator())
        add(tr("退出脉温","Quit HeatTrail"),#selector(quitFromMenu)).isEnabled = !inspecting
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:button.bounds.maxY+3),in:button)
    }
    @objc private func togglePanel(_ sender:Any?){
        guard !measuring else{return}
        if let button=sender as? NSStatusBarButton, let event=NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            contextMenu(button)
            return
        }
        clicked+=1
        if let viewer,viewer.visible {viewer.send(command:"hide");return}
        if isOpen {panel?.orderOut(nil)}
        else {showPanel()}
    }
    private func createPanel()->ReadingsPanel {
        let p=ReadingsPanel(contentRect:NSRect(x:0,y:0,width:478,height:550),
                            styleMask:[.borderless],backing:.buffered,defer:false)
        p.title="脉温 HeatTrail"
        p.statusButton=item.button
        p.level = .floating
        p.isReleasedWhenClosed=false
        p.isMovableByWindowBackground=true
        p.isOpaque=false
        p.backgroundColor = .clear
        p.hasShadow=true
        p.hidesOnDeactivate=false
        p.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
        if !testing && !detailed && !job.active {
            let view=QuickView(monitor,health:battery)
            view.onDetails={ [weak self] showPerformance in
                self?.showDetail(showPerformance ? "performance":"default",bench:self?.measuring==true)
            }
            p.setContentSize(QuickView.dimensions)
            p.contentView=view
            return p
        }
        let root=Panel(monitor:monitor,job:job,showPerformance:performance,onClose:{ [weak self] in self?.panel?.orderOut(nil) })
            .frame(maxHeight:.infinity,alignment:.top)
            .background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:16))
            .clipShape(RoundedRectangle(cornerRadius:16))
        let host=NSHostingView(rootView:root)
        host.sizingOptions=[]
        p.contentView=host
        return p
    }
    @discardableResult private func openViewer(_ performance:Bool,probe:Bool=false,route:String="details")->Bool {
        let anchor=item.button?.window
        let screen=anchor?.screen ?? NSScreen.main
        let bounds=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1024,height:720)
        if let viewer {viewer.send(command:"show",anchor:anchor?.frame,bounds:bounds);return true}
        let host=PanelHost(monitor)
        host.onExit={ [weak self] in self?.viewer=nil }
        host.onTest={ [weak self] active in self?.externalTest=active;self?.refreshButton() }
        host.onProbe={value in print("VIEWER",value);fflush(stdout)}
        do {
            try host.launch(performance:performance,anchor:anchor?.frame,bounds:bounds,probe:probe,route:route)
            viewer=host;return true
        }catch{return false}
    }
    private func showDetail(_ route:String,bench:Bool=false){
        let anchor=item.button?.window
        let bounds=(anchor?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let size=Dashboard.dimensions
        panel?.orderOut(nil);panel=nil
        if route=="default" || route=="reload",let p=monitor.sample?.point,p.peak>0,
           bounds.height>=size.height+12, bounds.width>=size.width+12, !inspecting,viewer==nil {
            let win=ReadingsPanel(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
            win.title="脉温 HeatTrail";win.statusButton=item.button;win.isReleasedWhenClosed=false
            win.level=bench ? .normal:.floating;win.isOpaque=false;win.backgroundColor = .clear
            win.isMovableByWindowBackground=true;win.hasShadow=true;win.hidesOnDeactivate=false
            win.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            let dash=Dashboard(monitor)
            dash.navigate={ [weak self] dest in self?.showDetail(dest,bench:bench) }
            win.contentView=dash;panel=win
            let x=max(bounds.minX+6,min((anchor?.frame.midX ?? bounds.midX)-size.width/2,bounds.maxX-size.width-6))
            win.setFrameOrigin(NSPoint(x:x.rounded(),y:bounds.maxY-size.height-6))
            // Keep normal accumulated counter windows. A detected limit
            // automatically switches that tracker to two-second sampling.
            monitor.processor.refreshIfStale();monitor.graphics.refreshIfStale()
            monitor.dashboardVisible=true;monitor.requestRanking()
            win.didHide={ [weak self,weak win] in
                guard let self,self.panel === win else{return}
                self.monitor.processor.detailVisible=false;self.monitor.graphics.detailVisible=false
                self.monitor.dashboardVisible=false
                DispatchQueue.main.async { [weak self,weak win] in
                    guard let win,let self,self.panel === win,!win.isVisible else{return}
                    win.contentView=nil;self.panel=nil
                }
            }
            if bench {win.ignoresMouseEvents=true;win.order(.below,relativeTo:0);win.displayIfNeeded()}
            else {NSApp.activate();win.makeKeyAndOrderFront(nil);win.orderFrontRegardless();win.watchOutsideClicks()}
            return
        }
        if bench {print("dashboard unavailable");return}
        if openViewer(route=="performance",route:route=="default" || route=="reload" ? "details":route){return}
        detailed=true;performance=route=="performance";showPanel()
    }
    private func showPanel(){
        if viewer != nil {openViewer(false);return}
        guard !measuring else{return}
        if !testing && !job.active && !isOpen && panel != nil && quick == nil {
            panel?.contentView=nil;panel=nil;monitor.shrinkDay()
        }
        let p=panel ?? createPanel()
        detailed=false
        performance=false
        let simple=p.contentView is QuickView
        monitor.graphics.detailVisible = !simple;monitor.processor.detailVisible = !simple
        if let view=p.contentView as? QuickView {view.render(battery)}
        else {
            LoginSettings.shared.refresh()
            monitor.processor.refreshIfStale()
            monitor.graphics.refreshIfStale()
        }
        panel=p
        let anchor=item.button?.window
        let screen=anchor?.screen ?? NSScreen.main
        let bounds=screen?.visibleFrame ?? NSRect(x:0,y:0,width:1024,height:720)
        let h=simple ? QuickView.dimensions.height:min(job.active ? 760.0:708.0,max(320.0,bounds.height-30))
        let w:CGFloat=simple ? QuickView.dimensions.width:478
        let hasAnchor=anchor.map { win in
            win.isVisible && (screen?.frame.intersects(win.frame) ?? false)
        } ?? false
        let center=hasAnchor ? (anchor?.frame.midX ?? bounds.midX) : bounds.midX
        let x=max(bounds.minX+6,min(center-w/2,bounds.maxX-w-6))
        let top=hasAnchor ? bounds.maxY-6 : bounds.midY+h/2
        p.setFrame(NSRect(x:x,y:top-h,width:w,height:h).integral,display:true)
        if let point=monitor.sample?.point,Date().timeIntervalSince(point.at)>8 { monitor.tick() }
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
        p.orderFrontRegardless()
        p.watchOutsideClicks()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if item != nil {showPanel()}
        return true
    }
    func applicationDidResignActive(_ notification:Notification) {
        // Also handle switching apps from the keyboard, without relying on key-window timing.
        if testing {print("resigned active",isOpen,"sheet",panel?.attachedSheet != nil,"modal",NSApp.modalWindow != nil)}
        panel?.dismissFromOutside(at:NSEvent.pressedMouseButtons == 0 ? nil : NSEvent.mouseLocation)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func applicationWillTerminate(_ notification:Notification) {
        guard let item else {return}
        panel?.orderOut(nil)
        freshness?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        viewer?.stop()
        job.quitSafely()
        monitor.flush()
        if measuring {try? FileManager.default.removeItem(at:root)}
        NSStatusBar.system.removeStatusItem(item)
    }

    // Diagnostic only. Exercise the actual AppKit target and window without AX permission.
    private func verifyInteraction(){
        Task { @MainActor in
            func finish(_ code:Int32,_ message:String) -> Never {
                print(message)
                fflush(stdout)
                exit(code)
            }
            try? await Task.sleep(nanoseconds:2_700_000_000)
            guard let button=item.button,let win=button.window,let first=monitor.sample?.point else {
                finish(10,"未创建状态按钮或没有采样")
            }
            @MainActor func readoutMatches(_ point:Point)->Bool {
                guard !compact else {return button.image == nil && button.title.contains(MenuReading.title(point))}
                let grid=MenuGrid(point,warning:point.heat>=2 || point.pressure == .critical || !monitor.fanWarnings.isEmpty,testing:inspecting)
                return lastGrid==grid && button.image?.isTemplate==true && button.image?.size.width==grid.width &&
                    button.image?.size.height==20 && button.frame.width>=grid.width &&
                    button.accessibilityValue() as? String == grid.summary
            }
            guard readoutMatches(first) else {finish(30,"双行菜单尺寸或读数不匹配")}
            print("Menu grid",lastGrid?.summary ?? "",button.frame)
            setCompact(true)
            guard readoutMatches(first) else {finish(31,"精简模式不匹配")}
            print("title=\(button.title) sample=\(first.peak) bar=\(win.frame) visible=\(win.isVisible) item=\(item.isVisible) screen=\(win.screen != nil)")
            guard item.isVisible,button.isEnabled,button.frame.width>20,first.peak>0,
                  button.title.contains(MenuReading.title(first)) else {finish(11,"菜单温度不匹配")}
            guard button.toolTip == nil else {finish(28,"启动时菜单栏温度不应有悬停提示")}
            setCompact(false)
            guard readoutMatches(first) else {finish(32,"恢复双行失败")}
            let previous=NSWorkspace.shared.frontmostApplication
            let gpu=monitor.graphics.reading,cpu=monitor.processor.reading
            print("GPU before click",gpu.frequency,gpu.status,gpu.totalText)
            for i in 1...2 {
                button.performClick(nil)
                try? await Task.sleep(nanoseconds:450_000_000)
                guard isOpen,let p=panel,let view=p.contentView,p.screen != nil,view.bounds.height>=300,
                      p.outsideClicks != nil else {
                    finish(12,"面板未能显示")
                }
                print("open \(i) window=\(p.frame) view=\(view.bounds) visible=\(p.isVisible)")
                if i==1 {
                    // Wait for both independent samplers and Combine's main-loop delivery.
                    for _ in 0..<36 {
                        try? await Task.sleep(nanoseconds:200_000_000)
                        if !isOpen {break}
                        if let recent=monitor.sample?.point,recent.at>first.at,refreshes>=2,
                           readoutMatches(recent),
                           monitor.graphics.reading.observed>gpu.observed+3,
                           monitor.processor.reading.observed>cpu.observed+3 {break}
                    }
                    print("refresh check visible=\(isOpen) key=\(p.isKeyWindow) active=\(NSApp.isActive) count=\(refreshes) readout=\(lastGrid?.summary ?? button.title) age=\(monitor.sample?.point.at.timeIntervalSince(first.at) ?? -1) gpu=\(monitor.graphics.reading.observed)")
                    guard isOpen,let next=monitor.sample?.point,next.at>first.at,refreshes>=2,
                          readoutMatches(next) else {finish(13,"展开时采样或标题未更新")}
                    print("refreshed \(lastGrid?.summary ?? button.title) sample=\(next.peak) state=\(next.gpuState ?? -1)")
                    guard let app=monitor.sample?.cpuLeader,next.cpu>=0,next.cpu<=100,
                          CPUScale.system.share(app.cpu) != nil else {finish(18,"应用或整机 CPU 未取得有效刷新")}
                    print("资源",CPUScale.system.cores,"核，整机 CPU",fmt(next.cpu,"%"),"首位单核",fmt(app.cpu,"%"),
                          "占整机",CPUScale.system.shareText(app.cpu),"内存压力",next.pressure?.title ?? "未知")
                    let current=monitor.processor.reading
                    guard let t=cpu.at,let u=current.at,u>t,let data=current.cpu,
                          let mhz=current.mhz,mhz>0,data.performanceMHz>=0,data.superMHz>=0,
                          data.performanceCores+data.superCores==ProcessInfo.processInfo.processorCount,
                          current.limited != nil,current.total>=cpu.total,
                          current.observed>cpu.observed+3 else {finish(17,"CPU 未取得有效刷新")}
                    print("CPU OK",current.frequency,current.status,current.latestText,current.totalText,
                          "P",data.performanceCores,data.performanceMHz,"S",data.superCores,data.superMHz,
                          "observed",current.observed)
                    let live=monitor.graphics.reading
                    guard let a=gpu.at,let b=live.at,b>a,live.mhz != nil,live.limited != nil,
                          live.observed>gpu.observed+3,live.total>=gpu.total else {finish(16,"GPU 未取得有效刷新")}
                    print("GPU OK",live.frequency,live.status,live.latestText,live.totalText,"observed",live.observed)
                }
                button.performClick(nil)
                try? await Task.sleep(nanoseconds:200_000_000)
                guard !isOpen,p.outsideClicks == nil else {finish(14,"未收起或未移除监听")}
            }
            guard clicked==4,applicationShouldHandleReopen(NSApp,hasVisibleWindows:false),isOpen else {
                finish(15,"重新打开未显示")
            }
            guard let p=panel else {finish(19,"面板缺失")}
            let bar=win.convertToScreen(button.convert(button.bounds,to:nil))
            p.dismissFromOutside(at:NSPoint(x:bar.midX,y:bar.midY))
            guard isOpen else {finish(20,"状态按钮在按下时提前收起")}
            let outside=NSPoint(x:p.frame.minX-10,y:p.frame.midY)
            let sheet=NSWindow(contentRect:NSRect(x:0,y:0,width:180,height:60),
                               styleMask:[.titled],backing:.buffered,defer:false)
            p.beginSheet(sheet,completionHandler:nil)
            p.dismissFromOutside(at:outside)
            guard isOpen,p.attachedSheet===sheet else {finish(21,"确认窗口被误收起")}
            p.endSheet(sheet)
            for _ in 0..<20 where p.attachedSheet != nil {
                try? await Task.sleep(nanoseconds:50_000_000)
            }
            p.dismissFromOutside(at:outside)
            guard !isOpen,p.outsideClicks == nil,item.isVisible else {finish(22,"点击外部收起失败")}
            button.performClick(nil)
            guard isOpen,p.outsideClicks != nil else {finish(23,"收起后无法重新展开")}
            p.cancelOperation(nil)
            guard !isOpen,p.outsideClicks == nil else {finish(24,"Esc 收起失败")}
            button.performClick(nil)
            try? await Task.sleep(nanoseconds:350_000_000)
            guard isOpen,NSApp.isActive else {finish(25,"切换应用前未激活")}
            // Return focus to the previously active app. Deactivate alone may leave us active.
            if let previous,!previous.isTerminated,previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                NSApp.yieldActivation(to:previous)
                _=previous.activate(options:[])
            } else {NSApp.deactivate()}
            for _ in 0..<24 where NSApp.isActive || isOpen {
                try? await Task.sleep(nanoseconds:75_000_000)
            }
            print("after switch",NSApp.isActive,"key",p.isKeyWindow,"visible",isOpen,"monitor",p.outsideClicks != nil)
            guard !NSApp.isActive else {finish(26,"系统未切离测试应用")}
            guard !isOpen,p.outsideClicks == nil else {finish(26,"切换应用时未收起")}
            let count=refreshes
            for _ in 0..<32 where refreshes == count {
                try? await Task.sleep(nanoseconds:200_000_000)
            }
            guard !isOpen,refreshes>count,item.isVisible,let point=monitor.sample?.point,
                  readoutMatches(point) else {finish(27,"收起后菜单温度未更新")}
            guard button.toolTip == nil else {finish(29,"刷新后菜单栏悬停提示被重新启用")}
            finish(0,"MENU OK · 无悬停提示、按钮开合、重开、确认窗口保护、模拟外部点击、Esc、切换应用、监听清理及收起后刷新")
        }
    }
}

#if !CHECK && !REPORT
@main struct Pulse {
    @MainActor static func main() {
        let app=NSApplication.shared
        if CommandLine.arguments.contains("--panel-child") {
            let detail=DetailApp()
            app.setActivationPolicy(.accessory)
            app.delegate=detail
            withExtendedLifetime(detail){app.run()}
            return
        }
        let controller=MenuController()
        app.setActivationPolicy(.accessory)
        app.delegate=controller
        withExtendedLifetime(controller){app.run()}
    }
}
#endif
