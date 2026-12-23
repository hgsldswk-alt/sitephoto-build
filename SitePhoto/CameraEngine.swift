import AVFoundation
import SwiftUI

final class CameraEngine: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "sitephoto.capture")
    private var completion: ((Result<Data, Error>) -> Void)?
    private var configured = false
    private var camera: AVCaptureDevice?
    private var captureRotation: AVCaptureDevice.RotationCoordinator?
    @Published private(set) var previewDevice: AVCaptureDevice?
    @Published private(set) var ready = false
    @Published private(set) var unavailable = false

    func start() async {
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        guard !Task.isCancelled else { return }
        guard granted else { await MainActor.run { self.unavailable = true }; return }
        queue.async { [weak self] in
            guard let self else { return }
            guard self.configured || self.configure() else {
                DispatchQueue.main.async { self.unavailable = true; self.ready = false }
                return
            }
            self.runSession()
        }
    }

    private func configure() -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            return false
        }
        session.addOutput(output)
        if let dimensions = device.activeFormat.supportedMaxPhotoDimensions.last {
            output.maxPhotoDimensions = dimensions
        }
        camera = device
        captureRotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        configured = true
        return true
    }

    private func runSession() {
        if !session.isRunning { session.startRunning() }
        let running = session.isRunning
        let camera = self.camera
        DispatchQueue.main.async {
            self.previewDevice = camera
            self.ready = running
            self.unavailable = !running
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.ready = false }
        }
    }

    func take(complete: @escaping (Result<Data, Error>) -> Void) {
        let requestedAt = Date()
        queue.async { [weak self] in
            guard let self, self.session.isRunning, self.completion == nil,
                  Date.now.timeIntervalSince(requestedAt) < 3 else {
                DispatchQueue.main.async { complete(.failure(SiteError.camera)) }
                return
            }
            self.completion = complete
            if let connection = self.output.connection(with: .video),
               let angle = self.captureRotation?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            if self.output.maxPhotoDimensions.width > 0 { settings.maxPhotoDimensions = self.output.maxPhotoDimensions }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let result: Result<Data, Error>
        if let error { result = .failure(error) }
        else if let data = photo.fileDataRepresentation() { result = .success(data) }
        else { result = .failure(SiteError.photo) }
        finish(result)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<Data, Error>) {
        queue.async { [weak self] in
            guard let self, let complete = self.completion else { return }
            self.completion = nil
            DispatchQueue.main.async { complete(result) }
        }
    }
}

struct LiveCamera: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var observer: NSKeyValueObservation?
        private var attachedDevice: AVCaptureDevice?

        func updateRotation(device: AVCaptureDevice?) {
            guard let device, attachedDevice !== device else { return }
            attachedDevice = device
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            rotation = coordinator
            observer = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, let connection = self.preview.connection,
                          let angle = self.rotation?.videoRotationAngleForHorizonLevelPreview,
                          connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                }
            }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: Surface, context: Context) { uiView.updateRotation(device: device) }
}
