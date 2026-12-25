import Foundation
import simd

// Keep the light valley flakes moving continuously. The mountain adds a
// second population that fades in through the climb, with patches of more
// intense snow and a crosswind where the trail loses its shelter.
struct MountainSnow {
    let strength, drift: Double

    init(elevation: Double, station: Double, time: Double, grove: Mood, weather: ForestWeather) {
        let climb = smooth(35, 135, elevation)
        let flurry = noise(station / 32, 0.4, 872)
        let overcast = smooth(0.38, 0.95, weather.clouds)
        let wet = smooth(0, 1, weather.snow + 0.45 * weather.rain)
        strength = min(1, climb * (0.54 + 0.32 * flurry + 0.16 * grove.snowfall)
                          + 0.12 * overcast + 0.10 * wet)
        let shelter = grove.firs * (1 - climb)
        let gust = 14 * sin(time * 0.28) + 5 * sin(time * 0.69)
        // Displace from the flake's original path. Scaling elapsed time
        // by changing wind speed would make flakes jump late in a walk.
        drift = strength * (0.70 + 0.42 * smooth(4, 26, weather.wind)) * (1 - 0.32 * shelter) * gust
    }

    func extraFlakes(_ base: Int) -> Double { Double(base) * 2.9 * strength }
}

func checkSnowfall() {
    let clear = ForestWeather(clouds: 0.05, rain: 0, snow: 0, temperature: 22, wind: 5)
    let storm = ForestWeather(clouds: 1, rain: 0, snow: 1, temperature: -4, wind: 26)
    func at(_ height: Double, _ sky: ForestWeather = clear) -> MountainSnow {
        MountainSnow(elevation: height, station: 1200, time: 3, grove: mood(1200), weather: sky)
    }
    let base = 195
    precondition(at(35).extraFlakes(base) == 0 && at(0).drift == 0)
    precondition(at(0, storm).strength > 0 && at(0, storm).strength < at(85).strength)
    precondition(at(135).extraFlakes(base) > 1.5 * Double(base))
    precondition(at(180, storm).drift > at(180).drift)
    for sky in [clear, storm] {
        for level in 1...200 {
            let a = at(Double(level - 1), sky).strength, b = at(Double(level), sky).strength
            precondition(b >= a && b <= 1 && b - a < 0.016)
        }
    }
    print("Snow at fixed weather and grove, valley to ridge:", [0, 85, 150].map { base + Int(at($0).extraFlakes(base)) })
}

// Test the whole corridor, including the nose, rump and space to turn.
// A change of heading in the walking trail must never bend an animal's route.
struct Obstacle {
    let id, grove: Int
    let center: V2
    let radius: Double

    init?(_ item: Thing) {
        id = item.id
        grove = ChristmasGrove.index(at: item.station)
        center = item.pos
        switch item.kind {
        case .giant: radius = 1.68 * item.trunk
        case .fir where item.species == 0: radius = max(0.1 + 0.012 * item.height, 0.53 * item.crown)
        case .fir: radius = max(0.2, 0.046 * item.height)
        case .rock where item.height > 0.38: radius = item.crown
        case .log where item.height > 0.36: radius = 0.9 * item.crown
        default: return nil
        }
    }

    func intersects(_ start: V2, _ end: V2, padding: Double) -> Bool {
        let delta = end - start
        let t = min(1, max(0, simd_dot(center - start, delta) / max(0.0001, simd_length_squared(delta))))
        return simd_distance_squared(center, start + t * delta) < (padding + radius) * (padding + radius)
    }
}

struct Escape {
    let origin, direction: V2
    let length: Double

    // The body is drawn along the lateral axis. Inflate a continuous segment
    // test by its crosswise projection, and extend both ends for the head.
    func intersects(_ obstacle: Obstacle, size: Double, right: V2) -> Bool {
        let across = abs(simd_dot(direction, V2(-right.y, right.x)))
        let padding = (0.34 + 1.24 * across) * size
        let a = origin - direction * (1.24 * size)
        let b = origin + direction * (length + 1.24 * size)
        return obstacle.intersects(a, b, padding: padding)
    }

    // Reserve the narrowest available opening while growing this grove.
    // Never change a neighbour's trees or an already visible stretch.
    static func choose(origin: V2, station: Double, exit: Double, size: Double, path: Path,
                       obstacles: [Obstacle], maxCost: Double) -> (Escape, Set<Int>, Double)? {
        let right = path.right(station), along = V2(-right.y, right.x)
        let offset = exit * simd_dot(origin - path.point(station), right)
        let grove = ChristmasGrove.index(at: station)
        var best: (Escape, Set<Int>, Double)?
        for slope in [0.08, 0.0, 0.16, -0.12, 0.26, -0.24, 0.39, -0.36, 0.53, -0.48] {
            let direction = simd_normalize(right * exit + along * slope)
            let length = max(7, (17 - offset) / abs(simd_dot(direction, right)))
            let route = Escape(origin: origin, direction: direction, length: length)
            var gap = Set<Int>()
            let limit = best?.2 ?? maxCost
            var cost = 0.0
            for obstacle in obstacles where route.intersects(obstacle, size: size, right: right) {
                if obstacle.grove != grove { cost = .infinity; break }
                cost += 1 + min(1.7, obstacle.radius)
                if cost >= limit { break }
                gap.insert(obstacle.id)
            }
            if cost < limit { best = (route, gap, cost) }
            if cost == 0 { break }
        }
        return best
    }
}

// A track has a fixed ground position and the walk distance of its footfall.
// No frame history is needed. Pausing or seeking also freezes or replays snow.
struct SnowTrack {
    let pos, heading: V2
    let ground, born, station, size: Double
    let hoof: Bool

    func strength(at walker: Double) -> Double {
        let age = (walker - born) / walkSpeed
        return smooth(0, 0.13, age) * smooth(hoof ? 36 : 19, 2, age)
    }

    func thing(at walker: Double, right: V2, forward: V2) -> Thing? {
        let alpha = strength(at: walker)
        guard alpha > 0.01 else { return nil }
        return Thing(kind: .track, height: size, trunk: simd_dot(heading, forward), crown: 0.16,
                     base: simd_dot(heading, right), tint: alpha, id: -431, pos: pos, elev: ground + 0.008,
                     station: station, species: hoof ? 1 : 0)
    }

    static func draw(_ item: Thing, at c: V2, eye: Double, index: Int32, into prims: inout [GP]) {
        // Project both toes onto the snow. Foreshortening increases toward the horizon.
        let down = min(0.88, max(0.20, (eye - item.elev) / c.y))
        let along = V2(item.base - item.trunk * c.x / c.y, item.trunk * down)
        let normal = V2(-item.trunk - item.base * c.x / c.y, item.base * down)
        let angle = atan2(along.y, along.x)
        let length = max(0.29, simd_length(along))
        var d = Drawing(index: index, scale: item.height * (0.83 + 0.38 * item.tint))
        for sign in [-1.0, 1.0] {
            let toe = normal * (sign * (item.species == 1 ? 0.049 : 0.079))
            let slant = angle + sign * 0.14
            let a = 0.089 * length, b = 0.041 * min(1, down / length)
            d.oval(toe - V2(0.003, 0.009), a + 0.007, b + 0.006, 0xF5F7FF, slant)
            d.oval(toe, a, b, 0x8192A2, slant)
            d.oval(toe + V2(0, 0.005), a * 0.76, b * 0.62, 0x657786, slant)
        }
        prims.append(contentsOf: d.marks)
    }
}

extension Reindeer {
    func prints(in forest: Forest) -> [SnowTrack] {
        var marks: [SnowTrack] = []
        let right = forest.path.right(anchor.station)
        let stride = 1.14 * scale
        let normal = V2(-route.direction.y, route.direction.x)
        // The same four phases as leg() at the centre of its stance.
        for rear in [false, true] {
            for near in [false, true] {
                let shift = (rear ? 0.26 : 0) + (near ? 0 : 0.5)
                for step in 0...Int(route.length / stride + 1) {
                    let d = (Double(step) + 0.31 - shift) * stride
                    guard d > speed * 0.4 && d < route.length else { continue }
                    let seconds = turnDelay + 0.4 + d / speed
                    let born = anchor.station - departAt + seconds * walkSpeed
                    let x = (rear ? -0.46 : 0.42) * scale * exitBank
                    let center = route.origin + d * route.direction
                    let p = center + right * x + normal * ((near ? -0.14 : 0.14) * scale)
                    marks.append(SnowTrack(pos: p, heading: route.direction, ground: forest.land.height(p),
                                           born: born, station: anchor.station, size: scale, hoof: true))
                }
            }
        }
        return marks
    }
}

extension WoodlandGuest {
    func prints(in forest: Forest) -> [SnowTrack] {
        let r = forest.path.right(anchor.station)
        let heading = simd_normalize(r * side * 1.87 + V2(-r.y, r.x) * 1.34)
        return (1...11).compactMap { i in
            let t = Double(i) * 0.25 + (i > 3 ? 0.5 : 0)
            let born = anchor.station - distance + t * walkSpeed
            guard let item = pose(in: forest, walker: born) else { return nil }
            return SnowTrack(pos: item.pos, heading: heading, ground: forest.land.height(item.pos),
                             born: born, station: anchor.station, size: species == .chipmunk ? 0.44 : 0.60, hoof: false)
        }
    }
}

extension Drawing {
    mutating func mist(_ at: V2, radius: Double, opacity: Double, smoke: Bool = false) {
        marks.append(GP(p: SIMD4(Float(at.x * side), Float(at.y), Float(radius), Float(radius * 0.84)) * Float(scale),
                        q: SIMD2(Float(opacity), smoke ? 1 : 0), thing: index, type: 20))
    }
}
