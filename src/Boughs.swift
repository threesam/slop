import simd
import Foundation

func firStem(_ tree: Thing) -> GP {
    let step = (tree.height - tree.base) / Double(15 + (tree.id & 3))
    let lean = (hash(tree.id, 0, 1508) - 0.5) * tree.crown * 0.19
    return GP(p: SIMD4(0, 0, Float(lean), Float(tree.height - step * 0.29)),
              q: SIMD2(Float(0.085 + tree.height * 0.010), 0.011), type: 8)
}

// Grow whorls around the trunk. Each axis has a swept tip, a weighted
// middle and ranks of side sprays in the spaces between its neighbours.
// Generate the complete silhouette in metres. Cropping here would leave
// holes when a cached tree moves further into view.
func whorls(_ tree: Thing, tier: Int) -> [GP] {
    var out = [GP]()
    let giant = tree.kind == .giant
    let base = tree.base, rise = tree.height - base
    let id = tree.id
    let close = tier >= 2, distant = tier == 0
    let n = (giant ? 18 : 15) + (id & 3)
    let step = rise / Double(n)
    let tint = tree.tint
    let scale = min(1.28, max(0.8, sqrt(rise / 9)))
    func rand(_ j: Int, _ k: Int) -> Double { hash(id, j, 1500 + k) }
    func spray(_ a: V2, _ b: V2, _ radius: Double, _ brightness: Double, _ powder: Double, _ detail: Int) {
        let lit = Int(min(1,max(0,brightness))*255)
        let cap = Int(min(1,max(0,powder))*255)
        // Negative so the shader bounds use only q.x as the spray radius.
        let packed = lit + 256 * cap + 65536 * (detail & 255)
        out.append(GP(p: SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y)), q: SIMD2(Float(radius), -Float(packed)), type: 22))
    }
    let offset = (rand(0, 8) - 0.5) * tree.crown * 0.19
    let slant = -0.26 + tint * 0.24
    let azimuth = 6.28 * rand(0,9)
    let pitch = min(0.30, 0.12 + 0.13 * rand(0, 10))
    let snowpack = 0.39 + 0.42 * rand(0,11)
    let spanScale = giant ? 0.89 : 0.99
    for side in 0...1 {
        if side == 1 {
            let top = tree.height - step * 0.29
            out.append(giant ? GP(p: SIMD4(0, Float(base), Float(offset), Float(top)),
                                  q: SIMD2(Float(tree.trunk * 0.62), 0.011), type: 8) : firStem(tree))
        }
        for j in 0..<n {
            let f0 = (Double(j) + 0.43 + 0.34 * (rand(j,0) - 0.5)) / Double(n)
            let s = 1 - pow(1 - f0, 1.24)
            let reach = tree.crown * pow(1 - s, giant ? 0.76 : 0.86) * spanScale
            let y = base + s * rise
            let count = (distant ? 5 : 9) + Int(rand(j,1) * 3)
            let angle = Double(j)*2.39 + azimuth + rand(j,2)
            for k in 0..<count {
                let ix = j*64 + k
                let a = angle + (Double(k) + 0.46 * rand(ix,3)) * (6.28318 / Double(count))
                let dz = sin(a), cosA = cos(a)
                if (dz > 0) != (side == 1) {continue}
                let span = reach * (0.73 + 0.44 * rand(ix,4))
                let root = V2(offset * s, y + (rand(ix,5) - 0.5) * step * 0.62 * (1 - 0.65 * s))
                let spread = span * cosA
                let slope = slant - 0.11 + 0.29 * rand(ix,6) + s * 0.22
                let sag = min(root.y * 0.64, span * (0.065 + pitch * rand(ix,7)))
                let d = max(-root.y * 0.66, slope * span + 0.08 * dz * span)
                let light = 0.21 + 0.28 * rand(ix,8) + 0.10 * s - 0.12 * cosA + 0.13 * dz + 0.08 * tint
                let cover = snowpack + 0.67 * (rand(ix,9) - 0.50) - 0.09 * cosA
                func axis(_ u: Double) -> V2 {
                    let bow = 4 * u * (1 - u)
                    return root + V2(spread*u + (rand(ix,10) - 0.5)*0.087*span*bow, d*u - 0.58*sag*bow)
                }
                let width = min(0.32 * scale, 0.085 + 0.20 * span) * (giant ? 1.8 : 1)
                let shoots = distant ? 3 : (close ? 9 : 5)
                let num = max(3, Int(Double(shoots) * (0.58 + 0.43 * (1-s))))
                let core = width * (distant ? 1.0 : 0.79)
                spray(root, axis(0.68), core, light-0.18, 0.12, ix)
                spray(axis(0.36),axis(1.05),core*0.78,light,cover,ix+1)
                for l in 0..<num {
                    let m = ix * 41 + l
                    let t = 0.09 + 0.87 * (Double(l) + 0.37 * rand(m,12)) / Double(num)
                    let joint = axis(t)
                    let f = (1 - t) * 0.44 + 0.63
                    let plume = min(0.83 * scale, 0.19 + 0.41 * span) * (giant ? 1.8 : 1)
                    let fall = min(joint.y * 0.91, f * plume * (0.21 + 0.66 * rand(m,13)))
                    let dir = (l % 2 == 0 ? 1.0 : -1.0)
                    let arm = cosA * 0.49 + dir * (0.41 + 0.38 * rand(m, 15)) * abs(dz)
                    let tip = joint + V2(arm * plume * f, -fall)
                    let snow = cover + (rand(m,16)-0.58) * 0.57
                    let radius = width * f * (0.55 + 0.33 * rand(m,17))
                    spray(joint+V2(0,0.03),tip,radius,light + 0.37*(rand(m,18)-0.39),snow,m)
                    if close && !giant {
                        let v = (joint+tip) * 0.5
                        spray(v,tip + V2(dir * width * 0.58,-0.10*plume),radius*0.46,light+0.05,0.08,m+7)
                    }
                }
            }
        }
    }
    for i in 0..<14 {
        let a = Double(i) / 14
        let y = tree.height - (1.55 - a * 1.5) * step
        let top = V2(offset, y)
        let end = V2(offset + (i % 2 == 0 ? 1.0 : -1) * (0.1 + 0.29*(1-a)) * step, y + step*(rand(i,81) - 0.65) * 0.48)
        spray(top,end, step*(0.22-0.11*a),0.63,0.42*rand(i,82),id+i)
    }
    spray(V2(offset,tree.height-step*0.73), V2(offset+step*0.055,tree.height+0.075),min(tree.crown*0.041,step*0.16),0.69,0.48,id)
    return out
}
