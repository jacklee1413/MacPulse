import Foundation
import SQLite3

// A display name is the only process identifier that leaves the live sample.
struct TopApps: Codable, Equatable {
    struct Row: Codable, Equatable {
        let name: String
        let cpu, mb: Double
    }
    let at: Date
    let rows: [Row]

    init?(_ sample: Sample) {
        guard abs(sample.appsAt.timeIntervalSince(sample.point.at)) <= 2 else { return nil }
        var top = [Item]()
        for item in sample.apps where item.cpu.isFinite && item.cpu >= 0 && item.mb.isFinite && item.mb >= 0 {
            let index = top.firstIndex { item.cpu > $0.cpu || (item.cpu == $0.cpu && item.id < $0.id) } ?? top.count
            if index < 3 {
                top.insert(item, at: index)
                if top.count > 3 { top.removeLast() }
            }
        }
        guard !top.isEmpty else { return nil }
        at = sample.appsAt
        rows = top.map { Row(name:String($0.name.prefix(100)), cpu:$0.cpu, mb:$0.mb) }
    }
}

struct TrailMoment: Codable {
    let at: Date
    let temperature, cpu, gpu: Double
    let fans: [FanValue]
    var top: TopApps?
    init(_ sample: Sample) {
        let p=sample.point
        at=p.at
        temperature=p.peak
        cpu=p.cpu
        gpu=p.gpu
        fans=p.fans
        top=TopApps(sample)
    }
    func value(cpuMode: Bool) -> Double? {
        if cpuMode { return (0...100).contains(cpu) ? cpu : nil }
        return temperature > 0 && temperature.isFinite ? temperature : nil
    }
}

// Bucket by absolute time, including across daylight saving changes. The CPU
// peak and thermal peak may be different samples from the same minute.
struct TrailMinute: Codable, Identifiable {
    let id: Int
    var heat, load: TrailMoment?
    var gpuPeak:Double?
    var hasGap:Bool?
    static func key(_ date:Date) -> Int { Int(floor(date.timeIntervalSince1970 / 60)) }
    func moment(_ cpuMode: Bool) -> TrailMoment? { cpuMode ? load : heat }
    mutating func include(_ sample:Sample) {
        let m=TrailMoment(sample)
        if (0...100).contains(m.gpu),m.gpu >= (gpuPeak ?? -1) {gpuPeak=m.gpu}
        if let t=m.value(cpuMode:false), t >= (heat?.temperature ?? -1) { heat=m }
        if let c=m.value(cpuMode:true), c >= (load?.cpu ?? -1) { load=m }
    }
    mutating func attach(_ top:TopApps, at:Date) {
        if heat?.at == at { heat?.top=top }
        if load?.at == at { load?.top=top }
    }
}

struct DayTrail {
    static let capacity=24*60
    static let hotCount=120
    private var previous:Date?
    private(set) var minutes=[TrailMinute]()
    init(_ minutes:[TrailMinute]=[]) { self.minutes=minutes }
    mutating func refreshTail(_ tail:[TrailMinute]){
        guard let first=tail.first,let last=tail.last else{return}
        minutes.removeAll{$0.id>=first.id || $0.id<=last.id-Self.capacity}
        minutes.append(contentsOf:tail)
    }
    mutating func trimCache(){
        if minutes.count>Self.hotCount { minutes=Array(minutes.suffix(Self.hotCount)) }
    }
    mutating func mergeOlder(_ loaded:DayTrail){
        guard let first=minutes.first,let end else {self=loaded;return}
        minutes=loaded.minutes.filter{$0.id<first.id && $0.id>end-Self.capacity}+minutes
    }
    var end:Int? { minutes.last?.id }
    var start:Int? { end.map { $0 - Self.capacity + 1 } }

    // Return the closed minute for batched persistence. Never invent missing samples.
    mutating func record(_ sample:Sample) -> TrailMinute? {
        let key=TrailMinute.key(sample.point.at)
        let gap=previous.map{sample.point.at.timeIntervalSince($0)}
        let broken=gap.map{$0<0 || $0>12} ?? false
        previous=sample.point.at
        if key == end {
            if broken || gap==nil {minutes[minutes.count-1].hasGap=true}
            minutes[minutes.count-1].include(sample)
            return nil
        }
        let closed=minutes.last
        if let end, key<end { minutes.removeAll { $0.id > key } }
        while let first=minutes.first, first.id <= key-Self.capacity { minutes.removeFirst() }
        if end != key {
            var m=TrailMinute(id:key)
            if broken {m.hasGap=true}
            minutes.append(m)
        }
        minutes[minutes.count-1].include(sample)
        return closed
    }
    mutating func attach(_ sample:Sample) {
        if let top=TopApps(sample), let i=minutes.indices.last,
           minutes[i].id == TrailMinute.key(sample.point.at) {
            minutes[i].attach(top,at:sample.point.at)
        }
    }
    func maximum(_ cpuMode:Bool) -> TrailMinute? {
        minutes.lazy.filter { $0.moment(cpuMode) != nil }.max {
            ($0.moment(cpuMode)?.value(cpuMode:cpuMode) ?? -1) <
            ($1.moment(cpuMode)?.value(cpuMode:cpuMode) ?? -1)
        }
    }
    func adjacent(_ key:Int, forward:Bool, cpuMode:Bool) -> Int? {
        if forward { return minutes.first { $0.id>key && $0.moment(cpuMode) != nil }?.id }
        return minutes.last { $0.id<key && $0.moment(cpuMode) != nil }?.id
    }
}

// This database is separate from legacy events and inspection files. Open once,
// read on launch, then use only on Monitor's serial writer queue.
final class TrailStore {
    enum Failure: Error { case database, invalidRow }
    private var db:OpaquePointer?
    init(folder:URL) throws {
        try Storage.create(folder)
        let url=folder.appendingPathComponent("history.sqlite")
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK else {throw Failure.database}
        sqlite3_busy_timeout(db,1000)
        try run("PRAGMA cache_size = -384")
        try run("CREATE TABLE IF NOT EXISTS minutes (stamp INTEGER PRIMARY KEY, data BLOB NOT NULL)")
    }
    deinit { sqlite3_close(db) }
    private func run(_ sql:String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else {throw Failure.database}
    }
    private func statement(_ sql:String) throws -> OpaquePointer {
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK,let stmt else {throw Failure.database}
        return stmt
    }
    func load(now:Date,limit:Int=DayTrail.capacity) throws -> DayTrail {
        let end=TrailMinute.key(now)
        let stmt=try statement("SELECT stamp,data FROM minutes WHERE stamp > \(end-DayTrail.capacity) AND stamp <= \(end) ORDER BY stamp DESC LIMIT \(limit)")
        defer {sqlite3_finalize(stmt)}
        var result=[TrailMinute]()
        result.reserveCapacity(limit)
        let decoder=JSONDecoder()
        while true {
            let status=sqlite3_step(stmt)
            if status == SQLITE_DONE {break}
            guard status==SQLITE_ROW else {throw Failure.database}
            let n=Int(sqlite3_column_bytes(stmt,1))
            guard (1...65536).contains(n),let bytes=sqlite3_column_blob(stmt,1) else {throw Failure.invalidRow}
            let row=try decoder.decode(TrailMinute.self,from:Data(bytes:bytes,count:n))
            guard row.id == sqlite3_column_int64(stmt,0) else {throw Failure.invalidRow}
            for m in [row.heat,row.load].compactMap({$0}) {
                guard m.at.timeIntervalSince1970 >= Double(row.id)*60,
                      m.at.timeIntervalSince1970 < Double(row.id+1)*60,
                      m.fans.count<=2,(m.top?.rows.count ?? 0)<=3 else {throw Failure.invalidRow}
            }
            result.append(row)
        }
        return DayTrail(result.reversed())
    }
    func save(_ minute:TrailMinute, through end:Int) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try run("DELETE FROM minutes WHERE stamp <= \(end-DayTrail.capacity) OR stamp > \(end)")
            if minute.id <= end && minute.id > end-DayTrail.capacity {
                let blob=try JSONEncoder().encode(minute)
                let stmt=try statement("INSERT OR REPLACE INTO minutes(stamp,data) VALUES(?,?)")
                defer {sqlite3_finalize(stmt)}
                guard sqlite3_bind_int64(stmt,1,Int64(minute.id))==SQLITE_OK else {throw Failure.database}
                try blob.withUnsafeBytes { data in
                    guard sqlite3_bind_blob(stmt,2,data.baseAddress,Int32(blob.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK,
                          sqlite3_step(stmt)==SQLITE_DONE else {throw Failure.database}
                }
            }
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
}
