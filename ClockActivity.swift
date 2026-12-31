import Foundation
import Combine

func limitDuration(_ value:Double) -> String {
    guard value.isFinite,value>=0 else {return "—"}
    if value==0 {return "0 秒"}
    if value<0.001 {return "<1 毫秒"}
    if value<1 {return fmt(value*1000," 毫秒",digits:0)}
    if value<60 {return fmt(value," 秒",digits:2)}
    if value<3600 {return "\(Int(value)/60)分\(Int(value)%60)秒"}
    return "\(Int(value)/3600)时\(Int(value)/60%60)分"
}

// Round bounds outwards. Overlapping CPU signals do not supply a union counter.
func limitText(_ seconds:Double,_ upper:Double?,detail:Bool=false)->String {
    guard let upper,upper>seconds else {return limitDuration(seconds)}
    let scale=seconds<1 ? 1000.0:seconds<60 ? 100.0:seconds<3600 ? 1.0:1/60.0
    let low=(seconds*scale).rounded(.down)/scale
    let high=(upper*scale).rounded(.up)/scale
    let lower=low==0 ? ">0 秒":"≥"+limitDuration(low)
    return detail ? lower+"，≤"+limitDuration(high):lower
}

enum Chip:String {
    case cpu="CPU",gpu="GPU"
    var event:String {self == .cpu ? "CPU 限频信号":"GPU 热降频"}
    func reset(){if self == .cpu {cpuClockReset()}else{gpuClockReset()}}
    func sample()->ClockSample {self == .cpu ? ClockSample(cpuClockRead()):ClockSample(gpuClockRead())}
}

struct ClockSample {
    let seconds,activeMHz,limitedSeconds,upperSeconds:Double
    let cpu:CPUClockData?
    init(_ g:GPUClockData){
        seconds=g.seconds;activeMHz=g.activeMHz
        limitedSeconds=g.limitedSeconds;upperSeconds=g.limitedSeconds;cpu=nil
    }
    init(_ c:CPUClockData){
        seconds=c.seconds;activeMHz=c.activeMHz
        limitedSeconds=c.limitedSeconds;upperSeconds=c.upperSeconds;cpu=c
    }
}

// A run groups adjacent nonzero windows. Its time excludes gaps and idle windows.
struct ClockLimit:Codable,Identifiable {
    var id=UUID()
    let from:Date
    var through:Date
    var seconds=0.0
    var upperSeconds:Double? // absent on older GPU records and exact intervals
    var windows=0
    var lastMHz:Double?
    var duration:String {limitText(seconds,upperSeconds)}
}

struct ClockActivity:Codable {
    private(set) var at:Date?
    private(set) var interval=0.0
    private(set) var mhz:Double?
    private(set) var cpu:CPUClockData?
    private(set) var limited:Double?
    private(set) var upper:Double?
    private(set) var total=0.0
    private(set) var totalUpper=0.0
    private(set) var observed=0.0
    private(set) var recent:ClockLimit?
    private(set) var gaps=false

    init(recent:ClockLimit?=nil){self.recent=recent}

    var detected:Bool {(limited ?? 0)>0}
    static func frequencyText(_ v:Double)->String {
        guard v.isFinite,v>=0 else {return "—"}
        return v==0 ? "空闲":fmt(v," MHz",digits:0)
    }
    var frequency:String {
        guard let v=mhz else {return interval==0 ? "采样中":"—"}
        return Self.frequencyText(v)
    }
    var status:String {
        guard limited != nil else {return interval==0 ? "采样中":"未知"}
        return detected ? (cpu == nil ? "有降频":"有触发"):"未见"
    }
    var totalText:String {observed>0 ? limitText(total,totalUpper):"—"}
    var latestText:String {recent?.duration ?? "—"}

    mutating func resetInterval(){
        at=nil;interval=0;mhz=nil;cpu=nil;limited=nil;upper=nil
    }
    mutating func consume(_ v:ClockSample, at now:Date) {
        let dt=v.seconds
        let gap=at.map{now.timeIntervalSince($0)}
        let consecutive=detected
        let interrupted=gap.map{ $0<=0 || $0>6 || abs($0-dt)>0.6 } ?? false
        at=now
        cpu=nil;limited=nil;upper=nil
        guard !interrupted,dt.isFinite,(0.25...6).contains(dt) else {
            interval=dt==0 ? 0:-1;mhz=nil
            if observed>0 {gaps=true}
            return
        }
        interval=dt
        cpu=v.cpu
        let maxMHz:Double=v.cpu == nil ? 4000:8000
        mhz=v.activeMHz.isFinite && (0...maxMHz).contains(v.activeMHz) ? v.activeMHz:nil
        guard v.limitedSeconds.isFinite,v.upperSeconds.isFinite,v.limitedSeconds>=0,
              v.upperSeconds>=v.limitedSeconds,v.upperSeconds<=dt+0.20,
              v.limitedSeconds>0 || v.upperSeconds==0 else {
            gaps=true;return
        }
        observed+=dt
        limited=v.limitedSeconds;upper=v.upperSeconds
        guard v.limitedSeconds>0 else {return}
        var run=(consecutive ? recent:nil) ?? ClockLimit(from:now.addingTimeInterval(-dt),through:now)
        run.through=now
        if run.upperSeconds != nil || v.upperSeconds>v.limitedSeconds {
            run.upperSeconds=(run.upperSeconds ?? run.seconds)+v.upperSeconds
        }
        run.seconds+=v.limitedSeconds
        run.windows+=1
        run.lastMHz=mhz.flatMap{$0>0 ? $0:nil}
        recent=run
        total+=v.limitedSeconds;totalUpper+=v.upperSeconds
    }
}

// Each chip has an independent queue and baseline. Neither blocks app rankings.
final class ClockTracker: ObservableObject {
    let chip:Chip
    @Published private(set) var reading=ClockActivity()
    private let queue:DispatchQueue
    private var timer:Timer?
    private var busy=false
    private var generation=0
    var onLimit:((ClockLimit,Bool)->Void)?

    init(_ chip:Chip){
        self.chip=chip
        queue=DispatchQueue(label:"org.macpulse.monitor."+chip.rawValue,qos:.utility)
    }
    // Counters accumulate between reads. Keep the interval within the valid
    // six-second counter window, returning to 2 s while the panel is visible.
    var detailVisible=false
    private var nextDue:TimeInterval=0
    func start(previous:ClockLimit?){
        reading=ClockActivity(recent:previous)
        restart()
    }
    func refreshIfStale(){
        if let at=reading.at,abs(at.timeIntervalSinceNow)>6 {restart()}
    }
    func restart(){
        timer?.invalidate()
        if reading.detected,let group=reading.recent {onLimit?(group,true)}
        generation+=1
        busy=false
        reading.resetInterval()
        queue.async { [chip] in chip.reset() }
        tick()
        nextDue=ProcessInfo.processInfo.systemUptime+3.6
        let t=Timer(timeInterval:2,repeats:true){ [weak self] _ in
            guard let self else{return}
            let now=ProcessInfo.processInfo.systemUptime
            if self.detailVisible || self.reading.detected || now>=self.nextDue {
                self.tick();self.nextDue=now+3.6
            }
        }
        t.tolerance=0.08
        timer=t
        RunLoop.main.add(t,forMode:.common)
    }
    deinit {timer?.invalidate()}
    private func tick(){
        guard !busy else {return}
        busy=true
        let epoch=generation
        queue.async { [weak self,chip] in
            let raw=chip.sample(),stamp=Date()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation==epoch else {return}
                self.busy=false
                if abs(stamp.timeIntervalSinceNow)>6 {self.restart();return}
                self.accept(raw,at:stamp)
            }
        }
    }
    func display(_ value:ClockActivity){reading=value}
    func accept(_ sample:ClockSample,at time:Date){
        let wasActive=reading.detected
        var next=reading
        next.consume(sample,at:time)
        reading=next
        if let group=next.recent, next.detected || wasActive {
            onLimit?(group,!next.detected || !wasActive || group.windows%15==0)
        }
    }
}
