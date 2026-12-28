@preconcurrency import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The cameras. The front one is for you: following your face, gestures, "what am I holding?". The back
/// one looks the other way, toward a screen behind Orbit; it's on only for the moment of a photo.
/// Pictures are looked at here on the iPhone and thrown away; only a photo you asked for goes further.
nonisolated final class Camera: NSObject, @unchecked Sendable {   // everything below runs on `queue`
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "orbit.camera", qos: .userInitiated)
    private let video = AVCaptureVideoDataOutput()
    private let still = AVCapturePhotoOutput()
    private var position = AVCaptureDevice.Position.front
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var wanted = false
    private var backUsedAt = 0.0
    private var photos: [Int64: PhotoCatcher] = [:]
    /// Each frame, upright, on the camera's queue.
    private let onFrame: @Sendable (CVPixelBuffer) -> Void

    init(onFrame: @escaping @Sendable (CVPixelBuffer) -> Void) {
        self.onFrame = onFrame
        super.init()
        NotificationCenter.default.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            self?.resume()
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.asyncAfter(deadline: .now() + 1) { self.resume() }
        }
    }

    static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    static var exists: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil }

    func start() {
        guard Self.allowed else { return }
        queue.async { [self] in
            wanted = true
            if input == nil || position != .front { use(.front) }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            if session.isRunning { session.stopRunning() }
        }
    }

    private func resume() {
        queue.async { [self] in if wanted && !session.isRunning { session.startRunning() } }
    }

    @discardableResult private func use(_ side: AVCaptureDevice.Position) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: side),
              let new = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.automaticallyConfiguresApplicationAudioSession = false   // AudioHub looks after sound
        if let input { session.removeInput(input) }
        session.sessionPreset = .photo          // sharp stills; the frames for face tracking are small copies
        guard session.canAddInput(new) else { if let input { session.addInput(input) }; return false }
        session.addInput(new)
        input = new
        position = side
        if video.sampleBufferDelegate == nil {
            video.alwaysDiscardsLateVideoFrames = true
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            video.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(video) { session.addOutput(video) }
            if session.canAddOutput(still) { session.addOutput(still) }
        }
        video.automaticallyConfiguresOutputBufferDimensions = false
        video.deliversPreviewSizedOutputBuffers = true
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        if (try? device.lockForConfiguration()) != nil {   // 20 pictures a second are plenty, and stay cool
            let slowest = CMTime(value: 1, timescale: 20)
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 20 && $0.maxFrameRate >= 20 }) {
                device.activeVideoMinFrameDuration = slowest
                device.activeVideoMaxFrameDuration = slowest
            }
            device.unlockForConfiguration()
        }
        return true
    }

    /// Keeps pictures the right way up, whichever way the iPhone stands.
    private func turnUpright(_ output: AVCaptureOutput) {
        guard let rotation, let connection = output.connection(with: .video) else { return }
        let angle = rotation.videoRotationAngleForHorizonLevelCapture
        if connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    /// One JPEG, longest side `maxSide`; nil if the camera can't (off, not allowed, in use by a call).
    func photo(back: Bool, maxSide: Int) async -> Data? {
        guard Self.allowed else { return nil }
        return await withCheckedContinuation { reply in
            queue.async { [self] in
                let side: AVCaptureDevice.Position = back ? .back : .front
                var settle = 0.0
                if position != side || input == nil {
                    guard use(side) else { reply.resume(returning: nil); return }
                    settle = 0.6    // exposure and focus
                }
                if !session.isRunning { session.startRunning(); settle = 0.8 }
                guard session.isRunning else { reply.resume(returning: nil); return }
                queue.asyncAfter(deadline: .now() + settle) { [self] in
                    guard still.connection(with: .video)?.isActive == true else { reply.resume(returning: nil); return }
                    turnUpright(still)
                    let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                    settings.photoQualityPrioritization = .balanced
                    let id = settings.uniqueID
                    let catcher = PhotoCatcher { [self] data in
                        queue.async {
                            guard self.photos.removeValue(forKey: id) != nil else { return }   // already gave up
                            reply.resume(returning: data.flatMap { Self.shrink($0, to: maxSide) })
                            self.photoDone(back)
                        }
                    }
                    photos[id] = catcher
                    still.capturePhoto(with: settings, delegate: catcher)
                    queue.asyncAfter(deadline: .now() + 5) { catcher.finish(nil) }
                }
            }
        }
    }

    /// Back to the front camera once no more screen photos follow (a search takes several).
    private func photoDone(_ back: Bool) {
        if !wanted && !back { session.stopRunning(); return }
        guard back else { return }
        let at = uptime()
        backUsedAt = at
        queue.asyncAfter(deadline: .now() + 3) { [self] in
            guard backUsedAt == at, position == .back else { return }
            use(.front)
            if !wanted { session.stopRunning() }
        }
    }

    static func shrink(_ data: Data, to maxSide: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        // A new file with only the pixels: no location, no camera details
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }
}

extension Camera: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        turnUpright(output)
        guard position == .front, let picture = CMSampleBufferGetImageBuffer(sample) else { return }
        onFrame(picture)
    }
}

private nonisolated final class PhotoCatcher: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let done: @Sendable (Data?) -> Void
    init(_ done: @escaping @Sendable (Data?) -> Void) { self.done = done }
    func finish(_ data: Data?) { done(data) }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        done(error == nil ? photo.fileDataRepresentation() : nil)
    }
}
