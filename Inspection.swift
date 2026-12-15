import Foundation
import AppKit

/// One process owns the test. Keeping it outside the UI lets a missing heartbeat
/// or loss of the parent end load independently of the menu-bar run loop.
final class Inspection: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var stopping = false
    @Published private(set) var seconds = 0
    @Published private(set) var result = ""
    @Published private(set) var latest: URL?
    @Published private(set) var runFolder: URL?
    @Published private(set) var ready = false
    @Published private(set) var latestReading: CheckRow?
    @Published private(set) var plan:CheckPlan = .thermal
    var stage:CheckPhase {plan.at(seconds)}
    private var worker: Process?
    private var clock: Timer?
    private var started: Date?
    private let folder: URL
    private let engine: URL
    static let directoryName="验机记录"
    init(root: URL = Storage.base, bundle: URL = Bundle.main.bundleURL) {
        folder=root.appendingPathComponent(Self.directoryName,isDirectory:true)
        engine=bundle.appendingPathComponent("Contents/Helpers/CheckEngine")
        latest=lastReport()
        ready=FileManager.default.isExecutableFile(atPath:engine.path)
    }
    func lastReport() -> URL? {
        let dirs=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []
        return dirs.sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { $0.appendingPathComponent(CheckReport.filename) }
            .first { FileManager.default.isReadableFile(atPath:$0.path) }
    }
    func blocker(_ point:Point?) -> String? {
        guard ready else {return tr("验机组件缺失，请重新安装完整应用。","Test component missing. Rebuild the complete app.")}
        guard let p=point else {return tr("等待读取传感器。","Waiting for sensors.")}
        guard p.plugged == 1 else {return tr("连接电源后才能验机。","Connect power to run a test.")}
        guard p.fanCount==2, p.fans.allSatisfy({$0.actual>=0 && $0.target>=0}) else { return tr("验机需要可读的双风扇和目标转速。","Tests need two fans with readable speed and target RPM.") }
        guard p.gpu>=0,p.peak>0 else {return tr("等待温度和 GPU 数据。","Waiting for temperature and GPU data.")}
        guard p.heat<2,p.peak<90 else {return tr("请等待电脑降温后再开始。","Let the Mac cool down first.")}
        return nil
    }
    // This is only called after a separate user confirmation in the test view.
    func begin(_ p:Point?, plan selected:CheckPlan = .thermal) {
        guard !active,worker == nil else {return}
        if let reason=blocker(p){result=reason;return}
        let proc=Process()
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd-HHmmss"
        let url=folder.appendingPathComponent(f.string(from: Date())+"-"+String(UUID().uuidString.prefix(6)),isDirectory:true)
        do {
            try Storage.create(url)
            proc.executableURL=engine
            proc.currentDirectoryURL=url
            proc.arguments=[selected.argument]
            proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
            proc.terminationHandler={ [weak self] done in
                let status=done.terminationStatus
                DispatchQueue.main.async { [weak self] in self?.finished(status,url) }
            }
            try proc.run()
            worker=proc;plan=selected;active=true;stopping=false;result="";seconds=0;latestReading=nil
            started=Date();runFolder=url
            let t=Timer(timeInterval:1,repeats:true){ [weak self] _ in self?.refresh() }
            clock=t;RunLoop.main.add(t,forMode:.common)
        } catch {result=tr("未能启动 · ","Could not start · ")+error.localizedDescription}
    }
    func refresh() {
        guard active,let url=runFolder else {return}
        if let file=try? FileHandle(forReadingFrom:url.appendingPathComponent("samples.csv")) {
            defer {try? file.close()}
            if let end=try? file.seekToEnd() {
                try? file.seek(toOffset:end>1536 ? end-1536 : 0)
                if let data=try? file.readToEnd(),
                   let row=String(decoding:data,as:UTF8.self).split(whereSeparator:\.isNewline)
                    .reversed().compactMap({CheckRow($0)}).first {
                    latestReading=row;seconds=min(plan.duration,Int(row.elapsed))
                }
            }
        }
        if let started,Date().timeIntervalSince(started)>Double(plan.duration+20) {stop()}
    }
    func stop(){
        guard active,!stopping else {return};stopping=true
        if let url=runFolder {try? Data().write(to:url.appendingPathComponent("STOP"),options:.atomic)}
        if let worker,worker.isRunning {worker.terminate()}
    }
    func quitSafely() {
        guard active else {return}
        stop()
        if let worker,worker.isRunning {worker.waitUntilExit()}
        if let url=runFolder,let report=try? CheckReport(directory:url) {
            _ = try? report.write(to:url)
        }
    }
    private func finished(_ code:Int32,_ url:URL) {
        clock?.invalidate();clock=nil;worker=nil;active=false;stopping=false
        started=nil
        let failure: String
        switch code {
        case 3: failure=tr("预检不通过，请检查电源、开盖及传感器。","Check power, lid and sensors.")
        case 4: failure=tr("Metal 不可用，未加载。","Metal unavailable. No load started.")
        case 5: failure=tr("已有验机在运行。","A test is already running.")
        case 9: failure=tr("无法新建采样文件。","Cannot create sample file.")
        default: failure=tr("进程结束，记录可能不完整。","Test exited. Samples may be incomplete.")
        }
        guard let report=try? CheckReport(directory:url,fallback:failure) else {result=failure;return}
        do {
            latest=try report.write(to:url)
            result=report.complete ? tr("\(plan.rawValue)已完成，报告已保存。","\(ui(plan.rawValue)) complete. Report saved.") : tr("未完成 · ","Incomplete · ")+ui(report.status)
        } catch {result=tr("报告生成失败，已保留现有采样。","Report failed. Samples were kept.")}
    }
    func openReport(){if let latest{ NSWorkspace.shared.open(latest) }}
    func openFolder(){
        do {try Storage.create(folder); NSWorkspace.shared.open(folder)}
        catch {result=tr("无法打开记录目录。","Cannot open the records folder.")}
    }
    var remaining: String { String(format:"%02d:%02d",max(0,plan.duration-seconds)/60,max(0,plan.duration-seconds)%60) }
}
