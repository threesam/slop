import Foundation
import simd

@main
struct AscentMotionTests {
    static func main() {
        var jumps = 0, contacts = 0, inverted = 0
        var moves = Set<AscentSection.Crossing.Move>()
        var braces = 0, landings = 0
        var actions = Set<AscentSection.Obstacle>()
        var pursuit: Float = 0
        var fastest: Double = 0
        var peak: Float = 0
        var rolls = 0, bracesOnDeck = 0, rollPeak: Float = 0
        var shoulders = Set<Float>()
        var rain: Float = 0, steam: Float = 0, outage: Float = 0, flash: Float = 0
        var visited = Set<AscentSection.Kind>()
        for (start, seed) in [(0.0,UInt64(21)), (0,73), (86400,0), (1_999_500,UInt64.max)] {
            let route = AscentRoute(seed)
            var previous = AscentMotion(start,route)
            var lastView = previous.gaze
            var rotation: Float = 0
            for frame in 1...48000 {
                let run = AscentMotion(start + Double(frame)/144,route)
                visited.insert(run.road.current.kind)
                if run.road.frame.up.y < -0.99 { inverted += 1 }
                let advance = run.step - previous.step
                precondition(advance > 0.025 && advance < 0.051)
                fastest = max(fastest,advance*144)
                let section = run.road.current
                pursuit = max(pursuit,run.pursuit)
                precondition(abs(run.pursuit-previous.pursuit) < 0.012)
                if !section.encounter { precondition(run.pursuit == 0) }
                let weather = AscentWeather(run)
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
                        precondition(run.lift > 0.4 && run.gap(run.base))
                        if crossing.move == .wall {
                            let foot = run.leg(run.side < 0 ? 0 : 1).foot
                            let support = run.crossingPoint(AscentVector(run.side*1.166,0.63,0))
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
                    let drop = section.drop!
                    precondition(drop.side == roll.side && !run.gap(run.base))
                    precondition(abs(run.step-Double(section.start+drop.landing)-Double(roll.age)) < 1e-5)
                    precondition((0.35...1.50).contains(view.eye.y) && view.eye.z > -0.10)
                    if roll.support == 1 {
                        let panel = run.road.contact(section.start+drop.landing+2)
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
                    precondition((0.60...(1.62+run.lift)).contains(view.eye.y) && view.eye.z > 0)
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
                let framed = run.roll == nil ? view : run.runningGaze
                let target = run.point(run.step+4) - framed.eye
                let depth = simd_dot(target,framed.forward)
                let vertical = simd_cross(framed.forward,framed.right)
                let slope = simd_dot(target,vertical) / depth
                precondition(depth > 1.55 && (-0.65...0.68).contains(slope), "lost next flight")
                precondition(abs(simd_dot(target,framed.right)/depth) < 0.20+0.44*run.air, "off center \(run.step)")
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
                    if side == k%2 && abs(run.step-Double(k)) < 0.17 && run.action(.slide) == 0 {
                        let tread = run.road.contact(k)
                        let offset = tread.local(run.road.frame.world(leg.foot)-tread.p)
                        if run.skippedStride(k) {
                            precondition(run.roll != nil && leg.foot.y > 0.10)
                        } else if run.gap(k) {
                            precondition(run.lift > 0 && offset.y > 0.35)
                        } else {
                            let planted = SIMD3<Float>(side == 0 ? -0.115 : 0.115,0.092,-0.002)
                            precondition(simd_distance(offset,planted) < 0.0001,"sliding foot")
                            contacts += 1
                        }
                    }
                }
                previous = run
            }
        }
        precondition(pursuit == 1 && rain > 0.7 && steam > 0.98 && flash > 0.98 && outage > 0.98)
        precondition(actions.count == AscentSection.Obstacle.allCases.count && fastest > 5.76)
        precondition(jumps >= 20 && contacts > 30000 && inverted > 50, "\(jumps) jumps, \(contacts) plants, \(inverted) inverted")
        precondition(moves.count == 3 && braces > 10 && landings > 100)
        precondition(rolls > 15 && shoulders.count == 2 && bracesOnDeck > rolls*3)
        print("\(rolls) rolls over both shoulders, fastest rolling gaze change \(rollPeak) degrees/s")
        print("\(jumps) jumps, \(contacts) boot plants, \(braces) wall brace samples")
        print("Fastest gaze change \(peak) degrees/s")
        precondition(visited.count == AscentSection.Kind.allCases.count)
        print("Ascent stride, boot contacts, knees, jumps, gravity, framing and long seeks passed")
    }
}
