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
}

