# Playlist Manager development checkpoint

The refinement is paused on `feature/playlist-manager-refinement`. The last application change is `eb5f365`, followed by the prior report at `fc01100` and this checkpoint. The separate StreamNit redesign starts from playback-stable `main` at `8ce66e5`.

## Completed

- The Windows companion supports pairing, active category and item rules, favorites, custom live groups, duplicate suggestions, backups, and versioned synchronization.
- The Apple TV filters the catalog using account-scoped rules. The refinement adds connection state based on successful sync, configuration version, and a Sync Now control. The generated 30,000–100,000 item measurements are in [the refinement report](PLAYLIST_MANAGER_REFINEMENT_REPORT.md).
- [Windows companion CI](https://github.com/Cyrixj/streamone-tv/actions/runs/50143580697) and [unsigned device IPA validation](https://github.com/Cyrixj/streamone-tv/actions/runs/50143583730) passed. Both simulator attempts passed 63 unit tests. [Attempt 1](https://github.com/Cyrixj/streamone-tv/actions/runs/50143581183/attempts/1) failed the movie-options and playback Diagnostics UI tests. [Attempt 2](https://github.com/Cyrixj/streamone-tv/actions/runs/50143581183/attempts/2) passed movie-options and failed the Diagnostics scrolling focus assertion, with 11 of 12 UI tests passing.

## Preserved builds

Paths are relative to the original StreamOneTV workspace.

| File | SHA-256 |
| --- | --- |
| `ci-artifacts/playlist-refinement-eb5f365/windows/StreamOneTV-PlaylistManager.exe` | `85c47663bf524a9055acca0159eab4ea04405c67b8f7b41691bd8c04068eb18b` |
| `ci-artifacts/playlist-refinement-eb5f365/device/StreamOneTV-tvOS-unsigned.ipa` | `34b0f9e2466c8d36f0227634cb2b89eff4aca9d6c239712284b104f19870d91a` |

## Resume

1. Open `C:\Users\Admin\.codex\worktrees\playlist-manager-refinement\StreamOneTV`. Run `git status` and `git pull --ff-only origin feature/playlist-manager-refinement`. Use `git diff 8ce66e5..HEAD` to review the refinement before coding.
2. Open the failed simulator attempt at the link above. Investigate the Diagnostics focus failure in `testTerminalPlaybackFailureCanOpenDiagnostics` and the movie-options failure from attempt 1. Inspect the recorded focus and scrolling behavior before rerunning.
3. Sign and install the preserved IPA through the established signing workflow. Follow the [pairing guide](PLAYLIST_MANAGER_GUIDE.md) with the preserved Windows launcher. Verify initial pairing, manual and automatic sync, reconnect after PC and app restarts, interrupted sync, offline launch, account isolation and saved configuration.
4. Check remaining requirements against the original Playlist Manager brief. Measure catalog sizes for filtered and full loads, and validate memory, browsing responsiveness and actual provider network savings on the Apple TV. Rerun simulator, Windows and unsigned device workflows after application changes. Keep the branch separate until the user validates it.
