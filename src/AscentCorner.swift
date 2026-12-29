import Foundation
import simd

// Metres in the approach frame. Positive x points into the turn, so the
// running wall is always on negative x and the far edge faces positive z.
// The same two planes locate the solids, both hands and the exit stairs.
struct AscentCorner {
    typealias V = AscentVector
    static let span = 8
    static let runout = 10
    static let wall: Float = -1.26
    static let catchStep: Float = 8.2
    static let releaseStep: Float = 12.5

    let start: Int
    let side: Float
    let lip: V
    var landing: Int { start+2*Self.span }
    var end: Int { landing+Self.runout }
    var exit: V { V(lip.x+2.50,lip.y-1.28,lip.z+1.20) }

    func orient(_ p: V) -> V { V(side*p.x,p.y,p.z) }

    static func wallPlant(_ tick: Float) -> V {
        let height: Float = 0.77+0.116*tick-(tick == 3.5 ? 0.39:0.51)
        return V(wall+0.091,height,0.755*tick)
    }

    static func ease(_ t: Float) -> Float {
        let u = min(1,max(0,t))
        return u*u*(3-2*u)
    }

    // The missing treads are a continuous, upright guide for the camera
    // and the surrounding terrain. They are never rendered as footholds.
    func guide(_ step: Int) -> AscentPose {
        let t = Float(step)
        let point: V
        if t <= 5 {
            point = V(0,t*0.11,t*0.755)
        } else if t < Self.catchStep {
            let f = (t-5)/(Self.catchStep-5)
            point = V((lip.x-0.61)*f,0.55,3.775+(lip.z-3.775)*f)
        } else if t <= Self.releaseStep {
            let a = (t-Self.catchStep)/(Self.releaseStep-Self.catchStep)*Float.pi/2
            point = V(lip.x-0.61*cos(a),0.55,lip.z+0.61*sin(a))
        } else {
            let f = (t-Self.releaseStep)/(Float(2*Self.span)-Self.releaseStep)
            let release = V(lip.x,0.55,lip.z+0.61)
            point = release+(exit-release)*f
        }
        let yaw = side*Float.pi*0.5*Self.ease((t-6)/8)
        return AscentPose(p:orient(point),forward:AscentSection.heading(yaw),up:V(0,1,0))
    }

    // Turn onto a real perpendicular flight. Let the stairs arc back to
    // the original heading before the next obstacle. Translate everything
    // downstream together to preserve all existing grips and drop heights.
    func bend(_ path: inout [AscentPose]) {
        let origin = path[start]
        let join = path[end], pathHeight = path[landing].p.y
        for k in (start+1)...landing {
            let g = guide(k-start)
            path[k] = AscentPose(p:origin.p+origin.world(g.p),forward:origin.world(g.forward),up:origin.up)
        }
        let finish = origin.local(join.forward)
        let target = atan2(finish.x,finish.z)
        func direction(_ i: Float) -> V {
            let t = max(0,(i-1)/Float(Self.runout-1))
            let angle = side*Float.pi*0.5*(1-t)+target*t
            return origin.world(AscentSection.heading(angle))
        }
        var point = path[landing].p
        for i in 1...Self.runout {
            let k = landing+i
            point += direction(Float(i)-0.5)*0.755
            point.y = path[landing].p.y+path[k].p.y-pathHeight
            path[k] = AscentPose(p:point,forward:direction(Float(i)),up:origin.up)
        }
        let delta = point-join.p
        for k in (end+1)..<path.count { path[k].p += delta }
    }
}
