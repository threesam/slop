import Foundation
import simd

extension Ascent.Flight {
    // The hood is down. Build her profile in the same head frame used
    // for a glance back, a look over the edge or a tucked shoulder roll.
    func runnerHead(_ chin: V, _ crown: V, _ face: V, _ tuck: Float) {
        let front = simd_normalize(face-crown*simd_dot(face,crown))
        let side = simd_normalize(simd_cross(crown,front))
        let head = chin+crown*0.163+front*0.088
        let brow = head+crown*0.02+front*0.074
        let jaw = head-crown*0.102+front*0.071
        let hair: Float = 24, skin: Float = 25
        cloth(chin+crown*0.031,head-front*0.026,0.070,0.064,skin)
        cloth(jaw,head+crown*0.06,0.057,0.098,skin,0.95,flat:1.08)
        cloth(head-crown*0.06-front*0.042,head+crown*0.090,0.099,0.116,hair,0.86,flat:1.10)
        cloth(head+crown*0.068-front*0.065,brow+crown*0.042,0.106,0.094,hair,1.14,flat:0.68)
        cloth(brow+front*0.016,brow+front*0.044-crown*0.055,0.010,0.017,skin,1.05)
        let band = head+crown*0.049
        cloth(band-crown*0.019,band+crown*0.019,0.115,0.111,3,1.28,flat:1.13)
        cloth(brow-side*0.094+front*0.017,brow+side*0.094+front*0.017,0.038,0.038,3,1.18,flat:0.73)
        for sign: Float in [-1,1] {
            let ear = head+side*(sign*0.091)
            cloth(ear-crown*0.039,ear+crown*0.012,0.022,0.025,skin,0.88)
            cloth(ear+crown*0.045,ear-crown*0.052-front*0.034,0.028,0.012,hair)
        }
        let root = head+crown*0.095-front*0.096
        cloth(root+front*0.055,root-front*0.056,0.053,0.043,hair)
        let knot = root-front*0.052
        cloth(knot+front*0.018,knot-front*0.018,0.048,0.05,4,1.15)
        ponytail(knot,crown,front,side,tuck)
    }

    // Sample a short history of the route instead of integrating from
    // launch. A strand can lag a bank or a jump even when seeking midair.
    private func ponytail(_ knot: V, _ crown: V, _ front: V, _ side: V, _ tuck: Float) {
        let frame = motion.road.frame
        let gravity = motion.dive?.spread ?? 0
        let catchWeight = motion.transfer?.load ?? 0
        let skid = motion.traverse?.weight ?? 0
        let gait = (1-gravity)*(1-catchWeight)*(1-skid)
        var p = knot
        for i in 0..<8 {
            let u = Float(i)/8
            let t = motion.step-Double(1.75*u)
            let past = frame.local(motion.road.sample(t).forward)
            let swing = sin(motion.beat-3.7*u)
            let bounce = cos(2*motion.beat-5.2*u)
            let lag = simd_dot(past,side)
            let x = 0.09+u*(0.26*swing*gait+weather.wind*0.41-0.93*lag)
            let y = 0.30-1.42*u+0.30*bounce*gait+0.77*motion.air-0.62*catchWeight
            let free = side*x+crown*(y+gravity*0.86)-front*(0.88-0.30*u)
            let folded = -front*0.28-side*0.56-crown*0.68
            let axis = simd_normalize(free+(folded-free)*tuck)
            let q = p+axis*(0.052-0.031*tuck)
            let radius = 0.041-0.024*u+0.016*sin(u*Float.pi)
            cloth(p-axis*0.009,q+axis*0.009,radius,radius-0.006,24,1.08+0.24*u)
            p = q
        }
    }
}
