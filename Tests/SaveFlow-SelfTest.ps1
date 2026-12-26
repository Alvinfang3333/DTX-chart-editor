# 2026-12-08 fixes: console window / recovery file, project folder, one question when overwriting.
# Executes the REAL functions from DTXChartEditor.ps1 where they do not need the WPF window.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$src=[IO.File]::ReadAllText($source,[Text.Encoding]::UTF8)
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dtx_saveflow_'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tmp)
try{
# ---- B7: the black console window
$cmd=[IO.File]::ReadAllText((Join-Path $root 'Start_Editor.cmd'))
Check ($cmd.Contains('set "DTX_EDITOR_HIDE_CONSOLE=1"')) 'Start_Editor.cmd asks the editor to hide its console'
$rs=$src.Substring($src.IndexOf('if($script:restartAfterClose){'))
Check ($rs.Contains('-WindowStyle Hidden') -and $rs.Contains('DTX_EDITOR_REOPEN')) 'language restart: PowerShell starts hidden (no extra black window) and reopens the chart'
Check ($src.IndexOf("`nInitialize-ConsoleGuard") -gt 0 -and $src.IndexOf("`nInitialize-ConsoleGuard") -lt $src.IndexOf('$null=$window.ShowDialog()')) 'console guard is installed before the window opens'
Check ((Fn 'Invoke-StartupReopen').Contains('Show-RecoveryOffer')) 'next start offers the recovery file first'
# the C# guard compiles
Add-Type -AssemblyName WindowsBase
$cs=[regex]::Match($src,"(?s)Add-Type -TypeDefinition @'\n(using System;\nusing System.Runtime.InteropServices;\nusing System.Windows.Threading;.*?)\n'@").Groups[1].Value
Check ($cs.Length -gt 100) 'console guard source found'
Add-Type -TypeDefinition $cs -ReferencedAssemblies @('WindowsBase','System.dll')
Check ([bool]('DtxConsoleGuard' -as [type])) 'console guard (close / log off / shut down handler) compiles'
# recovery round trip with the real functions
foreach($n in 'Get-RecoveryFile','Get-RecoveryJson','Write-RecoveryFile','ConvertTo-PlainHashtable','Read-RecoveryState','MakeNote','Assert-EditorSnapshotValid'){Invoke-Expression (Fn $n)}
function Log([string]$s){}
$script:appDir=$tmp;$script:file=Join-Path $tmp 'song\chart.dtx';$script:dirty=$true
$script:lines=[string[]]@('#TITLE: t','#BPM: 120','#WAV01: kick.wav','#00113: 01010101')
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((MakeNote 1 '13' 0 4 '01'));[void]$script:events.Add((MakeNote 2 '12' 3 16 '02'))
$script:edited=@{'002_12'=$true};$script:sounds=@{'01'='kick.wav';'02'='snare.wav'};$script:sourcePaths=@{'02'='C:\elsewhere\snare.wav'}
$script:pendingSoundCopies=@{'02'='C:\elsewhere\snare.wav'};$script:audioLibrary=@{'C:\elsewhere\snare.wav'='C:\elsewhere\snare.wav'};$script:pendingBgmId=''
Check ((Write-RecoveryFile 'test') -and [IO.File]::Exists((Get-RecoveryFile))) 'unsaved changes are written to Recovery\unsaved.json'
$rec=Read-RecoveryState (Get-RecoveryFile)
Assert-EditorSnapshotValid $rec.State
$e2=@($rec.State.Events)
Check ($rec.File -eq $script:file -and $e2.Count -eq 2 -and $e2[1].Bar -eq 2 -and $e2[1].Channel -eq '12' -and $e2[1].Numer -eq 3 -and $e2[1].Denom -eq 16 -and $rec.State.Sounds['02'] -eq 'snare.wav' -and $rec.State.SourcePaths['02'] -eq 'C:\elsewhere\snare.wav' -and $rec.State.Edited.ContainsKey('002_12') -and @($rec.State.Lines).Count -eq 4 -and $rec.State.Dirty) 'recovery file reads back as a valid editor snapshot (Notes, sounds, sources, edited bars)'
$script:dirty=$false;[IO.File]::Delete((Get-RecoveryFile))
Check (-not (Write-RecoveryFile 'test') -and -not [IO.File]::Exists((Get-RecoveryFile))) 'nothing unsaved = no recovery file'

# ---- project folder
foreach($n in 'Get-ProjectDir','Set-ProjectDir','Set-DialogProjectDir'){Invoke-Expression (Fn $n)}
function Update-ProjectButton{}
$status=[pscustomobject]@{Text=''}
$script:projectFile=Join-Path $tmp 'ProjectFolder.txt';$script:projectDir=$null
$pd=Join-Path $tmp 'Songs';[void][IO.Directory]::CreateDirectory($pd)
Add-Type -AssemblyName System.Windows.Forms
$d0=New-Object System.Windows.Forms.OpenFileDialog
Check (-not (Set-DialogProjectDir $d0)) 'no project folder: dialogs are left alone'
Set-ProjectDir $pd
Check ((Get-ProjectDir) -eq $pd -and ([IO.File]::ReadAllText($script:projectFile)).Trim() -eq $pd) 'set as project: remembered in ProjectFolder.txt'
$d1=New-Object System.Windows.Forms.OpenFileDialog;$d2=New-Object System.Windows.Forms.FolderBrowserDialog
Check ((Set-DialogProjectDir $d1) -and $d1.InitialDirectory -eq $pd -and (Set-DialogProjectDir $d2) -and $d2.SelectedPath -eq $pd) 'file and folder dialogs start in the project folder'
Set-ProjectDir ''
Check ($null -eq (Get-ProjectDir) -and -not [IO.File]::Exists($script:projectFile)) 'clear project folder'
$nb=Fn 'New-BlankDtx'
Check ($nb.Contains("`$dlg.FileName=''") -and -not $nb.Contains('NewChart.dtx') -and $nb.Contains('Set-DialogProjectDir $dlg') -and $nb.Contains("GetFolderPath('Desktop')")) 'new chart: empty name, project folder or Desktop (never the last song folder)'
Check ((Fn 'Show-NewProjectBgmReminder').Contains('ProjChk') -and (Fn 'Show-NewProjectBgmReminder').Contains('Set-ProjectDir $folder')) 'new chart dialog has the "set as project" option'
Check ($src.Contains("`$dlg.Filter=(T 'DTX 譜面 (*.dtx)|*.dtx');[void](Set-DialogProjectDir `$dlg)") -and $src.Contains("(T 'MusicXML (*.musicxml;*.xml;*.mxl)|*.musicxml;*.xml;*.mxl|所有檔案 (*.*)|*.*')`n        [void](Set-DialogProjectDir `$dlg)") -and ([regex]::Matches($src,'Set-DialogProjectDir \$(dlg|pick)')).Count -ge 6) 'Open DTX and MusicXML import start in the project folder'
Check ($src.Contains('x:Name="ProjectBtn"') -and $src.Contains("'ProjectBtn'") -and (Fn 'Show-ProjectMenu').Contains("Set-ProjectDir ''")) '📁 project button: set / choose / clear'

# ---- U6: overwrite = one question
$sc=Fn 'Save-Current'
Check (([regex]::Matches($sc,'MessageBox\]::Show')).Count -eq 1) 'overwrite asks exactly one question'
$si=Fn 'Commit-EditorSaveInner';$co=Fn 'Commit-EditorSaveCore'
Check (-not $si.Contains('Invoke-BgmAdjustBake') -and -not $si.Contains('YesNoCancel')) 'no #BGMADJUST bake question at save (#BGMADJUST is kept)'
Check (-not $co.Contains("'未引用音效提醒'") -and $co.Contains('-not $isOverwrite -and $copyCount -gt 0 -and -not (Confirm-DtxSafeSavePlan $plan)') -and -not $co.Contains('Prompt ($kind')) 'no unreferenced-sound, copy-preview or "saved" boxes when overwriting (status bar instead)'
Check ($si.Contains('儲存前刪除裁切後多餘的小節')) 'the only extra question left: deleting bars after a pending BGM trim'
}finally{try{Remove-Item -LiteralPath $tmp -Recurse -Force}catch{}}
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
if($Pause){Read-Host 'Press Enter'}
