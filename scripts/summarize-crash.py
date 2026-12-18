#!/usr/bin/env python3
"""Prints the essentials of iOS crash reports (.ips) found under the given directory:
exception, termination reason, application-specific info and the crashing frames."""
import json
import pathlib
import sys


def frames(report, frame_list, limit=25):
    images = report.get("usedImages", [])
    lines = []
    for frame in frame_list[:limit]:
        index = frame.get("imageIndex")
        image = images[index].get("name", "?") if index is not None and index < len(images) else "?"
        symbol = frame.get("symbol", "0x%x" % frame.get("imageOffset", 0))
        location = ""
        if "sourceFile" in frame:
            location = " (%s:%s)" % (frame["sourceFile"], frame.get("sourceLine", "?"))
        lines.append("    %-28s %s%s" % (image, symbol, location))
    return lines


def summarize(path):
    text = path.read_text(errors="replace")
    header, _, body = text.partition("\n")
    report = json.loads(body)
    print("=== %s (%s)" % (path.name, json.loads(header).get("app_name", "?")))
    for key in ("exception", "termination", "asi", "ktriageinfo"):
        if key in report:
            print("%s: %s" % (key, json.dumps(report[key])[:2000]))
    if report.get("lastExceptionBacktrace"):
        print("last exception backtrace:")
        print("\n".join(frames(report, report["lastExceptionBacktrace"])))
    threads = report.get("threads", [])
    faulting = report.get("faultingThread")
    if faulting is not None and faulting < len(threads):
        print("crashed thread %d:" % faulting)
        print("\n".join(frames(report, threads[faulting].get("frames", []))))


for path in sorted(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").rglob("*.ips")):
    try:
        summarize(path)
    except Exception as error:  # a malformed report must not hide the others
        print("could not read %s: %s" % (path, error))
