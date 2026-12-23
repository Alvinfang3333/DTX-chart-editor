# v0.6.8: delete-with-hidden-channel-notes + WAV preview fallback. Executes the REAL helper functions.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
function Fn([string]$name){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
    return $m[0].Extent.Text
}
foreach($name in 'Get-HiddenWavNotes','Format-HiddenNoteSummary'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Note([string]$ch,[string]$id){[pscustomobject]@{Channel=$ch;Id=$id;Bar=0}}
$script:channels=@('1A','11','1B','12','13','14','15','17','16','01','66')
$script:channelAlias=@{'1C'='1B';'18'='11';'19'='16'}
$script:displayChannels=@($script:channels)+@($script:channelAlias.Keys)
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '13' '01'))
[void]$script:events.Add((Note 'C2' '01'))
[void]$script:events.Add((Note 'c2' '01'))
[void]$script:events.Add((Note '62' '22'))
[void]$script:events.Add((Note '08' '01'))
[void]$script:events.Add((Note '61' '0Z'))
$h=@(Get-HiddenWavNotes @('01'))
Check ($h.Count -eq 2) 'WAV01: finds the 2 hidden C2 notes, ignores drum and ch08 BPM token'
$h=@(Get-HiddenWavNotes @('05'))
Check ($h.Count -eq 0) 'unused id: no hidden notes (Count is really 0)'
$h=@(Get-HiddenWavNotes @('01','22','0Z'))
Check ($h.Count -eq 4) 'several ids: C2 x2 + 62 + 61'
$t=Format-HiddenNoteSummary $h
Check ($t.Contains('通道 C2：2 個') -and $t.Contains('通道 62：1 個') -and $t.Contains('通道 61：1 個')) 'summary lists channel counts'
Check ((Format-HiddenNoteSummary @()) -eq '') 'no hidden notes -> empty summary'
$txt=[IO.File]::ReadAllText($source)
foreach($name in 'Remove-LibrarySound','Remove-LibrarySoundBatch'){
    $b=Fn $name
    Check ($b.Contains('Get-HiddenWavNotes') -and $b.Contains('Format-HiddenNoteSummary') -and $b.Contains('($notes+$hidden)')) ($name+' lists and removes hidden notes after confirmation')
    Check (-not $b.Contains('Assert-WavRemovalSafe')) ($name+' no longer hard-blocks')
    Check ($b.IndexOf('MessageBox') -lt $b.IndexOf('Save-UndoState')) ($name+' confirms before changing anything')
}
$r=Fn 'Remove-Reference'
Check ($r.Contains('Get-HiddenWavNotes') -and $r.Contains('throw')) 'right-panel single ref delete stays blocked with a clear message'
Check ($txt.Contains('PREVIEW_WAV_FALLBACK_FFMPEG')) 'WAV preview falls back to ffmpeg when Play() rejects the header'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}

# v0.7.10: 1C/18/19 now share the LP/HH/CY lanes and are therefore NOT hidden
$script:events.Clear()
[void]$script:events.Add((Note '1C' '01'))
[void]$script:events.Add((Note '18' '01'))
[void]$script:events.Add((Note '19' '01'))
Check (@(Get-HiddenWavNotes @('01')).Count -eq 0) '1C/18/19 are displayed lanes, not hidden'
