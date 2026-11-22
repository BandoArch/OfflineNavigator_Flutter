"""QGIS-only field-data renderer. tools/run_qgis.cmd tools/prepare_kenol.py
Never writes an existing Thika asset or any application file. Refuses overwrite.
"""
from collections import Counter
import json
import os
from pathlib import Path
import sqlite3
import sys
import time
import uuid

from qgis.core import (
    Qgis, QgsApplication, QgsCoordinateReferenceSystem, QgsCoordinateTransform,
    QgsDistanceArea, QgsFeature, QgsFillSymbol, QgsGeometry, QgsLineSymbol,
    QgsMarkerSymbol, QgsPalLayerSettings, QgsProject, QgsRectangle,
    QgsRuleBasedRenderer, QgsTextBufferSettings, QgsTextFormat, QgsVectorLayer,
    QgsVectorLayerSimpleLabeling, QgsProcessingContext, QgsProcessingFeedback,
    QgsReferencedRectangle,
)
from qgis.PyQt.QtGui import QColor, QFont, QFontDatabase
from osgeo import gdal

from fetch_kenol import digest

ROOT = Path(__file__).resolve().parents[1]
GIS = ROOT / 'gis/kenol'
DATA = ROOT / 'build/field-tests/kenol'
OUTPUT = ROOT / 'build/field-tests/kenol_test.mbtiles'
plan = json.loads((GIS / 'plan.json').read_text())
acquisition = json.loads((GIS / 'acquisition.json').read_text())
inspection = json.loads((GIS / 'source-inspection.json').read_text())
SOURCE = ROOT / acquisition['source_path']
assert acquisition['status'] == 'complete'
assert not inspection['missing_way_nodes'] and not inspection['missing_relation_members']
assert digest(SOURCE) == acquisition['sha256']
assert not OUTPUT.exists() and not (GIS / 'kenol.qgz').exists(), 'Refuse existing output/project overwrite'
for directory in [DATA / 'layers', DATA / 'temp', DATA / 'profile', GIS / 'previews']:
    directory.mkdir(parents=True, exist_ok=True)
app = QgsApplication([], False, str(DATA / 'profile'))
app.initQgis()
sys.path.append(os.environ['QGIS_PREFIX_PATH'] + '/python/plugins')
from processing.core.Processing import Processing
Processing.initialize()
import processing

for font in (ROOT / 'gis/fonts').glob('*.ttf'):
    assert QFontDatabase.addApplicationFont(str(font)) >= 0
project = QgsProject.instance()
project.setCrs(QgsCoordinateReferenceSystem('EPSG:3857'))
project.setFilePathStorage(Qgis.FilePathType.Relative)
project.setBackgroundColor(QColor('#f5f3ed'))
project.setTitle('Kenol offline GPS field-test — OpenStreetMap')
bounds = QgsRectangle(*plan['bounds_wsen'])
clip = QgsVectorLayer('Polygon?crs=EPSG:4326', 'requested 10km extent', 'memory')
feature = QgsFeature()
feature.setGeometry(QgsGeometry.fromRect(bounds))
clip.dataProvider().addFeatures([feature])
report = {'qgis': Qgis.QGIS_VERSION, 'gdal': gdal.VersionInfo(),
          'source_sha256': acquisition['sha256'], 'bounds_wsen': plan['bounds_wsen'],
          'layers': {}, 'zoom_min': 13, 'zoom_max': 17, 'tile_size': 256,
          'metatile': 16, 'dpi': 96, 'geometry_repairs': {}}


def layer(name, source_name, expression):
    source = QgsVectorLayer(str(SOURCE) + '|layername=' + source_name, name, 'ogr')
    assert source.isValid(), source_name
    selected = processing.run('native:extractbyexpression', {
        'INPUT': source, 'EXPRESSION': expression, 'OUTPUT': 'memory:'})['OUTPUT']
    invalid = [f.id() for f in selected.getFeatures() if not f.geometry().isGeosValid()]
    report['geometry_repairs'][name] = {'invalid_before_clip': len(invalid)}
    if invalid:
        selected = processing.run('native:fixgeometries', {'INPUT': selected, 'OUTPUT': 'memory:'})['OUTPUT']
    path = DATA / 'layers' / (name + '.gpkg')
    assert not path.exists(), f'Existing layer {path}; no overwrite'
    processing.run('native:clip', {'INPUT': selected, 'OVERLAY': clip, 'OUTPUT': str(path)})
    result = QgsVectorLayer(str(path), name, 'ogr')
    assert result.isValid()
    assert all(f.geometry().isGeosValid() for f in result.getFeatures())
    project.addMapLayer(result)
    report['layers'][name] = {'count': result.featureCount(),
        'names': sorted({str(f['name']) for f in result.getFeatures() if f['name']}),
        'clipped_geopackage': path.relative_to(ROOT).as_posix()}
    if name == 'roads':
        report['layers'][name]['highway_categories'] = dict(Counter(str(f['highway']) for f in result.getFeatures()))
    print(name, json.dumps(report['layers'][name]), flush=True)
    return result


def labels(target, size, color, placement, expression='"name"', priority=5):
    settings = QgsPalLayerSettings()
    settings.fieldName = expression
    settings.isExpression = True
    settings.placement = placement
    settings.priority = priority
    fmt = QgsTextFormat()
    fmt.setFont(QFont('DejaVu Sans'))
    fmt.setSize(size)
    fmt.setColor(QColor(color))
    buffer = QgsTextBufferSettings()
    buffer.setEnabled(True)
    buffer.setSize(0.7)
    buffer.setColor(QColor('#fffdf8'))
    fmt.setBuffer(buffer)
    settings.setFormat(fmt)
    target.setLabeling(QgsVectorLayerSimpleLabeling(settings))
    target.setLabelsEnabled(True)


green = layer('green', 'multipolygons', '"landuse" IN (\'grass\',\'farmland\',\'forest\',\'meadow\',\'orchard\') OR "leisure" IN (\'park\',\'golf_course\',\'recreation_ground\',\'pitch\',\'garden\') OR "natural" IN (\'scrub\',\'wood\',\'grassland\')')
green.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#d8e7c6', 'outline_style': 'no'}))
labels(green, 9, '#42623a', Qgis.LabelPlacement.Horizontal,
       'CASE WHEN @map_scale < 25000 THEN "name" END')
water = layer('water_areas', 'multipolygons', '"natural" = \'water\' OR "waterway" IS NOT NULL')
# OGR's standard multipolygon schema may keep waterway in other_tags instead.
water.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#a5d4e4', 'outline_style': 'no'}))
labels(water, 9, '#36738e', Qgis.LabelPlacement.Horizontal)
buildings = layer('buildings', 'multipolygons', '"building" IS NOT NULL')
buildings.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#d9d0c5', 'outline_color': '#bdb2a6', 'outline_width': '0.12'}))
buildings.setScaleBasedVisibility(True)
buildings.setMinimumScale(30000)
buildings.setMaximumScale(0)
streams = layer('streams', 'lines', '"waterway" IS NOT NULL')
streams.renderer().setSymbol(QgsLineSymbol.createSimple({'line_color': '#69a5c3', 'line_width': '0.65'}))
labels(streams, 9, '#36738e', Qgis.LabelPlacement.Line)
rail = layer('railway', 'lines', '"railway" IS NOT NULL')
rail.renderer().setSymbol(QgsLineSymbol.createSimple({'line_color': '#89847d', 'line_width': '0.45', 'line_style': 'dash'}))
roads = layer('roads', 'lines', '"highway" IS NOT NULL')
root_rule = QgsRuleBasedRenderer.Rule(None)
rules = [
    ('"highway" IN (\'motorway\',\'motorway_link\')', 1.9, '#e6a1a0', False),
    ('"highway" IN (\'trunk\',\'trunk_link\')', 1.7, '#edbd7a', False),
    ('"highway" IN (\'primary\',\'primary_link\')', 1.4, '#f3d58a', False),
    ('"highway" IN (\'secondary\',\'secondary_link\')', 1.15, '#f4e6a7', False),
    ('"highway" IN (\'tertiary\',\'tertiary_link\')', 1.0, '#fff2c5', False),
    ('"highway" IN (\'residential\',\'unclassified\',\'living_street\') AND @map_scale < 60000', .85, '#ffffff', False),
    ('"highway" = \'service\' AND @map_scale < 30000', .5, '#ffffff', False),
    ('"highway" = \'track\' AND @map_scale < 30000', .35, '#c5b49e', True),
    ('"highway" IN (\'path\',\'footway\',\'cycleway\',\'bridleway\',\'steps\') AND @map_scale < 30000', .25, '#b19d86', True),
    ('"highway" IN (\'construction\',\'proposed\')', .4, '#b7aba0', True),
    ('"highway" NOT IN (\'motorway\',\'motorway_link\',\'trunk\',\'trunk_link\',\'primary\',\'primary_link\',\'secondary\',\'secondary_link\',\'tertiary\',\'tertiary_link\',\'residential\',\'unclassified\',\'living_street\',\'service\',\'track\',\'path\',\'footway\',\'cycleway\',\'bridleway\',\'steps\',\'construction\',\'proposed\') AND @map_scale < 30000', .5, '#ddd4c9', False),
]
for expression, width, color, dashed in rules:
    casing = QgsLineSymbol.createSimple({'line_color': '#c6b9a7', 'line_width': str(width + .3), 'capstyle': 'round', 'joinstyle': 'round'})
    inner = QgsLineSymbol.createSimple({'line_color': color, 'line_width': str(width), 'capstyle': 'round',
        'joinstyle': 'round', 'line_style': 'dash' if dashed else 'solid'})
    casing.appendSymbolLayer(inner.takeSymbolLayer(0))
    root_rule.appendChild(QgsRuleBasedRenderer.Rule(casing, filterExp=expression))
renderer = QgsRuleBasedRenderer(root_rule)
renderer.setUsingSymbolLevels(True)
for rule in root_rule.children():
    rule.symbol().symbolLayer(0).setRenderingPass(0)
    rule.symbol().symbolLayer(1).setRenderingPass(1)
roads.setRenderer(renderer)
labels(roads, 10, '#51483f', Qgis.LabelPlacement.Line,
    'CASE WHEN "highway" IN (\'motorway\',\'trunk\',\'primary\',\'secondary\',\'tertiary\') OR @map_scale < 25000 THEN coalesce("name", "ref") END', 7)
places = layer('places', 'points', '"name" IS NOT NULL AND "place" IN (\'town\',\'village\',\'hamlet\',\'suburb\',\'neighbourhood\')')
places.renderer().setSymbol(QgsMarkerSymbol.createSimple({'name': 'circle', 'color': '#425c61', 'outline_color': '#ffffff', 'size': '2.1'}))
labels(places, 12, '#29434a', Qgis.LabelPlacement.OrderedPositionsAroundPoint, priority=10)
pois = layer('named_points', 'points', '"name" IS NOT NULL AND ("place" IS NULL OR "place" NOT IN (\'town\',\'village\',\'hamlet\',\'suburb\',\'neighbourhood\'))')
pois.renderer().setSymbol(QgsMarkerSymbol.createSimple({'name': 'circle', 'color': '#70587c', 'outline_color': '#ffffff', 'size': '1.7'}))
pois.setScaleBasedVisibility(True)
pois.setMinimumScale(40000)
pois.setMaximumScale(0)
labels(pois, 9, '#4f3c57', Qgis.LabelPlacement.OrderedPositionsAroundPoint,
       'CASE WHEN @map_scale < 22000 THEN "name" END')
landmarks = layer('named_areas', 'multipolygons', '"name" IS NOT NULL AND "place" IS NULL AND "landuse" IS NULL AND "natural" IS NULL AND "leisure" IS NULL')
landmarks.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '0,0,0,0', 'outline_style': 'no'}))
labels(landmarks, 9, '#594966', Qgis.LabelPlacement.Horizontal,
       'CASE WHEN @map_scale < 18000 THEN "name" END')
layers = [places, pois, landmarks, roads, rail, streams, buildings, water, green]
project.layerTreeRoot().setHasCustomLayerOrder(True)
project.layerTreeRoot().setCustomLayerOrder(layers)
transform = QgsCoordinateTransform(QgsCoordinateReferenceSystem('EPSG:4326'), project.crs(), project)
extent = transform.transformBoundingBox(bounds)
project.viewSettings().setDefaultViewExtent(QgsReferencedRectangle(extent, project.crs()))
project.setFileName(str(GIS / 'kenol.qgz'))
assert project.write()
# Independent ellipsoidal verification via QGIS (not the acquisition formula).
distance = QgsDistanceArea()
distance.setSourceCrs(QgsCoordinateReferenceSystem('EPSG:4326'), project.transformContext())
distance.setEllipsoid('WGS84')
from qgis.core import QgsPointXY
lon, lat = plan['public_town_reference_lon_lat']
report['qgis_extent_check_m'] = {
    'centre_meridian_height': distance.measureLine(QgsPointXY(lon, bounds.yMinimum()), QgsPointXY(lon, bounds.yMaximum())),
    'east_west_geodesic_chord': distance.measureLine(QgsPointXY(bounds.xMinimum(), lat), QgsPointXY(bounds.xMaximum(), lat)),
}
assert all(abs(value - 10000) < .1 for value in report['qgis_extent_check_m'].values())
context = QgsProcessingContext()
context.setProject(project)
staging = DATA / 'temp' / (str(uuid.uuid4()) + '.mbtiles')
started = time.perf_counter()


class Guard(QgsProcessingFeedback):
    def setProgress(self, progress):
        if (staging.exists() and staging.stat().st_size > 200000000) or time.perf_counter() - started > 1200:
            self.cancel()
            raise RuntimeError('Measured output/time exceeded 200 MB / 20-minute guard; stopped without extent reduction')
        super().setProgress(progress)


parameters = {'EXTENT': extent, 'ZOOM_MIN': 13, 'ZOOM_MAX': 17, 'DPI': 96,
    'BACKGROUND_COLOR': QColor('#f5f3ed'), 'ANTIALIAS': True, 'TILE_FORMAT': 0,
    'QUALITY': 75, 'METATILESIZE': 16, 'OUTPUT_FILE': str(staging)}
print('Exporting Kenol 1604 predicted tiles', flush=True)
processing.run('native:tilesxyzmbtiles', parameters, context=context, feedback=Guard())
assert staging.stat().st_size <= 200000000, 'Unexpectedly large output: stopped, not delivered'
with sqlite3.connect(staging) as db:
    metadata = {
        'name': 'Kenol 10 km offline GPS field test', 'format': 'png', 'scheme': 'tms',
        'type': 'baselayer', 'version': '1.3',
        'bounds': ','.join(str(value) for value in plan['bounds_wsen']),
        'center': f'{lon},{lat},15', 'minzoom': '13', 'maxzoom': '17',
        'attribution': '© OpenStreetMap contributors https://www.openstreetmap.org/copyright',
        'description': f'Kenol, Muranga County, Kenya; approximately 10 x 10 km; OSM data {acquisition["osm_base_utc"]}; ODbL 1.0; field-test map, not a navigation guarantee',
    }
    for key, value in metadata.items():
        db.execute('DELETE FROM metadata WHERE name=?', (key,))
        db.execute('INSERT INTO metadata(name,value) VALUES (?,?)', (key, value))
    # Explicit exact unique lookup index required by the existing Android importer.
    db.execute('CREATE UNIQUE INDEX IF NOT EXISTS kenol_tile_lookup ON tiles(zoom_level,tile_column,tile_row)')
    db.commit()
    report['schema'] = list(db.execute("SELECT type,name,sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'"))
    report['tiles_by_zoom'] = dict(db.execute('SELECT zoom_level,count(*) FROM tiles GROUP BY zoom_level'))
    assert report['tiles_by_zoom'] == {int(z): item['tiles'] for z, item in plan['predicted_tiles_by_zoom'].items()}
    assert db.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
    db.execute('VACUUM')
db.close()
assert staging.stat().st_size <= 200000000
staging.replace(OUTPUT)
report.update({'output': OUTPUT.relative_to(ROOT).as_posix(), 'bytes': OUTPUT.stat().st_size,
    'sha256': digest(OUTPUT),
    'export_and_normalization_seconds': round(time.perf_counter() - started, 3)})
(GIS / 'render-manifest.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
print(json.dumps(report, indent=2, ensure_ascii=False), flush=True)
# All SQLite writers/processing jobs are closed; no source/provider file changes.
