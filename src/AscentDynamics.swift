import Foundation
import simd

// Positions use the window's translated city axes, in metres. The
// route clock specifies *when* to meet a foothold. Between
// footholds the runner is free to leave the guide line.
struct AscentRun {
    typealias V = AscentVector
    static let gravity = V(0,-9.81,0)
    struct Plant {
        let index, foot: Int
        let time: Double
        let shoe, center: V
        let half, push: Float
    }
    struct Boot {
        let point: V
        let pitch: Float

        // Offset from a flat ankle to a raised heel about a fixed toe.
        static func roll(_ pitch: Float) -> V {
            V(0,0.20*sin(pitch),0.20*(1-cos(pitch)))
        }
    }
    let pelvis, velocity: V
    let left, right: Boot
    let weight, phase, drive: Float
    let support: Int?
    let acceleration: V

    // Keep the planted foot fixed even when another action is taking
    // over the torso. Transfer the free foot only during its swing.
    func footWeight(_ side: Int, _ step: Double, _ section: AscentSection) -> Float {
        guard weight < 1 else { return 1 }
        let index = Int(floor(step))
        let nearest = section.runnerFoot(index) == side ? index:index+1
        guard section.runnerFoot(nearest) == side else { return weight }
        let age = abs(Float(step-Double(nearest)))
        return 1-(1-weight)*AscentCorner.ease((age-0.41)/0.38)
    }

    // Sweep the toe over the leading edge before it reaches the riser.
    // The steering frame can already be turning toward a different tread.
    static func clearance(_ foot: V, _ pitch: Float, _ road: AscentWindow, _ base: Int) -> Float {
        let f = road.frame
        let toe = f.world(foot+V(0,-0.090-0.20*sin(pitch),0.20*cos(pitch)))
        var raise: Float = 0
        for index in (base-1)...(base+2) {
            let pad = road.contact(index)
            let d = pad.local(toe-pad.p)
            if abs(d.z) >= 0.535 || d.y >= 0.001 { continue }
            if road.current.gap(index-road.current.start) { continue }
            let edge = AscentCorner.ease((0.535-abs(d.z))/0.155)
            let distance = (0.001-d.y)*edge/max(0.8,simd_dot(f.up,pad.up))
            raise = max(raise,distance)
        }
        return raise
    }

    // The two ballistic paths intersect at the virtual contact point.
    // Spread their velocity difference over the contact interval with
    // a parabolic ground reaction. Its integral is the required impulse.
    // The first moment vanishes, so the paths meet exactly at both ends.
    static func integrate(_ p: Plant, _ incoming: V, _ outgoing: V,
                          _ dt: Float) -> (V,V,V) {
        let u = min(1,max(0,0.5+dt/(2*p.half)))
        let impulse = outgoing-incoming
        let position = 2*p.half*u*u*u*(1-0.5*u)
        let speed = u*u*(3-2*u)
        let force = 3*u*(1-u)/p.half
        let base = p.center+incoming*dt+gravity*(0.5*dt*dt)
        return (base+impulse*position, incoming+gravity*dt+impulse*speed, gravity+impulse*force)
    }

    static func launch(_ a: Plant, _ b: Plant) -> V {
        let t = Float(b.time-a.time)
        return (b.center-a.center)/t - gravity*(0.5*t)
    }

    static func sample(_ previous: Plant, _ a: Plant, _ b: Plant, _ next: Plant,
                       _ time: Double) -> (V,V,V,Int?) {
        let dt = Float(time-a.time), remaining = Float(b.time-time)
        let v = launch(a,b)
        if dt < a.half {
            let incoming = launch(previous,a)+gravity*Float(a.time-previous.time)
            let (p,s,f) = integrate(a,incoming,v,dt)
            return (p,s,f,a.index)
        }
        if remaining < b.half {
            let incoming = v + gravity*Float(b.time-a.time)
            let (p,s,f) = integrate(b,incoming,launch(b,next),-remaining)
            return (p,s,f,b.index)
        }
        return (a.center + v*dt + gravity*(0.5*dt*dt),v+gravity*dt,gravity,nil)
    }

    init?(_ time: Double, _ step: Double, _ road: AscentWindow, _ seed: AscentSeed) {
        let s = road.current
        guard s.kind != .orbital, road.frame.up.y > 0.999 else { return nil }
        let local = Float(step-Double(s.start))
        // A grip, slide, inversion or roll takes over at its own contacts.
        // Blend on the approach, while there is still solid ground.
        let ease = AscentCorner.ease
        var mix = ease(min(local,Float(s.count)-local)/2.4)
        if let landing = s.rollLanding {
            let age = local-Float(landing)
            mix *= ease(max(-age,age-Float(AscentSection.runout))/2)
        }
        if s.obstacle != .none { mix *= ease((abs(local-Float(s.hurdle))-3.2)/2.2) }
        if let p = s.passage, !p.running {
            mix *= ease(max(Float(p.start)-local,local-Float(p.end))/2)
        }
        if s.kind == .fold { mix *= ease(max(Float(s.entry)-local,local-Float(s.exit))/3) }
        for c in s.crossings {
            mix *= ease((abs(local-Float(c.center))-Float(c.span))/2.1)
        }
        guard mix > 0 else { return nil }

        let base = Int(floor(step))
        func neighbor(_ k: Int, _ dir: Int) -> Int {
            var i = k+dir
            while s.runnerFoot(i) == nil { i += dir }
            return i
        }
        let i = s.runnerFoot(base) == nil ? base-1 : base
        let j = neighbor(i,1), h = neighbor(i,-1), k = neighbor(j,1)
        func plant(_ index: Int) -> Plant {
            let pad = road.contact(index)
            let side = s.runnerFoot(index)!
            let sign: Float = side == 0 ? -1:1
            let time = AscentMotion.seconds(at:index,seed:seed)
            let before = neighbor(index,-1), after = neighbor(index,1)
            let prior = Float(time-AscentMotion.seconds(at:before,seed:seed))
            let dt = Float(AscentMotion.seconds(at:after,seed:seed)-time)
            let travel = road.contact(after).p-pad.p
            let speed = max(1,simd_length(V(travel.x,0,travel.z))/dt)
            let half = min(0.094,0.39*dt/Float(after-index),0.292/speed)
            // Bound hip height at both ends of support. The ankle gains
            // reach as the heel peels up, before the toe leaves the step.
            let rise = max(0,travel.y*half/dt)
            let approach = (pad.p.y-road.contact(before).p.y)*half/prior
            let landing = 0.934+approach-4.905*half*(prior-half)
            let takeoff = 1.054-rise-4.905*half*(dt-half)
            let height = min(0.888,landing,takeoff)
            let bank = s.cut.flatMap { $0.plant == index-s.start ? $0 : nil }
            let shoe = bank?.shoe ?? V(sign*0.115,0.092,-0.002)
            let center = bank.map { V($0.side*0.05,0.59,0) } ?? V(sign*0.019,height,0.046)
            var intercept = pad.p+pad.world(center)
            // A planted sole rides the moving deck. In flight aim for
            // the height at the next contact, independent of the lift's
            // position in the frame being rendered.
            if s.kind == .lift && (s.entry..<s.exit).contains(index-s.start) {
                let origin = s.liftTravel(at:Double(index))
                // When the lift accelerates, the line to the next
                // foothold can rise faster than the deck under this toe.
                func excess(_ target: Int, _ duration: Float) -> Float {
                    let u = half/duration
                    let linear = origin+(s.liftTravel(at:Double(target))-origin)*u
                    return linear-s.liftTravel(at:Double(index)+Double(target-index)*Double(u))
                }
                intercept.y += origin-s.travel-max(0,excess(before,prior),excess(after,dt))
            }
            return Plant(index:index,foot:side,time:time,shoe:pad.p+pad.world(shoe),
                         center:intercept,half:half,push:bank == nil ? 0.54:0)
        }
        let previous = plant(h), a = plant(i), b = plant(j), next = plant(k)
        let (root,v,g,loaded) = Self.sample(previous,a,b,next,time)
        let f = road.frame
        let hips = f.local(root)
        let u = Float((time-a.time)/(b.time-a.time))
        let beat = (Float(a.foot)+u)*Float.pi
        let first = Self.swing(a,b,next,hips,road,time)
        let second = Self.swing(previous,a,b,hips,road,time)
        let l = a.foot == 0 ? first:second
        let r = a.foot == 0 ? second:first
        pelvis = hips
        velocity = v
        acceleration = g
        support = loaded
        weight = mix
        phase = beat
        left = l
        right = r
        // The heel can still be behind the body when the knee has
        // already passed through. Oppose the thighs, not the ankles.
        func kneeLead(_ boot: Boot) -> Float {
            let d = boot.point-hips
            let length2 = max(0.001,d.y*d.y+d.z*d.z)
            return d.z*0.5-d.y*sqrt(max(0,0.46*0.46/length2-0.25))
        }
        drive = tanh(2.8*(kneeLead(l)-kneeLead(r)))
    }

    // The opposite plant sets the timing of the knee pass, even when
    // the run switches between one and two stairs per step.
    static func swing(_ a: Plant, _ opposite: Plant, _ b: Plant, _ hips: V,
                      _ road: AscentWindow, _ time: Double) -> Boot {
        let f = road.frame
        let start = f.local(a.shoe), end = f.local(b.shoe)
        let elapsed = Float(time-a.time)-a.half
        let span = Float(b.time-a.time)-a.half-b.half
        let ease = AscentCorner.ease
        if elapsed <= 0 {
            let heel = max(0,1+elapsed/a.half)
            let pitch = a.push*heel*heel
            return Boot(point:start+Boot.roll(pitch),pitch:pitch)
        }
        if elapsed >= span { return Boot(point:end,pitch:0) }
        let pass = Float(opposite.time-a.time)-a.half
        let u = elapsed*(span-pass)/(elapsed*(span-pass)+(span-elapsed)*pass)
        let bound = ease((span-0.22)/0.31)
        // Forward kinematics in the sagittal plane. Angles are measured
        // from the downward vertical. The thigh drives before the shin
        // opens. The shoe retracts beneath the knee for touchdown.
        let punch = ease((u-0.18)/0.51)
        let retract = ease((u-0.69)/0.31)
        let peak = 71+19*bound
        let thigh = (-21+(peak+21)*punch-(peak-34)*retract)*Float.pi/180
        let fold = ease((u-0.03)/0.30)
        let unfold = ease((u-0.325)/0.49)
        let tuck = 50+18*bound
        let shin = (-43-tuck*fold+(tuck+48)*unfold-10*ease((u-0.815)/0.185))*Float.pi/180
        let y = -0.46*(cos(thigh)+cos(shin))
        let z = 0.46*(sin(thigh)+sin(shin))
        let sign: Float = a.foot == 0 ? -1:1
        let recovery = hips+V(sign*(0.117+0.012*sin(.pi*u)),y,z)
        // Carry the angular speed of the heel through toe-off. Stopping
        // it there would force the knee straight as the hips move on.
        let rate = 2*a.push/(a.half*(1.19-a.push))
        let pitch = (1.19-(1.19-a.push)*exp(-elapsed*rate))*(1-ease((u-0.34)/0.36))
        let lift = start+Boot.roll(pitch)
        let raised = lift+(recovery-lift)*ease(u/0.13)
        let point = raised+(end-raised)*ease((u-0.85)/0.15)
        return Boot(point:point,pitch:pitch)
    }
}
