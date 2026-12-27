import SwiftUI

/// 「在手表上继续」。没有配对手表或手表上没装 App 时不显示。
struct ContinueOnWatchButton: View {
    @State private var opening = false
    @State private var failed = false

    var body: some View {
        if WatchBridge.shared.isWatchReady {
            Button(tr("在手表上继续"), systemImage: "applewatch") {
                opening = true
                Task {
                    failed = !(await WatchBridge.shared.continueOnWatch())
                    opening = false
                }
            }
            .disabled(opening)
            .alert(tr("没能打开手表 App"), isPresented: $failed) {
                Button(tr("好")) {}
            } message: {
                Text(tr("请确认手表在身边并已解锁，也可以直接在手表上打开 GymGang。"))
            }
        }
    }
}
