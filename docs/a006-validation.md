# A006 — opt-in foreground Android positioning

## Status and baseline

**A006 accepted for its core foreground-positioning workflows: implemented, host-validated, built/replacement-installed, and USER-CONFIRMED on Samsung Galaxy A56 / Android 16.** The user subsequently supplied the physical results recorded below, including Kenol import, covered positioning/recenter/follow, lifecycle recovery and airplane-mode operation. These were **not independently reproduced by the agent**. The earlier locked-phone startup was deployment metadata only, not physical acceptance. The user authorized exactly one local A006 closeout commit; no push or A007 work is authorized.

Started on clean `master` at accepted A005 commit **`c4c2d24797b6ca523ce80a1198a2b2cfd8ce22c6`**. Baseline `flutter analyze --no-pub`: no issues; baseline Flutter tests: **54 passed**. A004/A005 source, tests, bundled map/source assets, licensing, GIS tools and previous evidence remain preserved. Protected legacy workspaces were not modified. Android remains the only application/release target; no Windows build was attempted.

## Dependency review

Pinned direct dependency **`geolocator: 14.1.2`**, the maintained candidate confirmed through pub.dev's package API. Its declared Dart `^3.5.0` / Flutter `>=2.8.0` requirements are compatible with installed **Flutter 3.50.0 / Dart 3.14.0**. MIT (Baseflow) license reviewed; normal Flutter dependency license bundling applies. References: [package](https://pub.dev/packages/geolocator/versions/14.1.2), [Android implementation](https://pub.dev/packages/geolocator_android/versions/5.2.1), [upstream](https://github.com/Baseflow/flutter-geolocator).

`pubspec.lock` resolved these additions:

| Package | Locked version |
| --- | --- |
| geolocator | 14.1.2 |
| geolocator_android | 5.2.1 |
| geolocator_platform_interface | 4.4.1 |
| geolocator_apple | 2.4.3 |
| geolocator_web | 4.1.4 |
| geolocator_windows | 0.2.5 |
| geolocator_linux | 0.2.6 |
| geoclue | 0.1.1 |
| gsettings | 0.2.8 |
| package_info_plus | 10.2.2 |
| package_info_plus_platform_interface | 4.1.0 |

There were **no unrelated upgrades**. One existing transitive resolution changed: `dbus` **0.8.0 → 0.7.15**, required by geolocator's Linux dependency path (`geoclue 0.1.1` requires `dbus ^0.7.3`). The federated dependency graph includes non-Android implementations but creates no new app targets. Other existing dependency versions remain unchanged. No `pub upgrade`, SDK/QGIS upgrade, global PATH/install change, or manual cache edit was performed. Pub/Gradle performed the normal dependency resolution required by the authorized addition.

Reviewed the actual installed Android source/API, not just README examples:

- `AndroidSettings` accepts high accuracy, 5-second requested interval, distance filter 0 and `maxUpdateAge: Duration.zero`. This discourages an initial historical Fused fix; validation still treats any old fix as last-known. High accuracy is a request, not proof of precise permission or satellite-only GNSS.
- `PermissionManager` requests both manifest coarse/fine definitions together. No background permission exists. Android's `checkPermission()` alone cannot reliably identify permanent denial; an explicit `requestPermission()` result can. The controller retains that result until a grant is reported.
- `getLocationAccuracy()` distinguishes reduced/precise **access**, separately from each fix's metre accuracy. Failure to read precision yields unknown, not invented precise access.
- The public one-shot `getCurrentPosition()` future has no lifecycle cancellation handle. Instead, **one cancellable position stream** acquires the first fresh fix under a controller deadline, then continues updates. No concurrent one-shot request, last-known API request, or duplicate position subscription is created.
- Android's `LocationMapper` always supplies location coordinates and its timestamp; it conditionally supplies horizontal accuracy. The adapter checks `Position.hasAccuracy`, so the plugin's missing-accuracy numeric fallback cannot become a zero-metre estimate. Timestamps are typed `DateTime`; nonfinite/malformed platform fields fail conversion and become a safe provider error. No map center or fabricated time is supplied by application code.
- `GeolocatorPlugin` binds `GeolocatorLocationService` at engine attachment. `StreamHandlerImpl` needs that helper even on its ordinary non-notification path. **Deleting the service breaks the plugin**. `foregroundNotificationConfig` is never set; the native `startForeground`/background-mode/wake-lock path is not selected.
- Android implementation uses Play Services location 21.2.0 with LocationManager fallback. System location can use network assistance; this app adds no location upload, online tiles, geocoding or analytics. Offline operation was subsequently user-confirmed in airplane mode with Wi-Fi/mobile data disabled, but high accuracy and that test do not establish satellite-only GNSS or precise measurement accuracy.

## Files and ownership

New implementation:

- `lib/features/location/location_model.dart`: plugin-free provider interface, fix model, typed permission/precision/phase/failure enums and validation.
- `lib/features/location/android_location_provider.dart`: geolocator adapter, fixed foreground-only settings, typed safe errors and settings links. Platform error payloads and `Position.toString()` are never logged or surfaced.
- `lib/features/location/location_controller.dart`: opt-in in-memory state, bounded/cancellable waits, service/permission monitoring, first-fix deadline, staleness, lifecycle/cancellation guards and follow/recenter intent.
- `lib/features/location/location_widgets.dart`: scrollable status/coordinates/time/access/accuracy panel, distinct person/dot marker and metre accuracy circle.

Integration changes:

- `lib/features/map_viewing/library_home.dart`: owns the location session alongside the independent waypoint session; observes app lifecycle; suspends location while the map library covers the map; passes the same session through keyed map replacement.
- `lib/features/map_viewing/map_screen.dart`: explicit consent and My location action, recenter/follow controls, gesture cancellation, coverage checks, location layers and waypoint-route visibility suspension. Package-center recenter remains a different control and never becomes GPS data.
- `android/app/src/main/AndroidManifest.xml`: only foreground coarse/fine declarations plus defensive merge removals; required bound helper retained without an FGS type.
- `pubspec.yaml`, `pubspec.lock`: reviewed dependency above. `README.md` and this report: current behavior and evidence boundary.

New tests: `test/location_controller_test.dart`, `location_widgets_test.dart`, `location_storage_isolation_test.dart`, and reusable synthetic `location_fakes.dart`. Existing test files are unchanged.

Seven new evidence files under `docs/evidence/a006-*`: analysis, Flutter tests, Python tests, final APK build, APK permissions, runtime summary and closeout checks. No APK, private data, raw phone capture/log or generated cache is intended as source.

## State, acquisition and lifecycle

- **Off on every new process/session.** Constructing Home/the provider performs no permission/service/position API calls. The native plugin may bind its idle helper when Flutter registers plugins; that is not location acquisition or permission requesting.
- Only **My location → Enable location**, or the user's explicit **Retry location**, can request runtime permission. Not now/dismiss changes nothing. No automatic settings changes, permission grants or mock injection. Settings links require a user selection and report failure without breaking the map.
- States distinguish off, checking, acquiring, current, stale, paused, services disabled, denied/revoked, permanently denied, timed out and unavailable/error. Approximate/precise/unknown access is separate typed state.
- Metadata calls have a **5-second** limit. The OS permission-decision wait has a **60-second** callback watchdog; no position subscription exists during it. The OS dialog itself cannot be canceled by Dart. Pause/Stop/disposal cancel the app's wait and timer; resume can await the same outstanding decision without requesting again. A lost callback times out, after which a later explicit Retry can recheck/request. Late results never resurrect a stopped/disposed session.
- **25-second first-fresh-fix deadline** after access checks, using the same stream that subsequently updates. Old/invalid/mock input never resets the deadline. Timeout stops position acquisition and offers Retry. Steady-state updates deliberately have no inter-event stream timeout: a stationary user need not constantly reacquire.
- Finite WGS84 latitude **[-90,+90]**, longitude **[-180,+180]**, measured finite horizontal accuracy **[0,20,100,000] m**, positive epoch timestamp and no more than **10 seconds future skew** are required. Larger accuracy is treated as implausible. Zero coordinates are legal real coordinates, never substitutes for invalid values. Mock-reported Android fixes are rejected as real positioning. Older-than-retained timestamps do not roll back a fix.
- Fresh means **age ≤30 seconds** and otherwise valid. A slightly future timestamp within the skew allowance has display age zero. Old fixes are last-known, never a successful first current fix. After 30 seconds without fresh input, current becomes stale, follow turns off, the retained marker/circle turn gray and time/age remain visible. New fresh input recovers without another subscription.
- Only enabled + app **resumed** + map active may acquire or update. Inactive, hidden, paused, detached, map-library navigation, and waypoint list/details/editor navigation suspend position/service subscriptions, position/age timers and pending access waits. Resume/return recheck services/permission and acquire afresh without permission prompts, follow or automatic recenter.
- Service-change events stop position updates immediately when disabled; re-enable can recover while the enabled map is active. A **10-second foreground metadata audit** also detects permission revocation, service and access-precision changes; native permission errors stop updates immediately. No audit runs in the background. A grant changed in settings is rechecked on return; a still-denied permission is not automatically requested.
- Repeated starts coalesce. Generation and per-position tokens ignore late callbacks. Provider-supplied cancellation futures are awaited before replacing a subscription; failed/timed-out cleanup latches a safe error and requires restarting the app rather than creating another stream. **Plugin cancellation futures are not proof of OS callback-removal completion** (the plugin's broadcast wrapper dispatches native cancellation internally). Samsung Stop/restart and foreground recovery after backgrounding/screen timeout were subsequently user-confirmed; native teardown timing, notification behavior and all failure paths were not independently measured.
- Stop cancels work and forgets the single transient fix; disposal also drops it. No enable preference, breadcrumb list, position file, SQLite table or location history is stored. Positioning imports no map/waypoint repository or file-storage API. Native/system provider caching is outside application history storage.

## Map, coverage, follow and waypoint behavior

- Tile packages remain read-only. The selected package's bounds and native zoom limits still constrain the camera and tile layer. Attribution remains permanently visible, not replaced by location status.
- Covered, renderable current position: **blue person/dot with white edge**, separate from rust waypoint bullseyes; a translucent geographic circle uses the reported metre radius. This is an uncertainty **estimate**, not a guaranteed containment/confidence or navigation safety boundary. Last-known uses gray and explicit non-live text. The device overlay is drawn above waypoint markers so a coincident device dot remains visible, but ignores pointer hits so the waypoint beneath stays tappable.
- Coordinates are displayed **latitude then longitude**, with fix local time, age, accuracy and approximate/precise access. The status card scrolls to keep longer status/settings controls accessible. No heading/compass/route is invented.
- Explicit My location/Recenter me centers only a fresh, renderable fix **inside the selected bounds**, preserving constrained zoom and rotation. An initial request may center its first fix if not interrupted; permission-dialog/background interruption or subsequent manual interaction cancels that pending camera intent. The user can tap Recenter me again after a grant.
- **No automatic follow.** Follow explicitly centers and then follows fresh updates. Actual map gestures (`hasGesture`), zoom/local-package recenter, waypoint FIND, navigation, backgrounding, stale/error states and map switches cancel it. Programmatic location moves do not count as manual gestures.
- Thika's declared bounds are **W/S/E/N `37.04403,-1.05126,37.06470,-1.03553`**, about **2.3 × 1.75 km**. A real fix elsewhere is expected. The app displays it but draws no off-package dot/circle, substitutes no Thika center, auto-switches no package and does not violate camera constraints. Recenter/follow explain that a covering offline package must be chosen/imported. This milestone intentionally does not offer an unmapped-territory camera override.
- Latitude outside **±85.05112878°** can be valid WGS84 but not renderable Web Mercator: reported honestly, not clamped/drawn/recentered. Declared package bounds do not promise non-sparse tiles, and an approximate circle can cross package edges even when its center is covered.
- Map switching/deleting an active import retains the same in-memory location session, reevaluates coverage in the replacement viewer, and does not enable follow or change saved waypoints. No map/waypoint schema, repository, CRUD, ID semantics or private paths changed. New waypoint still proposes the **panned map center**, not a direct GPS measurement; there is no automatic save-current-location feature or history write.

## Reproducible host verification

Commands use the installed SDK (`<flutter-sdk>/bin/*.bat`); logs below are host evidence, not physical GPS replay.

| Check | Final result | Evidence |
| --- | --- | --- |
| `dart format --output=none --set-exit-if-changed lib test` | **29 files, 0 changed**, exit 0 | closeout checks |
| `flutter analyze --no-pub` | **No issues found**, 4.1s (closeout rerun) | `a006-analysis.txt` |
| `flutter test --no-pub --reporter expanded` | **92 passed, 0 failures**, final reporter 00:17 (closeout rerun) | `a006-flutter-tests.txt` |
| `python tools/test_demo_mbtiles.py` | **2 passed**, 0.105s (closeout rerun) | `a006-python-tests.txt` |
| `python tools/test_thika_mbtiles.py` | **2 passed**, 0.307s (closeout rerun) | same |
| `python tools/annotate_thika_previews.py` | success; previews restored and unchanged | same / closeout checks |
| `flutter build apk --debug --no-pub` | **passed**, 15.0s historical final build; accepted APK unchanged, not rebuilt at closeout | `a006-apk-build.txt` |
| APK permissions/XML inspection | expected permissions; no forbidden ones/FGS type | `a006-apk-permissions.txt` |
| `git diff --check` | exit 0 | closeout checks |

**92 = 54 unchanged baseline + 38 A006**: **25** model/adapter-settings/controller tests, **12** UI/map/integration tests, and **1** native SQLite/file isolation test. Synthetic test-provider points are deterministic test inputs, not injected into Android or presented as physical evidence.

Coverage includes launch/canceled opt-in with zero provider calls; precise/approximate/unknown access; denied/permanent-denial/revocation/settings flows; disabled services; first-fix and metadata/permission watchdogs; invalid/NaN/infinite/boundary/missing-accuracy/time/mock cases; cached/stale/out-of-order fixes; permission-dialog and other lifecycle races; cancellation and delayed/failed cancellation; stream error/completion/retry; pending wait cancellation without an OS callback; duplicate start prevention; geographic marker/circle coordinates, pan/zoom/rotation pixels and coincident-device/waypoint hit testing; explicit recenter/zoom/rotation preservation; actual manual drag canceling follow or pending recenter; outside coverage/polar honesty; waypoint navigation/FIND independence; keyed map switch/active-import deletion; app lifecycle; compact 411×700 UI attribution; and no implicit follow.

The isolation test opens a **real temporary waypoint SQLite database under `build/a006-tests/`**, saves an existing point, feeds 50 fake fixes through a controller plus suspend/resume/Stop, then checks the DB byte hash, waypoint identity/modified time/coordinates, no new history sidecar and both bundled MBTiles hashes. Temporary database is removed; the production waypoint implementation is untouched.

During development, awaiting a stream-close future in the widget fake-async harness stalled a controller test; it now closes without blocking the fake-async pump, explicitly asserts the completion/error transition and retries. Completed production subscriptions are explicitly retired too. The first widget run had **8 pass / 2 fail** from an incorrect empty-list label and tapping before scroll layout settled; corrected to the actual text and a settled layout before tapping, without skipping assertions or weakening behavior. Later final runs supersede these intermediate results. Initial native plugin compilation took 332.7s and reported upstream Java-8 obsolete source/target and deprecated LocationMapper API warnings; no SDK/app-language upgrade was made to silence them. The final incremental build passed without fresh warnings.

## Final APK and merged Android manifest

- Path: **`build/app/outputs/flutter-apk/app-debug.apk`** (ignored build artifact, not source).
- Bytes: **231,281,978**.
- SHA-256: **`fe7ef7d3fb58553d6a17d219d429a53f784e0361d1a8f905490f0cce4ef1dc19`**.
- Debug, application ID `com.example.offline_navigator`, min SDK **24**, target SDK **36**, existing Java/Kotlin and Flutter Android SDK defaults unchanged. Not a signed production release.
- Inspected both `build/app/intermediates/merged_manifests/debug/processDebugManifest/AndroidManifest.xml` and final APK using installed build-tools 36.0.0 `aapt dump permissions` / `dump xmltree ... AndroidManifest.xml`.
- Permissions: **ACCESS_COARSE_LOCATION**, **ACCESS_FINE_LOCATION**, existing debug **INTERNET**, existing app-specific AndroidX **DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION** (signature). No background location, FOREGROUND_SERVICE / FOREGROUND_SERVICE_LOCATION, WAKE_LOCK, POST_NOTIFICATIONS, or broad storage permissions.
- The required geolocator helper is **enabled=true, exported=false**, with **no foregroundServiceType** after merge. Explicit `tools:node="remove"` guards forbid background/FGS/wake-lock permissions; a service `tools:remove` removes only its unused FGS type, not the helper.
- Play Services adds a non-exported `GoogleApiActivity` and version metadata. Existing Flutter activity, AndroidX startup provider/profile installer receiver and document/text queries remain. A declared/bound helper is not evidence that background or foreground-service location is running; source configuration, limited startup checks and subsequent user-confirmed enabled-device results are distinguished here. The user results do not measure native callback teardown timing.

## Agent-observed Android deployment (limited)

Authorized **Samsung SM-A566B / Android 16** was connected. Superseded development builds and the final build were installed using **`adb install -r` → Success**, without uninstalling or clearing data. The final launch command succeeded and the app process was present afterward. Read-only in-place `sha256sum` comparisons showed the pre-existing private waypoint DB's byte fingerprint unchanged immediately across each replacement installation; no rows were selected, no DB copied, and its private hash was not persisted. This is installation-preservation evidence, not a replay of waypoint UI acceptance.

On the final installed build both runtime coarse/fine grants remained **false** and keyguard was **showing=true**. No lock bypass/credentials, permission grant/revoke, settings mutation, location/mock injection, UI automation/capture, personal location collection or raw runtime logs were used. An earlier build's idle bound helper was observed without a foreground-service true flag; the final build's initial five-second services snapshot had not yet shown the helper. These startup snapshots do not establish location-enabled native cancellation or outdoor behavior. See `a006-runtime-summary.txt`.

**At that deployment observation**, no real fix or physical location UI/follow/lifecycle/offline workflow was agent-verified. The user's subsequent acceptance below supersedes the former pending status for the specifically reported workflows, without converting them to agent observations. Actual permission-denial/approximate-access/service failures and full A004/A005 physical regression replay under A006 were not reported. Earlier user-confirmed A003/A004/A005 acceptance remains valid historical evidence; host fake tests remain host evidence.

## User-confirmed physical acceptance — Samsung Galaxy A56 / Android 16

The user supplied the following results for the existing A006 APK. **All physical results in this table are USER-CONFIRMED, not agent-observed or independently reproduced.** No exact user coordinates, private screenshots, location logs or private databases were requested or collected for closeout.

| Workflow | Reported result |
| --- | --- |
| Real Android positioning | A real fix displayed. |
| Accuracy/freshness | Accuracy and freshness displayed. This is UI acceptance, not validation against a surveyed reference. |
| Original Thika coverage | Outside-coverage detection worked; recenter/follow refused unmapped territory. |
| Covering offline package | Real labeled approximately 10 × 10 km Kenol MBTiles generated with QGIS and imported through Map Library. Generation/transfer also have separate agent/host evidence. |
| Covered device position | Device position displayed correctly on Kenol. No precise-position measurement validation is claimed. |
| Recenter | Recenter returned the camera to the device. |
| Explicit follow | Follow enabled within coverage. Physical travel tracking was not reported/tested. |
| Manual cancellation | Manual pan/zoom disabled follow. |
| Stop/restart positioning | Stop removed the panel; restarting positioning obtained a fresh fix. This does not establish force-stop/process-restart acceptance. |
| Foreground recovery | Positioning resumed after backgrounding and screen timeout. This is not background-tracking acceptance. |
| Offline operation | In airplane mode with Wi-Fi and mobile data disabled, live location/recenter and the imported offline map remained usable. This is not proof of satellite-only GNSS. |

The accepted behavior closes the former covering-map blocker. It does **not** imply physical acceptance of every permission, service, device, lifecycle or map/waypoint regression path.

### A006-F01 Kenol data and evidence boundaries

See [a006-f01-kenol-field-map.md](a006-f01-kenol-field-map.md) for the bounded raw-OSM acquisition, original QGIS cartography, public-map previews, licensing, TMS/PNG/schema/source-pixel validation, unchanged production importer check and no-clobber phone transfer. This is field data, not a new app feature. The report now records the subsequent user import/acceptance while retaining the historical preparation/transfer evidence.

- Package: `build/field-tests/kenol_test.mbtiles`, **13,324,288 bytes**, **1,604 PNG256 tiles**, zooms **13–17**; SHA-256 `510f3070680b0c386a835376d09149cb516dda14c3e4c492630ee945898b40ab`.
- Raw source: `build/field-tests/kenol/source.osm`, **3,225,050 bytes**; SHA-256 `7f3193ea55d04ac96bcb6c1a061b7e47479c908e7e35030bd7acba73dbc0696f`.
- Both files and derived vectors remain preserved **locally and ignored**, not staged/committed, deleted, added as Flutter assets or bundled into the APK. The existing `/build/` ignore covers them; no ignore-rule change was needed. Archive `build/field-tests/` separately before `flutter clean` if the local data must survive it. No new source download/phone transfer was performed at closeout.
- Small public provenance/validation records, relative-path QGIS project, attributed map previews and five reproduction/validation/transfer helpers are included. The project requires separately retained/regenerated GeoPackages; a fresh checkout does not contain the Kenol source/map/vector payload. Public OSM/map coordinates and deterministic synthetic test points are not user positions.
- `gis/kenol/preservation.json`, `android-transfer.json`, importer/regression/validation records describe the **F01 preparation checkpoint**. Their A005 HEAD/uncommitted status and “import not performed” statements refer to that historical operation, not to the later user actions or this authorized closeout.

### Remaining physical coverage / optional checks

Only if separately desired, the user may report general pass/fail without coordinates or private captures:

- Denied/permanently-denied/revoked access, approximate precision, disabled/re-enabled services, settings failures and callback loss remain primarily **automated-test verified**, not comprehensively physically accepted.
- No satellite-only GNSS claim, physical-travel tracking test, surveyed coordinate/accuracy comparison, battery test or native callback-teardown timing measurement. Reported accuracy remains an estimate; offline cold starts can be slow, and approximate access can fail offline.
- Launch/canceled opt-in, process restart starting off, notification absence, stale marker behavior, library/waypoint route pause, full map-switch/deletion/persistence and waypoint CRUD/restart regression under A006 were not all separately user-reported. Automated tests and earlier A004/A005 acceptance are retained without claiming a new complete physical replay.
- Imported **Kenol** map offline operation is now user-confirmed; **direct SD-card import** remains unverified. This does not generalize to every document provider, imported package, vendor or device without Play Services.
- Additional screen sizes, landscape/large text, long-running/stress/error cases and large-waypoint-set performance remain limited.

## Git, preservation and limitations

Closeout scope: **one authorized local A006 commit on `master`, directly parented by accepted A005 `c4c2d24797b6ca523ce80a1198a2b2cfd8ce22c6`**. The inventory is **44 files: 6 modified + 38 new**, comprising 22 A006 implementation/test/documentation/evidence files and 22 F01 helper/provenance/project/preview/report files. The commit ID is obtained from `git log -1`; it is not embedded in its own contents. No remote configured, push, remote addition, history rewrite, A007 work or protected-reference-project modification. `a006-closeout-checks.txt` records fresh checks, scope and staging safety. Post-commit parent/inventory/clean-tree verification is reported separately.

The application/tests/dependency configuration/manifest remain byte-identical to the accepted APK's source checkpoint: **32 files**, aggregate SHA-256 **`2f0e163d16394692c4b23c33ff123f709dfee12a73b0fae3c0fd0388c1e092c7`** (sorted POSIX path + NUL + file bytes + NUL). Closeout changed only documentation/evidence, not implementation. No new APK build/install, phone data access, permission/settings change or location collection was needed.

Maps/GIS inputs/provenance/scripts/licenses and all prior milestone validation reports remain unchanged. No waypoint schema or database migration. Thika SHA-256 remains `0f19402dece1b41545e72795aa89ad3c0edd80d085a40d1033f9e038fcc52b2e`; synthetic remains `7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761`; source OSM remains `7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447`. The existing accepted APK and ignored Kenol MBTiles/raw source hashes also remain unchanged. No private database or raw ADB log is committed.

Other limits: large clock changes may require Stop/Retry; no GNSS satellite-quality/altitude/heading UI, routing, filtering, app-level sensor fusion, safety guarantee, breadcrumb/history recording, uploads or background tracking. Large-data waypoint clustering, backup/export/restore, production signing and an organization-owned app identity remain outside A006.

**Recommended next milestone:** **A007 — waypoint export/backup and safe restore**, only after separate authorization, with non-destructive validation and preservation of stable IDs/user data. Targeted A006 physical hardening remains useful for the coverage above. No A007 implementation was started.
