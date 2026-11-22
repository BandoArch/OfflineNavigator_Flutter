@echo off
setlocal
set QT_QPA_PLATFORM=offscreen
set QGIS_CUSTOM_CONFIG_PATH=%~dp0..\gis\profile
set TEMP=%~dp0..\gis\temp
set TMP=%TEMP%
if not exist "%TEMP%" mkdir "%TEMP%"
call "C:\Program Files\QGIS 3.44.15\bin\python-qgis-ltr.bat" %*
endlocal
