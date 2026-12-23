# 2026-12-16: the tail line is where the fade-out STARTS (not where it ends). Same rule in the trim window, the preview,
# the exported file, the chart playback and the number of DTX bars. Runs the REAL functions; with ffmpeg it measures a real export.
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
function Near([double]$a,[double]$b,[double]$tol=1e-6){return ([math]::Abs($a-$b) -le $tol)}
function Log([string]$s){}
foreach($n in 'ConvertTo-FadeSec','ConvertFrom-BgmCutLines','Get-BgmCutState','Get-TrimOut','Get-TrimOutNow','Get-TrimEndBar','Get-TrimFfmpegArgs','Get-BgmCutFades','Get-BgmCutKeepBar','Get-TimelineSecondsAtBar','Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineBarAtSeconds','Get-BgmCutTailPlan','Select-BgmCutEvents','Get-PlaybackEndPlan','Get-TrimFinishPlan','Format-TrimFinishPlan','Format-BgmCutPos','ConvertTo-BarFraction','Set-ChartLastBar','Get-DtxTempoMap','Get-BarRatioText','Get-TrimPlacement'){Invoke-Expression (Fn $n)}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dtx_trimfade_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
try{
# ---- A. range
$o=Get-TrimOut 1 11 20 0.5 2
Check ((Near $o.OutEnd 13) -and (Near $o.FadeOut 2) -and (Near $o.FadeIn 0.5) -and -not $o.Short) 'audio ends at tail line + fade length; fade in unchanged'
$o=Get-TrimOut 1 19 20 0 5
Check ((Near $o.OutEnd 20) -and (Near $o.FadeOut 1) -and $o.Short) 'less audio left than the fade: fades to the end of the file, and says so'
$o=Get-TrimOut 1 20 20 0 5
Check ((Near $o.OutEnd 20) -and $o.FadeOut -eq 0 -and -not $o.Short) 'no tail line: nothing is faded or shortened'
$o=Get-TrimOut 0 1 20 5 5
Check ((Near $o.FadeIn 1) -and (Near $o.FadeOut 5)) 'a long fade out no longer squeezes the fade in (it lies after the line)'
# ---- B. WAV export maths (the C# used without ffmpeg)
$cs=[regex]::Match((Fn 'Export-TrimmedBgm'),"(?s)(public static class DtxTrimFade \{.*?)\r?\n'@").Groups[1].Value
Add-Type -TypeDefinition $cs
$sr=1000;$buf=New-Object 'single[]' 4000;for($i=0;$i -lt 4000;$i++){$buf[$i]=0.5}
$pcm=[DtxTrimFade]::ToPcm16($buf,4000,1,$sr,0.0,1.0)   # line at 3 s, fade 1 s
function S16([int]$i){[BitConverter]::ToInt16($pcm,$i*2)/32767.0}
Check ((Near (S16 2998) 0.5 0.002) -and (Near (S16 3500) 0.25 0.002) -and (Near (S16 3999) 0 0.001)) 'WAV export: full level at the line, half way down in the middle, 0 at the end'
# ---- C. chart playback envelope (the real C# method)
$eng=[IO.File]::ReadAllText((Join-Path $root 'Modules\DtxPlaybackEngine.cs'))
$gain=[regex]::Match($eng,'(?s)private (float EnvGain\(long f\) \{.*?return \(float\)g;\s*\})').Groups[1].Value
Add-Type -TypeDefinition ('public class DtxEnvProbe { public long envHead, envTail=long.MaxValue, envFi, envFo; public '+$gain+' }')
$e=New-Object DtxEnvProbe;$e.envHead=100;$e.envFi=100;$e.envTail=1000;$e.envFo=200
Check ($e.EnvGain(99) -eq 0 -and (Near $e.EnvGain(150) 0.5) -and $e.EnvGain(999) -eq 1 -and $e.EnvGain(1000) -eq 1 -and (Near $e.EnvGain(1100) 0.5) -and $e.EnvGain(1200) -eq 0) 'chart playback: full level up to the tail line, then fades to 0; head side unchanged'
$e.envFo=0;Check ($e.EnvGain(999) -eq 1 -and $e.EnvGain(1000) -eq 0) 'chart playback: fade 0 = stops at the line'
$e.envTail=[long]::MaxValue;$e.envFo=200;Check ($e.EnvGain(99999999) -eq 1) 'chart playback: no tail line = no fade'
# ---- D. playback end: 120 BPM 4/4 = 2 s per bar
$script:lines=[string[]]@('#BPM: 120','#00001: ZZ','#00911: 02');$script:edited=@{}
function MakeNote($b,$c,$n,$d,$i){[pscustomobject]@{Bar=$b;Channel=$c;Numer=$n;Denom=$d;Id=$i}}
function Reset-Events{$script:events=New-Object System.Collections.ArrayList;foreach($x in (MakeNote 0 '01' 0 1 'ZZ'),(MakeNote 2 '11' 0 1 '02'),(MakeNote 5 '11' 0 1 '02'),(MakeNote 9 '11' 0 1 '02')){[void]$script:events.Add($x)}}
Reset-Events
$script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})(?:\s*:\s*|\s+)(?<data>[0-9A-Za-z]+)\s*$')
$map=Get-DtxTempoMap
$tl=[pscustomobject]@{BarBeats=$map.BarBeats;Segments=$map.Segments;ChartLastBar=$map.ChartLastBar;Start=0.0;Events=$null}
function Get-TrimPending{$null}
$script:createdBlankProject=$false
$eg=[pscustomobject]@{EndSeconds=60.0;BgmEndSeconds=60.0}
$script:bgmCut=@{Head=$null;Tail=5.0;FadeIn=0.005;FadeOut=3.0}
$p=Get-PlaybackEndPlan $tl $eg
Check ((Near $p.EndSeconds 13) -and (Near $p.LastBar 6.5) -and $p.Mode.EndsWith('+BGM_CUT')) 'opened chart: playback goes on to line (10 s) + fade (3 s)'
$eg.BgmEndSeconds=11.0
Check (Near (Get-PlaybackEndPlan $tl $eg).EndSeconds 11) 'BGM file ends during the fade: playback stops there'
$eg.BgmEndSeconds=60.0;$script:bgmCut.Tail=10.0
Check (Near (Get-PlaybackEndPlan $tl $eg).EndSeconds 23) 'tail line at the end of the chart: the fade after the last bar is heard too'
$script:createdBlankProject=$true
Check ((Get-PlaybackEndPlan $tl $eg).Mode -eq 'NEW_BGM_END_PLUS_2_BARS+BGM_CUT' -and (Near (Get-PlaybackEndPlan $tl $eg).EndSeconds 23)) 'new chart: the +2 bars rule also gives way to line + fade'
$script:createdBlankProject=$false
Add-Type -TypeDefinition 'public class DtxPlaybackEvent { public double Seconds; public bool Bgm; }'
$script:bgmCut.Tail=5.0
$tl.Events=@(foreach($v in 0.0,4.0,9.9,10.0,12.0){$q=New-Object DtxPlaybackEvent;$q.Seconds=$v;$q.Bgm=($v -eq 0.0);$q})
Select-BgmCutEvents $tl
Check ($tl.Events.Count -eq 3) 'Notes in the bars that will be removed are not heard during the fade'
# ---- E. finish plan: bars
$script:trMap=$map;$script:trEff=0.0;$script:trDuration=60.0;$script:trSt=@{Start=0.0;End=10.0}
$script:bgmCut=@{Head=$null;Tail=5.0;FadeIn=0.005;FadeOut=3.0}
$pl=Get-TrimFinishPlan
Check ($pl.KeepBar -eq 4 -and $pl.Mode -eq 'Prune' -and $pl.EndBar -eq 6 -and $pl.CutNotes -eq 2) 'finish: Notes end at the line (bar 4), empty bars stay to 006 so the game plays the fade'
$txt=Format-TrimFinishPlan $pl
Check ($txt.Contains('從裁尾線開始淡出 3 秒') -and $txt.Contains('空小節留到 006')) 'finish summary names the fade and the last bar'
Set-ChartLastBar $pl.KeepBar;Set-ChartLastBar (Get-TrimEndBar (Get-DtxTempoMap) 13.0 4)
Check ((Get-DtxTempoMap).ChartLastBar -eq 6 -and @($script:events | Where-Object {$_.Bar -gt 4}).Count -eq 0) 'the chart really ends at 006 and has no Notes after the line'
Reset-Events;$script:bgmCut.FadeOut=0.005
Check ((Get-TrimFinishPlan).EndBar -eq 4) 'the 5 ms anti-click fade does not add a bar'
$script:trDuration=11.0;$script:bgmCut.FadeOut=5.0;$pl=Get-TrimFinishPlan
Check ($pl.FadeShort -and (Near $pl.FadeOut 1) -and (Format-TrimFinishPlan $pl).Contains('淡出到檔案結尾')) 'finish summary says when the fade is shortened'
$fin=Fn 'Invoke-TrimFinish'
Check ($fin.Contains('$t.End $ro.FadeIn $ro.FadeOut') -and $fin.Contains('if($pl.FadeShort)') -and $fin.Contains('Get-TrimEndBar (Get-DtxTempoMap)')) 'finish uses the same range and reports a shortened fade in the status bar'
# ---- F. preview window
$pv=Fn 'Play-TrimPreview'
Check ($pv.Contains('p>=endF') -and $pv.Contains('endF+foF') -and $pv.Contains('Get-TrimOutNow')) 'preview: fade starts at the line'
$dlg=Fn 'Show-BgmTrimDialog'
Check (([regex]::Matches($dlg,'\(Get-TrimOutNow\)\.OutEnd')).Count -eq 2 -and (Fn 'Switch-TrimPreviewAt').Contains('(Get-TrimOutNow).OutEnd') -and (Fn 'Render-TrimWave').Contains('$ro.OutEnd') -and (Fn 'Update-TrimView').Contains('Get-TrimX $ro.OutEnd')) 'preview buttons, right click, waveform and dark area all reach the end of the fade'
# ---- H. defaults and typed values (2026-12-16: no 2 s / 5 s buttons; fade in 1 s, fade out 3 s)
$src=[IO.File]::ReadAllText($source)
Invoke-Expression ([regex]::Match($src,'(?m)^\$script:fadeInDefault=[^\n#]*').Value)
$script:bgmCut=$null;$d=Get-BgmCutFades
Check ($d[0] -eq 1 -and $d[1] -eq 3) 'nothing stored: fade in 1 s, fade out 3 s'
$null=Get-BgmCutState;Check ($script:bgmCut.FadeIn -eq 1 -and $script:bgmCut.FadeOut -eq 3) 'first marker uses the same defaults'
$r=ConvertFrom-BgmCutLines @("Tail`t12","FadeIn`t0.005","FadeOut`t2")
Check ($r.FadeIn -eq 0.005 -and $r.FadeOut -eq 2) 'values stored with a chart are kept'
Check (@('','  ','abc','-1','NaN' | Where-Object {$null -ne (ConvertTo-FadeSec $_)}).Count -eq 0) 'blank, text, negative: not accepted (default is used)'
Check ((ConvertTo-FadeSec '0') -eq 0 -and (ConvertTo-FadeSec ' 1.5 ') -eq 1.5 -and (ConvertTo-FadeSec '99') -eq 5) '0 stays 0 (no fade), decimals work, more than 5 = 5'
$script:trDuration=60.0;$script:trSt=@{Start=0.0;End=10.0};$script:bgmCut=@{Head=$null;Tail=5.0;FadeIn=1.0;FadeOut=3.0}
Check ((Get-TrimOutNow).FadeIn -eq 0 -and (Get-TrimOutNow).FadeOut -eq 3) 'tail line only: the song start is not faded in'
$script:bgmCut.Head=1.0;$script:trSt.Start=2.0;Check ((Get-TrimOutNow).FadeIn -eq 1) 'head line: 1 s fade in from the line'
Check ($dlg.Contains('FadePreset1') -and -not $dlg.Contains('FadePreset2') -and -not $dlg.Contains('FadePreset3') -and $dlg.Contains('FadeInBox.Add_LostFocus') -and $dlg.Contains('FadeOutBox.Add_LostFocus')) 'trim window: 2 s / 5 s buttons are gone, boxes show the value really used'
# ---- G. a real ffmpeg export
$ff=Join-Path $root 'ffmpeg.exe'
if(-not [IO.File]::Exists($ff)){$g=Get-Command ffmpeg.exe -ErrorAction SilentlyContinue;$ff=$(if($g){$g.Source}else{$null})}
if($ff){
 $wav=Join-Path $tmp 'in.wav';$out=Join-Path $tmp 'out.wav';$rate=8000;$cnt=$rate*20
 $fs=[IO.File]::Create($wav);$bw=New-Object IO.BinaryWriter($fs)
 $bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF'));$bw.Write([int](36+$cnt*2));$bw.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '));$bw.Write([int]16);$bw.Write([int16]1);$bw.Write([int16]1);$bw.Write([int]$rate);$bw.Write([int]($rate*2));$bw.Write([int16]2);$bw.Write([int16]16);$bw.Write([Text.Encoding]::ASCII.GetBytes('data'));$bw.Write([int]($cnt*2))
 $data=New-Object 'byte[]' ($cnt*2);for($i=0;$i -lt $cnt;$i++){$data[$i*2+1]=0x40};$bw.Write($data);$bw.Dispose()   # constant 0.5
 $a=(Get-TrimFfmpegArgs $wav $out 5 15 1 2) -join ' '
 $pr=Start-Process -FilePath $ff -ArgumentList $a -WindowStyle Hidden -Wait -PassThru
 $r=[IO.File]::ReadAllBytes($out);$pos=12;while([Text.Encoding]::ASCII.GetString($r,$pos,4) -ne 'data'){$pos+=8+[BitConverter]::ToInt32($r,$pos+4)}
 $len=[BitConverter]::ToInt32($r,$pos+4)/2/$rate
 function V([double]$t){[BitConverter]::ToInt16($r,$pos+8+2*[int]($t*$rate))/32768.0}
 Check ($pr.ExitCode -eq 0 -and (Near $len 12 0.001)) ('real export: 5..15 s + 2 s fade = '+$len+' s')
 Check ((Near (V 0.5) 0.25 0.01) -and (Near (V 1.5) 0.5 0.002) -and (Near (V 7) 0.5 0.002) -and (Near (V 9.99) 0.5 0.002)) 'real export with a head cut: fade in at the new start, full level all the way to the tail line'
 Check ((Near (V 11) 0.25 0.01) -and (V 11.99) -lt 0.01) 'real export: fades to 0 after the line'
}else{Write-Host 'INFO: real export skipped (no ffmpeg)'}
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;Write-Host $_.ScriptStackTrace
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
if($Pause){Read-Host 'Press Enter to close'}