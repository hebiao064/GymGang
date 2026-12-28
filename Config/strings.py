#!/usr/bin/env python3
"""检查英文翻译：python3 Config/strings.py
列出代码里用到但没翻译的文字、参数个数对不上的翻译，以及已经没人用的键。有问题时返回 1。"""
import pathlib, re, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
DIRS = ["GymGang", "Shared", "GymGangWatch", "GymGangWidgets", "GymGangWatchWidgets"]
CJK = re.compile(r"[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]")
# 演示数据和内置清单不用 tr()，清单里的名称由 catalog() 提取；SpokenSetParser 里是要听懂的说法，CloudPrompt 是给模型看的
SKIP = re.compile(r"(DemoData|Demo|DebugScreens|ExerciseCatalog|FoodCatalogData|ProgramLibraryData|ImportedExerciseNames|ExerciseGuideText\+\w+|BodyFigure|L10n|SpokenSetParser|OnDeviceAssistant|CloudPrompt)\.swift$")

WRAPPED = re.compile(r"\btr(Key)?\($")
# 小组件的名称和说明由系统显示，跟手机语言走，系统会自己查 Localizable.strings
NATIVE = re.compile(r"configurationDisplayName\(|\.description\(|DisplayRepresentation|LocalizedStringResource|IntentDescription\(|@Parameter\(")


class Literal:
    """一个字符串字面量。parts 是文字和插值交替的列表，插值记为 (start, end)。"""
    def __init__(self, start, end, parts, multiline):
        self.start, self.end, self.parts, self.multiline = start, end, parts, multiline

    @property
    def key(self):
        return "".join(unescape(p) if isinstance(p, str) else "%@" for p in self.parts)

    @property
    def is_chinese(self):
        return any(isinstance(p, str) and CJK.search(p) for p in self.parts)


def unescape(s):
    return re.sub(r'\\(u\{([0-9a-fA-F]+)\}|.)', lambda m: chr(int(m[2], 16)) if m[2] else {"n": "\n", "t": "\t", "0": "\0"}.get(m[1], m[1]), s)


def literals(src, i=0, stop=None):
    """按出现顺序返回所有字面量，包括插值里面的。stop 用来处理插值的右括号。"""
    found, depth, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            i = src.find("\n", i) if src.find("\n", i) >= 0 else n
            continue
        if src.startswith("/*", i):
            level, i = 1, i + 2
            while i < n and level:
                if src.startswith("/*", i): level, i = level + 1, i + 2
                elif src.startswith("*/", i): level, i = level - 1, i + 2
                else: i += 1
            continue
        if c == "#" and i + 1 < n and src[i + 1] == '"':
            i = src.index('"#', i + 2) + 2
            continue
        if c == '"':
            multi = src.startswith('"""', i)
            q = '"""' if multi else '"'
            start, i, parts, text = i, i + len(q), [], ""
            inner = []
            while not src.startswith(q, i):
                if src.startswith("\\(", i):
                    if text: parts.append(text)
                    text = ""
                    sub, end = literals(src, i + 2, ")")
                    parts.append((i + 2, end))
                    inner += sub
                    i = end + 1
                elif src[i] == "\\":
                    text += src[i:i + 2]
                    i += 2
                else:
                    text += src[i]
                    i += 1
            if text: parts.append(text)
            i += len(q)
            found.append(Literal(start, i, parts, multi))
            found += inner
            continue
        if stop:
            if c == "(": depth += 1
            elif c == ")":
                if depth == 0: return found, i
                depth -= 1
        i += 1
    return (found, i) if stop else found


def sources():
    for d in DIRS:
        for p in sorted((ROOT / d).rglob("*.swift")):
            yield p


def wrapped(src, lit):
    if WRAPPED.search(src[max(0, lit.start - 7):lit.start]): return True
    line = src[src.rfind("\n", 0, lit.start) + 1:src.find("\n", lit.start)]
    return lit.is_chinese and NATIVE.search(line) is not None


def used():
    """代码里 tr("…") 用到的键 → 第一次出现的位置"""
    keys = {}
    for p in sources():
        src = p.read_text()
        if p.name == "L10n.swift": continue
        for lit in literals(src):
            if not wrapped(src, lit): continue
            m = re.match(r'\s*,\s*"([^"]*)"\s*\)', src[lit.end:lit.end + 80])
            key = lit.key + (f"##{m[1]}" if m else "")
            keys.setdefault(key, f"{p.relative_to(ROOT)}:{src.count(chr(10), 0, lit.start) + 1}")
    return keys


def leftovers():
    """还没包 tr() 的中文"""
    out = []
    for p in sources():
        if SKIP.search(p.name): continue
        src = p.read_text()
        lines = src.split("\n")
        for lit in literals(src):
            if not lit.is_chinese or wrapped(src, lit): continue
            n = src.count("\n", 0, lit.start)
            if "l10n:" in lines[n] or re.search(r"(fatalError|assertionFailure|precondition|print)\(", lines[n]): continue
            out.append((f"{p.relative_to(ROOT)}:{n + 1}", lines[n].strip()))
    return out


def catalog():
    """内置清单里要翻译的内容：表名 → {键: 说明}"""
    names, guides = {}, {}
    def add(table, text, note):
        if text and CJK.search(text): table.setdefault(text, note)
    read = lambda p: (ROOT / p).read_text()
    block = lambda s: "\n".join(re.findall(r'"""\n(.*?)\n\s*"""', s, re.S))
    for line in block(read("GymGang/Core/ExerciseCatalog.swift")).split("\n"):
        f = line.strip().split("|")
        if len(f) == 7: add(names, f[1], f"动作 {f[0]}")
    for line in block(read("GymGang/Features/Diet/FoodCatalogData.swift")).split("\n"):
        f = line.strip().split("|")
        if len(f) == 11:
            add(names, f[1], f"食物 {f[0]}")
            add(names, f[9], "食物份量单位")
    src = read("GymGang/Features/Plans/ProgramLibraryData.swift")
    for lit in literals(src):
        # 卡片上的大字和肌群、星期同字，用 ##glyph 区分
        glyph = src[max(0, lit.start - 7):lit.start] == "glyph: "
        if not lit.multiline: add(names, lit.key + ("##glyph" if glyph else ""), "计划大字" if glyph else "计划")
    for line in block(src).split("\n"):
        m = re.match(r"\s*([^:]+):", line)
        if m: add(names, m[1].strip(), "计划里的训练日")
    for p in sorted((ROOT / "GymGang/Features/Exercises").glob("ExerciseGuideText+*.swift")):
        for line in block(p.read_text()).split("\n"):
            f = line.strip().split("|")
            for s in ";".join(f[1:]).split(";"): add(guides, s.strip(), f"动作要点 {f[0]}")
    return {"Catalog": names, "Guides": guides}


def load(name):
    path = ROOT / f"Shared/en.lproj/{name}.strings"
    if not path.exists(): path = ROOT / f"GymGang/en.lproj/{name}.strings"
    if not path.exists(): return {}
    out = {}
    for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', path.read_text(), re.M):
        out[unescape(m[1])] = unescape(m[2])
    return out


def args(text):
    """用到了哪几个参数"""
    n, found = 0, set()
    for m in re.finditer(r"%(?:(\d+)\$)?@", text):
        n += 0 if m[1] else 1
        found.add(int(m[1]) if m[1] else n)
    return found


def main():
    ui, data = load("Localizable"), {n: load(n) for n in ("Catalog", "Guides")}
    everything = {**data["Guides"], **data["Catalog"], **ui}
    keys, wanted, bad = used(), catalog(), 0
    def report(title, rows):
        nonlocal bad
        if not rows: return
        bad = 1
        print(f"\n{title}（{len(rows)}）")
        for r in rows[:40]: print("  ", r)
    report("没翻译的界面文字", [f"{v}  {k}" for k, v in keys.items() if k not in everything and k.split("##")[0] not in everything])
    for table, items in wanted.items():
        report(f"{table} 没翻译", [f"{note}  {k}" for k, note in items.items() if k not in everything])
    report("还没包 tr() 的中文（确实不用翻译的，在行尾写 // l10n: 原因）", [f"{a}  {b[:120]}" for a, b in leftovers()])
    report("参数个数对不上", [f"{k}  →  {v}" for k, v in everything.items() if args(k) != args(v)])
    report("译文里还有中文", [f"{k}  →  {v}" for k, v in everything.items() if re.search(r"[\u4e00-\u9fff]", v)])
    declared = set()
    for p in sources():
        src = p.read_text()
        declared |= {lit.key for lit in literals(src) if lit.is_chinese}
    report("没人用的界面文字", [k for k in ui if k not in keys and k.split("##")[0] not in declared])
    for table, items in wanted.items():
        report(f"{table} 没人用", [k for k in data[table] if k not in items and k not in declared])
    print(f"\n界面 {len(keys)} 条，清单 {len(wanted['Catalog'])} 条，动作要点 {len(wanted['Guides'])} 条" + ("" if bad else "，全部正常"))
    return bad


if __name__ == "__main__":
    sys.exit(main())
