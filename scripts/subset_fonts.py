#!/usr/bin/env python3
"""Subset SarasaUiSC TrueType fonts for Meridian.

Keeps ASCII/Latin-1/punctuation/symbol/box-drawing/CJK-symbol/fullwidth ranges,
all 6,763 GB2312 Level 1 + Level 2 hanzi, curated Traditional Chinese / node
naming characters, common status/arrow glyphs, and every non-ASCII character
found across ``lib/**/*.dart`` and ``test/**/*.dart``.

Preserves TrueType hinting, OpenType layout features (including ``tnum`` for
``FontFeature.tabularFigures()``), name records, and deterministic metadata.
"""

from __future__ import annotations

import argparse
import os
import sys
import tempfile
from pathlib import Path
from typing import Iterable

from fontTools import subset
from fontTools.ttLib import TTFont

FONT_FILENAMES = (
    "SarasaUiSC-Regular.ttf",
    "SarasaUiSC-SemiBold.ttf",
    "SarasaUiSC-Bold.ttf",
)

UNICODE_RANGES: tuple[tuple[int, int], ...] = (
    (0x0020, 0x007E),  # ASCII
    (0x00A0, 0x00FF),  # Latin-1 Supplement
    (0x2000, 0x206F),  # General Punctuation
    (0x20A0, 0x20CF),  # Currency Symbols
    (0x2100, 0x21FF),  # Letterlike & Arrows
    (0x2200, 0x22FF),  # Mathematical Operators
    (0x2500, 0x25FF),  # Box Drawing / Block Elements / Geometric Shapes
    (0x3000, 0x303F),  # CJK Symbols and Punctuation
    (0xFF00, 0xFFEF),  # Halfwidth and Fullwidth Forms
)

CURATED_NODE_CHARS = (
    "香港臺灣台灣澳門東京大阪名古屋福岡新加坡韓國首爾仁川美國洛杉磯聖何塞西雅圖紐約"
    "芝加哥達拉斯英國倫敦德國法蘭克福法國巴黎荷蘭阿姆斯特丹加拿大溫哥華多倫多澳大利亞"
    "悉尼墨爾本俄羅斯莫斯科印度孟買土耳其伊斯坦布爾巴西阿根廷越南泰國馬來西亞菲律賓印尼"
    "倍率專線高速直連節點集群中轉原生家寬商寬流媒體解鎖遊戲低延遲自動選擇故障轉移負載"
    "均衡內核訂閱規則分流"
)

COMMON_SYMBOL_CHARS = "•·—–…→←↑↓↔✓✗×÷±≈≠≤≥∞°′″「」『』【】《》（）、，。：；？！“”‘’"


def generate_gb2312_hanzi() -> set[int]:
    """Return codepoints for all 6,763 GB2312 Level 1 + Level 2 Chinese characters."""
    codepoints: set[int] = set()
    for high in range(0xB0, 0xF8):
        for low in range(0xA1, 0xFF):
            try:
                char = bytes((high, low)).decode("gb2312")
            except UnicodeDecodeError:
                continue
            codepoints.add(ord(char))
    return codepoints


def scan_non_ascii_chars(dirs: Iterable[Path]) -> set[int]:
    """Collect all non-ASCII codepoints found in ``*.dart`` files under ``dirs``."""
    codepoints: set[int] = set()
    for directory in dirs:
        if not directory.is_dir():
            continue
        for dart_file in directory.rglob("*.dart"):
            text = dart_file.read_text(encoding="utf-8")
            for ch in text:
                cp = ord(ch)
                if cp > 0x7F and not (0xD800 <= cp <= 0xDFFF):
                    codepoints.add(cp)
    return codepoints


def build_keep_codepoints(repo_root: Path) -> tuple[set[int], dict[str, int]]:
    """Build the complete target Unicode codepoint set and breakdown stats."""
    range_cps: set[int] = set()
    for start, end in UNICODE_RANGES:
        range_cps.update(range(start, end + 1))

    gb2312_cps = generate_gb2312_hanzi()
    lib_cps = scan_non_ascii_chars((repo_root / "lib",))
    test_cps = scan_non_ascii_chars((repo_root / "test",))
    curated_cps = {ord(ch) for ch in CURATED_NODE_CHARS}
    symbol_cps = {ord(ch) for ch in COMMON_SYMBOL_CHARS}

    all_cps = range_cps | gb2312_cps | lib_cps | test_cps | curated_cps | symbol_cps
    stats = {
        "ranges": len(range_cps),
        "gb2312": len(gb2312_cps),
        "lib_non_ascii": len(lib_cps),
        "test_non_ascii": len(test_cps),
        "curated_node": len(curated_cps),
        "common_symbols": len(symbol_cps),
        "total_unique": len(all_cps),
    }
    return all_cps, stats


def build_subset_options() -> subset.Options:
    """Create deterministic fontTools subsetter options preserving hinting and tnum."""
    options = subset.Options()
    options.hinting = True
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.name_legacy = True
    options.name_languages = ["*"]
    options.glyph_names = False
    options.notdef_glyph = True
    options.notdef_outline = True
    options.recalc_bounds = True
    options.recalc_timestamp = False
    options.ignore_missing_unicodes = True
    return options


def get_gsub_features(font: TTFont) -> set[str]:
    """Return all OpenType feature tags declared in the font's GSUB table."""
    if "GSUB" not in font:
        return set()
    feature_list = font["GSUB"].table.FeatureList
    if feature_list is None:
        return set()
    return {record.FeatureTag for record in feature_list.FeatureRecord}


def verify_truetype_header(path: Path) -> None:
    """Ensure the output file starts with the TrueType sfnt signature."""
    with path.open("rb") as fh:
        header = fh.read(4)
    if header != b"\x00\x01\x00\x00":
        raise ValueError(f"{path} is not a TrueType font (header={header!r})")


def subset_font_file(
    src_path: Path,
    dst_path: Path,
    keep_cps: set[int],
    lib_non_ascii_cps: set[int],
    options: subset.Options,
) -> dict[str, object]:
    """Subset a single TTF safely via a temp file and verify invariants."""
    before_bytes = src_path.stat().st_size

    with TTFont(str(src_path)) as orig_font:
        before_glyphs = orig_font["maxp"].numGlyphs
        orig_cmap = orig_font.getBestCmap() or {}
        orig_features = get_gsub_features(orig_font)
        orig_has_tnum = "tnum" in orig_features
        expected_lib_cps = {cp for cp in lib_non_ascii_cps if cp in orig_cmap}

        subsetter = subset.Subsetter(options=options)
        subsetter.populate(unicodes=keep_cps)
        subsetter.subset(orig_font)

        dst_path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(
            prefix=f".{dst_path.stem}.",
            suffix=".tmp.ttf",
            dir=str(dst_path.parent),
        )
        os.close(fd)
        tmp_path = Path(tmp_name)
        try:
            orig_font.save(str(tmp_path))
        except BaseException:
            tmp_path.unlink(missing_ok=True)
            raise

    try:
        verify_truetype_header(tmp_path)
        with TTFont(str(tmp_path)) as new_font:
            after_glyphs = new_font["maxp"].numGlyphs
            new_cmap = new_font.getBestCmap() or {}
            new_features = get_gsub_features(new_font)
            after_has_tnum = "tnum" in new_features

            missing_lib_cps = sorted(cp for cp in expected_lib_cps if cp not in new_cmap)
            if missing_lib_cps:
                sample = "".join(chr(cp) for cp in missing_lib_cps[:20])
                raise RuntimeError(
                    f"{src_path.name}: missing {len(missing_lib_cps)} lib/ codepoints "
                    f"after subsetting (sample: {sample!r})"
                )
            if orig_has_tnum and not after_has_tnum:
                raise RuntimeError(f"{src_path.name}: GSUB 'tnum' feature was dropped!")

        after_bytes = tmp_path.stat().st_size
        os.replace(tmp_path, dst_path)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise

    return {
        "name": src_path.name,
        "before_bytes": before_bytes,
        "after_bytes": after_bytes,
        "before_glyphs": before_glyphs,
        "after_glyphs": after_glyphs,
        "orig_has_tnum": orig_has_tnum,
        "after_has_tnum": after_has_tnum,
        "expected_lib_cps": len(expected_lib_cps),
        "missing_lib_cps": 0,
    }


def format_mb(num_bytes: int) -> str:
    return f"{num_bytes / (1024 * 1024):.2f} MB"


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    default_repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Subset SarasaUiSC fonts to GB2312 + repo/node glyphs."
    )
    parser.add_argument(
        "--source-dir",
        type=Path,
        default=default_repo_root / "assets" / "fonts",
        help="Directory containing source SarasaUiSC-*.ttf files (default: assets/fonts).",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=None,
        help="Directory for subsetted fonts (default: same as --source-dir, in-place).",
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=default_repo_root,
        help="Repository root used to scan lib/ and test/ for non-ASCII chars.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    source_dir: Path = args.source_dir.resolve()
    output_dir: Path = (args.output_dir or args.source_dir).resolve()
    repo_root: Path = args.repo_root.resolve()

    keep_cps, stats = build_keep_codepoints(repo_root)
    lib_non_ascii_cps = scan_non_ascii_chars((repo_root / "lib",))

    print("Target codepoint breakdown:")
    for key, value in stats.items():
        print(f"  {key}: {value}")
    if stats["gb2312"] != 6763:
        print(
            f"Warning: expected 6763 GB2312 hanzi, generated {stats['gb2312']}",
            file=sys.stderr,
        )

    options = build_subset_options()
    results: list[dict[str, object]] = []
    for filename in FONT_FILENAMES:
        src = source_dir / filename
        dst = output_dir / filename
        if not src.is_file():
            print(f"Error: source font not found: {src}", file=sys.stderr)
            return 1
        print(f"Subsetting {filename}...")
        res = subset_font_file(src, dst, keep_cps, lib_non_ascii_cps, options)
        results.append(res)

    total_before = sum(int(r["before_bytes"]) for r in results)
    total_after = sum(int(r["after_bytes"]) for r in results)
    total_reduction = (1.0 - total_after / total_before) * 100.0 if total_before else 0.0

    print("\nSummary:")
    for r in results:
        b = int(r["before_bytes"])
        a = int(r["after_bytes"])
        pct = (1.0 - a / b) * 100.0 if b else 0.0
        print(
            f"  {r['name']}: {format_mb(b)} ({b:,} B) -> {format_mb(a)} ({a:,} B) "
            f"[-{pct:.1f}%] | glyphs {r['before_glyphs']} -> {r['after_glyphs']} | "
            f"tnum {r['orig_has_tnum']} -> {r['after_has_tnum']} | "
            f"lib_cps {r['expected_lib_cps']} OK (missing {r['missing_lib_cps']})"
        )
    print(
        f"  TOTAL: {format_mb(total_before)} ({total_before:,} B) -> "
        f"{format_mb(total_after)} ({total_after:,} B) [-{total_reduction:.1f}%]"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
