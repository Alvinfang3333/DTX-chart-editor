# v0.6.5: colon-less legacy DTX syntax (#WAV01 file.ogg / #BPM 171). Runs the REAL regex lines from DTXChartEditor.ps1.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$src=[IO.File]::ReadAllLines((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})),[Text.Encoding]::UTF8)
foreach($name in 'regexEvent','regexWav'){
    $l=@($src | Where-Object {$_ -like ('$script:'+$name+'=*')})
    if($l.Count -ne 1){throw ('Expected one definition: '+$name)}
    Invoke-Expression $l[0]
}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$m=$script:regexWav.Match('#WAV01 0037.ogg')
Check ($m.Success -and $m.Groups['id'].Value -eq '01' -and $m.Groups['file'].Value -eq '0037.ogg') 'colon-less #WAV01 parsed'
$m=$script:regexWav.Match('#WAVZZ bgm.ogg')
Check ($m.Success -and $m.Groups['id'].Value -eq 'ZZ') 'colon-less #WAVZZ parsed'
$m=$script:regexWav.Match('#WAV1A: my sound.wav')
Check ($m.Success -and $m.Groups['file'].Value -eq 'my sound.wav') 'colon form with spaces still parsed'
$m=$script:regexWav.Match('#WAV02 snd\kick 1.wav')
Check ($m.Success -and $m.Groups['file'].Value -eq 'snd\kick 1.wav') 'colon-less path with space/backslash parsed'
Check (-not $script:regexWav.IsMatch('#WAVEFORM 1')) '#WAVEFORM-like line not misread as WAV'
Check (-not $script:regexWav.IsMatch('#TITLE WAV01 x')) 'TITLE line not misread'
$m=$script:regexEvent.Match('#00113: 0100010001000100')
Check ($m.Success -and $m.Groups['ch'].Value -eq '13') 'colon event line parsed'
$m=$script:regexEvent.Match('#00113 0100010001000100')
Check ($m.Success -and $m.Groups['data'].Value.Length -eq 16) 'colon-less event line parsed'
Check (-not $script:regexEvent.IsMatch('#BPM01 171')) '#BPM01 not an event'
Check (-not $script:regexEvent.IsMatch('#00302 0.75')) 'bar-length line not an event'
$bpm='^\s*#BPM(?:\s*:\s*|\s+)([\d.]+)'
Check ('#BPM 171' -match $bpm -and $matches[1] -eq '171') '#BPM 171 read'
Check ('#BPM: 170.5' -match $bpm -and $matches[1] -eq '170.5') '#BPM: 170.5 read'
Check (-not ('#BPM01 171' -match $bpm)) '#BPM01 not mistaken for base BPM'
$text=[IO.File]::ReadAllText((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
Check ($text.Contains('(?:\s*:\s*|\s+)([\d.]+)')) 'BPM reader source uses optional colon'
Write-Host ('PASS TOTAL: '+$script:total) -ForegroundColor Green
if($Pause){Read-Host '按 Enter 關閉'}
