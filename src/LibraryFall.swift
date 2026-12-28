import Foundation
import Metal
import simd

// The chasm in Steven L. Peck's A Short Stay in Hell. Distances follow
// the author's dimension notes. The camera and the anonymous reader have
// already reached terminal speed when the look opens.
final class LibraryFall {
    static let speed = 44.704                 // narrator's estimate of 100 mph
    static let storey = 5.0
    static let span = 30.48
    static let shelves = 60.0                 // then 30 m of facilities

    struct View {
        var frame: SIMD4<Float>               // centre in px, inverse scale, floor height
        var along, across, down: SIMD4<Float> // gallery axes expressed in the camera frame
        var camera: SIMD4<Float>              // aisle, lateral sway, fractional floor, focal length
        var index: SIMD4<UInt32>              // floor at camera, seed halves, stroke count
        var reader: SIMD4<Float>              // centre, ink extent, half span in metres
    }

    // Rebase the vertical axis before narrowing to Float. Even after years
    // the next floor is just a few metres away in shader coordinates.
    static func view(_ t: Double, _ w: Int, _ h: Int, _ seed: UInt64, firstPerson: Bool = false) -> View {
        let s = Double(min(w, h)), aspect = Double(w) / Double(h)
        let a = 0.59 - 0.16 * tanh(aspect - 1) + 0.043 * sin(t * 0.092) + 0.019 * sin(t * 0.223)
        let c = cos(a), sn = sin(a)
        let depth = t * speed / storey
        // Stay between the stacks. Only the oblique view down each
        // gallery should occasionally reach the residential bays.
        let along = shelves/2 + 5.3 * sin(t * 0.039) + 2.8 * sin(t * 0.121)
        let offset = 0.019 * sin(t * 0.173)
        let across = 0.008 * sin(t * 0.51 + 0.2)
        let lead = 0.034 * cos(t * 0.22) + 0.012 * sin(t * 0.064)
        let lens = 1.16 + 0.047 * sin(t * 0.085)
        var v = View(
            frame: .init(Float(Double(w)*0.5 + sn*offset*s), Float(Double(h)*0.5 + c*offset*s),
                         Float(1/s), Float(storey)),
            along: .init(Float(c),Float(-sn),0,0), across: .init(Float(sn),Float(c),0,0),
            down: .init(0,0,1,0),
            camera: .init(Float(along), Float(0.67 * sin(t * 0.157)),
                          Float(depth - floor(depth)), Float(lens)),
            index: .init(UInt32(truncatingIfNeeded: Int64(floor(depth))),
                         UInt32(truncatingIfNeeded: seed >> 32), UInt32(truncatingIfNeeded: seed), 0),
            reader: .init(Float(lead*c + across*sn), Float(-lead*sn + across*c), 0.0, Float(span/2)))
        if firstPerson { eyes(t,w,h,&v) }
        return v
    }

    private typealias P = SIMD3<Double>
    private typealias Ink = SIMD4<Float>

    private static func ease(_ low: Double, _ high: Double, _ x: Double) -> Double {
        let f = min(1,max(0,(x-low)/(high-low)))
        return f*f*(3-2*f)
    }

    // Joint targets are voluntary. Translation and attitude are the response
    // to the air. Extension runs from folded (0) to fully presented (1).
    struct Gesture {
        var left, right, leftLeg, rightLeg: Double
        var sweep = 0.0, bend = 0.0, look = 0.0, dive = 0.0
        var brace = SIMD2<Double>.zero
        var twist: Double { right-left }
        var tuck: Double { 1-0.5*(leftLeg+rightLeg) }
        var reach: Double { ease(0.68,0.98,max(left,right))*(1-ease(0.22,0.64,min(left,right))) }
        func arm(_ side: Double) -> Double { side < 0 ? left : right }
        func leg(_ side: Double) -> Double { side < 0 ? leftLeg : rightLeg }
    }

    // Each half cycle switches from braking to a bank, then folds the arms.
    // Mirror it on the return stroke so a balanced reader can countersteer.
    // Only the limbs are keyed. Stagger the knees behind the elbows.
    private struct Stroke {
        let period: Double
        let range: Double
        let balance: Double

        func pose(_ phase: Double) -> Gesture {
            let cycle = phase-floor(phase)
            let u = 2*cycle
            let f = u-floor(u)
            let side = u < 1 ? 1.0 : -1.0
            let brace = ease(0.04,0.29,f)*(1-ease(0.52,0.77,f))
            let sweep = ease(0.09,0.27,f)*(1-ease(0.71,0.99,f))
            let extend = ease(0.13,0.43,f)*(1-ease(0.61,0.93,f))
            let kick = sin(4*Double.pi*f)*extend
            let a = 0.18 + 0.82*sweep
            let b = 0.18 + 0.82*brace
            let legs = 0.25 + 0.68*extend
            let mid = 0.5*(a+b)
            let asymmetry = 0.5*(a-b)*side*(1+min(0,balance*side))
            // The two sides scull out of phase, including while braking.
            let sweepAngle = 2*Double.pi*cycle
            let scull = 0.66*sin(3*sweepAngle+1.6)+0.34*sin(7*sweepAngle-0.6)
            let bend = 0.66*sin(3*sweepAngle+0.5)+0.34*sin(7*sweepAngle-1.7)
            let split = 0.24*side*kick+0.16*bend
            func scale(_ extensionRatio: Double) -> Double {
                min(1,max(0,0.72 + range*(extensionRatio-0.72)))
            }
            return Gesture(left:scale(mid-asymmetry-0.09*scull),right:scale(mid+asymmetry+0.09*scull),
                           leftLeg:scale(legs+split),rightLeg:scale(legs-split),
                           sweep:range*scull,bend:range*bend)
        }
    }

    // Reduced body-flight model, SI units, +z down in still air. Coefficients
    // are effective Cd*A in m², including shielding behind the torso. Arms
    // are canted into the flow. Off-centre vertical pressure banks the body,
    // while deflection by the forearms creates a turning couple about z.
    private struct Loading {
        let area, dive: Double
        let moment: P       // roll, pitch, heading torque per unit pressure
        let inertia: P      // diagonal approximation about the centre of mass

        init(_ g: Gesture, mass: Double) {
            var total = 0.30
            var torque = P(0,0.30*0.10,0)
            var radii = P(0.022,0.065,0.081)
            for side in [-1.0,1.0] {
                // Use the actual elbow and knee angles drawn below. Each
                // segment presents its length normal to the relative wind.
                let (upper,lower) = armDirections(g,side)
                let (thigh,shin) = legDirections(g,side)
                let a = simd_normalize(upper)*0.314, b = simd_normalize(lower)*0.264
                let c = simd_normalize(thigh)*0.442, d = simd_normalize(shin)*0.44
                func span(_ bone: P) -> Double { hypot(bone.x,bone.y) }
                let arm = g.arm(side), leg = g.leg(side)
                let sleeve = 0.011 + (0.132*span(a)+0.148*span(b))*(0.19+0.81*arm)
                let trouser = 0.022 + (0.132*span(c)+0.10*span(d))*(0.38+0.62*leg)
                let elbow = P(-0.38,0.153*side,0) + 0.75*a + 0.25*b
                let knee = P(0.11,0.094*side,0) + 0.72*c + 0.22*d
                total += sleeve+trouser
                torque.x -= sleeve*elbow.y + trouser*knee.y
                torque.y -= sleeve*elbow.x + trouser*knee.x
                torque.z += sleeve*elbow.y*0.40*arm - trouser*knee.y*0.08*leg
                // Each arm carries about 5% of the mass, each leg about 16%.
                let r2 = 0.05*elbow*elbow + 0.16*knee*knee
                radii += P(r2.y+r2.z,r2.x+r2.z,r2.x+r2.y)
            }
            dive = g.dive
            area = total
            moment = torque
            inertia = mass*radii
        }
    }

    private struct FlightState {
        static let gravity = 9.80665, density = FallingFigure.airDensity
        var depth = 0.0
        var velocity = LibraryFall.speed
        var angle = P.zero
        var momentum = P.zero

        mutating func advance(_ body: Loading, _ mass: Double, _ dt: Double,
                              movingAir: Double = 0, buffeting: P = .zero, control: Double = 1) {
            // The same projected area controls settling speed and braking.
            // Resolve gravity minus quadratic drag at the step midpoint.
            let flat = cos(angle.x)*cos(angle.y)
            let edge = 0.64-0.22*body.dive
            let projected = body.area*(edge+(1-edge)*flat*flat)
            let k = 0.5*Self.density*projected/mass
            let airspeed = velocity-movingAir
            let mid = airspeed+0.5*dt*(Self.gravity-k*airspeed*abs(airspeed))
            depth += dt*(mid+movingAir)
            velocity += dt*(Self.gravity-k*mid*abs(mid))

            // An arched posture has a righting moment in roll and pitch.
            // No heading spring. Angular momentum carries through a change
            // of shape, so pulling in spins a turning body up.
            let q = 0.5*Self.density*mid*mid
            // Sweeping the arms back shifts trim toward a head-low
            // attitude. The projected area then falls as the body tips.
            let restoring = P(0.087*sin(angle.x),0.123*sin(angle.y+1.30*body.dive),0)
            let damping = (0.5*Self.density*abs(mid))*P(1.22,1.76,0.52*body.area)
            let omega = momentum/body.inertia
            let torque = q*(body.moment*flat-control*restoring) - damping*omega + buffeting
            let change = torque*dt / (P(repeating:1) + (0.5*dt)*damping/body.inertia)
            angle += dt*(momentum+0.5*change)/body.inertia
            momentum += change
        }
    }

    // Settle one repeating sequence of voluntary movements. Store the
    // integrated motion for a period and accumulate the net travel per lap.
    // Seeking to any floor then costs the same as advancing by a single frame.
    private struct Flight {
        let stroke: Stroke
        let states: [FlightState]
        init(mass: Double, period: Double, range: Double, balance: Double = 0, hz: Int = 120) {
            let action = Stroke(period:period,range:range,balance:balance)
            let n = Int((period*Double(hz)).rounded())
            let dt = period/Double(n)
            let loads = (0..<n).map { Loading(action.pose((Double($0)+0.5)/Double(n)),mass:mass) }
            var state = FlightState()
            var samples = [FlightState]()
            samples.reserveCapacity(n+1)
            for _ in 0..<8 {
                let start = state
                for body in loads { state.advance(body,mass,dt) }
                let difference = simd_length(state.momentum-start.momentum) + abs(state.velocity-start.velocity)
                               + abs(state.angle.x-start.angle.x) + abs(state.angle.y-start.angle.y)
                if difference < 1e-9 { break }
            }
            state.depth = 0
            state.angle.z = 0
            samples.append(state)
            for body in loads {
                state.advance(body,mass,dt)
                samples.append(state)
            }
            stroke = action
            states = samples
        }

        func sample(_ time: Double) -> FlightState {
            let cycles = floor(time/stroke.period)
            let n = states.count-1
            let f = max(0,min(Double(n),(time-cycles*stroke.period)*Double(n)/stroke.period))
            let i = min(Int(f),n-1)
            let blend = f-Double(i)
            var s = states[i]
            let b = states[i+1]
            s.depth += (b.depth-s.depth)*blend + cycles*states[n].depth
            s.velocity += (b.velocity-s.velocity)*blend
            s.angle += (b.angle-s.angle)*blend
            s.angle.z += cycles*states[n].angle.z
            s.momentum += (b.momentum-s.momentum)*blend
            return s
        }
    }

    private static func armDirections(_ g: Gesture, _ d: Double) -> (P,P) {
        let openness = g.arm(d)
        let sweep = 1.23-1.43*openness+0.62*d*g.sweep
        let flex = max(0.09,2.34-1.92*openness+0.48*d*g.bend)
        let upper = P(sin(sweep),d*cos(sweep),0.38-0.29*openness + 0.18*d*g.bend)
        let lower = P(sin(sweep-flex),d*cos(sweep-flex),-0.84+1.11*openness + 0.21*d*g.sweep)
        let back = P(1,0.16*d,0.07)
        return (upper+(back-upper)*g.dive, lower+(P(1,0.04*d,0.12)-lower)*g.dive)
    }

    private static func legDirections(_ g: Gesture, _ d: Double) -> (P,P) {
        let stretch = g.leg(d)
        let knee = 1.49-1.35*stretch
        let shin = knee-(2.33-1.95*stretch)
        let flare = 0.08+0.45*stretch+0.16*d*g.bend
        let axis = P(cos(flare),d*sin(flare),0)
        let out = P(-sin(flare),d*cos(flare),0)
        let plane = out*0.50 + P(0,0,sqrt(0.75))
        let upper = axis*cos(knee)+plane*sin(knee), lower = axis*cos(shin)+plane*sin(shin)
        let straight = P(1,0.075*d,0.015)
        return (upper+(straight-upper)*g.dive, lower+(straight-lower)*g.dive)
    }

    // Controlled releases with identical initial conditions. Test the forces
    // directly so camera motion cannot masquerade as a slowing or a turn.
    static func checkFlight() {
        let mass = 75.0, dt = 1.0/120
        func load(_ left: Double, _ right: Double, _ legs: Double = 0.78) -> Loading {
            Loading(Gesture(left:left,right:right,leftLeg:legs,rightLeg:legs),mass:mass)
        }
        let open = load(1,1), folded = load(0,0), left = load(1,0), right = load(0,1)
        func release(_ body: Loading, _ count: Int, from start: FlightState = FlightState()) -> FlightState {
            var s = start
            for _ in 0..<count { s.advance(body,mass,dt) }
            return s
        }
        let wide = release(open,240), narrow = release(folded,240)
        precondition(wide.velocity < speed && narrow.velocity > speed)
        precondition(narrow.depth > wide.depth && abs(wide.angle.z) < 1e-9)
        let a = release(left,120), b = release(right,120)
        precondition(abs(a.angle.z) > 0.1 && abs(a.angle.z+b.angle.z) < 1e-9)
        precondition(abs(a.angle.x) > 0.1 && abs(a.angle.x+b.angle.x) < 1e-9)
        precondition(abs(a.velocity-b.velocity) < 1e-9)
        let coast = release(open,30,from:a)
        precondition(abs(coast.angle.z) > abs(a.angle.z) && abs(coast.momentum.z) < abs(a.momentum.z))
        precondition(abs(a.momentum.z/folded.inertia.z) > abs(a.momentum.z/open.inertia.z))

        // With the angle held flat, vertical drag has a closed-form solution
        // from rest. Check both the transition and the terminal limit.
        let g = FlightState.gravity
        let terminal = sqrt(2*mass*g/(FlightState.density*open.area))
        var drop = FlightState(velocity:0)
        for step in 1...3600 {
            drop.angle = .zero
            drop.advance(open,mass,dt)
            if step == 240 || step == 3600 {
                let exact = terminal*tanh(g*Double(step)*dt/terminal)
                precondition(abs(drop.velocity-exact) < 0.0001)
            }
        }
        let mean = viewer.sample(viewer.stroke.period).depth/viewer.stroke.period
        precondition(abs(mean-speed) < 0.05)
        let standard = Flight(mass:67,period:10,range:1)
        let finer = Flight(mass:67,period:10,range:1,hz:240)
        for step in 0...120 {
            let t = Double(step)/12
            let first = standard.sample(t), reference = finer.sample(t)
            precondition(abs(first.depth-reference.depth) < 0.025)
            precondition(simd_length(first.angle-reference.angle) < 0.01)
        }
        for flight in [viewer,standard,finer] {
            let start = flight.states.first!, end = flight.states.last!
            precondition(abs(end.velocity-start.velocity) < 1e-7)
            precondition(abs(end.angle.x-start.angle.x)+abs(end.angle.y-start.angle.y) < 1e-7)
            precondition(simd_length(end.momentum-start.momentum) < 1e-7)
        }
        print(String(format:"Flight checks passed. After 2 s, open %.2f m/s, folded %.2f m/s. Opposite reaches at 1 s %.1f° / %.1f°. Mean camera speed %.3f m/s.",
                     wide.velocity,narrow.velocity,a.angle.z*180 / .pi,b.angle.z*180 / .pi,mean))
    }

    // Measure in the reader's frame. Camera travel and whole-body rotation
    // cannot make a rigid pose pass this check.
    static func checkReaderMotion() {
        for side in [-1.0,1.0] {
            var wrists = [P](), ankles = [P]()
            for step in 0...60 {
                let g = Stroke(period:10,range:1,balance:0).pose(Double(step)/120)
                let (arm,forearm) = armDirections(g,side)
                let (thigh,shin) = legDirections(g,side)
                wrists.append(simd_normalize(arm)*0.314 + simd_normalize(forearm)*0.264)
                ankles.append(simd_normalize(thigh)*0.442 + simd_normalize(shin)*0.44)
            }
            precondition(zip(wrists,wrists.dropFirst(30)).contains { simd_distance($0.0,$0.1) > 0.40 })
            precondition(zip(ankles,ankles.dropFirst(30)).contains { simd_distance($0.0,$0.1) > 0.23 })
        }
    }

    // Project rigid limb segments and tapered strokes into one silhouette.
    private static func pose(_ t: Double, view v: inout View, actor: Traveller? = nil) -> [Ink] {
        var ink = [Ink]()
        ink.reserveCapacity(actor == nil ? 120 : 192)
        let roll = 0.84 + 0.17 * sin(0.46*t) + 0.12 * cos(0.183*t)
        let yaw = -0.18 + 0.23 * sin(0.36*t) + 0.10 * sin(0.131*t)
        let pitch = 0.14 * sin(0.39*t + 0.9)
        let u = P(cos(yaw)*cos(pitch), sin(yaw)*cos(pitch), sin(pitch))
        let right = P(-sin(yaw),cos(yaw),0)
        let side = cos(roll)*right + sin(roll)*simd_cross(u,right)
        let down = simd_cross(side,u)
        let focal = Double(v.camera.w)
        let centre = actor?.position ?? P(0,0,22.5 + 1.6*sin(0.28*t))
        func orient(_ p: P) -> P {
            if let actor { return actor.orientation.act(p-actor.shape.centre) }
            return p.x*u + p.y*side + p.z*down
        }
        func project(_ q: P, _ r: Double, _ material: Double) -> Ink {
            let z = focal / (centre.z + q.z)
            // Signed depth keeps hands passing in front of cloth distinct
            // from hands hidden behind it. Zero denotes an interior crease.
            let layer = actor == nil ? 0 : material*(4+q.z)
            let point = Ink(Float((centre.x+q.x)*z),Float((centre.y+q.y)*z),Float(r*z),Float(layer))
            v.reader.z = max(v.reader.z, max(abs(point.x),abs(point.y)) + point.z)
            return point
        }
        func mark(_ a: P, _ ar: Double, _ b: P, _ br: Double, _ material: Double = 1) {
            // Clip in 3D before projection. Otherwise a robe passing
            // behind the eye can stretch across the entire field of view.
            var p = orient(a), q = orient(b)
            let plane = 0.065-centre.z
            guard max(p.z,q.z)>plane else { return }
            var pr = ar, qr = br
            if min(p.z,q.z)<plane {
                let f = (plane-p.z)/(q.z-p.z)
                let end = p+(q-p)*f, radius = ar+(br-ar)*f
                if p.z<plane { p = end; pr = radius }
                else { q = end; qr = radius }
            }
            ink.append(project(p,pr,material))
            ink.append(project(q,qr,material))
        }
        func cloth(_ a: P, _ ar: Double, _ b: P, _ br: Double) {
            mark(a,ar,b,br,-1)
        }
        func crease(_ a: P, _ ar: Double, _ b: P, _ br: Double) {
            mark(a,ar,b,br,0)
        }
        func bone(_ origin: P, _ direction: P, _ length: Double) -> P {
            origin + simd_normalize(direction)*length
        }

        let hip = P.zero
        var waist = P(-0.22,0,0.023), shoulder = P(-0.49,0,-0.045)
        var neck = shoulder + P(-0.16,0,-0.025)
        var head = neck + P(-0.126,0,-0.018+0.022*sin(t*1.11))
        if let shape = actor?.shape {
            waist = shape.waist
            shoulder = shape.shoulder
            neck = shape.neck
            head = shape.head
        }
        func skull(_ p: P) -> P {
            if let shape = actor?.shape { return head+shape.headFrame.act(P(p.x,p.y,-p.z)) }
            return head+p
        }
        let profile = actor?.shape.profile
        let build = profile?.build ?? 1
        if let profile, let actor {
            let wind = actor.robe.chest.deflection
            let cinch = waist+0.030*wind
            let collar = shoulder+0.012*wind
            let across = actor.shape.spine.act(FallingFigure.y)
            let width = profile.waist+0.053-0.019*simd_length(wind)
            cloth(hip,profile.hips+0.061*build,cinch,width)
            cloth(cinch,width,collar,profile.shoulders*0.84+0.024)
            for sign in [-1.0,1.0] {
                let seam = cinch+across*(0.052*sign)
                let pleat = collar+across*(0.66*profile.shoulders*sign)
                crease(seam,0.007,pleat,0.001)
                crease(seam,0.005,hip+across*(0.10*sign),0.001)
            }
        } else {
            mark(hip,0.133,waist,0.111)
            mark(waist,0.115,shoulder,0.147)
        }
        cloth(shoulder,0.125,neck,0.063)
        mark(neck,0.054,head,0.098)
        mark(head,0.103,skull(P(-0.054,0,-0.035)),0.08)
        mark(skull(P(-0.063,0,0.038)),0.049,skull(P(-0.098,0,0.078)),0.012)
        if let actor, let profile {
            let hair = profile.hair
            let wind = actor.trail
            let root = skull(P(0.015,0,-0.085))
            if hair != .close {
                let radius = hair == .crop ? 0.087 : 0.118
                mark(skull(P(-0.044,0,-0.046)),radius,root,0.078)
            }
            if hair == .tied || hair == .loose || hair == .bob {
                let length = hair == .bob ? 0.19 : (hair == .tied ? 0.39 : 0.34)
                let count = hair == .tied ? 1 : 5
                for strand in 0..<count {
                    let k = Double(strand)-0.5*Double(count-1)
                    let phase = profile.phase+k*1.24
                    let a = root+actor.shape.headFrame.act(P(0,0.034*k,0))
                    let drift = P(0.036*sin(phase+6*t),0.039*cos(phase+4.3*t),0)
                    let b = a+wind*(0.56*length)+drift*0.52
                    let end = b+wind*(0.44*length)+drift+P(0,0.013*k,0)
                    mark(a,0.051,b,0.036)
                    mark(b,0.036,end,0.008)
                }
            } else if hair == .curls {
                for j in 0..<7 {
                    let theta = Double(j)*0.91
                    let p = skull(P(0.085*cos(theta),0.091*sin(theta),-0.067))
                    mark(p,0.049,p+0.03*wind,0.036)
                }
            }
        } else {
            for j in 0..<4 {
                let k = Double(j)
                mark(skull(P(-0.073+0.04*k,0,-0.076)),0.033,
                     skull(P(-0.090+0.051*k,0,-0.136-0.021*sin(8*t+2*k))),0.006)
            }
        }
        // The outside seams stay at the knees. Slack between them can
        // billow, with the free span limited by the length of the cloth.
        if let actor {
            let left = actor.shape.limbs[2], right = actor.shape.limbs[3]
            let robe = actor.robe
            var previous: P?
            for panel in 0...8 {
                let f = Double(panel)/8
                let start = left.root+(right.root-left.root)*f
                let knee = left.hinge+(right.hinge-left.hinge)*f
                let ankle = left.end+(right.end-left.end)*f
                let thigh = robe.thighL.deflection*(1-f)+robe.thighR.deflection*f
                let gust = robe.hemL.deflection*(1-f)+robe.hemR.deflection*f
                let slack = 4*f*(1-f)
                let ripple = sin(robe.phase-7*f)+0.41*sin(1.7*robe.phase+13*f)
                let bend = knee+thigh*(0.024+0.092*slack)
                let edge = (ankle-knee)*0.47+gust*(0.19+0.14*slack+0.052*ripple)
                let hem = bend+edge*min(1,0.235/max(0.01,simd_length(edge)))
                let tight = 0.097*build-0.012*simd_length(thigh)
                cloth(start,0.096*build,bend,tight)
                cloth(bend,tight,hem,0.064)
                if let previous { cloth(previous,0.065,hem,0.064) }
                if panel%2 == 1 {
                    let fold = bend+gust*(0.025*ripple)
                    crease(start+(bend-start)*0.16,0.001,fold,0.009)
                    crease(fold,0.009,hem,0.002)
                }
                previous = hem
            }
        }
        for d in [-1.0,1.0] {
            let beat = sin(0.77*t + d*1.7), reach = cos(0.52*t + d*1.4)
            let index = d<0 ? 0 : 1
            let armPose = actor?.shape.limbs[index]
            let legPose = actor?.shape.limbs[index+2]
            let socket = armPose?.root ?? (shoulder+P(0,0.153*d,0))
            let arm = d < 0 ? P(-0.49+0.27*beat,d,-0.33) : P(0.26+0.27*beat,d,0.13)
            let resting = d < 0 ? P(-1,-0.23,-0.48+0.38*reach) : P(0.88+0.41*reach,0.41,0.68)
            let elbow = armPose?.hinge ?? bone(socket,arm,0.314)
            let wrist = armPose?.end ?? bone(elbow,resting,0.264)
            let palm = armPose?.tip ?? bone(wrist,resting+P(0,0.15,0.23*sin(t*1.42)),0.109)
            cloth(shoulder,0.124,socket,0.079)
            if let actor {
                let wind = (d<0 ? actor.robe.left : actor.robe.right).deflection
                let forearm = simd_normalize(wrist-elbow)
                let slide = simd_dot(wind,forearm)
                let elbowCloth = elbow+wind*0.018
                let opening = elbow+(wrist-elbow)*(0.38+0.22*slide)
                let cuff = opening+(wind-forearm*slide)*0.047
                cloth(socket,0.10*build,elbowCloth,0.084*build)
                cloth(elbowCloth,0.084*build,cuff,0.093*build)
                crease(socket+(elbowCloth-socket)*0.32,0.001,elbowCloth,0.008)
                crease(elbowCloth,0.008,cuff,0.002)
                mark(opening,0.045,wrist,0.031)
            } else {
                mark(socket,0.08,elbow,0.05)
                mark(elbow,0.056,wrist,0.032)
            }
            mark(wrist,0.031,palm,0.039)
            if let g = actor?.gesture {
                let forearm = simd_normalize(wrist-elbow)
                let spread = 0.14 + 0.26*g.arm(d) + 0.17*g.reach
                let fan = simd_normalize(simd_cross(abs(forearm.z)<0.95 ? FallingFigure.z : FallingFigure.y,forearm))
                for j in 0..<4 {
                    let s = (Double(j)-1.5)*0.016
                    let base = palm+fan*s
                    let length = 0.081-0.008*abs(Double(j)-1)
                    mark(base,0.012,bone(base,forearm+fan*(s*spread*36),length),0.006)
                }
                mark(palm,0.022,bone(palm,fan*d+forearm*0.14,0.065),0.012)
            } else {
                mark(palm,0.035,bone(palm,resting,0.075),0.012)
                mark(palm,0.022,palm+P(-0.036,-0.056*d,0.016),0.011)
            }

            let pelvis = legPose?.root ?? hip+P(0,0.094*d,0)
            let thigh = P(1,d*(0.43+0.15*reach),0.24+0.12*beat)
            let shin = P(0.95+0.18*beat,d*(0.32+0.21*beat),
                         d < 0 ? -0.96+0.33*reach : -0.38+0.29*reach)
            let knee = legPose?.hinge ?? bone(pelvis,thigh,0.442)
            let ankle = legPose?.end ?? bone(knee,shin,0.44)
            let toe = legPose?.tip ?? bone(ankle,P(1,d*0.17,0.58+0.42*beat),0.174)
            cloth(hip,0.114,pelvis,0.096)
            cloth(pelvis,0.101*build,knee,0.064*build)
            let calf = knee*0.70 + ankle*0.30
            cloth(knee,0.064,calf,0.07)
            mark(calf,0.068,ankle,actor == nil ? 0.041 : 0.034)
            mark(ankle,actor == nil ? 0.054 : 0.042,toe,0.045)
            if actor == nil {
                let hem = waist+P(0.12,0.122*d,-0.142-0.030*sin(8.3*t+d))
                mark(waist,0.076,hem,0.013)
            }
        }
        v.index.w = UInt32(ink.count)
        return ink
    }

    private let pipeline: MTLRenderPipelineState
    private let foreground: MTLRenderPipelineState?
    private let bindings: MTLRenderPipelineState?
    private let traffic: Traffic?
    private var texture: MTLTexture?
    private let seed: UInt64


    func steer(_ input: Input) { traffic?.steer(input) }

    init(_ device: MTLDevice, seed: UInt64, firstPerson: Bool = false, pursuit: Bool = false) {
        self.traffic = firstPerson ? Traffic(seed:seed,mode:pursuit ? .pursuit : .roaming) : nil
        self.seed = seed
        let lib = try! device.makeLibrary(source: Self.source, options:nil)
        let p = MTLRenderPipelineDescriptor()
        p.colorAttachments[0].pixelFormat = .bgra8Unorm
        p.vertexFunction = lib.makeFunction(name:"libraryPage")
        p.fragmentFunction = lib.makeFunction(name:"libraryInk")
        pipeline = try! device.makeRenderPipelineState(descriptor:p)
        if firstPerson {
            p.vertexFunction = lib.makeFunction(name:"inkQuad")
            p.fragmentFunction = lib.makeFunction(name:"foregroundInk")
            let c = p.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            foreground = try! device.makeRenderPipelineState(descriptor:p)
            p.vertexFunction = lib.makeFunction(name:"loosePage")
            p.fragmentFunction = lib.makeFunction(name:"bindingInk")
            bindings = try! device.makeRenderPipelineState(descriptor:p)
        } else { foreground = nil; bindings = nil }
    }

    func encode(_ cb: MTLCommandBuffer, _ t: Double, _ w: Int, _ h: Int,
                into drawable: MTLTexture? = nil) -> MTLTexture {
        if drawable == nil && (texture?.width != w || texture?.height != h) {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,
                                                            width:w, height:h, mipmapped:false)
            d.usage = [.renderTarget,.shaderRead]
            d.storageMode = .private
            texture = cb.device.makeTexture(descriptor:d)!
        }
        let out = drawable ?? texture!
        var v = Self.view(t,w,h,seed)
        let people = traffic?.sample(t) ?? []
        let ink: [Ink]
        if let traffic {
            Self.eyes(t,w,h,&v,traffic.observer)
            let scale = Float(min(w,h))
            v.frame.x += scale*Float(0.048*tanh(traffic.sway.x*7))
            v.frame.y += scale*Float(0.048*tanh(traffic.sway.y*7))
            // The cover's silhouette buffer is free in the first-person view.
            v.down.w = Float(traffic.gaps.count)
            ink = traffic.gaps.isEmpty ? [.zero] : traffic.gaps
        } else {
            ink = Self.pose(t,view:&v)
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = out
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let e = cb.makeRenderCommandEncoder(descriptor:pass)!
        e.label = "The library chasm"
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&v,length:MemoryLayout<View>.stride,index:0)
        ink.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!,length:$0.count,index:1) }
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        if let traffic { drawForeground(traffic,w,h,v,e,people) }
        e.endEncoding()
        return out
    }
}

// First-person study. Both the shelves and the people use a single lens.
// The reader looks down as the world turns relative to their shoulders.
extension LibraryFall {
    // Down the shaft at the narrator's mean speed, with a smaller range of
    // voluntary motion than the struggling readers. Time is never stepped
    // from the last draw, so dropping a frame cannot change the trajectory.
    private static let viewer = Flight(mass:80.06,period:10,range:0.10)
    private static let viewerPhase = 4.2

    static func eyeSpeed(_ t: Double) -> Double {
        viewer.sample(t+viewerPhase).velocity
    }

    private static func eyes(_ t: Double, _ w: Int, _ h: Int, _ v: inout View, _ pose: Observer? = nil) {
        let eye = viewer.sample(t+viewerPhase)
        let observer = pose ?? Observer(heading:eye.angle.z)
        let shift = observer.eye
        let floors = (eye.depth-viewer.sample(viewerPhase).depth+shift.z)/storey
        v.index.x = UInt32(truncatingIfNeeded: Int64(floor(floors)))
        v.camera.z = Float(floors-floor(floors))
        let s = Double(min(w,h))
        // A sideways tumble can bring either gallery straight ahead or
        // put the vanishing point behind us. Transform the full eye ray.
        let lens = observer.gaze.inverse
        v.along = Ink(SIMD3<Float>(lens.act(-FallingFigure.y)),0)
        v.across = Ink(SIMD3<Float>(lens.act(FallingFigure.x)),0)
        v.down = Ink(SIMD3<Float>(lens.act(FallingFigure.z)),0)
        v.frame.x = Float(Double(w)*0.5 + s*0.47*eye.angle.x)
        v.frame.y = Float(Double(h)*0.46 + s*0.43*(eye.angle.y-0.04))
        v.camera.x = Float(shelves/2-shift.y)
        v.camera.y = Float(shift.x)
        v.camera.w = 0.78
        v.reader.x = 0
        v.reader.y = 0
    }

    private struct Traveller {
        let position: P
        let orientation: simd_quatd
        let shape: FallingFigure.Skeleton
        let robe: FallingFigure.Robe
        let trail: P
        let time, opacity: Double
        let gesture: Gesture
    }

    // Metres in the shaft frame, +z down. The flow deficit is behind
    // (above) the lower reader. The wake spreads and weakens with distance.
    // A coherent eddy advects past a follower instead of jittering each draw.
    private struct Wake {
        var air = 0.0
        var shove = P.zero
        var twist = P.zero
        mutating func add(offset r: P, area: Double, speed: Double, phase: Double) {
            guard r.z > 0 && r.z < 11 else { return }
            let width = 0.31+0.30*area+0.093*r.z
            let radial = (r.x*r.x+r.y*r.y)/(width*width)
            guard radial < 8 else { return }
            let strength = area*exp(-0.76*radial)*ease(0,0.46,r.z)*(1-ease(6,11,r.z))/(1+0.38*r.z)
            let u = phase-0.87*r.z
            let swirl = P(sin(u+0.8*r.x),cos(1.37*u+0.8*r.y),sin(0.65*u))
            air += strength*speed*(0.31+0.05*swirl.z)
            shove += strength*P(swirl.x,swirl.y,0)*2.6
            twist += strength*swirl*26.0
        }
    }

    private struct Ball {
        let p: P
        let radius: Double
        let part: FallingFigure.Part
    }

    // A short prediction for voluntary motion only. Facing someone or
    // reaching a gallery never generates a collision impulse by itself.
    private struct Approach {
        var weight = 0.0
        var toward = P.zero

        mutating func consider(_ distance: P, _ relative: P) {
            let closing = -simd_dot(distance,relative)
            guard closing>0, simd_length_squared(distance)<16 else { return }
            let lead = min(0.24,closing/max(0.01,simd_length_squared(relative)))
            let nearest = distance+relative*lead
            let amount = (1-ease(0.53,1.28,simd_length(nearest)))*ease(0,0.7,closing)
            if amount>weight {
                weight = amount
                toward = distance+relative*(0.67*lead)
            }
        }

        func arms(_ orientation: simd_quatd) -> SIMD2<Double> {
            let local = orientation.inverse.act(toward)
            let side = ease(-0.26,0.26,local.y)
            return SIMD2(1-side,side)*weight
        }
    }

    // The first-person rig and the full skeleton use the same time of
    // impact, friction cone and equal/opposite impulse at a contact.
    private protocol Participant {
        associatedtype Response
        var position: P { get set }
        var velocity: P { get }
        var centreOfMass: P { get }
        var mass: Double { get }
        func atContact(from old: Self, _ t: Double) -> Self
        func envelope() -> [Ball]
        func contactSpeed(_ r: P, _ part: FallingFigure.Part) -> P
        func loading(_ direction: P, _ r: P, _ part: FallingFigure.Part) -> (Response, Double)
        mutating func apply(_ response: Response, _ impulse: Double, closing: Double)
    }

    // Commit to one crossing. The slot and the stroke phase distinguish
    // tandem readers even as earlier bodies leave the simulation.
    private enum Target: Equatable {
        case viewer, searching, reader(Int,Double)
    }

    private struct Body: Participant {
        let birth: Int
        let phase, mass, diveAt: Double
        let stroke: Stroke
        let fallingPast: Bool
        var position, velocity: P
        var gesture: Gesture
        var figure: FallingFigure
        var tracking = 0.0
        var reflex = 0.0
        var sidestep = P.zero
        var target: Target?
        var bank = P.zero
        var noticed = false
        var centreOfMass: P { position }

        // Aim ahead in the plane of a predicted crossing. Keep the last
        // fraction of a second ballistic so a late dodge can work.
        mutating func pursue(_ tick: Int, _ others: [Body], _ viewer: Observer) {
            if target == .searching && (tick-birth)%12 == 0 {
                var best = Double.infinity
                for other in others {
                    let r = other.position-position, v = other.velocity-velocity
                    guard abs(v.z)>1.8 && abs(r.z)<32 else { continue }
                    let crossing = -r.z/v.z
                    guard crossing>0.65 && crossing<3.8 else { continue }
                    let miss = simd_length(r+v*crossing)
                    let cost = miss/crossing+0.28*crossing
                    if cost<best && miss<1.5*crossing*crossing {
                        best = cost
                        target = .reader(other.birth,other.phase)
                    }
                }
            }
            var aim = P.zero
            if let target {
                switch target {
                case .viewer:
                    aim = intercept(viewer.centreOfMass,viewer.velocity)
                case let .reader(slot,stroke):
                    if let peer = others.first(where: { $0.birth==slot && $0.phase==stroke }) {
                        aim = intercept(peer.position,peer.velocity)
                    } else { self.target = nil }
                case .searching: break
                }
            }
            bank += (aim-bank)*(1-exp(-Swarm.dt*9))
        }

        private mutating func intercept(_ point: P, _ speed: P) -> P {
            let r = point-position, v = speed-velocity
            guard abs(v.z)>0.8 else { return .zero }
            let t = -r.z/v.z
            if t<0.32 {
                if abs(r.z)<2 || simd_length_squared(bank)>0.01 { target = nil }
                return .zero
            }
            guard t<5.6 else { return .zero }
            let line = P(0.38*sin(4.1*phase),0.24*cos(2.7*phase),0)
            let miss = P(r.x+t*v.x,r.y+t*v.y,0)+line
            let correction = miss*(2.2/(t*t))
            return correction*(3.1/max(3.1,simd_length(correction)))
        }

        func atContact(from old: Self, _ t: Double) -> Self {
            var frame = self
            frame.position = old.position+(position-old.position)*t
            frame.figure = figure.atContact(from:old.figure,t)
            return frame
        }

        func contactSpeed(_ r: P, _ part: FallingFigure.Part) -> P {
            velocity+figure.speed(at:r,part:part)
        }

        func loading(_ direction: P, _ r: P, _ part: FallingFigure.Part) -> (FallingFigure.Response,Double) {
            let response = figure.response(direction,at:r,part:part)
            return (response,response.mobility/mass)
        }

        mutating func fly(age: Double, wake: Wake, eyeTravel: Double, dt: Double,
                          approach: Approach = Approach()) {
            var g = stroke.pose((age+phase)/stroke.period)
            if !fallingPast {
                g.left = 0.62+0.38*g.left
                g.right = 0.62+0.38*g.right
                g.leftLeg = 0.52+0.48*g.leftLeg
                g.rightLeg = 0.52+0.48*g.rightLeg
            }
            // During loss of control the joints are compliant. The arms
            // try to brake as muscle tone returns, before resuming a dive.
            let startled = ease(0,0.52,figure.loss)
            reflex += (startled-reflex)*(1-exp(-9*dt))
            g.dive = ease(diveAt,diveAt+1.22,age)*(1-reflex)
            g.left += (0.95-g.left)*reflex
            g.right += (0.89-g.right)*reflex
            g.left *= 1-g.dive
            g.right *= 1-g.dive
            g.leftLeg += (1-g.leftLeg)*g.dive
            g.rightLeg += (1-g.rightLeg)*g.dive
            g.look = (1-ease(2.2,7.5,simd_length(position)))*ease(-0.6,1.2,position.z)
            let aim = approach.arms(figure.orientation)*(1-figure.loss)
            let response = 1-exp(-dt*(approach.weight>0 ? 18 : 5))
            g.brace = gesture.brace+(aim-gesture.brace)*response
            gesture = g

            let air = velocity-P(0,0,min(wake.air,0.45*max(0,velocity.z)))
            let lean = simd_cross(FallingFigure.z,bank)*(0.11*mass*(1-figure.loss))
            let drag = figure.fly(g,through:air,mass:mass,wake:wake.twist+lean,dt:dt)
            let trim = (1-figure.loss)*P(tracking-0.28*velocity.x,-0.28*velocity.y,0)
            // After a close collision bank into clear air. Without this,
            // two readers at the same speed can stay pressed together.
            let steer = (1-figure.loss)*(sidestep+bank)
            sidestep *= exp(-dt/0.54)
            let acceleration = drag+wake.shove+trim+steer+P(0,0,FlightState.gravity)
            position += (velocity+0.5*acceleration*dt)*dt
            position.z -= eyeTravel
            velocity += acceleration*dt
        }

        // Sweep the actual articulated skeleton. The same hip-relative
        // endpoints are used by the pen strokes, wind and collision solver.
        func envelope() -> [Ball] {
            let s = figure.shape, q = figure.orientation
            var hull = [Ball]()
            hull.reserveCapacity(28)
            func add(_ p: P, _ radius: Double, _ part: FallingFigure.Part) {
                let scale = part == .head ? 1 : s.profile.build
                hull.append(Ball(p:position+q.act(p-s.centre),radius:radius*scale,part:part))
            }
            add(.zero,0.17,.pelvis)
            add(s.waist,0.15,.pelvis)
            add(s.shoulder,0.17,.chest)
            add(s.head,0.13,.head)
            for (i,l) in s.limbs.enumerated() {
                let arm = i<2
                let upper = FallingFigure.Part(chain:i+1,distal:false)
                let lower = FallingFigure.Part(chain:i+1,distal:true)
                add(l.root,arm ? 0.10 : 0.11,upper)
                add((l.root+l.hinge)*0.5,arm ? 0.09 : 0.12,upper)
                add(l.hinge,arm ? 0.075 : 0.10,upper)
                add((l.hinge+l.end)*0.5,arm ? 0.076 : 0.11,lower)
                add(l.end,arm ? 0.057 : 0.075,lower)
                add(l.tip,arm ? 0.081 : 0.076,lower)
            }
            return hull
        }

        mutating func apply(_ response: FallingFigure.Response, _ impulse: Double, closing: Double) {
            velocity += (impulse/mass)*response.direction
            figure.apply(response,impulse/mass,closing:closing)
            if abs(impulse)>0.15*mass { tracking = 0 }
        }

        // Contact with a fixed gallery.
        // Use the velocity of the actual point, including rotation and flex.
        mutating func deflect(at r: P, part: FallingFigure.Part, normal n: P) {
            let relative = contactSpeed(r,part)
            let closing = -simd_dot(relative,n)
            guard closing>0 else { return }
            let response = figure.response(n,at:r,part:part)
            let impulse = closing*mass/response.mobility
            apply(response,impulse,closing:closing)
            let slip = contactSpeed(r,part)
            let tangent = slip-simd_dot(slip,n)*n
            let speed = simd_length(tangent)
            if speed>1e-6 {
                let brake = figure.response(-tangent/speed,at:r,part:part)
                let friction = min(0.23*impulse,speed*mass/brake.mobility)
                apply(brake,friction,closing:0)
            }
        }

        mutating func strikeGallery(from old: Body, eyeDepth: Double, eyeTravel: Double) -> Gallery.Strike? {
            let wall = copysign(span/2,position.x), sign = copysign(1.0,wall)
            let before = old.envelope(), after = envelope()
            var events = [(Gallery.Hit, FallingFigure.Part)]()
            for (a,b) in zip(before,after) {
                guard max(a.p.x*sign,b.p.x*sign)+b.radius+Gallery.lip >= span/2 else { continue }
                let start = a.p+P(-wall,0,eyeDepth)
                let end = b.p+P(-wall,0,eyeDepth+eyeTravel)
                if let hit = Gallery.contact(start,end,b.radius) { events.append((hit,b.part)) }
            }
            guard !events.isEmpty else { return nil }
            events.sort { $0.0.time < $1.0.time }
            let end = position
            var strongest: Gallery.Strike?
            for (hit,part) in events {
                let centre = old.position+(end-old.position)*hit.time
                let r = hit.point+P(wall,0,-eyeDepth-hit.time*eyeTravel)-centre
                let previous = velocity
                let incoming = contactSpeed(r,part)
                deflect(at:r,part:part,normal:hit.normal)
                let impulse = mass*simd_dot(velocity-previous,hit.normal)
                if impulse > (strongest?.impulse ?? 0) {
                    strongest = Gallery.Strike(hit,wall,incoming,impulse)
                }
                position += (velocity-previous)*((1-hit.time)*Swarm.dt)
            }
            // Correct residual overlap separately from velocity. A hand
            // curling over a rail cannot pull the torso through the deck.
            let reach = after.reduce(0) { max($0,sign*($1.p.x-end.x)+$1.radius) }
            let lip = events[0].0.part.radius
            position.x -= sign*max(0,position.x*sign+reach+lip-span/2)
            return strongest
        }
    }

    private enum Gallery {
        static let height = 1.2192, spacing = 1.5, lip = 0.13
        enum Part {
            case deck, rail, post
            var radius: Double {
                switch self {
                case .deck: return lip
                case .rail: return 0.055
                case .post: return 0.026
                }
            }
        }
        struct Hit {
            let part: Part
            let time: Double
            let point, normal: P
        }
        // Both solvers report the point on the same fixed gallery. Its z
        // is absolute, independent of camera speed, heading or recoil.
        struct Strike {
            let part: Part
            let point, velocity: P
            let time, impulse: Double
            init(_ hit: Hit, _ wall: Double, _ velocity: P, _ impulse: Double) {
                part = hit.part
                point = hit.point + P(wall,0,0)
                time = hit.time
                self.velocity = velocity
                self.impulse = impulse
            }
        }

        // Local x is zero on the gallery edge. Floor zero and the 4 ft
        // railing follow the same vertical phase as libraryInk.
        static func contact(_ a: P, _ b: P, _ radius: Double) -> Hit? {
            let mid = (a+b)*0.5
            let floorZ = ((mid.z+0.5*height)/storey).rounded()*storey
            let top = floorZ-height
            var nearest: Hit?
            func sweep(_ part: Part, _ offset: P, _ step: P) {
                let r = radius+part.radius
                let c = simd_length_squared(offset)-r*r
                let d = simd_dot(offset,step), q = simd_length_squared(step)
                guard d<0, d*d >= q*c else { return }
                let time = c<=0 ? 0 : c/(sqrt(d*d-q*c)-d)
                guard time<=1 && time<(nearest?.time ?? 2) else { return }
                let centre = a+(b-a)*time
                if part == .post && (centre.z<top || centre.z>floorZ) { return }
                let n = simd_normalize(offset+step*time)
                nearest = Hit(part:part,time:time,point:centre-radius*n,normal:n)
            }
            let across = P(b.x-a.x,0,b.z-a.z)
            sweep(.deck,P(a.x,0,a.z-floorZ),across)
            sweep(.rail,P(a.x,0,a.z-top),across)
            let post = (mid.y-shelves/2).remainder(dividingBy:spacing)
            sweep(.post,P(a.x,a.y-mid.y+post,0),P(across.x,b.y-a.y,0))
            return nearest
        }
    }

    // The two stacks meet along their inner edge. The hinge moves relative
    // to the centre of mass as the boards open. Use the same half-angle
    // for pressure, swept contacts, gallery clearance and the ink drawing.
    private struct Binding {
        static let limit = 1.46
        var angle = 0.0, rate = 0.0
        var tear = 0.0
        var turn = 0.0, flutter = 0.0, bias = 0.0

        mutating func advance(_ dt: Double, age: Double, wind: P, seed: Double) {
            // The fore edge faces local +x. Air entering there pries the
            // covers apart. Air over the spine tends to fold them shut.
            let speed2 = simd_length_squared(wind)
            let air = wind/sqrt(64+speed2)
            let pressure = speed2/(80+speed2)
            let delay = 0.07 + 0.055*sin(3*seed)
            let lift = ease(delay,delay+0.10,age)*pressure
            let catchAir = max(0,min(1,0.77+0.73*air.x-0.23*abs(air.z)))
            let target = Self.limit*lift*catchAir
            let spring = 16+3*cos(seed)
            rate += ((target-angle)*spring*spring-1.45*spring*rate)*dt
            angle += rate*dt
            if angle<0 { angle=0; rate=max(0,-0.10*rate) }
            if angle>Self.limit { angle=Self.limit; rate=min(0,-0.15*rate) }
            // Pressure through the block biases the fan toward the lee
            // cover. Accumulate phase so changing airspeed never skips a turn.
            bias += (-air.z-bias)*(1-exp(-dt*15))
            flutter = pressure*(16+8*catchAir+4*sin(2*seed))
            turn += dt*flutter
        }

        func predicted(_ dt: Double) -> Double {
            min(Self.limit,max(0,angle+rate*dt))
        }
    }

    // A zero side is the single rigid block of a closed book. The local
    // y axis always runs down the spine.
    private struct Board {
        let side, c, s, offset, hinge: Double
        let half: P
        init(_ size: P, _ angle: Double, _ side: Double) {
            self.side = side
            c = cos(angle)
            s = sin(angle)*side
            half = P(0.5*size.x,0.5*size.y,(side==0 ? 0.5 : 0.25)*size.z)
            offset = half.x*s + side*half.z*c
            hinge = half.x*c - half.z*abs(s)
        }
        func inverse(_ p: P) -> P { P(c*p.x+s*p.z,p.y,c*p.z-s*p.x) }
        func local(_ p: P) -> P { inverse(p-P(0,0,offset)) }
        func direction(_ p: P) -> P { P(c*p.x-s*p.z,p.y,s*p.x+c*p.z) }
        func point(_ p: P) -> P { direction(p)+P(0,0,offset) }
        // Derivative of a contact point with respect to the half-angle.
        func sweep(_ p: P) -> P {
            let d = direction(p)
            return side*P(-d.z,0,d.x+hinge)
        }
    }

    // One pose for the ink on a bound leaf and for its release into free
    // flight. All coordinates here are relative to the tumbling book.
    private struct Leaf {
        let seed, wave, bend, theta, tilt: Double
        let half, spine, across, normal: P
        init(_ size: P, _ phase: Double, _ index: Int, _ angle: Double, _ turn: Double, _ bias: Double) {
            let u = Double(index)*0.4-1, t = turn+phase
            let ripple = 1.10*sin(t-1.03*u)+0.18*sin(1.67*t+2.33*u)
            tilt = tanh(1.85*u+1.13*bias+ripple)
            theta = angle*tilt
            seed = phase+Double(index+1)*2.41
            wave = t*1.28-1.91*u
            bend = size.x*0.095*angle*(1-tilt*tilt)
            half = P(size.x*0.4855,size.y*0.4815,0.00006)
            spine = P(-Board(size,angle,1).hinge,0,0)
            across = P(cos(theta),0,sin(theta))
            normal = P(-across.z,0,across.x)
        }

        // The vertex shader holds the remaining part of the gutter in
        // place. At the last stitch the whole sheet pivots about one corner.
        func peeling(_ progress: Double) -> (centre: P, facing: simd_quatd) {
            let end = Int(Float(seed))&1 == 0 ? 1.0 : -1.0
            let corner = spine+P(0,end*half.y,0)
            let rotation = simd_quatd(angle:-theta,axis:FallingFigure.y)
            let facing = rotation*simd_quatd(angle:end*0.23*progress,axis:FallingFigure.z)
            return (corner+facing.act(P(half.x,-end*half.y,0)),facing)
        }
    }

    // Paper and covers get their own flight clock when the binding fails.
    private struct Fragment {
        let book: Int
        var body: Piece
        var age = 0.0
        var wave, bend: Double

        mutating func advance(_ dt: Double) {
            age += dt
            body.fall(dt,age:age)
            guard body.kind == .leaf else { return }
            let pressure = min(1,simd_length(body.velocity)/12)
            wave += dt*(9+13*pressure)
            bend += (0.011+0.010*pressure-bend)*(1-exp(-12*dt))
        }
    }

    // Loose material lives in the shaft, even after the reader who set
    // it moving disappears. Local axes run across the cover, down its
    // length and through the page block. Units are metres and kilograms.
    private struct Piece {
        enum Kind: Int { case book, leaf, splinter, cover }
        let kind: Kind
        let size: P
        let mass, phase: Double
        var position, velocity, spin: P
        var orientation: simd_quatd
        var binding = Binding()

        // Half of the flexible bindings have a weak inner leaf. Use an
        // existing seeded value, leaving the rest of the traffic untouched.
        var weakLeaf: Int? {
            let slot = Int(phase*8/Double.pi)
            return slot&1 == 0 ? 1+(slot/2)%4 : nil
        }

        func leaf(_ index: Int) -> Leaf {
            Leaf(size,phase,index,binding.angle,binding.turn,binding.bias)
        }

        // One quarter of the flexible bindings have a weak spine, distinct
        // from those with a single weak leaf. Load rises with exposed area.
        var spineFails: Bool {
            guard binding.angle>0.62, phase>=Double.pi, weakLeaf==nil else { return false }
            let wind = sin(binding.angle)*simd_length(velocity)
            return wind > 17+2*cos(5*phase)
        }

        func comeApart(_ old: Piece, _ index: Int, _ dt: Double) -> [Fragment] {
            let pairs = 6+Int(phase*17)%7
            var parts = [Fragment]()
            parts.reserveCapacity(8+2*pairs)
            // Rotate the captured volume's velocity field into each piece.
            // Paper fans out in both directions, while the stiff boards
            // keep most of the book's speed and carry the hinge motion.
            func release(_ kind: Kind, _ centre: P, _ facing: simd_quatd, _ dimensions: P,
                         _ seed: Double, _ motion: P, _ turn: P, _ wave: Double, _ bend: Double) {
                let v = simd_cross(spin,centre)+motion
                var body = Piece(kind:kind,size:dimensions,mass:kind == .leaf ? 0.004 : 0.13,phase:seed,
                    position:position+orientation.act(centre),velocity:velocity+orientation.act(v),
                    spin:facing.inverse.act(spin+turn),orientation:orientation*facing)
                body.contain()
                parts.append(Fragment(book:index,body:body,wave:wave,bend:bend))
            }
            let y = FallingFigure.y, x = FallingFigure.x
            let kick = min(6,0.17*simd_length(velocity))
            for side in [-1.0,1.0] {
                let b = Board(size,binding.angle,side)
                let rotation = simd_quatd(angle:-side*binding.angle,axis:y)
                let facing = side>0 ? rotation : rotation*simd_quatd(angle:Double.pi,axis:x)
                let centre = P(0,0,b.offset)+b.direction(P(0,0,side*(b.half.z-0.002)))
                let motion = b.sweep(.zero)*binding.rate+P(-0.45,0,side*1.7)
                release(.cover,centre,facing,P(size.x,size.y,0.004),phase,motion,
                        P(0,-side*(binding.rate+3),side),0,0)
            }
            // Preserve the six printed leaves the viewer was just watching.
            // Their velocity includes the last step of the turning wave.
            for i in 0..<6 {
                let page = leaf(i), last = old.leaf(i)
                let centre = page.spine+page.across*page.half.x
                let sweep = (centre-last.spine-last.across*last.half.x)/dt
                let angle = Double(i)*2.40+phase
                let fan = P(cos(angle),sin(angle),page.tilt)*kick
                release(.leaf,centre,simd_quatd(angle:-page.theta,axis:y),page.half*2,page.seed,
                        sweep+fan,y*((last.theta-page.theta)/dt)+fan,page.wave,page.bend)
            }
            // Sample both remaining page blocks in pairs. A different
            // launch angle and curl per sheet keep the spray irregular.
            for i in 0..<pairs {
                let u = (Double(i)+0.5)/Double(pairs)
                let a = phase+Double(i)*2.40
                let fan = P(cos(a),sin(a),0.8*sin(3*a))*(kick*(0.52+0.98*u))
                for side in [-1.0,1.0] {
                    let b = Board(size,binding.angle,side)
                    let offset = P(0,0,side*((2*b.half.z-0.004)*u-b.half.z))
                    let turn = P(4*cos(a),-binding.rate+7*sin(a),5*cos(2*a))*side
                    let seed = phase+20+Double(i)*2+side*0.5
                    release(.leaf,b.point(offset),simd_quatd(angle:-side*binding.angle,axis:y),
                            P(size.x*0.971,size.y*0.963,0.00012),seed,
                            b.sweep(offset)*binding.rate+side*fan,turn,seed,0.001)
                }
            }
            return parts
        }

        mutating func pullPage(_ old: Piece, _ index: Int, _ age: Double, _ dt: Double) -> Fragment? {
            guard binding.tear<1, binding.angle>0.22, let page = weakLeaf else { return nil }
            let now = leaf(page)
            let air = orientation.inverse.act(velocity)
            let flow = simd_dot(air,now.normal)
            let exposure = (1-now.tilt*now.tilt)*sin(binding.angle)
            let load = (flow*flow+0.12*air.x*air.x)*exposure
            if binding.tear==0 {
                guard age>0.20+0.10*cos(4.7*phase), load>35+14*sin(3*phase) else { return nil }
            }
            let speed = (2.7+4.8*ease(8,210,load))*ease(0.22,0.50,binding.angle)
            binding.tear = min(1,binding.tear+dt*speed)
            guard binding.tear==1 else { return nil }

            let last = old.leaf(page).peeling(old.binding.tear)
            let free = now.peeling(1)
            let offsetSpeed = simd_cross(spin,free.centre)+(free.centre-last.centre)/dt
            let turn = (last.facing.inverse*free.facing).imag*(2/dt)
            let paper = Piece(kind:.leaf,size:now.half*2,mass:0.004,phase:now.seed,
                              position:position+orientation.act(free.centre),
                              velocity:velocity+orientation.act(offsetSpeed),
                              spin:free.facing.inverse.act(spin)+turn,orientation:orientation*free.facing)
            return Fragment(book:index,body:paper,wave:now.wave,bend:now.bend)
        }

        // Sweep each joint sphere in the moving cover's local frame. The
        // closest point on the box distinguishes a flat hit from a corner.
        mutating func strike<B: Participant>(_ reader: inout B, from before: B, old: Piece,
                                             depth: Double, travel: Double) -> Bool {
            let start = old.position-P(0,0,depth)
            let end = position-P(0,0,depth+travel)
            let a = before.envelope(), b = reader.envelope()
            var first = 2.0, surface = P.zero, normal = P.zero, sweep = P.zero
            var part = FallingFigure.Part.pelvis
            let hinged = binding.angle>0 || old.binding.angle>0
            let inv0 = old.orientation.inverse, inv1 = orientation.inverse
            for panel in 0..<(hinged ? 2 : 1) {
                let side = hinged ? (panel==0 ? -1.0 : 1.0) : 0.0
                let from = Board(size,old.binding.angle,side), to = Board(size,binding.angle,side)
                let h = to.half
                for i in a.indices {
                    let lo = from.local(inv0.act(a[i].p-start))
                    let hi = to.local(inv1.act(b[i].p-end))
                    let step = hi-lo, r = b[i].radius
                    let limit = h+r
                    let gap = simd_max(simd_min(lo,hi),-simd_max(lo,hi))-limit
                    if gap.x>0 || gap.y>0 || gap.z>0 { continue }
                    var t = 0.0
                    for _ in 0..<8 {
                        guard t<=1 && t<first else { break }
                        let p = lo+step*t
                        let face = simd_clamp(p,-h,h)
                        let delta = p-face, distance = simd_length(delta)
                        let dir = distance>1e-8 ? delta/distance : -step/max(1e-8,simd_length(step))
                        let approach = -simd_dot(step,dir)
                        guard approach>0 else { break }
                        if distance-r<0.00001 {
                            first = t
                            let angle = old.binding.angle+(binding.angle-old.binding.angle)*t
                            let board = Board(size,angle,side)
                            surface = board.point(face)
                            normal = board.direction(dir)
                            sweep = board.sweep(face)
                            part = b[i].part
                            break
                        }
                        t += (distance-r)/approach
                    }
                }
            }
            guard first<=1 else { return false }
            let pose = reader.atContact(from:before,first)
            let q = simd_slerp(old.orientation,orientation,first)
            let n = q.act(normal)
            let point = start+(end-start)*first+q.act(surface)
            let lever = point-pose.centreOfMass
            let incoming = velocity+q.act(simd_cross(spin,surface)+sweep*binding.rate)
            let closing = simd_dot(incoming-pose.contactSpeed(lever,part),n)
            guard closing>0 else { return false }
            let (response,mobility) = pose.loading(n,lever,part)
            var squared = size*size
            if hinged {
                // Second moments of the two half blocks about their common centre.
                let board = Board(size,binding.angle,1)
                let xx = size.x*size.x, zz = size.z*size.z*0.25
                squared.x = xx*board.c*board.c + zz*board.s*board.s
                squared.z = xx*board.s*board.s + zz*board.c*board.c + 12*board.offset*board.offset
            }
            let inertia = (P(repeating:squared.x+squared.y+squared.z)-squared)*(mass/12)
            let moment = simd_cross(surface,normal)
            let leverArm = simd_dot(sweep,normal)
            let hingeInertia = mass*size.x*size.x/3
            let free = 1/mass+simd_dot(moment,moment/inertia)+leverArm*leverArm/hingeInertia
            let impulse = 1.09*closing/(free+mobility)
            reader.apply(response,impulse,closing:closing)
            let change = n*(impulse/mass)
            velocity -= change
            position -= change*((1-first)*Swarm.dt)
            spin -= (moment/inertia)*impulse
            if hinged {
                binding.rate = min(14,max(-14,binding.rate-leverArm*impulse/hingeInertia))
            }
            // Flex in the binding dissipates the fastest edge spins.
            spin *= min(1,37/max(1,simd_length(spin)))
            contain()
            return true
        }

        mutating func fall(_ dt: Double, age: Double) {
            let before = velocity
            let v = orientation.inverse.act(before+P(0,0,FlightState.gravity*dt))
            // A broadside sheet brakes much faster than an edge-on book.
            // Integrate quadratic drag per face without reversing velocity
            // on the first step of a fast, very light sheet.
            var area = P(size.y*size.z,size.x*size.z,size.x*size.y)
            // The lighter bindings can yield. Reuse the seeded mass so
            // choosing a book never consumes another scene random number.
            if kind == .book && mass<0.87 {
                binding.advance(dt,age:age,wind:v,seed:phase)
                let c = cos(binding.angle), s = sin(binding.angle)
                area.x = size.y*(size.z*c+2*size.x*s)
                area.z = size.y*(size.x*c+0.5*size.z*s)
            }
            let drag = area*simd_abs(v)*(0.5*FlightState.density*1.15*dt/mass)
            velocity = orientation.act(v/(1+drag))
            position += (before+velocity)*(0.5*dt)
            if kind == .leaf {
                let flutter = P(5*sin(age*11+phase),8*cos(age*7+phase),1.8)
                spin += (flutter-spin)*(1-exp(-dt*6))
            } else {
                spin *= exp(-dt*(0.12+0.009*simd_length(v)))
            }
            orientation = simd_normalize(orientation*FallingFigure.rotation(spin*dt))
            contain()
        }

        mutating func contain() {
            // Clip the oriented support point to the gallery face. A
            // returning book can glance off it, never seed another spill.
            if abs(position.x)>span/2-0.25 {
                let normal = P(copysign(1.0,position.x),0,0)
                let axis = orientation.inverse.act(normal)
                var reach = 0.5*simd_dot(simd_abs(axis),size)
                if binding.angle>0 {
                    reach = 0
                    for side in [-1.0,1.0] {
                        let b = Board(size,binding.angle,side)
                        let d = b.inverse(axis)
                        reach = max(reach,axis.z*b.offset+simd_dot(simd_abs(d),b.half))
                    }
                }
                if abs(position.x)+reach>span/2 {
                    position.x = normal.x*(span/2-reach)
                    if velocity.x*normal.x>0 {
                        velocity.x *= -0.23
                        velocity.z *= 0.89
                        spin *= -0.65
                    }
                }
            }
        }
    }

    private struct Spill {
        let side, aisle: Double
        let story, count, birth: Int
        var age = 0.0
        var pieces = [Piece]()
        var torn = [Fragment]()
        // Retain the slot after the fragments expire so that the original
        // never reappears or hits a reader. Only one burst per shelf strike.
        var broken: Int?
        var burst = [Fragment]()

        static func story(_ strike: Gallery.Strike) -> Int {
            Int(((strike.point.z+0.5*Gallery.height)/storey).rounded())-1
        }

        func samePatch(_ wall: Double, _ floor: Int, _ y: Double) -> Bool {
            side*wall>0 && story==floor && abs(aisle-y)<0.45
        }

        func sameRelease(_ other: Spill) -> Bool {
            birth==other.birth && (inFlight ? other.inFlight : samePatch(other.side,other.story,other.aisle))
                && count==other.count && pieces.count==other.pieces.count
        }

        // A lone book already in the gulf has no local shelf opening.
        var inFlight: Bool { side==0 }

        init(book: Piece, tick: Int) {
            side = 0
            story = 0
            aisle = book.position.y
            birth = tick
            count = 1
            pieces = [book]
        }

        init(_ strike: Gallery.Strike, seed: UInt64, tick: Int) {
            birth = tick
            side = copysign(1.0,strike.point.x)
            aisle = strike.point.y
            story = Self.story(strike)
            // A separate stream of random numbers keeps the trajectories
            // and arrivals of readers identical with or without the spill.
            var key = seed ^ UInt64(truncatingIfNeeded:tick) &* 0xd1b54a32d192ed03
            key ^= UInt64(truncatingIfNeeded:story) &* 0x9e3779b97f4a7c15
            func random() -> Double {
                key = key &* 6364136223846793005 &+ 1442695040888963407
                return Double(key >> 11)*0x1p-53
            }
            let strength = sqrt(strike.impulse/(strike.impulse+120))
            count = 1+Int(strength*4.6)
            let leaves = 1+Int(strength*3.8)
            let chips = 2+Int(strength*5)
            let inward = -side
            let down = max(0,min(68,strike.velocity.z))
            let along = min(5,max(-5,strike.velocity.y*0.48))
            for i in 0..<(count+leaves+chips) {
                let kind: Piece.Kind = i<count ? .book : i<count+leaves ? .leaf : .splinter
                let size: P, mass: Double, carried: Double
                switch kind {
                case .book, .cover:
                    size = P(0.184,0.267,0.0381)
                    mass = 0.78+0.21*random()
                    // The volume caught directly by the limb travels with
                    // it briefly. Its neighbours spill more slowly.
                    carried = i==0 ? 0.84+0.14*random() : 0.15+0.61*random()
                case .leaf:
                    size = P(0.17,0.25,0.00012)
                    mass = 0.004
                    carried = 0.27+0.45*random()
                case .splinter:
                    size = P(0.009+0.023*random(),0.045+0.125*random(),0.012)
                    mass = 580*size.x*size.y*size.z
                    carried = 0.12+0.74*random()
                }
                let phase = random()*2*Double.pi
                let fan = kind == .book ? (Double(i)-Double(count-1)*0.5)*size.z : (random()-0.5)*0.23
                let position = P(side*(span/2-0.17),aisle+fan,strike.point.z-0.08*random())
                let spread = (0.8+5*strength)*(kind == .splinter ? 1.45 : 1)
                let kick = spread*(0.32+0.85*random()) + min(2.0,abs(strike.velocity.x)*0.46)
                let velocity = P(inward*kick,along+spread*(random()-0.5)+13*fan,down*carried*strength)
                let spin = P(random()-0.5,random()-0.5,random()-0.5)*(5+17*strength)
                let tilt = simd_quatd(angle:Double.pi/2,axis:FallingFigure.x)
                let q = tilt*FallingFigure.rotation(spin*(kind == .book ? 0.012 : 0.15))
                pieces.append(Piece(kind:kind,size:size,mass:mass,phase:phase,position:position,
                                    velocity:velocity,spin:spin,orientation:q))
            }
            advance((1-strike.time)*Swarm.dt)
        }

        mutating func advance(_ dt: Double) {
            age += dt
            if age>=6 && pieces.count>count { pieces.removeLast(pieces.count-count) }
            for i in pieces.indices { pieces[i].fall(dt,age:age) }
        }
    }

    private struct Contact {
        let time, depth: Double
        let point, normal: P
        let first, second: FallingFigure.Part
    }

    // Solve relative motion, including the path between the two poses.
    // Choose the earliest time of impact. For existing overlaps prioritize
    // the deepest pair and split positional correction by inverse mass.
    private static func contact<B: Participant>(_ a: Body, _ b: B, from old: (Body,B)?) -> Contact? {
        guard simd_distance_squared(a.position,b.position) < 7.84 else { return nil }
        let ha = a.envelope(), hb = b.envelope()
        let previousA = old?.0.envelope() ?? ha, previousB = old?.1.envelope() ?? hb
        var hit: Contact?
        for i in ha.indices { for j in hb.indices {
            let x = ha[i], y = hb[j]
            let start = previousB[j].p-previousA[i].p
            let end = y.p-x.p, step = end-start
            let radius = x.radius+y.radius
            let c = simd_length_squared(start)-radius*radius
            var t = 0.0
            if c>0 {
                let d = simd_dot(start,step), q = simd_length_squared(step)
                guard d<0 && d*d>=q*c else { continue }
                t = c/(sqrt(d*d-q*c)-d)
            }
            guard t<=1 && t<=(hit?.time ?? 1) else { continue }
            let delta = start+step*t
            let dist = simd_length(delta)
            let axis = dist>1e-9 ? delta : -step
            guard simd_length_squared(axis)>1e-18 else { continue }
            let n = simd_normalize(axis)
            let overlap = max(0,radius-simd_dot(end,n))
            if let best = hit, t==best.time && overlap<=best.depth { continue }
            // The surfaces coincide at first touch. For an existing
            // overlap, use their midpoint so both impulses act there.
            let aPoint = previousA[i].p+(x.p-previousA[i].p)*t+n*x.radius
            let bPoint = previousB[j].p+(y.p-previousB[j].p)*t-n*y.radius
            hit = Contact(time:t,depth:overlap,point:(aPoint+bPoint)*0.5,normal:n,first:x.part,second:y.part)
        }}
        return hit
    }

    @discardableResult
    private static func collide<B: Participant>(_ a: inout Body, _ b: inout B, from old: (Body,B)? = nil) -> Bool {
        guard let hit = contact(a,b,from:old) else { return false }
        var x = old.map { a.atContact(from:$0.0,hit.time) } ?? a
        var y = old.map { b.atContact(from:$0.1,hit.time) } ?? b
        let normal = hit.normal, first = hit.first, second = hit.second
        let ra = hit.point-x.centreOfMass, rb = hit.point-y.centreOfMass
        let va = x.contactSpeed(ra,first)
        let vb = y.contactSpeed(rb,second)
        let closing = simd_dot(va-vb,normal)
        if closing>0 {
            let (left,ma) = x.loading(-normal,ra,first)
            let (right,mb) = y.loading(normal,rb,second)
            let impulse = closing/(ma+mb)
            // Measure residual slip in the same impact pose after the
            // normal impulse. Only the real bodies retain the result.
            x.apply(left,impulse,closing:closing)
            y.apply(right,impulse,closing:closing)
            let slip = x.contactSpeed(ra,first)-y.contactSpeed(rb,second)
            let tangent = slip-normal*simd_dot(slip,normal)
            let speed = simd_length(tangent)
            if speed>1e-6 {
                let along = tangent/speed
                let (slideA,sa) = x.loading(-along,ra,first)
                let (slideB,sb) = y.loading(along,rb,second)
                // Friction at an off-centre point also changes its normal
                // speed. Solve both components together at zero restitution
                // so the sliding correction does not add a rebound.
                let cross = simd_dot(va-vb-slip,along)/impulse
                let limit = 0.20*closing/max(1e-9,ma+mb+0.20*cross)
                let friction = min(limit,speed/max(1e-9,sa+sb-cross*cross/(ma+mb)))
                let compression = max(0,(closing-cross*friction)/(ma+mb))
                a.apply(left,compression,closing:closing)
                b.apply(right,compression,closing:closing)
                a.apply(slideA,friction,closing:0)
                b.apply(slideB,friction,closing:0)
            } else {
                a.apply(left,impulse,closing:closing)
                b.apply(right,impulse,closing:closing)
            }
        }
        let correction = normal*(hit.depth/(1/a.mass+1/b.mass))
        a.position -= correction/a.mass
        b.position += correction/b.mass
        return closing>0.15
    }

    // The viewer's drift is measured against the undisturbed flight.
    // Restoring forces act over time, never in the contact solve.
    private struct Spring {
        var offset = P.zero, rate = P.zero

        mutating func advance(_ dt: Double, _ frequency: Double, toward target: P = .zero) {
            let k = frequency*frequency
            rate += (target-offset)*(dt*k)
            rate /= 1+dt*(2*frequency+dt*k)
            offset += rate*dt
        }

        func blended(_ b: Spring, _ f: Double, _ dt: Double) -> Spring {
            let v = rate+(b.rate-rate)*f
            return Spring(offset:offset+(b.offset-offset)*f+v*dt,rate:v)
        }
    }

    // Geometry shared by the palm and forearm sweeps and the ink drawing.
    // A hand that has been knocked aside leaves the collision path too.
    private struct Hand {
        let wrist, along, outer, above, arm: P
        let wave, reach, curl: Double

        init(_ sign: Double, _ t: Double, _ shift: P) {
            let g = viewer.stroke.pose((t+viewerPhase)/viewer.stroke.period)
            let phase = sign > 0 ? 1.3 : 4.78
            wave = (g.arm(sign)-0.70)*12
            reach = ease(0,0.085,-shift.y)
            curl = ease(0.009,0.10,simd_length(shift)*0.44-shift.z)
            let bend = 0.26+0.19*sin(0.92*t+phase)+0.06*sin(2.1*t-sign)+0.54*curl
            let angle = 0.245-0.17*reach+0.17*cos(0.71*t+phase)+0.051*sin(t*2.31+phase)
            let wind = 0.18*wave+0.068*cos(t*5.1+phase)+2.7*shift.x
            let rest = P(sign*(0.298+0.035*wave+0.014*sin(t*0.41)),
                         0.286+0.028*cos(t*1.12+phase)+0.008*sin(t*3.2+sign),
                         0.537+0.024*sin(t*1.54+sign))
            let travel = shift/sqrt(1+simd_length_squared(shift)/0.0324)
            wrist = rest+travel
            let flat = P(-sign*sin(angle),-cos(angle),0)
            let across = P(sign*cos(angle),-sin(angle),0)
            along = flat*cos(bend)+P(0,0,sin(bend))
            let back = flat*sin(bend)-P(0,0,cos(bend))
            outer = across*cos(wind)+back*sin(wind)
            above = back*cos(wind)-across*sin(wind)
            arm = simd_normalize(P(sign*0.44,0.78,-0.45)-travel*2.4)
        }
    }

    // The observer's local axes point right, toward the feet and through
    // the eyes. Keep angular momentum in shaft coordinates. An upward
    // impulse at the left hand rolls the body about its long axis.
    private struct Spin {
        static let inertia = P(15,7,16) // kg m² in the body frame
        var offset = simd_quatd(real:1,imag:.zero)
        var momentum = P.zero

        static func velocity(_ angular: P, at q: simd_quatd) -> P {
            q.act(q.inverse.act(angular)/inertia)
        }

        // Integrate the pressure at paired points across the arms, along
        // the trunk/legs and through the depth of the body. Effective CdA
        // (m²) is different side-on, head-first and face-on. The two ends
        // of a rotating body see different air even in a uniform flow.
        static let area = P(0.43,0.25,0.64)
        static func airLoad(through v: P, turning w: P, reach: Double) -> (force: P, torque: P) {
            var force = P.zero, torque = P.zero
            func pair(_ arm: P, _ share: Double) {
                let speed = simd_cross(w,arm)
                let a = v+speed, b = v-speed
                let k: Double = -0.25*FlightState.density*share
                let front: P = (area*a)*(k*simd_length(a))
                let back: P = (area*b)*(k*simd_length(b))
                force += front+back
                torque += simd_cross(arm,front-back)
            }
            pair(P(reach,0,0),0.38)
            pair(P(0,0.46,0),0.54)
            pair(P(0,0,0.13),0.08)
            return (force,torque)
        }

        mutating func advance(_ dt: Double, at q: simd_quatd, torque: P, authority: Double, trim: P) {
            let omega = Self.velocity(momentum,at:q)
            let rate = simd_length(omega)
            let control = authority*(1-ease(0.65,2.5,rate))
            let braking = authority*(0.24+0.042*rate)+5.65*control
            // The sine of the angular error is continuous through a half
            // turn and gives the same restoring torque for q and -q.
            let relative = offset*FallingFigure.rotation(-trim)
            let error = relative.imag*(2*relative.real)
            let righting = q.act(Self.inertia*q.inverse.act(error))*(10*control)
            let next = (momentum+dt*(torque-righting))/(1+dt*braking)
            let half = FallingFigure.rotation(omega*(0.5*dt))*q
            let mid = Self.velocity((momentum+next)*0.5,at:half)
            offset = simd_normalize(FallingFigure.rotation(mid*dt)*offset)
            momentum = next
        }

        func blended(_ b: Spin, _ f: Double, _ dt: Double, _ neutral: simd_quatd) -> Spin {
            let q = f == 0 ? offset : simd_slerp(offset,b.offset,f)
            let angular = momentum+(b.momentum-momentum)*f
            let step = Self.velocity(angular,at:q*neutral)*dt
            return Spin(offset:simd_normalize(FallingFigure.rotation(step)*q),momentum:angular)
        }
    }

    enum Input: UInt32 { case dive = 1, left, right }
    private enum Mode { case straight, roaming, pursuit }

    // A pilot asks for a course and a posture. Flight and contact forces
    // still determine the velocity, the actual route and any impact.
    private struct Pilot {
        var heading = 0.0, tuck = 0.0
        var destination = P.zero, side = P.zero
        var until = 0.0, ready = 0.0, clearWall = 0.0
        var dodges = 0, dives = 0
        var manualBank = P.zero
        var bankUntil = 0.0

        mutating func command(_ input: Input, _ viewer: Observer) {
            switch input {
            case .dive:
                until = viewer.time+1.9
                ready = until+3.5
                side = .zero
            case .left, .right:
                let axis = viewer.gaze.act(FallingFigure.x)
                manualBank = P(axis.x,axis.y,0)*(input == .left ? -1.0 : 1.0)
                bankUntil = viewer.time+1.45
            }
        }

        mutating func steer(_ t: Double, _ dt: Double, phase: Double, viewer: Observer, bodies: [Body]) {
            heading = 0.064*t+0.88*sin(0.18*t+phase)+0.56*sin(0.091*t)
            // Long traverses, with enough crosswind to sometimes reach
            // a gallery. After a strike actively work back into open air.
            let x = 12.9*sin(0.119*t+phase)+2.95*sin(0.057*t-0.5*phase)
            destination = P(x,3.4*sin(0.15*t+phase),0)
            let clear = ease(0,4,clearWall-t)*ease(0,1.6,t+7-clearWall)
            destination.x *= 1-0.72*clear
            let nudge = ease(0,0.8,bankUntil-t)*ease(0,0.38,t+1.45-bankUntil)
            destination += manualBank*(2.5*nudge)
            let stable = viewer.recovery.loss<0.13 && viewer.rotation.act(FallingFigure.z).z>0.74
            if !stable { until = min(t,until) }
            if stable && t>=ready && t>0 {
                // Only react to a visible closing pass. Pick one side
                // once and commit, even if the other reader changes course.
                var soonest = 1.42
                for body in bodies where body.noticed {
                    let r = body.position-viewer.centreOfMass, v = body.velocity-viewer.velocity
                    guard v.z < -1.2 && r.z>0 && r.z<25 else { continue }
                    let eta = -r.z/v.z
                    guard eta>0.46 && eta<soonest else { continue }
                    let p = viewer.gaze.inverse.act(body.position-viewer.eye)
                    guard abs(p.x)<p.z && abs(p.y)<0.62*p.z else { continue }
                    let miss = r+v*eta
                    guard simd_length_squared(miss)<1.7 else { continue }
                    let escape = P(-miss.x,-miss.y,0)
                    side = simd_length(escape)>0.1 ? simd_normalize(escape) : viewer.neutral.act(FallingFigure.x)
                    soonest = eta
                }
                if soonest<1.42 {
                    until = t+soonest+0.13
                    ready = until+4
                    dodges += 1
                } else if sin(0.29*t+phase)>0.999 {
                    // Occasionally dive voluntarily, even in clear air.
                    side = .zero
                    until = t+1.65
                    ready = until+4
                    dives += 1
                }
            }
            let goal = t<until ? 1.0 : 0.0
            tuck += (goal-tuck)*(1-exp(-dt*(goal>tuck ? 6 : 3)))
        }
    }

    // The eye, hands and swept contact volumes rotate about the same centre.
    private struct Observer: Participant {
        let mass = 80.06
        var time = 0.0, heading = 0.0, descent = LibraryFall.speed
        var drift = Spring(), left = Spring(), right = Spring()
        var neck = Spring()
        var cuffL = Spring(), cuffR = Spring()
        var spin = Spin()
        var recovery = ImpactRecovery()
        var tension = SIMD2<Double>(repeating:0.18)
        var support = 1.0
        var position: P {
            get { drift.offset }
            set { drift.offset = newValue }
        }
        var velocity: P { drift.rate+P(0,0,descent) }
        var neutral: simd_quatd { simd_quatd(angle:heading,axis:FallingFigure.z) }
        var rotation: simd_quatd { spin.offset*neutral }
        var gaze: simd_quatd { rotation*FallingFigure.rotation(neck.offset) }
        var omega: P { Spin.velocity(spin.momentum,at:rotation) }
        // Anatomical centre relative to the eyes in the downward-facing pose.
        static let centre = P(0,0.46,-0.085)
        var centreOfMass: P { position+neutral.act(Self.centre) }
        var eye: P { centreOfMass-rotation.act(Self.centre) }

        func atContact(from old: Self, _ t: Double) -> Self {
            var frame = self
            frame.heading = old.heading+(heading-old.heading)*t
            frame.spin.offset = simd_slerp(old.spin.offset,spin.offset,t)
            frame.tension = old.tension+(tension-old.tension)*t
            frame.position = old.centreOfMass+(centreOfMass-old.centreOfMass)*t-frame.neutral.act(Self.centre)
            return frame
        }

        func hand(_ sign: Double) -> Hand {
            Hand(sign,time,sign<0 ? left.offset : right.offset)
        }

        func envelope() -> [Ball] {
            var hull = [Ball]()
            hull.reserveCapacity(20)
            let q = rotation, origin = eye
            func add(_ p: P, _ radius: Double, _ part: FallingFigure.Part) {
                hull.append(Ball(p:origin+q.act(p),radius:radius,part:part))
            }
            add(P(0,0,-0.06),0.135,.head)
            add(P(0,0.22,-0.09),0.19,.chest)
            add(P(0,0.46,-0.09),0.17,.chest)
            add(P(0,0.68,-0.10),0.17,.pelvis)
            for sign in [-1.0,1.0] {
                let h = hand(sign)
                let upper = FallingFigure.Part(chain:sign<0 ? 1 : 2,distal:false)
                let lower = FallingFigure.Part(chain:upper.chain,distal:true)
                let elbow = h.wrist+h.arm*0.264
                let shoulder = P(0.175*sign,0.21,0)
                add(shoulder,0.105,upper)
                add((shoulder+elbow)*0.5,0.098,upper)
                add(elbow,0.087,upper)
                add((h.wrist+elbow)*0.5,0.079,lower)
                add(h.wrist,0.055,lower)
                add(h.wrist+h.along*0.085,0.068,lower)
                add(h.wrist+h.along*0.158,0.045,lower)
                add(P(sign*0.175,0.91,-0.11),0.123,.pelvis)
                add(P(sign*0.23,1.13,-0.18),0.10,.pelvis)
            }
            return hull
        }

        func contactSpeed(_ r: P, _ part: FallingFigure.Part) -> P {
            var v = velocity+simd_cross(omega,r)
            if part.chain>0 {
                let rate = part.chain==1 ? left.rate : right.rate
                v += rotation.act(rate)*(part.distal ? 1 : 0.35)
            }
            return v
        }
        struct Response {
            let linear, moment, arm: P
            let side: Int
        }
        func loading(_ n: P, _ r: P, _ part: FallingFigure.Part) -> (Response,Double) {
            let moment = simd_cross(r,n)
            let q = rotation
            let angular = Spin.velocity(moment,at:q)
            let gain: Double = part.chain<=0 ? 0 : (part.distal ? 1 : 0.35)
            let mobility: Double = part.chain>0 ? armCompliance(tension[part.chain-1])/2.7 : 0
            var arm: P = q.inverse.act(n)
            arm *= gain*mobility
            let inverseMass = 1/mass+simd_dot(angular,moment)+gain*gain*mobility
            return (Response(linear:n/mass,moment:moment,arm:arm,side:part.chain),inverseMass)
        }
        mutating func apply(_ response: Response, _ impulse: Double, closing: Double) {
            drift.rate += impulse*response.linear
            spin.momentum += impulse*response.moment
            recovery.absorb(impulse/mass,closing:closing)
            if response.side==1 { left.rate += impulse*response.arm }
            if response.side==2 { right.rate += impulse*response.arm }
        }

        mutating func strikeGallery(from old: Observer, depth: Double, travel: Double) -> Gallery.Strike? {
            let wall = copysign(span/2,centreOfMass.x)
            let sign = copysign(1.0,wall)
            let hull = envelope()
            var first: (Gallery.Hit,FallingFigure.Part)?
            for (a,b) in zip(old.envelope(),hull) {
                guard max(sign*a.p.x,sign*b.p.x)+b.radius+Gallery.lip>=span/2 else { continue }
                let start = a.p+P(-wall,0,depth)
                let end = b.p+P(-wall,0,depth+travel)
                if let h = Gallery.contact(start,end,b.radius), h.time<(first?.0.time ?? 2) {
                    first = (h,b.part)
                }
            }
            guard let (hit,part) = first else { return nil }
            let pose = atContact(from:old,hit.time)
            let point = hit.point+P(wall,0,-depth-travel*hit.time)
            let r = point-pose.centreOfMass, n = hit.normal
            let incoming = pose.contactSpeed(r,part)
            let closing = -simd_dot(incoming,n)
            guard closing>0 else { return nil }
            let (response,mobility) = pose.loading(n,r,part)
            // A rigid stop at full fall speed would whip the camera
            // through several revolutions per second. Let a hard edge
            // contact yield. Limit the transmitted impulse, keeping its
            // lever, direction and the already accumulated spin.
            let proposed = closing/mobility
            var trial = pose
            trial.apply(response,proposed,closing:closing)
            let slip = trial.contactSpeed(r,part)
            let tangent = slip-n*simd_dot(slip,n)
            let speed = simd_length(tangent)
            let (brake,free) = pose.loading(-tangent/max(speed,1e-6),r,part)
            let friction = min(0.23*proposed,speed/free)
            let moment = response.moment*proposed+brake.moment*friction
            let angular = Spin.velocity(moment,at:pose.rotation)
            let room = max(0.5,5.6-simd_length(pose.omega))
            let ratio = simd_length(angular)/room
            let scale = 1/sqrt(sqrt(1+ratio*ratio*ratio*ratio))
            let before = velocity
            apply(response,proposed*scale,closing:closing)
            apply(brake,friction*scale,closing:0)
            let reach = hull.reduce(0) { max($0,sign*($1.p.x-position.x)+$1.radius) }
            position += (velocity-before)*((1-hit.time)*Swarm.dt)
            position.x -= sign*max(0,sign*position.x+reach+hit.part.radius-span/2)
            return Gallery.Strike(hit,wall,incoming,proposed*scale)
        }

        mutating func advance(_ t: Double, _ flight: FlightState, _ bodies: [Body], _ dt: Double,
                              pilot: Pilot = Pilot()) {
            time = t
            heading = flight.angle.z+pilot.heading
            descent = flight.velocity
            let delay = recovery.control<support ? 0.035 : 0.24
            support += (recovery.control-support)*(1-exp(-dt/delay))
            let control = support
            let dive = pilot.tuck*control
            let loss = recovery.loss
            let q = rotation
            recovery.advance(dt,spin:simd_length(omega),response:0.94)
            let through = q.inverse.act(velocity)
            let air = simd_length(through)/LibraryFall.speed
            // Undisturbed flight already includes gravity and drag. Only
            // integrate the change from that flight into the drift.
            let reach = 0.32+0.10*tanh((right.offset.x-left.offset.x)*4)
            let load = Spin.airLoad(through:through,turning:q.inverse.act(omega),reach:reach)
            let trim = -0.5*FlightState.density*Spin.area.z*descent*abs(descent)
            if drift.rate != .zero || spin.offset.imag != .zero || spin.momentum != .zero || dive>0 {
                let drag = q.act(load.force)*(1-0.35*dive)
                drift.rate += (drag-P(0,0,trim))*(dt/mass)
            }
            drift.rate += pilot.side*(dt*3.8*dive)
            drift.advance(dt,0.52+2.13*control*(1-0.88*dive),toward:pilot.destination)
            let steering = simd_cross(FallingFigure.z,pilot.side)*0.40
            let lean = neutral.act(P(0.63,0,0))+steering
            spin.advance(dt,at:q,torque:q.act(load.torque),authority:control,trim:lean*dive)
            // Aim only the near hand. A closing reader gets a short lead.
            // The spring lets the arm continue its motion after they pass.
            let local = rotation.inverse, origin = eye
            var a = P.zero, b = P.zero
            for body in bodies where abs(body.position.z-origin.z)<4 {
                let p = local.act(body.position-origin)
                let approach = local.act(body.velocity-velocity)
                let lead = max(0,min(0.14,-simd_dot(p,approach)/max(0.01,simd_length_squared(approach))))
                let aim = p+approach*lead
                let w = (1-ease(0.85,3.25,simd_length(aim)))*ease(-0.32,0.65,p.z)
                let target = P(0.055*tanh(aim.x),-0.091+0.034*tanh(aim.y),0.024)*w
                if aim.x<0 { if target.y<a.y { a = target } }
                else if target.y<b.y { b = target }
            }
            // Each wrist trails its own tangential velocity in a spin.
            let driftSpeed = local.act(drift.rate), rate = local.act(omega)
            // Head inertia lets the torso start moving first. Bound the
            // relative angle and keep the physical arm sweeps on the body.
            let lagAngle = -rate*(0.051/sqrt(1+0.21*simd_length_squared(rate)))
            neck.advance(dt,15+6*control,toward:lagAngle)
            func lag(_ wrist: P) -> P {
                (driftSpeed+simd_cross(rate,wrist-Self.centre))*0.022
            }
            let l = lag(hand(-1).wrist), r = lag(hand(1).wrist)
            // The wind takes the wrists while control is lost. The arms
            // spread to brake as the reader starts to regain the posture.
            let wind = through*(0.085*loss*air/LibraryFall.speed)
            let spread = 0.115*4*loss*(1-loss)
            // Reaching gives this arm time to brace. Surprise, an earlier
            // strike or a bent elbow leaves it more compliant. Never roll
            // new strength at the instant of contact.
            let effort = SIMD2(-a.y,-b.y)/0.125
            let pose = viewer.stroke.pose((t+viewerPhase)/viewer.stroke.period)
            let extensionRatio = SIMD2(pose.left,pose.right)
            let target = (0.04+0.20*extensionRatio+0.75*effort)*control
            tension += (target-tension)*(1-exp(-11*dt))
            let tone = 4.5+5.5*control+8*tension
            let sweep = P(0,0.18,-0.055)*dive
            left.advance(dt,tone.x,toward:control*a-l-wind+P(-spread,-0.5*spread,0)+sweep)
            right.advance(dt,tone.y,toward:control*b-r-wind+P(spread,-0.5*spread,0)+sweep)
            func sleeve(_ hand: Hand, _ wristRate: P) -> P {
                let flow = through+simd_cross(rate,hand.wrist-Self.centre)+wristRate
                let speed = simd_length(flow)
                return -flow*(speed/(speed*speed+610))
            }
            cuffL.advance(dt,24,toward:sleeve(hand(-1),left.rate))
            cuffR.advance(dt,24,toward:sleeve(hand(1),right.rate))
        }

        func sampled(_ other: Observer, _ blend: Double, _ fraction: Double, _ t: Double,
                     _ flight: FlightState) -> Observer {
            let facing = heading+(other.heading-heading)*blend
            return Observer(time:t,heading:facing,descent:flight.velocity,
                     drift:drift.blended(other.drift,blend,fraction),
                     left:left.blended(other.left,blend,fraction),right:right.blended(other.right,blend,fraction),
                     neck:neck.blended(other.neck,blend,fraction),
                     cuffL:cuffL.blended(other.cuffL,blend,fraction),cuffR:cuffR.blended(other.cuffR,blend,fraction),
                     spin:spin.blended(other.spin,blend,fraction,simd_quatd(angle:facing,axis:FallingFigure.z)),
                     recovery:recovery.blended(other.recovery,blend),tension:tension+(other.tension-tension)*blend)
        }
    }

    // Entries are keyed by absolute time slot, independent of camera pose.
    private final class Swarm {
        static let hz = 120
        static let dt = 1.0/Double(hz)
        let seed: UInt64
        let mode: Mode
        private(set) var pilot = Pilot()
        private(set) var wallHits = 0
        private(set) var spills = [Spill]()
        private(set) var viewerBookHits = 0, readerBookHits = 0
        static let cleaning = 24*60*hz
        static let maxSpills = 72
        private(set) var bodies = [Body]()
        private(set) var observer = Observer()
        private(set) var sway = P.zero
        private var reaction = P.zero
        private(set) var contacts = 0, wakeSteps = 0, galleryHits = 0, viewerHits = 0
        init(seed: UInt64, mode: Mode = .straight) { self.seed = seed; self.mode = mode }

        func steer(_ input: Input) { pilot.command(input,observer) }

        private func enter(_ tick: Int, interval: Int, fromAbove: Bool, crossing: Bool = false) {
            let clock = crossing ? tick+2*Self.hz : tick
            let slot = Int(floor(Double(clock)/Double(interval)))
            var key = seed &+ UInt64(truncatingIfNeeded:slot) &* 0xd1b54a32d192ed03
            if fromAbove { key ^= 0x8cb92ba72f3d8dd7 }
            if crossing { key ^= 0x3a96af29037993af }
            func random() -> Double {
                key &+= 0x9e3779b97f4a7c15
                var z = key
                z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
                z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
                return Double((z ^ (z >> 31)) >> 11)*0x1p-53
            }
            guard clock == slot*interval + Int(0.46*Double(interval)*random()) else { return }
            let sign = random()<0.5 ? -1.0 : 1.0
            let x = sign*(1.65+random()*4.15)
            let y = (random()-0.5)*5.0
            let tandem = fromAbove && !crossing && random()<0.36
            for member in 0..<(tandem ? 2 : 1) {
                let phase = 9*random()
                let mass = fromAbove ? 76+8*random() : 54+8*random()
                let heading = 2*Double.pi*random()
                let stroke = Stroke(period:7+6*random(),range:0.65+0.35*random(),balance:random()-0.5)
                let speed = fromAbove ? 48.2+2.3*random()+Double(member)*1.2 : 37+3*random()
                let z = fromAbove ? -3.3-Double(member)*2.9 : 151.0
                let drift = P(random()-0.5,random()-0.5,0)*0.42
                let position = P(x+Double(member)*sign*(0.35+random()*0.67),y,0)
                let g = stroke.pose(phase/stroke.period)
                let diveAt = fromAbove ? 3.6+4.5*random() : 100
                let profile = FallingFigure.Profile(random)
                let weight = mass*profile.height*profile.build
                var reader = Body(birth:tick,phase:phase,mass:weight,diveAt:diveAt,
                    stroke:stroke,fallingPast:fromAbove,position:position+P(0,0,z),
                    velocity:drift+P(0,0,speed),gesture:g,figure:FallingFigure(g,heading:heading,profile:profile))
                // Some readers track diagonally across the shaft. Bank,
                // posture and other encounters determine what they hit.
                if crossing {
                    reader.position.x = sign*(4.8+1.8*random())
                    reader.velocity.x = sign*(1.2+0.65*random())
                    reader.tracking = sign*(0.68+0.31*random())
                    reader.velocity.z += 6.3
                } else if fromAbove && !tandem && abs(x)<2.18 {
                    // Some overtakes pass within an arm's length. The
                    // hands can meet or miss depending on the two poses.
                    reader.position.x = sign*(0.68+0.38*random())
                    reader.position.y = 0.24+0.22*y
                }
                if mode != .straight {
                    reader.noticed = random()<0.47
                    if fromAbove && !crossing {
                        reader.position.x = min(12,max(-12,reader.position.x+observer.position.x))
                        reader.position.y += observer.position.y
                    }
                }
                if mode == .pursuit {
                    // Split each pair of slots, with opposite roles for
                    // tandem arrivals. One target per attacker per pass.
                    let pair = UInt64(truncatingIfNeeded:slot >> 1)
                    let flip = Int(((pair &* 0x9e3779b97f4a7c15) ^ seed) >> 63)
                    if (slot+member+flip)&1 == 0 {
                        let chaseViewer = !crossing && random()<(fromAbove ? 0.48 : 0.76)
                        reader.target = chaseViewer ? .viewer : .searching
                        if fromAbove && !crossing { reader.position.z -= 10+5*random() }
                    }
                }
                bodies.append(reader)
            }
        }

        // Model the older books by their flux past the far boundary.
        // More pass through as the library fills. Absolute slots let a
        // seek reconstruct the same traffic without simulating 24 minutes.
        func olderBook(_ tick: Int, depth: Double) {
            let interval = 36
            guard tick>=0 && tick%interval==0 && spills.count<Self.maxSpills-1 else { return }
            let slot = tick/interval, elapsed = tick%Self.cleaning
            let rank = (slot*37+Int(seed%101))%101
            guard (rank+1)*Self.cleaning <= elapsed*101 else { return }
            var key = seed ^ UInt64(slot) &* 0x9e3779b97f4a7c15
            func unit() -> Double {
                key = key &* 6364136223846793005 &+ 1442695040888963407
                return Double(key >> 11)*0x1p-53
            }
            let position = P((unit()-0.5)*(span-1),(unit()-0.5)*11,depth+145+6*unit())
            let velocity = P(unit()-0.5,unit()-0.5,16+11*unit())
            let phase = unit()*2*Double.pi
            let spin = P(unit()-0.5,unit()-0.5,unit()-0.5)*11
            let book = Piece(kind:.book,size:P(0.184,0.267,0.0381),mass:0.78+0.21*unit(),phase:phase,
                             position:position,velocity:velocity,spin:spin,orientation:FallingFigure.rotation(spin))
            spills.append(Spill(book:book,tick:tick))
        }

        // Several joints can rake the same binding in successive steps.
        // Leave that patch empty, but let the next landing shed its books.
        func dislodge(_ strike: Gallery.Strike, _ tick: Int) {
            let story = Spill.story(strike)
            guard !spills.contains(where: { $0.samePatch(strike.point.x,story,strike.point.y) }) else { return }
            if spills.count == Self.maxSpills { spills.removeFirst() }
            spills.append(Spill(strike,seed:seed,tick:tick))
        }

        // Only nearby books and separated covers need joint sweeps. Translate both endpoints
        // into the moving fall frame, retaining inertial contact speeds.
        private func hitReaders(_ item: inout Piece, _ old: Piece, _ p: P,
                              _ depth: Double, _ travel: Double, _ previous: [Body], _ oldObserver: Observer) {
            if simd_distance_squared(p,observer.position)<5.76,
               item.strike(&observer,from:oldObserver,old:old,depth:depth,travel:travel) {
                viewerBookHits += 1
            }
            for k in bodies.indices where abs(p.z-bodies[k].position.z)<2.4 {
                if simd_distance_squared(p,bodies[k].position)<5.76,
                   item.strike(&bodies[k],from:previous[k],old:old,depth:depth,travel:travel) {
                    readerBookHits += 1
                }
            }
        }

        private func flyBooks(_ tick: Int, _ depth: Double, _ travel: Double,
                              _ previous: [Body], _ oldObserver: Observer) {
            if mode != .straight { olderBook(tick,depth:depth) }
            for i in spills.indices {
                let age = spills[i].age
                if mode == .straight || age<0.025 {
                    spills[i].advance(Self.dt)
                    continue
                }
                spills[i].age += Self.dt
                if !spills[i].torn.isEmpty {
                    for j in spills[i].torn.indices { spills[i].torn[j].advance(Self.dt) }
                    spills[i].torn.removeAll { $0.age>=6 }
                }
                for j in spills[i].burst.indices {
                    var part = spills[i].burst[j]
                    let old = part.body
                    part.advance(Self.dt)
                    if old.kind == .cover {
                        let p = part.body.position-P(0,0,depth+travel)
                        hitReaders(&part.body,old,p,depth,travel,previous,oldObserver)
                    }
                    spills[i].burst[j] = part
                }
                if let first = spills[i].burst.first, first.age>=6 { spills[i].burst.removeAll() }
                let count = spills[i].count
                let scraps = spills[i].pieces.count-count
                if age>=6 && scraps>0 { spills[i].pieces.removeLast(scraps) }
                for j in spills[i].pieces.indices where j != spills[i].broken {
                    let old = spills[i].pieces[j]
                    var item = old
                    item.fall(Self.dt,age:spills[i].age)
                    if j<count {
                        let p = item.position-P(0,0,depth+travel)
                        hitReaders(&item,old,p,depth,travel,previous,oldObserver)
                        let d2 = simd_distance_squared(p,observer.position)
                        if spills[i].broken==nil, age>0.18, age<11, d2<12*12, item.spineFails,
                           spills.lazy.filter({ !$0.burst.isEmpty }).prefix(3).count<3 {
                            spills[i].broken = j
                            spills[i].burst = item.comeApart(old,j,Self.dt)
                        }
                        // Only resolve paper near the fall, where individual
                        // pages are visible. Finish a tear once it has begun.
                        if item.binding.tear>0 || (age<11 && d2<24*24),
                           let loose = item.pullPage(old,j,age,Self.dt) {
                            spills[i].torn.append(loose)
                        }
                    }
                    spills[i].pieces[j] = item
                }
            }
            spills.removeAll { spill in
                spill.age>=18 || (spill.age>=6 && spill.torn.isEmpty && spill.burst.isEmpty && !spill.pieces.contains {
                    $0.position.z>depth-160 && $0.position.z<depth+160
                })
            }
        }

        func advance(_ tick: Int) {
            enter(tick,interval:mode == .pursuit ? 270 : 380,fromAbove:false)
            enter(tick,interval:mode == .pursuit ? 480 : 623,fromAbove:true)
            enter(tick,interval:2491,fromAbove:true,crossing:true)
            let dt = Self.dt, t = Double(tick)*dt
            let start = viewer.sample(t+viewerPhase).depth
            let nextFlight = viewer.sample(t+dt+viewerPhase)
            let eyeTravel = nextFlight.depth-start
            let oldObserver = observer
            if mode != .straight {
                let phase = Double(seed & 0xffff)*0.00009587
                pilot.steer(t,dt,phase:phase,viewer:observer,bodies:bodies)
            }
            observer.advance(t+dt,nextFlight,bodies,dt,pilot:pilot)
            var eyeWake = Wake()
            var wakes = [Wake](repeating:Wake(),count:bodies.count)
            var approaches = [Approach](repeating:Approach(),count:bodies.count)
            for i in bodies.indices {
                let body = bodies[i], p = body.position-oldObserver.eye
                if abs(p.z)<4 {
                    approaches[i].consider(-p,oldObserver.velocity-body.velocity)
                }
                if abs(body.position.x)>span/2-3 {
                    let wall = copysign(span/2,body.position.x)
                    approaches[i].consider(P(wall-body.position.x,0,0),P(-body.velocity.x,0,0))
                }
                if p.z>0 && p.z<11 {
                    eyeWake.add(offset:p,area:bodies[i].figure.area,speed:bodies[i].velocity.z,
                                phase:Double(tick-bodies[i].birth)*dt*7.2+bodies[i].phase)
                }
                wakes[i].add(offset:-p,area:0.64,speed:observer.velocity.z,phase:t*6.7)
                for j in bodies.indices where i != j {
                    let r = bodies[j].position-bodies[i].position
                    if abs(r.z)<4 && simd_length_squared(r)<16 {
                        approaches[i].consider(r,bodies[j].velocity-body.velocity)
                    }
                    guard r.z > 0 && r.z < 11 && r.x*r.x+r.y*r.y < 19 else { continue }
                    wakes[i].add(offset:r,area:bodies[j].figure.area,speed:bodies[j].velocity.z,
                                 phase:Double(tick-bodies[j].birth)*dt*7.2+bodies[j].phase)
                }
                if wakes[i].air > 0.5 { wakeSteps += 1 }
            }
            // Damp head movement in the disturbed air. Keep the horizon
            // stable enough for sustained viewing.
            reaction += (eyeWake.shove*2.5-9*reaction-30*sway)*dt
            sway += reaction*dt
            let previous = bodies
            var nearGallery = [Int]()
            for i in bodies.indices {
                if abs(bodies[i].position.x)>span/2-1.8 { nearGallery.append(i) }
                let age = Double(tick-bodies[i].birth)*dt
                if bodies[i].target != nil || simd_length_squared(bodies[i].bank)>1e-10 {
                    bodies[i].pursue(tick,previous,oldObserver)
                }
                bodies[i].fly(age:age,wake:wakes[i],eyeTravel:eyeTravel,dt:dt,approach:approaches[i])
            }
            for i in bodies.indices {
                for j in (i+1)..<bodies.count {
                    guard simd_distance_squared(bodies[i].position,bodies[j].position)<7.84 else {continue}
                    var other = bodies[j]
                    if collide(&bodies[i],&other,from:(previous[i],previous[j])) {
                        contacts += 1
                        bodies[i].target = nil
                        other.target = nil
                    }
                    bodies[j] = other
                }
                // Populate the shaft before frame zero, but only a hit
                // during the visible fall should set the viewer tumbling.
                if tick>=0, simd_distance_squared(bodies[i].position,observer.position)<7.84,
                   collide(&bodies[i],&observer,from:(previous[i],oldObserver)) {
                    viewerHits += 1
                    bodies[i].target = nil
                    pilot.until = t
                    let away = bodies[i].position-observer.eye
                    let across = P(away.x,away.y,0)
                    bodies[i].sidestep = across*(3.7/max(0.08,simd_length(across)))
                }
            }
            let depth = start-viewer.sample(viewerPhase).depth
            if tick>=0 { flyBooks(tick,depth,eyeTravel,previous,oldObserver) }
            if mode != .straight && tick>=0 && abs(observer.centreOfMass.x)>span/2-1.8,
               let strike = observer.strikeGallery(from:oldObserver,depth:depth,travel:eyeTravel) {
                dislodge(strike,tick)
                wallHits += 1
                pilot.clearWall = t+7
                pilot.until = t
                pilot.ready = t+5
            }
            if !nearGallery.isEmpty {
                for i in nearGallery {
                    if let strike = bodies[i].strikeGallery(from:previous[i],eyeDepth:depth,eyeTravel:eyeTravel) {
                        if tick>=0 { dislodge(strike,tick) }
                        galleryHits += 1
                    }
                }
            }
            if (tick+1)%Self.cleaning==0 { spills.removeAll(keepingCapacity:true) }
            bodies.removeAll {
                let age = Double(tick-$0.birth)*dt
                // Overtaken readers remain in the same simulation when
                // a collision turns the view back up the shaft.
                return age>55 || abs($0.position.z)>152
            }
        }

    }

    // Camera-space centre and half axes of an oriented book, sheet or chip.
    // Keep the physical dimensions through every tumble and near pass.
    private struct LooseInk: Equatable {
        var centre, width, length, thickness: Ink
    }

    // Adjacent one-minute windows run together. Each starts at an absolute
    // slot and has a full minute of history before taking over. This bounds
    // work on a long seek even when one collision triggers another.
    private final class Traffic {
        private let seed: UInt64
        private let mode: Mode
        private var current, incoming: Swarm
        private var step: Int?
        private var boundary = 0
        private(set) var observer = Observer()
        private(set) var sway = P.zero
        private(set) var loose = [LooseInk]()
        private(set) var gaps = [Ink]()
        var wakeSteps: Int { current.wakeSteps }
        var contacts: Int { current.contacts }
        var galleryHits: Int { current.galleryHits }
        var viewerHits: Int { current.viewerHits }
        init(seed: UInt64, mode: Mode = .straight) {
            self.seed = seed
            self.mode = mode
            current = Swarm(seed:seed,mode:mode)
            incoming = Swarm(seed:seed,mode:mode)
        }

        func steer(_ input: Input) {
            current.steer(input)
            incoming.steer(input)
        }

        // Expand only visible nearby volumes, after matching the two windows.
        // Each page is six curved strips in the existing instanced ink pass.
        // The fractional part of kind 5 carries the tear front along
        // the gutter. At 6 the page has its own pose and velocity.
        func openBook(_ piece: Piece, _ p: P, _ q: simd_quatd, _ angle: Double,
                      _ turn: Double, _ bias: Double, _ opacity: Double,
                      matching other: Binding? = nil, blend: Double = 0) {
            let x = q.act(FallingFigure.x), y = q.act(FallingFigure.y), z = q.act(FallingFigure.z)
            let board = Board(piece.size,angle,1)
            let h = board.half
            func ink(_ centre: P, _ a: P, _ b: P, _ d: P, _ kind: Float,
                     _ wave: Double = 0, _ fade: Double = 1, _ page: Int = 0) {
                let seed = piece.phase + Double(page)*2.41
                loose.append(LooseInk(centre:Ink(SIMD3<Float>(centre),Float(seed)),
                     width:Ink(SIMD3<Float>(a),kind),length:Ink(SIMD3<Float>(b),Float(wave)),
                     thickness:Ink(SIMD3<Float>(d),Float(opacity*fade))))
            }
            // Both outward normals point at cloth. The reverse of each
            // board shows a printed page. Bridge their backs at the spine.
            for side in [-1.0,1.0] {
                let w = x*board.c+z*(side*board.s)
                let n = z*(side*board.c)-x*board.s
                ink(p+z*(side*board.offset),w*h.x,y*h.y,n*h.z,3)
            }
            let spine = p-x*board.hinge
            ink(spine-x*(h.z*board.s),x*(h.z*board.s),y*h.y,z*(2*h.z*board.c),4)

            let detail = (1-ease(13,24,p.z))*ease(0.06,0.22,angle)
            guard detail>0 else { return }
            let a = piece.binding.tear, b = other?.tear ?? a
            let weak = piece.weakLeaf
            for i in 0..<6 {
                let retained = i == weak ? (a<1 ? 1-blend : 0)+(b<1 ? blend : 0) : 1
                guard retained>0 else { continue }
                let tear = i == weak ? min(0.99999,a+(b-a)*blend) : 0
                let leaf = Leaf(piece.size,piece.phase,i,angle,turn,bias)
                let w = q.act(leaf.across)*leaf.half.x
                ink(spine+w,w,y*leaf.half.y,q.act(leaf.normal)*leaf.bend,
                    5+Float(tear),leaf.wave,detail*retained,i+1)
            }
        }

        // Each part is visible independently, even after the parent leaves
        // the frame. One window can release it a few ticks before the other.
        private func fragment(_ a: Fragment?, _ b: Fragment?, _ blend: Double, _ eye: P,
                              _ turn: simd_quatd, _ fraction: Double, _ alpha: Double) {
            guard let page = a ?? b else { return }
            let body = page.body
            var position = body.position-eye+body.velocity*fraction
            var facing = body.orientation*FallingFigure.rotation(body.spin*fraction)
            var wave = page.wave, bend = page.bend, age = page.age+fraction
            if a != nil, let other = b {
                let target = other.body
                position += (target.position-eye+target.velocity*fraction-position)*blend
                facing = simd_slerp(facing,target.orientation*FallingFigure.rotation(target.spin*fraction),blend)
                wave += (other.wave-wave)*blend
                bend += (other.bend-bend)*blend
                age += (other.age-page.age)*blend
            }
            let p = turn.act(position)
            guard p.z>0.075 && p.z<150 else { return }
            let weight = (a == nil ? 0 : 1-blend)+(b == nil ? 0 : blend)
            let detail = 1-ease(13,24,p.z)*(1-ease(0,0.20,age))
            let fade = detail*(1-ease(5,6,age))*ease(0.075,0.26,p.z)*(1-ease(70,150,p.z))
            let q = turn*facing
            let cover = body.kind == .cover
            loose.append(LooseInk(centre:Ink(SIMD3<Float>(p),Float(body.phase)),
                width:Ink(SIMD3<Float>(q.act(FallingFigure.x)*(body.size.x/2)),cover ? 3 : 6),
                length:Ink(SIMD3<Float>(q.act(FallingFigure.y)*(body.size.y/2)),Float(wave)),
                thickness:Ink(SIMD3<Float>(q.act(FallingFigure.z)*(cover ? body.size.z/2 : bend)),Float(alpha*weight*fade))))
        }

        private func collect(_ swarm: Swarm, _ weight: Double, _ fraction: Double, _ depth: Double) {
            guard weight>0 else { return }
            let turn = observer.gaze.inverse
            let eye = observer.eye+P(0,0,depth)
            let floorAtEye = floor(eye.z/storey)
            let period = Double(Swarm.cleaning)*Swarm.dt
            let untilClean = period-observer.time.truncatingRemainder(dividingBy:period)
            let clearing = ease(0,0.85,untilClean)
            for spill in swarm.spills {
                // Two simulation windows can reproduce a strike with tiny
                // differences in speed. Match at release and draw one path.
                let other = swarm === current ? incoming : current
                let match = weight<1 ? other.spills.first(where:spill.sameRelease) : nil
                if match != nil && swarm === incoming { continue }
                let blend = match == nil ? 0 : 1-weight
                let age = spill.age+fraction+((match?.age ?? spill.age)-spill.age)*blend
                let aisle = spill.aisle+((match?.aisle ?? spill.aisle)-spill.aisle)*blend
                let alpha = (match == nil ? weight : 1)*clearing
                if !spill.torn.isEmpty || match?.torn.isEmpty == false {
                    for i in 0..<spill.count {
                        let a = spill.torn.first { $0.book==i }
                        let b = match?.torn.first { $0.book==i }
                        fragment(a,b,blend,eye,turn,fraction,alpha)
                    }
                }
                // Side, relative floor, aisle and the width of the missing
                // bindings on the lowest shelf. Do not narrow world z to Float.
                let row = Double(spill.story)-floorAtEye
                if !spill.inFlight && abs(row)<30 {
                    gaps.append(Ink(Float(spill.side),Float(row),Float(shelves/2-aisle),
                                    Float(0.01905*Double(spill.count)*alpha)))
                }
                for i in spill.pieces.indices {
                    let broken = spill.broken == i, otherBroken = match?.broken == i
                    if broken || otherBroken {
                        // Release order is fixed for a given volume. Match
                        // both covers and every page by their original slot.
                        let a = broken ? spill.burst : []
                        let b = otherBroken ? match?.burst ?? [] : []
                        for j in 0..<max(a.count,b.count) {
                            fragment(j<a.count ? a[j] : nil,j<b.count ? b[j] : nil,blend,eye,turn,fraction,alpha)
                        }
                    }
                    let next = otherBroken ? nil : match?.pieces[i]
                    guard let piece = broken ? next : spill.pieces[i] else { continue }
                    let intact = broken ? blend : (otherBroken ? 1-blend : 1)
                    var position = (piece.position-eye)+piece.velocity*fraction
                    var facing = piece.orientation*FallingFigure.rotation(piece.spin*fraction)
                    if let next, !broken {
                        let target = (next.position-eye)+next.velocity*fraction
                        position += (target-position)*blend
                        facing = simd_slerp(facing,next.orientation*FallingFigure.rotation(next.spin*fraction),blend)
                    }
                    let p = turn.act(position)
                    guard p.z>0.075 && p.z<150 else { continue }
                    let lifetime = piece.kind == .book ? 1-ease(16,18,age) : 1-ease(5,6,age)
                    let opacity = alpha*intact*lifetime*ease(0.075,0.26,p.z)*(1-ease(70,150,p.z))
                    let q = turn*facing
                    if piece.kind == .book && p.z<48 {
                        var angle = piece.binding.predicted(fraction)
                        var phase = piece.binding.turn+fraction*piece.binding.flutter
                        var bias = piece.binding.bias
                        if let next = next?.binding, !broken {
                            angle += (next.predicted(fraction)-angle)*blend
                            phase += (next.turn+fraction*next.flutter-phase)*blend
                            bias += (next.bias-bias)*blend
                        }
                        angle *= 1-ease(30,48,p.z)
                        if angle>0.015 {
                            openBook(piece,p,q,angle,phase,bias,opacity,matching:next?.binding,blend:blend)
                            continue
                        }
                    }
                    func axis(_ d: P, _ extra: Double) -> Ink {
                        Ink(SIMD3<Float>(q.act(d*piece.size*0.5)),Float(extra))
                    }
                    loose.append(LooseInk(centre:Ink(SIMD3<Float>(p),Float(piece.phase)),
                        width:axis(FallingFigure.x,Double(piece.kind.rawValue)),
                        length:axis(FallingFigure.y,sin(11*age+piece.phase)),
                        thickness:axis(FallingFigure.z,opacity)))
                }
            }
        }

        func sample(_ t: Double) -> [Traveller] {
            let ticks = t*Double(Swarm.hz)
            let target = Int(floor(ticks+1e-6)), minute = Swarm.hz*60
            let first = Int(floor(Double(target)/Double(minute)))*minute
            var last = step ?? (target-minute)
            if last>target || target-last>3*Swarm.hz {
                current = Swarm(seed:seed,mode:mode)
                incoming = Swarm(seed:seed,mode:mode)
                for tick in (first-minute)..<first { current.advance(tick) }
                last = first
                boundary = first+minute
            }
            for tick in last..<target {
                current.advance(tick)
                incoming.advance(tick)
                if tick+1 == boundary {
                    current = incoming
                    incoming = Swarm(seed:seed,mode:mode)
                    boundary += minute
                }
            }
            step = target
            let fraction = (ticks-Double(target))*Swarm.dt
            let blend = 1-ease(0,2,Double(boundary-target)*Swarm.dt)
            sway = current.sway + (incoming.sway-current.sway)*blend
            let eye = viewer.sample(t+viewerPhase)
            observer = current.observer.sampled(incoming.observer,blend,fraction,t,eye)
            let depth = eye.depth-viewer.sample(viewerPhase).depth
            loose.removeAll(keepingCapacity:true)
            gaps.removeAll(keepingCapacity:true)
            collect(current,1-blend,fraction,depth)
            collect(incoming,blend,fraction,depth)
            loose.sort { $0.centre.z > $1.centre.z }
            let turn = observer.gaze.inverse
            let origin = observer.eye
            var people = [Traveller]()
            for body in current.bodies {
                var v = body.position
                var orientation = body.figure.predicted(fraction)
                if blend>0, let other=incoming.bodies.first(where:{ $0.birth == body.birth && $0.phase == body.phase }) {
                    v += (other.position-v)*blend
                    orientation = simd_slerp(orientation,other.figure.predicted(fraction),blend)
                }
                // A display refresh can land between two simulation steps.
                v += (body.velocity-P(0,0,eye.velocity))*fraction
                let position = turn.act(v-origin)
                guard position.z > -1.35 && position.z < 150 else { continue }
                // Looking back can expose the incoming side and the
                // lifetime boundary even for a reader outside the haze.
                let age = t-Double(body.birth)*Swarm.dt
                let opacity = ease(0,0.28,age)*(1-ease(53,55,age))*(1-ease(102,150,abs(v.z)))
                people.append(Traveller(position:position,orientation:turn*orientation,shape:body.figure.shape,robe:body.figure.robe,trail:body.figure.trail,
                                        time:t+body.phase,opacity:opacity,gesture:body.gesture))
            }
            return people.sorted { $0.position.z > $1.position.z }
        }
    }

    private static func checkAirLoad() {
        let x = FallingFigure.x, y = FallingFigure.y, z = FallingFigure.z
        func air(_ v: P, _ w: P, _ reach: Double = 0.32) -> (force: P, torque: P) {
            Spin.airLoad(through:v,turning:w,reach:reach)
        }
        let front = air(speed*z,.zero), side = air(speed*x,.zero), feet = air(speed*y,.zero)
        precondition(front.torque == .zero && front.force.z<side.force.x && side.force.x<feet.force.y)
        precondition(abs(air(2*speed*z,.zero).force.z-4*front.force.z)<1e-8)
        var braking = P.zero
        for i in 0..<3 {
            let axis = [x,y,z][i]
            let t = air(speed*z,axis).torque
            precondition(t[i]<0 && simd_length(simd_cross(t,axis))<1e-10)
            precondition(simd_length(t+air(speed*z,-axis).torque)<1e-10)
            braking[i] = -t[i]/Spin.inertia[i]
        }
        precondition(braking.x>braking.y && braking.y>braking.z)
        precondition(air(speed*z,y,0.4).torque.y < air(speed*z,y,0.25).torque.y)
        // In still air the load cannot supply energy, even during a
        // diagonal tumble with translation, rotation, or both reversed.
        for v in [P(21,-12,39),P(-6,50,-14),P.zero] {
            for w in [P(3,1,-5),P(-4,-2,1)] {
                let load = air(v,w)
                precondition(simd_dot(v,load.force)+simd_dot(w,load.torque)<0)
            }
        }
    }

    private static func checkBookImpact<B: Participant>(_ reader: B, at target: P) {
        let v = P(41,0,speed), travel = speed*Swarm.dt
        let book = Piece(kind:.book,size:P(0.184,0.267,0.0381),mass:0.9,phase:0,
                         position:target-P(0.38,0.065,0),velocity:v,spin:.zero,
                         orientation:simd_quatd(angle:0,axis:FallingFigure.z))
        var after = book, body = reader
        after.position += v*Swarm.dt
        let initial = reader.velocity*reader.mass+v*book.mass
        precondition(after.strike(&body,from:reader,old:book,depth:0,travel:travel))
        let momentum = body.velocity*body.mass+after.velocity*book.mass
        precondition(simd_distance(momentum,initial)<1e-8)
        precondition(body.velocity.x>reader.velocity.x && after.velocity.x<v.x && simd_length(after.spin)>0)
        var wide = book
        wide.position.y -= 2
        after = wide
        after.position += v*Swarm.dt
        precondition(!after.strike(&body,from:reader,old:wide,depth:0,travel:travel))
    }

    private static func checkBindings() {
        let size = P(0.184,0.267,0.0381)
        let pose = simd_quatd(angle:-Double.pi/2,axis:FallingFigure.y)
        var book = Piece(kind:.book,size:size,mass:0.82,phase:1,
                         position:.zero,velocity:P(0,0,25),spin:.zero,orientation:pose)
        var stiff = Piece(kind:.book,size:size,mass:0.95,phase:1,
                          position:.zero,velocity:book.velocity,spin:.zero,orientation:pose)
        for tick in 1...Swarm.hz {
            let age = Double(tick)*Swarm.dt
            book.fall(Swarm.dt,age:age)
            stiff.fall(Swarm.dt,age:age)
        }
        precondition(book.binding.angle>1 && stiff.binding.angle==0)
        precondition(book.velocity.z<stiff.velocity.z && book.binding.turn>8)
        let display = Traffic(seed:1)
        let centre = P(0,0,1)
        let angle = book.binding.angle, phase = book.binding.turn
        let board = Board(size,angle,1)
        let seam = centre-P(board.hinge,0,0)
        for side in [-1.0,1.0] {
            let b = Board(size,angle,side)
            let root = P(-b.half.x,0,-side*b.half.z)
            precondition(simd_distance(centre+b.point(root),seam)<1e-8)
            precondition(simd_distance(b.local(b.point(root)),root)<1e-8)
        }
        // Each mesh has two boards, a spine and six turning leaves.
        // The free edges move, but both gutter corners stay on the spine.
        let facing = simd_quatd(angle:0,axis:FallingFigure.y)
        func leaves(_ t: Double) -> [P] {
            display.openBook(book,centre,facing,angle,t,0,1)
            var tips = [P]()
            for page in display.loose.suffix(6) {
                let c = page.centre, w = page.width
                let middle = P(Double(c.x),Double(c.y),Double(c.z))
                let across = P(Double(w.x),Double(w.y),Double(w.z))
                precondition(w.w==5 && simd_distance(middle-across,seam)<1e-6)
                precondition(abs(atan2(across.z,across.x))<angle)
                tips.append(middle+across)
            }
            return tips
        }
        let a = leaves(phase), b = leaves(phase+1.5)
        precondition(display.loose.count==18 && simd_distance(a[3],b[3])>0.01)
        for tips in [a,b] {
            precondition(zip(tips,tips.dropFirst()).allSatisfy { $0.z<$1.z })
        }
        for _ in 0..<Swarm.hz { book.binding.advance(Swarm.dt,age:2,wind:P(-25,0,0),seed:1) }
        precondition(book.binding.angle<0.15)

        // The reader clears a closed book, but catches its extended board.
        var reader = Observer()
        let v = P(41,0,speed)
        var start = Piece(kind:.book,size:size,mass:0.82,phase:1,
                          position:P(-0.31,-0.065,-0.31),velocity:v,spin:.zero,orientation:facing)
        for halfAngle in [0.0,1.25] {
            start.binding.angle = halfAngle
            var end = start
            end.position += v*Swarm.dt
            let hit = end.strike(&reader,from:Observer(),old:start,depth:0,travel:speed*Swarm.dt)
            precondition(hit == (halfAngle>0))
            if hit { precondition(abs(end.binding.rate)>0 && end.velocity.x<v.x) }
        }
        print("Checked fore-edge lift, closing, drag, bound leaves and an extended cover contact.")
    }

    private static func checkTears() {
        let pose = simd_quatd(angle:0.45,axis:FallingFigure.z)
        let dt = Swarm.dt
        var book = Piece(kind:.book,size:P(0.184,0.267,0.0381),mass:0.82,phase:0.1,
                         position:P(0,0,1),velocity:.zero,spin:P(1,-2,3),orientation:pose)
        let page = book.weakLeaf!
        // Neither a closed binding nor an open one in still air can tear.
        for angle in [0.0,1.0] {
            book.binding.angle = angle
            book.velocity.z = angle==0 ? 25 : 0
            let before = book
            precondition(book.pullPage(before,2,1,dt)==nil && book.binding.tear==0)
        }
        book.velocity.z = 25
        let display = Traffic(seed:1)
        func draw() {
            display.openBook(book,book.position,pose,book.binding.angle,0,0,1)
        }
        let before = book
        precondition(book.pullPage(before,2,1,dt)==nil && book.binding.tear>0)
        draw()
        let peeling = display.loose.filter { $0.width.w>5 && $0.width.w<6 }
        precondition(peeling.count==1 && display.loose.count==9)
        var released = [Fragment]()
        for _ in 0..<Swarm.hz {
            let old = book
            if let free = book.pullPage(old,2,1,dt) { released.append(free) }
        }
        precondition(released.count==1 && book.binding.tear==1)
        draw()
        precondition(display.loose.count==17)
        let leaf = book.leaf(page), last = leaf.peeling(1)
        var free = released[0]
        let sheet = free.body
        precondition(free.book==2 && Float(sheet.phase)==peeling[0].centre.w)
        precondition(!display.loose.suffix(8).contains { $0.centre.w==Float(sheet.phase) })
        precondition(simd_distance(sheet.position,book.position+pose.act(last.centre))<1e-8)
        precondition(simd_distance(sheet.orientation.vector,(pose*last.facing).vector)<1e-8)
        precondition(free.bend==leaf.bend && free.wave==leaf.wave && sheet.spin != .zero)
        for _ in 0..<Swarm.hz { free.advance(dt) }
        precondition(free.body.position.z<sheet.position.z+sheet.velocity.z-2 && free.wave>leaf.wave)
        print("Checked pressure, progressive tearing, one missing page and independent printed paper flight.")
    }

    private static func checkBreakup() {
        var book = Piece(kind:.book,size:P(0.184,0.267,0.0381),mass:0.8,phase:5.45,
                         position:P(0,0,5),velocity:P(0,0,25),spin:P(1,2,-3),
                         orientation:simd_quatd(angle:0.7,axis:FallingFigure.y))
        precondition(!book.spineFails)
        book.binding.angle = 1.05
        book.velocity.z = 3
        precondition(!book.spineFails)
        book.velocity.z = 25
        precondition(book.spineFails && book.weakLeaf==nil)
        var parts = book.comeApart(book,0,Swarm.dt)
        let sheets = parts.filter { $0.body.kind == .leaf }
        precondition((18...30).contains(sheets.count) && parts.count==sheets.count+2)
        precondition(parts.prefix(2).allSatisfy { $0.body.kind == .cover })
        precondition(Set(sheets.map { $0.body.phase }).count==sheets.count)
        for i in 0..<6 {
            let page = book.leaf(i)
            precondition(sheets[i].body.phase==page.seed && sheets[i].wave==page.wave)
            let p = book.position+book.orientation.act(page.spine+page.across*page.half.x)
            precondition(simd_distance(sheets[i].body.position,p)<1e-8)
        }
        for _ in 0..<(Swarm.hz/2) {
            for i in parts.indices { parts[i].advance(Swarm.dt) }
        }
        let paper = parts.dropFirst(2).map { $0.body.position }
        let x = paper.map { $0.x }, y = paper.map { $0.y }
        precondition(x.max()!-x.min()!>1 && y.max()!-y.min()!>1)
        precondition(parts.prefix(2).allSatisfy { $0.body.binding.angle==0 })
        precondition(simd_distance(parts[0].body.position,parts[1].body.position)>0.5)

        // A real shelf strike. Both boards and all the loose pages replace
        // the volume together. A reverse seek must reconstruct the spray.
        let replay = Traffic(seed:17543,mode:.pursuit)
        _ = replay.sample(33.25)
        let frame = replay.loose
        precondition(frame.filter { $0.width.w==6 }.count>=18)
        precondition(frame.filter { $0.width.w==3 }.count>=2)
        _ = replay.sample(40)
        _ = replay.sample(33.25)
        precondition(frame==replay.loose)
        print("Checked weak spines, cover separation, page spread, preserved print and replay.")
    }

    private static func checkSpills() {
        checkBindings()
        checkTears()
        checkBreakup()
        let test = Swarm(seed:34)
        let hit = Gallery.Hit(part:.rail,time:0.5,point:P(-0.04,1.5,storey-Gallery.height),
                              normal:-FallingFigure.x)
        let strike = Gallery.Strike(hit,span/2,P(1,0,46),630)
        test.dislodge(strike,0)
        test.dislodge(strike,1)
        test.dislodge(Gallery.Strike(hit,-span/2,P(-1,0,46),3),2)
        precondition(test.spills.count==2)
        var spill = test.spills[0]
        precondition(spill.story==0 && spill.aisle==1.5 && spill.count>test.spills[1].count)
        precondition(spill.pieces.filter { $0.kind == .book }.count==spill.count)
        precondition(spill.pieces.contains { $0.kind == .splinter })
        let start = spill.pieces[0]
        precondition(start.velocity.x<0 && test.spills[1].pieces[0].velocity.x>0)
        for _ in 0..<Swarm.hz { spill.advance(Swarm.dt) }
        let book = spill.pieces[0], paper = spill.pieces[spill.count]
        precondition(paper.kind == .leaf && book.position.z>paper.position.z+2)
        precondition(book.position.z>start.position.z && book.orientation.vector != start.orientation.vector)
        var returned = book
        returned.position.x = -span/2+0.01
        returned.velocity = P(-12,0,10)
        returned.fall(Swarm.dt,age:1)
        precondition(returned.velocity.x>0 && returned.velocity.z<10 && returned.position.x > -span/2)
        for tick in 0...Swarm.hz*7 { test.advance(tick) }
        precondition(!test.spills.contains { $0.birth<=2 && $0.pieces.count>$0.count })
        let cycle = Swarm.cleaning
        let early = Swarm(seed:19,mode:.pursuit), late = Swarm(seed:19,mode:.pursuit)
        for tick in 0..<(12*Swarm.hz) {
            early.olderBook(tick,depth:0)
            late.olderBook(cycle-12*Swarm.hz+tick,depth:0)
        }
        precondition(early.spills.isEmpty && late.spills.count>30)
        late.dislodge(strike,cycle-2)
        late.advance(cycle-1)
        precondition(late.spills.isEmpty && cycle == 1440*Swarm.hz)
        late.dislodge(strike,2*cycle-2)
        late.advance(2*cycle-1)
        precondition(late.spills.isEmpty)
        // Regression for a shared spill during the one-minute handoff.
        let replay = Traffic(seed:987654321,mode:.pursuit)
        for frame in 3494...3510 {
            _ = replay.sample(Double(frame)/60)
            let centres = replay.loose.map(\.centre)
            precondition(Set(centres).count == centres.count)
        }
        print("Checked dislodged books, opposite ledges, repeated contacts, page drag, rebounds and expiry.")
    }

    private static func checkNavigation() {
        var pilot = Pilot(), person = Observer()
        pilot.command(.dive,person)
        var fastest = speed, angle = 1.0
        for i in 0..<360 {
            let t = Double(i)*Swarm.dt
            pilot.steer(t,Swarm.dt,phase:0,viewer:person,bodies:[])
            person.advance(t+Swarm.dt,FlightState(),[],Swarm.dt,pilot:pilot)
            fastest = max(fastest,person.velocity.z)
            angle = min(angle,person.gaze.act(FallingFigure.z).z)
        }
        precondition(fastest>speed+1 && angle<0.94 && pilot.tuck<0.05)
        var left = Pilot(), right = Pilot()
        left.command(.left,Observer())
        right.command(.right,Observer())
        left.steer(0.5,Swarm.dt,phase:0,viewer:Observer(),bodies:[])
        right.steer(0.5,Swarm.dt,phase:0,viewer:Observer(),bodies:[])
        precondition(right.destination.x-left.destination.x>4)

        let pass = Swarm(seed:987654321,mode:.pursuit)
        var entered = 0, aimed = 0, viewer = 0, chasing = false, contacts = 0, last = -120
        for tick in -7200..<7200 {
            let before = pass.viewerHits
            let walls = pass.wallHits
            pass.advance(tick)
            guard tick>=0 else { continue }
            if pass.wallHits>walls {
                precondition(pass.spills.contains { $0.side*pass.observer.eye.x>0 && $0.age<0.2 })
            }
            if pass.viewerHits != before {
                if tick-last>36 { contacts += 1 }
                last = tick
            }
            for body in pass.bodies {
                if body.birth == tick {
                    entered += 1
                    if body.target != nil { aimed += 1 }
                    if body.target == .viewer { viewer += 1 }
                }
                if case .reader = body.target, simd_length(body.bank)>0.1 { chasing = true }
            }
            precondition(abs(pass.observer.eye.x)<span/2 && pass.observer.velocity.z>0)
            precondition(abs(pass.observer.gaze.length-1)<1e-8)
        }
        precondition(aimed*10>entered*4 && aimed*10<entered*6 && viewer>0 && chasing)
        precondition(contacts>2 && pass.wallHits>0 && pass.pilot.dives>0)
        print("Checked dive speed and pitch, left and right steering, reader pursuit, repeated encounters and gallery contact.")
    }

    static func checkTraffic() {
        FallingFigure.checkArticulation()
        checkAirLoad()
        checkSpills()
        checkNavigation()
        var disturbed = Wake(), clear = Wake()
        disturbed.add(offset:P(0,0,2),area:0.63,speed:speed,phase:1)
        clear.add(offset:P(0,0,-2),area:0.63,speed:speed,phase:1)
        clear.add(offset:P(5,0,2),area:0.63,speed:speed,phase:1)
        precondition(disturbed.air>0 && clear.air == 0 && simd_length(disturbed.twist)>0)
        let spread = Gesture(left:1,right:1,leftLeg:1,rightLeg:1)
        let stroke = Stroke(period:10,range:1,balance:0)
        func fixture(_ z: Double, _ v: Double) -> Body {
            Body(birth:0,phase:0,mass:75,diveAt:0,stroke:stroke,fallingPast:true,
                 position:P(0,0,z),velocity:P(0,0,v),gesture:spread,figure:FallingFigure(spread,heading:0))
        }
        let target = fixture(5,speed)
        checkBookImpact(Observer(),at:P(0,0,-0.06))
        checkBookImpact(target,at:target.position+target.figure.orientation.act(target.figure.shape.head-target.figure.shape.centre))
        print("Checked moving book contacts, misses and momentum for viewer and reader, and the 24-minute cleaning.")
        // Sweep a passing head across either palm, then let the viewer
        // recover with no more contact. The same path displaced is a miss.
        for sign in [-1.0,1.0] {
            var observer = Observer()
            let h = observer.hand(sign)
            let palm = h.wrist+h.along*0.085
            let n = P(sign*0.8,0,0.6)
            var other = fixture(0,speed)
            other.figure.orientation = simd_quatd(angle:sign>0 ? 0 : .pi,axis:FallingFigure.z)
            let face = other.figure.orientation.act(other.figure.shape.head-other.figure.shape.centre)
            other.position = palm+n*0.18-face
            other.velocity -= 8*n
            var before = other
            before.position += 8*Swarm.dt*n
            let hit = contact(other,observer,from:(before,observer))!
            precondition(hit.time>0 && hit.time<1 && hit.first == .head)
            let centre = before.position+(other.position-before.position)*hit.time
            precondition(simd_distance(hit.point,centre+face+0.13*hit.normal)<1e-9)
            precondition(simd_distance(hit.point,palm-0.068*hit.normal)<1e-9)
            // Hold geometry fixed. A loose arm absorbs more of the
            // relative speed locally. A brace couples it to both bodies.
            func probe(_ tension: Double, _ closing: Double, _ descent: Double) ->
                (wrist: Double, turn: Double, recoil: Double, load: Double, otherLoss: Double) {
                var viewer = Observer(descent:descent), reader = other
                viewer.tension[sign<0 ? 0 : 1] = tension
                reader.velocity = viewer.velocity-closing*n
                var start = reader
                start.position += closing*Swarm.dt*n
                precondition(collide(&reader,&viewer,from:(start,viewer)))
                let arm = sign<0 ? viewer.left : viewer.right
                let a = reader.contactSpeed(hit.point-centre,hit.first)
                let b = viewer.contactSpeed(hit.point-Observer.centre,hit.second)
                precondition(abs(simd_dot(a-b,hit.normal))<1e-7)
                return (simd_length(arm.rate),simd_length(viewer.omega),simd_length(viewer.drift.rate),
                        viewer.recovery.load,reader.figure.loss)
            }
            let loose = probe(0,8,speed), braced = probe(1,8,speed)
            let slower = probe(0,4,speed), together = probe(0,8,speed+9)
            precondition(loose.wrist>braced.wrist && loose.turn>0 && loose.turn<braced.turn)
            precondition(loose.recoil>0 && loose.recoil<braced.recoil)
            precondition(slower.load<loose.load && slower.otherLoss<loose.otherLoss)
            precondition(abs(together.turn-loose.turn)<1e-8 && abs(together.load-loose.load)<1e-8)
            var miss = other
            miss.position.y -= 1.8
            precondition(!collide(&miss,&observer) && observer.drift.rate == .zero && observer.spin.momentum == .zero)
            let initial = other.velocity*other.mass+observer.velocity*observer.mass
            precondition(collide(&other,&observer,from:(before,observer)))
            let final = other.velocity*other.mass+observer.velocity*observer.mass
            precondition(simd_length(final-initial)<1e-8)
            let impulse = observer.drift.rate*observer.mass
            let turn = simd_cross(hit.point-Observer.centre,impulse)
            let reaction = simd_cross(hit.point-centre,-impulse)
            precondition(abs(turn.x)>1e-4 && abs(turn.y)>1e-4 && abs(turn.z)>1e-4)
            precondition(simd_distance(observer.spin.momentum,turn)<1e-8)
            precondition(simd_distance(other.figure.angular*other.mass,reaction)<1e-8)
            precondition(observer.recovery.loss>0 && other.figure.loss>0)
            let struck = sign<0 ? observer.left : observer.right
            let free = sign<0 ? observer.right : observer.left
            precondition(simd_length(struck.rate)>0.1 && free.rate == .zero)
            precondition(observer.drift.rate.x*sign<0 && observer.drift.rate.z<0)
            var bank = 0.0
            for i in 1...720 {
                let t = Double(i)*Swarm.dt
                observer.advance(t,viewer.sample(t+viewerPhase),[],Swarm.dt)
                bank = max(bank,2*acos(min(1,abs(observer.spin.offset.real))))
                precondition(observer.velocity.z>0)
                if i==7 {
                    let pose = observer.hand(sign)
                    precondition(simd_distance(pose.wrist,Hand(sign,t,.zero).wrist)>0.01)
                    var v = view(t,800,500,21,firstPerson:true)
                    let plain = v
                    eyes(t,800,500,&v,observer)
                    precondition(plain.camera.z != v.camera.z && plain.down != v.down)
                }
            }
            precondition(bank>0 && bank<0.3) // A yielding palm alone makes a small turn.
            precondition(simd_length(observer.eye)<0.0001 && simd_length(observer.spin.offset.imag)<0.0001)
        }
        // An upward impulse off to one side must swing our gaze toward
        // that wall. It has no moment around the line of sight.
        for side in [-1.0,0,1.0] {
            var observer = Observer()
            let point = P(side*0.34,0,0)
            let normal = -FallingFigure.z
            let (response,mobility) = observer.loading(normal,point,.chest)
            let before = observer.contactSpeed(point,.chest)
            observer.apply(response,100,closing:8)
            let change = observer.contactSpeed(point,.chest)-before
            precondition(abs(simd_dot(change,normal)-100*mobility)<1e-8)
            precondition(simd_distance(observer.spin.momentum,P(0,side*34,0))<1e-9)
            var total = 0.0, travel = 0.0
            var face = 0.0, down = 1.0
            for i in 1...1800 {
                let t = Double(i)*Swarm.dt
                let previous = observer.rotation
                observer.advance(t,FlightState(),[],Swarm.dt)
                let delta = observer.rotation*previous.inverse
                precondition(abs(delta.imag.x)+abs(delta.imag.z)<1e-10)
                let step = 2*atan2(delta.imag.y,delta.real)
                precondition(abs(step)<0.06)
                total += step
                travel += abs(step)
                var v = view(t,800,500,21)
                eyes(t,800,500,&v,observer)
                face = max(face,side*Double(v.across.z))
                down = min(down,Double(v.down.z))
            }
            precondition(side == 0 ? down == 1 : face>0.999 && down < -0.999)
            if side==0 { precondition(travel==0) }
            else { precondition(side*total>3*Double.pi && travel-abs(total)<1.5) }
            precondition(simd_length(observer.omega)<0.001 && simd_length(observer.eye)<0.001)
        }
        let axis = FallingFigure.y
        let aSpin = Spin(offset:simd_quatd(angle:.pi-0.02,axis:axis))
        let bSpin = Spin(offset:simd_quatd(angle:0.02 - .pi,axis:axis))
        let middle = aSpin.blended(bSpin,0.5,0,Observer().neutral)
        precondition(middle.offset.act(FallingFigure.z).z < -0.999999)
        var danger = Approach()
        danger.consider(P(0,1.2,0),P(0,4,0))
        precondition(danger.weight==0)
        danger.consider(P(0,1.2,0),P(0,-4,0))
        let guardPose = danger.arms(simd_quatd(angle:0,axis:FallingFigure.z))
        precondition(guardPose.x==0 && guardPose.y>0.9)
        var a = fixture(10,46), b = fixture(12,43)
        precondition(!collide(&a,&b))
        b.position.z = 10.23
        let momentum = a.velocity*a.mass+b.velocity*b.mass
        let relative = a.velocity.z-b.velocity.z
        precondition(collide(&a,&b) && a.velocity.z<46 && b.velocity.z>43)
        precondition(abs(a.velocity.z-b.velocity.z)<relative)
        precondition(simd_length(momentum-a.velocity*a.mass-b.velocity*b.mass)<1e-8)
        precondition(b.position.z-a.position.z>0.30)
        // Both ends of this sweep are clear of the rail. At 72 m/s the
        // hand would pass right through it with point-in-time detection.
        let rail = storey-Gallery.height
        let crossing = Gallery.contact(P(-0.11,0.6,rail-0.3),P(-0.11,0.6,rail+0.3),0.12)
        precondition(crossing.map { $0.part == .rail && $0.time>0 && $0.time<1 } == true)
        precondition(Gallery.contact(P(-0.19,0.6,rail-0.3),P(-0.19,0.6,rail+0.3),0.12) == nil)
        precondition(Gallery.contact(P(0.2,1.5,4.1),P(0.1,1.5,4.4),0.12)?.part == .post)
        precondition(Gallery.contact(P(0.2,1.5,2.1),P(0.1,1.5,2.4),0.12) == nil)
        for sign in [-1.0,1.0] {
            var old = fixture(9.54,75)
            old.position = P(sign*(span/2-0.65),0.65,9.54)
            old.figure.orientation = simd_quatd(angle:sign>0 ? .pi : 0,axis:FallingFigure.z)
            var hit = old
            hit.position.z += 0.275
            guard let strike = hit.strikeGallery(from:old,eyeDepth:0,eyeTravel:0.35) else {
                preconditionFailure("The deck crossing missed the gallery")
            }
            precondition(strike.part == .deck && strike.impulse>0 && strike.point.x*sign>15)
            precondition(hit.velocity.x*sign < 0 && hit.velocity.z < old.velocity.z)
            precondition(hit.figure.loss>0 && simd_length(hit.figure.angular)>0)
            for step in 0..<36 {
                hit.fly(age:6+Double(step)*Swarm.dt,wake:clear,eyeTravel:speed*Swarm.dt,dt:Swarm.dt)
            }
            precondition(hit.gesture.dive<0.1 && simd_length(hit.figure.omega)>0.1)
        }
        var diver = fixture(0,speed), follower = diver, control = diver
        follower.fly(age:0,wake:disturbed,eyeTravel:0,dt:Swarm.dt)
        control.fly(age:0,wake:clear,eyeTravel:0,dt:Swarm.dt)
        precondition(follower.velocity.z>control.velocity.z)
        for tick in 0..<600 {
            diver.fly(age:Double(tick)*Swarm.dt,wake:clear,eyeTravel:speed*Swarm.dt,dt:Swarm.dt)
        }
        precondition(diver.velocity.z>speed+9 && diver.figure.orientation.act(FallingFigure.x).z < -0.8 && diver.position.z>20)

        let world = Traffic(seed:21)
        var gap = 0, longest = 0
        for step in 0...1210 {
            let visible = world.sample(Double(step)/10).filter {
                let p = $0.position
                return p.z>0 && p.z<100 && abs(p.x)<0.93*p.z && abs(p.y)<0.55*p.z
            }
            if step==0 { precondition(world.observer.omega == .zero && world.observer.eye == .zero) }
            precondition(!visible.isEmpty)
            gap = visible.contains { $0.position.z<24 } ? 0 : gap+1
            longest = max(longest,gap)
        }
        precondition(longest<60 && world.contacts>0 && world.wakeSteps>0 && world.galleryHits>0)
        let replay = Traffic(seed:21)
        precondition(world.sample(121).map(\.position) == replay.sample(121).map(\.position))
        precondition(world.observer.eye == replay.observer.eye && world.observer.rotation.vector == replay.observer.rotation.vector)
        precondition(world.gaps == replay.gaps && world.loose == replay.loose)
        // Exercise the full pass, including the real camera transform. The
        // second upward view should still have near and distant traffic.
        let pass = Traffic(seed:17543)
        var inverted = false, looks = 0, populated = 0
        for frame in 0...200 {
            let people = pass.sample(205.5+Double(frame)/20)
            let down = pass.observer.rotation.act(FallingFigure.z).z
            if down>0.6 { inverted = false }
            if down < -0.8 {
                if !inverted { looks += 1; inverted = true }
                let visible = people.filter {
                    let p = $0.position
                    return $0.opacity>0.2 && abs(p.x)<0.9*p.z && abs(p.y)<0.54*p.z
                }
                if visible.contains(where:{ $0.position.z<25 }) && visible.contains(where:{ $0.position.z>30 }) {
                    populated = looks
                }
            }
        }
        precondition(looks>=2 && populated>=2 && pass.observer.recovery.load==0)
        precondition(simd_length(pass.observer.omega)<0.01 && simd_length(pass.observer.eye)<0.02)
        print("Checked both palms, loose and braced strikes, contact point, recoil, three-axis momentum, drag, overhead traffic and recovery.")
        print("Checked dives, wakes, contact momentum, swept gallery collisions, two minute boundaries, population and replay.")
    }


    // Confine the distance calculations for an ink silhouette to its own
    // projected rectangle, independent of the size of the drawable.
    private func drawForeground(_ traffic: Traffic, _ w: Int, _ h: Int, _ v: View,
                                _ e: MTLRenderCommandEncoder, _ people: [Traveller]) {
        guard let foreground, let bindings else { return }
        let observer = traffic.observer
        e.setRenderPipelineState(foreground)
        // Interleave loose objects with readers in painter's order. Pack
        // consecutive pieces together within Metal's 4 KiB inline limit.
        var next = 0
        if !traffic.loose.isEmpty {
            var lens = Ink(v.frame.x,v.frame.y,Float(w),Float(h))
            e.setVertexBytes(&lens,length:MemoryLayout<Ink>.stride,index:1)
            var focus = v.camera.w/v.frame.z
            e.setVertexBytes(&focus,length:MemoryLayout<Float>.stride,index:2)
        }
        func before(_ depth: Float) {
            let start = next
            while next<traffic.loose.count && traffic.loose[next].centre.z>depth { next += 1 }
            guard next>start else { return }
            e.setRenderPipelineState(bindings)
            let batch = 4096/MemoryLayout<LooseInk>.stride
            for i in stride(from:start,to:next,by:batch) {
                let end = min(next,i+batch)
                let pieces = traffic.loose[i..<end]
                var vertices = 18
                for piece in pieces where piece.width.w>=5 {
                    vertices = 36
                    if piece.width.w>5 && piece.width.w<6 { vertices = 72; break }
                }
                pieces.withUnsafeBytes { e.setVertexBytes($0.baseAddress!,length:$0.count,index:0) }
                e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices,instanceCount:end-i)
            }
            e.setRenderPipelineState(foreground)
        }
        let pixel = v.frame.z
        func paint(_ marks: [Ink], _ type: Float, _ alpha: Float, _ accent: Float = 0) {
            guard !marks.isEmpty && alpha > 0 else { return }
            var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
            for pt in marks {
                let p = SIMD2<Float>(pt.x,pt.y)
                lo = simd_min(lo,p - (pt.z + 5*pixel))
                hi = simd_max(hi,p + (pt.z + 5*pixel))
            }
            let centre = SIMD2<Float>(v.frame.x,v.frame.y)
            let scale = SIMD2<Float>(2/Float(w),-2/Float(h))
            lo = (centre + lo/pixel)*scale + SIMD2(-1,1)
            hi = (centre + hi/pixel)*scale + SIMD2(-1,1)
            if hi.x < -1 || lo.x > 1 || hi.y > 1 || lo.y < -1 { return }
            var clip = Ink(lo.x,lo.y,hi.x,hi.y)
            var params = Ink(Float(marks.count),type,alpha,accent)
            e.setVertexBytes(&clip,length:MemoryLayout<Ink>.stride,index:0)
            e.setFragmentBytes(&params,length:MemoryLayout<Ink>.stride,index:2)
            marks.withUnsafeBytes {
                precondition($0.count <= 4096)
                e.setFragmentBytes($0.baseAddress!,length:$0.count,index:1)
            }
            e.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        }
        for actor in people {
            var copy = v
            let depth = actor.position.z
            before(Float(depth))
            let poses = Self.pose(actor.time,view:&copy,actor:actor)
            let a = exp(-max(0,depth-32)/128)*actor.opacity
            paint(poses,0,Float(a),v.camera.w/Float(max(0.3,depth)))
        }
        before(0)
        let t = observer.time
        let toEye = FallingFigure.rotation(observer.neck.offset).inverse
        for sign in [-1.0, 1.0] {
            let pose = observer.hand(sign)
            let answering = pose.reach, wave = pose.wave
            let along = toEye.act(pose.along), outer = toEye.act(pose.outer), above = toEye.act(pose.above)
            let arm = toEye.act(pose.arm), lens = Double(v.camera.w)
            var wrist = toEye.act(pose.wrist)
            wrist.x *= min(1,Double(w)/Double(h)*0.76)
            func spot(_ x: Double,_ y: Double,_ z: Double = 0) -> P {
                wrist + outer*x + along*y + above*z
            }
            let headOffset = SIMD2<Float>((Float(w)*0.5-v.frame.x)*pixel,(Float(h)*0.5-v.frame.y)*pixel)
            func point(_ p: P, _ r: Double, _ kind: Float) -> Ink {
                let zoom = lens/p.z
                return Ink(Float(p.x*zoom)+headOffset.x,Float(p.y*zoom)+headOffset.y,Float(r*zoom),kind)
            }
            var hand = [Ink]()
            hand.reserveCapacity(180)
            func line(_ a: P,_ ra: Double,_ b: P,_ rb: Double,_ kind: Float = 0) {
                hand.append(point(a,ra,kind))
                hand.append(point(b,rb,kind))
            }
            let elbow = wrist+arm*0.264
            line(wrist+arm*0.163,0.047,wrist,0.032)
            line(wrist,0.032,spot(0,0.049),0.039)
            line(spot(-0.021,0.045),0.021,spot(-0.021,0.077),0.022)
            line(spot(0.021,0.044),0.019,spot(0.027,0.072),0.016)
            func finger(_ mcp: P,_ f: Int,_ length: Double,_ radius: Double,
                        _ spread: Double,_ curl: Double) {
                let fan = along*cos(spread)+outer*sin(spread)
                let width = outer*cos(spread)-along*sin(spread)
                func joint(_ start: P, _ extensionRatio: Double, _ radians: Double) -> P {
                    start + (fan*cos(radians)-above*sin(radians))*length*extensionRatio
                }
                let pip = joint(mcp,0.46,curl*0.24-0.045)
                let dip = joint(pip,0.30,curl*0.8)
                let tip = joint(dip,0.24,curl*1.23)
                line(mcp,radius*1.1,pip,radius*0.92)
                line(pip,radius*0.98,dip,radius*0.79)
                line(dip,radius*0.81,tip,radius*0.74)
                // Fine tapering cuts for knuckles, nail and side plane.
                line(pip-width*radius*0.48,0.00068,pip+width*radius*0.27,0.00027,1)
                line(dip-width*radius*0.40,0.0006,dip+width*radius*0.32,0.0004,1)
                let nail = dip*0.42+tip*0.58
                line(nail-width*radius*0.45,0.00055,nail+width*radius*0.43,0.0004,1)
                line(nail+width*radius*0.43,0.0005,tip+width*radius*0.40,0.0002,1)
                line(mcp+width*radius*0.62,radius*0.39,pip+width*radius*0.56,radius*0.19,2)
                line(pip+width*radius*0.66,radius*0.19,dip+width*radius*0.52,radius*0.12,2)
                if f != 4 {
                    line(mcp-width*0.004,0.00067,mcp+width*0.003,0.00032,1)
                    let tendon = spot(Double(f-1)*0.009,0.017)
                    let cut = mcp+width*0.004
                    let fraction = 0.51+0.18*cos(2.3*Double(f))
                    line(cut-along*0.007,0.00069,cut*(1-fraction)+tendon*fraction,0.00015,1)
                }
            }
            for i in 0..<4 {
                let x = [-0.031,-0.009,0.012,0.032][i]
                let y = [0.087,0.092,0.088,0.077][i]
                let joint = spot(x,y,0.003-abs(x)*0.23)
                line(spot(x*0.59,0.040),0.017,joint,0.0128)
                let spread = [-0.22,-0.052,0.128,0.37][i] * (1+0.18*wave+0.32*answering)
                let curl = 0.24+0.16*Double(i)+0.25*sin(t*2.3+Double(i)*0.8+sign)+0.12*wave
                finger(joint,i,[0.077,0.085,0.080,0.063][i],[0.0101,0.0104,0.0096,0.0084][i],spread,curl*(1-0.85*answering)+0.90*pose.curl)
            }
            let thumb = spot(-0.048,0.034,-0.011)
            line(spot(-0.018,0.031),0.021,thumb,0.015)
            finger(thumb,4,0.053,0.0125,-0.98+0.14*wave,0.36+0.11*cos(1.73*t))
            line(spot(-0.039,0.040),0.00073,spot(-0.020,0.012),0.00024,1)
            line(spot(0.023,0.014),0.009,spot(0.028,0.068),0.003,2)
            line(spot(-0.021,0.004),0.00062,spot(0.005,-0.002),0.00019,1)
            paint(hand,1,1,Float(sign))
            let flow = toEye.act(sign<0 ? observer.cuffL.offset : observer.cuffR.offset)
            let drag = simd_dot(flow,arm)
            let rim = wrist+arm*(0.105+0.043*drag)+(flow-arm*drag)*0.023
            paint([point(rim,0.079,0),point(elbow,0.083,0)],2,1,Float(sign))
        }

    }
}

// The engraving is a perspective section. Each eye ray intersects a gallery
// front. Shelves, the landing behind the rail and the recessed doors are
// unfolded within a storey so a viewer looking down can still see the books.
extension LibraryFall {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;
struct View {
    float4 frame, along, across, down, camera;
    uint4 index;
    float4 reader;
};
vertex float4 libraryPage(uint id [[vertex_id]]) {
    return float4(id==1 ? 3.f : -1.f, id==2 ? 3.f : -1.f,0,1);
}
uint scramble(uint x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu;
    return x ^ (x >> 16);
}
float unit(uint x) { return float(scramble(x) >> 8) * (1.f / 16777216.f); }
float noise2(float2 p) {
    float2 a = fract(p);
    a = a*a*(3.f-2.f*a);
    uint2 i = uint2(int2(floor(p)));
    uint n = i.x * 0x2593u + i.y * 0x352du;
    return mix(mix(unit(n),unit(n+0x2593u),a.x),
               mix(unit(n+0x352du),unit(n+0x5ac0u),a.x),a.y);
}
float stroke(float d, float radius, float aa) {
    // Box-filtered line. A subpixel spine loses density rather than flickering.
    float a = 1.f/aa;
    return min(saturate((radius-abs(d))*a+0.5f), 2.f*radius*a);
}
float repeatDistance(float x) { return abs(fract(x+.5f)-.5f); }
float edge(float d, float aa) { return saturate(.5f - d/aa); }
float segment(float2 p, float2 a, float2 b, float ra, float rb) {
    float2 v = b-a;
    float f = saturate(dot(p-a,v)/max(dot(v,v),1.e-11f));
    return length(p-a-v*f)-mix(ra,rb,f);
}

// A reader at the rail, drawn in local metres. Heads and forearms reach
// across the balustrade. The next room can be completely unoccupied.
float observer(float2 p, float lean, float aa) {
    float2 neck = float2(lean,1.42f);
    float2 hip = float2(0,.86f);
    float d = length(p - neck - float2(lean*.35f,.17f))-.119f;
    d = min(d,segment(p,hip,neck,.154f,.185f));
    d = min(d,segment(p,neck,neck+float2(.29f,-.25f),.084f,.054f));
    d = min(d,segment(p,neck,neck-float2(.23f,.35f),.082f,.045f));
    d = min(d,segment(p,hip,float2(-.105f,.085f),.109f,.068f));
    d = min(d,segment(p,hip,float2(.134f,.05f),.096f,.064f));
    return edge(d,aa);
}

fragment half4 libraryInk(float4 pos [[position]], constant View& v [[buffer(0)]],
                          constant float4* nib [[buffer(1)]]) {
    const float2 p = (pos.xy-v.frame.xy)*v.frame.z;
    const float3 sight = float3(p,v.camera.w);
    const float2 q = float2(dot(sight,v.along.xyz),dot(sight,v.across.xyz));
    const float r = abs(q.y), signWall = copysign(1.f,q.y);
    // Off-axis perspective leaves a stripe of unprinted paper between
    // vanishing edges. The scale and all longitudinal lines share a focus.
    // A centred lens projects the entire depth of the slot. Limit the
    // reciprocal only in the part of the mist too far away to resolve.
    bool eyes = v.index.w == 0;
    const float ray = (v.reader.w - signWall*v.camera.y)/(eyes ? max(r,.008f) : r+.151f);
    float depth = ray*v.camera.w;
    float x = q.x*ray + v.camera.x;
    // Optical distance stays positive even when looking up the shaft.
    // The floor displacement, on the other hand, can have either sign.
    float level = v.camera.z + dot(sight,v.down.xyz)*ray/v.frame.w;
    float dx = max(.0001f,length(float2(dfdx(x),dfdy(x))));
    float df = max(.0001f,length(float2(dfdx(level),dfdy(level))));
    uint2 pixel = uint2(pos.xy);
    float fleck = unit(pixel.x*198491317u ^ pixel.y*6542989u);
    float tooth = unit((pixel.x>>1)*123451u + (pixel.y>>1)*683921u);
    float ink = 0.f, rust = 0.f, tone = 0.f;
    float3 paper = float3(.959f,.946f,.848f);
    if (r>(eyes ? .008f : .055f)) {
        // Keep the irregularity of each pen line glued to its own wall.
        float wave = sin(3.1f*x+.4f*sin(8.f*x));
        float fray = noise2(float2(q.x*137.f,r*180.f))-.5f;
        float j = .0028f*sin(1.8f*x)+.0016f*sin(7.f*x)+.0008f*wave;
        level += j + fray * df * .8f;
        uint story = v.index.x + uint(int(floor(level)));
        uint side = signWall<0 ? 1618117u : 52817u;
        float f = fract(level);
        float z = (float(story & 3u) + f)*6.2831853f;
        x += .012f*sin(z*.25f+wave) + .004f*sin(3.f*z) + fray*dx*.86f;
        uint block = v.index.y + uint(int(floor(x/90.f)));
        float bay = fract(x/90.f)*90.f;
        uint room = scramble(side ^ (block*13007u) ^ (story*37087u) ^ v.index.z);
        uint pillar = uint(floor(bay/3.f));
        // Brush pressure, direction and dry edges are shared along each
        // stroke. Broad bands survive the speed of the fall.
        float pressure = sin(2.7f*x+.9f)+.52f*sin(6.13f*x);
        float weight = 1.f + .106f*pressure + .21f*fray;
        float heavy = .034f*weight + min(df*.80f,.045f);
        if (eyes) heavy = .026f*weight+min(df*.69f,.053f);
        // Integrate a short shutter across the moving bands. At 8.94
        // floors per second even the small shelf lines cross frames.
        float shutter = sqrt(df*df+(eyes ? .0028f : .035f*.035f));
        float deck = stroke(repeatDistance(level),heavy,shutter);
        float post = stroke(3.f*repeatDistance(x/3.f),
                            .060f+.018f*sin(2.0943951f*x+.9f)+.009f*sin(z)+.64f*dx,dx*1.27f);
        // Additional ink is laid into the main uprights every four bays.
        post = max(post,stroke(12.f*repeatDistance(x/12.f),.102f*weight+.66f*dx,dx*1.27f));
        // The near faces of the backcases project across the 12 ft
        // corridor to the rail. The cutaway retains horizontal parallax.
        float xf = v.camera.x + (x-v.camera.x)*(1.f+3.6576f/(v.reader.w-signWall*v.camera.y));
        float back = fract(xf/90.f)*90.f;
        float uprights = stroke(repeatDistance(xf/3.75f)*3.75f,.042f*weight+.34f*dx,dx*1.3f);
        float detail = eyes ? 1.f-smoothstep(.042f,.255f,df) : smoothstep(.106f,.244f,r);
        float shelf = (f-.05f)*8.f;
        float shelfZone = edge(abs(f-.425f)-.375f,df+.018f);
        float rail = stroke(f-.75616f,.011f*weight+.54f*min(df,.032f),df+.012f);
        float posts = stroke(repeatDistance(x/1.5f)*1.5f,.026f+.33f*dx,dx*1.2f);
        rail = max(rail,posts*edge(.75616f-f,df)*edge(f-.99f,df));
        float apron = stroke(f-.89f,.083f,df);
        float board = stroke(repeatDistance(shelf),.062f*weight,6.2f*shutter);
        float coverage = 0.f;
        if (eyes) {
            // As the projected gaps fall below one pixel, integrate
            // toward their ink coverage instead of aliasing the bars.
            post *= 1.f-smoothstep(.30f,1.18f,dx);
            rail *= 1.f-smoothstep(.12f,.53f,df);
        }
        if (back<60.f) {
            // Six runs of identical tan bindings. Resolve the individual
            // volumes up close and combine adjacent spines as they recede.
            uint row = uint(clamp(floor(shelf),0.f,5.f));
            uint b = scramble(room + 107u*row + 71u*pillar);
            float u = xf + (fract(shelf)-.5f)*(.080f*unit(b)-.040f) + .037f*unit(b+3u);
            float grouped = u / (5.f*.0381f);
            float k = unit(uint(int(floor(grouped+.5f)))*89u+b);
            float nibble = .013f+.011f*k+.008f*fray;
            float spine = stroke(repeatDistance(grouped)*.1905f,nibble,dx*1.3f);
            float binding = stroke(repeatDistance(grouped*5.f)*.0381f,.003f,dx*1.2f);
            float hatch = max(spine,.59f*binding*smoothstep(.006f,.02f,.026f-dx));
            float stop = smoothstep(.05f,.17f,fract(shelf))*(1.f-smoothstep(.90f,.996f,fract(shelf)));
            // Let a few volumes sit shy of the front, breaking the regular
            // hatching. A thin gold lip on the head of each binding.
            float seams = stroke(repeatDistance(xf/1.875f)*1.875f,.021f,dx*1.4f);
            float book = fract(grouped);
            float lip = stroke(fract(shelf)-.22f,.038f,df*8.f+.05f)*edge(abs(book-.5f)-.31f,dx/.19f);
            hatch = max(hatch,lip*.40f*smoothstep(.4f,.78f,r));
            hatch *= mix(.32f,1.f,smoothstep(.025f,.07f,k));
            float fine = max(max(hatch*(.42f+.58f*stop),board*.94f),seams);
            coverage = max(fine, uprights)*shelfZone*detail;
            tone = shelfZone*(.14f+.86f*smoothstep(.14f,.88f,r))*(.73f+.37f*k+.075f*wave);
            // The void belongs to the shelf. It stays in place when the
            // viewer rolls over and sees the same landing from below.
            if (eyes && row==5u && detail>0.f && f<.80f) {
                for (uint i=0; i<uint(v.down.w); ++i) {
                    float4 gap = nib[i];
                    if (gap.x==signWall && gap.y==floor(level)) {
                        float cut = stroke(xf-gap.z,gap.w,dx*1.2f)*stop*detail;
                        coverage = mix(coverage,.94f,cut);
                        tone *= 1.f-cut;
                    }
                }
            }
        } else {
            // Every 90 m the stacks give way to a landing with rooms,
            // stair entrance and a food kiosk. Keep the same architecture
            // on both banks of the gulf.
            float door = fract((back-60.f)/6.f);
            float dw = dx/6.f;
            float jamb = stroke(abs(door-.5f)-.17f,.009f+.22f*dw,dw);
            float head = stroke(f-.39f,.018f,df+.018f)*edge(abs(door-.5f)-.19f,dw);
            float reveal = edge(abs(door-.5f)-.152f,dw)*edge(.39f-f,df);
            float panel = edge(abs(door-.5f)-.085f,dw)*edge(abs(f-.51f)-.054f,df);
            float slot = stroke(f-.56f,.016f,df)*edge(abs(door-.5f)-.12f,dw);
            float darkness = back<66.f ? .91f : .18f;
            float frame = max(jamb*edge(.39f-f,df),head);
            coverage = max(frame,reveal*darkness*(1.f-.87f*panel));
            if (back<66.f) {
                // The first opening is a stairwell. The lit tread edges
                // disappear behind the far jamb.
                float stairs = stroke(repeatDistance(16.f*f-1.8f*door),.098f,16.f*df);
                coverage = max(frame, reveal*(darkness-.69f*stairs));
            } else if (back>84.f) {
                float kiosk = edge(abs(door-.5f)-.105f,dw)*edge(abs(f-.625f)-.09f,df);
                coverage = max(frame,max(kiosk,slot));
            }
            coverage = max(coverage,board*.072f)*shelfZone*detail;
            tone = .13f*shelfZone;
        }
        // The rail posts stop at each walkway. Their receding rhythm
        // breaks up the smaller comb of the spines.
        post *= .52f+.48f*edge(.73f-f,df+.02f);
        ink = max(coverage,post);
        ink = max(ink,max(deck,.89f*rail));
        // A spare double edge and intermittent hatch where the carpeted
        // landing meets the floor slab.
        ink = max(ink,stroke(f-.952f,.008f*weight,df+.018f)*detail*.80f);
        ink = max(ink,.18f*apron*stroke(repeatDistance(x*4.f),.036f,4.f*dx)*detail);
        rust = rail*.58f + apron*.046f;
        if (unit(room + pillar*619u)<.038f && r>.188f) {
            float px = (fract(bay/3.f)-.5f)*3.f + .75f*(unit(room+pillar)-.5f);
            float who = observer(float2(px*.89f,(1.f-f)*v.frame.w*.93f),.27f*(unit(room)-.5f),max(dx,df*4.f));
            ink = max(ink,who*detail);
            rust *= 1.f-who;
        }
        float frayedEdge = r + .008f*sin(q.x*7.f)+.004f*sin(q.x*82.f)+.003f*fray;
        float mist = smoothstep(.076f,.089f,frayedEdge);
        float broken = smoothstep(.067f,.125f,frayedEdge+.014f*sin(16.f*x));
        if (eyes) {
            float distance = ray*length(sight);
            float fog = exp(-.0036f*max(0.f,distance-27.f));
            mist = fog * smoothstep(.008f,.020f,r);
            ink = mix(ink,.42f,smoothstep(.32f,1.08f,df));
            ink *= mist;
            // The projecting slab, its underside and the drop shadow
            // behind its lip give the nearer galleries a visible section.
            float underside = stroke(f-.065f,.036f,shutter);
            float lip = stroke(f-.928f,.035f,shutter);
            ink = max(ink,detail*(.74f*underside+.28f*lip));
            ink = max(ink,.43f*detail*edge(f-.155f,df)*shelfZone);
            paper -= mist*(1.f-detail)*float3(.136f,.102f,.050f);
        } else {
            ink *= mix(mist,broken,.35f);
            ink *= .95f + .05f*smoothstep(.135f,.38f,r);
        }
        rust *= mist;
        float wash = smoothstep(.235f,.92f,r-.13f*q.x*signWall);
        float3 peach = float3(.999f,.656f,.471f);
        paper = mix(paper,peach,(.78f*wash+.22f*tone)*mist);
        paper -= float3(.008f,.013f,.028f)*tone;
    }
    const float2 h = p-v.reader.xy;
    if (!eyes && max(abs(h.x),abs(h.y))<v.reader.z+v.frame.z) {
        float d = 1.f;
        for (uint i=0;i<v.index.w;i+=2) {
            float4 a = nib[i], b = nib[i+1];
            d = min(d,segment(h,a.xy,b.xy,a.z,b.z));
        }
        ink = max(ink,edge(d+v.frame.z*.15f*(fleck-.5f),v.frame.z*1.18f));
    }
    float3 black = mix(float3(.028f,.022f,.041f),float3(.288f,.113f,.090f),saturate(rust));
    if (eyes) {
        // With distance the carbon black thins to cool blue-grey on vellum.
        float haze = smoothstep(38.f,202.f,depth);
        black = mix(black,float3(.135f,.213f,.248f),haze);
    }
    float3 col = mix(paper,black,saturate(ink));
    col += (.029f*fleck+.016f*tooth-.0225f)*(1.f+.75f*ink);
    return half4(half3(col),1.h);
}
struct LooseInk {
    float4 centre, width, length, thickness;
};
struct BindingVertex {
    float4 position [[position]];
    float2 uv;
    float4 material [[flat]];
};
// Three faces per solid or three strips per loose sheet. Batches with
// turning pages have six strips, split in two while a page is tearing.
// Clip spare triangles in mixed batches.
vertex BindingVertex loosePage(uint id [[vertex_id]], uint instance [[instance_id]],
                               constant LooseInk* objects [[buffer(0)]],
                               constant float4& frame [[buffer(1)]], constant float& focus [[buffer(2)]]) {
    LooseInk item = objects[instance];
    uint face = id/6u, corner = id%6u;
    float2 uv = float2(corner==1u || corner==4u || corner==5u ? 1.f : -1.f,
                       corner==2u || corner==3u || corner==5u ? 1.f : -1.f);
    float3 c = item.centre.xyz, x = item.width.xyz, y = item.length.xyz, z = item.thickness.xyz;
    float kind = item.width.w;
    float3 p;
    float surface;
    bool splitting = kind>5.f && kind<6.f;
    if (face>=(splitting ? 12u : kind>=5.f ? 6u : 3u)) {
        p = float3(0,0,-1);
        surface = 0.f;
    } else if (kind>=5.f) {
        // Split the mesh at the moving tear, pinning the intact gutter.
        // At release this is exactly Leaf.peeling(1) in the book frame.
        uv.x = (uv.x+2.f*float(face%6u)-5.f)/6.f;
        float end = (uint(item.centre.w)&1u)==0u ? 1.f : -1.f;
        float tear = kind-5.f, line = end*(2.f*tear-1.f);
        if (splitting) {
            uv.y = face<6u ? (uv.y<0.f ? -1.f : line) : (uv.y<0.f ? line : 1.f);
        }
        float u = .5f*(uv.x+1.f), wave = item.length.w;
        float bow = .70f*(1.f-uv.x*uv.x)*sin(wave-1.45f*u);
        float tip = u*u*(.53f*uv.y*cos(wave)+.32f*sin(1.6f*wave));
        p = c + uv.x*x + uv.y*y + z*(bow+tip);
        if (splitting) {
            float a = end*.23f*tear;
            float dx = (uv.x+1.f)*length(x);
            float dy = end*min(0.f,end*(uv.y-line))*length(y);
            p += normalize(x)*((cos(a)-1.f)*dx-sin(a)*dy)
               + normalize(y)*(sin(a)*dx+(cos(a)-1.f)*dy);
        }
        surface = wave;
    } else if (kind==1.f) {
        uv.x = (uv.x+2.f*(float(face)-1.f))/3.f;
        float bow = .021f*item.length.w*(1.f-uv.x*uv.x);
        float twist = .013f*sin(item.centre.w)*uv.x*uv.y;
        p = c + uv.x*x + uv.y*y + normalize(z)*(bow+twist);
        surface = 0.f;
    } else {
        float3 normal = face==0u ? x : face==1u ? y : z;
        float facing = dot(-c,normal);
        // When the eye lies between parallel faces, neither is visible.
        float side = copysign(1.f,facing);
        float3 u = face==0u ? z : x, v = face==1u ? z : y;
        float3 offset = side*normal + u*uv.x + v*uv.y;
        if (kind==2.f) {
            float along = face==1u ? side : uv.y;
            offset = mix(y*along,offset,.61f+.39f*along);
        }
        p = c + offset;
        if (abs(facing)<=dot(normal,normal)) p=float3(0,0,-1);
        surface = face==0u ? side : float(face+1u);
        if (kind==3.f && face==2u) surface *= side;
    }
    BindingVertex out;
    float2 screen = (frame.xy*p.z+p.xy*focus)*2.f/frame.zw;
    out.position = float4(screen.x-p.z,p.z-screen.y,.055f,p.z);
    out.uv = uv;
    out.material = float4(kind,surface,item.centre.w,item.thickness.w);
    return out;
}
fragment half4 bindingInk(BindingVertex in [[stage_in]]) {
    float2 p = in.uv, aa = max(fwidth(p),float2(.0001f));
    float kind = in.material.x, face = in.material.y, seed = in.material.z;
    float3 black = float3(.040f,.023f,.043f);
    float3 page = float3(.998f,.941f,.787f);
    float3 hide = mix(float3(.47f,.178f,.097f),float3(.93f,.565f,.252f),.5f+.48f*sin(seed));
    float2 margins = (1.f-abs(p))/aa;
    float rim = 1.f-smoothstep(.35f,1.3f,min(margins.x,margins.y));
    float3 col;
    if (kind>=5.f || (kind==3.f && face==-3.f)) {
        // Only the part already pulled off the thread has a ragged edge.
        if (kind>5.f) {
            float end = (uint(seed)&1u)==0u ? 1.f : -1.f;
            float peeled = smoothstep(0.f,.04f,2.f*(kind-5.f)-1.f-end*p.y);
            float rough = peeled*(.03f+.012f*sin(103.f*p.y+seed)+.016f*sin(39.f*p.y));
            float gap = p.x+1.f-rough;
            if (gap<0.f) discard_fragment();
            rim = max(rim,1.f-smoothstep(.3f,1.2f,gap/aa.x));
        }
        // Break up the tiny type with gaps and ascenders, filtering it
        // down to a light patch of ink once the lines are subpixel.
        float2 cell = (p+1.f)*float2(34.f,18.f);
        float2 footprint = aa*float2(34.f,18.f);
        uint row = uint(floor(cell.y)), salt = row*9721u+uint(seed*771.f);
        float run = unit(salt), glyph = unit(salt+uint(floor(cell.x))*18199u);
        float2 f = fract(cell);
        float height = .28f+.20f*glyph;
        float stem = stroke(f.x-.22f,.090f,footprint.x);
        float loop = stroke(f.x-.63f,.104f,footprint.x);
        float crossbar = stroke(f.y-.44f,.055f,footprint.y);
        float mark = max(max(stem,loop*step(.29f,glyph)),crossbar*.82f);
        mark *= stroke(f.y-.65f+height*.5f,height*.5f,footprint.y)*step(.13f,glyph);
        float rowInk = stroke(f.y-.47f,.17f,footprint.y);
        mark = mix(mark,.42f*rowInk,smoothstep(.18f,.78f,footprint.x));
        mark = mix(mark,.135f,smoothstep(.13f,.84f,footprint.y));
        float end = .785f-.08f*run-(run<.09f ? .35f : 0.f);
        float block = edge(max(-.76f-p.x,p.x-end),aa.x)*edge(abs(p.y)-.78f,aa.y);
        float gutter = 1.f-smoothstep(-1.f,-.52f,p.x);
        float curl = kind>=5.f ? .5f+.5f*cos(face-2.5f*p.x+p.y*.51f) : .20f;
        col = mix(page,float3(1.f,.994f,.955f),.25f+.62f*curl);
        col = mix(col,float3(.52f,.264f,.138f),.38f*gutter+.095f*(1.f-curl));
        col = mix(col,black,max(.84f*rim,.90f*block*mark));
    } else if (kind==4.f) {
        float band = stroke(abs(p.y)-.71f,.045f,aa.y);
        col = mix(hide*.55f,page,.65f*band);
        col = mix(col,black,.81f*rim);
    } else if (kind==1.f) {
        // The leaves are blank, with a fold and a rough torn gutter.
        float torn = .022f*sin(27.f*p.y+seed)+.017f*sin(49.f*p.y);
        if (p.x<-.948f+torn) discard_fragment();
        float fold = stroke(p.x-.32f*p.y+.37f,.009f,aa.x+.32f*aa.y);
        col = mix(page,float3(1.f,.991f,.930f),smoothstep(-.5f,.16f,p.x-.32f*p.y));
        col = mix(col,black,.77f*rim+.22f*fold);
    } else if (kind==2.f) {
        col = mix(hide,black,.40f+.42f*rim+.13f*sin(p.x*9.f+seed));
    } else {
        if (face==3.f) {
            // Tan cloth cover, pressed border and a dark hinge.
            float border = min(abs(abs(p.x)-.84f)/aa.x,abs(abs(p.y)-.885f)/aa.y);
            float key = 1.f-smoothstep(.15f,.95f,border);
            float hinge = stroke(p.x+.80f,.019f,aa.x);
            float hatch = stroke(repeatDistance(17.f*p.x+11.f*p.y),.082f,17.f*aa.x+11.f*aa.y);
            float edgeLight = smoothstep(.51f,.94f,p.x);
            col = mix(hide,page,.16f*edgeLight);
            col = mix(col,black,max(.62f*hinge,max(.36f*key,.30f*hatch)));
        } else if (face<0.f) {
            float band = stroke(abs(p.y)-.71f,.045f,aa.y);
            col = mix(hide*.64f,float3(.992f,.750f,.335f),band);
        } else {
            // Warm paper block held between the projecting boards.
            float across = face==2.f ? p.y : p.x;
            float da = face==2.f ? aa.y : aa.x;
            float leaves = stroke(repeatDistance(9.f*across),.11f,9.f*da);
            col = mix(page,hide,.13f+.31f*leaves);
            col = mix(col,hide*.64f,smoothstep(.66f,.87f,abs(across)));
        }
        col = mix(col,black,.94f*rim);
    }
    col += .047f*(unit(uint(in.position.x)*809749u+uint(in.position.y)*97651u)-.5f);
    float alpha = in.material.w;
    return half4(half3(col*alpha),half(alpha));
}
vertex float4 inkQuad(uint i [[vertex_id]], constant float4& bounds [[buffer(0)]]) {
    return float4((i&1u) ? bounds.z : bounds.x,(i&2u) ? bounds.w : bounds.y,0,1);
}
fragment half4 foregroundInk(float4 pos [[position]], constant View& v [[buffer(0)]],
                             constant float4* nib [[buffer(1)]], constant float4& info [[buffer(2)]]) {
    float2 p = (pos.xy-v.frame.xy)*v.frame.z;
    float pixel = v.frame.z;
    float grit=unit(uint(pos.x)*809749u+uint(pos.y)*97651u)-.5f;
    float3 black = float3(.035,.024,.045);
    float3 page = float3(.985,.913,.756);
    float3 warm = float3(.880,.456,.257);
    float3 cotton = float3(.998,.982,.934);
    if (info.y==2.f) {
        // Wide cotton cuffs, with the same dark key line as the hands.
        float2 axis = nib[1].xy-nib[0].xy;
        float len = length(axis);
        axis /= len;
        float2 rel = p-nib[0].xy;
        float y = dot(rel,axis);
        float x = dot(rel,float2(axis.y,-axis.x))*info.w;
        float w = mix(nib[0].z,nib[1].z,saturate(y/len));
        float u = x/w;
        float v = y - .009f*u*u+.003f*u;
        float ripple = .0018f*sin(239.f*v+u)+.0008f*sin(v*561.f);
        float sd = max(-v,abs(x)-w+ripple);
        float a = edge(sd+grit*.31f*pixel,pixel*1.3f);
        float rim = max(stroke(v-.006f,.0012f,pixel),stroke(v-.043f,.0015f,pixel));
        float seam = stroke(u+.80f-.025f*sin(v*47.f),.018f,pixel/w);
        float hatch = stroke(repeatDistance(12.f*u+31.f*v),.105f,pixel*12.f/w);
        float ridges = hatch*edge(v-.039f,pixel)*edge(.012f-v,pixel)*smoothstep(-.16f,.91f,u);
        float fold = stroke(u-.24f+3.8f*v,.063f,pixel/w)*smoothstep(.05f,.13f,v);
        float3 colour = mix(cotton,page,.54f*smoothstep(-.5f,.7f,u));
        float outline = edge(-sd-.0027f,pixel);
        colour = mix(colour,black,max(outline,max(.63f*max(seam,rim),.43f*max(fold,ridges))));
        colour += .039f*grit;
        return half4(half3(colour*a),half(a));
    }
    if (info.y==0.f) {
        // Resolve the material at the near surface of each projected
        // stroke. Preserve a bold silhouette when the robe is subpixel.
        float fabric=1.f, body=1.f, pleat=1.f, clothZ=9.f, bodyZ=9.f;
        float metre = max(info.w,pixel);
        for (uint i=0;i<uint(info.x);i+=2) {
            float4 a=nib[i], b=nib[i+1];
            float2 axis=b.xy-a.xy;
            float t=saturate(dot(p-a.xy,axis)/max(1.e-11f,dot(axis,axis)));
            float sd=length(p-a.xy-axis*t)-mix(a.z,b.z,t);
            float z=abs(mix(a.w,b.w,t))+sd/metre;
            if (a.w<0.f) {
                fabric=min(fabric,sd);
                if (sd<pixel) clothZ=min(clothZ,z);
            } else if (a.w>0.f) {
                body=min(body,sd);
                if (sd<pixel) bodyZ=min(bodyZ,z);
            } else pleat=min(pleat,sd);
        }
        float d=min(fabric,body)+.16f*pixel*grit;
        float contour=max(.83f*pixel,.010f*metre);
        float rim=edge(d-.35f*pixel,1.18f*pixel);
        float fill=edge(fabric+contour,1.13f*pixel);
        float inFront=smoothstep(-.03f,.03f,clothZ-bodyZ)*edge(body-.40f*pixel,1.2f*pixel);
        float folds=edge(pleat,1.3f*pixel)*smoothstep(27.f,96.f,metre/pixel);
        float shade=.29f*edge(-fabric-.041f*metre,1.4f*pixel);
        float valley=edge(pleat-.024f*metre,max(.041f*metre,pixel))*smoothstep(28.f,110.f,metre/pixel);
        float3 linen=mix(cotton,page,shade+.53f*valley)+.035f*grit;
        float3 colour=mix(black,linen,fill*(1.f-inFront)*(1.f-.40f*folds));
        float alpha=rim*info.z;
        return half4(half3(colour*alpha),half(alpha));
    }
    float d = 1.f, detail = 1.f, shadow = 1.f;
    for (uint i=0;i<uint(info.x);i+=2) {
        float4 a = nib[i], b = nib[i+1];
        float sd = segment(p,a.xy,b.xy,a.z,b.z);
        if (a.w==0.f) d=min(d,sd);
        else if (a.w==1.f) detail=min(detail,sd);
        else shadow=min(shadow,sd);
    }
    d += .22f*pixel*grit;
    float a = edge(d-.0014f,pixel*1.21f);
    float outline = edge(-d-.00138f,pixel*1.05f);
    float line = edge(detail,pixel*1.12f);
    float hatch = stroke(repeatDistance((p.x*info.w+.53f*p.y)*158.f),.097f,pixel*165.f);
    float shade = edge(shadow,pixel*2.f);
    float shadeEdge = 1.f-smoothstep(.003f,.013f,-d);
    float3 colour = mix(page,warm,.15f+.55f*shade+.22f*shadeEdge);
    colour = mix(colour,black,max(outline,max(line,.6f*shade*hatch)));
    colour += .052f*grit;
    return half4(half3(colour*a),half(a));
}

"""#
}
