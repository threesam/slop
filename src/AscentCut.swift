import Foundation
import simd

// Turn across a banked kick plate. The planted shoe changes the line in
// two strides. The shoulders start opening before the foot hits the bank.
struct AscentCut {
    typealias V = AscentVector
    let start, end, plant: Int
    let angle: Float
    var side: Float { angle > 0 ? 1:-1 }
    var shoe: V { V(-side*0.50,0.38,0) }
    var normal: V { V(side*0.60,0.80,0) }
    var surface: V { shoe-normal*0.092 }

    func shape(_ path: inout [AscentPose]) {
        let origin = path[start], join = path[end]
        let exit = origin.local(join.forward)
        let yaw = atan2(exit.x,exit.z)
        func direction(_ k: Float, _ width: Float) -> V {
            let age = k-Float(plant)
            let enter = AscentCorner.ease(0.5+age/width)
            let leave = max(0,(age-2)/Float(end-plant-2))
            let turn = angle*enter+(yaw-angle)*leave
            return origin.world(AscentSection.heading(turn))
        }
        var point = origin.p
        for k in start+1...end {
            let d = abs(Float(k-plant)-0.5)
            let stride: Float = 0.723+0.032*AscentCorner.ease((d-0.5)/2)
            point += direction(Float(k)-0.5,3.82)*stride
            point.y = path[k].p.y
            path[k] = AscentPose(p:point,forward:direction(Float(k),4.35),up:origin.up)
        }
        let delta = point-join.p
        for k in end+1..<path.count { path[k].p += delta }
    }
}

extension AscentSection {
    // Prefer uninterrupted flights, then plain gaps. Only trade a vault
    // or a wall jump for a cut when neither fits. Preserve linked holds.
    func redirect(_ seed: AscentSeed) -> AscentCut? {
        guard kind == .trail || (kind == .factory && zone == .interior) else { return nil }
        var best: AscentCut?
        var score: Float = -.infinity
        for i in (reentry ? 14:8)...(count-14) {
            let a = i-4, b = i+10
            let lane = (a-2)..<(b+3)
            if passage?.steps.overlaps(lane) == true || pursuitRun?.overlaps(lane) == true { continue }
            if obstacle != .none && (a-6...b+6).contains(hurdle) { continue }
            let crowded = crossings.filter { c in
                let last = c.landing+(c.drop ? Self.runout : c.move == .corner ? AscentCorner.runout:0)
                return last >= lane.lowerBound && c.center-c.span < lane.upperBound
            }
            guard crowded.count <= 1 else { continue }
            if let c = crowded.first, quiet || c.drop || c.hanging { continue }
            let value = seed.draw(start+i,610)+(crowded.isEmpty ? 1:crowded[0].move == .leap ? 0:-1)
            if value <= score { continue }
            let side: Float = (start+i)&1 == 0 ? 1:-1
            let turn = 0.66+1.59*seed.draw(start+i,611)
            best = AscentCut(start:a,end:b,plant:i,angle:turn*side)
            score = value
        }
        return best
    }
}
