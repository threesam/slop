import Foundation
import simd

extension Ascent.Flight {
    func machinery(_ parcel: Parcel) {
        let s = parcel.section
        let a = parcel.origin+s.path[s.entry].p
        let b = parcel.origin+s.path[s.exit-1].p
        let phase = Float((motion.time*0.36).truncatingRemainder(dividingBy:2*Double.pi))
        switch s.kind {
        case .shaft:
            let opposite = parcel.origin+s.path[s.entry+s.length/2].p
            let center = (a+opposite)*0.5
            let radius = simd_length(V(center.x-a.x,0,center.z-a.z))
            let car = center+up*(s.rise*Float(s.length)*0.25 + 8*sin(phase))
            cage(car)
            for offset: Float in [-1,1] {
                let guide = center+east*(offset*2.03)
                bar(guide-up*38,guide+up*40,0.13,6)
                // The approach and exit are tangent to the helix and cross
                // each rim. Clear both straight runs even on taller spirals.
                let rim = offset < 0 ? a.y-7 : parcel.origin.y+s.path[s.exit].p.y+7
                wheel(V(center.x,rim,center.z),east,north,radius+3.3,56,0,0.76)
            }
            for i in stride(from:s.entry,to:s.exit,by:8) {
                let tread = s.path[i]
                let p = parcel.origin+tread.p-up*0.49
                let end = p-tread.right*s.sign*3.4
                bar(p,end,0.38,7)
                bar(p,end-up*3.3,0.21)
                // Outside the helix a stay can still cross its tangent
                // approach or exit several floors away. Stop it short.
                let entry = parcel.origin+s.path[s.entry].p
                let exit = parcel.origin+s.path[s.exit].p
                let bottom = abs(end.x-entry.x) < 2.3 ? entry.y+3.8:end.y-40
                let top = abs(end.x-exit.x) < 2.3 ? exit.y-1.8:end.y+40
                if bottom < top { bar(V(end.x,bottom,end.z),V(end.x,top,end.z),0.12) }
            }
        case .fold:
            let arc = (s.length-10)/2
            let radius = Float(arc)*0.755/Float.pi
            for start in [s.entry,s.exit-arc] {
                let rim = s.path[start]
                let center = parcel.origin+rim.p+up*radius
                for sign: Float in [-1,1] {
                    let pivot = center+rim.right*sign*(s.width*0.5+1.1)
                    wheel(pivot,rim.forward,up,radius+1.25,56,0,1.08,phase*sign)
                    for k in stride(from:start,through:start+arc,by:4) {
                        let contact = s.path[k]
                        let base = parcel.origin+contact.p-contact.up*0.4
                        let radial = simd_normalize(contact.p-rim.p-up*radius)
                        bar(base,pivot+radial*(radius+1.25),0.20,7)
                    }
                }
            }
        case .turntable:
            let pivot = (a+b)*0.5
            let axle = s.path[s.entry].right
            let fixed = AscentSection.heading(0.52*s.sign)
            let side = simd_cross(up,fixed)
            box(pivot-up*22,V(2.3,41,2.3),7)
            wheel(pivot-up*2.13,side,fixed,3.47,36,4,1.14,-s.rotation)
            let reach = 0.755*Float(s.length-1)*0.5
            for sign: Float in [-1,1] {
                let edge = axle*sign*(s.width*0.5-0.1)
                bar(a+edge-up*0.58,b+edge-up*0.58,0.35,7)
                // The hydraulic cylinder turns on its trunnion while the
                // polished ram follows the moving pin under the flight.
                let base = pivot+side*sign*(reach+3.6)-up*5.2
                let pin = (sign < 0 ? a:b)+edge-up*0.96
                let sleeve = base+(pin-base)*0.52
                bar(base,sleeve,0.89,7)
                bar(sleeve,pin,0.42,6)
                bar(sleeve,sleeve+(pin-base)*0.038,0.79,2,0.41)
                bar(pin,pin+up*0.67,0.36)
                let radius = 5.3+motion.random(s.id,43)*2.2
                let motor = pivot+side*sign*(reach+radius+0.55)+up*6.3
                wheel(motor,side,up,radius,60,5,1.58,s.rotation*2.5)
                wheel(motor,side,up,radius*0.77,48,0,0.72,-s.rotation*2.5)
                bar(motor,motor+fixed*4,1.3,7)
                bar(motor+fixed*4,base,1.09,7)
                bar(base,base-up*38,1.13,7)
            }
        case .lift:
            let first = a-up*s.travel
            let last = b-up*s.travel
            let center = (first+last)*0.5
            let head = center+up*(11+s.liftHeight)
            bar(head-east*9,head+east*9,0.78,7)
            for sign: Float in [-1,1] {
                let side = east*sign
                let mount = head+side*4.9
                wheel(mount,east,up,2.23,32,4,0.88,-sign*s.travel/2.23)
                let guide = center+side*7.13
                let weight = guide+up*(s.liftHeight-s.travel)
                box(weight,V(2.2,4.5,2.1),7)
                for y: Float in [-2.05,0,2.05] {
                    box(weight+up*y,V(2.37,0.12,2.21),y == 0 ? 2:6)
                }
                bar(weight,mount+side*2.23,0.10)
                let crossbar = center+up*(s.travel-1.8)
                bar(crossbar+side*2.67,mount-side*2.23,0.10)
                bar(crossbar,crossbar+side*2.67,0.43,7)
                bar(crossbar,center+up*(s.travel-0.33),0.73)
                bar(guide+side*1.45-up*36,head+side*8.58,0.42,7)
                for k in s.entry..<(s.exit-1) {
                    let offset = side*(s.width*0.5-0.08)-up*0.51
                    bar(parcel.origin+s.path[k].p+offset,parcel.origin+s.path[k+1].p+offset,0.30)
                }
            }
        default: break
        }
    }

    private func cage(_ car: V) {
        box(car,V(3.25,6,3.25),7)
        for x: Float in [-1,1] {
            for z: Float in [-1,1] {
                let guide = car+V(1.73*x,0,1.73*z)
                bar(guide-up*3,guide+up*3,0.25,6)
                bar(guide+up*2.45,guide+up*2.77,0.27,2)
                bar(guide+up*3,guide+up*42,0.072)
            }
            box(car+V(0,1.96,1.64*x),V(2.14,0.15,0.07),2)
            box(car+V(1.64*x,1.96,0),V(0.07,0.15,2.14),2)
        }
        for i in 0...4 { box(car+up*(Float(i)*1.48-2.94),V(3.7,0.2,3.7),0) }
    }

    private func wheel(_ center: V, _ x: V, _ y: V, _ radius: Float, _ count: Int,
                       _ spokes: Int, _ size: Float, _ angle: Float = 0) {
        let normal = simd_cross(x,y)
        let pitch = radius*2*Float.pi/Float(count)
        for n in 0..<count {
            let a = Float(n)*2*Float.pi/Float(count)+angle
            let u = x*cos(a)+y*sin(a), v = y*cos(a)-x*sin(a)
            let p = center+u*radius
            let tooth = n%4 == 0
            box(p,V(pitch*1.01,(tooth ? 1.05:0.69)*size,0.87*size),7,0.91,x:v,y:u,z:normal)
            box(p-u*(0.28*size),V(pitch*0.95,0.12*size,1.06*size),6,x:v,y:u,z:normal)
            if tooth {
                for sign: Float in [-1,1] {
                    box(p+normal*(sign*0.59*size),V(0.36*size,0.19*size,0.12),2,0.86,x:v,y:u,z:normal)
                }
            }
            if spokes > 0 && n%spokes == 0 {
                bar(p,center+v*(0.54*size),0.44*size,7)
                bar(p,center-v*(0.54*size),0.24*size,6)
            }
        }
    }
}
