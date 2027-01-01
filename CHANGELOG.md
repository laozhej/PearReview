# Changes from Pearcleaner

The upstream source is [Pearcleaner 5.4.3 at 7724df7](https://github.com/alienator88/Pearcleaner/tree/7724df7111bff82ae243301cf701992ef05ecf19). Build numbers below describe this derivative. See [NOTICE](NOTICE) for author credits and earlier changes.

## 5.4.3 (130)

- Test nested split views after window attachment and check search field sizing on both macOS 26 and 27.
- Use the macOS 26 Intel runner for automatic builds. Keep Apple silicon runners for macOS 26 and 27 available for manual checks with the same script.
- Document the upstream prohibition on monetizing modified versions. Remove the sponsorship shortcut from Settings and retain the upstream attribution and license viewer.
- Adopt the Pear Review name, app icon, bundle identifiers, `pear-review` link scheme and separate settings. Retain the upstream source history and licensing terms.
- Add count-only summaries to review windows and CLI listings. The full report stays at schema version 1.
- Require `--apply` for file-changing commands. Refuse ambiguous or running application targets. Limit external links to inspection of one local application.
- Replace private Apple package and App Store interfaces. App Store updates open Apple's app. Other app update checks at launch are opt-in. Remove the bundled privileged helper and password storage bridge.
- Load package manifests on demand. Check the receipt, version, installation root and current file identities before acting. Omit shared folders and symbolic links from package removal candidates. Treat system receipts as read-only.
- Drop the Finder extension's temporary filesystem read exception. Use the selection provided by Finder.
- The app menu moves only the verified running copy to Trash. Preferences and history stay in place. Startup no longer removes other builds' temporary data. Homebrew logs have an app-specific path.
- Export selected files to an actual TAR archive, with private permissions and checks for a changed selection or an output inside an input folder.
- Build a separate, locally signed Release configuration with hardened runtime and no debugger entitlements. Verify dependency revisions, license resources, signatures and read-only CLI behavior.

The previous local app's settings and undo history are separate. Keep the previous application available to manage its own undo records or services. New installations do not import saved credentials.

## 5.4.3 (129)

Prepare match rules once per directory, stop waiting when Spotlight completes and retry an interrupted container metadata read once. Add export timestamps and optional logical byte measurements. Keep exact sizes separate from unknown measurements.

## 5.4.3 (128)

Add window and CLI reports, background sorting, safeguards against hidden selections, and checks for incomplete registration and running-app data.
