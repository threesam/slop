import simd

extension Ascent.Flight {
    // Ease out over the approach and back behind her as she crests.
    // Keep the lens parallel to the lip while her shoulders alternate.
    func trackClimb(_ eye: inout V, _ target: inout V) {
        guard let c = motion.crossing, c.move == .climb || c.move == .mantle else { return }
        let s = motion.road.current
        guard motion.random(s.id,612) < (c.move == .climb ? 0.75 : 0.28) else { return }
        let weight = AscentCorner.ease((Float(c.span)+2.65-abs(motion.distance))/5.22)
        guard weight > 0 else { return }

        let lip = s.anchor(c)
        let side = motion.road.frame.local(lip.right)*c.side
        let forward = motion.road.frame.local(lip.forward)
        let center = motion.pelvis+up*0.18
        let profile = center+side*2.68-forward*0.35+up*0.24
        // Bow away from the runner through the middle of the turn.
        let arc = (side-forward)*(1.68*weight*(1-weight))
        eye += (profile-eye)*weight+arc
        target += (center+forward*0.16-target)*weight
    }
}
