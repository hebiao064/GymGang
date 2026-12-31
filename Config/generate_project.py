#!/usr/bin/env python3
"""生成 GymGang.xcodeproj。改 Bundle ID、版本号或新增 target 时改这里再运行：python3 Config/generate_project.py
注意：会覆盖在 Xcode 里手动改过的工程设置（例如签名 Team，请填到 Config/local.json）。
加 --local 生成 GymGang-Local.xcodeproj：用免费的个人团队装到自己的手机和手表上，编号单独一套，不含 Apple 登录。安装用 Config/install_phone.sh。
再加 --no-watch 就不带手表 App：没有手表，或手表暂时签不了时用。"""
import hashlib, json, pathlib, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
# 签名用的团队编号、自己的服务器地址和 Google 客户端 ID 不进代码仓库：写在 Config/local.json，格式见 Config/local.example.json。没有这个文件也能在模拟器上编译
SECRET = ROOT / "Config/local.json"
TEAMS = json.loads(SECRET.read_text()) if SECRET.exists() else {}
BUNDLE, TEAM, VERSION, BUILD, NAME = "com.hebiao.gymgang", TEAMS.get("team", ""), "0.9.23", "41", "GymGang"
LOCAL, NO_WATCH = "--local" in sys.argv, "--no-watch" in sys.argv
if LOCAL:
    BUNDLE, TEAM = "com.hebiao.gymgang.local", TEAMS.get("personalTeam", "")
    if not TEAM:
        sys.exit("请先把 Config/local.example.json 复制成 Config/local.json，填上 personalTeam（Xcode → Settings → Accounts 里的个人团队编号）")
uid = lambda s: hashlib.md5(s.encode()).hexdigest()[:24].upper()

IOS = {"SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "18.0", "TARGETED_DEVICE_FAMILY": "1", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator"}
WATCH = {"SDKROOT": "watchos", "WATCHOS_DEPLOYMENT_TARGET": "11.0", "TARGETED_DEVICE_FAMILY": "4", "SUPPORTED_PLATFORMS": "watchos watchsimulator"}
EXT_PATHS = "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"
health = {"INFOPLIST_KEY_NSHealthShareUsageDescription": "用于读取体重、体脂率、心率、热量和训练，合并到你的记录里。",
          "INFOPLIST_KEY_NSHealthUpdateUsageDescription": "用于把训练、活动热量、体重、体脂率和腰围写入「健康」App。"}
T = {
 "GymGang": dict(type="application", ext="app", dirs=["GymGang", "Shared"], deps=["GymGangWidgets", "GymGangWatch"], cfg={**IOS, **health,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE, "CODE_SIGN_ENTITLEMENTS": "Config/App.entitlements",
    "INFOPLIST_FILE": "Config/App-Info.plist", "GYMGANG_SERVER": TEAMS.get("server", ""), "GYMGANG_GOOGLE_CLIENT_ID": TEAMS.get("googleClientID", ""),
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "INFOPLIST_KEY_CFBundleDisplayName": NAME, "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.healthcare-fitness",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait",
    "INFOPLIST_KEY_NSSupportsLiveActivities": "YES",
    "INFOPLIST_KEY_NSCameraUsageDescription": "用于拍朋友圈照片、进度照片和训练视频，以及扫朋友的二维码。",
    "INFOPLIST_KEY_NSMicrophoneUsageDescription": "用于听你说出重量和次数来记录一组，录制训练视频时也会一并录下声音。",
    "INFOPLIST_KEY_NSSpeechRecognitionUsageDescription": "用于把你说的重量和次数转成文字。优先在手机上识别，手机不支持时由苹果的服务器识别。",
    "INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription": "用于把分享海报和分析视频存到相册。"}),
 "GymGangWidgets": dict(type="app-extension", ext="appex", dirs=["GymGangWidgets", "Shared"], deps=[], cfg={**IOS,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".widgets", "CODE_SIGN_ENTITLEMENTS": "Config/Widgets.entitlements", "SKIP_INSTALL": "YES",
    "INFOPLIST_FILE": "Config/WidgetExtension-Info.plist", "INFOPLIST_KEY_CFBundleDisplayName": NAME, "LD_RUNPATH_SEARCH_PATHS": EXT_PATHS}),
 "GymGangWatch": dict(type="application", ext="app", dirs=["GymGangWatch", "Shared"], deps=["GymGangWatchWidgets"], cfg={**WATCH, **health,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".watchkitapp", "CODE_SIGN_ENTITLEMENTS": "Config/Watch.entitlements", "SKIP_INSTALL": "YES",
    "INFOPLIST_FILE": "Config/Watch-Info.plist", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "INFOPLIST_KEY_CFBundleDisplayName": NAME,
    "INFOPLIST_KEY_WKCompanionAppBundleIdentifier": BUNDLE, "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait"}),
 "GymGangWatchWidgets": dict(type="app-extension", ext="appex", dirs=["GymGangWatchWidgets", "Shared"], deps=[], cfg={**WATCH,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".watchkitapp.widgets", "CODE_SIGN_ENTITLEMENTS": "Config/WatchWidgets.entitlements", "SKIP_INSTALL": "YES",
    "INFOPLIST_FILE": "Config/WidgetExtension-Info.plist", "INFOPLIST_KEY_CFBundleDisplayName": NAME, "LD_RUNPATH_SEARCH_PATHS": EXT_PATHS}),
 "GymGangTests": dict(type="bundle.unit-test", ext="xctest", dirs=["GymGangTests"], deps=["GymGang"], cfg={**IOS,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".tests", "BUNDLE_LOADER": "$(TEST_HOST)", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/GymGang.app/GymGang"}),
 "GymGangUITests": dict(type="bundle.ui-testing", ext="xctest", dirs=["GymGangUITests"], deps=["GymGang"], cfg={**IOS,
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".uitests", "TEST_TARGET_NAME": "GymGang"}),
}
if LOCAL:
    names = ["GymGang", "GymGangWidgets"] + ([] if NO_WATCH else ["GymGangWatch", "GymGangWatchWidgets"])
    T = {n: T[n] for n in names}
    T["GymGang"]["deps"] = [d for d in T["GymGang"]["deps"] if d in T]
    # 手表和手机要的权限一样，共用这两份
    for n in names:
        T[n]["cfg"]["CODE_SIGN_ENTITLEMENTS"] = "Config/Local.entitlements" if T[n]["ext"] == "app" else "Config/LocalWidgets.entitlements"
q = lambda v: '"' + v.replace('"', '\\"') + '"'
out = []
emit = lambda i, body: out.append(f"\t\t{i} = {{ {body} }};")
lst = lambda ids: "(" + ", ".join(ids) + ")"


def configs(name, common, debug, release):
    ids = []
    for kind, extra in (("Debug", debug), ("Release", release)):
        i = uid(name + kind)
        ids.append(i)
        settings = " ".join(f"{k} = {q(v)};" for k, v in {**common, **extra}.items())
        emit(i, "isa = XCBuildConfiguration; name = %s; buildSettings = { %s };" % (kind, settings))
    i = uid(name + "configs")
    emit(i, f"isa = XCConfigurationList; buildConfigurations = {lst(ids)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
    return i


P = uid("project")
dirs = sorted({d for t in T.values() for d in t["dirs"]})
for d in dirs:
    emit(uid("dir" + d), f'isa = PBXFileSystemSynchronizedRootGroup; path = {d}; sourceTree = "<group>";')
emit(uid("config"), 'isa = PBXFileReference; lastKnownFileType = folder; path = Config; sourceTree = "<group>";')
for n, t in T.items():
    kind = {"app": "wrapper.application", "appex": '"wrapper.app-extension"', "xctest": "wrapper.cfbundle"}[t["ext"]]
    emit(uid("prod" + n), f"isa = PBXFileReference; explicitFileType = {kind}; includeInIndex = 0; path = {n}.{t['ext']}; sourceTree = BUILT_PRODUCTS_DIR;")
    phases = []
    for ph in ("Sources", "Frameworks", "Resources"):
        i = uid(n + ph)
        phases.append(i)
        emit(i, f"isa = PBX{ph}BuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
    deps = []
    for d in t["deps"]:
        proxy, dep = uid(n + d + "proxy"), uid(n + d + "dep")
        deps.append(dep)
        emit(proxy, f"isa = PBXContainerItemProxy; containerPortal = {P}; proxyType = 1; remoteGlobalIDString = {uid('target' + d)}; remoteInfo = {d};")
        emit(dep, f"isa = PBXTargetDependency; target = {uid('target' + d)}; targetProxy = {proxy};")
        if t["ext"] == "app":
            bf, cp = uid(n + d + "embed"), uid(n + d + "copy")
            phases.append(cp)
            emit(bf, f"isa = PBXBuildFile; fileRef = {uid('prod' + d)}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }};")
            dest = ('dstPath = ""; dstSubfolderSpec = 13; name = "Embed Extensions";' if T[d]["ext"] == "appex"
                    else 'dstPath = "$(CONTENTS_FOLDER_PATH)/Watch"; dstSubfolderSpec = 16; name = "Embed Watch Content";')
            emit(cp, f"isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; files = ({bf}); runOnlyForDeploymentPostprocessing = 0; {dest}")
    common = {"PRODUCT_NAME": "$(TARGET_NAME)", "GENERATE_INFOPLIST_FILE": "YES", "CODE_SIGN_STYLE": "Automatic", **t["cfg"]}
    if TEAM:
        common["DEVELOPMENT_TEAM"] = TEAM
    cfg = configs(n, common, {}, {})
    emit(uid("target" + n), f'isa = PBXNativeTarget; buildConfigurationList = {cfg}; buildPhases = {lst(phases)}; buildRules = (); dependencies = {lst(deps)}; '
         f'fileSystemSynchronizedGroups = {lst([uid("dir" + d) for d in t["dirs"]])}; name = {n}; productName = {n}; '
         f'productReference = {uid("prod" + n)}; productType = "com.apple.product-type.{t["type"]}";')
emit(uid("products"), f'isa = PBXGroup; children = {lst([uid("prod" + n) for n in T])}; name = Products; sourceTree = "<group>";')
emit(uid("main"), f'isa = PBXGroup; children = {lst([uid("dir" + d) for d in dirs] + [uid("config"), uid("products")])}; sourceTree = "<group>";')
base = {"ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "SWIFT_VERSION": "5.0",
        "MARKETING_VERSION": VERSION, "CURRENT_PROJECT_VERSION": BUILD}
pc = configs("project", base,
             {"DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "ONLY_ACTIVE_ARCH": "YES",
              "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG LOCAL_BUILD" if LOCAL else "DEBUG", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"},
             {"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule", "VALIDATE_PRODUCT": "YES",
              **({"SWIFT_ACTIVE_COMPILATION_CONDITIONS": "LOCAL_BUILD"} if LOCAL else {})})
tests = " ".join(f"{uid('target' + n)} = {{ TestTargetID = {uid('targetGymGang')}; }};" for n in ("GymGangTests", "GymGangUITests") if n in T)
emit(P, f'isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2600; TargetAttributes = {{ {tests} }}; }}; '
     f'buildConfigurationList = {pc}; developmentRegion = "zh-Hans"; hasScannedForEncodings = 0; knownRegions = ("zh-Hans", Base, en); '
     f'mainGroup = {uid("main")}; preferredProjectObjectVersion = 77; productRefGroup = {uid("products")}; projectDirPath = ""; projectRoot = ""; '
     f'targets = {lst([uid("target" + n) for n in T])};')
proj = ROOT / ("GymGang-Local.xcodeproj" if LOCAL else "GymGang.xcodeproj")
(proj / "xcshareddata/xcschemes").mkdir(parents=True, exist_ok=True)
(proj / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1; classes = {}; objectVersion = 77;\n\tobjects = {\n"
                                      + "\n".join(out) + f"\n\t}};\n\trootObject = {P};\n}}\n")


def ref(n):
    return (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target" + n)}" '
            f'BuildableName="{n}.{T[n]["ext"]}" BlueprintName="{n}" ReferencedContainer="container:{proj.name}"/>')


def scheme(n, test_targets):
    t = "".join(f'<TestableReference skipped="NO">{ref(x)}</TestableReference>' for x in test_targets)
    (proj / f"xcshareddata/xcschemes/{n}.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref(n)}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug"><Testables>{t}</Testables></TestAction>
<LaunchAction buildConfiguration="Debug"><BuildableProductRunnable runnableDebuggingMode="0">{ref(n)}</BuildableProductRunnable></LaunchAction>
<ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')


scheme("GymGang", [n for n in ("GymGangTests", "GymGangUITests") if n in T])
if "GymGangWatch" in T:
    scheme("GymGangWatch", [])
