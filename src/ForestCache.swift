import Foundation
import Metal
import simd

// Trees, rocks and grass already face the camera. Bake their static
// geometry once in local metres, then project each item independently.
// Lights, elves, weather, depth ordering, fog and lighting stay live.
final class TreeAtlas {
    let texture: MTLTexture
    private var entries: [SIMD2<Int>: (sprite: GP, frame: Int)] = [:]
    private var free: [[SIMD2<Int>]] = []
    private var sizes: [Int] = []
    private var frame = 0
    private var season = -1
    private(set) var objects: [GT] = []
    private var christmas = false
    private(set) var clears: [GP] = []
    private(set) var marks: [GP] = []

    init(device: MTLDevice) {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 4096, height: 7424, mipmapped: false)
        desc.storageMode = .private
        desc.usage = [.renderTarget, .shaderRead]
        texture = device.makeTexture(descriptor: desc)!
    }

    func begin(snow: Float, night: Bool, christmas: Bool) {
        self.christmas = christmas
        let key = Int((snow * 8).rounded()) + (night ? 16 : 0) + (christmas ? 32 : 0)
        if key != season {
            season = key
            entries.removeAll(keepingCapacity: true)
            // Keep the original tree budget separate. The lower rows hold
            // 256 small, 128 medium, 32 large and 8 near ground features.
            let tiers = christmas
                ? [(0, 1024, 128), (1024, 2560, 256), (2560, 4608, 512), (4608, 5632, 1024),
                   (5632, 5888, 64), (5888, 6400, 128), (6400, 6912, 256), (6912, 7424, 512)]
                : [(0, 1536, 128), (1536, 3072, 256), (3072, 4096, 512)]
            sizes = tiers.map { $0.2 }
            free = tiers.map { start, end, size in
                stride(from: start, to: end, by: size).flatMap { y in
                    stride(from: 0, to: 4096, by: size).map { x in SIMD2(x, y) }
                }
            }
        } else {
            for (key, entry) in entries where entry.frame < frame {
                free[key.y].append(SIMD2(Int(entry.sprite.p.x), Int(entry.sprite.p.y)))
                entries.removeValue(forKey: key)
            }
        }
        frame += 1
        objects.removeAll(keepingCapacity: true)
        clears.removeAll(keepingCapacity: true)
        marks.removeAll(keepingCapacity: true)
    }

    func sprite(_ tree: Thing, _ projected: GT, at index: Int32) -> GP? {
        let detailed = christmas && (tree.species == 0 || tree.kind == .giant)
        let height = (projected.height - (tree.kind == .giant ? projected.base : 0)) * projected.sc
        if !detailed && height >= (tree.species == 0 ? 700 : 470) { return nil }
        // Reserve the largest tiles for the trees actually filling the screen.
        var tier = height < 110 ? 0 : (height < 225 ? 1 : (height < 900 ? 2 : 3))
        // Reuse the next smaller image in a dense grove instead of
        // regenerating thousands of sprays on every frame.
        if !detailed { tier = min(2, tier) }
        while detailed && tier > 0 && free[tier].isEmpty && entries[SIMD2(tree.id, tier)] == nil { tier -= 1 }
        return tile(tree.id, tier, projected, index) {
            treeGeometry(tree, projected, detailed: detailed, tier: tier)
        }
    }

    // Keep at least one texel per output pixel. The closest boulders use
    // the procedural shader directly when they outgrow the largest tile.
    func groundSprite(_ item: Thing, _ view: GT, at index: Int32) -> GP? {
        let rock = item.kind == .rock
        let width = view.crown * (rock ? 1.3 : 1.5)
        let lower = SIMD2(-width, rock ? -0.22 * view.height : 0)
        let upper = SIMD2(width, rock ? 1.18 * view.height : view.height)
        let pixels = (upper - lower).max() * view.sc
        guard pixels <= 508 else { return nil }
        let tier = pixels <= 60 ? 4 : pixels <= 124 ? 5 : pixels <= 252 ? 6 : 7
        return tile(item.id, tier, view, index) {
            (lower, upper, [GP(type: rock ? 6 : 5)])
        }
    }

    private typealias Geometry = (SIMD2<Float>, SIMD2<Float>, [GP])

    private func tile(_ id: Int, _ tier: Int, _ projected: GT, _ index: Int32, geometry: () -> Geometry) -> GP? {
        let key = SIMD2(id, tier)
        if var entry = entries[key] {
            entries[key]?.frame = frame
            entry.sprite.thing = index
            return entry.sprite
        }
        guard let origin = free[tier].popLast() else { return nil }
        let size = Float(sizes[tier])
        let x = Float(origin.x), y = Float(origin.y)
        let bounds = geometry()
        var lower = bounds.0
        let upper = bounds.1, branches = bounds.2
        // A transparent gutter keeps bilinear samples inside the tile.
        let scale = (size - 4) / (upper - lower).max()
        // A wide, low object occupies only a few rows of its square tile.
        let rows = christmas ? min(size, ceil((upper.y - lower.y) * scale) + 4) : size
        lower -= 2 / scale
        var t = projected
        t.su = x - lower.x * scale
        t.sb = y + rows + lower.y * scale
        t.sc = scale
        t.alpha = 1
        t.fz = 0
        t.p0 = Int32(origin.x)
        t.p1 = Int32(origin.y)
        t.decoration = size
        let slot = Int32(objects.count)
        objects.append(t)
        clears.append(GP(p: SIMD4(x, y, x + size - 1, y + size - 1), thing: slot, type: 18))
        for var primitive in branches {
            primitive.thing = slot
            marks.append(primitive)
        }
        let sprite = GP(p: SIMD4(x, y, scale, rows), q: lower, thing: index, type: 17)
        entries[key] = (sprite, frame)
        return sprite
    }

    private func treeGeometry(_ tree: Thing, _ projected: GT, detailed: Bool, tier: Int) -> Geometry {
        var lower = SIMD2(-projected.crown * 1.2, min(0, projected.base - projected.height * 0.09))
        var upper = SIMD2(projected.crown * 1.2, projected.height)
        var branches: [GP]
        if detailed {
            branches = whorls(tree, tier: tier)
            if tree.kind == .giant { lower.y = projected.base }
            for p in branches {
                let a = SIMD2(p.p.x, p.p.y), b = SIMD2(p.p.z, p.p.w)
                let radius = max(p.q.x, p.q.y)
                lower = simd_min(lower, simd_min(a, b) - radius)
                upper = simd_max(upper, simd_max(a, b) + radius)
            }
        } else if tree.species == 0 {
            branches = [GP(type: 2), GP(type: 1)]
        } else {
            branches = primsFor(tree)
            for p in branches {
                let a = SIMD2(p.p.x, p.p.y), b = SIMD2(p.p.z, p.p.w)
                if p.type == 7 {
                    lower = simd_min(lower, a - b * SIMD2(1.2, 0.7))
                    upper = simd_max(upper, a + b * SIMD2(1.2, 1.35))
                } else {
                    lower = simd_min(lower, simd_min(a, b) - max(p.q.x, p.q.y))
                    upper = simd_max(upper, simd_max(a, b) + max(p.q.x, p.q.y))
                }
            }
        }
        if christmas {
            let span = max(-lower.x, upper.x)
            lower.x = -span
            upper.x = span
        }
        return (lower, upper, branches)
    }
}
