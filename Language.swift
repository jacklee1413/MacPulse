import Foundation
import Combine

// Language affects presentation only. Stable event keys, on-disk paths and
// the protocol shared with the load-test helper remain language independent.
final class InterfaceLanguage: ObservableObject {
    static let shared=InterfaceLanguage()
    private let key="HeatTrailEnglish"
    @Published private(set) var english:Bool
    init() {
        #if CHECK
        english=false
        #else
        let system=Locale.preferredLanguages.first ?? "en"
        english=UserDefaults.standard.object(forKey:key) as? Bool ?? !system.hasPrefix("zh")
        #endif
    }
    func select(english:Bool) {
        self.english=english
        #if !CHECK
        UserDefaults.standard.set(english,forKey:key)
        #endif
    }
}

func tr(_ zh:String,_ en:String) -> String { InterfaceLanguage.shared.english ? en:zh }

func ui(_ key:String) -> String {
    guard InterfaceLanguage.shared.english else {return key}
    return interfaceLabels[key] ?? key
}

private let interfaceLabels:[String:String] = [
    "散热":"Cooling", "应用":"Apps", "记录":"Events", "验机":"Tests", "24 小时":"24 hours",
    "正常":"Normal", "偏高":"Elevated", "紧张":"High", "未知":"Unknown",
    "轻度升温":"Fair", "较高":"Serious", "严重":"Critical",
    "无法读取":"Unavailable", "等待起转":"Starting", "已停转":"Stopped", "减速中":"Slowing", "转动中":"Running",
    "供电未知":"Power unknown", "电池供电":"On battery", "接电 · 充电中":"Charging", "已接电":"Plugged in",
    "未见":"None", "未知状态":"Unknown", "采样中":"Sampling", "空闲":"Idle", "有降频":"Throttled", "有触发":"Detected",
    "性能核":"Performance", "超级核":"Super",
    "温度":"Heat", "系统":"System", "转速":"Fan", "体感":"Note","卡顿":"Slowdown","调整复查":"Check change", "内存":"Memory",
    "GPU 热降频":"GPU throttle", "CPU 限频信号":"CPU limit",
    "键盘区":"Keyboard", "底壳中上部":"Underside", "掌托":"Palm rest",
    "不明显":"Neutral", "偏暖":"Warm", "有点烫":"Hot", "烫得不适":"Too hot",
    "脉温验机":"HeatTrail test", "散热验机":"Thermal test", "GPU 对照":"GPU comparison",
    "基线":"Baseline", "中等负载":"Moderate load", "CPU 高负载":"High CPU load",
    "单独 GPU":"GPU only", "间隔降温":"Cooling interval", "停止后降温":"Recovery",
    "记录文件无法读取，旧文件保留，本次只在内存中记录。":"Cannot read events. Keeping the file intact and using memory only.",
    "记录保存失败，本次只在内存中记录。":"Cannot save events. Using memory only.",
    "需要在系统设置的登录项中允许脉温。":"Allow HeatTrail in System Settings → Login Items.",
    "外接电源已断开或无法确认供电":"External power lost or unknown",
    "屏幕已合上或无法确认开盖":"Lid closed or lid state unknown",
    "macOS 报告较高或严重热压力":"High thermal pressure",
    "达到 GPU 对照停止线 95°C":"GPU test stopped at 95°C",
    "必要的传感器不可用":"Required sensors unavailable",
    "达到本测试的保守停止线 105°C":"Test stopped at 105°C",
    "Metal 计算失败":"Metal computation failed",
    "手动停止或监护进程已退出":"Stopped manually or controller exited",
    "采样中断，停止负载":"Load stopped after a sampling gap",
    "写入采样失败":"Cannot write samples", "传感器响应超时":"Sensor timed out",
    "CPU 采样中断":"CPU sampling interrupted",
    "基线温度偏高，未启动负载":"Baseline too warm to start",
    "阶段开始前温度较高，对照停止":"Too warm to start the next stage",
    "风扇持续未跟上目标":"Fans remained below target",
    "多次达到本测试停止线 100°C":"Repeated readings at 100°C",
    "用户已停止":"Stopped by user", "记录未写完":"Incomplete log",
    "完成":"Complete", "未取得完成标记":"Completion unknown"
]

func displayDuration(_ seconds:Double,_ upper:Double?=nil,detail:Bool=false) -> String {
    let raw=limitText(seconds,upper,detail:detail)
    guard InterfaceLanguage.shared.english else {return raw}
    return raw.replacingOccurrences(of:"毫秒",with:"ms").replacingOccurrences(of:" 秒",with:" s")
        .replacingOccurrences(of:"时",with:"h ").replacingOccurrences(of:"分",with:"m ")
        .replacingOccurrences(of:"秒",with:"s").replacingOccurrences(of:"，",with:", ")
}

// Decode only complete, printable UTF-8 sequences rendered as BSD vis meta
// bytes. Keep incomplete sequences, ordinary ASCII and original event files intact.
func processLabel(_ value:String)->String {
    guard value.contains("M-") else {return value}
    let bytes=Array(value.utf8)
    func meta(_ i:Int)->UInt8? {
        guard i+2<bytes.count,bytes[i]==77 else {return nil}
        let ch=bytes[i+2]
        if bytes[i+1]==45 && (32...126).contains(ch) {return ch | 128}
        if bytes[i+1]==94 && (64...95).contains(ch) {return (ch-64) | 128}
        return nil
    }
    var i=0,result=[UInt8]()
    result.reserveCapacity(bytes.count)
    while i<bytes.count {
        if let first=meta(i),(194...244).contains(first) {
            let length=first<224 ? 2:(first<240 ? 3:4)
            var run=[first]
            for k in 1..<length {
                guard let next=meta(i+3*k),(128...191).contains(next) else {break}
                run.append(next)
            }
            if run.count==length,let decoded=String(bytes:run,encoding:.utf8),
               decoded.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                result+=run;i+=length*3;continue
            }
        }
        result.append(bytes[i]);i+=1
    }
    return String(decoding:result,as:UTF8.self)
}

func eventText(_ kind:String,_ source:String) -> String {
    let raw=(kind=="CPU" || kind=="内存") ? processLabel(source):source
    guard InterfaceLanguage.shared.english else {return raw}
    switch kind {
    case "温度":return raw.replacingOccurrences(of:"本段最高 ",with:"Peak ")
    case "系统":return "Thermal state · "+ui(String(raw.dropFirst("热状态 · ".count)))
    case "转速":return raw.replacingOccurrences(of:"风扇 ",with:"Fan ").replacingOccurrences(of:" 持续低于目标转速",with:" below target")
    case "体感":return raw.components(separatedBy:" · ").map(ui).joined(separator:" · ")
    case "内存","CPU":
        guard let separator=raw.range(of:" · ",options:.backwards) else {return raw}
        let label=raw[separator.upperBound...].replacingOccurrences(of:"单核 ",with:"1 core ")
            .replacingOccurrences(of:"占整机 ",with:"total ").replacingOccurrences(of:"驻留 ",with:"RSS ")
        return String(raw[..<separator.lowerBound])+" · "+label
    default:return raw
    }
}

extension Event {
    var displayTitle:String {
        if let g=limit {return tr("本段累计 ","Duration ")+displayDuration(g.seconds,g.upperSeconds)}
        return eventText(kind,title)
    }
}

extension CheckPlan {
    var displayName:String { tr(title, ui(rawValue)+" · "+String(duration/60)+" min") }
}
