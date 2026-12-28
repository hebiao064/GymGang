import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 备份、恢复和 CSV 导入导出
struct BackupView: View {
    private enum Import {
        case backup, csv
        var types: [UTType] { self == .backup ? [.json] : [.commaSeparatedText, .tabSeparatedText, .plainText] }
    }
    private enum Opened: Identifiable {
        case share(URL), restore(BackupFile, name: String), csv(Data)
        var id: String {
            switch self {
            case .share(let url): url.path
            case .restore(let file, _): "restore\(file.createdAt)"
            case .csv: "csv"
            }
        }
    }

    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage("backupIncludesImages") private var includesImages = true
    @State private var busy: String?
    @State private var importing = Import.backup
    @State private var isPicking = false
    @State private var opened: Opened?
    @State private var failure: String?
    @State private var saved: [BackupStore.Item] = []
    @State private var deleting: BackupStore.Item?

    var body: some View {
        PageForm {
            Section {
                Toggle(tr("包含照片"), isOn: $includesImages)
                Button(tr("导出备份"), systemImage: "square.and.arrow.up") {
                    run(tr("正在生成备份")) { .share(try await BackupActions.exportBackup(includesImages: includesImages, in: context)) }
                }
            } header: {
                Text(tr("备份"))
            } footer: {
                Text(tr("备份包含训练、动作、模板、计划、饮食、身体数据、经期、学员和设置。照片指进度照片和动作、食物的配图。视频文件和正在进行的训练不包含在内。\n备份文件没有加密，请存放在只有你能打开的地方。"))
            }

            Section {
                Button(tr("从备份恢复"), systemImage: "arrow.counterclockwise") { pick(.backup) }
            } footer: {
                Text(tr("先显示备份内容，再由你选择合并还是替换。"))
            }

            Section {
                Button(tr("导出训练记录 CSV"), systemImage: "tablecells") {
                    run(tr("正在导出")) { .share(try await BackupActions.exportCSV(unit: unit, in: context)) }
                }
                Button(tr("从 CSV 导入训练"), systemImage: "tray.and.arrow.down") { pick(.csv) }
            } header: {
                Text(tr("表格"))
            } footer: {
                Text(tr("CSV 可以用 Excel、Numbers 打开，只包含训练记录，重量单位为\(unit.label)。导入支持本 App、Strong 和 Hevy 导出的文件。"))
            }

            if !saved.isEmpty {
                Section {
                    ForEach(saved) { row($0) }
                } header: {
                    Text(tr("本机上的自动备份"))
                } footer: {
                    Text(tr("每次替换数据前自动保存。卸载 App 会一起删除，重要的请分享出去另存。"))
                }
            }
        }
        .navigationTitle(tr("数据备份"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy != nil)
        .overlay { if let busy { BusyPanel(text: busy) } }
        .onAppear { saved = BackupStore.list() }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: importing.types) { result in
            switch result {
            case .success(let url): open(url, as: importing)
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .sheet(item: $opened, onDismiss: { saved = BackupStore.list() }) { item in
            switch item {
            case .share(let url): ShareSheet(items: [url]).presentationDetents([.medium, .large]).ignoresSafeArea()
            case .restore(let file, let name): RestoreView(file: file, name: name)
            case .csv(let data): CSVImportView(data: data)
            }
        }
        .alert(tr("没有完成"), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) {
            Button(tr("好"), role: .cancel) {}
        } message: { Text(failure ?? "") }
        .confirmationDialog(tr("删除这份自动备份？"), isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { item in
            Button(tr("删除"), role: .destructive) { delete(item) }
        } message: { _ in Text(tr("删除后无法恢复。")) }
    }

    private func row(_ item: BackupStore.Item) -> some View {
        Menu {
            Button(tr("从这份恢复"), systemImage: "arrow.counterclockwise") { open(item.url, as: .backup) }
            Button(tr("分享"), systemImage: "square.and.arrow.up") { opened = .share(item.url) }
            Button(tr("删除"), systemImage: "trash", role: .destructive) { deleting = item }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(BackupText.time(item.date)).foregroundStyle(Color.primary)
                    Text(Int64(item.bytes).formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer()
                Image(systemName: "ellipsis.circle").accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(tr("\(BackupText.time(item.date))的自动备份"))
        .swipeActions { Button(tr("删除"), systemImage: "trash") { deleting = item }.tint(.red) }
    }

    private func pick(_ kind: Import) {
        importing = kind
        isPicking = true
    }

    private func open(_ url: URL, as kind: Import) {
        run(tr("正在读取")) {
            let data = try await BackupActions.read(url)
            // 等文件选择器收起再弹出预览
            try await Task.sleep(for: .milliseconds(400))
            guard kind == .backup else { return .csv(data) }
            let file = try await Task.detached(priority: .userInitiated) { try BackupFile.decode(data) }.value
            return .restore(file, name: url.lastPathComponent)
        }
    }

    private func run(_ title: String, _ work: @escaping () async throws -> Opened) {
        busy = title
        Task {
            do { opened = try await work() } catch { failure = error.localizedDescription }
            busy = nil
        }
    }

    private func delete(_ item: BackupStore.Item) {
        do { try BackupStore.delete(item) } catch { failure = tr("没能删除这份备份。") }
        saved = BackupStore.list()
    }
}

enum BackupText {
    /// 固定公历，手机设成佛历、和历时年份也不变
    private static var style: Date.FormatStyle { Date.FormatStyle(locale: .app, calendar: .training) }
    static func day(_ date: Date) -> String { date.formatted(style.year().month().day()) }
    static func time(_ date: Date) -> String { "\(day(date)) \(HistoryText.time(date))" }
    static func span(_ first: Date, _ last: Date) -> String {
        let a = day(first), b = day(last)
        return a == b ? a : "\(a) – \(b)"
    }
}

struct BusyPanel: View {
    let text: String
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text).font(.subheadline)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// 耗时操作的结果页，恢复和导入共用
struct JobResultView: View {
    let title: String
    let lines: [String]
    var isFailed = false

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: isFailed ? "exclamationmark.triangle" : "checkmark.circle")
        } description: {
            Text(lines.joined(separator: "\n"))
        }
    }
}
