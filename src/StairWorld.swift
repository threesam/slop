import Foundation
import Metal
import simd

// Only the Three Worlds skin supplies a starting world. Infinite Stairs
// keeps its original route, independent of the themed renderer settings.
private enum StairSetting: String, CaseIterable {
    case galaxy, water, machine
    var phase: Int { Self.allCases.firstIndex(of:self)! }
    func shifted(_ offset: Int) -> StairSetting {
        Self.allCases[(phase + offset) % Self.allCases.count]
    }
    // Metal uses zero for the classic staircase.
    var index: Float { Float(phase+1) }
}

// Each winding pair climbs to the adjacent lanes one floor higher.
// Some landings also span the gap to the next row. Changing floor and
// row together preserves the heading at the end of a through flight.
private struct Junction: Hashable {
    static let through = 2
    let level, lane, row: Int
    var direction: Int { (level+row).isMultiple(of: 2) ? 1 : -1 }
    var key: Int { lane &* 1031 &+ row }
    var spansRows: Bool {
        // Guarantee an interconnection in every three neighbouring forks.
        ((lane % 3)+3) % 3 == bridgePhase(level,row)
    }
    var previousRow: Junction { Junction(level: level-1,lane:lane,row:row-direction) }
    var exits: [Int] { spansRows ? [-1,1,Self.through] : [-1,1] }
    func next(_ side: Int) -> Junction {
        if side == Self.through { return Junction(level:level+1,lane:lane,row:row+direction) }
        return Junction(level:level+1,lane:lane+side,row:row)
    }
    static func reverse(_ side: Int) -> Int { side == through ? through : -side }
}

private func bridgePhase(_ level: Int, _ row: Int) -> Int { Int(hash(level,row,9204)*3) }

private struct Landing {
    static let halfWidth = 0.76
    let reach: Double
    var ports: [Int] { reach > 1.5 ? [-1,0,1,Junction.through] : [-1,0,1] }
    let center: V2
    let height: Double
    let axis: V2
    let angle, bias: Double

    // The flat platform and its three stairs use the very same chords.
    func port(_ side: Int) -> V2 {
        if side == 0 { return -axis }
        if side == Junction.through { return axis }
        let theta = angle + Double(side)*bias
        return V2(Double(side)*sin(theta), axis.y*cos(theta))
    }
    func edge(_ side: Int) -> V2 { center + port(side)*reach }
}

private struct FloorPlan {
    static let rise = 0.148, crossing = 6, period = 62
    let id: Junction
    let journey: StairSetting?
    let entry, fork: Landing
    let start, split, end: Int
    var stemCount: Int { split - start - Self.crossing }
    var branchCount: Int { end - split - Self.crossing }

    var hasTower: Bool { journey != nil && id.level > 0 && id.level.isMultiple(of:2) }
    static func priorTowers(_ k: Int) -> Int { max(0,(k-1)/2) }
    // The open double spiral belongs to the odd level between the two
    // enclosed towers bordering Machine, including when Machine starts first.
    var hasSwitch: Bool { journey?.shifted(id.level/2) == .machine }
    var hasSpire: Bool { Self.spire(id.level,journey) }
    static func spire(_ k: Int, _ initial: StairSetting?) -> Bool {
        k%2 == 1 && initial?.shifted(k/2) == .machine
    }
    static func extraTicks(_ k: Int, _ initial: StairSetting?) -> Int {
        guard let initial else { return 0 }
        let first = 2*(StairSetting.machine.phase-initial.phase)+1
        let period = StairSetting.allCases.count*2
        let spires = (k+period-1-first)/period
        return priorTowers(k)*Spiral.extra + spires*Spiral.spireExtra
    }
    static func firstTick(_ k: Int, _ journey: StairSetting?) -> Int {
        k*period + Int(hash(k,0,9101)*7) - 3 + extraTicks(k,journey)
    }

    func next(_ side: Int) -> FloorPlan { FloorPlan(id.next(side),journey:journey) }

    init(_ id: Junction, journey: StairSetting? = nil) {
        self.id = id
        self.journey = journey
        let k = id.level, j = id.lane
        let a = Self.firstTick(k,journey), b = Self.firstTick(k+1,journey)
        let extra = Self.extraTicks(k+1,journey)
        let middle = k*Self.period + extra + 20 + (k == 0 ? 0 : Int(hash(k,1,9101)*15)-7)
        start = a
        split = middle
        end = b
        // A clock tick is one footstep. Crossing either flat landing
        // takes six ticks without gaining height.
        let foot = Double(a - k*2*Self.crossing)*Self.rise
        let rise = middle - a - Self.crossing
        let turns = Self.spire(k,journey) ? 2*Spiral.lap :
                    (journey != nil && k>0 && k.isMultiple(of:2) ? Spiral.steps : 0)
        let run = rise - turns
        let axis = V2(0,Double(id.direction))
        let x = 14.4*Double(j) + (hash(k,id.key,9103)-0.5)*2
        let z = 29*Double(id.row) + 1.8*sin(Double(j)*0.92) + (hash(k,id.key,9104)-0.5)*2.4
        let mid = V2(x,z)
        func platform(_ split: Bool, _ extra: Bool) -> Landing {
            let reach = extra ? 1.64 : 1.17
            let offset = axis * ((Double(run)*0.212 + reach)*(split ? 1 : -1))
            let angle = (extra ? 0.95 : 0.69) + 0.16*hash(k,id.key,split ? 9106 : 9105)
            // A raked fork has a glancing exit and an elbow. Preserve
            // clearance between the chord endpoints on a three-way fork.
            let bias = hash(k,id.key,split ? 9146 : 9145)
            let skew = (bias < 0.5 ? -1.0 : 1.0)*(0.24+0.16*abs(2*bias-1))
            let open = journey == nil ? angle : (extra ? 1.33 : 1.03)
            return Landing(reach:reach,center:mid+offset,height:foot+(split ? Double(rise)*Self.rise : 0),
                           axis:split ? axis : -axis,angle:open,bias:journey == nil ? 0 : skew)
        }
        entry = platform(false,id.previousRow.spansRows)
        fork = platform(true,id.spansRows)
    }
}

// Whole revolutions return to the same horizontal tangent. Leave a
// straight run on either side for the entrance and exit in the tower wall.
private struct Spiral {
    static let steps = 36, extra = steps+12, radius = 1.96
    static let lap = 48, spireExtra = 2*lap+12
    static let ride = 10*StairRoute.rate
    let lift: Bool
    let turns, count: Int
    let pathRadius: Double
    let axis, side, center: V2
    let height: Double
    let start: Int

    init(_ plan: FloorPlan) {
        lift = plan.hasTower && plan.journey?.shifted(plan.id.level/2) == .galaxy
        turns = plan.hasSpire ? 2 : 1
        count = plan.hasSpire ? 2*Self.lap : Self.steps
        pathRadius = plan.hasSpire ? 3.18 : Self.radius
        start = (plan.stemCount-count)/2
        axis = plan.fork.axis
        side = V2(hash(plan.id.level,plan.id.key,9467) < 0.5 ? -1 : 1,0)
        center = plan.entry.edge(0) + axis*(Double(start)*0.424) + side*pathRadius
        height = plan.entry.height + Double(start)*FloorPlan.rise
    }

    func radial(_ fraction: Double) -> V2 {
        let a = fraction*2*Double.pi
        return axis*sin(a) - side*cos(a)
    }

    func tread(_ i: Int) -> StairFlight.Edge {
        let k = i-start
        let u = Double(max(0,min(count,k))*turns)/Double(count)
        var fraction = u
        if lift {
            // Reserve a berth at the back of the shaft. Twelve steps on
            // either side meet the car at the lower and upper stops.
            let turn = min(1,max(0,Double(k)/12))
            let exit = min(1,max(0,Double(k-24)/12))
            let ride = min(1,max(0,Double(k-12)/12))
            fraction = turn*0.437+ride*0.126+exit*0.437
        }
        let normal = radial(fraction)
        let straight = min(k,0)+max(k-count,0)
        let c = center+normal*pathRadius + axis*(Double(straight)*0.424)
        let across = normal*(-side.x*axis.y*Landing.halfWidth)
        return StairFlight.Edge(center:c,across:across)
    }
}

// Endpoints are on the edges of landings, not at their centres.
// Integrate the curve by distance so crowded inside turns don't cause a
// sudden change in the walking speed. Both mesh and eye use these samples.
private struct StairFlight {
    struct Edge {
        let center, across: V2
        var left: V2 { center - across }
        var right: V2 { center + across }
    }
    let base: Double
    let edges: [Edge]
    var count: Int { edges.count-1 }

    // World-space lift and roll. Both ease to zero at every shared chord.
    // A branch can run along a wall and return upside down above its fork.
    private var crest = 0.0, bank = 0.0
    func lift(_ t: Double) -> Double {
        let u = sin(Double.pi*t/Double(count))
        return crest*u*u
    }
    func normal(_ t: Double) -> P {
        if bank == 0 { return vertical }
        let i = max(0,min(count-1,Int(t)))
        let q = edges[i].across+(edges[i+1].across-edges[i].across)*(t-Double(i))
        let u = sin(Double.pi*t/Double(count))
        let theta = bank*u*u
        return space(simd_normalize(q) * -sin(theta),cos(theta))
    }

    // Straight spans can drift sideways to meet the next landing. Leave
    // both ends square so the same seams work on top and underneath.
    init(_ start: V2, _ end: V2, along axis: V2, base: Double, count: Int, bow: Double = 0) {
        self.base = base
        let across = V2(axis.y,-axis.x)*Landing.halfWidth
        let run = axis*simd_dot(end-start,axis)
        let offset = end-start-run
        edges = (0...count).map { i in
            let u = Double(i)/Double(count)
            let s = sin(.pi*u)
            let center = start + run*u + offset*(u*u*(3-2*u))
            let p = center + across*(bow*s*s)
            return Edge(center:i == count ? end : p,across:across)
        }
    }

    init(_ plan: FloorPlan, _ side: Int) {
        let stem = side == 0
        let from = stem ? plan.entry : plan.fork
        let to = stem ? plan.fork : plan.next(side).entry
        base = from.height
        let n = stem ? plan.stemCount : plan.branchCount
        let dir = from.port(side), finish = -to.port(Junction.reverse(side))
        let start = from.edge(side)
        let end = to.edge(Junction.reverse(side))
        func edge(_ c: V2, _ tangent: V2) -> Edge {
            Edge(center: c, across: V2(tangent.y,-tangent.x)*Landing.halfWidth)
        }
        if stem {
            if plan.hasTower || plan.hasSpire {
                let tower = Spiral(plan)
                var span = (0...n).map(tower.tread)
                span[0] = edge(start,dir)
                span[n] = edge(end,dir)
                edges = span
                return
            }
            let slant = hash(plan.id.level,plan.id.key,9149)
            let bow = plan.journey == nil || plan.hasSwitch ? 0 : min(1.52,0.085*Double(n))*(slant < 0.5 ? 1.0 : -1.0)
            edges = (0...n).map { i in
                let u = Double(i)/Double(n)
                let f = sin(.pi*u)
                let drift = V2(bow*f*f,0)
                return edge(i == n ? end : start + (end-start)*u + drift,dir)
            }
            return
        }
        let key = plan.id.key*2 + side
        let across = side == Junction.through
        if plan.journey != nil && !plan.hasSwitch && !across {
            let chosen = StairRoute.choose(plan.id)
            let s = Double(side)
            let peak = hash(plan.id.level,key,9150)
            if chosen == side {
                crest = (peak-0.45)*2.75
                bank = s*(0.18+0.2*peak)
            } else {
                crest = (chosen == Junction.through ? s : 1)*(3.35+2.23*peak)
                bank = s*(1.72+1.96*hash(plan.id.level,key,9151))
            }
        }
        let span = simd_distance(start,end)
        // Reserve the central fifth of each bend between control points.
        // Otherwise short spans can fold the inside edge over the next tread.
        let limit = abs(end.x-start.x)*0.40
        let first = across ? span/3 : min(5.0 + 3.6*hash(plan.id.level,key,9110),limit/abs(dir.x))
        let second = across ? span/3 : min(5.0 + 3.6*hash(plan.id.level,key,9111),limit/abs(finish.x))
        let asymmetry = hash(plan.id.level,key,9152)
        let l = plan.journey == nil || across ? first : first*(asymmetry<0.5 ? 0.57 : 1.09)
        let r = plan.journey == nil || across ? second : second*(asymmetry<0.5 ? 1.08 : 0.62)
        let a = start + dir*l
        let b = end - finish*r
        func point(_ t: Double) -> V2 {
            let s = 1-t
            let p = start*(s*s*s) + a*(3*s*s*t)
            let q = b*(3*s*t*t) + end*(t*t*t)
            return p+q
        }
        let slices = n*3
        var length = [0.0], last = start
        for i in 1...slices {
            let p = point(Double(i)/Double(slices))
            length.append(length[i-1]+simd_distance(p,last))
            last = p
        }
        var j = 1
        var samples = [edge(start,dir)]
        for i in 1..<n {
            let distance = length[slices] * Double(i) / Double(n)
            while length[j] < distance { j += 1 }
            let part = (distance-length[j-1]) / (length[j]-length[j-1])
            let t = (Double(j-1)+part)/Double(slices)
            let tangent = simd_normalize(point(t+0.0001)-point(t-0.0001))
            samples.append(edge(point(t),tangent))
        }
        samples.append(edge(end,finish))
        // On a very tight bend the inside rail must still advance. Fall
        // back to a sheared section if a normal would cross its neighbour.
        let chord = end-start
        if plan.journey != nil {
            let parallel = V2(chord.y,-chord.x)*(Landing.halfWidth/simd_length(chord))
            let source = samples
            for pass in 0..<6 {
                var folded = false
                for i in 1...n {
                    let p = samples[i-1], q = samples[i]
                    let run = q.center-p.center
                    if min(simd_dot(q.left-p.left,run),simd_dot(q.right-p.right,run)) < 0.06*simd_length_squared(run) {
                        folded = true
                        break
                    }
                }
                if !folded { break }
                for i in 1..<n {
                    let u = Double(i)/Double(n)
                    let ease = min(1,4*min(u,1-u))
                    let line = (i*2 < n ? source[0] : source[n]).across
                    let basis = line+(parallel-line)*ease
                    let v = Double(pass+1)/6
                    samples[i] = Edge(center:source[i].center,across:source[i].across*(1-v)+basis*v)
                }
            }
        }
        edges = samples
    }

    func at(_ tick: Double) -> (V2,Double) {
        let i = min(count-1,max(0,Int(tick)))
        let a = edges[i].center, b = edges[i+1].center
        return (a+(b-a)*(tick-Double(i)), base+tick*FloorPlan.rise+lift(tick))
    }
}

private typealias P = SIMD3<Float>
private typealias F4 = SIMD4<Float>
private let vertical = P(0, 1, 0)
private func space(_ p: V2, _ h: Double) -> P { P(Float(p.x), Float(h), Float(p.y)) }

private struct Foot {
    let point: V2
    let height: Double
    let up: P
    let tilt: Double

    init(_ position: (V2,Double), up: P = vertical, tilt: Double = 0) {
        (point,height) = position
        self.up = up
        self.tilt = tilt
    }
    func eye(_ origin: V2, _ altitude: Double) -> P {
        space(point-origin,height-altitude) + up*1.53
    }
}

// The middle of a long inter-row span has two exposed ends. The full
// circuit crosses its central square three times: twice above, once below.
// The rounded end and the walker's local up share the same radius and angle.
private struct TurnBridge {
    static let steps = 13, bend = 14, corner = 3, under = 4
    static let extra = 4*steps + 2*bend + 2*corner + under
    static let radius = 0.26
    let approach, departure, first, second: StairFlight
    let mid, axis, across: V2
    let height: Double

    init(_ plan: FloorPlan) {
        let k = Junction.through
        let start = plan.fork.edge(k), end = plan.next(k).entry.edge(k)
        let dir = plan.fork.port(k)
        axis = dir
        let sign = hash(plan.id.level,plan.id.key,9210) < 0.5 ? -1.0 : 1.0
        let side = V2(dir.y*sign,0)
        across = side
        let center = (start+end)*0.5
        mid = center
        let n = plan.branchCount/2, w = Landing.halfWidth
        let h = plan.fork.height + Double(n)*FloorPlan.rise
        height = h
        let bow = sign*min(1.85,Double(n)*0.11)
        approach = StairFlight(start,center-dir*w,along:dir,base:plan.fork.height,count:n,bow:bow)
        departure = StairFlight(center+dir*w,end,along:dir,base:h,count:plan.branchCount-n,bow: -bow*0.74)
        func arm(_ d: V2) -> StairFlight {
            let tip = center + d*(w+Double(Self.steps)*0.424)
            return StairFlight(center+d*w,tip,along:d,base:h,count:Self.steps,bow:d.x>0 ? 0.62 : -1.04)
        }
        first = arm(side)
        second = arm(-side)
    }

    func at(_ tick: Double) -> Foot {
        let n = Double(Self.steps), turn = Double(Self.bend), corner = Double(Self.corner)
        let r = Self.radius, w = Landing.halfWidth
        // Look at the disappearing tread before tipping over it. As the
        // horizon rotates past vertical, pick up the far side again.
        let elapsed = tick-Double(approach.count)-corner-n
        func glance(_ t: Double) -> Double {
            smooth(-10,1,t)*(1-smooth(6,turn+5,t))
        }
        let tilt = glance(elapsed) + glance(elapsed-turn-2*n-Double(Self.under))
        func roundEnd(_ path: StairFlight, _ u: Double, _ returning: Bool) -> Foot {
            let d = returning ? -across : across
            let angle = Double.pi*u/turn
            let y = returning ? -cos(angle) : cos(angle)
            let tip = path.edges.last!.center
            let h = height+n*FloorPlan.rise
            let normal = space(d*sin(angle),y)
            return Foot((tip+d*(r*sin(angle)),h-r+r*y),up:normal,tilt:tilt)
        }
        func below(_ path: StairFlight, _ u: Double) -> Foot {
            let (p,h) = path.at(u)
            return Foot((p,h-2*r),up:-vertical,tilt:tilt)
        }
        var t = tick-Double(approach.count)
        if t < 0 { return Foot(approach.at(tick)) }
        if t < corner {
            let u = t/corner
            let offset = across*(u*u)-axis*((1-u)*(1-u))
            return Foot((mid+offset*w,height))
        }
        t -= corner
        if t < n { return Foot(first.at(t),tilt:tilt) }
        t -= n
        if t < turn { return roundEnd(first,t,false) }
        t -= turn
        if t < n { return below(first,n-t) }
        t -= n
        if t < Double(Self.under) {
            let p = mid+across*(w*(1-2*t/Double(Self.under)))
            return Foot((p,height-2*r),up:-vertical)
        }
        t -= Double(Self.under)
        if t < n { return below(second,t) }
        t -= n
        if t < turn { return roundEnd(second,t,true) }
        t -= turn
        if t < n { return Foot(second.at(n-t),tilt:tilt) }
        t -= n
        if t < corner {
            let u = t/corner
            let offset = axis*(u*u)-across*((1-u)*(1-u))
            return Foot((mid+offset*w,height))
        }
        return Foot(departure.at(t-corner))
    }
}

private final class StairRoute {
    static let rate = 1.24
    private var path = [Junction(level:0,lane:0,row:0)]
    private var visits: [Int: Visit] = [:]
    // Extra footsteps affect elapsed time only. Do not move any landings
    // vertically or change where a different fork would have ended.
    private var delays = [0]
    private let journey: StairSetting?
    init(journey: StairSetting?) { self.journey = journey }

    static func choose(_ id: Junction) -> Int {
        if id.spansRows && hash(id.level,id.key,9121) < 1.0/3 { return Junction.through }
        return hash(id.level,id.key,9120) < 0.5 ? -1 : 1
    }

    struct Visit {
        let plan: FloorPlan
        let incoming, outgoing, delay: Int
        let stem, branch: StairFlight
        let bridge: TurnBridge?
        var start: Int { plan.start + delay }
        var split: Int { plan.split + delay }

        var liftTime: Double? {
            guard plan.hasTower, plan.journey?.shifted(plan.id.level/2) == .galaxy else { return nil }
            return Double(start+FloorPlan.crossing+Spiral(plan).start+18)-Spiral.ride*0.5
        }

        func scene(_ step: Double, _ initial: StairSetting) -> (StairSetting, Float) {
            let phase = FloorPlan.priorTowers(plan.id.level)
            guard plan.hasTower else { return (initial.shifted(phase),0) }
            let t = step-Double(start+FloorPlan.crossing+Spiral(plan).start)
            let inside = smooth(-9,0,t)*smooth(Double(Spiral.steps)+9,Double(Spiral.steps),t)
            return (initial.shifted(phase+(t >= Double(Spiral.steps)/2 ? 1 : 0)),Float(inside))
        }

        func at(_ tick: Double) -> Foot {
            let duration = Double(FloorPlan.crossing)
            func across(_ landing: Landing, _ a: Int, _ b: Int, _ u: Double) -> Foot {
                let enter: V2 = landing.port(a)*((1-u)*(1-u))
                let weight: Double = u*u
                let leave = landing.port(b)*weight
                return Foot((landing.center+(enter+leave)*landing.reach,landing.height))
            }
            let t = tick-Double(start), s = tick-Double(split)
            if t < duration { return across(plan.entry,incoming,0,t/duration) }
            if s < 0 {
                if let lower = liftTime {
                    let helix = Spiral(plan)
                    let dt = tick-lower
                    let run = (Double(Spiral.steps)-Spiral.ride)*0.5
                    if dt >= -run && dt <= Spiral.ride+run {
                        if dt<0 { return Foot(stem.at(Double(helix.start+12)+12*dt/run)) }
                        if dt>Spiral.ride {
                            return Foot(stem.at(Double(helix.start+24)+12*(dt-Spiral.ride)/run))
                        }
                        let p = stem.edges[helix.start+12].center
                        let q = stem.edges[helix.start+24].center
                        let f = dt/Spiral.ride
                        let h = helix.height+(12+12*smooth(0,1,f))*FloorPlan.rise
                        return Foot((p+(q-p)*f,h))
                    }
                }
                return Foot(stem.at(t-duration))
            }
            if s < duration { return across(plan.fork,0,outgoing,s/duration) }
            let u = s-duration
            return bridge?.at(u) ?? Foot(branch.at(u),up:branch.normal(u))
        }
    }

    private func extend() {
        let last = path.last!, side = Self.choose(last)
        path.append(last.next(side))
        delays.append(delays.last! + (journey != nil && side == Junction.through ? TurnBridge.extra : 0))
    }

    func visit(_ k: Int) -> Visit {
        if let cached = visits[k] { return cached }
        while path.count <= k { extend() }
        let id = path[k], plan = FloorPlan(id,journey:journey)
        let outgoing = Self.choose(id)
        let incoming = k == 0 ? -1 : Junction.reverse(Self.choose(path[k-1]))
        let bridge = journey != nil && outgoing == Junction.through ? TurnBridge(plan) : nil
        let visit = Visit(plan:plan,incoming:incoming,outgoing:outgoing,delay:delays[k],
                          stem:StairFlight(plan,0),branch:StairFlight(plan,outgoing),bridge:bridge)
        if visits.count > 5 { visits = visits.filter { abs($0.key-k) < 2 } }
        visits[k] = visit
        return visit
    }

    func current(_ tick: Double) -> Visit {
        // Find the last start at or before this tick, including arbitrary
        // backwards seeks. Only large time jumps need more path history.
        func start(_ k: Int) -> Double { Double(FloorPlan.firstTick(k,journey)+delays[k]) }
        while start(path.count-1) <= tick { extend() }
        var lo = 0, hi = path.count-1
        while hi-lo > 1 {
            let mid = (hi+lo)/2
            if start(mid) <= tick { lo = mid } else { hi = mid }
        }
        return visit(lo)
    }

    // Keep the nearby chain of forks. At a switch the same flight serves
    // the different headings, so only its chosen destination needs a mesh.
    func window(_ k: Int) -> [Junction:Int] {
        while path.count <= k+4 { extend() }
        return Dictionary(uniqueKeysWithValues:(max(0,k-4)...k+4).map { (path[$0],delays[$0]) })
    }

    func at(_ tick: Double) -> Foot { current(tick).at(tick) }

    func camera(_ step: Double, _ origin: V2, _ altitude: Double) -> (P,P,P) {
        let foot = at(step), past = at(step-1.3), future = at(step+4.6)
        if journey == nil {
            let heading = simd_normalize(future.point-past.point)
            let pitch = 0.026 + 0.145*min(1,(future.height-past.height)/(5.9*FloorPlan.rise))
            let right = space(V2(heading.y,-heading.x),0)
            let forward = space(heading*cos(pitch),sin(pitch))
            let sway = right*Float(0.011*sin(.pi*step))
            let eye = space(foot.point-origin,foot.height-altitude+1.53-0.014*sin(2 * .pi*step)) + sway
            return (eye,right,forward)
        }
        let delta = future.eye(foot.point,foot.height) - past.eye(foot.point,foot.height)
        // Parallel transport the view through both vertical tangents.
        // World-up would lose the camera's right vector at the poles.
        var right = simd_normalize(simd_cross(foot.up,delta))
        let along = simd_cross(right,foot.up)
        let slope = Double(simd_dot(delta,foot.up))/(5.9*FloorPlan.rise)
        var incline = 0.026 + 0.145*max(-1,min(1,slope)) - 0.082
        var gaze = along
        let stop = current(step)
        if let start = stop.liftTime {
            let u = step-start
            let look = Float(smooth(-6.5,0.9,u)*smooth(Spiral.ride+6.5,Spiral.ride-0.9,u))
            if look>0 {
                let tower = Spiral(stop.plan)
                let toward = space(simd_normalize(tower.center-foot.point),0)
                gaze = simd_normalize(along*(1-look)+toward*look)
                right = simd_normalize(simd_cross(vertical,gaze))
                incline = incline*(1-Double(look))+0.022*Double(look)
            }
        }
        if stop.plan.hasSpire {
            let stairs = Spiral(stop.plan)
            let t = step-Double(stop.start+FloorPlan.crossing+stairs.start)
            let end = Double(stairs.count)
            let open = smooth(-10,2,t)*smooth(end+10,end-2,t)
            // Look slightly outward from the winding stair. On the upper
            // turn let the eye drift down toward the cloud tops.
            let yaw = 0.30*open*stairs.side.x*stairs.axis.y
            gaze = along*Float(cos(yaw))-right*Float(sin(yaw))
            incline += open*(0.074 - 0.32*smooth(12,end-5,t))
        }
        // Frame the next doorway during the approach without forcing a
        // backwards glance when a fork leads away from it.
        if stop.plan.id.level%2 == 1 {
            let exit = Spiral(stop.plan.next(stop.outgoing))
            let elapsed = step-Double(stop.split)
            let dt = Double(visit(stop.plan.id.level+1).start)-step
            let offset = space(exit.center-foot.point,0)
            let distance = max(0.01,simd_length(offset))
            let goal = offset/distance
            let visible = smooth(-0.51,0.38,Double(simd_dot(goal,along)))
            let ready = stop.bridge == nil ? smooth(-5,9,elapsed) : smooth(23,11,dt)
            let look = Float(ready*smooth(0,10,dt)*visible)
            // Turn in the local tread plane, including during a bank.
            // A world-horizontal aim would abruptly drop out on step one.
            let angle = atan2(simd_dot(goal,right),simd_dot(goal,along))
            let glance = look*max(-0.89,min(0.89,angle*0.67))
            gaze = along*cos(glance)+right*sin(glance)
            incline += Double(look)*0.135
        }
        if stop.plan.hasSwitch {
            let dt = step-Double(stop.split)
            incline -= 0.29*smooth(-13,-6,dt)*smooth(6,-1,dt)
        }
        let pitch = incline*(1-foot.tilt) - 1.30*foot.tilt
        let forward = gaze*Float(cos(pitch)) + foot.up*Float(sin(pitch))
        let sway = right*Float(0.011*sin(.pi*step))
        let eye = foot.eye(origin,altitude) + sway - foot.up*Float(0.014*sin(2 * .pi*step))
        return (eye,simd_cross(foot.up,gaze),forward)
    }

    // The same reference applies from the lower doorway to the upper one,
    // even when the mesh re-centres at a new landing or time jumps backwards.
    func machineFrame(_ v: Visit, _ origin: V2, _ altitude: Double, _ eye: P) -> (F4,F4) {
        let k = v.plan.id.level
        let level = k%2 == 1 ? k : (v.plan.hasSwitch ? k+1 : k-1)
        let spire = Spiral(visit(max(1,level)).plan)
        let centreHeight = spire.height+Double(Spiral.lap)*FloorPlan.rise+1.53
        let basis = P(-Float(spire.side.x),1,Float(spire.axis.y))
        let local = (eye-space(spire.center-origin,centreHeight-altitude))*basis
        return (F4(local,0),F4(basis,0))
    }
}

private struct StepFace {
    let a, b, c, d: F4
}

// Thirty-two stages of serial storage, clocked on the rising edge. The
// input repeats after 32 bits so one complete cycle is enough for seeks.
private enum StairCircuit {
    static let hertz = 0.625
    static let states: [UInt32] = {
        let input: [UInt8] = [0x90,0x36,0x84,0xe2]
        var state: UInt32 = 0, result = [UInt32]()
        for cycle in 0..<2 {
            for byte in input {
                for bit in (0..<8).reversed() {
                    state = (state << 1) | UInt32((byte >> bit) & 1)
                    if cycle == 1 { result.append(state) }
                }
            }
        }
        return result
    }()
    static func sample(_ time: Double) -> F4 {
        let tick = time*hertz
        let word = states[Int(floor(tick)) & 31]
        // Two exact 16-bit halves avoid converting arbitrary bits to NaNs.
        return F4(Float(word & 65535),Float(word >> 16),Float(tick-floor(tick)),0)
    }
}

private struct StairView {
    var across, up, forward, light, eye, origin, skyEye, skyAxes, circuit: F4
    var lift: F4 = .zero
}

// Sections around one closed tread. The walker follows the original centre
// line while the perimeter responds to the material. The tables contain
// dimensionless growth/deflection profiles, independent of camera and time.
private enum TreadProfile {
    static let count = 32     // shared with the polar grid in stairVertex
    static let circle = (0..<count).map { j -> SIMD2<Float> in
        let a = Float(j)*2*Float.pi/Float(count)
        return SIMD2(cos(a),-sin(a))
    }

    // Quasi-static diffusion on a narrow strip wrapped around the rim.
    // Exposed tips intercept more flux than sheltered valleys. Advance the
    // absorbing boundary, relax the field again and keep the new outline.
    static func coral(_ key: Int) -> [Float] {
        let height = 12, top = height*count
        var rim = (0..<count).map { 1+Float(hash(key,$0,9661))*1.8 }
        var field = [Float](repeating:0,count:top+count)
        let flow = Float(hash(key,1,9662)*6.283)
        for x in 0..<count { field[top+x] = 1+0.17*cos(Float(x)*2*Float.pi/Float(count)+flow) }
        for _ in 0..<13 {
            for _ in 0..<14 {
                for y in (1..<height).reversed() {
                    for x in 0..<count {
                        let i = y*count+x
                        let sides = field[y*count+(x+count-1)%count]+field[y*count+(x+1)%count]
                        let fluid = min(1,max(0,Float(y)-rim[x]))
                        field[i] = fluid*0.25*(field[i+count]+field[i-count]+sides)
                    }
                }
            }
            var next = rim
            for x in 0..<count {
                let y = Int(rim[x])+1
                let flux = field[(y+1)*count+x]/(Float(y+1)-rim[x])
                let neighbours = 0.5*(rim[(x+count-1)%count]+rim[(x+1)%count])
                next[x] = min(9,rim[x]+3.15*flux+0.105*(neighbours-rim[x]))
            }
            rim = next
        }
        let mean = rim.reduce(0,+)/Float(count)
        return rim.map { max(-0.16,min(0.19,($0-mean)*0.092)) }
    }

    static let reefs = (0..<48).map(coral)
    static let stone = (0..<48).map { key in
        (0..<count).map { i in Float(hash(key,i,9631)-0.5)*0.24 }
    }
}

private struct StairMesh {
    struct Batch {
        let center: P
        let radius: Float
        let range, glass: Range<Int>
        let chapter, other: Float
    }
    // Glass is submitted after the opaque landing, machinery and sky.
    private let electric: Bool
    private let silicon: Bool
    private var glass: [StepFace] = []
    private var glazing = false
    private var setting: StairSetting?
    var batches: [Batch] = []
    var faces: [StepFace] = []
    var tint: Float = 0, number: Float = 0
    let origin: V2
    let altitude: Double
    func local(_ p: V2, _ h: Double) -> P { space(p-origin,h-altitude) }

    mutating func face(_ a: P, _ b: P, _ c: P, _ d: P, _ material: Float, u: Float = 0) {
        let panel = StepFace(a:F4(a,material), b:F4(b,tint), c:F4(c,link != 0 ? link : u), d:F4(d,number))
        if glazing { glass.append(panel) } else { faces.append(panel) }
    }

    mutating func platform(_ landing: Landing, _ world: StairSetting?) {
        let mid = local(landing.center,landing.height)
        if let world, world != .machine {
            let r = Float(hypot(landing.reach,Landing.halfWidth))*1.09
            let x = P(r,0,0), z = P(0,0,r)
            let key = Int((landing.center.x*71+landing.center.y*131).rounded())
            natural(mid-x-z,mid+x-z,mid+x+z,mid-x+z,world,key,-1,false,landing:true)
            return
        }
        let down = vertical*0.46
        var rim = [P]()
        for port in landing.ports {
            let p = local(landing.edge(port),landing.height), d = landing.port(port)
            let across = space(V2(d.y,-d.x)*Landing.halfWidth,0)
            rim.append(p-across)
            rim.append(p+across)
        }
        rim.sort { atan2($0.x-mid.x,$0.z-mid.z) < atan2($1.x-mid.x,$1.z-mid.z) }
        number = 0
        for i in rim.indices {
            let a = rim[i], b = rim[(i+1)%rim.count]
            face(mid,a,b,b,6)
            face(a,b,b-down,a-down,2)
            face(mid-down,b-down,a-down,a-down,3)
        }
    }

    // The crank, flight and deck share a vertical axle. The stationary
    // clevis is beside tread five. Its feed terminates below the trunnion.
    struct Switch {
        struct Pose { let pivot, pin, mount: F4 } // Metal Turnout
        let pivot, pin, mount: F4
        let shortest, longest: Float
        static let journal: Float = 0.139
        static let barrelRadius: Float = 0.104
        static let cableRadius: Float = 0.021
        static let height: Float = 0.365
        static let send: Float = -8.8, release: Float = -7.1, lock: Float = -1.9
        var barrel: Float { shortest-0.315 }
        var rod: Float { longest-barrel+0.194 }
        var foot: P { P(mount.x,mount.y,mount.z) }
        var center: P { P(pivot.x,pivot.y,pivot.z) }

        init(_ plan: FloorPlan, _ tick: Int, _ centre: P, _ selected: Int) {
            let id = plan.id
            let change = id.level.isMultiple(of:2) || hash(id.level,id.key,9887)<0.68
            // On a three-way junction park in the adjacent detent. Jumping
            // across both positions would take the linkage past dead centre.
            let park = id.spansRows && selected != Junction.through ? Junction.through : (selected == 1 ? -1 : 1)
            let a = plan.fork.port(change ? park : selected), b = plan.fork.port(selected)
            let angle = Float(atan2(a.x*b.y-b.x*a.y,simd_dot(a,b)))
            let reach = Float(plan.fork.reach)
            let axis = space(plan.fork.axis,0)
            let out = P(selected == 1 ? -1 : 1,0,0)
            let lateral: Float = 1.16, back = reach+4.5*0.424
            let radius = reach*0.758
            let distance = hypot(lateral,back)
            let half = abs(angle)*0.5
            // Centre the throw perpendicular to the line between the two
            // fixed centres. Piston length is strictly increasing on this arc.
            let end = atan2(lateral,back)+half
            let axle = centre+vertical*Self.height
            let arm = (out*cos(end)+axis*sin(end))*radius
            pivot = F4(centre,Float(tick))
            pin = F4(axle+arm,angle)
            mount = F4(axle+out*lateral-axis*back,0)
            let mid = distance*distance+radius*radius
            let span = 2*distance*radius*sin(half)
            shortest = sqrt(mid-span)
            longest = sqrt(mid+span)
        }

        // Invert the crank's cosine law from the commanded linear stroke.
        // These exact poses drive both the renderer and the clearance tests.
        func pose(_ clock: Float) -> Pose {
            let dt = clock-pivot.w
            // Negative values count steps to the last chip. From 0 to 1
            // the pulse travels down the fixed cable to the relay.
            let charge = dt<Self.send ? dt-Self.send : (dt-Self.send)/(Self.release-Self.send)
            var angle = pin.w
            if dt >= Self.lock { angle = 0 }
            else if charge >= 1 && angle != 0 {
                let u = (dt-Self.release)/(Self.lock-Self.release)
                let length = shortest+(longest-shortest)*u*u*(3-2*u)
                let half = abs(angle)*0.5
                let ratio = (length*length-shortest*shortest)/(longest*longest-shortest*shortest)
                angle *= 0.5-asin((2*ratio-1)*sin(half))/(2*half)
            }
            let x = pin.x-pivot.x, z = pin.z-pivot.z
            let dx = x*cos(angle)+z*sin(angle), dz = z*cos(angle)-x*sin(angle)
            return Pose(pivot:F4(center,dt-Self.lock),pin:F4(pivot.x+dx,pin.y,pivot.z+dz,angle),
                        mount:F4(foot,charge))
        }

        func harness(_ plan: FloorPlan) -> [P] {
            let axis = space(plan.fork.axis,0)
            let out = P(mount.x>pivot.x ? 1 : -1,0,0)
            let rear = center-axis*Float(plan.fork.reach)
            let pad = rear+out*Float(Landing.halfWidth*0.804)-axis*Float(0.424*0.09)
            let socket = foot+out*0.187-vertical*0.26
            // Lift off the terminal, follow the outside of the flight then
            // turn in from the far side of the fixed pedestal. Round each
            // bend in 3D, with no chord cutting back across the swept arm.
            let top = pad+vertical*0.113
            let rim = rear+out*1.531
            let control: [P] = [pad,top,top+out*0.224,rim-axis*0.309+vertical*0.071,
                                socket+out*0.184,socket]
            var points = [pad]
            for j in 1..<(control.count-1) {
                let p = control[j]
                let a = p+(control[j-1]-p)*0.38
                let b = p+(control[j+1]-p)*0.38
                for i in 0...8 {
                    let t = Float(i)/8, s = 1-t
                    points.append(a*(s*s)+p*(2*s*t)+b*(t*t))
                }
            }
            points.append(socket)
            return points
        }

        private init() { pivot = .zero; pin = .zero; mount = .zero; shortest = 0; longest = 0 }
        static let fixed = Switch()
    }
    var switches = [Switch.fixed]
    private var link: Float = 0

    mutating func turntable(_ gear: Switch, _ plan: FloorPlan, _ selected: Int) {
        switches.append(gear)
        let key = -Float(switches.count-1)
        let c = gear.pivot
        let m = P(c.x,c.y+0.012,c.z)
        let z = space(plan.fork.port(selected),0), x = simd_cross(vertical,z)
        let r = Float(plan.fork.reach)
        let a = x*r, b = z*r
        let base = P(gear.mount.x,gear.mount.y,gear.mount.z)
        let pin = P(gear.pin.x,gear.pin.y,gear.pin.z)

        // A fixed bearing on the shoulder of the incoming flight and a
        // second bearing on the turntable. The ram stays outside the path.
        func bearing(_ p: P, _ foot: Float) {
            let top = p+vertical*0.105, bottom = p-vertical*foot
            for i in 0..<40 {
                let u = Float(i)*Float.pi/20, v = Float(i+1)*Float.pi/20
                let l = P(cos(u),0,sin(u))*Switch.journal, h = P(cos(v),0,sin(v))*Switch.journal
                face(top+l,top+h,bottom+h,bottom+l,13)
                face(top,top+l,top+h,top+h,14)
            }
        }
        // A recessed saddle supports the bearing below the rotating drum.
        // Trim the fixed approach to the bearing circle. Even at the two
        // shoulders the sill must never enter the swept volume of the drum.
        let forward = space(plan.fork.axis,0)
        let out = P(base.x>c.x ? 1 : -1,0,0)
        let axle = gear.center
        let rim = Float(Landing.halfWidth)
        let saddle = axle-forward*(0.86*r)-vertical*0.196
        block(saddle,out*rim,vertical*0.083,forward*(0.14*r),2)
        let hub = axle-vertical*0.42
        conduit(hub,axle-vertical*0.1,r*0.79,2,sides:80)
        for i in 0..<80 {
            let u = Float(i)*Float.pi/40, v = Float(i+1)*Float.pi/40
            let l = P(cos(u),0,sin(u))*(0.79*r), h = P(cos(v),0,sin(v))*(0.79*r)
            face(hub,hub+l,hub+h,hub+h,3)
        }
        let sill = axle-forward*r-vertical*0.003
        let depth = vertical*0.11
        func edge(_ x: Float) -> P { axle+out*x-forward*sqrt(0.904*0.904*r*r-x*x)-vertical*0.003 }
        for i in 0..<24 {
            let l = rim*(Float(i)/12-1), h = rim*(Float(i+1)/12-1)
            let a = sill+out*l, b = sill+out*h, c = edge(h), d = edge(l)
            face(a,b,c,d,2)
            face(d,c,c-depth,d-depth,2)
            face(d-depth,c-depth,b-depth,a-depth,3)
            if i==0 { face(a,d,d-depth,a-depth,2) }
            if i==23 { face(c,b,b-depth,c-depth,2) }
        }
        // A crossmember under the fifth tread carries the entire fixed
        // post. Both halves of the joint turn on a common horizontal plane.
        let underside: Float = silicon ? 0.211 : (electric ? 0.39 : 0.064)
        let seat = base-vertical*(Switch.height+4*Float(FloorPlan.rise)+underside+0.071)
        block(seat-out*0.363,out*0.517,vertical*0.071,forward*0.145,2)
        bearing(base,base.y-seat.y-0.071)
        if silicon {
            let route = gear.harness(plan)
            let save = tint
            let end = route.last!
            block(route[0]+vertical*0.006,out*0.034,vertical*0.006,forward*0.034,41)
            block(end-out*0.044,out*0.044,vertical*0.058,forward*0.069,40)
            conduit(end-out*0.019,end+out*0.044,0.038,41,sides:12)
            link = key
            lead(route)
            block(base+vertical*0.116,out*0.069,vertical*0.011,forward*0.06,45)
            tint = save
        }
        link = key
        number = Float(Landing.halfWidth)/r
        face(m-a-b,m+a-b,m+a+b,m-a+b,10)
        number = 0
        conduit(m-vertical*0.112,m,r*0.898,2,sides:96)
        // A rigid spacer joins the mouth of the flight to the wheel.
        let lip = r-sqrt(r*r*0.80-rim*rim)+0.012
        block(m+z*(r-lip*0.5)-vertical*0.056,x*rim,vertical*0.053,z*(lip*0.5),2)
        bearing(pin,Switch.height-0.012)

        func tube(_ kind: Float, _ profile: [(Float,Float)]) {
            for i in 0..<32 {
                let u = Float(i)*Float.pi/16, v = Float(i+1)*Float.pi/16
                let l = P(cos(u),sin(u),0), h = P(cos(v),sin(v),0)
                for ((d,r),(e,s)) in zip(profile,profile.dropFirst()) {
                    let p = P(0,0,d), q = P(0,0,e)
                    face(l*r+p,h*r+p,h*s+q,l*s+q,kind)
                }
            }
        }
        // The piston only slides inside its gland. Distances on the
        // chrome rod are measured from the moving eye, in metres.
        let gland = gear.barrel
        tube(11,[(0.113,0.075),(0.166,0.075),(0.192,0.097),(0.241,0.097),(0.26,0.089),
                 (gland-0.138,0.089),(gland-0.117,Switch.barrelRadius),
                 (gland-0.046,Switch.barrelRadius),(gland-0.03,0.081),
                 (gland,0.081),(gland,0.047)])
        tube(15,[(gland-0.237,0.092),(gland-0.207,0.092),(gland-0.198,0.089)])
        tube(15,[(gland-0.014,0.047),(gland+0.02,0.047),(gland+0.02,0.042)])
        tube(12,[(-gear.rod,0.042),(-0.209,0.042),(-0.19,0.064),(-0.106,0.064)])
        link = 0
    }

    // Adjacent spans reuse a ring so elbows stay sealed. The shader reads
    // the length along the jacket, independent of the number of samples.
    private mutating func lead(_ points: [P]) {
        let spans = zip(points,points.dropFirst()).map { simd_distance($0,$1) }
        let length = spans.reduce(0,+)
        var distance: Float = 0
        var last = [P]()
        var side = P(0,0,1)
        for i in points.indices {
            let p = points[i]
            let t = simd_normalize(points[min(i+1,points.count-1)]-points[max(i-1,0)])
            side = simd_normalize(side-t*simd_dot(side,t))
            let up = simd_cross(t,side)
            var ring = [P]()
            for k in 0..<12 {
                let angle = Float(k)*Float.pi/6
                let radial = side*cos(angle)+up*sin(angle)
                ring.append(p+radial*Switch.cableRadius)
            }
            if i>0 {
                tint = distance/length
                distance += spans[i-1]
                number = distance/length
                for k in 0..<12 {
                    let j = (k+1)%12
                    face(last[k],last[j],ring[j],ring[k],44)
                }
            }
            last = ring
        }
    }

    // The walking surface and switch connections stay on the original edges.
    // A chamfer catches the light along the nose. Two stringers span the
    // openings between the metal treads, including on the swinging section.
    mutating func machined(_ a: P, _ b: P, _ c: P, _ d: P) {
        let rise = vertical*Float(FloorPlan.rise)
        let depth = vertical*0.064, bevel = vertical*0.011
        let l = a+simd_normalize(d-a)*0.012, r = b+simd_normalize(c-b)*0.012
        face(l,r,c,d,0)
        face(a-bevel,b-bevel,r,l,17)
        face(a-depth,b-depth,b-bevel,a-bevel,1)
        face(a-depth,a-bevel,l,l-depth,2)
        face(l-depth,l,d,d-depth,2)
        face(r-depth,r,b-bevel,b-depth,2)
        face(c-depth,c,r,r-depth,2)
        face(d,c,c-depth,d-depth,2)
        face(d-depth,c-depth,b-depth,a-depth,3)
        for u: Float in [0.115,0.885] {
            let x = (b-a)*0.039, z = (c-d)*0.039
            let low = a+(b-a)*u-depth-rise, high = d+(c-d)*u-depth
            let foot = vertical*0.118
            face(low-x,low+x,high+z,high-z,16)
            face(low-x-foot,low-x,high-z,high-z-foot,16)
            face(high+z-foot,high+z,low+x,low+x-foot,16)
            face(high-z-foot,high+z-foot,low+x-foot,low-x-foot,16)
            face(low-x-foot,low+x-foot,low+x,low-x,16)
            face(high-z,high+z,high+z-foot,high-z-foot,16)
        }
    }

    // One contour forms the back of a tread and the foot of the next
    // riser. Sample the two shoulders independently. The phases belong
    // to the flight, so rebuilding from another landing gives the same rim.
    // Eight broad crosswise cuts. The last two on either side form the
    // fractured shoulders, leaving a clear table through the middle.
    static let sections = 8
    static let bands = 4
    private func contour(_ path: StairFlight, _ i: Int, _ fixed: Bool) -> [P] {
        let edge = path.edges[i], h = path.base+Double(i)*FloorPlan.rise
        let axis = edge.across / Landing.halfWidth
        let ahead = V2(-axis.y,axis.x)
        let root = path.edges[0].center
        let key = Int((path.base/FloorPlan.rise).rounded())
        let lane = Int((root.x*71+root.y*131).rounded())
        let t = Double(i)
        func phase(_ n: Int) -> Double { hash(key,lane,9490+n)*2*Double.pi }
        func shoulder(_ n: Int) -> Double {
            let tide = 0.155*sin(t*0.67+phase(n)) + 0.084*sin(t*1.52+phase(n+1))
            return 0.81+tide+0.116*(hash(key+i,lane,9510+n)-0.5)
        }
        let left = shoulder(0), right = shoulder(2)
        // A Wulff-style 2D section. Six support planes bound a quartz
        // prism. The distances are design parameters, not measured energies.
        let tilt = 0.19*sin(phase(4)+t*0.53)
        let planes = (0..<6).map { k -> (V2,Double) in
            let a = tilt+Double(k)*Double.pi/3
            return (V2(sin(a),cos(a)),0.89+0.052*sin(phase(5+k%3)-0.56*t))
        }
        let depth = 0.11*(hash(key+i,lane,9518)-0.5)
        let previous = path.edges[max(0,i-1)], next = path.edges[min(i+1,path.count)]
        var points = [P]()
        points.reserveCapacity(Self.sections+1)
        for j in 0...Self.sections {
            let x = 2*Double(j)/Double(Self.sections)-1
            if fixed {
                points.append(local(edge.center+edge.across*x,h))
                continue
            }
            let chip = 2*hash(key+i,lane+j,9519)-1
            let q = x == 0 || abs(x)==1 ? x : x+0.031*chip
            let across = (right-left)*0.5+(right+left)*0.5*q
            let side = across/Landing.halfWidth
            let p = edge.center+axis*across
            // Limit the overhang in the actual direction of travel. The
            // inside edge of a tight spiral has much less room than the outside.
            let before = simd_dot(p-(previous.center+previous.across*side),ahead)
            let after = simd_dot(next.center+next.across*side-p,ahead)
            let room = max(0,min(0.48,min(before,after)))
            // Intersect with the front of the prism. The back is shared
            // with the next tread, so there is never a free crystal tip.
            var front = 2.0
            for (normal,distance) in planes where normal.y>0 {
                front = min(front,(distance-0.86*q*normal.x)/normal.y)
            }
            let cut = 0.73-front+depth
            let relief = room*max(-0.35,min(0.43,cut*0.78))
            let fall = -max(0,0.82-front)*0.057
            points.append(local(p+ahead*relief,h+fall))
        }
        return points
    }

    private typealias GlassTread = [[P]]

    // A vertical face, one oblique fracture, then the two planes of
    // the tread. Keep every shared edge intact across the whole flight.
    private static func sweep(_ front: [P], _ rear: [P], flare: Float) -> GlassTread {
        let n = Self.sections
        var rows = [[P]](repeating:[],count:bands+1)
        for i in rows.indices { rows[i].reserveCapacity(n+1) }
        let width = simd_normalize(rear[n]-rear[0])
        for j in 0...n {
            let a = front[j], b = rear[j]
            let corner = P(a.x,b.y,a.z)
            let run = b-corner
            let side = 2*Float(j)/Float(n)-1
            let rim = width*(side*side*side*flare)
            // Segment length and the changing shoulder pitch are intrinsic
            // to the crystal, independent of the viewer or the mesh origin.
            let split = min(1,abs(simd_dot(run,width))*3.8+abs(b.y-a.y-0.148)*9)
            let cut = 0.10+0.145*split
            let drop = 0.026+0.038*split
            rows[0].append(a)
            rows[1].append(corner-vertical*drop)
            rows[2].append(corner+run*cut)
            let heel = corner+run*0.64+rim*0.079
            rows[3].append(heel+vertical*(side*side*0.014))
            rows[4].append(b)
        }
        return rows
    }

    // Both triangles on each sloping face must point up.
    private static func openTread(_ rows: GlassTread) -> Bool {
        for row in 1..<rows.count-1 {
            let near = rows[row], far = rows[row+1]
            for j in 0..<sections {
                let diagonal = far[j+1]-near[j]
                if simd_cross(diagonal,near[j+1]-near[j]).y <= 0.000001 ||
                   simd_cross(far[j]-near[j],diagonal).y <= 0.000001 { return false }
            }
        }
        return true
    }

    private func sculpt(_ path: StairFlight, _ steps: Range<Int>) -> [GlassTread] {
        let first = steps.lowerBound, end = steps.upperBound
        var edges = (first...end).map { i in
            contour(path,i,i==first || i==end)
        }
        // Ease a crowded shoulder locally. If its shared edge has to
        // move, revisit the preceding tread so the two still meet exactly.
        var result = [GlassTread]()
        var eased = [Int](repeating:0,count:edges.count)
        while result.count < steps.count {
            let i = result.count
            var rows = Self.sweep(edges[i],edges[i+1],flare:1)
            if !Self.openTread(rows) {
                rows = Self.sweep(edges[i],edges[i+1],flare:0)
                if !Self.openTread(rows) && (eased[i]<3 || eased[i+1]<3) {
                    for k in i...i+1 where eased[k]<3 {
                        let flat = contour(path,first+k,true)
                        edges[k] = eased[k]==2 ? flat : zip(edges[k],flat).map { ($0+$1)*0.5 }
                        eased[k] += 1
                    }
                    if i>0 { result.removeLast() }
                    continue
                }
            }
            result.append(rows)
        }
        return result
    }

    // Rings run from the crown, over the outer lip, to the underside.
    // The inside of a bend follows the actual shorter edge of the flight.
    private mutating func natural(_ a: P, _ b: P, _ c: P, _ d: P, _ world: StairSetting,
                                  _ key: Int, _ index: Int, _ inverted: Bool, landing: Bool = false, vertical: P = vertical) {
        let n = TreadProfile.count
        let rock = world == .galaxy, reef = world == .water
        let shape = Int(hash(key,index,9603)*48)
        let profile = rock ? TreadProfile.stone[shape] : TreadProfile.reefs[shape]
        let kind: Float = rock ? 20 : 22
        let depth: Float = inverted ? Float(2*TurnBridge.radius) :
            (rock ? 0.46+0.12*Float(hash(key,index,9604)) : 0.256)
        let width: Float = landing ? 1 : 1.04+0.22*Float(hash(key,index,9605))
        let lean: Float = landing ? 0 : Float(hash(key,index,9606)-0.5)*0.18
        let phase = Float(hash(key,index,9607)*6.283)
        number = Float(Int(hash(key,index,9608)*8192))
        let crown = (a+b+c+d)*0.25
        let across = (b-a+c-d)*0.5
        let run = (c-b+d-a)*0.5
        let radius: [Float] = rock ? [0,0.53,0.86,1,0.96,0.68,0] :
            [0,0.57,0.915,1,0.949,0.57,0]
        let drop: [Float] = rock ? [0,0.008,0.045,0.246,0.69,0.94,1] :
            [0,0.02,-0.072,0.086,0.32,0.91,1]
        let bend = (c-b)-(d-a)
        var grid = [P](repeating:crown,count:n*7)
        for j in 0..<n {
            let q = TreadProfile.circle[j]
            let t = Float(j)*2*Float.pi/Float(n)
            let ripple = sin(t*3+phase)*0.074+cos(t*5-phase)*0.034
            let relief = (profile[j]+ripple)*(landing ? 0.43 : 1)
            let flare = 1+relief
            // Round the ends. Keep the centre wide enough to meet the
            // neighbouring step even at a valley in the growth front.
            let x = (q.x*width*flare+lean)*0.5
            let bulge: Float = landing ? 0.5*flare : 0.71+min(1,abs(q.x)*1.4)*relief*0.65
            // Bound the differential length on a bend. Beyond the walking
            // width, extending the edge lines could reverse the inner lip.
            let lateral = max(-0.42,min(0.42,x))
            let edge = across*x+(run+bend*lateral)*(q.y*bulge)
            for row in 1...5 {
                let angular = Float(hash(key+index,j,9620+row)-0.5)
                let r = radius[row]
                let lip = 0.19*relief+0.021*sin(7*t+phase)
                let dz = rock ? angular*0.099 : lip
                let cut = rock ? 0.078*angular : 0
                let offset = row==1 || row==5 ? Float(0.27) : 1
                grid[row*n+j] = crown+edge*(r+cut)+vertical*(dz*offset-depth*drop[row])
            }
            grid[6*n+j] = crown-vertical*depth
        }
        for row in 0..<6 {
            for j in 0..<n {
                let i = row*n+j, k = row*n+(j+1)%n
                // The strip index lets the vertex shader find both neighbours
                // for a smooth normal, including across the angular seam.
                face(grid[i],grid[k],grid[k+n],grid[i+n],kind,u:Float(i))
            }
        }
        glazing = false
        if reef && !inverted && !landing {
            for side in [0,n/2] where hash(key,index,9671+side)<0.185 {
                let root = grid[3*n+side]
                let out = simd_normalize(root-crown)
                let height = Float(0.26+0.52*hash(key,index,9672+side))
                antler(root-out*0.06-vertical*0.035,simd_normalize(vertical+out*0.89),
                       height,Int(number)+side,height>0.56 ? 4 : 3)
            }
        }
    }

    // Small staghorn colonies grow out and up from the sheltered plate lip.
    // Each daughter tips away from the parent and tapers at the next split.
    private mutating func antler(_ root: P, _ axis: P, _ size: Float, _ key: Int, _ order: Int) {
        let along = simd_normalize(simd_cross(axis,P(0.31,0,0.94)))
        let side = simd_cross(axis,along)
        let end = root+axis*(size*0.43)
        let radius = size*0.091
        let old = number
        number = Float(order)
        for i in 0..<6 {
            let n = TreadProfile.count
            let p = TreadProfile.circle[i*n/6], q = TreadProfile.circle[((i+1)*n/6)%n]
            let x = (along*p.x+side*p.y)*radius, y = (along*q.x+side*q.y)*radius
            face(root+x,root+y,end+y*0.72,end+x*0.72,23)
            if order==0 { face(end+x*0.72,end+y*0.72,end+axis*radius,end+axis*radius,23) }
        }
        number = old
        guard order>0 else { return }
        let t = Float(hash(key,order,9674)*6.283)
        let fork = along*cos(t)+side*sin(t)
        for i in 0..<2 {
            let bend = i==0 ? Float(-0.62) : Float(0.47)
            let direction = simd_normalize(axis+fork*bend+vertical*0.24)
            let length = size*Float(0.58+0.21*hash(key,i,9675))
            antler(end-axis*radius*0.47,direction,length,key*2+i,order-1)
        }
    }

    private mutating func castStep(_ rows: GlassTread, _ body: P, capFront: Bool, capRear: Bool) {
        let n = Self.sections
        let front = rows[0], rear = rows[rows.count-1]
        // Negative material slots identify a strip of the continuous sweep
        // in stairVertex. All strips keep the same pivot and step number.
        for row in 0..<rows.count-1 {
            let near = rows[row], far = rows[row+1]
            for j in 0..<n {
                let strip = -Float(row*n+j+1)
                glass.append(StepFace(a:F4(near[j],row<2 ? 1:0), b:F4(near[j+1],strip),
                                      c:F4(far[j+1],link), d:F4(far[j],number)))
            }
        }
        // Close the flared shoulders against the straight underside. There
        // is a full end cap only where a flight can actually separate.
        let along: [Float] = [0,0,0.17,0.64,1]
        for j in [0,n] {
            let low = P(front[j].x,rear[j].y,front[j].z)-body
            let end = rear[j]-body
            var a = low
            for row in 1..<rows.count-1 {
                let b = row == rows.count-2 ? end : low+(end-low)*along[row+1]
                face(rows[row][j],rows[row+1][j],b,a,2)
                a = b
            }
        }
        let depth = capFront ? P.zero : body
        for j in 0..<n {
            let a = P(front[j].x,rear[j].y-body.y,front[j].z)
            let b = P(front[j+1].x,rear[j+1].y-body.y,front[j+1].z)
            let d = rear[j]-body, c = rear[j+1]-body
            face(a,b,front[j+1]-depth,front[j]-depth,2)
            face(d,c,b,a,3)
            if capRear { face(rear[j],rear[j+1],c,d,2) }
        }
    }

    mutating func flight(_ path: StairFlight, rounded: Bool = false, pivot: Float = 0,
                         machine: Range<Int> = 0..<0, interior: Range<Int> = 0..<0, entry: StairSetting? = nil, control: Bool = false, car: Range<Int> = 0..<0) {
        link = pivot
        defer { link = 0; glazing = false }
        let up = vertical*Float(FloorPlan.rise)
        let body = vertical*(rounded ? Float(2*TurnBridge.radius) : 0.39)
        let end = min(path.count,machine.upperBound)
        let first = machine.lowerBound
        let shapes = electric && first<end ? sculpt(path,first..<end) : []
        let root = path.edges[0].center
        let key = Int((path.base/FloorPlan.rise+root.x*71+root.y*131).rounded())
        for i in 0..<path.count where !car.contains(i) {
            let h = path.base+Double(i+1)*FloorPlan.rise
            let a = local(path.edges[i].left,h), b = local(path.edges[i].right,h)
            let c = local(path.edges[i+1].right,h), d = local(path.edges[i+1].left,h)
            number = Float(i)
            let outside = machine.contains(i)
            glazing = electric && outside
            if glazing {
                castStep(shapes[i-first],body,capFront:i == first,capRear:i+1 == end && !rounded)
                if !rounded || i != path.count-1 { continue }
            } else if outside && silicon {
                board(a,b,c,d,path,i,key,control,rounded)
                if !rounded || i != path.count-1 { continue }
            } else if outside && !rounded {
                machined(a,b,c,d)
                continue
            } else if let world = i < interior.lowerBound ? entry : setting,
                      world != .machine && !interior.contains(i) {
                let t = Double(i)+0.5
                let normal = path.normal(t)
                let mid = (a+b+c+d)*0.25
                let shift = vertical*Float(path.lift(t))
                // Rotate a whole tread in its own frame. Crowns, undersides
                // and growth on the rim remain attached even through a roll.
                let rotation = simd_quatf(from:vertical,to:normal)
                func warp(_ p: P) -> P { mid+shift+rotation.act(p-mid) }
                natural(warp(a),warp(b),warp(c),warp(d),world,key,i,rounded,vertical:normal)
                if !rounded || i != path.count-1 { continue }
            } else {
                let floor: Float = interior.contains(i) ? 24 : 0
                face(a,b,c,d,floor)
                face(a-up,b-up,b,a,floor+1)
                face(a,d,d-body,a-body,floor+2)
                face(c,b,b-body,c-body,floor+2)
                face(d-body,c-body,b-body,a-body,floor+3)
            }
            if rounded && i == path.count-1 {
                let radius = Float(TurnBridge.radius)
                let along = simd_normalize(space(path.edges[i+1].center-path.edges[i].center,0))
                let left = d-body*0.5, right = c-body*0.5
                // Connect the tangent of the curved end to both surfaces.
                if !outside && setting != nil {
                    face((a+d)*0.5,(b+c)*0.5,c,d,0)
                    face(d-body,c-body,(b+c)*0.5-body,(a+d)*0.5-body,3)
                }
                var prior = vertical*radius
                for j in 1...24 {
                    let angle = Float.pi*Float(j)/24
                    let next = (vertical*cos(angle) + along*sin(angle))*radius
                    face(left+prior,right+prior,right+next,left+next,4)
                    face(left,left+prior,left+next,left+next,2)
                    face(right,right+next,right+prior,right+prior,2)
                    prior = next
                }
            } else {
                face(d,c,c-body,d-body,interior.contains(i) ? 26 : 2)
            }
        }
    }

    mutating func bridge(_ turn: TurnBridge, pivot: Float, machine: Range<Int>) {
        // The central square is the next landing. The two reversible arms
        // and the flight beyond it are on the fixed side of the joint.
        flight(turn.approach,pivot:pivot,machine:machine)
        flight(turn.departure,machine:machine)
        flight(turn.first,rounded:true,machine:machine)
        flight(turn.second,rounded:true,machine:machine)
        let m = local(turn.mid,turn.height), body = vertical*Float(2*TurnBridge.radius)
        let x = space(turn.across*Landing.halfWidth,0), z = space(turn.axis*Landing.halfWidth,0)
        if let setting, setting != .machine {
            // Both sides of the same landing are walkable on a crossing.
            // The route can choose either arm first. Build the surface
            // with a consistent winding regardless of that decision.
            let u = simd_cross(vertical,z)*1.42, v = z*1.42
            let key = Int((turn.mid.x*71+turn.mid.y*131).rounded())
            natural(m-u-v,m+u-v,m+u+v,m-u+v,setting,key,-1,true,landing:true)
            return
        }
        let a = m-x-z, b = m+x-z, c = m+x+z, d = m-x+z
        face(a,b,c,d,5)
        face(d-body,c-body,b-body,a-body,5)
        // The connecting stairs are thinner than the double-sided arms.
        face(a,b,b-body,a-body,2)
        face(d,c,c-body,d-body,2)
    }

    mutating func spire(_ helix: Spiral) {
        let m = local(helix.center,helix.height)
        let radius = Float(helix.pathRadius-Landing.halfWidth)
        let saved = tint
        // Dark fired brick carries the brass galleries. Keep the courses
        // fixed to the shaft while the helix rises past them.
        for i in 0..<96 {
            let a = space(helix.radial(Double(i)/96),0)
            let b = space(helix.radial(Double(i+1)/96),0)
            let u = Float(i)/96
            let x = m+a*radius, y = m+b*radius
            number = -12
            face(x-vertical*12,y-vertical*12,y+vertical*28,x+vertical*28,9,u:u)
            tint = 0
            for j in -2...5 {
                let z = vertical*(Float(j)*3.552)
                let lip = vertical*0.077
                let front = x+z+a*0.086, back = y+z+b*0.086
                face(x+z, y+z,back,front,4)
                face(front,back,back+lip,front+lip,4)
                face(front+lip,back+lip,y+z+lip,x+z+lip,4)
            }
        }
        tint = saved
    }

    mutating func tower(_ helix: Spiral, destination: StairSetting) {
        let m = local(helix.center,helix.height)
        let climb = Float(Double(Spiral.steps)*FloorPlan.rise)
        let floor: Float = -1.84, roof = climb+3.56
        let inner = helix.lift ? 0.095 : Float(Spiral.radius-Landing.halfWidth), outer = Float(Spiral.radius+Landing.halfWidth)
        let saved = tint
        tint = Float(destination.phase)
        // One continuous mural, unwrapped over the entire inner surface.
        // Keep the angular offset even where a doorway interrupts the wall.
        for i in 0..<96 {
            let u = Float(i)/96
            let a = space(helix.radial(Double(i)/96),0)
            let b = space(helix.radial(Double(i+1)/96),0)
            let x = m+a*outer, y = m+b*outer
            func panel(_ left: P, _ right: P, _ lo: Float, _ hi: Float, _ kind: Float) {
                number = lo
                face(left+vertical*lo,right+vertical*lo,right+vertical*hi,left+vertical*hi,kind,u:u)
            }
            if i>=78 {
                panel(x,y,1.95,roof,7)
            } else if i<18 {
                panel(x,y,floor,climb-0.04,7)
            } else {
                panel(x,y,floor,roof,7)
            }
            panel(m+a*inner,m+b*inner,floor,roof,8)
            face(m+vertical*roof,x+vertical*roof,y+vertical*roof,y+vertical*roof,8)
            face(m+vertical*floor,x+vertical*floor,y+vertical*floor,y+vertical*floor,8)
        }
        tint = saved
    }

    // Only whole routes between two real landings enter the draw list.
    // The window extends past the far haze in every direction.
    static func network(around anchor: Junction) -> [Junction: [Int]] {
        let lanes = (anchor.lane-6)...(anchor.lane+6)
        let rows = (anchor.row-3)...(anchor.row+3)
        let levels = (anchor.level-9)...(anchor.level+9)
        var graph: [Junction: [Int]] = [:]
        for k in levels {
            for r in rows {
                for j in lanes where (j-k-r).isMultiple(of: 2) {
                    let id = Junction(level:k,lane:j,row:r)
                    graph[id] = k == levels.upperBound ? [] : id.exits.filter {
                        let next = id.next($0)
                        return lanes.contains(next.lane) && rows.contains(next.row)
                    }
                }
            }
        }
        return graph
    }

    mutating func batch(_ start: Int, _ a: P, _ b: P, _ padding: Float, swings: Bool = false, chapter: Float = 0, other: Float = 0) {
        // A bound around the parked flight can leave the frustum during a
        // turn. Enclose the sweep about the pin for both metal and quartz.
        let centre = swings ? a : (a+b)*0.5
        let radius = simd_distance(centre,b)+padding
        let opaqueEnd = faces.count
        faces.append(contentsOf:glass)
        if start<opaqueEnd {
            batches.append(Batch(center:centre,radius:radius,range:start..<opaqueEnd,glass:0..<0,chapter:chapter,other:other))
        }
        // A whole spiral surrounds the eye. Cull short sections separately
        // so the two glass passes skip the stairs behind and above it.
        let group = 1400
        for first in stride(from:opaqueEnd,to:faces.count,by:group) {
            let span = first..<min(first+group,faces.count)
            var lo = faces[first].a, hi = lo
            var moving = false
            for f in faces[span] {
                lo = simd_min(lo,simd_min(simd_min(f.a,f.b),simd_min(f.c,f.d)))
                hi = simd_max(hi,simd_max(simd_max(f.a,f.b),simd_max(f.c,f.d)))
                if f.c.w<0 { moving = true }
            }
            let x = P(lo.x,lo.y,lo.z), y = P(hi.x,hi.y,hi.z)
            // Retain the full junction bound for a section that can swing.
            let center = moving ? centre : (x+y)*0.5
            let reach = moving ? radius : simd_distance(x,y)*0.5
            batches.append(Batch(center:center,radius:reach,range:0..<0,glass:span,chapter:chapter,other:other))
        }
        glass.removeAll(keepingCapacity:true)
    }

    init(around anchor: Junction, route: [Junction:Int]?, initial: StairSetting?, electric: Bool = false, silicon: Bool = false) {
        self.silicon = silicon
        self.electric = electric
        origin = V2(Double(anchor.lane)*14.4,Double(anchor.row)*29)
        let baseTick = FloorPlan.firstTick(anchor.level,initial) + (route?[anchor] ?? 0)
        let extra = FloorPlan.extraTicks(anchor.level,initial)
        altitude = Double(anchor.level*(FloorPlan.period-2*FloorPlan.crossing)+extra)*FloorPlan.rise
        faces.reserveCapacity(route == nil ? 360_000 : 10_000)
        let network = route.map { Dictionary(uniqueKeysWithValues: $0.keys.map { ($0,$0.exits) }) }
            ?? Self.network(around: anchor)
        for id in network.keys.sorted(by: { ($0.level,$0.key) < ($1.level,$1.key) }) {
            let plan = FloorPlan(id,journey:initial)
            setting = initial?.shifted(id.level/2)
            let center = local(plan.entry.center,plan.entry.height)
            let start = faces.count
            tint = Float(Int(hash(id.level,id.key,9122)*(route == nil ? 4 : 3)))
            let delay = (route?[id] ?? 0) - baseTick
            let split = plan.split+delay
            let selected = StairRoute.choose(id)
            let entry = initial?.shifted(FloorPlan.priorTowers(id.level))
            platform(plan.entry,entry)
            let stem = StairFlight(plan,0)
            var outside = plan.hasSwitch ? 0..<stem.count : 0..<0
            var interior = 0..<0
            if plan.hasTower {
                let spiral = Spiral(plan)
                interior = spiral.start..<(spiral.start+spiral.count)
                if plan.hasSwitch {
                    outside = interior.upperBound..<stem.count
                } else if entry == .machine {
                    outside = 0..<spiral.start
                }
            }
            let car = plan.hasTower && entry == .machine ? (interior.lowerBound+12)..<(interior.lowerBound+24) : 0..<0
            flight(stem,machine:outside,interior:interior,entry:entry,control:plan.hasSwitch,car:car)
            if plan.hasTower, let setting { tower(Spiral(plan),destination:setting) }
            if plan.hasSpire { spire(Spiral(plan)) }
            if !plan.hasSwitch { platform(plan.fork,setting) }
            let fork = local(plan.fork.center,plan.fork.height)
            if plan.hasSwitch { turntable(Switch(plan,split,fork,selected),plan,selected) }
            batch(start,center,fork,plan.hasSpire ? 14 : (plan.hasTower ? 7 : 3),
                  chapter:setting?.index ?? 0,other:entry?.index ?? 0)
            if plan.hasTower, let entry {
                let mark = faces.count
                let helix = Spiral(plan)
                landmark(helix,entry)
                let m = local(helix.center,helix.height)
                batch(mark,m,m+vertical*6,14,chapter:entry.index,other:setting?.index ?? 0)
            }
            if let initial, abs(id.level/2-anchor.level/2)<=1 {
                let first = network.keys.first { $0.level==id.level-id.level%2 } ?? id
                vault(plan,selected,corridor(FloorPlan(first,journey:initial)))
            }
            // A single swinging staircase replaces the fan of fixed
            // branches here. Never leave the far halves hanging in space.
            for side in network[id]! where !plan.hasSwitch || side == selected {
                let first = faces.count
                let end = plan.next(side).entry
                if route != nil {
                    // Permute the material variants across the fork.
                    let offset = side == Junction.through ? 0 : (side < 0 ? 1 : 2)
                    tint = Float((Int(hash(id.level,id.key,9123)*3)+offset)%3)
                    let pivot = plan.hasSwitch ? -Float(switches.count-1) : 0
                    let machine = plan.hasSwitch ? 0..<plan.branchCount : 0..<0
                    if side == Junction.through { bridge(TurnBridge(plan),pivot:pivot,machine:machine) }
                    else { flight(StairFlight(plan,side),pivot:pivot,machine:machine) }
                    if network[id.next(side)] == nil { platform(end,setting) }
                } else {
                    tint = Float(Int(hash(id.level,id.key*2+side,9123)*4))
                    flight(StairFlight(plan,side))
                }
                batch(first,fork,local(end.center,end.height),side == Junction.through ? 9 : 11,swings:plan.hasSwitch,chapter:setting?.index ?? 0)
            }
        }
    }
}

// Solid fittings share the step mesh, including the rigid transform of a
// swinging flight. The last two face channels hold a finish and a signal tap.
private extension StairMesh {
    mutating func block(_ center: P, _ x: P, _ y: P, _ z: P, _ kind: Float) {
        let corners: [P] = [center-x-z,center+x-z,center+x+z,center-x+z]
        for j in 0..<4 {
            let l = corners[j], r = corners[(j+1)%4]
            face(l-y,r-y,r+y,l+y,kind)
        }
        face(corners[0]+y,corners[1]+y,corners[2]+y,corners[3]+y,kind)
        face(corners[3]-y,corners[2]-y,corners[1]-y,corners[0]-y,kind)
    }
    mutating func conduit(_ a: P, _ b: P, _ r: Float, _ kind: Float, sides: Int = 6) {
        let dir = simd_normalize(b-a)
        let first = abs(dir.y)<0.96 ? vertical : P(1,0,0)
        let u = simd_normalize(simd_cross(dir,first))*r, v = simd_cross(dir,u)
        var left = u
        for i in 1...sides {
            let t = Float(i)*6.283185/Float(sides)
            let right = u*cos(t)+v*sin(t)
            face(a+left,a+right,b+right,b+left,kind)
            left = right
        }
    }

    // A through-hole rail follows each edge. The insulated jumpers arch
    // over the riser and terminate on the receiver, even on the tight turn.
    mutating func board(_ a: P, _ b: P, _ c: P, _ d: P, _ path: StairFlight, _ i: Int,
                        _ key: Int, _ control: Bool, _ rounded: Bool) {
        let normal = vertical
        let depth = normal*Float(rounded ? 2*TurnBridge.radius : 0.211)
        let x = simd_normalize(b-a+c-d)
        let z = simd_normalize(simd_cross(x,normal))
        let save = tint
        defer { tint = save; number = Float(i) }
        face(a,b,c,d,0)
        face(a-depth,b-depth,b,a,1)
        face(a,d,d-depth,a-depth,2)
        face(c,b,b-depth,c-depth,2)
        face(d,c,c-depth,d-depth,2)
        face(d-depth,c-depth,b-depth,a-depth,3)
        let stage = path.count-1-i
        let linkTap = control && stage<8
        for side in 0...1 {
            let u: Float = side==0 ? 0.098 : 0.902
            let l = a+(b-a)*u, r = d+(c-d)*u
            let center = (l+r)*0.5
            let run = simd_distance(l,r)
            let style = Float(hash(key,side+2*(i/4),10114))
            let large = (i+Int(style*4)+side)%3 == 0
            let length = min(large ? 0.123 : 0.087,run*0.31)
            let width: Float = large ? 0.089 : 0.063
            number = Float(linkTap ? 40+7-stage : ((i+side*16)&31))
            tint = Float(side)
            if run>0.14 {
                block(center+normal*0.041,x*width,normal*0.031,z*length,40)
                let count = large ? 6 : 4
                for pin in 0..<count {
                    let t = (Float(pin)/Float(count-1)-0.5)*1.62
                    let contact = center+normal*0.011+z*(length*t)
                    block(contact,x*(width+0.021),normal*0.011,z*0.008,41)
                }
                let saved = link
                if linkTap { link = -Float(switches.count) }
                // Both rails receive power on the same tread. The bus
                // bit index in number wraps independently of this distance.
                tint = Float(i)
                block(center+normal*0.075+z*(0.57*length),x*0.027,normal*0.004,z*0.009,43)
                link = saved
            }
            guard i+1<path.count else { continue }
            let e = path.edges[i+1], f = path.edges[i+2]
            let p = e.left+(e.right-e.left)*Double(u), q = f.left+(f.right-f.left)*Double(u)
            let start = l+(r-l)*0.91
            let finish = r+space((q-p)*0.09,FloorPlan.rise)
            let height = 0.155+Float(hash(key,i,10117+side))*0.037
            let line = x*(side==0 ? -0.011 : 0.011)
            tint = side==0 ? (style>0.45 ? 0 : 1) : (style>0.47 ? 2 : 3)
            var prior = start
            for j in 1...7 {
                let t = Float(j)/7
                let hump = (line+normal*height)*(4*t*(1-t))
                let next = start+(finish-start)*(t*t*(3-2*t))+hump
                conduit(prior,next,0.0105,42,sides:5)
                prior = next
            }
        }
    }
}

// The beacon is built on the destination helix. Its illuminated seam follows
// the actual ascent, ending at the higher doorway on the opposite side.
private extension StairMesh {
    mutating func landmark(_ helix: Spiral, _ world: StairSetting) {
        let saved = tint
        defer { tint = saved }
        tint = world.index
        let m = local(helix.center,helix.height)
        let x = space(helix.side,0), z = space(helix.axis,0)
        let height = Float(Double(Spiral.steps)*FloorPlan.rise)
        let radius = Float(Spiral.radius+Landing.halfWidth)
        let floor: Float = -1.84, roof = height+3.56
        func point(_ u: Float, _ y: Float, _ r: Float) -> P {
            m+space(helix.radial(Double(u)),0)*r+vertical*y
        }
        func shell(_ u: Float, _ y: Float) -> Float {
            let a = u*6.283
            switch world {
            case .water: return radius+0.22+0.095*cos(17*a)+0.086*cos(5*a-y*0.78)
            default: return radius+0.024
            }
        }
        for i in 0..<96 {
            let a = Float(i)/96, b = Float(i+1)/96
            let low = i>=78 ? Float(1.95) : floor
            let high = i<18 ? height-0.04 : roof
            // The openings in the outer skin use the same indices as the
            // painted inner wall. Leave the walk and both thresholds free.
            let cuts = world == .water ? 8 : 1
            for j in 0..<cuts {
                let lo = low+(high-low)*Float(j)/Float(cuts)
                let hi = low+(high-low)*Float(j+1)/Float(cuts)
                number = lo
                face(point(a,lo,shell(a,lo)),point(b,lo,shell(b,lo)),
                     point(b,hi,shell(b,hi)),point(a,hi,shell(a,hi)),50,u:a)
            }
            number = 0
            for y in [floor-0.08,roof] {
                let r: Float = world == .galaxy ? 3.65 : 3.09
                let s = point(a,y,r), t = point(b,y,r)
                face(point(a,y,radius-0.07),point(b,y,radius-0.07),t,s,51)
                face(s,t,t+vertical*0.21,s+vertical*0.21,52)
            }
            if i>=3 && i<=93 {
                let r = world == .water ? radius+0.46 : radius+0.37
                let s = point(a,a*height-0.16,r), t = point(b,b*height-0.16,r)
                face(s,t,t+vertical*0.16,s+vertical*0.16,52)
                face(s,t,point(b,b*height-0.16,radius),point(a,a*height-0.16,radius),51)
            }
        }
        if world == .galaxy {
            let hub = m+vertical*(roof+0.48)
            conduit(hub-vertical*0.6,hub+vertical*2.67,0.64,51,sides:24)
            conduit(hub+vertical*2.34,hub+vertical*4.86,0.058,51)
            block(hub+vertical*4.86,x*0.099,vertical*0.11,z*0.099,52)
            for sign: Float in [-1,1] {
                let arm = x*sign
                conduit(hub,hub+arm*9.87,0.11,51)
                let side = vertical*0.67+z*0.74
                for col in 0..<5 {
                    let a = hub+arm*(3.2+Float(col)*1.39)
                    let b = a+arm*1.314
                    for row in [-1,1] {
                        let panel = side*Float(row)
                        face(a+panel*0.11,b+panel*0.11,b+panel*2.43,a+panel*2.43,53)
                    }
                }
                for j in 0..<3 {
                    let module = m+arm*3.26+vertical*(2.48+Float(j)*0.96)
                    conduit(module-z*0.93,module+z*0.93,0.419,51,sides:14)
                }
            }
            for j in 0..<36 {
                let a = Float(j)/36, b = Float(j+1)/36
                let p = point(a,roof+1.73,4.3), q = point(b,roof+1.73,4.3)
                conduit(p,q,0.18,51)
                if j%4==0 { conduit(hub,p,0.071,52) }
            }
        } else if world == .water {
            for i in 0..<18 {
                let u = Float(i)/18
                let scale = Float(hash(i,0,9844))
                let r = 0.26+0.52*scale
                let h = 0.8+scale*4.89
                let p = point(u,roof+0.012,2.26)
                let q = p+vertical*h+space(helix.radial(Double(u)),0)*0.638
                conduit(p,q,r,55,sides:9)
                conduit(q-vertical*0.14,q+vertical*0.12,r*1.086,52,sides:11)
                for j in 1...3 {
                    number = Float(i*3+j)
                    let pos = q+vertical*(Float(j)*0.88)
                    orb(pos,P(repeating:0.09+0.13*r),54)
                }
                let base = point(u,floor,2.382)
                conduit(base,base-vertical*(1+2.68*scale),r,55,sides:7)
            }
        } else {
            // Ropes, guide rails and a sheave frame silhouette the lift.
            for i in 0..<8 {
                let p = point(Float(i)/8,0,3.08)
                if i==0 || i==1 || i==7 { continue }
                conduit(p-vertical*2.42,p+vertical*(roof+3.11),0.147,51)
                conduit(p+vertical*(roof+3),m+vertical*(roof+4.28),0.098,52)
            }
            // The car rises exactly the missing twelve risers. A second
            // carriage on the centre mast carries a faceted countdown ball.
            let platform = m+x*1.82+vertical*Float(12*FloorPlan.rise)
            block(platform-vertical*0.101,x*0.92,vertical*0.101,z*0.89,57)
            let mast = m+x*0.401
            conduit(mast-vertical*1.3,mast+vertical*7.6,0.056,51)
            orb(mast+vertical*2.752,P(repeating:0.251),58)
            let screen = m+x*0.219+vertical*3.262
            let left = simd_cross(vertical,-x)
            let center = screen+left*0.593
            block(center-x*0.04,left*0.371,vertical*0.453,x*0.04,57)
            let h = vertical*0.39, w = left*0.317, panel = center+x*0.015
            face(panel-w-h,panel+w-h,panel+w+h,panel-w+h,59)
        }
    }

    mutating func orb(_ p: P, _ r: P, _ kind: Float) {
        var row = [P](repeating:p-vertical*r.y,count:14)
        for i in 1...9 {
            let a = (Float(i)/9-0.5)*Float.pi
            var next = [P]()
            for j in 0..<14 {
                let t = Float(j)*6.283185/14
                next.append(p+P(cos(t)*cos(a),sin(a),sin(t)*cos(a))*r)
            }
            for j in 0..<14 {
                let n = (j+1)%14
                face(row[j],row[n],next[n],next[j],kind)
            }
            row = next
        }
    }
}

// Economy mesh for the deep view. Each belt is sewn to the preceding one,
// the first to a real landing. Shared endpoints survive a change of origin.
// Keep the tessellation budget independent of the number of steps travelled.
private extension StairMesh {
    // Sample the whole two-floor chapter, including the underside of each
    // bridge. Plan in the same local frame even when a seek changes anchor.
    func corridor(_ first: FloorPlan) -> [P] {
        var path = [P]()
        var plan = first
        func keep(_ flight: StairFlight, below: Bool = false) {
            for i in stride(from:0,through:flight.count,by:2) {
                let (p,h) = flight.at(Double(i))
                path.append(local(p,h+0.83))
                if below { path.append(local(p,h-1.55)) }
            }
        }
        // A standalone mesh can begin at the second fork. Stop at the
        // real threshold, whose approach always has a nonnegative length.
        for _ in 0..<(2-first.id.level%2) {
            let arm = StairRoute.choose(plan.id)
            keep(StairFlight(plan,0))
            path.append(local(plan.fork.center,plan.fork.height+0.8))
            if arm == Junction.through {
                let t = TurnBridge(plan)
                keep(t.approach)
                keep(t.first,below:true)
                keep(t.second,below:true)
                keep(t.departure)
            } else { keep(StairFlight(plan,arm)) }
            plan = plan.next(arm)
        }
        let spiral = Spiral(plan)
        precondition(plan.hasTower && spiral.start>=0)
        for i in 0...spiral.start {
            path.append(local(spiral.tread(i).center,plan.entry.height+Double(i)*FloorPlan.rise+0.8))
        }
        return path
    }

    mutating func vault(_ plan: FloorPlan, _ selected: Int, _ corridor: [P]) {
        let id = plan.id
        let key = id.key
        let root = plan.hasSwitch ? plan.entry : plan.next(selected == -1 ? 1 : -1).entry
        let anchor = local(plan.hasSwitch ? root.edge(1) : root.center,root.height)
        let m = local(plan.fork.center,plan.fork.height)
        let dest = plan.next(selected).entry
        let mid = (m+local(dest.center,dest.height))*0.5
        func h(_ i: Int, _ salt: Int) -> Float { Float(hash(id.level,key &+ i &* 271,10030+salt)) }
        let world = plan.journey!.shifted(id.level/2)
        let saved = tint
        defer { tint = saved }
        var inner = [anchor]
        // Scramble altitude independently of azimuth. Stagger the heights of
        // successive landings so both overhead and inverted views have depth.
        let spin = h(0,0)*6.283
        for belt in 0..<3 {
            let n = [7,11,15][belt], radius: Float = [16,29,43][belt]
            var nodes = [P]()
            for i in 0..<n {
                let k = belt*71+i
                let angle = spin+Float(belt)*1.513+(Float(i)+0.73*h(k,1))*6.283/Float(n)
                let horizontal = radius*(0.85+0.29*h(k,2))
                let alt = (h(k,3)-0.5)*radius*1.32+(i%2 == 0 ? 4 : -4)
                var p = mid+P(cos(angle)*horizontal,alt,sin(angle)*horizontal)
                while corridor.contains(where:{ simd_distance_squared($0,p)<49 }) {
                    p.y += alt<0 ? -5 : 5
                }
                nodes.append(p)
            }
            for i in 0..<n {
                let k = belt*71+i
                let p = nodes[i]
                let first = faces.count
                tint = h(k,12)
                number = 0
                let x = P(0.93,0,0), z = P(0,0,0.93), down = vertical*0.31
                let rim: [P] = [p-x-z,p+x-z,p+x+z,p-x+z]
                face(rim[0],rim[1],rim[2],rim[3],30)
                face(rim[3]-down,rim[2]-down,rim[1]-down,rim[0]-down,32)
                for j in 0..<4 {
                    let l = rim[j], r = rim[(j+1)%4]
                    face(l,r,r-down,l-down,31)
                }
                batch(first,p,p,2,chapter:world.index)
                let other = nodes[(i+1)%n]
                ribbon(p,other,world,corridor,h(k,4),h(k,5),h(k,6))
                // The shortest spokes leave the two sides of the junction.
                if belt>0 || i==0 || i==3 {
                    let j = Int((Float(i)/Float(n)+0.24+0.27*h(k,9))*Float(inner.count))%inner.count
                    ribbon(inner[j],p,world,corridor,h(k,7),h(k,8),h(k,10))
                }
                if belt>0 && h(k,11)<0.43 {
                    ribbon(p,nodes[(i+3)%n],world,corridor,h(k,22),h(k,23),h(k,24))
                }
            }
            inner = nodes
        }
    }

    mutating func ribbon(_ a: P, _ b: P, _ world: StairSetting, _ corridor: [P], _ u: Float, _ v: Float, _ w: Float) {
        let first = faces.count
        let chord = b-a
        let side = simd_normalize(simd_cross(vertical,chord))
        let distance = simd_length(chord)
        let spacing = 0.42+0.21*w
        let n = max(12,Int((distance+8)/spacing))
        let curl = (u-0.5)*min(16,distance)
        var arch = (v-0.51)*min(19,distance)
        let roll: Float = w<0.32 ? 6.283185 : (w<0.7 ? -3.141593 : 1.43)
        let width: Float = 0.46+0.37*v
        tint = u
        func at(_ t: Float) -> P {
            let arc = sin(Float.pi*t)
            let wave = arc*cos(Float.pi*t)
            return a+chord*t+side*(curl*wave)+vertical*(arc*arch)
        }
        // Detour a whole span, keeping a smooth tangent and both joins.
        // A spoke can leave the walking line at its own attachment only.
        let close = corridor.contains { simd_distance_squared($0,a)<25 }
        let original = arch
        var best = arch, longest: Float = 0
        for attempt in 0..<10 {
            var gap: Float = 36
            for i in stride(from:1,to:n,by:2) {
                let p = at(Float(i)/Float(n))
                if close && simd_distance_squared(p,a)<30 { continue }
                for q in corridor { gap = min(gap,simd_distance_squared(q,p)) }
            }
            if gap>longest { best = arch; longest = gap }
            if gap>25 { break }
            let detour = Float(1+attempt/2)*6.0
            arch = original+(attempt%2 == 0 ? detour : -detour)
        }
        arch = best
        var prev = a, edge = side*width
        for i in 1...n {
            let t = Float(i)/Float(n)
            let p = i == n ? b : at(t)
            let axis = simd_normalize(p-prev)
            let across = simd_normalize(simd_cross(vertical,axis))
            let angle = roll*sin(Float.pi*t)
            let right = across*cos(angle)+simd_cross(axis,across)*sin(angle)
            let up = simd_cross(axis,right)
            let wobble: Float = world == .machine ? 0 : 0.155*sin(Float(i)*4.25+u*11)
            let next = right*(width+wobble)
            let rise = up*min(0.34,max(-0.34,simd_dot(vertical,p-prev)*0.71+0.085))
            let z = up*(world == .galaxy ? 0.34 : 0.209)
            let l = prev-edge+rise, r = prev+edge+rise, f = p+next, g = p-next
            number = Float(i)
            face(l,r,f,g,30)
            face(prev-edge-z,prev+edge-z,r,l,31)
            face(g-z,f-z,r-z,l-z,32)
            face(l,g,g-z,l-z,32)
            face(f,r,r-z,f-z,32)
            prev = p
            edge = next
        }
        batch(first,a,b,abs(arch)+abs(curl)*0.5+2,chapter:world.index)
    }
}

// Store only the centre, pitch radius and phase at each atlas sample.
// The fragment shader cuts the teeth and spokes at display resolution.
private enum GearPacking {
    static let size = 1024
    static func teeth(_ r: Float) -> Float { max(9,(r*0.46).rounded()) }
    static func generate() -> (atlas:[F4],count:Int) {
        let n = size, mask = n-1
        var gap = [Float](repeating:512,count:n*n)
        var atlas = [F4](repeating:.zero,count:n*n)
        var placed = 0
        // Fill successive gaps with smaller tangent wheels. The clearance
        // map wraps across both boundaries, including the centre coordinates.
        for (pass,r) in [166,117,82,57,40,28,19,13,9,6,4].enumerated() {
            let reach = Float(r)
            for i in 0..<(32*n*n/(r*r)) {
                let x = Int(hash(i,pass,9611)*Double(n))
                let y = Int(hash(i,pass,9612)*Double(n))
                let index = y*n+x
                let radius = min(reach,gap[index])
                if radius < reach*0.66 { continue }
                let neighbour = atlas[index]
                let spin: Float = neighbour.w > 0 ? -1 : 1
                var phase = Float(hash(i,pass,9613))*2*Float.pi
                if neighbour.z > 0 && radius == gap[index] {
                    let a = atan2(neighbour.y-Float(y),neighbour.x-Float(x))
                    phase = Float.pi - teeth(radius)*a - teeth(neighbour.z)*(a+Float.pi) - (abs(neighbour.w)-1)
                }
                let offset = spin*(1 + phase.truncatingRemainder(dividingBy:2*Float.pi) + 2*Float.pi)
                let span = Int(ceil(radius+2*reach))
                for j in (y-span)...(y+span) {
                    let row = (j & mask)*n
                    let dy = (j-y)*(j-y)
                    for k in (x-span)...(x+span) {
                        let p = row+(k & mask)
                        let free = sqrt(Float((k-x)*(k-x)+dy))-radius
                        if free >= gap[p] { continue }
                        gap[p] = free
                        let cx = x+(k & mask)-k, cy = y+(j & mask)-j
                        atlas[p] = F4(Float(cx),Float(cy),radius,offset)
                    }
                }
                placed += 1
            }
        }
        return (atlas,placed)
    }
}

// Density and illumination are stationary around the tower. Only integrate
// the cloud along new eye rays at runtime, separately from the sharp gears.
private final class MachineSky {
    let gears, clouds: MTLTexture
    private let model, illuminate, integrate: MTLComputePipelineState
    private let cloudScale, transmissionScale: Int
    private var layer: MTLTexture?
    private let diffuse: MTLComputePipelineState?
    private(set) var transmitted: MTLTexture?
    private var prepared = false

    private static func volume(_ device: MTLDevice, _ format: MTLPixelFormat) -> MTLTexture {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.width = 256
        d.height = 128
        d.depth = 256
        d.pixelFormat = format
        d.storageMode = .private
        d.usage = [.shaderRead,.shaderWrite]
        return device.makeTexture(descriptor:d)!
    }

    init(_ device: MTLDevice, _ library: MTLLibrary, electric: Bool) {
        func shader(_ name: String) -> MTLComputePipelineState {
            try! device.makeComputePipelineState(function:library.makeFunction(name:name)!)
        }
        model = shader("formClouds")
        illuminate = shader("lightClouds")
        integrate = shader("drawClouds")
        diffuse = electric ? shader("stairTransmission") : nil
        // Preserve the glass contours, current and depth samples at full
        // resolution. Only the two diffuse layers need a coarser grid.
        let integrated = device.isLowPower && device.name.contains("Intel")
        cloudScale = integrated ? (electric ? 5 : 4) : 2
        transmissionScale = integrated ? 8 : 4
        let n = GearPacking.size
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba32Float,width:n,height:n,mipmapped:false)
        d.usage = .shaderRead
        let texture = device.makeTexture(descriptor:d)!
        let packing = GearPacking.generate()
        packing.atlas.withUnsafeBytes {
            texture.replace(region:MTLRegionMake2D(0,0,n,n),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:n*MemoryLayout<F4>.stride)
        }
        gears = texture
        clouds = Self.volume(device,.rgba8Unorm)
    }

    func draw(_ cb: MTLCommandBuffer, _ view: inout StairView, _ w: Int, _ h: Int) -> MTLTexture? {
        // Warm up in the first offscreen frame so surfacing from the ocean
        // never triggers a large volume allocation or the lighting bake.
        guard view.eye.w == StairSetting.machine.index || !prepared else { return nil }
        let width = (w+cloudScale-1)/cloudScale, height = (h+cloudScale-1)/cloudScale
        if layer?.width != width || layer?.height != height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:width,height:height,mipmapped:false)
            d.usage = [.shaderRead,.shaderWrite]
            d.storageMode = .private
            layer = cb.device.makeTexture(descriptor:d)
        }
        let encoder = cb.makeComputeCommandEncoder()!
        func run(_ kernel: MTLComputePipelineState, _ output: MTLTexture, _ input: MTLTexture?) {
            encoder.setComputePipelineState(kernel)
            encoder.setTexture(output,index:0)
            encoder.setTexture(input,index:1)
            encoder.dispatchThreads(MTLSize(width:output.width,height:output.height,depth:output.depth),
                                    threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1))
        }
        if !prepared {
            let density = Self.volume(cb.device,.r16Float)
            run(model,density,nil)
            run(illuminate,clouds,density)
            prepared = true
        }
        if view.eye.w == StairSetting.machine.index {
            encoder.setBytes(&view,length:MemoryLayout<StairView>.stride,index:0)
            run(integrate,layer!,clouds)
            // Diffuse the same environment seen on the other side of the
            // glass. Its fine teeth need only a low-pass representation.
            if let diffuse {
                let tw = (w+transmissionScale-1)/transmissionScale
                let th = (h+transmissionScale-1)/transmissionScale
                if transmitted?.width != tw || transmitted?.height != th {
                    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:tw,height:th,mipmapped:false)
                    d.usage = [.shaderRead,.shaderWrite]
                    d.storageMode = .private
                    transmitted = cb.device.makeTexture(descriptor:d)
                }
                encoder.setTexture(gears,index:2)
                run(diffuse,transmitted!,layer)
            }
        }
        encoder.endEncoding()
        return layer
    }
}


// Reuse the same small solid meshes in a world-space field. Animation runs
// in model space before the body is oriented along its trajectory. No spawn
// history or per-frame simulation state is needed to rewind the walk.
private final class StairHabitat {
    private enum Shape: Int, CaseIterable {
        case rock, shard, ship, wrasse, tang, eel
    }
    private struct Vertex {
        var p, tint: F4
    }
    private struct Body {
        let center, pose: F4
    }
    private struct Model {
        var vertices = [Vertex]()
        mutating func triangle(_ a: P, _ b: P, _ c: P, _ rgb: P, _ part: Float = 0) {
            let colour = F4(rgb,part)
            vertices.append(Vertex(p:F4(a,0),tint:colour))
            vertices.append(Vertex(p:F4(b,0),tint:colour))
            vertices.append(Vertex(p:F4(c,0),tint:colour))
        }
        // Rings perpendicular to the swimming axis run from tail to nose.
        mutating func spindle(_ center: P, _ scale: P, _ colour: P, _ n: Int, _ m: Int,
                              part: Float = 0, shape: Shape? = nil) {
            var last = [P]()
            for i in 0...n {
                let u = Float(i)/Float(n)
                let a = (u-0.5)*Float.pi
                var row = [P]()
                for j in 0..<m {
                    let b = Float(j)*6.283185/Float(m)
                    var x = sin(a), r = cos(a)
                    var y: Float = 0
                    switch shape {
                    case .rock,.shard:
                        let s = shape == .rock ? 1 : 2
                        let noise = Float(hash(i,i==0 || i==n ? 0 : j,10510+s))
                        let cut: Float = 0.66+0.56*noise
                        x *= cut
                        r *= cut
                        y = 0.185*x
                    case .eel:
                        x = u*2-1
                        r = min(1,u*2.1)*min(1,(1-u)*14)*(0.57+0.33*u)
                    case .wrasse,.tang:
                        r *= 0.81+0.31*x
                        y = -0.065*x
                    default: break
                    }
                    let p = center+P(x,y+cos(b)*r,sin(b)*r)*scale
                    row.append(p)
                }
                if i>0 {
                    for j in 0..<m {
                        let k = (j+1)%m
                        let side = cos((Float(j)+0.5)*6.283185/Float(m))
                        var rgb = colour
                        switch shape {
                        case .rock,.shard: rgb *= 0.61+0.43*Float(hash(i,j,10519))
                        case .wrasse,.tang:
                            let band = shape == .wrasse ? (i==2 || i==4) : i==3
                            if side < -0.45 { rgb = rgb*0.45+P(0.46,0.48,0.43) }
                            if side > 0.5 { rgb *= 0.64 }
                            if band && side > -0.6 { rgb *= 0.28 }
                        case .eel:
                            rgb *= 0.63+0.36*Float(hash(i,j,10520))
                            if side < -0.4 { rgb += P(0.22,0.16,0.07) }
                        default: break
                        }
                        if i>1 { triangle(last[j],last[k],row[k],rgb,part) }
                        if i<n { triangle(last[j],row[k],row[j],rgb,part) }
                    }
                }
                last = row
            }
        }

        mutating func build(_ shape: Shape) {
            let dark = P(0.025,0.046,0.062), ivory = P(0.89,0.855,0.69)
            let gold = P(0.987,0.565,0.107), teal = P(0.163,0.717,0.744)
            switch shape {
            case .rock,.shard:
                let size = shape == .rock ? P(1,0.83,0.68) : P(0.73,0.51,0.92)
                spindle(.zero,size,P(0.51,0.448,0.42),shape == .rock ? 6 : 4,8,shape:shape)
            case .ship:
                // A survey craft with two swept wings and hot nozzles.
                spindle(.zero,P(1,0.167,0.19),ivory,10,9)
                spindle(P(0.48,0.095,0),P(0.31,0.119,0.147),P(0.106,0.311,0.462),9,9)
                for s: Float in [-1,1] {
                    let tip = P(-0.81,0.12,s*0.82)
                    triangle(P(0.44,0,0),P(-0.64,0,0),tip,ivory)
                    triangle(P(-0.62,0,0),tip,P(-0.969,0.296,s*0.8),gold)
                    spindle(P(-0.55,-0.055,s*0.209),P(0.49,0.095,0.099),P(0.283,0.345,0.439),7,8)
                    spindle(P(-1.045,-0.055,s*0.209),P(0.118,0.059,0.061),P(0.45,0.947,1),5,7,part:3)
                    triangle(P(-0.78,0.09,s*0.058),P(-0.27,0.09,s*0.058),P(-0.9,0.414,s*0.155),ivory)
                }
                spindle(P(-0.18,0,0),P(0.058,0.177,0.202),gold,5,9)
            case .wrasse,.tang:
                let broad = shape == .tang
                let h: Float = broad ? 0.387 : 0.246
                let body = broad ? gold : teal
                spindle(P(0.072,0,0),P(0.644,h,0.112),body,7,8,shape:shape)
                let tail = broad ? P(1,0.806,0.213) : P(1,0.368,0.167)
                for s: Float in [-1,1] {
                    triangle(P(-0.42,0,0),P(-0.886,0.27*s,0),P(-0.74,0,0),tail)
                    triangle(P(-0.35,0,0),P(-0.094,1.18*h*s,0),P(0.396,0,0),body*0.82)
                    triangle(P(0.191,0,0),P(0.066,-0.089,s*0.11),P(-0.25,-0.163,s*0.236),tail)
                }
                spindle(P(0.493,0.038,0),P(0.072,0.071,0.107),ivory,4,5)
                spindle(P(0.51,0.038,0),P(0.043,0.053,0.117),dark,4,5)
            case .eel:
                spindle(.zero,P(1,0.088,0.069),P(0.352,0.446,0.257),36,9,shape:shape)
                spindle(P(0.864,0,0),P(0.153,0.092,0.084),P(0.364,0.461,0.265),8,10)
                spindle(P(0.925,0.031,0),P(0.021,0.026,0.089),gold,4,6)
                spindle(P(0.928,0.031,0),P(0.014,0.017,0.096),dark,4,6)
                spindle(P(0.959,-0.019,0),P(0.064,0.009,0.072),dark,4,6)
                for i in 0..<24 {
                    let p = Float(i)/12-1
                    triangle(P(p,0,0),P(p+0.062,0.127,0),P(p+0.149,0,0),P(0.67,0.615,0.267))
                }
            }
        }
    }

    private let meshes: [MTLBuffer]
    private let state: MTLRenderPipelineState
    init(_ device: MTLDevice, _ library: MTLLibrary, _ base: MTLRenderPipelineDescriptor) {
        base.vertexFunction = library.makeFunction(name:"stairBody")
        base.fragmentFunction = library.makeFunction(name:"stairBodyColour")
        state = try! device.makeRenderPipelineState(descriptor:base)
        meshes = Shape.allCases.map { shape in
            var model = Model()
            model.build(shape)
            return model.vertices.withUnsafeBytes {
                device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)!
            }
        }
    }

    func draw(_ encoder: MTLRenderCommandEncoder, _ view: StairView, _ visit: StairRoute.Visit) {
        func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
            let u = max(0,min(1,(x-a)/(b-a)))
            return u*u*(3-2*u)
        }
        let mode = view.eye.w
        guard mode>0 && mode<StairSetting.machine.index && view.origin.w<1 else { return }
        let eye = P(view.eye.x,view.eye.y,view.eye.z)+P(view.origin.x,view.origin.y,view.origin.z)
        let forward = P(view.forward.x,view.forward.y,view.forward.z)
        let right = P(view.across.x,view.across.y,view.across.z)
        let up = P(view.up.x,view.up.y,view.up.z)
        let time = view.forward.w
        var instances = Array(repeating:[Body](),count:meshes.count)
        func add(_ type: Shape, _ p: P, _ size: Float, _ yaw: Float, _ phase: Float, _ colour: Float) {
            let d = p-eye
            let z = simd_dot(d,forward)
            if z < -size || abs(simd_dot(d,right))>z/view.across.w+size*1.6 { return }
            if abs(simd_dot(d,up))>z/view.up.w+size*1.6 { return }
            let range = simd_length(d)
            let near = max(2.25,size*1.95)
            let fade = smooth(near,near+1.48,range)*smooth(35,25,range)
            let scale = fade*size*(1-view.origin.w)
            if scale<0.019 { return }
            let pose = F4(yaw,phase,Float(type.rawValue),colour)
            instances[type.rawValue].append(Body(center:F4(d,scale),pose:pose))
        }
        let tile = P(floor(eye.x/10),floor(eye.y/10),floor(eye.z/10))
        let count = mode==1 ? 21 : 4
        for i in 0..<729 {
            let c = tile+P(Float(i%9-4),Float(i/9%9-4),Float(i/81-4))
            let delta = c*10+P(repeating:5)-eye
            if simd_length_squared(delta)>2500 || simd_dot(forward,delta) < -15 { continue }
            let id = Int(c.x)*1753+Int(c.z)*289+Int(c.y)*13
            for j in 0..<count {
                func rng(_ k: Int) -> Float { Float(hash(id,j,10600+k)) }
                let a = rng(3), b = rng(4)
                let base = (c+P(rng(0),rng(1),rng(2)))*10
                let offset = rng(5)*6.283
                if mode==1 {
                    let phase = offset+time*(0.022+0.021*b)
                    let p = base+P(sin(phase),0.39*cos(phase),cos(phase))*1.87
                    let radius: Float = j==0 ? 0.53+1.412*a : 0.081+0.68*a*a*a
                    add(j==0 ? .rock : .shard,p,radius,phase*1.43,phase,b)
                } else {
                    // School members share angular velocity and heading.
                    // Individual beats and offsets keep the shoal loose.
                    let theta = offset+time*(0.119+0.057*b)
                    let center = base+P(3.4*sin(theta),0.86*sin(1.72*theta),3.4*cos(theta))
                    if simd_distance_squared(center,eye)>1444 { continue }
                    let unit = 0.21+0.36*b
                    let type: Shape = rng(7)<0.32 ? .tang : .wrasse
                    for g in 0..<(7+Int(a*19)) {
                        let q = P(rng(30+4*g)-0.5,rng(31+4*g)-0.5,rng(32+4*g)-0.5)
                        let phase = rng(33+4*g)*6.28
                        let spread = q*P(5.8,2.35,5.1)
                        let drift = P(sin(phase+time),cos(phase+time*0.63),cos(phase+time))*0.146
                        add(type,center+spread+drift,unit*(0.84+0.43*q.x),theta+0.28*q.z,phase,b)
                    }
                }
            }
        }
        // One longer crossing near the first fork, with a clear stretch
        // before and after it. These trajectories stay in world coordinates.
        let id = visit.plan.id
        let dt = view.circuit.w+5
        if id.level.isMultiple(of:2) && abs(dt)<24 {
            let landing = visit.plan.fork
            let axis = landing.axis
            let heading: Float = hash(id.level,id.key,10676)<0.5 ? -1 : 1
            let target = space(landing.center+axis*7.4,landing.height+3.22)
            let x = dt*heading*(mode==1 ? 0.89 : 0.51)
            let p = target+P(x,0.33*sin(dt*0.43),dt*0.038)
            let size: Float = mode==1 ? 1.54 : 1.99
            let shape: Shape = mode==1 ? .ship : .eel
            add(shape,p,size*smooth(24,15,abs(dt)),heading>0 ? 0.19 : 3.24,0.49,0.34)
        }

        encoder.setRenderPipelineState(state)
        for (index,list) in instances.enumerated() where !list.isEmpty {
            let mesh = meshes[index]
            encoder.setVertexBuffer(mesh,offset:0,index:0)
            list.withUnsafeBytes { bytes in
                for offset in stride(from:0,to:list.count,by:120) {
                    let n = min(120,list.count-offset)
                    let length = MemoryLayout<Body>.stride
                    encoder.setVertexBytes(bytes.baseAddress!+offset*length,length:n*length,index:2)
                    encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:mesh.length/MemoryLayout<Vertex>.stride,instanceCount:n)
                }
            }
        }
    }
}

final class StairWorld {
    private let habitat: StairHabitat?
    private let setting: StairSetting?
    private let machine: MachineSky?
    private let finish: String
    private let quartz: Bool
    private let route: StairRoute
    private let pipeline: MTLRenderPipelineState
    private let depthTest: MTLDepthStencilState
    private let particles, glassDepth, glassColour: MTLRenderPipelineState?
    private let particleDepth: MTLDepthStencilState?
    private let samples: Int
    private var depth, multisample, colour: MTLTexture?

    init(_ device: MTLDevice, _ library: MTLLibrary, themed: Bool) {
        let env = ProcessInfo.processInfo.environment
        setting = themed ? (env["PIXEL_STAIRS_WORLD"].flatMap(StairSetting.init(rawValue:)) ?? .galaxy) : nil
        finish = themed ? (env["PIXEL_STAIRS_MACHINE"] ?? "silicon") : "metal"
        quartz = finish == "quartz"
        route = StairRoute(journey:setting)
        machine = setting == nil ? nil : MachineSky(device,library,electric:quartz)
        samples = device.supportsTextureSampleCount(4) ? 4 : 1
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.rasterSampleCount = samples
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline.depthAttachmentPixelFormat = .depth32Float
        pipeline.vertexFunction = library.makeFunction(name: "stairVertex")
        pipeline.fragmentFunction = library.makeFunction(name: "stairFragment")
        self.pipeline = try! device.makeRenderPipelineState(descriptor: pipeline)
        habitat = setting == nil ? nil : StairHabitat(device,library,pipeline)
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        depthTest = device.makeDepthStencilState(descriptor: depth)!
        if setting != nil {
            pipeline.vertexFunction = library.makeFunction(name:"stairDrift")
            pipeline.fragmentFunction = library.makeFunction(name:"stairMote")
            let colour = pipeline.colorAttachments[0]!
            colour.isBlendingEnabled = true
            colour.sourceRGBBlendFactor = .one
            colour.destinationRGBBlendFactor = .oneMinusSourceAlpha
            colour.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            particles = try! device.makeRenderPipelineState(descriptor:pipeline)
            pipeline.vertexFunction = library.makeFunction(name:"stairVertex")
            pipeline.fragmentFunction = library.makeFunction(name:"stairGlass")
            glassColour = quartz ? try! device.makeRenderPipelineState(descriptor:pipeline) : nil
            colour.isBlendingEnabled = false
            colour.writeMask = []
            pipeline.fragmentFunction = nil
            glassDepth = try! device.makeRenderPipelineState(descriptor:pipeline)
            depth.isDepthWriteEnabled = false
            particleDepth = device.makeDepthStencilState(descriptor:depth)
        } else {
            particles = nil
            glassDepth = nil
            glassColour = nil
            particleDepth = nil
        }
    }

    // Build the next neighbourhood off the display thread while crossing
    // the current one. Only the serial builder reads or writes the spare.
    private struct Neighbourhood {
        let anchor: Junction
        let faces: MTLBuffer
        let switches: [StairMesh.Switch]
        let batches: [StairMesh.Batch]
        let origin: V2
        let altitude: Double

        init(_ id: Junction, _ device: MTLDevice, _ window: [Junction:Int]?, _ phase: StairSetting?, _ finish: String) {
            let mesh = StairMesh(around:id,route:window,initial:phase,electric:finish=="quartz",
                                 silicon:finish=="silicon")
            anchor = id
            faces = mesh.faces.withUnsafeBytes {
                device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)!
            }
            switches = mesh.switches
            batches = mesh.batches
            origin = mesh.origin
            altitude = mesh.altitude
        }
    }
    private let builder = DispatchQueue(label:"slop.stair-builder",qos:.utility)
    private var active, spare: Neighbourhood?
    private var requested: Junction?

    private func scenery(_ visit: StairRoute.Visit, _ step: Double, _ device: MTLDevice) -> Neighbourhood {
        let id = visit.plan.id, phase = setting, material = finish
        if active?.anchor != id {
            let window = setting == nil ? nil : route.window(id.level)
            active = builder.sync {
                defer { spare = nil }
                if let spare, spare.anchor == id { return spare }
                return Neighbourhood(id,device,window,phase,material)
            }
            requested = nil
        }
        let next = id.next(visit.outgoing)
        if requested != next && step >= Double(visit.split) {
            requested = next
            let window = setting == nil ? nil : route.window(next.level)
            builder.async { [weak self] in self?.spare = Neighbourhood(next,device,window,phase,material) }
        }
        return active!
    }

    func encode(_ cb: MTLCommandBuffer, _ t: Double, _ w: Int, _ h: Int, _ pal: Palette,
                into target: MTLTexture?) -> MTLTexture {
        let step = max(4,t*StairRoute.rate+10)
        let visit = route.current(step)
        let world = scenery(visit,step,cb.device)
        let scene = setting.map { visit.scene(step,$0) }
        let (eye,right,forward) = route.camera(step,world.origin,world.altitude)
        let aspect = Float(w)/Float(h), lens: Float = 1.77
        let sky = scene?.0 == .machine ? route.machineFrame(visit,world.origin,world.altitude,eye) : (F4.zero,F4.zero)
        var view = StairView(across: F4(right,lens/aspect), up: F4(simd_cross(forward,right),lens),
                             forward: F4(forward,Float(t)),
                             light: F4(pal.stars ? 1 : 0, pal.light.y < 0.9 && !pal.stars ? 1 : 0,
                                       Float(w), Float(h)), eye:F4(eye,scene?.0.index ?? 0),
                             origin:F4(space(world.origin,world.altitude),scene?.1 ?? 0),
                             skyEye:sky.0,skyAxes:sky.1,circuit:StairCircuit.sample(t))

        view.skyEye.w = Float(step-Double(visit.start))
        view.circuit.w = Float(step-Double(visit.split))
        if let start = visit.liftTime {
            let u = min(1,max(0,(step-start)/Spiral.ride))
            let f = Float(smooth(0,1,u))
            view.lift = F4(f*Float(12*FloorPlan.rise),f,Float((1-u)*10),Float(u))
        }
        if scene?.0 == .machine { view.skyAxes.w = quartz ? 1 : (finish == "silicon" ? -1 : 0) }

        func attachment(_ format: MTLPixelFormat, _ count: Int = 1) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            if count > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = count
            }
            d.usage = .renderTarget
            d.storageMode = .private
            return cb.device.makeTexture(descriptor: d)!
        }
        if depth?.width != w || depth?.height != h {
            depth = attachment(.depth32Float, samples)
            multisample = samples > 1 ? attachment(.bgra8Unorm, samples) : nil
            colour = nil
        }
        if target == nil && colour == nil { colour = attachment(.bgra8Unorm) }
        let out = target ?? colour!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = multisample ?? out
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = samples > 1 ? .multisampleResolve : .store
        if samples > 1 { pass.colorAttachments[0].resolveTexture = out }
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        let clouds = machine?.draw(cb,&view,w,h)
        let encoder = cb.makeRenderCommandEncoder(descriptor: pass)!
        if let clouds {
            encoder.setFragmentTexture(machine?.gears,index:0)
            encoder.setFragmentTexture(clouds,index:1)
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthTest)
        encoder.setVertexBuffer(world.faces, offset: 0, index: 0)
        // Keep one pose per joint, including when habitat drawing reuses
        // slot 2. Metal copies this short array into its command buffer.
        let poses = world.switches.map { $0.pose(view.skyEye.w) }
        func bindSwitches() {
            poses.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!,length:bytes.count,index:2)
            }
        }
        bindSwitches()
        encoder.setVertexBytes(&view, length: MemoryLayout<StairView>.stride, index: 1)
        encoder.setFragmentBytes(&view, length: MemoryLayout<StairView>.stride, index: 1)
        let up = simd_cross(forward,right)
        let horizontal = aspect/lens, vertical = 1/lens
        let xScale = sqrt(1+horizontal*horizontal), yScale = sqrt(1+vertical*vertical)
        let horizon: Float = scene == nil ? 57 : 74
        func draw(_ range: Range<Int>) {
            if !range.isEmpty {
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,
                                       instanceCount:range.count,baseInstance:range.lowerBound+1)
            }
        }
        var glass: [Range<Int>] = []
        for batch in world.batches {
            if batch.chapter != 0 && batch.chapter != view.eye.w && batch.other != view.eye.w { continue }
            let delta = batch.center - eye
            let z = simd_dot(forward,delta), radius = batch.radius
            if z < -radius || simd_length(delta) > horizon+radius { continue }
            if abs(simd_dot(right,delta)) > z*horizontal + xScale*radius { continue }
            if abs(simd_dot(up,delta)) > z*vertical + yScale*radius { continue }
            draw(batch.range)
            if view.skyAxes.w <= 0 { draw(batch.glass) }
            else if !batch.glass.isEmpty { glass.append(batch.glass) }
        }
        if let habitat, view.eye.w<StairSetting.machine.index {
            habitat.draw(encoder,view,visit)
            encoder.setVertexBuffer(world.faces,offset:0,index:0)
            bindSwitches()
            encoder.setRenderPipelineState(pipeline)
        }
        // The sky is at far depth. Let solid stairs and tower walls reject
        // the hidden pixels before evaluating the two layers of clockwork.
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        // Shade just the nearest boundary of the cast glass. This avoids
        // stacking alpha at every riser or reversing the order on a spiral.
        if !glass.isEmpty, let glassDepth, let finish = glassColour {
            encoder.setRenderPipelineState(glassDepth)
            for range in glass { draw(range) }
            encoder.setRenderPipelineState(finish)
            encoder.setFragmentTexture(machine?.transmitted,index:0)
            for range in glass { draw(range) }
        }
        if let particles {
            encoder.setRenderPipelineState(particles)
            encoder.setDepthStencilState(particleDepth)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,instanceCount:7*7*7*8)
        }
        encoder.endEncoding()
        return out
    }

    static func checkGeometry() {
        for i in 0..<32 {
            let a = StairCircuit.states[i], b = StairCircuit.states[(i+1)%32]
            precondition(b >> 1 == a & 0x7fffffff)
            let t = (Double(i)+0.5)/StairCircuit.hertz
            let snapshot = StairCircuit.sample(t)
            precondition(snapshot == StairCircuit.sample(t+32/StairCircuit.hertz))
            precondition(UInt32(snapshot.x) | (UInt32(snapshot.y)<<16) == a)
        }
        let anchor = Junction(level:0,lane:0,row:0)
        let expansion = StairMesh(around:anchor,route:[anchor:0],initial:.galaxy)
        let links = expansion.batches.filter {
            !$0.range.isEmpty && expansion.faces[$0.range.lowerBound].a.w==30
        }
        precondition(links.count>75 && links.allSatisfy { $0.chapter==StairSetting.galaxy.index })
        precondition(expansion.faces.filter { $0.a.w==30 }.count>1200)
        let graph = StairMesh.network(around:anchor)
        var adjacent: [Junction: Set<Junction>] = [:]
        var count = 0, decisions = Set<Int>(), intervals = Set<Int>()
        func verify(_ path: StairFlight, _ from: Landing, _ to: Landing, _ side: Int) {
            precondition(from.ports.contains(side) && to.ports.contains(Junction.reverse(side)))
            precondition(path.edges.first!.center == from.edge(side))
            precondition(path.edges.last!.center == to.edge(Junction.reverse(side)))
            precondition(abs(path.base + Double(path.count)*FloorPlan.rise-to.height) < 1e-9)
            for (a,b) in zip(path.edges,path.edges.dropFirst()) {
                let run = b.center-a.center
                precondition(simd_dot(b.left-a.left,run)>0 && simd_dot(b.right-a.right,run)>0)
                precondition(simd_length(run) < 0.94)
            }
        }
        for (id,arms) in graph {
            let plan = FloorPlan(id)
            verify(StairFlight(plan,0),plan.entry,plan.fork,0)
            for side in arms {
                let next = id.next(side)
                precondition(graph[next] != nil)
                adjacent[id,default:[]].insert(next)
                adjacent[next,default:[]].insert(id)
                verify(StairFlight(plan,side),plan.fork,FloorPlan(next).entry,side)
                count += 1
            }
        }
        var work = [anchor], reached: Set<Junction> = [anchor]
        while let node = work.popLast() {
            for other in adjacent[node]! where reached.insert(other).inserted { work.append(other) }
        }
        precondition(reached.count == graph.count, "isolated stairs")
        // The polar shader needs a closed, ordered strip, including at
        // branch landings. Inspect both shapes independently of time.
        for (chapter,material) in [(StairSetting.galaxy,Float(20)),(.water,22)] {
            let crossing = Junction(level:0,lane:bridgePhase(0,0),row:0)
            let m = StairMesh(around:crossing,route:[crossing:0],initial:chapter)
            let n = TreadProfile.count
            var steps = 0
            func point(_ v: F4) -> P { P(v.x,v.y,v.z) }
            for (i,f) in m.faces.enumerated() where f.a.w==material {
                let slot = Int(f.c.w), base = i-slot
                let next = m.faces[base+(slot/n)*n+(slot+1)%n]
                if slot==0 { steps += 1 }
                precondition(next.a.w==material && next.d.w==f.d.w)
                precondition(point(f.b)==point(next.a) && point(f.c)==point(next.d))
                if slot<5*n {
                    let lower = m.faces[i+n]
                    precondition(point(f.d)==point(lower.a) && point(f.c)==point(lower.b))
                }
                let normal = simd_cross(point(f.c)-point(f.a),point(f.b)-point(f.d))
                precondition(simd_length_squared(normal)>1e-14)
                let up = point(m.faces[base].a)-point(m.faces[base+5*n].d)
                if slot<2*n { precondition(simd_dot(normal,up)>0) }
                if slot>=4*n { precondition(simd_dot(normal,up)<0) }
            }
            precondition(steps>0)
        }
        let cycle: [StairSetting] = [.galaxy,.water,.machine]
        precondition(StairSetting.allCases == cycle)
        let classic = StairRoute(journey:nil), route = StairRoute(journey:.galaxy)
        // Sweep every available exit, including the unused detents.
        // Work in the local frame of the joint, as in stairVertex.
        var testedDrives = 0
        func checkDrive(_ plan: FloorPlan, _ side: Int) {
            typealias Drive = StairMesh.Switch
            let drive = Drive(plan,0,.zero,side)
            let axis = space(plan.fork.port(side),0)
            let reach = Float(plan.fork.reach)
            let wire = drive.harness(plan)
            // All centres lie in one horizontal plane. The height bound
            // on every cable segment holds even between sampled poses.
            let ceiling = wire.map { $0.y }.max()!+Drive.cableRadius
            precondition(Drive.height-Drive.barrelRadius-ceiling > 0.12)
            precondition(wire.last!.y+0.058 < Drive.height-Drive.barrelRadius)
            precondition(drive.pose(Drive.send-7).mount.w == -7)
            precondition(drive.pose(Drive.send).mount.w == 0)
            let ready = drive.pose(Drive.release-0.001)
            precondition(ready.mount.w<1 && ready.pin.w==drive.pin.w)
            precondition(drive.pose(Drive.release).mount.w==1)
            let locked = drive.pose(Drive.lock)
            precondition(locked.pin.w==0 && locked.pivot.w==0)
            precondition(drive.pose(Drive.lock-0.001).pivot.w<0)
            var previous = drive.shortest
            for i in 0...96 {
                let u = Float(i)/96
                let pose = drive.pose(Drive.release+(Drive.lock-Drive.release)*u)
                let p = P(pose.pin.x,pose.pin.y,pose.pin.z)
                let length = simd_distance(p,drive.foot)
                let expected = drive.shortest+(drive.longest-drive.shortest)*u*u*(3-2*u)
                precondition(abs(length-expected)<0.00001 && length>=previous-0.00001)
                previous = length
                // The rod stays captured by the gland and cannot bottom out.
                precondition(length-drive.rod>0.26 && length-drive.rod<drive.barrel-0.19)
                precondition(length-drive.barrel>0.31 && p.y==drive.foot.y)
                // Compare the whole segment against the first moving riser,
                // allowing for the larger of the cylinder and bearing radii.
                let c = cos(pose.pin.w), s = sin(pose.pin.w)
                let run = P(c*axis.x+s*axis.z,0,c*axis.z-s*axis.x)
                let limit = reach-Drive.journal
                let a = simd_dot(run,p), b = simd_dot(run,drive.foot)
                precondition(a<limit)
                if b>=limit {
                    let edge = p+(drive.foot-p)*((limit-a)/(b-a))
                    let across = simd_cross(vertical,run)
                    let x = simd_dot(across,edge), y = simd_dot(across,drive.foot)
                    precondition(x*y>0 && min(abs(x),abs(y))>Float(Landing.halfWidth)+Drive.journal)
                }
            }
            testedDrives += 1
        }
        var circuits = 0, towers = 0, spires = 0, changes = 0
        var checkedExits = Set<Int>()
        for k in 0..<2048 {
            let visit = route.visit(k), next = route.visit(k+1)
            let original = classic.visit(k)
            precondition(visit.plan.id == original.plan.id && visit.outgoing == original.outgoing)
            verify(visit.stem,visit.plan.entry,visit.plan.fork,0)
            precondition(visit.plan.id.exits.contains(visit.outgoing))
            decisions.insert(visit.outgoing)
            intervals.insert(next.split-visit.split)
            precondition(next.plan.id == visit.plan.id.next(visit.outgoing))
            precondition(next.incoming == Junction.reverse(visit.outgoing))
            for (walk,v) in [(classic,original),(route,visit)] {
                for time in [v.start,v.start+FloorPlan.crossing,v.split,v.split+FloorPlan.crossing] {
                    let a = walk.at(Double(time)-0.001), b = walk.at(Double(time)+0.001)
                    precondition(simd_distance(a.point,b.point) < 0.002 && abs(a.height-b.height)<0.001)
                }
            }
            if visit.plan.hasTower {
                let spiral = Spiral(visit.plan)
                let first = spiral.start, last = first+Spiral.steps
                precondition(simd_distance(visit.stem.edges[first].center,visit.stem.edges[last].center)<1e-8)
                let start = Double(visit.start+FloorPlan.crossing+first)
                let finish = start+Double(Spiral.steps)
                precondition(visit.scene(start,.galaxy).0 == cycle[towers % cycle.count])
                towers += 1
                precondition(visit.scene(finish,.galaxy).0 == cycle[towers % cycle.count])
                precondition(visit.scene((start+finish)/2,.galaxy).1 == 1)
            }
            if let start = visit.liftTime {
                let h = Spiral(visit.plan)
                let lower = visit.at(start), upper = visit.at(start+Spiral.ride)
                precondition(abs(Spiral.ride/StairRoute.rate-10)<1e-8)
                precondition(simd_distance(lower.point,h.tread(h.start+12).center)<1e-8)
                precondition(simd_distance(upper.point,h.tread(h.start+24).center)<1e-8)
                precondition(abs(upper.height-lower.height-12*FloorPlan.rise)<1e-8)
                precondition(abs(visit.at(start+Spiral.ride/2).height-(upper.height+lower.height)/2)<1e-8)
            }
            if visit.plan.hasSpire {
                spires += 1
                let spiral = Spiral(visit.plan)
                let time = Double(visit.start+FloorPlan.crossing+spiral.start)
                let origin = visit.plan.entry
                for lap in 0...2 {
                    let t = time+Double(lap*Spiral.lap)
                    let eye = route.camera(t,origin.center,origin.height).0
                    let local = route.machineFrame(visit,origin.center,origin.height,eye).0
                    precondition(abs(local.x-Float(spiral.pathRadius))<0.001 && abs(local.z)<0.001)
                    precondition(abs(local.y-Float(Double(lap-1)*Double(Spiral.lap)*FloorPlan.rise))<0.001)
                }
            }
            if visit.plan.hasSwitch {
                for side in visit.plan.id.exits { checkDrive(visit.plan,side) }
                let sw = StairMesh.Switch(visit.plan,visit.split,.zero,visit.outgoing)
                let angle = Double(sw.pin.w)
                if angle != 0 { changes += 1 }
                let b = visit.plan.fork.port(visit.outgoing)
                let aligned = V2(b.x*cos(angle)+b.y*sin(angle),b.y*cos(angle)-b.x*sin(angle))
                let ports = visit.plan.id.exits.map(visit.plan.fork.port)
                precondition(ports.contains { simd_distance(aligned,$0) < 0.00001 })
                if checkedExits.insert(visit.outgoing).inserted || k < 16 {
                    // Check both bends and the approach to an inverted crossing.
                    // Every tread must reach the same hub in both finishes.
                    let id = visit.plan.id
                    let mesh = StairMesh(around:id,route:[id:visit.delay],initial:.galaxy)
                    precondition(mesh.switches.count == 2) // fixed slot and this turnout
                    let flight = visit.bridge?.approach ?? visit.branch
                    let deck = mesh.faces.filter { $0.a.w == 0 && $0.c.w < 0 }
                    precondition(deck.count == flight.count)
                    for (i,step) in deck.enumerated() {
                        precondition(step.c.w == -1 && step.d.w == Float(i))
                        let edge = flight.edges[i+1], h = flight.base+Double(i+1)*FloorPlan.rise
                        precondition(step.c == F4(mesh.local(edge.right,h),-1))
                        precondition(step.d == F4(mesh.local(edge.left,h),Float(i)))
                    }
                    let circuit = StairMesh(around:id,route:[id:visit.delay],initial:.galaxy,silicon:true)
                    let panelsOnArm = circuit.faces.filter { $0.a.w==0 && $0.c.w<0 }
                    precondition(panelsOnArm.count==flight.count)
                    precondition(circuit.faces.contains { $0.a.w==40 && $0.c.w<0 })
                    precondition(circuit.faces.contains { $0.a.w==42 && $0.c.w<0 })
                    let taps = circuit.faces.filter { $0.a.w==43 && $0.d.w>=40 }
                    precondition(Set(taps.map { Int($0.d.w) }) == Set(40...47))
                    precondition(taps.allSatisfy { $0.c.w == -1 })
                    let outputs = circuit.faces.filter { $0.a.w==43 && $0.c.w == -1 && $0.d.w<40 }
                    precondition(outputs.contains { $0.b.w==0 && $0.d.w==0 })
                    precondition(outputs.contains { $0.b.w==0 && $0.d.w==16 })
                    let lead = circuit.faces.filter { $0.a.w==44 }
                    precondition(lead.first?.b.w==0 && lead.last?.d.w==1)
                    let bottom = circuit.switches[1].mount.y-StairMesh.Switch.barrelRadius
                    for f in lead {
                        precondition(f.c.w == -1 && f.b.w<f.d.w)
                        precondition(max(f.a.y,f.b.y,f.c.y,f.d.y)<bottom-0.12)
                    }
                    precondition(circuit.faces.contains { $0.a.w==45 && $0.c.w == -1 })
                    for (a,b) in zip(panelsOnArm,panelsOnArm.dropFirst()) {
                        let rise = P(0,Float(FloorPlan.rise),0)
                        precondition(simd_distance(xyz(a.c)+rise,xyz(b.b))<0.001)
                        precondition(simd_distance(xyz(a.d)+rise,xyz(b.a))<0.001)
                    }
                    let electric = StairMesh(around:id,route:[id:visit.delay],initial:.galaxy,electric:true)
                    precondition(mesh.batches.allSatisfy { $0.glass.isEmpty })
                    precondition(mesh.faces.contains { $0.a.w == 16 })
                    precondition(electric.faces.allSatisfy { $0.a.w != 16 })
                    let glass = electric.batches.flatMap { electric.faces[$0.glass] }
                    let powered = glass.filter { $0.b.w < 0 && $0.c.w < 0 }
                    let n = StairMesh.sections, panels = StairMesh.bands*StairMesh.sections
                    precondition(powered.count == deck.count*panels)
                    // Across each strip, around the lip and up to the next
                    // riser every vertex on the shared contour must agree.
                    func xyz(_ f: F4) -> P { P(f.x,f.y,f.z) }
                    // Every linked stair face is inside a sphere centred on
                    // the pivot, at the same radius through the whole turn.
                    for model in [mesh,electric] {
                        let hub = xyz(model.switches[1].pivot)
                        for group in model.batches {
                            for range in [group.range,group.glass] {
                                for f in model.faces[range] where f.c.w < 0 && f.a.w == 0 {
                                    precondition(group.center == hub)
                                    for point in [f.a,f.b,f.c,f.d] {
                                        precondition(simd_distance(xyz(point),hub) <= group.radius)
                                    }
                                }
                            }
                        }
                    }
                    precondition(glass.allSatisfy { $0.a.w <= 4 }, "unexpected protrusion on quartz")
                    for f in glass where f.b.w < -Float(n) {
                        let diagonal = xyz(f.c)-xyz(f.a)
                        precondition(simd_cross(diagonal,xyz(f.b)-xyz(f.a)).y > 0)
                        precondition(simd_cross(xyz(f.d)-xyz(f.a),diagonal).y > 0)
                    }
                    for (i,panel) in powered.enumerated() {
                        precondition(panel.b.w == -Float(i%panels+1) && panel.c.w == -1)
                        precondition(panel.d.w == Float(i/panels))
                        if i%n != 0 {
                            precondition(xyz(powered[i-1].b) == xyz(panel.a))
                            precondition(xyz(powered[i-1].c) == xyz(panel.d))
                        }
                        if i>=n {
                            precondition(xyz(powered[i-n].d) == xyz(panel.a))
                            precondition(xyz(powered[i-n].c) == xyz(panel.b))
                        }
                    }
                    // Only the ends are straight. The inside contours must
                    // deviate from the original plate without moving the join.
                    let lip = powered[panels-1]
                    precondition(simd_distance(xyz(lip.c),xyz(deck[0].c))>0.001)
                    precondition(powered.last!.c == deck.last!.c)
                    precondition(powered[powered.count-n].d == deck.last!.d)
                    // The last shared back edge meets the actual receiver,
                    // including the square before an underside crossing.
                    let landing = visit.bridge.map { $0.mid-$0.axis*Landing.halfWidth }
                        ?? next.plan.entry.edge(next.incoming)
                    let height = visit.bridge?.height ?? next.plan.entry.height
                    precondition(simd_distance(flight.edges.last!.center,landing)<1e-8)
                    precondition(abs(flight.base+Double(flight.count)*FloorPlan.rise-height)<1e-8)
                }
            }
            if let bridge = visit.bridge {
                let start = Double(bridge.approach.count+TurnBridge.corner)
                let lip = start+Double(TurnBridge.steps)
                let under = lip+Double(TurnBridge.bend)
                for i in 0...TurnBridge.steps {
                    let top = bridge.at(lip-Double(i)), bottom = bridge.at(under+Double(i))
                    precondition(simd_distance(top.point,bottom.point)<1e-8)
                    precondition(abs(top.height-bottom.height-2*TurnBridge.radius)<1e-8)
                    precondition(top.up.y==1 && bottom.up.y == -1)
                }
                precondition(abs(bridge.at((lip+under)*0.5).up.y)<0.0001)
                precondition(visit.at(Double(next.start)).up == vertical)
                circuits += 1
            }
            if k<16 {
                let origin = visit.plan.entry
                var previous = route.camera(Double(visit.start),origin.center,origin.height)
                for tick in stride(from:Double(visit.start),to:Double(next.start),by:StairRoute.rate/60) {
                    let frame = route.camera(tick,origin.center,origin.height)
                    precondition(simd_distance(frame.0,previous.0)<0.025, "eye jumped")
                    precondition(simd_dot(frame.1,previous.1)>0.999 && simd_dot(frame.2,previous.2)>0.999)
                    precondition(abs(simd_dot(frame.1,frame.2))<0.0001)
                    previous = frame
                }
            }
        }
        precondition(towers==1023 && circuits>0 && spires==towers/cycle.count && changes>=spires)
        precondition(checkedExits == decisions)
        for initial in StairSetting.allCases {
            let walk = StairRoute(journey:initial)
            for k in 0..<16 {
                let v = walk.visit(k)
                precondition(v.plan.hasSpire == (k%2==1 && v.scene(Double(v.start),initial).0 == .machine))
                precondition(v.plan.end+v.delay+(v.bridge == nil ? 0 : TurnBridge.extra)==walk.visit(k+1).start)
            }
        }
        print("\(testedDrives) switch layouts checked for signal timing, stroke and clearance at 97 poses each")
        print("\(spires) open tower climbs, \(changes) branch switches and all starting worlds checked")
        print("\(towers) spiral towers, \(circuits) double-sided crossings, three phases and continuous camera checks passed")
        precondition(decisions.count == 3 && intervals.count > 5)
        print("\(count+graph.count) connected flights, \(intervals.count) different fork intervals and 2048 continuous choices")
    }
}
