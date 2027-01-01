import AVFoundation
import SwiftUI
import UIKit

/// Camera QR code scanner for `liseuse-sync://pair?v=1&payload=...` using strictly native `AVFoundation`,
/// with graceful permission-denied and no-camera fallbacks plus manual URI paste.
struct SyncQRScannerView: View {
    let onScannedURI: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?

    @State private var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var hasCameraHardware: Bool = AVCaptureDevice.default(for: .video) != nil
    @State private var manualURIInput: String = ""
    @State private var validationErrorMessage: String? = nil

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidGlassCanvasBackground(palette: palette)

                if authorizationStatus == .authorized && hasCameraHardware {
                    cameraScannerBody
                } else {
                    fallbackBody
                }
            }
            .navigationTitle("Scanner un QR code")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        dismiss()
                    }
                    .foregroundStyle(palette.textSecondary)
                }
            }
            .task {
                if authorizationStatus == .notDetermined {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    authorizationStatus = granted ? .authorized : .denied
                }
            }
        }
        .tint(palette.accentFill)
        .preferredColorScheme(palette.mode.colorScheme)
    }

    private var cameraScannerBody: some View {
        ZStack {
            QRCameraPreviewRepresentable(
                onDetectCode: { scanned in
                    handleScannedCode(scanned)
                },
                onCameraUnavailable: {
                    hasCameraHardware = false
                }
            )
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 16) {
                Spacer()

                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.9), lineWidth: 2.5)
                    .frame(width: 240, height: 240)
                    .shadow(color: Color.black.opacity(0.45), radius: 8)
                    .accessibilityHidden(true)

                Spacer()

                VStack(spacing: 8) {
                    Text("Pointez l'appareil photo vers le QR code affiché sur votre autre appareil Liseuse.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .multilineTextAlignment(.center)

                    if let validationErrorMessage {
                        Text(validationErrorMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.destructive)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .liquidGlassSurface(.elevated, cornerRadius: LiquidGlassRadii.card, palette: palette)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
    }

    private var fallbackBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: hasCameraHardware ? "camera.fill" : "qrcode")
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)

                    Text(hasCameraHardware ? "Accès à l'appareil photo refusé" : "Appareil photo indisponible")
                        .font(.system(.title3, design: .serif).weight(.medium))
                        .foregroundStyle(palette.textPrimary)

                    Text(
                        hasCameraHardware
                            ? "Autorisez l'accès à l'appareil photo dans les réglages iOS pour scanner le QR code d'appairage, ou collez directement le lien d'appairage ci-dessous."
                            : "Aucun appareil photo n'est disponible sur cet appareil. Vous pouvez coller directement le lien d'appairage ci-dessous."
                    )
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                    if hasCameraHardware {
                        Button {
                            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(settingsURL)
                            }
                        } label: {
                            Text("Ouvrir les réglages iOS")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accentButtonText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(palette.accentButtonBg)
                                )
                                .liquidGlassAccentCapsuleRim(palette: palette)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Coller un lien d'appairage")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)

                    TextField("liseuse-sync://pair?v=1&payload=...", text: $manualURIInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                                .fill(palette.glassSubtleBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 0.75)
                        )

                    if let validationErrorMessage {
                        Text(validationErrorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.destructive)
                    }

                    Button {
                        handleScannedCode(manualURIInput)
                    } label: {
                        Text("Utiliser ce lien")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accentButtonText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.accentButtonBg)
                            )
                            .liquidGlassAccentCapsuleRim(palette: palette)
                    }
                    .buttonStyle(.plain)
                    .disabled(manualURIInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(18)
                .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func handleScannedCode(_ raw: String) {
        do {
            _ = try SyncCrypto.decodePairingURI(raw)
            validationErrorMessage = nil
            onScannedURI(raw)
            dismiss()
        } catch {
            validationErrorMessage = (error as? LocalizedError)?.errorDescription
                ?? "QR code d'appairage Liseuse non reconnu."
        }
    }
}

private struct QRCameraPreviewRepresentable: UIViewControllerRepresentable {
    let onDetectCode: (String) -> Void
    let onCameraUnavailable: () -> Void

    func makeUIViewController(context: Context) -> QRCameraScannerViewController {
        let controller = QRCameraScannerViewController()
        controller.onDetectCode = onDetectCode
        controller.onCameraUnavailable = onCameraUnavailable
        return controller
    }

    func updateUIViewController(_ uiViewController: QRCameraScannerViewController, context: Context) {
        uiViewController.onDetectCode = onDetectCode
        uiViewController.onCameraUnavailable = onCameraUnavailable
    }
}

private final class QRCameraSessionController: @unchecked Sendable {
    private struct WeakDelegateBox: @unchecked Sendable {
        weak var delegate: AVCaptureMetadataOutputObjectsDelegate?
    }

    let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.galactl.liseuse.sync.qr-camera")
    private var didConfigureSession = false

    func configureAndStart(
        delegate: AVCaptureMetadataOutputObjectsDelegate,
        onUnavailable: @escaping @Sendable () -> Void
    ) {
        let delegateBox = WeakDelegateBox(delegate: delegate)
        sessionQueue.async { [weak self] in
            guard let self, !self.didConfigureSession else {
                return
            }
            guard let videoDevice = AVCaptureDevice.default(for: .video),
                  let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
                  self.captureSession.canAddInput(videoInput) else {
                onUnavailable()
                return
            }

            self.captureSession.beginConfiguration()
            self.captureSession.addInput(videoInput)

            let metadataOutput = AVCaptureMetadataOutput()
            guard self.captureSession.canAddOutput(metadataOutput) else {
                self.captureSession.commitConfiguration()
                onUnavailable()
                return
            }

            self.captureSession.addOutput(metadataOutput)
            if let delegate = delegateBox.delegate {
                metadataOutput.setMetadataObjectsDelegate(delegate, queue: DispatchQueue.main)
            }
            if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                metadataOutput.metadataObjectTypes = [.qr]
            }

            self.captureSession.commitConfiguration()
            self.didConfigureSession = true
            self.captureSession.startRunning()
        }
    }

    func startIfConfigured() {
        sessionQueue.async { [weak self] in
            guard let self, self.didConfigureSession, !self.captureSession.isRunning else {
                return
            }
            self.captureSession.startRunning()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self, self.captureSession.isRunning else {
                return
            }
            self.captureSession.stopRunning()
        }
    }
}

private final class QRCameraScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onDetectCode: ((String) -> Void)?
    var onCameraUnavailable: (() -> Void)?

    private let sessionController = QRCameraSessionController()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var lastReportedValue: String? = nil
    private var lastReportedAt: Date = .distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: sessionController.captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        sessionController.configureAndStart(delegate: self) { [weak self] in
            Task { @MainActor in
                self?.onCameraUnavailable?()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionController.startIfConfigured()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionController.stop()
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }

        MainActor.assumeIsolated {
            let now = Date()
            if value == lastReportedValue && now.timeIntervalSince(lastReportedAt) < 1.5 {
                return
            }
            lastReportedValue = value
            lastReportedAt = now
            onDetectCode?(value)
        }
    }
}
