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
        let half: Float
    }
    struct Boot {
        let point: V
        let pitch: Float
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
            let after = neighbor(index,1)
            let dt = Float(AscentMotion.seconds(at:after,seed:seed)-time)
            let travel = road.contact(after).p-pad.p
            let speed = max(1,simd_length(V(travel.x,0,travel.z))/dt)
            let half = min(0.094,0.39*dt/Float(after-index),0.292/speed)
            // Reserve leg reach at toe-off, including the height gained
            // on the next tread and the rise during the push.
            let rise = max(0,travel.y*half/dt)
            let height = min(0.758,0.922-rise-4.905*half*(dt-half))
            let bank = s.cut.flatMap { $0.plant == index-s.start ? $0 : nil }
            let shoe = bank?.shoe ?? V(sign*0.115,0.092,-0.002)
            let center = bank.map { V($0.side*0.05,0.59,0) } ?? V(sign*0.019,height,-0.02)
            var intercept = pad.p+pad.world(center)
            // A planted sole rides the moving deck. In flight aim for
            // the height at the next contact, independent of the lift's
            // position in the frame being rendered.
            if s.kind == .lift && (s.entry..<s.exit).contains(index-s.start) {
                intercept.y += s.liftTravel(at:Double(index))-s.travel
            }
            return Plant(index:index,foot:side,time:time,shoe:pad.p+pad.world(shoe),
                         center:intercept,half:half)
        }
        let previous = plant(h), a = plant(i), b = plant(j), next = plant(k)
        let (root,v,g,loaded) = Self.sample(previous,a,b,next,time)
        let f = road.frame
        let hips = f.local(root)
        let u = Float((time-a.time)/(b.time-a.time))
        let beat = (Float(a.foot)+u)*Float.pi
        let first = Self.swing(a,next,hips,road,time)
        let second = Self.swing(previous,b,hips,road,time)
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
        // Counter-swing follows the opposing legs, including a short
        // setup stride between two long bounds.
        drive = tanh(1.85*(l.point.z-r.point.z))
    }

    // Fix the sole for the full push. During recovery the heel folds
    // behind the thigh, the knee passes the hip, then the lower leg
    // unfolds toward the next fixed target. Match zero speed at contact.
    static func swing(_ a: Plant, _ b: Plant, _ hips: V,
                      _ road: AscentWindow, _ time: Double) -> Boot {
        let f = road.frame
        let start = f.local(a.shoe), end = f.local(b.shoe)
        let elapsed = Float(time-a.time)-a.half
        let span = Float(b.time-a.time)-a.half-b.half
        if elapsed <= 0 { return Boot(point:start,pitch:0) }
        if elapsed >= span { return Boot(point:end,pitch:0) }
        let u = elapsed/span
        let ease = AscentCorner.ease
        let reach = ease((u-0.22)/0.53)
        let extent = ease((span-0.18)/0.38)
        let trail = 0.37+0.19*extent
        let forward = 0.27+0.14*extent
        let z = reach*(forward+trail)-trail
        let lift = sin(Float.pi*u)
        let y = -0.52+lift*(0.12+0.145*extent)-0.073*reach
        let sign: Float = a.foot == 0 ? -1:1
        let recovery = hips+V(sign*(0.119+lift*0.022),y,z)
        let fold = ease(u/0.31), extend = ease((u-0.66)/0.34)
        let raised = start+(recovery-start)*fold
        let point = raised+(end-raised)*extend
        let pitch = (0.74+0.44*extent)*fold*(1-ease((u-0.30)/0.41))
        return Boot(point:point,pitch:pitch)
    }
}
