import Foundation
import simd

extension Ascent.Flight {
    // Join the exact heel contacts. A flat tread under a sliding boot
    // would leave a lip at every sample and stair-step the entire slope.
    func chute(_ parcel: Parcel, _ path: AscentPassage) {
        let s = parcel.section
        let timber = s.zone == .forest
        let finish: Float = timber ? 10:6
        for k in path.steps {
            let a = parcel.origin+s.path[k].p
            let b = parcel.origin+s.path[k+1].p
            let z = simd_normalize(b-a), x = simd_normalize(simd_cross(up,z))
            let y = simd_cross(z,x)
            let lead: Float = k == path.start ? 0.45:0.016
            let tail: Float = k == path.end-1 ? -0.33:0.016
            let center = (a+b+z*(tail-lead))*0.5
            let span = simd_distance(a,b)+lead+tail
            box(center-y*0.086,V(1.98,0.172,span),timber ? 13:1,1.22,x:x,y:y,z:z)
            for side: Float in [-1,1] {
                let rail = center+x*(side*0.96)
                box(rail,V(0.16,0.32,span),finish,1,x:x,y:y,z:z)
                let wear = center+x*(side*0.58)
                box(wear+y*0.003,V(0.053,0.009,span),finish,1.24,x:x,y:y,z:z)
                if (k-path.start)%3 == 0 {
                    box(rail+y*0.164,V(0.091,0.013,span*0.39),timber ? 5:2,0.76,x:x,y:y,z:z)
                    bar(rail-up*0.1,rail-up*6.4,0.14,finish)
                    bar(rail-up*1.22,center-up*0.19,0.098,finish)
                }
            }
        }
    }

    func ledge(_ parcel: Parcel, _ path: AscentPassage) {
        let s = parcel.section
        let a = parcel.origin+s.path[path.start].p, b = parcel.origin+s.path[path.end].p
        let z = simd_normalize(b-a), x = simd_cross(up,z)*path.side
        let center = (a+b)*0.5
        let span = simd_distance(a,b)
        let wall = AscentPassage.wall
        let run = span-1.55
        func part(_ dx: Float, _ dy: Float, _ dz: Float, _ size: V, _ m: Float, _ shade: Float = 1) {
            box(center+x*dx+up*dy+z*dz,size,m,shade,x:x,z:z*path.side)
        }
        part(-0.065,-0.10,0,V(0.73,0.20,span+0.84),1)
        part(0.288,-0.054,0,V(0.032,0.12,span+0.84),5,1.05)
        for sign: Float in [-1,1] {
            part(0,-0.135,sign*(span*0.5-0.18),V(2.56,0.27,1.22),6)
        }
        // Keep the inside face flush for the sliding glove. The open
        // side falls away to utility galleries and a sump far below.
        part(-wall-0.83,-12,0,V(1.66,33,run),14,0.62)
        part(-wall+0.004,1.68,0,V(0.01,0.054,run),5,0.8)
        part(-wall+0.065,2.12,0,V(0.15,0.18,run),6)
        for side: Float in [-1,1] {
            let lateral = side*(run*0.5+0.14)
            part(-wall-0.2,-11,lateral,V(0.4,31.4,0.29),6)
            part(-wall,1.78,lateral,V(0.05,0.43,0.09),2,0.9)
            for i in 0..<3 {
                let d = 0.76+Float(i)*0.42
                part(d,-16,lateral,V(0.13,30,0.13),i == 1 ? 6:1)
            }
        }
        part(5.75,-17.45,0,V(0.68,31,span+3),7,0.79)
        part(2.38,-29,0,V(6.6,1,span+3),0)
        for i in 0..<7 {
            let h = -3.1-Float(i)*3.75
            let c = center+up*h
            part(4.86,h,0,V(1.1,0.17,span+2),6)
            part(4.3,h+0.6,0,V(0.05,0.062,span+2),1)
            part(5.35,h+1.45,0,V(0.12,0.078,1.4),i%3 == 1 ? 8:2,0.72)
            for side: Float in [-1,1] {
                let start = c+z*(side*(run*0.5+0.36))
                bar(start-x*wall,start+x*5.36,0.16,6)
                bar(start+x*4.31,start+x*4.31+up*0.63,0.079)
                bar(start+x*1.82,start+x*1.82+up*0.19,0.092,2)
            }
        }
    }
}
