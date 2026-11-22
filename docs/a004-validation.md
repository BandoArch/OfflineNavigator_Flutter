# A004 — persistent map library and safe raster MBTiles importing

## Status and acceptance boundary

**A004 passed its core physical acceptance tests on Samsung SM-A566B, Android 16, as explicitly confirmed by the user at closeout.** Installation/launch, bundled maps, Downloads import, imported-map rendering/selection, force-stop/restart persistence, active-import deletion and continued bundled Thika operation passed. These are user-confirmed results, not a new assistant-observed device run or captured runtime evidence.

**Direct SD-card import and airplane-mode operation specifically with an imported map remain untested.** The bundled Thika map passed a user-confirmed airplane-mode test during A003; that result is not extended to imported maps. Implementation, host automation and the existing Android debug build also pass. The earlier ADB authorization blocker is historical and no longer grounds a pending core-acceptance claim.

## A. Authorized baseline commit

Before implementation, inspected workspace, ignored/untracked files, source/tests, Android configuration, licensing and existing evidence. No credential-looking source files, keystores or private-key matches were found in the candidate commit. `.gitignore` was strengthened for credentials, APK/AAB outputs and temporary import stages; existing build/Dart/IDE/Gradle/QGIS caches remained excluded. Small fixtures, source OSM, font/license notices, QGIS project/layers/scripts and evidence were preserved.

Baseline `flutter analyze`: no issues; `flutter test`: 5 passed; both existing Python suites: 2 tests each passed. Created the one explicitly authorized local commit:

**`7a60efa3f0c993a8902d4210fa715185ec1e785b`**

`Baseline A003: validated offline Thika map and preserved synthetic fixtures`

The closeout milestone records A004 in one descriptive local commit directly on this A003 baseline after rerunning checks and auditing its contents. Use `git log -1 --format=fuller` for the milestone identity. No remote, push, amend or history rewrite is part of closeout.

## B. Dependencies / APIs actually inspected

- Added direct **file_picker 13.3.3** (current pub release at inspection). Resolved Android implementation **android_file_picker 2.1.6**, platform interface **4.2.0**, cross_file **0.3.5+5**. Other federated implementations are transitive packages only; no non-Android application target was generated.
- Promoted existing **sqlite3 3.9.1** and **mbtiles 0.5.1** from transitive to direct dependencies because production code imports them. Their versions were not upgraded. flutter_map **8.3.2**, flutter_map_mbtiles **1.1.0**, path_provider **2.1.6** and existing UI/crypto dependencies remain unchanged.
- Actual file-picker API: `FilePicker.pickFile(...) -> Future<PlatformFile?>`, `PlatformFile.length()` and `readAsByteStream()`; **not** legacy FilePickerResult/withData. Selection cancellation returns null. The Android plugin uses ACTION_OPEN_DOCUMENT for custom files, opens ContentResolver streams and caches using a **64 KiB** native buffer into its UUID-isolated private cache; its cache path construction checks traversal. The app never interprets a content URI as a file path.
- Verified provider ownership: `MbTilesTileProvider.fromPath` owns/closes its database, whereas `MbTilesTileProvider(mbtiles: ...)` does not. `LibraryTileProvider` uses the latter and closes its explicitly owned MbTiles once. `gzip:false` avoids the dependency's eager metadata parser, which assumes optional name/format/version fields; our validated metadata drives the camera instead. No database mutation is needed to fill absent optional metadata.

## C. Architecture and files

New storage modules:

- `lib/features/map_storage/map_record.dart`: metadata, identities, typed MapFailure codes and cancellation token.
- `android_document_import.dart`: current picker adapter, status, private cached-document stream and advisory free-space channel.
- `mbtiles_validator.dart`: bounded read-only SQLite inspection in an isolate, all-tile header/dimension checks, representative Flutter image decoding.
- `map_library.dart`: staged copying, SHA-256 identities, JSON persistence/recovery, bundle provisioning, safe deletion and provider ownership.

UI: new `lib/features/map_viewing/library_home.dart` coordinates initialization, selection/fallback and provider handoff; new `map_library_screen.dart` provides import/progress, inspect/select/delete-confirm actions; existing `map_screen.dart` retains FlutterMap gestures/controls and now accepts validated per-package camera/attribution metadata. Fresh keyed map subtrees prevent stale camera/tile state. Long untrusted names are constrained independently from the active attribution.

Modified `lib/main.dart` to launch LibraryHome. Modified Android `MainActivity.kt` only to expose `StatFs(filesDir).availableBytes` through `offline_navigator/storage`; it takes no arbitrary external path and requires no storage permission. No custom native SQLite or renderer was introduced.

Tests: new `test/map_library_test.dart`, `test/map_switching_test.dart`, `test/document_picker_test.dart`, and original `test/widget_test.dart` extended. `test/fixtures/jpeg256.jpg` is an original, solid-color 256px JPEG used only for image validation, not geography. It can be reproduced with Pillow: `Image.new('RGB',(256,256),(180,200,170)).save(..., quality=85, optimize=False)`.

Also added `.gitattributes` to preserve hashed OSM/binary bytes across Windows checkouts, `tools/make_import_demo.py`, this document and A004 evidence text files. Updated README, pubspec.yaml and pubspec.lock. `.gitignore` improvements are included in the baseline commit.

## D. Import/storage behavior

Dedicated root: `<application-support>/map-library/`. App-generated staging names `import-<hex timestamp>.part`; accepted imported files use **SHA-256.mbtiles**, never document-provider names. Matching content (including bundled-map hashes) reports a duplicate; same-named documents with different content do not overwrite one another.

Flow:

1. Pick one `.mbtiles` document via the system picker. The extension is an advisory selection check, never a storage path or proof of validity.
2. Android plugin caches the source in bounded native chunks. Our copying phase reads its byte stream, uses awaited writes no larger than **64 KiB**, enforces known/observed length limits and rejects early/changing streams. No complete import is loaded into Dart memory.
3. When available, StatFs checks **remaining** storage after picker caching against source length + **16 MiB reserve**. Disk-full/permission/timeout/read failures return useful errors. Actual filesystem failures remain authoritative even after a successful preflight.
4. Flush/close the staged file; streamed SHA-256 duplicate check; isolated validation plus representative decode; check cancellation; promote via same-directory rename. Atomically replace library.json only after successful promotion. Roll back a new package if persistence fails.
5. Failure/cancellation closes writers and deletes only new owned staging/promoted files. Cleanup errors preserve the original failure and produce a warning; startup retries cleanup of recognized stages. Picker cache is cleared after the operation and on the next normal startup after a crash. Original provider documents are never deleted or written.

**Picker limitation:** its native caching phase exposes only coarse status, not byte progress, reliable pre-cache size/free-space checks or app cancellation. Back cancels selection; app Cancel is offered only after the cached source returns. Temporary room for cache + final copy is needed. Cancellation during validation takes effect after the current bounded validation operation completes. A stalled source stream has a 30-second idle timeout. No import-resume protocol is implemented.

## E. Supported profile / untrusted-data handling

Deliberately conservative first profile, not every legal MBTiles variant:

- Standalone SQLite header; rollback-journal format. WAL-mode packages are explicitly rejected and should be checkpointed/exported first. Validation opens a **read-only immutable URI** with query_only, trusted_schema=OFF, 2 MiB page cache and mmap disabled. Viewer databases also open read-only; accepted files are never rewritten. No SQL from metadata is executed, no extensions loaded, no HTML attribution rendered.
- Ordinary `metadata(name,value)` and `tiles(zoom_level,tile_column,tile_row,tile_data)` tables. Views, triggers, virtual tables, overlarge schema declarations and absent/partial/non-unique coordinate lookup indexes are rejected. The unique index must be exactly `(zoom_level,tile_column,tile_row)` for reliable indexed tile access.
- PNG/JPEG only; PBF/vector/WebP declared formats fail clearly. 256/512px square tiles, <=2 MiB compressed each, <=1 GiB package, <=2,000,000 tiles, integer zooms **0–22**, valid x/TMS row ranges. Every tile's format/dimension header is checked using bounded prefixes and an incremental SQLite cursor. JPEG SOF must be in its first 64 KiB. At most six complete representative tile blobs (opposite indexed corners at low/mid/high zooms) are passed to Flutter decoding, with image/codec/buffer resources disposed.
- SQLite quick_check, positive tile count, finite WGS84 bounds within Web Mercator latitude, ordered non-crossing longitude bounds, valid center/zoom and spatial overlap between declared bounds and TMS-interpreted tile extents. Explicit `scheme=xyz` is rejected. Generic numeric validation **cannot prove geographic north/south truth** when metadata is absent or incorrect; A002/A003 independent geographic tests are retained unchanged.
- Metadata <=256 rows, <=128-byte keys, <=4096-byte values, <=64 KiB values total; duplicate keys and non-text values fail. Optional name/format/bounds/center/minzoom/maxzoom/attribution are handled without rewriting the map: absent name/attribution shown as absent, format inferred from actual headers, missing bounds explicitly marked **tile-derived**, stored zoom range used, with an existing stored level selected when optional center/default zoom is absent. Declared zoom conflicts fail. Polar and antimeridian-crossing coverage are unsupported.
- Background validation has a **30-second result budget**; its isolate is terminated/awaited on timeout. Native SQLite calls may delay isolate shutdown until the native call yields; this is **not a hard real-time sandbox guarantee**. The profile bounds application work but is not a security sandbox against unknown SQLite/decoder vulnerabilities. Keep these dependencies patched. Not every tile's full compressed contents/CRC is decoded; later tile failures remain visible and allow choosing another map.

Attribution is package-supplied inert text, not proof that a user-imported map is legally licensed. Users must have rights to imported data. Thika's original OSM attribution/licensing remains intact.

## F. Persistence / switching / deletion

`library.json` version 1 stores imported map metadata and selected identity. Stage write is flushed and renamed on the same app-owned filesystem. Bounds: **100 total maps** and **1 MiB index**. Bundles are supplied from protected app constants and are not deletable regardless of JSON contents.

On startup, missing entries are skipped with a warning. Corrupt indexes are quarantined (not discarded); valid orphan packages named with verified hashes can be revalidated/recovered. Unknown files and invalid orphans are left alone; symlinks are not adopted. A lost selection falls back to Thika. An existing selected file that no longer validates also falls back to Thika with a notice.

Switching pre-opens/revalidates/checksums the candidate before changing the current map or persisted selection. An opening or index-write failure disposes only the candidate and retains the working map. On success, a keyed MapScreen/TileLayer is rebuilt from actual validated bounds/center/zoom and attribution; old TileLayer disposal closes its provider. A pre-opened provider not yet handed to its widget is also closed if its parent unmounts. An active import can be deleted only after a successful switch to Thika and a frame-boundary provider teardown. Service-level guards also reject active/bundled/path-traversal deletion. Only the exact hash-named file under the library directory is removed. No waypoint or unrelated directory is touched.

The existing A003 private bundle copies outside map-library/ are intentionally not destructively cleaned during this upgrade. They may use a few additional MiB until a later explicit migration policy exists.

## G. Automated verification

Implementation checks, rerun for the local milestone closeout (no production code changes during closeout):

- `dart format --output=none --set-exit-if-changed lib test`: passed, 14 files, no changes.
- `flutter analyze`: **no issues**.
- `flutter test`: **30 passed**.
- `python tools/test_demo_mbtiles.py`: **2 passed**.
- `python tools/test_thika_mbtiles.py`: **2 passed**; previews re-annotated afterward, unchanged from baseline.
- `git diff --check`: passed (only normal Windows newline-conversion notices).

Host tests use **real sqlite3 native assets and actual Flutter image decoding** for PNG/JPEG validation; no native-asset failure was suppressed. Widget switching tests use deterministic in-memory library/provider doubles, not real document UI or network tiles. Persistence/import tests use isolated project-local test directories and actual file/database operations.

Coverage includes successful streamed import/reopen/read-only source preservation, invalid SQLite, WAL, vector format, absent required table, optional metadata derivation, malformed/oversized metadata and images, invalid coordinates/bounds/TMS scheme, views/absent index, duplicate hashes and filename collisions, interrupted/short/cancelled/oversized copies, ENOSPC and permissions via injected failures, restart persistence/corrupt-index/orphan recovery, missing-file fallback, protected deletion, real provider idempotent disposal, keyed map switching and camera reset, candidate-open and persistence rollback, active-provider close-before-delete, saved-map fallback, picker API/cancellation/content-URI safety, and attribution independent of long untrusted names. Existing A002/A003 tests were preserved, not weakened.

Evidence: `docs/evidence/a004-flutter-tests.txt` and `a004-closeout-checks.txt` record the closeout rerun; `a004-apk-build.txt` and `a004-apk-permissions.txt` preserve the implementation build. `a004-adb-status.txt` is a **historical, serial-redacted** authorization-blocker snapshot, not current device status or evidence against the later user confirmation.

## H. Build output

`flutter build apk --debug`: **passed** (final build 13.9 seconds; initial dependency build 332 seconds). No SDK install/configuration change was required.

- Verified path: **`build/app/outputs/flutter-apk/app-debug.apk`**
- Size: **230,597,851 bytes**
- SHA-256: **f25c8abc09607774c413b311ca4e69edb0cf15099b160694d5689a54b6a00d87**
- Versus A003 225,365,587 bytes: **+5,232,264 bytes (+2.32%)**; universal debug APK, not a release-size claim.

AAPT permission dump confirms only the existing debug INTERNET permission plus AndroidX's app-specific dynamic-receiver permission; **no location, broad storage or MANAGE_EXTERNAL_STORAGE permission**.

Bundled files unchanged:

- Synthetic SHA-256 `7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761`.
- Thika SHA-256 `0f19402dece1b41545e72795aa89ad3c0edd80d085a40d1033f9e038fcc52b2e`.
- Reference OSM rechecked unchanged: `7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447`.

## I. User-confirmed physical acceptance

Device: **Samsung SM-A566B, Android 16**. Evidence source: the user's explicit A004 final-acceptance report, not assistant-observed ADB output. The user confirmed all nine results:

1. The updated A004 APK installed and launched successfully.
2. The bundled Thika map still rendered correctly.
3. Map Library displayed both bundled maps.
4. An external **2,121,728-byte** Thika test MBTiles file was transferred to Android Downloads.
5. Android's document picker imported it successfully.
6. The imported map loaded correctly and became selected.
7. The selection survived a **full force-stop and application restart**.
8. Deleting the selected imported map succeeded.
9. The protected bundled Thika map remained intact and functional afterward.

The prior unauthorized-ADB snapshot predates this confirmation. No new device access, reinstall, phone-data extraction, Android screenshots or runtime-log collection was performed for this closeout.

The reproducible local helper remains `python tools/make_import_demo.py` (refuses to overwrite). Its output is `build/a004-manual/thika_import_check.mbtiles`, **2,121,728 bytes**, local SHA-256 **301b77d71900cb82e30a3e03861390eaa4e51a2463d40c0a75704a1711e8410b**. Only the test copy's package name changes; real tiles, coverage and attribution are unchanged. The user's phone report confirms the transferred file's size, not a phone-side checksum measurement.

Not claimed as physically tested: **direct SD-card import**, **airplane-mode browsing with an imported map**, cancellation/duplicate-error UI paths, preservation of the original Downloads document after deletion, or new A004 gesture/attribution inspections beyond the nine reported results. Relevant storage/lifecycle behavior has host test coverage, but that is not substituted for human Android checks. Bundled Thika's manual A003 airplane-mode result remains valid only for that baseline test.

## J. Remaining limits / next milestone

Core physical acceptance is complete by user confirmation; remaining device coverage includes direct SD-card import and imported-map airplane-mode browsing. The picker cache phase lacks pre-copy quota/cancellation control; valid view-backed/WAL/vector/other image-size MBTiles are intentionally unsupported; large packages may exceed validation budgets. Missing/sparse tiles cannot be repaired or georeferenced by generic validation. Attribution HTML is inert text. Original document grants are not persisted because the accepted map is an app-private copy.

A possible later A005 can address remaining provider/offline coverage and harden crash/cancellation/disk-pressure behavior and large-package performance, subject to new authorization. **No A005 work, GPS, routes or waypoint persistence is started by this closeout.**

## K. Workspace/Git safety

All source/project writes stayed in OfflineNavigator_Flutter; automated test cleanup is limited to newly generated project-local test directories. No reference simulator/native/firmware file was modified and no SDK/Gradle/QGIS cache was edited manually. Normal Flutter/Pub/Gradle dependency resolution was used, with no major system installation. No online map source was introduced. The closeout audit compares the complete candidate against baseline `7a60efa`, scans candidate text and filenames for credentials/private-key material, reviews new evidence and the original JPEG fixture, and verifies that intended source, tests, assets, GIS scripts and documentation are tracked. A004 evidence contains no raw phone data or device serial; the old ADB snapshot is explicitly historical and serial-redacted. APKs, temporary test/import files, local build/SDK/IDE/Gradle/QGIS caches and raw local logs remain ignored and unstaged. Existing assets, GIS provenance and scripts remain unchanged from A003; test-generated previews were re-annotated and confirmed unchanged as well. The audit covered **92 tracked/intended candidate files**, including **69 text files** scanned for high-signal credentials; no such material or forbidden generated/cache filenames was detected. The original JPEG fixture has no EXIF or comment metadata. The milestone includes only intended A004 source, tests, configuration, reproducible helper, documentation and sanitized text evidence. There is no configured remote and nothing was pushed.
