import Foundation
import simd

// Exercise the actual mesh builders without a display or a Metal command queue.
// Looking only at the rail plan misses machinery on neighbouring flights.
@main
struct AscentClearanceTests {
    typealias V = SIMD3<Float>

    static func xyz(_ r: SIMD4<Float>) -> V { V(r.x,r.y,r.z) }

    static func obstructs(_ eye: V, _ block: Ascent.Solid) -> Bool {
        let delta = eye-xyz(block.center)
        let extent = xyz(block.surface)
        let limit = extent+0.09
        if simd_length_squared(delta) > simd_length_squared(limit) { return false }
        // Each box basis vector already includes the corresponding half-size.
        let local = V(simd_dot(delta,xyz(block.x)),
                      simd_dot(delta,xyz(block.y)),
                      simd_dot(delta,xyz(block.z)))
        return simd_reduce_max(abs(local)-limit*extent) < 0
    }

    static func main() {
        var samples = 0
        for seed: UInt64 in [21,73,149,0,42,.max] {
            let route = AscentRoute(seed)
            for tick in 1...1200 {
                let t = Double(tick)/4
                let scene = Ascent.Flight(t,route,firstPerson:true)
                let eye = xyz(scene.camera(1.6).eye)
                precondition(eye.x.isFinite && eye.y.isFinite && eye.z.isFinite)
                if scene.blocks.contains(where: { obstructs(eye,$0) }) {
                    FileHandle.standardError.write(Data("Blocked camera at seed \(seed), \(t)s\n".utf8))
                    exit(1)
                }
                samples += 1
            }
        }
        print("Ascent camera clearance passed at \(samples) positions")
    }
}
