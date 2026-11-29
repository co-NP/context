# Releasing Context

## Decisions

| Decision | Choice | Why |
|---|---|---|
| Bundle identifier | `io.github.co-np.context` | Reverse-DNS of the project's GitHub Pages domain, which the author controls. |
| Minimum macOS | 15 | The oldest release Apple still supports; the code needs nothing newer. |
| Architectures | Apple silicon and Intel (universal) | macOS 15 still runs on Intel Macs. |
| Distribution | Mac App Store first; notarized direct download as the fallback | Matches the product spec. Both use the same sandboxed app. |

The bundle identifier also names the app's sandbox folder, so changing it
later moves users to an empty library unless their data is migrated.

## What you need

- A paid [Apple Developer Program](https://developer.apple.com/programs/) membership.
- Your team identifier (Membership page), referred to below as `TEAM_ID`.
- Xcode, installed at `/Applications/Xcode.app`.

## Mac App Store

1. In Certificates, Identifiers & Profiles:
   - Register the App ID `io.github.co-np.context` (no extra capabilities).
   - Create an **Apple Distribution** certificate and a **Mac Installer
     Distribution** certificate, and install both in your keychain.
   - Create a **Mac App Store** provisioning profile for the App ID and save
     it as `Support/embedded.provisionprofile` (it is not committed).
2. In App Store Connect, create the app with the same bundle identifier.
3. Build and package:

   ```sh
   TEAM_ID=ABCDE12345 scripts/release.sh appstore
   ```

4. Upload `build/Context-<version>.pkg` with the Transporter app.

Review notes worth including:

- Accessibility is optional and used only for experimental window
  restoration, which is off by default. If review objects, it can be removed
  from the App Store build without affecting other features.
- Global shortcuts use the standard hot-key API and need no permissions.
- The app makes no network requests and collects no data
  (`Support/PrivacyInfo.xcprivacy`).

## Direct download (Developer ID)

1. Create a **Developer ID Application** certificate and install it.
2. Store notarization credentials once:

   ```sh
   xcrun notarytool store-credentials context --apple-id you@example.com --team-id ABCDE12345
   ```

3. Build, sign, notarize, and staple:

   ```sh
   NOTARY_PROFILE=context scripts/release.sh developer-id
   ```

4. Publish `build/Context-<version>.zip`, for example as a GitHub release.

The direct-download build is also sandboxed. If a feature needs to leave the
sandbox (for example quitting other apps when closing a workspace, or window
restoration if the sandbox blocks it), remove `com.apple.security.app-sandbox`
from a copy of `Support/Context.entitlements` for this build only.

## Before each release

1. Update `CFBundleShortVersionString` and increase `CFBundleVersion` in
   `Support/Info.plist`.
2. Run `swift test`.
3. Regenerate screenshots if the interface changed (see the README).
4. Tag the release: `git tag v<version> && git push --tags`.
