# StreamNit physical sync investigation

## Physical evidence

The user verified installation, account preservation, remote channel direction, HTTP warning removal, discovery and initial pairing on Apple TV. The TV showed HTTP 400 on synchronization and version 0 while Windows held saved version 4. Windows reported 927 live categories, 14 enabled, 913 hidden and no cached individual items. Home, Search, restart persistence, reconnection and playback regression remain physically untested in this build.

The supplied physical summary does not contain the actual request or server rejection code. The exact cause of that HTTP 400 is still unknown. The earlier Windows endpoint returned an undifferentiated 400 for account mismatch, version, categories, favorites, rules and catalog validation, and for malformed JSON and unknown catalog categories. The TV sent categories and favorites in the first rules request. A failure in either optional field prevented Windows from returning the saved rules. Zero cached items is consistent with lazy metadata requests and does not by itself establish a defect.

## Change

The TV first requests rules with the paired account and applied version. It persists received rules before uploading categories, favorites or requested item metadata. Optional upload errors retain the locally saved rules and display a sanitized failure. Windows now returns a specific rejection code, reason, endpoint and correlation ID for sync validation and JSON errors. The TV displays those details so the next physical test can identify the failing stage. Authentication, account checks, size limits and certificate pinning remain in place.

The Windows endpoint test exercises a malformed category upload that returns `invalid_categories`, then retrieves rules successfully in a separate request. It also exercises version 0 receiving version 4 with 927 categories, including 14 visible and 913 hidden, and acknowledges version 4. A second paired account confirms the version 4 download with zero cached individual items. The test runs against the real Windows HTTPS endpoint with temporary data. The existing user's companion data and configuration version 4 were not modified or migrated.

## Retest

Install the new unsigned IPA and run the new Windows executable. Keep the existing Windows companion data directory. Open Playlist Manager on Apple TV and press Sync Now. Confirm the TV receives version 4 and the active Live TV categories reflect the 14 enabled choices. Compare the Windows device's applied version. Then check Home, Search and persistence after restarting the app. If an error appears, record its code and request ID without sharing provider URLs, tokens or credentials. Test playback and reconnection separately.

## Builds and test results

The Windows HTTPS endpoint and Edge integration test passed locally with temporary test data. The final Windows workflow passed, including the uncached version 4 test, and published `StreamNit-PlaylistManager.exe` at `ci-artifacts/streamnit-sync-400/windows-verified/`. Its source includes the copyable browser diagnostic report. [Windows run](https://github.com/Cyrixj/streamone-tv/actions/runs/50301409982)

The unsigned tvOS device workflow passed for production source `70eef14` and published `StreamNit-tvOS-unsigned.ipa` at `ci-artifacts/streamnit-sync-400/device/`. It validated the arm64 tvOS device binary, bundle ID `com.streamone.tv`, assets, framework and package structure. IPA SHA-256 is `D4C05B6C420C4F32E1F4845452BD06CFBB91405531277301FB725A7D48A093EF`. [Device run](https://github.com/Cyrixj/streamone-tv/actions/runs/50296597270)

The tvOS simulator run passed 65 unit tests and 13 UI tests with zero failures. The playlist synchronization UI test and remote channel navigation test passed. The simulator test uses its loopback fixture and does not establish the exact cause of the user's physical 400. Physical synchronization remains unverified until the user retests. [Simulator run](https://github.com/Cyrixj/streamone-tv/actions/runs/50296600289)
