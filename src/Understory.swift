import Foundation
import simd

enum Cap: Int, CaseIterable { case flyAgaric = 1, bolete, chanterelle }

struct MushroomPatch {
    let cap: Cap
    let neighbours: [Thing]
}

extension ChristmasGrove {
    func growPatches(in forest: Forest, index: Int, items: [Thing],
                     blocked: (V2, Double, Double, Int) -> Bool) {
        let center = Self.center(index), path = forest.path
        var roots = (items + extras).filter { $0.kind == .mushroom }
        // Try a visible fly-agaric patch on one verge if the natural ones
        // are all deeper among the trees. Don't plant the alpine rock.
        let id = -Int(center) * 100 - 9
        if forest.land.height(path.point(center)) < 115 && !roots.contains(where: {
            simd_distance($0.pos, path.point($0.station)) < 2.3 && meals[$0.id] == nil
        }) {
            for n in 0..<14 {
                let s = center + 17 * hash(id, n, 526) - 8.5
                let side = hash(id, n, 527) > 0.5 ? 1.0 : -1.0
                let pos = path.point(s) + path.right(s) * side * (path.halfWidth(s) + 0.79 + 0.5 * hash(id, n, 528))
                let h = forest.land.height(pos)
                if blocked(pos, h + 0.21, s - 5.3, id) { continue }
                if items.contains(where: { $0.height > 0.34 && simd_distance(pos, $0.pos) < $0.margin + 0.52 }) { continue }
                let root = Thing(kind: .mushroom, height: 0.285, trunk: 0, crown: 0.176, base: 0, tint: 0.6,
                                 id: id, pos: pos, elev: h, station: s)
                roots.append(root)
                extras.append(root)
                break
            }
        }
        var serial = 0
        for root in roots {
            let roll = hash(root.id, 0, 529)
            let cap: Cap = meals[root.id] != nil ? .bolete :
                (root.id == id || roll < 0.57 ? .flyAgaric : roll < 0.79 ? .bolete : .chanterelle)
            let count = 2 + Int(6 * hash(root.id, 0, 530))
            let r = path.right(root.station), f = V2(-r.y, r.x)
            let phase = 6.28 * hash(root.id, 0, 531)
            var neighbours: [Thing] = []
            // Irregular rings in world space. A neighbouring button has
            // its own feet on the terrain, depth, age, cap width and tilt.
            for n in 0..<38 {
                let angle = phase + Double(n) * 2.39996
                let radius = 0.22 + 0.61 * hash(root.id, n, 532)
                let pos = root.pos + (r * cos(angle) + f * sin(angle)) * radius
                let s = root.station + sin(angle) * radius
                let young = neighbours.isEmpty ? 0.44 : 0.38 + hash(root.id, n, 533) * 0.83
                let h = (0.16 + root.height * 0.4) * young
                let width = h * (0.42 + 0.25 * hash(root.id, n, 534))
                guard simd_distance(pos, path.point(s)) > path.halfWidth(s) + width + 0.07,
                      radius > (root.crown + width) * 0.86,
                      !neighbours.contains(where: { simd_distance(pos, $0.pos) < (width + $0.crown) * 0.91 }) else { continue }
                let item = Thing(kind: .mushroom, height: h, trunk: 0, crown: width, base: 0, tint: hash(root.id, n, 535),
                                 id: -Int(center) * 100 - 100 - serial, pos: pos, elev: forest.land.height(pos),
                                 station: root.station, species: cap.rawValue)
                serial += 1
                neighbours.append(item)
                if neighbours.count == count { break }
            }
            patches[root.id] = MushroomPatch(cap: cap, neighbours: neighbours)
        }
    }
}

// Keep the silhouettes and fruit clusters fixed in the host's local
// coordinates. Only the visible portion of a grove reaches the GPU.
enum WinterPlant: CaseIterable { case seedHead, snowberry, salal, bearberry, mistletoe, dogwood }

struct Sprig {
    let plant: WinterPlant
    let marks: [GP]
}

extension ChristmasGrove {
    func growUnderstory(items: [Thing], trees: [Thing]) {
        let rocks = items.filter { $0.kind == .rock && $0.crown > 0.4 }
        let giants = trees.filter { $0.kind == .giant }
        for item in items where item.kind == .fern {
            let p = item.pos, roll = hash(item.id, 0, 540)
            let shade = giants.contains { simd_distance_squared(p, $0.pos) < 36 }
            let rocky = item.elev > 62 || rocks.contains { simd_distance_squared(p, $0.pos) < 5 }
            let patch = noise(p.x / 7, p.y / 6, 561)
            let plant: WinterPlant
            if roll < 0.31 { plant = .seedHead }
            else if !shade && (rocky || patch > 0.65) { plant = .bearberry }
            else if patch + roll * 0.21 < 0.58 { plant = .snowberry }
            else { plant = .salal }
            greenery[item.id] = Sprig(plant: plant, marks: winterPlant(item, plant: plant))
        }
        for tree in trees where tree.species >= 2 && tree.height >= 4.5 && hash(tree.id, 1, 562) < 0.14 {
            // Choose an actual fork of a hardwood. The same recursive
            // drawing is used by both the atlas and the near tree.
            let limbs = bareTree(tree, birch: tree.species == 3).wood
            let forks = limbs.dropFirst(2).filter { $0.rb > 0.055 && $0.b.y < 6.6 && abs($0.b.x) > 0.4 }
            guard !forks.isEmpty else { continue }
            let fork = forks[Int(hash(tree.id, 2, 562) * Double(forks.count))].b
            greenery[tree.id] = Sprig(plant: .mistletoe, marks: mistletoe(tree.id, fork: fork))
        }
    }
}

private func mistletoe(_ id: Int, fork: V2) -> [GP] {
    var d = Drawing(index: 0)
    let size = 0.34 + 0.25 * hash(id, 3, 562)
    for i in 0..<8 {
        let angle = Double(i) * 2.4
        let tip = fork + V2(sin(angle), cos(angle) - 0.34) * (size * (0.44 + 0.56 * hash(id, i, 563)))
        d.line(fork, tip, 0.031, 0.017, 0x404D29)
        for sign in [-1.0, 1.0] {
            let a = angle + sign * 0.63
            let leaf = tip + V2(sin(a), cos(a)) * (size * 0.18)
            d.oval(leaf, size * 0.123, size * 0.306, i % 3 == 0 ? 0x758349 : 0x47653B, -a)
        }
        if i % 2 == 0 {
            d.oval(tip, 0.044, 0.045, 0xFFF6CD)
            d.oval(tip + V2(0.052, -0.044), 0.038, 0.038, 0xE3E9D2)
        }
    }
    return d.marks
}

func winterPlant(_ item: Thing, plant: WinterPlant) -> [GP] {
    var d = Drawing(index: 0, scale: item.height)
    let seed = item.id
    if plant == .bearberry || plant == .salal {
        let low = plant == .bearberry
        // Prostrate bearberry trails over the snow. Salal has upright
        // stalks with broad, dark leaves under the redwoods.
        let width = min(1.4, (item.crown + 0.12) / item.height)
        for i in 0..<4 {
            let sign = i % 2 == 0 ? 1.0 : -1.0
            let reach = (i < 2 ? 0.87 : 0.37) + 0.19 * hash(seed, i, 564)
            let x = width * reach * sign
            let h = (low ? 0.19 : 0.54) + (low ? 0.13 : 0.36) * hash(seed, i, 565)
            let start = V2(x * 0.09, 0.02), tip = V2(x, h)
            d.line(start, tip, 0.039, 0.018, low ? 0x834128 : 0x4E4427)
            for j in 1...4 {
                let petiole = start + (tip - start) * (Double(j) / 4)
                let direction = j % 2 == 0 ? sign : -sign
                let center = petiole + V2(direction * 0.066, 0.048)
                let olive: Int32 = hash(seed, i * 4 + j, 566) < 0.4 ? 0x797441 : 0x545D33
                let green: Int32 = j == 4 ? 0x416143 : 0x2E4B36
                d.oval(center, low ? 0.139 : 0.198, low ? 0.065 : 0.102, low ? olive : green, direction * 0.49)
                if j == 4 && i < 2 {
                    d.oval(center + V2(0, low ? 0.062 : 0.092), low ? 0.108 : 0.148, 0.04, 0xE0E5E7, direction * 0.34)
                }
            }
            if low && hash(seed, i, 567) > 0.19 {
                let fruit = tip - V2(x * 0.16, 0.02)
                d.oval(fruit, 0.071, 0.072, 0xA3281C)
                d.oval(fruit + V2(0.079, 0.055), 0.062, 0.064, 0xD24028)
                d.oval(fruit + V2(0.06, 0.081), 0.021, 0.019, 0xFFB179)
            }
        }
        return d.marks
    }
    let berry = plant == .snowberry, dogwood = plant == .dogwood
    let stem: Int32 = dogwood ? 0x922A2A : berry ? 0x71462F : 0x957247
    let count = dogwood ? 7 : (2 + (seed & 3))
    for i in 0..<count {
        let x = hash(seed, i, 541) * 1.6 - 0.8
        let knee = V2(0.35 * x, 0.19 + 0.14 * hash(seed, i, 542))
        let tip = V2(x, 0.43 + hash(seed, i, 543) * 0.55)
        let sprig = V2(x * 0.22 - 0.14, tip.y * 0.77)
        d.line(V2(x * 0.16, 0), knee, 0.026, 0.02, stem)
        d.line(knee, tip, 0.021, 0.01, stem)
        d.line(knee, sprig, 0.016, 0.009, stem)
        if dogwood {
            let fork = knee + (tip - knee) * 0.68
            d.line(fork, fork + V2(i % 2 == 0 ? 0.13 : -0.13, 0.24), 0.012, 0.006, 0xB0392A)
            d.line(sprig, sprig + V2(0.08, 0.19), 0.011, 0.005, 0xB0392A)
        } else if berry {
            for offset in [V2(0, -0.043), V2(0.085, 0.035), V2(-0.053, 0.053)] {
                let fruit = tip + offset
                d.oval(fruit, 0.071, 0.074, 0xA4988F)
                d.oval(fruit + V2(-0.008, 0.013), 0.057, 0.058, 0xFFFAE6)
                d.oval(fruit + V2(0.022, -0.017), 0.013, 0.014, 0x75503D)
            }
        } else {
            d.oval(tip, 0.037, 0.078, 0xAF8A59, -x)
            d.oval(sprig, 0.068, 0.032, 0x805433, 0.55)
        }
    }
    return d.marks
}

func rootRadius(_ tree: Thing) -> Double {
    if tree.kind == .giant { return 1.7 * tree.trunk }
    switch tree.species {
    case 0: return Double(firStem(tree).q.x)
    case 1: return 0.045 * tree.height + 0.06
    case 3: return (0.046 * tree.height + 0.08) * 0.6
    default: return 0.04 * tree.height + 0.08
    }
}

// The flare uses the same centreline and taper as the standing trunk.
// Draw one continuous bark surface down to the snow, including the toes.
func drawRoots(_ tree: Thing, radius r: Double, index: Int32, into prims: inout [GP]) {
    let radius = Float(r), size = min(0.85, radius)
    var slope: Float = 0, taper: Float = 0
    if tree.kind != .giant {
        if tree.species == 0 {
            let stem = firStem(tree)
            slope = stem.p.z / stem.p.w
            taper = (stem.q.y - radius) / stem.p.w
        } else if let stem = primsFor(tree).last(where: { ($0.type == 8 || $0.type == 9) && $0.p.y == 0 }) {
            slope = stem.p.z / stem.p.w
            taper = (stem.q.y - radius) / stem.p.w
        }
    }
    let left = Float(0.7 + 1.16 * hash(tree.id, 0, 550))
    let right = Float(0.7 + 1.16 * hash(tree.id, 1, 550))
    prims.append(GP(p: SIMD4(radius, size, slope, taper), q: SIMD2(left, right), thing: index, type: 21))
}
