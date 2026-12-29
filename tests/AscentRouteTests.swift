import Foundation
import simd

@main
struct AscentRouteTests {
    static func main() {
        let y = AscentVector(0,1,0), z = AscentVector(0,0,1)
        var kinds = Set<AscentSection.Kind>()
        var lengths = Set<Int>(), branches = Set<Int>()
        for seed in [UInt64(0),21,73,149,UInt64.max,1<<43] {
            let route = AscentRoute(seed)
            for id in -6...160 {
                let s = AscentSection(route.seed,id)
                kinds.insert(s.kind)
                lengths.insert(s.count)
                precondition(s.path.count == s.count+1 && s.count >= 80)
                precondition(s.path[0].p == .zero)
                for end in [s.path[0],s.path[s.count]] {
                    precondition(simd_distance(end.up,y) < 1e-5 && simd_distance(end.forward,z) < 1e-5)
                }
                for i in 0..<s.count {
                    let a = s.path[i], b = s.path[i+1]
                    precondition(route.seed.address(s.start+i) == id)
                    precondition(abs(simd_length(a.right)-1) < 1e-5)
                    precondition((0.63...1.2).contains(simd_distance(a.p,b.p)))
                    precondition(simd_dot(a.up,b.up) > 0.96)
                }
                if s.kind == .fold {
                    precondition(s.path.contains { $0.up.y < -0.999 })
                }
                if s.kind == .switchyard {
                    let cross = s.entry+s.length/2
                    branches.insert(s.path[cross].p.y > s.bypass[cross].p.y ? 1 : 0)
                    precondition(abs(s.path[cross].p.y-s.bypass[cross].p.y) > 3.9)
                    for k in [s.entry,s.exit] { precondition(s.path[k].p == s.bypass[k].p) }
                }
                let left = route.window(Double(s.end)-0.00001)
                let right = route.window(Double(s.end))
                precondition(right.current.id == id+1 && left.parcels.count == 9)
                for k in -28...28 {
                    let a = left.contact(s.end+k), b = right.contact(s.end+k)
                    precondition(simd_distance(a.p,b.p) < 0.0001)
                }
            }
            for t in [9_000_000.125,0,86400.5,150.95,9_000_000.125] {
                let warm = route.window(t)
                let cold = AscentRoute(seed).window(t)
                precondition(warm.frame.p == cold.frame.p)
                precondition(warm.sample(t+29).p == cold.sample(t+29).p)
                precondition(simd_length(warm.sample(t).p) < 0.0001)
            }
        }
        precondition(kinds.count == AscentSection.Kind.allCases.count && lengths.count > 24 && branches.count == 2)
        print("Ascent route connectivity, overpasses, folds and bounded random access passed")
    }
}
