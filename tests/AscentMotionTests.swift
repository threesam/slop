import Foundation
import simd

@main
struct AscentMotionTests {
    static func main() {
        // Sweep both legs through takeoff, flight and contact, including
        // far enough into the run that a Float timeline would lose precision.
        for (start, seed) in [(0.0, UInt64(21)), (86400, 0), (1_999_950, UInt64.max)] {
            var previous = AscentMotion(start, seed)
            var jumps = 0, contacts = 0
            for frame in 1...6000 {
                let run = AscentMotion(start + Double(frame)/120, seed)
                let advance = run.step - previous.step
                precondition(advance > 0.029 && advance < 0.040)
                if previous.lift == 0 && run.lift > 0 { jumps += 1 }
                for side in 0...1 {
                    let leg = run.leg(side)
                    precondition(abs(simd_distance(leg.root, leg.knee)-0.46) < 0.0001)
                    precondition(abs(simd_distance(leg.knee, leg.foot)-0.46) < 0.0001)
                    let toeZ = leg.foot.z + 0.20*cos(leg.pitch)
                    let step = Int((run.step + Double(toeZ/run.run)).rounded())
                    if !run.gap(step) {
                        let clearance = leg.foot.y - 0.09 - 0.20*sin(leg.pitch) - run.point(Double(step)).y
                        precondition(clearance >= 0, "toe intersected a riser")
                    }
                    let k = Int(run.step.rounded())
                    if side == k%2 && abs(run.step-Double(k)) < 0.17 {
                        let offset = leg.foot - run.point(Double(k))
                        if run.gap(k) {
                            precondition(run.lift > 0 && offset.y > 0.35)
                        } else {
                            let planted = SIMD3<Float>(side == 0 ? -0.115 : 0.115,0.092,-0.002)
                            precondition(simd_distance(offset, planted) < 0.0001, "sliding foot")
                            contacts += 1
                        }
                    }
                }
                previous = run
            }
            precondition(jumps >= 6 && contacts > 1500)
        }
        print("Ascent stride, planted boots, knee lengths, jumps and long seeks passed")
    }
}
