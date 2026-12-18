#!/usr/bin/env python3
"""Checks that the text in STANDARD's screens follows the user's text size (Dynamic Type).

Text styles (StandardFont, .title2, ...) follow the text size. A font with a fixed point size
does not, unless the size comes from a @ScaledMetric. This check finds every fixed-size font in
the app's screens and fails unless
  - it styles an image (an SF Symbol icon), or
  - its size is a @ScaledMetric property of the same file, or
  - the line, or a comment line right above it, carries a `// fixed size:` comment that says why.
It also fails on `.dynamicTypeSize(...)`, which sets or limits the text size, a fixed-size `Font.custom` or a fixed-size
UIFont, unless marked the same way, and on a `StandardFont.metricLarge(size:)` call whose size
is not a @ScaledMetric.

Standby pages (Standby/) and widgets (ios/Widgets) are not checked: they are laid out for the
size of the screen or the widget, not for the text size.

It complements the Dynamic Type audit of the UI tests (ios/UITests/AccessibilityAuditTests.swift):
it needs no simulator, gives the same answer every run, and covers screens the audit's tour does
not open. Runs in CI and in scripts/check-ios.sh.

Usage: check-dynamic-type.py [repository root]
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent.parent)
SOURCES = [ROOT / "ios/App/Sources", ROOT / "ios/Packages/StandardKit/Sources"]
EXEMPT_DIRS = {"Standby"}
MARKER = "// fixed size:"

FIXED_FONT = re.compile(r"\.system\(\s*size:\s*([^,)]+)")
FIXED_CUSTOM = re.compile(r"\.custom\([^)]*fixedSize:")
FIXED_UIFONT = re.compile(r"UIFont\.(?:systemFont|boldSystemFont|italicSystemFont|monospacedDigitSystemFont|monospacedSystemFont)\(ofSize:|UIFont\(name:")
TYPE_LIMIT = re.compile(r"\.dynamicTypeSize\(")
METRIC_LARGE = re.compile(r"metricLarge\(size:\s*([^)]+)\)")
SCALED = re.compile(r"@ScaledMetric(?:\([^)]*\))?\s+(?:(?:private|fileprivate|internal|public)\s+)?var\s+(\w+)")
SUBJECT = re.compile(r"\b(Image|Text|Label|TextField|Button|Toggle)\(")
IDENTIFIER = re.compile(r"[A-Za-z_]\w*")


def subject(lines: list[str], index: int, column: int) -> str:
    """The view a modifier at lines[index][column] applies to: the last view named before it on
    the line, else the start of the modifier chain the line continues."""
    before = SUBJECT.findall(lines[index][:column])
    if before:
        return before[-1]
    i = index
    while i > 0 and lines[i].lstrip().startswith("."):
        i -= 1
    found = SUBJECT.findall(lines[i]) if i != index else []
    return found[0] if found else ""


def without_comment(line: str) -> str:
    """The line without a trailing `//` comment (one outside a string literal)."""
    in_string = False
    i = 0
    while i < len(line):
        if in_string and line[i] == "\\":
            i += 2
            continue
        if line[i] == '"':
            in_string = not in_string
        elif not in_string and line.startswith("//", i):
            return line[:i]
        i += 1
    return line


def marked(lines: list[str], index: int) -> bool:
    above = lines[index - 1].strip() if index > 0 else ""
    return MARKER in lines[index] or (above.startswith("//") and MARKER in above)


def scaled(expression: str, metrics: set[str]) -> bool:
    name = IDENTIFIER.search(expression)
    return bool(name) and name.group(0) in metrics


def main() -> int:
    problems: list[str] = []
    counts = {"icons": 0, "scaled": 0, "marked": 0, "files": 0}
    for source in SOURCES:
        for path in sorted(source.rglob("*.swift")):
            if EXEMPT_DIRS.intersection(path.relative_to(source).parts):
                continue
            counts["files"] += 1
            text = path.read_text(encoding="utf-8")
            lines = text.splitlines()
            metrics = set(SCALED.findall(text))
            where = path.relative_to(ROOT)
            for i, line in enumerate(lines):
                code = without_comment(line)
                for match in FIXED_FONT.finditer(code):
                    if subject(lines, i, match.start()) == "Image":
                        counts["icons"] += 1
                    elif scaled(match.group(1), metrics):
                        counts["scaled"] += 1
                    elif marked(lines, i):
                        counts["marked"] += 1
                    else:
                        problems.append(f"{where}:{i + 1}: fixed-size font on text; use a text style or a @ScaledMetric size")
                for match in ([] if "func metricLarge" in code else METRIC_LARGE.finditer(code)):
                    if not scaled(match.group(1), metrics):
                        problems.append(f"{where}:{i + 1}: metricLarge(size:) needs a @ScaledMetric size")
                for pattern, message in ((FIXED_CUSTOM, "fixed-size custom font"),
                                         (FIXED_UIFONT, "fixed-size UIFont; use UIFont.preferredFont or UIFontMetrics"),
                                         (TYPE_LIMIT, "sets or limits the Dynamic Type size")):
                    if pattern.search(code):
                        if marked(lines, i):
                            counts["marked"] += 1
                        else:
                            problems.append(f"{where}:{i + 1}: {message}")
    for problem in problems:
        print(problem)
    if problems:
        print(f"Dynamic Type: {len(problems)} problem(s). Mark a deliberate fixed size with `{MARKER} <why>`.")
        return 1
    print(f"Dynamic Type: OK ({counts['files']} files; fixed sizes: {counts['icons']} icons, "
          f"{counts['scaled']} @ScaledMetric, {counts['marked']} marked)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
