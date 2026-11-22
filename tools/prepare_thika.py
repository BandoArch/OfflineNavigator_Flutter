"""Run with tools/run_qgis.cmd tools/prepare_thika.py (QGIS 3.44.15)."""
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import sys
import uuid

from qgis.core import (
    Qgis, QgsApplication, QgsCoordinateReferenceSystem, QgsCoordinateTransform,
    QgsFeature, QgsFillSymbol, QgsGeometry, QgsLineSymbol, QgsMarkerSymbol,
    QgsPalLayerSettings, QgsProject, QgsRectangle, QgsRuleBasedRenderer,
    QgsSingleSymbolRenderer, QgsTextBufferSettings, QgsTextFormat, QgsVectorLayer,
    QgsVectorLayerSimpleLabeling, QgsMapRendererParallelJob, QgsMapSettings,
)
from qgis.PyQt.QtCore import QSize
from qgis.PyQt.QtGui import QColor, QFont, QFontDatabase
from osgeo import gdal

ROOT = Path(__file__).resolve().parents[1]
SOURCE_HASH = '7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447'
assert hashlib.sha256((ROOT / 'gis/source/thika.osm').read_bytes()).hexdigest() == SOURCE_HASH
app = QgsApplication([], False, str(ROOT / 'gis/profile'))
app.initQgis()
sys.path.append(os.environ['QGIS_PREFIX_PATH'] + '/python/plugins')
from processing.core.Processing import Processing
Processing.initialize()
import processing

font_dir = ROOT / 'gis/fonts'
for font in font_dir.glob('*.ttf'):
    assert QFontDatabase.addApplicationFont(str(font)) >= 0
project = QgsProject.instance()
project.setCrs(QgsCoordinateReferenceSystem('EPSG:3857'))
project.setBackgroundColor(QColor('#f5f3ed'))
bounds = QgsRectangle(37.04403, -1.05126, 37.06470, -1.03553)
clip = QgsVectorLayer('Polygon?crs=EPSG:4326', 'supported source bounds', 'memory')
f = QgsFeature(); f.setGeometry(QgsGeometry.fromRect(bounds)); clip.dataProvider().addFeatures([f])
report = {'qgis': Qgis.QGIS_VERSION, 'gdal': gdal.VersionInfo(), 'source_sha256': SOURCE_HASH,
          'bounds': [bounds.xMinimum(), bounds.yMinimum(), bounds.xMaximum(), bounds.yMaximum()], 'layers': {}}


def layer(name, source_name, expression):
    source = QgsVectorLayer(str(ROOT / 'gis/source/thika.osm') + '|layername=' + source_name, name, 'ogr')
    assert source.isValid()
    selected = processing.run('native:extractbyexpression', {'INPUT': source, 'EXPRESSION': expression, 'OUTPUT': 'memory:'})['OUTPUT']
    path = str(ROOT / 'gis/layers' / (name + '.gpkg'))
    processing.run('native:clip', {'INPUT': selected, 'OVERLAY': clip, 'OUTPUT': path})
    result = QgsVectorLayer(path, name, 'ogr')
    assert result.isValid()
    project.addMapLayer(result)
    report['layers'][name] = {'count': result.featureCount(), 'names': sorted({str(f['name']) for f in result.getFeatures() if f['name']})}
    print(name, report['layers'][name], flush=True)
    return result


def labels(layer, size, color, placement):
    settings = QgsPalLayerSettings()
    settings.fieldName = 'name'
    settings.placement = placement
    fmt = QgsTextFormat(); fmt.setFont(QFont('DejaVu Sans')); fmt.setSize(size); fmt.setColor(QColor(color))
    buffer = QgsTextBufferSettings(); buffer.setEnabled(True); buffer.setSize(0.7); buffer.setColor(QColor('#fffdf8'))
    fmt.setBuffer(buffer); settings.setFormat(fmt)
    settings.priority = 7 if placement == Qgis.LabelPlacement.Line else 5
    layer.setLabeling(QgsVectorLayerSimpleLabeling(settings)); layer.setLabelsEnabled(True)


green = layer('green', 'multipolygons', '"landuse" IN (\'grass\',\'farmland\') OR "leisure" = \'park\' OR "natural" = \'scrub\'')
green.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#d8e7c6', 'outline_style': 'no'}))
labels(green, 9, '#42623a', Qgis.LabelPlacement.Horizontal)
settings = green.labeling().settings()
settings.fieldName = 'CASE WHEN "leisure" = \'park\' THEN "name" END'
settings.isExpression = True
green.setLabeling(QgsVectorLayerSimpleLabeling(settings))
# Retain real water polygons if the source ever has them; current extract has none.
water = layer('water_areas', 'multipolygons', '"natural" = \'water\'')
water.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#a5d4e4', 'outline_style': 'no'}))
buildings = layer('buildings', 'multipolygons', '"building" IS NOT NULL')
buildings.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '#d9d0c5', 'outline_color': '#bdb2a6', 'outline_width': '0.12'}))
streams = layer('streams', 'lines', '"waterway" IS NOT NULL')
streams.renderer().setSymbol(QgsLineSymbol.createSimple({'line_color': '#69a5c3', 'line_width': '0.65'}))
labels(streams, 9, '#36738e', Qgis.LabelPlacement.Line)
roads = layer('roads', 'lines', '"highway" IS NOT NULL')
root_rule = QgsRuleBasedRenderer.Rule(None)
for expression, width, color in [
    ('"highway" IN (\'trunk\',\'trunk_link\')', 1.7, '#edbd7a'),
    ('"highway" IN (\'residential\',\'unclassified\')', 0.95, '#ffffff'),
    ('"highway" = \'service\'', 0.55, '#ffffff'),
    ('"highway" IN (\'path\',\'track\')', 0.35, '#c5b49e')]:
    symbol = QgsLineSymbol.createSimple({'line_color': '#c6b9a7', 'line_width': str(width + 0.35), 'capstyle': 'round', 'joinstyle': 'round'})
    inner = QgsLineSymbol.createSimple({'line_color': color, 'line_width': str(width), 'capstyle': 'round', 'joinstyle': 'round'})
    symbol.appendSymbolLayer(inner.takeSymbolLayer(0))
    root_rule.appendChild(QgsRuleBasedRenderer.Rule(symbol, filterExp=expression))
renderer = QgsRuleBasedRenderer(root_rule); renderer.setUsingSymbolLevels(True)
for rule in root_rule.children():
    rule.symbol().symbolLayer(0).setRenderingPass(0); rule.symbol().symbolLayer(1).setRenderingPass(1)
roads.setRenderer(renderer)
labels(roads, 10, '#51483f', Qgis.LabelPlacement.Line)
pois = layer('named_points', 'points', '"name" IS NOT NULL')
pois.renderer().setSymbol(QgsMarkerSymbol.createSimple({'name': 'circle', 'color': '#70587c', 'outline_color': '#ffffff', 'size': '1.7'}))
labels(pois, 9, '#4f3c57', Qgis.LabelPlacement.OrderedPositionsAroundPoint)
landmarks = layer('named_areas', 'multipolygons', '"name" IS NOT NULL AND "leisure" IS NULL AND "waterway" IS NULL')
landmarks.renderer().setSymbol(QgsFillSymbol.createSimple({'color': '0,0,0,0', 'outline_style': 'no'}))
labels(landmarks, 9, '#594966', Qgis.LabelPlacement.Horizontal)
layers = [pois, landmarks, roads, streams, buildings, water, green]
project.layerTreeRoot().setHasCustomLayerOrder(True)
project.layerTreeRoot().setCustomLayerOrder(layers)
transform = QgsCoordinateTransform(QgsCoordinateReferenceSystem('EPSG:4326'), project.crs(), project)
extent = transform.transformBoundingBox(bounds)
project.viewSettings().setDefaultViewExtent(__import__('qgis.core', fromlist=['QgsReferencedRectangle']).QgsReferencedRectangle(extent, project.crs()))
project.setFileName(str(ROOT / 'gis/thika.qgz')); assert project.write()
settings = QgsMapSettings(); settings.setLayers(layers); settings.setDestinationCrs(project.crs())
settings.setExtent(extent); settings.setOutputSize(QSize(1400, 1065)); settings.setBackgroundColor(QColor('#f5f3ed'))
job = QgsMapRendererParallelJob(settings); job.start(); job.waitForFinished()
assert job.renderedImage().save(str(ROOT / 'gis/previews/thika-overview.png'))
context = __import__('qgis.core', fromlist=['QgsProcessingContext']).QgsProcessingContext(); context.setProject(project)
parameters = {'EXTENT': extent, 'ZOOM_MIN': 14, 'ZOOM_MAX': 17, 'DPI': 96, 'BACKGROUND_COLOR': QColor('#f5f3ed'), 'ANTIALIAS': True, 'TILE_FORMAT': 0, 'QUALITY': 75, 'METATILESIZE': 16, 'OUTPUT_FILE': str(ROOT / 'gis/temp' / (str(uuid.uuid4()) + '.mbtiles'))}
print('exporting', flush=True)
processing.run('native:tilesxyzmbtiles', parameters, context=context)
# QGIS supplies tiles; normalize metadata for MBTiles readers, after writer closes.
with sqlite3.connect(parameters['OUTPUT_FILE']) as db:
    metadata = {'name': 'Thika extract demo', 'format': 'png', 'type': 'baselayer', 'version': '1.3',
                'bounds': '37.04403,-1.05126,37.06470,-1.03553', 'center': '37.054365,-1.043395,16',
                'minzoom': '14', 'maxzoom': '17', 'attribution': '© OpenStreetMap contributors https://www.openstreetmap.org/copyright',
                'description': 'Limited local Thika OSM extract; no full-city coverage; ODbL 1.0'}
    for key, value in metadata.items():
        db.execute('DELETE FROM metadata WHERE name=?', (key,))
        db.execute('INSERT INTO metadata(name,value) VALUES (?,?)', (key, value))
    db.commit()
    report['tiles_by_zoom'] = dict(db.execute('SELECT zoom_level,count(*) FROM tiles GROUP BY zoom_level'))
    assert db.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
    # Remove deleted QGIS temporary output names/free pages for stable bytes.
    db.execute('VACUUM')
db.close()
os.replace(parameters['OUTPUT_FILE'], ROOT / 'assets/maps/thika_demo.mbtiles')
data = (ROOT / 'assets/maps/thika_demo.mbtiles').read_bytes()
report.update({'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest(), 'parameters': {'zoom_min': 14, 'zoom_max': 17, 'dpi': 96, 'metatile': 16}})
(ROOT / 'gis/manifest.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
print(json.dumps(report, indent=2), flush=True)
# Avoid provider teardown ordering on Windows; all explicit writers/jobs are closed.
