import Foundation
import simd

extension AscentSection {
    // A river cut or a factory bay spans the whole turn. Extruding the
    // surroundings along each handhold would fold the far bank over the
    // exit and put trusses across the jump.
    func frontage(_ index: Int) -> AscentPose {
        let span: ClosedRange<Int>
        if let c = corner, (c.start...c.end).contains(index) { span = c.start...c.end }
        else if let c = cut, (c.start...c.end).contains(index) { span = c.start...c.end }
        else { return path[index] }
        let a = path[span.lowerBound], b = path[span.upperBound]
        let t = Float(index-span.lowerBound)/Float(span.upperBound-span.lowerBound)
        let d = b.p-a.p
        return AscentPose(p:a.p+d*t,forward:simd_normalize(AscentVector(d.x,0,d.z)),up:a.up)
    }

    func needsWideBay(_ start: Int, _ end: Int) -> Bool {
        if let c = corner, end >= c.start && start <= c.end { return true }
        if let c = cut, end >= c.start && start <= c.end { return true }
        // Reserve the flank for the whole sweep, including the approach.
        // Keep the banks fixed even when switching views or seeking.
        return crossings.contains { c in
            (c.move == .climb || c.move == .mantle) &&
                end >= c.center-c.span-4 && start <= c.landing+4
        }
    }
}

// Boundaries belong to the seeded street. One side develops before the
// other. The same limits drive buildings, tree density, lights and paving,
// so turning around or seeking into a mixed block cannot change a lot.
struct AscentStreet: Equatable {
    struct Edge: Equatable {
        let step: Int
        let lead: Float
        let width: Float

        static func halfWidth(_ seed: AscentSeed, _ id: Int) -> Float {
            30+seed.draw(id,503)*7
        }

        init(_ seed: AscentSeed, _ id: Int) {
            step = seed.start(id)
            lead = (seed.draw(id,501) < 0.5 ? -1:1)*(12+seed.draw(id,502)*9)
            width = Self.halfWidth(seed,id)
        }

        func blend(_ index: Int, _ side: Float = 0) -> Float {
            let half = width-abs(side)*9
            let t = max(0,min(1,0.5+0.5*(Float(index-step)+lead*side)/half))
            return t*t*(3-2*t)
        }
    }

    struct Lot: Equatable {
        enum Use { case trees, house, shop, flats }
        let step, key: Int
        let side, setback, size: Float
        let use: Use
    }

    let homes, shops, city, works, orbit: Edge
    var lots = [Lot]()

    init(_ seed: AscentSeed, _ id: Int) {
        let base = id-AscentSection.slot(id)
        homes = Edge(seed,base+2)
        shops = Edge(seed,base+3)
        city = Edge(seed,base+4)
        works = Edge(seed,base+5)
        orbit = Edge(seed,base+11)
    }

    // Partition by metres of usable frontage. The guide has extra
    // samples during a hang, so counting treads here would stack houses.
    mutating func subdivide(_ path: [AscentPose], _ start: Int, _ seed: AscentSeed) {
        var depth: [Float] = [0]
        for i in 1..<path.count {
            let delta = path[i].p-path[i-1].p
            depth.append(depth[i-1]+hypot(delta.x,delta.z))
        }
        let length = depth.last!
        for side: Float in [-1,1] {
            let road = start*2+(side>0 ? 1:0)
            let spacing: Float = 10.5+seed.draw(road,504)*2.82
            let count = max(1,Int(length/spacing))
            let interval = length/Float(count)
            var k = 0
            for i in 0..<count {
                let key = road*16+i
                let jitter = (seed.draw(key,505)-0.5)*(interval-9.5)
                let center = (Float(i)+0.5)*interval+jitter
                while k+1 < depth.count && depth[k+1] < center { k += 1 }
                // An inside corner can put two addresses a whole block
                // apart along the route but on the same piece of ground.
                if let last = lots.last, last.side == side {
                    while k+1 < path.count && simd_distance(path[k].p,path[last.step].p) <= 8 { k += 1 }
                    if k+1 == path.count { break }
                }
                let address = start+k
                let size = min(1,(interval-1.1)/10.2)*(0.88+0.12*seed.draw(key,506))
                let setback = 0.16+1.8*seed.draw(key,507)
                let use: Lot.Use
                if homes.blend(address,side) < 0.42 || seed.draw(key,508) < 0.09 {
                    use = .trees
                } else if city.blend(address,side) > 0.43 {
                    use = .flats
                } else if shops.blend(address,side) > 0.42 {
                    use = .shop
                } else { use = .house }
                lots.append(Lot(step:k,key:key,side:side,setback:setback,size:size,use:use))
            }
        }
    }
}
