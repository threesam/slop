import Foundation
import simd

@main
struct AscentMotionTests {
    static func main() {
        // Sweep both legs through takeoff, flight and contact, including
        // far enough into the run that a Float timeline would lose precision.
        for (start, seed) in [(0.0, UInt64(21)), (86400, 0), (1_999_950, UInt64.max)] {
            var previous = AscentMotion(start, seed)
            var lastView = previous.gaze
            var jumps = 0, contacts = 0
            for frame in 1...6000 {
                let run = AscentMotion(start + Double(frame)/120, seed)
                let advance = run.step - previous.step
                precondition(advance > 0.029 && advance < 0.040)
                let view = run.gaze
                precondition((1.43...1.62).contains(view.eye.y) && view.eye.z > 0)
                precondition(abs(simd_length(view.forward)-1) < 0.0001)
                precondition(abs(simd_length(view.right)-1) < 0.0001)
                precondition(abs(simd_dot(view.right,view.forward)) < 0.0001)
                precondition(simd_distance(view.forward,lastView.forward) < 0.003, "abrupt gaze change")
                precondition(simd_distance(view.eye,lastView.eye) < 0.026, "abrupt head movement")
                // The flight should lead through the lower half of the frame
                // even while the runner looks into a turn or over a gap.
                let target = run.point(run.step+4) - view.eye
                let depth = simd_dot(target,view.forward)
                let vertical = simd_cross(view.forward,view.right)
                let slope = simd_dot(target,vertical) / depth
                precondition(depth > 2 && (-0.55...0).contains(slope))
                precondition(abs(simd_dot(target,view.right)/depth) < 0.15)
                lastView = view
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
        print("Ascent stride, boot contacts, knees, jumps, eye-level framing and long seeks passed")
    }
}
