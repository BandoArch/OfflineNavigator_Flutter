# A007 — safe portable waypoint backup and restore

**Status: core A007 backup/export and safe restore accepted — USER-CONFIRMED on Samsung Galaxy A56 / Android 16, not agent-reproduced.** The user subsequently confirmed replacement installation, empty and populated export/readable preview/restore, synthetic import, idempotent repeat restore, malformed-file preservation, conflict preservation and force-stop/restart persistence. Section H records the exact reported outcomes and limits. Baseline was clean `master` at accepted A006 **`75bda44dc1193f061ff1ea2621a2b065d62bc9f7`**. Baseline analysis was clean with **92 Flutter tests**; closeout reran **139 Flutter tests** and **4 Python map tests**, all passing. The accepted implementation and previously built APK are unchanged. The user authorized exactly one local A007 closeout commit, not a push, remote change, history rewrite or A008 work.

## A. Files and dependencies changed

New implementation under `lib/features/waypoints/`:

- `waypoint_backup.dart`: strict versioned JSON codec, Unicode/time/coordinate validation, payload/shape limits, immutable restore preview and result models, content/concurrency comparison.
- `waypoint_backup_documents.dart`: injectable document/transfer boundary, current file_picker adapter, bounded stream read and worker-isolate parsing; safe provider errors and completion/cancellation distinction.
- `waypoint_backup_screen.dart`: privacy consent, export/import actions, counts/conflict list, preview/discard and explicit restore confirmation, in-flight action guards and readable outcomes.

Existing files extended narrowly:

- `waypoint_repository.dart`: snapshot export, read-only preview and atomic insert-only restore using the existing serialized worker-isolate connections.
- `waypoint_controller.dart`: queued export/preview/apply APIs, committed result publication to lists/markers.
- `waypoint_screens.dart`: backup action on the waypoint list; existing create/FIND/edit/delete code unchanged.
- `README.md`: usage, privacy, limits and evidence boundary.
- `.gitignore`: ignore default `offline-navigator-waypoints-*.json` filenames as a precaution against accidental sensitive exports. Renamed backups still require care.

New tests: `test/waypoint_backup_test.dart`, `waypoint_backup_repository_test.dart`, `waypoint_backup_documents_test.dart`, `waypoint_backup_widgets_test.dart`.

New supporting files: [waypoint-backup-format.md](waypoint-backup-format.md), this report, eight sanitized `docs/evidence/a007-*` records, and `tools/make_waypoint_backup_demo.dart` for synthetic-only manual files under ignored build output.

**No dependency additions/upgrades**; `pubspec.yaml`/lock and Android/native/Gradle/manifests remain byte-identical to A006. Reused file_picker **13.3.3**, Android implementation **2.1.6**, sqlite3 **3.9.1**, crypto **3.0.8** and existing Flutter widgets. Android is the only release target. No global toolchain/QGIS/font/PATH change, protected-project modification, map asset change or waypoint database migration/recreation. Schema/application ID remain **v1 / `0x4f4e5750`** at the same private path.

## B. Backup format and versioning

Complete independent specification: [JSON v1](waypoint-backup-format.md), including a synthetic example and exact text/timestamp rules.

- Ordinary **UTF-8 JSON**, `format: "offline-navigator-waypoints"`, integer `version: 1`, UTC `exported_at`, `waypoints` array.
- Every record carries stable lowercase 32-hex ID, name, WGS84 latitude/longitude numbers, optional/null notes, original UTC creation/modification times. No application-private search key or database metadata is exported.
- UTC ISO 8601 timestamps use exactly millisecond precision and `Z`; invalid calendar dates, offsets, pre/at-epoch timestamps, sub-ms strings and modification-before-creation are rejected. No future-clock/authenticity guarantee.
- Coordinates are not display-rounded. Unicode/emoji and existing valid normalized text are preserved. Noncanonical whitespace, unsupported controls and unpaired surrogate escapes are rejected, not silently rewritten.
- Maximum **16 MiB / 10,000 records** for both directions. Empty backup is valid. Size-heavy data can hit the byte limit before the record count. No partial/subset export is substituted.
- Unsupported versions/wrong format, unknown/missing fields, invalid types, duplicate object member names and duplicate IDs are rejected. Future format changes require explicit support, not database migration instructions from a file.
- Export sorts by ID in a consistent read snapshot, uses fixed field order/compact JSON/final LF and is deterministic for a fixed export timestamp. Parser guards bound nesting/container/separator counts before JSON graph allocation.

## C. Export and Android SAF behavior

UI: **Waypoints → Waypoint backups → Export waypoints → privacy confirmation → Choose destination**.

1. Fetch a fresh repository snapshot, not a potentially stale UI list. `BEGIN` read transaction and an iterating SQLite cursor feed records in ID order to the bounded encoder in the worker isolate. No raw database copy, write, schema alteration or temporary application backup file is made.
2. Validate records during encoding and validate the completed payload in a worker isolate before opening the save picker. Export truncates only its own export-clock sub-millisecond fraction; original waypoint times/IDs/coordinates/notes remain unchanged.
3. Call installed **`FilePicker.saveFile(fileName: ..., bytes: Uint8List, mimeType: 'application/json')`**. The API accepts the **complete bounded in-memory byte buffer**, not an unbounded stream. Suggested filename: `offline-navigator-waypoints-<UTC timestamp>.json`.
4. Source review of actual Android **2.1.6**: `FileUtils.saveFile` launches **ACTION_CREATE_DOCUMENT / CATEGORY_OPENABLE**, the delegate writes via **ContentResolver.openOutputStream**, `SaveFileWriter` rejects a null stream, writes, flushes and closes with `use`, then the result future completes. Native cancellation returns null; provider/write/close errors propagate. The delegate clears its retained byte array afterward.
5. Important API discrepancy: the native delegate currently returns **`renamedUri.path`**, while the Dart API advertises a URI. The app treats a nonempty result only as **write-completion acknowledgement**. It never calls `File(result.path)`, assumes a filesystem destination, tries to reconstruct a content URI, or displays/logs that result. Tests cover content and opaque path-shaped results.
6. Success is withheld until the save future completes. Cancellation reports no saved-waypoint change. Errors use safe messages about destination access/free space; they do not echo platform payloads. A failed write may leave an empty/partial external document. The app does not delete or retry-overwrite it automatically.

Completion means the provider acknowledged write/flush/close, **not an independent reopen/hash check, filesystem fsync guarantee or cloud durability proof**. Android's create-document workflow mediates destination/naming; no existing arbitrary path is silently overwritten by app filesystem code. A user-selected provider remains responsible for its own behavior.

## D. Restore validation, conflicts and transaction guarantees

UI: **Import waypoint backup → picker → preview → Review and restore → Restore now**. Preview has add/identical/conflict counts and a scrollable list of all conflict names. Confirmation repeats the policy/counts. Discard/cancel/back before confirmation never applies the preview.

- `FilePicker.pickFile(type: custom, allowedExtensions: ['json'])` uses Android **ACTION_OPEN_DOCUMENT** for this profile. Actual native code reads provider content into private cache in **64 KiB chunks**. The returned PlatformFile's `length()` and `readAsByteStream()` are used; **never `readAsBytes()` or content-URI-as-filesystem conversion**. A content-only result without a usable file-cache copy is refused honestly.
- The selected size is advisory. Oversize is rejected before Dart reads when known; every actual chunk is counted and rejected before appending over the cap even if size is missing/incorrect. Dart read has a **15-second idle timeout** and **60-second elapsed budget checked on chunks**; a stalled stream is canceled by the idle timeout. This is not a hard end-to-end/native picker deadline. Worker parse validates the entire file before even requesting a database preview.
- Cleanup of plugin-owned caches is best effort in `finally`; the provider's original document and private waypoint/map-library databases are never deleted. The current UI prevents a concurrent map import while this route is active; cleanup is plugin-cache-wide, not arbitrary filesystem deletion.
- Immutable decoded records form the preview. New IDs are additions. Existing IDs are compared across name/coordinates/notes/both timestamps. Identical records are skipped; **all conflicts keep the saved version unchanged**, regardless of which timestamp looks newer. Different IDs remain independent even with identical names/coordinates.
- Preview signature includes saved count and the complete contents of every affected saved ID. The signature is transient, never logged or exported. Relevant changes/count changes invalidate it; unrelated edits with unchanged count do not.
- Apply uses the existing serialized repository queue and **one `BEGIN IMMEDIATE` transaction**. Recompute/check the signature under the write lock, recheck combined 10,000-record capacity, then insert only missing IDs with prepared SQL. No overwrite/DELETE/DROP/replace-everything operation exists.
- Read the final list **inside the same transaction before COMMIT**. Insert/constraint/lock/storage/result-read/commit failures roll back; no partial imported set is accepted. The controller publishes the returned committed list, avoiding a fallible post-commit reload that could misreport success as failure.
- Existing list and marker listeners refresh after commit, without camera recenter or direct GPS/session changes. The existing waypoint-route visibility/lifecycle policy continues to pause positioning while that route covers the map; no additional location API/permission/state change was added.

## E. Privacy and data-safety constraints

Backups contain saved names/coordinates/notes and are **not encrypted/authenticated**. Consent is requested before retrieving/exporting personal locations. Prefer trusted local storage; a cloud document provider can upload files under its own policy even though the app has no online sync/account/cloud integration or upload code.

No live/cached GPS fix, location history, map package, map-library index, Android permission, internal path or private configuration is included. No precise waypoint values, notes, filenames/URIs or platform error payloads are logged by the new application code. Native plugin/provider internals are outside that application logging guarantee; no raw phone logs are collected for this report.

Automated tests use temporary **synthetic** SQLite databases under ignored `build/a007/tests/` and fake document interfaces, never actual personal waypoints. Test coordinates and documentation examples are explicitly synthetic/public map references. No private backup/database/screenshot/location log was read, copied or committed during Android verification. Default exported filenames and all build outputs are ignored, but users must still protect renamed/shared copies.

No destructive replacement, automatic conflict override, online service, background positioning, history, routing, Windows release or schema rewrite. No uninstall/data clear. The existing A006 APK was archived locally under ignored `build/a007/baseline-a006-app-debug.apk` before the build replaced the ordinary debug output.

## F. Automated tests and host verification

Installed Flutter **3.50.0 / Dart 3.14.0**. Final required checks:

| Command/check | Result | Evidence |
| --- | --- | --- |
| `dart format --output=none --set-exit-if-changed lib test tools/make_waypoint_backup_demo.dart` | 37 files, 0 changed; fresh closeout check | `a007-format.txt` |
| `flutter analyze --no-pub` | No issues, 48.1s; fresh closeout check | `a007-analysis.txt` |
| `flutter test --no-pub --reporter expanded` | **139 passed, 0 failures**, 00:13; fresh closeout check | `a007-flutter-tests.txt` |
| `python tools/test_demo_mbtiles.py` | **2 passed**, 0.090s; fresh closeout check | `a007-python-tests.txt` |
| `python tools/test_thika_mbtiles.py` | **2 passed**, 0.240s; fresh closeout check | same |
| `python tools/annotate_thika_previews.py` | success, originals byte-identical | same / closeout checks |
| `flutter build apk --debug --no-pub` | **passed**, 34.2s historical build; accepted APK unchanged, no closeout rebuild/install | `a007-apk-build.txt` |
| APK/merged manifest audit | fresh audit passed; unchanged A006 permission profile | `a007-apk-permissions.txt` / closeout checks |
| `git diff --check` and new-text whitespace audit | passed | closeout checks |

**139 = 92 preserved A006 + 47 new A007 tests:** **15** codec/format, **14** native repository/controller/isolation, **11** document/transfer/adapter, **7** UI/integration.

Coverage: empty/one/multiple records, exact 10,000 boundary and oversize, UTF-8/Unicode/optional notes, full double precision, stable IDs/original timestamps/determinism; corrupt/truncated JSON, wrong app/future version/types/unknown fields, invalid coordinates/text/calendar dates, duplicate JSON fields/IDs and nesting/shape bounds; input/output cancellation/errors/delayed completion/redaction, native cache/opaque-URI contracts, dishonest size, idle/elapsed-budget cancellation; no mutation on malformed input (including real DB byte hash), identical/conflicting/repeated merges, stale previews/capacity, distinct IDs with matching contents, SQLite insert failure on the **second** row with full rollback, failed in-transaction result refresh rollback, snapshot/queued writes/reopen persistence, controller notifications, list/conflict UI, privacy consent, failed restore with no false success, actual geographic markers without camera movement, unchanged MBTiles/mock map index and unchanged active transient location session/no history sidecar.

Development notes: initial analysis reported brace/import style infos, corrected. Initial UI harness incorrectly mixed real isolate/stream-cancellation futures with the widget fake-async clock and used an off-screen lazy-list finder/wrong tooltip/cumulative counter. UI now injects a synchronous-data **transfer fake** and uses correct scrolling/labels/count deltas; ordinary async tests still exercise the **real transfer stream/timeouts/worker decoder**, and repository tests use real native SQLite workers. Assertions for preview/confirmation/refresh/failure were retained. Final runs supersede intermediate failures; no existing tests were removed/relaxed.

The optional `dart run tools/make_waypoint_backup_demo.dart` also passed generation/codec self-checks. It is a helper run, **not an additional Flutter test counted above**.

## G. APK path, size and checksum

- **`build/app/outputs/flutter-apk/app-debug.apk`**
- **231,311,210 bytes**
- **SHA-256 `df9cac95910609100367f5b7139ec59021680ba3ae8c9198fc76814377ab7280`**
- Debug artifact, not production-signed/release-ready. Existing application ID `com.example.offline_navigator`, min SDK 24/target 36 and build toolchain unchanged.
- Final APK `aapt dump permissions` and merged XML confirm the unchanged A006 profile: coarse/fine location, existing debug INTERNET and app-specific AndroidX signature permission. No background location, foreground-service, wake-lock, notification or broad-storage permission. Required geolocator helper remains non-exported with no FGS type. No map/backup fixture was bundled as a new Flutter asset.

## H. User-confirmed physical Android acceptance

**Device: Samsung Galaxy A56 / Android 16. Every physical result below is USER-REPORTED, not independently observed or reproduced by the agent.** The user supplied these results for A007 and authorized local Git closeout. No private waypoint database, private export contents, precise device coordinates, personal screenshots or raw phone logs were requested or accessed for closeout.

| # | User-confirmed action/outcome |
| --- | --- |
| 1 | Updated A007 APK installed successfully using `adb install -r`. |
| 2 | Waypoint backups UI opened with export/import actions visible. |
| 3 | Empty-database export completed: **0 waypoints, 109 bytes**. |
| 4 | Exported empty file was readable; preview showed **0 records**. |
| 5 | Empty restore confirmed successfully without creating records. |
| 6 | Synthetic JSON backup transferred through ADB to Downloads. |
| 7 | Synthetic preview: **2 records / 2 new / 0 identical / 0 conflicts**. |
| 8 | Restore succeeded and both synthetic waypoints appeared. |
| 9 | Reimport preview: **2 records / 0 new / 2 identical / 0 conflicts**. |
| 10 | Confirming duplicate restore left exactly **two waypoints**. |
| 11 | Malformed fixture rejected with **“Malformed JSON or invalid UTF-8 backup. No saved data was changed.”** |
| 12 | Both existing waypoints remained after the failed import. |
| 13 | One synthetic waypoint renamed to **A007 Conflict Test**. |
| 14 | Original-backup preview: **2 records / 0 new / 1 identical / 1 conflict**. |
| 15 | Confirmed restore preserved the edited name; the saved waypoint was not overwritten. |
| 16 | Both waypoints, including the edited one, survived application force-stop and restart. |
| 17 | Populated export succeeded: **2 waypoints, 632 bytes**, with provider write-completion acknowledgement. |
| 18 | Newly exported file was readable; preview showed **2 records / 0 new / 2 identical / 0 conflicts**. |
| 19 | Confirming that restore left both saved waypoints unchanged. |

The **109/632-byte sizes and counts are user-reported application results**, not independent byte-level inspection. Readable preview/round-trip acceptance does not establish byte-for-byte equivalence, filesystem fsync, long-term backup durability or unusual-provider coverage. Export success remains **provider write acknowledgement only**. No personal export file was opened, hashed, copied or added to Git by the agent.

### Historical deployment boundary and remaining physical checks

At the earlier implementation handoff, ADB reported `device`, but a 150-second model query and bounded 15-second retry timed out. That guarded agent attempt stopped before installation/private fingerprint access/transfer/UI interaction. The **subsequent user-reported successful installation and workflows above supersede the former pending status** for those specific checks; the earlier timeouts are historical, not a current acceptance failure. See `a007-runtime-summary.txt` for that distinction. No phone connection, reinstall or data access was needed during this final closeout.

Cancellation and storage-provider error handling remain primarily **automated-test verified**, not fully physically accepted. Physical insufficient-storage, lost-picker/process-death and stress scenarios need further coverage. **Direct SD-card import was not physically tested**. Unusual Android document providers and all map/GPS/marker regression combinations are not covered by this report. Existing A006 user acceptance remains historical; automated map/location tests remain included, without claiming a new full physical replay. Any future checks should be user-operated and reported as general pass/fail only, never private contents or exact coordinates.

## I. Remaining limitations and Git status

- **Core A007 workflows are user-confirmed**, as enumerated in H, not agent-reproduced. Export durability beyond provider acknowledgement and independent byte-level verification of exported contents are **not claimed**. Cancellation/storage-provider failure paths remain primarily automated-test verified; unusual-provider and direct SD-card physical coverage remain incomplete.
- The plugin caches before Dart can check size, and the OS/provider may stall during picking/native copy/save. No app-side byte progress or hard native cancellation/deadline. Input idle/budget guards apply after selection; parser guards are not a native security sandbox.
- Payload cap is not peak-memory usage. Very large notes-heavy collections may exceed 16 MiB and cannot be exported as one v1 backup; there is no automatic split, compression, encryption or selective export. Existing 10,000-waypoint performance/UI limits remain.
- No overwrite conflict resolution/newer-wins UI, provenance/authentication, secure cache erasure or automatic lost-picker/process-death recovery. A crash can leave plugin cache or a partial user document; the SQLite transaction remains the local atomicity boundary. Storage hardware corruption, malicious providers, power loss and COMMIT uncertainty cannot be completely simulated by these tests.
- Standard GPX/GeoJSON interchange, sync/cloud/accounts, production signing and an organization-owned app identity remain outside A007.

Closeout scope is **exactly one authorized local A007 commit on `master`, directly parented by A006 `75bda44dc1193f061ff1ea2621a2b065d62bc9f7`**, containing the original **23 intended files (5 modified, 18 new)**. The commit ID is obtained from Git rather than embedded in its own contents; final parent/inventory/clean-tree verification is reported after creation. No push, remote change, history rewrite or A008 work. The staged inventory/safety audit is recorded in `a007-closeout-checks.txt`; no private DB, backup payload, generated fixture, APK, map, raw GIS download, cache or raw phone log is included in that staging set.

The accepted application/tests/configuration remain byte-identical to the prior A007 checkpoint: **39 files**, aggregate SHA-256 **`1679b4431b9cf8201350928c2c8c99bd2b6ff47cd578dcfdde577ddd50246bfc`** (sorted POSIX path + NUL + working-file bytes + NUL). Closeout changes only README/A007 report/evidence, not application behavior or the accepted APK. The format specification was checked against the implementation and remains unchanged. Existing A006 tests, all location/map/library code, dependencies/manifests, map/source/GIS/license assets and prior evidence remain preserved. Ignored Kenol raw source/package and archived A006 APK are retained locally; do not run `flutter clean` without separately preserving required build-directory field data. No user database or private backup was accessed, exported, modified or deleted.

## J. Recommended next milestone

With the core A007 user-confirmed acceptance recorded, a useful **separately authorized A008 scope** is offline, waypoint-only **GPX interchange**, beginning with explicit field-loss and stable-ID/duplicate policies, bounded parsing, preview/confirmation and non-destructive merge. JSON v1 should remain the lossless native backup format. Targeted physical hardening for cancellation/provider failures remains useful; no online sync, routing or background tracking is implied. **No A008 implementation was started. Stop after this single local A007 closeout; no push.**
