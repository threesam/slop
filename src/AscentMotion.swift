import Foundation
import simd

// The route and the runner are both functions of elapsed time. A seek does
// not need to build the preceding treads or simulate all the missed strides.
struct AscentMotion {
    typealias Vector = SIMD3<Float>
    static let pace = 1.2
    static let cadence = Float(4.1*pace)
    let time, step, phase: Double
    let base: Int
    let sprint: Float
    let seed: AscentSeed
    let road: AscentWindow
    let crossing: AscentSection.Crossing?
    let distance: Float
    let roll: Roll?
    let transfer: AscentTransfer?
    let link: AscentLink?
    let traverse: AscentTraverse?
    let run: AscentRun?

    let dive: AscentDive?

    private static func clock(_ seconds: Double, _ seed: AscentSeed, _ phase: Double) -> (Double,Float) {
        let t = seconds*pace
        // A burst borrows time from a longer recovery. The clock and its
        // derivative agree at the boundaries, so seeking is still O(1).
        let block = Int(floor(t/17))
        let u = (t-Double(block)*17)/17
        let onset = 0.1+Double(seed.draw(block,85))*0.46
        let effort = Double(seed.draw(block,86))
        let v = max(0,min(1,(u-onset)/0.31))
        let burst = v*v*(3-2*v) - u*u*(3-2*u)
        // The first frame always belongs to the forest, even when the
        // sine term would have started just behind the first tread.
        let start = max(0,1-seconds/3)
        let sway = sin(0.21*t+phase)-min(0,sin(phase))*start*start
        let step = t*4.1 + 0.28*sin(0.94*t) + 0.6*sway + 7.0*effort*burst
        return (step,Float(4*v*(1-v)*effort))
    }

    // Invert only the two endpoints of the jump. A burst in the running
    // clock must never accelerate a body already in freefall.
    static func seconds(at index: Int, seed: AscentSeed) -> Double {
        let phase = Double(seed.draw(0,89))*17
        let center = Double(index)/(4.1*pace)
        var lo = center-2, hi = center+2
        for _ in 0..<25 {
            let mid = (lo+hi)*0.5
            if clock(mid,seed,phase).0 < Double(index) { lo = mid } else { hi = mid }
        }
        return (lo+hi)*0.5
    }

    init(_ seconds: Double, _ route: AscentRoute) {
        time = seconds
        seed = route.seed
        phase = Double(seed.draw(0,89))*17
        (step,sprint) = Self.clock(seconds,seed,phase)
        base = Int(floor(step))
        road = route.window(step)
        run = AscentRun(seconds,step,road,seed)
        let section = road.current
        dive = AscentDive(section,seed,seconds)
        let local = step-Double(section.start)
        traverse = AscentTraverse(road,local)
        crossing = section.crossings.first { abs(local-Double($0.center)) < Double($0.span+3) }
        distance = Float(local-Double(crossing?.center ?? 0))
        transfer = AscentTransfer(crossing,road,distance,seed)
        link = AscentLink(section,local)
        // Recovery outlasts the jump. Derive both phases from the same
        // touchdown so a cold seek can land halfway through a roll.
        if let landing = section.rollLanding {
            roll = Roll(Float(local-Double(landing)),section.drop?.side ?? section.sign)
        } else {
            roll = nil
        }
    }

    var relative: Float { Float(step-Double(road.current.start+road.current.hurdle)) }

    var cutAge: Float {
        guard let cut = road.current.cut else { return .infinity }
        return Float(step-Double(road.current.start+cut.plant))
    }
    var push: Float { blend((cutAge+1.85)/1.85)*blend((2.4-cutAge)/2.4) }
    var steer: Float { push*(road.current.cut?.side ?? 0) }

    // Geometry belongs to its parcel. Light and weather ease across each
    // boundary while both neighbourhoods are visible.
    func weight(_ zone: AscentSection.Zone) -> Float {
        let section = road.current
        let inside = section.zone == zone ? Float(1) : 0
        let since = Float(step-Double(section.start))
        let until = Float(Double(section.end)-step)
        let start = AscentStreet.Edge.halfWidth(seed,section.id)
        let end = AscentStreet.Edge.halfWidth(seed,section.id+1)
        if since < start {
            let previous: Float = AscentSection.zone(section.id-1) == zone ? 1 : 0
            return previous + (inside-previous)*blend(0.5+since/(2*start))
        }
        if until < end {
            let next: Float = AscentSection.zone(section.id+1) == zone ? 1 : 0
            return next + (inside-next)*blend(0.5+until/(2*end))
        }
        return inside
    }

    private static func ease(_ x: Float) -> Float {
        let t = min(1,max(0,x))
        return t*t*(3-2*t)
    }

    private func blend(_ x: Float) -> Float { Self.ease(x) }

    struct Roll {
        static let duration = Float(AscentSection.runout)-0.2
        let side, age, tuck, support: Float
        let body, eyes: simd_quatf

        init?(_ age: Float, _ side: Float) {
            let end = Self.duration
            guard age > 0 && age < end else { return nil }
            self.age = age
            self.side = side
            tuck = ease((age-0.2)/1.32)*ease((end-age)/1.45)
            support = ease((age-0.12)/1.04)*ease((2.02-age)/0.62)
            // Roll from the loaded shoulder across the back to the opposite
            // hip. Ease into a steady turn, then brake before the next plant.
            let axis = simd_normalize(Vector(1,0,-0.34*side))
            func turn(_ fraction: Float) -> simd_quatf {
                let u = min(1,max(0,fraction))
                let ramp: Float = 0.20
                let speed = 1/(1-ramp)
                let t = min(u,1-u)
                let arc = t < ramp ? t*t/(2*ramp) : t-ramp*0.5
                let phase = u < 0.5 ? arc*speed : 1-arc*speed
                return simd_quatf(angle:phase*2*Float.pi,axis:axis)
            }
            body = turn((age-0.72)/(end-1.58))
            eyes = turn(age/end)
        }

        let pivot = Vector(0,0.50,0.04)
        var shift: Vector { Vector(side*0.17*tuck,0,0) }

        func position(_ p: Vector) -> Vector {
            pivot + shift + body.act(p-pivot)
        }

        func camera(_ gaze: Gaze) -> Gaze {
            // Keep the lens close to the axis through the fastest part of
            // the tuck. Transport both axes through vertical and inversion.
            let close = ease(age/1.94)*ease((Self.duration-age)/2.02)
            let head = pivot + shift + eyes.act(Vector(-side*0.066,0.078,0.082))
            return Gaze(eye:gaze.eye+(head-gaze.eye)*close,
                        forward:eyes.act(gaze.forward),right:eyes.act(gaze.right))
        }
    }

    // The hand lands on the second panel ahead of the boots. Hold it in
    // the deck frame as the torso passes over it.
    var rollPalm: Vector {
        guard let roll, let landing = road.current.rollLanding else { return .zero }
        let pad = road.contact(road.current.start+landing+2)
        return road.frame.local(pad.p + pad.world(Vector(roll.side*0.36,0.072,-0.15)))
    }

    func skippedStride(_ index: Int) -> Bool {
        guard let landing = road.current.rollLanding else { return false }
        return (1..<AscentSection.runout).contains(index-road.current.start-landing)
    }

    func action(_ obstacle: AscentSection.Obstacle) -> Float {
        guard road.current.obstacle == obstacle else { return 0 }
        return blend((relative+4)/2.6)*blend((3.8-relative)/2.6)
    }

    // The eyes follow a longer arc than the abrupt 66 cm change of footing.
    var climb: Float {
        guard road.current.obstacle == .ledge else { return 0 }
        return 0.44*(blend((relative+2.4)/3.9)-min(1,max(0,relative+1)))
    }

    func grip(_ side: Float) -> Vector {
        let ledge = road.contact(road.current.start+road.current.hurdle)
        return road.frame.local(ledge.p + ledge.world(Vector(side*0.33,0.053,-0.20)))
    }

    var reach: Float {
        guard road.current.obstacle == .ledge else { return 0 }
        return blend((relative+2.52)/1.28)*blend((-relative+0.27)/1.23)
    }

    // Both cameras share this jump arc. Push off after the last foot plant,
    // then compress on the landing before resuming a normal stride.
    var side: Float { crossing?.side ?? 0 }
    var air: Float {
        guard let crossing else { return 0 }
        if crossing.hanging { return transfer?.weight ?? 0 }
        let u = distance/(Float(crossing.span)-0.20)
        return max(0,1-u*u)
    }
    var wall: Float { crossing?.move == .wall ? air : 0 }
    var vault: Float { crossing?.move == .vault ? air : 0 }
    var lift: Float {
        if transfer != nil { return 0 }
        return (0.55+(crossing?.extraLift ?? 0))*air + 0.08*vault - 0.12*wall
    }
    var load: Float {
        if road.current.zone == .eye {
            let left = Float(Double(road.current.end)-step)
            if left < 4 { return blend((4-left)/2.5)*blend(left/1.5) }
        }
        guard let crossing else { return 0 }
        let t = distance+Float(crossing.span)
        return blend((t+2.2)/1.6)*blend((0.25-t)/0.85)
    }
    var impact: Float {
        if road.current.reentry && base < road.current.start+3 {
            return blend(Float(step-Double(road.current.start))/0.55)*blend((2.5-Float(step-Double(road.current.start)))/1.95)
        }
        guard let crossing else { return 0 }
        let t = distance-Float(crossing.span)
        return blend((t+0.31)/0.81)*blend((2.38-t)/1.88)
    }
    var lateral: Float { side*(0.75*wall-0.22*vault) }

    // The planted palm is fixed to the rail even as the runner passes it.
    var plant: Float {
        guard crossing?.move == .vault else { return 0 }
        return blend((distance+3.10)/2.17)*blend((0.94-distance)/1.43)
    }

    func crossingPoint(_ offset: Vector) -> Vector {
        guard let crossing else { return .zero }
        let pose = road.contact(road.current.start+crossing.center)
        return road.frame.local(pose.p + pose.world(offset))
    }

    var palm: Vector {
        crossingPoint(Vector(0.20*side,AscentSection.Crossing.railHeight+0.056,-0.04))
    }

    func random(_ index: Int, _ channel: Int) -> Float { seed.draw(index,channel) }

    // Character animation uses gravity-relative coordinates. Scenery stays
    // in the city frame, even when the runner crosses the ceiling.
    func point(_ s: Double) -> Vector { road.frame.local(road.sample(s).p) }

    func gap(_ index: Int) -> Bool {
        let s = road.current
        // No crossing approaches a parcel seam.
        return s.gap(index-s.start)
    }

    func planted(_ k: Int, _ side: Int) -> Vector {
        let tread = road.contact(k)
        if let turn = road.current.cut, k == road.current.start+turn.plant {
            return road.frame.local(tread.p+tread.world(turn.shoe))
        }
        let offset = Vector(side == 0 ? -0.115 : 0.115,0.092,-0.002)
        return road.frame.local(tread.p + tread.world(offset))
    }

    // Each foot stays at a single world-space contact through push-off.
    // A missing tread turns that contact into a tucked leg during flight.
    private func ankle(_ side: Int) -> (Vector,Float) {
        let (k,next) = contacts(side)
        let phase = Float(step - Double(k))
        let release: Float = gap(k+1) ? 0.28 : 0.34
        let s = min(1,max(0,(phase-release)/(Float(next-k)-0.21-release)))
        let ease = s*s*(3-2*s)
        let swing = sin(s*Float.pi)
        let skip = (gap(k) ? 1-ease : 0) + (gap(next) ? ease : 0)
        let a = planted(k,side), b = planted(next,side)
        var p = a + (b-a)*ease
        p.x += (side == 0 ? -1 : 1) * (swing*0.018)
        let high = max(0,b.y-a.y-0.54)
        let bound = Float(next-k-2)*0.5
        p.y += swing*(0.416+0.08*bound+0.14*cos(s*Float.pi)+0.42*high)+0.30*skip
        p.z += -swing*(0.16-0.097*bound)+skip*0.25
        // Keep the sole parallel to the planted tread as gravity turns.
        let normal = road.frame.local(road.contact(k).up)
        let landing = road.frame.local(road.contact(next).up)
        let tilt = normal + (landing-normal)*ease
        var pitch = atan2(tilt.z,tilt.y) + swing*(0.52 + 0.53*cos(s*Float.pi))
        if let transfer {
            let sign: Float = side == 0 ? -1 : 1
            p += (transfer.leg(sign)-p)*transfer.weight
            pitch += ((transfer.swing ? 0.81:0.26)-pitch)*transfer.weight
        } else if let crossing, air > 0 {
            let sign: Float = side == 0 ? -1 : 1
            let lead = sign*crossing.side
            let fold = blend((Float(crossing.span)-0.19-abs(distance))/0.79)
            // Scissor the legs over the gap. Sweep both soles to the free
            // side of the rail. On the wall the outside boot takes the load.
            let sweep = -crossing.side*0.29*vault
            let tuck = Vector(sign*0.12+sweep,-0.47+0.27*vault,0.22*lead+0.12*vault)
            var foot = pelvis+tuck
            if crossing.move == .leap && !crossing.lowGravity {
                foot = leapFoot(crossing,side)
            }
            if crossing.move == .wall && lead > 0 {
                let brace = blend((0.98-abs(distance))/0.68)
                let shoe = Vector(crossing.side*(AscentSection.Crossing.wallX-0.064),0.63+crossing.extraLift,0)
                foot += (crossingPoint(shoe)-foot)*brace
            }
            p += (foot-p)*fold
        }
        if let roll {
            let sign: Float = side == 0 ? -1 : 1
            let foot = Vector(0.16*sign,0.21+0.04*roll.side*sign,-0.24)
            p += (foot-p)*roll.tuck
            pitch += (0.18-pitch)*roll.tuck
        }
        let slide = action(.slide)
        if let traverse {
            let (foot,angle) = traverse.foot(side == 0 ? -1:1)
            return (p+(foot-p)*traverse.weight,pitch+(angle-pitch)*traverse.weight)
        }
        let skate = Vector(side == 0 ? -0.14:0.14,0.105,side == 0 ? 0.64:0.48)
        return (p+(skate-p)*slide,pitch+(0.03-pitch)*slide)
    }

    var beat: Float { run?.phase ?? strideBeat }
    // The angle is measured from vertical. A tall, fixed-length trunk
    // tips slightly into the ground reaction, then opens on toe-off.
    // Ducking and rotating around a hold are separate from the stride.
    var runningSpine: Vector {
        let load = max(0,(run?.acceleration.y ?? -9.81)+9.81)
        let pressure = min(1,load/40)*(run?.weight ?? 0)
        let tilt: Float = 0.082 + 0.047*pressure
        return Vector(0,0.52*cos(tilt),0.52*sin(tilt))
    }
    // Relative to the shoulder. Let the elbow lead on the backswing,
    // then close the angle as the hand comes up toward the cheek.
    func runningArm(_ sign: Float) -> (elbow: Vector, hand: Vector) {
        let mix = run?.weight ?? 0
        let swing = sign*cos(beat+0.87+sign*0.064)
        let drive = sign*(run?.drive ?? 0)
        let upper = (-0.24+0.81*swing)*(1-mix)+(-0.19+1.29*drive)*mix
        let lower = (1.62+0.78*swing)*(1-mix)+(1.37+1.39*drive)*mix
        let out = sign*(0.125+0.63*air+0.09*mix*max(0,-drive))
        let inward = -sign*(0.21+0.19*mix*drive)
        let elbow = simd_normalize(Vector(out,-cos(upper),sin(upper)))*0.326
        let forearm = simd_normalize(Vector(inward,-cos(lower),sin(lower)))*0.293
        return (elbow,elbow+forearm)
    }
    var pelvis: Vector {
        let dip = 0.225*action(.duck) + 0.55*action(.slide) + 0.12*action(.ledge)
        let weight = 0.13*load+0.19*impact
        let hips = Vector(lateral-cos(beat)*0.027,runningHeight+lift+climb-dip-weight,0)
            + Vector(0.05*steer,-0.152*push,0)
        if let traverse { return hips+(traverse.hips-hips)*traverse.weight }
        if let transfer { return hips+(transfer.hips-hips)*transfer.weight }
        if let run { return hips+(run.pelvis-hips)*run.weight }
        return hips + (Vector(0,0.46,-0.15)-hips)*(roll?.tuck ?? 0)
    }
    var hip: Vector {
        let yaw = hipYaw
        let mix = run?.weight ?? 0
        let swing = (0.048*sin(beat)*(1-mix)-0.042*(run?.drive ?? 0)*mix)*(1-(roll?.tuck ?? 0))
        let base = Vector(0.103*cos(yaw)+swing*sin(yaw),0,swing*cos(yaw)-0.103*sin(yaw))
        if let traverse { return base+(traverse.right*0.103-base)*traverse.weight }
        guard let hold = transfer, hold.corner != nil else { return base }
        return base+(hold.pivot.right*0.103-base)*hold.weight
    }

    struct Gaze {
        let eye, forward, right: Vector
    }

    var gaze: Gaze {
        let view = runningGaze
        if let traverse {
            let gate = AscentSection.slot(road.current.id) == 10
                ? blend((30-Float(Double(road.current.end)-step))/10) : 0
            return traverse.gaze(view,gate:gate)
        }
        return dive?.gaze(view) ?? transfer?.gaze(view) ?? roll?.camera(view) ?? view
    }

    var runningGaze: Gaze {
        // Look several strides ahead on the continuous route. Aiming
        // at individual treads would make the horizon jump on every step.
        var ahead = point(step+4.5)
        if let p = road.current.passage, p.shelf && !p.running {
            let local = step-Double(road.current.start)
            let look = blend(Float(local-Double(p.start)+2.6)/2.6)*blend(Float(Double(p.end)-local)/4)
            let exit = point(Double(road.current.start+p.end))
            ahead += (exit-ahead)*look
        }
        var heading = simd_normalize(Vector(ahead.x,0,ahead.z))
        var spotTurn: Float = 0
        if let turn = road.current.cut, (-7...4).contains(cutAge) {
            // Spot the exit before planting. Looking along the chord of
            // a hairpin would whip the camera across its shortest span.
            let entry = road.current.path[turn.start]
            let yaw = turn.angle*blend((cutAge+5.14)/6.35)
            let direction = road.frame.local(entry.world(AscentSection.heading(yaw)))
            let aim = blend((cutAge+6)/3.1)*blend((1.6-cutAge)/2.8)
            heading = simd_normalize(heading+(direction-heading)*aim)
            spotTurn = blend((cutAge+5.6)/3.3)*blend((0.3-cutAge)/2.6)*abs(turn.angle)*0.5
        }
        let vertical = Vector(0,1,0)
        let across = simd_cross(vertical,heading)
        let stride = beat
        let slide = action(.slide), duck = action(.duck)
        let dipHeight = 0.48*duck + 0.84*slide + 0.30*action(.ledge) + 0.14*reach
        let crouch = 0.18*load + 0.24*impact + 0.37*vault + 0.24*plant
        let height = 1.46 - 0.016*cos(2*stride) + lift + climb - dipHeight - crouch
        let lean = 0.42+0.08*air-0.21*slide-0.23*reach+0.09*load-0.32*plant-0.13*wall
        let shift = link?.lean ?? 0
        let eye = heading*(lean-0.24*spotTurn) - across*(0.022*cos(stride)-0.066*shift)
            + Vector(lateral-0.09*side*wall+0.136*steer,height-0.23*push,0)

        // Sight the landing and let the horizon bank away from the wall.
        let grade = atan2(ahead.y,simd_length(Vector(ahead.x,0,ahead.z)))
        // Anticipate the hold and follow through after releasing it. The
        // wrists snap into contact much faster than the head should turn.
        let rail = crossing?.move == .vault
            ? blend((distance+3.85)/3.02)*blend((2.45-distance)/3.00) : 0
        let ledge = road.current.obstacle == .ledge
            ? blend((relative+3.55)/2.24)*blend((1.62-relative)/2.57) : 0
        // A lower deck already pulls the sightline down along the wall.
        let brace = 0.70*rail - 0.135*vault + (crossing?.drop == true ? 0 : 0.12*wall)
        let spot = 0.22*air + brace + 0.09*load + 0.11*impact
        let pitch = min(0.45,max(-0.46,grade-0.13)) + 0.012*Float(sin(0.81*time)) - spot + 0.17*slide - ledge*0.49
        let aim = pitch + 0.039*(link?.prepare ?? 0) - 0.036*(link?.settle ?? 0) - 0.22*spotTurn
        let forward = heading*cos(aim) + vertical*sin(aim)
        let bank = side*(0.36*wall - 0.27*vault + 0.06*air - 0.07*impact)-0.26*steer
        let roll = 0.008*cos(stride) + 0.013*heading.x + slide*0.085 - duck*0.048 + bank - 0.054*shift
        let right = across*cos(roll) + simd_cross(forward,across)*sin(roll)
        return Gaze(eye: eye, forward: forward, right: right)
    }

    // Resolve the knee in a slightly outward plane between the planted
    // ankle and hip. Each leg consists of two equal 46 cm segments.
    func leg(_ side: Int) -> (root: Vector, knee: Vector, foot: Vector, pitch: Float) {
        let sign: Float = side == 0 ? -1 : 1
        let root = pelvis + hip*sign
        var foot: Vector, pitch: Float
        if let run {
            let boot = side == 0 ? run.left:run.right
            foot = boot.point
            pitch = boot.pitch
            let follow = run.footWeight(side,step,road.current)
            if follow < 1 {
                let (other,angle) = ankle(side)
                foot += (other-foot)*(1-follow)
                pitch += (angle-pitch)*(1-follow)
            }
            if run.support.flatMap({ road.current.runnerFoot($0) }) != side {
                foot.y += AscentRun.clearance(foot,pitch,road,base)
            }
        } else {
            (foot,pitch) = ankle(side)
        }
        let length = simd_distance(root,foot)
        if length > 0.919 { foot = root+(foot-root)*(0.919/length) }
        let v = foot-root, dir = simd_normalize(v)
        let yaw = hipYaw
        var plane = Vector(0.077*sign+sin(yaw),0,cos(yaw))
        if let traverse {
            let bend = traverse.path.shelf ? Vector(traverse.side,0,0.36) : Vector(0.21*sign,1,0.26)
            plane += (bend-plane)*traverse.weight
        }
        if let hold = transfer, hold.corner != nil {
            plane += (hold.pivot.world(plane)-plane)*hold.weight
        }
        let pole = simd_normalize(plane - dir*simd_dot(plane,dir))
        let reach = max(Float(0),0.46*0.46-simd_length_squared(v)*0.25)
        let knee = root + v*0.5 + pole*sqrt(reach)
        return (root,knee,foot,pitch)
    }
}

// Conditions are evaluated on the same timeline as the machinery. The first
// few steps of a parcel blend in the new wind and rain from the last one.
struct AscentWeather {
    let wind, rain, flash, outage: Float
    let vent: SIMD4<Float>

    init(_ motion: AscentMotion) {
        let s = motion.road.current
        let local = Float(motion.step-Double(s.start))
        func ease(_ v: Float) -> Float {
            let t = max(0,min(1,v))
            return t*t*(3-2*t)
        }
        func envelope(_ start: Float, _ end: Float, _ width: Float) -> Float {
            ease((local-start)/width)*ease((end-local)/width)
        }
        func change(_ channel: Int) -> Float {
            let before = motion.random(s.id-1,channel)
            return before + (motion.random(s.id,channel)-before)*ease(local/17)
        }
        let gust = Float(sin(motion.time*0.46+motion.phase))
        wind = 0.78*(change(104)-0.5)+0.1*gust
        let shutdown = motion.seed.shutdown(s.id)
        let covered: Float
        // Let the rain die under the approach trusses and return over
        // several roof bays after the covered part of the plant.
        if s.zone == .interior {
            covered = 1
        } else if s.quiet {
            covered = s.id == shutdown.lowerBound ? ease(local/5) : 1
        } else if AscentSection.zone(s.id+1) == .interior {
            covered = ease((local-Float(s.count)+22)/22)
        } else if AscentSection.zone(s.id-1) == .interior {
            covered = 1-ease(local/24)
        } else {
            covered = 0
        }
        let wild = motion.weight(.forest)
        let vacuum = motion.space
        rain = (1-covered)*(0.14+0.86*change(105))*(1-wild*0.83)*(1-vacuum)
        let strike = 19 + 41*motion.random(s.id,106)
        let dt = local-strike
        let charge = motion.random(s.id,107)
        // A single diffuse discharge, followed by a longer loss of power.
        flash = charge < 0.41 && !s.quiet && s.kind != .orbital ? exp(-dt*dt*1.28) : 0
        outage = charge < 0.26 && !s.quiet && s.kind != .orbital ? envelope(strike+0.65,strike+16,2.2) : 0

        let tap = s.entry+7
        if !s.quiet && (s.kind == .factory || s.kind == .viaduct) {
            let nozzle = s.path[tap]
            let p = motion.road.contact(s.start+tap).p+nozzle.right*(s.sign*2.13)
            let pressure = envelope(Float(tap)-15,Float(tap)+2,5)
            vent = SIMD4(p,s.sign*pressure)
        } else {
            vent = .zero
        }
    }
}
