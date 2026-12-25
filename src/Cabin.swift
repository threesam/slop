import Foundation
import simd

struct Cabin {
    let item: Thing
    let cleared: Set<Int>

    // Pick an existing gap on a fairly level shelf. Check several sightlines
    // along the approaching bend and reserve just the cabin's footprint.
    static func site(in forest: Forest, index: Int) -> Cabin? {
        guard index >= 0 else { return nil }
        let block = index / 10, offset = index % 10
        let slot = 4 + Int(hash(block, 0, 580) * 3)
        guard offset == slot || (slot == 4 && offset == 8 && hash(block, 1, 580) < 0.64) else { return nil }
        let center = ChristmasGrove.center(index), path = forest.path
        let objects = (Int(center / 2) - 23...Int(center / 2) + 9).flatMap { forest.things($0) }
        let tall = objects.filter { $0.height > 1.0 }
        var best: Cabin?
        var bestCost = Double.infinity
        for i in 0..<60 {
            let s = center + 15 * hash(index, i, 581) - 7.5
            let side = i % 2 == 0 ? -1.0 : 1.0
            let offset = 13.5 + 6 * hash(index, i, 582)
            let r = path.right(s), p = path.point(s) + r * side * offset
            let ground = forest.land.height(p)
            if abs(forest.land.height(p + r * 2) - forest.land.height(p - r * 2)) > 1.2 { continue }
            if stride(from: s - 36, to: s + 36, by: 1).contains(where: { simd_distance(path.point($0), p) < 12 }) { continue }
            var windows = 0, cost = 0.0
            for ahead in [21.0, 26.0, 32.0] {
                let eye = path.point(s - ahead)
                let view = simd_normalize(path.point(s - ahead + 4) - eye)
                let dir = p - eye, distance = simd_length(dir)
                let x = abs(dir.x * view.y - dir.y * view.x) / distance
                if x > 0.62 || simd_dot(dir, view) <= 0 { continue }
                let level = forest.land.height(eye) + 1.62
                var cover = 0.0
                for thing in tall {
                    let v = thing.pos - eye
                    let t = simd_dot(v, dir) / (distance * distance)
                    guard t > 0 && t < 1 else { continue }
                    let height = level + (ground + 1.65 - level) * t - thing.elev
                    if height > thing.height || simd_distance_squared(p, thing.pos) < 9 { continue }
                    let radius = thing.kind == .giant ? 1.5 * thing.trunk :
                        (thing.kind == .fir && thing.species != 0 ? rootRadius(thing) : thing.crown * 0.8)
                    let separation = simd_length(v - t * dir)
                    cover += min(1, max(0, (radius + t * 1.9 - separation) / (1.9 * t)))
                }
                for t in [0.25, 0.5, 0.75] {
                    if forest.land.height(eye + t * dir) > level + (ground + 1.35 - level) * t { cover += 2 }
                }
                if cover < 1.45 { windows += 1 }
                cost += min(cover, 3) + abs(x - 0.46)
            }
            guard windows > 0 else { continue }
            let footprint = objects.filter { simd_distance_squared($0.pos, p) < 9 }
            cost += Double(3 - windows) * 4 + Double(footprint.count) * 0.75
            if cost >= bestCost { continue }
            bestCost = cost
            let item = Thing(kind: .cabin, height: 8, trunk: side, crown: 3.5, base: 0, tint: hash(index, 0, 583),
                             id: -Int(center) * 100 - 10, pos: p, elev: ground, station: s)
            best = Cabin(item: item, cleared: Set(footprint.map { $0.id }))
        }
        return best
    }

    static func draw(_ item: Thing, time: Double, index: Int32, into prims: inout [GP]) {
        var d = Drawing(index: index, side: item.trunk, scale: 0.88 + 0.19 * item.tint)
        let snow: Int32 = 0xF6F7FB, dark: Int32 = 0x402A25, log: Int32 = item.tint < 0.46 ? 0x975437 : 0x85452B
        let chimney = V2(1.57, 4.49)
        let clock = time * 0.19 + item.tint
        for i in 0..<18 {
            let age = (clock + Double(i) / 18).truncatingRemainder(dividingBy: 1)
            let drift = 2.45 * age * age + 0.27 * sin(9 * age - clock * 3) * age
            let p = chimney + V2(drift, 3.95 * age)
            d.mist(p, radius: 0.17 + 0.74 * age, opacity: 0.58 * smooth(1, 0.13, age), smoke: true)
        }
        d.shadow(V2(0.42, 0), 3.6, 0.56)
        d.line(V2(1.57, 2.97), chimney, 0.225, 0.218, 0x784839)
        for i in 0..<6 {
            let h = 3.68 + 0.14 * Double(i)
            d.line(V2(1.37, h), V2(1.77, h), 0.017, 0.017, dark)
        }
        d.line(chimney - V2(0.262, 0), chimney + V2(0.262, 0), 0.081, 0.081, dark)
        d.line(chimney - V2(0.27, -0.074), chimney + V2(0.27, 0.074), 0.058, 0.058, snow)

        // Offset the far wall, shorten the upper log courses to form the gable.
        for i in 0...26 {
            let h = Double(i) * 0.17 - 0.29
            let span = 1.97 - 1.24 * max(0, h - 2.49)
            if span <= 0 { continue }
            if h < 2.61 {
                d.line(V2(1.53, h), V2(3.19, 0.33 + h * 0.96), 0.117, 0.104, i % 2 == 0 ? 0x633822 : 0x55301F)
            }
            d.line(V2(-0.44 - span, h), V2(-0.44 + span, h), 0.109, 0.109, i % 2 == 0 ? log : 0x713B25)
            d.oval(V2(-0.44 + span, h), 0.093, 0.084, 0xB77543)
        }
        for j in 0...12 {
            let f = Double(j) / 12
            d.line(V2(-0.44 + f * 2.29, 4.275 - f * 1.79), V2(1.29 + f * 2.17, 4.36 - f * 1.55),
                   0.174, 0.167, j == 12 ? dark : 0xCFD5E1)
        }
        for side in [-1.0, 1.0] {
            let end = V2(-0.44 + side * 2.37, 2.36)
            d.line(V2(-0.44, 4.21), end, 0.17, 0.126, dark)
            d.line(V2(-0.44, 4.40), end + V2(0, 0.22), 0.163, 0.118, snow)
        }
        d.line(V2(-0.44, 0.05), V2(-0.44, 1.51), 0.44, 0.441, dark)
        d.line(V2(-0.44, 0.102), V2(-0.44, 1.49), 0.34, 0.34, 0x25463B)
        d.oval(V2(-0.44, 1.35), 0.21, 0.21, 0x143526)
        d.oval(V2(-0.44, 1.35), 0.108, 0.108, 0x355C42)
        d.oval(V2(-0.44, 1.15), 0.095, 0.065, 0xDB3424)
        for center in [V2(-1.68, 1.38), V2(0.79, 1.38), V2(-0.44, 3.01), V2(2.35, 1.67)] {
            let w = center.y > 2 ? 0.29 : 0.405
            d.line(center - V2(w, 0), center + V2(w, 0), 0.52, 0.52, dark)
            for j in [-1.0, 1.0] {
                let x = center.x + j * w * 0.55
                d.line(V2(x, center.y - 0.275), V2(x, center.y + 0.275), w * 0.46, w * 0.46, 0xFFBC50)
                d.marks[d.marks.count - 1].type |= 0x04000000
            }
            d.line(center - V2(w, 0), center + V2(w, 0), 0.035, 0.035, dark)
            d.line(center - V2(w + 0.08, 0.48), center + V2(w + 0.08, -0.48), 0.054, 0.062, snow)
        }
        d.line(V2(-2.6, 0.07), V2(1.6, 0.016), 0.115, 0.15, snow)
        d.line(V2(-0.99, 0.14), V2(0.10, 0.14), 0.075, 0.075, dark)
        for i in 0...14 {
            let x = Double(i - 7) * 0.31
            let p = V2(-0.44 + x, 4.01 - abs(x) * 0.78)
            let scale = Float(d.scale)
            d.marks.append(GP(p: SIMD4(Float(p.x * d.side) * scale, Float(p.y) * scale, 0.067, Float(i)),
                              q: SIMD2(Float(i % 5), 0), thing: index, type: 16))
        }
        prims.append(contentsOf: d.marks)
    }
}
