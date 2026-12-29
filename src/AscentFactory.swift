import Foundation
import simd

extension Ascent.Flight {
    func chimney(_ base: V, _ key: Int) {
        let height = 9+13*motion.random(key,44)
        let center = base+up*height*0.5
        for j in 0..<10 {
            let a = Float(j)*0.2*Float.pi
            let outward = AscentSection.heading(a)
            let x = simd_cross(up,outward)
            box(center+outward,V(0.66,height,0.16),7,x:x,z:outward)
            for t: Float in [0.34,0.48] {
                let p = center+up*(height*t)+outward
                box(p,V(0.73,0.31,0.36),6,x:x,z:outward)
                if j%3 == 0 && t > 0.4 { box(p+outward*0.22,V(0.12,0.12,0.12),2) }
            }
        }
    }

    func factory(_ parcel: Parcel) {
        let s = parcel.section
        let width = 5.2+6.9*motion.random(s.id,96)
        let height = 6.4+5.15*motion.random(s.id,97)
        let hall = s.zone == .interior
        let sealed = hall ? AscentSection.slot(s.id) == 7 : motion.random(s.id,98) < 0.44
        let first = s.quiet || hall ? 0 : s.entry
        let last = s.quiet || hall ? s.count : s.exit
        for k in stride(from:first,to:last,by:5) {
            let next = min(last,k+5)
            let a = parcel.origin+s.path[k].p
            let b = parcel.origin+s.path[next].p
            let center = (a+b)*0.5
            guard simd_length_squared(center) < 94*94 else { continue }
            let axis = simd_normalize(b-a)
            let x = simd_normalize(simd_cross(up,axis))
            let y = simd_cross(axis,x)
            let roof = center+up*height
            let depth = simd_distance(a,b)
            let key = s.start+k
            box(roof,V(width*2+0.9,0.31,depth+1.2),7,0.82,x:x,y:y,z:axis)
            bar(a+up*height-x*width,a+up*height+x*width,0.48,7)
            if k%2 == 0 {
                let fixture = roof-up*0.57
                box(fixture,V(2.7,0.17,0.49),0,x:x,y:y,z:axis)
                box(fixture-up*0.12,V(2.51,0.08,0.31),8,0.82,x:x,y:y,z:axis)
            }
            for sign: Float in [-1,1] {
                let side = x*sign
                let post = a+side*width
                let wall = center+side*width
                bar(post-up*28,post+up*height,0.46,7)
                bar(post+up*(height-2.9),a+side*(width-2.8)+up*height,0.29,6)
                bar(post-up*0.59,a-up*0.59,0.22)
                let pipes = side*(width-0.81)
                for h: Float in [2.18,2.64] {
                    bar(a+pipes+up*h,b+pipes+up*h,0.24,6)
                }
                box(wall-up*8,V(0.42,16.7,depth+1.16),7,x:x,y:y,z:axis)
                let window = !sealed && motion.random(key,sign>0 ? 101:102) > 0.4
                if !window {
                    box(wall+up*height*0.5,V(0.38,height+1,depth+1.16),7,x:x,y:y,z:axis)
                    if k%3 == 0 {
                        fan(wall-side*0.38+up*3.9,axis,y,side,s.quiet,key)
                    } else {
                        let strip = wall-side*0.25+up*(height-1.9)
                        box(strip,V(0.12,0.18,depth*0.9),8,0.38,x:x,y:y,z:axis)
                    }
                } else {
                    for j: Float in [-1,0,1] {
                        let base = wall+axis*(j*depth/3)
                        bar(base,base+up*height,0.075)
                    }
                    bar(post+up*0.88,b+side*width+up*0.88,0.16)
                }
            }
        }
    }

    private func fan(_ p: V, _ x: V, _ y: V, _ normal: V, _ stopped: Bool, _ key: Int) {
        let speed = 1.6+0.74*Double(motion.random(key,41))
        let angle = stopped ? 0 : Float((motion.time*speed).truncatingRemainder(dividingBy:2*Double.pi))
        let center = p-normal*0.26
        for j in 0..<16 {
            let a = Float(j)*Float.pi/8
            let outward = x*cos(a)+y*sin(a)
            bar(p+outward*1.45,p+outward*1.52,0.59,8,0.22)
            if j%2 == 0 {
                let v = x*cos(a+angle)+y*sin(a+angle)
                bar(center,center+v*1.6,0.33,0)
            }
        }
    }
}
