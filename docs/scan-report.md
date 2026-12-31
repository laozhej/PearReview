# Scan reports, version 1

A snapshot contains **all results** from a single scan, including filtered, folded and unchecked entries. It contains no removal approval. Pear Review has no command for importing a report to perform file operations.

## Counts or full report

Build 130 adds **Copy Counts Only** in review windows and the `--summary` CLI flag. They export a JSON object containing only counts and booleans. They exclude paths, timestamps, bundle IDs, arbitrary strings and application names. Keep the full report if you need to compare paths later. The two output modes are mutually exclusive.

```sh
app="build/Optimized/Build/Products/Release/Pear Review.app"
"$app/Contents/MacOS/Pearcleaner" list --summary --sensitivity strict "$app"
```

The keys inside `summary` are `items`, `issues`, `complete`, `marked`, `measured`, `requestedSizes`, `accessDenied` and `unverifiedContainers`. The last field counts permission failures for UUID-named container ownership metadata. Read the completion flag even when an item count is zero.

## Export

In the application file review or orphan review, choose **View Options → Export Scan Report…** when the scan finishes. A move invalidates the original report. Refresh before exporting again. Window exports create a private temporary file in the destination directory and rename it over the chosen file. The owner-only mode was checked on local APFS. Cloud folders and shared volumes have separate access controls.

The command line writes one UTF-8 JSON document with a final newline. Shell redirection controls file permissions. Use a private directory and fresh names.

```sh
binary="build/Optimized/Build/Products/Release/Pear Review.app/Contents/MacOS/Pearcleaner"
(
  umask 077
  dir=$(mktemp -d) || exit 1
  printf '%s\n' "$dir"
  "$binary" list --json --sensitivity strict "/Applications/Example.app" > "$dir/a.pear-scan.json"
)
```

Replace the example with an existing app. The orphan form is `list-orphaned --json`. An explicit sensitivity applies only to that invocation. A report is private even if paths look anonymous. Do not paste raw reports into an issue or include them in source control.

| Exit | Meaning |
| --- | --- |
| 0 | The scan finished with no reported issues in its configured scope. |
| 2 | A partial report is available. An empty list cannot establish that nothing was found. |
| 1 | Invalid application or another failure. Ignore any redirected output. |
| Other | Command parsing, launch or process failure. Ignore any redirected output. |

## Document

```json
{
  "schemaVersion": 1,
  "build": "130",
  "exportedAt": "2026-12-31T08:05:00Z",
  "sizeMode": "logical",
  "kind": "application",
  "source": "window",
  "target": {
    "bundleIdentifier": "org.example.Brush",
    "path": "/Applications/Brush.app",
    "sensitivity": "strict"
  },
  "complete": true,
  "issues": [],
  "items": [
    {"path": "/Applications/Brush.app", "logicalBytes": 19456000},
    {"path": "/Users/Demo/Library/Application Support/Brush", "reviewReason": "name", "logicalBytes": 0}
  ]
}
```

- `exportedAt` is an optional ISO 8601 export time in UTC. The scan may have taken place earlier. Build 128 has neither this time nor size fields. Consumers of version 1 should ignore unknown fields.
- Build 129 windows reuse collected sizes. The CLI adds sizes only with `list --json --sizes` or `list-orphaned --json --sizes`. Each path is checked against its reviewed identity before and after the walk. There is a separate 15-second budget for this stage. A busy or changed item can make a previously complete list partial.
- If `sizeMode` is `logical`, each known `logicalBytes` is a nonnegative signed 64-bit integer. An absent measurement makes the scan partial and must never become a zero. When `sizeMode` is absent, ignore size comparisons. Count regular file lengths and links themselves, skipping directory entries. Hard-linked names can be counted more than once. Nested rows may overlap. **Do not interpret totals or differences as recoverable space.**
- `source` is `cli` or `window`. The window also requests details such as sizes. Reported issues can differ.
- `kind` is `application` or `orphans`. Only applications have a `target`. Sensitivity is `strict`, `enhanced` or `deep`.
- `items` are sorted by path. `reviewReason` is optional. Values include `name`, `shared`, `duplicate`, `related`, `linked`, `locked`, `unavailable` and `orphan`. Missing or unrecognized reasons convey no permission to remove anything.
- `issues` contain `kind`, `path` and `reason`. Kinds include `permission`, `timedOut`, `notStarted`, `sizeUnavailable` and `other`. The issue path may name a service such as Launch Services. Display messages may be localized. A cancelled scan can have `complete=false` with no issues.
- A consumer must check the version and scope, treat listed paths as data, and distinguish differences in reports from changes to actual files. The format does not include personal exclusion lists, installed-app inventory, file contents, persistent file identity, reclaimed bytes or a machine identifier.

## Reproduce

Run `python3 scripts/smoke.py` after the optimized build. It creates a temporary example app, checks the three sensitivities with and without logical sizes, and verifies the shape of each summary. It never supplies a removal confirmation. To check interoperability, add `--compare /absolute/path/to/scan-compare` using a separately built ScanCompare CLI. No viewer dependency is needed for the default tests.

Use a disposable, existing fixture with known paths. The manifest for `scripts/check-report.py` is a local JSON object with `app` (absolute app path), `bundle_id` and `related` (absolute paths). Include only data the fixture owns. The script checks errors, default and explicit sensitivities, plain vs JSON listings, opt-in sizes on a known fixture, and optional orphan checks. It prints counts.

```sh
python3 scripts/check-report.py --candidate "build/Optimized/Build/Products/Release/Pear Review.app" --fixture build/fixture.json --orphans
```

## Compare builds

Set `baseline` and `candidate` to two local application bundle paths. The fixture
should have only exact matches and no review flags. Both scripts use CLI reads
and suppress filenames. The directory pass inspects immediate app bundles in
`/Applications` and `~/Applications` and one orphan list without size measurements.
It returns status 2 on a partial scan or changed results. Review any such
pass before interpreting medians. Do not grant extra access to run these tests.

```sh
python3 scripts/benchmark-reports.py --baseline "$baseline" --candidate "$candidate" --fixture build/fixture.json --modes strict enhanced deep
python3 scripts/compare-inventory.py --baseline "$baseline" --candidate "$candidate"
python3 scripts/compare-inventory.py --baseline "$baseline" --candidate "$candidate" --reverse
```
