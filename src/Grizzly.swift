import Foundation
import simd

// Share a single schedule across the two habitats. In nine 240 m
// stretches, allow two solitary sightings and one pair. Offset the whole
// sequence per world so a restart won't always lead with the same event.
enum BearSite: Equatable {
    case fishing, woodland(Int)

    static func at(_ stretch: Int) -> BearSite? {
        guard stretch >= 0 else { return nil }
        let phase = (stretch + Int(9 * hash(0, 0, 863))) % 9
        if phase == 0 { return .fishing }
        guard phase == 3 || phase == 6 else { return nil }
        let first = Int(3 * hash(stretch, 0, 860))
        for n in 0..<3 {
            let index = 10 * stretch + 6 + (first + n) % 3
            if !Fox.scheduled(index) { return .woodland(index) }
        }
        return nil
    }
}

// The trail and river share a gait and a clock. Times in a bear's drawing
// are seconds relative to its first stride, so a paused walk freezes the
// fish, paw splashes and weight transfers together.
struct Grizzly {
    let route: Escape
    let gap: Set<Int>
    let station, side, size, departAt: Double

    static func find(index: Int, forest: Forest, obstacles: [Obstacle],
                     blocked: (V2, Double, Double, Int) -> Bool) -> Grizzly? {
        guard index >= 0 && BearSite.at(index / 10) == .woodland(index) else { return nil }
        let path = forest.path, center = ChristmasGrove.center(index)
        let size = 1.03 + 0.15 * hash(index, 1, 860)
        var best: Grizzly?
        var cost = 7.0
        for n in 0..<44 {
            let s = center + (hash(index, n, 861) - 0.5) * 10
            let side = n % 2 == 0 ? 1.0 : -1.0
            let right = path.right(s)
            let origin = path.point(s) + right * (side * (3.25 + 1.8 * hash(index, n, 862)))
            let level = forest.land.height(origin)
            guard abs(forest.land.height(origin + right) - forest.land.height(origin - right)) < 0.39,
                  !blocked(origin, level + 1.05, s - 11, -1),
                  !blocked(origin, level + 1.05, s - 14, -1) else { continue }
            // A grizzly has a wider shoulder and longer reach than the deer.
            guard let (route, gap, price) = Escape.choose(origin: origin, station: s, exit: side,
                    size: 1.34 * size, path: path, obstacles: obstacles, maxCost: cost) else { continue }
            let depart = 8.5 + 2.25 * hash(index, 2, 860)
            best = Grizzly(route: route, gap: gap, station: s, side: side, size: size, departAt: depart)
            cost = price
            if price == 0 { break }
        }
        return best
    }

    // Smooth acceleration into a four-beat lope. Derive the stride phase
    // from actual ground covered, including the first shortened stride.
    static func travel(_ t: Double) -> Double {
        let a = max(0, t)
        return 4.15 * (a < 0.74 ? a * a / 1.48 : a - 0.37)
    }

    func pose(in forest: Forest, walker: Double) -> Thing? {
        let t = (walker - station + departAt) / walkSpeed
        let travel = Self.travel(t)
        guard station - walker < 48 && travel < route.length else { return nil }
        let p = route.origin + travel * route.direction
        return Thing(kind: .bear, height: size * 1.8, trunk: side, crown: size * 1.83, base: t,
                     tint: smooth(route.length, route.length - 3, travel), id: -617,
                     pos: p, elev: forest.land.height(p), station: station)
    }
}

extension WinterCrossing {
    // Water and guests always come from the same crossing choice.
    var fishing: Bool { skaters == 0 }

    func fleeStation(_ i: Int) -> Double {
        let first = hash(number, 0, 864) < 0.5 ? 0 : 1
        let lead = (first == i ? 5.57 : 4.47) + 0.38 * hash(number, i, 865)
        return station - span - lead
    }

    func salmonPool(_ bear: Thing) -> V2 {
        let x = local(bear.pos).x + 0.72 * bear.trunk
        return V2(x, farShore(x) - 1.04)
    }

    // The pool is in front of the snow shelf. Project its actual water
    // level into the bear's drawing plane before animating the leap.
    func poolInDrawing(_ bear: Thing, camera: (V2) -> V2, eye: Double) -> V2? {
        guard fishing, bear.species == 1, (-8.6 ... -2.8).contains(bear.base) else { return nil }
        let a = camera(bear.pos), b = camera(point(salmonPool(bear)))
        guard b.y > 0.25 else { return nil }
        let ratio = a.y / b.y
        return V2((b.x * ratio - a.x) * bear.trunk, eye - bear.elev - (eye - ice) * ratio) / (bear.height / 1.8)
    }

    func fishers(walker: Double) -> [Thing] {
        guard fishing else { return [] }
        var out: [Thing] = []
        for i in 0..<2 {
            let t = (walker - fleeStation(i)) / walkSpeed
            let distance = Grizzly.travel(t)
            guard distance < 8.25 else { continue }
            let side = i == 0 ? -1.0 : 1.0
            let x = side * (5.13 + 0.62 * hash(number, i, 866) + 0.15 * (span - 4) + distance)
            let size = 1.14 + 0.14 * hash(number, i, 867)
            // Begin on dry snow and head farther inland as they bound away.
            let y = farShore(x) + 1.51 + 0.21 * hash(number, i, 868) + distance * 0.156
            out.append(Thing(kind: .bear, height: 1.8 * size, trunk: side, crown: 2.5, base: t,
                             tint: smooth(8.25, 6.2, distance), id: -620 - i,
                             pos: point(V2(x, y)), elev: ice + 0.45, station: station + y, species: 1))
        }
        return out
    }
}

// Swat, lift, chew and look up. A short, single catch belongs to each bear,
// staggered across the two sides as the walker approaches the bridge.
struct Catch {
    let dip, lift, chew, fish, leap, splash: Double
    init(_ t: Double) {
        dip = smooth(-8.4, -7.13, t) * smooth(-6.35, -7.08, t)
        lift = smooth(-7.13, -6.25, t) * smooth(-2.26, -3.22, t)
        chew = smooth(-6.18, -5.56, t) * smooth(-2.52, -3.12, t)
        fish = smooth(-7.72, -7.44, t) * smooth(-2.88, -5.31, t)
        leap = smooth(-7.68, -7.09, t)
        splash = smooth(-7.74, -7.54, t) * smooth(-6.60, -7.05, t)
    }
}

func drawGrizzly(_ item: Thing, pool: V2?, index: Int32, into prims: inout [GP]) {
    let t = item.base, size = item.height / 1.8, fishing = item.species == 1
    let catchPose = Catch(fishing ? t : 1)
    let step = Grizzly.travel(t) / (2.12 * size)
    let running = smooth(0, 0.45, t), phase = 2 * Double.pi * step
    let dip = catchPose.dip, bite = catchPose.chew * sin(10 * t)
    let glance = smooth(-3.1, -1.75, t) * smooth(-0.02, -0.91, t)
    let inhale = 0.016 * sin(2.08 * t + item.trunk)
    let sway = running * 0.082 * sin(phase - 0.44)
    let rump = V2(-0.56, 0.92 + sway)
    let shoulder = V2(0.39 + dip * 0.095, 1.065 - 0.23 * dip - 0.086 * running - sway * 0.72 + inhale)
    let warm = item.trunk < 0
    let dark: Int32 = 0x32211C, shadow: Int32 = warm ? 0x543224 : 0x452D26
    let coat: Int32 = warm ? 0x845031 : 0x68432F, back: Int32 = warm ? 0xA26B41 : 0x885E42
    let guardHair: Int32 = warm ? 0xC3915F : 0xAA8060
    let muzzle: Int32 = 0xC28E61, ink: Int32 = 0x201819
    var d = Drawing(index: index, side: item.trunk, scale: size)
    d.shadow(V2(0.04, -0.01), 1.54, 0.171)
    d.shadow(V2(-0.07, 0), 1.09, 0.092)

    // Paired fore- and hindlegs. During stance the foot travels backwards
    // in the animal's local frame at exactly the speed of the body.
    func leg(front: Bool, near: Bool) {
        let root = front ? shoulder : rump
        let shift = (front ? 0.43 : 0) + (near ? 0 : 0.19)
        let cycle = step + shift - floor(step + shift)
        let swing = max(0, (cycle - 0.41) / 0.59)
        let plantedX = 2.12 * (0.205 - cycle)
        let stride = plantedX + 2.12 * smooth(0, 1, swing)
        let swat = front && near ? dip : 0
        let idle = (near ? -0.078 : 0.112) + (front ? 0.075 : -0.064)
        let x = (front ? 0.51 : -0.64) + idle * (1 - running) + stride * running + 0.66 * swat
        let y = 0.094 + 0.27 * pow(sin(.pi * swing),2) * running + 0.16 * sin(.pi * swat)
        let foot = V2(x, y)
        let bend = front ? -0.105 : 0.19
        let knee = V2(0.6 * root.x + 0.4 * x + bend, 0.55 + 0.4 * (y - 0.1) - dip * 0.05)
        let ankle = V2(x - (front ? 0.01 : 0.104), y + 0.157)
        let fur: Int32 = near ? coat : shadow
        d.line(root, knee, front ? 0.28 : 0.337, 0.188, fur)
        d.line(knee, ankle, 0.185, 0.116, near ? shadow : dark)
        d.line(ankle, foot, 0.12, 0.091, near ? shadow : dark)
        d.oval(foot + V2(0.06, 0), 0.183, 0.093, dark, 0.27 * swing * running)
        if near {
            d.line(knee + V2(-0.087, 0.055), ankle + V2(-0.062, 0.028), 0.064, 0.025, coat)
            for j in 0..<3 {
                let nail = foot + V2(0.183 + Double(j) * 0.018, 0.04 - Double(j) * 0.021)
                d.line(nail, nail + V2(0.056, -0.033), 0.015, 0.004, 0xBD9B72)
            }
        }
    }

    for front in [false, true] { leg(front: front, near: false) }
    d.oval(rump + V2(-0.435, 0.089), 0.144, 0.114, shadow, 0.42)
    d.line(rump, shoulder, 0.504, 0.522, shadow)
    d.oval(V2(-0.11, 0.895 + inhale), 0.91, 0.482, shadow, 0.08)
    d.line(rump + V2(-0.025, 0.053), shoulder, 0.462, 0.491, coat)
    leg(front: false, near: true)
    leg(front: true, near: true)
    // Grizzled guard hairs, a high shoulder hump and a low, dished face.
    d.oval(rump + V2(-0.016, 0.095), 0.462, 0.391, coat, -0.13)
    d.line(rump + V2(-0.01, 0.254), shoulder + V2(-0.075, 0.128), 0.211, 0.308, coat)
    d.oval(shoulder + V2(-0.102, 0.135), 0.501, 0.485, back, 0.23)
    d.oval(shoulder + V2(-0.033, 0.003), 0.49, 0.444, coat, -0.34)
    for i in 0..<36 {
        let u = Double(i) / 35
        let a = u * 2.9 - 1.55
        let v = hash(item.id, i, 869)
        let tuft = shoulder + V2(-0.1 + 0.49 * sin(a), 0.13 + 0.475 * cos(a) - 0.163 * v)
        d.line(tuft, tuft + V2(-0.05 - v * 0.087, -0.08 - v * 0.05), 0.025, 0.002,
               i % 4 == 0 ? guardHair : (i % 3 == 0 ? coat : back))
    }
    for i in 0..<17 {
        let x = hash(item.id, i, 870)
        let p = rump + V2(x * 0.69 - 0.29, 0.37 - 0.34 * hash(item.id, i, 871))
        d.line(p, p - V2(0.114, 0.055), 0.018, 0.002, i % 4 == 0 ? shadow : back)
    }

    let profile = 1 - glance
    let forage = fishing ? (0.25 - 0.134 * dip) * (1 - catchPose.lift) : 0.114 + 0.051 * sin(1.38 * t)
    let reach = forage * (1 - glance) * (1 - running)
    let head = shoulder + V2(0.598 + 0.086 * running - 0.108 * glance,
                              0.081 - reach - dip * 0.235 + glance * 0.201 + 0.028 * bite)
    d.line(shoulder + V2(0.02, -0.064), head, 0.361, 0.273, coat)
    d.line(shoulder + V2(0.248, 0.102), head + V2(-0.037, 0.103), 0.227, 0.16, back)
    for side in [-1.0, 1.0] {
        let ear = head + V2(side * 0.199 - 0.074 * profile, 0.258 + side * profile * 0.031)
        d.oval(ear, 0.108, 0.117, coat, side * 0.27)
        d.oval(ear, 0.063, 0.066, dark)
    }
    d.oval(head, 0.338, 0.318, back, -0.083)
    d.oval(head + V2(0.051 * profile, -0.058), 0.309, 0.275, coat, -0.17)
    let nose = head + V2(0.447 * profile, -0.088 - 0.156 * dip - 0.105 * reach)
    let mouth = nose - V2(0.067 * profile, 0.119 - 0.018 * bite)
    d.line(head - V2(0, 0.164), mouth - V2(0, 0.036 - 0.032 * bite), 0.124, 0.072, shadow)
    d.line(head + V2(0.087 * profile, -0.112), mouth, 0.039, 0.037, ink)
    d.line(head + V2(0.132 * profile, -0.022), nose - V2(0.039 * profile, 0.037), 0.144, 0.094, muzzle)
    for sign in [-1.0, 1.0] {
        let show = sign < 0 ? smooth(0.21,0.61,glance):1.0
        if show < 0.001 {continue}
        let eye = head + V2(0.146 * sign + (sign < 0 ? 0.144*(1-show):0), 0.068 - 0.052 * dip)
        d.oval(eye, 0.047*show, 0.037*show, dark)
        d.oval(eye, 0.029*show, 0.024*show, ink)
        d.oval(eye + V2(0.009, 0.008), 0.010*show, 0.010*show, 0xFFF3D7)
        d.line(eye + V2(-0.062, 0.064), eye + V2(0.041, 0.054), 0.026*show, 0.013*show, guardHair)
    }
    d.oval(nose, 0.092 + glance * 0.016, 0.068, ink, -0.08)
    d.oval(nose + V2(-0.018, 0.026), 0.041, 0.013, 0x836C5E)
    if let pool { d.salmon(catchPose, from: pool, to: mouth, time: t) }
    if t > -2.75 && t < 0.55 {
        let age = (t + 2.75) / 3.3
        d.mist(nose + V2(0.08 + age * 0.39, 0.4 * age * age), radius: 0.095 + 0.211 * age,
               opacity: 0.53 * sin(.pi * age))
    }
    prims.append(contentsOf: d.marks)
}

extension Drawing {
    mutating func salmon(_ catchPose: Catch, from pool: V2, to jaw: V2, time t: Double) {
        let start = marks.count
        defer {
            for j in start..<marks.count where marks[j].type > 0x00ffffff {
                marks[j].type |= 0x08000000
            }
        }
        // Only the salmon and its wake touch the water. The rings stay
        // behind at the point where the fish breached, even as it rises.
        let wake = smooth(-8.49, -7.66, t) * smooth(-5.98, -7.48, t)
        if wake > 0 {
            for i in 0..<2 {
                let radius = (0.32 + Double(i) * 0.16 + 0.33 * catchPose.leap) * wake
                for side in [-1.0, 1.0] {
                    let p = pool + V2(0.08 * side, radius * side * 0.11)
                    oval(p, radius, 0.025 * wake, 0xC3EBEB)
                }
            }
        }
        let leap = catchPose.leap
        if catchPose.fish > 0.025 {
            // From the pool to the jaw on one continuous arc. The tail
            // flexes, then draws into the mouth with each chew.
            let lift = 0.46 * 4 * leap * (1 - leap)
            let pos = pool + (jaw - pool) * leap + V2(0, lift)
            let angle = 0.66 * sin(leap * .pi) * (1-leap) - (0.46 + 0.34 * cos(t * 8)) * smooth(0.23, 0.95, leap)
            let dir = V2(cos(angle), sin(angle)), up = V2(-dir.y, dir.x)
            let amount = catchPose.fish
            func at(_ x: Double, _ y: Double) -> V2 {
                pos + amount * (dir * x + up * y)
            }
            let silver: Int32 = 0xEBDBB2, red: Int32 = 0xE85C43, blue: Int32 = 0x395D61
            let tail = at(0.49, 0.1 * sin(16 * t))
            let fin = at(0.66, 0.16 * sin(16 * t))
            for side in [-1.0, 1.0] {
                line(tail, fin + up * side * 0.137 * amount, 0.071 * amount, 0.018 * amount, blue)
            }
            line(at(0.18, 0), tail, 0.128 * amount, 0.041 * amount, red)
            line(at(0.06, 0.079), at(0.24, 0.196), 0.069 * amount, 0.01 * amount, blue)
            oval(at(0.097, 0), 0.338 * amount, 0.131 * amount, blue, angle)
            oval(at(0.126, -0.029), 0.298 * amount, 0.107 * amount, red, angle)
            oval(at(0.06, -0.085), 0.247 * amount, 0.042 * amount, silver, angle)
            oval(at(-0.146, -0.025), 0.116 * amount, 0.084 * amount, 0x799384, angle)
            oval(at(-0.182, 0.007), 0.025 * amount, 0.025 * amount, 0x191C22)
            for i in 0..<5 {
                oval(at(0.048 + 0.055 * Double(i), 0.053), 0.012 * amount, 0.012 * amount, 0x48281C)
            }
            for i in 0..<15 {
                let x = -0.095 + 0.026 * Double(i)
                let y = 0.046 + 0.014 * sin(28*x)
                line(at(x,y),at(x+0.018,y-0.02),0.004,0.002,0xE6CE96)
            }
            line(at(-0.112,0.064),at(-0.116,-0.046),0.008,0.004,0x483435)
            if leap > 0.97 {
                line(jaw + V2(-0.064, 0.039), jaw + V2(0.023, 0.058), 0.041, 0.024, 0x523123)
            }
        }
        if catchPose.splash > 0 {
            for i in 0..<16 {
                let v = Double(i) * 2.39996
                let age = (t + 7.64 - 0.063 * cos(v)) / (0.76 + 0.18 * sin(v))
                guard age > 0 && age < 1 else { continue }
                let delta = V2(cos(v) * age * 1.24, (0.52 + 0.33 * sin(v)) * 4 * age * (1 - age))
                let r = catchPose.splash * (0.054 - 0.028 * age)
                oval(pool + delta, r, r * 1.66, i % 3 == 0 ? 0x69BFCC : 0xDEFCFC, -cos(v) * 0.59)
            }
        }
    }
}
