# Contributing

Base changes on this derivative and send reproductions here. Keep the [original attribution and Commons Clause](LICENSE.md), [NOTICE](NOTICE) and third-party texts. Mark modified upstream files and describe behavioral changes in the changelog.

Use a full Git checkout, full Xcode, Git and Python 3.9 or newer. Run `bash scripts/ci.sh` at the repository root. First build fetches the locked dependencies. To repeat checks of scan logic under instrumentation, run the following commands separately.

```sh
bash scripts/check-macos27.sh --optimized
bash scripts/check-macos27.sh --asan
bash scripts/check-macos27.sh --tsan
```

Test file changes only in disposable fixtures. Add regressions for incomplete scans, changed files and filtered selections when touching removal logic. Avoid real report paths and signing assets in commits or issues. A change to the report format needs a version and a compatibility note in [the format description](docs/scan-report.md).

For dependency changes, review the package URL, exact revision, license and any binary artifact checksum. Update the lockfile, provenance checks, download verification and bundled notices together. Keep release credentials out of pull request workflows.
