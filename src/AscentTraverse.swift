import Foundation
import simd

// Relative coordinates in the same moving frame as the runner. On the
// shelf, phase follows distance, so the feet stop when the runner freezes.
struct AscentTraverse {
    typealias V = AscentVector
    let path: AscentPassage
    let age, weight, glance, phase, slope: Float
    let ahead: V
    let right: V
    var side: Float { path.side }
    var edge: Float { path.shelf ? weight:0 }
    var skid: Float { path.shelf ? 0:weight }
    var sway: Float { sin(phase*Float.pi) }

    init?(_ road: AscentWindow, _ local: Double) {
        guard let p = road.current.passage, !p.running else { return nil }
        let t = Float(local-Double(p.start))
        let remaining = Float(p.length)-t
        guard t > 0 && remaining > 0 else { return nil }
        path = p
        age = t
        let margin: Float = p.shelf ? 4.1:3
        weight = AscentCorner.ease(min(t,remaining)/margin)
        let near = min(t,remaining)
        glance = p.shelf ? AscentCorner.ease((near-3.7)/5.6) : 0
        let origin = road.current.path[p.start]
        let delta = road.frame.p-origin.p
        let dz = hypot(delta.x,delta.z)
        phase = p.shelf ? dz/0.24:t*0.28
        let next = road.contact(road.current.start+Int(local)+1).p
        let after = road.contact(road.current.start+Int(local)+2).p
        ahead = road.frame.local(next)
        let ramp = after-next
        slope = -ramp.y/max(0.001,hypot(ramp.x,ramp.z))
        let yaw = p.side*(p.shelf ? 1.17:0.16)
        right = V(cos(yaw),0,-sin(yaw))
    }

    var hips: V {
        if path.shelf { return V(side*(-0.024+0.031*sway),0.665+0.018*cos(phase*6.28),0) }
        return V(side*(0.081+0.094*sway),0.204+0.019*sway,0)
    }

    var spine: V {
        path.shelf ? V(0.061*side,0.452-0.062*glance,0.085) : V(-side*0.073,0.392,-0.157)
    }

    func foot(_ sign: Float) -> (V,Float) {
        let lead = sign == -side
        if path.shelf {
            // One shoe advances while the other is stationary. Never
            // cross the ankles when the trailing foot closes the gap.
            let k = phase+(lead ? 0:1)
            let u = k-2*floor(k*0.5)
            let lift = max(0,u-1)
            let shift = (0.5-u+2*AscentCorner.ease(lift))*0.24
            let z: Float = (lead ? 0.205:-0.205)+shift
            return (V(0.022*sign,0.098+0.087*sin(lift*Float.pi),z),0)
        }
        // Sample the slope under the heel, including the joint between
        // two panels. The lead boot skims the chute, toes pointed up.
        let z: Float = lead ? 0.714:0.529+0.069*sway
        let h = z < ahead.z ? ahead.y*z/ahead.z : ahead.y-slope*(z-ahead.z)
        return (V(0.144*sign+hips.x*0.69,h+0.124,z),-0.33-0.09*sway)
    }

    func arm(_ sign: Float, _ shoulder: V) -> (joint: V, wrist: V) {
        let lead = sign == -side
        let target, outward: V
        if path.shelf {
            if lead {
                target = V(-side*(AscentPassage.wall-0.041),1.074+0.041*sway,0.55)
            } else {
                target = shoulder+V(0.375*side,-0.25+0.112*sway,-0.237)
            }
            outward = V(-0.23*side,-1,lead ? -0.26:0.2)
        } else {
            target = hips+V(sign*(0.35+0.054*sway),lead ? 0.19:0.023,lead ? 0.36:-0.11)
            outward = V(sign,-0.12,-0.77)
        }
        let v = target-shoulder, axis = simd_normalize(v)
        let d = min(0.638,simd_length(v))
        let pole = simd_normalize(outward-axis*simd_dot(outward,axis))
        let bend = sqrt(0.32*0.32-d*d*0.25)
        return (shoulder+axis*(0.5*d)+pole*bend,shoulder+axis*d)
    }

    func gaze(_ base: AscentMotion.Gaze, gate: Float) -> AscentMotion.Gaze {
        let eye, aim: V
        let yaw, pitch, bank: Float
        if path.shelf {
            let breath = sin(age*0.81)
            eye = V(side*(0.094+0.18*glance+0.021*sway),1.332-0.118*glance+breath*0.009,0.17)
            yaw = side*(0.12+1.16*glance)
            pitch = -0.27-1.04*glance+0.016*breath
            bank = -side*(0.092*glance+0.023*sway)
        } else {
            eye = V(hips.x-side*0.048,0.758+0.014*sway,0.041)
            yaw = side*(0.044-0.072*sway)
            pitch = -0.29-atan(path.slope(age+0.7))+gate*0.225
            bank = side*(0.123+0.089*sway)
        }
        let axis = AscentSection.heading(yaw)
        let y = V(0,1,0)
        aim = axis*cos(pitch)+y*sin(pitch)
        let x = simd_cross(y,axis)
        let lateral = x*cos(bank)+simd_cross(aim,x)*sin(bank)
        let z = simd_normalize(base.forward+(aim-base.forward)*weight)
        let r = base.right+(lateral-base.right)*weight
        return .init(eye:base.eye+(eye-base.eye)*weight,forward:z,right:simd_normalize(r-z*simd_dot(z,r)))
    }
}
