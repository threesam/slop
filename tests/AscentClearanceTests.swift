import Foundation
import simd

// Exercise the actual mesh builders without a display or a Metal command queue.
// Looking only at the rail plan misses machinery on neighbouring flights.
@main
struct AscentClearanceTests {
    typealias V = SIMD3<Float>

    static func xyz(_ r: SIMD4<Float>) -> V { V(r.x,r.y,r.z) }

    static func obstructs(_ eye: V, _ block: Ascent.Solid, _ margin: Float = 0.09) -> Bool {
        let delta = eye-xyz(block.center)
        let extent = xyz(block.surface)
        let limit = extent+margin
        if simd_length_squared(delta) > simd_length_squared(limit) { return false }
        // Each box basis vector already includes the corresponding half-size.
        let local = V(simd_dot(delta,xyz(block.x)),
                      simd_dot(delta,xyz(block.y)),
                      simd_dot(delta,xyz(block.z)))
        return simd_reduce_max(abs(local)-limit*extent) < 0
    }

    // Open ground at the foot of a climb: a line that fits, no kick where
    // the recording and the stair runner meet, and nothing in her face.
    static func openGround() {
        typealias Open = AscentOpen
        var climbs = 0, missing = 0
        for n in 0..<60 {
            let open = Open(AscentRoute(UInt64(n)*7919+3))
            for lap in 0...1 {
                climbs += 1
                guard let run = open.run(lap) else { missing += 1; continue }
                precondition((0.83...1.2).contains(run.rate),"line played at \(run.rate)")
            }
        }
        precondition(missing*20 < climbs,"\(missing) of \(climbs) climbs have no open run")

        // Walk every recorded line past everything on the land but the leaves.
        let land = Open.shared
        for (n,line) in land.lines.enumerated() {
            for tick in 0...Int(line.length*40) {
                let eye = line.at(Double(tick)/40).pose.eye
                precondition(!land.solids[land.near(eye.z)].contains { $0.center.w != 11 && obstructs(eye,$0,0.03) },
                             "line \(n) runs through something at \(Double(tick)/40)s")
            }
        }

        var frames = 0, slide: Float = 0, swing: Float = 0
        for seed: UInt64 in [21,42,17543] {
            let route = AscentRoute(seed), open = Open(route)
            for lap in 0...1 {
                guard let run = open.run(lap) else { continue }
                func pose(_ t: Double) -> Open.Pose { open.moment(AscentMotion(t,route))!.pose }
                if lap > 0 { precondition(pose(run.shown).forward.y < -0.6,"the ground changes in plain sight") }
                // Speed and turning may not jump over a join.
                let h = 1.0/480
                for join in lap > 0 ? [run.start,run.end]:[run.end] {
                    let p = (-2...1).map { pose(join+(Double($0)+0.5)*h) }
                    let step = (p[3].eye-p[2].eye)-(p[1].eye-p[0].eye)
                    let turn = (p[3].forward-p[2].forward)-(p[1].forward-p[0].forward)
                    slide = max(slide,simd_length(step)/Float(h))
                    swing = max(swing,simd_length(turn)/Float(h))
                    precondition(simd_distance(p[2].eye,p[1].eye) < 0.04 && simd_distance(p[2].forward,p[1].forward) < 0.03)
                }
                let ticks = stride(from:run.shown,to:run.end-1.5,by:1.0/8).map { $0 }
                    + stride(from:run.end-1.5,to:run.end+3,by:1.0/60).map { $0 }
                for t in ticks {
                    let scene = Ascent.Flight(t,route,firstPerson:true,open:open)
                    let view = scene.camera(1.6), eye = xyz(view.eye), near: Float = 0.055
                    let edge = scene.open!.edge-scene.open!.origin.z
                    // She brushes past trunks and through hanging branches here, so
                    // test the near plane's corners against everything but leaves.
                    let points = [eye]+[(-1,-1),(-1,1),(1,-1),(1,1)].map { (x: Float,y: Float) in
                        eye+near*(xyz(view.forward)+xyz(view.right)*(x/view.right.w)+xyz(view.up)*(y/view.up.w))
                    }
                    for block in scene.blocks where block.center.w != 11 && obstructs(eye,block) {
                        precondition(!points.contains { point in
                            // A box over the join is only drawn on its own side of it.
                            if (block.surface.w == 2 && point.z < edge) || (block.surface.w == 3 && point.z > edge) { return false }
                            let d = point-xyz(block.center), size = xyz(block.surface)*xyz(block.surface)
                            let p = V(simd_dot(d,xyz(block.x)),simd_dot(d,xyz(block.y)),simd_dot(d,xyz(block.z)))/size
                            return simd_reduce_max(abs(p)) < 1
                        },"open ground blocks the camera at seed \(seed), \(t)s")
                    }
                    frames += 1
                }
            }
        }
        precondition(slide < 0.35 && swing < 0.35,"a join kicks: \(slide) m/s, \(swing) rad/s")
        print("Ascent open runs fit \(climbs-missing) of \(climbs) climbs, join within \(slide) m/s and stay clear in \(frames) frames")
    }

    static func main() {
        openGround()
        // The knuckle arc and bone lengths must survive a full close,
        // mirroring, banking and a fingertip spread.
        for side: Float in [-1,1] {
            for tick in 0...30 {
                let t = Float(tick)/30
                let rotation = simd_quatf(angle:t*Float.pi,axis:V(0,0,1))
                let glove = AscentHand(.zero,side,rotation:rotation,curl:t,fan:1-t)
                precondition(simd_dot(simd_cross(glove.along,glove.thumb)*side,glove.palm) > 0.999)
                for i in 0..<4 {
                    let d = glove.finger(i)
                    let length = simd_distance(d.base,d.pip)+simd_distance(d.pip,d.dip)+simd_distance(d.dip,d.tip)
                    let expected: Float = [0.93,1,0.944,0.762][i]*0.084
                    precondition(abs(length-expected)<0.00001)
                    if tick == 30 { precondition(simd_dot(d.tip-d.base,glove.palm) > 0.026) }
                }
            }
        }
        print("Ascent mirrored hands and finger lengths passed")
        var samples = 0
        for seed: UInt64 in [21,73,149,0,42,.max] {
            let route = AscentRoute(seed)
            for tick in 1...1200 {
                let t = Double(tick)/4
                let scene = Ascent.Flight(t,route,firstPerson:true)
                let eye = xyz(scene.camera(1.6).eye)
                precondition(eye.x.isFinite && eye.y.isFinite && eye.z.isFinite)
                if scene.blocks.contains(where: { obstructs(eye,$0) }) {
                    FileHandle.standardError.write(Data("Blocked camera at seed \(seed), \(t)s\n".utf8))
                    exit(1)
                }
                samples += 1
            }
        }
        print("Ascent camera clearance passed at \(samples) positions")

        // In this shutdown both yards use the same stair pattern as the
        // next two halls. Probe the space above the runner for an actual roof.
        let shuttered = AscentRoute(17543)
        for id in 5...8 {
            let s = AscentSection(shuttered.seed,id)
            precondition(s.quiet && s.kind == .factory)
            let mid = AscentMotion.seconds(at:s.start+s.count/2,seed:shuttered.seed)
            let scene = Ascent.Flight(mid,shuttered,firstPerson:true)
            let roof = stride(from:Float(4),through:12,by:0.2).contains { y in
                scene.blocks.contains { obstructs(V(0,y,0),$0) }
            }
            precondition(roof == (s.zone == .interior),"wrong roof in \(s.zone)")
        }
        print("Ascent shutdown keeps both pipe yards open and both halls covered")

        // Recover the actual rendered wrists from the palm pads. Compare
        // with the bar/ledge in section coordinates, including curved runs.
        var grips = Set<AscentSection.Crossing.Move>(), stagger = 0
        for id in 0...3 {
            let s = AscentSection(shuttered.seed,id)
            for c in s.crossings where c.hanging {
                let start = AscentMotion.seconds(at:s.start+c.center-c.span,seed:shuttered.seed)
                let end = AscentMotion.seconds(at:s.start+c.landing,seed:shuttered.seed)
                var pins = [Float:V]()
                for tick in Int(start*60)...Int(end*60) {
                    for pov in [true,false] {
                        let scene = Ascent.Flight(Double(tick)/60,shuttered,firstPerson:pov)
                        guard let h = scene.motion.transfer else { continue }
                        let eye = xyz(scene.camera(1.6).eye)
                        precondition(!scene.blocks.contains { obstructs(eye,$0) },"blocked grip at \(tick)")
                        if id == 0 && h.scaling && !pov && (0.30...0.69).contains(h.t) {
                            let view = xyz(scene.camera(1.6).forward)
                            let hip = scene.motion.road.frame.world(scene.motion.pelvis)
                            precondition(abs(simd_dot(view,s.anchor(c).right)) > 0.94)
                            precondition((2.4...3.2).contains(simd_dot(hip-eye,view)))
                        }
                        let palms = scene.rounded.filter { $0.center.w == 23 && $0.surface.x == 0.042 }
                        precondition(palms.count == 2)
                        if h.lock(h.lead) == 1 && h.lock(-h.lead) < 1 { stagger += 1 }
                        for (i,side) in [Float(-1),1].enumerated() where h.lock(side) == 1 {
                            let wrist = xyz(palms[i].center)-simd_normalize(xyz(palms[i].y))*0.033
                            let local = scene.motion.road.frame.p+wrist
                            let grip = s.anchor(c)
                            let offset = grip.local(local-grip.p)
                            var pin = side
                            if h.scaling {
                                let rung = ((0.038-offset.y)/AscentTransfer.spacing).rounded()
                                precondition((0...3).contains(rung))
                                let z: Float = rung == 0 ? -0.068:-0.168
                                let target = V(side*0.22,0.038-rung*0.42,z)
                                precondition(simd_distance(offset,target) < 0.00005)
                                let cap = wrist+grip.world(V(0,-0.08,0.104))
                                let wall: Float = s.zone == .forest ? 10:6
                                precondition(scene.blocks.contains { $0.center.w == wall && obstructs(cap,$0) })
                                precondition(!scene.blocks.contains {
                                    $0.center.w == wall && obstructs(cap-grip.forward*0.28,$0)
                                })
                                pin *= 1+rung
                            } else { precondition(simd_length(offset) < 0.30) }
                            if let fixed = pins[pin] { precondition(simd_distance(local,fixed) < 0.00005) }
                            pins[pin] = local
                        }
                    }
                }
                precondition(pins.count == (c.move == .climb ? 5:2))
                grips.insert(c.move)
            }
        }
        precondition(grips == [.swing,.mantle,.climb] && stagger > 15)
        print("Ascent staggered grips, fixed palms and camera clearance passed in both views")

        for (seed,id) in [(UInt64(17543),0),(17543,1),(17543,8),(4,8),(73,2)] {
            let route = AscentRoute(seed)
            let s = AscentSection(route.seed,id)
            let turn = s.cut!
            let a = AscentMotion.seconds(at:s.start+turn.start-1,seed:route.seed)
            let b = AscentMotion.seconds(at:s.start+turn.end,seed:route.seed)
            for tick in Int(60*a)...Int(60*b) {
                for pov in [true,false] {
                    let scene = Ascent.Flight(Double(tick)/60,route,firstPerson:pov)
                    let view = scene.camera(1.6)
                    let eye = xyz(view.eye)
                    precondition(!scene.blocks.contains { obstructs(eye,$0) },"blocked cut at \(seed) \(tick)")
                    if !pov && abs(scene.motion.cutAge) < 1.5 {
                        let center = scene.motion.road.frame.world(scene.motion.pelvis)-eye
                        let depth = simd_dot(center,xyz(view.forward))
                        precondition(depth > 3 && abs(simd_dot(center,xyz(view.right))) < 0.24*depth)
                    }
                }
            }
        }
        print("Ascent kick turns clear and framed in both views at 60 Hz")

        for (seed,id) in [(UInt64(17543),0),(17543,3),(17543,4),(17543,8),(21,2)] {
            let route = AscentRoute(seed)
            let s = AscentSection(route.seed,id)
            let run = s.passage!
            let a = AscentMotion.seconds(at:s.start+run.start-2,seed:route.seed)
            let b = AscentMotion.seconds(at:s.start+run.end+4,seed:route.seed)
            for tick in Int(60*a)...Int(60*b) {
                for pov in [true,false] {
                    let scene = Ascent.Flight(Double(tick)/60,route,firstPerson:pov)
                    let eye = xyz(scene.camera(1.6).eye)
                    precondition(!scene.blocks.contains { obstructs(eye,$0) },
                                 "passage blocked at \(tick), seed \(seed), pov \(pov)")
                }
            }
        }
        print("Ascent shelf and downhill cameras clear at 60 Hz")

        for (seed,id) in [(UInt64(17543),1),(17543,7),(21,1),(73,7),(0,7),(149,1)] {
            let route = AscentRoute(seed)
            let s = AscentSection(route.seed,id)
            let run = s.sprintRun!
            let a = AscentMotion.seconds(at:s.start+run.lowerBound,seed:route.seed)
            let b = AscentMotion.seconds(at:s.start+run.upperBound,seed:route.seed)
            for tick in Int(60*a)...Int(60*b) {
                for pov in [true,false] {
                    let scene = Ascent.Flight(Double(tick)/60,route,firstPerson:pov)
                    let eye = xyz(scene.camera(1.6).eye)
                    precondition(!scene.blocks.contains { obstructs(eye,$0) },
                                 "sprint camera at \(tick), seed \(seed), pov \(pov)")
                }
            }
        }
        print("Ascent open runs clear in both views")

        // The open bore must clear the last turn, including an inverted
        // return or a downhill slide before entering the lock.
        for seed: UInt64 in [4,21,73,149,17543] {
            let route = AscentRoute(seed)
            let gate = route.seed.start(11)
            let at = AscentMotion.seconds(at:gate,seed:route.seed)
            for tick in Int(60*at)-270...Int(60*at)+120 {
                for pov in [true,false] {
                    let flight = Ascent.Flight(Double(tick)/60,route,firstPerson:pov)
                    let eye = xyz(flight.camera(1.6).eye)
                    precondition(!flight.blocks.contains { obstructs(eye,$0) },
                                 "orbital gate at \(tick) seed \(seed) pov \(pov)")
                }
            }
        }
        print("Ascent orbital threshold clear in both views")

        // Check every displayed frame of a left wall dismount and a right
        // leap. These decks are upright, with y = 0 at the runner's feet.
        var shoulders = Set<Float>(), contacts = 0
        for (seed,ticks) in [(UInt64(42),166...255),(21,555...641)] {
            let route = AscentRoute(seed)
            for tick in ticks {
                let t = Double(tick)/60
                let pov = Ascent.Flight(t,route,firstPerson:true)
                guard let roll = pov.motion.roll else { continue }
                let chase = Ascent.Flight(t,route,firstPerson:false)
                for shot in [pov,chase] {
                    let eye = xyz(shot.camera(1.6).eye)
                    precondition(!shot.blocks.contains { obstructs(eye,$0) },"blocked roll at \(seed) \(tick)")
                }
                // Exclude workers on other flights. The band and visor
                // are the two parts with these fabric tones.
                let actor = chase.rounded.filter { simd_length(xyz($0.center)) < 2 }
                let band = actor.filter { $0.center.w == 3 && ($0.z.w == 1.28 || $0.z.w == 1.18) }
                precondition(band.count == 2 && band.allSatisfy { $0.lowestRing > 0.08 })
                let hair = actor.filter { $0.center.w == 24 }
                precondition(hair.count >= 8 && hair.allSatisfy { $0.lowestRing >= 0 })
                let face = actor.filter { $0.center.w == 25 }
                precondition(!face.isEmpty && face.allSatisfy { $0.lowestRing > 0.05 })
                let arms = pov.rounded.filter { simd_length(xyz($0.center)) < 2 }
                precondition(!arms.isEmpty && arms.allSatisfy { $0.lowestRing >= 0 })
                if roll.tuck == 1 {
                    let bottom = actor.map(\.lowestRing).min()!
                    precondition((0...0.015).contains(bottom),"lost deck contact at \(seed) \(tick)")
                    contacts += 1
                    shoulders.insert(roll.side)
                }
            }
        }
        precondition(contacts > 50 && shoulders.count == 2)
        print("Ascent roll clearance and shoulder contact passed on both sides")

        // Follow the rotating iris, the airborne camera and the new forest
        // in both views. The coarse walk above can skip several whole stairs.
        for seed: UInt64 in [21,73] {
            let route = AscentRoute(seed)
            let start = AscentMotion.seconds(at:route.seed.start(12),seed:route.seed)
            let end = AscentMotion.seconds(at:route.seed.start(AscentSection.lap),seed:route.seed)+2
            for tick in Int(start*60)...Int(end*60) {
                let t = Double(tick)/60
                for pov in [true,false] {
                    let scene = Ascent.Flight(t,route,firstPerson:pov)
                    let eye = xyz(scene.camera(1.6).eye)
                    precondition(!scene.blocks.contains { obstructs(eye,$0) },
                                 "blocked flight at seed \(seed), \(t)s, first person \(pov)")
                }
            }
        }
        print("Ascent eye, skydive and forest return clear in both views at 60 Hz")
    }
}
