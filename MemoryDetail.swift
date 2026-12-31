import SwiftUI
import ServiceManagement

struct MemoryBreakdown: Codable, Equatable {
    let privatePages,wired,compressed:Double
    var used:Double {privatePages+wired+compressed}

    init?(_ raw:PulseMemoryData,used:Double,total:Double) {
        privatePages=raw.privateGB;wired=raw.wiredGB;compressed=raw.compressedGB
        guard [privatePages,wired,compressed].allSatisfy({ $0.isFinite && $0>=0 }),
              Point.percent(used:self.used,total:total) != nil,
              abs(self.used-used)<0.01 else{return nil}
    }
}

enum MemorySource:CaseIterable, Hashable {
    case apps,system,other

    init(_ path:String) {
        if path=="/System/Applications/Siri AI.app" {
            self = .system
        } else if path.hasSuffix(".app") && (path.hasPrefix("/System/Applications/") ||
            path.hasPrefix("/System/Cryptexes/App/System/Applications/") ||
            path.hasPrefix("/System/Volumes/Preboot/Cryptexes/App/System/Applications/")) {
            self = .apps
        } else if ["/System/","/usr/libexec/","/usr/sbin/","/sbin/"].contains(where:{path.hasPrefix($0)}) {
            self = .system
        } else if path.hasPrefix("/") && path.hasSuffix(".app") {
            self = .apps
        } else {
            self = .other
        }
    }

    var title:String {
        switch self {
        case .apps:return tr("App","Apps")
        case .system:return tr("macOS 路径进程","macOS components")
        case .other:return tr("其他进程","Other processes")
        }
    }
    var filterTitle:String {
        switch self {
        case .apps:return "App"
        case .system:return tr("系统","System")
        case .other:return tr("其他","Other")
        }
    }
}

struct ResidentBreakdown {
    private let sums:[MemorySource:Double]
    let total:Double
    init(_ apps:[Item]) {
        var sums=[MemorySource:Double]()
        for app in apps where app.mb.isFinite && app.mb>=0 {
            sums[MemorySource(app.id),default:0]+=app.mb
        }
        self.sums=sums;total=sums.values.reduce(0,+)
    }
    func megabytes(_ source:MemorySource)->Double {sums[source,default:0]}
    func share(_ source:MemorySource)->Double? {Point.percent(used:megabytes(source),total:total)}
}

struct MemoryDetailCard:View {
    let sample:Sample
    @Binding var source:MemorySource?
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            let total=Point.memoryGB
            let point=sample.point
            HStack {
                Text(tr("整机物理内存","Physical memory")).fontWeight(.semibold)
                Spacer()
                if let used=point.memoryPercent {
                    Text(fmt(point.used," GiB")+" / "+fmt(total," GiB")+" · "+fmt(used,"%",digits:0))
                        .monospacedDigit().fontWeight(.medium)
                } else {Text("—")}
            }
            if let parts=point.memoryBreakdown {
                HStack(spacing:6) {
                    physicalCell(tr("有线内存","Wired"),value:parts.wired,total:total)
                    physicalCell(tr("未压缩进程页","Process pages"),value:parts.privatePages,total:total)
                    physicalCell(tr("压缩内存","Compressed"),value:parts.compressed,total:total)
                }
                Text(tr("有线内存供系统等保留。进程页同时包含系统和 App。",
                        "Wired memory is reserved for macOS and other components. Process pages include system and app memory."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                Text(tr("进程驻留估算","Resident process memory")).fontWeight(.semibold)
                Spacer()
                Text(tr("占已采样进程驻留合计","Share of sampled resident memory"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let resident=ResidentBreakdown(sample.apps)
            HStack(spacing:6) {
                ForEach(MemorySource.allCases,id:\.self){kind in
                    if let percent=resident.share(kind) {
                        let label=size(resident.megabytes(kind))+" · "+fmt(percent,"%",digits:0)
                        cell(kind.title,detail:label)
                    } else {cell(kind.title,detail:"—")}
                }
            }
            Picker(tr("进程来源","Process source"),selection:$source) {
                Text(tr("全部","All")).tag(nil as MemorySource?)
                ForEach(MemorySource.allCases,id:\.self){kind in
                    Text(kind.filterTitle).tag(kind as MemorySource?)
                }
            }.pickerStyle(.segmented).labelsHidden()
            Text(tr("按可执行文件路径分组。macOS 路径组也包含 App 调用的系统组件。驻留量含共享页，筛选只影响列表。",
                    "Grouped by executable path. The macOS group includes services used by apps. Resident totals may double-count shared pages."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Button(tr("管理登录与后台项目…","Manage login and background items…")){
                SMAppService.openSystemSettingsLoginItems()
            }.controlSize(.small).help(tr("打开 macOS 的登录项与扩展设置。","Open macOS Login Items & Extensions."))
        }.padding(9).background(.secondary.opacity(0.075),in:RoundedRectangle(cornerRadius:8))
    }

    private func physicalCell(_ title:String,value:Double,total:Double)->some View {
        let percent=Point.percent(used:value,total:total).map{fmt($0,"%",digits:0)} ?? "—"
        return cell(title,detail:fmt(value," GiB")+" · "+percent)
    }
    private func cell(_ title:String,detail:String)->some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(detail).font(.caption.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
