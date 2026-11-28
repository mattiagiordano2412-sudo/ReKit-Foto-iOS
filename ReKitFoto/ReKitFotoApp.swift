import SwiftUI
import UIKit
import AVFoundation
import Combine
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVPlayer?
    @State private var completed = false
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    var body: some View {
        ZStack {
            if completed || reduceMotion {
                content()
            } else {
                Color.black.ignoresSafeArea()
                if let player {
                    IntroVideoView(player: player)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification).receive(on: RunLoop.main),
                   perform: playbackEnded)
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification).receive(on: RunLoop.main),
                   perform: playbackEnded)
        .onChange(of: scenePhase) { phase in
            if phase == .background, player != nil { finish() }
        }
        .onChange(of: reduceMotion) { enabled in
            if enabled { finish() }
        }
        .onDisappear { player?.pause() }
        .task {
            guard !completed, !reduceMotion, player == nil else { return }
            guard let url = Bundle.main.url(forResource: "ReKit-Foto-verticale-anelli-circolari", withExtension: "mp4") else {
                finish()
                return
            }
            let intro = AVPlayer(url: url)
            intro.actionAtItemEnd = .pause
            player = intro
            intro.play()

            // Release the opening screen if playback stalls or the movie cannot be decoded.
            do { try await Task.sleep(nanoseconds: 10_000_000_000) }
            catch { return }
            if player === intro { finish() }
        }
    }

    private func playbackEnded(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem, item === player?.currentItem else { return }
        finish()
    }

    private func finish() {
        player?.pause()
        player = nil
        completed = true
    }
}

private struct IntroVideoView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> VideoSurface {
        let view = VideoSurface()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: VideoSurface, context: Context) {
        view.playerLayer.player = player
    }

    final class VideoSurface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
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
