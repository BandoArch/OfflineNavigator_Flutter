# A005 — persistent offline waypoint management

## Status and baseline

**A005 passed its full core Android waypoint workflow on Samsung Galaxy A56 (SM-A566B), Android 16, as USER-CONFIRMED at closeout.** Creation, list/marker display, search/FIND, editing, force-stop/relaunch persistence, synthetic/Thika map switching and confirmed deletion passed. The agent did **not** personally observe or independently replay these seven actions. Earlier agent-observed installation/schema checks remain separate historical evidence. Host tests and the existing debug build also pass.

Baseline confirmed before changes: branch `master`, clean working tree, HEAD **5b7c4dc2f08458c022071266ef937256f98216c9** (A004). Baseline analysis had no issues and all **30 Flutter tests** passed. A004's human-confirmed map/import/library acceptance is preserved as historical evidence, not claimed as A005 waypoint acceptance. The user separately authorized one descriptive local A005 milestone commit at closeout, directly on this A004 baseline after verification. No push, remote creation or history rewrite is authorized or performed.

## A. Changed files and dependencies

No dependency additions/upgrades, manifest changes, Android location permissions, new platform targets or state-management packages. Reused sqlite3 **3.9.1**, path_provider **2.1.6**, FlutterMap **8.3.2**, latlong2 **0.10.1** and the existing material_ui widgets; Flutter **3.50.0** / Dart **3.14.0**.

Added:

- `lib/features/waypoints/waypoint.dart`: typed input/record, validation and text normalization.
- `waypoint_repository.dart`: serialized worker-isolate SQLite operations and transactional schema initialization.
- `waypoint_controller.dart`: app-session state independent of selected maps and their widget lifetimes.
- `waypoint_screens.dart`: list/filter, creation/editing, details, FIND and confirmed deletion.
- `waypoint_markers.dart`: geographic MarkerLayer with accessible tap targets.
- `test/waypoint_repository_test.dart`, `test/waypoint_widgets_test.dart`.
- This report and curated `docs/evidence/a005-*.txt` evidence.

Modified `lib/features/map_viewing/library_home.dart` to own the waypoint session and dispose it independently of map switches; `map_screen.dart` for the Waypoints action, current-center creation, FIND and marker layer. Updated README and `.gitignore` (private `.sqlite` databases/sidecars excluded). No A004 tests, map-storage services, assets, GIS files/scripts or prior validation reports were modified.

## B. Database schema, location and migration policy

Private path: **`<application-support>/waypoints/waypoints.sqlite`**, on Android **`files/waypoints/waypoints.sqlite`** under this app's sandbox. It is a sibling feature directory, **not inside `map-library/` and never an MBTiles database**. Map import, switching, deletion and index recovery have no waypoint-file access.

Schema **user_version=1**, **application_id=0x4f4e5750** (`ONWP`):

| Column | SQLite type / purpose |
|---|---|
| `id` | TEXT PRIMARY KEY NOT NULL; 32 lowercase hex characters generated from 128 secure random bits |
| `name` | TEXT NOT NULL; 1–120 Unicode scalar values after normalization; not unique |
| `name_key` | TEXT NOT NULL; derived Dart-lowercased name for literal case-insensitive search |
| `latitude` | REAL NOT NULL; WGS84 degrees, Web Mercator range |
| `longitude` | REAL NOT NULL; WGS84 degrees, −180…180 |
| `notes` | nullable TEXT; at most 4000 Unicode scalar values |
| `created_at` | INTEGER NOT NULL; UTC epoch milliseconds |
| `modified_at` | INTEGER NOT NULL; UTC epoch milliseconds, >= created_at |

Index: `waypoints_name_key(name_key,id)`. SQL checks enforce lengths, numeric ranges and timestamp ordering. The repository enforces a **10,000-record limit** inside the create transaction.

Migration strategy: **only an empty/unclaimed v0 database is initialized to v1**, with schema/index/application ID/version committed together in `BEGIN IMMEDIATE`. A nonempty unknown v0 file, foreign application ID, newer/unsupported version, malformed schema or integrity error is reported and **preserved**, never dropped, replaced, renamed away or automatically reset. Future versions require explicit transactional migrations; no v2 migration or downgrade is claimed. Existing v1 data is reopened without recreation.

All SQL I/O runs in **Isolate.run workers**, not the Flutter UI isolate. Each operation opens a short-lived connection, sets a 3-second busy timeout, performs version checks and closes in finally; statements also close in finally. Connections/statement handles never cross isolates. A per-repository future queue serializes accepted work. Create/update/delete use explicit transactions; an error rolls back, with connection close as the final cleanup boundary. Reads and initialization run off the UI thread too. Accepted work is allowed to finish if its screen unmounts; no live SQLite handle is held for a widget lifetime.

## C. Repository API and validation

`WaypointRepository.open(path)` initializes/checks the independent database. API:

- `create(WaypointInput)` → committed Waypoint.
- `list()` → ordered records.
- `getById(id)` → Waypoint or null.
- `searchByName(query)` → literal substring results using bound `instr(name_key,?)`.
- `update(id, input)` → same ID/creation time with new fields and modified time.
- `delete(id)` → deletes exactly one ID; missing IDs report an error.
- `close()` → rejects new requests and awaits already accepted work.

All data values, including IDs/search strings, use prepared statements with bound parameters. No waypoint text becomes SQL. Schema/PRAGMA SQL is constant except trusted application-version constants. SQL errors become recoverable WaypointException messages; files/data are not destructively reset. The controller keeps the last successfully loaded snapshot if reload fails, displays a warning and offers retry. A committed save updates session state from its returned record instead of misreporting success as failure if a subsequent refresh would fail.

Coordinates are always **latitude then longitude**, with named fields and separate numeric editors. Supported: finite latitude **[-85.05112878,+85.05112878]** (Web Mercator's usable range) and longitude **[-180,+180]**. Geographic poles are intentionally unsupported. NaN/infinity/out-of-range/unparseable input is rejected, never changed to zero. Decimal-point input and WGS84 ordering are explained in the editor.

Name whitespace is trimmed/collapsed; 1–120 Unicode scalar values required. Notes normalize line endings/within-line whitespace while retaining paragraph breaks, trim outer whitespace and become null when empty; <=4000 scalars. Unsupported control characters fail. Duplicate names are legal and independent IDs remain stable across editing/deletion. UTC milliseconds are persisted; timestamps are converted to local time only for display. Modified time is `max(current UTC time, previous modified time + 1 ms)` to remain monotonic even if the clock moves backward. IDs and creation times do not change on edit.

## D. UI and marker behavior

- A visible **Waypoints** pin action is added beside Map library. New waypoint starts from the **actual panned map camera center**, never the package's original center or a fake GPS position. Proposed numeric coordinates remain editable before Save.
- Name/coordinate validation appears in fields; other validation/storage errors retain the form and entered text for correction/retry. Save is protected against double submission/navigation during commit. Cancel/back before Save does not write anything.
- After creation, navigation returns to the map and FIND centers a covered point. The list filters its loaded snapshot with the same normalized/Dart-lowercased literal substring semantics as the repository search. Names and explicitly labeled Lat/Lon are shown. Tap a row or marker for details, notes and local timestamps; Edit preserves identity; deletion confirms the selected name/coordinates and calls delete by stable ID.
- FIND uses the actual waypoint position and preserves current zoom within the active package's min/max. Out-of-bounds points stay stored/listed with a clear warning; they are **not drawn or falsely centered onto the map boundary**. A covering package must be selected separately. No automatic map download/switch or GPS behavior is implied.
- `WaypointMarkers` is a FlutterMap **MarkerLayer after TileLayer**. Points use LatLng(latitude,longitude), center-aligned 48×48 accessible IconButton targets, upright counter-rotation, white circular backgrounds and restrained rust-colored bullseyes. Marker points remain geographic while FlutterMap handles pan/zoom/rotation. Markers are never baked into tile images.
- The Home-owned ChangeNotifier session survives keyed map-provider replacement; deleting an imported map does not dispose/reset waypoint storage. Create/edit/delete notify both map markers and open list/details widgets. Existing map gestures, attribution, tile-error handling and zoom/recenter controls remain intact. No long-press shortcut was added, avoiding gesture conflicts.

## E. Automated verification

Final implementation verification, repeated at milestone closeout without changing source behavior: **54 Flutter tests passed, 0 failed** — all original **30 A004 tests** plus **17 waypoint model/repository/controller tests** and **7 waypoint UI/map tests**. `flutter analyze --no-pub`: **no issues**. `dart format --output=none --set-exit-if-changed lib test`: **21 files**, formatting clean with no source changes.

Existing Python suites: `tools/test_demo_mbtiles.py` **2 passed**, `tools/test_thika_mbtiles.py` **2 passed**; previews re-annotated afterward and remain unchanged from A004. `git diff --check`: clean except normal Windows newline-conversion notices (no whitespace errors).

Coverage includes numeric/Unicode/text boundaries, UTC/clock rollback, actual native SQLite CRUD and reopening, empty-v0 initialization/current-v1 reopening/newer-version and foreign-ID refusal, corrupt/unknown schemas preserved byte-for-byte, missing database not recreated during operations, prepared-statement injection resistance, duplicate names/independent IDs, SQL update rollback/retry, queued writes/disposal, persistence after repository restart, imported-map deletion/index recovery independence, last-good snapshot on reload failure, current-camera creation, marker point/pixel placement during pan/zoom/rotation, case-insensitive FIND, coverage/zoom constraints, out-of-coverage creation, edit identity, cancelled creation/edit/deletion, confirmed deletion, failed-save retry, and preservation across keyed map switches/active-import deletion.

Repository tests use real sqlite3 native assets and temporary databases under **`build/a005-tests/`**; only each test's own newly created directory is cleaned. Widget tests use deterministic repository/provider doubles and real FlutterMap camera/marker widgets without network tiles. SQLite/decoder errors were not suppressed and A004 assertions were not weakened.

Development failures: the first combined widget run reached **44 passes / 1 failure** and then stalled (300-second harness timeout); an isolated reproduction had **0 passes / 1 failure**. The fake repository/controller futures had been created in outer setUp's real-async zone, leaving UI test saves pending. Initializing the UI-test session inside each fake-async widget zone fixed this without production workarounds or dropping assertions; targeted **7/7** and final **54/54** runs pass. Earlier brace-only lint findings were corrected; no unresolved failures remain.

Evidence: `docs/evidence/a005-analysis.txt`, `a005-flutter-tests.txt`, `a005-python-tests.txt` and `a005-closeout-checks.txt` record the closeout rerun; `a005-apk-build.txt` and `a005-apk-permissions.txt` preserve implementation build evidence. `a005-runtime-summary.txt` is explicitly historical agent-observed startup/schema evidence, not an independently replayed waypoint-acceptance run. The seven later physical results below come from the user's report. Raw local build/runtime logs remain ignored, not source deliverables.

## F. Android build / artifact

`flutter build apk --debug`: **passed**, final Gradle run **22.8 seconds**.

- Path: **`build/app/outputs/flutter-apk/app-debug.apk`**.
- Size: **230,636,265 bytes**.
- SHA-256: **19d7d689f198a51e5d8c49a8f0d53d7f9ccee169d5b2aad45a90faa2d7cd1fff**.
- No release/Windows build was produced. Existing debug signing/package ID remain unchanged.
- AAPT permissions remain debug INTERNET plus the app-specific AndroidX dynamic-receiver permission; **no location or broad storage permission**.

## G. Physical Samsung verification

### USER-CONFIRMED core acceptance

Evidence source: the user's explicit final Android acceptance report for **Samsung Galaxy A56 / Android 16**. The user confirmed:

1. Created and saved **Test Waypoint 001**.
2. Confirmed its presence in the waypoint list and as a geographic marker on the Thika map.
3. Searched by name and successfully used **FIND** to recenter the map.
4. Edited its name to **Test Waypoint Edited**; the marker remained correctly located.
5. Force-stopped and relaunched the app; the waypoint and marker survived.
6. Switched to the synthetic map and back to Thika; the waypoint remained saved and its marker reappeared correctly.
7. Deleted the edited waypoint with confirmation; both its list entry and geographic marker disappeared.

These are **USER-CONFIRMED tests**, not agent-observed actions or an independently replayed device run. No new phone access, row-data extraction, reinstall, screenshots or operation-log collection was performed during closeout. No coordinate values, phone-side checksum or unreported UI details are inferred from this confirmation.

### Historical agent-observed implementation checks (before acceptance)

Device was connected/authorized: Samsung **SM-A566B**, Android **16**. The final APK was installed with **`adb install -r` → Success**, without uninstall, clearing data or changing lock settings. `am start` returned Starting and a running app PID was observed. The app's **`files/waypoints/waypoints.sqlite` existed as a 16,384-byte private file** after initialization and was retained through the final replacement install/start. A read-only schema-only snapshot confirmed **user_version=1, application_id=ONWP, all eight expected columns and quick_check=ok**. No waypoint rows were selected during this inspection and the temporary private snapshot was removed immediately. This establishes actual Android native-database initialization, not waypoint CRUD acceptance.

During the earlier implementation run, the phone repeatedly became locked/asleep and focused NotificationShade; that run's final checks showed **`isKeyguardShowing=true`**. Waking the screen did not unlock it. No credentials, keyguard-dismissal bypass or lock-setting changes were attempted. A transient clear-keyguard flag was not treated as map evidence because the app was not stably visible. No valid A005 app screenshot is claimed; a system/lock-screen capture was discarded rather than published as map evidence.

PID-filtered final-startup logcat was inspected (553 lines): no unhandled Dart/SQLite exception, fatal app crash or local MBTiles tile error found in that snapshot. Observed Android diagnostics include ashmem pinning deprecation and a Skia optional font-customization-file warning; these are disclosed, and absence of waypoint-operation errors is **not** claimed because the agent did not execute those operations during that earlier locked-device attempt.

The former locked-device blocker is superseded for **core acceptance** by the user's seven later confirmations. New operation-specific log inspection and app screenshots remain uncollected; successful human actions do not imply an agent log review of those actions. Cancellation/error-path UI cases, coordinate edits, stress/performance cases and waypoint persistence specifically while deleting an imported map are not added to physical coverage by this report; relevant host tests remain separate. Direct SD-card import and imported-map airplane-mode coverage remain untested from A004, and bundled Thika's A003 airplane-mode result is not expanded into an A005 waypoint/offline test claim.

## H. Known limitations

- Core Android waypoint acceptance is complete by user confirmation, not agent replay. Physical error/stress coverage and operation-specific logs/screenshots remain limited as described above.
- No GPS/location permission, routes, online map source/download, sync, waypoint export/import/backup UI or application-level database encryption. Uninstall/data clear can remove annotations; do not reset a database as an error-recovery technique.
- Simple lowercasing, not locale-specific full case folding/diacritic or Unicode-normalization matching. Names may duplicate; coincident markers overlap, so use the list to reach each ID. Markers are unclustered; the 10,000-record upper bound is not a phone-performance benchmark.
- Declared package bounds are not proof that every enclosed location/zoom has an actual tile. Sparse-package gaps remain blank and tile errors remain visible. No automatic covering-map selection or polar/antimeridian map support was added.
- Search/list/markers use a loaded session snapshot; writes are serialized and SQLite work is off the UI isolate, but large-set rendering/search performance needs device measurement. No cancellation of an in-flight committed Save is offered; wait for Saving to finish before force-stopping.
- Unknown schemas are preserved/refused. There is no automatic repair or unimplemented future-version migration.

## I. Git / workspace safety

Closeout records **one local A005 milestone commit on `master`**, with parent **5b7c4dc2f08458c022071266ef937256f98216c9**; use `git log -1 --format=fuller` for its identity. Implementation and new test-file hashes were recorded before closeout and rechecked afterward: **no implementation behavior or tests were changed during closeout**. Only documentation/evidence were updated. The audit covered **107 tracked/intended files**, including **84 text files** scanned for high-signal credential material, with no such findings or forbidden artifact/cache filenames detected. The intended commit was reviewed for generated artifacts, raw device logs and private phone data; only intended source, tests, ignore rules, documentation and curated text evidence are included. No remote/push, history rewrite or protected-reference-project write. No SDK/QGIS/Gradle cache manipulation, global installation or dependency upgrade. No phone actions occurred during closeout; earlier raw phone logs remain in ignored workspace scratch space.

A004 map-storage code, assets/GIS hashes and existing tests are preserved; waypoint storage is independent. Synthetic package SHA-256 remains **7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761**, Thika **0f19402dece1b41545e72795aa89ad3c0edd80d085a40d1033f9e038fcc52b2e**, preserved source OSM **7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447**. No map fixture was overwritten. APKs, private SQLite databases, sidecars and local test/runtime files are ignored. No raw phone data, credentials or invalid lock-screen screenshot was added to documentation.

## J. Readiness for A006 — Real Android GPS (not started)

**A005 is an accepted baseline for separately authorized A006 GPS work.** Offline maps and independent waypoint persistence are verified, but no live-location service, permission, dependency or GPS UI has been added by closeout.

A006 should define foreground location/permission behavior (including denial, approximate/precise access and disabled services), real-fix accuracy/time/staleness handling, a distinct live-position marker, and user-controlled recenter/follow behavior that respects map coverage and manual panning. Test actual Android lifecycle/offline behavior on the Samsung without overwriting waypoint records or inventing a position. Background tracking, routing and online map services require separate scope. Waypoint backup/export, clustering and stress coverage remain future backlog, not work silently implemented here.

**Stop after the A005 milestone; A006 has not been implemented.**
