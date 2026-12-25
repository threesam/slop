import Foundation
import simd

extension ChristmasGrove {
    func populate(forest: Forest, index: Int, items: [Thing], trees: [Thing], lit: [Thing],
                  blocked: (V2, Double, Double, Int) -> Bool) {
        let center = Self.center(index), key = Int(center), path = forest.path
        func roll(_ n: Int) -> Double { hash(key, n, 510) }
        func lateral(_ tree: Thing) -> Double {
            simd_dot(tree.pos - path.point(tree.station), path.right(tree.station))
        }
        // Each point gets its own depth. Passing under the sagging string
        // keeps both ends fixed to the trees even on a bend in the trail.
        if roll(0) < 0.46 {
            var best: (Thing, Thing)?
            var cost = Double.infinity
            for a in lit where a.height > 4.9 && abs(lateral(a)) < 9 {
                for b in lit where b.id != a.id && b.height > 4.9 && abs(lateral(b)) < 9 {
                    let span = simd_distance(a.pos, b.pos), depth = abs(a.station - b.station)
                    guard (3.6...15).contains(span), depth < 5.5, abs(a.elev - b.elev) < 2.0 else { continue }
                    let across = lateral(a) * lateral(b) < 0
                    let score = abs(span - 8) + depth * 0.7 + (across ? 0 : 4)
                    if score < cost { best = (a, b); cost = score }
                }
            }
            if let (a, b) = best {
                func attach(_ tree: Thing) -> (V2, Double) {
                    let h = min(4.6 + roll(1), 0.74 * tree.height)
                    let wood = tree.species == 0 ? [] : treeFor(tree).wood
                    let stem = trunk(tree, wood, at: h)
                    return (tree.pos + path.right(tree.station) * stem.x, tree.elev + h)
                }
                let start = attach(a), end = attach(b)
                let length = simd_distance(start.0, end.0)
                let sag = min(length * 0.115, 1.25)
                let segments = max(6, Int((length / 0.43).rounded()))
                for j in 0...segments {
                    let f = Double(j) / Double(segments)
                    let s = a.station + (b.station - a.station) * f
                    let pos = start.0 + (end.0 - start.0) * f
                    let altitude = start.1 + (end.1 - start.1) * f - 4 * sag * f * (1 - f)
                    cable.append(Thing(kind: .cable, height: 0.1, trunk: 0, crown: 0.05, base: 0, tint: 0,
                                       id: -key * 100 - 50 - j, pos: pos, elev: altitude, station: s, species: j))
                }
                extras.append(contentsOf: cable)
            }
        }

        // A camp needs a real opening, level snow, room for the seated elves
        // and a clear route past it for any approaching deer.
        let nearby = trees.filter { abs(lateral($0)) - $0.margin < 6 }
        if (nearby.count < 11 || mood(center).firs < 0.57) && roll(3) < 0.58 {
            let campID = -key * 100 - 7
            for n in 0..<30 {
                let s = center + 16 * roll(100 + n) - 8
                let side = n % 2 == 0 ? 1.0 : -1.0
                let right = path.right(s), pos = path.point(s) + right * side * (2.95 + roll(130 + n) * 2.4)
                let height = forest.land.height(pos)
                guard abs(forest.land.height(pos + right) - forest.land.height(pos - right)) < 0.31 else { continue }
                guard !items.contains(where: { $0.height > 0.36 && simd_distance(pos, $0.pos) < 1.56 + $0.margin }) else { continue }
                guard !deer.values.contains(where: { abs($0.anchor.station - s) < 3.2 }) else { continue }
                guard !blocked(pos, height + 0.35, s - 7, campID), !blocked(pos, height + 0.35, s - 9.5, campID) else { continue }
                extras.append(Thing(kind: .camp, height: 1.5, trunk: 0, crown: 1.6, base: 0, tint: roll(4),
                                    id: campID, pos: pos, elev: height, station: s))
                break
            }
        }

        func add(_ species: WoodlandGuest.Species, at s: Double, position: V2, lift: Double, side: Double) {
            let id = -key * 100 - 30 - guests.count
            let anchor = Thing(kind: .guest, height: 0.42, trunk: 0, crown: 0.65, base: 0, tint: 1,
                               id: id, pos: position, elev: forest.land.height(position) + lift, station: s, species: guests.count)
            let trigger = species == .cardinal ? 4.9 : 3.9
            guests.append(WoodlandGuest(species: species, anchor: anchor, side: side,
                                        distance: trigger + hash(id, 1, 512) * 4.25))
        }

        // Cardinals favour low boughs. Partridges forage in small groups.
        func perchCost(_ tree: Thing) -> Double {
            abs(tree.station - center) + 1.2 * abs(lateral(tree)) + (tree.kind == .giant ? 4 : 0)
        }
        let perches = nearby.sorted { perchCost($0) < perchCost($1) }
        let perched = roll(5) < 0.12 ? 0 : (roll(16) < 0.48 ? 2 : 1)
        for (n, tree) in perches.prefix(perched).enumerated() {
            let side = lateral(tree) > 0 ? 1.0 : -1.0
            var height = 1.35 + 1.2 * roll(6), offset = 0.0
            if tree.kind == .fir && tree.species == 0 {
                let tier = firTier(tree, 1)
                height = tier.y + tier.height * 0.18
                offset = -side * tier.radius * 0.94
            } else if tree.kind == .giant {
                offset = -side * trunk(tree, [], at: height).radius
            } else {
                let wood = treeFor(tree).wood
                let boughs = wood.filter { $0.b.y > 1 && $0.b.y < 4.2 && $0.b.x * side < -0.28 }
                if let bough = boughs.min(by: { $0.b.y < $1.b.y }) {
                    height = bough.b.y + bough.rb
                    offset = bough.b.x
                } else {
                    let stem = trunk(tree, wood, at: height)
                    offset = stem.x - side * stem.radius
                }
            }
            let position = tree.pos + path.right(tree.station) * offset
            add(n == 0 || roll(17) < 0.42 ? .cardinal : .chickadee, at: tree.station, position: position,
                lift: tree.elev + height - forest.land.height(position), side: side)
        }
        // Keep a little open snow around each forager. Birds feeding in
        // groups flush at slightly different moments, sometimes in pairs.
        func forage(_ species: WoodlandGuest.Species, near s: Double, side: Double, gap: Double) {
            for n in 0..<16 {
                let delta = n == 0 ? 0 : (hash(key + guests.count, n, 513) - 0.5) * (n < 7 ? 2.3 : 6.7)
                let station = min(center + 11, max(center - 11, s + delta))
                let offset = path.halfWidth(station) + (n < 7 ? gap : 0.35) + 0.31 * Double(n % 3)
                let pos = path.point(station) + path.right(station) * side * offset
                guard !guests.contains(where: { simd_distance(pos, $0.anchor.pos) < 0.58 }),
                      !items.contains(where: { $0.height > 0.24 && simd_distance(pos, $0.pos) < min(1.65, $0.margin) + 0.21 }),
                      !blocked(pos, forest.land.height(pos) + 0.25, station - 7, -1) else { continue }
                add(species, at: station, position: pos, lift: 0, side: side)
                return
            }
        }
        if roll(7) < 0.77 {
            let flock = 1 + Int(3.6 * roll(8))
            let side = roll(10) < 0.5 ? -1.0 : 1.0
            let species: WoodlandGuest.Species = roll(18) < 0.54 ? .partridge : .chickadee
            for i in 0..<flock {
                let s = center - 8 + roll(9) * 14 + 0.82 * Double(i)
                forage(species, near: s, side: side, gap: 0.35 + roll(20 + i) * 1.3)
            }
        }
        let count = roll(11) < 0.1 ? 0 : 1 + Int(2.8 * roll(15))
        for i in 0..<count {
            let side = roll(24 + i) < 0.5 ? -1.0 : 1.0
            let s = center - 9 + (Double(i) + roll(27 + i)) * 18 / Double(count)
            forage(roll(30 + i) < 0.76 ? .squirrel : .chipmunk, near: s, side: side, gap: 0.35 + 1.5 * roll(33 + i))
        }
    }
}

struct WoodlandGuest {
    enum Species: CaseIterable { case cardinal, partridge, chickadee, squirrel, chipmunk }
    let species: Species
    let anchor: Thing
    let side, distance: Double

    var bird: Bool { species == .cardinal || species == .partridge || species == .chickadee }

    func pose(in forest: Forest, walker: Double) -> Thing? {
        let ahead = anchor.station - walker
        guard ahead > 0 && ahead < 36 else { return nil }
        var item = anchor
        let t = max(0, (distance - ahead) / walkSpeed)
        let phase = t * 0.87 + hash(anchor.id, 2, 512) * 5.7
        let right = forest.path.right(anchor.station), forward = V2(-right.y, right.x)
        if bird {
            guard t < 4 else { return nil }
            let lift = species == .cardinal ? 1.75 : (species == .chickadee ? 1.54 : 1.16)
            let fly = t < 0.24 ? t*t/0.48 : t-0.12
            let flap = t * (species == .cardinal ? 34.0 : (species == .chickadee ? 42 : 25))
            item.pos += forward * (2.6 * fly) - right * side * fly * (2.55 + 0.19 * sin(phase))
            item.elev += t * lift + (0.02 * sin(flap + hash(anchor.id, 3, 512)*6.28) + 0.09) * smooth(0, 0.24, t)
        } else {
            guard t < 4.1 else { return nil }
            // Quick bounds separated by a brief, alert pause.
            let run = min(t, 0.75) + max(0, t - 1.25)
            let lands = run * 4
            let u = lands - floor(lands)
            let step = (floor(lands) + u*u*(3-2*u))*0.25
            item.pos += right * side * (1.87 * step) + forward * (1.34 * step + 0.17 * sin(step * 4))
            item.elev = forest.land.height(item.pos) + 0.081 * pow(sin(u * .pi),2)
        }
        return Thing(kind: .guest, height: item.height, trunk: 0, crown: item.crown, base: (distance-ahead) / walkSpeed,
                     tint: 1 - smooth(3, bird ? 4 : 4.1, t), id: item.id, pos: item.pos, elev: item.elev,
                     station: item.station, species: item.species)
    }

    func draw(_ item: Thing, time: Double, index: Int32, into prims: inout [GP]) {
        let t = max(0,item.base), phase = hash(anchor.id, 3, 512) * 6.28
        var d = Drawing(index:index, side:bird ? -side : side)
        let black: Int32 = 0x211B1D, ivory: Int32 = 0xFFE9C2
        if bird {
            let red = species == .cardinal
            let small = species == .chickadee
            d.scale = (small ? 0.72 : 1) * (0.91 + hash(anchor.id, 4, 512) * 0.19)
            let plumage: Int32 = red ? 0xDE3629 : (small ? 0xD4BA8A : 0x956648)
            let wing: Int32 = red ? 0x9B2224 : (small ? 0x455363 : 0x694638)
            let fly = smooth(-0.09,0.24,item.base)
            let flutter = sin(t*(red ? 34.0 : (small ? 42 : 25)) + phase)
            let sweep = cos(t*(red ? 34.0 : (small ? 42 : 25)) + phase)
            let chest = V2(0, (red ? 0.17 : 0.19) - 0.028*smooth(-0.18,-0.035,item.base)*(1-fly))
            let head = chest + V2(0.128 + 0.02*fly, 0.118 - 0.060*fly + (1-fly)*0.015*sin(time*3+phase))
            let long = red ? 1.12 : (small ? 0.94 : 1.06)
            func wingPose(_ near: Bool) {
                let cover:Int32 = near ? wing : (red ? 0x68252B:0x453D3C)
                let tip:Int32 = red ? 0x75202A : (small ? 0x343845 : 0x493534)
                let root = chest + V2(near ? -0.006 : 0.02,0.036)
                let elbow = root + V2(-0.063 + fly*(near ? -0.015 : 0.099),0.022+0.094*flutter*fly)
                let wrist = elbow + V2(-0.053 + fly*(0.070+0.045*sweep),-0.023+0.11*flutter*fly)
                d.line(root,elbow,0.063,0.058,cover)
                d.line(elbow,wrist,0.059,0.037,cover)
                for i in 0..<8 {
                    let a = Double(i)/7
                    let span = (0.17+0.046*sin(a*3.14))*long*(near ? 1:0.86)
                    let up = 0.84*flutter-0.25*sweep
                    let dx = fly*((near ? -0.24 : 0.13)+0.13*sweep-0.76*a)
                    let dy = fly*(up*(1.0-0.26*a) - 0.19*a)
                    let feather = wrist + V2(-0.108*(1-fly) + span*dx, -0.012 - 0.05*a*(1-fly) + span*dy)
                    d.line(wrist+V2(-0.04*a,0),feather,0.031,0.005,i%2==0 ? tip:cover)
                    d.line(wrist+(feather-wrist)*0.14,wrist+(feather-wrist)*0.69,0.01,0.003,near ? wing:tip)
                }
                d.oval((root+wrist)*0.5,0.084,0.051,cover,atan2(wrist.y-root.y,wrist.x-root.x))
                if !red {
                    for i in 0..<3 {
                        let u=Double(i)*0.23+0.18
                        let stripe=root + (wrist-root)*u
                        d.line(stripe+V2(0,0.025),stripe+V2(-0.022,-0.019),0.006,0.003,ivory)
                    }
                }
            }
            for x in [-0.047,0.046] {
                let foot = V2(x - 0.136*fly,0.009+0.092*fly)
                d.line(foot,V2(x+0.02,0.124),0.007,0.012,black)
                d.line(foot,foot+V2(0.045-0.088*fly,-0.006+0.015*fly),0.007,0.002,black)
            }
            wingPose(false)
            for n in 0...4 {
                let a=Double(n)/4
                let tailEnd = chest + V2((red ? -0.36 : -0.275)+0.022*a,-0.09+0.064*a+0.088*fly)
                d.line(chest-V2(0.055,0),tailEnd,0.044,0.009,n==0 ? black:wing)
            }
            d.oval(chest,red ? 0.171 : 0.207,red ? 0.113:0.144,plumage,0.19-0.16*fly)
            d.line(chest+V2(.init(0.065),0),head,0.103,0.083,plumage)
            d.oval(head,0.098,0.093,plumage)
            if red {
                d.line(head + V2(-0.02, 0.05), head + V2(-0.087, 0.163), 0.065, 0.005, plumage)
                d.oval(head + V2(0.047, -0.024), 0.06, 0.082, black)
            } else if small {
                d.oval(head + V2(-0.01, 0.035), 0.115, 0.079, black)
                d.oval(head + V2(0.014, -0.022), 0.101, 0.049, 0xFFFAE8)
                d.oval(head + V2(0.05, -0.085), 0.052, 0.046, black)
            } else {
                d.oval(head + V2(0.04, -0.015), 0.064, 0.08, 0xEEC088)
                d.oval(chest + V2(0.085, -0.043), 0.095, 0.099, ivory)
            }
            d.line(head + V2(0.087, -0.01), head + V2(0.17, -0.027), 0.039, 0.003, small ? black : 0xFFA539)
            d.oval(head + V2(0.05, 0.016), 0.017, 0.017, black)
            d.oval(head + V2(0.054, 0.021), 0.007, 0.007, ivory)
            wingPose(true)
        } else {
            let chip = species == .chipmunk
            d.scale = (chip ? 0.74 : 1) * (0.88 + 0.29 * hash(anchor.id, 6, 512))
            let fur: Int32 = chip ? 0xB66A31 : 0xAA5126
            let tail: Int32 = chip ? 0x794327 : 0x823A20
            let run = min(t, 0.75) + max(0, t - 1.25)
            let yaw = -cos(.pi*smooth(-0.38,0,item.base))
            let face = abs(yaw), turn = 1-face
            let extended = smooth(-0.14,0.08,item.base)*(1-smooth(0.63,0.79,t)) + smooth(1.14,1.31,t)
            let wave = sin(run*8.0*Double.pi)
            let rise = pow(sin(run*4.0*Double.pi),2)
            let hip = V2(-0.065*yaw,0.126)
            let chest = V2((0.046+0.085*extended)*yaw,0.267-0.109*extended+0.016*wave)
            let head = chest+V2(0.075*yaw,0.086+0.008*sin(phase+time*3))
            let tip = hip+V2(yaw*(-0.135+0.052*sin(time*2+phase)-0.32*extended),0.40-0.259*extended+0.042*wave)
            let bend = hip+V2((-0.46+0.11*extended)*yaw,0.164+0.19*(1-extended)+0.048*wave)
            func curve(_ a:Double) -> V2 { hip*((1-a)*(1-a))+bend*(2*a*(1-a))+tip*(a*a) }
            let brush:Double = chip ? 0.047:0.099
            for i in 0..<13 {
                let a=Double(i)/13, b=Double(i+1)/13
                func radius(_ u:Double)->Double { brush*(0.32+0.76*pow(max(0,sin(u*3.14)),0.78)) }
                d.line(curve(a),curve(b),radius(a),radius(b),tail)
                d.line(curve(a)+V2(-0.008,0.016),curve(b)+V2(-0.008,0.016),0.69*radius(a),0.69*radius(b),fur)
            }
            d.line(hip,chest,0.108,0.085,fur)
            d.oval(hip,0.112,0.118,fur)
            d.oval(chest+V2(0.039*yaw,-0.059),0.065,0.083,ivory,0.42*yaw*extended)
            if chip {
                for i in 0..<3 {
                    let a=Double(i)*0.024
                    let diff=V2((-0.074+a)*yaw,0.070+0.026*extended-0.48*a)
                    d.line(hip+diff,chest+diff*0.65,0.014,0.009,i==1 ? ivory:black)
                }
            }
            for i in [-1.0,1] {
                let ear = head+V2(-0.053*yaw+i*(0.04+0.03*turn),0.079)
                d.oval(ear,0.033,0.047,tail,0.23*yaw)
                d.oval(ear+V2(0.007*yaw,0),0.016,0.026,0xD08C62,0.23*yaw)
            }
            d.oval(head,0.106,0.091,fur)
            d.oval(head+V2(0.078*yaw,-0.026),0.063,0.036,ivory)
            d.oval(head+V2(0.13*yaw,-0.017),0.019,0.013,black)
            for i in [-1.0,1] {
                let eye=head+V2(i*0.048-0.008*yaw,0.014)
                let visible=smooth(-0.72,-0.21,i*yaw)
                if visible>0.001 {
                    d.oval(eye,0.019*visible,0.023*visible,black)
                    d.oval(eye+V2(0.005,0.006),0.006*visible,0.006*visible,ivory)
                }
                let rear = V2(yaw*(-0.038 - rise*0.115 + wave*0.065)+i*(0.036+turn*0.027),0.021+rise*0.036)
                d.line(hip+V2(0.029*i,0.006),rear,0.068,0.019,i<0 ? tail:fur)
                d.line(rear,rear+V2(0.07*yaw,0),0.018,0.009,tail)
                let arm = chest+V2((0.077 + wave*0.078)*yaw + i*0.039,-0.106-0.016*extended+0.041*rise)
                d.line(chest+V2(0.034*i,0),arm,0.037,0.015,i<0 ? tail:fur)
                d.oval(arm,0.022,0.015,tail)
            }
        }
        prims.append(contentsOf: d.marks)
    }
}

// A small gathering in a clearing. Knees and boots point in toward the
// fire, and each elf warms its hands at a different pace.
func drawCamp(_ item: Thing, time: Double, index: Int32, into prims: inout [GP]) {
    let phase = time + 6.28 * item.tint
    let cream: Int32 = 0xFFEDCD, boot: Int32 = 0x432C22
    if fireside && (portrait || item.station < 105 || hash(item.id, 881) < 0.33) {
        hostsAtFire(item.id, time: time, index: index, into: &prims)
    } else {
        if item.tint > 0.59 {
            var far = Drawing(index: index, scale: 0.83)
            far.line(V2(-0.25, 0.22), V2(-0.29, 0.61), 0.156, 0.131, 0x1A6759)
            far.oval(V2(-0.28, 0.83), 0.167, 0.165, 0xE3A470)
            far.line(V2(-0.29, 0.997), V2(-0.51, 1.28), 0.176, 0.018, 0xB8352A)
            far.line(V2(-0.46, 0.964), V2(-0.12, 0.984), 0.042, 0.05, cream)
            far.oval(V2(-0.51, 1.28), 0.064, 0.064, 0xFFC151)
            for x in [-0.34, -0.22] { far.oval(V2(x, 0.83), 0.017, 0.022, boot) }
            prims.append(contentsOf: far.marks)
        }
        for side in [-1.0, 1.0] {
            var elf = Drawing(index: index, side: side)
            let coat: Int32 = side > 0 ? 0x17644E : 0xA53023
            let hat: Int32 = side > 0 ? 0xD83E2C : 0x17644E
            let sway = 0.032 * sin(phase * 1.34 + side * 2.5)
            let hip = V2(1.015, 0.315), chin = V2(0.917 + sway, 0.795)
            elf.shadow(V2(0.89, 0.01), 0.64, 0.085)
            elf.line(V2(0.95, 0.105), V2(1.29, 0.105), 0.124, 0.129, 0x745137)
            elf.oval(V2(1.24, 0.107), 0.12, 0.114, 0xBA8952)
            elf.oval(V2(1.24, 0.107), 0.067, 0.061, 0x94613B)
            for k in [0.0, 0.114] {
                let knee = V2(0.674 + k, 0.29 + k * 0.34)
                let ankle = V2(0.613 + k, 0.091)
                elf.line(hip, knee, 0.101, 0.081, coat)
                elf.line(knee, ankle, 0.063, 0.048, 0xC94127)
                elf.oval(ankle + V2(0.02, 0.071), 0.056, 0.025, cream)
                elf.oval(ankle + V2(-0.036, -0.017), 0.112, 0.067, boot, -0.13)
            }
            elf.line(hip, chin + V2(0.036, -0.16), 0.18, 0.128, coat)
            elf.line(chin + V2(-0.12, -0.179), chin + V2(0.15, -0.136), 0.053, 0.055, 0xFFB73F)
            elf.oval(chin, 0.175, 0.177, 0xF3B777)
            elf.line(chin + V2(0.134, -0.017), chin + V2(0.234, 0.07), 0.051, 0.004, 0xEDA369)
            elf.oval(chin + V2(-0.165, -0.032), 0.047, 0.034, 0xDD8252)
            elf.oval(chin + V2(-0.084, 0.003), 0.019, 0.025, 0x36241E)
            elf.line(chin + V2(-0.095, -0.093), chin + V2(-0.044, -0.077), 0.009, 0.01, 0x882F23)
            elf.line(chin + V2(0.018, 0.147), chin + V2(0.187, 0.382), 0.167, 0.046, hat)
            elf.line(chin + V2(-0.171, 0.116), chin + V2(0.153, 0.063), 0.052, 0.05, cream)
            elf.oval(chin + V2(0.197, 0.386), 0.065, 0.064, 0xFFCB53)
            let hand = V2(0.575 + sway, 0.504 + sway * 1.7)
            elf.line(chin + V2(0.085, -0.213), V2(0.837, 0.465), 0.083, 0.074, coat)
            elf.line(V2(0.837, 0.465), hand, 0.071, 0.054, coat)
            elf.oval(hand + V2(0.068, 0), 0.045, 0.075, cream, -0.17)
            elf.oval(hand, 0.067, 0.088, 0xCD482C, 0.35)
            prims.append(contentsOf: elf.marks)
        }
    }
    var fire = Drawing(index: index)
    fire.shadow(V2(0, 0), 0.54, 0.109)
    for i in 0..<8 {
        let a = Double(i) * 0.25 * .pi
        fire.oval(V2(0.4 * cos(a), 0.074 + 0.047 * sin(a)), 0.107, 0.067, 0x81746A)
    }
    for x in [-1.0, 1.0] {
        fire.line(V2(0.267 * x, 0.097), V2(-0.12 * x, 0.289), 0.076, 0.056, 0x553123)
    }
    prims.append(contentsOf: fire.marks)
    // Elliptical light falls on the snow and a flickering amber halo on the faces.
    prims.append(GP(p: SIMD4(0, 0.035, 1.68, 0.232), q: SIMD2(0.48, 0), thing: index, type: 19))
    prims.append(GP(p: SIMD4(0, 0.384, 1.68, 1.12), q: SIMD2(0.33, 0), thing: index, type: 19))
    var flame = Drawing(index: index)
    for i in 0..<5 {
        let x = Double(i - 2) * 0.094
        let h = 0.75 - 1.5 * abs(x) + 0.083 * sin(phase * 6 + Double(i) * 1.96)
        let tip = V2(x + 0.076 * sin(phase * 4 + Double(i)), h)
        flame.line(V2(x * 0.81, 0.253), tip, 0.115, 0.008, 0xFF6D1B)
        flame.line(V2(x * 0.68, 0.236), tip * 0.8, 0.093, 0.006, 0xFFB426)
    }
    flame.line(V2(-0.045, 0.235), V2(0.03 + 0.052 * sin(phase * 5), 0.49 + 0.06 * sin(phase * 7)), 0.106, 0.004, 0xFFEB97)
    flame.line(V2(0.068, 0.239), V2(0.138, 0.39 + 0.047 * sin(phase * 6)), 0.076, 0.003, 0xFFEB97)
    for i in 0..<5 {
        let t = (phase * 0.57 + Double(i) * 0.2).truncatingRemainder(dividingBy: 1)
        flame.oval(V2(sin(t * 6 + Double(i)) * 0.193, 0.49 + t * 0.92), 0.015 * (1 - t), 0.026 * (1 - t), 0xFFB621)
    }
    // Tag the flame strokes as emissive, sharing the character geometry.
    for var mark in flame.marks { mark.type |= 0x04000000; prims.append(mark) }
}

// One potential sighting in each seven-minute stretch. Give the fox some
// space from the bridge, and test both the approach and the escape lane.
struct Fox {
    let origin, direction: V2
    let station, side: Double
    let gap: Set<Int>

    static func scheduled(_ index: Int) -> Bool {
        guard index >= 0 else { return false }
        let slot = index / 7
        var chosen = slot * 7 + 2 + Int(hash(slot, 0, 570) * 3)
        if chosen % 10 == 1 { chosen -= 1 }
        if chosen % 10 == 2 { chosen += 1 }
        return index == chosen
    }

    static func find(index: Int, in forest: Forest, obstacles: [Obstacle],
                     blocked: (V2, Double, Double, Int) -> Bool) -> Fox? {
        guard scheduled(index) else { return nil }
        let path = forest.path, center = ChristmasGrove.center(index)
        var best: Fox?
        for i in 0..<96 {
            let s = center + 15 * hash(index, i, 571) - 7.5
            let side = i % 2 == 0 ? 1.0 : -1.0
            let r = path.right(s), f = V2(-r.y, r.x)
            let p = path.point(s) + side * r * (1.55 + 2.5 * hash(index, i, 572))
            let face = forest.land.height(p) + 0.61
            if blocked(p, face, s - 9, -1) || blocked(p, face, s - 12, -1) { continue }
            let v = simd_normalize(side * r + f * (0.86 * hash(index, i, 573) - 0.28))
            let blockedLane = obstacles.filter { $0.intersects(p - v * 0.62, p + v * 7.5, padding: 0.24) }
            guard blockedLane.count < (best?.gap.count ?? 4), blockedLane.allSatisfy({ $0.grove == index }) else { continue }
            best = Fox(origin: p, direction: v, station: s, side: side, gap: Set(blockedLane.map { $0.id }))
            if blockedLane.isEmpty { break }
        }
        return best
    }

    func pose(in forest: Forest, walker: Double) -> Thing? {
        let distance = station - walker
        let t = (8 - distance) / walkSpeed
        guard distance < 38 && t < 3.25 else { return nil }
        let run = max(0, t)
        let travel = 2.28 * (run < 0.5 ? run * run : run - 0.25)
        let pos = origin + travel * direction
        let bounce = 0.020 * pow(sin(travel * 2 * .pi / 1.05), 2)
        return Thing(kind: .fox, height: 1, trunk: side, crown: 1.3, base: t, tint: smooth(3.25, 2.48, t),
                     id: -437, pos: pos, elev: forest.land.height(pos) + bounce, station: station)
    }
}

func drawFox(_ item: Thing, time: Double, index: Int32, into prims: inout [GP]) {
    let t = item.base, side = item.trunk
    var d = Drawing(index: index, side: side)
    let rust: Int32 = 0xCF551A, red: Int32 = 0xEB7124, dark: Int32 = 0x342024, cream: Int32 = 0xFFF2D2
    let moving = smooth(0, 0.42, t)
    let clock = max(0,t)
    let travel = 2.28 * (clock < 0.5 ? clock*clock : clock-0.25)
    let cycle = travel / 1.05
    let wave = sin(2*Double.pi*cycle)*moving
    let hip = V2(-0.24, 0.434+0.029*wave)
    let shoulder = V2(0.22,0.492-0.062*moving-0.021*wave)
    let head = shoulder+V2(0.143+0.082*moving,0.192-0.115*moving+0.011*sin(time*2))
    d.shadow(V2(-0.03,0),0.75,0.066)
    func brush(_ u:Double)->V2 {
        let sweep = -0.31*sin(u*2.12)+u*u*(0.17+0.12*moving) + u*0.041*sin(time*1.8) + u*0.075*wave
        return hip+V2(-0.83*u,sweep)
    }
    func fluffy(_ a:Double)->Double {0.018+0.124*pow(sin(3.141*a),0.67)}
    for i in 0..<21 {
        let a=Double(i)/21, b=Double(i+1)/21
        d.line(brush(a),brush(b),fluffy(a),fluffy(b), i>=15 ? cream : rust)
        let shift=V2(0,0.026)
        if i < 15 {d.line(brush(a)+shift,brush(b)+shift,fluffy(a)*0.70,fluffy(b)*0.70,red)}
    }
    func paw(_ rear:Bool, _ near:Bool) {
        let joint = rear ? hip:shoulder
        let u = cycle + (rear ? 0:0.49) + (near ? 0:0.5)
        let p = u-floor(u), stance = 0.40
        let recovery = max(0,(p-stance)/(1-stance))
        let reach = 1.05*(0.5*stance - p + smooth(stance,1,p))
        let hang = sin(.pi*recovery)
        let rest = (near ? -0.064:0.068)+(rear ? -0.04:0.02)
        let stride = rest*(1-moving)+moving*reach
        let foot=V2(joint.x+stride,0.033+0.124*moving*hang)
        let heel=foot+V2(-0.063-0.07*moving*hang,0.092)
        let jointX = joint.x + (rear ? 0.047:-0.034)+0.22*stride
        let knee=V2(jointX,0.257+0.047*moving*hang)
        d.line(joint,knee,rear ? 0.103:0.068,0.045,near ? rust : 0x73331C)
        d.line(knee,heel,0.043,0.024,near ? 0x553432:dark)
        d.line(heel,foot,0.025,0.021,dark)
        d.oval(foot,0.053,0.027,dark,0.19*hang)
        if near {d.line(foot,foot+V2(0.043,0.005),0.014,0.008,0x825341)}
    }
    paw(true,false); paw(false,false)
    d.line(hip,shoulder,0.16,0.155,rust)
    d.oval((hip+shoulder)*0.5+V2(0,0.012),0.335,0.152,red,0.08)
    paw(true,true); paw(false,true)
    d.oval(hip+V2(0,-0.015),0.136,0.146,rust,-0.22)
    d.line(shoulder,head,0.155,0.102,red)
    d.line(shoulder+V2(0.075,-0.096),head,0.045,0.108,cream)
    for i in 0..<12 {
        let p = shoulder+V2(0.006*Double(i),0.037)
        d.line(p,p+V2(-0.027,-0.093-0.034*hash(i,9,915)),0.016,0.001,cream)
    }
    let glance = smooth(-7, -4, t) * smooth(-0.2, -1.1, t)
    let nose = head + V2(0.207 * (1 - glance), -0.068)
    for sign in [-1.0, 1.0] {
        let ear = head + V2(0.095 * sign, 0.087)
        let tip = ear + V2(sign * 0.054 - 0.047 * moving, 0.146 + 0.024 * sin(time * 3 + sign))
        d.line(ear, tip, 0.087, 0.005, dark)
        d.line(ear, tip - V2(0, 0.031), 0.063, 0.002, red)
    }
    d.oval(head,0.147,0.128,red)
    for sign in [-1.0,1.0] {
        let visibility = sign < 0 ? smooth(0.18,0.76,glance):1
        if visibility < 0.001 {continue}
        let cheek = head + V2(0.116*sign, -0.054)
        d.line(cheek,nose+V2(0,-0.021),0.052*visibility,0.025*visibility,cream)
        for j in 0..<5 {
            let tuft=cheek+V2(0,0.056-0.013*Double(j))
            d.line(tuft,tuft+V2(0.05*sign,-0.022),0.019*visibility,0.001, j<2 ? rust:cream)
        }
        let eye = head + V2(0.068 * (sign > 0 ? 1 : 1 - 2 * glance),0.008)
        d.oval(eye,0.028*visibility,0.022*visibility,dark,sign*0.28)
        d.oval(eye+V2(0.001,0),0.014*visibility,0.012*visibility,0xAD692B)
        d.oval(eye,0.008*visibility,0.013*visibility,0x16161C)
        d.oval(eye+V2(0.004,0.005),0.004*visibility,0.005*visibility,cream)
    }
    d.line(head+V2(0.020,0),nose,0.042,0.024,red)
    for sign in [-1.0,1.0] {
        let a = (sign < 0 ? glance : 1.0)
        if a > 0.05 {
            for j in 0..<3 {
                let start = nose + V2(0.015*sign*a,0.004-0.011*Double(j))
                d.line(start,start+V2(0.096*a*sign,-0.021*Double(j)),0.0025,0.0009,0xBAA591)
            }
        }
    }
    d.oval(nose,0.032,0.022,dark)
    d.oval(nose+V2(-0.006,0.008),0.011,0.005,0xAE8872)
    prims.append(contentsOf: d.marks)
}
