# StreamOne TV Playlist Manager

## Start the Windows companion

Download the `StreamOneTV-PlaylistManager-Windows-x64` artifact from the Windows workflow, extract it, and run `StreamOneTV-PlaylistManager.exe`. Keep its window open while synchronizing. The browser opens automatically. If it does not, copy the full local sign-in URL shown in the companion window into Edge or Chrome. Keep that URL private.

The companion accepts local-network connections on TCP 18766. If Windows Firewall asks, allow access on **private networks only**. Do not forward ports or expose this service to the internet. Your PC and Apple TV must be on the same trusted network.

## Install and pair

1. Download the new unsigned device IPA from the successful tvOS Device IPA workflow and sign and install it using your established process. Keep the stabilization IPA as a recovery option.
2. Sign in on Apple TV. Open **Live TV → Playlist Manager**.
3. In the PC browser, open **Synchronization** and note the HTTPS address and SHA-256 fingerprint.
4. Enter the address on Apple TV and choose **Check PC fingerprint**. Compare the complete fingerprint against the PC browser.
5. If they match, request pairing. Approve the matching short code in the PC browser within three minutes.
6. Keep StreamOne TV open. The companion receives the category catalog and the app checks for saved changes about every 20 seconds.

## Customize

Choose Live TV, Movies or Series in the browser. Search categories, toggle individual categories, or select and deselect the matching categories in bulk. Rename and reorder categories with the arrow buttons. Turn off full-library mode to use visibility rules. Settings controls how newly discovered categories are handled.

Open a category and choose **Load / refresh from TV** to request its item metadata. Keep the app open until it arrives, then reopen the category. Search and edit the loaded items, use the selection controls to hide or restore them, and mark favourites with the star. Create custom groups under **Custom groups**, then assign live channels to them. **Logo** accepts a local image for a live channel and **Restore logo** returns to the provider image. **Find duplicates** suggests matching names for manual review. The provider is never modified.

Use **Request all category metadata** only when needed. It can generate substantial provider traffic. Requests are processed sequentially while StreamOne TV is active. Counts and search cover cached categories until all requested metadata has arrived.

Choose **Save & Sync**. Changes are stored on the PC and applied by the next successful foreground sync. Playback continues until you exit it. Once applied, rules remain on Apple TV even if the PC is off.

## Backup and restore

In **Settings**, export a versioned JSON backup or import one. The import is validated before it replaces the draft. Save to apply it. Backups contain local names, IDs, ordering, groups, visibility and favourite overrides. They contain no provider login or pairing token. Import backups only into the matching provider account. Restore names, ordering or categories in each category section, or use **Reset customizations** for a full-library reset.

## Troubleshooting and disabling

- Verify the PC window is open, both devices share a trusted network, and private-network firewall access is allowed. Guest Wi-Fi isolation can block connections.
- Compare the fingerprint again if the PC certificate changes. Re-pair after revocation or expiry.
- Check **Synchronization** for connected devices and last contact. On Apple TV, the manager shows the last successful sync.
- To disable remote management, choose **Disable remote management** on Apple TV. Saved rules remain. If the PC was offline, revoke the old device in the PC browser when it next starts.
- Revoke a device or reset all pairing sessions from the PC browser. Apple TV will require pairing again. tvOS may suspend the app, so synchronization resumes when the app becomes active.
