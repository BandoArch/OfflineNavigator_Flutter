# Thika local extract — data, map and font notice

**© OpenStreetMap contributors** — https://www.openstreetmap.org/copyright

Source and derived vector data are available under the Open Database License (ODbL) 1.0: https://opendatacommons.org/licenses/odbl/1-0/ . A downloaded copy of that official legal-code webpage is in `source/ODbL-1.0.html`. The source XML and derived clipped GeoPackages are supplied with this workspace to keep provenance and underlying data available; keep the ODbL notice with redistributed databases. The PNG map is a Produced Work based on OSM data, not the official OSM standard raster style.

Input: `source/thika.osm`, copied without alteration from the read-only desktop reference. SHA-256 `7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447`. Original download date is unknown; OSM object timestamps run from 2012-12-01 to 2026-09-11. Limited extraction bbox: W 37.04403 / S -1.05126 / E 37.06470 / N -1.03553. No missing geometry or names have been invented.

Cartography is defined by this project's `tools/prepare_thika.py` and saved in `thika.qgz`. It uses original simple QGIS symbols/label settings, not a copied OSM Carto or commercial map style. No additional third-party style assets were used. Font: **DejaVu Sans**, copied from the verified QGIS distribution with its complete notice in `fonts/LICENSE_DEJAVU`. The script registers the local TTF in its process without installing it globally. When inspecting the QGIS project interactively, use DejaVu Sans; the packaged raster tiles already contain the rendered glyphs and do not require fonts on Android.

The Flutter UI visibly displays the OSM contributor credit and copyright URL. No online tiles or map server are used. This is a small local map demonstration, not a complete Thika, Kenya, routing or GPS product.
