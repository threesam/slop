import Foundation
import simd

// The address, not the order in which a view visits it, owns each draw.
struct AscentSeed {
    let value: UInt64

    func draw(_ address: Int, _ channel: Int) -> Float {
        var n = value &+ UInt64(truncatingIfNeeded: address) &* 0x9e3779b97f4a7c15
        n ^= UInt64(channel) &* 0xd1b54a32d192ed03
        n = (n ^ (n >> 30)) &* 0xbf58476d1ce4e5b9
        n = (n ^ (n >> 27)) &* 0x94d049bb133111eb
        return Float((n ^ (n >> 31)) >> 40) / 16777216
    }

    // Jitter the parcel boundaries, leaving at least 80 footfalls per parcel.
    func start(_ id: Int) -> Int {
        id*96 + (id == 0 ? 0 : Int(draw(id, 0)*17)-8)
    }

    // One of each pair of climbs passes through a shuttered plant. Keep
    // the outage in the built-up districts and restart on the roof.
    func shutdown(_ id: Int) -> Range<Int> {
        let pair = 2*AscentSection.lap
        let district = Int(floor(Double(id)/Double(pair)))
        let site = district*pair + (draw(district,123) < 0.5 ? 0 : AscentSection.lap)
        return (site+4+Int(draw(district,124)*2))..<(site+9)
    }

    func address(_ step: Int) -> Int {
        let guess = Int(floor(Double(step)/96))
        if step < start(guess) { return guess-1 }
        return step >= start(guess+1) ? guess+1 : guess
    }
}

typealias AscentVector = SIMD3<Float>

struct AscentPose {
    var p: AscentVector
    let forward, up: AscentVector
    var right: AscentVector { simd_cross(up, forward) }

    func world(_ v: AscentVector) -> AscentVector {
        right*v.x + up*v.y + forward*v.z
    }

    func local(_ v: AscentVector) -> AscentVector {
        AscentVector(simd_dot(v,right),simd_dot(v,up),simd_dot(v,forward))
    }

    func toward(_ b: AscentPose, _ t: Float) -> AscentPose {
        let y = simd_normalize(up + (b.up-up)*t)
        let z = forward + (b.forward-forward)*t
        return AscentPose(p: p+(b.p-p)*t, forward: simd_normalize(z-y*simd_dot(y,z)), up: y)
    }
}

struct AscentSection {
    // Only the order repeats. Never wrap the seed address or world clock.
    static let lap = 15
    enum Zone: CaseIterable {
        case forest, suburb, mall, outskirts, industrial, interior, rooftops, orbit, eye, descent
    }
    static func slot(_ id: Int) -> Int { (id % lap + lap) % lap }
    static func zone(_ id: Int) -> Zone {
        switch slot(id) {
        case 0,1: return .forest
        case 2: return .suburb
        case 3: return .mall
        case 4: return .outskirts
        case 5,6: return .industrial
        case 7,8: return .interior
        case 9,10: return .rooftops
        case 11: return .orbit
        case 12: return .eye
        default: return .descent
        }
    }
    let zone: Zone
    private(set) var street: AscentStreet
    enum Kind: CaseIterable {
        case trail, switchyard, shaft, switchback, fold, turntable, lift, factory, viaduct, orbital
    }

    enum Obstacle: CaseIterable { case none, duck, slide, ledge }
    // Coordinates are local tread numbers. The launch and landing are
    // intact steps. The intervening space belongs to the manoeuvre.
    struct Crossing {
        enum Move: CaseIterable { case leap, vault, wall, swing, mantle, climb, corner }
        let center: Int
        let move: Move
        let side: Float
        var drop = false
        var lowGravity = false
        var hanging: Bool { move == .swing || move == .mantle || move == .climb || move == .corner }
        var span: Int {
            if move == .corner { return AscentCorner.span }
            if move == .mantle || move == .climb { return 6 }
            if move == .swing || lowGravity { return 5 }
            return move == .wall || drop ? 3 : 2
        }
        // At fixed takeoff speed, peak height grows with time aloft.
        var extraLift: Float { lowGravity ? 0.55*(Float(span-2)/1.8) : 0 }
        var landing: Int { center+span }
        var missing: Range<Int> { (center-span+1)..<(center+span) }
        static let railHeight: Float = 0.76
        static let wallX: Float = 1.23
    }
    private(set) var crossings = [Crossing]()
    private(set) var corner: AscentCorner?
    private(set) var cut: AscentCut?
    private(set) var passage: AscentPassage?
    private(set) var sprintRun: Range<Int>?
    static let runout = 6
    var drop: Crossing? { crossings.first { $0.drop } }
    var reentry: Bool { id > 0 && Self.slot(id) == 0 }
    var rollLanding: Int? { reentry ? 0 : drop?.landing }
    let obstacle: Obstacle
    let hurdle: Int
    let id, start, count: Int
    let kind: Kind
    let quiet: Bool
    let encounter: Bool
    let sign, width, rise: Float
    let entry, exit: Int
    private(set) var path = [AscentPose]()
    private(set) var bypass = [AscentPose]()
    private(set) var bounds: ClosedRange<Float> = 0...0
    private(set) var depth: ClosedRange<Float> = 0...0
    private(set) var rotation: Float = 0
    private(set) var travel: Float = 0
    var liftHeight: Float { 4.2 + Float(length-15)*0.29 }
    var end: Int { start+count }
    var length: Int { exit-entry }
    var displacement: AscentVector { path[count].p }

    static func heading(_ angle: Float) -> AscentVector {
        AscentVector(sin(angle),0,cos(angle))
    }

    init(_ seed: AscentSeed, _ id: Int) {
        self.id = id
        street = AscentStreet(seed,id)
        zone = Self.zone(id)
        start = seed.start(id)
        count = seed.start(id+1)-start
        func r(_ k: Int) -> Float { seed.draw(id,k) }
        // A weighted choice that discourages consecutive identical set pieces.
        let menu: [Kind] = [.switchyard,.shaft,.switchback,.turntable,.fold,.viaduct,
                            .lift,.switchyard,.switchback,.fold,.turntable,.shaft,.viaduct]
        let pick = Int(r(1)*Float(menu.count))
        let previous = Int(seed.draw(id-1,1)*Float(menu.count))
        let shutdown = seed.shutdown(id)
        quiet = shutdown.contains(id)
        if zone == .orbit || zone == .eye || zone == .descent {
            kind = .orbital
        } else if quiet || zone == .interior {
            kind = .factory
        } else if zone == .forest || zone == .suburb || zone == .mall {
            kind = .trail
        } else if zone == .outskirts {
            kind = r(13) < 0.55 ? .switchyard : .switchback
        } else if zone == .industrial {
            kind = Self.slot(id) == 5 ? .viaduct : (r(14) < 0.5 ? .lift : .turntable)
        } else if id == shutdown.upperBound {
            kind = r(12) < 0.5 ? .turntable : .lift
        } else {
            kind = menu[pick] == menu[previous] ? menu[(pick+1)%menu.count] : menu[pick]
        }
        // Local minima space sightings apart without a fixed event period.
        // A shuttered plant has no workers or moving machinery.
        encounter = !quiet && [-2,-1,1,2].allSatisfy { r(111) < seed.draw(id+$0,111) }
        sign = r(2) < 0.5 ? -1 : 1
        width = 2.43 + r(3)*1.02
        rise = kind == .orbital ? 0.071 : (kind == .trail ? 0.15 : 0.218) + 0.056*r(4)
        switch kind {
        case .turntable, .lift:
            entry = 25+Int(18*r(5))
            exit = entry + 15 + Int(10*r(6))
        case .fold:
            entry = 22+Int(6*r(5))
            exit = count-11-Int(4*r(6))
        default:
            entry = 12+Int(7*r(5))
            exit = count-13-Int(6*r(6))
        }
        if !quiet && (kind == .factory || kind == .viaduct || zone == .mall) {
            hurdle = count/2 - 9 + Int(r(17)*18)
            obstacle = [Obstacle.duck,.slide,.ledge][Int(r(18)*3)]
        } else if kind == .lift && count-exit >= 19 {
            hurdle = count-10
            obstacle = .ledge
        } else {
            hurdle = count/2
            obstacle = .none
        }
        path.reserveCapacity(count+1)
        let vertical = AscentVector(0,1,0)
        let span = Float(length)
        let turn = sign*(1.05+0.28*r(7))
        let arc = (length-10)/2
        let ramp = 12
        let returnCount = 10+Int(6*r(8))
        let half = (length-returnCount)/2
        let wave = sign*(0.23+0.48*r(9))
        // Integrate in local metres so the first and last frames at every
        // connection are upright and point along the same axis.
        func basis(_ s: Float) -> AscentPose {
            let u = min(span,max(0,s-Float(entry)))
            var yaw: Float = 0, pitch: Float = 0
            switch kind {
            case .shaft: yaw = sign*2*Float.pi*u/span
            case .switchback:
                let bend = Float(half)
                yaw = sign*Float.pi*min(1,min(u,span-u)/bend)
            case .fold:
                yaw = turn*min(1,min(s/Float(entry-4),(Float(count)-s)/Float(count-exit)))
                pitch = Float.pi*min(1,min(u,span-u)/Float(arc))
            case .turntable:
                let approach = min(s-Float(entry),Float(exit)-s)
                yaw = 0.52*sign*max(0,min(1,1+approach/Float(ramp)))
            case .switchyard: break
            case .orbital:
                // The final runway lines up with the pupil. In freefall
                // the address advances, but no treads are drawn.
                if zone == .orbit {
                    yaw = wave*0.3*sin(2*Float.pi*s/Float(count))
                }
            case .trail, .factory, .viaduct, .lift:
                let angle = Float.pi*s/Float(count)
                yaw = wave*sin(2*angle)*sin(angle)
            }
            let along = Self.heading(yaw)
            return AscentPose(p: .zero, forward: along*cos(pitch)+vertical*sin(pitch),
                              up: vertical*cos(pitch)-along*sin(pitch))
        }
        var p = AscentVector.zero
        for i in 0...count {
            var contact = basis(Float(i))
            contact.p = p
            path.append(contact)
            let tangent = basis(Float(i)+0.5)
            let onWall = kind == .fold && (entry..<exit).contains(i)
            let skid = obstacle == .slide && abs(i-hurdle) <= 5
            let vault = obstacle == .ledge && i == hurdle-1
            let level = zone == .descent || (zone == .eye && i >= count-18) || (reentry && i < Self.runout)
            let height: Float = onWall || skid || level ? 0 : rise + (vault ? 0.44 : 0)
            p += tangent.forward * (kind == .switchyard ? 0.674 : 0.755) + tangent.up*height
        }
        if kind == .switchyard {
            // Both branches share the same landings. They cross halfway up
            // with four metres of clearance, then swap sides before merging.
            let short = r(10) < 0.5
            bypass = path
            for j in 1..<length {
                let u = Float(j)/span
                let split = sin(2*Float.pi*u) * (1-exp(-min(u,1-u)*18))
                let over = max(0,min(1,(min(u,1-u)-0.15)*3))
                let height = 2*over*over*(3-2*over)
                let wide = min(6.9,span*0.103)
                let narrow = wide*0.68
                let i = entry+j
                path[i].p.x = sign*split*(short ? narrow : wide)
                bypass[i].p.x = -sign*split*(short ? wide : narrow)
                path[i].p.y += short ? -height : height
                bypass[i].p.y += short ? height : -height
            }
            for i in (entry+1)..<exit {
                path[i] = Self.facing(path,i)
                bypass[i] = Self.facing(bypass,i)
            }
        }
        if kind != .orbital {
            planCrossings(seed)
            // Reserve the deep shaft before filling this hall with jumps.
            if Self.slot(id) == 8 || (quiet && zone == .outskirts) { planPassage(seed) }
            if !reentry { planDrop(seed) }
            planHolds(seed)
            if [1,7].contains(Self.slot(id)) {
                let maximum = 24+Int(r(570)*7)
                if let run = stretch(seed,20...maximum,from:4,to:count-5,channel:571) {
                    sprintRun = run
                    crossings.removeAll { $0.landing+3 > run.lowerBound && $0.center-$0.span-3 < run.upperBound }
                }
            }
            planCorner(seed)
            if passage == nil { planPassage(seed) }
            if let turn = redirect(seed) {
                cut = turn
                crossings.removeAll { $0.landing >= turn.start-2 && $0.center-$0.span <= turn.end+2 }
                turn.shape(&path)
            }
            if kind == .trail && Self.slot(id) > 0 { street.subdivide(path,start,seed) }
        }
        var xs = (path+bypass).map { $0.p.x }
        var zs = (path+bypass).map { $0.p.z }
        // Reserve the entire sweep so a tower cannot blink in and out
        // as a turntable docks. Lifts only move vertically.
        if kind == .turntable {
            let a = path[entry].p, b = path[exit-1].p
            let pivot = (a+b)*0.5
            let radius = simd_length(SIMD2(a.x-b.x,a.z-b.z))*0.5
            xs += [pivot.x-radius,pivot.x+radius]
            zs += [pivot.z-radius,pivot.z+radius]
        }
        bounds = xs.min()!...xs.max()!
        depth = zs.min()!...zs.max()!
        if kind == .orbital {
            let flights = zone == .orbit ? 4 : (zone == .eye ? 2 : 0)
            for j in 0..<flights {
                let k = 10+j*((count-21)/3)+Int(r(310+j)*3)
                let wall = zone == .eye ? j == 0 : j == 1+Int(r(318)*2)
                crossings.append(Crossing(center:k,move:wall ? .wall:.leap,
                                          side:seed.draw(start+k,419) < 0.5 ? 1:-1,lowGravity:true))
            }
        }
    }

    private mutating func planPassage(_ seed: AscentSeed) {
        let slot = Self.slot(id)
        guard kind == .trail || kind == .factory || kind == .viaduct else { return }
        guard slot != 1 && slot != 7 else { return }
        let shelf = slot == 2 || slot == 4 || slot == 8
        let minStep = kind == .viaduct ? 26 : reentry ? 10:5
        let lengths = shelf ? 20...(23+Int(seed.draw(id,561)*9)) : 13...(17+Int(seed.draw(id,561)*10))
        guard let steps = stretch(seed,lengths,from:minStep,to:count-4,channel:562) else { return }
        let run = AscentPassage(start:steps.lowerBound,end:steps.upperBound,shelf:shelf,
                                side:seed.draw(id,563) < 0.5 ? -1:1,
                                grade:0.30+0.18*seed.draw(id,564),
                                speed:shelf ? AscentPassage.stride : 0.37+0.38*seed.draw(id,565))
        crossings.removeAll { $0.landing+3 > run.start && $0.center-$0.span-3 < run.end }
        run.shape(&path)
        passage = run
    }

    // Trade an ordinary crossing for a wall-to-ledge line. Reserve the
    // entire runout before bending the track. A paired grip, roll, gate
    // or piece of moving machinery must never be displaced by the turn.
    private mutating func planCorner(_ seed: AscentSeed) {
        guard kind == .trail || (kind == .factory && zone == .interior) ||
              (kind == .viaduct && !encounter) else { return }
        let slot = Self.slot(id)
        if slot != 0 && seed.draw(id,550) > 0.59 { return }
        let span = AscentCorner.span
        let length = 2*span+AscentCorner.runout
        var best: (index: Int, last: Int, launch: Int, score: Float)?
        for (i,c) in crossings.enumerated() where !c.hanging && !c.drop {
            let previous = i > 0 ? crossings[i-1] : nil
            let first = max(reentry ? Self.runout+6 : 6,
                            (previous?.landing ?? 0)+(previous?.drop == true ? Self.runout+3:6))
            let lower = max(first,c.center-span-6)
            let upper = min(count-length,c.center-span+6)
            if lower > upper { continue }
            for k in lower...upper {
                if obstacle != .none && (k-7...k+length+5).contains(hurdle) { continue }
                if passage?.steps.overlaps((k-3)..<(k+length+3)) == true { continue }
                if sprintRun?.overlaps((k-3)..<(k+length+3)) == true { continue }
                var last = i
                if i+1 < crossings.count && crossings[i+1].missing.lowerBound-1 < k+length {
                    let other = crossings[i+1]
                    if quiet || other.hanging || other.drop { continue }
                    last += 1
                }
                if last+1 < crossings.count && crossings[last+1].missing.lowerBound-1 < k+length { continue }
                let cost = Float(last-i)*2+Float(abs(k+span-c.center))*0.09
                let score = seed.draw(start+c.center,551)+(c.move == .wall ? 0.45:0)-cost
                if best == nil || score > best!.score { best = (i,last,k,score) }
            }
        }
        guard let best else { return }
        let k = best.launch
        let bend = simd_dot(path[k].right,path[k+length].forward)
        let side: Float = abs(bend) > 0.16 ? (bend > 0 ? 1:-1) : crossings[best.index].side
        let lip = AscentVector(1.3+0.28*seed.draw(id,552),2.26+0.16*seed.draw(id,553),6+0.24*seed.draw(id,554))
        let line = AscentCorner(start:k,side:side,lip:lip)
        line.bend(&path)
        corner = line
        let move = Crossing(center:k+span,move:.corner,side:side)
        crossings.replaceSubrange(best.index...best.last,with:[move])
    }

    // A hand transfer needs room on both sides. Prefer pairs that can
    // flow together with a short run-up between the release and next catch.
    private mutating func planHolds(_ seed: AscentSeed) {
        guard kind == .trail || kind == .factory || kind == .viaduct else { return }
        let wall: Crossing.Move = seed.draw(id,423) < 0.56 ? .climb : .mantle
        let style: Crossing.Move = seed.draw(id,402) < 0.47 ? wall : .swing
        let order = crossings.indices.sorted {
            seed.draw(start+crossings[$0].center,403) < seed.draw(start+crossings[$1].center,403)
        }
        var first: Int?
        for index in order {
            let old = crossings[index]
            if old.drop || old.center < 17 || old.center > count-15 { continue }
            if let first, abs(first-index) != 1 || seed.draw(id,404) > 0.44 { continue }
            let move = first == nil ? style : (style == .swing ? wall : .swing)
            var center = old.center
            if let first {
                // Store the follow-up a few running strides from the first
                // move, even when the original jump slots were far apart.
                let direction = index > first ? 1 : -1
                let run = 6+Int(seed.draw(id,405)*3)
                center = crossings[first].center+direction*(run+11)
            }
            // Follow the approach where it bends. On straight runs each
            // hold keeps its own lead, even after a same-side release.
            guard (4...count-4).contains(center) else { continue }
            let bend = simd_dot(path[center-4].right,path[center+4].forward)
            let lead: Float = abs(bend) > 0.09 ? (bend > 0 ? 1:-1) : old.side
            let c = Crossing(center:center,move:move,side:lead)
            let a = c.center-c.span, b = c.landing
            guard a > 6 && b < count-5 && (!reentry || a > Self.runout+5) else { continue }
            if obstacle != .none && (a-7...b+7).contains(hurdle) { continue }
            if passage?.steps.overlaps((a-3)..<(b+3)) == true { continue }
            if crossings.contains(where: { other in
                if other.center == old.center { return false }
                let tail = other.landing+(other.drop ? Self.runout+3 : 5)
                return a <= tail && b+5 >= other.center-other.span
            }) { continue }
            guard simd_dot(path[a].forward,path[b].forward) > 0.981 else { continue }
            // Time spent hanging consumes stride addresses without
            // stretching the gap. Everything beyond it moves as a unit.
            let length: Float = move == .swing ? 6.25 : move == .climb ? 2.77 : 3.28
            let height: Float = move == .swing ? 0.38 : move == .climb ? 3.18 : 1.86
            let axis = simd_normalize(path[a].forward+path[b].forward)
            let span = axis*length+AscentVector(0,height,0)
            let delta = path[a].p+span-path[b].p
            for k in (a+1)..<b {
                let f = Float(k-a)/Float(b-a)
                path[k] = path[a].toward(path[b],f)
                path[k].p = path[a].p+span*f
            }
            for k in b...count { path[k].p += delta }
            crossings[index] = c
            if first != nil { break }
            first = index
        }
    }

    private mutating func planCrossings(_ seed: AscentSeed) {
        // Leave the two dock joints, low gates and branching landings intact.
        // A quiet hall keeps two crossings, at most one of them a low rail.
        let quietRail = seed.draw(id,159) < 0.5 ? 1 : 3
        for slot in 0..<5 {
            if (quiet && slot%2 == 0) || (reentry && slot == 0) { continue }
            let channel = 140+slot*3
            let fraction = Float(slot)/4
            let jitter = seed.draw(id,channel)-0.5
            let i = 10+Int((Float(count-20)*fraction + jitter*5).rounded())
            // The rotation itself is the action. Keep the runner on the
            // stairs through the steep part of a gravity reversal.
            if kind == .fold && abs(path[i].up.y) < 0.99 { continue }
            if obstacle != .none && abs(i-hurdle) < 11 { continue }
            if kind == .turntable || kind == .lift || kind == .switchyard {
                if abs(i-entry) < 5 || abs(i-exit) < 5 { continue }
            }
            if kind == .switchyard && (entry..<exit).contains(i) {
                // Keep the courier's route and its overhead crossover intact.
                if ((i-3)...(i+3)).contains(where: { abs(path[$0].p.x-bypass[$0].p.x) < 3.5 }) { continue }
            }
            let side: Float = seed.draw(id,channel+1) < 0.5 ? -1 : 1
            let roll = seed.draw(id,channel+2)
            let straight = simd_dot(path[i-3].forward,path[i+3].forward) > 0.988
            let move: Crossing.Move
            if quiet {
                move = slot == quietRail && straight ? .vault : .leap
            } else if path[i].up.y < 0.999 || !straight {
                move = .leap
            } else if roll < 0.40 && kind != .switchyard {
                move = .wall
            } else {
                move = roll < 0.83 ? .vault : .leap
            }
            crossings.append(Crossing(center:i,move:move,side:side))
        }
    }

    // Give one long crossing a lower landing and a level runout. Reserve
    // the whole move, including the strides needed to stand and load again.
    private mutating func planDrop(_ seed: AscentSeed) {
        guard !quiet, kind != .fold, kind != .switchyard else { return }
        let options = crossings.indices.filter { index in
            let c = crossings[index]
            let start = c.center-3, land = c.center+3, end = land+Self.runout
            guard c.move != .vault, end < count else { return false }
            if (kind == .turntable || kind == .lift) && start <= exit && end >= entry-1 { return false }
            if obstacle != .none && (start-5...end+6).contains(hurdle) { return false }
            if passage?.steps.overlaps((start-3)..<(end+3)) == true { return false }
            if crossings.contains(where: { $0.center > c.center && $0.center-$0.span <= end+2 }) { return false }
            return simd_dot(path[start].forward,path[land].forward) > 0.91 &&
                   simd_dot(path[land].forward,path[end].forward) > 0.91
        }
        guard !options.isEmpty else { return }
        let selected = options[Int(seed.draw(id,160)*Float(options.count))]
        crossings[selected].drop = true
        let c = crossings[selected]
        let start = c.center-c.span, end = c.landing+Self.runout
        let height = path[start].p.y
        let fall = 0.32+0.24*seed.draw(id,161)
        let offset = path[end].p.y-(height-fall)
        // The missing steps are still sampled by the runner and camera.
        // Curve their shared baseline through the gap and keep the grade
        // beyond the pad, including the connection to the next section.
        for i in (start+1)...c.landing {
            let u = Float(i-start)/Float(c.span*2)
            path[i].p.y = height + 1.6*u*(1-u) - fall*u
        }
        for i in (c.landing+1)...end { path[i].p.y = height-fall }
        for i in (end+1)...count { path[i].p.y -= offset }
    }

    func gap(_ local: Int) -> Bool {
        crossings.contains { $0.missing.contains(local) }
    }

    // Move the same contacts used by feet, camera and steelwork. The turntable
    // locks before the runner looks across the seam. The lift only rises once
    // both feet are aboard, and reaches its landing before the exit comes up.
    func liftTravel(at step: Double) -> Float {
        let age = Float(step-Double(start+entry))
        return liftHeight*AscentCorner.ease((age-2.5)/Float(length-9))
    }

    func mounted(at step: Double) -> Self {
        guard kind == .lift || kind == .turntable else { return self }
        let age = Float(step-Double(start+entry))
        func smooth(_ t: Float) -> Float {
            let u = min(1,max(0,t))
            return u*u*(3-2*u)
        }
        var result = self
        if kind == .lift {
            let y = liftTravel(at:step)
            result.travel = y
            for i in entry...count { result.path[i].p.y += i < exit ? y : liftHeight }
        } else {
            let release = smooth((age-Float(length)-8)/16)
            let angle = sign*1.21*(smooth((-age-5)/18)-release)
            result.rotation = angle
            if angle == 0 { return result }
            let origin = (path[entry].p+path[exit-1].p)*0.5
            let axis = simd_quatf(angle:angle,axis:AscentVector(0,1,0))
            for i in entry..<exit {
                let p = path[i]
                result.path[i] = AscentPose(p: origin+axis.act(p.p-origin),
                                            forward: axis.act(p.forward),up:p.up)
            }
        }
        return result
    }

    private static func facing(_ points: [AscentPose], _ i: Int) -> AscentPose {
        var tangent = points[i+1].p - points[i-1].p
        tangent.y = 0
        return AscentPose(p: points[i].p,forward: simd_normalize(tangent),up: points[i].up)
    }
}

// The cache holds only the neighbourhood of the current address. A seek to
// tomorrow costs as much as the initial launch, including a backwards seek.
final class AscentRoute {
    let seed: AscentSeed
    private var cached = [Int: AscentSection]()
    init(_ seed: UInt64) { self.seed = AscentSeed(value: seed) }

    func window(_ step: Double) -> AscentWindow {
        let id = seed.address(Int(floor(step)))
        let range = (id-4)...(id+4)
        if cached[id+4] == nil || cached[id-4] == nil {
            cached = cached.filter { range.contains($0.key) }
            for i in range where cached[i] == nil { cached[i] = AscentSection(seed,i) }
        }
        return AscentWindow(step,range.map { cached[$0]!.mounted(at:step) })
    }
}

struct AscentWindow {
    struct Parcel {
        let section: AscentSection
        var origin: AscentVector
    }
    let parcels: [Parcel]
    let frame: AscentPose
    var current: AscentSection { parcels[parcels.count/2].section }

    init(_ step: Double, _ sections: [AscentSection]) {
        let mid = sections.count/2
        let section = sections[mid]
        let k = Int(floor(step))-section.start
        let t = Float(step-Double(section.start+k))
        let pose = section.path[k].toward(section.path[k+1],t)
        frame = pose
        var placed = sections.map { Parcel(section:$0,origin:-pose.p) }
        for i in (0..<mid).reversed() { placed[i].origin = placed[i+1].origin - sections[i].displacement }
        for i in (mid+1)..<sections.count { placed[i].origin = placed[i-1].origin + sections[i-1].displacement }
        parcels = placed
    }

    func contact(_ index: Int) -> AscentPose {
        let parcel = parcels.first { index >= $0.section.start && index < $0.section.end }!
        var p = parcel.section.path[index-parcel.section.start]
        p.p += parcel.origin
        return p
    }

    // A switchback can return under the *next* district. Protect both
    // branches and room for the runner on either side of a landing.
    func clearLot(_ center: AscentVector, width: Float, depth: Float, owner: Int) -> Bool {
        let dx = width*0.5+2.5, dz = depth*0.5+2.5
        for parcel in parcels where parcel.section.id != owner {
            let p = center-parcel.origin
            let x = parcel.section.bounds, z = parcel.section.depth
            if p.x+dx >= x.lowerBound && p.x-dx <= x.upperBound &&
                p.z+dz >= z.lowerBound && p.z-dz <= z.upperBound { return false }
        }
        return true
    }

    func sample(_ step: Double) -> AscentPose {
        let i = Int(floor(step))
        return contact(i).toward(contact(i+1),Float(step-Double(i)))
    }
}
