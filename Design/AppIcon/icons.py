"""App 图标方案：生成 SVG。运行：python3 icons.py，再运行 swift render.swift"""
import math, pathlib
C = 512
def arc(cx, cy, r, a0, a1):
    """从 a0 逆时针画到 a1（度，0 在右，向上为正）"""
    p = lambda a: (cx + r * math.cos(math.radians(a)), cy - r * math.sin(math.radians(a)))
    (x0, y0), (x1, y1) = p(a0), p(a1)
    return f"M{x0:.1f} {y0:.1f}A{r} {r} 0 {1 if (a1 - a0) % 360 > 180 else 0} 0 {x1:.1f} {y1:.1f}"
def bg(a, b):
    return f'<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient></defs><rect width="1024" height="1024" fill="url(#g)"/>'
rr = lambda x, y, w, h, r, f: f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{f}"/>'
icons = {}
# A 杠铃片 G：一片杠铃片，缺口组成字母 G，中间是杠铃孔
icons["A"] = bg("#3F93F7", "#1C5DBB") + f'''
<circle cx="512" cy="512" r="372" fill="none" stroke="#fff" stroke-opacity=".28" stroke-width="30"/>
<path d="{arc(C, C, 246, 44, 360)}" fill="none" stroke="#fff" stroke-width="128"/>
{rr(614, 444, 208, 100, 0, "#fff")}<circle cx="512" cy="512" r="56" fill="#fff"/>'''
# B 双 G 哑铃：两个 G 用横杠连成一只哑铃
icons["B"] = bg("#262A34", "#0D0F14") + f'''
<path d="{arc(300, C, 158, 52, 360)}" fill="none" stroke="#fff" stroke-width="104"/>
<path d="{arc(724, C, 158, 232, 540)}" fill="none" stroke="#3987E5" stroke-width="104"/>
{rr(312, 466, 200, 92, 0, "#fff")}{rr(512, 466, 200, 92, 0, "#3987E5")}'''
# C 一起举：三个人合力举起一根杠铃
def person(x, y, k, color):
    q = lambda dx, dy: f"{x + dx * k:.0f} {y + dy * k:.0f}"
    arms = "".join(f'<path d="M{q(d * 92, 40)}L{q(d * 126, -130)}L{x + d * 96 * k:.0f} 330" fill="none" stroke="{color}" stroke-width="{54 * k:.0f}" stroke-linecap="round" stroke-linejoin="round"/>' for d in (-1, 1))
    return (arms + f'<path d="M{q(-118, 40)}Q{q(-118, 0)} {q(-78, 0)}L{q(78, 0)}Q{q(118, 0)} {q(118, 40)}Q{q(112, 190)} {q(74, 300)}L{q(74, 520)}L{q(-74, 520)}L{q(-74, 300)}Q{q(-112, 190)} {q(-118, 40)}Z" fill="{color}"/>'
            f'<circle cx="{x}" cy="{y - 84 * k:.0f}" r="{66 * k:.0f}" fill="{color}"/>')
icons["C"] = bg("#FF8A3D", "#E8480C") + person(262, 640, .82, "#FFC9A8") + person(762, 640, .82, "#FFC9A8") + person(512, 610, 1.08, "#fff") + "".join([
    rr(60, 296, 904, 48, 24, "#fff"), rr(104, 180, 62, 280, 28, "#fff"), rr(858, 180, 62, 280, 28, "#fff")])
# D 彩色杠铃片：一侧杠铃上的四片彩色片
icons["D"] = bg("#2A2E38", "#0E1015") + rr(0, 484, 1024, 56, 0, "#C9CED8") + "".join(
    rr(x, 512 - h / 2, 128, h, 34, c) + rr(x + 22, 512 - h / 2 + 40, 16, h - 80, 8, '#fff" fill-opacity=".35')
    for x, h, c in [(176, 700, "#EF3E42"), (320, 700, "#2F7FE0"), (464, 560, "#FFC21A"), (608, 420, "#35B25B")]) + rr(758, 432, 60, 160, 20, "#E8EBF0")
# E 壶铃：戴墨镜的壶铃吉祥物（0.9.15 及以前用的）
def kettlebell(body, frame, lens, shine=".55"):
    eye = lambda x: (f'<path d="M{x} 566H{x+176}V604Q{x+176} 676 {x+88} 676Q{x} 676 {x} 604Z" fill="{frame}"/>'
                     f'<path d="M{x+20} 584H{x+156}V604Q{x+156} 656 {x+88} 656Q{x+20} 656 {x+20} 604Z" fill="{lens}"/>'
                     f'<path d="M{x+44} 592H{x+84}L{x+58} 640Q{x+34} 626 {x+34} 604Z" fill="#fff" fill-opacity="{shine}"/>')
    return f'''
<path d="M396 470L352 296Q330 182 446 182H578Q694 182 672 296L628 470" fill="none" stroke="{body}" stroke-width="88"/>
<path d="M300 846Q236 760 236 646A276 276 0 0 1 788 646Q788 760 724 846Q712 862 690 862H334Q312 862 300 846Z" fill="{body}"/>
{eye(322)}{eye(526)}{rr(480, 566, 64, 26, 0, frame)}
<path d="M452 750Q534 790 594 734" fill="none" stroke="{frame}" stroke-width="26" stroke-linecap="round"/>'''
icons["E"] = bg("#FFC93C", "#FF9F0A") + kettlebell("#1B1D23", "#fff", "#2F7FE0")
# 深色桌面：深底黄壶铃；单色桌面：黑底灰度，颜色由系统染
icons["E-dark"] = bg("#2A2D36", "#111318") + kettlebell("#FFB81F", "#1B1D23", "#4C9BFF")
icons["E-tinted"] = bg("#000", "#000") + kettlebell("#E9E9E9", "#141414", "#8A8A8A", ".7")
# F 拉布拉多：叼着哑铃、眨一只眼的奶油黄拉布拉多（已选定）
def labrador(bg, line, plate, fur="#F7D08A", ear="#D98F3E", muzzle="#FFF0CF", bridge="#FFE3AE", shade="#DFA04C", tongue="#FF5C57", size=1):
    fill = lambda d, c: f'<path d="{d}" fill="{c}"/>'
    pen = lambda d, c, w: f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"/>'
    dot = lambda x, y, r, c: f'<circle cx="{x}" cy="{y}" r="{r}" fill="{c}"/>'
    both = lambda s: s + f'<g transform="translate(1024 0) scale(-1 1)">{s}</g>'
    lips = "C342 686 374 708 424 702C468 696 498 686 512 662C526 686 556 696 600 702C650 708 682 686 682 636"
    tooth = "M432 750H502C500 774 490 796 477 807C470 812 463 811 458 804C446 788 436 770 432 750Z"
    flap = "M362 224C312 206 244 222 206 270C164 326 138 404 144 456C148 484 170 492 192 476C242 438 282 396 294 344C304 304 326 262 362 224Z"
    parts = [
        # 头
        fill("M512 196C606 196 688 212 726 276C756 330 762 410 752 476C746 528 732 588 714 640C694 700 662 768 612 804C582 824 546 830 512 830C478 830 442 824 412 804C362 768 330 700 310 640C292 588 278 528 272 476C262 410 268 330 298 276C336 212 418 196 512 196Z", fur),
        # 鼻梁比额头亮，两侧收暗，看得出额头到鼻子的台阶
        fill("M512 340C536 340 550 356 556 382C562 412 576 440 600 476H424C448 440 462 412 468 382C474 356 488 340 512 340Z", bridge),
        both(fill("M486 344C462 350 446 368 438 392C430 416 424 440 404 466L424 476C448 440 462 412 468 382C472 364 478 352 486 344Z", shade)),
        pen("M342 322Q378 292 420 308", shade, 18),
        # 嘴里、尖牙、杠、舌头
        fill("M384 640H640C646 730 596 796 512 796C428 796 378 730 384 640Z", line),
        pen(tooth, line, 20), fill(tooth, "#fff"),
        rr(236, 655, 552, 97, 43, line), rr(250, 680, 524, 46, 18, plate),
        fill("M520 742L662 726L686 822C700 924 560 946 540 846Z", tongue), pen("M598 752L614 836", line, 22),
        # 嘴筒、鼻子
        fill("M512 436C444 436 388 448 360 490C338 530 330 586 332 632C334 684 372 708 424 702C468 696 498 686 512 662C526 686 556 696 600 702C652 708 690 684 692 632C694 586 686 530 664 490C636 448 580 436 512 436Z", muzzle),
        pen(f"M342 636{lips}M512 662V600", line, 28), both(dot(398, 590, 10, line) + dot(430, 630, 10, line)),
        fill("M512 452C450 452 416 470 420 508C424 552 470 598 512 598C554 598 600 552 604 508C608 470 574 452 512 452Z", line), pen("M470 484Q494 474 520 476", muzzle, 14),
        # 一睁一眨
        f'<ellipse cx="386" cy="392" rx="40" ry="44" fill="{line}"/>', dot(400, 375, 14, "#fff"), pen("M598 404Q634 336 688 394", line, 36),
        # 垂耳、哑铃片
        both(fill(flap, ear) + pen(flap, ear, 12)),
        both(rr(193, 544, 76, 311, 28, plate) + rr(94, 665, 144, 69, 21, plate) + rr(115, 597, 53, 205, 22, plate))]
    return f'''<rect width="1024" height="1024" fill="{bg}"/>
<g transform="translate({512 - 26 * size:g} {512 - 20 * size:g}) scale({.965 * size:g}) translate(-512 -512) rotate(-9 512 512)">
''' + "\n".join(parts) + "\n</g>"
icons["F"] = labrador("#0A6179", "#1C1420", "#fff")
# 手表是圆的，整体缩小一点，哑铃两头离边远些
icons["F-watch"] = labrador("#0A6179", "#1C1420", "#fff", size=.93)
icons["F-dark"] = labrador("#081C29", "#0B1118", "#45B9E8")
icons["F-tinted"] = labrador("#000", "#0A0A0A", "#fff", fur="#C2C2C2", ear="#7C7C7C", muzzle="#ECECEC", bridge="#D8D8D8", shade="#959595", tongue="#6E6E6E")
for k, body in icons.items():
    pathlib.Path(f"icon-{k}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>')
