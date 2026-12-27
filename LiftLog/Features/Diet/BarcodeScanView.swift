import AVFoundation
import SwiftUI
import VisionKit

/// 扫食品条码。没有相机时可以手动输入。
struct BarcodeScanView: View {
    /// 返回 false 表示本地没有这个条码
    let onCode: (String) -> Bool
    var onCreate: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var camera = CameraState.checking
    @State private var manual = ""
    @State private var missing: String?

    init(onCode: @escaping (String) -> Bool, onCreate: ((String) -> Void)? = nil) {
        self.onCode = onCode
        self.onCreate = onCreate
    }

    enum CameraState { case checking, ready, denied, unsupported }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                cameraArea.frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 12) {
                    if let missing { notFound(missing) }
                    manualInput
                }
                .padding()
                .background(Color(.systemGroupedBackground))
            }
            .navigationTitle(tr("扫条码"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } } }
        }
        .task { await prepare() }
        // 从系统设置改完权限回来
        .onChange(of: phase) { if phase == .active, camera == .denied { Task { await prepare() } } }
    }

    @ViewBuilder private var cameraArea: some View {
        switch camera {
        case .checking: ProgressView()
        case .ready:
            ScannerRepresentable(isPaused: missing != nil) { handle($0) }
                .overlay(alignment: .top) {
                    Text(tr("把条码放进画面"))
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: .capsule)
                        .padding(.top, 16)
                }
                .accessibilityLabel(tr("相机画面，正在识别条码"))
        case .denied:
            ContentUnavailableView {
                Label(tr("没有相机权限"), systemImage: "camera")
            } description: {
                Text(tr("在系统设置里允许使用相机后就能扫码，也可以在下面手动输入条码"))
            } actions: {
                Button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            }
        case .unsupported:
            ContentUnavailableView(tr("这台设备不能扫码"), systemImage: "barcode.viewfinder", description: Text(tr("没有可用的相机，请在下面手动输入条码")))
        }
    }

    private var manualInput: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                TextField(tr("手动输入条码数字"), text: $manual)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 10))
                Button { handle(manual) } label: { Text(tr("查找")).frame(minHeight: 32) }
                    .buttonStyle(.borderedProminent)
                    .disabled(Barcode.clean(manual).count < Barcode.minLength)
            }
            if Barcode.isChecksumValid(Barcode.clean(manual)) == false {
                Text(tr("校验位对不上，请核对数字")).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func notFound(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("还没有收录这个条码")).font(.headline)
            Text(code).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Text(tr("照着包装新建一次，下次扫码就能直接找到。")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button { missing = nil } label: { Text(tr("重新扫")).frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered)
                if let onCreate {
                    Button { onCreate(code) } label: { Text(tr("新建食物")).frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .card()
    }

    private func handle(_ raw: String) {
        let code = Barcode.clean(raw)
        guard code.count >= Barcode.minLength else { return }
        if !onCode(code) { missing = code }
    }

    private func prepare() async {
        guard DataScannerViewController.isSupported else { camera = .unsupported; return }
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        // 授权了仍不可用，多半是屏幕使用时间限制了相机
        camera = granted ? (DataScannerViewController.isAvailable ? .ready : .unsupported) : .denied
    }
}

private struct ScannerRepresentable: UIViewControllerRepresentable {
    let isPaused: Bool
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])], qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        context.coordinator.isPaused = isPaused
        if isPaused { scanner.stopScanning() } else if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void = { _ in }
        var isPaused = false

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !isPaused else { return }
            for case .barcode(let code) in addedItems {
                guard let text = code.payloadStringValue, Barcode.clean(text).count >= Barcode.minLength else { continue }
                // 界面更新前可能连续回调，先停住
                isPaused = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onCode(text)
                return
            }
        }
    }
}
