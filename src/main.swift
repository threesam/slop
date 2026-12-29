import AppKit
import QuartzCore
import simd
import Metal

// Christmas Forest. Each 2.4 km leg crosses a valley and a mountain pass.
// The trail, winter wildlife, brushwork and lights share one seed.
typealias RGB = SIMD3<Double>
typealias V2 = SIMD2<Double>

// A new world every launch; PIXEL_SEED=<number> walks the same one again.
let fixedTest = ["--worlds-selftest", "--sizzle-selftest", "--snow-selftest", "--trail-selftest", "--sky-selftest", "--stream-selftest"].contains {
    CommandLine.arguments.contains($0)
}
let seed: UInt64 = fixedTest || portrait ? 21 :
    ProcessInfo.processInfo.environment["PIXEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 0...UInt64.max)

// 32 bits, so the GPU can run the same hash cheaply (Intel graphics has no
// 64-bit multiply): the shaders' H gives these exact numbers.
@inline(__always) func hash(_ a: Int, _ b: Int, _ c: Int = 0) -> Double {
    var h = UInt32(truncatingIfNeeded: a) &* 0x8da6b343 &+ UInt32(truncatingIfNeeded: b) &* 0xd8163841
        &+ UInt32(truncatingIfNeeded: c) &* 0xcb1ab31f &+ UInt32(truncatingIfNeeded: seed ^ (seed >> 32))
    h ^= h >> 16; h = h &* 0x7feb352d; h ^= h >> 15; h = h &* 0x846ca68b; h ^= h >> 16
    return Double(h >> 8) / 16777216
}

// Smooth value noise, roughly 0...1, features one unit apart.
func noise(_ x: Double, _ y: Double, _ k: Int = 0) -> Double {
    let fx = floor(x), fy = floor(y), xi = Int(fx), yi = Int(fy)
    let u = x - fx, v = y - fy, su = u * u * (3 - 2 * u), sv = v * v * (3 - 2 * v)
    let a = hash(xi, yi, k), b = hash(xi + 1, yi, k), c = hash(xi, yi + 1, k), d = hash(xi + 1, yi + 1, k)
    return a + (b - a) * su + (c - a) * sv + (a - b - c + d) * su * sv
}

func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}

struct ForestWeather {
    var clouds: Double, rain: Double, snow: Double, temperature: Double, wind: Double
    static let offline = ForestWeather(clouds: 0.35, rain: 0, snow: 0.3, temperature: -3, wind: 8)
    func mix(_ other: ForestWeather, _ k: Double) -> ForestWeather {
        ForestWeather(clouds: clouds + (other.clouds-clouds)*k, rain: rain + (other.rain-rain)*k,
                      snow: snow + (other.snow-snow)*k, temperature: temperature + (other.temperature-temperature)*k,
                      wind: wind + (other.wind-wind)*k)
    }
}
var forestWeather = ForestWeather.offline
func fixtureWeather() {
    switch ProcessInfo.processInfo.environment["PIXEL_WEATHER"] {
    case "clear": forestWeather = ForestWeather(clouds: 0.05, rain: 0, snow: 0, temperature: 22, wind: 5)
    case "rain": forestWeather = ForestWeather(clouds: 0.95, rain: 2, snow: 0, temperature: 13, wind: 18)
    case "snow": forestWeather = ForestWeather(clouds: 0.85, rain: 0, snow: 1, temperature: -4, wind: 8)
    default: break
    }
}
fixtureWeather()

// MARK: Light

struct Palette {
    let skyTop, skyLow, fog, light: RGB
    let dapple: Double
    let scene: Scene
    var stars: Bool { scene.sky.x >= 0.5 }

    init(_ scene: Scene) {
        self.scene = scene
        let k = scene.sky
        func blend(_ night: RGB, _ dawn: RGB, _ day: RGB, _ sunset: RGB) -> RGB {
            night*k.x + dawn*k.y + day*k.z + sunset*k.w
        }
        skyTop = blend([6,9,20], [125,120,170], [105,155,210], [95,80,140])
        skyLow = blend([18,24,38], [235,185,150], [178,198,190], [240,152,112])
        fog = blend([15,19,29], [180,158,140], [150,170,156], [168,126,112])
        light = blend([0.2,0.24,0.34], [1,0.84,0.72], [1.05,1.02,0.95], [1,0.76,0.6])
        dapple = 0.15*k.x + 0.5*(k.y+k.w) + 0.7*k.z
    }
}

func palette(_ date: Date = Date()) -> Palette {
    Palette(Scene(sky: Sky.automatic(secondsOfDay(localTime(date)))))
}

let fir = RGB(30, 66, 44), needle = RGB(34, 62, 40), redBark = RGB(108, 56, 40), bark = RGB(78, 56, 42)
let dryGrass = RGB(150, 140, 92), stone = RGB(118, 116, 112), farWoods = RGB(40, 64, 50)
let snow = RGB(232, 236, 244), trodden = RGB(196, 192, 190), soil = RGB(120, 98, 76)

// MARK: Path

// The path's heading is a sum of slow sines with random lengths and phases, so
// it wanders without ever turning tighter than ~20 m radius. Points are
// integrated every half metre as the walk needs them.
// Keeping the path since launch costs roughly 3 MB per day.
final class Path {
    let step = 0.5
    private var pts: [V2] = [.zero]
    let terms: [(a: Double, l: Double, p: Double)] = [(0.9, 70.0), (0.55, 28.0), (0.25, 12.0)].enumerated().map { i, t in
        (a: t.0 * (0.7 + 0.5 * hash(i, 1, 700)), l: t.1 * (0.8 + 0.45 * hash(i, 2, 700)), p: 2 * .pi * hash(i, 3, 700))
    }

    func heading(_ s: Double) -> Double { terms.reduce(0) { $0 + $1.a * sin(s / $1.l + $1.p) } }

    func point(_ s: Double) -> V2 {
        let s = max(0, s)
        while Double(pts.count - 2) * step < s {
            let th = heading((Double(pts.count) - 0.5) * step)
            pts.append(pts[pts.count - 1] + step * V2(sin(th), cos(th)))
        }
        let i = Int(s / step), t = s / step - Double(i)
        return pts[i] + (pts[i + 1] - pts[i]) * t
    }

    // Unit vector to the right of the direction of travel.
    func right(_ s: Double) -> V2 { let th = heading(s); return V2(cos(th), -sin(th)) }

    func halfWidth(_ s: Double) -> Double { 0.6 + 0.18 * sin(s / 9 + 1) + 0.12 * noise(s / 3, 0, 7) }
}

// MARK: Land

// Each lap of path has its mountain: a broad shoulder the path crosses at
// mid-lap, with a sharp peak standing off to each side.
let lap = 2400.0

struct Bump { let centre: V2; let height, radius, sharp: Double } // sharp 0 is a dome, else how pointed a peak

final class Land {
    let path: Path
    private var laps: [Int: [Bump]] = [:]

    init(_ path: Path) { self.path = path; for k in 0...4 { mountain(k) } }

    // A lap's mountain, laid out a few laps ahead of the walk.
    func mountain(_ k: Int) {
        guard laps[k] == nil else { return }
        let s = (Double(k) + 0.5) * lap, c = path.point(s), r = path.right(s), ahead = V2(-r.y, r.x)
        func h(_ i: Int) -> Double { hash(k, i, 900) }
        let side: Double = h(0) < 0.5 ? 1 : -1
        // Peaks must not intersect the walking path, including nearby laps
        // that can loop back through the same valley. Move a peak outward
        // rather than accepting a cliff directly under a later section.
        func peak(_ direction: Double, _ offset: Double, _ forward: Double,
                  _ height: Double, _ radius: Double, _ sharp: Double) -> Bump? {
            for attempt in 0..<12 {
                let centre = c + r * direction * (offset + Double(attempt) * 300) + ahead * forward
                var clear = true
                let from = max(0, s - 6 * lap), to = s + 6 * lap
                for distance in stride(from: from, through: to, by: 20) {
                    if simd_distance(path.point(distance), centre) < radius + 30 {
                        clear = false
                        break
                    }
                }
                if clear { return Bump(centre: centre, height: height, radius: radius, sharp: sharp) }
            }
            return nil
        }
        var mountain = [Bump(centre: c, height: 140 + 50 * h(1), radius: 520, sharp: 0)]
        if let b = peak(side, 720 + 200 * h(2), 300 * h(3) - 150, 380 + 220 * h(4), 420 + 80 * h(5), 2.2) { mountain.append(b) }
        if let b = peak(-side, 700 + 250 * h(6), 400 * h(7) - 100, 240 + 160 * h(8), 340 + 80 * h(9), 2) { mountain.append(b) }
        laps[k] = mountain
        laps = laps.filter { $0.key >= k - 6 } // k runs four laps ahead; these are long behind
    }

    var bumps: [Bump] { laps.values.flatMap { $0 } }

    // (height above the valley floor in metres, how wooded 0...1): rolling
    // ground plus mountains, thinning to a treeline. The GPU computes the same
    // thing per pixel (`land` in the shaders); keep the two in step.
    func sample(_ p: V2) -> SIMD2<Double> {
        var e = 7 * noise(p.x / 90, p.y / 90, 20) + 2 * noise(p.x / 23, p.y / 23, 21)
        for bumps in laps.values {
            for b in bumps {
                let d2 = simd_distance_squared(p, b.centre)
                guard d2 < b.radius * b.radius else { continue }
                let u = d2.squareRoot() / b.radius
                e += b.sharp == 0 ? b.height * (1 - u) * (1 - u) * (1 + 2 * u)
                    : b.height * pow(1 - u, b.sharp) * (0.8 + 0.4 * noise(p.x / 70, p.y / 70, 24))
            }
        }
        return SIMD2(e, smooth(165, 110, e) * smooth(0.3, 0.6, noise(p.x / 140, p.y / 140, 22)))
    }

    func height(_ p: V2) -> Double { sample(p).x }
}

// MARK: Moods

// What a stretch of forest is like. Kept as a vector so two can be blended.
struct Mood {
    let v: SIMD8<Double>
    var firs: Double { v[0] }      // chance each tree try grows
    var giants: Double { v[1] }    // share of trees that are redwoods
    var lit: Double { v[2] }       // share of firs strung with lights
    var rocks: Double { v[3] }
    var grass: Double { v[4] }
    var spread: Double { v[5] }    // metres; how far trees scatter from the path
    var haze: Double { v[6] }      // 0 clear air ... 1 thick snowy air
    var snowfall: Double { v[7] }
    func mix(_ o: Mood, _ k: Double) -> Mood { Mood(v: v + (o.v - v) * k) }
}

// Every 54 m (about a minute) the forest takes one of these moods, never the
// same twice running, blending into the next over the last 10 m. Christmas
// firs come up most often.
let moods: [(weight: Double, mood: Mood)] = [
    (3, Mood(v: [1, 0.08, 0.15, 0.4, 0.5, 7, 0.9, 0.6])),        // Christmas firs
    (2, Mood(v: [0.9, 0.55, 0.06, 0.3, 0.4, 8, 0.92, 0.35])),    // a grove of giants among the firs
    (1.5, Mood(v: [0.22, 0.05, 0.25, 0.35, 1, 16, 0.55, 0.25])), // a clearing, with a view
    (1, Mood(v: [0.5, 0, 0.1, 1, 0.3, 10, 0.7, 0.5])),           // rocky ground
    (1.5, Mood(v: [1, 0.1, 0.6, 0.3, 0.4, 7, 0.85, 0.9])),       // lit firs, snowing harder
]

func zone(_ i: Int) -> Int {
    func pick(_ i: Int) -> Int {
        var r = hash(i, 0, 800) * moods.reduce(0) { $0 + $1.weight }
        for (k, m) in moods.enumerated() { r -= m.weight; if r < 0 { return k } }
        return 0
    }
    let a = pick(i)
    return a == pick(i - 1) ? (a + 1) % moods.count : a
}

func mood(_ s: Double) -> Mood {
    let u = s / 54, i = Int(floor(u)), k = smooth(0.82, 1, u - floor(u))
    let a = moods[zone(i)].mood
    return k > 0 ? a.mix(moods[zone(i + 1)].mood, k) : a
}

// MARK: Forest

// Every 270 m the trees change kind, never the same twice
// running, mixing over the last 40 m: Christmas firs, Japanese pines, bare
// winter trees, birches.
let forests = ["fir", "pine", "bare", "birch"]
let onlyForest = ProcessInfo.processInfo.environment["FOREST"].flatMap { forests.firstIndex(of: $0) } // for stills

func species(_ s: Double, _ r: Double) -> Int {
    if let k = onlyForest { return k }
    func pick(_ i: Int) -> Int {
        let n = forests.count, a = Int(hash(i, 0, 810) * Double(n)), b = Int(hash(i - 1, 0, 810) * Double(n))
        return a == b ? (a + 1) % n : a
    }
    let u = s / 270, i = Int(floor(u))
    return r < smooth(0.85, 1, u - floor(u)) ? pick(i + 1) : pick(i)
}

enum Kind { case fir, giant, grass, rock, fern, mushroom, log, deer, guest, cable, camp, bridgePost, skater, cabin, fox, bear, track }

// One thing standing in the forest. Sizes in metres: `crown` is the branches'
// (or tuft's, or rock's) half-width at the bottom, `base` where branches start.
struct Thing {
    let kind: Kind
    let height, trunk, crown, base, tint: Double
    let id: Int
    var pos = V2.zero
    var elev = 0.0 // the ground under it
    var station = 0.0 // metres along the trail at which this thing grew
    var species = 0 // for trees: which kind of forest it grew in, see `forests`

    // How far it keeps from the path's edge: firs by their lowest branches and
    // giants by their flared foot, so nothing hangs over the walk; rocks by half
    // their width; grass may touch it.
    var margin: Double {
        switch kind {
        case .fir: return crown * 0.85 + 0.3
        case .giant: return 0.8 + trunk * 1.7
        case .rock: return crown * 0.6
        case .grass, .fern, .mushroom, .deer, .guest, .cable, .camp, .bridgePost, .skater, .cabin, .fox, .bear, .track: return 0.05
        case .log: return crown * 0.65
        }
    }
}

// Things are grown per 2 m stretch of path, on demand, and never on the path:
// 6 tree tries thinning out with distance, 10 rocks or grass tufts near the
// edges, all by the stretch's mood and how high up it is.
final class Forest {
    let path = Path()
    lazy var land = Land(path)
    private var bins: [Int: [Thing]] = [:]

    func things(_ bin: Int) -> [Thing] {
        if let t = bins[bin] { return t }
        let t = grow(bin)
        bins[bin] = t
        if bins.count > 400 { bins = bins.filter { abs($0.key - bin) < 150 } }
        return t
    }

    private var lastCrossing: WinterCrossing?
    func winterCrossing(near s: Double) -> WinterCrossing? {
        let k = WinterCrossing.number(near: s)
        if lastCrossing?.number != k {
            lastCrossing = WinterCrossing(k, path: path, land: land)
        }
        guard let crossing = lastCrossing, crossing.station - s > -crossing.extent - 5 else { return nil }
        return crossing
    }

    private var groves: [Int: ChristmasGrove] = [:]
    func christmasGroves(around station: Double) -> [Int: ChristmasGrove] {
        // Decide tree spacing before its first bin enters the renderer.
        let span = ChristmasGrove.index(at: station - 32)...ChristmasGrove.index(at: station + 104)
        for i in span where groves[i] == nil {
            groves[i] = ChristmasGrove(forest: self, index: i)
        }
        if groves.count > span.count { groves = groves.filter { span.contains($0.key) } }
        return groves
    }

    private func grow(_ bin: Int) -> [Thing] {
        var out: [Thing] = []
        let m = mood((Double(bin) + 0.5) * 2)
        for i in 0..<16 {
            func r(_ k: Int) -> Double { hash(bin, i, k) }
            let s = (Double(bin) + r(1)) * 2, side: Double = i % 2 == 0 ? 1 : -1, id = bin &* 31 &+ i
            let a = r(4), b = r(5), e = land.height(path.point(s))
            var thing: Thing, d: Double
            if i < 6 {
                guard r(2) < m.firs * smooth(165, 110, e) else { continue } // the treeline
                let sp = species(s, r(11))
                if sp < 2 && r(7) < m.giants * smooth(70, 20, e) { // redwoods only low down, among evergreens
                    let height = 30 + a * 45
                    thing = Thing(kind: .giant, height: height, trunk: 0.3 + a * a, crown: 3 + a * 3,
                                  base: max(7, height * (0.35 + 0.2 * b)), tint: r(6), id: id)
                    d = min(45, -log(1 - r(3) * 0.995) * m.spread * 1.2)
                } else {
                    let height = (4 + a * 11) * (1 - 0.45 * smooth(90, 160, e)) // stunted near the treeline
                    thing = Thing(kind: .fir, height: height, trunk: 0, crown: height * (0.26 + 0.08 * b),
                                  base: 0.3 + b * 0.5, tint: r(6), id: id)
                    thing.species = sp
                    d = min(40, -log(1 - r(3) * 0.995) * m.spread)
                }
            } else {
                let rocks = m.rocks + 0.8 * smooth(110, 170, e) // rockier above the trees
                guard r(9) < min(1, rocks + m.grass) else { continue }
                if r(2) * (rocks + m.grass) < rocks {
                    let height = 0.15 + a * a * (0.8 + 0.6 * min(1, rocks))
                    thing = Thing(kind: .rock, height: height, trunk: 0, crown: height * (1.2 + b * 0.8), base: 0, tint: r(6), id: id)
                } else {
                    let kind: Kind = e < 100 && r(12) < 0.12 ? .mushroom : (e < 100 && r(12) < 0.40 ? .fern : (r(12) < 0.49 ? .log : .grass))
                    switch kind {
                    case .mushroom: thing = Thing(kind: kind, height: 0.16 + a * 0.20, trunk: 0, crown: 0.09 + b * 0.12, base: 0, tint: r(6), id: id)
                    case .fern: thing = Thing(kind: kind, height: 0.25 + a * 0.45, trunk: 0, crown: 0.22 + b * 0.28, base: 0, tint: r(6), id: id)
                    case .log: thing = Thing(kind: kind, height: 0.22 + a * 0.27, trunk: 0, crown: 0.55 + b * 0.70, base: 0, tint: r(6), id: id)
                    default: thing = Thing(kind: kind, height: 0.2 + a * 0.35, trunk: 0, crown: 0.1 + b * 0.2, base: 0, tint: r(6), id: id)
                    }
                }
                d = pow(r(3), 1.5) * 6 * m.spread / 7
            }
            thing.pos = path.point(s) + side * (path.halfWidth(s) + thing.margin + 0.05 + d) * path.right(s)
            var j = max(0, s - 40), clear = true
            while j < s + 40 {
                if simd_distance(path.point(j), thing.pos) < path.halfWidth(j) + thing.margin { clear = false; break }
                j += 0.5
            }
            guard clear else { continue }
            thing.station = s
            thing.elev = land.height(thing.pos)
            out.append(thing)
        }
        return out
    }
}


// MARK: Trees grown from rules

let birchBark = RGB(226, 222, 210), twig = RGB(96, 72, 64)
struct Pad { let c: V2; let rx, ry: Double; let k: Int }
struct Seg { let a, b: V2; let ra, rb: Double; var kind = 0 } // 0 bark, 1 birch, 4 twig
struct Pine { var wood: [Seg] = []; var pads: [Pad] = [] }
// A tree grown from its id, by the kind of forest it stands in.
func treeFor(_ th: Thing) -> Pine {
    th.species == 1 ? pineTree(th) : bareTree(th, birch: th.species == 3)
}

func pineTree(_ th: Thing) -> Pine {
    var pine = Pine()
    let id = th.id, H = th.height, reach = th.crown
    func r(_ k: Int) -> Double { hash(id, k, 900) }
    var pts = [V2.zero], ang = (r(1) - 0.5) * 0.3
    let n = 7, r0 = 0.045 * H + 0.06
    for i in 0..<n {
        ang += (r(10 + i) - 0.5) * 0.35 - ang * 0.25
        let p = pts.last! + V2(sin(ang), cos(ang)) * (H / Double(n))
        pine.wood.append(Seg(a: pts.last!, b: p, ra: r0 * (1 - 0.8 * Double(i) / Double(n)), rb: r0 * (1 - 0.8 * Double(i + 1) / Double(n))))
        pts.append(p)
    }
    func onTrunk(_ f: Double) -> V2 { let u = f * Double(n), i = min(n - 1, Int(u)); return pts[i] + (pts[i + 1] - pts[i]) * (u - Double(i)) }
    let count = 3 + Int(r(2) * 6), sway = (r(3) - 0.5) * 0.8 // some trees lean one way, branches and all
    var k = 0
    func cloud(_ c: V2, _ rx: Double) {
        let lobes = 3 + Int(r(300 + k) * 3)
        for l in 0..<lobes {
            let q = (Double(l) + 0.5) / Double(lobes) * 2 - 1
            let lr = rx * (0.38 + 0.25 * r(400 + k * 8 + l)) * (1 - 0.35 * abs(q))
            let lc = c + V2(q * rx * 0.7, rx * 0.12 * (1 - q * q) + rx * 0.1 * (r(500 + k * 8 + l) - 0.5))
            pine.pads.append(Pad(c: lc, rx: lr, ry: lr * 0.55, k: id &* 31 &+ k * 8 &+ l))
        }
        k += 1
    }
    for j in 0..<count {
        let hf = 0.28 + 0.62 * (Double(j) + r(30 + j) * 0.8) / Double(count)
        var side: Double = j % 2 == 0 ? 1 : -1
        if r(50 + j) < 0.2 { side = -side }
        let L = min(reach * 0.7, H * 0.42 * pow(1 - hf, 0.7) * (0.6 + 0.8 * r(70 + j)) + 0.3)
        var p = onTrunk(hf), a = side * (1.05 + 0.45 * r(90 + j)) + sway
        let segs = 3, th0 = r0 * (1 - 0.8 * hf) * 0.7
        for q in 0..<segs {
            a += side * (q == segs - 1 ? -0.45 : 0.15) // droops, then the tip turns up
            let nxt = p + V2(sin(a), cos(a)) * (L / Double(segs))
            pine.wood.append(Seg(a: p, b: nxt, ra: th0 * (1 - 0.6 * Double(q) / Double(segs)), rb: th0 * (1 - 0.6 * Double(q + 1) / Double(segs))))
            if q == 1 && r(110 + j) < 0.6 {
                let ta = a - side * 0.7, tl = L * 0.35, tip = nxt + V2(sin(ta), cos(ta)) * tl
                pine.wood.append(Seg(a: nxt, b: tip, ra: th0 * 0.35, rb: th0 * 0.2))
                cloud(tip, tl * 0.8 + 0.25)
            }
            p = nxt
        }
        let rx = L * (0.4 + 0.3 * r(130 + j)) + 0.3
        cloud(p + V2(-side * rx * 0.2, rx * 0.1), rx)
    }
    cloud(pts.last!, 0.1 * H + 0.35)
    pine.pads.sort { $0.c.y > $1.c.y } // upper pads lie over lower ones
    return pine
}

// A winter tree with no leaves: a trunk that forks, and forks again, five times.
// Birches grow narrower and more upright, white with dark marks.
func bareTree(_ th: Thing, birch: Bool) -> Pine {
    var t = Pine(), n = 0
    let id = th.id, H = th.height * (birch ? 1.15 : 1)
    func r() -> Double { n += 1; return hash(id, n, 901) }
    func grow(_ p: V2, _ a: Double, _ len: Double, _ rad: Double, _ depth: Int) {
        let a2 = a + (r() - 0.5) * 0.35
        let mid = p + V2(sin(a), cos(a)) * len * 0.5, end = mid + V2(sin(a2), cos(a2)) * len * 0.5
        let kind = birch ? (depth >= 3 ? 1 : 4) : 0
        t.wood.append(Seg(a: p, b: mid, ra: rad, rb: rad * 0.88, kind: kind))
        t.wood.append(Seg(a: mid, b: end, ra: rad * 0.88, rb: rad * 0.75, kind: kind))
        guard depth > 0 else { return }
        let kids = r() < 0.3 ? 3 : 2, spread = birch ? 0.32 : 0.62
        for c in 0..<kids {
            let side = kids == 2 ? (c == 0 ? -1.0 : 1.0) : Double(c - 1)
            var ca = a2 + side * spread * (0.6 + 0.8 * r())
            ca -= ca * (birch ? 0.3 : 0.08) // reaching back up
            if !birch && abs(ca) > 0.9 { ca += 0.2 * (ca > 0 ? 1 : -1) } // long limbs sag
            grow(end, ca, len * (0.62 + 0.2 * r()), rad * 0.66, depth - 1)
        }
    }
    grow(.zero, (r() - 0.5) * 0.2, H * (birch ? 0.4 : 0.34), (0.04 * H + 0.08) * (birch ? 0.6 : 1), 5)
    return t
}

// Fine-line ink by default. LOOK=colour keeps the prior colour look; LOOK=cycle alternates per lap.
func woodblock(_ t: Double) -> Bool {
    switch ProcessInfo.processInfo.environment["LOOK"] {
    case "colour": return false
    case "cycle": return Int(walked(t) / lap) % 2 == 1
    default: return true
    }
}
func walked(_ t: Double) -> Double { 60 + t * walkSpeed }

let walkSpeed = 0.4 // metres a second, an unhurried walk
let stepLength = 0.405

// One rise per footfall, one weight transfer per pair. Use travelled
// distance so stopping or switching looks preserves the phase.
func walkingOffset(_ distance: Double) -> V2 {
    let phase = distance * .pi / stepLength
    return V2(0.007 * sin(phase), -0.012 * cos(2 * phase) + 0.0015 * sin(4 * phase))
}

func checkSteps() {
    var last = walkingOffset(0)
    for i in 1...240 {
        let distance = Double(i) * walkSpeed / 60
        let step = walkingOffset(distance), next = walkingOffset(distance + stepLength)
        precondition(abs(step.x) <= 0.0071 && abs(step.y) < 0.013)
        precondition(abs(next.x + step.x) < 1e-8 && abs(next.y - step.y) < 1e-8)
        precondition(simd_distance(step, last) < 0.0018)
        last = step
    }
    precondition(walkingOffset(stepLength * 0.5).y > 0.011 && walkingOffset(0).y < -0.011)
}

// MARK: GPU

// The shapes the shaders read; each mirrors a struct at the top of shaders.swift.
struct GU {
    var cam = SIMD2<Float>(), fwd = SIMD2<Float>(), rgt = SIMD2<Float>()
    var f: Float = 0, cx: Float = 0, yh: Float = 0, eyeAlt: Float = 0
    var haze: Float = 0, t: Float = 0, yaw: Float = 0, dapple: Float = 0
    var skyTop = SIMD4<Float>(), skyLow = SIMD4<Float>(), fogc = SIMD4<Float>(), light = SIMD4<Float>()
    var w: Int32 = 0, h: Int32 = 0, stars: Int32 = 0, nBumps: Int32 = 0
    var sCam: Float = 0, sOff: Float = 0, nPts: Int32 = 0, woodblock: Int32 = 0
    var terms = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
    var weather = SIMD4<Float>()
    var stream = SIMD4<Float>(), banks = SIMD4<Float>(), deck = SIMD4<Float>()
    var edgeFade: Float = 0, lamplight: Float = 0, flow: Float = 0, baking: Float = 0
}
struct GBump { var c: SIMD2<Float>; var height, radius, sharp: Float; var p0: Float = 0, p1: Float = 0, p2: Float = 0 }
struct GT { var su, sb, sc, z, fz, alpha, height, crown, base, trunk, tint: Float; var id: Int32; var decoration: Float; var species, p0, p1: Int32 }
// type: 1 fir tiers, 2 fir trunk, 3 redwood tiers, 4 redwood trunk, 5 grass, 6 rock, 7 pad, 8+ wood of Seg.kind
struct GP { var p = SIMD4<Float>(), q = SIMD2<Float>(); var thing: Int32 = 0, type: Int32 = 0 }

func f4(_ c: RGB) -> SIMD4<Float> { SIMD4(Float(c.x), Float(c.y), Float(c.z), 0) }

// A tree's pads and wood as GPU shapes, in drawing order (far to near, so
// what the CPU drew first, and so lies on top, goes last).
var primCache: [Int: [GP]] = [:]
func primsFor(_ th: Thing) -> [GP] {
    if let p = primCache[th.id] { return p }
    if primCache.count > 4000 { primCache = [:] } // Regrowing a tree is cheap.
    let tree = treeFor(th)
    var out: [GP] = []
    for s in tree.wood.reversed() {
        out.append(GP(p: SIMD4(Float(s.a.x), Float(s.a.y), Float(s.b.x), Float(s.b.y)), q: SIMD2(Float(s.ra), Float(s.rb)), type: Int32(8 + s.kind)))
    }
    for pad in tree.pads.reversed() {
        out.append(GP(p: SIMD4(Float(pad.c.x), Float(pad.c.y), Float(pad.rx), Float(pad.ry)),
                      q: SIMD2(Float(bitPattern: UInt32(truncatingIfNeeded: pad.k)), 0), type: 7))
    }
    primCache[th.id] = out
    return out
}

// The CPU must never overwrite a shared upload while Metal still reads it.
// Three independent slots bound latency even if the GPU falls behind. Private
// textures are only accessed on the one ordered Metal queue.
final class FrameSlot {
    let available = DispatchSemaphore(value: 1)
    var uploads: [Int: MTLBuffer] = [:]
}

// Per screen size: the working textures and buffers, kept between frames.
final class Targets {
    let things, near, mask, snowfall: MTLTexture
    // Only the Van Gogh look uses these. Each display size has its own
    // horizon reference. Keep only the skies needed for the current blend.
    var skies = [MTLTexture?](repeating: nil, count: 4)
    var skyAnchor: SIMD2<Float>?
    private(set) lazy var canvas: MTLTexture = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: output.width, height: output.height, mipmapped: false)
        d.storageMode = .private
        d.usage = [.renderTarget, .shaderRead]
        return output.device.makeTexture(descriptor: d)!
    }()
    // The native winter path never needs the large print scratch texture.
    private(set) lazy var final: MTLTexture = {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: output.width, height: output.height, mipmapped: false)
        desc.storageMode = .private
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        return output.device.makeTexture(descriptor: desc)!
    }()
    let depth, zz, key, lum, edge, nearZ: MTLBuffer
    let output: MTLTexture
    init(_ d: MTLDevice, _ w: Int, _ h: Int) {
        func tex(_ f: MTLPixelFormat, _ usage: MTLTextureUsage) -> MTLTexture {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            t.usage = usage; t.storageMode = .private
            return d.makeTexture(descriptor: t)!
        }
        output = tex(.bgra8Unorm, [.shaderRead, .shaderWrite])
        things = tex(.rgba16Float, [.renderTarget, .shaderRead]); near = tex(.r32Float, [.renderTarget, .shaderRead])
        snowfall = tex(.r8Unorm, [.renderTarget, .shaderRead])
        mask = tex(.r32Float, [.renderTarget, .shaderRead])
        func buf(_ bytes: Int) -> MTLBuffer { d.makeBuffer(length: w * h * bytes, options: .storageModePrivate)! }
        depth = buf(4); zz = buf(4); key = buf(2); lum = buf(4); edge = buf(1); nearZ = buf(4)
    }
}

// SIZZLE briefly interrupts power to the holiday bulbs. Use each bulb's
// existing phase and its host ID so moving the camera never reseeds it.
// The newest hit restarts the response, even during a roll.
struct GarlandFlicker {
    private var start: Double?
    private var strike = 0
    mutating func hit(_ t: Double) {
        start = t
        strike &+= 1
    }

    func apply(at time: Double, to marks: inout [GP], things: [GT]) {
        guard let start, time >= start, time-start < 0.55 else { return }
        let age = time-start
        for i in marks.indices where marks[i].type == 16 {
            let bulb = marks[i]
            let phase = hash(Int(things[Int(bulb.thing)].id), Int(bulb.p.w.bitPattern), 4917 &+ strike)
            let t = age - 0.032*phase
            // A quick dip, a little flare and a softer, staggered dropout.
            // q.y is zero at rest. Only the bulbs receive this modulation.
            let dip = smooth(-0.018,0.018,t) * (1-smooth(0.056,0.108,t))
            let flare = smooth(0.076,0.123,t) * (1-smooth(0.123,0.184,t))
            let lag = t-0.095*phase
            let flutter = smooth(0.128,0.18,lag) * (1-smooth(0.204,0.31,lag))
            let settle = smooth(0.278,0.318,lag) * (1-smooth(0.318,0.42,lag))
            marks[i].q.y = Float(-(0.92-0.23*phase)*dip + 0.36*flare
                                  - (0.35+0.45*phase)*flutter + 0.13*settle)
        }
    }
}

// Only the walk needs the forest shaders and the brush texture.
private struct ForestPipelines {
    let thingsPSO, spritePSO, pathPSO, flakePSO, snowfallPSO, opaqueBakePSO, bakePSO: MTLRenderPipelineState
    let groundK, shadeK, keysK, edgesK, inkK, squaresK, lineK: MTLComputePipelineState
    let brushPSO, streamPSO, trailPSO, objectPSO, platePSO, clearPSO: MTLRenderPipelineState
    let streamK: MTLComputePipelineState
    let landscapeK, trailK, linenK: MTLComputePipelineState
    let bristleAtlas: MTLTexture

    init(_ device: MTLDevice, _ queue: MTLCommandQueue) {
        let lib = try! device.makeLibrary(source: "#define SEED \(seed)UL\n" + shaderSource, options: nil)
        func pso(_ v: String, _ f: String, _ formats: [MTLPixelFormat], over: Bool = false, premultiplied: Bool = false, blendBoth: Bool = false) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v)
            d.fragmentFunction = lib.makeFunction(name: f)
            for (i, fmt) in formats.enumerated() { d.colorAttachments[i].pixelFormat = fmt }
            for i in formats.indices where over && (i == 0 || blendBoth) {
                let a = d.colorAttachments[i]!
                a.isBlendingEnabled = true
                a.sourceRGBBlendFactor = premultiplied ? .one : .sourceAlpha; a.sourceAlphaBlendFactor = .one
                a.destinationRGBBlendFactor = .oneMinusSourceAlpha; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try! device.makeRenderPipelineState(descriptor: d)
        }
        opaqueBakePSO = pso("thingV", "bakeF", [.rgba8Unorm])
        bakePSO = pso("thingV", "bakeF", [.rgba8Unorm], over: true, premultiplied: true)
        thingsPSO = pso("thingV", "thingF", [.rgba16Float, .r32Float], over: true, premultiplied: true)
        spritePSO = pso("thingV", "spriteF", [.rgba16Float, .r32Float], over: true, premultiplied: true)
        snowfallPSO = pso("flakeV", "flakeF", [.r8Unorm], over: true)
        pathPSO = pso("pathV", "pathF", [.r32Float])
        flakePSO = pso("flakeV", "flakeF", [.rgba32Float], over: true)
        func k(_ n: String) -> MTLComputePipelineState { try! device.makeComputePipelineState(function: lib.makeFunction(name: n)!) }
        groundK = k("ground"); shadeK = k("shade"); keysK = k("printKeys"); edgesK = k("printEdges"); inkK = k("printInk"); squaresK = k("squares"); lineK = k("lineDrawing")
        brushPSO = pso("ribbonV", "ribbonF", [.bgra8Unorm], over: true)
        trailPSO = pso("trailV", "trailF", [.bgra8Unorm], over: true)
        objectPSO = pso("ribbonV", "objectF", [.bgra8Unorm], over: true)
        platePSO = pso("ribbonV", "plateF", [.bgra8Unorm, .bgra8Unorm], over: true, blendBoth: true)
        clearPSO = pso("clearV", "clearF", [.bgra8Unorm, .bgra8Unorm])
        streamPSO = pso("streamV", "streamF", [.bgra8Unorm], over: true)
        streamK = k("paintStream")
        landscapeK = k("paintLand"); trailK = k("paintTrail"); linenK = k("finishPainting")
        precondition(MemoryLayout<BrushMark>.stride == 64)
        // Sixteen flat, split and round brush tips. Precompute once so the
        // fragments only have to sample their individual bristles.
        let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 384, height: 128*16, mipmapped: true)
        bd.storageMode = .private
        bd.usage = [.shaderRead, .shaderWrite]
        bristleAtlas = device.makeTexture(descriptor: bd)!
        let startup = queue.makeCommandBuffer()!
        let stamp = startup.makeComputeCommandEncoder()!
        stamp.setComputePipelineState(k("mixBristles"))
        stamp.setTexture(bristleAtlas, index: 0)
        stamp.dispatchThreads(MTLSize(width: bd.width, height: bd.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        stamp.endEncoding()
        let mip = startup.makeBlitCommandEncoder()!
        mip.generateMipmaps(for: bristleAtlas)
        mip.endEncoding()
        startup.commit()
        precondition(MemoryLayout<GU>.size == 288 && MemoryLayout<GT>.stride == 64 && MemoryLayout<GP>.stride == 32 && MemoryLayout<GBump>.stride == 32)
    }
}

enum RenderMode {
    case forest, library, cover, worlds, ascent, ascentPOV

    var title: String {
        switch self {
        case .forest: return portrait ? "Fireside" : "Christmas Forest"
        case .library: return "Library Fall"
        case .cover: return "Library Fall • Cover"
        case .worlds: return "Three Worlds"
        case .ascent: return "Ascent"
        case .ascentPOV: return "Ascent • First Person"
        }
    }
}

final class GPU {
    private lazy var pipelines = ForestPipelines(device, queue)
    private enum Alternate {
        case library(LibraryFall)
        case worlds(StairWorld)
        case ascent(Ascent)
    }
    private let alternate: Alternate?

    func steer(_ input: LibraryFall.Input) {
        if case let .library(fall) = alternate { fall.steer(input) }
    }

    let device: MTLDevice, queue: MTLCommandQueue
    private lazy var atlas = TreeAtlas(device: device)
    private var trailPaint: MTLTexture?
    private lazy var plates: [MTLTexture] = {
        let size = BrushForest.atlasSize
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.x, height: size.y, mipmapped: false)
        d.storageMode = .private; d.usage = [.renderTarget, .shaderRead]
        return (0..<2).map { _ in device.makeTexture(descriptor: d)! }
    }()
    var snow = BranchSnow()
    var flicker = GarlandFlicker()
    private var playback = ShowClock()

    func show(_ forest: Forest, _ t: Double, _ w: Int, _ h: Int,
              clock: Double = localTime(), presenting drawables: [CAMetalDrawable]? = nil) -> MTLTexture {
        let (scene, effects) = playback.sample(clock: clock, elapsed: t, update: schedule?.snapshot())
        if effects.contains(.shake) { snow.hit(t) }
        if effects.contains(.sizzle) { flicker.hit(t) }
        return render(forest, t, w, h, Palette(scene), christmas: true, painting: paintedLook, presenting: drawables)
    }

    private var testView = GU()
    private var streamPaint: MTLTexture?
    private let brush = BrushForest()
    private var field: MTLBuffer?
    private var targets: [SIMD2<Int>: Targets] = [:]
    private let slots = (0..<3).map { _ in FrameSlot() }
    private var slotIndex = 0
    private var slot: FrameSlot { slots[slotIndex] }
    func reserve() -> Bool {
        let next = (slotIndex + 1) % slots.count
        guard slots[next].available.wait(timeout: .now()) == .success else { return false }
        slotIndex = next
        return true
    }
    func cancelReservation() { slot.available.signal() }

    init(scene: RenderMode = .forest) {
        // Use the GPU already driving the display.
        // This avoids a cross-GPU copy when an external monitor is attached.
        let displayGPU = CGDirectDisplayCopyCurrentMetalDevice(CGMainDisplayID())
        let device = displayGPU ?? MTLCopyAllDevices().first { $0.isLowPower } ?? MTLCreateSystemDefaultDevice()!
        self.device = device
        queue = device.makeCommandQueue()!
        switch scene {
        case .forest: alternate = nil
        case .library, .cover:
            alternate = .library(LibraryFall(device, seed: seed, firstPerson: scene == .library, pursuit: true))
        case .worlds:
            let source = "#define SEED \(seed)UL\n" + stairShaderSource
            let lib = try! device.makeLibrary(source: source, options: nil)
            alternate = .worlds(StairWorld(device, lib, themed: true))
        case .ascent, .ascentPOV:
            alternate = .ascent(Ascent(device, seed: seed, firstPerson: scene == .ascentPOV))
        }
    }

    // A shared buffer holding `a`, reused (and grown) frame to frame per slot.
    private func upload<T>(_ slot: Int, _ a: [T]) -> MTLBuffer {
        let n = max(16, a.count * MemoryLayout<T>.stride)
        if (self.slot.uploads[slot]?.length ?? 0) < n { self.slot.uploads[slot] = device.makeBuffer(length: n * 2, options: .storageModeShared) }
        let b = self.slot.uploads[slot]!
        a.withUnsafeBytes { if let p = $0.baseAddress { b.contents().copyMemory(from: p, byteCount: $0.count) } }
        return b
    }

    private func finishFrame(_ cb: MTLCommandBuffer, _ out: MTLTexture, _ direct: Bool,
                             _ drawables: [CAMetalDrawable]?) -> MTLTexture {
        if let drawables {
            if !drawables.isEmpty {
                if !direct {
                    let blit = cb.makeBlitCommandEncoder()!
                    for drawable in drawables { blit.copy(from: out, to: drawable.texture) }
                    blit.endEncoding()
                }
                for drawable in drawables { cb.present(drawable) }
            }
            let available = slot.available
            cb.addCompletedHandler { frame in
                if let e = frame.error { NSLog("slop: GPU frame failed: \(e)") }
                available.signal()
            }
            cb.commit()
        } else { // Still exports and single-frame profiling need a finished image.
            cb.commit()
            cb.waitUntilCompleted()
            guard cb.status == .completed else {
                fputs("Offscreen GPU frame failed. Stopping before writing pixels.\n", stderr)
                exit(1)
            }
        }
        return out
    }

    func render(_ forest: Forest, _ t: Double, _ w: Int, _ h: Int, _ pal: Palette, print woodblock: Bool = false,
                christmas winterScene: Bool = CommandLine.arguments.contains("--christmas"),
                painting: Bool = CommandLine.arguments.contains("--vangogh"),
                presenting drawables: [CAMetalDrawable]? = nil) -> MTLTexture {
        precondition(w > 0 && h > 0, "frame dimensions must be positive")
        if let alternate {
            let cb = queue.makeCommandBuffer()!
            let direct = drawables?.count == 1
            let target = direct ? drawables?.first?.texture : nil
            let out: MTLTexture
            switch alternate {
            case .library(let fall): out = fall.encode(cb, t, w, h, into: target)
            case .worlds(let stairs): out = stairs.encode(cb, t, w, h, pal, into: target)
            case .ascent(let ascent): out = ascent.encode(cb, t, w, h, into: target)
            }
            return finishFrame(cb, out, direct, drawables)
        }
        let christmas = winterScene || painting
        let path = forest.path, land = forest.land
        let s = portrait ? walked(10) : walked(t)
        let k = Int(s / lap)
        for j in max(0, k - 1)...(k + 4) { land.mountain(j) }
        // Aim using only the centreline. Small footfalls translate the eyes
        // without pitching, rolling or steering the horizon.
        let crossing = christmas ? forest.winterCrossing(near: s) : nil
        func trail(_ station: Double) -> V2 {
            crossing?.trail(station, path: path) ?? path.point(station)
        }
        func elevation(_ p: V2) -> Double {
            let natural = land.height(p)
            guard let crossing else { return natural }
            return crossing.height(crossing.local(p), natural: natural)
        }
        let center = trail(s), ground = elevation(center), step = walkingOffset(s - 60)
        let camp = portrait ? forest.christmasGroves(around: s).values.flatMap { $0.extras }
            .filter { $0.kind == .camp && $0.station > s }.min { $0.station < $1.station } : nil
        let ahead = (camp?.pos ?? trail(s + 4)) - center, yaw = atan2(ahead.x, ahead.y)
        let fwd = V2(sin(yaw), cos(yaw)), rgt = V2(cos(yaw), -sin(yaw))
        let cam = center + rgt * step.x, eyeAlt = ground + 1.62 + step.y
        let climb = max(-0.4, min(0.4, (elevation(trail(s + 14)) - ground) / 14))
        let halfFov = camp.map { atan(2.03 / simd_distance(cam, $0.pos)) } ?? (42.5 * Double.pi / 180)
        let f = Double(w) / 2 / tan(halfFov), cx = Double(w) / 2
        let yh = camp.map { Double(h)*0.51 - f*(eyeAlt - $0.elev - 0.72)/simd_distance(cam, $0.pos) } ?? (Double(h) * 0.55 + f * 0.45 * climb) // the horizon a little below the middle: looking up into the trees
        let m = mood(s)
        let flurry = christmas ? MountainSnow(elevation: ground, station: s, time: t, grove: m, weather: forestWeather) : nil
        let strength = flurry?.strength ?? 0
        let clouds = forestWeather.clouds + (1 - forestWeather.clouds) * 0.6 * strength
        let clearHaze = m.haze * (1 - 0.45 * smooth(40, 150, ground))
        let haze = min(0.98, pal.scene.mist * (clearHaze + (0.95 - clearHaze) * 0.55 * strength))
        func fog(_ z: Double) -> Double { 1 - (1 - haze * (1 - exp(-z / 30))) * exp(-z / 5000) }
        func camera(_ p: V2) -> V2 { let d = p - cam; return V2(simd_dot(d, rgt), simd_dot(d, fwd)) }

        // What stands in view, near first, then handed to the GPU far first.
        let groves = christmas ? forest.christmasGroves(around: s) : [:]
        var visible: [(Thing, V2)] = []
        if let crossing, crossing.station - s < 55 {
            for item in crossing.furniture(time: t) {
                let c = camera(item.pos)
                if c.y > 0.25 && c.y < 48 { visible.append((item, c)) }
            }
        }
        func nearBridge(_ station: Double) -> Bool {
            guard let crossing else { return false }
            return abs(station - crossing.station) < 13
        }
        func lifted(_ item: Thing) -> Thing { crossing?.lift(item, land: land) ?? item }
        let cabins = groves.values.compactMap { $0.cabin }
        func addPatch(_ root: Thing, grove: ChristmasGrove, cameraSpace: V2) {
            var cap = root
            if let patch = grove.patches[root.id] {
                cap.species = patch.cap.rawValue
                for child in patch.neighbours {
                    let c = camera(child.pos)
                    if c.y <= 0.3 || c.y >= 48 { continue }
                    if let crossing {
                        if let placed = crossing.place(child) { visible.append((placed, c)) }
                    } else { visible.append((child, c)) }
                }
            }
            visible.append((cap, cameraSpace))
        }
        for grove in groves.values {
            // Keep a calf and its parent together at bridge clearings.
            let familyByBridge = grove.deer.values.contains { $0.build == .calf }
                && grove.deer.values.contains { nearBridge($0.anchor.station) }
            if let house = grove.cabin?.item {
                let c = camera(house.pos)
                if c.y > 0.3 && c.y < 48 && abs(c.x) < c.y * tan(halfFov) + 6 { visible.append((house, c)) }
            }
            if let bear = grove.bear, let pose = bear.pose(in: forest, walker: s) {
                let c = camera(pose.pos)
                if c.y > 0.3 && c.y < 48 && abs(c.x) < c.y * tan(halfFov) + 2.8 { visible.append((pose, c)) }
            }
            if let fox = grove.fox, let pose = fox.pose(in: forest, walker: s) {
                let c = camera(pose.pos)
                if c.y > 0.3 && abs(c.x) < c.y * tan(halfFov) + 2 { visible.append((lifted(pose), c)) }
            }
            for track in grove.tracks where !nearBridge(track.station) {
                if track.hoof && familyByBridge { continue }
                guard let print = track.thing(at: s, right: rgt, forward: fwd) else { continue }
                let c = camera(print.pos)
                if c.y > 0.3 && c.y < 22 && abs(c.x) < c.y * tan(halfFov) + 0.22 {
                    visible.append((lifted(print), c))
                }
            }
            for animal in grove.deer.values {
                let distance = animal.anchor.station - s
                guard distance > -1 && distance < 48 && !familyByBridge && !nearBridge(animal.anchor.station) else { continue }
                let pose = animal.pose(in: forest, walker: s)
                guard pose.tint > 0 else { continue }
                let c = camera(pose.pos)
                if c.y > 0.3 && abs(c.x) < c.y * tan(halfFov) + 3 { visible.append((lifted(pose), c)) }
            }
            for guest in grove.guests {
                guard !nearBridge(guest.anchor.station), let pose = guest.pose(in: forest, walker: s) else { continue }
                let c = camera(pose.pos)
                if c.y > 0.3 && abs(c.x) < c.y * tan(halfFov) + 1 { visible.append((lifted(pose), c)) }
            }
            let skipString = grove.cable.contains { nearBridge($0.station) }
            for extra in grove.extras {
                if extra.kind == .cable ? skipString : nearBridge(extra.station) { continue }
                let c = camera(extra.pos)
                guard c.y > 0.3 && c.y < 48 else { continue }
                if extra.kind == .mushroom { addPatch(lifted(extra), grove: grove, cameraSpace: c) }
                else { visible.append((lifted(extra), c)) }
            }
        }
        for b in Int(floor((s - 30) / 2))...Int(ceil((s + 100) / 2)) {
            for thing in forest.things(b) {
                let c = camera(thing.pos)
                let reach = thing.crown + 1
                guard c.y > 0.3, c.y < 118, abs(c.x) < c.y * (tan(halfFov) + 0.05) + reach else { continue }
                if max(thing.height, thing.crown) * f / c.y < 0.7 { continue } // under a pixel
                let owner = christmas ? groves[ChristmasGrove.index(at: thing.station)] : nil
                if owner?.openings.contains(thing.id) == true || cabins.contains(where: { $0.cleared.contains(thing.id) }) { continue }
                var placed = thing
                if let crossing {
                    guard let adjusted = crossing.place(thing) else { continue }
                    placed = adjusted
                }
                if thing.kind == .mushroom, let grove = groves[ChristmasGrove.index(at: thing.station)] {
                    addPatch(placed, grove: grove, cameraSpace: c)
                } else { visible.append((placed, c)) }
            }
        }
        visible.sort { $0.1.y < $1.1.y }
        let look = ProcessInfo.processInfo.environment["LOOK"]
        let useAtlas = !painting && woodblock && look != "print" && look != "line" && ProcessInfo.processInfo.environment["PIXEL_DIRECT"] == nil
        if useAtlas { atlas.begin(snow: christmas ? 1 : Float(1 - smooth(-2, 7, forestWeather.temperature)), night: pal.stars, christmas: christmas) }
        var things: [GT] = [], prims: [GP] = []
        var branches: [Int32: [GP]] = [:]
        things.reserveCapacity(visible.count)
        prims.reserveCapacity(6000)
        for (thing, c) in visible.reversed() {
            let z = c.y, ti = Int32(things.count)
            let grove = christmas && z < 48 ? groves[ChristmasGrove.index(at: thing.station)] : nil
            let decoration = Float(smooth(48, 28, z))
            things.append(GT(su: Float(cx + f * c.x / z), sb: Float(yh + f * (eyeAlt - thing.elev) / z), sc: Float(f / z), z: Float(z),
                             fz: Float(fog(z)), alpha: Float(smooth(118, 88, z)), // the farthest things fade in rather than pop
                             height: Float(thing.height), crown: Float(thing.crown), base: Float(thing.base), trunk: Float(thing.trunk),
                             tint: Float(thing.tint), id: Int32(truncatingIfNeeded: thing.id),
                             decoration: decoration,
                             species: Int32(thing.species), p0: 0, p1: 0))
            // p0/p1 are tile coordinates while baking. The live drawing
            // uses p1 to select surface treatments for articulated shapes.
            switch thing.kind {
            case .bear, .fox, .deer, .guest:
                things[Int(ti)].p1 = 1 // fur or plumage
                if thing.kind == .deer { things[Int(ti)].height = Float(1.6 * (grove?.deer[thing.id]?.scale ?? 1)) }
            case .bridgePost, .giant: things[Int(ti)].p1 = 2 // wood grain
            default: break
            }
            if thing.id < 0 { things[Int(ti)].alpha *= decoration }
            if [.guest, .deer, .track, .fox, .bear].contains(thing.kind) { things[Int(ti)].alpha *= Float(thing.tint) }
            func add(_ type: Int32) { prims.append(GP(thing: ti, type: type)) }
            let rooted = christmas && z < 44 && (thing.kind == .giant || thing.kind == .fir)
            let radius = rooted ? rootRadius(thing) : 0
            if rooted || (christmas && z < 44 && thing.kind == .rock) {
                let spread = rooted ? radius * 1.94 + 0.32 : thing.crown * 1.39
                var base = Drawing(index: ti)
                base.shadow(V2(spread * 0.08, -0.033), spread, min(0.67, spread * 0.28))
                base.shadow(V2(0, -0.024), spread * 0.68, min(0.35, spread * 0.14))
                prims.append(contentsOf: base.marks)
            }
            // Draw the elf behind its host, and its garlands in front of the boughs.
            if let elf = grove?.elves[thing.id] {
                elf.draw(distance: thing.station - s, time: t, index: ti, into: &prims)
            }
            if christmas && (thing.kind == .giant || (thing.kind == .fir && thing.species == 0)) {
                // Keep the tall redwood trunks at native resolution. Often
                // their entire crown is above the top of the display.
                let view = things[Int(ti)]
                let giant = thing.kind == .giant
                if giant { add(4) }
                if painting {
                    // Grow the crown as banks of curling paint, without needle sprites.
                    add(giant ? 3 : 1)
                } else if !giant || view.sb > (view.base - 1.4 * view.crown - 2) * view.sc {
                    if useAtlas, let sprite = atlas.sprite(thing, view, at: ti) {
                        prims.append(sprite)
                    } else {
                        for var p in whorls(thing, tier: z < 24 ? 2 : (z < 55 ? 1 : 0)) {
                            p.thing = ti
                            prims.append(p)
                        }
                    }
                }
            } else if useAtlas, thing.kind == .fir, let sprite = atlas.sprite(thing, things[Int(ti)], at: ti) {
                prims.append(sprite)
            } else {
                switch thing.kind {
                case .fir where painting && thing.species > 0:
                    // One command for the whole pine, birch or deciduous
                    // tree. Only a cache miss needs its individual twigs.
                    branches[ti] = primsFor(thing)
                    add(BrushForest.branchedTree)
                case .fir where thing.species > 0:
                    let projectedScale = Float(f / z)
                    for var p in primsFor(thing) {
                        if p.type >= 8 {
                            let delta = SIMD2(p.p.z - p.p.x, p.p.w - p.p.y)
                            // Don't draw distant twig segments smaller than a pixel.
                            if simd_length(delta) * projectedScale < 4.0 && max(p.q.x, p.q.y) * projectedScale < 0.7 { continue }
                        }
                        p.thing = ti
                        prims.append(p)
                    }
                case .fir: add(2); add(1)
                case .giant: add(4); add(3)
                case .grass, .rock:
                    if christmas && useAtlas, let sprite = atlas.groundSprite(thing, things[Int(ti)], at: ti) {
                        prims.append(sprite)
                    } else {
                        add(thing.kind == .rock ? 6 : 5)
                    }
                case .log: add(13)
                case .bridgePost:
                    crossing?.drawPost(thing, index: ti, camera: camera, eye: eyeAlt, into: &prims)
                case .skater:
                    drawSkater(thing, index: ti, into: &prims)
                case .camp:
                    drawCamp(thing, time: t, index: ti, into: &prims)
                case .track:
                    SnowTrack.draw(thing, at: c, eye: eyeAlt, index: ti, into: &prims)
                case .bear:
                    let pool = crossing?.poolInDrawing(thing, camera: camera, eye: eyeAlt)
                    drawGrizzly(thing, pool: pool, index: ti, into: &prims)
                case .fox:
                    drawFox(thing, time: t, index: ti, into: &prims)
                case .cabin:
                    Cabin.draw(thing, time: t, index: ti, into: &prims)
                case .guest:
                    grove?.guests[thing.species].draw(thing, time: t, index: ti, into: &prims)
                case .cable:
                    guard let grove else { break }
                    let next = thing.species + 1
                    if next < grove.cable.count {
                        let link = lifted(grove.cable[next]), b = camera(link.pos)
                        if b.y > 0.25 {
                            let end = V2(b.x * z / b.y - c.x, eyeAlt - thing.elev - (eyeAlt - link.elev) * z / b.y)
                            var wire = Drawing(index: ti)
                            wire.line(.zero, end, 0.011, 0.011, 0x293B30)
                            prims.append(contentsOf: wire.marks)
                        }
                    }
                    prims.append(GP(p: SIMD4(0, -0.043, 0.058, Float(next)), q: SIMD2(Float(next % 5), 0), thing: ti, type: 16))
                case .deer:
                    grove?.deer[thing.id]?.draw(pose: thing, distance: thing.station - s, time: t, index: ti, into: &prims)
                case .mushroom:
                    if !nearBridge(thing.station), let grove, let id = grove.meals[thing.id], let deer = grove.deer[id],
                       !grove.deer.values.contains(where: { $0.build == .calf && nearBridge($0.anchor.station) }) {
                        let graze = deer.graze(thing.station - s)
                        if graze.remaining > 0 {
                            things[Int(ti)].height *= Float(graze.remaining)
                            things[Int(ti)].crown *= Float(graze.remaining)
                            add(14)
                        }
                    } else { add(14) }
                case .fern:
                    if !christmas { add(15) }
                }
            }
            if rooted && radius * f > z * 1.15 { drawRoots(thing, radius: radius, index: ti, into: &prims) }
            if christmas && z < 48 && (thing.kind == .fir || thing.kind == .fern),
               let plant = grove?.greenery[thing.id] ?? crossing?.bankside[thing.id] {
                for var mark in plant.marks {
                    mark.thing = ti
                    prims.append(mark)
                }
            }
            if let lights = grove?.lights[thing.id] {
                let object = things[Int(ti)]
                let top = object.sb / object.sc + 0.25
                for var light in lights {
                    if light.p.y > top && (light.type == 16 || light.p.w > top) { continue }
                    light.thing = ti
                    prims.append(light)
                }
            }
        }

        if christmas { flicker.apply(at: t, to: &prims, things: things) }

        // The path, as quads between samples, far to near so the nearest stretch
        // wins where it doubles back; drawn a little wide, the ground shader decides the edge.
        var samples: [Double] = []
        var q = s - 1
        while q < s + 90 { samples.append(q); q += q - s < 15 ? 0.35 : (q - s < 40 ? 0.8 : 2) }
        let rise = samples.map { elevation(trail($0)) }
        var pathTris: [SIMD4<Float>] = []
        for i in stride(from: samples.count - 2, through: 0, by: -1) {
            var quad: [V2] = []
            for (j, side) in [(i, -1.0), (i, 1.0), (i + 1, 1.0), (i + 1, -1.0)] {
                let c = camera(trail(samples[j]) + path.right(samples[j]) * side * path.halfWidth(samples[j]) * 1.3)
                guard c.y > 0.25 else { break }
                quad.append(V2(cx + f * c.x / c.y, yh + f * (eyeAlt - rise[j]) / c.y))
            }
            if quad.count == 4 { for j in [0, 1, 2, 0, 2, 3] { pathTris.append(SIMD4(Float(quad[j].x), Float(quad[j].y), Float(samples[i] - s), 0)) } }
        }
        // The path itself, every half metre from just behind to past the farthest sample.
        let s0 = floor((s - 2) / 0.5) * 0.5
        let pts = (0..<Int((s + 96 - s0) / 0.5)).map { i -> SIMD2<Float> in let p = trail(s0 + Double(i) * 0.5); return SIMD2(Float(p.x), Float(p.y)) }

        // Keep the largest, closest flakes sparse even during heavy snow.
        // New flakes fade through a band of 22 before reaching full opacity.
        let raining = !christmas && forestWeather.rain > forestWeather.snow
        let precipitation = christmas ? 0.94 : min(1.2, forestWeather.rain * 0.5 + forestWeather.snow * 0.8)
        let un = max(1, Double(w) / 256), baseCount = Int(Double(w * h) / (200 * un * un) * precipitation)
        // Leave existing flake trajectories and layer assignments intact.
        let extra = (flurry?.extraFlakes(baseCount) ?? 0) + Double(baseCount)*max(0, pal.scene.snow-1)
        let drift = (flurry?.drift ?? 0) * un
        let count = pal.scene.snow == 0 ? 0 : baseCount + Int(ceil(extra))
        var flakes: [SIMD4<Float>] = []
        flakes.reserveCapacity(count + 8)
        for i in 0..<count {
            let layer = i % 3, near = i < baseCount ? Double(layer + 1) / 3 : 0.3 + 0.2 * Double(layer)
            let speed = (3 + 6 * near + 2 * hash(i, 0, 50)) * un * (raining ? 4 : 1)
            let y = (hash(i, 1, 50) * Double(h + 4) + t * speed).truncatingRemainder(dividingBy: Double(h + 4)) - 2
            let x = hash(i, 2, 50) * Double(w) + 1.5 * un * near * sin(t * (0.6 + hash(i, 3, 50)) + 6 * hash(i, 4, 50))
                - yaw * f * 0.3 * near // flakes slide a little against the turns
            if christmas {
                let size = Float(un * (0.48 + near * 0.94) * (0.8 + 0.4 * hash(i, 5, 50)))
                let fade = i < baseCount ? 1.0 : smooth(0, 22, extra - Double(i - baseCount))
                let alpha = Float((0.34 + near * 0.51) * fade * min(1, pal.scene.snow))
                let swept = x + drift * near
                let xf = Float(swept - floor(swept / Double(w)) * Double(w))
                let yf = Float(y + 2) * (Float(h) + size) / Float(h + 4) - size
                flakes.append(SIMD4(xf, yf, size, alpha))
                if xf + size > Float(w) { flakes.append(SIMD4(xf - Float(w), yf, size, alpha)) }
                continue
            }
            let xi = Int(floor(x.truncatingRemainder(dividingBy: Double(w)) + Double(w))) % w, yi = Int(floor(y))
            let fs = Float(raining ? 1 : max(1, Int(un * (layer == 2 ? 2 : 1)))), a = Float(raining ? 0.22 + 0.18 * near : 0.35 + 0.5 * near)
            flakes.append(SIMD4(Float(xi), Float(yi), fs, a))
            if Float(xi) + fs > Float(w) { flakes.append(SIMD4(Float(xi - w), Float(yi), fs, a)) } // wraps round the side
        }

        // Terrain rays end at 3500 m along the view axis. Leave room for
        // the offset samples that estimate the normal on distant slopes.
        let bumps = land.bumps.filter { b in
            let z = simd_dot(b.centre - cam, fwd)
            return z >= -b.radius - 4 && z <= 3504 + b.radius
        }.map { GBump(c: SIMD2(Float($0.centre.x), Float($0.centre.y)), height: Float($0.height), radius: Float($0.radius), sharp: Float($0.sharp)) }
        var u = GU()
        u.cam = SIMD2(Float(cam.x), Float(cam.y)); u.fwd = SIMD2(Float(fwd.x), Float(fwd.y)); u.rgt = SIMD2(Float(rgt.x), Float(rgt.y))
        u.f = Float(f); u.cx = Float(cx); u.yh = Float(yh); u.eyeAlt = Float(eyeAlt)
        u.haze = Float(min(0.95, haze * 0.7 + clouds * 0.22 * pal.scene.mist)); u.t = Float(t); u.yaw = Float(yaw); u.dapple = Float(pal.dapple * (1 - 0.55 * clouds))
        u.skyTop = f4(pal.skyTop); u.skyLow = f4(pal.skyLow); u.fogc = f4(pal.fog); u.light = f4(pal.light)
        // Unused fourth components carry the night and warm light weights.
        u.light.w = Float(pal.scene.sky.x)
        u.skyTop.w = Float(pal.scene.sky.y + pal.scene.sky.w)
        u.w = Int32(w); u.h = Int32(h); u.stars = pal.stars ? 1 : 0; u.nBumps = Int32(bumps.count)
        u.sCam = Float(s); u.sOff = Float(s - s0); u.nPts = Int32(pts.count); u.woodblock = woodblock ? (ProcessInfo.processInfo.environment["LOOK"] == "print" ? 1 : (ProcessInfo.processInfo.environment["LOOK"] == "line" ? 2 : 3)) : 0
        let tm = path.terms.map { SIMD4(Float($0.a), Float($0.l), Float($0.p), 0) }
        u.terms = (tm[0], tm[1], tm[2])
        u.weather = SIMD4(Float(forestWeather.clouds), Float(forestWeather.rain), Float(forestWeather.snow), Float(forestWeather.temperature))

        if christmas {
            // Snow cover stays intact even when the falling snow eases.
            u.weather = SIMD4(Float(clouds), 0, 1, -4)
            u.edgeFade = Float(min(w, h)) * 0.074
            u.lamplight = Float(pal.scene.lights)
            if let crossing, crossing.station - s < 78 {
                u.flow = crossing.fishing ? Float(crossing.bend) : 0
                u.stream = SIMD4(Float(crossing.center.x), Float(crossing.center.y), Float(crossing.right.x), Float(crossing.right.y))
                u.deck = SIMD4(Float(crossing.span), Float(crossing.halfWidth), Float(crossing.rise), Float(crossing.style.rawValue))
                u.banks = SIMD4(Float(crossing.ice), Float(crossing.width), Float(crossing.bend), Float(smooth(78, 52, crossing.station - s)))
            }
        }
        let key = SIMD2(w, h)
        if targets[key] == nil {
            // Command buffers retain their own textures until presentation.
            // Keep only the current size when the user resizes the window.
            targets = [key: Targets(device, w, h)]
        }
        let mt = targets[key]!
        // With one panel, finish directly in its drawable. Only a cycling
        // look needs a persistent image for the outgoing fade.
        let direct = christmas && look != "cycle" && drawables?.count == 1
        let out = direct ? drawables![0].texture : mt.output
        var cb = queue.makeCommandBuffer()!
        let profile = !CommandLine.arguments.contains("--raw") && ProcessInfo.processInfo.environment["PROFILE"] != nil
        func mark(_ name: String) { // PROFILE=1: time each pass on its own
            guard profile else { return }
            cb.commit(); cb.waitUntilCompleted()
            print(String(format: "  %@ %.1f ms", name, (cb.gpuEndTime - cb.gpuStartTime) * 1000))
            cb = queue.makeCommandBuffer()!
        }

        func pass(_ texs: [(MTLTexture, MTLClearColor?)], _ body: (MTLRenderCommandEncoder) -> Void) {
            let rp = MTLRenderPassDescriptor()
            for (i, (tex, clear)) in texs.enumerated() {
                rp.colorAttachments[i].texture = tex; rp.colorAttachments[i].storeAction = .store
                if let clear { rp.colorAttachments[i].loadAction = .clear; rp.colorAttachments[i].clearColor = clear } else { rp.colorAttachments[i].loadAction = .load }
            }
            let e = cb.makeRenderCommandEncoder(descriptor: rp)!
            e.setVertexBytes(&u, length: MemoryLayout<GU>.size, index: 2); e.setFragmentBytes(&u, length: MemoryLayout<GU>.size, index: 2)
            body(e)
            e.endEncoding()
        }
        if useAtlas && !atlas.marks.isEmpty {
            pass([(atlas.texture, nil)]) { e in
                var local = u
                local.w = Int32(atlas.texture.width)
                local.h = Int32(atlas.texture.height)
                local.light = SIMD4(repeating: 1)
                local.baking = 1
                e.setVertexBytes(&local, length: MemoryLayout<GU>.size, index: 2)
                e.setFragmentBytes(&local, length: MemoryLayout<GU>.size, index: 2)
                // Reused tiles must start transparent. Blend the partly
                // covered needles over one another after clearing the tiles.
                let pb = upload(6, atlas.clears + atlas.marks), tb = upload(7, atlas.objects)
                e.setVertexBuffer(pb, offset: 0, index: 0); e.setVertexBuffer(tb, offset: 0, index: 1)
                e.setFragmentBuffer(pb, offset: 0, index: 0); e.setFragmentBuffer(tb, offset: 0, index: 1)
                e.setRenderPipelineState(pipelines.opaqueBakePSO)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: atlas.clears.count)
                e.setRenderPipelineState(christmas ? pipelines.bakePSO : pipelines.opaqueBakePSO)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: atlas.marks.count, baseInstance: atlas.clears.count)
            }
            mark("sprite cache")
        }
        // Things as boxes, far to near: colour over colour, and the nearest depth.
        if !painting {
            pass([(mt.things, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)), (mt.near, MTLClearColor(red: .infinity, green: 0, blue: 0, alpha: 0))]) { e in
                guard !prims.isEmpty else { return }
                e.setFragmentTexture(atlas.texture, index: 0)
                let pb = upload(0, prims), tb = upload(1, things)
                e.setVertexBuffer(pb, offset: 0, index: 0); e.setVertexBuffer(tb, offset: 0, index: 1)
                e.setFragmentBuffer(pb, offset: 0, index: 0); e.setFragmentBuffer(tb, offset: 0, index: 1)
                // Keep transparent layers in painter's order. Cached objects only
                // need a texture sample and light, not the procedural materials.
                var start = 0
                while start < prims.count {
                    let sprite = prims[start].type == 17
                    var end = start + 1
                    while end < prims.count && (prims[end].type == 17) == sprite { end += 1 }
                    e.setRenderPipelineState(sprite ? pipelines.spritePSO : pipelines.thingsPSO)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                     instanceCount: end - start, baseInstance: start)
                    start = end
                }
            }
            mark("things \(prims.count)")
        }
        pass([(mt.mask, MTLClearColor(red: -1000, green: 0, blue: 0, alpha: 0))]) { e in
            guard !pathTris.isEmpty else { return }
            e.setRenderPipelineState(pipelines.pathPSO)
            e.setVertexBuffer(upload(2, pathTris), offset: 0, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: pathTris.count)
        }
        mark("path")
        let bumpBuf = upload(3, bumps), ptsBuf = upload(4, pts)
        func compute(_ body: (MTLComputeCommandEncoder) -> Void) {
            let c = cb.makeComputeCommandEncoder()!
            c.setBytes(&u, length: MemoryLayout<GU>.size, index: 2)
            c.setBuffer(bumpBuf, offset: 0, index: 3); c.setBuffer(ptsBuf, offset: 0, index: 4)
            c.setBuffer(mt.depth, offset: 0, index: 0); c.setBuffer(mt.zz, offset: 0, index: 1)
            c.setBuffer(mt.key, offset: 0, index: 5); c.setBuffer(mt.lum, offset: 0, index: 6)
            c.setBuffer(mt.edge, offset: 0, index: 7); c.setBuffer(mt.nearZ, offset: 0, index: 8)
            c.setTexture(mt.things, index: 0); c.setTexture(mt.near, index: 1); c.setTexture(mt.mask, index: 2)
            body(c)
            c.endEncoding()
        }
        let grid = MTLSize(width: w, height: h, depth: 1), group = MTLSize(width: 16, height: 16, depth: 1)
        compute { c in
            c.setComputePipelineState(pipelines.groundK)
            c.dispatchThreads(MTLSize(width: w, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        }
        mark("ground")
        if painting {
            // Only the path mask and terrain depth exist at this point. Nothing
            // in this pass can sample the ordinary forest's colour or sprites.
            if fixedTest { testView = u }
            let view = SIMD2(u.yaw, u.yh / Float(h))
            let anchor = mt.skyAnchor ?? view
            mt.skyAnchor = anchor
            let pitch = Float(h) / 90
            let cols = Int(ceil(Float(w) / pitch)) + 6
            let rows = 96
            let count = cols * rows * 2
            let layout = SIMD4<Float>(Float(cols), Float(rows), 0.29 * sin(view.x - anchor.x), anchor.y - view.y)
            let trailGrid = MTLSize(width: 136, height: 136, depth: 1)
            let trailMarks = trailGrid.width * trailGrid.height * trailGrid.depth * 2
            // Yaw shifts the sky by at most 29% of the height. The horizon
            // can travel between the two limits of the clamped climb (±0.4).
            // Keep two extra pixels for bilinear filtering at the extremes.
            let padX = Int(ceil(0.29 * Float(h))) + 2
            let padY = Int(ceil(0.36 * u.f)) + 2
            let skyW = w + 2*padX, skyH = h + 2*padY
            let padding = SIMD2(Float(padX), Float(padY))
            let skyCols = Int(ceil(Float(skyW)/pitch)) + 6
            let skyRows = Int(ceil(Float(skyH)/pitch)) + 6
            let skyCount = skyCols * skyRows * 2
            let streamGrid = MTLSize(width: 104, height: 104, depth: 2)
            let streamCount = streamGrid.width * streamGrid.height * streamGrid.depth
            let bytes = max(skyCount, streamCount, count, trailMarks) * MemoryLayout<BrushMark>.stride
            if (field?.length ?? 0) < bytes { field = device.makeBuffer(length: bytes, options: .storageModePrivate) }

            func drawField(_ e: MTLRenderCommandEncoder, _ n: Int) {
                e.setRenderPipelineState(pipelines.brushPSO)
                e.setFragmentTexture(pipelines.bristleAtlas, index: 0)
                e.setFragmentBuffer(mt.depth, offset: 0, index: 0)
                e.setVertexBuffer(field, offset: 0, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
            }
            func landscape(_ c: MTLComputeCommandEncoder, _ grid: SIMD4<Float>, sky: Sky? = nil) {
                var input = u, grid = grid
                if let sky {
                    let base = Palette(Scene(sky: sky.weights))
                    input.baking = 1
                    input.light = f4(base.light)
                    input.stars = base.stars ? 1 : 0
                }
                c.setComputePipelineState(pipelines.landscapeK)
                c.setBuffer(mt.depth, offset: 0, index: 0)
                c.setBuffer(mt.zz, offset: 0, index: 1)
                c.setBytes(&input, length: MemoryLayout<GU>.size, index: 2)
                c.setBuffer(ptsBuf, offset: 0, index: 4)
                c.setTexture(mt.mask, index: 2)
                c.setBytes(&grid, length: MemoryLayout<SIMD4<Float>>.size, index: 5)
                c.setBuffer(field, offset: 0, index: 6)
                let n = Int(grid.x) * Int(grid.y) * 2
                c.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
            }

            // Bake once in metres. Mipmaps keep the same marks resolved
            // from the walker's feet to the vanishing point.
            func groundPaint(_ kernel: MTLComputePipelineState, _ grid: MTLSize, _ n: Int,
                             _ tileHeight: Int, _ base: MTLClearColor) -> MTLTexture {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1536, height: tileHeight, mipmapped: true)
                d.storageMode = .private
                d.usage = [.renderTarget, .shaderRead]
                let tile = device.makeTexture(descriptor: d)!
                var viewport = u
                viewport.w = Int32(tile.width); viewport.h = Int32(tile.height)
                let bake = cb.makeComputeCommandEncoder()!
                bake.setComputePipelineState(kernel)
                bake.setBytes(&viewport, length: MemoryLayout<GU>.size, index: 2)
                bake.setBuffer(field, offset: 0, index: 6)
                bake.dispatchThreads(grid, threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
                bake.endEncoding()
                pass([(tile, base)]) { e in
                    e.setVertexBytes(&viewport, length: MemoryLayout<GU>.size, index: 2)
                    drawField(e, n)
                }
                let mip = cb.makeBlitCommandEncoder()!
                mip.generateMipmaps(for: tile)
                mip.endEncoding()
                return tile
            }
            if trailPaint == nil {
                trailPaint = groundPaint(pipelines.trailK, trailGrid, trailMarks, 1536, MTLClearColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            }
            if u.banks.w > 0 && streamPaint == nil {
                streamPaint = groundPaint(pipelines.streamK, streamGrid, streamCount, 768, MTLClearColor(red: 0.18, green: 0.51, blue: 0.66, alpha: 1))
            }

            // Rasterize each sky once, at a fixed subpixel phase. Moving the
            // sun or rebuilding the ribbons every frame would shimmer on pans.
            var weights = SIMD4<Float>(pal.scene.sky)
            for (i, phase) in Sky.allCases.enumerated() {
                if weights[i] <= 0 { mt.skies[i] = nil; continue }
                if mt.skies[i] != nil { continue }
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: skyW, height: skyH, mipmapped: false)
                d.storageMode = .private
                d.usage = [.renderTarget, .shaderRead]
                let sky = device.makeTexture(descriptor: d)!
                let bake = cb.makeComputeCommandEncoder()!
                let skyLayout = SIMD4(Float(skyCols), Float(skyRows), -padding.x / Float(h), -padding.y / Float(h))
                landscape(bake, skyLayout, sky: phase)
                bake.endEncoding()
                pass([(sky, MTLClearColor(red: 0.30, green: 0.34, blue: 0.41, alpha: 1))]) { e in
                    var viewport = u
                    viewport.w = Int32(skyW); viewport.h = Int32(skyH)
                    e.setVertexBytes(&viewport, length: MemoryLayout<GU>.size, index: 2)
                    drawField(e, skyCount)
                }
                mt.skies[i] = sky
                mark("sky")
            }
            let c = cb.makeComputeCommandEncoder()!
            landscape(c, layout)
            c.endEncoding()
            mark("terrain strokes")
            snow.prune(t)
            brush.draw(things, prims, branches, flakes, u, snow, at: t) { x, z in
                let scale = f / Double(z)
                let p = cam + fwd*Double(z) + rgt*((Double(x)-cx)/scale)
                return Float(yh+(eyeAlt-elevation(p))*scale)
            }
            if !brush.paintTiles.isEmpty {
                pass(plates.map { ($0,nil) }) { e in
                    var viewport = u
                    viewport.w = Int32(plates[0].width); viewport.h = Int32(plates[0].height)
                    e.setVertexBytes(&viewport, length: MemoryLayout<GU>.size, index: 2)
                    e.setRenderPipelineState(pipelines.clearPSO)
                    e.setVertexBuffer(upload(9,brush.clearTiles), offset: 0, index: 0)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: brush.clearTiles.count)
                    e.setRenderPipelineState(pipelines.platePSO)
                    e.setFragmentTexture(pipelines.bristleAtlas, index: 0)
                    e.setVertexBuffer(upload(10,brush.paintTiles), offset: 0, index: 0)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: brush.paintTiles.count)
                }
                mark("paint cache \(brush.clearTiles.count) items")
            }
            pass([(mt.canvas, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))]) { e in
                drawField(e, count)
                e.setRenderPipelineState(pipelines.trailPSO)
                e.setFragmentTexture(trailPaint, index: 1)
                e.setFragmentTexture(mt.mask, index: 2)
                e.setFragmentBuffer(ptsBuf, offset: 0, index: 4)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                if u.banks.w > 0, u.eyeAlt > u.banks.x, let streamPaint {
                    // Resolve the channel against the terrain before drawing
                    // posts, skaters, wildlife and falling snow over the water.
                    e.setRenderPipelineState(pipelines.streamPSO)
                    e.setFragmentTexture(streamPaint, index: 1)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
                if !brush.marks.isEmpty {
                    e.setRenderPipelineState(pipelines.objectPSO)
                    e.setFragmentTexture(plates[0], index: 3)
                    e.setFragmentTexture(plates[1], index: 4)
                    e.setVertexBuffer(upload(8, brush.marks), offset: 0, index: 0)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: brush.marks.count)
                }
            }
            mark("paint \(brush.marks.count) marks")
            compute { c in
                var skyOrigin = padding + SIMD2(layout.z, layout.w)*Float(h)
                c.setBytes(&skyOrigin, length: MemoryLayout<SIMD2<Float>>.size, index: 9)
                c.setTexture(mt.canvas, index: 0)
                c.setBytes(&weights, length: MemoryLayout<SIMD4<Float>>.size, index: 10)
                let fallback = mt.skies.first { $0 != nil }!
                for i in mt.skies.indices { c.setTexture(mt.skies[i] ?? fallback, index: 4+i) }
                c.setTexture(out, index: 3)
                c.setComputePipelineState(pipelines.linenK)
                c.dispatchThreads(grid, threadsPerThreadgroup: group)
            }
            mark("linen")
            return finishFrame(cb, out, direct, drawables)
        }
        let winter = christmas && u.woodblock == 3
        func drawSnow(_ e: MTLRenderCommandEncoder) {
            guard !flakes.isEmpty else { return }
            e.setRenderPipelineState(winter ? pipelines.snowfallPSO : pipelines.flakePSO)
            var rounded: UInt32 = christmas ? 1 : 0
            e.setFragmentBytes(&rounded, length: MemoryLayout<UInt32>.size, index: 1)
            e.setVertexBuffer(upload(5, flakes), offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: flakes.count)
        }
        // The winter colour pass can finish the sky, snow and edge fade
        // in one write. Only flake coverage needs a separate layer.
        if winter {
            pass([(mt.snowfall, MTLClearColor())], drawSnow)
            mark("snow coverage")
        }
        compute { c in
            c.setTexture(winter ? out : mt.final, index: 3)
            c.setTexture(mt.snowfall, index: 4)
            c.setComputePipelineState(pipelines.shadeK)
            c.dispatchThreads(grid, threadsPerThreadgroup: group)
        }
        mark("shade")
        if !winter {
            pass([(mt.final, nil)], drawSnow)
            mark("flakes")
            // Other looks retain their depth-based print passes.
            compute { c in
                c.setTexture(mt.final, index: 0); c.setTexture(out, index: 3); c.setTexture(mt.things, index: 4)
                if u.woodblock == 1 || u.woodblock == 2 {
                    for k in [pipelines.keysK, pipelines.edgesK, pipelines.inkK] { c.setComputePipelineState(k); c.dispatchThreads(grid, threadsPerThreadgroup: group) }
                }
                if u.woodblock == 2 || u.woodblock == 3 {
                    c.setComputePipelineState(pipelines.lineK)
                    c.dispatchThreads(grid, threadsPerThreadgroup: group)
                } else {
                    c.setComputePipelineState(pipelines.squaresK)
                    c.dispatchThreadgroups(MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: 1), threadsPerThreadgroup: group)
                }
            }
            mark(woodblock ? "print+squares" : "squares")
        }
        return finishFrame(cb, out, direct, drawables)
    }

    // Track fixed points on a clear patch of the path through most of
    // a footfall. Include the actual per-frame eye position and climb.
    func checkTrail() {
        let forest = Forest()
        let light = palette(Calendar.current.date(bySettingHour: 11, minute: 0, second: 0, of: Date())!)
        func sample(_ time: Double) -> [Float] {
            let output = render(forest, time, 1280, 800, light, painting: true)
            let bytes = image(output).dataProvider!.data! as Data
            let u = testView
            var values = [Float]()
            for row in 0..<60 {
                let s = walked(7)+4.7+Double(row)*0.045
                for col in -30...30 {
                    let p = forest.path.point(s)+forest.path.right(s)*Double(col)*0.016
                    let d = SIMD2<Float>(p)-u.cam
                    let scale = u.f/simd_dot(d,u.fwd)
                    let x = u.cx+scale*simd_dot(d,u.rgt)-0.5
                    let y = u.yh+scale*(u.eyeAlt-Float(forest.land.height(p)))-0.5
                    let a = x-floor(x), b = y-floor(y)
                    let index = (Int(y)*1280+Int(x))*4+1
                    func green(_ i: Int) -> Float { Float(bytes[i])*(1-a)+Float(bytes[i+4])*a }
                    values.append(green(index)*(1-b)+green(index+1280*4)*b)
                }
            }
            return values
        }
        let errors = zip(sample(7),sample(7.8)).map { abs($0-$1) }.sorted()
        let p95 = errors[errors.count*95/100]
        print(String(format: "%d fixed trail points, p95 change %.2f/255",errors.count,p95))
        precondition(p95 < 12, "trail pigment moved underfoot")
    }

    // Replay one illuminated grove at a fixed camera position. The pulse
    // must be visible, stay local to the bulbs and end at the original frame.
    func checkSizzle() {
        let forest = Forest()
        let light = palette(Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date())!)
        for painted in [true,false] {
            func frame(_ age: Double? = nil) -> Data {
                flicker = GarlandFlicker()
                if let age { flicker.hit(7-age) }
                let output = render(forest, 7, 1280, 800, light, print: true, christmas: true, painting: painted)
                return image(output).dataProvider!.data! as Data
            }
            let normal = frame(), dip = frame(0.05), flare = frame(0.14)
            var darker = 0, brighter = 0
            for i in stride(from: 0, to: normal.count, by: 4) {
                let base = Int(normal[i])+Int(normal[i+1])+Int(normal[i+2])
                if Int(dip[i])+Int(dip[i+1])+Int(dip[i+2]) < base-30 { darker += 1 }
                if Int(flare[i])+Int(flare[i+1])+Int(flare[i+2]) > base+12 { brighter += 1 }
            }
            print("SIZZLE painted=\(painted), \(darker) pixels dipped, \(brighter) brightened")
            precondition((50..<102400).contains(darker) && (50..<102400).contains(brighter))
            precondition(frame(0.6) == normal && snow.falls.isEmpty)
            flicker.hit(6.96)
            let again = render(forest, 7, 1280, 800, light, print: true, christmas: true, painting: painted)
            precondition((image(again).dataProvider!.data! as Data) != normal)
        }
        print("sizzle flicker, recovery and retrigger passed")
    }

    // Compare the same view with and without snow. The cache, lighting,
    // walkers and the sky must be untouched once the last cap has regrown.
    func checkSnow() {
        var state = BranchSnow()
        precondition(state.cover(0) == 1)
        state.hit(0)
        precondition(state.cover(0) == 0 && state.falls.first?.amount == 1)
        let partial = state.cover(0.4)
        state.hit(0.4)
        precondition(partial > 0 && partial < 1 && state.falls.count == 2)
        precondition(state.falls.last?.amount == partial && state.cover(0.4) == 0)
        state.prune(7)
        precondition(state.cover(7) == 1 && state.falls.isEmpty)

        let forest = Forest()
        let light = palette(Calendar.current.date(bySettingHour: 11, minute: 0, second: 0, of: Date())!)
        func frame() -> Data {
            let output = render(forest, 7, 1280, 800, light, painting: true)
            return image(output).dataProvider!.data! as Data
        }
        let full = frame(), normal = brush.marks.count
        snow.hit(7)
        let struck = frame()
        precondition(full != struck && brush.paintTiles.isEmpty && brush.marks.count > normal)
        snow = BranchSnow()
        snow.hit(6.55)
        let falling = frame()
        precondition(falling != struck && falling != full && brush.marks.count > normal)
        snow = BranchSnow()
        snow.hit(1)
        precondition(frame() == full && brush.marks.count == normal)
        print("kick release, falling snow, repeated hits and full recovery passed")
    }

    // Freeze the walk and move only the sky and distant strokes by 1/32 px.
    // This isolates the subpixel jump from tree parallax and falling snow.
    func checkSky() {
        let forest = Forest(), w = 1280, h = 800
        func frame(_ hour: Double) -> Data {
            let light = Palette(Scene(sky: Sky.automatic(hour * 3600)))
            let output = render(forest, 7, w, h, light, painting: true)
            return (image(output).dataProvider!.data! as Data).prefix(w * 4 * 255)
        }
        let day = frame(11), mt = targets[SIMD2(w, h)]!
        let anchor = mt.skyAnchor!
        let daySky = image(mt.skies[2]!).dataProvider!.data! as Data
        precondition(frame(11) == day, "still sky changed")
        mt.skyAnchor = anchor - SIMD2(1 / (32 * 0.29 * Float(h)), 0)
        let moved = frame(11)
        var peak = 0
        for (a, b) in zip(day, moved) { peak = max(peak, abs(Int(a) - Int(b))) }
        precondition(peak > 0 && peak <= 32, "sky pan stalled or flashed (peak \(peak))")
        mt.skyAnchor = anchor
        let night = frame(23)
        precondition((image(mt.skies[0]!).dataProvider!.data! as Data) != daySky, "night kept the daylight sky")
        let sunrise = frame(6)
        precondition(mt.skies[0] != nil && mt.skies[1] != nil && mt.skies[2] == nil)
        precondition(sunrise == frame(6) && sunrise != night && sunrise != frame(7))
        precondition(frame(7) != frame(17), "dawn and sunset should have distinct skies")
        for hour in [6.0, 8.5, 16.5, 18.0] {
            let before = frame(hour-0.5/3600), after = frame(hour+0.5/3600)
            var change = 0
            for (a,b) in zip(before, after) { change += abs(Int(a)-Int(b)) }
            precondition(change < before.count / 2, "sky flashed across a palette change")
        }
        precondition(frame(11) == day, "daylight did not return")
        print("sky pan peak \(peak)/255, still frame and day/night checks passed")
    }

    // Seed 21 puts clear patches of ice and open water beside the two
    // bridges. Keep the skaters, bears and lamps outside the sample areas.
    func checkStream() {
        let forest = Forest()
        let light = palette(Calendar.current.date(bySettingHour: 11, minute: 0, second: 0, of: Date())!)
        func frame(_ t: Double) -> Data {
            let output = render(forest, t, 1280, 800, light, painting: true)
            return image(output).dataProvider!.data! as Data
        }
        func check(_ name: String, _ t: Double, _ x: Range<Int>, _ y: Range<Int>) {
            var last = frame(t), peak = 0
            precondition(streamPaint != nil && frame(t) == last, "still crossing changed")
            for step in 1...5 {
                let next = frame(t + Double(step) / 60)
                for row in y {
                    let start = (row * 1280 + x.lowerBound) * 4
                    for offset in start..<(start + x.count * 4) {
                        peak = max(peak, abs(Int(last[offset]) - Int(next[offset])))
                    }
                }
                last = next
            }
            precondition(peak > 0 && peak <= 48, "\(name) stalled or flashed (peak \(peak))")
            print("\(name) peak change \(peak)/255")
        }
        check("ice", 100, 94..<275, 580..<631)
        check("river", 657.4, 772..<1130, 541..<555)
    }

    // The frame as an image, for --frame.
    func image(_ s: MTLTexture) -> CGImage {
        let w = s.width, h = s.height
        let buf = device.makeBuffer(length: w * h * 4, options: .storageModeShared)!
        let cb = queue.makeCommandBuffer()!, b = cb.makeBlitCommandEncoder()!
        b.copy(from: s, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
               to: buf, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        b.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        let data = Data(bytes: buf.contents(), count: w * h * 4)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

if CommandLine.arguments.contains("--worlds-selftest") {
    StairWorld.checkGeometry()
    let gpu = GPU(scene: .worlds), forest = Forest()
    func frame(_ time: Double, hour: Int = 11) -> Data {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())!
        let texture = gpu.render(forest, time, 640, 360, palette(date))
        return gpu.image(texture).dataProvider!.data! as Data
    }
    // Seed 21 travels through the station, vent, two switches and return lift.
    let times = [45.0, 154, 193, 199, 219, 354, 399, 404, 421, 483, 557.8, 561, 579, 695, 705, 714, 735]
    let images = times.map { frame($0) }
    precondition(frame(110) != frame(110, hour: 23))
    precondition(frame(86400) != images[0])
    for (time, image) in zip(times, images).reversed() {
        precondition(frame(time) == image && frame(time + 1.0 / 60) != image)
    }
    print("Three Worlds motion, day and night, transitions and reverse seeks passed")
    exit(0)
}
if CommandLine.arguments.contains("--library-selftest") {
    LibraryFall.checkFlight()
    LibraryFall.checkReaderMotion()
    LibraryFall.checkTraffic()
    exit(0)
}
if CommandLine.arguments.contains("--trail-selftest") {
    GPU().checkTrail()
    exit(0)
}
if CommandLine.arguments.contains("--sizzle-selftest") {
    GPU().checkSizzle()
    exit(0)
}
if CommandLine.arguments.contains("--snow-selftest") {
    GPU().checkSnow()
    exit(0)
}
if CommandLine.arguments.contains("--stream-selftest") {
    GPU().checkStream()
    exit(0)
}
if CommandLine.arguments.contains("--sky-selftest") {
    GPU().checkSky()
    exit(0)
}
if CommandLine.arguments.contains("--christmas-selftest") {
    checkChristmas()
    checkSteps()
    checkSnowfall()
    checkCrossings()
    exit(0)
}

let paintedLook = !CommandLine.arguments.contains("--classic")
func usage(_ code: Int32) -> Never {
    let text = """
    slop [--classic] [--fireside | --fireside-portrait] [--schedule FILE]
    slop --check-schedule FILE
    slop --library | --library-cover | --worlds | --ascent | --ascent-chase | --ascent-pov
    slop [options] --frame FILE.png SECONDS HOUR WIDTHxHEIGHT
    slop [options] --raw WIDTH HEIGHT FPS FRAMES START_SECONDS HOUR|now
    HOUR can also be HH:mm or HH:mm:ss. Put --schedule before --frame or --raw.
    A frame count of zero streams in real time. Raw output is BGRA.
    In the forest, press K for snow or S for lights.
    In --library, use the left and right arrows to bank or D to dive.
    Press Space to pause or Esc to quit in any scene.

    """
    FileHandle.standardError.write(Data(text.utf8))
    exit(code)
}
if CommandLine.arguments.contains("--help") { usage(0) }
func clockValue(_ arg: String) -> Double? {
    if let hour = Int(arg), (0...23).contains(hour) { return Double(hour*3600) }
    return parseClock(arg).map(Double.init)
}

let options = Array(CommandLine.arguments.dropFirst())
if options.first == "--check-schedule" {
    guard options.count == 2 else { usage(2) }
    do {
        let plan = try Schedule(data: Schedule.read(options[1]))
        print("Valid schedule (\(plan.summary))")
        exit(0)
    } catch { fputs("Invalid schedule (\(error))\n", stderr); exit(2) }
}
// Split once so option parsing cannot consume export arguments.
var flags = Array(options.prefix { $0 != "--frame" && $0 != "--raw" })
let output = options.dropFirst(flags.count)
let driven: Bool
if let i = flags.firstIndex(of: "--driven") {
    guard output.first == "--raw" else { usage(2) }
    flags.remove(at: i)
    driven = true
} else { driven = false }

let schedule: ScheduleFile?
if let i = flags.firstIndex(of: "--schedule") {
    guard i+1 < flags.count, !flags[i+1].hasPrefix("--") else { usage(2) }
    schedule = ScheduleFile(path: flags[i+1])
    flags.removeSubrange(i...i+1)
} else { schedule = nil }

let scene: RenderMode
switch flags {
case ["--worlds"]: scene = .worlds
case ["--ascent"], ["--ascent-chase"]: scene = .ascent
case ["--ascent-pov"]: scene = .ascentPOV
case ["--library"]: scene = .library
case ["--library-cover"]: scene = .cover
case _ where flags.allSatisfy({ ["--classic", "--fireside", "--fireside-portrait"].contains($0) }):
    scene = .forest
default: usage(2)
}

if output.first == "--frame" {
    let a = Array(output.dropFirst())
    guard a.count == 4, let t = Double(a[1]), t.isFinite, (0...2_000_000).contains(t),
          let clock = clockValue(a[2]) else { usage(2) }
    let size = a[3].split(separator: "x", omittingEmptySubsequences: false).compactMap { Int($0) }
    guard size.count == 2, size.allSatisfy({ (64...4096).contains($0) }),
          a[3] == "\(size[0])x\(size[1])", a[0].lowercased().hasSuffix(".png") else { usage(2) }
    let forest = Forest(), gpu = GPU(scene: scene)
    let frame = gpu.show(forest, t, size[0], size[1], clock: clock)
    let url = URL(fileURLWithPath: a[0])
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(dest, gpu.image(frame), nil)
    exit(CGImageDestinationFinalize(dest) ? 0 : 1)
}

// BGRA output is just the renderer's color buffer. No screen capture or audio.
if output.first == "--raw" {
    let args = Array(output.dropFirst())
    guard args.count == 6, let w = Int(args[0]), let h = Int(args[1]), let rate = Int(args[2]),
          let count = Int(args[3]), let offset = Double(args[4]), offset.isFinite,
          (64...4096).contains(w), (64...4096).contains(h), (1...120).contains(rate),
          count >= 0, (0...2000000).contains(offset), w % 16 == 0, h % 2 == 0,
          args[5] == "now" || clockValue(args[5]) != nil else {
        FileHandle.standardError.write(Data("Usage --raw WIDTH HEIGHT FPS FRAMES START_SECONDS HOUR|now\n".utf8))
        exit(2)
    }
    let fixed = clockValue(args[5])
    // Private pipe protocol used by director.py. The director owns the
    // timeline, so a replacement process can join halfway through a walk.
    let paced = count == 0 && !driven
    if driven && (count != 0 || fixed != nil) { usage(2) }
    // A new process has no previous plan to fall back to. Reject it if
    // the file is mid-edit so it cannot replace a working scheduled show.
    if driven, let schedule, schedule.snapshot() == nil { exit(2) }
    let gpu = GPU(scene: scene), forest = Forest()
    let bytes = w * h * 4
    let buffer = gpu.device.makeBuffer(length: bytes, options: .storageModeShared)!
    let data = Data(bytesNoCopy: buffer.contents(), count: bytes, deallocator: .none)
    let start = CACurrentMediaTime()
    var frame = 0
    while count == 0 || frame < count {
        var requestedClock: Double?
        if driven {
            guard let line = readLine() else { break }
            let request = line.split(separator: " ")
            // Joining a show needs the absolute index. Limit path allocation
            // on untrusted input while allowing a full season before a restart.
            let maxSeek = frame == 0 ? 90 * 86400 : 2_000_000
            guard request.count == 2, let index = Int(request[0]), index >= frame,
                  index - frame <= maxSeek * rate,
                  let epoch = Double(request[1]), (0...4_102_444_800).contains(epoch) else { exit(2) }
            // All workers start with the same camera-relative sky and brush grid,
            // even when the first requested frame is halfway through the walk.
            if frame == 0 && index > 0 && scene == .forest && paintedLook {
                _ = gpu.render(forest, offset, w, h, palette(), christmas: true, painting: true)
            }
            frame = index
            requestedClock = localTime(Date(timeIntervalSince1970: epoch))
        }
        autoreleasepool {
            if paced {
                let delay = start + Double(frame) / Double(rate) - CACurrentMediaTime()
                if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            }
            let t = offset + (paced ? CACurrentMediaTime() - start : Double(frame) / Double(rate))
            let clock = requestedClock ?? fixed.map { $0 + (schedule == nil ? 0 : t-offset) } ?? localTime()
            let texture = gpu.show(forest, t, w, h, clock: clock)
            let command = gpu.queue.makeCommandBuffer()!, copy = command.makeBlitCommandEncoder()!
            copy.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                      sourceSize: MTLSize(width: w, height: h, depth: 1), to: buffer,
                      destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: bytes)
            copy.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { exit(1) }
            do {
                if driven { try FileHandle.standardOutput.write(contentsOf: Data("frame \(frame)\n".utf8)) }
                try FileHandle.standardOutput.write(contentsOf: data)
            } catch { exit(1) }
        }
        frame += 1
    }
    withExtendedLifetime(buffer) {}
    exit(0)
}

let app = NSApplication.shared
let controller = WalkWindow()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
