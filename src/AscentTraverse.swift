import Foundation
import simd

// Relative coordinates in the same moving frame as the runner.
struct AscentTraverse {
    typealias V = AscentVector
    let path: AscentPassage
    let age, weight, slope: Float
    let ahead: V
    let right: V
    var side: Float { path.side }
    var sway: Float { sin(age*0.28*Float.pi) }

    init?(_ road: AscentWindow, _ local: Double) {
        guard let p = road.current.passage else { return nil }
        let t = Float(local-Double(p.start))
        let remaining = Float(p.length)-t
        guard t > 0 && remaining > 0 else { return nil }
        path = p
        age = t
        weight = AscentCurve.ease(min(t,remaining)/3)
        let next = road.contact(road.current.start+Int(local)+1).p
        let after = road.contact(road.current.start+Int(local)+2).p
        ahead = road.frame.local(next)
        let ramp = after-next
        slope = -ramp.y/max(0.001,hypot(ramp.x,ramp.z))
        let yaw = p.side*0.16
        right = V(cos(yaw),0,-sin(yaw))
    }

    var hips: V {
        V(side*(0.081+0.094*sway),0.204+0.019*sway,0)
    }

    var spine: V {
        V(-side*0.073,0.392,-0.157)
    }

    func foot(_ sign: Float) -> (V,Float) {
        let lead = sign == -side
        // Sample the slope under the heel, including the joint between
        // two panels. The lead boot skims the chute, toes pointed up.
        let z: Float = lead ? 0.714:0.529+0.069*sway
        let h = z < ahead.z ? ahead.y*z/ahead.z : ahead.y-slope*(z-ahead.z)
        return (V(0.144*sign+hips.x*0.69,h+0.124,z),-0.33-0.09*sway)
    }

    func arm(_ sign: Float, _ shoulder: V) -> (joint: V, wrist: V) {
        let lead = sign == -side
        let target = hips+V(sign*(0.35+0.054*sway),lead ? 0.19:0.023,lead ? 0.36:-0.11)
        let outward = V(sign,-0.12,-0.77)
        let v = target-shoulder, axis = simd_normalize(v)
        let d = min(0.638,simd_length(v))
        let pole = simd_normalize(outward-axis*simd_dot(outward,axis))
        let bend = sqrt(0.32*0.32-d*d*0.25)
        return (shoulder+axis*(0.5*d)+pole*bend,shoulder+axis*d)
    }

    func gaze(_ base: AscentMotion.Gaze, gate: Float) -> AscentMotion.Gaze {
        let eye = V(hips.x-side*0.048,0.758+0.014*sway,0.041)
        let yaw = side*(0.044-0.072*sway)
        let pitch = -0.29-atan(path.slope(age+0.7))+gate*0.225
        let bank = side*(0.123+0.089*sway)
        let axis = AscentSection.heading(yaw)
        let y = V(0,1,0)
        let aim = axis*cos(pitch)+y*sin(pitch)
        let x = simd_cross(y,axis)
        let lateral = x*cos(bank)+simd_cross(aim,x)*sin(bank)
        let z = simd_normalize(base.forward+(aim-base.forward)*weight)
        let r = base.right+(lateral-base.right)*weight
        return .init(eye:base.eye+(eye-base.eye)*weight,forward:z,right:simd_normalize(r-z*simd_dot(z,r)))
    }
}
