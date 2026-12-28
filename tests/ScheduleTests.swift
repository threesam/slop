import Foundation

@main
struct ScheduleTests {
    static func main() throws {
        func parse(_ s: String) throws -> Schedule { try Schedule(data: Data(s.utf8)) }
        func time(_ s: String) -> Double { Double(parseClock(s)!) }
        for s in ["1:00", "24:00", "-1:00", "01:00:", "12:60", "00:01:60", "0a:00", "01:02:03:00"] {
            precondition(parseClock(s) == nil)
        }
        precondition(time("23:59:59") == 86399 && time("00:00") == 0)
        for s in [
            "", "{", "{}", "true", "[]", #"{"base":{}}"#, #"{"base":{"snow":true}}"#,
            #"{"base":{"lights":1.01}}"#, #"{"base":{"mist":-1}}"#, #"{"base":{"sky":"midnight"}}"#,
            #"{"base":{"command":"exit"}}"#, #"{"base":{"snow":1},"extra":1}"#,
            #"{"scenes":[{"from":"14:00","until":"14:00","snow":0}]}"#,
            #"{"scenes":[{"from":"14:00","until":"14:01","snow":1,"fade":31}]}"#,
            #"{"scenes":[{"from":"23:00","until":"03:00","snow":1},{"from":"02:00","until":"04:00","mist":1}]}"#,
            #"{"events":[{"at":"09:00","effect":"cut"}]}"#,
            #"{"events":[{"at":"09:00","effect":"shake"},{"at":"09:00","effect":"shake"}]}"#,
            String(repeating: " ", count: 65536) + #"{"scenes":[]}"#
        ] { precondition((try? parse(s)) == nil, "accepted \(s.prefix(100))") }

        let plan = try parse("""
        { "base":{"sky":"night","snow":0.5,"lights":0.6},
          "scenes":[{"from":"23:45","until":"01:00","snow":1.5,"fade":10},
                    {"from":"01:00","until":"20:00","sky":"auto","mist":2,"fade":0}],
          "events":[{"at":"00:00","effect":"shake"},{"at":"00:00","effect":"sizzle"}] }
        """)
        precondition(plan.scene(at: time("23:45")).snow == 0.5)
        precondition(plan.scene(at: time("23:45:05")).snow == 1)
        precondition(plan.scene(at: 0).snow == 1.5 && plan.scene(at: 0).lights == 0.6)
        precondition(plan.scene(at: time("00:59:55")).snow == 1)
        precondition(plan.scene(at: time("01:00")).mist == 2)
        precondition(plan.scene(at: time("12:00")).sky == Sky.day.weights)
        precondition(plan.scene(at: time("20:00")).sky == Sky.night.weights)
        let halves: [(String, Sky, Sky)] = [("06:00",.night,.dawn), ("08:30",.dawn,.day),
                                          ("16:30",.day,.sunset), ("18:00",.sunset,.night)]
        for (s, a, b) in halves {
            precondition(Sky.automatic(time(s)) == (a.weights + b.weights)*0.5)
        }
        var last = Sky.night.weights
        for i in 0...86400 {
            let k = Sky.automatic(Double(i))
            precondition(abs(k.sum()-1) < 1e-10 && k.min() >= 0)
            precondition((k-last).max() < 0.001)
            last = k
        }
        var clock = ShowClock(plan: plan)
        func hit(_ t: Double, _ update: Schedule? = nil) -> Set<Cue> {
            clock.sample(clock: t, elapsed: t, update: update).1
        }
        precondition(hit(86399.98).isEmpty)
        precondition(hit(86400.02) == [.shake,.sizzle])
        precondition(hit(86400.03, plan).isEmpty)
        precondition(hit(86399).isEmpty && hit(86400).isEmpty)
        precondition(hit(172798.5).isEmpty && hit(172800) == [.shake,.sizzle])
        precondition(hit(259201).isEmpty, "replayed a missed effect")
        var edits = ShowClock()
        func snow(_ elapsed: Double, _ update: Schedule? = nil) -> Double {
            edits.sample(clock: 0, elapsed: elapsed, update: update).0.snow
        }
        precondition(snow(100) == 1 && snow(101,plan) == 1)
        precondition(snow(102,plan) == 1.25 && snow(102,Schedule()) == 1.25)
        precondition(snow(104) == 1)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("show.json")
        func write(_ text: String) throws { try Data(text.utf8).write(to: file, options: .atomic) }
        let loader = ScheduleFile(path: file.path)
        precondition(loader.snapshot() == nil)
        try write(#"{"base":{"lights":0.4}}"#)
        func waitFor(_ lights: Double) -> Schedule {
            for _ in 0..<80 {
                if let p = loader.snapshot(), p.scene(at: 0).lights == lights { return p }
                Thread.sleep(forTimeInterval: 0.05)
            }
            fatalError("timed out waiting for a file change")
        }
        let original = waitFor(0.4)
        try write("{")
        Thread.sleep(forTimeInterval: 0.8)
        precondition(loader.snapshot() === original)
        try FileManager.default.removeItem(at: file)
        Thread.sleep(forTimeInterval: 0.8)
        precondition(loader.snapshot() === original)
        try write(#"{"base":{"lights":0.7}}"#)
        precondition(waitFor(0.7) !== original)
        print("24-hour sky, midnight, effects, validation and live edits passed")
    }
}
