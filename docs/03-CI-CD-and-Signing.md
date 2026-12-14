---
title: exp — CI/CD Pipeline & iOS Code Signing Guide
project: exp
tags: [exp, ci, github-actions, xcode, signing]
status: active
---

# CI/CD Pipeline & iOS Code Signing

## 1. Pull Request & `main` CI (`.github/workflows/ci.yml`)

Every Pull Request targeting `main` and every push to `main` runs on GitHub-hosted Apple Silicon **`macos-26`** runners with real Xcode:

1. **SwiftLint Check** — enforces consistent Swift formatting, safety rules, and zero compiler warnings.
2. **XcodeGen Verification** — runs `xcodegen generate` from `project.yml` so the Xcode project stays clean and conflict-free.
3. **`ExpCore` Unit Tests** — runs `swift test` across the core Swift package (domain models, search, ingestion, AI extraction, recommendation & reminder engines using mock sources).
4. **iOS Simulator Build & XCTest (`ExpApp`)** — dynamically resolves an available iPhone Simulator runtime via `xcrun simctl`, builds `ExpApp`, and runs `xcodebuild test` (`CODE_SIGNING_ALLOWED=NO` for PR speed).
5. **iOS Device Architecture Build Validation** — compiles `ExpApp` for `generic/platform=iOS` (`arm64`) to catch any simulator-only API or linking mistakes before merge.

---

## 2. Installing on Your iPhone Locally via Xcode (Fastest Path)

Because you have Xcode and an Apple Developer account:
1. Clone `https://github.com/nigeltroy/exp.git` on your Mac.
2. Install XcodeGen if needed: `brew install xcodegen`
3. Generate and open the project:
   ```bash
   xcodegen generate
   open Exp.xcodeproj
   ```
4. In Xcode → **ExpApp target → Signing & Capabilities**:
   - Check **Automatically manage signing**
   - Select your **Apple Developer Team**
   - Optionally customize the Bundle Identifier (default `com.nigeltroy.exp`)
5. Connect your iPhone and press **Run (`⌘R`)**.

---

## 3. Signed CI Release Archive (`.github/workflows/release-archive.yml`)

For automated signed `.xcarchive` / `.ipa` builds on GitHub Actions (e.g. for Ad-Hoc / TestFlight distribution), the release workflow runs on manual dispatch or `v*` version tags.

Configure these repository secrets in **GitHub → Settings → Secrets and variables → Actions**:

| Secret | Description |
|---|---|
| `APPLE_DEVELOPMENT_TEAM` | Your 10-character Apple Developer Team ID |
| `BUILD_CERTIFICATE_BASE64` | Base64-encoded `.p12` Distribution/Development signing certificate (`base64 -i cert.p12 \| pbcopy`) |
| `P12_PASSWORD` | Password used when exporting the `.p12` certificate |
| `BUILD_PROVISION_PROFILE_BASE64` | Base64-encoded `.mobileprovision` provisioning profile |
| `KEYCHAIN_PASSWORD` | Random password for the ephemeral CI runner keychain |

When those secrets are present, `release-archive.yml`:
1. Creates a temporary macOS keychain on the runner.
2. Imports the signing certificate and provisioning profile.
3. Runs `xcodebuild archive` and `xcodebuild -exportArchive` to produce a signed `.ipa` artifact.
4. Cleans up the temporary keychain automatically even on failure.

## Related Notes
- [[00-Vision-and-Roadmap]]
- [[02-Architecture-and-Data-Model]]
