// Views/Wrapped/WrappedBanner.swift
// Opens Wrapped from the top of My Sessions.

import MetalKit
import SwiftUI

struct WrappedBanner: View {
    /// Red, orange, green. The pop-up has the same one.
    static let border = LinearGradient(colors: [Color(red: 0.85, green: 0.016, blue: 0.016), Color(red: 0.91, green: 0.576, blue: 0.047), Color(red: 0.094, green: 0.659, blue: 0.165)],
                                       startPoint: .leading, endPoint: .trailing)

    let year: YearWrapped
    let isVisible: Bool
    @AppStorage(WrappedStoryScreen.seenKey) private var seen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WrappedNotification.tappedKey) private var notificationTapped = false
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            ZStack {
                WrappedBannerLights(paused: !isVisible || isOpen || reduceMotion)
                RadialGradient(colors: [.black.opacity(0.67), .black.opacity(0.27), .black.opacity(0.13)], center: UnitPoint(x: 0.5, y: 0.62), startRadius: 0, endRadius: 170)
                VStack(spacing: 6) {
                    Image(.wrappedLogo).resizable().scaledToFit().frame(width: 206)
                    Text(seen ? year.hours : "??h ??m").font(.system(size: 15.5, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 173)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Self.border, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(String(YearWrapped.year)) Wrapped, " + (seen ? "\(TimeFormatter.longDuration(year.focusSeconds)) of focus, watch again" : "start your ride"))
        .fullScreenCover(isPresented: $isOpen) { WrappedStoryScreen(year: year) }
        .task { await WrappedNotification.schedule() }
        .onChange(of: notificationTapped && isVisible, initial: true) { _, open in
            guard open else { return }
            notificationTapped = false
            isOpen = true
        }
    }
}

private struct WrappedBannerLights: UIViewRepresentable {
    let paused: Bool

    func makeCoordinator() -> Painter { Painter() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.preferredFramesPerSecond = 30
        view.delegate = context.coordinator
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        // Paused still draws once when it gets its size, so the lights are there without moving.
        view.enableSetNeedsDisplay = paused
        view.isPaused = paused
        if paused { view.setNeedsDisplay() }
    }

    final class Painter: NSObject, MTKViewDelegate {
        let device = MTLCreateSystemDefaultDevice()!
        private let queue: MTLCommandQueue
        private let pipeline: MTLRenderPipelineState
        private let start = CACurrentMediaTime()

        override init() {
            queue = device.makeCommandQueue()!
            let library = try! device.makeLibrary(source: RideShaders.banner, options: nil), d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "full")
            d.fragmentFunction = library.makeFunction(name: "banner")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try! device.makeRenderPipelineState(descriptor: d)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor else { return }
            var t = Float(CACurrentMediaTime() - start) + 2
            let b = queue.makeCommandBuffer()!, e = b.makeRenderCommandEncoder(descriptor: pass)!
            e.setRenderPipelineState(pipeline)
            e.setFragmentBytes(&t, length: 4, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            b.present(drawable)
            b.commit()
        }
    }
}
