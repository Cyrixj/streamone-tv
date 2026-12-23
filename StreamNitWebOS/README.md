# StreamNit for LG TV

A packaged web app for LG webOS TVs from 2018 (webOS 4) on. It has the layout, themes and rules of the Apple TV app, written in plain JavaScript without a build step.

| Area | File in `app/js/` |
| --- | --- |
| Remote control focus and the virtual list | `focus.js` |
| Provider API, M3U link login, stream addresses | `api.js` |
| Library, hidden groups, guide requests | `library.js` |
| Logos and their colors | `tiles.js` |
| Playback (`Engine`) and the fullscreen player (`Player`) | `player.js` |
| Pages | `screens.js` |
| Start, menu, keys, pointer, background | `app.js` |
| Settings, favorites, history | `store.js` |

## Build and test

```
npm install
npm run check     # syntax that a 2018 TV understands
npm run media     # test pictures, needs FFmpeg
npm run test      # drives the app with remote control keys in Chrome
npm run package   # build/com.streamnit.tv_<version>_all.ipk
```

`ELECTRON=<path to electron> node test/run.js 8099 <folder>` runs the same tests in the browser version of an LG TV: Electron 1.4 has Chrome 53 (2018 and 2019), 3.1 has 66, 7.3 has 78, 11 has 87 (2022), 15 has 94 (2023), 22 has 108 (2024).

The version is in `app/appinfo.json` and in `App.version`. `test/provider.js` is a pretend provider. No account is needed.

## Install on the TV

1. On the TV, install LG's Developer Mode app, sign in with an LG developer account, and turn on Dev Mode Status and Key Server.
2. On Windows, add the TV in webOS Dev Manager with its IP address and passphrase.
3. Apps, Install, choose the `.ipk`.

## Design and movement

- The pages follow the iPhone app's full-screen design: a menu at the left that opens to names, a picture behind everything (`Scene`), large text about the focused title (`Hero`), and groups in a drawer that Left opens (`browser`). A channel goes on behind the lists after Back (`Player.behind`) until another part of the app opens.
- Move only with `transform` and `opacity`. The highlight is one element that glides (`VList.glide`), so rows do not change their size.
- A held key runs one long, even movement (`Focus.hold`, `VList.cruise`) instead of one for each row.
- `ListReader` reads large lists in a worker. Pictures of The Movie Database are loaded in a size that fits.
- `node test/speed.js 8099` measures all this on a processor slowed down six times.

## Rules

- Do not use syntax or CSS newer than Chrome 53: no `async`, object spread, `?.`, flex `gap`, CSS grid or blur.
- Close a stream before the next one opens. `Engine.release` replaces the video element for that reason.
- Live TV tries the TV's player with HLS, the TV's player with a transport stream, then hls.js. The one that worked is remembered for each channel.
- LG has no Keychain. The remembered login is in the app's own storage on the TV and is not encrypted.
