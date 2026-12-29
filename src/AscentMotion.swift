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

    init(_ seconds: Double, _ route: AscentRoute) {
        time = seconds
        // Speed up the runner without speeding up the storm or the machinery.
        let t = seconds*Self.pace
        seed = route.seed
        phase = Double(seed.draw(0,89))*17
        // A burst borrows time from a longer recovery. The clock and its
        // derivative agree at the boundaries, so seeking is still O(1).
        let block = Int(floor(t/17))
        let u = (t-Double(block)*17)/17
        let onset = 0.1+Double(seed.draw(block,85))*0.46
        let effort = Double(seed.draw(block,86))
        let v = max(0,min(1,(u-onset)/0.31))
        let burst = v*v*(3-2*v) - u*u*(3-2*u)
        sprint = Float(4*v*(1-v)*effort)
        step = t*4.1 + 0.28*sin(0.94*t) + 0.6*sin(0.21*t+phase) + 7.0*effort*burst
        base = Int(floor(step))
        road = route.window(step)
    }

    var relative: Float { Float(step-Double(road.current.start+road.current.hurdle)) }

    private func blend(_ x: Float) -> Float {
        let t = min(1,max(0,x))
        return t*t*(3-2*t)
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

    var pursuit: Float {
        let s = road.current
        guard s.encounter && (s.kind == .shaft || s.kind == .switchback || s.kind == .fold) else { return 0 }
        return blend((relative+18)/9)*blend((16-relative)/8)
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

    func random(_ index: Int, _ channel: Int) -> Float { seed.draw(index,channel) }

    // Character animation uses gravity-relative coordinates. Scenery stays
    // in the city frame, even when the runner crosses the ceiling.
    func point(_ s: Double) -> Vector { road.frame.local(road.sample(s).p) }

    func gap(_ index: Int) -> Bool {
        let id = seed.address(index)
        let local = index-seed.start(id)
        let missing = 5+Int(random(id,81)*7)
        return local == missing && random(id,82) < 0.76 && !seed.shutdown(id).contains(id)
    }

    func planted(_ k: Int, _ side: Int) -> Vector {
        let tread = road.contact(k)
        let offset = Vector(side == 0 ? -0.115 : 0.115,0.092,-0.002)
        return road.frame.local(tread.p + tread.world(offset))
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
        let a = planted(k,side), b = planted(k+2,side)
        var p = a + (b-a)*ease
        p.x += (side == 0 ? -1 : 1) * (swing*0.042)
        let high = max(0,b.y-a.y-0.54)
        p.y += swing*(0.40 + 0.12*cos(s*Float.pi) + 0.66*high) + 0.30*skip
        p.z += -swing*0.13 + skip*0.25
        // Keep the sole parallel to the planted tread as gravity turns.
        let normal = road.frame.local(road.contact(k).up)
        let landing = road.frame.local(road.contact(k+2).up)
        let tilt = normal + (landing-normal)*ease
        let pitch = atan2(tilt.z,tilt.y) + swing*(0.32 + 0.27*cos(s*Float.pi))
        let slide = action(.slide)
        let skate = Vector(side == 0 ? -0.14:0.14,0.105,side == 0 ? 0.64:0.48)
        return (p+(skate-p)*slide,pitch+(0.03-pitch)*slide)
    }

    var beat: Float { Float((step.truncatingRemainder(dividingBy: 2)-0.12)*Double.pi) }
    var pelvis: Vector {
        let dip = 0.225*action(.duck) + 0.55*action(.slide) + 0.12*action(.ledge)
        return Vector(-cos(beat)*0.042,0.768-0.034*cos(beat*2)+lift+climb-dip,0)
    }
    var hip: Vector { Vector(0.103,0,0.048*sin(beat)) }

    struct Gaze {
        let eye, forward, right: Vector
    }

    var gaze: Gaze {
        // Look a little over a second ahead on the continuous route. Aiming
        // at individual treads would make the horizon jump on every step.
        let ahead = point(step+4.5)
        let heading = simd_normalize(Vector(ahead.x,0,ahead.z))
        let vertical = Vector(0,1,0)
        let across = simd_cross(vertical,heading)
        let stride = beat
        let jump = lift/0.215
        let slide = action(.slide), duck = action(.duck)
        let dipHeight = 0.48*duck + 0.84*slide + 0.30*action(.ledge) + 0.14*reach
        let height = 1.46 - 0.016*cos(2*stride) + 0.13*jump + climb - dipHeight
        let eye = heading*(0.42+0.07*jump-0.21*slide-0.23*reach) - across*(0.022*cos(stride))
            + vertical*height

        // Check the landing on approach, then lift the gaze for takeoff.
        var dip: Float = 0
        for i in (base+1)...(base+8) where gap(i) {
            let f = sin(Float.pi*Float(Double(i)-step)/8)
            dip = 0.057*f*f
        }
        let grade = atan2(ahead.y,simd_length(Vector(ahead.x,0,ahead.z)))
        let pitch = min(0.45,max(-0.46,grade-0.13)) + 0.012*Float(sin(0.81*time)) - dip + 0.17*slide - reach*0.49
        let forward = heading*cos(pitch) + vertical*sin(pitch)
        let roll = 0.008*cos(stride) + 0.013*heading.x + slide*0.085 - duck*0.048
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
        if s.quiet {
            let enter = s.id == shutdown.lowerBound ? ease(local/5) : 1
            let leave = s.id == shutdown.upperBound-1 ? ease((Float(s.count)-local)/5) : 1
            covered = enter*leave
        } else if s.kind == .factory {
            covered = envelope(Float(s.entry)-1,Float(s.exit)+1,4)
        } else {
            covered = 0
        }
        rain = (1-covered)*(0.14+0.86*change(105))
        let strike = 19 + 41*motion.random(s.id,106)
        let dt = local-strike
        let charge = motion.random(s.id,107)
        // A single diffuse discharge, followed by a longer loss of power.
        flash = charge < 0.41 && !s.quiet ? exp(-dt*dt*1.28) : 0
        outage = charge < 0.26 && !s.quiet ? envelope(strike+0.65,strike+16,2.2) : 0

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
