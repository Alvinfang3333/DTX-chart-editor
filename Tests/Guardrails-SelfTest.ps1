# Windows PowerShell 5.1; independent security/preflight tests with temporary DTX files.
# Does not start WPF, play audio, edit any user DTX, or require NAudio.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:channels=@('1A','11','1B','12','13','14','15','17','16','01','66')
$script:displayChannels=@($script:channels)
$script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})\s*:\s*(?<data>[0-9A-Za-z]+)\s*$',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:events=@()
$script:lines=@()
$script:sounds=@{}
$script:pendingBgmId=$null
function Log([string]$message) { Write-Host ('LOG '+$message) }
function Write-OperationHistory([string]$kind,[long]$operationId,[string]$reason,[string]$result,$details) { }
function Gcd([int]$a,[int]$b) { while($b -ne 0){$t=$a%$b;$a=$b;$b=$t}; if($a -lt 1){return 1};return $a }
function MakeNote([int]$bar,[string]$channel,[int]$numer,[int]$denom,[string]$id){return [pscustomobject]@{Bar=$bar;Channel=$channel;Numer=$numer;Denom=$denom;Id=$id}}
function Get-NoteHistorySignature($n){return ('{0:D3}|{1}|{2}/{3}|{4}' -f [int]$n.Bar,[string]$n.Channel,[int]$n.Numer,[int]$n.Denom,[string]$n.Id)}
. (Join-Path $root 'Modules/DtxResourceSafety.ps1')
# Import precisely the ref-deletion guard from the installed editor, without executing the WPF host.
$editor=[IO.File]::ReadAllText((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
$start=$editor.IndexOf('function Assert-WavRemovalSafe(')
$end=$editor.IndexOf('# Only remove the sound from the left library', $start)
if($start -lt 0 -or $end -le $start){throw 'Cannot locate reference removal guard'}
. ([scriptblock]::Create($editor.Substring($start,$end-$start)))
$passed=0
function Ok([bool]$value,[string]$message){if(-not $value){throw ('FAIL '+$message)};$script:passed++;Write-Host ('PASS '+$script:passed+' '+$message)}
function MustFail([scriptblock]$action,[string]$message){
    $blocked=$false
    try{& $action}catch{$blocked=$true}
    Ok $blocked $message
}
$temporary=Join-Path ([IO.Path]::GetTempPath()) ('dtx_guard_'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporary | Out-Null
try{
    $tokens=$null;$errors=$null
    foreach($filename in @($(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'}),'Modules/DtxResourceSafety.ps1','App/Start-Editor.ps1','Tests/Guardrails-SelfTest.ps1')){
        $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $filename),[ref]$tokens,[ref]$errors)
        Ok ($null -ne $ast -and $errors.Count -eq 0) ('PowerShell AST '+$filename)
    }
    $good=Join-Path $temporary 'good.dtx'
    [IO.File]::WriteAllText($good,"#WAVZZ: bgm.ogg`r`n#WAV01: snare.wav`r`n#00001: ZZ`r`n#00112: 01`r`n",[Text.Encoding]::UTF8)
    Assert-DtxLoadPreflight $good
    Ok $true 'Legacy WAVZZ as BGM / WAV01 as drum accepted'
    $duplicate=Join-Path $temporary 'duplicate.dtx'
    [IO.File]::WriteAllText($duplicate,"#WAV01: one.wav`r`n#WAV01: two.wav",[Text.Encoding]::UTF8)
    MustFail {Assert-DtxLoadPreflight $duplicate} 'Duplicate WAV declaration blocked'
    $malformed=Join-Path $temporary 'malformed.dtx'
    [IO.File]::WriteAllText($malformed,"#WAV01: snare.wav`r`n#00012: 0?1",[Text.Encoding]::UTF8)
    MustFail {Assert-DtxLoadPreflight $malformed} 'Malformed editable channel blocked'
    $script:events=@((MakeNote 0 '01' 0 1 'ZZ'),(MakeNote 1 '12' 0 1 '01'))
    Assert-DtxExportNotesEquivalent @('#00001: ZZ','#00112: 01')
    Ok $true 'Unmodified BGM and snare notes round-trip'
    MustFail {Assert-DtxExportNotesEquivalent @('#00001: ZZ')} 'Missing snare note blocked at save'
    MustFail {Assert-DtxExportNotesEquivalent @('#00001: ZZ','#00112: 02')} 'Wrong WAV ID blocked at save'
    MustFail {Assert-DtxExportNotesEquivalent @('#00101: ZZ','#00112: 01')} 'Moved BGM position blocked at save'
    MustFail {Assert-DtxExportNotesEquivalent @('#00001: ZZ','#00001: ZZ','#00112: 01')} 'Duplicated BGM note blocked at save'
    $script:events=@((MakeNote 0 '13' 0 1 '02'),(MakeNote 0 '24' 0 1 '02'))
    MustFail {Assert-WavRemovalSafe @('02') '測試未知通道'} 'Unknown channel sharing WAV ID blocks removal'
    $script:events=@((MakeNote 0 '13' 0 1 '02'),(MakeNote 0 '08' 0 1 '02'))
    Assert-WavRemovalSafe @('02') '測試 BPM 控制通道'
    Ok $true 'BPM control token does not become a WAV-note binding'
    Ok ($editor.Contains("Write-OperationHistory 'NO_CHANGE' 0 '刪除空白格'")) 'Empty-cell delete skips Undo'
    Ok ($editor.Contains("Write-OperationHistory 'NO_CHANGE' 0 '重複放置相同 Note'")) 'Same-note placement skips Undo'
    Ok ($editor.Contains('$script:undoLimit=10')) 'Undo remains limited to ten steps'
    Ok (($editor.IndexOf('$loadEvents=New-Object System.Collections.ArrayList') -lt $editor.IndexOf('    $script:events=$loadEvents'))) 'Parsed notes staged before replacing live project'
    Ok (($editor.IndexOf('    $script:events=$loadEvents') -gt $editor.IndexOf('    Stop-DtxPlayback $false',$editor.IndexOf('function Read-Dtx(')))) 'Playback only stopped after read validation'
    Write-Host ('PASS total '+$passed+' safety checks. WPF audio GUI still requires real Windows interaction.') -ForegroundColor Green
} catch {
    Write-Host ($_.Exception.ToString()) -ForegroundColor Red
    exit 1
} finally {
    try{Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue}catch{}
    if($Pause){Read-Host 'Press Enter to close'}
}
