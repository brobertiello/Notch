import SwiftUI

/// Camera preview (SPEC §2.2 Mirror). The camera runs only while this page is on screen: leaving
/// the page — switching tabs or closing the notch — stops it.
@MainActor
final class MirrorModule: NotchModule {
    let id = ModuleID.mirror
    let title = "Mirror"
    let icon = "camera"
    let summary = "Camera preview"
    let tabSide = TabSide.right

    let camera = CameraController()

    func start() {}

    func stop() { camera.tearDown() }

    func pageView() -> AnyView {
        AnyView(MirrorPage(camera: camera).onDisappear { [camera] in camera.stop() })
    }
}
