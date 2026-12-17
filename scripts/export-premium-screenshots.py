"""Export only named StreamOneTV interface screenshots from xcresult attachments."""

import argparse
import json
import pathlib
import re
import shutil


def export(source, destination):
    manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
    destination.mkdir(parents=True, exist_ok=True)
    names = (
        "Home|LiveTVCategoryFocus|LiveTVPlayingPreview|LiveTV|FavoriteChannels|ChannelSidebarFocus|ChannelSidebar|"
        "FullscreenPlayback|PlaybackControls|PlaybackDiagnostics|PlaybackError|Movies|MovieDetails|Series|SeriesDetails|TVGuide|SearchKeyboard|"
        "SearchResults|Search|Settings|ThemeSelection|Login"
    )
    pattern = re.compile(r"StreamOneTV-((?:(?:StreamNit|Cinematic|Adaptive)-)?(?:" + names + r"))(?=[^A-Za-z]|$)")
    root = source.resolve()
    count = 0
    for test in manifest:
        for attachment in test.get("attachments", []):
            match = pattern.search(attachment.get("suggestedHumanReadableName", ""))
            if not match:
                continue
            file = (source / attachment.get("exportedFileName", "")).resolve()
            if file.parent != root or file.suffix.lower() != ".png" or not file.is_file():
                continue
            shutil.copyfile(file, destination / (match.group(1) + ".png"))
            count += 1
    print(f"Exported {count} named interface screenshots.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=pathlib.Path)
    parser.add_argument("destination", type=pathlib.Path)
    args = parser.parse_args()
    export(args.source, args.destination)
