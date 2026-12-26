# Windows 10/11; PowerShell 5.1; standalone WPF entry point of the editor (v0.9, UI language switch).
$ErrorActionPreference = 'Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$logDir=Join-Path $root 'Logs'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$launcherLog=Join-Path $logDir 'Launcher.log'
function Write-LauncherLog([string]$message){
    try {Add-Content -LiteralPath $launcherLog -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $message) -Encoding UTF8} catch {}
}
try {
    if([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA){
        throw 'WPF requires STA. Please start through Start_Editor.cmd.'
    }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    foreach($filename in @('App/DTXChartEditor.ps1','Modules/DtxResourceSafety.ps1','Modules/DtxPlaybackEngine.cs','Modules/DtxSmoothRenderer.cs','Modules/DtxBpmDiag.cs')) {
        if(-not (Test-Path -LiteralPath (Join-Path $root $filename))){throw ('缺少主程式必要檔案：'+$filename)}
    }
    $naudio=Join-Path $root 'Lib\NAudio.dll'
    # NAudio.dll ships in Lib\ (nothing is downloaded). If it is missing, the editor still starts; playback explains how to restore it.
    if(-not (Test-Path -LiteralPath $naudio)){Write-LauncherLog 'NAUDIO_MISSING Lib\NAudio.dll'}
    Write-LauncherLog 'FULL_EDITOR_START v0.9.5'
    & (Join-Path $root 'App/DTXChartEditor.ps1')
    Write-LauncherLog 'FULL_EDITOR_CLOSED'
    exit 0
} catch {
    Write-LauncherLog ('FATAL '+$_.Exception.ToString())
    try {[System.Windows.MessageBox]::Show($_.Exception.ToString(),'DTX Chart Editor 無法啟動','OK','Error')|Out-Null}
    catch {Write-Host $_.Exception.ToString()}
    exit 1
}
