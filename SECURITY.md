# Security and privacy

Use the **Security** tab's private reporting option if it is available in this repository. Otherwise ask the repository owner for a private channel without posting sensitive details. Include the build, macOS version, affected action and a minimal reproduction using disposable files. The upstream maintainer does not support this derivative.

Keep raw reports, logs, screenshots with paths, settings, shell output containing app names, signing keys and undo records private. Count-only summaries omit paths and free-form scan messages, but the counts themselves can still be sensitive.

## Scope of access

- Pear Review is an unsandboxed macOS utility. It can move reviewed files to Trash, manage applications and make changes when authorized. The Finder extension has its own sandbox. No privileged helper or password file is installed by this build.
- An incomplete scan may have missed files. Avoid granting more access just to get a clean test result. Verify names, paths and owners before selecting anything. Some actions outside Trash, including third-party package operations, may be irreversible.
- A full JSON export contains private paths. Choose a private local destination. Cloud syncing and shell redirection can expose reports to other readers.
- The app can contact outside services for requested features such as update checks and Homebrew. Local build scripts contact package hosts to fetch dependencies. CI uses a temporary test application and has no release publishing step.
- Local builds are ad hoc signed. Distributing a binary requires a separate review of signing, runtime hardening, entitlements and notarization.
