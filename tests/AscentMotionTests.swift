import Foundation
import simd

@main
struct AscentMotionTests {
    static func main() {
        var jumps = 0, contacts = 0, inverted = 0
        var supported = 0, airborne = 0
        var moves = Set<AscentSection.Crossing.Move>()
        var braces = 0, landings = 0
        var actions = Set<AscentSection.Obstacle>()
        var fastest: Double = 0
        var peak: Float = 0
        var rolls = 0, bracesOnDeck = 0, rollPeak: Float = 0
        var shoulders = Set<Float>()
        var rain: Float = 0, steam: Float = 0, outage: Float = 0, flash: Float = 0
        var visited = Set<AscentSection.Kind>()
        for (start, seed) in [(0.0,UInt64(21)), (0,73), (86400,0), (1_999_500,UInt64.max), (200,4), (200,149), (200,0)] {
            let route = AscentRoute(seed)
            var previous = AscentMotion(start,route)
            var lastView = previous.gaze
            var rotation: Float = 0
            // Check the inversion, spiral and switchback on the rooftops.
            let frames = start == 200 ? 1900 : 48000
            for frame in 1...frames {
                let run = AscentMotion(start + Double(frame)/144,route)
                visited.insert(run.road.current.kind)
                if run.road.frame.up.y < -0.99 { inverted += 1 }
                let advance = run.step - previous.step
                precondition(advance > 0.025 && advance < 0.051)
                fastest = max(fastest,advance*144)
                let section = run.road.current
                if let body = run.run {
                    let spine = run.runningSpine
                    precondition(abs(simd_length(spine)-0.52) < 0.0001)
                    precondition((0.07...0.14).contains(atan2(spine.z,spine.y)),
                                 "running trunk pitched away from vertical")
                    if let k = body.support {
                        let side = section.runnerFoot(k)!
                        let leg = run.leg(side)
                        let toe = leg.foot+AscentVector(0,-0.09-0.2*sin(leg.pitch),0.2*cos(leg.pitch))
                        let target = run.planted(k,side)+AscentVector(0,-0.09,0.2)
                        precondition(!run.gap(k) && !run.skippedStride(k))
                        precondition(simd_distance(toe,target) < 0.0001,
                                     "a supporting toe slid at \(run.step)")
                        if run.step <= Double(k) {
                            precondition(leg.pitch == 0, "heel rose before midstance")
                        }
                        supported += 1
                    } else if body.weight == 1, let last = previous.run,
                              last.support == nil && last.weight == 1 {
                        let dt: Float = 1.0/144
                        let a = previous.road.frame, b = run.road.frame
                        let from = a.p + a.world(previous.pelvis)
                        let to = b.p + b.world(run.pelvis)
                        let gravity = SIMD3<Float>(0,-9.81,0)
                        let prediction = from+last.velocity*dt+gravity*(0.5*dt*dt)
                        precondition(simd_distance(to,prediction) < 0.0002, "airborne drift at \(run.step)")
                        precondition(simd_distance(last.velocity+gravity*dt,body.velocity) < 0.0002)
                        airborne += 1
                    }
                }
                let weather = AscentWeather(run)
                if previous.road.current.id != section.id {
                    let district = section.zone
                    precondition(abs(previous.weight(district)-run.weight(district)) < 0.003)
                    precondition(abs(AscentWeather(previous).rain-weather.rain) < 0.002)
                    precondition(abs(previous.space-run.space) < 0.003)
                }
                rain = max(rain,weather.rain)
                steam = max(steam,abs(weather.vent.w))
                flash = max(flash,weather.flash)
                outage = max(outage,weather.outage)
                if section.quiet {
                    let k = run.base-section.start
                    if (6..<section.count-6).contains(k) { precondition(weather.rain == 0) }
                    precondition(weather.vent.w == 0 && weather.outage == 0 && weather.flash == 0)
                }
                if abs(run.relative) < 0.9 {
                    actions.insert(section.obstacle)
                    switch section.obstacle {
                    case .slide: precondition(run.gaze.eye.y < 0.7)
                    case .duck: precondition(run.gaze.eye.y < 1.1)
                    case .ledge: precondition(run.road.contact(section.start+section.hurdle).up.y == 1)
                    case .none: break
                    }
                }
                let view = run.gaze
                if let crossing = run.crossing {
                    if abs(run.distance) < 0.025 {
                        moves.insert(crossing.move)
                        precondition(run.gap(run.base))
                        if crossing.move == .corner {
                            let h = run.transfer!
                            precondition(h.lock(h.lead) > 0.94 && h.lock(-h.lead) == 0)
                            precondition(h.hips.y < h.pivot.p.y-0.59)
                        } else if crossing.move == .climb {
                            let hold = run.transfer!
                            precondition(hold.lock(hold.lead) == 1 && hold.lock(-hold.lead) < 0.05)
                            precondition(hold.hips.y < hold.pivot.p.y-0.87)
                        } else if crossing.hanging {
                            let hold = run.transfer!
                            precondition(hold.lock(-1) == 1 && hold.lock(1) == 1)
                            precondition(hold.hips.y < hold.pivot.p.y-0.75)
                        } else { precondition(run.lift > 0.4) }
                        if crossing.move == .wall {
                            let foot = run.leg(run.side < 0 ? 0 : 1).foot
                            let support = run.crossingPoint(AscentVector(run.side*1.166,0.63+crossing.extraLift,0))
                            precondition(simd_distance(foot,support) < 0.0001)
                            precondition(abs(view.right.y) > 0.32)
                            braces += 1
                        }
                    }
                    if run.impact > 0.99 {
                        precondition(view.eye.y < 1.26 && !run.gap(run.base))
                        landings += 1
                    }
                }
                if let roll = run.roll {
                    let landing = section.rollLanding!
                    precondition((section.drop?.side ?? section.sign) == roll.side && !run.gap(run.base))
                    precondition(abs(run.step-Double(section.start+landing)-Double(roll.age)) < 1e-5)
                    precondition((0.35...1.50).contains(view.eye.y) && view.eye.z > -0.10)
                    if roll.support == 1 {
                        let panel = run.road.contact(section.start+landing+2)
                        let offset = panel.local(run.road.frame.world(run.rollPalm)-panel.p)
                        precondition(simd_distance(offset,AscentVector(roll.side*0.36,0.072,-0.15)) < 0.0001)
                        bracesOnDeck += 1
                    }
                    if abs(roll.age-AscentMotion.Roll.duration/2) < 0.026 {
                        precondition(roll.tuck == 1 && view.eye.y < 0.5 && view.forward.z < -0.65)
                        precondition(simd_cross(view.forward,view.right).y < -0.9)
                        shoulders.insert(roll.side)
                    }
                    let last = previous.roll?.eyes ?? simd_quatf(angle:0,axis:AscentVector(1,0,0))
                    rotation += (roll.eyes*last.inverse).angle
                } else {
                    if let hold = run.transfer {
                        let head = view.eye-run.pelvis
                        precondition((0.35...1.15).contains(simd_length(head)))
                        for side: Float in [-1,1] where hold.lock(side) == 1 {
                            let shoulder = run.pelvis+hold.chest+hold.pivot.right*(side*0.19)
                            precondition(simd_distance(shoulder,hold.wrist(side)) < 0.66)
                        }
                    } else {
                        precondition((0.60...(1.62+run.lift)).contains(view.eye.y) && view.eye.z > 0)
                    }
                    if previous.roll != nil {
                        precondition(abs(rotation-2*Float.pi) < 0.01)
                        rotation = 0
                        rolls += 1
                    }
                }
                precondition(abs(simd_length(view.forward)-1) < 0.0001)
                precondition(abs(simd_length(view.right)-1) < 0.0001)
                precondition(abs(simd_dot(view.right,view.forward)) < 0.0001)
                let world = run.road.frame.world(view.forward)
                let before = previous.road.frame.world(lastView.forward)
                let turn = simd_distance(world,before)*144*180/Float.pi
                let turning = run.roll != nil || previous.roll != nil
                if turning { rollPeak = max(rollPeak,turn) } else { peak = max(peak,turn) }
                precondition(turn < (turning ? 590 : 190), "abrupt gaze change \(turn)")
                precondition(simd_distance(view.eye,lastView.eye) < (turning ? 0.052 : 0.038), "abrupt head movement at \(run.step)")
                // The stairs must stay framed until the tuck and be visible
                // immediately on recovery. Check the base shot throughout.
                let framed = run.roll == nil && run.dive == nil ? view : run.runningGaze
                var target = run.point(run.step+4) - framed.eye
                if let p = section.passage, p.running, p.steps.contains(run.base-section.start) {
                    precondition(run.traverse == nil, "lost running gait on a beam")
                }
                if let p = section.passage, p.shelf && !p.running {
                    let until = Double(section.start+p.start)-run.step
                    if (0...2.25).contains(until) { target = run.point(Double(section.start+p.end))-framed.eye }
                }
                let depth = simd_dot(target,framed.forward)
                let vertical = simd_cross(framed.forward,framed.right)
                let slope = simd_dot(target,vertical) / depth
                if let move = run.traverse {
                    precondition(run.roll == nil && run.transfer == nil && run.air == 0)
                    if move.glance > 0.98 {
                        precondition(view.forward.y < -0.94 && view.forward.x*move.side > 0.19)
                    } else if move.skid == 1 {
                        precondition(depth > 1.8 && abs(slope) < 0.68 && view.eye.y < 0.8)
                    }
                } else if let c = run.crossing, c.hanging && run.distance < Float(c.span) {
                    // The aim tracks a real handhold instead of the four
                    // missing treads immediately ahead of the runner.
                    if let h = run.transfer, let turn = h.corner {
                        if (7.8...10.9).contains(turn.step) {
                            let delta = simd_normalize(h.pivot.p-view.eye)
                            precondition(simd_dot(delta,view.forward) > 0.80)
                        }
                    } else if let h = run.transfer, (0.275...0.315).contains(h.t) {
                        let delta = h.pivot.p-view.eye
                        precondition(simd_dot(simd_normalize(delta),view.forward) > 0.75)
                    }
                } else {
                    precondition(depth > 1.55 && (-0.65...0.68).contains(slope), "lost next flight")
                    precondition(abs(simd_dot(target,framed.right)/depth) < 0.20+0.44*run.air, "off center \(run.step)")
                }
                if run.plant > 0.99 && run.distance < -0.73 {
                    let hand = run.palm-view.eye
                    let z = simd_dot(hand,view.forward)
                    precondition(z > 0 && abs(simd_dot(hand,vertical)) < 0.72*z, "missed palm \(run.step)")
                }
                if run.reach > 0.99 && run.relative < -1.11 {
                    let grip = run.grip(1)-view.eye
                    let relative = simd_dot(grip,vertical)/simd_dot(grip,view.forward)
                    precondition(abs(relative) < 0.68,"ledge grip out of view \(run.relative) \(relative)")
                }
                lastView = view
                if previous.lift == 0 && run.lift > 0 { jumps += 1 }
                // During the dive no boot can plant on the virtual guide.
                if run.dive != nil {
                    previous = run
                    continue
                }
                for side in 0...1 {
                    let leg = run.leg(side)
                    precondition(abs(simd_distance(leg.root,leg.knee)-0.46) < 0.0001)
                    precondition(abs(simd_distance(leg.knee,leg.foot)-0.46) < 0.0001)
                    let toe = leg.foot + AscentVector(0,-0.09-0.2*sin(leg.pitch),0.2*cos(leg.pitch))
                    let worldToe = run.road.frame.world(toe)
                    for step in (run.base-1)...(run.base+2) where !run.gap(step) {
                        let tread = run.road.contact(step)
                        let delta = tread.local(worldToe-tread.p)
                        if abs(delta.z) < 0.333 {
                            precondition(delta.y >= 0,"toe hit step \(step) at \(run.step) \(delta.y)")
                        }
                    }
                    let k = Int(run.step.rounded())
                    if let move = run.traverse {
                        if move.edge == 1 {
                            precondition(abs(leg.foot.x) < 0.1 && leg.foot.y >= 0.097)
                            if previous.traverse?.edge == 1 && leg.foot.y < 0.0981 && previous.leg(side).foot.y < 0.0981 {
                                let a = run.road.frame, b = previous.road.frame
                                let before = b.p+b.world(previous.leg(side).foot)
                                precondition(simd_distance(before,a.p+a.world(leg.foot)) < 0.0002,"slipping on shelf")
                            }
                        } else if move.skid == 1 {
                            let heel = run.road.frame.world(leg.foot)
                            let next = run.road.contact(run.base+1)
                            let k = next.local(heel-next.p).z > 0 ? run.base+1 : run.base
                            let below = run.road.contact(k)
                            let u = below.local(heel-below.p)
                            precondition(abs(u.x) < 0.45 && (0.39...0.80).contains(leg.foot.z))
                            let slope = below.local(run.road.contact(k+1).p-below.p)
                            precondition(abs(u.y-u.z*slope.y/slope.z-0.124) < 0.001)
                        }
                    } else if side == section.runnerFoot(k) && abs(run.step-Double(k)) < 0.17 && run.action(.slide) == 0 {
                        let tread = run.road.contact(k)
                        let roll = run.run?.support == k ? AscentRun.Boot.roll(leg.pitch) : .zero
                        let offset = tread.local(run.road.frame.world(leg.foot-roll)-tread.p)
                        if run.skippedStride(k) {
                            precondition(run.roll != nil && leg.foot.y > 0.10)
                        } else if run.gap(k) {
                            if let h = run.transfer {
                                precondition(h.weight > 0 && simd_distance(leg.root,leg.foot) < 0.92)
                            } else { precondition(run.lift > 0 && offset.y > 0.35) }
                        } else {
                            var planted = SIMD3<Float>(side == 0 ? -0.115 : 0.115,0.092,-0.002)
                            if let cut = section.cut, k == section.start+cut.plant {
                                planted = cut.shoe
                                precondition(simd_distance(planted-cut.normal*0.092,cut.surface) < 0.0001)
                            }
                            precondition(simd_distance(offset,planted) < 0.0001,"sliding foot")
                            contacts += 1
                        }
                    }
                }
                previous = run
            }
        }
        precondition(supported > 10000 && airborne > 5000)
        print("\(supported) planted and \(airborne) ballistic samples checked at 144 Hz")
        precondition(rain > 0.7 && steam > 0.98 && flash > 0.98 && outage > 0.98)
        precondition(actions.count == AscentSection.Obstacle.allCases.count && fastest > 5.76)
        precondition(jumps >= 20 && contacts > 30000 && inverted > 50, "\(jumps) jumps, \(contacts) plants, \(inverted) inverted")
        precondition(moves.count == AscentSection.Crossing.Move.allCases.count && braces > 10 && landings > 100)
        precondition(rolls > 15 && shoulders.count == 2 && bracesOnDeck > rolls*3)
        print("\(rolls) rolls over both shoulders, fastest rolling gaze change \(rollPeak) degrees/s")
        print("\(jumps) jumps, \(contacts) boot plants, \(braces) wall brace samples")
        print("Fastest gaze change \(peak) degrees/s")
        precondition(visited.count == AscentSection.Kind.allCases.count)
        checkLink()
        checkCorners()
        checkRunway()
        checkSprint()
        checkApproach()
        checkFlights()
        print("Ascent stride, boot contacts, knees, jumps, gravity, framing and long seeks passed")
    }

    static func checkSprint() {
        // Both halves of an open two-tread stride. Measure the rendered
        // joints at the support events, independent of the animation clock.
        let route = AscentRoute(17543)
        for k in [135,137] {
            let t = AscentMotion.seconds(at:k,seed:route.seed)
            let frames = (-100...100).map { AscentMotion(t+Double($0)/1000,route) }
            let support = frames.filter { $0.run?.support == k }
            precondition(support.count > 100 && support.count < 180)
            let strike = support.first!, push = support.last!
            let foot = strike.road.current.runnerFoot(k)!
            let sign: Float = foot == 0 ? -1:1
            func thigh(_ m: AscentMotion, _ side: Int) -> Float {
                let leg = m.leg(side)
                let d = leg.knee-leg.root
                return atan2(d.z,-d.y)*180 / .pi
            }
            precondition((24...43).contains(thigh(strike,foot)))
            precondition((0...31).contains(thigh(strike,1-foot)), "heel trailed through contact")
            precondition(thigh(push,foot) < 0 && (74...88).contains(thigh(push,1-foot)))
            precondition(strike.leg(foot).pitch == 0 && push.leg(foot).pitch > 0.48)
            precondition(push.runningArm(sign).hand.z > 0.34)
            precondition(push.runningArm(-sign).elbow.z < -0.29)
            for side: Float in [-1,1] {
                let arm = push.runningArm(side)
                precondition(abs(simd_length(arm.elbow)-0.326) < 0.0001)
                precondition(abs(simd_length(arm.hand-arm.elbow)-0.293) < 0.0001)
            }
        }
        print("Ascent heel lift, knee drive and opposite arm swing passed on both sides")
    }

    static func checkApproach() {
        var turns = Set<Float>(), feet = Set<Int>(), catches = 0
        for seed: UInt64 in [17543,21,73,149,0,42] {
            let route = AscentRoute(seed)
            func sample(_ k: Int) -> AscentMotion {
                AscentMotion(AscentMotion.seconds(at:k,seed:route.seed),route)
            }
            for id in 0...10 {
                let section = AscentSection(route.seed,id)
                if let cut = section.cut {
                    let k = section.start+cut.plant
                    let early = sample(k-2), pivot = sample(k)
                    precondition(early.exitYaw*cut.side > 0.2 && abs(early.hipYaw) < 0.001)
                    precondition(pivot.hipYaw*cut.side > 0.05 && abs(sample(k+2).exitYaw) < 0.001)
                    turns.insert(cut.side)
                }
                for c in section.crossings {
                    let k = section.start+c.center
                    if c.hanging && c.move != .corner {
                        precondition(sample(k-c.span-1).gather > 0.48)
                        precondition(sample(k-c.span+2).gather == 0)
                        catches += 1
                    }
                    guard c.move == .leap && !c.lowGravity else { continue }
                    let side = section.runnerFoot(k+c.span)!
                    let out = sample(k-1), back = sample(k+1)
                    precondition(out.leg(side).foot.z < out.leg(1-side).foot.z)
                    precondition(back.leg(side).foot.z > back.leg(1-side).foot.z)
                    feet.insert(side)
                }
            }
        }
        precondition(turns.count == 2 && feet.count == 2 && catches > 0)
        print("Ascent spots both turns, prepares for catches and cycles both landing feet")
    }

    static func checkRunway() {
        let route = AscentRoute(17543)
        for id in [1,7] {
            let section = AscentSection(route.seed,id)
            let run = section.sprintRun!
            let start = section.start+run.lowerBound
            var feet = [Int]()
            for i in start..<(start+run.count) {
                let m = AscentMotion(AscentMotion.seconds(at:i,seed:route.seed),route)
                precondition(m.gaze.forward.z > 0.85 && m.roll == nil && m.air == 0)
                if let side = section.runnerFoot(i) {
                    precondition(feet.last != side)
                    feet.append(side)
                }
            }
            precondition(feet.count*4 <= run.count*3)
        }
        print("Ascent keeps a clear, forward-facing run through the forest and hall")
    }

    static func checkLink() {
        // A cat leap followed by a bar swing. Leave the catching arm
        // loaded on exit, then wind up for the next takeoff.
        let route = AscentRoute(21)
        let s = AscentSection(route.seed,1)
        let pair = s.crossings.filter { $0.hanging }
        precondition(pair.map { $0.move } == [.mantle,.swing])
        var leads = Set<Float>()
        for seed in 0..<64 {
            for id in 0...3 {
                let crossings = AscentSection(AscentSeed(value:UInt64(seed)),id).crossings
                for (a,b) in zip(crossings,crossings.dropFirst()) where a.hanging && b.hanging {
                    leads.insert(a.side*b.side)
                }
            }
        }
        precondition(leads == [-1,1])
        let start = Double(pair[0].landing)
        let run = Double(pair[1].center-pair[1].span)-start
        precondition((6...8).contains(run))
        var last: Float = 0
        for sample in 0...120 {
            let position = start+run*Double(sample)/120
            let link = AscentLink(s,position)
            let shift = link?.lean ?? 0
            precondition(abs(shift-last) < 0.06 && abs(shift) <= 1)
            if sample == 0 || sample == 120 { precondition(shift == 0) }
            if sample == 40 { precondition(shift*pair[0].side > 0.7) }
            if sample == 80 { precondition(shift*pair[1].side > 0.7) }
            last = shift
        }
        print("Ascent weight transfer between a ledge and bar passed")
    }

    static func checkCorners() {
        let route = AscentRoute(17543)
        var directions = Set<Float>()
        for id in [0,2] {
            let s = AscentSection(route.seed,id)
            let c = s.corner!
            let origin = s.path[c.start]
            directions.insert(c.side)
            let start = AscentMotion.seconds(at:s.start+c.start,seed:route.seed)
            let end = AscentMotion.seconds(at:s.start+c.landing,seed:route.seed)
            var plants = [Float](), grips = [Int]()
            var previous: AscentVector?
            var free = 0, swing: Float = 0
            for tick in Int(start*144)...Int(end*144) {
                let m = AscentMotion(Double(tick)/144,route)
                guard let hold = m.transfer, let turn = hold.corner else { continue }
                func local(_ p: AscentVector) -> AscentVector {
                    c.orient(origin.local(m.road.frame.p+m.road.frame.world(p)-origin.p))
                }
                var pin: AscentVector?
                for i in 0...1 {
                    let side: Float = i == 0 ? -1:1
                    if turn.plant(side).weight == 1 {
                        pin = local(m.leg(i).foot)
                        precondition(abs(pin!.x-AscentCorner.wall-0.091) < 0.0001)
                        if let previous { precondition(simd_distance(pin!,previous) < 0.0001) }
                        else { plants.append(side) }
                    }
                }
                previous = pin
                let lead = hold.lock(c.side) == 1, trailing = hold.lock(-c.side) == 1
                let contact = (lead ? 1:0)+(trailing ? 2:0)
                if grips.last != contact { grips.append(contact) }
                if (5.8...7.6).contains(turn.step) {
                    precondition(pin == nil && contact == 0 && m.gap(m.base))
                    free += 1
                }
                if (AscentCorner.catchStep...AscentCorner.releaseStep-0.02).contains(turn.step) {
                    precondition(contact != 0)
                    let r = local(m.pelvis)-c.lip
                    precondition((0.45...0.62).contains(hypot(r.x,r.z)) && r.y < -0.78)
                    let angle = atan2(r.z,-r.x)
                    precondition(angle >= swing-0.0001)
                    swing = angle
                }
            }
            precondition(plants == [-c.side,c.side,-c.side])
            precondition(grips == [0,1,3,2,0] && free > 30 && swing > 1.53)
        }
        precondition(directions == [-1,1])
        print("Three wall plants, free flight, overlapping handoff and quarter-turn swing passed")
    }

    static func checkFlights() {
        for seed: UInt64 in [0,1,21,73,.max] {
            let route = AscentRoute(seed)
            precondition(AscentMotion(0,route).road.current.zone == .forest)
            for loop in [0,1,6144] {
                let first = loop*AscentSection.lap
                let orbit = AscentSection(route.seed,first+11)
                let end = route.seed.start(first+AscentSection.lap)
                func clock(_ index: Int) -> Double { AscentMotion.seconds(at:index,seed:route.seed) }
                let jump = orbit.crossings.first!
                let apex = AscentMotion(clock(orbit.start+jump.center),route)
                precondition(apex.lift > 1.40 && apex.space == 1 && AscentWeather(apex).rain == 0)
                let launch = clock(route.seed.start(first+13)), touchdown = clock(end)
                let before = AscentMotion(launch-0.001,route)
                let after = AscentMotion(launch+0.001,route)
                precondition(before.road.current.zone == .eye && before.dive == nil)
                precondition(simd_length(after.dive!.departure) < 0.02)
                precondition(abs(before.orbitalAltitude-after.orbitalAltitude) < 0.02)
                let entry = AscentMotion(launch+3,route)
                precondition(entry.gaze.forward.y < -0.95 && entry.dive!.speed > 0)
                precondition(entry.dive!.bodyPitch > 2.5 && entry.dive!.entry == 1 && entry.space == 1)
                for tick in 1...144 {
                    let view = AscentMotion(launch+Double(tick)/12,route)
                    precondition(view.gaze.forward.z > 0 && view.gaze.forward.y < 0)
                }
                let last = AscentMotion(touchdown-0.001,route)
                let land = AscentMotion(touchdown+0.001,route)
                precondition(simd_length(last.dive!.arrival) < 0.02)
                precondition(land.dive == nil && land.road.current.zone == .forest && land.roll != nil)
                precondition(simd_distance(land.gaze.forward,last.gaze.forward) < 0.003)
                precondition(AscentMotion(touchdown+2,route).roll == nil)
                let mid = (launch+touchdown)/2
                let replay = AscentMotion(mid,AscentRoute(seed))
                let warm = AscentMotion(mid,route)
                precondition(warm.dive!.altitude == replay.dive!.altitude && warm.gaze.forward == replay.gaze.forward)
                precondition(warm.dive!.speed == 52 && warm.dive!.heat > 0.8)
                var prior = after.dive!
                for tick in 1..<Int((touchdown-launch)*30) {
                    let t = launch+Double(tick)/30
                    let dive = AscentDive(after.road.current,route.seed,t)!
                    precondition(dive.altitude > 0 && abs(dive.speed-prior.speed) < 0.33)
                    if prior.speed > 0 { precondition(dive.altitude < prior.altitude) }
                    prior = dive
                }
            }
        }
        print("Ascent launch, freefall, roll, return and long-seek checks passed")
    }
}
