import os
import sys
from pathlib import Path
from qgis.core import QgsApplication, Qgis, QgsVectorLayer
from osgeo import gdal
app = QgsApplication([], False, str(Path(__file__).resolve().parents[1] / 'gis/profile'))
app.initQgis()
sys.path.append(os.environ['QGIS_PREFIX_PATH'] + '/python/plugins')
from processing.core.Processing import Processing
Processing.initialize()
print('QGIS', Qgis.QGIS_VERSION, 'GDAL', gdal.VersionInfo(), 'Python', sys.version)
print('providers', [p.id() for p in app.processingRegistry().providers()])
alg = app.processingRegistry().algorithmById('native:tilesxyzmbtiles')
print('algorithm', alg.id() if alg else None)
if alg:
    for p in alg.parameterDefinitions():
        print(p.name(), p.description(), p.defaultValue())
source = str(Path(__file__).resolve().parents[2] / 'Map_Desktop_LVGL/assets/map.osm')
for name in ('points', 'lines', 'multipolygons', 'multilinestrings'):
    layer = QgsVectorLayer(source + '|layername=' + name, name, 'ogr')
    print(name, layer.isValid(), layer.featureCount(), [f.name() for f in layer.fields()])
    for f in list(layer.getFeatures())[:2]:
        print(f.attributes())
