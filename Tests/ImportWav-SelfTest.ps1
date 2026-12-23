# MusicXML import: default sound for each drum kind. Executes the REAL helpers.
# Regression: crash_left.wav was picked for the floor tom ("ft" inside "left") and crash_right.wav for the
# high tom ("ht" inside "right"), so imported toms played crash cymbals.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
foreach($name in 'Get-SoundNameTokens','Test-ImportWavName','Test-ImportWavConflict','Get-ImportDefaultWav'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Get-ActiveBgmId{return 'ZZ'}
$script:events=New-Object System.Collections.ArrayList
# a real-world song folder: one-shot drum samples + separated stems of the song
$script:sounds=@{ZZ='mysong-A major-120bpm-440hz.wav';'01'='crash_left.wav';'02'='crash_right.wav';'03'='mysong.wav';'04'='mysong-Drums-A major-120bpm-440hz.wav';'05'='hh_closed.wav';'06'='hh_open.wav';'07'='hh_pedal.wav';'08'='kick.wav';'09'='ride.wav';'0A'='snare.wav';'0B'='tom_floor.wav';'0C'='tom_high.wav';'0D'='tom_mid.wav'}
$ch=@{BD='13';SD='12';HH='11';HHO='18';LP='1B';CY='16';RD='19';RDB='19';HT='14';MT='15';FT='17'}
$want=@{BD='08';SD='0A';HH='05';HHO='06';LP='07';CY='01';RD='09';RDB='09';HT='0C';MT='0D';FT='0B'}
foreach($k in 'BD','SD','HH','HHO','LP','CY','RD','RDB','HT','MT','FT'){
 $got=Get-ImportDefaultWav $ch[$k] $k
 Check ($got -eq $want[$k]) ("real file set: "+$k+" -> "+$got+" ("+$script:sounds[$got]+")")
}
Check (-not (Test-ImportWavName 'crash_left.wav' 'FT') -and -not (Test-ImportWavName 'crash_right.wav' 'HT')) 'crash_left is not a floor tom, crash_right is not a high tom'
Check ((@(Get-SoundNameTokens 'HiHatOpen_02.wav') -join ',') -eq 'hi,hat,open,02') 'camelCase and separators split into words'
Check (-not (Test-ImportWavName 'mysong-Drums-A major-120bpm-440hz.wav' 'BD') -and -not (Test-ImportWavName 'song-Bass-C minor-98bpm.wav' 'BD')) 'separated stems / whole songs are never offered as a drum hit'
Check ((Test-ImportWavName 'Bass Drum.wav' 'BD') -and (Test-ImportWavName 'BD_01.wav' 'BD') -and (Test-ImportWavName 'kick2.wav' 'BD') -and -not (Test-ImportWavName 'kickflip_fx.wav' 'BD')) 'bass drum names (kick2 = kick + number)'
Check ((Test-ImportWavName 'Hi-Hat Closed.wav' 'HH') -and -not (Test-ImportWavName 'Hi-Hat Open.wav' 'HH') -and (Test-ImportWavName 'Hi-Hat Open.wav' 'HHO') -and (Test-ImportWavName 'hh_pedal.wav' 'LP')) 'hi-hat closed / open / pedal kept apart'
Check ((Test-ImportWavName 'High Tom.wav' 'HT') -and (Test-ImportWavName 'tom1.wav' 'HT') -and (Test-ImportWavName 'Mid Tom.wav' 'MT') -and (Test-ImportWavName 'FloorTom.wav' 'FT') -and (Test-ImportWavName 'low tom.wav' 'FT')) 'tom names'
Check (-not (Test-ImportWavName 'high crash.wav' 'HT') -and -not (Test-ImportWavName 'ride_low.wav' 'FT') -and -not (Test-ImportWavName 'tom_crash.wav' 'CY')) 'cymbal words never make a tom, tom words never make a cymbal'
Check ((Test-ImportWavName 'China 18.wav' 'CY') -and (Test-ImportWavName 'ride bell.wav' 'RDB')) 'china / ride bell'
# a chart that an earlier import already filled wrongly: the wrong sound is not suggested again
[void]$script:events.Add([pscustomobject]@{Bar=1;Channel='17';Numer=0;Denom=1;Id='01'})
[void]$script:events.Add([pscustomobject]@{Bar=2;Channel='14';Numer=0;Denom=1;Id='02'})
Check ((Get-ImportDefaultWav '17' 'FT') -eq '0B' -and (Get-ImportDefaultWav '14' 'HT') -eq '0C') 'crash already sitting on the tom lanes is not suggested again'
[void]$script:events.Add([pscustomobject]@{Bar=3;Channel='17';Numer=0;Denom=1;Id='0D'})
Check ((Get-ImportDefaultWav '17' 'FT') -eq '0D') 'a sensible sound the user already put on that lane is still reused'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
if($Pause){Read-Host 'Press Enter'}
