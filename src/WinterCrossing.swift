import Foundation
import simd

// The raw values are the deck materials in crossingColour. Each group of
// seven has two different runs of short crossings and one wide channel.
enum BridgeStyle: Int, CaseIterable {
    case timber, stone, concrete, suspension
}

private func bridgeStyle(_ k: Int) -> BridgeStyle {
    let slot = k + Int(7 * hash(409, 1, 855))
    if slot % 7 == 6 { return .suspension }
    let group = slot / 7, i = slot % 7
    let first = Int(3 * hash(group, 2, 855))
    let direction = hash(group, 3, 855) < 0.5 ? 1 : 2
    let order = [0, 1, 2, 1, 0, 2]
    return BridgeStyle(rawValue: (first + direction * order[i]) % 3)!
}

// One bridge per ten minutes of walking. The first one is near the start.
// Everything here uses metres in a frame fixed to the crossing, so the
// banks, skates, posts and camera all agree even on a turning trail.
struct WinterCrossing {
    static let interval = 240.0
    static let first = 102.0
    let style: BridgeStyle
    let span, halfWidth, rise: Double // half-length, half-width, signed arch
    let sections: Int
    var rail: Double { halfWidth - 0.1 }
    static func number(near s: Double) -> Int {
        max(0, Int(((s - first) / interval).rounded()))
    }

    let number: Int
    // The larger terrain blend on a fishing river eases back into the
    // mountain independently of the bends in the water's edge.
    var extent: Double { fishing ? 44 : 35 }
    let station, ice, width, bend: Double
    let center, right, forward: V2
    let skaters: Int
    private(set) var shrubs: [Thing] = []
    private(set) var bankside: [Int: Sprig] = [:]

    init(_ k: Int, path: Path, land: Land) {
        number = k
        let target = Self.first + Self.interval * Double(k)
        // Prefer a gentle approach and banks of similar height. Keep the
        // interval bounded even on the high mountain shoulder.
        func cost(_ s: Double) -> Double {
            let p = path.point(s), r = path.right(s)
            let climb = abs(land.height(path.point(s - 6)) - land.height(path.point(s + 6)))
            let tilt = abs(land.height(p - r * 7) - land.height(p + r * 7))
            let turn = abs(path.heading(s + 5) - path.heading(s - 5))
            return climb + tilt * 0.65 + 1.6 * turn + hash(k, Int(s), 850) * 0.32
        }
        let sites = stride(from: target - 12, through: target + 12, by: 2).map { ($0, cost($0)) }
        station = sites.min { $0.1 < $1.1 }!.0
        center = path.point(station)
        right = path.right(station)
        forward = V2(-right.y, right.x)
        ice = land.height(center) - 0.45
        style = bridgeStyle(k)
        let long = style == .suspension
        span = long ? 7.65 + 1.45 * hash(k, 4, 851) : 3.96 + 1.33 * hash(k, 4, 851)
        width = span - 1.4 - 0.17 * hash(k, 1, 851)
        halfWidth = (style == .stone ? 1.26 : 1.08) + 0.22 * hash(k, 5, 851)
        sections = (long ? 11 : 5) + Int(3 * hash(k, 6, 851))
        let arch = hash(k, 7, 851)
        switch style {
        case .timber: rise = 0.15 + 0.13 * arch
        case .stone: rise = 0.3 + 0.13 * arch
        case .concrete: rise = 0.03 + 0.06 * arch
        case .suspension: rise = -0.12 - 0.09 * arch
        }
        bend = hash(k, 2, 851) < 0.5 ? -1 : 1
        let openChannel = BearSite.at(k) == .fishing
        skaters = openChannel ? 0 : (k == 0 || hash(k, 3, 851) > 0.37 ? 2 : 1)
        // Red-osier dogwood on the lip of each bank, clear of the skaters
        // and the trail. Generate its marks just once for this crossing.
        for i in 0..<(fishing ? 2 : 6) {
            let near = i < 2
            let side = (i % 2 == 0) ? 1.0 : -1.0
            let x = side * ((near ? (fishing ? 7.6 : 5.2) : (i < 4 ? 3.25 : 6.4)) + 1.95 * hash(k, i, 857))
            let y = course(x) + (near ? -1 : 1) * (width + 0.91 + 0.44 * hash(k, i, 858))
            let bush = Thing(kind: .fern, height: 0.43 + 0.47 * hash(k, i, 859), trunk: 0, crown: 0.6,
                             base: 0, tint: 0, id: -460 - i, pos: point(V2(x, y)), elev: ice + 0.45, station: station + y)
            shrubs.append(bush)
            bankside[bush.id] = Sprig(plant: .dogwood, marks: winterPlant(bush, plant: .dogwood))
        }
    }

    func local(_ p: V2) -> V2 {
        let d = p - center
        return V2(simd_dot(d, right), simd_dot(d, forward))
    }

    func point(_ q: V2) -> V2 { center + right * q.x + forward * q.y }
    func course(_ x: Double) -> Double { bend * (0.11 * x + 0.46 * sin(0.57 * x)) }
    // A broad snowy shelf on the far side of open water. Even at a long
    // suspension bridge the fishing bank remains visible from the trail.
    func farShore(_ x: Double) -> Double {
        let shelf = fishing ? (width - 1.75) * smooth(1.8, 4.85, abs(x)) : 0
        return course(x) + width - shelf
    }
    func bankDistance(_ q: V2) -> Double {
        max(course(q.x) - width - q.y, q.y - farShore(q.x))
    }
    func deck(_ y: Double) -> Double { ice + 0.45 + rise * max(0, 1 - y * y / (span * span)) }

    // Mirrored in winterGround in shaders.swift. Level the ice, round the
    // snowy banks and ease them back into the existing terrain.
    func height(_ q: V2, natural: Double) -> Double {
        if abs(q.x) > extent || abs(q.y) > extent { return natural }
        if abs(q.x) <= halfWidth && abs(q.y) <= span { return deck(q.y) }
        let edge = bankDistance(q)
        let bank = ice + 0.45 * smooth(-0.04, 0.8, edge)
        if fishing {
            let r = simd_length(q)
            if r <= 17 { return bank }
            if r >= extent { return natural }
            // Redistribute the climb evenly, easing over the first and
            // last 6 m. Match a flat shelf at 17 m and natural grade at 44.
            let a = r - 17, b = extent - r
            let gain = (extent - 3) / (extent - 17 - 6)
            let ramp = a < 6 ? gain * a * a / 12 :
                b < 6 ? r - (gain - 1) * b * b / 12 : gain * (a - 3)
            return bank + (natural - bank) * (ramp / r)
        }
        return natural + smooth(22, 13, abs(q.x)) * smooth(22, 4, edge) * (bank - natural)
    }

    func trail(_ s: Double, path: Path) -> V2 {
        let d = s - station
        let p = path.point(s)
        let lead = fishing && d < 0 ? smooth(span + 18, span + 8, abs(d)) : smooth(span + 7, span, abs(d))
        return p + (center + d * forward - p) * lead
    }

    // Leave room for the water, and a clear view of the skaters from the
    // near bank. Preserve each forest object's original vertical offset.
    func place(_ thing: Thing) -> Thing? {
        let q = local(thing.pos)
        guard abs(q.x) < extent && abs(q.y) < extent else { return thing }
        let margin = min(2.5, thing.margin)
        if abs(q.x) < 18 {
            if bankDistance(q) < margin + 0.36 { return nil }
            if fishing && q.y > 0 && q.y - farShore(q.x) < 4.6 + margin { return nil }
        }
        if abs(q.y) < span + 0.9 + margin && abs(q.x) < halfWidth + 0.4 + margin { return nil }
        if q.y < 0 {
            if fishing && q.y > -span - 12 && abs(q.x) < 7.5 + margin {
                if thing.height > 0.18 || thing.kind == .rock || thing.kind == .log { return nil }
            } else if q.y > -span - 6 && abs(q.x) < 6 + margin && thing.height > 0.46 { return nil }
        }
        var item = thing
        item.elev = height(q, natural: item.elev)
        return item
    }

    func lift(_ item: Thing, land: Land) -> Thing {
        let q = local(item.pos)
        guard abs(q.x) < extent && abs(q.y) < extent else { return item }
        var moved = item
        let level = land.height(item.pos)
        moved.elev += height(q, natural: level) - level
        return moved
    }

    func furniture(time: Double) -> [Thing] {
        var out = shrubs
        if fishing { out.append(contentsOf: fishers(walker: walked(time))) }
        for side in [-1.0, 1.0] {
            for i in 0...sections {
                let y = span * (2 * Double(i) / Double(sections) - 1)
                let p = point(V2(rail * side, y))
                out.append(Thing(kind: .bridgePost, height: (i == 0 || i == sections) ? 4.2 : 1.3, trunk: 0, crown: 0.22, base: y, tint: side,
                                 id: -501 - i - (side > 0 ? 32 : 0), pos: p, elev: deck(y), station: station + y, species: i))
            }
        }
        for i in 0..<skaters {
            let phase = time * (i == 0 ? 0.78 : 0.91) + 6.28 * hash(number, i, 853)
            let side = (i == 0) == (bend > 0) ? -1.0 : 1.0
            let x = side * (4.15 + 1.96 * sin(phase))
            let y = course(x) + 1.15 * cos(phase)
            out.append(Thing(kind: .skater, height: 1.32, trunk: 0, crown: 0.5, base: phase, tint: side,
                             id: -430 - i, pos: point(V2(x, y)), elev: ice, station: station + y, species: i))
        }
        return out
    }

    // Project each end into this post's drawing plane. This makes a rail
    // meet the next post as it passes the edge of the frame, even on bends.
    func drawPost(_ item: Thing, index: Int32, camera: (V2) -> V2, eye: Double, into prims: inout [GP]) {
        typealias Pin = (p: V2, scale: Double)
        let origin = camera(item.pos), i = item.species, side = item.tint
        let end = i == 0 || i == sections
        let panel = 2 * span / Double(sections)
        let snow: Int32 = 0xF5F6FA, iron: Int32 = 0x293A3F
        let warm = hash(number, 1, 856) < 0.5
        let timber: Int32 = warm ? 0x9D5732 : 0x805136
        let stone: Int32 = warm ? 0x9D8976 : 0x85848A
        let concrete: Int32 = warm ? 0xB7AD9F : 0xA6AAAD
        let accent: Int32 = warm ? 0x8B3931 : 0x275248
        let railTop = 0.79 + hash(number, 2, 856) * 0.11
        let arch = (style == .suspension ? 3.62 : 2.83) + 0.31 * hash(number, 3, 856)
        let colour = Int(5 * hash(number, 4, 856))
        var d = Drawing(index: index)
        func pin(_ u: Double, _ h: Double, across: Double = 0) -> Pin {
            let y = item.base + panel * u
            let c = camera(point(V2(side * rail * (1 - 2 * across), y)))
            let scale = origin.y / max(0.2, c.y)
            return (V2(c.x * scale - origin.x, eye - item.elev - (eye - deck(y) - h) * scale), scale)
        }
        func beam(_ a: Pin, _ b: Pin, _ r: Double, _ color: Int32) {
            d.line(a.p, b.p, a.scale * r, b.scale * r, color)
        }
        func bulb(_ at: Pin, _ r: Double, _ tone: Int) {
            let p = SIMD4(Float(at.p.x), Float(at.p.y), Float(at.scale * r), Float(tone))
            d.marks.append(GP(p: p, q: SIMD2(Float(tone % 5), 0), thing: index, type: 16))
        }
        func strand(_ count: Int, _ offset: Int, _ curve: (Double) -> Pin) {
            var last = curve(0)
            for j in 1...count {
                let here = curve(Double(j) / Double(count))
                beam(last, here, 0.013, 0x264032)
                if j < count {
                    let base = (here.p - V2(0, 0.052 * here.scale), here.scale)
                    beam(here, base, 0.011, iron)
                    bulb(base, 0.047, colour + offset + j)
                }
                last = here
            }
        }
        func cable(_ u: Double) -> Double {
            let x = (item.base + panel * u) / span
            return 1.27 + (arch - 1.27) * x * x
        }
        if i < sections {
            func bar(_ h: Double, _ r: Double, _ color: Int32) {
                beam(pin(0, h), pin(1, h), r, color)
            }
            switch style {
            case .timber:
                bar(0.09, 0.068, 0x533423)
                bar(0.42, 0.045, timber)
                let flip = (i + colour) % 2 == 0
                beam(pin(0, flip ? 0.13 : railTop), pin(1, flip ? railTop : 0.13), 0.041, 0x774126)
                bar(railTop, 0.067, 0x583324)
                bar(railTop + 0.01, 0.045, timber)
            case .stone:
                // Low masonry parapet, alternating courses and a coping stone.
                for row in 0..<3 {
                    let h = 0.137 + Double(row) * 0.231
                    bar(h, 0.138, 0x605857)
                    let count = row == 1 ? 3 : 2
                    for j in 0..<count {
                        let u = Double(j) / Double(count), v = Double(j + 1) / Double(count)
                        let face = hash(i, j + 3 * row, number) < 0.5 ? stone : 0xB4A293
                        beam(pin(u + 0.048, h), pin(v - 0.048, h), 0.105, face)
                    }
                }
                bar(railTop, 0.089, 0x706866)
                bar(railTop + 0.022, 0.048, 0xC1B5A8)
            case .concrete:
                bar(0.122, 0.127, concrete)
                bar(0.265, 0.029, iron)
                for j in 1...4 {
                    let a = Double(j) / 5
                    beam(pin(a, 0.255), pin(a, railTop), 0.023, accent)
                }
                bar(railTop, 0.085, concrete)
                bar(railTop - 0.08, 0.023, iron)
            case .suspension:
                bar(0.081, 0.048, iron)
                bar(0.436, 0.023, iron)
                bar(railTop, 0.054, timber)
                beam(pin(0, cable(0)), pin(1, cable(1)), 0.048, iron)
                beam(pin(0, railTop), pin(0, cable(0)), 0.023, iron)
            }
            bar(railTop + 0.073, 0.027, snow)
            let dip = 0.12 + 0.08 * hash(number, 5, 856)
            strand(4 + colour % 2, i * 4) { u in
                pin(u, railTop + 0.19 - 4 * dip * u * (1 - u))
            }
        }

        let top = railTop + 0.192
        if end {
            let tower = style == .suspension
            let size = tower ? 0.13 : 0.047
            d.line(V2(0, top), V2(0, arch + 0.14), size, size, tower ? accent : iron)
            d.line(V2(-size * 0.53, top), V2(-size * 0.53, arch + 0.14), size * 0.22, size * 0.22, 0x84786A)
            d.oval(V2(0, arch + 0.135), size + 0.038, 0.047, snow)
            if side < 0 {
                if tower {
                    beam(pin(0, arch), pin(0, arch, across: 1), 0.12, accent)
                    beam(pin(0, arch + 0.114), pin(0, arch + 0.114, across: 1), 0.047, snow)
                    for x in [0.0, 1.0] {
                        beam(pin(0, arch - 0.52, across: x), pin(0, arch, across: 0.21 + 0.58 * x), 0.064, accent)
                    }
                }
                let dip = 0.32 + 0.18 * hash(number, 6, 856)
                strand(9 + colour, i) { u in
                    pin(0, arch - (tower ? 0.17 : 0.0) - 4 * dip * u * (1 - u), across: u)
                }
            }
        }
        let heavy = style == .stone || style == .concrete
        let r = heavy ? 0.134 : 0.075
        let material: Int32
        switch style {
        case .timber: material = timber
        case .stone: material = stone
        case .concrete: material = concrete
        case .suspension: material = accent
        }
        d.line(V2(0, r), V2(0, top - r), r + 0.009, r, heavy ? 0x625952 : 0x422D23)
        d.line(V2(-0.22 * r, r), V2(-0.22 * r, top - r), r * 0.72, r * 0.72, material)
        if style == .stone {
            for y in [0.24, 0.51, 0.78] { d.line(V2(-r, y), V2(r, y), 0.012, 0.012, 0x625952) }
        } else if !heavy {
            for y in [0.12, railTop] { d.oval(V2(0, y), 0.019, 0.019, iron) }
        }
        d.line(V2(-r, top - 0.053), V2(r, top - 0.053), 0.041, 0.041, material)
        d.oval(V2(0, top), r + 0.04, 0.048, snow)
        if end {
            d.line(V2(0, top + 0.05), V2(0, top + 0.245), 0.114, 0.114, iron)
            for sign in [-1.0, 1.0] {
                d.line(V2(sign * 0.135, top + 0.262), V2(0, top + 0.369), 0.044, 0.04, iron)
            }
            d.oval(V2(0, top + 0.361), 0.117, 0.049, snow)
            bulb(pin(0, top + 0.15), 0.092, 1)
        }
        prims.append(contentsOf: d.marks)
    }
}

func drawSkater(_ item: Thing, index: Int32, into prims: inout [GP]) {
    let phase = item.base
    let across = item.tint * cos(phase)
    let push = sin(phase * 5), reach = abs(across)
    let profile = smooth(0, 0.47, reach)
    var elf = Drawing(index: index, side: across > 0 ? 1 : -1, scale: item.species == 0 ? 1 : 0.91)
    let coat: Int32 = item.species == 0 ? 0xBF3228 : 0x187555
    let hat: Int32 = item.species == 0 ? 0x10634C : 0xDC3C24
    let boot: Int32 = 0x392624, cream: Int32 = 0xFFF7DC, scarf: Int32 = 0xFFB030
    let hip = V2(0, 0.43 - 0.052 * abs(push)), head = hip + V2(0.116 * reach, 0.494)
    elf.shadow(V2(0, 0.014), 0.58, 0.071)
    for stride in [push, -push] {
        let knee = hip + V2(0.063 * profile + stride * 0.105, -0.145)
        let ankle = V2(0.236 * stride, 0.079 + 0.109 * max(0, -stride))
        elf.line(hip, knee, 0.074, 0.059, coat)
        elf.line(knee, ankle, 0.058, 0.046, 0x343649)
        elf.oval(ankle, 0.115, 0.049, boot)
        elf.line(ankle + V2(-0.081, -0.057), ankle + V2(0.133, -0.057), 0.012, 0.012, 0xD9EEF5)
    }
    elf.line(hip, head - V2(0.023, 0.167), 0.161, 0.125, coat)
    for arm in [-1.0, 1.0] {
        let shoulder = head + V2(arm * 0.076, -0.222)
        let hand = shoulder + V2(arm * 0.287, 0.035 + 0.142 * arm * push * profile)
        elf.line(shoulder, hand, 0.072, 0.046, coat)
        elf.oval(hand, 0.064, 0.055, hat)
    }
    let neck = head - V2(0.023 * profile, 0.15)
    let fold = neck + V2(-0.285 * profile, 0.058)
    elf.line(neck, fold, 0.05, 0.048, scarf)
    elf.line(fold, neck + V2(-0.441 * profile, 0.058 + 0.048 * sin(phase * 7)), 0.047, 0.033, scarf)
    elf.line(neck - V2(0.151, 0), neck + V2(0.144, 0), 0.056, 0.047, scarf)
    elf.oval(head, 0.171, 0.169, 0xF3B17F)
    for sign in [-1.0, 1.0] where sign < 0 || profile < 1 {
        let ear = sign < 0 ? -0.243 : 0.243 - 0.14 * profile
        elf.line(head + V2(0.143 * sign, 0), head + V2(ear, 0.062), 0.052, 0.003, 0xE99460)
    }
    elf.oval(head + V2(0.091, 0.012), 0.018, 0.025, boot)
    if profile < 1 { elf.oval(head + V2(-0.091 + 0.182 * profile, 0.012), 0.018, 0.025, boot) }
    elf.oval(head + V2(0.16 * profile, -0.025), 0.045, 0.036, 0xE48154)
    elf.line(head + V2(0.11 * profile - 0.05, -0.078), head + V2(0.05 + 0.06 * profile, -0.078), 0.012, 0.009, boot)
    let tip = head + V2(-0.216 * profile, 0.365)
    elf.line(head + V2(0, 0.148), tip, 0.167, 0.022, hat)
    elf.line(head + V2(-0.162, 0.11 - 0.02 * profile), head + V2(0.161, 0.11 + 0.02 * profile), 0.045, 0.046, cream)
    elf.oval(tip, 0.06, 0.06, scarf)
    prims.append(contentsOf: elf.marks)
}

func checkCrossings() {
    let forest = Forest()
    // Prove rarity across lap boundaries as well as within a single lap.
    var lastSite: Double?
    for lap in 0..<10 {
        var fishing = 0, solitary = 0
        for k in lap * 9..<(lap + 1) * 9 {
            guard let visit = BearSite.at(k) else { continue }
            let s: Double
            switch visit {
            case .fishing:
                fishing += 1
                s = WinterCrossing.first + Double(k) * WinterCrossing.interval
            case .woodland(let i):
                solitary += 1
                precondition(i / 10 == k && !Fox.scheduled(i))
                s = ChristmasGrove.center(i)
            }
            if let lastSite { precondition((22...38).contains((s - lastSite) / walkSpeed / 60)) }
            lastSite = s
        }
        precondition(fishing == 1 && solitary == 2)
    }
    var previous: Double?
    var designs = Set<BridgeStyle>()
    var rivers = 0
    var spans = Set<Double>()
    let report = CommandLine.arguments.contains("--encounters")
    for k in 0..<10 {
        let s = WinterCrossing.first + Double(k) * WinterCrossing.interval
        let bridge = forest.winterCrossing(near: s)!
        precondition(bridge.number == k && abs(bridge.station - s) <= 12)
        if let previous { precondition((540...660).contains((bridge.station - previous) / walkSpeed)) }
        previous = bridge.station
        precondition(k == 0 || bridge.style != bridgeStyle(k - 1))
        precondition((bridge.style == .suspension) == (bridge.span > 7 && bridge.rise < 0))
        precondition(bridge.span - bridge.width > 1.3 && bridge.rail > 0.95)
        designs.insert(bridge.style)
        spans.insert(bridge.span)
        for shrub in bridge.shrubs {
            let q = bridge.local(shrub.pos)
            precondition(abs(q.y - bridge.course(q.x)) >= bridge.width + 0.9)
            precondition(abs(q.x) > 3 && abs(bridge.height(q, natural: 0) - shrub.elev) < 0.001)
            precondition(bridge.bankside[shrub.id]?.plant == .dogwood)
        }
        var lights = Set<Int>()
        for post in bridge.furniture(time: 0) where post.kind == .bridgePost {
            var marks: [GP] = []
            bridge.drawPost(post, index: 0, camera: { bridge.local($0) + V2(0, 14) },
                            eye: bridge.ice + 2.07, into: &marks)
            let globes = marks.filter { $0.type == 16 }
            if post.species < bridge.sections { precondition(globes.count >= 3) }
            if post.tint < 0 && (post.species == 0 || post.species == bridge.sections) {
                precondition(globes.filter { $0.p.y > 2.1 }.count >= 8)
            }
            lights.formUnion(globes.map { Int($0.q.x) })
        }
        precondition(lights == Set(0..<5))
        var last: Double?
        for i in -460...460 {
            let d = Double(i) * 0.1
            let q = bridge.local(bridge.trail(bridge.station + d, path: forest.path))
            let level = bridge.height(q, natural: forest.land.height(bridge.point(q)))
            if abs(d) < bridge.span {
                precondition(abs(q.x) < 0.001 && abs(level - bridge.deck(d)) < 0.001)
            }
            if i == -100 { precondition(abs(level - bridge.ice - 0.45) < 1.1, "steep bank hides the ice") }
            if let last { precondition(abs(level - last) < 0.13, "abrupt step on bridge") }
            last = level
        }
        if bridge.fishing {
            rivers += 1
            precondition(k == 0 || BearSite.at(k - 1) != .fishing)
            precondition(abs(bridge.fleeStation(0) - bridge.fleeStation(1)) > 0.69)
            for i in 0..<2 {
                let depart = bridge.fleeStation(i)
                var lastX = 0.0
                for tick in -90...30 {
                    let time = Double(tick) * 0.1
                    let bears = bridge.fishers(walker: depart + walkSpeed * time)
                    let actor = bears.first { $0.id == -620 - i }
                    if time > 2.4 { precondition(actor == nil) }
                    guard let actor else { precondition(time > 2.3); continue }
                    let q = bridge.local(actor.pos)
                    precondition(abs(q.x) > bridge.halfWidth + 2 && abs(q.x) < 15)
                    // Check the full paw envelope, not just the centre of
                    // the body. The shelf is flat from 0.8 m inland.
                    for offset in stride(from: -1.5, through: 1.5, by: 0.25) {
                        let paw = q + V2(offset, 0)
                        precondition(paw.y - bridge.farShore(paw.x) >= 0.8, "bear steps off the bank")
                    }
                    precondition(abs(actor.elev - bridge.ice - 0.45) < 0.001)
                    precondition(bridge.bankDistance(bridge.salmonPool(actor)) < -0.8)
                    precondition(abs(bridge.height(q, natural: 0) - actor.elev) < 0.001)
                    precondition(q.x * actor.trunk >= lastX && (time <= 0 || abs(q.x) > lastX))
                    lastX = abs(q.x)
                }
                precondition(lastX > 11)
                if report {
                    let t = (depart - 60) / walkSpeed
                    print("fishing \(k) bear \(i) swat=\(t - 7.1) salmon=\(t - 5.8) look=\(t - 1.4) flee=\(t)")
                }
            }
        }
        let waiting = bridge.furniture(time: (bridge.station - bridge.span - 10 - 60) / walkSpeed)
        precondition(waiting.filter { $0.kind == .bear }.count == (bridge.fishing ? 2 : 0))
        precondition(waiting.filter { $0.kind == .skater }.count == bridge.skaters)
        precondition(bridge.furniture(time: (bridge.station - 60) / walkSpeed).allSatisfy { $0.kind != .bear })
        for t in stride(from: 0.0, to: 10, by: 0.2) {
            let actors = bridge.furniture(time: t)
            precondition(actors.filter { $0.kind == .bridgePost }.count == (bridge.sections + 1) * 2)
            precondition(actors.filter { $0.kind == .fern }.count == bridge.shrubs.count)
            precondition(!actors.contains { $0.kind == .bear } || !actors.contains { $0.kind == .skater })
            for actor in actors where actor.kind == .skater {
                let q = bridge.local(actor.pos)
                precondition(abs(q.x) > 1.8 && abs(q.y - bridge.course(q.x)) < bridge.width)
                precondition(abs(bridge.height(q, natural: 0) - actor.elev) < 0.001)
            }
        }
        if report {
            let t = (bridge.station - 60) / walkSpeed
            let approach = t - (bridge.span + 5) / walkSpeed
            print("bridge \(k) \(bridge.style) length=\(Int(bridge.span * 200))cm approach=\(Int(approach)) center=\(Int(t)) skaters=\(bridge.skaters)")
        }
    }
    precondition(designs.count == BridgeStyle.allCases.count && spans.count == 10)
    precondition((1...2).contains(rivers))
    precondition(Catch(-7.1).dip > 0.99 && Catch(-6.0).fish == 1 && Catch(-6.0).lift == 1)
    precondition(Catch(-4).fish > 0 && Catch(-4).fish < 1 && Catch(-2.5).fish == 0)
    print("10 crossings, 9–11 minutes apart, four lit designs, \(rivers) fishing, \(10 - rivers) skating")
}
