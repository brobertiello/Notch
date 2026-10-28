import AVFoundation
import AppKit
import Observation
import SwiftUI
import os

/// Camera for the Mirror page (SPEC §2.2): the capture session is created lazily, started only
/// while the page is on screen, and stopped the moment it leaves (panel closed, tab switched,
/// module disabled) — so the camera light never lingers.
@MainActor
@Observable
final class CameraController {
    /// `failed`: the camera was found but stopped with an error (shown with a retry hint).
    enum State: Equatable, Sendable { case off, starting, running, denied, unavailable, failed }

    private(set) var state: State = .off
    var mirrored: Bool {
        didSet { UserDefaults.standard.set(mirrored, forKey: Self.mirroredKey) }
    }

    /// Created on first use; nil until then (and after the module is disabled).
    @ObservationIgnored private(set) var box: SessionBox?
    @ObservationIgnored private var wantsRunning = false
    private static let mirroredKey = "mirrorFlipped"

    /// AVCaptureSession isn't Sendable; it's only touched on `queue` (and read by the preview layer).
    /// The preview layer is created with the session, so it's connected before the session starts:
    /// attaching it to an already-running session fails on macOS 26 (runtime error -11800, black preview).
    final class SessionBox: @unchecked Sendable {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "com.brobertiello.notch.camera")
        let previewLayer: AVCaptureVideoPreviewLayer

        init() {
            previewLayer = AVCaptureVideoPreviewLayer(session: session)
            previewLayer.videoGravity = .resizeAspectFill
        }
    }

    @ObservationIgnored private var sleepObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var errorObserver: NSObjectProtocol?

    init() {
        mirrored = UserDefaults.standard.object(forKey: Self.mirroredKey) as? Bool ?? true
        // An open panel only closes on a click/Esc: never film an empty room after the display
        // sleeps, the screen locks or the Mac sleeps.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            sleepObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            })
        }
    }

    func start() {
        wantsRunning = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            state = .starting
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { [weak self] in
                        guard let self else { return }
                        if granted, wantsRunning { run() } else if !granted { state = .denied }
                    }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        wantsRunning = false
        guard let box else { return state = state == .denied ? .denied : .off }
        state = .off
        box.queue.async { if box.session.isRunning { box.session.stopRunning() } }
    }

    func toggle() {
        if state == .running || state == .starting { stop() } else { start() }
    }

    /// Module disabled: stop and release the session entirely.
    func tearDown() {
        stop()
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        errorObserver = nil
        if let box {
            box.queue.async {
                box.session.inputs.forEach(box.session.removeInput)
            }
        }
        box = nil
    }

    private func run() {
        let box = box ?? makeBox()
        self.box = box
        state = .starting
        box.queue.async {
            let ready = Self.configure(box.session)
            if ready { box.session.startRunning() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    if !ready {
                        state = .unavailable
                    } else if !wantsRunning {
                        // Stopped while starting.
                        box.queue.async { box.session.stopRunning() }
                        if state != .failed { state = .off }
                    } else {
                        state = .running
                    }
                }
            }
        }
    }

    private func makeBox() -> SessionBox {
        let box = SessionBox()
        errorObserver = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: box.session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            Logger.app.error("Camera stopped: \(error?.localizedDescription ?? "unknown error", privacy: .public) (\(error?.code ?? 0))")
            MainActor.assumeIsolated {
                guard let self, self.wantsRunning else { return }
                self.stop()
                self.state = .failed
            }
        }
        return box
    }

    /// Adds the default camera once. Runs on the session queue.
    nonisolated private static func configure(_ session: AVCaptureSession) -> Bool {
        guard session.inputs.isEmpty else { return true }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            Logger.app.error("No usable camera")
            return false
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        session.addInput(input)
        session.commitConfiguration()
        return true
    }
}

/// Live preview: hosts the session's preview layer, sized to the view. Mirrored like a mirror by default.
struct CameraPreview: NSViewRepresentable {
    let camera: CameraController

    final class PreviewView: NSView {
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: PreviewView, context: Context) {
        guard let preview = camera.box?.previewLayer else {
            view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            return
        }
        if preview.superlayer !== view.layer {
            preview.removeFromSuperlayer()
            preview.frame = view.bounds
            view.layer?.addSublayer(preview)
            view.needsLayout = true
        }
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = camera.mirrored
        }
    }

    static func dismantleNSView(_ view: PreviewView, coordinator: ()) {
        // Keep the layer connected to the session; just take it out of this view.
        view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
    }
}
