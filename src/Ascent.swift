import Foundation
import Metal
import simd

// Ascent. The stair flight and runner share the same tread coordinates.
// Project the sky with the same lens, then add rain and lens scatter once.
final class Ascent {
    typealias Vector = SIMD3<Float>
    typealias Row = SIMD4<Float>
    struct View {
        var eye, right, up, forward, light, size, storm, vent, district, orbit, descent: Row
    }
    struct Solid {
        var center, x, y, z, surface: Row
    }
    private let route: AscentRoute
    private let firstPerson: Bool
    private let geometry, sky, finish: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let samples: Int
    private var color, depth, output, msaa: MTLTexture?

    init(_ device: MTLDevice, seed: UInt64, firstPerson: Bool) {
        route = AscentRoute(seed)
        self.firstPerson = firstPerson
        let count = device.supportsTextureSampleCount(4) ? 4 : 1
        samples = count
        let lib = try! device.makeLibrary(source: ascentShaderSource, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, depth: Bool) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vertex)
            d.fragmentFunction = lib.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = depth ? .rgba16Float : .bgra8Unorm
            if depth {
                d.depthAttachmentPixelFormat = .depth32Float
                d.rasterSampleCount = count
            }
            return try! device.makeRenderPipelineState(descriptor: d)
        }
        geometry = pipeline("solidVertex", "material", depth: true)
        sky = pipeline("screen", "sky", depth: true)
        finish = pipeline("screen", "lens", depth: false)
        let d = MTLDepthStencilDescriptor()
        d.isDepthWriteEnabled = true
        d.depthCompareFunction = .lessEqual
        depthState = device.makeDepthStencilState(descriptor: d)!
    }

    func encode(_ cb: MTLCommandBuffer, _ time: Double, _ w: Int, _ h: Int,
                into target: MTLTexture? = nil) -> MTLTexture {
        func texture(_ format: MTLPixelFormat, sample: Bool = false, count: Int = 1) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            if count > 1 {
                d.sampleCount = count
                d.textureType = .type2DMultisample
            }
            d.usage = sample ? [.renderTarget, .shaderRead] : .renderTarget
            d.storageMode = .private
            return cb.device.makeTexture(descriptor: d)!
        }
        if color?.width != w || color?.height != h {
            color = texture(.rgba16Float, sample: true)
            depth = texture(.depth32Float, count: samples)
            msaa = samples > 1 ? texture(.rgba16Float, count: samples) : nil
            output = nil
        }
        if target == nil && output == nil { output = texture(.bgra8Unorm, sample: true) }
        let destination = target ?? output!
        let world = Flight(time, route, firstPerson: firstPerson)
        var view = world.camera(Float(w) / Float(h))
        let pressure = world.motion.pursuit
        view.size = Row(Float(w),Float(h),pressure,sin(world.motion.relative*0.38))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaa ?? color
        if samples > 1 { pass.colorAttachments[0].resolveTexture = color }
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = samples > 1 ? .multisampleResolve : .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        let enc = cb.makeRenderCommandEncoder(descriptor: pass)!
        enc.setDepthStencilState(depthState)
        enc.setRenderPipelineState(geometry)
        enc.setVertexBytes(&view, length: MemoryLayout<View>.stride, index: 1)
        enc.setFragmentBytes(&view, length: MemoryLayout<View>.stride, index: 1)
        func draw(_ solids: [Solid], vertices: Int) {
            guard !solids.isEmpty else { return }
            let buffer = solids.withUnsafeBytes {
                cb.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)!
            }
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices, instanceCount: solids.count)
        }
        draw(world.rounded, vertices: 12 * 7 * 6)
        draw(world.blocks, vertices: 36)
        enc.setRenderPipelineState(sky)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()

        let grade = MTLRenderPassDescriptor()
        grade.colorAttachments[0].texture = destination
        grade.colorAttachments[0].loadAction = .dontCare
        grade.colorAttachments[0].storeAction = .store
        let post = cb.makeRenderCommandEncoder(descriptor: grade)!
        post.setRenderPipelineState(finish)
        post.setFragmentBytes(&view, length: MemoryLayout<View>.stride, index: 1)
        post.setFragmentTexture(color, index: 0)
        post.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        post.endEncoding()
        return destination
    }
}
