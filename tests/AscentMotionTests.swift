import Foundation
import simd

@main
struct AscentMotionTests {
    static func main() {
        var jumps = 0, contacts = 0, inverted = 0
        var visited = Set<AscentSection.Kind>()
        for (start, seed) in [(0.0,UInt64(21)), (86400,0), (1_999_500,UInt64.max)] {
            let route = AscentRoute(seed)
            var previous = AscentMotion(start,route)
            var lastView = previous.gaze
            for frame in 1...48000 {
                let run = AscentMotion(start + Double(frame)/120,route)
                visited.insert(run.road.current.kind)
                if run.road.frame.up.y < -0.99 { inverted += 1 }
                let advance = run.step - previous.step
                precondition(advance > 0.029 && advance < 0.040)
                let view = run.gaze
                precondition((1.43...1.62).contains(view.eye.y) && view.eye.z > 0)
                precondition(abs(simd_length(view.forward)-1) < 0.0001)
                precondition(abs(simd_length(view.right)-1) < 0.0001)
                precondition(abs(simd_dot(view.right,view.forward)) < 0.0001)
                let world = run.road.frame.world(view.forward)
                let before = previous.road.frame.world(lastView.forward)
                precondition(simd_distance(world,before) < 0.018, "abrupt gaze change")
                precondition(simd_distance(view.eye,lastView.eye) < 0.026, "abrupt head movement")
                let target = run.point(run.step+4) - view.eye
                let depth = simd_dot(target,view.forward)
                let vertical = simd_cross(view.forward,view.right)
                let slope = simd_dot(target,vertical) / depth
                precondition(depth > 1.55 && (-0.65...0.12).contains(slope), "lost next flight")
                precondition(abs(simd_dot(target,view.right)/depth) < 0.20)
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
                    if side == k%2 && abs(run.step-Double(k)) < 0.17 {
                        let tread = run.road.contact(k)
                        let offset = tread.local(run.road.frame.world(leg.foot)-tread.p)
                        if run.gap(k) {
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
        precondition(jumps >= 20 && contacts > 30000 && inverted > 50)
        precondition(visited.count == AscentSection.Kind.allCases.count)
        print("Ascent stride, boot contacts, knees, jumps, gravity, framing and long seeks passed")
    }
}
