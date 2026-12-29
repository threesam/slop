import Foundation
import simd

// A wrist frame points along the middle finger. In the flat pose the
// thumb is inboard and the fingers curl toward the underside of the palm.
struct AscentHand {
    typealias V = AscentVector
    let wrist, along, thumb, palm: V
    let curl, fan, side: Float

    init(_ wrist: V, _ side: Float, rotation: simd_quatf, curl: Float, fan: Float) {
        self.wrist = wrist
        self.side = side
        along = rotation.act(V(0,0,1))
        thumb = rotation.act(V(-side,0,0))
        palm = rotation.act(V(0,-1,0))
        self.curl = curl
        self.fan = fan
    }

    // Build a proper rotation even while passing through vertical in a roll.
    static func frame(_ direction: V, right: V, up: V) -> simd_quatf {
        let z = simd_normalize(direction)
        let x = abs(simd_dot(z,right)) < 0.97 ? right : simd_cross(up,z)
        let y = simd_normalize(simd_cross(z,x))
        return simd_quatf(simd_float3x3(simd_cross(y,z),y,z))
    }

    struct Digit {
        let base, pip, dip, tip: V
    }

    func finger(_ i: Int) -> Digit {
        // Unequal metacarpals and a little extra flex on the ulnar side
        // keep the four knuckles on an arc even when the fist closes.
        let f = Float(i)
        let size: Float = [0.93,1,0.944,0.762][i]
        let arc: Float = [0.082,0.086,0.081,0.071][i]
        let base = wrist + along*arc + thumb*(0.030-0.020*f) + palm*(0.001*f*f)
        let ray = simd_normalize(along + thumb*((1.44-f)*(0.026+fan*0.145)))
        let flex = min(1.04,curl*(0.90+0.066*f))
        let angle = 0.022+1.13*flex
        func bone(_ a: Float, _ length: Float) -> V {
            (ray*cos(a)+palm*sin(a))*(length*size)
        }
        let pip = base + bone(angle,0.040)
        let dip = pip + bone(angle+1.48*flex,0.025)
        return Digit(base:base,pip:pip,dip:dip,tip:dip+bone(angle+2.35*flex,0.019))
    }

    var opposed: Digit {
        func offset(_ x: Float, _ y: Float, _ z: Float) -> V {
            thumb*x + along*y + palm*z
        }
        let root = wrist+offset(0.026,0.016,0.007)
        let pad = root+offset(0.021-0.009*curl,0.021,0.009+0.013*curl)
        let next = pad+offset(0.009+fan*0.016-0.019*curl,0.032,0.007)
        let end = next+offset(-0.002-0.023*curl,0.026-0.011*curl,0.005+0.003*curl)
        return Digit(base:root,pip:pad,dip:next,tip:end)
    }
}

extension Ascent.Flight {
    func glove(_ side: Float, _ elbow: V, _ wrist: V, _ right: V, _ vertical: V, _ forward: V) {
        let roll = motion.roll
        let brace = side == roll?.side ? (roll?.support ?? 0) : 0
        let leading = side == motion.side
        let plant = leading ? motion.plant : 0
        let wall = leading ? motion.wall : 0
        let deck = max(plant,motion.reach,brace)
        let glide = motion.dive?.spread ?? 0
        let point = motion.dive?.entry ?? 0
        let wristAxis = simd_normalize(wrist-elbow)
        let sway = sin(motion.beat+side*1.18)
        let axis = wristAxis + vertical*(0.075*sway) + forward*0.23 - right*(0.064*side)
        let tilt = -side*(1.18+0.13*sway-0.41*motion.air)
        var orientation = AscentHand.frame(axis,right:right,up:vertical)*simd_quatf(angle:tilt,axis:north)
        var curl = 0.76+0.058*sway-0.47*motion.air
        var fan = 0.31*motion.air
        if let link = motion.link {
            let loose = link.settle*0.3 + (side == link.next ? 0.48:0.18)*link.prepare
            curl -= loose
            fan += loose*0.63
        }
        if deck > 0 {
            let contact = (gaze == nil ? roll?.body.inverse : nil) ?? simd_quatf(angle:0,axis:east)
            orientation = simd_slerp(orientation,contact,deck)
            curl += (0.046+0.065*plant-curl)*deck
            fan += (0.58-fan)*deck
        }
        if wall > 0 {
            let flat = simd_quatf(angle:side*Float.pi/2,axis:north)*simd_quatf(angle:-0.56,axis:east)
            orientation = simd_slerp(orientation,flat,wall)
            curl += (0.05-curl)*wall
            fan += (0.85-fan)*wall
        }
        if let dive = motion.dive {
            let finger: V
            if let gaze {
                let normal = simd_cross(gaze.forward,gaze.right)
                let pitch = 0.15 + 0.10*sin(dive.elapsed*2.46+side)*Float(1-point)
                finger = gaze.forward + normal*pitch - gaze.right*(side*(0.42-0.20*point))
            } else {
                finger = wristAxis
            }
            let aim = AscentHand.frame(finger,right:gaze?.right ?? east,up:up)
            let twist = simd_quatf(angle:-side*(0.18+0.32*point),axis:north)
            orientation = simd_slerp(orientation,aim*twist,glide)
            curl += (0.075+0.047*sin(dive.elapsed*2.06+side)-curl)*glide
            fan += (0.94-0.86*point-fan)*glide
        }
        if let hold = motion.transfer {
            if let corner = hold.corner {
                let skim = corner.skim(side)
                let turn = AscentHand.frame(corner.origin.forward,right:corner.origin.right,up:up)
                let flat = turn*simd_quatf(angle:side*Float.pi/2,axis:north)
                orientation = simd_slerp(orientation,flat,skim)
                curl += (0.06-curl)*skim
                fan += (0.87-fan)*skim
            }
            let grip = hold.lock(side)
            let aim = hold.corner?.gripDirection(side) ?? hold.pivot.forward
            let frame = AscentHand.frame(aim,right:simd_cross(up,aim),up:up)
            let hook = simd_quatf(angle:hold.swing ? -0.37:0,axis:east)
            orientation = simd_slerp(orientation,frame*hook,grip)
            let close = hold.swing ? 0.83:0.085
            curl += (Float(close)-curl)*grip
            fan += (0.12-fan)*grip
        }
        if let move = motion.traverse {
            let brace = side == -move.side && move.path.shelf
            if brace {
                let flat = simd_quatf(angle:side*Float.pi/2,axis:north)
                orientation = simd_slerp(orientation,flat,move.weight)
            }
            curl += ((brace ? 0.058:0.21)-curl)*move.weight
            fan += (0.85-fan)*move.weight
        }
        let h = AscentHand(wrist,side,rotation:orientation,curl:curl,fan:fan)
        // The cuff follows the sleeve. The palm can rotate independently.
        cloth(wrist-wristAxis*0.08,wrist-wristAxis*0.014,0.055,0.044,23,0.89)
        cloth(wrist-wristAxis*0.076,wrist-wristAxis*0.07,0.056,0.055,5,0.66)
        func pad(_ p: V, _ size: V, _ tone: Float, _ taper: Float = 1) {
            rounded.append(Ascent.Solid(center:Ascent.Row(p,23), x:Ascent.Row(h.thumb*size.x,taper),
                y:Ascent.Row(h.along*size.y,1), z:Ascent.Row(h.palm*size.z,tone),
                surface:Ascent.Row(size,0)))
        }
        pad(wrist+h.along*0.033,V(0.042,0.042,0.024),0.94,1.11)
        pad(wrist+h.along*0.047-h.palm*0.016,V(0.035,0.016,0.011),1.5)
        for i in 0..<4 {
            let finger = h.finger(i)
            let r: Float = [0.0115,0.0117,0.011,0.0097][i]
            cloth(finger.base-h.along*0.018,finger.pip,r*1.09,r,23,1.24)
            cloth(finger.pip,finger.dip,r,r*0.94,23,0.96)
            cloth(finger.dip,finger.tip,r*0.96,r*0.86,23,0.84)
        }
        let thumb = h.opposed
        cloth(thumb.base,thumb.pip,0.022,0.017,23)
        cloth(thumb.pip,thumb.dip,0.017,0.014,23,1.29)
        cloth(thumb.dip,thumb.tip,0.014,0.012,23,0.87)
    }
}
