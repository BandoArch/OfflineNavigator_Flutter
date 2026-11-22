# A008-02b — interrupted map deletion recovery

**Status:** host-verified closeout on A008-02a (`52cd56a9d68f57cf3d8f28186819614db1a01115`).
No physical Android acceptance of this patch was performed.

## Defect and correction

`MapLibrary.remove()` used to persist index omission before unlinking the
canonical `<sha256>.mbtiles`. If interrupted between those operations, startup
mistook the retained file for a promoted but unindexed import and adopted it
again. This was reproduced with real library methods on isolated synthetic
MBTiles, for inactive and formerly active maps. The new no-resurrection
regression failed before the edit and passes with the fix. The restart tests
copy filesystem state at controlled I/O boundaries; they do not kill an app or
simulate hardware power loss.

In `lib/features/map_storage/map_library.dart`, `remove()` now renames the
canonical package within its library directory to `delete-<sha256>.pending`
**before** saving index omission. The rename records deletion intent without an
index format change. Before the rename a failure preserves the map. After the
rename the canonical name is not restored: an index-save failure reports pending
deletion and keeps staged bytes for recovery.

`initialize()` reconciles and saves the index before `_finishDeletion()` retries
cleanup. Cleanup targets only a regular, nonempty, bounded stage in the reserved
namespace whose content matches its encoded SHA-256 and is not a bundled ID.
Unrecognized or unremovable stages are retained. A cleanup failure can leave
space occupied after logical deletion; the library warns and retries at startup.
Stages are never adopted as imports and never cause removal of canonical files.
Legitimate unindexed imports and explicit identical re-imports remain supported.
The selected-map guard, Home's switch to Thika and provider release, protected
bundles, original documents, and D01 envelope validation are unchanged.

## Verification

| Check | Fresh checkpoint result |
| --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tools/make_waypoint_backup_demo.dart` | 40 files, 0 changed |
| `flutter analyze --no-pub` | No issues |
| Targeted deletion and D01 suites | 62 passed: 37 deletion + 25 D01 |
| `flutter test --no-pub --reporter expanded` | 201 passed: 164 existing + 37 new |
| `python tools/test_demo_mbtiles.py` and `python tools/test_thika_mbtiles.py` | 2 passed each |
| Preview attribution restoration and `git diff --check` | Passed; preview bytes restored |

`test/map_deletion_recovery_test.dart` and its test-only fixture/I/O support
exercise normal deletion, active/inactive interruption boundaries, index and
filesystem failures, repeated recovery, orphan imports, malformed indexes,
selection and fallback, protected bundles, collisions, unrelated files, and
separate synthetic waypoint SQLite and JSON preservation. No user data was used.

## Limits and preservation

The protocol assumes the existing single logical writer and same-filesystem
rename semantics for process interruption; it does not guarantee directory
fsync, arbitrary concurrent-writer safety or power-loss durability. It cannot
infer intent for pre-fix unindexed canonical files. Cleanup hashes the staged
package and may be delayed by storage errors. Same-instance `initialize()`
bundle duplication remains a separate unresolved finding.

The accepted A007 APK, archived A006 APK, bundled maps, Kenol package/source,
GIS assets and previous reports/audit evidence remain byte-identical. No phone
installation, schema/dependency change, or access to private waypoints or maps.
The accepted A007 APK does not contain this patch. Full host evidence is retained
locally under ignored `build/a008/deletion-recovery/`.
