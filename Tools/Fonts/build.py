#!/usr/bin/env python3
"""下载三套开源字体，裁剪后放进 GymGang/Fonts。用法见 README.zh-CN.md。

裁剪时顺便做四件事，App 里就不用再管：
- 改名：保留字体名不能用在改过的字体上，所以都叫 GymGang …
- 数字等宽，也不做字距微调，跳秒时不会左右晃
- 中文字体里占一整格的 × · → 收窄，和系统字体一样
- 行高和系统字体一样，换字体不会撑高界面
"""
import hashlib, pathlib, subprocess, sys, tempfile, urllib.request
from concurrent.futures import ProcessPoolExecutor
from fontTools import subset
from fontTools.misc.transform import Transform
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.t2CharStringPen import T2CharStringPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "GymGang/Fonts"
SOURCES = {
    "Round": ("https://github.com/Warren2060/ChillRound/releases/download/v3.200/ChillRoundF_v3.200.zip", "7a061e39cc8f377ce122f0ae68d1fe3ef43d78431388362c61ea8d695722d267"),
    "Serif": ("https://github.com/notofonts/noto-cjk/releases/download/Serif2.003/14_NotoSerifSC.zip", "c58cd035ab2adb003510846db9ec80c35b1b97755d329486c3a1e88edfe6e98e"),
    "Smiley": ("https://github.com/atelier-anchor/smiley-sans/releases/download/v2.0.1/smiley-sans-v2.0.1.zip", "299c0be6c960ae37361762eca76f7d0cd516615435bb96c0d4b98a1e70178a07"),
}
# 文件名、来源、包里的文件、家族名、粗细、是不是带全部 GB2312 汉字
FONTS = [
    ("GymGangRounded-Regular.otf", "Round", "ChillRoundFRegular.otf", "GymGang Rounded", 400, True),
    ("GymGangRounded-Bold.otf", "Round", "ChillRoundFBold.otf", "GymGang Rounded", 700, False),
    ("GymGangSerif-Regular.otf", "Serif", "SubsetOTF/SC/NotoSerifSC-Medium.otf", "GymGang Serif", 400, True),
    ("GymGangSerif-Bold.otf", "Serif", "SubsetOTF/SC/NotoSerifSC-Bold.otf", "GymGang Serif", 700, False),
    ("GymGangSlanted-Regular.otf", "Smiley", "SmileySans-Oblique.otf", "GymGang Slanted", 400, True),
]
ASCENT, DESCENT = 0.952, 0.241   # 系统字体的行高
DIGITS = "0123456789"
TRIM = "·•×÷≈▪←↑→↓↔"
# 粗体只带一级字库，人名里常见的二级字另外补上
NAMES = "琪瑶薇萱璐婧妍昊晖馨鑫钰煜烨睿哲玥珺瑾瑜琳璇婷嫣妮娜莎莉芸芷菡蕊蕾蓉莹菁茜荃苒翊羿翔翰骏骁彬彪炜烁焱熠灏瀚淼沐沁泓洋浩涵渊湛濠澜澄霖霏雯露珂珊珍珞琦琨璟瑞瑄璨晨曦晗晟晴暄暖曜旻昕旭旸轩辕铭锐锦钧铠鹏鹤鸿龙麒麟琛琮佩俪倩偲偌傲儒伊伟俊俐佑佳侑彤彦怡恺悦愉慧憬懿戈朵杉杰柠柯栩桐桦梓梵楠榕槿樱毅祎祺禾秀秋竣笙筠箐绮缇缘羽耀聪舒艺艾芃芊茗荣莫菲萌葵蓓蔓薛虞蝶裴谦谷贝赫赵路辰迪逸邵郁郑鄢郦钊钦闫闵阮陆陶雅雪韦韩颖飒馥魏黎黛龚嵇嵩岚峥崔峻弈弘"


def fetch(key, folder):
    url, digest = SOURCES[key]
    path = folder / url.rsplit("/", 1)[1]
    if not path.exists():
        print("下载", url)
        urllib.request.urlretrieve(url, path)
    got = hashlib.sha256(path.read_bytes()).hexdigest()
    if got != digest: sys.exit(f"{path.name} 和记录的不一样：{got}")
    unpacked = folder / key
    if not unpacked.exists():
        unpacked.mkdir()
        subprocess.run(["tar", "-xf", str(path), "-C", str(unpacked)], check=True)   # macOS 的 tar 也能解 zip
    return unpacked


def gb2312(first, last):
    codes = (bytes([row, cell]) for row in range(first, last) for cell in range(0xA1, 0xFF))
    return {c for code in codes for c in code.decode("gb2312", "ignore")}


def app_text():
    text = set()
    for folder in ("GymGang", "Shared"):
        for kind in ("*.swift", "*.strings"):
            for path in (ROOT / folder).rglob(kind): text |= set(path.read_text(errors="ignore"))
    return {c for c in text if ord(c) >= 0x20}


def alternates(font, tag):
    """字体自带的另一种写法：tnum 等宽数字，pwid 窄标点"""
    found, gsub = {}, font["GSUB"].table
    for record in gsub.FeatureList.FeatureRecord:
        if record.FeatureTag != tag: continue
        for index in record.Feature.LookupListIndex:
            for table in gsub.LookupList.Lookup[index].SubTable:
                found.update(getattr(getattr(table, "ExtSubTable", table), "mapping", {}))
    return found


def redraw(font, name, advance, shift):
    """左右挪一下，再改宽度"""
    glyphs = font.getGlyphSet()
    shape = DecomposingRecordingPen(glyphs)
    glyphs[name].draw(shape)
    if "glyf" in font:
        pen = TTGlyphPen(None)
        shape.replay(TransformPen(pen, Transform(1, 0, 0, 1, shift, 0)))
        font["glyf"][name] = pen.glyph()
        font["glyf"][name].recalcBounds(font["glyf"])
        font["hmtx"][name] = (advance, font["glyf"][name].xMin if font["glyf"][name].numberOfContours else 0)
    else:
        top = font["CFF "].cff.topDictIndex[0]
        old = top.CharStrings[name]
        pen = T2CharStringPen(advance - old.private.nominalWidthX, None)
        shape.replay(TransformPen(pen, Transform(1, 0, 0, 1, shift, 0)))
        new = pen.getCharString(private=old.private, globalSubrs=old.globalSubrs)
        top.CharStrings[name] = new
        bounds = BoundsPen(None)
        shape.replay(TransformPen(bounds, Transform(1, 0, 0, 1, shift, 0)))
        font["hmtx"][name] = (advance, round(bounds.bounds[0]) if bounds.bounds else 0)


def unkern_digits(font, names):
    """数字、冒号和小数点后面不做字距微调，60 变 61 时宽度不变"""
    if "GPOS" not in font: return
    for lookup in font["GPOS"].table.LookupList.Lookup:
        for table in lookup.SubTable:
            table = getattr(table, "ExtSubTable", table)
            if type(table).__name__ != "PairPos": continue
            glyphs = table.Coverage.glyphs
            keep = [i for i, name in enumerate(glyphs) if name not in names]
            if table.Format == 1: table.PairSet = [table.PairSet[i] for i in keep]
            table.Coverage.glyphs = [glyphs[i] for i in keep]


def bounds(font, name):
    glyphs = font.getGlyphSet()
    pen = BoundsPen(glyphs)
    glyphs[name].draw(pen)
    return pen.bounds


def build(file, source, family, weight, chars):
    options = subset.Options()
    options.layout_features = ["ccmp", "kern", "mark", "mkmk"]
    options.hinting = False
    options.notdef_outline = True
    options.name_IDs = [0, 13, 14]
    options.drop_tables += ["vhea", "vmtx", "VORG", "BASE", "DSIG", "meta", "STAT"]
    font = TTFont(source)
    upm = font["head"].unitsPerEm

    # 换成等宽数字和窄标点，要在裁剪之前
    tabular, narrow = alternates(font, "tnum"), alternates(font, "pwid")
    for table in font["cmap"].tables:
        if not table.isUnicode() or table.format == 14: continue
        for code, name in list(table.cmap.items()):
            if chr(code) in DIGITS: table.cmap[code] = tabular.get(name, name)
            elif code < 0x2E80 and font["hmtx"][name][0] >= upm: table.cmap[code] = narrow.get(name, name)

    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=[ord(c) for c in chars])
    subsetter.subset(font)

    cmap = font.getBestCmap()
    digits = [cmap[ord(c)] for c in DIGITS]
    width = max(font["hmtx"][name][0] for name in digits)
    for name in digits:
        extra = width - font["hmtx"][name][0]
        if extra: redraw(font, name, width, round(extra / 2))
    unkern_digits(font, {cmap[ord(c)] for c in DIGITS + ":."})
    side = round(upm * 0.07)
    for c in TRIM:
        name = cmap.get(ord(c))
        if name is None or font["hmtx"][name][0] < upm: continue
        left, _, right, _ = bounds(font, name)
        redraw(font, name, round(right - left) + side * 2, side - round(left))

    style = {400: "Regular", 700: "Bold"}[weight]
    post = file.rsplit(".", 1)[0]
    names = font["name"]
    for number, text in {1: family, 2: style, 3: f"{post};GymGang", 4: f"{family} {style}", 5: "Version 1.000", 6: post,
                         10: f"Subset of {source.name}, renamed and with tabular digits. Built by Tools/Fonts/build.py."}.items():
        names.setName(text, number, 3, 1, 0x409)
        names.setName(text, number, 1, 0, 0)
    if "CFF " in font:
        cff = font["CFF "].cff
        cff.fontNames[0] = post
        top = cff.topDictIndex[0]
        top.FullName, top.FamilyName, top.Weight = f"{family} {style}", family, style
    os2, head, hhea = font["OS/2"], font["head"], font["hhea"]
    # 得意黑只有一种，笔画比常规粗；标成 500，旁边的图标才不会太细
    os2.usWeightClass = 500 if family == "GymGang Slanted" else weight
    os2.fsSelection = os2.fsSelection & ~0b1100001 | (0x20 if weight == 700 else 0x40)
    head.macStyle = 1 if weight == 700 else 0
    # 得意黑本来就是斜的，但不能标成斜体，否则按家族名找不到正体
    font["post"].italicAngle = 0
    hhea.caretSlopeRise, hhea.caretSlopeRun = 1, 0
    hhea.ascent, hhea.descent, hhea.lineGap = round(ASCENT * upm), -round(DESCENT * upm), 0
    os2.sTypoAscender, os2.sTypoDescender, os2.sTypoLineGap = hhea.ascent, hhea.descent, 0
    os2.usWinAscent, os2.usWinDescent = hhea.ascent, -hhea.descent
    head.created = head.modified = 3786825600   # 时间写死，重做一遍文件才一样
    font.recalcTimestamp = False
    font.save(OUT / file)
    size = (OUT / file).stat().st_size
    return size, f"{file:30} {len(cmap):6} 个字符 {size / 1048576:5.2f} MB，数字宽 {width / upm:.3f}"


def main():
    cache = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(tempfile.mkdtemp())
    cache.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    basic = {chr(c) for c in [*range(0x20, 0x7F), *range(0xA0, 0x180)]} | set("–—‘’“”•…‰′″←↑→↓↔−×÷≈≤≥▪") | gb2312(0xA1, 0xA4) | app_text()
    common, rare = gb2312(0xB0, 0xD8), gb2312(0xD8, 0xF8)
    folders = {key: fetch(key, cache) for key in SOURCES}
    with ProcessPoolExecutor() as pool:
        jobs = []
        for file, key, inner, family, weight, is_full in FONTS:
            source = next(p for p in folders[key].rglob(pathlib.PurePath(inner).name) if "__MACOSX" not in p.parts)
            jobs.append(pool.submit(build, file, source, family, weight, basic | common | (rare if is_full else set(NAMES))))
        results = [job.result() for job in jobs]
    for _, line in results: print(line)
    print(f"一共 {sum(size for size, _ in results) / 1048576:.2f} MB")


if __name__ == "__main__": main()
