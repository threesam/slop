import Foundation
import simd

extension Ascent.Flight {
    // The last roof runs into a transfer lock. Its split lights match
    // the patrol. The doors withdraw while the runner is still outside.
    func airlock(_ parcel: Parcel) {
        let s = parcel.section
        let base = parcel.origin
        guard simd_length_squared(base) < 85*85 else { return }
        let t = Float(motion.step-Double(s.start))
        let open = AscentCorner.ease((t+27)/20)
        let center = base+up*1.39
        let amber: Float = 2, blue: Float = 21
        let status: Float = t < -7 ? amber:blue
        for layer in 0..<3 {
            let hub = center+V(0,0.15,1.44)*Float(layer)
            let lit = AscentCorner.ease((t+23-Float(layer)*4)/5)
            for j in 0..<28 {
                let a = Float(j)*Float.pi/14
                let d = V(cos(a),sin(a),0), x = V(-sin(a),cos(a),0)
                let rim = hub+d*3.08
                box(rim,V(0.73,0.68,0.73),6,1,x:x,y:d)
                let face = rim-north*0.38
                if j%2 == 0 { box(face,V(0.28,0.85,0.12),20,0.88,x:x,y:d) }
                box(face-d*0.32-north*0.086,V(0.52,0.093,0.18),lit == 1 ? blue:amber,0.55+lit,x:x,y:d)
                if layer < 2 && j%3 == 0 {
                    bar(rim,rim+V(0,0.15,1.44),0.23,0)
                }
            }
        }
        for sign: Float in [-1,1] {
            let side = east*sign
            let edge = center+side*(0.08+open*2.67)
            box(edge+side*1.3,V(2.6,4.52,0.26),20,0.72)
            box(edge+side*0.052-north*0.17,V(0.106,4.55,0.089),status,1.38)
            for j in 0...2 {
                let peak = edge+up*(1.02-Float(j)*0.69)+side*0.14-north*0.24
                bar(peak,peak+side*0.88-up*0.55,0.113,status,1.25)
            }
            for j in 0...6 {
                let p = edge+up*(Float(j)*0.61-1.82)+side*1.35
                box(p-north*0.16,V(2.29,0.077,0.08),6)
            }
            let rail = center+side*3.51
            bar(rail-up*18,rail+up*3.33,0.39,6)
            bar(rail-up*2.6,center-up*1.9,0.23,20)
            bar(rail+up*2.76,center+up*2.76,0.26,6)
        }
        // A backlit station name bolted to the lock, seen in perspective.
        let board = center+V(0,2.31,-0.57)
        box(board,V(4.45,0.96,0.26),0)
        let letters = [[7,5,5,5,7],[6,5,6,5,5],[6,5,6,5,6],[7,2,2,2,7],[7,2,2,2,2]]
        for (i,rows) in letters.enumerated() {
            for (j,row) in rows.enumerated() {
                for k in 0...2 where row & (4 >> k) != 0 {
                    let d = V(Float(i*4+k-12),Float(2-j),0)*0.139
                    box(board+d-north*0.145,V(0.123,0.123,0.042),8,1.48)
                }
            }
        }
        let arrow = board+V(1.47,0,-0.17)
        bar(arrow-up*0.31,arrow+up*0.31,0.083,status)
        for side: Float in [-1,1] {
            bar(arrow+up*0.31,arrow+east*(side*0.25),0.092,status)
        }
        // Loose fasteners rise in successive waves with the pressure
        // release, then drift past the first low-gravity gap.
        for i in 0..<44 {
            let key = s.start+i
            let side: Float = motion.random(key,590) < 0.56 ? 1:-1
            let phase = motion.random(key,591)
            let age = max(0,t+10-13*phase)
            let drift = min(age,42)
            let height = 0.03+AscentCorner.ease(age/6)*0.42+drift*drift*0.009
            let x = side*(1.18+0.29*phase+0.083*drift)
            let z = 2+12*motion.random(key,592)+drift*0.14
            let p = base+V(x,height+0.096*z,z)
            let spin = phase*6.28+drift*(0.31+0.2*phase)
            let a = V(cos(spin),sin(spin),0)
            let b = V(-sin(spin),cos(spin),0)
            box(p,V(0.083,0.145,0.046),20,1.31,x:a,y:b)
            box(p+b*0.072,V(0.118,0.04,0.071),i%4 == 0 ? blue:6,0.85,x:a,y:b)
        }
    }
}
