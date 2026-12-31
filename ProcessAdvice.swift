import AppKit
import SwiftUI
import ServiceManagement

// A row can aggregate dozens of helpers. Only a unique, ordinary GUI app can
// receive a quit request. Never resolve a target from the displayed name or RSS.
struct QuitIdentity:Equatable {
    let path,bundle:String
    let pid:pid_t
    let launched:Date
    var eligible:Bool {
        guard MemorySource(path) == .apps, pid>1, pid != getpid(), !bundle.isEmpty,
              bundle != Bundle.main.bundleIdentifier, bundle != "org.macpulse.monitor",
              !["com.apple.campo","com.apple.finder","com.apple.dock","com.apple.systempreferences",
                "com.apple.loginwindow","com.apple.Siri"].contains(bundle) else{return false}
        if path.hasPrefix("/System/") || bundle.hasPrefix("com.apple.") {
            return ["com.apple.Preview","com.apple.TextEdit","com.apple.calculator",
                    "com.apple.Notes","com.apple.Safari","com.apple.mail","com.apple.Music",
                    "com.apple.Photos","com.apple.iCal","com.apple.Maps","com.apple.reminders"].contains(bundle)
        }
        return true
    }
    @MainActor static func lookup(_ path:String)->(QuitIdentity,NSRunningApplication)? {
        guard MemorySource(path) == .apps else{return nil}
        let matches=NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleURL?.path==path && $0.activationPolicy == .regular
        }
        guard matches.count==1,let app=matches.first,app.isFinishedLaunching,
              let id=app.bundleIdentifier,let date=app.launchDate,
              app.executableURL?.path.hasPrefix(path+"/Contents/MacOS/")==true else{return nil}
        let identity=Self(path:path,bundle:id,pid:app.processIdentifier,launched:date)
        return identity.eligible ? (identity,app):nil
    }
    enum Outcome {case changed,declined,requested}
    @MainActor func request()->Outcome {
        guard eligible,let (current,app)=Self.lookup(path),current==self,!app.isTerminated else{return .changed}
        return app.terminate() ? .requested:.declined
    }
}

struct ProcessReview {
    let item:Item
    let target:QuitIdentity?
    let recentFront:Bool
    let pressure:MemoryPressure?
    let sampled:Date
    @MainActor init(_ item:Item,sample:Sample,front:String,now:Date=Date()) {
        let age=now.timeIntervalSince(sample.appsAt)
        let identity=(0...12).contains(age) ? QuitIdentity.lookup(item.id)?.0:nil
        self.init(item:item,target:identity.flatMap{$0.launched<=sample.appsAt ? $0:nil},
                  recentFront:item.id==front,pressure:sample.point.fresh(at:now)?.pressure,sampled:sample.appsAt)
    }
    init(item:Item,target:QuitIdentity?,recentFront:Bool,pressure:MemoryPressure?,sampled:Date) {
        self.item=item;self.target=target;self.recentFront=recentFront;self.pressure=pressure;self.sampled=sampled
    }

    var siri:Bool {item.id=="/System/Applications/Siri AI.app" || (MemorySource(item.id) == .system && item.name.lowercased().contains("siri"))}
    var title:String {
        if target==nil {return MemorySource(item.id) == .system ? tr("建议保留系统组件","Keep this system component"):tr("请在所属应用中管理","Manage in its parent app")}
        if recentFront || item.cpu>=50 {return tr("可能正在工作，建议保留","May be busy. Keep open for now")}
        if pressure == .warning || pressure == .critical {return tr("内存有压力，不用时可退出","Memory pressure · Quit if unused")}
        return tr("如暂时不用，可正常退出","Can quit if unused")
    }
    var reason:String {
        if siri {return tr("这是 Siri 相关组件。可在系统设置里关闭不需要的功能。即使开关已关，macOS 仍可能按需加载组件。","Review Siri settings. macOS may still load related components when Siri is off.")}
        if target != nil {
            if recentFront || item.cpu>=50 {return tr("它最近在前台或 CPU 占用较高。请先确认没有通话、下载、同步或未保存的工作。","Recently in front or using CPU. Check for calls, transfers, sync and unsaved work.")}
            return tr("低 CPU 占用无法证明应用空闲。退出会关闭整个应用的窗口，后台任务也可能中断。","Low CPU does not prove inactivity. Quitting closes the entire app and may interrupt background work.")
        }
        guard MemorySource(item.id) == .system else {
            return tr("无法确认是唯一可退出的普通应用。请先在原应用检查任务，或查看登录项。","No single eligible desktop app could be confirmed. Check its parent app or login items.")
        }
        switch item.name {
        case "WindowServer","loginwindow","Dock","Finder":
            return tr("负责桌面、窗口或登录会话。请关闭不用的窗口，保留这个进程。","Part of the desktop or login session. Close unused windows instead.")
        case "SetStoreUpdateService","softwareupdated","storeagent","appstoreagent":
            return tr("可能与更新任务有关。请先检查系统或 App Store 是否正在更新，完成后再看占用。","May handle updates. Check System Settings or the App Store and let updates finish.")
        case "ShareSheetUI","MediaRemoteUIService":
            return tr("为应用提供分享或媒体控制界面。关闭不用的分享窗口或播放界面即可。","Provides sharing or playback controls. Dismiss unused sharing or player windows.")
        case "mds","mds_stores","mdworker","mdworker_shared":
            return tr("Spotlight 在整理搜索索引。可等索引完成后再看占用。","Spotlight indexes files for search. Check again after indexing finishes.")
        default:
            if item.name.contains("WebKit") {return tr("多个应用可调用网页服务。先关闭不用的网页或窗口，再观察内存压力。","Apps share web services. Close unused tabs or windows and check memory pressure.")}
            return tr("应用也会调用这类组件。无法确认停用的影响，系统还可能重新启动它。","Apps may depend on this service. The effect of stopping it is unclear and macOS may restart it.")
        }
    }
}

struct ProcessAdvicePane:View {
    let review:ProcessReview
    let close:()->Void
    @State private var confirming=false
    @State private var result:QuitIdentity.Outcome?
    @State private var finished=false
    @State private var settingsFailed=false
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Button(action:close){Label(tr("返回排名","Back to ranking"),systemImage:"chevron.left")}
                Text(verbatim:review.item.name).font(.title2.bold()).textSelection(.enabled)
                Text(verbatim:review.item.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Text(clockText(review.sampled))
                    Spacer()
                    Text(tr("驻留估算 ","Resident ")+size(review.item.mb))
                    Text(tr("· \(review.item.count) 个进程","· \(review.item.count) processes"))
                }.font(.callout)
                VStack(alignment:.leading,spacing:8) {
                    Label(review.title,systemImage:review.target == nil ? "shield":"info.circle").font(.headline)
                    Text(review.reason)
                    Text(review.pressure?.advice ?? tr("内存压力未知。","Memory pressure unknown.")).font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                    .background(.teal.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                if let target=review.target {
                    if let result {
                        switch result {
                        case .changed:Text(tr("目标已变化，未执行。请返回排名重新选择。","Target changed. Select the app again."))
                        case .declined:Text(tr("退出请求未获接受。请在应用内检查。","Quit request declined. Check the app."))
                        case .requested:
                            Text(finished ? tr("原应用实例已退出。请稍后复查内存压力。","Original instance exited. Recheck pressure shortly."):
                                tr("已请求正常退出，尚未确认退出。请留意保存提示。","Quit requested. Waiting for exit. Check for save prompts."))
                                .task {
                                    for _ in 0..<20 {
                                        guard !Task.isCancelled else{return}
                                        let live=NSRunningApplication(processIdentifier:target.pid)
                                        if live==nil || live?.isTerminated==true || (live?.launchDate != nil && live?.launchDate != target.launched) {
                                            finished=true;return
                                        }
                                        try? await Task.sleep(nanoseconds:500_000_000)
                                    }
                                }
                        }
                    } else {
                        Button(tr("正常退出应用…","Quit application…")){confirming=true}
                            .alert(tr("退出整个应用「\(review.item.name)」？","Quit \(review.item.name)?"),isPresented:$confirming) {
                                Button(tr("取消","Cancel"),role:.cancel){}
                                Button(tr("确认退出","Quit"),role:.destructive){result=target.request()}
                            } message:{
                                Text(tr("请先保存工作并确认可以中断任务。仅请求正常退出，保留应用的保存提示。","Save your work and check for active tasks first. This requests a normal quit with save prompts."))
                            }
                    }
                    Text(tr("驻留量含共享页，不能据此预测可释放的容量。退出一次不会修改登录项。","Shared pages make savings uncertain. Quitting once leaves login settings unchanged.")).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if review.siri {
                    Button(tr("打开 Apple 智能与 Siri 设置…","Open Apple Intelligence & Siri…")){
                        settingsFailed = !NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                    }
                    if settingsFailed {Text(tr("请从系统设置手动打开 Siri。","Open Siri from System Settings."))}
                }
                Button(tr("管理登录与后台项目…","Manage login and background items…")){SMAppService.openSystemSettingsLoginItems()}
                Text(tr("只调整你认识且确定不再需要的项目。","Only change items you recognize and no longer need.")).font(.caption).foregroundStyle(.secondary)
            }.fixedSize(horizontal:false,vertical:true).padding(16)
        }
    }
}
