import Foundation
import simd

private func fade(_ x: Float) -> Float {
    let u = min(1,max(0,x))
    return u*u*(3-2*u)
}

// The eye and the next forest are fixed endpoints. The runner leaves
// the stairs completely in between. Distances in the sky are compressed
// for the short loop, while flight, flaring and the chase use one clock.
struct AscentDive {
    typealias V = AscentVector
    let launch, landing: Int
    let elapsed, remaining, altitude, speed, phase: Float
    let departure, arrival: V

    // Integrate backwards from the clearing so the planet and the actual
    // ground agree for every seeded duration, including the launch frame.
    static func flight(elapsed t: Float, remaining r: Float) -> (height: Float, speed: Float, lift: Float) {
        let cruise: Float = 52, kick: Float = 3, landingSpeed: Float = 4
        let launchTime: Float = 13, flareTime: Float = 5
        let accel = (cruise+kick)/launchTime
        let brake = (cruise-landingSpeed)/flareTime
        let boost = max(0,launchTime-t), flare = max(0,flareTime-r)
        let height = cruise*r - brake*flareTime*flareTime/2 + brake*flare*flare/2 - accel*boost*boost/2
        return (max(0,height),cruise-accel*boost-brake*flare,kick*t-accel*t*t/2)
    }

    init?(_ section: AscentSection, _ seed: AscentSeed, _ time: Double) {
        guard section.zone == .descent, section.id >= 0 else { return nil }
        landing = section.id-AscentSection.slot(section.id)+AscentSection.lap
        launch = landing-2
        let start = AscentMotion.seconds(at:seed.start(launch),seed:seed)
        let end = AscentMotion.seconds(at:seed.start(landing),seed:seed)
        let t = max(0,Float(time-start)), r = max(0,Float(end-time))
        elapsed = t
        remaining = r
        phase = seed.draw(landing,341)*2*Float.pi

        // Velocity is continuous at both joins. Launch upwards, accelerate
        // to a terminal dive, then trade vertical speed for a forward glide.
        let flight = Self.flight(elapsed:t,remaining:r)
        altitude = flight.height
        speed = flight.speed
        departure = V(0,-flight.lift,-t*(3.72+0.88*t))
        arrival = V(0,-altitude,r*(3.72+min(r,4)*1.78))
    }

    var spread: Float { fade(elapsed/1.18)*fade(remaining/1.78) }
    // Push straight out, tip head first and only then spread to brake.
    // The silhouette, gloves and camera share the same entry and flare.
    var entry: Float { 1-fade((elapsed-5.6)/6.3) }
    var tip: Float { fade((elapsed-0.20)/2.72) }
    var bodyPitch: Float { spread*(1.12+1.51*tip*entry) }
    var heat: Float { fade((elapsed-8)/6)*fade((remaining-12)/7) }
    var bank: Float {
        let turn = sin(phase)*0.31*tip*entry
        return (turn+0.17*sin(elapsed*0.68+phase)+heat*0.047*sin(elapsed*3.1))*spread
    }

    func gaze(_ base: AscentMotion.Gaze) -> AscentMotion.Gaze {
        // Follow the horizon down over the lip, sight a point on the
        // planet and keep it in front of us through the whole dive.
        let yaw = spread*0.21*sin(elapsed*0.53+phase)
        let pitch = -0.24-tip*(0.99+0.14*entry)
        let angle = pitch+0.058*sin(elapsed*0.83)*spread
        let horizontal = AscentSection.heading(yaw)
        let forward = horizontal*cos(angle)+V(0,sin(angle),0)
        let right = V(cos(yaw),0,-sin(yaw))
        let tilt = right*cos(bank)+simd_cross(forward,right)*sin(bank)
        let weight = fade(elapsed/0.84)*fade(remaining/2.1)
        let axis = simd_normalize(base.forward+(forward-base.forward)*weight)
        let side = base.right+(tilt-base.right)*weight
        let vibration = heat*0.026*sin(elapsed*18.6)
        let head = V(0.045*sin(elapsed*1.75+phase),1.37+vibration,0.45)
        return .init(eye:base.eye+(head-base.eye)*weight,forward:axis,
                     right:simd_normalize(side-axis*simd_dot(side,axis)))
    }
}

extension AscentMotion {
    // Fade out the weather as the last rooftops fall away. Use the same
    // fade for rain, reflections, the sky and atmospheric perspective.
    var space: Float {
        if let dive { return fade((dive.altitude-22)/690) }
        let s = road.current
        switch s.zone {
        case .rooftops, .orbit:
            // The last rain must clear before the first long orbital bound.
            let edge = s.street.orbit
            let span = 2*edge.width
            return fade((Float(step-Double(edge.step))+span)/(span+4))
        case .eye: return 1
        default: return 0
        }
    }

    var orbitalAltitude: Float {
        if let dive { return dive.altitude }
        guard road.current.zone == .orbit || road.current.zone == .eye || space > 0 else { return 0 }
        let next = road.current.id-AscentSection.slot(road.current.id)+AscentSection.lap
        let duration = Float(Self.seconds(at:seed.start(next),seed:seed)-Self.seconds(at:seed.start(next-2),seed:seed))
        let launchHeight = AscentDive.flight(elapsed:0,remaining:duration).height
        let climb = Float(step-Double(seed.start(next-4)))
        return launchHeight*(0.11+0.89*fade((climb+41)/170))
    }
}
