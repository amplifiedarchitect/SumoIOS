// Copyright 2026 Amplified Architect

import AVFoundation
import SwiftUI

/// The camera, until it reads a QR code. Its pictures go nowhere.
struct ScanView: View {
  let found: (String) -> Void

  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Camera(found: found)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(Words.scan)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button(Words.cancel) { dismiss() } }
        }
    }
  }
}

private struct Camera: UIViewRepresentable {
  let found: (String) -> Void

  func makeUIView(context: Context) -> CameraView { CameraView(found: found) }
  func updateUIView(_ view: CameraView, context: Context) {}
  static func dismantleUIView(_ view: CameraView, coordinator: ()) { view.stop() }
}

private final class CameraView: UIView, AVCaptureMetadataOutputObjectsDelegate {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "SumoLink camera")
  private var found: ((String) -> Void)?

  init(found: @escaping (String) -> Void) {
    self.found = found
    super.init(frame: .zero)
    backgroundColor = .black
    let output = AVCaptureMetadataOutput()
    guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
      session.canAddInput(input), session.canAddOutput(output)
    else { return }
    session.addInput(input)
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]
    let preview = layer as? AVCaptureVideoPreviewLayer
    preview?.session = session
    preview?.videoGravity = .resizeAspectFill
    queue.async { [session] in session.startRunning() }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  func stop() {
    found = nil
    queue.async { [session] in session.stopRunning() }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput objects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard let code = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first,
      let found
    else { return }
    stop()
    found(code)
  }
}
