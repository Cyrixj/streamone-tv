"""Checks the unsigned iPhone IPA: identity, landscape only, arm64 device code, frameworks, and no signing files."""

import pathlib
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile


def run(*arguments):
    return subprocess.run(arguments, check=True, capture_output=True, text=True).stdout


def main(ipa):
    with tempfile.TemporaryDirectory() as folder, zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None, "damaged archive"
        archive.extractall(folder)
        app = pathlib.Path(folder) / "Payload/StreamNit.app"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        assert info["CFBundleIdentifier"] == "com.streamone.phone"
        assert info["CFBundleDisplayName"] == "StreamNit"
        assert info["UIDeviceFamily"] == [1, 2]
        assert set(info["UISupportedInterfaceOrientations"]) == {
            "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
        assert info["NSAppTransportSecurity"]["NSAllowsArbitraryLoads"] is True
        assert set(info["NSBonjourServices"]) == {"_googlecast._tcp", "_streamnit-tv._tcp"} and info["NSLocalNetworkUsageDescription"]
        assert info.get("CFBundleIcons"), "the icon is missing"
        assert (app / "Assets.car").stat().st_size > 0
        for name in ("Quicksand.ttf", "MobileVLCKit-COPYING.txt", "KSPlayer-LICENSE.txt", "FFmpegKit-LICENSE.txt",
                     "Frameworks/KSPlayer.framework/KSPlayer", "Frameworks/MobileVLCKit.framework/MobileVLCKit"):
            assert (app / name).is_file(), name
        assert list(app.rglob("KSPlayer_KSPlayer.bundle/default.metallib")), "the Metal player's shaders are missing"
        for name in ("StreamNit", "Frameworks/KSPlayer.framework/KSPlayer"):
            # Both VLC and KSPlayer bring FFmpeg, in different versions.
            wrong = [line for line in run("xcrun", "dyld_info", "-imports", str(app / name)).splitlines()
                     if "MobileVLCKit" in line and re.search(r"\b_(av|sws|swr)", line)]
            assert not wrong, (name, wrong[:5])
        imports = run("xcrun", "dyld_info", "-imports", str(app / "Frameworks/KSPlayer.framework/KSPlayer"))
        print("FFmpeg used by the Metal player:", sorted(set(re.findall(r"_av_find_best_stream.*", imports))) or "linked inside")
        secret = {".mobileprovision", ".provisionprofile", ".p12", ".p8", ".pem", ".cer", ".key"}
        assert not [path for path in app.rglob("*") if path.suffix.lower() in secret], "signing files found"
        images = 0
        for path in app.rglob("*"):
            if not path.is_file() or "Mach-O" not in run("file", "-b", str(path)):
                continue
            images += 1
            assert run("xcrun", "lipo", "-archs", str(path)).split() == ["arm64"], path.name
            commands = run("xcrun", "otool", "-l", str(path))
            platforms = set(re.findall(r"^\s*platform\s+(\d+)\s*$", commands, re.MULTILINE))
            assert platforms <= {"2"} and (platforms or "LC_VERSION_MIN_IPHONEOS" in commands), (path.name, platforms)
        print(f"Passed: {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']}, build {info.get('StreamNitCommit')}, "
              f"iOS {info['MinimumOSVersion']} or later, {images} arm64 device images, {pathlib.Path(ipa).stat().st_size} bytes")


main(sys.argv[1])
