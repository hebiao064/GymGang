import PhotosUI
import SwiftUI

/// 选照片或拍一张，缩小后交回来
struct PhotoAdder<Label: View>: View {
    @Binding var photos: [MomentPhoto]
    /// 一出现就打开相册
    var opensLibrary = false
    @ViewBuilder let label: Label
    @State private var picked: [PhotosPickerItem] = []
    @State private var picking = false
    @State private var shooting = false
    @State private var isBusy = false
    @State private var hasOpened = false
    private var room: Int { max(0, 9 - photos.count) }

    var body: some View {
        Menu {
            Button(tr("从相册选"), systemImage: "photo.on.rectangle") { picking = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button(tr("拍照"), systemImage: "camera") { shooting = true } }
        } label: {
            if isBusy { ProgressView().frame(width: 48, height: 48) } else { label }
        }
        .disabled(room == 0 || isBusy)
        .accessibilityLabel(tr("加照片"))
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: max(1, room), selectionBehavior: .ordered, matching: .images)
        .fullScreenCover(isPresented: $shooting) { CameraShot { data in Task { await add([data]) } }.ignoresSafeArea() }
        .task {
            guard opensLibrary, !hasOpened else { return }
            hasOpened = true
            // 等页面升起来再打开相册
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { picking = true }
        }
        .onChange(of: picked) {
            let items = picked
            guard !items.isEmpty else { return }
            picked = []
            Task {
                isBusy = true
                for item in items { if let data = try? await item.loadTransferable(type: Data.self) { await add([data]) } }
                isBusy = false
            }
        }
    }

    private func add(_ list: [Data]) async {
        for data in list where photos.count < 9 {
            if let photo = await MomentOutbox.prepare(data), !photos.contains(photo) { photos.append(photo) }
        }
    }
}

private struct CameraShot: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onShot: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraShot
        init(_ parent: CameraShot) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95) { parent.onShot(data) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// 还没发出去的照片：小图，右上角可去掉
struct DraftPhoto: View {
    let photo: MomentPhoto
    var postID = ""
    var size: CGFloat = 76
    let onRemove: () -> Void

    var body: some View {
        MomentImageView(source: MomentOutbox.photoFile(photo.thumb).map { .local($0) } ?? .photo(post: postID, sha: photo.thumb))
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.caption2.bold()).foregroundStyle(.white).frame(width: 22, height: 22).background(.black.opacity(0.55), in: .circle).padding(5).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("去掉这张照片"))
            }
    }
}
