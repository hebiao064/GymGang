import Observation
import SwiftData
import SwiftUI

/// 本机上的备份文件夹：Documents/Backups
enum BackupStore {
    struct Item: Identifiable, Equatable {
        var url: URL
        var date: Date
        var bytes: Int
        var id: URL { url }
    }
    static var folder: URL { .documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory) }

    static func save(_ data: Data, name: String) throws -> URL { try write(data, name: name, to: folder) }

    /// 从新到旧
    static func list() -> [Item] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return Item(url: url, date: values?.creationDate ?? .distantPast, bytes: values?.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
    }

    static func delete(_ item: Item) throws { try FileManager.default.removeItem(at: item.url) }

    /// 供分享用的临时文件，每次导出前清掉上一次的
    static func export(_ data: Data, name: String) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Export", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        return try write(data, name: name, to: folder)
    }

    private static func write(_ data: Data, name: String, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        // 文件里有健康数据，锁屏后不可读
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return url
    }

    static func stamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}

/// 后台恢复或导入数据时让其他标签页重建：它们可能还停在某个即将被删除的动作或训练上，之后也需要重新读取
@MainActor @Observable
final class RestoreReset {
    static let shared = RestoreReset()
    fileprivate(set) var generation = 0
}

extension View {
    /// 加在标签页的 NavigationStack 上
    func rebuildsAfterRestore() -> some View { modifier(RebuildModifier()) }
}

private struct RebuildModifier: ViewModifier {
    func body(content: Content) -> some View { content.id(RestoreReset.shared.generation) }
}

/// 导入导出的完整流程。耗时部分都在后台，各用独立的数据库上下文。
@MainActor
enum BackupActions {
    enum ActionError: LocalizedError {
        case safetyCopyFailed
        var errorDescription: String? { tr("没能为当前数据留一份备份，已停止替换，现有数据没有变化。请检查手机的剩余空间。") }
    }

    static func exportBackup(includesImages: Bool, in context: ModelContext) async throws -> URL {
        let container = try saved(context), preferences = BackupPreferences.export()
        return try await Task.detached(priority: .userInitiated) {
            let file = try Database.read(container) { try BackupService.makeFile(from: $0, includesImages: includesImages, preferences: preferences) }
            return try BackupStore.export(file.encoded(), name: tr("训练备份-\(BackupStore.stamp()).json"))
        }.value
    }

    static func exportCSV(unit: WeightUnit, in context: ModelContext) async throws -> URL {
        let container = try saved(context)
        return try await Task.detached(priority: .userInitiated) {
            let data = WorkoutCSV.encode(try Database.read(container) { try WorkoutCSVStore.workouts(in: $0) }, unit: unit)
            return try BackupStore.export(data, name: tr("训练记录-\(BackupStore.stamp()).csv"))
        }.value
    }

    static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            // 「文件」App 里选的文件需要先取得访问权限；自己目录里的不需要
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: url)
        }.value
    }

    static func restore(_ file: BackupFile, mode: BackupService.Mode, in context: ModelContext, account: AccountStore? = nil) async throws -> BackupService.Result {
        let container = try saved(context), account = account ?? .shared
        // 登录着替换会影响其他设备，界面上说明过；没登录时只改这台手机
        let isLocal = account.profile == nil
        // 替换可能要几十秒，中途锁屏会被系统暂停
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        if mode == .replace {
            guard context.activeWorkout == nil else { throw BackupService.RestoreError.workoutInProgress }
            let preferences = BackupPreferences.export()
            try await Task.detached(priority: .userInitiated) {
                let current = try Database.read(container) { try BackupService.makeFile(from: $0, includesImages: true, preferences: preferences) }
                // 写完再读回来核对一遍，确认能用才动数据库
                guard let url = try? BackupStore.save(current.encoded(), name: tr("自动备份-\(BackupStore.stamp()).json")),
                      let copy = try? BackupFile.decode(Data(contentsOf: url)), copy.summary == current.summary else { throw ActionError.safetyCopyFailed }
            }.value
            // 先让其他标签页退回首页，不再引用要删的数据
            RestoreReset.shared.generation += 1
            try? await Task.sleep(for: .milliseconds(100))
        }
        let write = { @MainActor in
            let result = try await Task.detached(priority: .userInitiated) {
                try Database.write(container) { try BackupService.restore(file, mode: mode, in: $0) }
            }.value
            BackupPreferences.restore(file.preferences, overwrite: mode == .replace)
            finish(context)
            return result
        }
        guard isLocal else { return try await write() }
        return mode == .replace ? try await account.replaceLocally(in: container, write) : try await account.mergeLocally(in: container, write)
    }

    static func previewCSV(_ data: Data, assuming unit: WeightUnit, in context: ModelContext) async throws -> WorkoutCSVStore.Preview {
        let container = try saved(context)
        return try await Task.detached(priority: .userInitiated) {
            let rows = try WorkoutCSV.parse(data, assuming: unit)
            return try Database.read(container) { try WorkoutCSVStore.preview(rows, in: $0) }
        }.value
    }

    /// 返回新建的动作数
    static func importCSV(_ preview: WorkoutCSVStore.Preview, in context: ModelContext) async throws -> Int {
        let container = try saved(context)
        let created = try await Task.detached(priority: .userInitiated) {
            try Database.write(container) { try WorkoutCSVStore.insert(preview.new, matches: preview.matches, in: $0) }
        }.value
        finish(context)
        return created
    }

    /// 后台写完数据库后让界面重新读取
    private static func finish(_ context: ModelContext) {
        refetch(context)
        RestoreReset.shared.generation += 1
        AppEvents.refresh(in: context)
    }

    /// 界面上下文里已经读过的对象不会自动更新，重新查询一次才会换成新值；否则动作还连着已删除的旧训练
    static func refetch(_ context: ModelContext) {
        _ = try? context.fetch(FetchDescriptor<Exercise>())
        _ = try? context.fetch(FetchDescriptor<FoodItem>())
        _ = try? context.fetch(FetchDescriptor<Client>())
    }

    /// 后台上下文只能看到已保存的数据
    private static func saved(_ context: ModelContext) throws -> ModelContainer {
        if context.hasChanges { try context.save() }
        return context.container
    }
}
