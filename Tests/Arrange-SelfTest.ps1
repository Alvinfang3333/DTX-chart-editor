# 2026-12-17: 段落剪接 (cut out / repeat bars, volume curve) and the snapping choice. Runs the REAL functions on a small chart
# with BPM and bar-length changes, and the REAL renderer when NAudio is there.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
$fns=@{};foreach($f in $ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true)){$fns[$f.Name]=$f.Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Near([double]$a,[double]$b,[double]$tol=1e-6){return ([math]::Abs($a-$b) -le $tol)}
function Log([string]$s){}
foreach($n in 'New-ArrSeg','Get-ArrSlice','Join-ArrSegs','Remove-ArrBars','Repeat-ArrBars','Get-ArrLayout','Test-ArrSelection','Get-ArrTotal','Get-ArrSecAtBar','Get-ArrBarAtSec','Get-ArrGain','New-ArrPoint','Edit-ArrEnvelope','Get-ArrBarMap','ConvertTo-ArrEventLines','Set-ArrChart','Move-ArrExtras','New-ArrSource','Export-ArrBgm',
 'Get-DtxTempoMap','Get-TimelineSecondsAtBar','Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineBarAtSeconds','Get-BarRatioText','ConvertTo-Base36Id','MakeNote','Gcd','Lcm','Get-BgmCutKeepBar','Sort-Anchors','Get-TrimSnapPoint','Get-TrimSnapListFor','Get-TrimGridLevels','Get-TrimSnapList','Get-TrimLinePoint'){Invoke-Expression $fns[$n]}
function Save-Anchors{};function Save-Marks{};function Save-BgmCut{}
$script:arrEnd=1001
$script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})(?:\s*:\s*|\s+)(?<data>[0-9A-Za-z]+)\s*$')
function Import-Chart([string[]]$lines){
 $script:lines=$lines;$script:events=New-Object System.Collections.ArrayList;$script:edited=@{}
 foreach($l in $lines){$m=$script:regexEvent.Match($l);if(-not $m.Success){continue};$d=$m.Groups['data'].Value;if($d.Length % 2){continue};$n=$d.Length/2
  for($i=0;$i -lt $n;$i++){$id=$d.Substring($i*2,2);if($id -ne '00'){$g=Gcd $i $n;[void]$script:events.Add((MakeNote ([int]$m.Groups['bar'].Value) ($m.Groups['ch'].Value) ($i/$g) ($n/$g) $id))}}}
}
function Sig {return ((@($script:events | ForEach-Object {'{0:D3}{1}:{2}/{3}={4}' -f $_.Bar,$_.Channel,$_.Numer,$_.Denom,$_.Id} | Sort-Object)) -join ' ')}
# bars 0-9; 120 BPM; bar 3 changes to 60 BPM in its middle, bar 5 back to 120; bar 4 is 3/4 (and stays so until bar 6 = 4/4)
$chart=@('#TITLE: t','#BPM: 120','#BPM01: 60','#BPM02: 120','#WAV01: a.ogg','#WAVZZ: b.ogg','#00001: ZZ','#00111: 01','#00211: 0101','#00308: 0001','#00311: 01','#00402: 0.75','#00411: 010101','#00508: 02','#00511: 01','#00602: 1','#00612: 01','#00712: 01','#00811: 01','#00811: 000100','#00912: 01','; end')
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dtx_arr_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
try{
# ---- A. sections
Import-Chart $chart;$map=Get-DtxTempoMap;$full=New-Object System.Collections.ArrayList;[void]$full.Add((New-ArrSeg 0 1001))
$len=@(0..9 | ForEach-Object {(Get-TimelineSecondsAtBar $map ($_+1))-(Get-TimelineSecondsAtBar $map $_)})
Check (($len -join ',') -eq '2,2,2,3,3,1.5,2,2,2,2') 'test chart: bar lengths in seconds follow BPM and bar-length changes'
$cut=Remove-ArrBars $full 2 4
Check ($cut.Count -eq 2 -and $cut[0].B1 -eq 2 -and $cut[1].B0 -eq 4) 'cut bars 2-3: two sections'
$rep=Repeat-ArrBars $full 4 6
Check ($rep.Count -eq 2 -and $rep[0].B1 -eq 6 -and $rep[1].B0 -eq 4) 'repeat bars 4-5: plays to 6, then again from 4'
$back=Remove-ArrBars $rep 6 8
Check ($back.Count -eq 1 -and $back[0].B0 -eq 0 -and $back[0].B1 -eq 1001) 'cutting the copy again gives the original (no join left)'
$lc=Get-ArrLayout $cut $map 0.0 25.0;$lr=Get-ArrLayout $rep $map 0.0 25.0
Check ((Near (Get-ArrTotal $lc) 20) -and (Near $lc[1].D0 4) -and (Near $lc[1].F0 9)) 'cut: audio gets exactly as much shorter as the removed bars (5 s)'
Check ((Near (Get-ArrTotal $lr) 29.5) -and (Near $lr[1].D0 13.5)) 'repeat: audio gets exactly as much longer (4.5 s)'
Check ((Near (Get-ArrSecAtBar $lr $map 0 25 7) 16.5) -and (Near (Get-ArrBarAtSec $lr $map 0 16.5) 7)) 'result bar <-> seconds both ways'
Check ((Test-ArrSelection (Get-ArrLayout $full $map 0.5 25) $map 0.5 25 0.25 0 2 $true) -ne '' -and (Test-ArrSelection (Get-ArrLayout $full $map 0.5 25) $map 0.5 25 0.25 1 2 $true) -eq '') 'bars before the BGM starts cannot be edited'
Check ((Test-ArrSelection (Get-ArrLayout $full $map 0 21.5) $map 0 21.5 0 9 10 $true) -ne '' -and (Test-ArrSelection (Get-ArrLayout $full $map 0 20) $map 0 20 0 9 11 $false) -ne '') 'the end is the job of the tail line; no repeat past the end'
# ---- B. chart after a cut
$script:mapBefore=$map
[void](Set-ArrChart $cut);$m2=Get-DtxTempoMap
Check ($m2.ChartLastBar -eq 7) 'cut: 10 bars become 8'
$want='00001:0/1=ZZ 00111:0/1=01';Check ((Sig).StartsWith($want)) 'cut: BGM Note and the bars before stay'
$ok=$true;for($r=0;$r -le 8;$r++){if(-not (Near (Get-TimelineSecondsAtBar $m2 $r) (Get-ArrSecAtBar $lc $map 0 25 $r) 1e-5)){$ok=$false}}
Check $ok 'cut: every bar line of the chart is where the audio has it (BPM 60 and 3/4 carried over the join)'
Check (@($script:lines | Where-Object {$_ -match '^#00202: 0.75'}).Count -eq 1 -and @($script:events | Where-Object {$_.Bar -eq 2 -and $_.Channel -eq '08' -and $_.Numer -eq 0 -and $_.Id -eq '01'}).Count -eq 1) 'cut: BPM at the join uses the existing #BPM01'
Check (@($script:events | Where-Object {$_.Bar -eq 3 -and $_.Channel -eq '08'}).Count -eq 1 -and $script:lines[$script:lines.Count-1] -eq '; end') 'later BPM change moved along; other lines kept'
$a=Sig;Import-Chart $script:lines;Check ((Sig) -eq $a) 'cut: the written lines read back as the same Notes'
# ---- C. repeat
Import-Chart $chart;[void](Set-ArrChart $rep);$m3=Get-DtxTempoMap
$ok=$true;for($r=0;$r -le 12;$r++){if(-not (Near (Get-TimelineSecondsAtBar $m3 $r) (Get-ArrSecAtBar $lr $map 0 25 $r) 1e-5)){$ok=$false}}
Check ($m3.ChartLastBar -eq 11 -and $ok) 'repeat: 12 bars, every bar line matches the audio (tempo set back to 60 at the join)'
Check (@($script:events | Where-Object {$_.Channel -eq '11' -and $_.Bar -eq 6}).Count -eq 3 -and @($script:events | Where-Object {$_.Channel -eq '01'}).Count -eq 1) 'repeat: Notes copied, the BGM Note is not'
Check (@($script:events | Where-Object {$_.Bar -eq 10 -and $_.Channel -eq '11'}).Count -eq 2) 'two lines for one lane (0/1 and 1/3) both survive'
$a=Sig;Import-Chart $script:lines;Check ((Sig) -eq $a) 'repeat: the written lines read back as the same Notes'
# a tempo without a #BPMxx id yet
Import-Chart @('#BPM: 150','#BPM01: 90','#00001: ZZ','#00108: 01','#00111: 01','#00211: 01','#00311: 01')
[void](Set-ArrChart (Repeat-ArrBars $full 0 1))
Check ((Get-DtxTempoMap).ChartLastBar -eq 4 -and @($script:lines | Where-Object {$_ -match '^#BPM0'}).Count -eq 1) 'same tempo on both sides of a join: nothing is written'
Import-Chart @('#BPM: 150','#BPM01: 90','#00001: ZZ','#00208: 01','#00211: 01','#00311: 01')
[void](Set-ArrChart (Repeat-ArrBars $full 1 3))
Check (@($script:lines | Where-Object {$_ -eq '#BPM02: 150'}).Count -eq 1 -and @($script:events | Where-Object {$_.Bar -eq 3 -and $_.Channel -eq '08' -and $_.Id -eq '02'}).Count -eq 1) 'start tempo needed again later: a new #BPMxx is added'
Import-Chart @('#BPM: 120','#00001: ZZ','#00611: 01');[void](Set-ArrChart (Remove-ArrBars $full 5 7))
Check ((Get-DtxTempoMap).ChartLastBar -eq 4) 'last bars cut: the empty bars before them stay in the chart'
$msg='';try{[void](Set-ArrChart (New-Object System.Collections.ArrayList))}catch{$msg=[string]$_};Check ($msg -ne '') 'nothing left: refused'
# ---- Notes on the finest grid (1/192): cut, repeat and trim must not move or round any of them
function Data192([int[]]$at){$d='00'*192;foreach($i in $at){$d=$d.Remove($i*2,2).Insert($i*2,'01')};$d}
$fine=@('#BPM: 137.5','#BPM01: 91.3','#00001: ZZ');foreach($b in 0..9){$fine+=('#{0:D3}11: {1}' -f $b,(Data192 @(1,(17+$b),95,97,191)));$fine+=('#{0:D3}12: {1}' -f $b,(Data192 @(0,(64+$b),191)));$fine+=('#{0:D3}13: 010101' -f $b)}
$fine+='#00302: 0.75';$fine+='#00402: 1';$fine+=('#00508: '+(Data192 @(77)));$fine+='#00608: 01'
function Pos192([int]$bar){return ((@($script:events | Where-Object {$_.Bar -eq $bar -and $_.Channel -ne '01' -and $_.Channel -ne '08'} | ForEach-Object {'{0}:{1}/{2}' -f $_.Channel,$_.Numer,$_.Denom} | Sort-Object)) -join ' ')}
Import-Chart $fine;$mf=Get-DtxTempoMap;$src=@{};foreach($b in 0..9){$src[$b]=Pos192 $b}
$secs=@{};foreach($b in 0..9){$secs[$b]=@($script:events | Where-Object {$_.Bar -eq $b -and $_.Channel -ne '01'} | ForEach-Object {Get-TimelineSecondsAtBar $mf ($b+[double]$_.Numer/$_.Denom)} | Sort-Object)}
foreach($case in @('cut',(Remove-ArrBars $full 3 6)),@('repeat',(Repeat-ArrBars $full 3 6)),@('cut + repeat',(Repeat-ArrBars (Remove-ArrBars $full 2 4) 3 5))){
 Import-Chart $fine;$sg=$case[1];$bm=Get-ArrBarMap $sg 9;$ly=Get-ArrLayout $sg $mf 0.0 60.0;[void](Set-ArrChart $sg);$same=$true;$worst=0.0
 foreach($pass in 1,2){   # 2 = written to the file and read again
  $mn=Get-DtxTempoMap
  for($r=0;$r -lt $bm.Length;$r++){
   if((Pos192 $r) -ne $src[[int]$bm[$r]]){$same=$false}
   $bar0=Get-ArrSecAtBar $ly $mf 0.0 60.0 $r;$old0=Get-TimelineSecondsAtBar $mf ([int]$bm[$r]);$now=@($script:events | Where-Object {$_.Bar -eq $r -and $_.Channel -notin '01','08'} | ForEach-Object {Get-TimelineSecondsAtBar $mn ($r+[double]$_.Numer/$_.Denom)} | Sort-Object)
   foreach($q in $now){$w=1e9;foreach($o in $secs[[int]$bm[$r]]){$w=[math]::Min($w,[math]::Abs(($o-$old0)-($q-$bar0)))};$worst=[math]::Max($worst,$w)}
  }
  Import-Chart $script:lines
 }
 Check ($same -and $worst -lt 1e-5) ('1/192 Notes after '+$case[0]+': same place in the bar, same place in the music, also after saving')
}
Invoke-Expression $fns['Set-ChartLastBar'];Import-Chart $fine;Set-ChartLastBar 6
Check ((Get-DtxTempoMap).ChartLastBar -eq 6 -and @(0..6 | Where-Object {(Pos192 $_) -ne $src[$_]}).Count -eq 0) 'end line: whole bars go, 1/192 Notes of the last kept bar (191/192 too) stay exactly'
Invoke-Expression $fns['ConvertTo-BarFraction'];$bad=0;foreach($i in 1..191){$g=Gcd $i 192;$fr=ConvertTo-BarFraction ($i/192.0);if(-not $fr -or $fr[0] -ne $i/$g -or $fr[1] -ne 192/$g){$bad++}}
Check ($bad -eq 0) 'start line: the BGM Note can stand on each of the 192 places exactly'
Check ($fns['Start-ArrDrag'].Contains('$b=Get-ArrBarUnder $x;$a.From=$b;$a.SelA=$b;$a.SelB=$b+1')) 'with a chart only whole bars can be selected, whatever the snapping says'
# ---- D. anchors, bookmarks, cut lines
$script:anchors=New-Object System.Collections.ArrayList;foreach($b in 1,3,5){[void]$script:anchors.Add([pscustomobject]@{Bar=$b;Beat=0.0;Sec=[double](Get-TimelineSecondsAtBar $map $b)})}
$script:marks=New-Object System.Collections.ArrayList;foreach($b in 2,6){[void]$script:marks.Add([pscustomobject]@{Bar=$b;Slot=4;Label="m$b"})}
$script:bgmCut=@{Head=1.0;Tail=9.0;FadeIn=1.0;FadeOut=3.0}
Move-ArrExtras $cut $lc 0.0 $map 'C:\x\b_edit.ogg'
Check ((@($script:anchors | ForEach-Object {'{0}@{1}' -f $_.Bar,$_.Sec}) -join ' ') -eq '1@2 3@7' -and $script:anchorBgm -eq 'b_edit.ogg') 'anchors: removed bar gone, later one moved in bars and seconds'
Check ($script:marks.Count -eq 1 -and $script:marks[0].Bar -eq 4 -and $script:bgmCut.Head -eq 1 -and $script:bgmCut.Tail -eq 7) 'bookmarks and trim lines move along'
# ---- E. volume curve
$env1=@((New-ArrPoint 2 1.0),(New-ArrPoint 6 0.5),(New-ArrPoint 20 9))
Check ((Get-ArrGain @() 5) -eq 1 -and (Near (Get-ArrGain $env1 4) 0.75) -and (Get-ArrGain $env1 0) -eq 1 -and $env1[2].G -eq 1.5) 'curve: none = 100%, straight between points, flat before the first, at most 150%'
$e2=Edit-ArrEnvelope $env1 4 8 $true
Check ((Near (Get-ArrGain $e2 3) 0.875) -and (Near (Get-ArrGain $e2 4) (Get-ArrGain $env1 8) 1e-3) -and (Near (Get-ArrGain $e2 10) (Get-ArrGain $env1 14) 1e-3)) 'curve after a cut: each side keeps its own level'
$e3=Edit-ArrEnvelope $env1 4 8 $false
Check ((Near (Get-ArrGain $e3 6) 0.5) -and (Near (Get-ArrGain $e3 10) 0.5) -and (Near (Get-ArrGain $e3 9) (Get-ArrGain $env1 5) 1e-3) -and (Near (Get-ArrGain $e3 18) (Get-ArrGain $env1 14) 1e-3)) 'curve after a repeat: the copy has the same curve, later points move along'
# ---- F. snapping choice (bar 4 is at 60 BPM, 3/4: beats 1 s apart)
$script:trMap=$map;$script:trEff=0.0;$script:trDuration=25.0;$script:trLevels=Get-TrimGridLevels $map 0.0 25.0
function Snap([int]$mode,[double]$t){$script:trSnapMode=$mode;$script:trView=@{S=0.0;L=25.0;Level='Bar';Snap=$null};return (Get-TrimLinePoint $t)}
Check ((Snap 1 10.2).T -eq 9 -and (Near (Snap 2 10.2).T 10) -and (Near (Snap 2 10.2).Pos (4+1/3)) -and (Near (Snap 2 7.3).T 7) -and (Near (Snap 2 4.6).T 4.5)) 'snap to bars / beats follows the BPM changes'
Check ((Near (Snap 3 10.23).T 10.23) -and (Near (Get-TimelineSecondsAtBar $map (Snap 3 10.23).Pos) 10.23) -and $null -eq (Snap 3 0.004).Pos) 'snap off: the line stays exactly there'
# ---- G. the real renderer
$dll=Join-Path $root 'Lib\NAudio.dll'
if([IO.File]::Exists($dll)){
 Add-Type -Path $dll;Add-Type -Path (Join-Path $root 'Modules\DtxArrange.cs') -ReferencedAssemblies @($dll,'System.dll','System.Core.dll')
 $au=New-Object DtxArrangeAudio;$au.Rate=8000;$au.Channels=1;$au.Frames=8000*25
 $d=New-Object 'single[]' (8000*25);for($i=0;$i -lt $d.Length;$i++){$d[$i]=[single](0.4*[math]::Sin(2*[math]::PI*201.3*$i/8000))};$au.Data=$d
 function Render($x){$b=New-Object 'single[]' ([int]$x.TotalFrames);$x.Position=0;$g=0;while($g -lt $b.Length){$n=$x.Read($b,$g,[math]::Min(777,$b.Length-$g));if($n -le 0){break};$g+=$n};return ,$b}
 function Jump($b,[int]$from,[int]$to){$m=0.0;for($i=$from;$i -lt $to;$i++){$v=[math]::Abs($b[$i]-$b[$i-1]);if($v -gt $m){$m=$v}};return $m}
 $x=New-ArrSource $au $lc 20 @();$b=Render $x;$raw=Render (New-ArrSource $au $lc 0 @())
 $normal=Jump $b 1000 3000
 Check ($x.TotalFrames -eq 160000 -and $b[1000] -eq $d[1000] -and $b[32000] -eq $d[72000] -and $b[50000] -eq $d[90000]) 'audio: exact length; untouched before and from the join on'
 Check ((Jump $b 31000 33000) -le $normal*1.15 -and (Jump $raw 31999 32001) -gt $normal*1.5) ('join: no click with the fade (step {0:0.000}, without fade {1:0.000})' -f (Jump $b 31000 33000),(Jump $raw 31999 32001))
 $pts=@((New-ArrPoint 1 1.0),(New-ArrPoint 3 0.5));$v=Render (New-ArrSource $au (Get-ArrLayout $full $map 0.0 25.0) 20 $pts)
 $i=8000*2+11;$k=8000*10+11
 Check ((Near ($v[$i]/$d[$i]) 0.75 0.002) -and (Near ($v[$k]/$d[$k]) 0.5 0.001) -and $v[4011] -eq $d[4011]) 'audio: the curve is applied (100% -> 75% -> 50%)'
 $loud=New-ArrSource $au (Get-ArrLayout $full $map 0.0 25.0) 20 @((New-ArrPoint 0 1.5));$au2=$au;for($q=0;$q -lt 100;$q++){$d[$q+500]=0.9};$w=Join-Path $tmp 'o.wav'
 Check ((Export-ArrBgm $loud (Join-Path $tmp 'in.wav') $w) -eq 'wav' -and $loud.Clipped -gt 0) 'export: overload is counted'
 $r=New-Object NAudio.Wave.AudioFileReader($w);$sec=$r.TotalTime.TotalSeconds;$r.Dispose();Check (Near $sec 25 0.001) 'export: file length is right'
 $msg='';try{[void](Export-ArrBgm $loud $w $w)}catch{$msg=[string]$_};Check ($msg -ne '') 'export: never writes over the original'
}else{Write-Host 'INFO: renderer skipped (no NAudio)'}
# ---- H. wiring
$app=[IO.File]::ReadAllText($source)
Check ($app.Contains('$TrimBtn.Add_Click({UiSafe {Open-AudioTrimTool}})') -and -not $app.Contains('ArrangeBtn') -and $app.Contains('$ui.TabArr.Add_Click(') -and $app.Contains('$ui.ArrTabTrim.Add_Click(')) 'one toolbar button; the two pages for the BGM lead to each other'
$ap=$fns['Invoke-ArrApply'];Check ($ap.Contains('$script:trimUndoExtra=@{') -and $ap.Contains('undoStack.RemoveAt') -and $ap.Contains('$pre.Marks') -and $fns['Restore-TrimExtraState'].Contains("ContainsKey('Marks')")) 'one Ctrl+Z also restores anchors, bookmarks and cut lines'
Check ($fns['Start-ArrPreview'].Contains('New-ArrSource') -and $fns['Invoke-ArrFinish'].Contains('New-ArrSource')) 'preview and export use the same renderer'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;Write-Host $_.ScriptStackTrace
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}finally{[IO.Directory]::Delete($tmp,$true)}
if($Pause){Read-Host 'Press Enter to close'}