import MetalKit
import SwiftUI

struct Prism: NSViewRepresentable {
    let trackPointer: Bool
    private static let renderer = Renderer()

    func makeNSView(context: Context) -> Lens {
        let view = Lens(frame: .zero, device: Self.renderer?.queue.device)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.delegate = view
        return view
    }

    func updateNSView(_ view: Lens, context: Context) {
        view.trackPointer = trackPointer
    }

    final class Lens: MTKView, MTKViewDelegate {
        var trackPointer = true {
            didSet { if !trackPointer { light = .zero } }
        }
        private var tracking: NSTrackingArea?
        private var light = SIMD2<Float>.zero {
            didSet { if oldValue != light { needsDisplay = true } }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseMoved(with event: NSEvent) {
            guard trackPointer, bounds.width > 0, bounds.height > 0 else { return }
            let location = convert(event.locationInWindow, from: nil)
            let x = 2 * location.x / bounds.width - 1
            let y = 2 * location.y / bounds.height - 1
            light = SIMD2(Float(x), Float(isFlipped ? y : -y))
        }

        override func mouseExited(with event: NSEvent) { light = .zero }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.needsDisplay = true
        }

        func draw(in view: MTKView) {
            guard let renderer = Prism.renderer, let pass = view.currentRenderPassDescriptor,
                let surface = view.currentDrawable, let buffer = renderer.queue.makeCommandBuffer(),
                let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
            else { return }
            let size = view.drawableSize
            var input = SIMD4(Float(size.width), Float(size.height), light.x, light.y)
            encoder.setRenderPipelineState(renderer.pipeline)
            encoder.setFragmentBytes(&input, length: MemoryLayout.size(ofValue: input), index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(surface)
            buffer.commit()
        }
    }

    private struct Renderer {
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState

        init?() {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                let library = try? device.makeLibrary(source: Self.source, options: nil)
            else { return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "triangle")
            descriptor.fragmentFunction = library.makeFunction(name: "prism")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
                return nil
            }
            self.pipeline = pipeline
            self.queue = queue
        }

        static let source = """
            #include <metal_stdlib>
            using namespace metal;

            vertex float4 triangle(uint i [[vertex_id]]) {
                return float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0, 1);
            }

            fragment float4 prism(float4 pixel [[position]], constant float4 &input [[buffer(0)]]) {
                float2 p = 2.0 * pixel.xy / input.xy - 1.0;
                float r = length(p);
                if (r >= 1.0 || r < 0.62) return float4(0.0);
                float2 light = normalize(float2(-0.7, -0.8) + input.zw * 0.55);
                float angle = dot(p / r, light);
                float side = dot(p / r, float2(-light.y, light.x));
                float key = pow(abs(angle), 8.0) * (angle > 0.0 ? 1.0 : 0.78);
                float rim = (1.0 - r) * 83.0;
                float bevel = exp(-0.20 * rim);
                float edge = exp(-1.6 * abs(rim - 0.85));
                // Offset the three reflected highlights across the curved bevel.
                float3 offsets = float3(-1.0, 0.0, 1.0) * (angle > 0.0 ? 1.0 : -1.0);
                float3 band = (rim - 3.8 - offsets * 1.65 - 5.5 * side) / 2.0;
                float3 caustic = exp(-band * band) * key;
                float3 specular = (0.12 + key * 0.88) * (edge + 0.24 * bevel);
                float3 rgb = saturate(specular + 0.50 * caustic);
                return float4(rgb, max(rgb.r, max(rgb.g, rgb.b)));
            }
            """
    }
}
