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

struct SplashScreen<Content: View>: View {
    private let onAnimationFinish: () -> Content
    @State private var constructionOpacity = 1.0
    @State private var flashOpacity = 0.0
    @State private var irisProgress = 0.0
    @State private var logoOpacity = 0.0
    @State private var darkStage = false
    @State private var completed = false

    init(onAnimationFinish: @escaping () -> Content) {
        self.onAnimationFinish = onAnimationFinish
    }

    var body: some View {
        if completed {
            onAnimationFinish()
        } else {
            intro.task { await runAnimation() }
        }
    }

    private var intro: some View {
        ZStack {
            Color(red: 0.125, green: 0.129, blue: 0.122).ignoresSafeArea()
            if !darkStage {
                Image("ConstructionBackground")
                    .resizable()
                    .scaledToFill()
                    .opacity(constructionOpacity)
                    .ignoresSafeArea()
                    .transition(.opacity)
                Color(red: 0.95, green: 0.945, blue: 0.925).opacity(0.18).ignoresSafeArea()
            } else {
                ZStack {
                    Circle().fill(Color(red: 0.08, green: 0.09, blue: 0.085))
                        .frame(width: 310, height: 310)
                    Image("RekitFotoLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 260, height: 220)
                        .opacity(logoOpacity)
                        .mask(ApertureMask(progress: irisProgress))
                    IrisBlades(progress: irisProgress)
                        .frame(width: 310, height: 310)
                }
                .compositingGroup()
            }
            Color.white.opacity(flashOpacity).ignoresSafeArea()
        }
    }

    private func runAnimation() async {
        try? await Task.sleep(nanoseconds: 800_000_000)
        withAnimation(.easeIn(duration: 0.1)) { flashOpacity = 1 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        withAnimation(.easeOut(duration: 0.2)) { flashOpacity = 0 }
        try? await Task.sleep(nanoseconds: 200_000_000)
        withAnimation(.linear(duration: 0.01)) {
            constructionOpacity = 0
            darkStage = true
        }
        withAnimation(.easeInOut(duration: 1.1)) {
            irisProgress = 1
            logoOpacity = 1
        }
        try? await Task.sleep(nanoseconds: 1_700_000_000)
        withAnimation(.easeOut(duration: 0.25)) { logoOpacity = 0 }
        withAnimation(.easeInOut(duration: 0.6)) { irisProgress = 0 }
        try? await Task.sleep(nanoseconds: 650_000_000)
        if !Task.isCancelled { completed = true }
    }
}

private struct ApertureMask: Shape {
    var progress: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * (0.06 + 0.40 * progress)
        var path = Path()
        for index in 0..<8 {
            let angle = Double(index) * .pi / 4 - .pi / 2 + progress * .pi / 8
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius,
                                y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct IrisBlades: View {
    var progress: Double
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) * 0.47
            let inner = outer * (0.06 + 0.78 * progress)
            for index in 0..<8 {
                let outerAngle = Double(index) * .pi / 4 - .pi / 2
                let innerAngle = outerAngle + progress * .pi / 8
                let points = [
                    CGPoint(x: center.x + CGFloat(cos(innerAngle)) * inner, y: center.y + CGFloat(sin(innerAngle)) * inner),
                    CGPoint(x: center.x + CGFloat(cos(outerAngle)) * outer, y: center.y + CGFloat(sin(outerAngle)) * outer),
                    CGPoint(x: center.x + CGFloat(cos(outerAngle + .pi / 4)) * outer, y: center.y + CGFloat(sin(outerAngle + .pi / 4)) * outer),
                    CGPoint(x: center.x + CGFloat(cos(innerAngle + .pi / 4)) * inner, y: center.y + CGFloat(sin(innerAngle + .pi / 4)) * inner)
                ]
                var path = Path(); path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }; path.closeSubpath()
                context.fill(path, with: .color(index.isMultiple(of: 2) ? Color(white: 0.22) : Color(white: 0.17)))
                context.stroke(path, with: .color(Color(red: 0.90, green: 0.88, blue: 0.84)), lineWidth: 1.5)
            }
        }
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
