import Foundation
import simd

// Open ground at the foot of each climb, seen through her eyes. She picks
// her own way over the forest floor, the creek and three streets of gardens.
// The stairs take over in the road. The land and the recorded lines come from
// rooftop-run, which drives faith_move (MIT, github.com/tnrjns/faith-runner).
final class AscentOpen {
    typealias V = AscentVector
    typealias Solid = Ascent.Solid
    typealias Row = Ascent.Row

    struct Line {
        static let rate = 40.0, width = 48
        let frames: [Float]
        var length: Double { Double(frames.count/Self.width-1)/Self.rate }

        // Pass a curve through the recorded frames. Straight joints between
        // them would show as a tremor in anything close to her eyes.
        func at(_ time: Double) -> Frame {
            let last = frames.count/Self.width-1
            let x = time*Self.rate, i = min(max(Int(x),0),last-1), t = Float(x-Double(i))
            let k = (max(0,i-1)*Self.width,i*Self.width,(i+1)*Self.width,min(last,i+2)*Self.width)
            return Frame(f:(0..<Self.width).map { (n: Int) -> Float in
                let b = frames[k.1+n], c = frames[k.2+n]
                // Carry on at the same speed past either end.
                let a = i == 0 ? 2*b-c:frames[k.0+n], d = i+1 == last ? 2*c-b:frames[k.3+n]
                let bend = 2*a-5*b+4*c-d, twist = 3*(b-c)+d-a
                return b+0.5*t*(c-a+t*(bend+t*twist))
            })
        }
    }

    struct Frame {
        let f: [Float]
        func v(_ i: Int) -> V { V(f[i*3],f[i*3+1],f[i*3+2]) }
        var feet: V { v(3) }
        var pose: Pose { Pose(eye:v(0),forward:v(1),right:v(2)) }
        // Ascent holds its angle of view for a 16:10 screen.
        var angle: Float { 1.6/tan(f[42]*Float.pi/360) }
    }

    struct Pose {
        var eye: V
        var turn: simd_quatf
        init(eye: V, forward: V, right: V) {
            let z = simd_normalize(forward)
            let x = simd_normalize(right-z*simd_dot(right,z))
            self.eye = eye
            turn = simd_quatf(simd_float3x3(x,simd_cross(z,x),z))
        }
        var forward: V { turn.act(V(0,0,1)) }
        var right: V { turn.act(V(1,0,0)) }
    }

    // Two motions meet at a moment with different places, headings and
    // speeds. Keep what differs and let it die away over the next second.
    struct Seam {
        var eye = V.zero, speed = V.zero, turn = V.zero, spin = V.zero
        static let pull: Float = 4.6

        init() {}
        // Each pair is the pose at the join and the pose `h` seconds from it.
        init(from a: (Pose,Pose), to b: (Pose,Pose), _ h: Float) {
            func bend(_ p: Pose, _ q: Pose) -> V {
                var r = p.turn*q.turn.inverse
                if r.real < 0 { r = simd_quatf(vector:-r.vector) }
                let s = simd_length(r.imag)
                return s < 1e-6 ? r.imag*2 : r.imag*(2*atan2(s,r.real)/s)
            }
            eye = a.0.eye-b.0.eye
            turn = bend(a.0,b.0)
            speed = (a.1.eye-b.1.eye-eye)/h
            spin = (bend(a.1,b.1)-turn)/h
        }
        func apply(_ p: Pose, _ age: Float) -> Pose {
            let fade = exp(-Self.pull*age)
            func left(_ x: V, _ v: V) -> V { (x+(v+x*Self.pull)*age)*fade }
            let r = left(turn,spin), a = simd_length(r)
            var q = p
            q.eye += left(eye,speed)
            if a > 1e-6 { q.turn = simd_quatf(angle:a,axis:r/a)*p.turn }
            return q
        }
    }

    // One climb: when the land appears, when she sets off over it, and the
    // tread in the road where the stairs begin.
    struct Run {
        let line: Line
        let shown, start, end: Double
        let tread: Int
        let first, last, pace: V
        var into = Seam(), out = Seam()
        var rate: Double { line.length/(end-start) }
        // The road is cut half a tread beyond her last footfall.
        var edge: Float { last.z+0.4 }
        func frame(_ time: Double) -> Frame { line.at((time-start)*rate) }
    }

    // What a frame needs from here. Positions are on the land.
    struct Moment {
        let run: Run
        let frame: Frame?
        let origin: V
        let pose: Pose
        let stairs: Bool
        let hands, sleeves: Float
        // How much of the lens and light still belong to the recording.
        let angle, recorded, homes, mix: Float
        let edge: Float
    }

    static let shared = Land()
    private let route: AscentRoute
    private var runs = [Int:Run?]()
    init(_ route: AscentRoute) { self.route = route }

    private static func ease(_ x: Float) -> Float { AscentCurve.ease(x) }

    // The stair runner's own eyes, with her tread at the given place.
    private func climber(_ time: Double, _ place: (AscentMotion) -> V) -> Pose {
        let m = AscentMotion(time,route), frame = m.road.frame, gaze = m.gaze
        return Pose(eye:place(m)+frame.world(gaze.eye),forward:frame.world(gaze.forward),right:frame.world(gaze.right))
    }

    func run(_ lap: Int) -> Run? {
        if let known = runs[lap] { return known }
        if runs.count > 3 { runs.removeAll() }
        let made = plan(lap)
        runs[lap] = .some(made)
        return made
    }

    private func plan(_ lap: Int) -> Run? {
        let seed = route.seed, id = lap*AscentSection.lap
        guard lap >= 0 else { return nil }
        var shown = 0.0, start = 0.0
        if lap > 0 {
            // A landing roll puts her face to the ground. The clearing under
            // the pines becomes the open forest while that is all she sees.
            let landing = seed.start(id)
            let ages = (0...60).map { Double($0)/60*Double(AscentMotion.Roll.duration)*0.6 }
            func down(_ age: Double) -> Float {
                let m = AscentMotion(AscentMotion.seconds(at:landing,seed:seed)+age/Double(AscentMotion.cadence),route)
                return m.road.frame.world(m.gaze.forward).y
            }
            let age = ages.min { down($0) < down($1) }!
            shown = AscentMotion.seconds(at:landing,seed:seed)+age/Double(AscentMotion.cadence)
            start = AscentMotion.seconds(at:landing+AscentSection.runout,seed:seed)
        }
        // Lay the climb end to end and look for a straight, plain stretch
        // about as far away in time as the line is long.
        var places = [V](), sections = [AscentSection]()
        var p = V.zero
        for i in 0..<5 {
            let s = AscentSection(seed,id+i)
            sections.append(s)
            for k in 0..<s.count { places.append(p+s.path[k].p) }
            p += s.displacement
        }
        let base = sections[0].start, lines = Self.shared.lines
        let pick = min(lines.count-1,Int(seed.draw(id,903)*Float(lines.count)))
        var best: (cost: Double, line: Line, tread: Int, end: Double)?
        for offset in lines.indices {
            let line = lines[(pick+offset)%lines.count]
            for s in sections[1...3] {
                for k in 2..<(s.count-1) {
                    let tread = s.start+k, i = tread-base
                    let end = AscentMotion.seconds(at:tread,seed:seed)
                    let stretch = abs(log(line.length/(end-start)))
                    guard stretch < 0.18, plain(s,k) else { continue }
                    let heading = abs(s.path[k].forward.x)
                    let ahead = places[(i+1)...].prefix(150)
                    guard heading < 0.5, ahead.allSatisfy({ $0.z > places[i].z-0.1 }) else { continue }
                    let cost = stretch*3+Double(heading)*0.6
                    if cost < (best?.cost ?? .infinity) { best = (cost,line,tread,end) }
                }
            }
            // Keep the drawn line if it fits at all well.
            if let best, best.cost < 0.45 { break }
        }
        guard let best else { return nil }
        let line = best.line, first = line.at(0), last = line.at(line.length)
        let pace = (line.at(0.1).feet-first.feet)/0.1
        var run = Run(line:line,shown:shown,start:start,end:best.end,tread:best.tread,first:first.feet,last:last.feet,
                      pace:V(pace.x,0,pace.z)*Float(line.length/(best.end-start)))
        let h = 1.0/240
        func climb(_ t: Double) -> Pose { climber(t) { run.last-$0.road.contact(run.tread).p } }
        func land(_ t: Double) -> Pose { climber(t) { _ in run.first+run.pace*Float(t-run.start) } }
        if lap > 0 {
            // Her footing changes on this very tick, so read the pose just before it.
            let eve = start-1e-6
            run.into = Seam(from:(land(eve),land(eve-h)),to:(run.frame(start).pose,run.frame(start-h).pose),-Float(h))
        }
        let into = run.into
        func seen(_ t: Double) -> Pose { into.apply(run.frame(t).pose,Float(t-start)) }
        run.out = Seam(from:(seen(best.end),seen(best.end-h)),to:(climb(best.end),climb(best.end-h)),-Float(h))
        return run
    }

    private func plain(_ s: AscentSection, _ k: Int) -> Bool {
        if s.crossings.contains(where: { ($0.center-$0.span-8...$0.landing+($0.drop ? 7:2)).contains(k) }) { return false }
        if s.obstacle != .none && (s.hurdle-8...s.hurdle+3).contains(k) { return false }
        if let run = s.passage, (run.start-8...run.end+2).contains(k) { return false }
        if let cut = s.cut, (cut.plant-7...cut.plant+6).contains(k) { return false }
        return true
    }

    func moment(_ m: AscentMotion) -> Moment? {
        let slot = AscentSection.slot(m.road.current.id)
        guard slot < 5, m.dive == nil else { return nil }
        let lap = (m.road.current.id-slot)/AscentSection.lap
        guard let run = run(lap), m.time >= run.shown else { return nil }
        let frame = m.road.frame, gaze = m.gaze
        func climber(_ base: V) -> Pose {
            Pose(eye:base+frame.world(gaze.eye),forward:frame.world(gaze.forward),right:frame.world(gaze.right))
        }
        if m.time < run.start {
            let base = run.first+run.pace*Float(m.time-run.start)
            return Moment(run:run,frame:nil,origin:base,pose:climber(base),stairs:false,hands:0,sleeves:1,
                          angle:0,recorded:0,homes:0,mix:0,edge:run.edge)
        }
        if m.time < run.end {
            let f = run.frame(m.time), since = Float(m.time-run.start), left = Float(run.end-m.time)
            let pose = run.into.apply(f.pose,since)
            let risen = lap > 0 ? Self.ease(since/0.45) : 1
            // Ascent's green light gives way to its evening as the first roofs show.
            return Moment(run:run,frame:f,origin:f.feet,pose:pose,stairs:true,hands:risen*Self.ease(left/0.4),sleeves:0,
                          angle:f.angle,recorded:risen,homes:Self.ease((f.feet.z-78)/50),mix:Self.ease((6-left)/6),edge:run.edge)
        }
        let base = run.last-m.road.contact(run.tread).p
        guard base.z < run.edge+90 else { return nil }
        let since = Float(m.time-run.end)
        return Moment(run:run,frame:nil,origin:base,pose:run.out.apply(climber(base),since),stairs:true,
                      hands:0,sleeves:Self.ease(since/0.45),angle:run.line.at(run.line.length).angle,recorded:1-Self.ease(since),homes:1,mix:1,edge:run.edge)
    }

    // Everything that stays put: sorted along the run so that a frame only
    // has to look at the stretch around her.
    struct Land {
        let solids: [Solid]
        let depth: [Float]
        let lines: [Line]

        init() {
            let packed = Data(base64Encoded:AscentOpenData.packed)!
            let bytes = [UInt8](try! (packed as NSData).decompressed(using:.lzma) as Data)
            var at = 0
            func words<T>(_ n: Int, _ type: T.Type) -> [T] {
                defer { at += n*MemoryLayout<T>.size }
                return bytes.withUnsafeBytes { raw in
                    (0..<n).map { raw.loadUnaligned(fromByteOffset:at+$0*MemoryLayout<T>.size,as:T.self) }
                }
            }
            func plane(_ n: Int, _ wide: Int) -> [UInt32] {
                defer { at += n*wide }
                var whole = [UInt32](repeating:0,count:n)
                for b in 0..<wide {
                    for i in 0..<n { whole[i] |= UInt32(bytes[at+b*n+i])<<UInt32(8*b) }
                }
                return whole
            }
            let head = words(2,Int32.self).map(Int.init), n = head[0]
            let counts = words(head[1],Int32.self).map(Int.init)
            let low = words(14,Float.self), size = words(14,Float.self)
            let c = (0..<14).map { k in plane(n,2).map { Float($0)*size[k]+low[k] } }
            let material = plane(n,1), shape = plane(n,1)
            solids = (0..<n).map { i in
                let x = V(c[3][i],c[4][i],c[5][i]), y = V(c[7][i],c[8][i],c[9][i]), z = V(c[10][i],c[11][i],c[12][i])
                return Solid(center:Row(c[0][i],c[1][i],c[2][i],Float(material[i])),x:Row(x,c[6][i]),y:Row(y,Float(shape[i])),
                             z:Row(z,c[13][i]),surface:Row(simd_length(x),simd_length(y),simd_length(z),1))
            }
            depth = c[2]
            lines = counts.map { count in
                var frames = [Float](repeating:0,count:count*Line.width)
                for k in 0..<Line.width {
                    var speed: Int32 = 0, value: Int32 = 0
                    for (i,bend) in plane(count,4).enumerated() {
                        speed &+= Int32(bitPattern:bend)
                        value &+= speed
                        frames[i*Line.width+k] = Float(value)*1e-4
                    }
                }
                return Line(frames:frames)
            }
        }

        // The haze closes at about 80 m.
        func near(_ z: Float) -> Range<Int> {
            func index(_ v: Float) -> Int {
                var lo = 0, hi = depth.count
                while lo < hi { let mid = (lo+hi)/2; if depth[mid] < v { lo = mid+1 } else { hi = mid } }
                return lo
            }
            return index(z-90)..<index(z+90)
        }
    }
}

extension Ascent.Flight {
    func land(_ now: AscentOpen.Moment) {
        let land = AscentOpen.shared
        let eye = now.pose.eye, forward = now.pose.forward, origin = now.origin
        let edge = now.stairs ? now.edge : Float.infinity
        for i in land.near(eye.z) {
            var s = land.solids[i]
            let c = V(s.center.x,s.center.y,s.center.z), d = c-eye
            let reach = simd_length(V(s.surface.x,s.surface.y,s.surface.z))*1.6
            if simd_length_squared(d) > (81+reach)*(81+reach) || simd_dot(d,forward) < -reach { continue }
            if c.z+reach > edge {
                let half = abs(s.x.z)+abs(s.y.z)+abs(s.z.z)
                // The hill takes the middle of the last street. Its gardens
                // carry on to either side.
                if abs(c.x-now.run.last.x) < 27 {
                    if c.z-half > edge || (s.y.w != 0 && c.z > edge) { continue }
                    if c.z+half > edge && s.y.w == 0 { s.surface.w = 3 }
                }
            }
            s.center = Ascent.Row(c-origin,s.center.w)
            if s.y.w == 1 { rounded.append(s) } else { blocks.append(s) }
        }
    }

    // Lay the stairs in the road and drop whatever lies behind the first one.
    func climb(_ now: AscentOpen.Moment) {
        let edge = now.edge-now.origin.z
        func trim(_ solids: inout [Ascent.Solid], _ from: Int) {
            var kept = from
            for i in from..<solids.count {
                var s = solids[i]
                let half = abs(s.x.z)+abs(s.y.z)+abs(s.z.z)
                if s.center.z+half < edge || (s.y.w != 0 && s.center.z < edge) { continue }
                if s.center.z-half < edge && s.y.w == 0 { s.surface.w = 2 }
                solids[kept] = s
                kept += 1
            }
            solids.removeLast(solids.count-kept)
        }
        let first = (blocks.count,rounded.count)
        let shift = now.run.last-now.origin-motion.road.contact(now.run.tread).p
        let lap = motion.road.current.id-AscentSection.slot(motion.road.current.id)
        for var parcel in motion.road.parcels where (lap..<(lap+AscentSection.lap)).contains(parcel.section.id) {
            parcel.origin += shift
            district(parcel)
        }
        trim(&blocks,first.0)
        trim(&rounded,first.1)
    }

    // Her recorded arms, in Ascent's sleeves and gloves.
    func reach(_ now: AscentOpen.Moment) {
        guard let f = now.frame, now.hands > 0 else { return }
        let up = simd_cross(now.pose.forward,now.pose.right)
        // They were recorded around her eyes there, so they follow her eyes here.
        let from = f.pose, turn = now.pose.turn*from.turn.inverse
        func place(_ p: V) -> V { now.pose.eye+turn.act(p-from.eye)-now.origin-up*(0.42*(1-now.hands)) }
        for (k,side) in [(0,Float(-1)),(1,Float(1))] {
            let n = 4+k*5
            let wrist = place(f.v(n)), elbow = place(f.v(n+1)), shoulder = place(f.v(n+2))
            let along = simd_normalize(turn.act(f.v(n+3))), flat = turn.act(f.v(n+4))
            let palm = simd_normalize(flat-along*simd_dot(flat,along))
            let grip = simd_quatf(simd_float3x3(simd_cross(-palm,along),-palm,along))
            let hand = AscentHand(wrist,side,rotation:grip,curl:f.f[44+k*2],fan:f.f[45+k*2])
            let arm = simd_normalize(wrist-elbow)
            cloth(shoulder,elbow,0.066,0.054,4,0.92)
            cloth(elbow,wrist-arm*0.055,0.055,0.041,4)
            cloth(wrist-arm*0.085,wrist-arm*0.066,0.044,0.043,5,0.8)
            cloth(wrist-arm*0.075,wrist-arm*0.002,0.037,0.033,23,0.89)
            glove(hand)
        }
    }
}
