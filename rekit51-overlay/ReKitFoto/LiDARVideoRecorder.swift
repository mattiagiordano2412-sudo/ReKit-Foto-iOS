import ARKit
import AVFoundation
import UIKit

final class LiDARVideoRecorder {
    let url: URL
    private let rotation: CGAffineTransform
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var firstTimestamp: TimeInterval?
    private var lastTimestamp = -Double.infinity
    private var frameCount = 0
    private var failed = false

    init(folder: URL, orientation: UIInterfaceOrientation) {
        url = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        switch orientation {
        case .landscapeRight: rotation = .identity
        case .landscapeLeft: rotation = CGAffineTransform(rotationAngle: .pi)
        case .portraitUpsideDown: rotation = CGAffineTransform(rotationAngle: -.pi / 2)
        default: rotation = CGAffineTransform(rotationAngle: .pi / 2)
        }
    }

    func append(_ frame: ARFrame) {
        guard !failed, frame.timestamp > lastTimestamp else { return }
        let pixels = frame.capturedImage
        if writer == nil {
            do { try begin(pixels, timestamp: frame.timestamp) }
            catch { failed = true; return }
        }
        guard let writer, let input, let adaptor, let firstTimestamp else { return }
        if writer.status != .writing { failed = true; return }
        guard input.isReadyForMoreMediaData else { return }
        let time = CMTime(seconds: frame.timestamp - firstTimestamp, preferredTimescale: 60000)
        if adaptor.append(pixels, withPresentationTime: time) {
            lastTimestamp = frame.timestamp
            frameCount += 1
        } else {
            failed = true
        }
    }

    private func begin(_ pixels: CVPixelBuffer, timestamp: TimeInterval) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: CVPixelBufferGetWidth(pixels),
            AVVideoHeightKey: CVPixelBufferGetHeight(pixels),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = rotation
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw SurveyError(message: "Codifica video non disponibile.") }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        self.writer = writer
        guard writer.startWriting() else { throw SurveyError(message: "Registrazione del video non riuscita.") }
        writer.startSession(atSourceTime: .zero)
        self.input = input
        self.adaptor = adaptor
        firstTimestamp = timestamp
    }

    func finish() async -> URL? {
        guard let writer, let input, !failed, frameCount > 1, writer.status == .writing else {
            cancel()
            return nil
        }
        input.markAsFinished()
        let output = url
        return await withCheckedContinuation { continuation in
            writer.finishWriting {
                if writer.status == .completed {
                    continuation.resume(returning: output)
                } else {
                    try? FileManager.default.removeItem(at: output)
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func cancel() {
        if writer?.status == .writing { writer?.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }
}
