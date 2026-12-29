import Foundation
import simd

// Bound up two stairs at a time when both landings and the runout
// are clear. Two long steps replace four short steps, preserving the
// lead foot at the next obstacle without a reset of the route clock.
extension AscentSection {
    func boundsAt(_ index: Int) -> Bool {
        let local = index-start
        guard local >= 0 && local < count && kind != .orbital else { return false }
        let a = local-local%4, b = a+4
        guard a >= 4 && b <= count-3 else { return false }
        if let landing = rollLanding, a < landing+Self.runout && b >= landing { return false }
        if let cut, (a-3...b+3).contains(cut.plant) { return false }
        if obstacle != .none && (a-4...b+4).contains(hurdle) { return false }
        if let p = passage, !p.running, p.steps.overlaps((a-1)..<(b+2)) { return false }
        if (kind == .lift || kind == .turntable) && (a-3...b+3).contains(where: { $0 == entry || $0 == exit }) { return false }
        guard path[a].up.y > 0.999 && path[b].up.y > 0.999 &&
              simd_dot(path[a].forward,path[b].forward) > 0.74 else { return false }
        return !crossings.contains { $0.landing > a-1 && $0.center-$0.span < b+1 }
    }

    func runnerFoot(_ index: Int) -> Int? {
        if !boundsAt(index) { return index&1 }
        let i = index-start
        if i&1 != 0 { return nil }
        return (start+i/2)&1
    }
}

extension AscentMotion {
    // Spot the exit with the head, then open the chest and finally
    // pivot the hips over the outside shoe. Subtract the current heading
    // so the twist unwinds as the road itself turns.
    var exitYaw: Float {
        guard let cut = road.current.cut, (-4...2).contains(cutAge) else { return 0 }
        let exit = road.frame.local(road.current.path[cut.plant+2].forward)
        let ahead = atan2(exit.x,exit.z)
        return max(-1.04,min(1.04,ahead))*AscentCorner.ease((cutAge+4)/2.7)
            * AscentCorner.ease((2-cutAge)/0.8)
    }

    // The hand starts travelling toward the next hold on the approach.
    // Release this cue before the grip solver locks either wrist.
    var gather: Float {
        guard let c = crossing, c.hanging && c.move != .corner else { return 0 }
        let age = distance+Float(c.span)
        return AscentCorner.ease((age+2.25)/2.24)*AscentCorner.ease((1.32-age)/1.18)
    }

    var hipYaw: Float {
        exitYaw*0.27*AscentCorner.ease((cutAge+1.8)/1.65)
    }

    // The push-off shoe trails briefly, then cycles underneath the hips
    // and reaches for its own landing. The other knee leads the leap.
    func leapFoot(_ c: AscentSection.Crossing, _ side: Int) -> Vector {
        let u = 0.5+0.5*distance/Float(c.span)
        let k = road.current.start+c.landing
        let lands = road.current.runnerFoot(k) == side
        let cycle = AscentCorner.ease((u-0.16)/0.59)
        let sweep = (cycle*2-1)*(lands ? Float(1) : -1)
        let tuck = sin(u*Float.pi)
        let toe = Vector(side == 0 ? -0.126:0.126,-0.52+0.086*tuck,0.31*sweep)
        let flight = pelvis+toe
        guard lands else { return flight }
        let reach = AscentCorner.ease((u-0.64)/0.31)
        return flight+(planted(k,side)-flight)*reach
    }

    // Two contacts for the same shoe can be two, three or four treads
    // apart. Find each from the immutable route even on a cold seek.
    func contacts(_ side: Int) -> (Int,Int) {
        let s = road.current
        var a = Int(floor(step+0.21))
        while s.runnerFoot(a) != side { a -= 1 }
        var b = a+2
        while s.runnerFoot(b) != side { b += 1 }
        return (a,b)
    }

    var strideBeat: Float {
        let s = road.current
        let tick = step.truncatingRemainder(dividingBy:2)
        if s.boundsAt(base) {
            let local = (step-Double(s.start)).truncatingRemainder(dividingBy:4)
            return Float((Double(s.start&1)+0.5*local-0.12)*Double.pi)
        }
        return Float((tick-0.12)*Double.pi)
    }

    // Ease the hips up over the planted foot and let the trailing heel
    // fold underneath. Keep the loaded leg inside its two-bone reach.
    var runningHeight: Float {
        let amount = 1-max(air,max(load,impact),action(.duck),action(.slide),action(.ledge),push)
        let bounce = 0.5-0.5*cos(beat*2)
        let run: Float = 0.79+0.092*bounce
        let base: Float = 0.768-0.034*cos(beat*2)
        return base+(run-base)*amount
    }
}
