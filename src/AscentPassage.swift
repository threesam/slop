import Foundation
import simd

// Vary the ground covered per tick without retiming any landings.
struct AscentPassage {
    let start, end: Int
    let shelf: Bool
    let side, grade, speed: Float
    var length: Int { end-start }
    var steps: Range<Int> { start..<end }
    static let wall: Float = 0.43
    static let stride: Float = 0.755
    var running: Bool { shelf && speed >= Self.stride }

    func distance(_ step: Float) -> Float {
        if running { return Self.stride }
        let left = Float(length)-step
        if shelf {
            // Decelerate on solid footing, hesitate over the shaft, and
            // move again. Keep a nonzero tangent for the scenery frames.
            let edge = AscentCorner.ease((min(step,left)-0.4)/3.1)
            let stop = AscentCorner.ease((abs(step-Float(length)*0.51)-1.45)/1.85)
            return Self.stride+(0.006+speed*stop-Self.stride)*edge
        }
        let fast = AscentCorner.ease((step-1.4)/(0.61*Float(length)))
        return Self.stride+speed*fast*AscentCorner.ease((left-0.9)/4.1)
    }

    func slope(_ step: Float) -> Float {
        shelf ? 0 : grade*AscentCorner.ease((step-1.4)/3.1)*AscentCorner.ease((Float(length)-step-1.6)/3.5)
    }

    func shape(_ path: inout [AscentPose]) {
        let exit = path[end], entry = path[start]
        let axis = simd_normalize(entry.forward+exit.forward)
        var p = entry.p
        for j in 1...length {
            let t = Float(j)-0.5
            let dz = distance(t)
            p += (axis-entry.up*slope(t))*dz
            let a = AscentCorner.ease(Float(3-j)/3)
            let b = AscentCorner.ease(Float(j+3-length)/3)
            let forward = simd_normalize(axis+(entry.forward-axis)*a+(exit.forward-axis)*b)
            path[start+j] = AscentPose(p:p,forward:forward,up:entry.up)
        }
        let delta = p-exit.p
        for i in (end+1)..<path.count { path[i].p += delta }
    }
}

extension AscentSection {
    // Prefer open stretches. A single plain crossing can give up its
    // place, but never displace linked grips, drops, gates or machinery.
    func stretch(_ seed: AscentSeed, _ lengths: ClosedRange<Int>, from: Int, to: Int,
                 channel: Int) -> Range<Int>? {
        var best: Range<Int>?
        var score: Float = -1
        guard to-from >= lengths.lowerBound else { return nil }
        for a in from...(to-lengths.lowerBound) {
            var b = min(to,a+lengths.upperBound)
            if obstacle != .none && a <= hurdle+6 { b = min(b,hurdle-6) }
            var replace = false
            for c in crossings {
                let last = c.landing+(c.drop ? Self.runout : c.move == .corner ? AscentCorner.runout:0)
                if last+3 <= a { continue }
                let limit = c.center-c.span-3
                if b <= limit { break }
                if quiet || replace || c.hanging || c.drop {
                    b = limit
                    break
                }
                replace = true
            }
            guard b-a >= lengths.lowerBound else { continue }
            let weight = seed.draw(start+a,channel)+Float(b-a)*0.16+(replace ? 0:0.94)
            if weight > score { best = a..<b; score = weight }
        }
        return best
    }
}
