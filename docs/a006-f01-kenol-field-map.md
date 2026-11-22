# A006-F01 — real Kenol offline GPS field-test map

**Result: prepared, validated and transferred; subsequent import and core A006 field use USER-CONFIRMED.** This is field-test **data**, not a new application feature. During F01 preparation no GPS, waypoint, map-library, Android code, Flutter assets or dependency changes, APK build/install, commit, push or A007 work were performed. This small reproducibility record is included in the subsequently authorized single local A006 closeout commit; the approximately 13 MB MBTiles, downloaded raw OSM and vectors remain locally preserved under ignored `build/field-tests/`, **not committed**.

The initial user report of real fixes outside Thika motivated this map. **Subsequent USER-CONFIRMED acceptance on Samsung Galaxy A56 / Android 16:** Map Library imported the labeled Kenol package; device position displayed correctly; recenter worked; follow enabled in coverage and manual pan/zoom canceled it; Stop removed the panel and restarting positioning obtained a fresh fix; foreground positioning resumed after backgrounding/screen timeout; airplane mode with Wi-Fi/mobile data disabled retained live location/recenter and usable offline mapping. Real fix/accuracy/freshness and Thika outside-coverage refusal were also confirmed. See [a006-validation.md](a006-validation.md) for the complete acceptance matrix and remaining physical coverage.

These physical results are **user-confirmed, not agent-reproduced**. Creating/transferring the map alone was not GPS acceptance. No satellite-only GNSS, physical-travel tracking or precise-position measurement validation is claimed. No exact current device/user position, private screenshot or location log was requested, inspected, logged or stored. Coordinates and map previews below are public OSM geography, not user positions.

## A. Actual OSM source and coverage

A **single** bounded POST to `https://overpass-api.de/api/interpreter` returned raw OSM XML successfully. No retries, parallel requests, national extract or public rendered raster-tile downloads were used.

- Query: [`../gis/kenol/overpass-query.txt`](../gis/kenol/overpass-query.txt).
- Scope: all bbox nodes and ways, plus bbox **multipolygon** relations, recursively resolving child/member geometry with `>>`; output `meta`.
- Potentially enormous route and administrative-boundary relations were intentionally excluded. Those relation semantics are not needed for this cartography.
- Server request limits: 180 seconds, 128 MiB working-memory allowance. Client socket timeout: 240 seconds; download cap: 64 MiB. A quota/service/size error would stop without automatic retry or extent reduction. None occurred.
- HTTP **200**; acquisition elapsed **40.342 s**.
- Retrieval: **2026-11-15T14:05:15.758749Z–14:05:56.101300Z**.
- OSM database timestamp: **2026-11-15T14:04:05Z**.
- Measured response body: **3,225,050 bytes**. Transfer was chunked, so no advertised Content-Length was available; measured bytes are recorded instead.
- Raw source: `build/field-tests/kenol/source.osm`.
- Raw SHA-256: `7f3193ea55d04ac96bcb6c1a061b7e47479c908e7e35030bd7acba73dbc0696f`.
- Source objects: **15,669 nodes, 1,239 ways, 0 relations**; **17,297** way-node references, **0 missing nodes**, **0 missing relation members**. Recursion retains some coordinates outside the request bbox so complete intersecting geometry can be rendered and clipped; those extra coordinates do not expand declared map coverage.
- Object timestamps range **2009-06-04T15:17:10Z–2026-09-17T16:59:56Z**. Database retrieval freshness does not imply every mapped POI/road is recently surveyed.

See [`acquisition.json`](../gis/kenol/acquisition.json) and [`source-inspection.json`](../gis/kenol/source-inspection.json). Raw source and derived vectors are ODbL 1.0; **© OpenStreetMap contributors**, https://www.openstreetmap.org/copyright. The existing legal-code copy and DejaVu font notice remain preserved; [`gis/kenol/NOTICE.md`](../gis/kenol/NOTICE.md) explains the data/Produced Work/cartography/font distinction.

## B. Geographic bounds and town-centre coverage

The task's publicly documented town reference is **latitude −0.939300, longitude 37.122770**. It is **not the user's current location**.

| Edge | WGS84 decimal degrees |
| --- | ---: |
| West | **37.077848240** |
| South | **−0.984518346** |
| East | **37.167691760** |
| North | **−0.894081642** |

Calculated using WGS84 semi-major axis 6,378,137 m and inverse flattening 298.257223563: integrate meridional radius to find ±5,000 m north/south, and use the prime-vertical radius times cosine(latitude) to find ±5,000 m along the centre parallel. This is a geographic rectangle approximately **10 × 10 km / 100 km²**, not a claim that its four boundaries form a perfect geodesic square.

Independent **QGIS ellipsoidal** verification measured:

- Centre-meridian north/south distance: **10,000.0000585 m**.
- East/west geodesic distance at centre latitude: **9,999.9999469 m**.

Both the supplied reference and actual OSM town node **6346921339**, **Kenol**, at public source coordinates **37.1227711, −0.9392976** (longitude, latitude) lie comfortably inside the map. The reference differs from that node by less than a metre. Geographic plan and tile predictions are preserved in [`plan.json`](../gis/kenol/plan.json).

## C. Styled layers and labels

Adapted the proven A003 QGIS pipeline into **new** `tools/prepare_kenol.py`; the Thika pipeline/assets were not edited. Renderer: **QGIS 3.44.15-Solothurn / GDAL 3.13.3**, EPSG:3857, 96 DPI, antialiasing, **16×16 metatiles**. Existing local DejaVu Sans is registered only in-process. Original restrained colors, road casings and buffered labels are reused with additional actual highway categories and scale-aware decluttering.

| Clipped layer | Features | Styling/available names |
| --- | ---: | --- |
| Roads | **772** | 10 trunk, 8 trunk_link, 11 secondary, 5 tertiary, 33 unclassified, 677 residential, 21 service, 1 track, 6 path |
| Buildings | **379** | Actual footprints, subdued fill/outline; shown at detailed scales |
| Green areas | **43** | Mapped farmland/forest/wood/golf/green categories; source names include Del Monte Kenya Pinneapple Farm, Kakuzi Plantation, Thika Greens Golf Estate |
| Water areas | **15** | Actual unnamed water polygons, blue fill |
| Waterway lines | **0** | No source waterway-tagged lines; none invented |
| Railway | **3** | Actual clipped railway segments, gray dashed styling |
| Named places | **2** | **Kenol**, **Kabati**, highest label priority |
| Named POI points | **43** | Source-supplied names, symbols and detailed-scale labels |
| Named areas | **2** | **Kenol Hospital**, **Kakuzi Timber**, source-based area labels |

Actual road names include **Meru-Nairobi Highway**, **Embu-Nairobi Highway**, **C71**, **Old Road**, and **Muruka - Kandara Road**. Other roads remain unnamed; no street names or reference numbers were manufactured. Only existing `name`/`ref` values can become road labels. Local/service/path detail is progressively suppressed at coarse scales; towns remain labeled at zoom 13, with POI labels introduced at more detailed scales.

Available POI labels include **Boncare**, **Glory Filling Station**, **Rubis**, **Kenol Post Office**, **St Charles Lwanga Kenol Catholic Parish**, **Kenya Commercial Bank**, **Magomano Restaurant Kenol**, **Kabati Centre**, and others listed in [`render-manifest.json`](../gis/kenol/render-manifest.json). Not every available name is placed at every zoom: label collision/scale rules deliberately omit some. The church named Kenol is separate from the town node. Existing source spellings/old brands are retained as data, not independently certified current business names.

All selected geometries were valid before clipping and after clipping; **no geometry repairs or fabricated replacements were needed**. `gis/kenol/kenol.qgz` contains nine relative-path layers. Its paths were checked to resolve inside `build/field-tests/kenol/layers/`.

## D. Raster package, counts, size and checksum

**Desktop delivery:** [`build/field-tests/kenol_test.mbtiles`](../build/field-tests/kenol_test.mbtiles).

- **256×256 PNG**, standalone SQLite raster MBTiles, **TMS south-origin rows**.
- Zooms **13–17**, unchanged from the requested target.
- Map name: **Kenol 10 km offline GPS field test**.
- Metadata centre: `37.12277,-0.9393,15` (public map centre, not a GPS fix).
- Bounds, min/max zoom, format, TMS scheme, type, description, ODbL provenance and required OSM attribution embedded.

| Zoom | Predicted grid | Predicted tiles | Actual tiles |
| --- | --- | ---: | ---: |
| 13 | 3×3 | 9 | **9** |
| 14 | 5×5 | 25 | **25** |
| 15 | 10×9 | 90 | **90** |
| 16 | 18×18 | 324 | **324** |
| 17 | 34×34 | 1,156 | **1,156** |
| **Total** | | **1,604** | **1,604** |

Estimated PNG compression range was 4–40 KB average per tile, approximately **6.4–64.2 MB** plus SQLite overhead. Actual package: **13,324,288 bytes** (**13.32 MB / 12.71 MiB**). Largest PNG: **57,342 bytes**, well below the importer's 2 MiB/tile limit. Export plus SQLite normalization took **9.511 s**, excluding layer preparation. No coverage/zoom reduction was necessary; output remained far below the **200,000,000-byte** stop threshold.

**SHA-256:**

```text
510f3070680b0c386a835376d09149cb516dda14c3e4c492630ee945898b40ab
```

No package was added to `assets/` or `pubspec.yaml`. The APK was not rebuilt or enlarged.

## E. Visual and independent geographic validation

`python tools/validate_kenol.py` passes, most recent measured time **1.134 s**:

- SQLite `integrity_check=ok`, ordinary metadata/tiles tables, expected unique lookup index, rollback-journal header, no WAL/SHM/journal dependency.
- Exact predicted tile-coordinate sets at every zoom, using independent longitude/latitude-to-global-pixel math and **`xyz_y = 2^z − 1 − tile_row`**.
- Positive town-centre TMS lookups and negative wrong-XYZ-row lookups at every zoom; no north/south row inversion.
- **Every one of the 1,604 PNG tiles** fully decoded at **256×256**, not only sampled headers.
- Metadata cardinality/types/byte limits, bounds, centre, zooms, PNG/TMS fields and actual Unicode © attribution checked.
- Independent raw-OSM ID/name/coordinate-to-rendered-pixel checks for **Kenol**, **Kabati**, **Boncare**, **Glory Filling Station**, **Meru-Nairobi Highway**, **Embu-Nairobi Highway**, **C71**, **Old Road**, **Del Monte Kenya Pinneapple Farm**, and **Kakuzi Plantation**. The projection math uses no QGIS-derived coordinates.
- Additional source-polygon centroid/nearby-fill matches: **377 building polygons** and **14 water polygons**. These are validation samples, not a claim that all polygon centroids must lie inside their potentially concave shapes or the clipped extent.

Attribution-framed previews assembled directly from actual exported PNGs:

1. [`kenol-overview-z14.png`](../gis/kenol/previews/kenol-overview-z14.png): complete requested bbox, **1046×1136** including frame.
2. [`kenol-centre-z17.png`](../gis/kenol/previews/kenol-centre-z17.png): native-pixel public town-centre detail, **1536×1362**.
3. [`kabati-z17.png`](../gis/kenol/previews/kabati-z17.png): native-pixel village detail, **1280×1106**.
4. [`zoom-samples.png`](../gis/kenol/previews/zoom-samples.png): adjacent native 256-pixel tiles at all five zooms, **2560×602**.

The agent visually inspected all four previews: town/road labels readable; centre detail shows C71, both highway carriageways, Boncare/Glory/Rubis and hospital/post-office labels; Kabati, mapped buildings and major-road geometry align coherently. No obvious geometric seams or row inversion were seen. Labels can be clipped by the **preview crop boundary**; this is not proof of a missing adjacent tile. Individual parallel carriageways may repeat a source road name. Exhaustive human inspection of all tile text and surveyed ground accuracy are not claimed. All previews contain public map geography only, not a phone screenshot or live position.

Checksums, coordinates and preview hashes are in [`validation.json`](../gis/kenol/validation.json).

## F. Existing Android importer compatibility

Actual schema:

```sql
CREATE TABLE metadata (name text, value text);
CREATE TABLE tiles (
  zoom_level integer, tile_column integer, tile_row integer, tile_data blob
);
CREATE UNIQUE INDEX tile_index ON tiles (zoom_level,tile_column,tile_row);
CREATE UNIQUE INDEX kenol_tile_lookup ON tiles (zoom_level,tile_column,tile_row);
```

QGIS supplied the first index; the Kenol normalization explicitly adds the second exact lookup index. They are redundant but valid, small and both compatible with the existing validator. There are **no views, triggers, virtual tables, vector/PBF data or WAL sidecars**. All zoom/data/metadata/size constraints are comfortably inside the current import profile.

Ran the **unchanged production `MbtilesValidator`**, including its native SQLite worker and representative Flutter image decoding, against this exact file:

```text
flutter test --no-pub build/field-tests/kenol_import_test.dart --reporter expanded
1 passed, 0 failures
```

The temporary test verifies parsed name/format/bounds/centre/zooms/attribution and an unchanged package hash after validation. It lives under ignored `build/field-tests/`, not the application's test suite. Evidence: [`importer-validation.txt`](../gis/kenol/importer-validation.txt). This is genuine host importer compatibility evidence, separate from the **subsequent user confirmation** of phone-side Map Library import.

Regression checks also passed without changing existing tests:

- **92 existing Flutter tests**, 0 failures, final reporter **00:22**.
- **4 existing Python map tests**: 2 synthetic (0.043 s), 2 Thika (0.232 s); attribution annotation restored previews, with no original file changes.
- `flutter analyze --no-pub`: **No issues found**, 5.0 s.
- New Python helpers compile; `git diff --check` passes. The unchanged baseline has normal CRLF normalization advisories, not whitespace failures.

See [`regression-checks.txt`](../gis/kenol/regression-checks.txt).

## G. ADB delivery

Authorized **Samsung SM-A566B** was connected. Transfer **PASS**, **1.084 s**:

```text
/sdcard/Download/kenol_test.mbtiles
```

The final pathname did **not** exist beforehand. Transfer used a unique owned staging file with shell noclobber reservation, checked its SHA-256, used **`mv -n`** to refuse overwriting a final file even if one appeared during transfer, and checked the final phone-file hash. It matches the desktop SHA-256 above. Existing phone files were not overwritten/deleted; the temporary owned staging path was consumed by the successful move.

Evidence: [`android-transfer.json`](../gis/kenol/android-transfer.json). Only device authorization/model and public map-file operations were queried/performed. No application installation, private DB access, screen capture, raw phone logs, permission/settings changes, mock location, or GPS/current-position query occurred. **Import and activation were deliberately left to the user, who subsequently confirmed import and Kenol field use.** The transfer JSON records only the historical delivery operation; it was not changed into a user-acceptance record.

## H. Dataset gaps and quality limits

- A 10 km square is larger than Thika's bundled extract but remains **finite local coverage**, not Murang'a County/Kenya coverage. Real positions outside it must still be reported outside coverage.
- Internally complete references do not mean complete real-world mapping. **Only 379 buildings** are mapped in the supplied 100 km² area; centre previews are visibly sparse in building detail. Most residential roads are unnamed.
- There are 15 mapped water polygons but **no tagged waterway lines** in this extraction. This is not a claim that streams/rivers do not exist locally; none were invented to fill the gap.
- OSM business names, duplicate/nearby POIs, road construction notes and brand names may be outdated. Map shapes are not surveyed road/lane or GPS ground truth.
- Bbox selection follows Overpass feature-selection semantics; ways with no node inside the box can in principle cross it without selection. Recursion completes selected features but does not infer unselected real-world features.
- Route/administrative relations are excluded; this map has no routing, county-boundary guarantee, elevation model, satellite imagery or navigation-safety certification. No changes to the app's GPS accuracy behavior are implied.
- Relative QGIS project paths depend on retaining the generated GeoPackages. The raw XML, vectors, map, temporary importer test and logs are under **ignored `build/field-tests/`** and can be deleted by a future build clean. Archive that directory separately if continued reproducibility is needed; the provenance/query/style/license/validation documents remain under `gis/kenol/`.
- An initial renderer log showed a Python unclosed-reader ResourceWarning during hashing. New helpers now use explicit context-managed readers; map bytes, completed SQLite output and validation were unaffected. No original Thika script was changed to fix it.

## I. Git and A006 preservation — historical F01 checkpoint

The following inventory and `preservation.json` describe the completed **preparation/transfer checkpoint**, before subsequent user acceptance and authorized A006 closeout. They are retained as historical evidence, not current Git status.

At that checkpoint, `master` remained at **`c4c2d24797b6ca523ce80a1198a2b2cfd8ce22c6`**. The pre-existing A006 work remains uncommitted/unstaged, exactly as found. No commits, pushes, remote configuration or history changes.

Before work, SHA-256 fingerprints were captured for **all 123 pre-existing tracked/intended files**, including the A006 application/tests/docs and prior maps/GIS/tools/licenses. After generation, validation and regression tests, **all 123 remained byte-for-byte unchanged**. This includes the previously modified README, Android manifest, Home/MapScreen, pubspec/lock, all four location modules and all new A006 test/evidence files. Protected reference projects were not written.

New work is restricted to five field-data helpers (`tools/fetch_kenol.py`, `inspect_kenol.py`, `prepare_kenol.py`, `validate_kenol.py`, `transfer_kenol.py`), **`gis/kenol/`**, this report, and ignored **`build/field-tests/`** output. No main/test application source or existing GIS asset/script content was edited. F01 adds **22 new files** beyond the pre-existing A006 work; the tracked modified-file set remains the same six A006 files as at entry.

Existing APK SHA-256 still matches A006's recorded artifact:
`fe7ef7d3fb58553d6a17d219d429a53f784e0361d1a8f905490f0cce4ef1dc19`.
No APK build/install was run in this task. See [`preservation.json`](../gis/kenol/preservation.json) for final hash/status evidence.

## J. Manual A006 GPS field acceptance — retained procedure and coverage

The original procedure is retained for reproducibility. The specific core workflows reported at the top are now **user-confirmed**; unreported details below (including physical travel, full waypoint regression and process restart) remain unverified, not implied passes. There is no need to reinstall or repeat completed checks for closeout. Any optional future checks must remain user-operated.

On the phone, **without reinstalling the APK**:

1. Open **Offline Navigator → Map Library → Import map**. In Android's system document picker, choose **Downloads → `kenol_test.mbtiles`**. Wait for normal copy/validation; the file is about 13.3 MB.
2. Choose **View map** for **Kenol 10 km offline GPS field test**. Verify Kenol/Kabati and road labels and OSM attribution. The initial camera uses the **public map centre**, not your GPS fix; the lower local-map recenter button still is not GPS.
3. Outdoors in a safe place, tap the app-bar **My location** and explicitly enable positioning if needed. Use Android's permission dialog yourself if it appears. Wait for a real **fresh** fix, inspect plausible age/accuracy, and verify the distinct device marker and accuracy circle **if you are inside this rectangle**. No one needs your exact coordinates to review the result.
4. Use **Recenter me**. With an in-bounds fresh fix it should center that fix while preserving zoom/rotation. If coverage is still reported outside, first verify the Kenol package is selected; you may genuinely be outside this 10 km square. Do not substitute the map centre or inject a mock fix to force a pass.
5. Enable **Follow device position**. If convenient, walk safely a short distance—not while driving—and allow for accuracy/jitter. Manually pan, pinch/rotate or use local-map recenter: follow should cancel, and later fixes should not pull the camera back without explicit action.
6. Background/lock then return, open/close Map Library or Waypoints, and use **Stop device location**. Verify safe pause/recovery, no surprise follow/recenter or persistent app positioning notification, and no automatic waypoint/history creation. Switch Thika ↔ Kenol and check existing waypoints remain independent. Do not save private current-position records merely for this report.
7. Optionally, if you choose, test airplane mode with location services on and the imported map selected. Tiles must remain available offline; real GNSS may need time/Retry and approximate location may not work offline. Return from a force-stop/restart should retain the selected map while positioning starts off.
8. Report **general pass/fail** for import, rendering, fresh real fix, accuracy/status, recenter, follow/manual cancellation, lifecycle/offline behavior and waypoint independence. Do **not** send exact coordinates, private screenshots, raw logs or databases. Any unperformed step stays pending.

The F01 preparation task originally **stopped after field-data preparation/transfer without a commit or A007 work**. The user later reported the core passes above and authorized the single local A006 closeout commit. No A007 work, new source download, phone transfer, app install or application change was performed during closeout. Archive the locally retained ignored data before any future `flutter clean` if continued offline reproduction is needed.
