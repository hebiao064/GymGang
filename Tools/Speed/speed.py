#!/usr/bin/env python3
"""量「打开 App」和「记录训练」有多快：Release 编译，资料像练了三年（520 场训练、30 个模板），真的一下一下点。

  python3 Tools/Speed/speed.py                     只量现在的代码
  python3 Tools/Speed/speed.py --against main      和 main 轮流量，慢了会标出来（以后改了什么，用这个看有没有改坏）
  其他：--rounds 5   每样几遍        --only launch,log,rest,start,switch,finish   只量几样
        --simulator 名字或编号       不写就用名叫「GymGang Speed」的，没有就新建一台 iPhone 17 Pro Max

数字是这台电脑上模拟器的，不同电脑之间不能比，手机上通常快一倍以上。所以这里没有「超过多少毫秒算不合格」，只和另一份代码比。
量的时候电脑别忙别的。指令数不受电脑忙不忙影响，毫秒数看着奇怪时以它为准。
"""
import argparse, glob, json, os, pathlib, re, shutil, socket, statistics as st, subprocess, sys, time

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORK = pathlib.Path(os.environ.get("SPEED_WORK", "/tmp/gymgang-speed"))
APP, PORT = "com.hebiao.gymgang", 7790
LANGUAGE = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]

def sh(*a, check=True, env=None, cwd=None):
    r = subprocess.run([str(x) for x in a], capture_output=True, text=True, env=env, cwd=cwd)
    if check and r.returncode: sys.exit(f"{' '.join(map(str, a))[:200]}\n{(r.stderr or r.stdout)[-2000:]}")
    return r.stdout.strip()
def simctl(*a, **k): return sh("xcrun", "simctl", *a, **k)

# ---------- 准备 ----------

def simulator(name):
    devices = [d for group in json.loads(simctl("list", "devices", "available", "-j"))["devices"].values() for d in group]
    found = next((d for d in devices if name in (d["udid"], d["name"])), None)
    udid = found["udid"] if found else simctl("create", name, "iPhone 17 Pro Max")
    simctl("bootstatus", udid, "-b")
    return udid

def build(name, source):
    """编 Release 的模拟器包。编过、代码又没变，就用上次的"""
    print(f"编译 {name}…", flush=True)
    sh("python3", "Config/generate_project.py", cwd=source)
    log = sh("xcodebuild", "build", "-project", "GymGang.xcodeproj", "-scheme", "GymGang", "-configuration", "Release", "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", WORK / f"build-{name}",
             "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "COMPILER_INDEX_STORE_ENABLE=NO", "CODE_SIGN_IDENTITY=-", cwd=source)
    return WORK / f"build-{name}/Build/Products/Release-iphonesimulator/GymGang.app"

def checkout(ref):
    folder = WORK / "against"
    if folder.exists(): sh("git", "worktree", "remove", "--force", folder, cwd=ROOT)
    sh("git", "worktree", "add", "--detach", folder, ref, cwd=ROOT)
    return folder

def make_data(udid):
    """GymGangTests/SpeedData.swift 造的资料，按现在的数据库格式。隔天要重造，不然「今天」就不对了"""
    folder = WORK / "data"; mark = folder / "made"
    if mark.exists() and mark.read_text() == time.strftime("%F"): return folder
    print("造三年的资料…", flush=True)
    shutil.rmtree(folder, ignore_errors=True); folder.mkdir(parents=True)
    sh("python3", "Config/generate_project.py", cwd=ROOT)
    sh("xcodebuild", "test", "-project", "GymGang.xcodeproj", "-scheme", "GymGang", "-destination", f"id={udid}", "-derivedDataPath", WORK / "build-tests", "-only-testing:GymGangTests/SpeedData", "COMPILER_INDEX_STORE_ENABLE=NO",
       env=dict(os.environ, TEST_RUNNER_SPEED_DATA=str(folder)), cwd=ROOT)
    if not (folder / "default.store").exists(): sys.exit("没造出资料")
    mark.write_text(time.strftime("%F")); return folder

def make_probe():
    out = WORK / "probe.dylib"
    sh("xcrun", "--sdk", "iphonesimulator", "clang", "-arch", "arm64", "-mios-simulator-version-min=18.0", "-dynamiclib", "-fobjc-arc", "-fmodules", "-framework", "UIKit", "-framework", "QuartzCore", "-o", out, ROOT / "Tools/Speed/probe.m")
    return out

# ---------- 跑起来的 App ----------

class Running:
    """每次都从同一份资料重新开始"""
    def __init__(self, kit, app):
        udid = kit["udid"]; simctl("terminate", udid, APP, check=False); simctl("install", udid, app)
        box = simctl("get_app_container", udid, APP, "data"); support = f"{box}/Library/Application Support"; os.makedirs(support, exist_ok=True)
        for f in glob.glob(f"{support}/*"): shutil.rmtree(f) if os.path.isdir(f) else os.remove(f)
        for f in glob.glob(f"{kit['data']}/default.store*"): shutil.copy2(f, support)
        simctl("spawn", udid, "defaults", "delete", f"{box}/Library/Preferences/{APP}", check=False)
        env = dict(os.environ, SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=str(kit["probe"]), SIMCTL_CHILD_PROBE_PORT=str(PORT)); self.pipe = None
        for _ in range(4):   # 刚装好的包偶尔没真的启动，几秒没动静就再拉一次
            simctl("launch", udid, APP, *LANGUAGE, env=env)
            for _ in range(200):
                try: self.pipe = socket.create_connection(("127.0.0.1", PORT), 60).makefile("rw"); break
                except OSError: time.sleep(0.02)
            if self.pipe: break
            simctl("terminate", udid, APP, check=False); time.sleep(1)
        else: sys.exit("App 没启动起来")
        self.info = dict(p.split("=") for p in self("info").split(" ")[:4])
    def __call__(self, command):
        self.pipe.write(command + "\n"); self.pipe.flush(); return self.pipe.readline().rstrip("\n")
    def log(self): return sorted(json.loads(self("log")), key=lambda r: r[0])
    def find(self, text):
        """'#编号'、'=整个名字'、'^开头'，后面加 @n 取第 n 个"""
        text, _, n = text.partition("@"); kind, what = text[0], text[1:]; field = "id" if kind == "#" else "label"
        for _ in range(8):
            hits = [e["frame"] for e in json.loads(self("dump")) if (e[field].startswith(what) if kind == "^" else e[field] == what) and e["frame"][2] > 1]
            if len(hits) > int(n or 0): x, y, w, h = hits[int(n or 0)]; return round(x + w / 2, 1), round(y + h / 2, 1)
            time.sleep(0.5)
        sys.exit(f"界面上找不到「{what}」：改了名字的话，这个脚本里也要改")

def launch(kit, app):
    """从系统拉起进程，到首页画出来、到能点；主线程一共跑了多少指令"""
    a = Running(kit, app); time.sleep(3.2); log, born = a.log(), float(a.info["born"])
    shown = next((r[0] for r in log if r[1] == "commit" and r[2] > 150), None) or sys.exit("首页没画出来"); free = shown
    for start, length in ((r[0], r[2]) for r in log if r[1] == "busy" and r[0] + r[2] > shown):
        if start - free > 0.1: break
        free = max(free, start + length)
    cost = max(r[2] for r in log if r[1] == "cpu" and r[0] <= shown + 0.001) * 1000
    return {"冷启动：首页画出来": ((shown - born) * 1000, cost, None), "冷启动：能点": ((free - born) * 1000, None, None)}

GO = [("_", "^开始腿日", "once")]
SCENES = {
    "log": GO + [("加重量", "#plus@0"), ("减重量", "#minus@0"), ("加次数", "#plus@1"), ("打开重量键盘", "^重量，单位"), ("点「确认」", "#hideKeyboard"), ("加一组", "=加一组"), ("减一组", "=减一组")],
    "rest": GO + [("完成一组，到休息页", "=完成这一组"), ("跳过休息，到下一组", "=跳过休息")],
    "start": [("开始训练", "^开始腿日", "once"), ("最小化", "=最小化"), ("回到训练", "^继续：")],
    "switch": GO + [("换动作", "#entryChip@1"), ("换回来", "#entryChip@0")],
    "finish": GO + [("_", "=完成这一组", "once"), ("_", "=跳过休息", "once"), ("点结束，到总结页", "=完成训练"), ("接着练", "=接着练")],
}
PLACES = {}

def play(kit, app, scene, rounds):
    """手指抬起，到画面开始变（毫秒），这一下主线程跑了多少指令，后面主线程最久卡住多少毫秒。第一遍先开着读屏找到每个按钮在哪，量的时候不开"""
    steps = SCENES[scene]
    if scene not in PLACES:
        a = Running(kit, app); time.sleep(2); a("ax 1"); time.sleep(0.5); places = []
        for _, text, *_ in steps: x, y = a.find(text); places.append((x, y)); a(f"tap {x} {y} 70"); a("settle 420 3500")
        a("ax 0"); PLACES[scene] = places   # 不关的话，以后每次打开都多算读屏的开销
    a = Running(kit, app); time.sleep(2.2); out = {}
    for n in range(rounds):
        for (name, _, *once), (x, y) in zip(steps, PLACES[scene]):
            if n and once: continue
            a("reset"); a(f"tap {x} {y} 70"); a("settle 300 3000")
            if name == "_": continue
            log = a.log(); up = [r for r in log if r[1] == "up"][-1]; before = [r[2] for r in log if r[1] == "cpu0"][-1]
            first = next((r[0] for r in log if r[1] == "commit" and r[0] >= up[2]), None)
            stuck = max([r[2] for r in log if r[1] == "busy" and r[0] + r[2] > up[0]] or [0])
            if first: out.setdefault(name, []).append(((first - up[0]) * 1000, (next(r[2] for r in log if r[1] == "cpu" and r[0] >= first) - before) * 1000, stuck * 1000))
    return out

# ---------- 出表 ----------

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--against"); p.add_argument("--rounds", type=int, default=5); p.add_argument("--simulator", default="GymGang Speed"); p.add_argument("--only", default="launch," + ",".join(SCENES))
    args = p.parse_args(); WORK.mkdir(exist_ok=True)
    udid = simulator(args.simulator); kit = {"udid": udid, "data": make_data(udid), "probe": make_probe()}
    apps = {"现在": build("now", ROOT)}
    if args.against:
        folder = checkout(args.against); apps[args.against] = build("against", folder)
        sh("git", "worktree", "remove", "--force", folder, cwd=ROOT)
    results = {name: {} for name in apps}
    for what in args.only.split(","):
        turns = range(args.rounds) if what == "launch" else range(2)
        for turn in turns:   # 轮流量，电脑忽快忽慢时两边一样吃亏
            for name in (list(apps) if turn % 2 == 0 else list(apps)[::-1]):
                for item, v in (launch(kit, apps[name]) if what == "launch" else play(kit, apps[name], what, max(2, args.rounds // 2 + 1))).items():
                    results[name].setdefault(item, []).extend([v] if what == "launch" else v)
        print(f"量完 {what}", flush=True)
    simctl("terminate", udid, APP, check=False)
    now, old = results["现在"], results.get(args.against)
    print(f"\n毫秒：中位 / 最慢；括号里是主线程的百万条指令；「卡」是主线程最久一次没空理人的毫秒数{'；右边是 ' + args.against if old else ''}")
    slower = []
    def text(rows):
        ms, cost, stuck = ([x[k] for x in rows if x[k] is not None] for k in range(3))
        return f"{st.median(ms):.0f} / {max(ms):.0f}" + (f"（{st.median(cost):.0f}）" if cost else "") + (f" 卡 {max(stuck):.0f}" if stuck else ""), st.median(ms), st.median(cost) if cost else None
    for item, v in now.items():
        shown, ms, cost = text(v); line = f"{item}\t{shown}"
        if old and item in old:
            shown2, ms2, cost2 = text(old[item]); line += f"\t{shown2}"
            # 两样都明显变多才算：毫秒会跟着电脑忙闲跳，指令数不会
            if ms > ms2 * 1.25 + 5 and (cost is None or cost > cost2 * 1.15): slower.append(item); line += "\t← 慢了"
        print(line)
    if old: print("\n" + ("比 " + args.against + " 慢的：" + "、".join(slower) if slower else "没有变慢的"))

if __name__ == "__main__": main()
