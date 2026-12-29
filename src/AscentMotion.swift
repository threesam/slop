import Foundation
import simd

// The route and the runner are both functions of elapsed time. A seek does
// not need to build the preceding treads or simulate all the missed strides.
struct AscentMotion {
    typealias Vector = SIMD3<Float>
    let time, step, phase: Double
    let base: Int
    private let salt: UInt32
    let rise: Float = 0.30, run: Float = 0.78

    init(_ t: Double, _ seed: UInt64) {
        time = t
        salt = UInt32(truncatingIfNeeded: seed ^ (seed >> 32))
        phase = Double(salt % 997) * 0.017
        step = t * 4.1 + 0.36 * sin(0.94*t) + 0.8 * sin(0.21*t + phase)
        base = Int(floor(step))
    }

    var lift: Float {
        var height: Float = 0
        let nearest = Int(step.rounded())
        for i in (nearest-1)...(nearest+1) where gap(i) {
            let t = Float(step-Double(i))+0.045
            height = max(0,0.215-0.38*t*t)
        }
        return height
    }

    func random(_ index: Int, _ channel: Int) -> Float {
        var n = UInt32(truncatingIfNeeded: index) &* 0x7ab26431 &+ UInt32(channel) &* 0xd8163841 &+ salt
        n ^= n >> 16
        n = (n &* 0x7feb352d) ^ (n >> 13)
        n = n &* 0x846ca68b
        return Float(n >> 8) / 16777216
    }

    // Use doubles for the global route and local metres for the graphics.
    func bend(_ s: Double) -> Double {
        2.6*sin(s*0.084 + phase) + 4.1*sin(s*0.036 - phase)
    }

    func point(_ s: Double) -> Vector {
        let along = Float(s - step)
        return Vector(Float(bend(s)-bend(step)), along*rise, along*run)
    }

    func gap(_ index: Int) -> Bool {
        let group = Int(floor(Double(index)/31))
        return index - group*31 == 17 + Int(random(group, 81)*8)
    }

    // Each foot stays at a single world-space contact through push-off.
    // A missing tread turns that contact into a tucked leg during flight.
    private func ankle(_ side: Int) -> (Vector,Float) {
        let k = Int(floor((step + 0.21 - Double(side))/2))*2 + side
        let phase = Float(step - Double(k))
        let release: Float = gap(k+1) ? 0.28 : 0.39
        let s = min(1,max(0,(phase-release)/(1.79-release)))
        let ease = s*s*(3-2*s)
        let swing = sin(s*Float.pi)
        let skip = (gap(k) ? 1-ease : 0) + (gap(k+2) ? ease : 0)
        let a = point(Double(k)), b = point(Double(k+2))
        var p = a + (b-a)*ease
        p.x += (side == 0 ? -1 : 1) * (0.115 + swing*0.042)
        p.y += 0.092 + swing*(0.35 + 0.12*cos(s*Float.pi)) + 0.30*skip
        p.z += -0.002 - swing*0.13 + skip*0.25
        return (p, swing*(0.32 + 0.27*cos(s*Float.pi)))
    }

    var beat: Float { Float((step.truncatingRemainder(dividingBy: 2)-0.12)*Double.pi) }
    var pelvis: Vector { Vector(-cos(beat)*0.042, 0.768-0.034*cos(beat*2)+lift,0) }
    var hip: Vector { Vector(0.103,0,0.048*sin(beat)) }

    struct Gaze {
        let eye, forward, right: Vector
    }

    var gaze: Gaze {
        // Look a little over a second ahead on the continuous route. Aiming
        // at individual treads would make the horizon jump on every step.
        let ahead = point(step+6)
        let heading = simd_normalize(Vector(ahead.x,0,ahead.z))
        let vertical = Vector(0,1,0)
        let across = simd_cross(vertical,heading)
        let stride = beat
        let jump = lift/0.215
        let eye = heading*(0.42+0.07*jump) - across*(0.022*cos(stride))
            + vertical*(1.46 - 0.016*cos(2*stride) + 0.13*jump)

        // Check the landing on approach, then lift the gaze for takeoff.
        var dip: Float = 0
        for i in (base+1)...(base+8) where gap(i) {
            let f = sin(Float.pi*Float(Double(i)-step)/8)
            dip = 0.057*f*f
        }
        let pitch = 0.185 + 0.014*Float(sin(0.81*time)) - dip
        let forward = heading*cos(pitch) + vertical*sin(pitch)
        let roll = 0.008*cos(stride) + 0.013*heading.x
        let right = across*cos(roll) + simd_cross(forward,across)*sin(roll)
        return Gaze(eye: eye, forward: forward, right: right)
    }

    // Resolve the knee in a slightly outward plane between the planted
    // ankle and hip. Each leg consists of two equal 46 cm segments.
    func leg(_ side: Int) -> (root: Vector, knee: Vector, foot: Vector, pitch: Float) {
        let sign: Float = side == 0 ? -1 : 1
        let root = pelvis + hip*sign
        let (foot,pitch) = ankle(side)
        let v = foot-root, dir = simd_normalize(v)
        let plane = Vector(0.14*sign,0,1)
        let pole = simd_normalize(plane - dir*simd_dot(plane,dir))
        let knee = root + 0.5*v + pole*sqrt(max(0,0.46*0.46-simd_length_squared(v)*0.25))
        return (root,knee,foot,pitch)
    }
}
