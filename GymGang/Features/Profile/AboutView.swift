import SwiftUI

struct AboutView: View {
    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
    static var appName: String { info("CFBundleDisplayName") }

    var body: some View {
        PageForm {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "dumbbell.fill").font(.system(size: 34)).foregroundStyle(Color.onBrand)
                        .frame(width: 76, height: 76).background { KeyCap(fill: .brand, edge: .brandEdge, radius: 20) }
                        .accessibilityHidden(true)
                    Text(Self.appName).font(.title2.bold())
                    Text(tr("版本 \(Self.info("CFBundleShortVersionString"))（\(Self.info("CFBundleVersion"))）")).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section(tr("隐私")) {
                if AccountConfig.isAvailable {
                    text(tr("不登录也能使用全部训练功能，记录只保存在这台设备上。没有广告和统计代码。"))
                    text(tr("登录后，训练、动作、模板、计划、饮食、身体数据和设置会上传到我们的服务器，只用来备份和在你的设备之间同步。进度照片、经期和学员资料默认不上传，由你自己决定。从「健康」读取的数据不会上传。"))
                    text(tr("登录后，练完点「结束并分享」会发到朋友圈，默认是广场，所有人都能看到，知道链接的人在网页上也能看到你的名字、文字和训练成绩。点「结束」只保存，不会发。什么都没点就离开，或者在手表、锁屏上结束的，默认 10 分钟后自动发。发出去的有训练名称、组数、时长、总重量、每个动作（你自己建的会带上名称）和做完的每一组的重量、次数、时长或距离，以及你在总结页写的文字和选的照片；自动发的只有训练，不带文字和照片。谁能看到这条动态，谁就能看到每一组，网页上只有摘要。没做的组、训练里写的心得、体重、心率和位置不会发，总重量不算体重，自重动作只写另外加的重量，照片里的拍摄位置会先去掉。可以在「我的 → 朋友圈」里改成只给朋友看或不自动发，也可以随时删除。"))
                    text(tr("登录后，你的训练模板默认给朋友看，只有朋友能看到，广场和网页上没有。他们看得到模板名称、动作（你自己建的动作会带上名称、肌群和器材）、组数、次数、重量、时长、距离和休息，看不到备注、文件夹和图片。可以在编辑模板时关掉某一个，或在「我的 → 朋友圈」里全部关掉。关掉以后朋友马上看不到，已经存成自己的那一份会留在他们那里。"))
                    text(tr("在「我的 → 账号与备份 → 账号与同步」里可以随时注销账号，云端数据会立即删除。"))
                } else {
                    text(tr("不需要注册账号，没有广告和统计代码，记录不会上传，都保存在这台设备上。"))
                }
                text(tr("只有在你打开「Apple 健康」同步后，才会和「健康」App 之间读写训练、饮食和身体数据。经期记录和进度照片不会写入「健康」。"))
                text(tr("相机只在你拍照、拍训练视频或扫码时使用。保存海报时只申请写入相册，不读取你的其他照片。"))
                text(tr("你说的话由苹果的语音识别转成文字：手机支持时在本机完成，不支持时会发给苹果处理。我们收不到录音，App 也不保存录音。"))
                text(tr("如果你在语音设置里改由 Claude 或 GPT 听懂，转好的文字、正在练的训练、长期计划和动作名会从手机直接发给 Anthropic 或 OpenAI，不经过我们的服务器。你填的 key 只存在这台手机的钥匙串里。默认不开启。"))
                text(tr("备份、海报和表格只有在你主动分享时才会离开这台设备。"))
            }
            Section(tr("免责声明")) {
                text(tr("本 App 提供的训练计划、热量、力量水平和经期推算都是按通用公式得出的参考，不是医疗建议，不能用于诊断或治疗。"))
                text(tr("如果你有伤病、慢性病、正在怀孕，或训练时感到胸闷、头晕、剧烈疼痛，请停止训练并咨询医生。大重量训练请使用保护架或请人保护。"))
            }
        }
        .navigationTitle(tr("关于"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func text(_ s: String) -> some View { Text(s).font(.subheadline) }
}
