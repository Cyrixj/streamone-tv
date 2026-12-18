# StreamNit physical sync investigation

## Physical evidence

The user verified installation, account preservation, remote channel direction, HTTP warning removal, discovery and initial pairing on Apple TV. The TV showed HTTP 400 on synchronization and version 0 while Windows held saved version 4. Windows reported 927 live categories, 14 enabled, 913 hidden and no cached individual items. Home, Search, restart persistence, reconnection and playback regression remain physically untested in this build.

The supplied physical summary does not contain the actual request or server rejection code. The exact cause of that HTTP 400 is still unknown. The earlier Windows endpoint returned an undifferentiated 400 for account mismatch, version, categories, favorites, rules and catalog validation, and for malformed JSON and unknown catalog categories. The TV sent categories and favorites in the first rules request. A failure in either optional field prevented Windows from returning the saved rules. Zero cached items is consistent with lazy metadata requests and does not by itself establish a defect.

## Change

The TV first requests rules with the paired account and applied version. It persists received rules before uploading categories, favorites or requested item metadata. Optional upload errors retain the locally saved rules and display a sanitized failure. Windows now returns a specific rejection code, reason, endpoint and correlation ID for sync validation and JSON errors. The TV displays those details so the next physical test can identify the failing stage. Authentication, account checks, size limits and certificate pinning remain in place.

The Windows endpoint test exercises a malformed category upload that returns `invalid_categories`, then retrieves rules successfully in a separate request. It also exercises version 0 receiving version 4 with 927 categories, including 14 visible and 913 hidden, and acknowledges version 4. The test runs against the real Windows HTTPS endpoint with temporary data. The existing user's companion data and configuration version 4 were not modified or migrated.

## Retest

Install the new unsigned IPA and run the new Windows executable. Keep the existing Windows companion data directory. Open Playlist Manager on Apple TV and press Sync Now. Confirm the TV receives version 4 and the active Live TV categories reflect the 14 enabled choices. Compare the Windows device's applied version. Then check Home, Search and persistence after restarting the app. If an error appears, record its code and request ID without sharing provider URLs, tokens or credentials. Test playback and reconnection separately.

The new IPA must pass the device workflow, and the simulator and Windows workflows must finish before this report is considered verified. Physical synchronization remains unverified until the user retests.
