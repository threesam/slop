import Foundation
import simd

// All of the motion is sampled in the takeoff frame. The ledge stays
// still as the route's local axes turn through a right angle beneath it.
struct AscentCornerMotion {
    typealias V = AscentVector
    let line: AscentCorner
    let origin: AscentPose
    let step: Float
    let hips, chest: V
    let facing: AscentPose
    let bank: Float

    static func mix(_ t: Float, _ a: Float, _ b: Float) -> Float {
        AscentCorner.ease((t-a)/(b-a))
    }

    init(_ line: AscentCorner, _ road: AscentWindow, _ step: Float) {
        self.line = line
        self.step = step
        let frame = road.frame
        let launch = road.current.path[line.start]
        let origin = AscentPose(p:frame.local(launch.p-frame.p),
                                forward:frame.local(launch.forward),up:frame.local(launch.up))
        self.origin = origin
        func at(_ v: V) -> V { origin.world(line.orient(v)) }
        func ease(_ a: Float, _ b: Float) -> Float { Self.mix(step,a,b) }
        let enter = AscentCorner.catchStep, leave = AscentCorner.releaseStep
        let wall = ease(-0.28,2.16)*(1-ease(4.8,6.83))
        let carry = ease(6.8,9.4)*(1-ease(11.5,14.1))
        let phase = min(1,max(0,(step-enter)/(leave-enter)))
        let a = phase*Float.pi/2
        let sweep = sin(phase*Float.pi)
        let radius: Float = 0.605-0.105*sweep-0.041*phase
        let hip: V
        let push = V(-0.66,1.35,3.775)
        if step <= 5 {
            // Three successive plants lift the hips into the kick.
            let press = 0.031*cos((step-2.0)*4.19)*wall*(1-ease(4.55,5))
            hip = V(-0.66*wall+press,0.77+0.116*step-press,0.755*step)
        } else if step < enter {
            let f = (step-5)/(enter-5)
            let catchPoint = line.lip+V(-radius,-0.79,0)
            let arc = V(0.25*f,1.93,0.71*f)*f*(1-f)
            hip = push+(catchPoint-push)*f+arc
        } else if step <= leave {
            // Pass around the outside of the masonry. Pull closer as the
            // second hand takes the weight, then extend into the release.
            hip = line.lip+V(-radius*cos(a),-0.79-0.060*sweep,radius*sin(a))
        } else {
            let f = (step-leave)/(Float(2*AscentCorner.span)-leave)
            let kick = line.lip+V(0,-0.79,radius)
            let arc = V(-1.22*(1-f),1.61,0.34*f)*f*(1-f)
            hip = kick+(line.exit+V(0,0.77,0)-kick)*f+arc
        }
        hips = origin.p+at(hip)
        let look = 1.18*ease(4.25,8.05)+1.19*ease(8.05,11.06)-0.80*ease(11.55,15.7)
        let inward = V(0.144*cos(a),0.47,-0.144*sin(a))
        let running = V(-0.115*wall,0.46,0)+AscentSection.heading(look)*0.22
        chest = at(running+(inward-running)*carry)
        facing = AscentPose(p:origin.p+at(line.lip),forward:at(AscentSection.heading(look)),up:origin.up)
        bank = line.side*(-0.34*wall + 0.24*carry - 0.11*ease(12,14)*(1-ease(14,16)))
    }

    func point(_ position: V) -> V { origin.p+origin.world(line.orient(position)) }

    func lock(_ side: Float) -> Float {
        let lead = side == line.side
        let start: Float = lead ? 8.14:10.26
        let end: Float = lead ? 10.48:12.49
        return Self.mix(step,start-1.32,start)*(1-Self.mix(step,end,end+0.62))
    }

    func wrist(_ side: Float) -> V {
        let offset = side == line.side ? V(-0.066,0.041,-0.098) : V(0.098,0.041,0.066)
        return point(line.lip+offset)
    }

    func gripDirection(_ side: Float) -> V {
        side == line.side ? origin.right*line.side : -origin.forward
    }

    func skim(_ side: Float) -> Float {
        guard side != line.side else { return 0 }
        return Self.mix(step,0.87,1.93)*(1-Self.mix(step,4.08,4.89))
    }

    func tuckElbow(_ side: Float) -> Float {
        guard side != line.side else { return 0 }
        return Self.mix(step,0.4,1.4)*(1-Self.mix(step,5.35,7.13))
    }

    // A free arm counterbalances the legs before it reaches for a lip.
    func arm(_ side: Float) -> V {
        let front = side == line.side
        let pump = cos((step-2)*Float.pi/1.5)*(front ? 1:-1)
        let drive = V(side*0.15,-0.24+0.13*pump,0.10+0.40*pump)
        let reach = V(side*0.20,front ? 0.06:-0.10,0.52)
        let swing = V(side*0.32,-0.27,front ? -0.28:0.24)
        let offset = drive+(reach-drive)*Self.mix(step,4.65,7.0)
        let follow = Self.mix(step,front ? 10.42:12.45,front ? 11.96:14.30)
        let free = facing.world(offset+(swing-offset)*follow)
        let contact = skim(side)
        if contact == 0 { return free }
        let p = origin.local(hips-origin.p)
        let brush = point(V(AscentCorner.wall+0.039,p.y+0.424,p.z+0.604))
        let shoulder = hips+chest+facing.right*(side*0.19)
        return free+(brush-shoulder-free)*contact
    }

    func plant(_ side: Float) -> (point: V, weight: Float) {
        let outside = side != line.side
        let tick: Float = outside ? (step < 3.5 ? 2:5) : 3.5
        let distance = abs(step-tick)
        // On the final push the boot must leave before the hips travel
        // across the channel. Keeping the heel planted stretches the leg.
        let weight = 1-(step>5 ? Self.mix(distance,0.11,0.64):Self.mix(distance,0.25,0.87))
        return (point(AscentCorner.wallPlant(tick)),weight)
    }

    func leg(_ side: Float) -> V {
        let lead = side == line.side
        let drive = sin((step-2)*Float.pi/1.5)*(lead ? 1:-1)
        let load = Self.mix(step,4.8,7.5)
        let kick = Self.mix(step,9.0,12.6)
        let start = V(side*0.135,-0.53+0.13*drive,0.36*drive)
        let tuck = V(side*0.19,lead ? -0.43:-0.58,lead ? -0.16:-0.37)
        let free = hips+facing.world(start+(tuck-start)*load)
        // Trail the trunk into the turn, then scissor the boots ahead.
        let sweep = V(lead ? 0.26:0.04,lead ? -0.38:-0.57,lead ? 0.06:0.27)
        let swung = hips+origin.world(line.orient(sweep))
        let airborne = free+(swung-free)*kick
        let shoe = plant(side)
        return airborne+(shoe.point-airborne)*shoe.weight
    }

    func sight() -> AscentMotion.Gaze {
        let t = step
        func ease(_ a: Float, _ b: Float) -> Float { Self.mix(t,a,b) }
        let yaw = -0.21*ease(0,2.25)+1.34*ease(3.3,8.65)+0.94*ease(8.48,11.69)-0.50*ease(11.69,15.15)
        let pitch = 0.06-0.23*ease(0,2.8)+0.63*ease(4.4,8.9)-0.72*ease(10.53,13.75)+0.26*ease(13.75,16)
        let forward = origin.world(line.orient(AscentSection.heading(yaw)))
        let gaze = forward*cos(pitch)+origin.up*sin(pitch)
        let side = simd_cross(origin.up,forward)
        let offset: Float = 0.11-0.175*ease(0.3,1.92)+0.18*ease(12.5,14.6)
        let head = hips+chest+origin.up*0.182+forward*offset
        return .init(eye:head,forward:gaze,right:side*cos(bank)+simd_cross(gaze,side)*sin(bank))
    }

    func chase(_ center: V) -> V {
        // Thread the camera through the same opening, then circle on
        // the outside so the near wall cannot hide the handoff.
        let turn = Self.mix(step,7.6,12.4)
        let slip = Self.mix(step,4.7,8.75)
        let trail = V(0.18,1.37,-3.52)
        let offset = V(-0.98,1.62,-1.10)
        let slide = trail+(offset-trail)*slip
        let orbit = V(-3.35,1.27,1.46)
        return center+origin.world(line.orient(slide+(orbit-slide)*turn))
    }
}
