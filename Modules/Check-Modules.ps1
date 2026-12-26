$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$log = Join-Path $root '模組檢查.log'
function Log([string]$message) { $t=('['+(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+'] '+$message); Write-Host $t; Add-Content -LiteralPath $log -Value $t -Encoding UTF8 }
try {
  Set-Content -LiteralPath $log -Value 'DTX v0.5.3 module validation' -Encoding UTF8
  Add-Type -AssemblyName PresentationFramework
  Add-Type -AssemblyName PresentationCore
  Add-Type -AssemblyName WindowsBase
  Add-Type -AssemblyName System.Xaml
  $names=@('System','System.Core','System.Xaml','WindowsBase','PresentationCore','PresentationFramework')
  $refs = New-Object 'System.Collections.Generic.List[string]'
  foreach($name in $names) {
    $a=[AppDomain]::CurrentDomain.GetAssemblies() | Where-Object {$_.GetName().Name -eq $name -and $_.Location} | Select-Object -First 1
    if(-not $a){$a=[Reflection.Assembly]::Load($name)}
    if(-not $a -or -not (Test-Path -LiteralPath $a.Location)){throw ('組件參照不存在: '+$name)}
    [void]$refs.Add([string]$a.Location)
    Log ('REFERENCE_OK '+$name)
  }
  Add-Type -Path (Join-Path $root 'Modules/DtxSmoothRenderer.cs') -ReferencedAssemblies ([string[]]$refs.ToArray()) -ErrorAction Stop
  foreach($t in @('DtxSmoothRenderer','DtxTempoPoint','DtxVisualNote')) {
    if(-not ($t -as [type])){throw ('無法載入 C# 類別: '+$t)}
  }
  Log 'RENDERER_COMPILE_OK'
  $naudio=Join-Path $root 'Lib\NAudio.dll'
  if(-not (Test-Path -LiteralPath $naudio)){throw '找不到 Lib\NAudio.dll。請重新完整解壓縮 ZIP（NAudio.dll 隨 ZIP 附帶）。'}
  $asm=[Reflection.Assembly]::LoadFrom($naudio)
  if($asm.GetName().Name -ne 'NAudio'){throw 'NAudio.dll 不是有效的 NAudio 組件'}
  Log ('NAUDIO_OK '+$asm.GetName().Version)
  Add-Type -Path (Join-Path $root 'Modules/DtxPlaybackEngine.cs') -ReferencedAssemblies ([string[]](@($refs.ToArray()) + @($naudio))) -ErrorAction Stop
  if(-not ('DtxPlaybackEngine' -as [type])){throw 'DtxPlaybackEngine 類別未載入'}
  Log 'AUDIO_COMPILE_OK'
  Add-Type -AssemblyName System.Windows.Forms,System.Drawing
  Add-Type -Path (Join-Path $root 'Modules/DtxUiWatch.cs') -ReferencedAssemblies WindowsBase,System.Windows.Forms,System.Drawing -ErrorAction Stop
  if(-not ('DtxUiWatch' -as [type]) -or -not ('DtxWin32Owner' -as [type])){throw 'DtxUiWatch 類別未載入'}
  Log 'UIWATCH_COMPILE_OK'
  Log 'MODULE_CHECK_PASSED'
  exit 0
} catch {
  Log ('MODULE_CHECK_FAILED '+$_.Exception.ToString())
  exit 1
}
