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

enum AscentCurve {
    static func ease(_ t: Float) -> Float {
        let u = min(1,max(0,t))
        return u*u*(3-2*u)
    }
}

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
        case trail, factory, viaduct, orbital
    }

    enum Obstacle: CaseIterable { case none, duck, slide, ledge }
    // Coordinates are local tread numbers. The launch and landing are
    // intact steps. The intervening space belongs to the manoeuvre.
    struct Crossing {
        enum Move: CaseIterable { case leap, vault, wall, swing, mantle, climb }
        let center: Int
        let move: Move
        let side: Float
        var drop = false
        var lowGravity = false
        var hanging: Bool { move == .swing || move == .mantle || move == .climb }
        var span: Int {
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
    private(set) var bounds: ClosedRange<Float> = 0...0
    private(set) var depth: ClosedRange<Float> = 0...0
    var end: Int { start+count }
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
        let shutdown = seed.shutdown(id)
        quiet = shutdown.contains(id)
        if zone == .orbit || zone == .eye || zone == .descent {
            kind = .orbital
        } else if quiet || zone == .interior {
            kind = .factory
        } else if zone == .forest || zone == .suburb || zone == .mall {
            kind = .trail
        } else {
            kind = Self.slot(id) == 5 || Self.slot(id) == 9 ? .viaduct : .factory
        }
        // Local minima space sightings apart without a fixed event period.
        // A shuttered plant has no workers.
        encounter = !quiet && [-2,-1,1,2].allSatisfy { r(111) < seed.draw(id+$0,111) }
        sign = r(2) < 0.5 ? -1 : 1
        width = 2.43 + r(3)*1.02
        rise = kind == .orbital ? 0.071 : (kind == .trail ? 0.15 : 0.218) + 0.056*r(4)
        entry = 12+Int(7*r(5))
        exit = count-13-Int(6*r(6))
        if !quiet && (kind == .factory || kind == .viaduct || zone == .mall) {
            hurdle = count/2 - 9 + Int(r(17)*18)
            obstacle = [Obstacle.duck,.slide,.ledge][Int(r(18)*3)]
        } else {
            hurdle = count/2
            obstacle = .none
        }
        path.reserveCapacity(count+1)
        // The flights run straight on. A few degrees of drift keep the far
        // end from lining up like a corridor.
        let wave = sign*(0.05+0.10*r(9))
        // Integrate in local metres so the first and last frames at every
        // connection are upright and point along the same axis.
        func heading(_ s: Float) -> AscentVector {
            let angle = Float.pi*s/Float(count)
            if kind == .orbital {
                // The final runway lines up with the pupil. In freefall
                // the address advances, but no treads are drawn.
                return Self.heading(zone == .orbit ? wave*sin(2*angle) : 0)
            }
            return Self.heading(wave*sin(2*angle)*sin(angle))
        }
        let vertical = AscentVector(0,1,0)
        var p = AscentVector.zero
        for i in 0...count {
            path.append(AscentPose(p:p,forward:heading(Float(i)),up:vertical))
            let skid = obstacle == .slide && abs(i-hurdle) <= 5
            let vault = obstacle == .ledge && i == hurdle-1
            let level = zone == .descent || (zone == .eye && i >= count-18) || (reentry && i < Self.runout)
            p += heading(Float(i)+0.5)*0.755
            p.y += skid || level ? 0 : rise + (vault ? 0.44 : 0)
        }
        if kind != .orbital {
            planCrossings(seed)
            if !reentry { planDrop(seed) }
            planHolds(seed)
            if [1,7].contains(Self.slot(id)) {
                let maximum = 24+Int(r(570)*7)
                if let run = stretch(seed,20...maximum,from:4,to:count-5,channel:571) {
                    sprintRun = run
                    crossings.removeAll { $0.landing+3 > run.lowerBound && $0.center-$0.span-3 < run.upperBound }
                }
            }
            planPassage(seed)
            if kind == .trail && Self.slot(id) > 0 { street.subdivide(path,start,seed) }
        }
        let xs = path.map { $0.p.x }
        let zs = path.map { $0.p.z }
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
        guard slot == 5 || slot == 10 else { return }
        let minStep = kind == .viaduct ? 26 : reentry ? 10:5
        let lengths = 13...(17+Int(seed.draw(id,561)*10))
        guard let steps = stretch(seed,lengths,from:minStep,to:count-4,channel:562) else { return }
        let run = AscentPassage(start:steps.lowerBound,end:steps.upperBound,
                                side:seed.draw(id,563) < 0.5 ? -1:1,
                                grade:0.30+0.18*seed.draw(id,564),
                                speed:0.37+0.38*seed.draw(id,565))
        crossings.removeAll { $0.landing+3 > run.start && $0.center-$0.span-3 < run.end }
        run.shape(&path)
        passage = run
    }

    // A hand transfer needs room on both sides. Prefer pairs that can
    // flow together with a short run-up between the release and next catch.
    private mutating func planHolds(_ seed: AscentSeed) {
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
        // Two a flight, spread far enough apart to run in between.
        let quietRail = seed.draw(id,159) < 0.5 ? 1 : 3
        for slot in [1,3] {
            let channel = 140+slot*3
            let jitter = seed.draw(id,channel)-0.5
            let i = 10+Int((Float(count-20)*Float(slot)/4 + jitter*22).rounded())
            if obstacle != .none && abs(i-hurdle) < 11 { continue }
            let side: Float = seed.draw(id,channel+1) < 0.5 ? -1 : 1
            let roll = seed.draw(id,channel+2)
            let straight = simd_dot(path[i-3].forward,path[i+3].forward) > 0.988
            let move: Crossing.Move
            if quiet {
                move = slot == quietRail && straight ? .vault : .leap
            } else if !straight {
                move = .leap
            } else if roll < 0.40 {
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
        guard !quiet && seed.draw(id,162) < 0.4 else { return }
        let options = crossings.indices.filter { index in
            let c = crossings[index]
            let start = c.center-3, land = c.center+3, end = land+Self.runout
            guard c.move != .vault, end < count else { return false }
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
        return AscentWindow(step,range.map { cached[$0]! })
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

    // Leave room for the runner on either side of the next district's flight.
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
