@echo off
setlocal
cd /d "%~dp0"
rem One editor: App\DTXChartEditor.ps1 (v0.9.5). Every suite runs once on it.
set "DTX_EDITOR_FILE="
for %%T in (Integrated BGM-DynamicID Guardrails BgmCleanup LegacySyntax AutoRefs MultiSelect HiddenChannel Ux Anchors PlaceTools BgmTrim BpmTag SoundVolume AuthorMark BpmDiag BpmMarks TempoLane ImportWav AutoAlign SaveFlow XmlImportDialog PlaybackMarksDc TrimFade Arrange AudioOnly SharedLaneSave EditSaveFuzz EditorFiles SoundFx RideLanePanel XmlExport Fixes093 LaneMerge RefWave BassWave Speed093 UiWatch Safety BgmDupUnused SongInfo Playback-EndPolicy I18n) do (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0%%T-SelfTest.ps1"
  if errorlevel 1 goto fail
)
echo.
echo ALL SUITES PASSED
pause
exit /b 0
:fail
echo.
echo FAILED
pause
exit /b 1