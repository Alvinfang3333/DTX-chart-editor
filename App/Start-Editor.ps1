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
    if(-not (Test-Path -LiteralPath $naudio)) {
        $reply=[System.Windows.MessageBox]::Show(
           '目前找不到 Lib\NAudio.dll（NAudio 1.10）。'+"`n`n"+
           '完整編輯器仍可啟動、編輯 Note、管理引用及儲存 DTX，但播放功能需要 NAudio。'+"`n`n"+
           '是否現在從 NuGet 官方來源下載並安裝 NAudio 1.10？（選否可先測試編輯功能）',
           'DTX Chart Editor v0.9.2 — 播放元件', 'YesNo','Question')
        if($reply -eq [System.Windows.MessageBoxResult]::Yes) {
            try {
                & (Join-Path $root 'Modules/Install-NAudio.ps1')
                if(-not (Test-Path -LiteralPath $naudio)){throw '安裝程式未產生 Lib\NAudio.dll'}
                [System.Windows.MessageBox]::Show('NAudio 安裝完成，可以測試鼓譜播放。','安裝成功','OK','Information')|Out-Null
            } catch {
                Write-LauncherLog ('NAUDIO_INSTALL_FAILED '+$_.Exception.ToString())
                [System.Windows.MessageBox]::Show(('NAudio 安裝未完成：'+$_.Exception.Message+"`n"+'仍可繼續測試非播放功能。'),'音訊元件安裝失敗','OK','Warning')|Out-Null
            }
        }
    }
    Write-LauncherLog 'FULL_EDITOR_START v0.9.2'
    & (Join-Path $root 'App/DTXChartEditor.ps1')
    Write-LauncherLog 'FULL_EDITOR_CLOSED'
    exit 0
} catch {
    Write-LauncherLog ('FATAL '+$_.Exception.ToString())
    try {[System.Windows.MessageBox]::Show($_.Exception.ToString(),'DTX Chart Editor 無法啟動','OK','Error')|Out-Null}
    catch {Write-Host $_.Exception.ToString()}
    exit 1
}
