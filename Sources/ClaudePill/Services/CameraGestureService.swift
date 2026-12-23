@preconcurrency import AVFoundation
import ClaudePillCore
import Foundation
import Vision

/// Watches the built-in camera for hand gestures. Frames are analysed in memory with Vision
/// and dropped at once; nothing is stored or sent anywhere.
@MainActor
final class CameraGestureService {
    enum StartError: Error {
        case cameraDenied
        case noCamera
        case cannotConfigure
    }

    var onGesture: ((Gesture) -> Void)?
    private(set) var isRunning = false

    private let processor = HandFrameProcessor()
    private var session: AVCaptureSession?
    private let sessionQueue = DispatchQueue(label: "se.softlabs.claudepill.camera-session")

    /// Asks for camera access the first time, then starts the camera.
    func start() async throws {
        guard !isRunning else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw StartError.cameraDenied }
        default:
            throw StartError.cameraDenied
        }

        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
        guard let device else { throw StartError.noCamera }

        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            throw StartError.cannotConfigure
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(processor, queue: processor.queue)
        guard session.canAddOutput(output) else { throw StartError.cannotConfigure }
        session.addOutput(output)
        session.commitConfiguration()

        processor.onGesture = { [weak self] gesture in
            Task { @MainActor [weak self] in self?.onGesture?(gesture) }
        }
        processor.reset()
        self.session = session
        isRunning = true
        sessionQueue.async { session.startRunning() }
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        isRunning = false
        sessionQueue.async { session.stopRunning() }
    }
}

/// Runs on its own serial queue: every property is touched only there.
private final class HandFrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "se.softlabs.claudepill.hand-frames")
    var onGesture: (@Sendable (Gesture) -> Void)?

    private var recognizer = GestureRecognizer()
    private var lastFrame: Date = .distantPast
    /// About 15 analysed frames a second is plenty for a swipe and keeps the CPU low.
    private let frameInterval: TimeInterval = 1.0 / 15

    func reset() {
        queue.async { self.recognizer = GestureRecognizer() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastFrame) >= frameInterval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        lastFrame = now

        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        try? handler.perform([request])
        let hand = request.results?.first.flatMap(Self.joints(from:))
        if let gesture = recognizer.feed(hand, at: now) {
            onGesture?(gesture)
        }
    }

    /// Converts Vision's joints, mirrored so that x grows towards the user's right.
    private static func joints(from observation: VNHumanHandPoseObservation) -> HandJoints? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        func point(_ name: VNHumanHandPoseObservation.JointName) -> HandPoint? {
            guard let p = points[name], p.confidence > 0.3 else { return nil }
            return HandPoint(x: 1 - Double(p.location.x), y: Double(p.location.y))
        }
        func finger(_ base: VNHumanHandPoseObservation.JointName,
                    _ middle: VNHumanHandPoseObservation.JointName,
                    _ tip: VNHumanHandPoseObservation.JointName) -> HandJoints.Finger? {
            guard let b = point(base), let m = point(middle), let t = point(tip) else { return nil }
            return HandJoints.Finger(base: b, middle: m, tip: t)
        }
        guard let wrist = point(.wrist),
              let thumb = finger(.thumbMP, .thumbIP, .thumbTip),
              let index = finger(.indexMCP, .indexPIP, .indexTip),
              let middle = finger(.middleMCP, .middlePIP, .middleTip),
              let ring = finger(.ringMCP, .ringPIP, .ringTip),
              let little = finger(.littleMCP, .littlePIP, .littleTip)
        else { return nil }
        return HandJoints(wrist: wrist, thumb: thumb, index: index, middle: middle, ring: ring, little: little)
    }
}
