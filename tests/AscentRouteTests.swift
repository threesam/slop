import Foundation
import simd

@main
struct AscentRouteTests {
    static func checkProfiles() {
        let y = AscentVector(0,1,0), z = AscentVector(0,0,1)
        let stairs = (0...36).map { i in
            AscentPose(p:AscentVector(0,Float(i)*0.2,Float(i)*0.755),forward:z,up:y)
        }
        for shelf in [true,false] {
            let passage = AscentPassage(start:4,end:30,shelf:shelf,side:1,grade:0.42,speed:shelf ? 0.1:0.58)
            var path = stairs
            passage.shape(&path)
            let stride = passage.steps.map { path[$0+1].p-path[$0].p }
            precondition(stride.allSatisfy { $0.z > 0 && $0.y <= 0 })
            precondition(path[4].p == stairs[4].p)
            precondition(simd_distance(path[36].p-path[30].p,stairs[36].p-stairs[30].p) < 0.0001)
            if shelf {
                precondition(path[30].p.y == path[4].p.y)
                precondition(stride[12].z < 0.01 && stride[6].z < stride[1].z)
            } else {
                precondition(path[30].p.y < path[4].p.y-6)
                precondition(stride[16].z > stride[2].z && stride[24].z < stride[16].z)
            }
        }
    }

    static func checkStreets() {
        var layouts = Set<[Int]>()
        var density = Set<Int>()
        for value in 0..<24 {
            let seed = AscentSeed(value:UInt64(value))
            for lap in [0,1,100] {
                let base = AscentSection.lap*lap
                let street = AscentStreet(seed,base)
                for edge in [street.homes,street.shops,street.city,street.works,street.orbit] {
                    precondition(abs(edge.blend(edge.step,-1)-edge.blend(edge.step,1)) > 0.5)
                    for side: Float in [-1,0,1] {
                        var last: Float = 0
                        for k in -52...52 {
                            let next = edge.blend(edge.step+k,side)
                            precondition(next >= last && next-last < 0.04)
                            last = next
                        }
                        precondition(last == 1)
                    }
                }
                // Exclude absolute addresses and all cosmetic draws. Even
                // the coarse footprint must change on a new climb.
                var layout = [Int]()
                for id in (base+1)...(base+3) {
                    let s = AscentSection(seed,id)
                    precondition(s.street == AscentSection(seed,id).street)
                    precondition(s.street.homes == street.homes && s.street.city == street.city)
                    for side: Float in [-1,1] {
                        let lots = s.street.lots.filter { $0.side == side }
                        density.insert(lots.count)
                        precondition(lots.count >= 3)
                        layout.append(lots.count)
                        var previous: AscentVector?
                        for lot in lots {
                            let p = s.path[lot.step].p
                            if let previous { precondition(simd_length(p-previous) > 8) }
                            previous = p
                            layout.append(lot.step)
                        }
                    }
                }
                precondition(layouts.insert(layout).inserted)
            }
        }
        precondition(density.count >= 4)
        print("Ascent replay and gradual street transitions passed across \(layouts.count) layouts")
    }

    static func main() {
        checkProfiles()
        checkStreets()
        let y = AscentVector(0,1,0), z = AscentVector(0,0,1)
        // A neighbouring district cannot place a building on this flight.
        let road = AscentRoute(21).window(15)
        let lot = road.contact(15).p + AscentVector(-2.85,44,2.98)
        precondition(!road.clearLot(lot,width:7.84,depth:7.8,owner:1))
        precondition(road.clearLot(lot+AscentVector(250,0,0),width:7.84,depth:7.8,owner:1))
        let zones: [AscentSection.Zone] = [.forest,.forest,.suburb,.mall,.outskirts,
            .industrial,.industrial,.interior,.interior,.rooftops,.rooftops,
            .orbit,.eye,.descent,.descent]
        precondition(zones.count == AscentSection.lap)
        var sightings = Set<AscentSection.Kind>()
        var kinds = Set<AscentSection.Kind>()
        var lengths = Set<Int>(), branches = Set<Int>()
        var moves = Set<AscentSection.Crossing.Move>()
        var drops = 0, shoulders = Set<Float>(), approaches = Set<AscentSection.Crossing.Move>()
        var longRuns = 0, movesChecked = 0
        var turns = Set<Float>(), corners = 0
        var kicks = Set<Int>()
        var slides = 0, shelves = 0
        for seed in [UInt64(0),21,73,149,42,UInt64.max,1<<43] {
            let route = AscentRoute(seed)
            var lastEvent = -100
            var repeated = 0
            var lastMove: AscentSection.Crossing.Move?
            for id in -6...160 {
                let s = AscentSection(route.seed,id)
                let slot = AscentSection.slot(id)
                precondition(s.zone == zones[slot])
                if slot <= 3 { precondition(s.kind == .trail && !s.quiet) }
                if s.zone == .interior { precondition(s.kind == .factory) }
                if s.zone == .descent {
                    precondition(s.crossings.isEmpty && s.obstacle == .none)
                    precondition(s.path.allSatisfy { $0.forward == z && $0.p.y == 0 })
                }
                if s.zone == .orbit || s.zone == .eye {
                    precondition(s.crossings.count == (s.zone == .eye ? 2:4))
                    precondition(s.crossings.allSatisfy { $0.lowGravity && $0.span == 5 })
                    if s.zone == .eye {
                        precondition(s.crossings.last!.landing < s.count-30)
                        for k in (s.count-18)...s.count {
                            precondition(s.path[k].p.y == s.displacement.y && !s.gap(k))
                        }
                    }
                }
                if s.reentry {
                    precondition(s.rollLanding == 0 && s.crossings.first!.center > 14)
                    precondition(s.path.prefix(AscentSection.runout+1).allSatisfy { $0.p.y == 0 })
                }
                kinds.insert(s.kind)
                if s.encounter {
                    precondition(!s.quiet && id-lastEvent >= 3)
                    sightings.insert(s.kind)
                    lastEvent = id
                }
                lengths.insert(s.count)
                precondition(s.path.count == s.count+1 && s.count >= 80)
                var clearUntil = 0
                if let cut = s.cut {
                    let lane = cut.start...cut.end
                    precondition(lane.allSatisfy { !s.gap($0) })
                    precondition(lane.allSatisfy { s.passage?.steps.contains($0) != true && s.sprintRun?.contains($0) != true })
                    precondition(((s.start+cut.plant)&1 == 0) == (cut.side > 0))
                    let entry = s.path[cut.start], exit = s.path[cut.plant+2]
                    let d = entry.local(exit.forward)
                    precondition(abs(atan2(d.x,d.z)-cut.angle) < 0.15)
                    let after = s.path[cut.plant+2].p-s.path[cut.plant+1].p
                    let tangent = simd_normalize(AscentVector(after.x,0,after.z))
                    precondition(simd_dot(tangent,exit.forward) > 0.99)
                    kicks.insert(Int(cut.angle*180/Float.pi))
                }
                if let p = s.passage {
                    if p.shelf {
                        shelves += 1
                        precondition(p.running)
                        let span = simd_distance(s.path[p.start].p,s.path[p.end].p)
                        precondition(abs(span-Float(p.length)*AscentPassage.stride) < 0.0002)
                    } else { slides += 1 }
                    precondition(p.steps.allSatisfy { !s.gap($0) })
                    precondition(p.start >= 5 && p.end <= s.count-4)
                    if s.obstacle != .none { precondition(!(p.start-5...p.end+5).contains(s.hurdle)) }
                    for c in s.crossings {
                        let end = c.landing+(c.drop ? AscentSection.runout:c.move == .corner ? AscentCorner.runout:0)
                        precondition(end+3 <= p.start || p.end+3 <= c.center-c.span)
                    }
                }
                precondition(s.crossings.filter { $0.drop }.count <= 1)
                for c in s.crossings {
                    moves.insert(c.move)
                    if s.kind == .fold { precondition(abs(s.path[c.center].up.y) >= 0.99) }
                    let takeoff = c.center-c.span, landing = c.center+c.span
                    precondition(takeoff > clearUntil && landing < s.count)
                    precondition(!s.gap(takeoff) && !s.gap(landing) && c.missing.allSatisfy(s.gap))
                    if s.obstacle != .none { precondition(abs(c.center-s.hurdle) >= 11) }
                    if s.kind == .turntable || s.kind == .lift || s.kind == .switchyard {
                        precondition(abs(c.center-s.entry) >= 5 && abs(c.center-s.exit) >= 5)
                    }
                    if c.move == .corner {
                        let line = s.corner!
                        precondition(takeoff == line.start && landing == line.landing)
                        let entry = s.path[takeoff]
                        let exit = s.path[landing]
                        precondition(simd_distance(exit.forward,entry.right*c.side) < 0.0001)
                        precondition(simd_distance(entry.local(exit.p-entry.p),line.orient(line.exit)) < 0.0001)
                        precondition((landing...line.end).allSatisfy { !s.gap($0) })
                        precondition((takeoff...line.end).allSatisfy { s.path[$0].up == y })
                        turns.insert(c.side)
                        corners += 1
                    } else if c.move != .leap {
                        precondition(s.path[c.center].up.y > 0.998)
                        precondition(simd_dot(s.path[takeoff].forward,s.path[landing].forward) > 0.98)
                    }
                    clearUntil = landing+4
                    if c.drop {
                        let end = landing+AscentSection.runout
                        precondition(!s.quiet && s.kind != .fold && s.kind != .switchyard)
                        precondition(c.move != .vault && c.span == 3 && end < s.count)
                        precondition((0.31...0.57).contains(s.path[takeoff].p.y-s.path[landing].p.y))
                        if s.kind == .turntable || s.kind == .lift {
                            precondition(end < s.entry-1 || takeoff > s.exit)
                        }
                        if s.obstacle != .none { precondition(!(takeoff-5...end+6).contains(s.hurdle)) }
                        for k in landing...end {
                            precondition(!s.gap(k) && s.path[k].p.y == s.path[landing].p.y)
                            precondition(s.path[k].up == y)
                        }
                        clearUntil = end+2
                        drops += 1
                        shoulders.insert(c.side)
                        approaches.insert(c.move)
                    }
                }
                // A gate or ledge interrupts a sequence even when it falls
                // between two crossings of the same kind.
                for k in 0..<s.count {
                    if k == s.hurdle && s.obstacle != .none { lastMove = nil }
                    guard let c = s.crossings.first(where: { $0.center == k }) else { continue }
                    repeated = c.move == lastMove ? repeated+1 : 1
                    if repeated == 5 { longRuns += 1 }
                    lastMove = c.move
                    movesChecked += 1
                }
                precondition(s.path[0].p == .zero)
                for end in [s.path[0],s.path[s.count]] {
                    precondition(simd_distance(end.up,y) < 1e-5 && simd_distance(end.forward,z) < 1e-5)
                }
                for i in 0..<s.count {
                    let a = s.path[i], b = s.path[i+1]
                    precondition(route.seed.address(s.start+i) == id)
                    precondition(abs(simd_length(a.right)-1) < 1e-5)
                    let stride = simd_distance(a.p,b.p)
                    if let p = s.passage, p.steps.contains(i) {
                        let t = Float(i-p.start)+0.5
                        let dz = p.distance(t)
                        precondition(abs(stride-hypot(dz,p.slope(t)*dz)) < 0.0001)
                    } else if let hold = s.crossings.first(where: {
                        $0.hanging && ($0.center-$0.span..<$0.landing).contains(i)
                    }) {
                        // These are time samples through empty space. Check
                        // the scale of the leap independent of its duration.
                        if hold.move == .corner {
                            precondition((0.17...0.91).contains(stride))
                            precondition(simd_dot(a.forward,b.forward) > 0.95)
                        } else {
                            let width: Float = hold.move == .swing ? 6.25 : hold.move == .climb ? 2.77 : 3.28
                            let rise: Float = hold.move == .swing ? 0.38 : hold.move == .climb ? 3.18 : 1.86
                            precondition(abs(stride*Float(hold.span*2)-hypot(width,rise)) < 0.001)
                        }
                    } else { precondition((0.63...1.2).contains(stride)) }
                    precondition(simd_dot(a.up,b.up) > 0.96)
                }
                if s.kind == .turntable || s.kind == .lift {
                    let begin = Double(s.start+s.entry)
                    let first = s.mounted(at:begin-24)
                    let atEntry = s.mounted(at:begin)
                    let inside = s.mounted(at:begin+Double(s.length)/2)
                    let docked = s.mounted(at:Double(s.start+s.exit)-6)
                    let last = s.mounted(at:Double(s.start+s.exit)+25)
                    for pose in [first,atEntry,inside,docked,last] {
                        let a = pose.path[s.entry].p, b = pose.path[s.exit-1].p
                        let span = simd_distance(s.path[s.entry].p,s.path[s.exit-1].p)
                        precondition(abs(simd_distance(a,b)-span) < 0.0001)
                        precondition(pose.displacement == atEntry.displacement)
                    }
                    precondition(atEntry.path[s.entry].p == s.path[s.entry].p)
                    if s.kind == .lift {
                        precondition(inside.travel > 0 && inside.travel < s.liftHeight)
                        precondition(first.travel == 0 && docked.travel == s.liftHeight)
                    } else {
                        precondition(first.rotation == -last.rotation && abs(first.rotation) > 1)
                        precondition(atEntry.rotation == 0 && inside.rotation == 0 && docked.rotation == 0)
                    }
                }
                let shutdown = route.seed.shutdown(id)
                precondition((4...5).contains(shutdown.count))
                if shutdown.contains(id) {
                    precondition(s.quiet && s.kind == .factory && s.obstacle == .none)
                    precondition(s.crossings.count == 2)
                    precondition(s.crossings.filter { $0.move == .vault }.count <= 1)
                    precondition(!s.crossings.contains { $0.move == .wall })
                } else if id == shutdown.upperBound {
                    precondition(!s.quiet && (s.kind == .turntable || s.kind == .lift))
                }
                if s.kind == .fold {
                    precondition(s.path.contains { $0.up.y < -0.999 })
                }
                if s.kind == .switchyard {
                    let cross = s.entry+s.length/2
                    branches.insert(s.path[cross].p.y > s.bypass[cross].p.y ? 1 : 0)
                    precondition(abs(s.path[cross].p.y-s.bypass[cross].p.y) > 3.9)
                    for k in [s.entry,s.exit] { precondition(s.path[k].p == s.bypass[k].p) }
                }
                let left = route.window(Double(s.end)-0.00001)
                let right = route.window(Double(s.end))
                precondition(right.current.id == id+1 && left.parcels.count == 9)
                for k in -28...28 {
                    let a = left.contact(s.end+k), b = right.contact(s.end+k)
                    precondition(simd_distance(a.p,b.p) < 0.0001)
                }
            }
            for t in [9_000_000.125,0,86400.5,150.95,9_000_000.125] {
                let warm = route.window(t)
                let cold = AscentRoute(seed).window(t)
                precondition(warm.frame.p == cold.frame.p)
                precondition(warm.sample(t+29).p == cold.sample(t+29).p)
                precondition(simd_length(warm.sample(t).p) < 0.0001)
            }
        }
        precondition(sightings.contains(.switchyard) && sightings.contains(.factory))
        precondition(moves.count == AscentSection.Crossing.Move.allCases.count)
        precondition(turns.count == 2 && corners > 70 && corners*10 < movesChecked)
        print("\(corners) connected corner swings turning both ways")
        precondition(kicks.count > 50 && kicks.min()! < -110 && kicks.max()! > 110)
        print("\(kicks.count) distinct whole-degree kick turns")
        precondition(shoulders.count == 2 && approaches == [.wall,.leap])
        precondition(drops*12 > movesChecked && drops*5 < movesChecked)
        print("\(drops) drops with clear runouts")
        precondition(longRuns*60 < movesChecked, "too many runs of five identical crossings")
        print("\(longRuns) long runs across \(movesChecked) crossings")
        precondition(kinds.count == AscentSection.Kind.allCases.count && lengths.count > 24 && branches.count == 2)
        print("Ascent route connectivity, overpasses, folds and bounded random access passed")
        precondition(slides > 170 && shelves > 73)
        print("\(slides) chutes and \(shelves) ledges clear of jumps, rolls and gates")
    }
}
