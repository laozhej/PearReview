<!-- Modified for Pear Review on 2026-12-31. -->
# Pear Review

Review files associated with a macOS app, see where a scan was incomplete, and choose what goes to the Trash. **5.4.3 (130)** is an unofficial, source-available derivative of [Pearcleaner by Alin Lupascu and contributors](https://github.com/alienator88/Pearcleaner/tree/7724df7111bff82ae243301cf701992ef05ecf19).

[简体中文](docs/zh-Hans.md) · [What's changed](CHANGELOG.md) · [Report format](docs/scan-report.md) · [Terms](LICENSE.md)

> [!IMPORTANT]
> **Non-commercial fork.** The [original author](https://github.com/alienator88/Pearcleaner/blob/7724df7111bff82ae243301cf701992ef05ecf19/README.md#license) prohibits monetizing Pearcleaner or any modified version, including Pear Review. This preview is free of charge. Keep the [full Apache 2.0 license with Commons Clause](LICENSE.md) and [notices](NOTICE) with every copy.

## Build locally

Use full Xcode, Python 3.9 or later and Git on a Mac. The app targets macOS 13 or later, and the tests target 14 or later. The reference environment is Apple silicon, macOS 27.4 and Xcode 27.3. First build needs network access for the three [pinned packages](Pearcleaner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved), including the Sparkle binary distribution.

```sh
bash scripts/build-local.sh --check
bash scripts/build-local.sh --optimized
app="build/Optimized/Build/Products/Release/Pear Review.app"
open "$app"
```

This creates a locally signed app for your Mac. It does not install a background helper. The build keeps the historical executable name for compatibility. The app, settings, URL scheme and optional CLI link have separate identities from upstream.

## Review a scan

Choose an app and inspect the matches before moving anything. Shared data and matches based on names alone warrant extra care. A partial scan means some locations could not be checked. A missing result cannot establish that a file is absent.

To try a read-only listing of the app you just built, run these commands from the project root.

```sh
app="build/Optimized/Build/Products/Release/Pear Review.app"
cli="$app/Contents/MacOS/Pearcleaner"
"$cli" list --summary --sensitivity strict "$app"
"$cli" list-orphaned --summary
```

- `--summary` and **Copy Counts Only** omit paths, bundle IDs, dates and error text. A partial scan returns exit code 2. Verify even aggregate counts before sharing.
- Plain listings and `--json` contain private paths. Use [full reports](docs/scan-report.md) only for local review or comparison. Add `--sizes` for logical byte counts.
- `uninstall`, `uninstall-all` and `remove-orphaned` require `--apply`. Review fresh results first. A JSON file cannot authorize changes. Invoking a URL can only request inspection of one local app.
- The UI can request macOS authorization for protected operations. The app can check for updates to other apps when requested. Automatic checks at launch are opt-in. Mac App Store updates open Apple's App Store.

## Verify the source

```sh
bash scripts/ci.sh
```

Pushes, tags and pull requests run this script on macOS 26 in [GitHub Actions](.github/workflows/ci.yml). For a macOS 27 run, choose **Run workflow** and enable the Xcode 27 option. Both environments use the same checks. It verifies attribution, checks the scan and selection rules, runs XCTest, builds the Release configuration, verifies signatures and exercises the CLI with a disposable app. Use a full Git clone to check upstream ancestry. Source archives skip history checks.

The local Release build uses hardened runtime and ad hoc signing. Only its main executable uses a [library validation exception](Builds/LocalAdHoc.entitlements) so it can load Sparkle without a common Developer ID team. This exception is selected by the local build script. The default app entitlements are separate. Keep local builds private. A binary release would require a distribution signing configuration, removal of that exception and Apple notarization.

## Origin and terms

[LICENSE.md](LICENSE.md) preserves the upstream **Apache License 2.0 with the Commons Clause**. The grant excludes selling the software as defined in that clause. Keep the full terms, [NOTICE](NOTICE), [third-party licenses](Licenses/) and change notices with copies. These texts are available in **Settings → About → Licenses and notices**. The [upstream project](https://github.com/alienator88/Pearcleaner) and its author do not maintain this derivative.

Credits include the translators listed in About, [AppCleaner](https://freemacsoft.net/appcleaner/), [Sun Knudsen’s script](https://github.com/sunknudsen/guides/tree/main/archive/how-to-clean-uninstall-macos-apps-using-appcleaner-open-source-alternative) and [DharsanB](https://github.com/dharsanb) for supporting the upstream developer account. See the [original README](https://github.com/alienator88/Pearcleaner/blob/7724df7111bff82ae243301cf701992ef05ecf19/README.md) for the original release and additional acknowledgments.
