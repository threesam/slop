import Foundation
import simd

// Carry a landing through the short run-up to the next obstacle. Use
// tread coordinates so a seek into the middle has the same body language.
struct AscentLink {
    let settle, prepare, lean, next: Float

    init?(_ s: AscentSection, _ local: Double) {
        guard let i = s.crossings.lastIndex(where: { Double($0.landing) <= local }),
              i+1 < s.crossings.count else { return nil }
        let a = s.crossings[i], b = s.crossings[i+1]
        let takeoff = b.center-b.span
        let span = takeoff-a.landing
        guard !a.drop, a.hanging || b.hanging, (6...13).contains(span),
              local < Double(takeoff),
              s.obstacle == .none || !(a.landing-4...takeoff+4).contains(s.hurdle) else { return nil }
        let t = Float(local-Double(a.landing))/Float(span)
        // Release the loaded shoulder, then wind up for the next catch.
        // Both pulses have zero velocity at the ends. Later takeoffs
        // leave room for a few relaxed strides between the two impulses.
        let strength = min(1,8/Float(span))
        // t²(1-t)⁴ peaks at 16/729 when t is one third.
        let shape = (Float(729)/16)*t*t*(1-t)*(1-t)*strength
        settle = shape*(1-t)*(1-t)
        prepare = shape*t*t
        next = b.side
        lean = a.side == b.side ? a.side*(settle+prepare)*0.69 : a.side*settle+b.side*prepare
    }
}

extension AscentSection {
    // Both the solid and the animation use this edge. A turn in the
    // approach must never drag the hand across the bar.
    func anchor(_ c: Crossing) -> AscentPose {
        if c.move == .corner, let corner {
            var lip = path[corner.start]
            lip.p += lip.world(corner.orient(corner.lip))
            return lip
        }
        var p = path[c.move == .swing ? c.center : c.landing]
        p.p += c.move == .swing ? p.up*2.23 : -p.forward*0.38
        return p
    }
}

// An analytical pose in the fixed grip's frame. The guide clock keeps
// advancing while the pelvis can stop, pendulate or pull up over a lip.
struct AscentTransfer {
    typealias V = AscentVector
    static let spacing: Float = 0.42
    let swing, scaling: Bool
    let corner: AscentCornerMotion?
    let lead, t, weight, load: Float
    let pivot: AscentPose
    let hips, chest: V

    private static func ease(_ x: Float) -> Float {
        let u = max(0,min(1,x))
        return u*u*(3-2*u)
    }

    init?(_ c: AscentSection.Crossing?, _ road: AscentWindow, _ distance: Float, _ seed: AscentSeed) {
        guard let c, c.hanging, abs(distance) < Float(c.span) else { return nil }
        let section = road.current
        lead = c.side
        scaling = c.move == .climb
        t = 0.5+distance/(2*Float(c.span))
        if c.move == .corner, let line = section.corner {
            let step = distance+Float(c.span)
            let pose = AscentCornerMotion(line,road,step)
            corner = pose
            swing = false
            pivot = pose.facing
            hips = pose.hips
            chest = pose.chest
            weight = Self.ease((step-0.18)/1.51)*Self.ease((Float(2*c.span)-0.18-step)/1.85)
            load = max(pose.lock(-1),pose.lock(1))
            return
        }
        corner = nil
        let reference = section.anchor(c)
        let frame = road.frame
        let grip = AscentPose(p:frame.local(reference.p-frame.p),forward:frame.local(reference.forward),up:frame.local(reference.up))
        pivot = grip
        let u = t
        let swing = c.move == .swing
        self.swing = swing
        let margin = 0.18/Float(c.span*2)
        weight = Self.ease((u-margin)/0.18)*Self.ease((1-margin-u)/0.20)
        let r = seed.draw(section.start+c.center,418)
        let climb = Self.ease((u-0.53-0.045*r)/0.32)
        let angle = (u-0.5)*3.32+0.16*sin((u-0.5)*10.2)
        let takeoff = section.path[c.center-c.span].p
        let landing = section.path[c.landing].p
        let atStart = reference.local(takeoff-reference.p)+V(0,0.77,0)
        let atEnd = reference.local(landing-reference.p)+V(0,0.77,0)
        let body: V
        let lean: V
        if scaling {
            // Jump to the lowest grip. Transfer weight from shoe to
            // opposite hand three times before the final press-out.
            let q = min(1,u/0.224)
            let stroke = max(0,min(3,(u-0.224)/0.11))
            let press = Self.ease((u-0.554)/0.26)
            let drive = Self.ease((u-0.71)/0.29)
            let x = lead*0.081*cos(stroke*Float.pi)*(1-drive)
            let height = (stroke-3)*Self.spacing-0.755
            let hang = V(x,height,-0.53-0.033*sin(stroke*Float.pi))
            let jump = atStart+(hang-atStart)*q+V(0,1.34*q*(1-q),0)
            body = jump+V(0,1.1*press+0.425*drive,0.16*press+0.75*drive)
            lean = V(-x*0.47,0.46-0.19*press,0.15+0.19*press)
            load = Self.ease((u-0.10)/0.12)*Self.ease((0.84-u)/0.13)
        } else if swing {
            // Project the incoming velocity onto the tangent. The pelvis
            // travels along the arc, with its fastest pass under the bar.
            let radius: Float = 0.975+0.014*r
            let x = c.side*0.092*sin(8*u-1.8)
            func arc(_ a: Float) -> V { V(x,-cos(a)*radius,sin(a)*radius) }
            let endAngle = 0.24*Float(3.32)+0.16*sin(Float(2.448))
            if u < 0.26 {
                let q = u/0.26
                body = atStart+(arc(-endAngle)-atStart)*q+V(0,1.45*q*(1-q),0)
            } else if u > 0.74 {
                let q = (u-0.74)/0.26
                body = arc(endAngle)+(atEnd-arc(endAngle))*q+V(0,0.85*q*(1-q),0)
            } else {
                body = arc(angle)
            }
            let a = max(-0.88,min(0.89,angle))
            let tilt = V(0,0.49*cos(a),-0.49*sin(a))
            let release = Self.ease((u-0.72)/0.25)
            lean = tilt+(V(0,0.48,0.25)-tilt)*release
            load = Self.ease((u-0.11)/0.16)*Self.ease((0.90-u)/0.17)
        } else {
            // Cat leap. Absorb against the face on bent knees, settle,
            // then pull the chest over the edge before moving the hips.
            let q = min(1,u/0.32)
            let inward = Self.ease((u-0.33)/0.13)*Self.ease((0.64-u)/0.16)
            let drive = Self.ease((u-0.69)/0.30)
            let x = c.side*(0.115*(1-climb)-0.096*climb)
            let hang = V(x,-0.87-0.085*inward,-0.55+0.08*inward)
            let arrived = atStart+(hang-atStart)*q+V(0,1.91*q*(1-q),0)
            body = arrived+V(0,1.20*climb+0.44*drive,0.17*climb+0.76*drive)
            lean = V(-x*0.36,0.47-0.22*climb,0.16+0.23*climb)
            load = Self.ease((u-0.14)/0.18)*Self.ease((0.86-u)/0.13)
        }
        hips = grip.p+grip.world(body)
        chest = grip.world(lean)
    }

    func lock(_ side: Float) -> Float {
        if let corner { return corner.lock(side) }
        if scaling {
            func pin(_ start: Float, _ end: Float) -> Float {
                Self.ease((t-start)/0.034)*Self.ease((end-t)/0.034)
            }
            return side == lead
                ? pin(0.19,0.393)+pin(0.41,0.61)+pin(0.625,0.741)
                : pin(0.30,0.502)+pin(0.52,0.718)
        }
        let delay: Float = side == lead ? 0 : 0.048
        let reach = Self.ease((t-(swing ? 0.08:0.14)-delay)/0.16)
        let release = Self.ease(((swing ? 0.838:0.88)-t-delay)/0.12)
        return reach*release
    }

    func wrist(_ side: Float) -> V {
        if let corner { return corner.wrist(side) }
        if scaling {
            let front = side == lead
            let reach = Self.ease((t-(front ? 0.359:0.468))/0.086)
            let top = front ? Self.ease((t-0.576)/0.083) : 0
            let first = front ? 0 : 1-Self.ease((t-0.22)/0.11)
            let rung = (front ? 3:Float(2))+first-2*reach-top
            let lift = sin(Float.pi*(reach+top))
            let edge = min(1,rung)
            let offset = V(side*0.22,0.038-rung*Self.spacing,-0.068-0.10*edge-abs(lift)*0.12)
            return pivot.p+pivot.world(offset)
        }
        let x = side*(side == lead ? 0.265:0.211)
        return pivot.p+pivot.world(V(x,swing ? 0.014:0.038,swing ? -0.082:-0.068))
    }

    func leg(_ side: Float) -> V {
        if let corner { return corner.leg(side) }
        let front = side == lead
        if scaling {
            // Both boots hit the wall below the first grip. Unweight
            // one at a time, retract it from the face and plant higher.
            let beat = Self.ease((t-(front ? 0.32:0.21))/0.123)
            let rise = Self.ease((t-(front ? 0.545:0.435))/0.151)
            let rung = (front ? Float(5):6)-2*beat-2*rise
            let z = -0.22-0.19*abs(sin((beat+rise)*Float.pi))
            let shoe = pivot.p+pivot.world(V(side*0.19,0.091-rung*Self.spacing,z))
            let tuck = hips+pivot.world(V(side*0.21,-0.42,0.11))
            let press = Self.ease((t-0.127)/0.115)
            let clear = pivot.p+pivot.world(V(side*0.25,0.31,-0.24))
            let up = Self.ease((t-(front ? 0.672:0.613))/0.16)
            let over = Self.ease((t-(front ? 0.82:0.76))/0.14)
            return tuck+(shoe-tuck)*press+(clear-shoe)*up+pivot.forward*(over*0.50)
        }
        if swing {
            let sweep = sin((t-0.43)*6.3)
            return hips+pivot.world(V(side*0.15,front ? -0.57:-0.69,sweep*0.39+(front ? 0.14:-0.09)))
        }
        let shoe = pivot.p+pivot.world(V(side*0.188,front ? -1.22:-1.49,-0.235))
        let plant = Self.ease((t-0.19)/0.16)
        let after = Self.ease((t-(front ? 0.51:0.58))/0.23)
        let tuck = hips+pivot.world(V(side*0.21,-0.33,0.11))
        let clear = pivot.p+pivot.world(V(side*0.26,0.17,-0.26))
        let move = Self.ease((t-(front ? 0.76:0.83))/0.14)
        let pressed = tuck+(shoe-tuck)*plant
        let lifted = pressed+(clear-shoe)*after
        return lifted+pivot.forward*(0.50*move)
    }

    func gaze(_ base: AscentMotion.Gaze) -> AscentMotion.Gaze {
        if let corner {
            let view = corner.sight()
            let z = simd_normalize(base.forward+(view.forward-base.forward)*weight)
            let side = base.right+(view.right-base.right)*weight
            let follow = min(weight,Self.ease(corner.step/2.36))
            return .init(eye:base.eye+(view.eye-base.eye)*follow,forward:z,
                         right:simd_normalize(side-z*simd_dot(side,z)))
        }
        let look = swing ? Self.ease((t-0.21)/0.39) : Self.ease((t-0.55)/0.31)
        let catchUp = Self.ease((t-0.225)/0.15)
        let pitch: Float = scaling ? 0.47+0.20*catchUp-0.93*look :
            swing ? 0.46-0.71*look : 0.33+0.42*catchUp-1.01*look
        let aim = pivot.world(V(0.12*lead*sin(6.28*t),sin(pitch),cos(pitch)))
        let bank = lead*0.15*sin(7.2*t)*load
        // Lead the shoulders as the bar passes overhead. Keep enough
        // standoff to see both hands on a vertical catch.
        let baseOffset: Float = swing ? 0.16*look-0.03 : -0.065
        var head = hips+chest+pivot.up*0.17+pivot.forward*baseOffset
        if swing {
            // Carry the gaze ahead of the chest as the legs swing past
            // the pivot. Avoid a second fast head movement on release.
            let follow = Self.ease((t-0.49)/0.46)
            head += (base.eye-head)*follow
        }
        let z = simd_normalize(base.forward+(aim-base.forward)*weight)
        let x = simd_normalize(simd_cross(pivot.up,z))
        let side = base.right+(x*cos(bank)+simd_cross(z,x)*sin(bank)-base.right)*weight
        let follow = swing ? min(weight,Self.ease((t-0.014)/0.203)) : weight
        return .init(eye:base.eye+(head-base.eye)*follow,forward:z,right:simd_normalize(side-z*simd_dot(z,side)))
    }
}
