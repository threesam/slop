import Foundation
import simd

// A sequence of contacts can overwhelm a faller's ability to hold a
// posture. Use a work-per-mass proxy for this response, separate from
// the impulse solve. A resting overlap or a friction pass adds no load.
struct ImpactRecovery {
    private(set) var load = 0.0
    var loss: Double {
        let f = min(1,load/3.8)
        return f*f*(3-2*f)
    }
    var control: Double { (1-loss)*(1-loss) }
    func blended(_ other: Self, _ t: Double) -> Self {
        Self(load:load+(other.load-load)*t)
    }

    mutating func absorb(_ impulsePerMass: Double, closing: Double) {
        guard closing>0 else { return }
        load = min(7.5,load+0.5*closing*abs(impulsePerMass))
    }

    mutating func advance(_ dt: Double, spin: Double, response: Double) {
        guard load>0 else { return }
        // Regaining posture is harder while still tumbling. A second
        // impact can interrupt an incomplete recovery.
        let rate = response*(1+0.8*control)/(1+0.16*min(5,spin))
        load = max(0,load-dt*rate)
    }
}

// The fraction of free arm motion available to an impulse. A braced
// elbow still yields a little. Use this factor once in both the predicted
// contact mobility and the actual change of joint velocity.
func armCompliance(_ tension: Double) -> Double {
    1-0.94*max(0,min(1,tension))
}

// Active ragdoll for the other readers. SI units. The body frame is
// right handed, x toward the feet and z down the shaft in a flat fall.
// Both the flight model and the ink renderer consume these same joints.
struct FallingFigure {
    static let airDensity = 1.225
    typealias V = SIMD3<Double>
    typealias Q = SIMD4<Double>
    static let x = V(1,0,0), y = V(0,1,0), z = V(0,0,1)

    // Draw once at entry. The ranges overlap. Sex never selects a flight
    // style, strength, joint response or likelihood of striking a gallery.
    struct Profile {
        enum Hair { case close, crop, curls, bob, tied, loose }
        let woman: Bool
        let height, shoulders, hips, build, waist, legs: Double
        let hair: Hair
        let phase: Double

        init(_ random: () -> Double = { 0.5 }) {
            woman = random()<0.5
            height = 0.932+0.136*random()+(woman ? -0.018 : 0.018)
            shoulders = (0.131+0.031*random()+(woman ? 0 : 0.021))*height
            hips = (0.079+0.021*random()+(woman ? 0.015 : 0))*height
            build = 0.88+0.24*random()
            waist = (woman ? 0.086 : 0.106)*build
            legs = 0.96+0.08*random()
            let styles: [Hair] = woman ? [.crop,.curls,.tied,.bob,.loose,.tied,.loose] :
                                         [.close,.crop,.curls,.crop,.close,.tied,.bob]
            hair = styles[Int(Double(styles.count)*random())]
            phase = random()*2*Double.pi
        }
    }

    struct Part: Equatable {
        // The root is the pelvis. Joint 0 contains the back and neck.
        // Remaining joints are two shoulders and two hips, in that order.
        let chain: Int
        let distal: Bool
        static let pelvis = Part(chain:-1,distal:false)
        static let chest = Part(chain:0,distal:false)
        static let head = Part(chain:0,distal:true)
        var onChest: Bool { chain >= 0 && chain <= 2 }
    }

    struct Joint {
        var q, rate: Q
        let low, high, inertia: Q    // inertia per kg, m²
        var slack = 0.0

        init(_ index: Int, target: Q) {
            if index == 0 {
                low = Q(-0.45,-0.57,-1.14,-0.72)
                high = Q(0.45,0.84,1.14,0.95)
                inertia = Q(0.048,0.046,0.005,0.005)
            } else if index <= 2 {
                low = Q(0.04,-1.20,-1.49,0.035)
                high = Q(2.96,1.26,1.62,2.49)
                inertia = Q(0.0065,0.0065,0.0011,0.0013)
            } else {
                low = Q(-0.055,-0.72,-0.44,0.025)
                high = Q(0.88,1.67,0.51,2.36)
                inertia = Q(0.031,0.031,0.005,0.0059)
            }
            q = simd_clamp(target,low,high)
            rate = .zero
        }

        // Implicit spring/damper on the next angle and angular speed.
        // Each joint loses tone locally. The passive stops remain active.
        mutating func advance(target: Q, load: Q, tone: Double, dt: Double) {
            let drive = tone/(1+slack*slack)
            let frequency = 3.2+23*drive
            let stiffness = frequency*frequency
            let damping = 4.2+34*drive
            let goal = simd_clamp(target,low,high)
            let acceleration = stiffness*(goal-q) + load/inertia
            rate = (rate+dt*acceleration)/(1+dt*damping+dt*dt*stiffness)
            let proposed = q+dt*rate
            q = simd_clamp(proposed,low,high)
            // Unilateral joint limits absorb outward motion without
            // suppressing motion away from the stop.
            rate.replace(with: Q.zero, where: q .!= proposed)
            slack *= 1/(1+dt*2.7)
        }

        mutating func kick(_ momentum: Q) {
            let change = momentum/inertia
            // Soft tissue yields in a fast contact. Keep the feed-through
            // to the body even when a joint reaches its speed limit.
            let speed = rate+change
            rate = simd_clamp(speed,Q(repeating:-25),Q(repeating:25))
            slack = min(7,slack+0.21*simd_length(change))
        }
    }

    static func target(_ i: Int, _ g: LibraryFall.Gesture) -> Q {
        if i == 0 {
            let lean = 0.27*g.twist+copysign(0.15,g.twist)*g.reach
            let arch = -0.20+0.52*g.tuck+0.13*g.reach
            return Q(-lean,arch*(1-g.dive),0.52*g.look-0.23*g.twist,-0.24+0.27*g.tuck-0.25*g.look)
        }
        let side = i%2 == 1 ? -1.0 : 1.0
        if i<=2 {
            let a = g.arm(side)
            let spread = 0.42+1.35*a-0.42*side*g.sweep
            let elbow = 1.98-1.53*a+0.37*side*g.bend
            let open = Q(spread,0.02-0.24*a+0.23*side*g.bend,0.40-0.66*a+0.4*g.sweep,elbow)
            let flying = open+(Q(0.115,-0.08,0.08,0.095)-open)*g.dive
            // Turn the near forearm across the face. This is a target,
            // so the shoulder can still be driven back by the contact.
            let guardPose = Q(2.28,0.39,0.41,1.06)
            return flying+(guardPose-flying)*g.brace[i-1]
        }
        let extensionRatio = g.leg(side)
        let kick = Q(0.13+0.41*extensionRatio+0.10*side*g.bend,
                     0.08+0.82*(1-extensionRatio),0.15+0.12*side*g.sweep,1.91-1.53*extensionRatio)
        return kick+(Q(0.065,0.025,0.02,0.070)-kick)*g.dive
    }

    struct Limb {
        let root, hinge, end, tip: V
        let sweep, lift, twist, bend: V
        init(_ i: Int, _ q: Q, _ shoulder: V, _ spine: simd_quatd, _ profile: Profile) {
            let arm = i<=2, sign = i%2 == 1 ? -1.0 : 1.0
            let frame = arm ? spine : simd_quatd(real:1,imag:.zero)
            root = arm ? shoulder+frame.act(V(0,sign*profile.shoulders,0)) : V(0,sign*profile.hips,0)
            let forward = frame.act(V(cos(q.x),sign*sin(q.x),0))
            let side = frame.act(V(-sin(q.x),sign*cos(q.x),0))
            let down = frame.act(z)
            let upper = forward*cos(q.y)+down*sin(q.y)
            let tangent = down*cos(q.y)-forward*sin(q.y)
            let plane = arm ? q.z : q.z-Double.pi/2
            let fold = side*cos(plane)+tangent*sin(plane)
            let lower = upper*cos(q.w)+fold*sin(q.w)
            let scale = profile.height*(arm ? 1 : profile.legs)
            hinge = root+upper*(scale*(arm ? 0.314 : 0.442))
            end = hinge+lower*(scale*(arm ? 0.264 : 0.440))
            let foot = 0.76*lower-0.65*foldDirection(upper,fold,q.w)
            tip = end+scale*(arm ? lower*0.109 : foot*0.174)
            sweep = sign*down
            lift = -sign*side
            twist = sign*upper
            bend = simd_cross(upper,fold)
        }

        // Columns of the point Jacobian are axis × (point - pivot).
        func leverage(_ p: V, _ f: V, _ distal: Bool) -> Q {
            let m = simd_cross(p-root,f)
            let flex = distal ? simd_dot(bend,simd_cross(p-hinge,f)) : 0
            return Q(simd_dot(m,sweep),simd_dot(m,lift),simd_dot(m,twist),flex)
        }
        func speed(_ p: V, _ rate: Q, _ distal: Bool) -> V {
            let upper = sweep*rate.x+lift*rate.y+twist*rate.z
            let extra = distal ? simd_cross(bend,p-hinge)*rate.w : .zero
            return simd_cross(upper,p-root)+extra
        }
    }

    private static func foldDirection(_ upper: V, _ fold: V, _ angle: Double) -> V {
        fold*cos(angle)-upper*sin(angle)
    }

    struct Segment {
        let part: Part
        let p, axis: V
        let fraction, broadside, edge: Double
    }

    struct Skeleton {
        let profile: Profile
        let waist: V
        let spine, headFrame: simd_quatd
        let shoulder, neck, head, spineAxis, neckAxis: V
        let limbs: [Limb]
        let segments: [Segment]
        let centre, inertia: V

        init(_ joints: [Joint], _ profile: Profile) {
            self.profile = profile
            waist = V(-0.22*profile.height,0,0)
            let q = joints[0].q
            let lateral = simd_quatd(angle:q.x,axis:z)
            spineAxis = lateral.act(y)
            spine = lateral*simd_quatd(angle:q.y,axis:y)
            shoulder = waist-spine.act((0.27*profile.height)*x)
            neck = shoulder-spine.act((0.145*profile.height)*x)
            let turn = spine*simd_quatd(angle:q.z,axis:z)
            neckAxis = turn.act(y)
            headFrame = turn*simd_quatd(angle:q.w,axis:y)
            head = neck-headFrame.act(0.15*x)

            // Mass fractions and proximal centres follow Dempster, with
            // hands and feet lumped into their distal segments.
            var parts = [Segment]()
            parts.reserveCapacity(11)
            parts.append(Segment(part:.pelvis,p:0.52*waist,axis:x,fraction:0.225,broadside:0.115,edge:0.43))
            parts.append(Segment(part:.chest,p:waist+0.51*(shoulder-waist),axis:spine.act(x),
                                 fraction:0.272,broadside:0.147,edge:0.48))
            parts.append(Segment(part:.head,p:head,axis:headFrame.act(x),fraction:0.081,broadside:0.041,edge:0.86))
            var bones = [Limb]()
            bones.reserveCapacity(4)
            for i in 1...4 {
                let l = Limb(i,joints[i].q,shoulder,spine,profile)
                bones.append(l)
                let arm = i<=2
                let a = l.hinge-l.root, b = l.end-l.hinge
                parts.append(Segment(part:Part(chain:i,distal:false),p:l.root+a*(arm ? 0.436 : 0.433),
                                     axis:simd_normalize(a),fraction:arm ? 0.028 : 0.100,
                                     broadside:arm ? 0.042 : 0.062,edge:arm ? 0.21 : 0.32))
                parts.append(Segment(part:Part(chain:i,distal:true),p:l.hinge+b*(arm ? 0.682 : 0.60),
                                     axis:simd_normalize(b),fraction:arm ? 0.022 : 0.061,
                                     broadside:arm ? 0.044 : 0.052,edge:arm ? 0.23 : 0.30))
            }
            limbs = bones
            segments = parts
            var c = V.zero
            for part in parts { c += part.fraction*part.p }
            centre = c
            // Segment-centre parallel axis terms, plus finite section radii.
            var diagonal = V(0.008,0.013,0.014)
            for part in parts {
                let r = part.p-c
                diagonal += part.fraction*(V(repeating:simd_length_squared(r))-r*r)
            }
            inertia = diagonal
        }

        func trunkLeverage(_ part: Part, _ p: V, _ force: V) -> Q {
            guard part.onChest else { return .zero }
            let m = simd_cross(p-waist,force)
            let h = part == .head ? simd_cross(p-neck,force) : V.zero
            return Q(m.z,simd_dot(m,spineAxis),simd_dot(h,spine.act(z)),simd_dot(h,neckAxis))
        }
        func localSpeed(_ part: Part, _ p: V, _ joints: [Joint]) -> V {
            var v = V.zero
            if part.onChest {
                let q = joints[0].rate
                v = simd_cross(z*q.x+spineAxis*q.y,p-waist)
                if part == .head { v += simd_cross(spine.act(z)*q.z+neckAxis*q.w,p-neck) }
            }
            if part.chain>0 { v += limbs[part.chain-1].speed(p,joints[part.chain].rate,part.distal) }
            return v
        }
    }

    // Seven pieces of cloth share the underlying bones. Deflection is
    // measured in fractions of the slack available at that seam. The
    // windward face can tighten against the body while the back balloons.
    struct Robe {
        struct Panel {
            var deflection = V.zero
            private var rate = V.zero

            mutating func load(_ target: V, _ frequency: Double, _ dt: Double) {
                let k = frequency*frequency
                rate += (target-deflection)*(dt*k)
                rate /= 1+dt*(1.28*frequency+dt*k)
                deflection += rate*dt
                let stretch = simd_length_squared(deflection)
                if stretch>1 { deflection /= sqrt(stretch) }
            }
        }
        var chest = Panel(), left = Panel(), right = Panel()
        var thighL = Panel(), thighR = Panel(), hemL = Panel(), hemR = Panel()
        var phase = 0.0

        mutating func load(_ s: Segment, _ wind: V, _ pressure: Double, _ dt: Double) {
            let part = s.part
            if part == .chest {
                phase += dt*27*sqrt(pressure/(pressure+760))
            } else if part.chain<1 || (part.chain<3 && !part.distal) { return }
            // Resolve local dynamic pressure across each moving segment.
            // Flow along a limb draws the cloth lengthwise more gently.
            let axis = s.axis*simd_dot(wind,s.axis)
            let push = (0.54*axis-wind)*(pressure/(pressure+370))
            switch part.chain {
            case 0: chest.load(push,36,dt)
            case 1: left.load(push,25,dt)
            case 2: right.load(push,25,dt)
            case 3 where !part.distal: thighL.load(push,28,dt)
            case 4 where !part.distal: thighR.load(push,28,dt)
            case 3: hemL.load(push+simd_cross(push,s.axis)*(0.42*sin(phase)),17,dt)
            case 4: hemR.load(push+simd_cross(push,s.axis)*(0.42*sin(phase+1.7)),15,dt)
            default: break
            }
        }
    }

    // Momentum and inertia are divided by total mass. Keep angular momentum
    // in the shaft frame so a tuck changes spin without creating momentum.
    var orientation: simd_quatd
    var angular = V.zero
    private(set) var joints: [Joint]
    private(set) var shape: Skeleton
    private(set) var area = 0.64
    private(set) var tension = SIMD2<Double>.zero
    private var recovery = ImpactRecovery()
    var loss: Double { recovery.loss }
    private(set) var trail = V(0,0,-1)
    private var trailRate = V.zero
    private(set) var robe = Robe()

    init(_ pose: LibraryFall.Gesture, heading: Double, profile: Profile = Profile()) {
        orientation = simd_quatd(angle:heading,axis:Self.z)
        robe.phase = profile.phase
        joints = (0...4).map { Joint($0,target:Self.target($0,pose)) }
        shape = Skeleton(joints,profile)
    }

    // Relative motion of the centre of mass and angular momentum carried
    // by swinging limbs. The trunk counter-rotates when the arms move.
    private func motion() -> (centre: V, omega: V) {
        var v = V.zero, h = V.zero
        for s in shape.segments {
            let dm = s.fraction*shape.localSpeed(s.part,s.p,joints)
            v += dm
            h += simd_cross(s.p-shape.centre,dm)
        }
        return (v,(orientation.inverse.act(angular)-h)/shape.inertia)
    }
    var omega: V { motion().omega }

    // Reconstruct the axes and inertia at impact. Keep the updated rates
    // so a second strike in this step sees the impulse from the first.
    func atContact(from old: Self, _ t: Double) -> Self {
        var frame = self
        frame.orientation = simd_slerp(old.orientation,orientation,t)
        frame.tension = old.tension+(tension-old.tension)*t
        for i in joints.indices {
            frame.joints[i].q = old.joints[i].q+(joints[i].q-old.joints[i].q)*t
        }
        frame.shape = t == 0 ? old.shape : Skeleton(frame.joints,shape.profile)
        return frame
    }

    func speed(at offset: V, part: Part) -> V {
        let r = orientation.inverse.act(offset)
        let m = motion()
        let joint = shape.localSpeed(part,r+shape.centre,joints)
        return orientation.act(simd_cross(m.omega,r)+joint-m.centre)
    }

    private func distribute(_ part: Part, _ p: V, _ force: V, _ result: inout [Q]) {
        if part.onChest { result[0] += shape.trunkLeverage(part,p,force) }
        if part.chain>0 {
            result[part.chain] += shape.limbs[part.chain-1].leverage(p,force,part.distal)
        }
    }

    struct Response {
        let direction, moment: V
        let joints: [Q]
        let mobility: Double
    }

    // J M^-1 J^T in reduced coordinates. Include the inertial reaction
    // of all the other segments, even for a direct hit to the trunk.
    func response(_ direction: V, at offset: V, part: Part) -> Response {
        let n = orientation.inverse.act(direction), r = orientation.inverse.act(offset)
        let moment = simd_cross(r,n)
        let dw = moment/shape.inertia
        var levers = [Q](repeating:.zero,count:joints.count)
        distribute(part,r+shape.centre,n,&levers)
        for s in shape.segments {
            let reaction = -s.fraction*(n+simd_cross(dw,s.p-shape.centre))
            distribute(s.part,s.p,reaction,&levers)
        }
        var mobility = 1+simd_dot(moment,dw)
        for i in levers.indices {
            let free = levers[i]
            if i==1 || i==2 { levers[i] *= armCompliance(tension[i-1]) }
            mobility += simd_dot(free,levers[i]/joints[i].inertia)
        }
        return Response(direction:direction,moment:simd_cross(offset,direction),joints:levers,mobility:mobility)
    }

    // Magnitude is impulse per kg. Velocity of the centre is handled by
    // the caller so two readers can exchange exactly opposite impulses.
    mutating func apply(_ response: Response, _ magnitude: Double, closing: Double) {
        angular += magnitude*response.moment
        for i in joints.indices { joints[i].kick(response.joints[i]*magnitude) }
        recovery.absorb(magnitude,closing:closing)
    }

    static func rotation(_ step: V) -> simd_quatd {
        let a = simd_length(step)
        if a<1e-10 { return simd_quatd(real:1,imag:0.5*step) }
        return simd_quatd(angle:a,axis:step/a)
    }
    func predicted(_ dt: Double) -> simd_quatd {
        simd_normalize(orientation*Self.rotation(omega*dt))
    }

    // Local relative wind includes translation, rigid rotation and each
    // segment's own motion. Sum forces and moments at the pressure centres.
    mutating func fly(_ g: LibraryFall.Gesture, through air: V, mass: Double,
                      wake: V, dt: Double) -> V {
        let m = motion(), through = orientation.inverse.act(air)
        var total = V.zero, torque = V.zero
        var loads = [Q](repeating:.zero,count:joints.count)
        area = 0
        for s in shape.segments {
            let r = s.p-shape.centre
            let moving = shape.localSpeed(s.part,s.p,joints)-m.centre
            let v = through+simd_cross(m.omega,r)+moving
            let speed = max(1e-8,simd_length(v)), wind = v/speed
            let along = simd_dot(s.axis,wind)
            let across = sqrt(max(0,1-along*along))
            let scale = shape.profile.height*shape.profile.build
            var exposed = s.broadside*scale*(s.edge+(1-s.edge)*across)
            let arm = s.part.chain == 1 || s.part.chain == 2
            if arm {
                // A trailing arm behind the shoulder sees less flow.
                let l = shape.limbs[s.part.chain-1]
                exposed *= 0.32+0.68*min(1,abs(s.p.y-l.root.y)/0.27)
            }
            area += exposed
            let pressure = 0.5*Self.airDensity*speed*speed
            robe.load(s,wind,pressure,dt)
            let deflection = (s.axis-wind*along)*(0.19*along)
            var f = (deflection-wind)*(exposed*pressure/mass)
            if arm && s.part.distal {
                let sweep = g.arm(s.part.chain==1 ? -1 : 1)-0.5*(g.left+g.right)
                f += (Self.x-wind*wind.x)*(0.27*sweep*pressure*exposed/mass)
            }
            total += f
            torque += simd_cross(r,f)
            distribute(s.part,s.p,f,&loads)
        }

        // Subtract the distributed acceleration of the moving body.
        // Gravity acts equally everywhere, so there is no pendulum term.
        let initial = torque/shape.inertia
        for s in shape.segments {
            let d = total+simd_cross(initial,s.p-shape.centre)
            distribute(s.part,s.p,-s.fraction*d,&loads)
        }
        let speed = max(1e-8,simd_length(through))
        let pressure = 0.5*Self.airDensity*speed*speed/mass
        let control = recovery.control
        let target = V(-sin(1.36*g.dive),0,cos(1.36*g.dive))
        let righting = simd_cross(target,through/speed)
        let arch = 1-0.38*g.tuck
        torque += pressure*arch*(0.14+0.86*control)*righting*V(0.105,0.18,0.09)
        let damping = (pressure/speed)*V(0.96,1.34,0.24)
        // Segment drag continues even when active countersteering fails.
        torque -= (0.18+0.82*control)*damping*m.omega
        torque += wake/mass
        let impulse = torque*dt
        // A rail can tip a fast spin from one principal axis to another.
        // Re-evaluate body-frame momentum at the midpoint of the rotation.
        let half = Self.rotation(m.omega*(0.5*dt))
        let bodyL = orientation.inverse.act(angular)
        let mid = m.omega+(half.inverse.act(bodyL+0.5*impulse)-bodyL)/shape.inertia
        angular += orientation.act(impulse)
        let force = orientation.act(total)
        orientation = simd_normalize(orientation*Self.rotation(mid*dt))
        // Hair follows the overall flow. Mean fabric drag is already
        // included in the segment areas above.
        let deflection = -through/speed-trail
        trailRate = (trailRate+dt*168*deflection)/(1+dt*19+dt*dt*168)
        trail += dt*trailRate
        for i in joints.indices {
            let goal = Self.target(i,g)
            var tone = control
            if i==1 || i==2 {
                let effort = 0.12+0.22*g.arm(i==1 ? -1 : 1)+0.65*g.brace[i-1]
                let target = effort*control/(1+joints[i].slack)
                tension[i-1] += (target-tension[i-1])*(1-exp(-12*dt))
                tone *= 1+0.25*g.brace[i-1]
            }
            joints[i].advance(target:goal,load:loads[i],tone:tone,dt:dt)
        }
        shape = Skeleton(joints,shape.profile)
        recovery.advance(dt,spin:simd_length(m.omega),response:1.05+0.18*sin(shape.profile.phase))
        return force
    }
}

extension FallingFigure {
    static func checkArticulation() {
        typealias Gesture = LibraryFall.Gesture
        let spread = Gesture(left:1,right:1,leftLeg:1,rightLeg:1)
        let dt = 1.0/120
        var cloth = Robe()
        let clothShape = Self(spread,heading:0).shape
        for _ in 0..<120 {
            for s in clothShape.segments { cloth.load(s,z,1200,dt) }
        }
        precondition(cloth.chest.deflection.z < -0.6)
        precondition(simd_distance(cloth.hemL.deflection,cloth.hemR.deflection)>0.01)
        let loaded = cloth.chest.deflection
        for s in clothShape.segments { cloth.load(s,-z,1200,dt) }
        precondition(cloth.chest.deflection.z>loaded.z && cloth.chest.deflection.z<0)
        for _ in 0..<120 {
            for s in clothShape.segments { cloth.load(s,z,0,dt) }
        }
        precondition(simd_length(cloth.chest.deflection)<0.001 && simd_length(cloth.hemL.deflection)<0.001)
        func release(_ g: Gesture, steps: Int, step: Double) -> (V,V) {
            var figure = Self(g,heading:0)
            var velocity = 44.704*z
            for _ in 0..<steps {
                velocity += (figure.fly(g,through:velocity,mass:80,wake:.zero,dt:step)+9.80665*z)*step
            }
            return (velocity,figure.orientation.act(x))
        }
        let wide = release(spread,steps:600,step:dt)
        let fold = release(Gesture(left:0.2,right:0.2,leftLeg:0.2,rightLeg:0.2),steps:600,step:dt)
        let dive = Gesture(left:0,right:0,leftLeg:1,rightLeg:1,dive:1)
        let fast = release(dive,steps:600,step:dt), fine = release(dive,steps:1200,step:dt/2)
        precondition(wide.0.z<fold.0.z && fold.0.z<fast.0.z && fast.1.z < -0.85)
        precondition(simd_distance(fast.0,fine.0)<0.3 && simd_distance(fast.1,fine.1)<0.03)
        let left = release(Gesture(left:1,right:0.2,leftLeg:0.8,rightLeg:0.8),steps:180,step:dt)
        let right = release(Gesture(left:0.2,right:1,leftLeg:0.8,rightLeg:0.8),steps:180,step:dt)
        precondition(abs(left.1.y)>0.1 && abs(left.1.y+right.1.y)<1e-6)

        var person = Self(spread,heading:0)
        let shape = person.shape
        precondition(abs(shape.segments.reduce(0) { $0+$1.fraction }-1)<1e-12)
        let hand = Part(chain:1,distal:true), point = shape.limbs[0].tip-shape.centre
        let wrist = person.response(-z,at:point,part:hand)
        let torso = person.response(-z,at:shape.shoulder-shape.centre,part:.chest)
        precondition(wrist.mobility>torso.mobility)
        // Unit impulse probe. The velocity at the struck hand must include
        // both rigid spin and the elbow/shoulder response.
        let impulse = 0.20/wrist.mobility
        person.apply(wrist,impulse,closing:0.2)
        let speed = impulse+simd_dot(-z,person.speed(at:point,part:hand))
        precondition(abs(speed-0.20)<1e-6)
        precondition(simd_length(person.joints[1].rate)>simd_length(person.joints[2].rate))
        person.apply(wrist,32/wrist.mobility,closing:32)
        precondition(person.loss>0.7)
        var folded = 0.0
        for tick in 0..<1800 {
            _ = person.fly(spread,through:44*z,mass:80,wake:.zero,dt:dt)
            if tick==120 { precondition(person.loss>0.5) }
            let l = person.shape.limbs[0]
            let length = simd_distance(l.root,l.hinge)+simd_distance(l.hinge,l.end)
            precondition(abs(length-0.578*shape.profile.height)<1e-9)
            precondition(abs(person.orientation.length-1)<1e-9)
            for j in person.joints {
                precondition(j.q == simd_clamp(j.q,j.low,j.high))
            }
            folded = max(folded,simd_distance(l.tip,shape.limbs[0].tip))
        }
        precondition(folded>0.12 && person.loss==0)
        print(String(format:"Articulation passed. At 5 s from 44.704 m/s, spread %.2f, tucked %.2f, diving %.2f m/s. Mirrored turns, impulse mobility, joint stops, length and recovery checked.",wide.0.z,fold.0.z,fast.0.z))
    }
}
