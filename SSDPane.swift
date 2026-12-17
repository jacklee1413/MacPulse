import SwiftUI

enum SSDTime {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
    static func text(_ date: Date) -> String { formatter.string(from: date) }
}

extension SSDFault {
    var message: String {
        switch self {
        case .unavailable:
            return tr("暂时读不到内置 SSD，保留上次记录，稍后自动重试。","Internal SSD unavailable. Last reading kept. Retrying automatically.")
        case .lower:
            return tr("同一块 SSD 的累计数变小，已保留原记录，等待复核。","The same drive reported a lower count. Previous record kept for review.")
        case .damaged:
            return tr("无法识别记录格式，原文件已保留，暂停写入。","Unknown history format. Original file preserved. Writing paused.")
        case .storage:
            return tr("暂时无法更新本地记录，将自动重试。","Cannot update local history. Retrying automatically.")
        }
    }
}

extension SSDChange {
    var assessment: String {
        switch hypothesis {
        case .clock:
            return tr("系统时间未向前走，无法确定时间范围或原因。","Clock did not advance. Timing and cause unknown.")
        case .crash:
            return tr("可能与系统崩溃后重启有关。报告时间可能晚于崩溃。","A system crash may have preceded a restart. Reports can arrive late.")
        case .update:
            return tr("期间系统版本变化，可能与更新重启有关。","System version changed. A restart during an update is possible.")
        case .interrupted:
            return tr("查到开机，未找到关机标记。可能是强制重启、供电中断或日志缺失。","Boot found without a shutdown marker. Forced restart, power loss or missing logs are possible.")
        case .unclear:
            return tr("原因未明，现有线索不足以判断。","Cause unknown. Insufficient evidence.")
        }
    }

    var details: [String] {
        var lines = [String]()
        if let t = clues.restart { lines.append(tr("开机","Boot") + "  " + SSDTime.text(t)) }
        if let t = clues.shutdown { lines.append(tr("关机标记","Shutdown marker") + "  " + SSDTime.text(t)) }
        if let t = clues.report { lines.append(tr("崩溃报告修改时间","Panic report modified") + "  " + SSDTime.text(t)) }
        if versionChanged { lines.append(tr("期间系统版本有变化","System version changed")) }
        if after.powerCycles > before.powerCycles {
            lines.append(tr("SSD 通电次数","SSD power cycles") + "  +\(after.powerCycles - before.powerCycles)")
        }
        if after.mediaErrors > before.mediaErrors {
            lines.append(tr("介质错误","Media errors") + "  +\(after.mediaErrors - before.mediaErrors)")
        }
        if after.warning != 0 { lines.append(tr("发现时有 SMART 警告","SMART warning at detection")) }
        return lines
    }
}

private struct SSDChangeRow: View {
    let event: SSDChange
    let current: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "bolt.slash.fill").foregroundStyle(.orange)
                Text("\(event.before.count) → \(event.after.count)").fontWeight(.semibold)
                Text("+\(event.delta)").fontWeight(.semibold).foregroundStyle(.orange)
                Spacer()
                if !current { Text(tr("此前的 SSD","Previous SSD")).font(.caption) }
            }
            Text(event.assessment).font(.callout).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow {
                    Text(tr("上次读数","Last reading")).foregroundStyle(.secondary)
                    Text(SSDTime.text(event.before.at))
                }
                GridRow {
                    Text(tr("发现增加","Detected")).foregroundStyle(.secondary)
                    Text(SSDTime.text(event.after.at)).fontWeight(.medium)
                }
            }.font(.callout)
            if event.delta > 1 {
                Text(tr("多次增加合并记录，无法逐次对应时间和原因。","Multiple increases together. Individual times and causes unknown."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !event.details.isEmpty {
                Text(event.details.joined(separator: "   ·   ")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .textSelection(.enabled)
    }
}

extension SSDReview {
    var title: String {
        switch self {
        case .unavailable: return tr("当前无法判断","Assessment unavailable")
        case .warning: return tr("SSD 发出严重警告","SSD critical warning")
        case .newMediaErrors: return tr("新增介质错误","New media errors")
        case .priorMediaErrors: return tr("有介质错误记录","Media errors recorded")
        case .inconsistent: return tr("读数需复核","Check readings")
        case .incomplete: return tr("读数不全，需复核","Incomplete readings")
        case .newShutdown: return tr("新增非安全关机","New unsafe shutdowns")
        case .baseline: return tr("已建立监测基准","Baseline saved")
        case .noSignal: return tr("未见明确故障信号","No clear fault signal")
        }
    }

    func guidance(_ history: SSDHistory) -> String {
        switch self {
        case .unavailable: return tr("请重新读取。","Refresh to try again.")
        case .warning:
            let flags = history.latest.warning
            if flags == 2 {
                return tr("SSD 报告温度越界。暂停高负载，恢复正常温度后复查，持续报警请送检。",
                          "SSD temperature is outside its limits. Pause heavy work. Seek service if the warning persists.")
            }
            return tr("优先备份重要数据，保留警告代码并联系 Apple 检查。","Back up important files and contact Apple with the warning code.")
        case .newMediaErrors:
            return tr("优先备份重要数据，重新读取并联系 Apple 检查。","Back up important files, refresh the reading and contact Apple for a check.")
        case .priorMediaErrors:
            return tr("曾有数据完整性错误。请确认备份并安排检查。","Past data integrity errors. Check backups and arrange a drive check.")
        case .inconsistent:
            return tr("时间或累计值回退，请核对系统时间后重新读取。","Time or a counter went backwards. Check the clock and refresh.")
        case .incomplete:
            return tr("暂时读不到通电时长。请重新读取，其余计数仍会记录。","Power-on hours unavailable. Refresh to retry. Other counters are still tracked.")
        case .newShutdown:
            if history.changes.first?.hypothesis == .crash {
                return tr("重启附近有崩溃报告。优先核查崩溃原因，不能据此确定 SSD 损坏。",
                          "A crash report coincides with a restart. Check the crash first. SSD failure is unconfirmed.")
            }
            return tr("请核对下方记录。新增次数本身无法证明 SSD 损坏。","Review the events below. An increase alone cannot establish drive failure.")
        case .baseline:
            return tr("首次读数只作基准。后续看非安全关机和介质错误有无新增。","First reading only. Watch for new unsafe shutdowns or media errors.")
        case .noSignal:
            let start = history.comparison, latest = history.latest
            if latest.powerCycles > start.powerCycles && latest.powerOnHours == start.powerOnHours {
                return tr("通电次数增加，时长仍在同一小时刻度。唤醒也可能计次，非安全关机未增加。",
                          "More power cycles, same whole hour. Waking may add cycles. No new unsafe shutdowns.")
            }
            return tr("非安全关机未新增。SSD 通电次数可能随唤醒增加，不能据此推算 Mac 开机次数。","No new unsafe shutdowns. Waking can add SSD power cycles, so the count does not measure Mac boots.")
        }
    }

    func tint(dark: Bool) -> Color {
        switch self {
        case .warning, .newMediaErrors: return dark ? .red : Color(red: 0.72, green: 0.11, blue: 0.12)
        case .inconsistent, .priorMediaErrors, .newShutdown, .incomplete:
            return dark ? .orange : Color(red: 0.66, green: 0.31, blue: 0.01)
        case .unavailable, .baseline: return .secondary
        case .noSignal: return dark ? .teal : Color(red: 0, green: 0.40, blue: 0.43)
        }
    }
}

private struct SSDMetric: View {
    let title: String
    let value, start: UInt64?
    let unit: String

    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { String($0) } ?? "—").font(.system(size: 22, weight: .semibold, design: .rounded))
                if value != nil && !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            if let value, let start, value >= start {
                Text(tr("较起点 +","Change +") + String(value - start))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("无法比较","No comparison")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .lineLimit(1).minimumScaleFactor(0.65)
        .accessibilityElement(children: .combine)
    }
}

struct SSDPane: View {
    @ObservedObject var health: SSDMonitor
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(tr("内置 SSD · 累计读数","Internal SSD · Totals"), systemImage: "internaldrive").font(.headline)
                Spacer()
                Text(tr("北京时间","Beijing time")).font(.caption).foregroundStyle(.secondary)
                Button(health.reading ? tr("读取中…","Reading…") : tr("重新读取","Refresh")) {
                    health.poll(force: true)
                }.disabled(health.reading).controlSize(.small)
            }
            if let fault = health.status.fault {
                Label(fault.message, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let state = health.status.history {
                let latest = state.latest
                let added = latest.count - state.baseline.count
                let start = state.comparison
                let review = health.status.review
                let tint = review.tint(dark: colorScheme == .dark)
                HStack(spacing: 4) {
                    SSDMetric(title: tr("通电时间","Power-on time"), value: latest.powerOnHours,
                              start: start.powerOnHours, unit: tr("小时","h"))
                    Divider().frame(height: 40)
                    SSDMetric(title: tr("通电次数","Power cycles"), value: latest.powerCycles,
                              start: start.powerCycles, unit: tr("次",""))
                    Divider().frame(height: 40)
                    SSDMetric(title: tr("非安全关机","Unsafe shutdowns"), value: latest.count,
                              start: start.count, unit: tr("次",""))
                }
                .padding(.vertical, 7).background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 4) {
                    Text(tr("起点 ","From ") + SSDTime.text(start.at))
                    Spacer(minLength: 0)
                    Text((health.status.fault == nil ? tr("最近 ","Latest ") : tr("上次成功 ","Last good ")) + SSDTime.text(latest.at))
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                if health.status.fault == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(review.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                            Spacer(minLength: 0)
                            Text(tr("严重警告 ","Warning ") + (latest.warning == 0 ? tr("无","None") : String(format: "0x%02X", latest.warning)))
                            Divider().frame(height: 12)
                            Text(tr("介质错误 ","Media errors ") + String(latest.mediaErrors))
                        }.font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                        Text(review.guidance(state)).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8).background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                }
                HStack(spacing: 6) {
                    Text(tr("非安全关机记录","Unsafe shutdown history")).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Text(tr("初始 ","Initial ") + String(state.baseline.count)).foregroundStyle(.secondary)
                    Text(tr("监测后新增 +","Since start +") + String(added)).fontWeight(.medium)
                        .foregroundStyle(added > 0 ? Color.orange : .secondary)
                }.font(.callout).lineLimit(1).minimumScaleFactor(0.75)
                if state.changes.isEmpty {
                    VStack(spacing: 5) {
                        Text(tr("监测开始于 ","Monitoring began ") + SSDTime.text(state.baseline.at))
                        Text(tr("此前的累计次数无法追溯到具体时间或原因。","Earlier shutdowns cannot be dated or explained."))
                    }.font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if start.at != state.baseline.at {
                                Text(tr("非安全关机监测开始于 ","Shutdown monitoring began ") + SSDTime.text(state.baseline.at))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if state.previousDrive {
                                Text(tr("设备已更换，新 SSD 单独计算。","Drive changed. New baseline set.")).font(.caption)
                            }
                            ForEach(state.changes) { event in
                                SSDChangeRow(event: event, current: event.after.drive == latest.drive)
                            }
                        }
                    }
                }
            } else {
                Spacer()
                if health.status.fault == nil {
                    Text(tr("正在读取内置 SSD 的首次计数…","Reading the internal SSD for the first time…"))
                }
                Spacer()
            }
            Text(tr("启动、唤醒及运行时约每分钟读取。时间范围和原因仅供排查。",
                    "Checked at launch, on wake and about every minute. Causes are estimates."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(height: 310, alignment: .top)
    }
}
