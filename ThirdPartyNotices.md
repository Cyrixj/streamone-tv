# Third-party notices

StreamOneTV uses VideoLAN TVVLCKit 3.7.2 and libVLC as a secondary playback engine. The official binary is downloaded by `scripts/setup-tvvlckit.sh` and checked against the pinned SHA-256. Its LGPL license is included in the app as `TVVLCKit-COPYING.txt`.

TVVLCKit is distributed under LGPL 2.1 or later. The library remains a separate, replaceable dynamic framework. VideoLAN publishes its [VLCKit source](https://github.com/videolan/vlckit), [libVLC source](https://code.videolan.org/videolan/vlc) and [build instructions](https://github.com/videolan/vlckit/blob/master/README.md). The [official release archive](https://download.videolan.org/cocoapods/prod/TVVLCKit-3.7.2-3e42ae47-79128878.tar.xz) contains the license. Consult VideoLAN's source and dependency notices for the precise components and their licenses when distributing a modified build.

The app's own code does not modify the framework. Users may replace the dynamic framework with a compatible build. Any restrictions in the app's terms do not prohibit reverse engineering for debugging modifications to the LGPL components.

## Metal player

Device builds include [KSPlayer](https://github.com/kingslay/KSPlayer) at commit `bc29aaf` and libraries from [FFmpegKit](https://github.com/kingslay/FFmpegKit) 9.0.2, which package FFmpeg, libplacebo, FriBidi and ZVBI. `scripts/setup-metal-player.sh` downloads them at pinned commits. Both are used under the GNU General Public License version 3. The licenses are included in the app as `KSPlayer-LICENSE.txt` and `FFmpegKit-LICENSE.txt`.

Distributing a build that contains KSPlayer brings GPL obligations for the whole app, including its source code. KSPlayer's author also sells other licenses. Settle this before any public release.

## LG webOS app

`StreamNitWebOS` includes [hls.js](https://github.com/video-dev/hls.js) 1.7.5 under the Apache License 2.0 (`app/lib/hls-LICENSE.txt`) and the Quicksand font under the SIL Open Font License (`app/fonts/Quicksand-OFL.txt`).
