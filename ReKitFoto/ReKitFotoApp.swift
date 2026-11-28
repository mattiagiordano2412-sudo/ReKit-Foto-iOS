import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main struct ReKitFotoApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            SplashScreen { Home() }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = scenePhase == .active }
                .onChange(of: scenePhase) { phase in
                    UIApplication.shared.isIdleTimerDisabled = phase == .active
                }
        }
    }
}

private struct SplashScreen<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var completed = false
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    var body: some View {
        if completed || reduceMotion {
            content()
        } else {
            TimelineView(.animation) { time in
                AndroidSplashFrame(progress: min(1, max(0, time.date.timeIntervalSince(start) / 3.4)))
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .task {
                do {
                    try await Task.sleep(nanoseconds: 3_400_000_000)
                    completed = true
                } catch { return }
            }
        }
    }
}

private struct AndroidSplashFrame: View {
    let progress: Double
    private let colors: [UInt32] = [0x313436, 0x363A3B, 0x333638, 0x292C2E, 0x252729, 0x272A2C, 0x2D3032, 0x303234]
    private let construction = UIImage(named: "AndroidConstruction")
    private let logo = UIImage(named: "rekit_home_logo")

    var body: some View {
        Canvas { context, size in draw(context, size: size) }
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let short = min(size.width, size.height)
        guard short > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let background = Path(bounds)
        context.fill(background, with: .color(rgb(0x121212)))
        let photoRect = construction.map {
            imageBounds($0, center: center, scale: max(size.width / $0.size.width, size.height / $0.size.height),
                        anchorX: 0.5, anchorY: 0.5)
        }
        if progress < 0.30 {
            if let photoRect, let construction { context.draw(Image(uiImage: construction), in: photoRect) }
            let expansion = interval(0.22, 0.30)
            if expansion <= 0 { return }
            let flash = CGPoint(x: max(size.width * 0.025, (photoRect?.minX ?? 0) + (photoRect?.width ?? size.width) * 0.252),
                                y: (photoRect?.minY ?? 0) + (photoRect?.height ?? size.height) * 0.594)
            let radius = max(1, hypot(size.width, size.height) * 1.4 * ease(expansion))
            context.fill(background, with: .radialGradient(
                Gradient(colors: [.white, rgb(0xFFFDE7).opacity(238 / 255.0), .white.opacity(0)]),
                center: flash, startRadius: 0, endRadius: radius))
            let length = short * (0.045 + 0.19 * expansion)
            var rays = Path()
            rays.move(to: CGPoint(x: flash.x - length, y: flash.y)); rays.addLine(to: CGPoint(x: flash.x + length, y: flash.y))
            rays.move(to: CGPoint(x: flash.x, y: flash.y - length)); rays.addLine(to: CGPoint(x: flash.x, y: flash.y + length))
            context.stroke(rays, with: .color(.white.opacity(200 / 255.0 * sin(.pi * expansion))), lineWidth: 1.25)
            context.fill(background, with: .color(.white.opacity(ease(max(0, (expansion - 0.60) / 0.40)))))
            return
        }
        let opening = progress < 0.66 ? ease(interval(0.38, 0.66)) : 1 - ease(interval(0.82, 1))
        drawIris(context, bounds: bounds, center: center, short: short, opening: opening)
        if progress < 0.38 {
            let dissolve = interval(0.30, 0.38)
            if let photoRect, let construction {
                var overlay = context
                overlay.opacity = 82 / 255.0 * (1 - dissolve)
                overlay.draw(Image(uiImage: construction), in: photoRect)
            }
            context.fill(background, with: .color(.white.opacity(1 - ease(dissolve))))
        } else {
            context.fill(background, with: .color(rgb(0x121212).opacity(ease(interval(0.965, 1)))))
        }
    }

    private func drawIris(_ context: GraphicsContext, bounds: CGRect, center: CGPoint, short: Double, opening: Double) {
        let edge = rgb(0x2C2C2C)
        let rings: [(Double, UInt32)] = [(0.495, 0x0D0F10), (0.488, 0x424749), (0.483, 0x1C1F20), (0.469, 0x2C2C2C)]
        for (fraction, color) in rings {
            let r = short * fraction
            context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                         with: .color(rgb(color)))
        }
        let radius = short * 0.465
        let step = Double.pi / 4
        func project(_ point: CGPoint, _ angle: Double, _ distance: Double) -> CGPoint {
            CGPoint(x: point.x + cos(angle) * distance, y: point.y + sin(angle) * distance)
        }
        let blades = (0..<8).map { index -> (tip: CGPoint, handle: CGPoint, rim: CGPoint, rimAngle: Double) in
            let base = Double(index) * step - Double.pi / 2 - step / 2
            let tip = base - (1 - opening) * step * 0.64
            let rim = base + 1.02 + 0.24 * opening
            let point = project(center, tip, radius * 0.94 * opening)
            let handle = project(point, tip + .pi / 2 - step / 2, radius * (0.54 - 0.37 * opening))
            return (point, handle, project(center, rim, radius), rim)
        }
        for index in blades.indices {
            let blade = blades[index], next = blades[(index + 1) % blades.count]
            var path = Path()
            path.move(to: blade.tip)
            path.addQuadCurve(to: blade.rim, control: blade.handle)
            path.addRelativeArc(center: center, radius: radius, startAngle: .radians(blade.rimAngle), delta: .radians(step))
            path.addQuadCurve(to: next.tip, control: next.handle)
            path.closeSubpath()
            context.fill(path, with: .color(rgb(colors[index])))
            context.stroke(path, with: .color(edge), lineWidth: 2)
        }
        guard opening > 0, let first = blades.first else { return }
        var aperture = Path()
        aperture.move(to: first.tip)
        for blade in blades.dropFirst() { aperture.addLine(to: blade.tip) }
        aperture.closeSubpath()
        var clipped = context
        clipped.clip(to: aperture)
        clipped.fill(Path(bounds), with: .color(rgb(0xF3F2EE)))
        if let logo {
            let rect = imageBounds(logo, center: center, scale: short * 0.70 / (logo.size.width * 0.734),
                                   anchorX: 0.512, anchorY: 0.444)
            clipped.draw(Image(uiImage: logo), in: rect)
        }
        context.stroke(aperture, with: .color(edge))
    }

    private func imageBounds(_ image: UIImage, center: CGPoint, scale: Double, anchorX: Double, anchorY: Double) -> CGRect {
        let width = image.size.width * scale, height = image.size.height * scale
        return CGRect(x: center.x - width * anchorX, y: center.y - height * anchorY, width: width, height: height)
    }

    private func interval(_ from: Double, _ to: Double) -> Double { max(0, min(1, (progress - from) / (to - from))) }
    private func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    private func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Camera: UIViewControllerRepresentable {
    let finished: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finished) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let finished: (UIImage?) -> Void
        init(_ finished: @escaping (UIImage?) -> Void) { self.finished = finished }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finished(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finished(info[.originalImage] as? UIImage)
        }
    }
}
