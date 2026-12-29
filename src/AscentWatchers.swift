import Foundation
import simd

extension Ascent.Flight {
    // A split amber lens, two outboard fans and a pair of folding claws.
    // Use the same silhouette for the patrol in the shaft and the pack.
    private func watcher(_ p: V, _ facing: V, _ bank: Float, _ size: Float, _ phase: Float,
                         _ reach: Float, _ light: Float) {
        let z = simd_normalize(facing)
        let axis = abs(z.y) > 0.98 ? north:up
        let level = simd_normalize(simd_cross(axis,z))
        let x = level*cos(bank)+simd_cross(z,level)*sin(bank)
        let y = simd_cross(z,x)
        func point(_ a: Float, _ b: Float, _ c: Float) -> V { p+(x*a+y*b+z*c)*size }
        func part(_ a: Float, _ b: Float, _ c: Float, _ scale: V, _ m: Float, _ tone: Float = 1) {
            box(point(a,b,c),scale*size,m,tone,x:x,y:y,z:z)
        }
        cloth(point(0,0,-0.36),point(0,0,0.12),0.25*size,0.43*size,0,1.4)
        part(0,0.33,-0.04,V(0.66,0.13,0.56),6)
        let hub = point(0,0,0.32)
        for k in 0..<14 {
            let a = Float(k)*Float.pi/7
            let radial = x*cos(a)+y*sin(a)
            let tangent = y*cos(a)-x*sin(a)
            box(hub+radial*(0.305*size),V(0.134,0.115,0.16)*size,0,1,x:tangent,y:radial,z:z)
            box(hub+radial*(0.266*size)+z*(0.084*size),V(0.092,0.04,0.019)*size,2,light,x:tangent,y:radial,z:z)
        }
        for sign: Float in [-1,1] {
            part(sign*0.088,0,0.399,V(0.119,0.26,0.042),2,light*2)
            let tip = point(sign*0.69,0.17,-0.12)
            bar(p,tip,0.11*size,6)
            for k in 0..<8 {
                let a = Float(k)*Float.pi/4
                let d = x*cos(a)+z*sin(a)
                box(tip+d*(0.275*size),V(0.23,0.14,0.052)*size,0,1,x:simd_cross(y,d),y:y,z:d)
            }
            let blade = (x*cos(phase)+z*sin(phase))*(size*0.24)
            bar(tip-blade,tip+blade,0.053*size,6)
            let socket = point(sign*0.29,-0.15,-0.18)
            let joint = point(sign*(0.62+0.17*reach),-0.55,0.08+reach*0.4)
            let claw = point(sign*(0.45-0.15*reach),-0.73+0.28*reach,0.18+0.85*reach)
            bar(socket,joint,0.117*size,6)
            bar(joint,claw,0.073*size)
            bar(joint,joint+(claw-joint)*0.19,0.086*size,2,light)
            for finger: Float in [-1,1] {
                let hook = claw+(y*(0.095*finger)+z*0.14)*size
                bar(claw,hook,0.044*size,6)
                bar(hook,hook+(z*0.10-y*(0.063*finger))*size,0.027*size)
            }
        }
    }

    func watchers() {
        let frame = motion.road.frame
        let phase = Float((motion.time*23).truncatingRemainder(dividingBy:2*Double.pi))
        if let hunt = motion.hunt {
            for i in 0..<hunt.count {
                let flight = hunt.flight(i)
                let p = frame.world(flight.center)
                let aim = simd_normalize(up*1.24-p)
                let facing = aim-up*flight.pitch
                let lift = sin(hunt.elapsed*0.56+Float(i))
                watcher(p,facing,flight.roll,i == 0 ? 1.05:0.81,phase+Float(i),
                        hunt.pressure*(0.77+0.23*lift),0.25+hunt.pressure)
            }
        }
        if let path = motion.road.current.passage, path.shelf {
            let s = motion.road.current
            let a = s.path[path.start].p, b = s.path[path.end].p
            let z = simd_normalize(b-a), x = simd_cross(up,z)*path.side
            let center = (a+b)*0.5-frame.p
            let t = Float(motion.step-Double(s.start+path.start))/Float(path.length)
            if (-0.3...1.3).contains(t) {
                // Stop above a scan. The machine descends between the
                // vertical service pipes as its gaze turns away.
                let h = 2.5+AscentCorner.ease((t-0.39)/0.48)*14
                let p = center+x*(1.76+0.32*sin(t*6.28))-up*h
                let aim = up*0.83+x*0.27+z*(0.63-t)*1.4
                watcher(p,aim,t*2.8,0.74,phase,0.24,0.92)
            }
        }
    }
}
