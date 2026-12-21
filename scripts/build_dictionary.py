#!/usr/bin/env python3
"""
Clean CC-CEDICT into a compact, modern, low-noise Chinese -> English TSV dictionary
for SubType's L1 (<5ms offline) word-level lookup.

Output format (shared/dictionary.tsv):
    simplified<TAB>gloss
"""

import gzip
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INPUT_GZ = ROOT / "scripts" / "cedict.txt.gz"
OUTPUT_TSV = ROOT / "shared" / "dictionary.tsv"

LINE_RE = re.compile(r"^(\S+)\s+(\S+)\s+\[([^\]]+)\]\s+/(.+)/\s*$")
PAREN_RE = re.compile(r"\([^)]*\)")
BRACKET_RE = re.compile(r"\[[^\]]*\]")

SKIP_PREFIXES = (
    "surname ",
    "variant of ",
    "old variant of ",
    "erhua variant of ",
    "archaic variant of ",
    "Japanese variant of ",
    "see ",
    "see also ",
    "abbr. for ",
    "abbr. to ",
    "CL:",
    "also written ",
    "also pr. ",
    "used in ",
    "mythological ",
    "radical ",
    "Kangxi radical",
    "Taiwan pr.",
    "classifier for ",
    "(Tw)",
    "(dialect)",
    "(archaic)",
    "(literary)",
    "(old)",
    "(coll.)",
    "(slang)",
    "(fig.)",
)

BAD_SUBSTRINGS = (
    "surname",
    "county in ",
    "district in ",
    "prefecture in ",
    "province in ",
    "city in ",
    "town in ",
    "river in ",
    "mountain in ",
    "dynasty",
    "emperor",
    "variant of",
    "Kangxi",
    "Taiwan pr.",
    "pinyin",
    "trigram",
    "hexagram",
    "Japanese ",
    "Korean ",
    "Mongolian ",
    "Tibetan ",
    "Uighur",
    "Buddhist",
    "Taoist",
    "Confucian",
)

CJK_ONLY_RE = re.compile(r"^[\u4e00-\u9fff]+$")


def clean_definition(raw: str) -> str:
    s = raw.strip()
    if not s:
        return ""
    for bad in BAD_SUBSTRINGS:
        if bad.lower() in s.lower():
            return ""
    # Strip parenthetical notes like (fig.), (coll.), (loanword), (Tw)
    s = PAREN_RE.sub("", s)
    s = BRACKET_RE.sub("", s)
    s = re.sub(r"\s+", " ", s).strip(" ;,.-")
    if not s:
        return ""
    low = s.lower()
    for p in SKIP_PREFIXES:
        if low.startswith(p.lower()):
            return ""
    # Remove literal "lit." explanations
    if low.startswith("lit.") or "lit. " in low:
        return ""
    # Keep short, crisp glosses (skip encyclopedia essays)
    if len(s) > 42 or len(s.split()) > 6:
        return ""
    # Skip entries containing Chinese chars inside English gloss
    if re.search(r"[\u4e00-\u9fff]", s):
        return ""
    # Skip entries that look like pure capitalized proper nouns (except acronyms like AI/CEO/CPU)
    if s[0].isupper() and not s.isupper() and len(s.split()) <= 2:
        # Allow common valid capitalized English words like Internet/English/Monday
        common_cap = {
            "English", "Chinese", "Internet", "Monday", "Tuesday", "Wednesday",
            "Thursday", "Friday", "Saturday", "Sunday", "January", "February",
            "March", "April", "May", "June", "July", "August", "September",
            "October", "November", "December", "Christmas", "Easter", "Python",
            "Java", "Linux", "Windows", "Apple", "Google", "Excel", "Word",
        }
        if s.split()[0] not in common_cap:
            return ""
    return s


def pick_glosses(defs_str: str) -> list[str]:
    parts = defs_str.split("/")
    cleaned = []
    seen_lower = set()
    for part in parts:
        c = clean_definition(part)
        if not c:
            continue
        # Normalize duplicate "to X" vs "X"
        norm = re.sub(r"^to\s+", "", c.lower())
        if norm in seen_lower:
            continue
        seen_lower.add(norm)
        cleaned.append(c)
        if len(cleaned) >= 2:
            break
    return cleaned


def main() -> None:
    entries: dict[str, list[str]] = {}

    with gzip.open(INPUT_GZ, "rt", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            m = LINE_RE.match(line)
            if not m:
                continue
            _trad, simp, pinyin, defs_str = m.groups()

            # Focus on 2-6 char Chinese words/idioms (1-char words are mostly noisy in typing)
            if not (2 <= len(simp) <= 6):
                continue
            if not CJK_ONLY_RE.match(simp):
                continue
            # Skip proper noun entries where pinyin starts with uppercase
            if pinyin and pinyin[0].isupper():
                continue

            glosses = pick_glosses(defs_str)
            if not glosses:
                continue

            if simp not in entries:
                entries[simp] = glosses
            else:
                # Merge up to 2 concise meanings
                existing_norm = {re.sub(r"^to\s+", "", g.lower()) for g in entries[simp]}
                for g in glosses:
                    if len(entries[simp]) >= 2:
                        break
                    gn = re.sub(r"^to\s+", "", g.lower())
                    if gn not in existing_norm:
                        entries[simp].append(g)
                        existing_norm.add(gn)

    # Curated overrides for super-common modern tech/work/daily words where CC-CEDICT is stiff
    overrides = {
        "妥协": ["compromise"],
        "瓶颈": ["bottleneck"],
        "复盘": ["retrospective", "review"],
        "对齐": ["align", "sync up"],
        "落地": ["ship", "execute"],
        "兜底": ["have it covered", "take ownership"],
        "抓手": ["leverage", "key driver"],
        "闭环": ["close the loop"],
        "赋能": ["empower"],
        "迭代": ["iterate"],
        "重构": ["refactor"],
        "排期": ["schedule", "timeline"],
        "上线": ["launch", "go live"],
        "回滚": ["roll back"],
        "兼容": ["compatible"],
        "卡顿": ["lag", "stutter"],
        "崩溃": ["crash"],
        "闪退": ["crash on launch"],
        "白屏": ["blank screen"],
        "报错": ["throw an error"],
        "调试": ["debug"],
        "部署": ["deploy"],
        "架构": ["architecture"],
        "需求": ["requirement"],
        "原型": ["prototype"],
        "体验": ["experience"],
        "反馈": ["feedback"],
        "效率": ["efficiency"],
        "优先级": ["priority"],
        "里程碑": ["milestone"],
        "截止": ["deadline"],
        "延期": ["delay", "push back"],
        "加急": ["urgent", "expedite"],
        "同步": ["sync up"],
        "沟通": ["communicate"],
        "确认": ["confirm"],
        "审批": ["approve"],
        "报销": ["reimburse"],
        "加班": ["work overtime"],
        "调休": ["comp time"],
        "请假": ["take time off"],
        "出差": ["business trip"],
        "摸鱼": ["slack off"],
        "内卷": ["rat race", "burnout culture"],
        "躺平": ["lie flat", "coast"],
        "离谱": ["ridiculous", "absurd"],
        "抽象": ["surreal", "unhinged"],
        "破防": ["hit a nerve", "lose it"],
        "上头": ["hooked", "carried away"],
        "下头": ["turn-off"],
        "种草": ["tempted to buy"],
        "拔草": ["talked out of it"],
        "踩坑": ["hit a snag", "learn the hard way"],
        "避坑": ["avoid pitfalls"],
        "靠谱": ["reliable", "solid"],
        "不靠谱": ["unreliable", "flaky"],
        "纠结": ["torn", "overthinking"],
        "焦虑": ["anxious"],
        "崩溃": ["overwhelmed", "crash"],
        "划算": ["worth it", "good deal"],
        "性价比": ["value for money"],
        "外卖": ["takeout", "delivery"],
        "拼单": ["split an order"],
        "团建": ["team building"],
        "聚餐": ["team dinner", "get-together"],
        "通勤": ["commute"],
        "堵车": ["stuck in traffic"],
        "熬夜": ["stay up late"],
        "失眠": ["insomnia"],
        "健身": ["work out"],
        "减肥": ["lose weight"],
        "打卡": ["check in"],
        "习惯": ["habit"],
        "专注": ["focus"],
        "心流": ["flow state"],
        "灵感": ["inspiration"],
        "创意": ["creativity"],
        "思路": ["train of thought"],
        "逻辑": ["logic"],
        "细节": ["detail"],
        "核心": ["core"],
        "本质": ["essence"],
        "前提": ["premise"],
        "假设": ["assumption"],
        "结论": ["conclusion"],
        "方案": ["proposal", "solution"],
        "策略": ["strategy"],
        "趋势": ["trend"],
        "机会": ["opportunity"],
        "风险": ["risk"],
        "成本": ["cost"],
        "收益": ["return", "upside"],
        "预算": ["budget"],
        "资源": ["resource"],
        "权限": ["permission"],
        "隐私": ["privacy"],
        "安全": ["security"],
        "加密": ["encrypt"],
        "离线": ["offline"],
        "延迟": ["latency"],
        "流畅": ["smooth"],
        "优雅": ["elegant"],
        "克制": ["restrained", "minimal"],
        "沉浸": ["immersive"],
    }
    for k, v in overrides.items():
        entries[k] = v

    OUTPUT_TSV.parent.mkdir(parents=True, exist_ok=True)
    with open(OUTPUT_TSV, "w", encoding="utf-8") as out:
        for word in sorted(entries.keys()):
            gloss = " · ".join(entries[word])
            out.write(f"{word}\t{gloss}\n")

    print(f"Wrote {len(entries)} cleaned dictionary entries to {OUTPUT_TSV}")


if __name__ == "__main__":
    main()
