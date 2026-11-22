# Kenol offline GPS field-test map — data, cartography and font notice

**© OpenStreetMap contributors** — https://www.openstreetmap.org/copyright

This is a genuine geographic **approximately 10 × 10 km Kenol-area raster map**, not synthetic tiles and not a record of the user's/device's location. The reference centre (longitude 37.12277, latitude −0.9393) is the publicly documented town reference supplied for the task. Actual OSM town node 6346921339 is independently retained and checked.

## Source and license

One bounded POST to **https://overpass-api.de/api/interpreter** retrieved raw OSM XML. The request and exact geographic bounds are in `overpass-query.txt` and `plan.json`; the response provenance, database timestamp, measured body bytes and checksum are in `acquisition.json`. No public rendered raster tiles were downloaded, no national extract acquired, and no repeated/parallel Overpass requests made.

Raw source: `../../build/field-tests/kenol/source.osm` (relative to this directory).
SHA-256: `7f3193ea55d04ac96bcb6c1a061b7e47479c908e7e35030bd7acba73dbc0696f`.
OSM database as of **2026-11-15T14:04:05Z**. Downloaded **2026-11-15 UTC**, **3,225,050 bytes**. The HTTP response was chunked and did not advertise a Content-Length; the measured body length is recorded instead.

OSM source/derived vector databases are under **ODbL 1.0**, https://opendatacommons.org/licenses/odbl/1-0/ . A preserved copy of the official legal code is already available at `../source/ODbL-1.0.html`. Keep attribution and applicable license/source information with redistribution. The retained raw XML and derived clipped GeoPackages are provided locally, rather than concealing the underlying geographic data. These larger temporary field-data files live under ignored `build/field-tests/kenol/`; archive them if needed before a future build clean.

The request contains all nodes/ways in the bbox and multipolygon relations with recursively resolved members; route and administrative-boundary relations are intentionally excluded. All 17,297 way-node references resolve, with no missing relation members. No names, buildings, roads, rivers or landmarks were invented. OSM mapping can be incomplete/outdated even though downloaded object geometry is internally complete. Old brand spellings and the source's `Del Monte Kenya Pinneapple Farm` spelling are retained as supplied, not asserted to be current verified facts.

## Cartography and fonts

`../../tools/prepare_kenol.py` adapts the project's original restrained A003 QGIS style, extending road categories and applying scale-aware labels/visibility. It does not use official OSM Carto raster tiles or a downloaded third-party stylesheet. `kenol.qgz` is a relative-path EPSG:3857 QGIS project pointing to the separately retained Kenol GeoPackages under `build/field-tests/kenol/layers/`. Roads, named places/POIs, buildings, mapped green spaces and mapped water polygons come from the raw source. No waterway lines were supplied in this extract; none were drawn. No routing or navigation guarantee is made.

Raster labels use the existing project-local **DejaVu Sans** font files in `../fonts/`; their full license is preserved at `../fonts/LICENSE_DEJAVU`. No global font installation or new style/font download was performed. Raster labels need no phone-side font installation.

## Raster delivery

Package: `../../build/field-tests/kenol_test.mbtiles`, standalone PNG 256×256, TMS tile rows, zooms 13–17. It is **not a bundled Flutter asset**. Required OSM attribution is embedded in metadata for the existing map-library viewer. The raster is a Produced Work based on OSM data; the ODbL statement describes the underlying source/derived vector databases, not a claim that OSM is the author of this original map style.

Previews in `previews/` are assembled from the exported tiles with visible attribution in an added frame. They contain public OSM geography only—no current device position or private phone capture. See `../../docs/a006-f01-kenol-field-map.md` for exact checksums, validation, transfer evidence, limitations and manual field-test steps.
