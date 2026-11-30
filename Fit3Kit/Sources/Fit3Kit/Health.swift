// Fit3 Health wire layouts adapted from yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation

private struct Reader {
    let bytes: [UInt8]
    var offset = 0
    mutating func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0, n <= bytes.count - offset else { throw Invalid.packet }
        defer { offset += n }
        return Array(bytes[offset ..< offset+n])
    }
    mutating func number(_ width: Int) throws -> Int {
        try take(width).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
    }
}
private enum Invalid: Error { case packet }

public struct FitnessData: Codable, Equatable {
    public init() {}
    public private(set) var minutes: [Int:Int] = [:]
    public private(set) var pulse: Int?
    public private(set) var pulseAt: Date?
    public private(set) var sleepStart: Date?
    public private(set) var sleepEnd: Date?
    public func steps(on date: Date) -> Int? {
        let bins = minutes.filter { Calendar.current.isDate(Date(timeIntervalSince1970: Double($0.key)), inSameDayAs: date) }
        return bins.isEmpty ? nil : bins.values.reduce(0,+)
    }

    // Work on a copy: a truncated final record must never partially update the display.
    public mutating func receive(_ packet: [UInt8], now: Date = Date()) -> Bool {
        guard packet.count > 6, packet[0] == 0x82, packet[2] == 0xe0 else { return false }
        var copy = self
        var r = Reader(bytes: packet, offset: 6)
        do {
            for _ in 0..<10000 {
                let more = try r.number(1)
                guard more < 2 else { return false }
                switch packet[5] {
                case 7:
                    var fields: [Int:Int] = [:]
                    for id in [5,1,2,3,16,17,18,19,20,21,22,23] {
                        guard try r.number(1) == id else { return false }
                        fields[id] = try r.number(id == 23 ? 1 : 4)
                    }
                    guard let time = fields[1], let count = fields[16], count <= 100000 else { return false }
                    let unix = time + 631152000
                    if Double(unix) >= now.timeIntervalSince1970 - 8*86400 && Double(unix) <= now.timeIntervalSince1970 + 300 {
                        let minute = unix / 60 * 60
                        copy.minutes[minute] = max(copy.minutes[minute] ?? 0, count)
                    }
                case 10,16:
                    let length = try r.number(4)
                    guard (1...65536).contains(length) else { return false }
                    var record = Reader(bytes: try r.take(length))
                    var f: [Int:Int] = [:]
                    while record.offset < length {
                        let id = try record.number(1)
                        let width: Int
                        switch (Int(packet[5]),id) {
                        case (_,1...3),(_,5),(_,151),(_,153),(16,40),(16,80): width = 4
                        case (10,32...35),(16,81),(16,83),(16,86): width = 1
                        case (10,37),(16,28...37): width = 2
                        case (16,82),(16,117): _ = try record.take(16); continue
                        case (10,36): let size = try record.number(4); _ = try record.take(size); continue
                        default: return false
                        }
                        f[id] = try record.number(width)
                    }
                    guard let t = f[2] ?? f[1] else { return false }
                    let end = Date(timeIntervalSince1970: Double(t + 631152000))
                    guard end <= now.addingTimeInterval(300) else { return false }
                    if packet[5] == 10 {
                        guard let bpm = f[32], (20...250).contains(bpm) else { return false }
                        if end >= (copy.pulseAt ?? .distantPast) { copy.pulse = bpm; copy.pulseAt = end }
                    } else {
                        guard let s = f[1], f[2] != nil, t > s, t-s <= 36*3600 else { return false }
                        if end >= (copy.sleepEnd ?? .distantPast) {
                            copy.sleepStart = Date(timeIntervalSince1970: Double(s + 631152000))
                            copy.sleepEnd = end
                        }
                    }
                default: return false
                }
                if more == 0 {
                    // Remaining bytes are the optional device-info parameters after the final row.
                    copy.minutes = copy.minutes.filter { Double($0.key) >= now.timeIntervalSince1970 - 8*86400 }
                    self = copy
                    return true
                }
            }
        } catch { return false }
        return false
    }
}

public enum HealthWire {
    static func le(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> ($0*8)) } }
    public static func request(_ seq: UInt16, now: Date = Date()) -> [UInt8] {
        var p: [UInt8] = [3,0xe0,UInt8(truncatingIfNeeded: seq),UInt8(seq >> 8),5,25,1,0,2,0,0,3,4,51]
        for (id,value) in [(4,0),(5,0),(6,Int(now.timeIntervalSince1970)-631152000)] {
            p.append(UInt8(id)); p += le(value)
        }
        return p + [7,1]
    }
    public static func response(_ m: [UInt8]) -> [UInt8]? {
        guard let h = m.first else { return nil }
        switch h {
        case 1: return [0x41]
        case 3 where m.count >= 4 && m[1] == 0xe0: return [0x43] + Array(m[1...3]) + [4,2,1,1]
        case 0xa2 where m.count == 8 && m[2] == 0xe0 && m[5] == 0xe1:
            var reply: [UInt8] = [0xe2,6,0xd0,2,0xd1,0,0xd2]
            reply += le(7006011); reply += [0xd3]; reply += le(6040000)
            return reply + Array(m[2...7])
        case 0xa0 where m.count >= 5 && m[2] == 0xe0:
            var reply: [UInt8] = [0xe0,10] + Array(m[2...4]) + [0xa1,4,0x51,0xa2]
            reply += le(7006011)
            let fields: [(UInt8,String)] = [(0xc0,"com.samsung.android.app.shealth.RESPONSE_CAPABILITY"),(0xc1,"shealth"),(0xc2,"wearable"),(0xae,#"{"pedometer":4}"#),(0xaf,#"{"compression":false,"blob_compression":false,"sync_duration":30}"#),(0xb1,#"{"common_sync":"com.samsung.android.app.shealth.wearable.syncmanager"}"#),(0xb3,#"{"pedometer_sync":{"support_wearable_all_step":true}}"#)]
            for (id,s) in fields { reply += [id,UInt8(s.utf8.count)] + Array(s.utf8) }
            return reply
        default: return nil
        }
    }
}

public struct HealthChunks {
    public init() {}
    private var bytes: [UInt8] = []
    private var next = 0
    public mutating func unpack(_ m: [UInt8]) -> (payload: [UInt8]?, reply: [UInt8]?) {
        guard let h = m.first, h & 63 == 63 else { return (m,nil) }
        var r = Reader(bytes:m,offset: min(2,m.count))
        guard m.count >= 6, let index = try? r.number(4) else { self = HealthChunks(); return (nil,[62,8,0,0,0,0]) }
        let flag = m[1] & 3
        if flag == 0 && index == 0 { self = HealthChunks() }
        guard flag < 3, (flag == 0) == (index == 0), index == next, next < 4096, bytes.count + m.count - 6 <= 1048576 else {
            self = HealthChunks(); return (nil,[62,8] + HealthWire.le(index))
        }
        bytes += m.dropFirst(6); next += 1
        guard flag == 2 else { return (nil,nil) }
        let result = bytes, receipt = [UInt8(62),9] + HealthWire.le(next)
        self = HealthChunks()
        return (result,receipt)
    }
}
