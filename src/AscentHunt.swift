import Foundation
import simd

// The head turns first. A longer straight leaves more time to watch
// the nearest machine lose height before the runner has to look ahead.
struct AscentHunt {
    typealias V = AscentVector
    let side, look, pressure, elapsed, duration: Float
    let count: Int
    let room: Bool

    init?(_ m: AscentMotion) {
        let s = m.road.current
        guard let run = s.pursuitRun else { return nil }
        let t = Float(m.step-Double(s.start+run.lowerBound))
        let length = Float(run.count)
        guard t > -3 && t < length+3 else { return nil }
        elapsed = t
        duration = length
        let steer = simd_dot(s.path[run.lowerBound].forward,s.path[run.upperBound].right)
        side = abs(steer) > 0.16 ? (steer > 0 ? 1:-1) : (m.random(s.id,572) < 0.5 ? -1:1)
        room = s.zone == .interior
        count = 2+Int(m.random(s.id,573)*2)
        pressure = AscentCorner.ease((t+3)/9)*AscentCorner.ease((length+3-t)/11)
        // Ease for a fifth of each sweep, then limit angular velocity.
        let u = max(0,min(1,min(t,length-t)/8.8))
        let ramp: Float = 0.19
        let v = min(u,1-u)
        let f = (v < ramp ? v*v/(2*ramp):v-ramp*0.5)/(1-ramp)
        look = u < 0.5 ? f:1-f
    }

    func glance(_ gaze: AscentMotion.Gaze) -> AscentMotion.Gaze {
        let angle = 2.74*side*look
        let dip = AscentCorner.ease((elapsed-0.43*duration)/5.4)
        let pitch = -0.048-0.22*dip
        let y = V(0,1,0)
        let heading = AscentSection.heading(angle)
        let original = asin(gaze.forward.y)
        let tilt = original+(pitch-original)*look
        let yaw = angle+atan2(gaze.forward.x,gaze.forward.z)*(1-look)
        let z = AscentSection.heading(yaw)*cos(tilt)+y*sin(tilt)
        let x = simd_normalize(simd_cross(y,z))
        let roll = asin(gaze.right.y/cos(original))*(1-look)-side*0.139*look
        let eye = gaze.eye+(V(side*0.192,1.41,0.186)+heading*0.09-gaze.eye)*look
        return .init(eye:eye,forward:z,right:x*cos(roll)+simd_cross(z,x)*sin(roll))
    }

    // Start outside the runner's peripheral vision, close the distance
    // and break off at different times. One loses lift past the railing.
    func flight(_ index: Int) -> (center: V, pitch: Float, roll: Float) {
        let j = Float(index)
        let lead = index == 0
        let t = elapsed-(duration*0.46+2.3*j)
        let leave = AscentCorner.ease(t/5.9)
        let loss = max(0,t-1.7)
        let wing = index == 1 ? -side:side
        let separation: Float = lead ? 1.56:0.37
        let x = wing*(separation+0.24*sin(elapsed*0.44+j)+leave*(lead ? 1.24:1.59))
        let drop = lead ? 0.32*loss*loss : -leave*(room ? 2.15:4.3)
        let y = 1.39+0.56*j+0.21*cos(0.63*elapsed+j)-drop
        let lag = 3.14+1.69*j+7.8*(1-pressure)+0.084*loss*loss
        let bank = (lead ? 1.91*side : -0.62*wing)*leave+0.21*sin(t*0.65)
        return (V(x,y,-lag),lead ? 0.86*leave:-0.31*leave,bank)
    }
}
