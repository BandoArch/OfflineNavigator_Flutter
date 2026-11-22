# A008-02a — D01 map-library initialization correction

**Status:** D01 corrected and host-verified; local closeout only. Baseline/commit
parent: A007 `63079047eeb88b35d9a5f720c97a270f5f12bee0` on `master`.
No new Android physical acceptance or performance claim.

## Defect, reproduction and fix

A parseable `library.json` with an invalid `maps` type was quarantined, but the
rejected decoded object remained in `state`. Subsequent list casting threw a
`TypeError` on the first initialization; a fresh-instance retry succeeded.
Implementation-phase evidence reproduced that sequence before the fix. The new
success-oriented D01 regression also failed at the original cast before the
production edit and passes afterward; closeout reviewed both retained logs and
reran the corrected regression suite.

`lib/features/map_storage/map_library.dart` now decodes into a local candidate,
applies the **existing envelope checks unchanged**, and assigns `state` only
after those checks pass. Rejected envelope data, including its selection, is
never published to recovery logic. This is one production block change:
7 insertions / 4 deletions, with no new API or dependency.

Quarantine retains the rejected bytes. Existing hash/validation-based orphan
recovery, protected bundles, metadata parsing, per-entry skip policy, limits,
valid selection handling, persistence format and deletion policy are unchanged.
An invalid envelope uses the existing Thika fallback rather than trusting its
selection. Valid indexes retain valid imported or bundled selections.

## Automated verification — fresh closeout run

| Check | Result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tools/make_waypoint_backup_demo.dart` | 38 files; 0 changed |
| `flutter analyze --no-pub` | No issues |
| `flutter test --no-pub --concurrency=1 --reporter expanded test/map_library_initialization_test.dart` | 25 passed |
| `flutter test --no-pub --reporter expanded` | 164 passed: 139 existing + 25 new |
| `python tools/test_demo_mbtiles.py` | 2 passed |
| `python tools/test_thika_mbtiles.py` | 2 passed |
| `python tools/annotate_thika_previews.py` | Attribution restored; original bytes verified |
| `git diff --check` | Passed |

The 25 cases use real validation/SQLite on temporary copies of the explicitly
synthetic fixture, never personal app data. Nine compatibility cases cover valid
and absent indexes, empty maps, optional selection/fallback, unknown envelope
fields and invalid individual entries. Sixteen rejection cases cover malformed
JSON, invalid `maps` types, missing required fields, unsupported versions/root
shapes and existing size/count limits.

Every rejected-envelope case verifies **first-call success**, exact quarantine
bytes, protected bundles, retained package bytes/metadata, immediate synthetic
tile lookup, selection persistence and two subsequent fresh-instance restarts.
File hashes also protect unrelated files, a nested directory, an invalid orphan
and a sibling outside the test library. Only test-created directories are removed.
Original test files and assertions are unchanged.

## Separate unresolved finding — same-instance double initialization

**Pre-existing and NOT fixed by D01:** calling `initialize(bundles: ...)` twice on
the same `MapLibrary` instance appends the bundled entries twice through
`_maps.addAll(bundles)`. Isolated characterization before/after the fix, and again
at closeout, observed two bundled entries when one bundle was supplied per call.
This is not an idempotent reload operation. The normal startup caller constructs
a fresh instance; the 25 regressions test repeated starts through fresh instances.
Any same-instance lifecycle/idempotency correction needs separate authorization,
design and regression coverage; no reset, guard or bundle-deduplication change
is included here.

## Preservation, scope and limitations

SHA-256 checks preserve all 162 other baseline tracked files, including prior
documentation/evidence, tests, map assets, configuration and GIS provenance.
All 36 existing audit outputs and the prior D01 evidence remain unchanged.
All 62 existing files under `gis/` and `assets/` (including ignored GIS data), the
accepted A007 APK, archived A006 APK, Kenol field MBTiles and raw source retain
their original bytes. No APK rebuild/install, phone access, private-data access,
dependency change, push or remote change was performed.

This closeout contains only the D01 production fix, its new regression file and
this record. No D02, interrupted-delete, SAF/quota, backup-policy, schema or
A008-02b work. Recovery still depends on existing filesystem, quarantine and
validation operations succeeding; power-loss/storage-failure guarantees are not
expanded. The unchanged accepted A007 APK does not contain this patch. Android
verification would require separate build/deployment authorization and an
isolated synthetic-data sandbox, not corruption of the personal-data app index.

Optional local details are under ignored `build/a008/d01/`, with fresh closeout
logs and hash inventories in `build/a008/d01/closeout/`. These build outputs are
not portable tracked evidence and must be preserved before a future clean.
