# A003 continuation — real Thika raster MBTiles

## Outcome

A real, labeled, bounded OSM raster package was generated and independently validated, integrated as the primary map, built into a debug APK, and installed on the authorized Samsung. **Final phone visual/gesture verification remains blocked by the phone's keyguard**. No successful real-map Android screenshots are claimed. Airplane-mode testing is pending. The preserved A002 synthetic package is accessible through the flask button and has not changed.

## Toolchain and method

Installation: `C:/Program Files/QGIS 3.44.15`. Its `bin/python-qgis-ltr.bat` calls `o4w_env.bat`, sets its own QGIS/Python/Qt paths and runs bundled Python. Verified PyQGIS **3.44.15-Solothurn**, Python **3.12.15**, bundled GDAL **3.13.3** (`VersionInfo=3130300`). Processing providers include `native`, `gdal`, `qgis` and others. Algorithm **native:tilesxyzmbtiles** exists with EXTENT, ZOOM_MIN/MAX, DPI, BACKGROUND_COLOR, ANTIALIAS, TILE_FORMAT, QUALITY, METATILESIZE, OUTPUT_FILE parameters. See `docs/evidence/a003-qgis-toolchain.txt` and official QGIS 3.44 rastertools reference saved as `docs/qgis-3.44-rastertools.html`.

Successful Windows command from the workspace:

```
tools\run_qgis.cmd tools\prepare_thika.py
```

The launcher isolates process environment, Qt offscreen mode, scratch directory and QGIS config path inside this workspace. No new tools, SDK components, global PATH changes or GIS installation edits were made. QGIS/Processing handles OGR loading, clipping, labels, Web Mercator rendering and MBTiles generation; no custom raster renderer or downloaded map tiles were used.

## Source, geographic truth and limitations

Copied unchanged into `gis/source/thika.osm` from `../Map_Desktop_LVGL/assets/map.osm`, read-only. Size **1,605,671 bytes**. SHA-256 **7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447** (source reference rechecked at task end). OSM object timestamps range 2012-12-01 to 2026-09-11; original download time is unknown. ODbL applies; see `gis/NOTICE.md`.

**Supported WGS84 bounds W,S,E,N:** `37.04403,-1.05126,37.06470,-1.03553` (approximately 2.3 × 1.75 km). Center `37.054365,-1.043395`; initial zoom 16. Geometry was clipped to those declared extraction bounds rather than extended node-coordinate bounds. Some edge tiles contain neutral background outside that polygon; metadata deliberately describes supported data bounds, not whole tile-edge rectangles.

Audit from the earlier report: 6,913 nodes, 819 ways, 15 relations, all 7,853 way-node references present, but 1,350 relation member way references missing. The pipeline uses complete standalone way geometry and named nodes; it does **not** use incomplete route/boundary/multiline relation geometry to invent missing features. The OGR `other_tags` fields were inspected; styling uses available explicit fields (`highway`, `waterway`, `building`, `landuse`, `natural`, `leisure`, `name`) and named OGR points, which include amenities encoded in `other_tags`.

Derived clipped layers (GeoPackages under `gis/layers/`): **310 road ways**, **327 buildings**, **116 green-area polygons**, **4 stream ways**, **18 named points**, **6 named areas**. Water-area layer is retained but contains **0** source polygons. No lake, missing street name or missing city landmark was invented. Major named roads are Thika Road, Garissa Road, Thika-Mang'u Road, Meru-Nairobi Highway. Other visible names include Flame Tree Bike Park, Komu, Trojan Petrol Station and Ngoingwa Business Center. Available geometry is a neighborhood extract, **not full-city coverage**; most residential roads have no source names.

## Styling and visual review

Original QGIS rule-based cartography: warm cased trunk/link roads, lighter cased residential/service roads and narrower paths/tracks; muted building fills, green landuse/park/scrub, blue streams, restrained purple POIs. Text is 9–10 pt DejaVu Sans with light halos and QGIS collision-aware placement. The pipeline does not copy the OSM Carto style. EPSG:3857, 96 DPI, antialiasing, 256×256 PNG tiles; **16×16 metatiles** for this small extent reduce labels repeated or split at metatile borders. Smaller 4×4 metatiles were trialed and showed excessive repeated park labels; final output uses 16.

Human-reviewed files:

- `gis/previews/thika-overview.png`: direct QGIS render of prepared layers.
- `gis/previews/thika-z17-tiles.png`: independently assembled from the actual TMS database tiles at z17, cropped to supported bounds. It shows road/building/park geometry and readable named roads, waterways and POIs, not a blank canvas. Adjacent roads/streams line up without visible tile-edge gaps in the inspected mosaic. Some source duplicate POI names (e.g. Garissa Road Special Unit) remain; some labels at the extraction border are naturally cut by the coverage boundary. This is a first restrained demo style, not a polished full-city production basemap.

`tools/annotate_thika_previews.py` adds a visible OSM attribution footer to both human-review images; it does not alter geographic tile data. Run it after generation/tests, since the independent test regenerates the tiled preview.

## Package and independent checks

**Path:** `assets/maps/thika_demo.mbtiles`

- **2,121,728 bytes**, standalone SQLite; **76 tiles**.
- z14: 2, z15: 6, z16: 20, z17: 48.
- SHA-256 **0f19402dece1b41545e72795aa89ad3c0edd80d085a40d1033f9e038fcc52b2e**.
- Metadata: name, format=png, type=baselayer, version=1.3, bounds, center, minzoom=14, maxzoom=17, description, attribution with copyright URL. QGIS output is metadata-normalized and VACUUMed after writer completion, then closed and moved to its final path. Earlier raw exports contained deleted temporary output-name bytes; VACUUM removed that non-determinism. **Two final independent generation runs produced the same file hash.**
- TMS column/row ranges: z14 x9877–9878/row8144; z15 x19755–19757/row16288–16289; z16 x39511–39515/row32576–32579; z17 x79023–79030/row65153–65158.
- `python tools/test_thika_mbtiles.py`: 2 tests pass. Uses independent WGS84→Web Mercator pixel math and XYZ/TMS inversion to verify every tile's coordinates against the expected supported extent, all 76 PNG dimensions/decodes, SQLite integrity, metadata, SHA-256 and the Flutter provisioning checksum. It also projects actual source road/stream vertices and POI coordinates into the tiled image and checks for their respective rendered colors. **Trojan Petrol Station**, OSM node **6054437310**, is source-checked at **lon37.059706, lat−1.0444687**; Thika Road and Komu also pass source-geometry/pixel checks. This is validation against the local OSM extract, not a survey or independent current ground-truth check.

## Flutter and regression checks

New `lib/features/map_storage/thika_package.dart` verifies and provisions the asset into private support storage under a content-versioned name, avoiding overwrite of an open older map. `MapScreen` retains FlutterMap/MbTilesTileProvider, uses the actual supported bounds and z14–17, and displays permanent OSM credit/URL, limited-coverage/no-GPS notice, blank-edge explanation and initialization failure/Retry. Tile errors also surface a visible warning. The A002 path, source constants, fixture and generator remain available; only the primary selection changes. No Flutter dependencies were added or upgraded.

- `python tools/test_demo_mbtiles.py`: **2 pass**; synthetic fixture SHA-256 remains `7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761`.
- `dart format lib test`: **5 files**, no remaining changes.
- `flutter analyze`: **no issues**.
- `flutter test`: **5 pass** (existing error/retry, synthetic loaded/cleanup, synthetic camera plus new real attribution/coverage and camera tests). UI tests inject a fake provider, not live internet or native host SQLite; actual package SQLite/PNG tests use Python.
- Final `flutter build apk --debug`: **passed**, 12.6 seconds, no SDK auto-install messages.

## APK and Android evidence

Final APK **exists** at `build/app/outputs/flutter-apk/app-debug.apk`, **225,365,587 bytes**; SHA-256 **d1d39915595a5a45b067e1c7db7e58aa8565b429577ec971c29e6ee517850041**. Build output in ignored `build-a003.log`.

A replacement install and launch on the authorized Samsung Galaxy A56 succeeded. An earlier candidate provisioned the private Thika file with the expected hash, and all 76 tile payloads matched those in the normalized final package. At this stage the device was locked, so provisioning and visible rendering of the final normalized package were not visually verified. A local review found no tile, SQLite, decoder or fatal app errors in the final startup diagnostics, but a locked launch does not establish rendering. Raw runtime evidence is omitted from this snapshot.

The omitted diagnostic capture was black and is not a real-map screenshot. No personal screen captures are included. No lock bypass or settings change was made. At this stage a user-unlocked foreground run, visual gesture verification and airplane-mode confirmation remained pending. Later user-reported results are documented separately.

## Size comparison and remaining work

A002 synthetic fixture: 512,000 bytes. New real package: 2,121,728 bytes (~2.02 MiB), retained alongside the fixture. A002 recorded APK: 196,771,840 bytes. A003 final APK: 225,365,587 bytes: **+28,593,747 bytes (+14.53%)**, disproportionate to the map alone. APK member inspection shows the real asset compresses to about 2.02 MB; the APK is a universal debug build with all ABIs, debug Flutter/kernel assets and considerable container/padding/unreferenced overhead. The precise historical APK growth breakdown was not established because the previous APK was not archived for binary comparison. Do not attribute all growth to map data. A clean reproducible packaging/release-size investigation is warranted separately; no Gradle cache was edited or Android configuration weakened to shrink it.

No GPS, routing, waypoints, imports or nationwide coverage were introduced. Proposed next milestone: finish user-unlocked on-device visual/airplane-mode acceptance, then define a properly sourced larger Thika extent, label polish, boundary UX and a package-size budget before broader map production. Do not silently expand the source or download Kenya data.

## Changed/added files and safety

Modified: `.gitignore`, `README.md`, `pubspec.yaml`, `lib/features/map_viewing/map_screen.dart`, `test/widget_test.dart`.

Added: `lib/features/map_storage/thika_package.dart`; `assets/maps/thika_demo.mbtiles`; `tools/run_qgis.cmd`, `tools/inspect_qgis.py`, `tools/prepare_thika.py`, `tools/test_thika_mbtiles.py`, `tools/annotate_thika_previews.py`; `gis/NOTICE.md`, `gis/manifest.json`, `gis/thika.qgz`, `gis/source/thika.osm`, `gis/source/ODbL-1.0.html`, `gis/fonts/DejaVuSans.ttf`, `gis/fonts/LICENSE_DEJAVU`, seven `gis/layers/*.gpkg`, two `gis/previews/*.png`; this report, saved QGIS reference HTML and A003 evidence files noted above. Scratch files under ignored `gis/temp/` and the local QGIS profile are not source deliverables.

Git: **master, no commits; files remain untracked** as in baseline. No commit/push/history rewrite. All project writes were inside OfflineNavigator_Flutter; reference OSM was only read/copied and checked unchanged. No protected simulator, native core, firmware or SDK/GIS install was edited.
