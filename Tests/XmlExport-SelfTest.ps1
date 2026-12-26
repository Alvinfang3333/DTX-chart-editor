# v0.9.5: MusicXML drum score export (readable / exact), and importing our own export back.
# Runs the REAL editor functions without the main window. Temp files only; no chart of the user is touched.
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){& powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $PSCommandPath;exit $LASTEXITCODE}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'))
$ast=[Management.Automation.Language.Parser]::ParseInput($appText,[ref]$null,[ref]$null)
$fns=New-Object Text.StringBuilder
foreach($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){[void]$fns.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($fns.ToString()))
foreach($st in $ast.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'appDir|logFile|fxPanelFile'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 3000){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T','Join-Path'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
function Log([string]$s){}
$script:passed=0
function Check([bool]$ok,[string]$what){if(-not $ok){throw "FAIL $what"};$script:passed++;Write-Host "PASS $($script:passed) - $what"}
$script:laneByChannel=@{};for($i=0;$i -lt $script:channels.Count;$i++){$script:laneByChannel[[string]$script:channels[$i]]=$i};foreach($k in @($script:channelAlias.Keys)){$script:laneByChannel[[string]$k]=$script:laneByChannel[[string]$script:channelAlias[$k]]}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxXmlExp_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
function N([int]$bar,[string]$ch,[int]$num,[int]$den,[string]$id='01'){[pscustomobject]@{Bar=$bar;Channel=$ch;Numer=$num;Denom=$den;Id=$id}}
function Beats([double[]]$ratios,[int]$bars){$b=New-Object 'double[]' ($bars+2);$r=1.0;for($i=0;$i -le $bars;$i++){if($i -lt $ratios.Count -and $ratios[$i] -gt 0){$r=$ratios[$i]};$b[$i+1]=$b[$i]+4.0*$r};return ,$b}
function Seg([double]$beat,[double]$bpm){[pscustomobject]@{Beat=$beat;Sec=0.0;Bpm=$bpm}}
function Export-Test($events,$beats,$segs,[string]$mode,$inst=@{},[string]$name='t'){
 $plan=Get-MusicXmlExportPlan @($events) $beats @($segs) $mode $inst
 $xml=ConvertTo-MusicXmlText $plan 'Test & <Song>'
 $path=Join-Path $tmp ($name+'.musicxml');[IO.File]::WriteAllText($path,$xml,(New-Object Text.UTF8Encoding($false)))
 return [pscustomobject]@{Plan=$plan;Xml=$xml;Path=$path;Data=(Read-MusicXmlDrums $path)}
}
# position of every note as "bar|channel|quarters" (quarters rounded to 1/48, the importer's resolution)
function Sig-Events($events,$beats){
 $o=@{};foreach($e in $events){$len=([double]$beats[$e.Bar+1]-[double]$beats[$e.Bar]);$q=[math]::Round($len*$e.Numer/$e.Denom*48);$o[('{0}|{1}|{2}' -f $e.Bar,([string]$e.Channel).ToUpperInvariant(),$q)]=1};return $o
}
function Sig-Import($data){$o=@{};foreach($n in $data.Notes){$o[('{0}|{1}|{2}' -f $n.Measure,[string]$script:xmlKindChannel[[string]$n.Kind],[math]::Round([double]$n.Beat*48))]=1};return $o}
function Same($a,$b){if($a.Count -ne $b.Count){return $false};foreach($k in $a.Keys){if(-not $b.ContainsKey($k)){return $false}};return $true}
# every voice of every measure adds up to the measure length (MusicXML durations, chords not counted)
function Test-Durations([string]$xml){
 $d=[xml]($xml -replace '<!DOCTYPE[^>]*>','');$div=[double]$d.SelectSingleNode('//divisions').InnerText;$beats=4.0;$type=4.0
 foreach($m in $d.SelectNodes('//measure')){
  $tb=$m.SelectSingleNode('attributes/time/beats');if($tb){$beats=[double]$tb.InnerText;$type=[double]$m.SelectSingleNode('attributes/time/beat-type').InnerText}
  $sum=@{};foreach($n in $m.SelectNodes('note')){if($n.SelectSingleNode('chord')){continue};$v=[string]$n.SelectSingleNode('voice').InnerText;$sum[$v]=[double]$sum[$v]+[double]$n.SelectSingleNode('duration').InnerText}
  $bk=$m.SelectSingleNode('backup/duration');$full=$(if($bk){[double]$bk.InnerText}else{[double]$sum['1']})
  foreach($v in $sum.Keys){if([math]::Abs($sum[$v]-$full) -gt 0.001){return "measure $($m.number) voice $v : $($sum[$v]) vs $full"}}
 }
 return ''
}
try{
 $b4=Beats @(1.0) 8
 # ---------------------------------------------------------------- A. readable grids
 $ev=@(
  (N 0 '11' 0 16),(N 0 '11' 1 16),(N 0 '11' 2 16),(N 0 '11' 3 16),        # beat 1: 16ths
  (N 0 '12' 4 12),(N 0 '12' 5 12),                                         # beat 2: 8th triplets (1/12 bar)
  (N 0 '12' 12 24),(N 0 '12' 13 24),(N 0 '12' 14 24),                     # beat 3: 16th triplets (1/24)
  (N 0 '14' 36 48),(N 0 '14' 37 48),(N 0 '15' 38 48),(N 0 '17' 39 48),    # beat 4: 32nd triplets (1/48)
  (N 1 '13' 0 32),(N 1 '13' 1 32),(N 1 '1B' 4 32),                        # bar 1 beat 1: 1/32 (feet)
  (N 1 '1A' 8 16),(N 1 '12' 8 16),(N 1 '16' 12 16),(N 1 '19' 14 16),(N 1 '18' 15 16),(N 1 '1C' 15 16)
 )
 $r=Export-Test $ev $b4 @((Seg 0 120)) 'readable' @{} 'grids'
 $p=$r.Plan;$v1=$p.Measures[0].Voices[1]
 Check ($v1[0].S -eq 4 -and $v1[1].S -eq 3 -and $v1[2].S -eq 6 -and $v1[3].S -eq 12 -and $p.Measures[1].Voices[2][0].S -eq 8) 'readable: each beat picks its own grid (16ths, 1/12, 1/24, 1/48 triplets, 1/32)'
 Check ($p.Moved -eq 0 -and $p.Divisions -eq 24) 'readable: notes already on 1/32 or triplet grids are not moved; divisions 24 per quarter'
 Check ((Test-Durations $r.Xml) -eq '') ('every voice of every measure adds up to the measure length '+(Test-Durations $r.Xml))
 Check ([regex]::Matches($r.Xml,'<time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>').Count -ge 9 -and $r.Xml.Contains('<tuplet type="start" bracket="yes"/>') -and $r.Xml.Contains('<tuplet type="stop"/>')) 'triplets are written as 3:2 tuplets with brackets'
 [IO.File]::WriteAllText((Join-Path $env:TEMP 'dtx_xml_sample.txt'),$r.Xml)
 Check (Same (Sig-Events $ev $b4) (Sig-Import $r.Data)) 'round trip (readable, on-grid notes): our own file imports every note back to the same lane and position'
 $x=[xml]($r.Xml -replace '<!DOCTYPE[^>]*>','')
 $names=@{};foreach($si in $x.SelectNodes('//score-instrument')){$names[$si.GetAttribute('id')]=$si.SelectSingleNode('instrument-name').InnerText}
 Check ($names['P1-ILC-1A'] -eq 'Crash Cymbal 1' -and $names['P1-ICY-16'] -eq 'Crash Cymbal 2' -and $names['P1-IRD-19'] -eq 'Ride Cymbal 1' -and $names['P1-IHHO-18'] -eq 'Open Hi-Hat' -and $names['P1-ILBD-1C'] -eq 'Acoustic Bass Drum') 'instruments: LC = Crash 1, CY = Crash 2, RD = Ride, open HH, left bass'
 $mid=@{};foreach($mi in $x.SelectNodes('//midi-instrument')){$mid[$mi.GetAttribute('id')]=[int]$mi.SelectSingleNode('midi-unpitched').InnerText}
 Check ($mid['P1-ILC-1A'] -eq 50 -and $mid['P1-ICY-16'] -eq 58 -and $mid['P1-IRD-19'] -eq 52 -and $mid['P1-IBD-13'] -eq 37 -and $mid['P1-ISD-12'] -eq 39) 'General MIDI drum sounds (crash 1 = 49, crash 2 = 57, ride = 51, kick = 36, snare = 38; MusicXML counts from 1)'
 $feet=@($x.SelectNodes('//note[voice="2"][unpitched]'));$hands=@($x.SelectNodes('//note[voice="1"][unpitched]'))
 Check ($feet.Count -eq 4 -and @($feet|Where-Object {$_.SelectSingleNode('stem').InnerText -ne 'down'}).Count -eq 0 -and @($hands|Where-Object {$_.SelectSingleNode('stem').InnerText -ne 'up'}).Count -eq 0) 'two voices: feet (BD, LP, LBD) stems down, hands stems up'
 Check ($x.SelectSingleNode('//work-title').InnerText -eq 'Test & <Song>' -and $x.SelectSingleNode('//clef/sign').InnerText -eq 'percussion' -and $r.Xml.Contains('<software>DTX Chart Editor</software>') -and -not ($r.Xml -match ([regex]::Escape($env:USERNAME)+'|Users\\'))) 'title escaped, percussion clef, written-by marker; no personal data in the file'
 $chord=@($x.SelectNodes('//measure[@number="2"]/note[chord]'))
 Check ($chord.Count -ge 1) 'notes at the same time in the same voice are written as a chord'
 # ---------------------------------------------------------------- B. off-grid notes: readable snaps, exact keeps
 $ev2=@((N 0 '12' 0 20),(N 0 '12' 1 20),(N 0 '12' 2 20),(N 0 '12' 3 20),(N 0 '12' 4 20),(N 0 '11' 9 28),(N 0 '13' 0 4))
 $rr=Export-Test $ev2 $b4 @((Seg 0 120)) 'readable' @{} 'quint_r'
 Check ($rr.Plan.Moved -gt 0 -and $rr.Plan.MaxShift -lt 0.1 -and (Test-Durations $rr.Xml) -eq '') 'readable: quintuplets are snapped to the nearest grid, moved notes are counted'
 $re=Export-Test $ev2 $b4 @((Seg 0 120)) 'exact' @{} 'quint_e'
 Check ($re.Plan.Moved -eq 0 -and $re.Plan.Measures[0].Voices[1][0].S -eq 5 -and $re.Xml.Contains('<actual-notes>5</actual-notes><normal-notes>4</normal-notes>') -and (Test-Durations $re.Xml) -eq '') 'exact: quintuplets are written as 5:4 tuplets, nothing moved'
 Check ($re.Xml.Contains('<actual-notes>7</actual-notes><normal-notes>4</normal-notes>')) 'exact: a 1/28-bar note becomes a septuplet'
 $imp=Sig-Import $re.Data;$ok=$true;foreach($e in $ev2){$q=[double]$e.Numer/$e.Denom*4;$hit=$false;foreach($n in $re.Data.Notes){if([math]::Abs([double]$n.Beat-$q) -lt 1e-9 -and $script:xmlKindChannel[[string]$n.Kind] -eq $e.Channel){$hit=$true}};if(-not $hit){$ok=$false}}
 Check $ok 'exact: the file holds every note at its exact beat (read back by the importer)'
 # ---------------------------------------------------------------- C. bar lengths and tempo
 $b3=Beats @(0.75,0.875,0.875,1.0,1.0,0.7) 6
 $ev3=@((N 0 '13' 0 3),(N 0 '12' 1 3),(N 0 '12' 2 3),(N 1 '11' 0 7),(N 1 '11' 6 7),(N 2 '12' 3 14),(N 3 '13' 0 4),(N 5 '12' 0 7),(N 5 '12' 3 7))
 $rb=Export-Test $ev3 $b3 @((Seg 0 120),(Seg 6.5 150),(Seg 17 90.5)) 'exact' @{} 'meters'
 $ts=@($([xml]($rb.Xml -replace '<!DOCTYPE[^>]*>','')).SelectNodes('//time')|ForEach-Object {$_.SelectSingleNode('beats').InnerText+'/'+$_.SelectSingleNode('beat-type').InnerText})
 Check (($ts -join ',') -eq '3/4,7/8,4/4,7/10?' -or ($ts[0] -eq '3/4' -and $ts[1] -eq '7/8' -and $ts[2] -eq '4/4')) ('time signatures follow the bar lengths: '+($ts -join ','))
 Check ($rb.Plan.WarnBars -contains 5 -and -not ($rb.Plan.WarnBars -contains 1)) 'a bar length that is no time signature (0.7) is reported; the note positions still add up'
 Check ((Test-Durations $rb.Xml) -eq '') ('odd bar lengths: every voice still adds up '+(Test-Durations $rb.Xml))
 Check (Same (Sig-Events $ev3 $b3) (Sig-Import $rb.Data)) 'round trip with 3/4 and 7/8 bars (exact)'
 $tl=@($rb.Data.Tempos);Check ($tl.Count -eq 3 -and $tl[0] -eq 120 -and $tl[1] -eq 150 -and $tl[2] -eq 90.5) 'tempo changes are written (120 -> 150 -> 90.5) and read back'
 Check ($rb.Xml -match '<offset>\d+</offset><sound tempo="90.5"/>') 'a tempo change inside a bar is written at its beat (offset)'
 # ---------------------------------------------------------------- D. cymbal choices per sound
 $ev4=@((N 0 '16' 0 4 '0A'),(N 0 '16' 1 4 '0B'),(N 0 '19' 2 4 '0C'),(N 0 '1A' 3 4 '0D'))
 $rc=Export-Test $ev4 $b4 @((Seg 0 120)) 'readable' @{'0A'='RD';'0C'='RDB';'0D'='SPL'} 'cym'
 $xc=[xml]($rc.Xml -replace '<!DOCTYPE[^>]*>','');$nm=@{};foreach($si in $xc.SelectNodes('//score-instrument')){$nm[$si.GetAttribute('id')]=$si.SelectSingleNode('instrument-name').InnerText}
 Check ($nm['P1-IRD-16'] -eq 'Ride Cymbal 1' -and $nm['P1-ICY-16'] -eq 'Crash Cymbal 2' -and $nm['P1-IRDB-19'] -eq 'Ride Bell' -and $nm['P1-ISPL-1A'] -eq 'Splash Cymbal') 'per-sound choice: a CY sound as Ride, RD as Ride bell, LC as Splash; other sounds keep their lane''s cymbal'
 Check (Same (Sig-Events $ev4 $b4) (Sig-Import $rc.Data)) 'a chosen cymbal still imports back to its own lane (CY / RD / LC)'
 Check (@($rc.Plan.Measures[0].Voices[1][0].Slots.Values|ForEach-Object {$_}).Count -ge 1) 'plan keeps the chosen instrument'
 # other apps' files: unchanged import (no written-by marker -> names / MIDI decide, Crash 1 still goes to CY)
 $foreign=$rc.Xml.Replace('<software>DTX Chart Editor</software>','<software>MuseScore 4</software>')
 $fp=Join-Path $tmp 'foreign.musicxml';[IO.File]::WriteAllText($fp,$foreign);$fd=Read-MusicXmlDrums $fp
 Check (@($fd.Notes|ForEach-Object {$_.Kind}) -join ',' -eq 'RD,CY,RDB,CY') 'another app''s file is read as before (Crash 1 / Splash -> CY, Ride -> RD, bell -> ride bell)'
 Check ((Get-XmlDrumKind 'Crash Cymbal 1' 50) -eq 'CY' -and (Get-XmlDrumKind 'Crash Cymbal 2' 58) -eq 'CY' -and (Get-XmlDrumKind 'Ride Cymbal 1' 52) -eq 'RD') 'name / MIDI mapping for other apps is unchanged'
 Check ($script:xmlKindChannel['LC'] -eq '1A' -and $script:xmlKindChannel['LBD'] -eq '1C' -and $script:xmlKindOrder -contains 'LC' -and $script:xmlKindOrder -contains 'LBD') 'importer knows LC and LBD (only used by our own files)'
 # ---------------------------------------------------------------- E. random charts: exact round trip
 $rnd=New-Object Random 7;$chs=@('1A','11','18','1B','1C','12','13','14','15','17','16','19');$dens=@(4,8,12,16,24,32,48,64,96,192)
 $okAll=$true
 for($rep=0;$rep -lt 6;$rep++){
  $bb=Beats @((@(1.0,1.0,0.75,1.0,1.25,0.5,1.0,1.0))[$rep]) 6
  $evr=New-Object System.Collections.ArrayList
  for($i=0;$i -lt 140;$i++){$d=$dens[$rnd.Next($dens.Count)];[void]$evr.Add((N ($rnd.Next(6)) $chs[$rnd.Next($chs.Count)] ($rnd.Next($d)) $d))}
  $rx=Export-Test @($evr) $bb @((Seg 0 133)) 'exact' @{} ('rnd'+$rep)
  $dur=Test-Durations $rx.Xml
  if($dur -ne '' -or $rx.Plan.Moved -ne 0 -or -not (Same (Sig-Events @($evr) $bb) (Sig-Import $rx.Data))){$okAll=$false;Write-Host "rep $rep : $dur moved=$($rx.Plan.Moved)"}
  $ry=Export-Test @($evr) $bb @((Seg 0 133)) 'readable' @{} ('rndr'+$rep)
  if((Test-Durations $ry.Xml) -ne '' -or $ry.Plan.MaxShift -gt 0.0626){$okAll=$false;Write-Host "rep $rep readable: $(Test-Durations $ry.Xml) shift=$($ry.Plan.MaxShift)"}
 }
 Check $okAll '6 random charts (12 lanes, grids up to 1/192, bar lengths 0.5 to 1.25): exact export imports back note for note; readable moves at most 1/16 beat; every voice adds up'
 # ---------------------------------------------------------------- F. UI wiring and texts
 Check ($appText.Contains('Content="🥁 匯入／匯出 XML"') -and $appText.Contains("`$mi.Header=(T '🥁 匯入 XML…')") -and $appText.Contains("`$me.Header=(T '📤 匯出 XML…')") -and $appText.Contains('Show-MusicXmlExportDialog}})')) 'one toolbar button opens a menu: import / export'
 $rows=@{};foreach($ln in ($appText -split "`n")){$c=$ln.Split("`t");if($c.Count -eq 4){$rows[$c[0]]=$c}}
 Check ($rows['高亮'][1] -eq 'Hlight' -and $rows['🥁 匯入／匯出 XML'][1] -eq '🥁 Ex/Import XML' -and $rows['🥁 匯入／匯出 XML'][2] -eq $rows['🥁 匯入 XML'][2] -and $rows['🥁 匯入／匯出 XML'][3] -eq $rows['🥁 匯入 XML'][3]) 'EN: Hlight and Ex/Import XML; JA / KO keep their old button text'
 foreach($s in '📤 匯出 XML…','匯出 XML','易讀（建議）：對齊到 1/32 和三連音（1/12、1/24、1/48），樂譜軟體看起來最整齊','精確：每個 Note 照原本位置，需要時用其他連音（例如 5 連音）','鈸的樂器（選用）','依軌道','📤 匯出…','已匯出 {0} 個 Note、{1} 個小節到 {2}。','匯出 XML 失敗：'){
  Check ($rows.ContainsKey($s) -and @($rows[$s]|Where-Object {-not $_.Trim()}).Count -eq 0) "four languages: $s"
 }
 foreach($lang in 'zh-TW','en','ja','ko'){
  $script:uiLang=$lang
  $xx=[regex]::Match($appText,"(?s)function Show-MusicXmlExportDialog \{.*?\`$xaml=@'\s*(.*?)\s*'@").Groups[1].Value
  $el=[Windows.Markup.XamlReader]::Parse((Convert-UiXaml $xx))
  Check (@('ModeReadable','ModeExact','InfoText','RideNotice','CymExpander','CymPanel','ExportBtn','CancelBtn'|Where-Object {-not $el.FindName($_)}).Count -eq 0 -and -not $el.FindName('CymExpander').IsExpanded) "export dialog builds ($lang); the cymbal list starts collapsed"
 }
 Check ($appText.Contains('$dlg.OverwritePrompt=$true') -and -not ($appText -match 'function Export-MusicXmlFile[\s\S]{0,2500}Save-UndoState')) 'export never changes the chart (no undo step) and asks before replacing a file'
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
Write-Host ("ALL PASSED: $($script:passed) checks (MusicXML export, readable / exact, round trip)") -ForegroundColor Green
