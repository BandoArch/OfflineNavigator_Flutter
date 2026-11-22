# A002 verification — synthetic offline raster tiles

## Fixture

Generated locally by `python tools/generate_demo_mbtiles.py` (Python 3.14, Pillow 12.0.0, standard `sqlite3`); generation refuses to replace an existing file. Run in a fresh checkout, or manually move the fixture aside first. Validate with `python tools/test_demo_mbtiles.py` (2 tests). No geographic source, downloaded imagery, or public map server is used. The data is **synthetic test data**, not Thika.

- `assets/maps/synthetic_test.mbtiles`: **512,000 bytes**; SHA-256 `7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761`.
- SQLite standalone MBTiles 1.3, `metadata` and `tiles` tables, PNG RGB 256×256, 84 tiles; `type=baselayer`, `format=png`, `minzoom=4`, `maxzoom=6`, `center=0,0,5`.
- Bounds (west,south,east,north): **-22.5,-21.94304553,22.5,21.94304553**. Synthetic coordinate coverage is only used to exercise geographic tile selection; it does **not** depict real features.
- XYZ ranges: z4 x=7..8/y=7..8; z5 x=14..17/y=14..17; z6 x=28..35/y=28..35. SQLite stores TMS row `2^z - 1 - xyz_y`. The provider independently performs the same conversion. At z4, XYZ north y7 has TMS row8; XYZ south y8 has TMS row7. Fixture tests inspect SQLite rows, image sizes/PNG format, north arrows and distinct neighboring tiles.

## Dependencies and implementation

`flutter_map` **8.3.2**, `flutter_map_mbtiles` **1.1.0**, `path_provider` **2.1.6**, `latlong2` **0.10.1** (direct LatLng import), `crypto` **3.0.8** (SHA-256), existing `material_ui` resolved **1.11.0**. `flutter_map_mbtiles` opens via filesystem path and closes its internally owned database in `dispose`; `flutter_map`'s TileLayer calls provider `dispose` when unmounted. SQLite is provided by its transitive native-assets dependency `sqlite3` **3.9.1**. The project does not directly integrate native SQLite.

Private app support storage contains a SHA-256-verified asset copy; no rewrite when it matches. The map uses only `MbTilesTileProvider.fromPath`, a URL-less TileLayer, z4–6 camera bounds, pan/pinch and zoom/recenter buttons. On-screen loading, opened and failure/retry states are implemented. **Opened** indicates database initialization succeeded, not proof that all tiles rendered; actual tile rendering was separately observed on device. Outside coverage is explicitly labeled background. There is no storage, GPS or location permission. The Flutter debug manifest declares INTERNET for development debugger support, **not** for tiles.

## Tests and Android run

- `dart format lib test`: passed.
- `flutter analyze`: no issues.
- `flutter test`: 3 tests passed (error/retry, loaded/cleanup via injected fake provider, camera/coverage). Host widget tests do not load the real SQLite native asset; independent Python/SQLite tests validate the real fixture. Actual native SQLite and PNG decoding were verified by the Android run.
- `flutter build apk --debug`: passed, `build/app/outputs/flutter-apk/app-debug.apk` exists, **196,771,840 bytes**. During build Android Gradle tooling *automatically installed* platform 35 revision 2 and CMake 3.22.1 in the SDK; no manual SDK/cache edits were performed. This auto-provisioning was not anticipated by the task constraint and should be noted before repeating on restricted machines.
- An authorized Samsung Galaxy A56 running Android 16 accepted a replacement install and launched the app. The private 512,000-byte synthetic map copy remained in place across relaunch. Reviewed startup and gesture diagnostics showed no MBTiles, SQLite, tile-decode or fatal app exception. A launch warning did not prevent startup.
- Review of historical synthetic-map captures showed adjacent labeled north-up tiles, working ADB pan and a zoom-button transition from z5 to z6. The phone captures are omitted from this snapshot. This verifies scripted gestures, **not** a human pinch-zoom usability test.
- **Airplane-mode operation: awaiting manual confirmation.** ADB run was not performed with airplane mode enabled. No screenshot or log can be interpreted as proof of airplane-mode operation.

## Limits / A003 recommendation

The database's broad synthetic coverage is solely for test selection. `containCenter` does not prevent blank edges, especially on very large screens. The fixture represents no real landmark, road, or coordinate truth. For A003, acquire a licensed local raster source covering Thika and intended surroundings, document provenance and attribution (including OSM when applicable), choose usable zoom levels and storage size, validate MBTiles bounds/TMS/PNG metadata and representative tiles, and test on-device offline performance before replacing this fixture or advertising real map coverage. Do not implement GPS or waypoint storage as part of A003 without separate requirements.
