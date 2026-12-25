import Foundation
import simd

// Built once per stretch from the same seeded bins as the ordinary walk.
// No scene changes are written back into the forest.
final class ChristmasGrove {
    // Adjacent groves share a boundary. These are placement and cache units
    // only. The snow and lights continue across every boundary.
    static func index(at station: Double) -> Int { Int(floor((station - 57) / 24)) }
    static func center(_ index: Int) -> Double { 69 + 24 * Double(index) }
    var guests: [WoodlandGuest] = []
    var tracks: [SnowTrack] = []
    var openings: Set<Int> = []
    var patches: [Int: MushroomPatch] = [:]
    var greenery: [Int: Sprig] = [:]
    var cabin: Cabin?
    var fox: Fox?
    var bear: Grizzly?
    var cable: [Thing] = []
    var meals: [Int: Int] = [:]
    var deer: [Int: Reindeer] = [:]
    var extras: [Thing] = []
    var lights: [Int: [GP]] = [:]
    var elves: [Int: Elf] = [:]

    init(forest: Forest, index: Int) {
        let center = Self.center(index)
        let path = forest.path, key = Int(center)
        let bins = Int((center - 12) / 2)...Int((center + 12) / 2)
        let surroundings = ((bins.lowerBound - 6)...bins.upperBound).flatMap { forest.things($0) }
        var items = surroundings.filter { Self.index(at: $0.station) == index }
        func lateral(_ item: Thing) -> Double {
            simd_dot(item.pos - path.point(item.station), path.right(item.station))
        }
        func place(_ item: Thing, at s: Double, side: Double, gap: Double) -> Thing {
            var plant = item
            plant.station = s
            plant.pos = path.point(s) + path.right(s) * side * (path.halfWidth(s) + plant.margin + gap)
            plant.elev = forest.land.height(plant.pos)
            return plant
        }

        // A clear patch at a tree's foot can still be behind a boulder.
        // Test the walker's line of sight to the face or cap as we approach.
        func blocked(_ target: V2, height: Double, from station: Double, ignoring id: Int) -> Bool {
            let eye = path.point(station), eyeHeight = forest.land.height(eye) + 1.62
            let ray = target - eye, length2 = simd_length_squared(ray)
            for item in surroundings where item.id != id && !openings.contains(item.id) {
                let along = simd_dot(item.pos - eye, ray) / length2
                if along < 0 || along > 1.08 { continue }
                let above = eyeHeight + (height - eyeHeight) * along - item.elev
                if above > item.height { continue }
                let radius: Double
                switch item.kind {
                case .giant: radius = 1.4 * item.trunk
                case .fir where item.species != 0: radius = 0.045 * item.height + 0.05
                case .fir: radius = item.crown * max(0.2, 1 - above / item.height)
                default: radius = item.crown
                }
                if simd_distance(eye + ray * along, item.pos) < radius + 0.1 { return true }
            }
            return false
        }

        // Choose independently so two walks don't always pair the same
        // animals and elves. A quiet stretch can still have lights and birds.
        var obstacles = ((bins.lowerBound - 15)...(bins.upperBound + 15)).flatMap { forest.things($0) }.compactMap(Obstacle.init)
        bear = Grizzly.find(index: index, forest: forest, obstacles: obstacles, blocked: blocked)
        if let bear {
            openings.formUnion(bear.gap)
            items.removeAll { bear.gap.contains($0.id) }
        }
        let draw = hash(key, 0, 460)
        let count = bear != nil || draw < 0.18 ? 0 : (draw < 0.66 ? 1 : 2)
        let family = count == 2 && hash(key, 0, 482) < 0.5
        let meeting = center - 3 + 9 * hash(key, 1, 460)
        let bank = hash(key, 2, 460) < 0.5 ? 1.0 : -1.0
        for i in 0..<count {
            let id = -key * 100 - i - 1
            let roll = hash(key, i, 461)
            let parent = family && i == 1 ? deer.values.first : nil
            if family && i == 1 && parent == nil { break }
            let build: Reindeer.Build = family ? (i == 0 ? .cow : .calf) : (hash(key, i, 483) < 0.54 ? .cow : .bull)
            let together = family || i == 0 || hash(key, i, 462) < 0.56
            let side = together ? bank : -bank
            let far = (i == 1 && together) || hash(key, i, 463) < 0.46
            let depth = parent.map { max(1.35, $0.depth - 0.85) } ??
                (far ? 4.2 + 4.1 * hash(key, i, 464) : 1.05 + 1.65 * hash(key, i, 464))
            let preferredS = parent.map { $0.anchor.station + ($0.anchor.station > center + 7 ? -2.1 : 2.1) }
                ?? (meeting + Double(i) * (2.8 + hash(key, i, 465) * 1.5))
            let scale = build.size(hash(key, i, 466))
            var mode: DeerBehavior = roll < 0.36 ? .grazing : (roll < 0.67 && i == 0 ? .crossing : .watching)
            if family && (i == 1 || mode == .crossing) { mode = .watching }
            let direction = mode == .watching && hash(key, i, 467) < 0.58 ? -side : side

            let spot = preferredS

            // For a grazer the anchor is its mushroom. For other animals it
            // is the same point under the nose, without growing a mushroom.
            var candidates = items.filter {
                mode == .grazing && $0.kind == .mushroom && meals[$0.id] == nil &&
                    abs($0.station - spot) < 4.5 && lateral($0) * side > 0.95 &&
                    abs(abs(lateral($0)) - depth) < 2.2
            }
            for attempt in 0..<28 {
                let spread = parent != nil ? 1.1 : (attempt < 14 ? 5.0 : 19.0)
                let s = min(center + 10.5, max(center - 10.5, spot + spread * (hash(id, attempt, 468) - 0.5)))
                var item = Thing(kind: mode == .grazing ? .mushroom : .deer, height: 0.22 + 0.10 * hash(id, attempt, 469),
                                 trunk: 0, crown: 0.15, base: 0, tint: 0.5, id: id)
                let gap = max(path.halfWidth(s) + 0.42, depth + 1.4 * hash(id, attempt, 470) - 0.7)
                let offset = gap + (direction == side ? 0 : 2.36 * scale)
                item.station = s
                item.pos = path.point(s) + path.right(s) * side * offset
                item.elev = forest.land.height(item.pos)
                candidates.append(item)
            }
            func cost(_ item: Thing) -> Double {
                let body = item.pos + path.right(item.station) * direction * (1.24 * scale)
                var cost = 0.3 * abs(item.station - spot) + 0.5 * abs(abs(lateral(item)) - depth)
                if item.id > 0 { cost -= 3.4 }
                let distance = max(10, depth + 6)
                if blocked(body, height: item.elev + 1.05, from: item.station - distance, ignoring: item.id) { cost += 6 }
                if mode == .grazing && blocked(item.pos, height: item.elev + 0.16, from: item.station - distance, ignoring: item.id) { cost += 3 }
                for obstacle in items where obstacle.height > 0.42 && obstacle.id != item.id {
                    let gap = min(simd_distance(item.pos, obstacle.pos), simd_distance(body, obstacle.pos) - 0.6)
                    cost += max(0, min(2.7, obstacle.margin) + 0.34 - gap) * min(4, obstacle.height * 4)
                }
                for other in deer.values {
                    let separation = simd_distance(body, other.restingCenter(path))
                    cost += max(0, (family ? 1.9 : 3.3) - separation) * 12
                    if family { cost += max(0, separation - 3.0) * 8 }
                    if other.behavior == .crossing { cost += max(0, 2.5 - abs(other.anchor.station - item.station)) * 9 }
                }
                return cost
            }
            // Select a starting point together with a clear full-length exit.
            // Do not spawn a trapped animal, even if the verge itself is open.
            let ranked = candidates.map { ($0, cost($0)) }.sorted { $0.1 < $1.1 }
            var selected: (Thing, Escape, Set<Int>)?
            var best = Double.infinity
            for (item, locationCost) in ranked {
                if locationCost >= best { break }
                let origin = item.pos + path.right(item.station) * direction * (1.24 * scale)
                if let parent, simd_distance(origin, parent.route.origin) > 4.4 { continue }
                if let (route, gap, gapCost) = Escape.choose(origin: origin, station: item.station,
                        exit: mode == .crossing ? -side : side, size: scale, path: path, obstacles: obstacles,
                        maxCost: min(24, (best - locationCost) / 2)) {
                    selected = (item, route, gap)
                    best = locationCost + 2 * gapCost
                }
            }
            guard let (anchor, route, gap) = selected else { continue }
            openings.formUnion(gap)
            obstacles.removeAll { gap.contains($0.id) }
            items.removeAll { gap.contains($0.id) }
            let follow = parent.map { anchor.station - $0.anchor.station + $0.departAt - 0.24 }
            let actor = Reindeer(anchor: anchor, id: id - 20, behavior: mode, build: build,
                                 side: direction, bank: side, scale: scale, depth: abs(lateral(anchor)), followAt: follow, route: route)
            deer[actor.id] = actor
            tracks.append(contentsOf: actor.prints(in: forest))
            if mode == .grazing {
                meals[anchor.id] = actor.id
                if anchor.id < 0 { extras.append(anchor) }
            }
        }

        fox = Fox.find(index: index, in: forest, obstacles: obstacles, blocked: blocked)
        if let fox {
            openings.formUnion(fox.gap)
            items.removeAll { fox.gap.contains($0.id) }
        }
        var trees = items.filter { $0.kind == .giant || $0.kind == .fir }
        // In a clearing keep a decorated fir, even when no elf is present.
        if !trees.contains(where: { abs(lateral($0)) - $0.margin < 6 }) {
            let fir = Thing(kind: .fir, height: 4.8, trunk: 0, crown: 1.36, base: 0.36, tint: 0.5, id: -key * 100 - 6)
            for delta in [5.0, -5, 9, -9, 0, 3, -3, 7, -7] {
                let extra = place(fir, at: center + delta, side: -bank, gap: 1.2)
                let wood = Obstacle(extra)!
                if deer.values.contains(where: { $0.route.intersects(wood, size: $0.scale, right: path.right($0.anchor.station)) }) { continue }
                if let bear, bear.route.intersects(wood, size: 1.34 * bear.size, right: path.right(bear.station)) { continue }
                if let fox, wood.intersects(fox.origin, fox.origin + fox.direction * 7.5, padding: 0.25) { continue }
                extras.append(extra)
                trees.append(extra)
                break
            }
        }
        let elfRoll = hash(key, 0, 471)
        let elfCount = bear != nil || elfRoll < 0.16 ? 0 : (elfRoll < 0.5 ? 1 : (elfRoll < 0.76 ? 2 : (elfRoll < 0.95 ? 3 : 4)))
        let litCount = min(trees.count, max(1, Int((Double(trees.count) * 0.28).rounded())))
        var chosen: [Thing] = []
        let groupStation = center - 4 + 10 * hash(key, 1, 471)
        var hidingSpots: [(Thing, Elf, V2, Double)] = []
        if elfCount > 0 {
            for tree in trees where abs(lateral(tree)) - tree.margin < 12 {
                let towardPath = lateral(tree) > 0 ? -1.0 : 1.0
                let wood = tree.species == 0 ? [] : treeFor(tree).wood
                var elf = Elf(tree: tree, side: towardPath, wood: wood)
                let foot = tree.pos + path.right(tree.station) * towardPath * elf.edge
                let offset = simd_distance(foot, path.point(tree.station))
                guard offset > path.halfWidth(tree.station) + 0.43 && offset < 12 else { continue }
                elf.ground = forest.land.height(foot) - tree.elev
                elf.offset = offset
                let face = foot + path.right(tree.station) * towardPath * 0.22
                let from = tree.station - max(elf.hideAt + 3.4, offset * 1.45)
                let obstruction = blocked(face, height: tree.elev + elf.ground + 0.85, from: from, ignoring: tree.id)
                let weight = 0.33 * abs(tree.station - groupStation) + hash(tree.id, 0, 472) + (obstruction ? 6 : 0)
                hidingSpots.append((tree, elf, foot, weight))
            }
        }
        for n in 0..<min(elfCount, litCount) {
            let desired = (n > 0 || hash(key, n, 473) < 0.42) ? 4.5 + hash(key, n, 474) * 5 : 1.9
            let best = hidingSpots.indices.min { a, b in
                let x = hidingSpots[a], y = hidingSpots[b]
                return x.3 + abs(x.1.offset - desired) < y.3 + abs(y.1.offset - desired)
            }
            guard let best else { break }
            let (tree, elf, foot, _) = hidingSpots[best]
            chosen.append(tree)
            elves[tree.id] = elf
            hidingSpots.removeAll { simd_distance(foot, $0.2) < 1.7 }
        }
        func rank(_ tree: Thing) -> Double { hash(tree.id, key, 436) + 0.035 * abs(lateral(tree)) }
        let others = trees.filter { elves[$0.id] == nil }.sorted { rank($0) < rank($1) }
        chosen.append(contentsOf: others.prefix(litCount - chosen.count))
        for tree in chosen {
            let wood = tree.species == 0 ? [] : treeFor(tree).wood
            lights[tree.id] = garland(tree, wood: wood)
        }
        if bear == nil {
            populate(forest: forest, index: index, items: items, trees: trees, lit: chosen, blocked: blocked)
        }
        for guest in guests where !guest.bird { tracks.append(contentsOf: guest.prints(in: forest)) }
        growUnderstory(items: items, trees: trees)
        growPatches(in: forest, index: index, items: items, blocked: blocked)
        if bear == nil { cabin = Cabin.site(in: forest, index: index) }
    }
}

// Meters in the same local plane as the tree branches. Mirror the figure
// across the plant on the opposite verge. The high byte selects the Metal
// shape, leaving the low three bytes for its pigment.
struct Drawing {
    let index: Int32
    var side = 1.0
    var scale = 1.0
    var marks: [GP] = []

    mutating func line(_ a: V2, _ b: V2, _ from: Double, _ to: Double, _ color: Int32) {
        marks.append(GP(p: SIMD4(Float(a.x * side), Float(a.y), Float(b.x * side), Float(b.y)) * Float(scale),
                        q: SIMD2(Float(from * scale), Float(to * scale)), thing: index, type: 0x01000000 | color))
    }

    mutating func shadow(_ c: V2, _ rx: Double, _ ry: Double, _ angle: Double = 0) {
        marks.append(GP(p: SIMD4(Float(c.x * side), Float(c.y), Float(rx), Float(ry)) * Float(scale),
                        q: SIMD2(Float(cos(angle)), Float(side * sin(angle))), thing: index, type: 0x03000000))
    }

    mutating func oval(_ c: V2, _ rx: Double, _ ry: Double, _ color: Int32, _ angle: Double = 0) {
        marks.append(GP(p: SIMD4(Float(c.x * side), Float(c.y), Float(rx), Float(ry)) * Float(scale),
                        q: SIMD2(Float(cos(angle)), Float(side * sin(angle))), thing: index, type: 0x02000000 | color))
    }
}

// The trunk of a pine is the first seven segments. A bare tree forks after
// the second. Redwoods use the same flared profile as the trunk shader.
func trunk(_ tree: Thing, _ wood: [Seg], at h: Double) -> (x: Double, radius: Double) {
    if tree.kind == .giant {
        return (0, tree.trunk * (1 - 0.5 * h / tree.height) * (1 + 0.7 * exp(-h / 1.2)))
    }
    for seg in wood.prefix(tree.species == 1 ? 7 : 2) where h <= seg.b.y {
        let f = (h - seg.a.y) / (seg.b.y - seg.a.y)
        return (seg.a.x + f * (seg.b.x - seg.a.x), seg.ra + f * (seg.rb - seg.ra))
    }
    return (0, 0.1 + tree.height * 0.012)
}

// Match the tier variation in the Metal evergreenBoughs function so the
// garlands sit on the branches and an elf can lean past the lowest tier.
func firTier(_ tree: Thing, _ j: Int) -> (y: Double, radius: Double, height: Double) {
    let count = Double((tree.kind == .giant ? 9 : 8) + (tree.id & 3))
    let f = (Double(j) + 0.55 + (hash(tree.id, j, 600) - 0.5) * 0.4) / count
    let length = tree.height - tree.base
    let radius = tree.crown * pow(1 - f, tree.kind == .giant ? 0.8 : 1) * (0.85 + 0.23 * hash(tree.id, j, 601))
    return (tree.base + f * length, radius, length / count * (1.10 + 0.24 * hash(tree.id, j, 602)))
}

private func garland(_ tree: Thing, wood: [Seg]) -> [GP] {
    var cord = Drawing(index: 0)
    var bulbs: [GP] = []
    let offset = Int(hash(tree.id, 0, 440) * 5)
    func strand(_ points: [V2]) {
        for (a, b) in zip(points, points.dropFirst()) { cord.line(a, b, 0.008, 0.008, 0x293B30) }
        for pt in points {
            let i = bulbs.count
            let phase = Float(6.28 * hash(tree.id, i, 441))
            let pos = SIMD4(Float(pt.x), Float(pt.y - 0.02), 0.038, phase)
            bulbs.append(GP(p: pos, q: SIMD2(Float((i + offset) % 5), 0), type: 16))
        }
    }
    if tree.species == 0 {
        let n = (tree.kind == .giant ? 9 : 8) + (tree.id & 3)
        for j in stride(from: 0, to: n, by: tree.height < 7 ? 2 : 1) {
            let tier = firTier(tree, j)
            let y = tier.y, r = tier.radius * 0.84
            let count = max(1, Int((2 * r / 0.43).rounded()))
            let sag = min(0.25, r * 0.18)
            strand((0...count).map { i in
                let x = 2 * Double(i) / Double(count) - 1
                return V2(r * x, y - sag * (1 - x * x) + 0.06 * x)
            })
        }
    }
    if tree.kind == .giant || tree.species > 0 {
        // Carry the wrap all the way to the first redwood bough, including
        // on the tallest trees. The tier lights above continue to the tip.
        let top = tree.kind == .giant ? firTier(tree, 0).y : wood[tree.species == 1 ? 6 : 1].b.y
        // Stunted trees at the treeline can fork below the usual first wrap.
        for y in stride(from: min(0.74, top * 0.55), to: top - 0.12, by: 0.72) {
            let count = max(1, Int((trunk(tree, wood, at: y).radius * 2 / 0.34).rounded()))
            strand((0...count).map { i in
                let x = 2 * Double(i) / Double(count) - 1
                let h = y + 0.18 * x - 0.06 * (1 - x * x)
                let taper = trunk(tree, wood, at: h)
                return V2(taper.x + taper.radius * x * 0.92, h)
            })
        }
        // Trace a handful of the thicker limbs above the fork.
        for branch in wood.dropFirst(tree.species == 1 ? 7 : 2).filter({ $0.ra > 0.09 }).prefix(10) {
            let count = Int(simd_distance(branch.a, branch.b) / 0.48)
            if count > 0 {
                let offset = branch.b - branch.a
                strand((0...count).map { i in
                    let f = (Double(i) + 0.2) / (Double(count) + 0.4)
                    return branch.a + offset * f
                })
            }
        }
    }
    return cord.marks + bulbs
}

struct Elf {
    let side, edge, phase, hideAt, retreat: Double
    var offset = 0.0
    var ground = 0.0

    init(tree: Thing, side: Double, wood: [Seg]) {
        self.side = side
        phase = hash(tree.id, 2, 443) * 6.28
        hideAt = 2.6 + 8.5 * hash(tree.id, 0, 475)
        retreat = 0.72 + 1.08 * hash(tree.id, 1, 475)
        let stem = trunk(tree, wood, at: 0.88)
        if tree.kind == .fir && tree.species == 0 {
            // Use the actual width around eye level. The first branches of
            // two equal-height firs can differ by more than an elf's width.
            var reach = 0.0
            for j in 0..<(8 + (tree.id & 3)) {
                let tier = firTier(tree, j)
                let y = (0.86 - tier.y) / tier.height
                if y < -0.68 { break }
                if y < 0.33 { reach = max(reach, 1.08 * tier.radius) }
            }
            edge = reach > 0 ? reach : tree.crown * 0.84
        } else {
            edge = stem.radius + side * stem.x
        }
    }

    func draw(distance: Double, time: Double, index: Int32, into prims: inout [GP]) {
        // Lean around the trunk as the walker approaches, then duck back.
        let emerge = max(hideAt + 4.4, 12.0 + offset * 0.63) + phase * 0.42
        let peek = smooth(emerge + 3.2, emerge, distance) * smooth(hideAt, hideAt + retreat, distance)
        guard peek > 0 else { return }
        var d = Drawing(index: index, side: side)
        let red: Int32 = phase < 1.5 ? 0x9D2634 : 0xC42F2E, cream: Int32 = 0xFFF1CD
        let green: Int32 = phase < 2.6 ? 0x14715F : 0x126349
        let skin: Int32 = 0xEEB17C, ink: Int32 = 0x31201C
        let sway = 0.016 * sin(time * 1.65 + phase)
        let foot = V2(edge - 0.24 + 0.19 * peek, ground + 0.06)
        let hip = foot + V2(0.065 * peek, 0.23)
        let head = V2(edge - 0.31 + 0.53 * peek + sway, ground + 0.69 + 0.17 * peek + sway)
        let chest = head + V2(-0.08, -0.24)
        d.shadow(foot + V2(0, -0.054), 0.22, 0.045)
        d.line(foot, hip, 0.046, 0.056, red)
        d.oval(foot + V2(0.036, 0), 0.106, 0.059, ink, 0.12)
        d.line(hip, chest, 0.17, 0.12, green)
        d.line(hip + V2(-0.12, 0.06), hip + V2(0.14, 0.09), 0.033, 0.032, ink)
        d.oval(hip + V2(0.09, 0.084), 0.043, 0.039, 0xFFC653)
        d.line(chest, chest + V2(0.16, -0.14), 0.076, 0.056, 0x21845A)
        d.oval(chest + V2(0.165, -0.14), 0.061, 0.048, cream, 0.19)
        d.oval(chest + V2(0.17, -0.2), 0.069, 0.078, red, 0.25)
        d.line(chest + V2(-0.07, 0.05), chest + V2(0.14, 0.09), 0.066, 0.057, red)
        d.oval(head + V2(-0.035, 0.006), 0.205, 0.194, 0x7C3B1D)
        d.line(head + V2(0.13, -0.03), head + V2(0.274, 0.086), 0.063, 0.005, skin)
        d.oval(head, 0.178, 0.17, skin, 0.24)
        d.oval(head + V2(0.09, -0.059), 0.048, 0.03, 0xDE7650)
        let blink = sin(time * 1.48 + phase) > 0.992
        for x in [-0.083, 0.04] {
            d.oval(head + V2(x, x * 0.19 + 0.006), 0.018, blink ? 0.005 : 0.029, ink)
        }
        d.oval(head + V2(-0.035, -0.036), 0.032, 0.028, 0xE69157)
        d.line(head + V2(-0.045, -0.095), head + V2(0.02, -0.087), 0.009, 0.011, 0x74311F)
        let tip = head + V2(0.22 + sway, 0.33)
        d.line(head + V2(0, 0.17), head + V2(0.092, 0.408), 0.185, 0.068, red)
        d.line(head + V2(0.092, 0.408), tip, 0.068, 0.013, red)
        d.oval(tip, 0.063, 0.065, 0xFFCF68)
        d.line(head + V2(-0.18, 0.075), head + V2(0.146, 0.149), 0.056, 0.053, cream)
        prims.append(contentsOf: d.marks)
    }
}

// Phase is driven by approach distance. The mushroom remains intact until
// the muzzle lands and cannot regrow when the scene pauses or changes looks.
struct Grazing {
    let lower, remaining, chew: Double

    init(distance: Double) {
        lower = smooth(10.8, 9.15, distance) * smooth(7.05, 8.44, distance)
        remaining = 1 - smooth(9.08, 8.51, distance)
        chew = smooth(8.6, 8.1, distance) * smooth(4.2, 5.7, distance)
    }
}

enum DeerBehavior { case grazing, watching, crossing }

struct Reindeer {
    enum Build: CaseIterable {
        case bull, cow, calf
        func size(_ variation: Double) -> Double {
            switch self {
            case .bull: return 1.03 + 0.14 * variation
            case .cow: return 0.83 + 0.15 * variation
            case .calf: return 0.56 + 0.13 * variation
            }
        }
    }
    let anchor: Thing
    let id: Int
    let behavior: DeerBehavior
    let build: Build
    let side, bank, scale, depth: Double
    let followAt: Double?
    let route: Escape
    var antlerSize: Double {
        switch build {
        case .bull: return 0.94 + 0.18 * hash(id, 0, 484)
        case .cow: return 0.49 + 0.28 * hash(id, 0, 484)
        case .calf: return 0
        }
    }
    var speed: Double { (behavior == .crossing ? 1.28 : 0.91) + 0.28 * hash(id, 2, 477) }
    var exitBank: Double { behavior == .crossing ? -bank : bank }
    var turnDelay: Double { side == exitBank ? 1.55 : 0 }

    // Derive each encounter from distance walked. Peers pick different times,
    // and a paused walk freezes legs, head, antlers and the meal together.
    var biteAt: Double { max(10.7 + 2.6 * hash(id, 0, 477), depth + 5.9) }
    var departAt: Double {
        if let followAt { return max(6.2, followAt) }
        switch behavior {
        case .grazing: return biteAt - 2.4
        case .watching: return max(7.7 + 4.6 * hash(id, 1, 477), depth + 4)
        case .crossing: return 12.5 + 3.9 * hash(id, 1, 477)
        }
    }

    func graze(_ distance: Double) -> Grazing {
        Grazing(distance: behavior == .grazing ? distance - biteAt + 8.8 : 20)
    }

    func restingCenter(_ path: Path) -> V2 {
        anchor.pos + path.right(anchor.station) * side * (1.24 * scale)
    }

    struct Motion {
        let facing, profile, distance, strideWeight: Double
    }

    func motion(_ distance: Double) -> Motion {
        let seconds = max(0, (departAt - distance) / walkSpeed)
        let exit = exitBank
        // Face away from the walker first if we are looking toward the path.
        // The body's axis foreshortens through a rear view instead of flipping.
        let turning = side == exit
        let turn = turning ? smooth(0, 1.55, seconds) : 0
        let profile = cos(Double.pi * turn)
        let t = max(0, seconds - turnDelay)
        let travel = speed * (t < 0.8 ? t * t / 1.6 : t - 0.4)
        let direction = profile > 0 ? side : -side
        return Motion(facing: direction, profile: abs(profile), distance: min(route.length, travel),
                      strideWeight: smooth(0, 0.67, t))
    }

    func pose(in forest: Forest, walker: Double) -> Thing {
        let m = motion(anchor.station - walker)
        let right = forest.path.right(anchor.station)
        let center = route.origin + route.direction * m.distance
        let pos = center - right * m.facing * (1.24 * scale * m.profile)
        let ground = forest.land.height(pos)
        let hoof = pos + right * m.facing * (1.8 * scale * m.profile)
        let rise = (forest.land.height(hoof) - ground) / (1.8 * scale)
        return Thing(kind: .deer, height: anchor.height, trunk: 0, crown: 2.3, base: rise, tint: smooth(route.length, route.length - 2.5, m.distance),
                     id: id, pos: pos, elev: ground, station: anchor.station)
    }

    func draw(pose: Thing, distance: Double, time: Double, index: Int32, into prims: inout [GP]) {
        let graze = graze(distance), move = motion(distance)
        var d = Drawing(index: index, side: move.facing, scale: scale)
        let fur: Int32 = build == .calf ? 0xB67543 : (hash(id, 0, 478) < 0.5 ? 0x935533 : 0x855034)
        let dark: Int32 = 0x512F23, cream: Int32 = 0xF1DABD, hoof: Int32 = 0x281E1B
        let phase = time + hash(id, 0, 448) * 6.28
        let walking = move.strideWeight
        let stepPhase = move.distance / (1.14 * scale)
        let breath = 0.012 * sin(phase * 1.7) + 0.024 * walking * sin(stepPhase * 4 * .pi)
        let slope = min(0.34, max(-0.34, pose.base))
        let profile = move.profile
        let yaw = sqrt(max(0,1-profile*profile))
        let halfTurn = smooth(0.0,turnDelay > 0 ? turnDelay : 1,(departAt-distance)/walkSpeed)
        let turning = turnDelay == 0 ? 0 : sin(.pi * halfTurn)
        func point(_ x: Double, _ y: Double) -> V2 { V2(x * profile, y + x * slope) }
        func leg(_ x: Double, _ step: Double, rear: Bool, near: Bool) {
            // A four-beat walk. During stance, a hoof moves back through the
            // local frame at the animal's speed. Lift only on the return stroke.
            let cycle = stepPhase + (rear ? 0.26 : 0) + (near ? 0 : 0.5)
            let u = cycle - floor(cycle), lift = max(0, (u - 0.62) / 0.38)
            let reach = 1.14 * (u - 0.31 - smooth(0.62, 1, u))
            let stride = step + walking * (reach - step)
            var height = 0.16 * pow(sin(.pi * lift),2) * walking
            var footX = (x + stride)*profile
            // Follow the same physical hoof across the swap of near and far
            // sides. Hold it in world space between four short pivot steps.
            if turning > 0.000001 {
                let orientation = side*move.facing
                let startsNear = near == (orientation > 0)
                let offset = (rear ? 0.25 : 0.0) + (startsNear ? 0.0 : 0.5)
                let beat = min(3.42,max(0,4.17*halfTurn - offset))
                let i = floor(beat)
                let swing = min(1,(beat-i)/0.42)
                func placement(_ n:Double) -> Double {
                    let a = n / 4.0, theta = a * .pi
                    let nearX = rear ? 1.607 : 0.874
                    let farX = rear ? 1.910 : 0.656
                    let ratio = startsNear ? a : 1-a
                    let fore = nearX + ratio * (farX - nearX) - 1.24
                    let across = (startsNear ? 1.0:-1.0) * (rear ? 0.19:0.103)
                    return fore*cos(theta) + across*sin(theta)
                }
                let planted = placement(i)
                let advance = (placement(i+1)-planted)*smooth(0,1,swing)
                footX = 1.24*profile + orientation*(planted + advance)
                height += 0.124 * pow(sin(.pi*swing),2)
            }
            let stagger = V2((near ? 0.17 : -0.17) * yaw, 0)
            let joint = point(x + (rear ? -0.08 : 0) + stride * 0.2, 0.7 + height * 0.2) + stagger
            var hock = point(x + (rear ? 0.155 : -0.018) + stride * 0.35, 0.45 + height * 0.55) + stagger
            hock.x += 0.40*(footX - (x + stride)*profile - stagger.x)
            let ground = (x+stride)*slope + (rear ? 0:0.047*yaw)
            let foot = V2(footX,0.055+height+ground)
            let fetlock = foot + V2(0.048 * profile, 0.085)
            d.shadow(V2(footX,ground), 0.19, 0.041, atan(slope))
            d.line(point(x, 0.99), joint, rear ? 0.175 : 0.112, 0.08, near ? fur : dark)
            d.line(joint, hock, 0.083, 0.05, near ? 0x79452C : dark)
            d.line(hock, fetlock, 0.047, 0.034, near ? dark : 0x39251E)
            d.line(fetlock, foot, 0.047, 0.044, near ? cream : 0xBA9068)
            d.oval(foot + V2(-0.021*profile, -0.012), 0.081, 0.044, hoof, 0.13*profile + slope)
        }
        // Stagger the far pair, weight on the front legs during the bite.
        d.shadow(point(1.26, 0.005), 0.43 + 0.69 * profile, 0.086, atan(slope))
        leg(0.83, -0.174, rear: false, near: false)
        leg(1.68, 0.23, rear: true, near: false)
        let angle = atan(slope), body = point(1.24, 1.04 + breath)
        let shoulder = point(0.72, 1.065 + breath - 0.064 * graze.lower)
        d.oval(body + V2(0.01, -0.10), 0.26 + 0.43 * profile, 0.276, 0xCFAB79, angle)
        d.oval(body, 0.31 + 0.452 * profile, build == .bull ? 0.37 : 0.31, fur, angle)
        d.oval(body + V2(0.025, 0.15), 0.24 + 0.40 * profile, 0.183, 0x71402A, angle)
        d.oval(point(1.81, 1.12), 0.213, 0.259, cream, angle)
        d.oval(point(2.003, 1.21), 0.165, 0.079, 0xE3C499, -0.38 + 0.12 * sin(phase * 2.5))
        leg(1.72, -0.113, rear: true, near: true)
        leg(0.81, 0.064, rear: false, near: true)
        d.oval(point(1.655, 1.025), 0.255, 0.316, 0x935533, angle - 0.22)
        for i in 0..<17 {
            let x = 0.94 + 0.042 * Double(i)
            let start = point(x, 1.185 + breath + 0.021 * sin(x * 13))
            d.line(start, start + V2(0.032, -0.04 - 0.062 * hash(id, i, 450)), 0.021, 0.003, 0x794428)
        }
        d.oval(shoulder, build == .bull ? 0.303 : 0.248, build == .bull ? 0.38 : 0.308, 0xA56B41, -0.19 + angle)

        // Articulate the head around the poll. The antlers, ears, muzzle and
        // jaw share the same rotating axes, with the nose aimed at the cap.

        let chew = graze.chew * (0.5 + 0.5 * sin(phase * 8.4))
        let glance = (1 - graze.lower) * (0.13 * sin(phase * 0.88) + 0.07 * sin(phase * 1.56))
        let pitch = 0.235 + glance + graze.lower * 0.85 + breath + 0.042 * chew
        let forward = V2(-cos(pitch), -sin(pitch)), up = V2(-sin(pitch), cos(pitch))
        let mouth = V2(0, 0.095 + anchor.height * graze.remaining / scale)
        let raised = point(0.40, 1.55 + 1.8 * breath - 0.38 * glance + 0.074*turning)
        let lowered = mouth - forward * 0.40
        let arc = sin(Double.pi * graze.lower)
        let head = raised + (lowered - raised) * graze.lower + V2(-0.23 * arc, 0.055 * arc)
        func at(_ x: Double, _ y: Double) -> V2 {
            let v = forward * x + up * y
            return head + V2(v.x * profile,v.y)
        }
        let neck = head - shoulder
        let ruff = shoulder + neck * 0.34 + V2(-0.064 * profile, -0.04)
        d.line(shoulder, ruff, 0.244, 0.23, 0xBA8A59)
        d.line(ruff, head, 0.223, 0.126, 0xD9B989)
        d.line(ruff + V2(-0.115, -0.009), at(-0.018, -0.093), 0.124, 0.064, cream)
        for i in 0..<6 {
            let p = ruff + V2(-0.175 + Double(i) * 0.037, 0)
            d.line(p, p + V2(0.021, -0.16 - 0.06 * hash(id, i, 449)), 0.046, 0.006, cream)
        }
        d.line(shoulder + V2(0.03, 0.112), at(-0.06, 0.075), 0.137, 0.081, 0x945831)

        // Two swept beams with asymmetrical brow tines and pale tips.
        func antler(_ shift: Double, _ scale: Double, _ color: Int32) {
            func horn(_ x: Double, _ y: Double) -> V2 {
                let across = (shift > 0 ? -1.0:1.0) * (0.062 + (y*0.47-x*0.48)*scale) * yaw
                return at(shift + x * scale,0.078 + y * scale) + V2(across,0)
            }
            let base = horn(0, 0), bend = horn(-0.20, 0.24), beam = horn(-0.29, 0.47)
            d.line(base, bend, 0.038, 0.028, color)
            d.line(bend, beam, 0.03, 0.024, color)
            d.line(beam, horn(-0.23, 0.636), 0.026, 0.009, color)
            d.line(horn(-0.073, 0.09), horn(0.094, 0.194), 0.025, 0.016, color)
            d.line(horn(0.094, 0.194), horn(0.105, 0.31), 0.017, 0.005, color)
            d.line(bend, horn(-0.063, 0.404), 0.024, 0.012, color)
            d.line(horn(-0.063, 0.404), horn(-0.075, 0.515), 0.012, 0.005, 0xE0B878)
            d.line(beam, horn(-0.416, 0.56), 0.023, 0.006, color)
            d.line(horn(-0.23, 0.636), horn(-0.19, 0.675), 0.011, 0.004, 0xF5D69C)
        }
        if antlerSize > 0 {
            let shade=smooth(0.53,0.98,yaw)
            func blendRack(_ from:Int32) -> Int32 {
                var out:Int32 = 0
                for shift in [0,8,16] {
                    let base=(from >> shift) & 255
                    let to=(0x94653C >> shift) & 255
                    let channel=Double(base)+(Double(to)-Double(base))*shade
                    out |= Int32(channel.rounded()) << shift
                }
                return out
            }
            antler(0.11, (0.83+0.17*yaw) * antlerSize, blendRack(0x754528))
            antler(-0.06, antlerSize, blendRack(0xB27E46))
        }
        let ear = at(-0.31, 0.196 + sin(phase * 2.47) * 0.026) + V2(0.29*yaw,0)
        let ear2 = at(-0.18,0.21) - V2(0.29*yaw,0)
        d.line(at(-0.056,0.078),ear2,0.071,0.012,dark)
        d.line(at(-0.096,0.10),ear2,0.042,0.005,0xD8A67D)
        d.line(at(-0.076, 0.055), ear, 0.088, 0.016, dark)
        d.line(at(-0.127, 0.082), ear, 0.049, 0.009, 0xD8A67D)
        d.oval(head, build == .calf ? 0.25 : 0.217, build == .calf ? 0.19 : 0.165, fur, pitch)
        let features = smooth(0.18,0.82,profile)
        let frontStart = d.marks.count
        d.line(at(0.10, -0.085), at(0.355, -0.082 - 0.023 * chew), 0.084, 0.044, cream)
        d.line(at(0.087, 0.008), at(0.36, -0.002), 0.121, 0.077, 0xB67C49)
        d.oval(at(0.115, 0.028), 0.082, 0.059, 0xE0BF8A, pitch + 0.18)
        d.oval(at(0.12, 0.034), 0.031, 0.022, 0x221C17, 0.18 + pitch)
        d.oval(at(0.13, 0.043), 0.008, 0.008, 0xFFEDCE)
        d.oval(at(0.403, 0.003), 0.068, 0.061, hoof, pitch)
        d.oval(at(0.421, 0.031), 0.021, 0.011, 0xA59182, pitch)
        d.line(at(0.276, -0.075), at(0.399, -0.061), 0.011, 0.009, dark)
        // Keep the rack, poll and ears on one continuous arc. Conceal
        // the muzzle and eye behind the far cheek as the animal turns.
        for j in frontStart..<d.marks.count {
            if (d.marks[j].type >> 24) & 3 == 1 {
                d.marks[j].q *= Float(features)
            } else {
                d.marks[j].p.z *= Float(features)
                d.marks[j].p.w *= Float(features)
            }
        }
        if features == 0 { d.marks.removeSubrange(frontStart...) }
        if profile < 0.97 {
            let away = smooth(0.97,0.22,profile)
            let nape = head - V2(0.014*profile,0.142)
            d.oval(nape,0.152*away,0.175*away,0x885536)
            let rump = point(1.69,1.057)
            d.oval(rump,0.335*away,0.308*away,fur)
            d.oval(rump+V2(.init(0.034)*profile,0.006),0.243*away,0.185*away,0xC09863)
            d.oval(rump+V2(0,0.074),0.095*away,0.165*away,cream)
        }
        if profile > 0.65 {
            // The nostril follows the complete head animation, even mid-bite.
            let period = 3.1 + 1.45 * hash(id, 2, 484)
            let exhale = phase.truncatingRemainder(dividingBy: period)
            for n in 0..<4 {
                let age = exhale - Double(n) * 0.105
                guard age > 0 && age < 1.65 else { continue }
                let opacity = smooth(0, 0.16, age) * smooth(1.65, 0.28, age) * smooth(0.65, 0.82, profile)
                let puff = at(0.45, 0.024) + V2(-0.39 * age, 0.22 * age * age + 0.04 * sin(7 * age))
                d.mist(puff, radius: 0.096 + 0.225 * age, opacity: opacity * 0.57)
            }
        }
        prims.append(contentsOf:d.marks)
    }
}



func checkChristmas() {
    let forest = Forest()
    var kinds = Set<DeerBehavior>(), fauna = Set<WoodlandGuest.Species>()
    var groups = Set<Int>(), hiding = Set<Int>()
    var plantCount: [WinterPlant: Int] = [:]
    var trees = 0, lights = 0, camps = 0, cables = 0, distant = 0, giants = 0
    var earliest = 0.0, latest = 20.0
    var birds = 0, squirrels = 0, foxes = 0, cabins = 0, calves = 0, routes = 0
    var clusters = 0, stems = 0, crossings = 0, prints = 0, bears = 0
    var builds = Set<Reindeer.Build>(), caps = Set<Cap>()
    let report = CommandLine.arguments.contains("--encounters")
    for i in 0..<100 {
        let center = ChristmasGrove.center(i)
        precondition(ChristmasGrove.index(at: center - 12) == i && ChristmasGrove.index(at: center + 12) == i + 1)
        let active = forest.christmasGroves(around: center)
        let grove = active[i]!
        precondition(forest.christmasGroves(around: center + 13)[i + 1] === active[i + 1])
        precondition(active.count <= 9)
        let bins = Int((center - 12) / 2)...Int((center + 12) / 2)
        let items = bins.flatMap { forest.things($0) }.filter { ChristmasGrove.index(at: $0.station) == i && !grove.openings.contains($0.id) } + grove.extras
        let trunks = items.filter { $0.kind == .fir || $0.kind == .giant }
        for item in items {
            let sprig = grove.greenery[item.id]
            if item.kind == .fern { precondition(sprig != nil) }
            guard let sprig else { continue }
            precondition(!sprig.marks.isEmpty)
            if sprig.plant == .mistletoe { precondition(item.kind == .fir && item.species >= 2) }
            else { precondition(item.kind == .fern) }
            plantCount[sprig.plant, default: 0] += 1
            let offset = simd_distance(item.pos, forest.path.point(item.station))
            if report && offset < 4 && i <= 35 {
                let distance = sprig.plant == .mistletoe ? 8.5 : 4.1
                print("  \(sprig.plant) offset=\(Int(offset)) t=\(Int((item.station - 60 - distance) / walkSpeed))")
            }
        }
        let lit = Set(grove.lights.keys)
        precondition(!lit.isEmpty && lit.isSubset(of: Set(trunks.map { $0.id })))
        precondition(grove.lights.values.allSatisfy { $0.contains { $0.type == 16 } })
        precondition(Set(grove.elves.keys).isSubset(of: lit))
        for tree in trunks where tree.kind == .giant && lit.contains(tree.id) {
            let last = grove.lights[tree.id]!.filter { $0.type == 16 }.map { $0.p.y }.max()!
            precondition(Double(last) > tree.height * 0.9, "unfinished redwood")
            giants += 1
        }
        for elf in grove.elves.values {
            earliest = max(earliest, elf.hideAt)
            latest = min(latest, elf.hideAt)
            if elf.offset > 4 { distant += 1 }
        }
        let obstacles = ((bins.lowerBound - 15)...(bins.upperBound + 15)).flatMap { forest.things($0) }.compactMap(Obstacle.init) + grove.extras.compactMap(Obstacle.init)
        if let bear = grove.bear {
            bears += 1
            precondition(grove.deer.isEmpty && grove.elves.isEmpty && grove.fox == nil && grove.guests.isEmpty)
            precondition(!grove.extras.contains { $0.kind == .camp })
            let right = forest.path.right(bear.station)
            precondition(!obstacles.contains { !grove.openings.contains($0.id) &&
                bear.route.intersects($0, size: bear.size * 1.34, right: right) })
            let start = bear.station - bear.departAt
            let before = bear.pose(in: forest, walker: start - 1)!
            let after = bear.pose(in: forest, walker: start + 2 * walkSpeed)!
            precondition(simd_distance(before.pos, bear.route.origin) < 0.001 && before.height > 1.8)
            precondition(simd_dot(after.pos - before.pos, right) * before.trunk > 5.5)
            precondition(bear.pose(in: forest, walker: bear.station) == nil)
            if report { print("grizzly \(i) look=\((start - 60) / walkSpeed - 1.4) flee=\((start - 60) / walkSpeed)") }
        }
        for actor in grove.deer.values {
            kinds.insert(actor.behavior)
            builds.insert(actor.build)
            let right = forest.path.right(actor.anchor.station)
            precondition(!obstacles.contains { !grove.openings.contains($0.id) && actor.route.intersects($0, size: actor.scale, right: right) })
            routes += 1
            if actor.build == .calf {
                precondition(actor.antlerSize == 0 && grove.deer.values.contains { $0.build == .cow && $0.scale > actor.scale })
                calves += 1
            }
            for tick in 0..<70 {
                let m = actor.motion(actor.departAt - walkSpeed * Double(tick) * 0.1)
                if m.distance > 0 {
                    precondition(-m.facing * simd_dot(actor.route.direction, right) > 0.8 && m.profile > 0.999)
                }
            }
            let first = actor.pose(in: forest, walker: actor.anchor.station - actor.departAt - 1)
            let moved = actor.pose(in: forest, walker: actor.anchor.station - 1.5)
            let away = simd_distance(moved.pos, forest.path.point(actor.anchor.station))
            precondition(away > 5 && simd_distance(first.pos, moved.pos) > 4, "deer did not retreat")
            precondition(simd_distance(first.pos, actor.anchor.pos) < 0.001)
            if actor.behavior == .grazing {
                precondition(grove.meals[actor.anchor.id] == actor.id)
                precondition(items.filter { $0.id == actor.anchor.id }.count == 1)
                precondition(actor.graze(actor.biteAt).lower == 1)
                precondition(actor.graze(actor.departAt).remaining == 0)
                precondition(actor.graze(24).remaining == 1)
            } else {
                precondition(!grove.meals.values.contains(actor.id))
                if actor.behavior == .crossing {
                    crossings += 1
                    let travel = actor.motion(1.5)
                    precondition(actor.bank * simd_dot(actor.route.direction, forest.path.right(actor.anchor.station)) * travel.distance < -actor.depth - 2.4)
                }
            }
            if report && i < 30 {
                let event = actor.behavior == .grazing ? actor.biteAt : actor.departAt - 1.6
                print("  \(actor.build) \(actor.behavior) t=\(Int((actor.anchor.station - 60 - event) / walkSpeed)) depart=\(Int((actor.anchor.station - 60 - actor.departAt) / walkSpeed))")
            }
        }
        for mark in grove.tracks {
            precondition(mark.strength(at: mark.born - 1) == 0 && mark.strength(at: mark.born + walkSpeed) > 0.99)
            precondition(mark.strength(at: mark.born + 37 * walkSpeed) == 0)
            prints += 1
        }
        for root in items where root.kind == .mushroom {
            let patch = grove.patches[root.id]!
            precondition((2...7).contains(patch.neighbours.count))
            precondition(patch.neighbours.allSatisfy { $0.species == patch.cap.rawValue && simd_distance($0.pos, root.pos) < 0.84 })
            precondition(patch.neighbours[0].height < root.height)
            if grove.meals[root.id] != nil { precondition(patch.cap == .bolete) }
            caps.insert(patch.cap)
            clusters += 1
            stems += patch.neighbours.count + 1
            if report && i < 8 && simd_distance(root.pos, forest.path.point(root.station)) < 2.5 {
                print("  \(patch.cap) count=\(patch.neighbours.count + 1) t=\(Int((root.station - 64.6) / walkSpeed))")
            }
        }
        if let fox = grove.fox {
            foxes += 1
            precondition(fox.pose(in: forest, walker: fox.station - 11) != nil)
            precondition(fox.pose(in: forest, walker: fox.station - 5) == nil)
            if report { print("fox t=\(Int((fox.station - 69) / walkSpeed))") }
        }
        if let cabin = grove.cabin {
            cabins += 1
            let house = cabin.item
            for s in stride(from: house.station - 36, to: house.station + 36, by: 1) {
                precondition(simd_distance(forest.path.point(s), house.pos) >= 12)
            }
            if report { print("cabin t=\(Int((house.station - 86) / walkSpeed))") }
        }
        for node in grove.cable {
            precondition(ChristmasGrove.index(at: node.station) == i)
            precondition(node.elev.isFinite && node.elev > forest.land.height(node.pos))
        }
        let camp = grove.extras.first { $0.kind == .camp }
        if let camp {
            precondition(simd_distance(forest.path.point(camp.station), camp.pos) > 2.9)
            camps += 1
        }
        if !grove.cable.isEmpty { cables += 1 }
        for guest in grove.guests {
            fauna.insert(guest.species)
            if guest.bird { birds += 1 }
            if guest.species == .squirrel { squirrels += 1 }
            precondition(guest.pose(in: forest, walker: guest.anchor.station - 15) != nil)
            precondition(guest.pose(in: forest, walker: guest.anchor.station) == nil)
            let start = guest.anchor.station - guest.distance
            let moving = guest.pose(in: forest, walker: start + walkSpeed)!
            let travel = simd_dot(moving.pos - guest.anchor.pos, forest.path.right(guest.anchor.station)) * guest.side
            precondition(guest.bird ? travel < -1 && moving.elev > guest.anchor.elev : travel > 1)
            if report && i < 30 { print("  \(guest.species) moves at t=\(Int((start - 60) / walkSpeed))") }
        }
        if report && (i < 30 || camp != nil) {
            let seen = (camp?.station ?? center) - 60 - 7
            let list = grove.guests.map { String(describing: $0.species) }.joined(separator: ",")
            print("grove \(i) t=\(Int(seen / walkSpeed)) elves=\(grove.elves.count) \(list) \(camp != nil ? "camp" : "") \(!grove.cable.isEmpty ? "string" : "")")
        }
        groups.insert(grove.deer.count)
        hiding.insert(grove.elves.count)
        lights += lit.count
        trees += trunks.count
    }
    precondition(kinds.count == 3 && groups == [0, 1, 2] && hiding.contains(0) && (hiding.max() ?? 0) >= 3)
    precondition(earliest - latest > 5 && distant > 0)
    precondition(fauna.count == WoodlandGuest.Species.allCases.count && cables > 0)
    precondition(caps.count == Cap.allCases.count && builds.count == Reindeer.Build.allCases.count)
    for plant in [WinterPlant.seedHead, .bearberry, .salal, .snowberry] { precondition(plantCount[plant] != nil) }
    print(WinterPlant.allCases.compactMap { p in plantCount[p].map { "\($0) \(p)" } }.joined(separator: ", "))
    precondition(bears <= 3)
    print("\(bears) woodland bears")
    precondition(foxes > 0 && foxes <= 15 && cabins > 0 && cabins <= 20)
    print("\(birds) birds, \(squirrels) squirrels, \(foxes) foxes, \(cabins) cabins, \(routes) deer, \(calves) calves, \(crossings) crossings, \(clusters) patches, \(stems) mushrooms, \(prints) tracks")
    print("100 groves, \(lights)/\(trees) lit, \(giants) redwoods, \(cables) strings, \(camps) camps, \(distant) distant elves, \(kinds.count) deer behaviors, \(fauna.count) small species")
}
