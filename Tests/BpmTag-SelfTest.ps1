# v0.7.9 patch 15: BPM tags for BGM files (editor list or beside the audio). Executes the REAL helpers on temp files.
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
foreach($name in 'Get-BpmTagMode','Set-BpmTagMode','Get-BpmTagHash','Get-BpmTagSidecarPath','Read-BpmTagList','Write-BpmTagList','Get-BgmBpmTag','Set-BgmBpmTag','Copy-BgmBpmTag',
    'Sync-BpmFromBgm','Set-HeaderLine','Get-ChartBaseBpm'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Log([string]$s){}
function Get-PreviewFFmpeg{$script:ffAsked++;return $null}
$status=[pscustomobject]@{Text=''}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('bpmtag_'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
$song=Join-Path $tmp 'song'; [void][IO.Directory]::CreateDirectory($song)
try{
 $script:appDir=$tmp
 $script:bpmTagListPath=Join-Path $tmp 'BGM_BPM_Tags.txt';$script:bpmTagModePath=Join-Path $tmp 'BGM_BPM_TagMode.txt'
 $a=Join-Path $song 'bgm.ogg';[IO.File]::WriteAllBytes($a,[byte[]](1,2,3,4,5))
 $b=Join-Path $song 'other.ogg';[IO.File]::WriteAllBytes($b,[byte[]](9,9,9))
 Check ((Get-BpmTagMode) -eq 'Central' -and $null -eq (Get-BgmBpmTag $a)) 'default: editor-folder list, nothing tagged'
 Set-BgmBpmTag $a 128.5
 $tg=Get-BgmBpmTag $a
 Check ($tg.Bpm -eq 128.5 -and $tg.Where -eq 'Central' -and [IO.File]::Exists($script:bpmTagListPath) -and -not [IO.File]::Exists($a+'.bpm.txt')) 'central: tag stored in the editor list'
 $moved=Join-Path $tmp 'renamed.ogg';[IO.File]::Copy($a,$moved)
 Check ((Get-BgmBpmTag $moved).Bpm -eq 128.5 -and $null -eq (Get-BgmBpmTag $b)) 'recognised by content: a renamed copy keeps the tag, another file has none'
 Set-BpmTagMode 'Sidecar'
 Check ((Get-BpmTagMode) -eq 'Sidecar') 'mode choice is remembered'
 Set-BgmBpmTag $a 64
 $tg=Get-BgmBpmTag $a
 Check ($tg.Bpm -eq 64 -and $tg.Where -eq 'Sidecar' -and [IO.File]::Exists($a+'.bpm.txt') -and -not (Read-BpmTagList).ContainsKey($tg.Hash)) 'sidecar: tag beside the audio, the old list entry removed (no conflict)'
 Set-BgmBpmTag $a 140 'Central'
 Check ((Get-BgmBpmTag $a).Bpm -eq 140 -and -not [IO.File]::Exists($a+'.bpm.txt')) 'switching back: old sidecar removed'
 Set-BgmBpmTag $a 150 'Sidecar'
 [IO.File]::WriteAllBytes($a,[byte[]](7,7,7,7))
 Check ($null -eq (Get-BgmBpmTag $a)) 'sidecar of a replaced audio file is ignored'
 [IO.File]::WriteAllBytes($a,[byte[]](1,2,3,4,5))
 $c=Join-Path $song 'bgm_trim.ogg';[IO.File]::WriteAllBytes($c,[byte[]](5,4,3))
 Copy-BgmBpmTag $a $c
 Check ((Get-BgmBpmTag $c).Bpm -eq 150 -and (Get-BgmBpmTag $c).Where -eq 'Sidecar') 'trimmed file inherits the tag in the same place'
 $bad=$false;try{Set-BgmBpmTag $a 5}catch{$bad=$true}
 Check $bad 'unreasonable BPM refused'
 # import: a new chart uses the tag; a chart with notes is left alone
 $script:lines=[string[]]@('#TITLE: t','#BPM: 120');$script:events=@([pscustomobject]@{Bar=1;Channel='01';Numer=0;Denom=1;Id='ZZ'});$script:dirty=$false;$script:ffAsked=0
 $r=Sync-BpmFromBgm $a
 Check ($r.Applied -and $r.Tagged -and $r.Bpm -eq 150 -and ($script:lines -contains '#BPM: 150') -and $script:ffAsked -eq 0) 'new import: tagged BPM used, no audio analysis (works without ffmpeg)'
 $script:lines=[string[]]@('#BPM: 120');$script:events=@([pscustomobject]@{Bar=1;Channel='13';Numer=0;Denom=1;Id='01'})
 $r=Sync-BpmFromBgm $a
 Check ($null -eq $r -and ($script:lines -contains '#BPM: 120')) 'chart already has notes: BPM untouched (new imports only)'
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
$txt=[IO.File]::ReadAllText($source)
Check ($txt.Contains('x:Name="TagModeCentral"') -and $txt.Contains('x:Name="TagModeSidecar"') -and $txt.Contains('Invoke-BpmTagFromDiag') -and $txt.Contains('換電腦或把歌曲給別人時不會跟著走')) 'diagnosis window: tag button, storage choice and explanation'
Check ((Fn 'Invoke-TrimFinish').Contains('Copy-BgmBpmTag ([string]$src.Original) $out') -and (Fn 'Invoke-BgmAdjustBake').Contains('Copy-BgmBpmTag $orig $cand')) 'trim / offset bake outputs inherit the tag'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}
