# Releasing

Updates ship through [Sparkle](https://sparkle-project.org). The app reads `appcast.xml` from `main` on GitHub (`SUFeedURL` in `project.yml`) and verifies each update against `SUPublicEDKey`. The matching private key lives in the release maintainer's login keychain, created by Sparkle's `generate_keys`. Never commit it.

Code signing and notarization are out of scope for now, so Gatekeeper warns on first launch.

1. **Bump the version.** Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`. Sparkle compares `CFBundleVersion`, so the build number must go up. Run `xcodegen generate`.
2. **Archive.** `xcodebuild -scheme Syncopate -configuration Release -archivePath build/Syncopate.xcarchive archive`
3. **Package.** `ditto -c -k --keepParent build/Syncopate.xcarchive/Products/Applications/Syncopate.app build/Syncopate-v<version>-macOS-arm64-unsigned.zip` (or build a DMG).
4. **Sign the archive.** Run Sparkle's `sign_update` on it. It's in `<DerivedData>/SourcePackages/artifacts/sparkle/Sparkle/bin/` once packages resolve. It prints `sparkle:edSignature="…" length="…"`.
5. **Upload** the zip to a GitHub release.
6. **Add an `<item>`** to `appcast.xml` inside `<channel>`:

   ```xml
   <item>
     <title>Version 2.2</title>
     <pubDate>Tue, 15 Dec 2026 12:00:00 +0000</pubDate>
     <sparkle:version>4</sparkle:version>
     <sparkle:shortVersionString>2.2</sparkle:shortVersionString>
     <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
     <enclosure url="https://github.com/musicbydame/syncopate/releases/download/v2.2/Syncopate-v2.2-macOS-arm64-unsigned.zip"
                type="application/octet-stream" sparkle:edSignature="…" length="…"/>
   </item>
   ```

7. **Push** `appcast.xml` to `main`. Installed copies pick it up on their next check.
