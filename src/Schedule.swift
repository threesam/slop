import Foundation

// Local civil time drives the show. Elapsed walk time drives animation.
// A cue never changes the trail clock or the random seed.
enum Sky: String, CaseIterable {
    case night, dawn, day, sunset

    var weights: SIMD4<Double> {
        switch self {
        case .night:  return [1, 0, 0, 0]
        case .dawn:   return [0, 1, 0, 0]
        case .day:    return [0, 0, 1, 0]
        case .sunset: return [0, 0, 0, 1]
        }
    }

    static func automatic(_ seconds: Double) -> SIMD4<Double> {
        // Blend around the old switches at 06:00, 08:30, 16:30 and 18:00.
        let minutes = seconds / 60
        let night = Sky.night.weights, dawn = Sky.dawn.weights
        let day = Sky.day.weights, sunset = Sky.sunset.weights
        switch minutes {
        case 345..<375: return night + (dawn-night)*ease((minutes-345)/30)
        case 375..<480: return dawn
        case 480..<540: return dawn + (day-dawn)*ease((minutes-480)/60)
        case 540..<960: return day
        case 960..<1020: return day + (sunset-day)*ease((minutes-960)/60)
        case 1020..<1065: return sunset
        case 1065..<1095: return sunset + (night-sunset)*ease((minutes-1065)/30)
        default: return night
        }
    }
}

private func ease(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t*t*(3-2*t)
}

func localTime(_ date: Date = Date()) -> Double {
    date.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: date))
}

func secondsOfDay(_ time: Double) -> Double { time - floor(time / 86400)*86400 }

func parseClock(_ s: String) -> Int? {
    let fields = s.split(separator: ":", omittingEmptySubsequences: false)
    guard (2...3).contains(fields.count),
          fields.allSatisfy({ $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } })
    else { return nil }
    let parts = fields.compactMap { Int($0) }
    guard parts[0] < 24, parts[1] < 60, parts.count == 2 || parts[2] < 60 else { return nil }
    return parts[0]*3600 + parts[1]*60 + (parts.count == 3 ? parts[2] : 0)
}

struct Scene {
    var sky: SIMD4<Double>
    var snow = 1.0
    var lights = 1.0
    var mist = 1.0

    func blend(to end: Scene, _ amount: Double) -> Scene {
        let k = ease(amount)
        return Scene(sky: sky + (end.sky-sky)*k, snow: snow + (end.snow-snow)*k,
                     lights: lights + (end.lights-lights)*k, mist: mist + (end.mist-mist)*k)
    }
}

enum Cue: String, Hashable { case shake, sizzle }

struct ScheduleError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// All parsing and validation happen before publishing an immutable plan.
// No command, file name, shader or executable comes from this document.
final class Schedule {
    private typealias Object = [String: Any]
    private static let settings: Set<String> = ["sky", "snow", "lights", "mist"]
    private struct Patch {
        let sky: String?
        let snow, lights, mist: Double?

        init(_ obj: Object, _ path: String) throws {
            guard !settings.isDisjoint(with: obj.keys) else { throw ScheduleError("\(path) needs a setting") }
            sky = obj["sky"] as? String
            if obj["sky"] != nil && sky != "auto" && Sky(rawValue: sky ?? "") == nil {
                throw ScheduleError("\(path).sky must be auto, dawn, day, sunset or night")
            }
            snow = try number(obj, path, "snow", 2)
            lights = try number(obj, path, "lights", 1)
            mist = try number(obj, path, "mist", 2)
        }

        func apply(to scene: Scene, auto: SIMD4<Double>) -> Scene {
            var result = scene
            if let sky { result.sky = Sky(rawValue: sky)?.weights ?? auto }
            if let snow { result.snow = snow }
            if let lights { result.lights = lights }
            if let mist { result.mist = mist }
            return result
        }
    }

    private struct Interval {
        let start, duration, fade: Double
        let patch: Patch
        func elapsed(_ second: Double) -> Double { secondsOfDay(second-start) }
        func contains(_ second: Double) -> Bool { elapsed(second) < duration }
    }

    private let base: Patch?
    private let scenes: [Interval]
    private let events: [Int: Set<Cue>]
    var summary: String { "\(scenes.count) scenes, \(events.values.reduce(0) { $0 + $1.count }) effects" }

    private static func requireKeys(_ obj: Object, _ keys: Set<String>, _ path: String) throws {
        if !keys.isSuperset(of: obj.keys) { throw ScheduleError("unknown setting in \(path)") }
    }

    private static func number(_ obj: Object, _ path: String, _ key: String, _ limit: Double) throws -> Double? {
        guard let raw = obj[key] else { return nil }
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              (0...limit).contains(n.doubleValue) else {
            throw ScheduleError("\(path).\(key) must be a number from 0 to \(limit)")
        }
        return n.doubleValue
    }

    private static func clock(_ obj: Object, _ path: String, _ key: String) throws -> Int {
        guard let s = obj[key] as? String, let t = parseClock(s) else {
            throw ScheduleError("\(path).\(key) must be HH:mm or HH:mm:ss")
        }
        return t
    }

    init() { base = nil; scenes = []; events = [:] }

    init(data: Data) throws {
        guard data.count <= 65536,
              let file = try? JSONSerialization.jsonObject(with: data) as? Object, !file.isEmpty else {
            throw ScheduleError("expected a schedule object up to 64 KiB")
        }
        try Self.requireKeys(file, ["base","scenes","events"], "schedule")
        if let raw = file["base"] {
            guard let obj = raw as? Object else { throw ScheduleError("base must be an object") }
            try Self.requireKeys(obj, Self.settings, "base")
            base = try Patch(obj, "base")
        } else { base = nil }
        func entries(_ name: String) throws -> [Object] {
            guard let raw = file[name] else { return [] }
            guard let list = raw as? [Object], list.count <= 256 else {
                throw ScheduleError("\(name) must contain at most 256 objects")
            }
            return list
        }
        var ranges = [Interval]()
        for (i, obj) in try entries("scenes").enumerated() {
            let path = "scenes[\(i)]"
            try Self.requireKeys(obj, Self.settings.union(["from","until","fade"]), path)
            let a = try Self.clock(obj, path, "from"), b = try Self.clock(obj, path, "until")
            let duration = Double((b-a+86400)%86400)
            guard duration > 0 else { throw ScheduleError("\(path) needs distinct start and end times") }
            let fade = try Self.number(obj, path, "fade", duration/2) ?? min(10, duration/2)
            let interval = Interval(start: Double(a), duration: duration, fade: fade, patch: try Patch(obj, path))
            guard !ranges.contains(where: { $0.contains(interval.start) || interval.contains($0.start) }) else {
                throw ScheduleError("\(path) overlaps another scene")
            }
            ranges.append(interval)
        }
        scenes = ranges
        var hits = [Int: Set<Cue>]()
        for (i, obj) in try entries("events").enumerated() {
            let path = "events[\(i)]"
            try Self.requireKeys(obj, ["at","effect"], path)
            let t = try Self.clock(obj, path, "at")
            guard let name = obj["effect"] as? String, let effect = Cue(rawValue: name) else {
                throw ScheduleError("\(path).effect must be shake or sizzle")
            }
            guard hits[t,default: []].insert(effect).inserted else { throw ScheduleError("duplicate effect at \(path)") }
        }
        events = hits
    }

    func scene(at second: Double) -> Scene {
        let auto = Sky.automatic(second)
        let natural = Scene(sky: auto)
        let normal = base?.apply(to: natural, auto: auto) ?? natural
        guard let interval = scenes.first(where: { $0.contains(second) }) else { return normal }
        let target = interval.patch.apply(to: normal, auto: auto)
        let t = interval.elapsed(second)
        guard interval.fade > 0 else { return target }
        return normal.blend(to: target, min(t, interval.duration-t) / interval.fade)
    }

    func effects(at second: Int) -> Set<Cue> { events[second] ?? [] }

    static func read(_ path: String) throws -> Data {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ScheduleError("cannot open schedule") }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 65536 else {
            throw ScheduleError("schedule must be a regular file up to 64 KiB")
        }
        let data = try input.read(upToCount: 65537) ?? Data()
        guard data.count == info.st_size else { throw ScheduleError("schedule changed during read") }
        return data
    }
}

// A utility queue owns the file. A frame only tries to take a reference to a
// complete plan. If the writer holds the lock, that frame keeps the old one.
final class ScheduleFile {
    private let lock = NSLock()
    private var accepted: Schedule?
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "slop.schedule", qos: .utility))
    private var previous: Data?
    private var errorText: String?
    private let path: String

    init(path: String) {
        self.path = path
        refresh()
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500))
        timer.resume()
    }
    deinit { timer.cancel() }

    private func refresh() {
        do {
            let data = try Schedule.read(path)
            if data == previous {
                if errorText != nil { fputs("Schedule restored. Keeping active settings.\n", stderr) }
                errorText = nil
                return
            }
            let plan = try Schedule(data: data)
            lock.lock()
            accepted = plan
            lock.unlock()
            previous = data
            errorText = nil
            fputs("Schedule accepted (\(plan.summary))\n", stderr)
        } catch {
            let message = "Schedule ignored (\(error)). Keeping the previous settings.\n"
            if errorText != message { fputs(message, stderr); errorText = message }
        }
    }

    func snapshot() -> Schedule? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        return accepted
    }
}

// Owned by the rendering thread. Reloads ease from the last actual frame,
// even if a second edit arrives midway through the first transition.
struct ShowClock {
    private var plan: Schedule
    private var origin: (scene: Scene, time: Double)?
    private var last: Scene?
    private var latestSecond: Int?

    init(plan: Schedule = Schedule()) { self.plan = plan }

    mutating func sample(clock: Double, elapsed: Double, update: Schedule?) -> (Scene, Set<Cue>) {
        if let update, update !== plan {
            if let last { origin = (last, elapsed) }
            plan = update
        }
        var scene = plan.scene(at: secondsOfDay(clock))
        if let start = origin {
            let k = (elapsed-start.time)/2
            if k < 1 { scene = start.scene.blend(to: scene, k) } else { origin = nil }
        }
        last = scene
        let second = Int(floor(clock))
        var effects = Set<Cue>()
        if let previous = latestSecond, second > previous, second-previous <= 2 {
            for s in (previous+1)...second { effects.formUnion(plan.effects(at: (s%86400+86400)%86400)) }
        }
        latestSecond = max(second, latestSecond ?? second)
        return (scene, effects)
    }
}
