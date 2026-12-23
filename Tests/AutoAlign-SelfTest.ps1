# MusicXML import -> automatic BGM start. Runs the REAL C# solver on synthetic drum audio and the REAL
# PowerShell apply path (BGM Note / #BGMADJUST, one undo step) with only the confirm dialog stubbed.
param([switch]$Pause,[string]$RealDtx='',[string]$RealAudio='')
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$src=[IO.File]::ReadAllText($source)
$imp=Fn 'Invoke-MusicXmlImport'
Check ($imp.Contains('$script:xmlAlignRange=@([int]$startBar,[int]$endBar)') -and $imp.Contains('UiSafe {Start-XmlAutoAlign}') -and -not $imp.Contains('UiSafe {Invoke-XmlAlignOffer}')) 'import starts the automatic alignment for the imported bars'
$cx=Fn 'Complete-XmlAutoAlign';$ip=Fn 'Invoke-BgmPlacement'
Check (([regex]::Matches($ip,'Save-UndoState')).Count -eq 1 -and ([regex]::Matches($ip,'Complete-UndoState')).Count -eq 1 -and $cx.IndexOf('Confirm-XmlAutoAlign $msg') -ge 0 -and $cx.IndexOf('Confirm-XmlAutoAlign $msg') -lt $cx.IndexOf('Invoke-BgmPlacement')) 'shown first, then applied as ONE undo step'
Check ($cx.Contains('if(-not $plan.Ok){') -and $cx.Contains('Invoke-AutoAlignFallback') -and (Fn 'Invoke-AutoAlignFallback').Contains('Invoke-XmlAlignOffer')) 'not sure = nothing changed, old BPM-diagnosis offer instead'
$dg=Fn 'Show-BpmDiagWindow'
Check ($dg.Contains('Start-DiagBgmAlign') -and $dg.Contains('Invoke-BpmDiagApplyAdjust') -and -not $dg.Contains('BgmOffsetMs')) 'BPM diagnosis uses the auto-align analysis for the BGM start (not the old offset number)'
Check ($dg.Contains("[string]`$rr.Confidence -ne 'high'") -and $dg.Contains("`$script:bpmAlign=@{State='nobgm'}")) 'BPM is changed automatically only with high confidence; no BGM = no suggestion'
Check ((Fn 'Get-XmlAlignAudio').Contains('-le 0.02)') -and (Fn 'Get-XmlAlignAudio').Contains('Get-ActiveBgmId')) 'auto-align finds the BGM file without a BGM Note (add BGM button); stem only when the lengths match (20 ms)'

$dll=Join-Path $root 'Lib\NAudio.dll'
if(-not (Test-Path -LiteralPath $dll)){Write-Host 'INFO: Lib\NAudio.dll missing - solver checks skipped';Write-Host ('ALL PASSED: '+$script:total+' checks');exit 0}
Add-Type -Path $dll
Add-Type -Path (Join-Path $root 'Modules\DtxPlaybackEngine.cs') -ReferencedAssemblies @($dll,'System.dll','System.Core.dll')
Add-Type -TypeDefinition @'
public static class AlignSynth {
    // drum stem: kick on the given times, snare on others, hi-hat every 8th; returns mono 44.1 kHz
    public static float[] Render(double seconds, double[] kicks, double[] snares, double hatStep) {
        int rate = 44100, len = (int)(seconds * rate); float[] x = new float[len]; var rnd = new System.Random(3);
        foreach (double t in kicks) { int s = (int)(t * rate); for (int i = 0; i < (int)(0.15 * rate) && s + i < len; i++) { if (s + i < 0) continue; double tt = i / 44100.0; x[s + i] += (float)(0.8 * System.Math.Sin(2 * System.Math.PI * (55 + 60 * System.Math.Exp(-tt * 30)) * tt) * System.Math.Exp(-tt * 18)); } }
        foreach (double t in snares) { int s = (int)(t * rate); for (int i = 0; i < (int)(0.12 * rate) && s + i < len; i++) { if (s + i < 0) continue; double tt = i / 44100.0; x[s + i] += (float)((0.35 * (rnd.NextDouble() * 2 - 1) + 0.3 * System.Math.Sin(2 * System.Math.PI * 190 * tt)) * System.Math.Exp(-tt * 25)); } }
        for (double t = 0.25; t < seconds; t += hatStep) { int s = (int)(t * rate); for (int i = 0; i < (int)(0.03 * rate) && s + i < len; i++) x[s + i] += (float)(0.12 * (rnd.NextDouble() * 2 - 1) * System.Math.Exp(-i / 44100.0 * 120)); }
        return x;
    }
}
'@
# a 120 BPM groove with variations (kick 1, 3, "and of 3" every 2nd bar, snare 2 and 4, fills every 4th bar)
$kick=@();$snare=@();$audioStart=0.0
for($b=0;$b -lt 40;$b++){
 $t0=1.0+$b*2.0
 $kick+=$t0;$kick+=$t0+1.0
 if($b%2 -eq 1){$kick+=$t0+1.25}
 $snare+=$t0+0.5;$snare+=$t0+1.5
 if($b%4 -eq 3){$snare+=$t0+1.75;$snare+=$t0+1.875}
}
$x=[AlignSynth]::Render(84.0,[double[]]$kick,[double[]]$snare,0.25)
$res=[DtxBassAnalysis]::AnalyseSamples($x,44100,$null)
# chart: the true start of the audio is chart second 2.0 (bar 1 at 120 BPM)
$trueZero=2.0
$t=[double[]](@($kick|ForEach-Object{$_+$trueZero})+@($snare|ForEach-Object{$_+$trueZero}))
$k=[bool[]](@($kick|ForEach-Object{$true})+@($snare|ForEach-Object{$false}))
$w=[double[]](@($t|ForEach-Object{1.0}))
foreach($guess in 2.137,1.94,2.0,3.2){
 $r=[DtxImportAlign]::Solve($t,$k,$w,$res,$guess,8.0)
 Check ($r.Ok -and [math]::Abs($r.Zero-$trueZero) -le 0.003 -and [math]::Abs($r.MedianAfterMs) -lt 10) ("BGM start found from a guess of "+$guess+" s: "+[math]::Round($r.Zero,4)+" s, kick error "+[math]::Round($r.MedianBeforeMs,1)+" -> "+[math]::Round($r.MedianAfterMs,1)+" ms, confidence "+[math]::Round($r.Confidence,2))
}
$rnd=New-Object Random 11
$junk=[double[]](@(1..120)|ForEach-Object{2.0+$rnd.NextDouble()*80})
$jr=[DtxImportAlign]::Solve($junk,[bool[]](@($junk|ForEach-Object{$true})),[double[]](@($junk|ForEach-Object{1.0})),$res,2.0,8.0)
Check (-not $jr.Ok) ('notes that do not belong to this audio are not aligned (reason '+$jr.Reason+', confidence '+[math]::Round($jr.Confidence,2)+')')
$few=[DtxImportAlign]::Solve([double[]]@(3,4,5),[bool[]]@($true,$true,$true),[double[]]@(1,1,1),$res,2.0,8.0)
Check (-not $few.Ok -and $few.Reason -eq 'few-kicks') 'too few kick Notes = not aligned'

# ---- the real PowerShell apply path
foreach($n in 'Invoke-AutoAlignFallback','Get-DtxTempoMap','Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineSecondsAtBar','Get-TimelineBarAtSeconds','Get-BgmAdjustMs','Get-BgmNotesInTimeOrder','Get-XmlAlignNotes','Get-BgmPlacementForZero','Get-BgmAlignPlan','Invoke-BgmPlacement','Format-BgmPlacementPos','Complete-XmlAutoAlign','Get-BakedBgmLagSec','Get-AlignReasonText','Get-BpmDiagSummary','Complete-DiagBgmAlign','Invoke-BpmDiagApplyAdjust','Format-Inv','MakeNote','Set-HeaderLine','Mark-Edited'){Invoke-Expression (Fn $n)}
function Log([string]$s){}
function Get-ActiveBgmId{return 'ZZ'}
function Write-OperationHistory{}
function Draw-Chart{}
function Prompt([string]$s){$script:prompts+=@($s)}
function Test-PlaybackEditLocked{return $false}
function Invoke-XmlAlignOffer{$script:offers++}
function Save-UndoState([string]$r){$script:undo++}
function Complete-UndoState{$script:undoDone++}
function Cancel-PendingEdit{}
function Confirm-XmlAutoAlign([string]$m){$script:shown=$m;return $script:answer}
$status=[pscustomobject]@{Text=''}
$script:file='C:\test\chart.dtx';$script:bgmAdjustSign=1.0;$script:bgmRefLocked=$false;$script:waveEnabled=$false;$script:edited=@{}
$script:xmlAlignAudio=@{Name='drums.wav'}
$script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})(?:\s*:\s*|\s+)(?<data>[0-9A-Za-z]+)\s*$',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
function New-Chart([int]$bgmBar,[int]$bgmNum,[int]$bgmDen,[string]$adj){
 $script:lines=@('#TITLE: t','#BPM: 120');if($adj){$script:lines+=('#BGMADJUST: '+$adj)}
 $script:events=New-Object System.Collections.ArrayList
 [void]$script:events.Add((MakeNote $bgmBar '01' $bgmNum $bgmDen 'ZZ'))
 foreach($kt in $kick){$p=($kt+$trueZero)/2.0;$b=[int][math]::Floor($p+1e-9);$f=[int][math]::Round(($p-$b)*16);if($f -ge 16){$b++;$f=0};[void]$script:events.Add((MakeNote $b '13' $f 16 '08'))}
 foreach($st in $snare){$p=($st+$trueZero)/2.0;$b=[int][math]::Floor($p+1e-9);$f=[int][math]::Round(($p-$b)*16);if($f -ge 16){$b++;$f=0};[void]$script:events.Add((MakeNote $b '12' $f 16 '0A'))}
 $script:undo=0;$script:undoDone=0;$script:offers=0;$script:prompts=@();$script:shown=''
}
function Get-Zero{$m=Get-DtxTempoMap;$b=@(Get-BgmNotesInTimeOrder)[0];return (Get-TimelineSecondsAtBar $m ([double]$b.Bar+[double]$b.Numer/[double]$b.Denom))+(Get-BgmAdjustMs)/1000.0}
$script:xmlAlignRange=@(0,60)
# 1) BGM Note on bar 1 (= the true start) but #BGMADJUST 137 -> answer Yes: #BGMADJUST removed, Note stays
New-Chart 1 0 1 '137';$script:answer=$true
Complete-XmlAutoAlign $res
Check ([math]::Abs((Get-Zero)-$trueZero) -le 0.003 -and [int]@(Get-BgmNotesInTimeOrder)[0].Bar -eq 1 -and $script:undo -eq 1 -and $script:undoDone -eq 1 -and $script:shown.Contains('#BGMADJUST') -and $script:offers -eq 0) ('too-late BGM fixed by #BGMADJUST only, one undo step (start now '+[math]::Round((Get-Zero),4)+' s)')
# 2) BGM Note half a bar too late (bar 1 + 1/2) -> the Note moves to an earlier bar, #BGMADJUST positive
New-Chart 1 1 2 '';$script:answer=$true
Complete-XmlAutoAlign $res
$bn=@(Get-BgmNotesInTimeOrder)[0];$adj=Get-BgmAdjustMs
Check ([math]::Abs((Get-Zero)-$trueZero) -le 0.003 -and $adj -ge 0 -and [int]$bn.Bar -le 1 -and $script:shown.Contains('BGM Note')) ('BGM Note too late: moved to bar '+$bn.Bar+' with #BGMADJUST '+$adj+' (never negative)')
# 3) answer No -> nothing changes
New-Chart 1 0 1 '137';$script:answer=$false
Complete-XmlAutoAlign $res
Check ((Get-BgmAdjustMs) -eq 137 -and $script:undo -eq 0) 'answer No = chart untouched'
# 4) already aligned -> no question at all
New-Chart 1 0 1 '';$script:answer=$true
Complete-XmlAutoAlign $res
Check ($script:shown -eq '' -and $script:undo -eq 0 -and (Get-BgmAdjustMs) -eq 0) 'already aligned = no question, no change'
# 5) BGM locked and the Note would have to move -> refused with a message, nothing changed
New-Chart 1 1 2 '';$script:answer=$true;$script:bgmRefLocked=$true
Complete-XmlAutoAlign $res
Check ($script:prompts.Count -eq 1 -and $script:undo -eq 0) 'locked BGM: asks to unlock, changes nothing';$script:bgmRefLocked=$false
# ---- BGM added AFTER the drums (the order: import XML first, then add the BGM) = mode 'bgm'
function Get-ActiveBgmId{return 'ZZ'}
# 7) the BGM was dropped on bar 1, beat 4 (1.5 s too late): found with the wide search, Note moved
New-Chart 1 3 4 '';$script:answer=$true;$script:xmlAlignMode='bgm';$script:xmlAlignRange=@(0,999)
Complete-XmlAutoAlign $res
Check ([math]::Abs((Get-Zero)-$trueZero) -le 0.003 -and $script:undo -eq 1 -and $script:offers -eq 0 -and $script:shown.Contains('鼓 Note')) ('BGM added on a wrong bar after the import: aligned (start '+[math]::Round((Get-Zero),4)+' s), one undo step')
# 8) a BGM reference without any BGM Note yet: the Note is created at the right place
New-Chart 1 0 1 '';[void]$script:events.Remove(@($script:events | Where-Object {$_.Channel -eq '01'})[0]);$script:answer=$true
Complete-XmlAutoAlign $res
$bn=@(Get-BgmNotesInTimeOrder)
Check ($bn.Count -eq 1 -and [math]::Abs((Get-Zero)-$trueZero) -le 0.003 -and $script:undo -eq 1) ('no BGM Note yet: Note placed at bar '+$bn[0].Bar+' '+$bn[0].Numer+'/'+$bn[0].Denom+' + '+(Get-BgmAdjustMs)+' ms')
# 9) not sure in mode 'bgm': nothing changes, no BPM-diagnosis pop-up, a hint in the status bar
New-Chart 1 3 4 '';$script:answer=$true;$status.Text=''
$junkRes=[DtxBassAnalysis]::AnalyseSamples([AlignSynth]::Render(84.0,[double[]]@(),[double[]]@(),0.25),44100,$null)
Complete-XmlAutoAlign $junkRes
Check ($script:undo -eq 0 -and $script:offers -eq 0 -and $status.Text.Length -gt 0) 'mode bgm, no match: BGM stays, hint only (no pop-up)'
# 10) wiring: every manual BGM add / swap asks for the alignment; nothing happens without drum Notes
$addFn=Fn 'Add-BgmSound'
Check ($addFn.Contains('Request-BgmAutoAlign') -and ([regex]::Matches($src,'\)\{Request-BgmAutoAlign\}')).Count -ge 3) 'add BGM / swap BGM / set as BGM / BPM-diagnosis BGM all trigger the alignment'
Invoke-Expression (Fn 'Request-BgmAutoAlign')
$script:events=New-Object System.Collections.ArrayList;[void]$script:events.Add((MakeNote 1 '13' 0 1 '08'));$script:xmlAlignRange=@(5,6);$window=$null
Request-BgmAutoAlign
Check ($script:xmlAlignRange[0] -eq 5) 'a chart without drum Notes yet: adding a BGM does not start the alignment'
$script:xmlAlignMode='xml'
# 6) placement helper: start before the chart = impossible
$m=Get-DtxTempoMap
Check ($null -eq (Get-BgmPlacementForZero $m -0.5 1.0)) 'a start before the chart begins is refused'
$pl=Get-BgmPlacementForZero $m 7.3 1.0
Check ($pl.AdjMs -ge 0 -and $pl.AdjMs -le 5000 -and [math]::Abs((Get-TimelineSecondsAtBar $m $pl.Pos)+$pl.AdjMs/1000.0-7.3) -le 0.0006) ('far start: Note at bar '+$pl.Bar+' + '+$pl.AdjMs+' ms')
# ---- BPM diagnosis: same analysis + placement as auto-align, plain-language result, never a negative #BGMADJUST
function Confirm-BpmDiagApply([string]$m){$script:shown=$m;return $script:answer}
$script:bpmUi=@{AdjBox=[pscustomobject]@{Text=''}};$script:bpmRefreshAdj=$null;$script:bpmLast=$null;$script:bpmAutoBpm=$null
function Get-ChartBaseBpm{return 120.0}
# d1) BGM half a bar late -> "suggest": the box gets a NEGATIVE value (= BGM earlier), but applying it moves the Note
New-Chart 1 1 2 '';$script:answer=$true;$script:bpmAlign=@{State='running';Audio=@{Name='drums.wav';LagSec=0.0}}
Complete-DiagBgmAlign $res
$v=[int]$script:bpmAlign.V
Check ($script:bpmAlign.State -eq 'suggest' -and [math]::Abs($v-(-1000)) -le 3 -and $script:bpmUi.AdjBox.Text -eq [string]$v) ('diagnosis suggests BGM '+$v+' ms (half a bar early) and fills the box')
$sum=Get-BpmDiagSummary
Check ($sum.Contains('往前') -and $sum.Contains('套用位移') -and $sum.Contains('不能是負的')) 'summary says what was measured, what to do and which button to press'
Invoke-BpmDiagApplyAdjust ([string]$v)
Check ([math]::Abs((Get-Zero)-$trueZero) -le 0.003 -and (Get-BgmAdjustMs) -ge 0 -and $script:undo -eq 1 -and $script:bpmAlign.State -eq 'applied') ('applied: start '+[math]::Round((Get-Zero),4)+' s, #BGMADJUST '+(Get-BgmAdjustMs)+' ms (never negative), one undo step')
# d2) re-run after applying: aligned (< 5 ms) -> nothing to adjust
$script:bpmAlign=@{State='running';Audio=@{Name='drums.wav';LagSec=0.0}}
Complete-DiagBgmAlign $res
Check ($script:bpmAlign.State -eq 'aligned' -and (Get-BpmDiagSummary).Contains('不需要調整')) 'second run after applying: "aligned, nothing to adjust"'
# d3) a typed negative value never reaches #BGMADJUST
New-Chart 2 0 1 '';$script:bpmAlign=$null
Invoke-BpmDiagApplyAdjust '-250'
$m0=Get-DtxTempoMap
Check ((Get-BgmAdjustMs) -ge 0 -and [math]::Abs((Get-Zero)-4.0+0.25) -le 0.002 -and $script:undo -eq 1) ('typed -250 ms: BGM Note moved, #BGMADJUST '+(Get-BgmAdjustMs)+' ms, start 3.75 s')
# d4) typed 0..5000 keeps the Note
New-Chart 1 0 1 '';$script:bpmAlign=$null
Invoke-BpmDiagApplyAdjust '40'
Check ((Get-BgmAdjustMs) -eq 40 -and [int]@(Get-BgmNotesInTimeOrder)[0].Bar -eq 1) 'typed +40 ms: #BGMADJUST 40, Note stays'
# d5) no BGM in the chart: no offset, no BPM suggestion, says "add a BGM first"
$script:bpmAlign=@{State='nobgm'};$script:bpmLast=[pscustomobject]@{SameSongBad=$false;HasSuggest=$true;SuggestBpm=121.0;Confidence='high';AnalysisSource='鼓聲音軌'}
$sum=Get-BpmDiagSummary
Check ($sum.Contains('請先加入 BGM') -and -not $sum.Contains('121')) 'no BGM: summary asks to add a BGM first and gives no BPM suggestion'
$script:bpmLast=$null
# d6) BGM with an offset baked in (song_adj55.wav = 55 ms of silence in front) vs the drum stem: counted once
Check ([math]::Abs([double](Get-BakedBgmLagSec 'C:\x\song_adj55.wav' 84.0 84.055)-0.055) -lt 1e-9 -and $null -eq (Get-BakedBgmLagSec 'C:\x\song_adj55.wav' 84.0 84.3) -and $null -eq (Get-BakedBgmLagSec 'C:\x\song.wav' 84.0 84.055)) 'baked BGM recognised only when the length difference matches the baked amount'
# the baked BGM starts 55 ms before the stem: BGM Note bar 0 3/4 (1.5 s) + 445 ms = 1.945 s = correct
New-Chart 0 3 4 '445';$script:bpmAlign=@{State='running';Audio=@{Name='drums.wav';LagSec=0.055}}
Complete-DiagBgmAlign $res
Check ($script:bpmAlign.State -eq 'aligned') 'after baking: diagnosis with the stem says "aligned" (the 55 ms is not counted twice)'
$script:bpmAlign=@{State='running';Audio=@{Name='drums.wav';LagSec=0.0}}
Complete-DiagBgmAlign $res
Check ($script:bpmAlign.State -eq 'suggest' -and [math]::Abs([double]$script:bpmAlign.Plan.ShiftMs-55) -le 3) ('(without the bake correction it would wrongly suggest +'+[math]::Round([double]$script:bpmAlign.Plan.ShiftMs)+' ms - the old bug)')
$script:bpmAlign=$null;$script:bpmUi=$null
# optional: a real song (run by hand with -RealDtx / -RealAudio)
if($RealDtx -and $RealAudio){
 $script:lines=@();$script:events=New-Object System.Collections.ArrayList
 foreach($l in [IO.File]::ReadAllLines($RealDtx,[Text.Encoding]::GetEncoding(932))){
  $mm=$script:regexEvent.Match($l)
  if($mm.Success -and $mm.Groups['ch'].Value -ne '02'){$d=$mm.Groups['data'].Value;$n=$d.Length/2;for($i=0;$i -lt $n;$i++){$id=$d.Substring($i*2,2);if($id -ne '00'){[void]$script:events.Add((MakeNote ([int]$mm.Groups['bar'].Value) $mm.Groups['ch'].Value.ToUpper() $i $n $id))}}}
  elseif($l.StartsWith('#')){$script:lines+=$l}
 }
 $j=[DtxBassAnalysis]::Start($RealAudio);while(-not $j.Done){Start-Sleep -Milliseconds 100}
 $before=Get-Zero;$script:answer=$true;$script:undo=0;$script:undoDone=0;$script:offers=0;$script:shown=''
 Complete-XmlAutoAlign $j.Result
 Write-Host ('REAL: start '+[math]::Round($before,4)+' s -> '+[math]::Round((Get-Zero),4)+' s; BGM Note '+((@(Get-BgmNotesInTimeOrder)[0]|ForEach-Object{'bar '+$_.Bar+' '+$_.Numer+'/'+$_.Denom}))+'; #BGMADJUST '+(Get-BgmAdjustMs)+' ms')
 Write-Host ('REAL dialog:'+"`n"+$script:shown)
 Write-Host ('REAL status: '+$status.Text)
}
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
if($Pause){Read-Host 'Press Enter'}
