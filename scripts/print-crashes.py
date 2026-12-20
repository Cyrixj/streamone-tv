"""Prints the crashed thread of each crash report below the given folders."""
import json, pathlib, sys

seen = set()
for folder in sys.argv[1:]:
    for path in sorted(pathlib.Path(folder).expanduser().rglob("*.ips")):
        try:
            head, body = path.read_text().split("\n", 1)
            head, report = json.loads(head), json.loads(body)
        except (ValueError, OSError):
            continue
        if "streamone" not in str(head.get("bundleID")) or head.get("incident_id") in seen:
            continue
        seen.add(head.get("incident_id"))
        images = report.get("usedImages", [])
        print("CRASH", head.get("timestamp"), json.dumps(report.get("exception")), json.dumps(report.get("termination")))
        print("CRASH", json.dumps(report.get("asi")))
        for thread in [{"frames": report.get("lastExceptionBacktrace", []), "queue": "exception"}] + report.get("threads", []):
            frames = thread.get("frames", [])
            if not frames or not (thread.get("triggered") or thread.get("queue") in ("exception", "com.apple.main-thread")):
                continue
            print("CRASH thread", thread.get("name"), thread.get("queue"), "crashed" if thread.get("triggered") else "")
            for frame in frames[:45]:
                image = images[frame["imageIndex"]].get("name") if frame.get("imageIndex", -1) < len(images) else "?"
                print("  ", image, frame.get("symbol", hex(frame.get("imageOffset", 0))), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
