"""使用 Python 标准库生成 Mecard README 全套 SVG 视觉素材。

像素字形与阶梯徽章思路参考 keli-wen/agy-staff（MIT）与 coffe01-10/MangaFlow；
闪卡图形、暖纸靛蓝配色、流程概览图与统计示例图均为 Mecard 定制。
像素字形完整许可见 assets/readme/LICENSE.pixel-font.txt。本脚本不发起网络请求。
"""

import argparse
import math
import re
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "assets" / "readme"

# 配色统一为 Mecard 清透冷调卡片纸与蓝青邻近色带，延续点阵纸面与硬阴影印刷风
INK = "#161b24"
PAPER = "#f2f5fa"
WHITE = "#ffffff"
CARD_TINT = "#e7edf6"
GREEN_TINT = "#e4f2ee"
BLUE_TINT = "#e7effb"
SHADOW = "#d3dce9"
LINE = "#ccd5e3"
DOT = "#bcc7d8"
MUTED = "#556275"
BLUE = "#2e5da8"
GREEN = "#2b7a69"
SLATE = "#4b5d75"
INDIGO = "#5b569e"
RED = "#c0523c"
AMBER = "#c4842d"

FONT_STACK = '"Microsoft YaHei","PingFang SC","Noto Sans CJK SC",Arial,sans-serif'

GLYPHS = {
    "0": (".XXX.", "X...X", "X..XX", "X.X.X", "XX..X", "X...X", ".XXX."),
    "1": ("..X..", ".XX..", "..X..", "..X..", "..X..", "..X..", ".XXX."),
    "2": (".XXX.", "X...X", "....X", "...X.", "..X..", ".X...", "XXXXX"),
    "3": ("XXXXX", "....X", "...X.", "..XX.", "....X", "X...X", ".XXX."),
    "4": ("...X.", "..XX.", ".X.X.", "X..X.", "XXXXX", "...X.", "...X."),
    "5": ("XXXXX", "X....", "XXXX.", "....X", "....X", "X...X", ".XXX."),
    "6": (".XXX.", "X....", "XXXX.", "X...X", "X...X", "X...X", ".XXX."),
    "7": ("XXXXX", "....X", "...X.", "..X..", ".X...", ".X...", ".X..."),
    "8": (".XXX.", "X...X", "X...X", ".XXX.", "X...X", "X...X", ".XXX."),
    "9": (".XXX.", "X...X", "X...X", ".XXXX", "....X", "....X", ".XXX."),
    "A": (".XXX.", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"),
    "B": ("XXXX.", "X...X", "X...X", "XXXX.", "X...X", "X...X", "XXXX."),
    "C": (".XXX.", "X...X", "X....", "X....", "X....", "X...X", ".XXX."),
    "D": ("XXXX.", "X...X", "X...X", "X...X", "X...X", "X...X", "XXXX."),
    "E": ("XXXXX", "X....", "X....", "XXXX.", "X....", "X....", "XXXXX"),
    "F": ("XXXXX", "X....", "X....", "XXXX.", "X....", "X....", "X...."),
    "G": (".XXX.", "X...X", "X....", "X.XXX", "X...X", "X...X", ".XXXX"),
    "H": ("X...X", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"),
    "I": ("XXX", ".X.", ".X.", ".X.", ".X.", ".X.", "XXX"),
    "J": (".XXXX", "...X.", "...X.", "...X.", "...X.", "X..X.", ".XX.."),
    "K": ("X...X", "X..X.", "X.X..", "XX...", "X.X..", "X..X.", "X...X"),
    "L": ("X....", "X....", "X....", "X....", "X....", "X....", "XXXXX"),
    "M": ("X...X", "XX.XX", "X.X.X", "X.X.X", "X...X", "X...X", "X...X"),
    "N": ("X...X", "XX..X", "X.X.X", "X..XX", "X...X", "X...X", "X...X"),
    "O": (".XXX.", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."),
    "P": ("XXXX.", "X...X", "X...X", "XXXX.", "X....", "X....", "X...."),
    "Q": (".XXX.", "X...X", "X...X", "X...X", "X.X.X", "X..X.", ".XX.X"),
    "R": ("XXXX.", "X...X", "X...X", "XXXX.", "X.X..", "X..X.", "X...X"),
    "S": (".XXXX", "X....", "X....", ".XXX.", "....X", "....X", "XXXX."),
    "T": ("XXXXX", "..X..", "..X..", "..X..", "..X..", "..X..", "..X.."),
    "U": ("X...X", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."),
    "V": ("X...X", "X...X", "X...X", "X...X", "X...X", ".X.X.", "..X.."),
    "W": ("X...X", "X...X", "X...X", "X.X.X", "X.X.X", "XX.XX", "X...X"),
    "X": ("X...X", "X...X", ".X.X.", "..X..", ".X.X.", "X...X", "X...X"),
    "Y": ("X...X", "X...X", ".X.X.", "..X..", "..X..", "..X..", "..X.."),
    "Z": ("XXXXX", "....X", "...X.", "..X..", ".X...", "X....", "XXXXX"),
    ".": ("..", "..", "..", "..", "..", "XX", "XX"),
    "-": (".....", ".....", ".....", "XXXXX", ".....", ".....", "....."),
    "/": ("....X", "...X.", "...X.", "..X..", ".X...", ".X...", "X...."),
    " ": ("...", "...", "...", "...", "...", "...", "..."),
}


def pixel_width(value: str, unit: int) -> int:
    return sum((len(GLYPHS[c][0]) + 1) * unit for c in value) - unit


def pixel_text(value: str, x: int, y: int, unit: int, color: str) -> str:
    parts = []
    for char in value:
        for row_index, row in enumerate(GLYPHS[char]):
            for run in re.finditer("X+", row):
                parts.append(
                    rect(
                        x + run.start() * unit,
                        y + row_index * unit,
                        len(run.group()) * unit,
                        unit,
                        color,
                    )
                )
        x += (len(GLYPHS[char][0]) + 1) * unit
    return '<g shape-rendering="crispEdges">' + "".join(parts) + "</g>"


def rect(x, y, width, height, fill, stroke=None, stroke_width=1.5):
    outline = f' stroke="{stroke}" stroke-width="{stroke_width}"' if stroke else ""
    return f'<rect x="{x}" y="{y}" width="{width}" height="{height}" fill="{fill}"{outline}/>'


def text(x, y, value, size=18, color=INK, weight=400, anchor="start", extra=""):
    return (
        f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" '
        f'font-weight="{weight}" text-anchor="{anchor}"{extra}>{escape(value)}</text>'
    )


def path(value, color=INK, width=2, fill="none", dash=None):
    dash_attr = f' stroke-dasharray="{dash}"' if dash else ""
    return (
        f'<path d="{value}" fill="{fill}" stroke="{color}" '
        f'stroke-width="{width}"{dash_attr}/>'
    )


def document(width, height, title, description, body, *, licensed=False):
    notice = ""
    if licensed:
        license_text = (OUT / "LICENSE.pixel-font.txt").read_text(encoding="utf-8")
        notice = "<!-- Pixel glyph attribution.\n" + license_text + "-->\n"
    return (
        notice
        + f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" '
        + f'height="{height}" viewBox="0 0 {width} {height}" role="img" '
        + f'aria-label="{escape(title, quote=True)}">\n'
        + f"<title>{escape(title)}</title>\n"
        + f"<desc>{escape(description)}</desc>\n"
        + f"{body}\n</svg>\n"
    )


def paper_canvas(width, height):
    return (
        f"<style>text{{font-family:{FONT_STACK}}}</style>"
        '<defs><pattern id="paper-dots" width="16" height="16" patternUnits="userSpaceOnUse">'
        f'<circle cx="8" cy="8" r="0.65" fill="{DOT}"/></pattern></defs>'
        + rect(1, 1, width - 2, height - 2, PAPER, LINE)
        + rect(2, 2, width - 4, height - 4, "url(#paper-dots)")
    )


def card_icon(kind: int, accent: str = BLUE) -> str:
    """绘制 Mecard 专属硬边记忆卡小图标（逻辑画布约 74 × 88）。"""
    if kind == -1:
        # Logo 专属双层记忆卡叠页图标
        out = rect(10, 1, 60, 74, CARD_TINT, INK)
        out += rect(2, 7, 60, 76, PAPER, INK)
        out += rect(10, 15, 44, 17, accent)
        out += path("M16 21H42 M16 27H34", WHITE, 2.2)
        out += path("M10 39H54", MUTED, 1.5, dash="4 3")
        out += rect(10, 46, 44, 28, WHITE, INK)
        out += path("M15 67L26 57L34 62L49 51", GREEN, 2.5)
        out += rect(46, 48, 6, 6, BLUE)
        return out

    base = rect(4, 4, 66, 80, PAPER, INK)
    if kind == 0:
        # 01 写卡与导入：题干 + 答案线 --- + 答案块
        base += path("M15 20H57 M15 31H46", INK, 2.8)
        base += path("M14 42H60", MUTED, 1.6, dash="4 3")
        base += rect(14, 50, 44, 16, BLUE_TINT, INK)
        base += path("M20 58H44", BLUE, 2.5)
        base += rect(46, 70, 14, 6, accent)
    elif kind == 1:
        # 02 选卡入计划：资料库列表 + 勾选入队
        base += rect(12, 14, 50, 16, GREEN_TINT, INK)
        base += path("M17 22L20 25L26 19", accent, 2.4)
        base += path("M31 22H55", INK, 2.2)
        base += rect(12, 36, 50, 16, GREEN_TINT, INK)
        base += path("M17 44L20 47L26 41", accent, 2.4)
        base += path("M31 44H51", INK, 2.2)
        base += rect(12, 58, 50, 16, CARD_TINT, MUTED, 1.2)
        base += path("M18 66H48", MUTED, 2.0)
    elif kind == 2:
        # 03 主动回忆：题目、揭晓答案与三档评分块（认识 / 模糊 / 忘记）
        base += rect(12, 13, 50, 20, WHITE, INK)
        base += path("M18 20H48 M18 27H38", INK, 2.4)
        base += rect(12, 39, 50, 18, BLUE_TINT, INK)
        base += path("M18 48H52", BLUE, 2.4)
        base += rect(12, 64, 14, 11, GREEN)
        base += rect(30, 64, 14, 11, AMBER)
        base += rect(48, 64, 14, 11, RED)
    else:
        # 04 FSRS-6 排期：85% 目标虚线 + 间隔递增曲线 + 角标 6
        base += rect(11, 14, 52, 58, WHITE, INK)
        base += path("M15 47H59", MUTED, 1.4, dash="3 3")
        base += path("M16 25Q21 44 26 47V25Q34 44 41 47V25Q50 44 58 47", accent, 2.4)
        base += path("M15 62H59", LINE, 1.4)
        base += rect(49, 2, 23, 20, accent)
        base += text(60.5, 17, "6", 14, WHITE, 700, "middle")
    return base


def logo():
    style = (
        f"<style>.logo-ink{{color:{INK}}}.logo-muted{{color:{MUTED}}}"
        f".logo-accent{{color:{BLUE}}}@media(prefers-color-scheme:dark){{"
        f".logo-ink{{color:#edf2fa}}.logo-muted{{color:#9fb0c7}}"
        f".logo-accent{{color:#8ab4f8}}}}</style>"
    )
    body = style + '<g transform="translate(12,16)">' + card_icon(-1, BLUE) + "</g>"
    body += '<g class="logo-ink">' + pixel_text("ME", 104, 24, 8, "currentColor") + "</g>"
    body += '<g class="logo-accent">' + pixel_text("CARD", 200, 24, 8, "currentColor") + "</g>"
    body += (
        '<g class="logo-muted">'
        + pixel_text("OFFLINE FSRS-6 FLASHCARDS", 104, 92, 2, "currentColor")
        + "</g>"
    )
    return document(
        406,
        122,
        "Mecard",
        "记忆卡叠页图标与像素字标；前景色随明暗主题自动切换。",
        body,
        licensed=True,
    )


def stair(x, y, w, h):
    return (
        f"M{x + 4},{y}H{x + w - 4}V{y + 2}H{x + w - 2}V{y + 4}H{x + w}"
        f"V{y + h - 4}H{x + w - 2}V{y + h - 2}H{x + w - 4}V{y + h}H{x + 4}"
        f"V{y + h - 2}H{x + 2}V{y + h - 4}H{x}V{y + 4}H{x + 2}V{y + 2}H{x + 4}Z"
    )


def badge(label, value, accent, title):
    split = 20 + pixel_width(label, 2)
    width = split + pixel_width(value, 2) + 22
    body = '<g shape-rendering="crispEdges">'
    for x, y, w, h, color in [
        (2, 2, width - 2, 22, INK),
        (0, 0, width - 2, 22, LINE),
        (1, 1, width - 4, 20, INK),
    ]:
        body += f'<path d="{stair(x, y, w, h)}" fill="{color}"/>'
    body += rect(split, 3, width - split - 8, 16, accent)
    body += pixel_text(label, 10, 4, 2, WHITE)
    body += pixel_text(value, split + 7, 4, 2, WHITE)
    return document(
        width,
        24,
        title,
        "静态项目元信息徽章，不是实时 CI 状态。",
        body + "</g>",
        licensed=True,
    )


STEPS_ZH = [
    ("写卡与导入", "纯文本 / 笔记 / Anki", "保留笔记关联与媒体", "IMPORT", INK),
    ("选卡入计划", "新卡先放牌组资料库", "按需分批勾选加入", "PLAN", GREEN),
    ("主动回忆", "先想答案再揭晓对照", "认识 / 模糊 / 忘记", "RECALL", BLUE),
    ("FSRS-6 排期", "按保留率算下次间隔", "到期卡片回到今日", "SCHEDULE", INDIGO),
]

STEPS_EN = [
    ("Write & import", "Text / notes / Anki", "Keep media & links", "IMPORT", INK),
    ("Pick for plan", "Cards wait in library", "Add in daily batches", "PLAN", GREEN),
    ("Active recall", "Recall, then reveal", "Know / Vague / Forgot", "RECALL", BLUE),
    ("FSRS-6 review", "Tune target retention", "Due cards return", "SCHEDULE", INDIGO),
]


def overview(mobile=False, english=False):
    width, height = (430, 904) if mobile else (920, 620)
    body = paper_canvas(width, height)
    margin = 24 if mobile else 32
    body += text(margin, 36, "MECARD / STUDY WORKFLOW", 12 if mobile else 14, MUTED, 700)
    body += text(
        margin,
        80,
        ("From notes to memory." if mobile else "From a note to long-term memory.")
        if english
        else ("一页笔记，长期记忆。" if mobile else "从一页笔记，到长期记忆。"),
        27 if mobile else 36,
        INK,
        700,
    )
    body += text(
        margin,
        112,
        (
            "Workflow diagram · not a screenshot"
            if mobile
            else "FSRS-6 handles intervals. You choose what and when to review."
        )
        if english
        else ("流程示意 · 非界面截图" if mobile else "算法负责算间隔，你决定背什么、每天背多少。"),
        (14 if english else 16) if mobile else 18,
        MUTED,
    )
    if not mobile:
        body += text(
            888,
            36,
            "Workflow diagram · not a screenshot" if english else "流程示意 · 非界面截图",
            14,
            MUTED,
            anchor="end",
        )
    steps = STEPS_EN if english else STEPS_ZH
    for index, (title, line1, line2, label, accent) in enumerate(steps):
        x, y, w, h = (
            (24, 142 + index * 150, 382, 128) if mobile else (32 + index * 220, 144, 196, 280)
        )
        body += rect(x + 4, y + 5, w, h, SHADOW) + rect(x, y, w, h, WHITE, INK)
        body += rect(x, y, w, 4, accent)
        if mobile:
            body += text(x + 16, y + 34, f"0{index + 1}", 22, accent, 700)
            body += text(x + 68, y + 35, title, 21 if english else 23, INK, 700)
            body += text(x + 68, y + 68, line1, 15 if english else 16, MUTED)
            body += text(x + 68, y + 95, line2, 15 if english else 16, MUTED)
            body += (
                f'<g transform="translate({x + 15},{y + 49}) scale(.5)">'
                + card_icon(index, accent)
                + "</g>"
            )
            if index < 3:
                body += path(f"M215 {y + h + 6}v11m-5-5 5 5 5-5", BLUE)
        else:
            body += text(x + 16, y + 32, f"0{index + 1}", 20, accent, 700)
            body += (
                f'<g transform="translate({x + 58},{y + 49})">'
                + card_icon(index, accent)
                + "</g>"
            )
            body += text(x + 16, y + 176, title, 19 if english else 24, INK, 700)
            body += text(x + 16, y + 206, line1, 13.5 if english else 15.5, MUTED)
            body += text(x + 16, y + 231, line2, 13.5 if english else 15.5, MUTED)
            body += text(x + 16, y + 261, label, 11, accent, 700)
            if index < 3:
                body += path(f"M{x + w + 6} 282h12m-5-5 5 5-5 5", BLUE)
    if mobile:
        body += text(
            24, 766, "Local: SQLite + media store" if english else "本地：SQLite + 媒体库", 18, INK, 600
        )
        body += text(
            24,
            797,
            "Optional sync: your WebDAV + E2EE" if english else "可选同步：自有 WebDAV + E2EE",
            17 if english else 18,
            INK,
            600,
        )
        body += path("M24 820H406", LINE, 1)
        body += text(
            24,
            851,
            "New cards wait in your library." if english else "新卡先留资料库，不塞满今天。",
            18,
            INK,
            700,
        )
        body += text(
            24,
            881,
            "Offline by default · MIT licensed" if english else "默认完全离线 · MIT 开源协议",
            15,
            BLUE,
        )
    else:
        summaries = (
            [
                (32, "Local data / SQLite + media", "Decks, cards, history and Backup v2 ZIPs"),
                (470, "Optional sync / WebDAV + E2EE", "Incremental merge, secrets in OS keystore"),
            ]
            if english
            else [
                (32, "本地数据 / SQLite + 媒体库", "牌组、卡片、历史记录与 Backup v2 备份"),
                (470, "可选同步 / 自有 WebDAV + E2EE", "多端增量合并，密码交由系统密钥库保存"),
            ]
        )
        for x, heading, detail in summaries:
            body += rect(x, 458, 418, 70, WHITE, LINE)
            body += text(x + 18, 486, heading, 18.5 if english else 19, INK, 600)
            body += text(x + 18, 512, detail, 15 if english else 16, MUTED)
        body += text(
            32,
            569,
            "New imports stay in your library. You set the daily review pace."
            if english
            else "新卡先留在资料库，不会自动塞满今天的队列。",
            19.5 if english else 20,
            INK,
            700,
        )
        body += text(
            32,
            600,
            "Offline by default · MIT license · platform limits documented below"
            if english
            else "默认完全离线 · MIT 开源 · 平台能力与边界见下文说明",
            15.5 if english else 16,
            BLUE,
        )
    description = (
        "Write or import cards, select cards into the study plan, recall before revealing and rate "
        "Know/Vague/Forgot, then review on FSRS-6 intervals. Data is local in SQLite with optional "
        "WebDAV sync and E2EE. Workflow diagram, not a screenshot."
        if english
        else "写卡或导入后先放资料库，选卡加入计划，先回忆再按认识/模糊/忘记评分，再由 FSRS-6 安排复习。"
        "数据默认存于本机 SQLite，可选自有 WebDAV 增量同步与 E2EE。流程示意，非界面截图。"
    )
    return document(
        width,
        height,
        "Mecard study workflow" if english else "Mecard 记忆学习流程概览",
        description,
        body,
    )


# ---------------------------------------------------------------------------
# 统计示例图（延续相同的纸墨点阵 + 硬投影卡片语言）
# ---------------------------------------------------------------------------

def _fmt(v: float) -> str:
    return f"{v:.1f}".rstrip("0").rstrip(".")


def _line_path(pts) -> str:
    return " ".join(f"{'M' if i == 0 else 'L'}{x:.1f},{y:.1f}" for i, (x, y) in enumerate(pts))


def _chart_frame(w, h, eyebrow, title, subtitle, accent, zh):
    body = paper_canvas(w, h)
    body += text(32, 34, eyebrow, 13, MUTED, 700)
    body += text(
        w - 32,
        34,
        "示例数据 · 非实机截图" if zh else "Sample data · illustrative",
        13,
        MUTED,
        anchor="end",
    )
    body += text(32, 70, title, 26, INK, 700)
    body += text(32, 95, subtitle, 15, MUTED)
    # 内部硬投影画板
    px, py, pw, ph = 32, 112, w - 64, h - 138
    body += rect(px + 4, py + 5, pw, ph, SHADOW)
    body += rect(px, py, pw, ph, WHITE, INK)
    body += rect(px, py, pw, 4, accent)
    return body, (px, py, pw, ph)


def chart_curve(lang: str) -> str:
    zh = lang == "zh"
    w, h = 920, 440
    body, (px, py, pw, ph) = _chart_frame(
        w,
        h,
        "MECARD / FORGETTING CURVE",
        "遗忘曲线：个人记忆 vs 艾宾浩斯" if zh else "Forgetting curve: yours vs. Ebbinghaus",
        "按当前记忆状态对比 30 天内记忆保持率变化" if zh else "Projected 30-day retention against the Ebbinghaus reference",
        BLUE,
        zh,
    )
    ml, mr, mt, mb = px + 68, px + pw - 28, py + 32, py + ph - 52
    cw, ch = mr - ml, mb - mt
    days = list(range(0, 31))
    eb = [100 * math.exp(-d / 2.2) for d in days]
    me = [100 * math.exp(-d / 3.4) + (8 if d > 15 else 0) * math.exp(-(d - 15) / 6) for d in days]
    for i in range(5):
        v = 25 * i
        y = mb - (v / 100) * ch
        body += path(f"M{ml} {y:.1f}H{mr}", LINE, 1, dash="3 3" if i > 0 else None)
        body += text(ml - 10, y + 4, f"{v}%", 12, MUTED, anchor="end")
    body += path(f"M{ml} {mt}V{mb}H{mr}", INK, 1.5)
    xticks = [
        ("今天" if zh else "Today", 0),
        ("5天" if zh else "Day 5", 5 / 30),
        ("10天" if zh else "Day 10", 10 / 30),
        ("15天" if zh else "Day 15", 15 / 30),
        ("20天" if zh else "Day 20", 20 / 30),
        ("30天" if zh else "Day 30", 1),
    ]
    for label, frac in xticks:
        x = ml + frac * cw
        body += path(f"M{x:.1f} {mb}v5", INK, 1.2)
        body += text(x, mb + 22, label, 12.5, MUTED, anchor="middle")
    eb_pts = [(ml + i / 30 * cw, mb - v / 100 * ch) for i, v in enumerate(eb)]
    me_pts = [(ml + i / 30 * cw, mb - v / 100 * ch) for i, v in enumerate(me)]
    body += path(_line_path(eb_pts), MUTED, 2.2, dash="6 4")
    body += path(_line_path(me_pts), BLUE, 3)
    for x, y in me_pts[::5]:
        body += rect(x - 3, y - 3, 6, 6, WHITE, BLUE, 2)
    # 图例卡
    lx, ly = mr - 216, mt + 8
    body += rect(lx, ly, 206, 62, PAPER, LINE)
    body += path(f"M{lx + 14} {ly + 22}h24", BLUE, 3)
    body += text(lx + 46, ly + 26, "你的学习遗忘曲线" if zh else "Your retention curve", 13, INK, 600)
    body += path(f"M{lx + 14} {ly + 46}h24", MUTED, 2.2, dash="5 3")
    body += text(lx + 46, ly + 50, "艾宾浩斯参考线" if zh else "Ebbinghaus reference", 13, MUTED)
    return document(
        w,
        h,
        "遗忘曲线示例" if zh else "Sample forgetting curve",
        "示例统计图：对比个人遗忘曲线与艾宾浩斯参考线。",
        body,
    )


def chart_forecast(lang: str) -> str:
    zh = lang == "zh"
    w, h = 920, 430
    body, (px, py, pw, ph) = _chart_frame(
        w,
        h,
        "MECARD / 15-DAY FORECAST",
        "学习负载：未来 15 天预测" if zh else "Learning load: next 15 days",
        "按当前到期分布预估每天新学与复习张数" if zh else "Projected daily new and review cards from current due dates",
        GREEN,
        zh,
    )
    ml, mr, mt, mb = px + 56, px + pw - 28, py + 32, py + ph - 52
    cw, ch = mr - ml, mb - mt
    days = list(range(0, 16))
    new_ = [2, 3, 2, 1, 2, 3, 2, 1, 2, 1, 2, 3, 2, 1, 2, 1]
    rev = [5, 4, 6, 3, 5, 4, 6, 3, 5, 4, 6, 3, 5, 4, 6, 3]
    ymax = 8
    for i in range(5):
        v = ymax * i / 4
        y = mb - (v / ymax) * ch
        body += path(f"M{ml} {y:.1f}H{mr}", LINE, 1, dash="3 3" if i > 0 else None)
        body += text(ml - 10, y + 4, _fmt(v), 12, MUTED, anchor="end")
    body += path(f"M{ml} {mt}V{mb}H{mr}", INK, 1.5)
    group_w = cw / len(days)
    bar_w = group_w * 0.34
    for i, d in enumerate(days):
        gx = ml + i * group_w + group_w / 2
        nh = new_[i] / ymax * ch
        rh = rev[i] / ymax * ch
        body += rect(f"{gx - bar_w - 1:.1f}", f"{mb - nh:.1f}", f"{bar_w:.1f}", f"{nh:.1f}", GREEN, INK, 1)
        body += rect(f"{gx + 1:.1f}", f"{mb - rh:.1f}", f"{bar_w:.1f}", f"{rh:.1f}", BLUE, INK, 1)
        body += text(f"{gx - bar_w / 2 - 1:.1f}", f"{mb - nh - 5:.1f}", str(new_[i]), 10.5, MUTED, anchor="middle")
        body += text(f"{gx + bar_w / 2 + 1:.1f}", f"{mb - rh - 5:.1f}", str(rev[i]), 10.5, MUTED, anchor="middle")
        lbl = ("今" if zh else "D0") if d == 0 else (("明" if zh else "D1") if d == 1 else (("后" if zh else "D2") if d == 2 else str(d)))
        body += text(f"{gx:.1f}", mb + 22, lbl, 12, MUTED, anchor="middle")
    lx, ly = mr - 168, mt + 4
    body += rect(lx, ly, 158, 34, PAPER, LINE)
    body += rect(lx + 12, ly + 11, 12, 12, GREEN, INK, 1)
    body += text(lx + 30, ly + 22, "新学" if zh else "New", 13, INK, 600)
    body += rect(lx + 84, ly + 11, 12, 12, BLUE, INK, 1)
    body += text(lx + 102, ly + 22, "复习" if zh else "Review", 13, INK, 600)
    return document(
        w,
        h,
        "未来 15 天负载预测示例" if zh else "Sample 15-day learning load",
        "示例统计图：未来 15 天每日预计新学与复习卡片数量。",
        body,
    )


def chart_cognition(lang: str) -> str:
    zh = lang == "zh"
    w, h = 920, 390
    body, (px, py, pw, ph) = _chart_frame(
        w,
        h,
        "MECARD / 30-DAY RATINGS",
        "认知情况：过去 30 天评级分布" if zh else "Cognition: ratings in the last 30 days",
        "正式复习中的四档评分比例（不含巩固与专项练习）" if zh else "Formal review rating breakdown (excluding relearning and practice)",
        INDIGO,
        zh,
    )
    ml, mr, mt, mb = px + 96, px + pw - 96, py + 28, py + ph - 44
    cw, ch = mr - ml, mb - mt
    rows = [
        ("认识" if zh else "Know", 45, GREEN),
        ("模糊" if zh else "Vague", 25, AMBER),
        ("忘记" if zh else "Forgot", 15, RED),
        ("熟知" if zh else "Familiar", 15, BLUE),
    ]
    xmax = 50
    for i in range(6):
        v = xmax * i / 5
        x = ml + v / xmax * cw
        body += path(f"M{x:.1f} {mt}V{mb}", LINE, 1, dash="3 3" if i > 0 else None)
        body += text(f"{x:.1f}", mb + 20, _fmt(v), 12, MUTED, anchor="middle")
    body += path(f"M{ml} {mt}V{mb}H{mr}", INK, 1.5)
    row_h = ch / len(rows)
    for i, (name, val, color) in enumerate(rows):
        cy = mt + i * row_h + row_h / 2
        bw = val / xmax * cw
        body += text(ml - 14, cy + 5, name, 15, INK, 700, anchor="end")
        body += rect(ml + 3, f"{cy - 12:.1f}", f"{bw:.1f}", 28, SHADOW)
        body += rect(ml, f"{cy - 15:.1f}", f"{bw:.1f}", 28, color, INK, 1.3)
        body += text(f"{ml + bw + 12:.1f}", cy + 5, f"{val} ({val}%)", 14, INK, 600)
    return document(
        w,
        h,
        "过去 30 天评级分布示例" if zh else "Sample 30-day rating distribution",
        "示例统计图：过去 30 天正式复习认识、模糊、忘记与熟知四档分布。",
        body,
    )


def outputs() -> dict[str, str]:
    return {
        "logo.svg": logo(),
        "badges/flutter.svg": badge("FLUTTER", "3.47", BLUE, "Flutter 3.47"),
        "badges/platform.svg": badge("PLATFORM", "ANDROID/WEB", SLATE, "Android 与 Web"),
        "badges/fsrs6.svg": badge("ALGORITHM", "FSRS-6", GREEN, "FSRS-6 间隔重复算法"),
        "badges/license.svg": badge("LICENSE", "MIT", INDIGO, "MIT 开源许可"),
        "overview.svg": overview(mobile=False, english=False),
        "overview-mobile.svg": overview(mobile=True, english=False),
        "overview-en.svg": overview(mobile=False, english=True),
        "overview-mobile-en.svg": overview(mobile=True, english=True),
        "charts/retention-curve-zh.svg": chart_curve("zh"),
        "charts/retention-curve-en.svg": chart_curve("en"),
        "charts/forecast-zh.svg": chart_forecast("zh"),
        "charts/forecast-en.svg": chart_forecast("en"),
        "charts/cognition-zh.svg": chart_cognition("zh"),
        "charts/cognition-en.svg": chart_cognition("en"),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--force", action="store_true", help="覆盖重新生成全部 README SVG 素材")
    mode.add_argument("--check", action="store_true", help="仅校验磁盘 SVG 与生成结果是否一致")
    args = parser.parse_args()
    generated = outputs()
    if args.check:
        stale = [
            name
            for name, value in generated.items()
            if not (OUT / name).is_file() or (OUT / name).read_text(encoding="utf-8") != value
        ]
        if stale:
            parser.exit(1, "SVGs out of sync: " + ", ".join(stale) + "\n")
        print(f"PASS: {len(generated)} SVGs match their generator")
        return
    existing = [name for name in generated if (OUT / name).exists()]
    if existing and not args.force:
        parser.exit(2, "Outputs exist; use --force to regenerate: " + ", ".join(existing) + "\n")
    for name, value in generated.items():
        target = OUT / name
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open("w" if args.force else "x", encoding="utf-8", newline="\n") as stream:
            stream.write(value)
        print(target.relative_to(ROOT))


if __name__ == "__main__":
    main()
