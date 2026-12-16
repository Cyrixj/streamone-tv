# StreamOne TV Development Status

## Baseline and recovery

- Starting branch: `main`
- Last known clean and remotely synchronized commit: `beb0d06785a9dfa34e80747726866731953e00f5`
- A local archive of that tracked commit was created before implementation.
- Bundle identifier remains `com.streamone.tv`; deployment target remains tvOS 16.0.
- Existing simulator, UI-test, and unsigned physical-device IPA workflows are retained.

## Current work

### Phase A: live-library responsiveness

- Replacing per-row JSON serialization with one-pass `JSONDecoder` decoding that skips malformed rows.
- Adding an indexed channel library for category, favourite, and debounced accent-insensitive search queries.
- Moving index construction off the main actor.
- Adding bounded, downsampled logo loading and a cost-limited in-memory image cache.
- Reducing card density, allowing longer channel/category names, and softening focus styling.
- Persisting favourites under a hashed provider-account scope with an explicit clear action.
- Adding generated 1,000, 10,000, and 30,000 channel fixtures, 300 categories, and XCTest clock/memory measurements.
- Status: code and generated tests are in place; Xcode and tvOS tools are unavailable on the current Windows host. GitHub Actions must compile and run the tests before these changes are considered verified.

### Phase B: playback

- Added an AVPlayer-backed engine interface, full-screen player view, fixed non-sensitive playback errors, stall detection, bounded retry backoff, resource cleanup, and retry/state/cleanup tests.
- Added previous/next channel navigation within the selected live list and automatic next-episode playback across a selected series' seasons.
- Added audio and subtitle selection when tracks are advertised, with account-scoped saved track preferences.
- Xtream live stream URLs use direct source URLs where supplied and otherwise a device stream path. Credentials stay in memory and are not included in app error text.
- Evaluated VideoLAN's [VLCKit tvOS support](https://github.com/videolan/vlckit): its documentation lists `TVVLCKit` for tvOS and an LGPLv2.1-or-later license. The current repository also exposes an unstable 4.0 binary Swift package. It was not integrated because this Windows host cannot verify device/simulator slices, package signing, binary size, or the unsigned IPA workflow. Revisit on macOS before adding a playback dependency.
- Status: source and unit tests added; no authorized provider stream was available for playback testing.

### Phases C–E: VOD, series, and EPG

- Added Xtream VOD category/stream/info requests, movie cards/details, runtime, release, rating, genre, director/cast metadata, and movie playback paths.
- Added series category/stream requests, on-demand series detail and episode parsing for dictionary and flat-array responses, season selection, episode playback with next-episode continuation, watched indicators, and series favourites.
- Added a short-EPG fetch on selected channels, a bounded 20-channel programme cache, and a native now/next guide tab. EPG loads only for the selected channel.
- Added fixture tests for alternate response fields, inconsistent series season formats, and EPG timestamps.
- Status: simulator and provider playback remain unverified; no real IPTV credentials or stream was used.

### Phases F–G: persistent data and global search

- Live, movie, and series favourites, playback progress, recent live channels, movie/episode history, audio/subtitle preferences, last category choices, and recent searches are scoped to the hashed provider account.
- Added Continue Watching and Recently Watched shelves, resume behavior, recently watched live channels, episode watched markers, and a clear-account-data action that leaves Keychain credentials intact.
- Added debounced accent-insensitive global search across Live TV, VOD, and series with type/category filters and account-scoped recent searches. Large-library result/index construction now runs off the main actor.
- Status: these features are implemented but still need Actions verification. The brief explicitly allows a stable now/next EPG if the full time-grid guide is not reliable overnight; XMLTV and the full time-grid remain future work.
- No provider credentials or copyrighted streams are used by the added tests.

## Verification and limitations

- GitHub Actions was started for commit `d10815406cc50cb468f4df636959b4836480e849`. The [simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/49702587956) failed at destination discovery because the runner had only a generic tvOS Simulator placeholder and no installed tvOS simulator runtime. The [device IPA run](https://github.com/Cyrixj/streamone-tv/actions/runs/49702588019) reached Swift compilation, then failed on tvOS 16 API compatibility in the playback controls and an inferred optional return type in the logo loader. No IPA, simulator launch, screenshot, or test result was produced by that commit.
- The workflow now conditionally downloads and imports Apple's tvOS simulator runtime when the runner exposes no concrete simulator. The tvOS 16 playback controls and logo-loader typing have been corrected; CI must rerun before they are considered verified.
- The [follow-up device run](https://github.com/Cyrixj/streamone-tv/actions/runs/49703431140) found two more tvOS 16 `Menu` controls and argument-order errors in the Movies/Series and Search views. Those have been corrected; the next Actions run will determine whether more compiler issues remain.
- No unit, UI, or simulator smoke test has passed yet. The current Windows host does not have `xcodebuild`, `xcrun`, or Swift, so validation depends on the rerun Actions workflows.
- The local GitHub CLI token still reports invalid, but Git's credential manager successfully pushed commit `d108154` to `origin/main`; `git ls-remote` confirmed the remote branch SHA. The connected GitHub API account can read its profile but cannot access this private repository through the GitHub integration, which returns 404.
- Physical-device performance has not been measured in this session.
- Playback, resume, track selection, and switching have not been tested against an authorized provider stream or on the user's Apple TV in this session.
- The optional VLCKit integration remains unevaluated for arm64 device and simulator slices, app-size impact, signing, and FlareStore compatibility.
- The attached overnight brief ends mid-sentence in Phase G; requirements after “Ensure large libraries” were not present in the supplied file.
