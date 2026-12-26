# v0.9.5: CY / RD 合併 (merge / split the CY and RD lanes). VIEW ONLY: the notes keep their channels; switching never changes
# the chart, the undo history, the dirty flag or the saved file. Runs the REAL editor functions (no window, temp files only).
# Set-up copied from EditSaveFuzz-SelfTest.ps1 (same reader, same random edits).
param([int]$Seed=1,[int]$Charts=5,[int]$Steps=24,[switch]$Report,[string]$Only='')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
if(-not ('FuzzBox' -as [type])){Add-Type 'public static class FuzzBox{public static string Answer="Yes";public static string Last="";public static string Show(params object[] a){Last=a.Length>0&&a[0]!=null?a[0].ToString():"";return Answer;}}'}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'));$modText=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
$box='[System.Windows.MessageBox]::Show(';$appText=$appText.Replace($box,'[FuzzBox]::Show(');$modText=$modText.Replace($box,'[FuzzBox]::Show(')
$astA=[Management.Automation.Language.Parser]::ParseInput($appText,[ref]$null,[ref]$null);$astM=[Management.Automation.Language.Parser]::ParseInput($modText,[ref]$null,[ref]$null)
$isFn={param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}
$all=New-Object Text.StringBuilder;foreach($f in @($astA.FindAll($isFn,$false))+@($astM.FindAll($isFn,$false))){[void]$all.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($all.ToString()))
# plain values of the editor: numbers, texts, lists, tables, patterns
foreach($st in $astA.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'uiText|appDir|logFile'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 1500){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
# ---- no window: the drawing / list / log functions do nothing
function T([string]$s,[string]$lang){$s}
$script:prompts=New-Object System.Collections.ArrayList
foreach($n in 'Log','Draw-Chart','Draw-Lanes','Refresh-Sounds','Refresh-References','Update-EditHistoryUI','Stop-SoundPreview','Update-BgmLockUI','Set-VolStatus','Build-VolRows','Save-Anchors','Save-Marks','Save-BgmCut','Save-QuickSlots','Load-Marks','Load-Anchors','Load-QuickSlots','Load-BgmCut','Write-OperationHistory','Request-BgmAutoAlign','Rename-QuickSlotId','Show-ResourceJournalWarning','Update-AnchorWindow','Stop-DtxPlayback','Update-WaveformData'){. ([scriptblock]::Create("function $n {}"))}
function Prompt([string]$s){[void]$script:prompts.Add($s)}
function Get-PreviewFFmpeg {$null}
$script:missAnswer=0;$script:missText=$null
function Show-ChoiceDialog([string]$title,[string]$message){if($title -eq '缺少音效檔'){$script:missText=$message;return $script:missAnswer};$script:rnd.Next(0,2)}
function Confirm-XmlImport {$true}
function Get-XmlImportBgmLine {''}
function New-Box {[pscustomobject]@{Text='';IsEnabled=$true;IsChecked=$false;SelectedItem=$null;SelectedIndex=-1}}
foreach($n in 'status','fileLabel','InfoName','SelectedSound','RefIdBox','RefPathBox','UndoBtn','HistoryRedoBtn','ReplaceBtn'){Set-Variable -Name $n -Value (New-Box)}
$soundList=$null;$window=$null;$HistoryList=$null;$script:lanes=@('LC','HH','LP','SN','BD','HT','MT','FT','CY','RD','BGM','伴奏')
$script:laneByChannel=@{};for($i=0;$i -lt $script:channels.Count;$i++){$script:laneByChannel[[string]$script:channels[$i]]=$i};foreach($k in @($script:channelAlias.Keys)){$script:laneByChannel[[string]$k]=$script:laneByChannel[[string]$script:channelAlias[$k]]}
$script:playbackEditLocked=$false;$script:bgmRefLocked=$false;$script:waveEnabled=$false;$script:quickSlots=@{}
$script:selection=New-Object System.Collections.ArrayList;$script:anchors=New-Object System.Collections.ArrayList;$script:marks=New-Object System.Collections.ArrayList
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxFuzz_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp);$script:appDir=$tmp
$names=@('01','02','03','0A','1B','ZZ');foreach($i in $names){[IO.File]::WriteAllBytes((Join-Path $tmp "s$i.wav"),[Text.Encoding]::ASCII.GetBytes("sound $i"))}
$outside=@();foreach($i in 1..4){$od=Join-Path $tmp "out$i";[void][IO.Directory]::CreateDirectory($od);$of=Join-Path $od $(if($i -gt 2){'s01.wav'}else{"new$i.wav"});[IO.File]::WriteAllBytes($of,[Text.Encoding]::ASCII.GetBytes("outside $i"));$outside+=$of}
$drums=@('1A','11','1B','12','13','14','15','17','16','66','1C','18','19');$grids=4,8,12,16,24,32,48,64,96,192
# ---- the separate reader
function Read-Saved([byte[]]$b){
 $txt=$script:encoding.GetString($b).TrimStart([char]0xFEFF);$o=@{Notes=@{};Wav=@{};Other=@()}
 foreach($l in $txt -split "`r?`n"){
  if($l -match '^\s*#(\d{3})([0-9A-Fa-f]{2})(?:\s*:\s*|\s+)([0-9A-Za-z]+)\s*$' -and $Matches[2] -ne '02' -and $Matches[3].Length%2 -eq 0){
   $bar=$Matches[1];$c=$Matches[2].ToUpper();$d=$Matches[3].ToUpper();$n=$d.Length/2
   for($i=0;$i -lt $n;$i++){$id=$d.Substring(2*$i,2);if($id -eq '00'){continue};$k="$bar|$c|$([math]::Round(691200.0*$i/$n))|$id";$o.Notes[$k]=1+[int]$o.Notes[$k]}
  }elseif($l -match '^\s*#WAV([0-9A-Za-z]{2})(?:\s*:\s*|\s+)(.+?)(?:\s+;.*)?\s*$'){if($o.Wav.ContainsKey($Matches[1].ToUpper())){$o.Wav['DOUBLE']=$l};$o.Wav[$Matches[1].ToUpper()]=$Matches[2]}
  else{$o.Other+=$l}
 };$o}
function Get-Screen{$h=@{};foreach($n in $script:events){if([string]$n.Channel -eq '02'){continue};$k='{0:D3}|{1}|{2}|{3}' -f [int]$n.Bar,([string]$n.Channel).ToUpper(),[math]::Round(691200.0*$n.Numer/$n.Denom),([string]$n.Id).ToUpper();$h[$k]=1+[int]$h[$k]};$h}
function Get-Diff($a,$b){@(foreach($k in @($a.Keys)+@($b.Keys)|Sort-Object -Unique){if([int]$a[$k] -ne [int]$b[$k]){"$k screen=$([int]$a[$k]) file=$([int]$b[$k])"}})}
function Get-StateSig{$s=Get-Screen;(@($s.Keys|Sort-Object|ForEach-Object {"$_*$($s[$_])"}) -join ';')+'#'+(@($script:sounds.Keys|Sort-Object|ForEach-Object {"$_=$($script:sounds[$_])"}) -join ';')+'#'+(@($script:lines) -join "`n")}
function Get-TempoSig{$m=Get-DtxTempoMap;(@($m.Segments|ForEach-Object {'{0:0.####}:{1:0.####}' -f $_.Beat,$_.Bpm}) -join ' ')+' / '+(@(0..40|ForEach-Object {'{0:0.####}' -f $m.BarBeats[$_]}) -join ' ')+' / '+(Get-BgmAdjustMs)}
function New-Chart{
 $l=New-Object System.Collections.ArrayList;foreach($q in '; made by a test','#TITLE: fuzz','#BPM: 137.5','#BPM01: 90','#BPM02: 181.25','#PREVIEW: p.ogg'){[void]$l.Add($q)}
 foreach($i in $names){[void]$l.Add("#WAV$i`: s$i.wav"+$(if($script:rnd.Next(4)){''}else{"`t;label $i"}))};[void]$l.Add('#VOLUME02: 70');if($script:rnd.Next(3) -eq 0){foreach($q in "#WAV0M: lost.ogg`t;gone",'#WAV0N: sub\s01.ogg','#WAV0P: new1.ogg','#00612: 0M0N0P00'){[void]$l.Add($q)}}
 if($script:rnd.Next(2)){[void]$l.Add('#BGMADJUST: -35')}
 for($b=0;$b -lt 9;$b++){
  if($script:rnd.Next(4) -eq 0){[void]$l.Add(('#{0:D3}02: {1}' -f $b,('0.75','1','1.25','0.875','0.5'[$script:rnd.Next(5)])))}
  if($script:rnd.Next(5) -eq 0){[void]$l.Add(('#{0:D3}08: 0{1}000{2}' -f $b,$script:rnd.Next(1,3),$script:rnd.Next(1,3)))}
  if($script:rnd.Next(9) -eq 0){[void]$l.Add(('#{0:D3}04: 0100' -f $b))}
  foreach($c in $drums){if($script:rnd.Next(3)){continue}
   for($k=0;$k -lt $(if($script:rnd.Next(8)){1}else{2});$k++){$n=$(4,8,16,12,24,32,192)[$script:rnd.Next(7)];$d=New-Object Text.StringBuilder;for($i=0;$i -lt $n;$i++){[void]$d.Append($(if($script:rnd.Next([math]::Max(3,$n/4)) -eq 0){$names[$script:rnd.Next(5)]}else{'00'}))};[void]$l.Add(('#{0:D3}{1}: {2}' -f $b,$(if($script:rnd.Next(6)){$c}else{$c.ToLower()}),$d))}}
 }
 [void]$l.Add('#00001: ZZ');[void]$l.Add('; the end');$l}
function Pick($a){$a=@($a);if($a.Count){$a[$script:rnd.Next($a.Count)]}}
function Pick-Note{Pick @($script:events|Where-Object {$drums -contains [string]$_.Channel})}
function Select-Some{Clear-Selection;$b=$script:rnd.Next(0,9);$w=$script:rnd.Next(1,3);$cs=@(0..$script:rnd.Next(1,5)|ForEach-Object {Pick $drums});foreach($n in $script:events){if([int]$n.Bar -ge $b -and [int]$n.Bar -lt $b+$w -and $cs -contains [string]$n.Channel -and $script:rnd.Next(4)){[void]$script:selection.Add($n)}}}
$ops=[ordered]@{
 place={$script:gridSlots=Pick $grids;$script:beatGrid=[bool]$script:rnd.Next(2);$script:selectedWav=$names[$script:rnd.Next(5)];$b=$script:rnd.Next(0,12);$gs=Get-BarGridSlots $b;Set-Note $b (Pick ($script:channels|Where-Object {$_ -ne '01'})) ($script:rnd.Next($gs)) $false}
 erase={$n=Pick-Note;if($n){$gs=Get-BarGridSlots ([int]$n.Bar);Set-Note ([int]$n.Bar) ([string]$script:channels[(Get-LaneIndex ([string]$n.Channel))]) ([int][math]::Min($gs-1,[math]::Round($gs*$n.Numer/$n.Denom))) $true}}
 rightdelete={$n=Pick-Note;if($n){Save-UndoState 'x';Remove-HitNoteData $n;$script:dirty=$true;Complete-UndoState}}
 deletesel={Select-Some;Remove-Selection}
 cutpaste={Select-Some;$c0=$script:selection.Count;Cut-Selection;if($c0){$script:pasteCursor=@{Bar=$script:rnd.Next(0,11);Slot=$script:rnd.Next(16);Lane=1};Paste-Selection;$script:mustKeep=$c0}}
 copypaste={Select-Some;$c0=$script:selection.Count;$script:shape=@($script:selection|ForEach-Object {[pscustomobject]@{T=[double]$_.Bar+$_.Numer/$_.Denom;C=[string]$_.Channel;I=[string]$_.Id}});if($c0){Copy-Selection;$script:pasteCursor=@{Bar=$script:rnd.Next(0,11);Slot=$script:rnd.Next(16);Lane=1};Paste-Selection;$script:checkShape=$true}}
 drag={Select-Some;if($script:selection.Count){$script:gridSlots=Pick $grids;$script:beatGrid=[bool]$script:rnd.Next(2);$ref=Pick $script:selection;$pq=Get-SnappedDragShift $ref (($script:rnd.NextDouble()-0.4)*2);if($pq){Move-SelectionExact $pq}}}
 dragx={Select-Some;if($script:selection.Count){$script:gridSlots=Pick $grids;$ld=Get-DragLaneDelta ([double]$script:rnd.Next(-5,6)*40.0) 40.0 $script:selection;$pq=$null;if($script:rnd.Next(2)){$pq=Get-SnappedDragShift (Pick $script:selection) (($script:rnd.NextDouble()-0.4)*2)};if($pq -or $ld){Move-SelectionExact $pq $ld}}}
 pastebar={Copy-WholeBar ($script:rnd.Next(0,9));if($script:barClipboard){Paste-WholeBar ($script:rnd.Next(0,11))}}
 overwrite={$n=Pick-Note;if($n){$script:selectedWav=$names[$script:rnd.Next(5)];Invoke-OverwriteNoteSound $n}}
 lanereplace={$id=Pick @($script:sounds.Keys|Where-Object {$_ -ne 'ZZ'});$a=$script:rnd.Next(0,9);$script:laneReplace=[pscustomobject]@{Lane=$script:rnd.Next(0,9);From=$a;To=$a+$script:rnd.Next(4);All=$false;Notes=$null};if($id){Confirm-LaneReplace $id}}
 renamewav={$id=Pick @($script:sounds.Keys|Where-Object {$_ -ne 'ZZ'});if($id){$script:selectedRefId=$id;$RefIdBox.Text=('{0}{1}' -f (Pick 'G','H','J'),(Pick 1,2,3,4,5,6));$RefPathBox.Text=[string]$script:sounds[$id];Apply-ReferenceEdit}}
 removesound={if($script:sounds.Count -gt 4){$id=Pick @($script:sounds.Keys|Where-Object {$_ -ne 'ZZ'});$q=Resolve-ReferenceSource $id;if($q){Remove-LibrarySound $q @($id)}}}
 volume={$id=Pick $script:sounds.Keys;$script:volPending=@{$id=$script:rnd.Next(0,101)};[void](Invoke-VolumeApply)}
 basebpm={Apply-BaseBpm (60+$script:rnd.Next(0,1500)/10.0)}
 bgmadjust={Apply-BgmAdjust ($script:rnd.Next(-300,300))}
 restorebars={Invoke-RestoreBarsCore ($script:rnd.Next(9,16))}
 lastbar={Save-UndoState 'lastbar';Set-ChartLastBar ($script:rnd.Next(5,12));$script:dirty=$true;Complete-UndoState}
 sections={$f=New-Object System.Collections.ArrayList;[void]$f.Add((New-ArrSeg 0 $script:arrEnd));$a=$script:rnd.Next(1,6);$s=$(if($script:rnd.Next(2)){Remove-ArrBars $f $a ($a+$script:rnd.Next(1,3))}else{Repeat-ArrBars $f $a ($a+$script:rnd.Next(1,3))});Save-UndoState 'sections';Clear-Selection;[void](Set-ArrChart $s);$script:dirty=$true;Complete-UndoState}
 bgmplace={$q=$script:rnd.Next(0,192);$g=Gcd $q 192;Invoke-BgmPlacement ([pscustomobject]@{Move=$true;Bar=$script:rnd.Next(0,3);Numer=[int]($q/$g);Denom=[int](192/$g);AdjMs=$script:rnd.Next(-50,50)}) 0.0 'bgm'}
 anchors={$pt=@(1..$script:rnd.Next(1,5)|ForEach-Object {$d=Pick 1,2,4,48,36;$q=$script:rnd.Next(0,$d);$g=Gcd $q $d;[pscustomobject]@{Bar=$script:rnd.Next(1,9);Numer=[int]($q/$g);Denom=[int]($d/$g);Bpm=100+$script:rnd.Next(0,9)}}|Group-Object {"$($_.Bar) $($_.Numer/$_.Denom)"}|ForEach-Object {$_.Group[0]});Save-UndoState 'anchors';[void](Write-AnchorPlanToChart ([pscustomobject]@{KeepTempo=$false;BaseBpm=123.4;Points=$pt;MoveBgmBar=$(if($script:rnd.Next(2)){-1}else{$script:rnd.Next(0,3)});AdjMs=$script:rnd.Next(0,900)}));Complete-UndoState}
 musicxml={$ms=$script:rnd.Next(1,5);$mt=@(1..$ms|ForEach-Object {[double](Pick 4,4,3,3.5,5)});$kinds='HHC','HHO','SD','RIDE';$script:xmlKindName=@{};$script:xmlRows=@(foreach($k in $kinds){$r=New-Box;$w=New-Box;$r.SelectedItem=(Pick $drums)+' x';$w.SelectedItem=(Pick @($script:sounds.Keys|Where-Object {$_ -ne 'ZZ'}))+' y';[pscustomobject]@{Kind=$k;Ch=$r;Wav=$w}})
  $script:xmlData=[pscustomobject]@{Measures=$ms;Meters=$mt;Notes=@(1..30|ForEach-Object {$m=$script:rnd.Next($ms);[pscustomobject]@{Kind=(Pick $kinds);Measure=$m;Beat=$mt[$m]*$script:rnd.Next(48)/48.0}})}
  $script:xmlUi=@{StartBarBox=(New-Box);BpmBox=(New-Box);ClearBox=(New-Box)};$script:xmlUi.StartBarBox.Text=[string]$script:rnd.Next(0,9);$script:xmlUi.BpmBox.Text=Pick '120','137.5','95.5';$script:xmlUi.ClearBox.IsChecked=[bool]$script:rnd.Next(2);$script:xmlWin=New-Object PSObject;$script:xmlWin|Add-Member ScriptMethod Close {};$script:xmlDlg=$null
  Invoke-MusicXmlImport}
 bgmsource={[void](Set-BgmSource (Pick $outside) (Pick -2,-1,0,1,2) (Pick $null,0,40) 'bgm' $false)}
 relink={$id=Pick @($script:sounds.Keys|Where-Object {$_ -ne 'ZZ'});if($id){Invoke-SoundRelink @([pscustomobject]@{Id=$id;Path=(Pick $outside)}) 'relink'}}
 autorefs={Save-UndoState 'import';Add-AudioLibraryFile (Pick $outside);Complete-UndoState;Invoke-AutoCreateReferences -Quiet}
 undo={for($i=0;$i -le $script:rnd.Next(3);$i++){Undo-LastEdit}}
 redo={Redo-LastEdit}
}
$bad=New-Object System.Collections.ArrayList;$refused=@{};$count=@{};$checks=0;$trail=@()
function Problem([string]$kind,[string]$text){$o=[pscustomobject]@{Kind=$kind;Text=$text;Trail=($script:trail -join ' > ')};[void]$bad.Add($o);if(-not $Report){throw "$kind : $text`n  steps: $($o.Trail)"}}
function Test-Save([string]$op){
 try{$plan=Get-DtxSafeSavePlan $script:file}catch{Problem "save blocked after $op" ([string]$_.Exception.Message);return $false}
 $f=Read-Saved $plan.Bytes;$d=@(Get-Diff (Get-Screen) $f.Notes);if($d.Count){Problem "wrong notes after $op" (($d|Select-Object -First 4) -join ' ; ');return $false}
 $w=@(foreach($k in @(@($f.Wav.Keys)+@($script:sounds.Keys)|Sort-Object -Unique)){if([string]$f.Wav[$k] -ne [string]$plan.NewSounds[$k] -or (-not (Resolve-ReferenceSource $k) -and (@($plan.Missing|Where-Object {$_.Id -eq $k}).Count -ne 1 -or [string]$f.Wav[$k] -cne [string]$script:sounds[$k])) -or ((Resolve-ReferenceSource $k) -and $script:sounds.ContainsKey($k) -and (Get-FileSha256 ([string]@($plan.Assets|Where-Object {$_.Name -eq $plan.NewSounds[$k]})[0].Source)) -ne (Get-FileSha256 (Resolve-ReferenceSource $k)))){"WAV$k screen=$($script:sounds[$k]) file=$($f.Wav[$k])"}});if($w.Count){Problem "wrong sounds after $op" ($w -join ' ; ');return $false}
 $o=@($script:lines|Where-Object {$_ -notmatch '^\s*#WAV[0-9A-Za-z]{2}[\s:]' -and -not ($_ -match '^\s*#\d{3}([0-9A-Fa-f]{2})(?:\s*:\s*|\s+)([0-9A-Za-z]+)\s*$' -and $Matches[1] -ne '02' -and $Matches[2].Length%2 -eq 0)});if(($o -join "`n") -cne ($f.Other -join "`n")){Problem "other lines changed after $op" 'header / BPM / bar length lines';return $false}
 $true}
$sw=[Diagnostics.Stopwatch]::StartNew()
$fixed=0
function Check([bool]$ok,[string]$what){$script:fixed++;if(-not $ok){if($Report){"FIXED CASE FAILED: $what"}else{throw "FAIL $what"}}}
function Open-Text([string[]]$body){$p=Join-Path $tmp ('f'+[Guid]::NewGuid().ToString('N')+'.dtx');[IO.File]::WriteAllText($p,((@('#TITLE: t','#BPM: 120')+@($names|ForEach-Object {"#WAV$_`: s$_.wav"})+$body) -join "`r`n"),[Text.Encoding]::GetEncoding(932));Read-Dtx $p;$p}
function Get-Fail([scriptblock]$b){try{[void](& $b);''}catch{[string]$_.Exception.Message}}
function Get-FileNotes{(Read-Saved (Get-DtxSafeSavePlan $script:file).Bytes).Notes}

# ==================================================================== CY / RD 合併 (view only)
function Initialize-LaneHighlightButtons {};function Update-ChartLayout {};$script:smoothRenderer=$null;$script:dragActive=$false
$script:laneLayoutFile=Join-Path $tmp 'LaneLayout.txt'
$split=@{Lanes=($script:lanes -join ',');Ch=($script:channels -join ',');Hex=($script:noteHex -join ',');Cnt=$script:laneCount;Max=$script:drumLaneMax;Bgm=$script:bgmLane;Acc=$script:accompLane}
function Get-Fake([string]$c,[int]$b,[int]$n,[int]$d){@($script:events|Where-Object {[string]$_.Channel -eq $c -and [int]$_.Bar -eq $b -and [double]$_.Numer/$_.Denom -eq [double]$n/$d})[0]}
try{
 $script:rnd=New-Object Random 7
 # ---------------------------------------------------------------- the lane model
 Set-LaneModel $true
 Check (($script:lanes -join ',') -eq 'LC,HH,LP,SN,BD,HT,MT,FT,CY,BGM,伴奏' -and $script:laneCount -eq 11 -and @($script:channels) -notcontains '19') 'merged: 11 lanes, no RD column'
 Check ((Get-LaneIndex '19') -eq (Get-LaneIndex '16') -and (Get-LaneIndex '16') -eq 8 -and $script:drumLaneMax -eq 8 -and $script:bgmLane -eq 9 -and $script:accompLane -eq 10) 'merged: ride (19) is drawn in the CY column; last drum lane CY, then BGM and 伴奏'
 Check (@($script:displayChannels|Where-Object {$_ -eq '19'}).Count -eq 1 -and $script:noteHex.Count -eq 11 -and $script:laneHex.Count -eq 11) 'merged: 19 still shown (once); one colour per lane'
 Check ((Get-WavLaneLabel '19') -eq 'RD' -and (Get-WavLaneLabel '16') -eq 'CY') 'merged: lists still call a ride sound RD (the label is the channel''s, not the view''s)'
 Set-LaneModel $false
 Check (($script:lanes -join ',') -eq $split.Lanes -and ($script:channels -join ',') -eq $split.Ch -and ($script:noteHex -join ',') -eq $split.Hex -and $script:laneCount -eq $split.Cnt -and $script:drumLaneMax -eq $split.Max -and $script:bgmLane -eq $split.Bgm -and $script:accompLane -eq $split.Acc -and -not $script:channelAlias.ContainsKey('19')) 'split again: exactly the 12 lanes of before'
 # ---------------------------------------------------------------- merged: editing
 $p=Open-Text @('#00116: 0A000A00','#00119: 1B1B0000','#00117: 02')
 $sig0=Get-StateSig;$u0=$script:undoStack.Count;$d0=[bool]$script:dirty
 Clear-Selection;[void]$script:selection.Add((Get-Fake '19' 1 1 4));$script:laneHighlights=New-Object 'bool[]' 12;$script:laneHighlights[8]=$true
 Set-CyRdMerged $true
 Check ($script:cyRdMerged -and (Get-StateSig) -ceq $sig0 -and $script:undoStack.Count -eq $u0 -and [bool]$script:dirty -eq $d0 -and $script:selection.Count -eq 1) 'switching: chart, undo history, dirty flag and selection unchanged'
 Check ([IO.File]::ReadAllText($script:laneLayoutFile) -eq 'merged' -and $script:laneHighlights.Count -eq 11 -and $script:laneHighlights[8]) 'switching: remembered in LaneLayout.txt; the CY highlight now covers the merged column'
 $pairs=Get-CyRdPairs
 Check ($pairs.Count -eq 1 -and (Get-CyRdHalf (Get-Fake '16' 1 0 1) $pairs) -eq 1 -and (Get-CyRdHalf (Get-Fake '19' 1 0 1) $pairs) -eq 2 -and (Get-CyRdHalf (Get-Fake '19' 1 1 4) $pairs) -eq 0 -and (Get-CyRdHalf (Get-Fake '16' 1 1 2) $pairs) -eq 0) 'CY + RD at one place: drawn side by side (CY left half, RD right half); alone = whole lane'
 $a=Get-NoteSpan 57 50 1;$b=Get-NoteSpan 57 50 2;$w=Get-NoteSpan 57 50 0
 Check ($a[1] -le $b[0] -and $a[0] -eq $w[0] -and $b[1] -eq $w[1]) 'the two halves do not overlap, so each can be clicked on its own'
 Check ($appText.Contains('if($hf){$sp=Get-NoteSpan $cw $nw $hf;if($localX -lt $sp[0] -or $localX -gt $sp[1]){continue}}') -and $appText.Contains('$sp=Get-NoteSpan $cw $noteWidth (Get-CyRdHalf $note $cyPairs)') -and $appText.Contains('$hf=Get-CyRdHalf $n $cyPairs;if($hf -eq 1){$cx-=$cw/4.0}')) 'click (select / place mode) and box select use the same halves as the drawing'
 Check ($appText.Contains('$(if($script:cyRdMerged -and [string]$n.Channel -eq ''19''){$script:rdMergedHex}else{$script:noteHex[$lane]})') -and $appText.Contains('$v.Half=Get-CyRdHalf $n $cyPairs;if($script:cyRdMerged -and [string]$n.Channel -eq ''19''){$v.Color=$script:rdMergedHex}')) 'ride notes in the merged column have their own colour, also in playback'
 # a note placed in the merged column is CY (16); a ride note moved up / down stays a ride note
 $script:gridSlots=16;$script:beatGrid=$false;$script:selectedWav='0A'
 Set-Note 2 ([string]$script:channels[8]) 4 $false;$n=Get-FileNotes
 Check ($n['002|16|172800|0A'] -eq 1 -and (Test-Save 'place in merged column')) 'merged column: a new note is CY (16)'
 Clear-Selection;[void]$script:selection.Add((Get-Fake '19' 1 1 4));$pq=Get-SnappedDragShift $script:selection[0] 1.0;Move-SelectionExact $pq 0;$n=Get-FileNotes
 Check ($n['002|19|172800|1B'] -eq 1 -and -not $n.ContainsKey('001|19|172800|1B') -and $n['002|16|172800|0A'] -eq 1 -and (Test-Save 'move ride up')) 'merged: a ride note moved up stays RD (19) and does not replace the CY note at its new place'
 Undo-LastEdit;$n=Get-FileNotes;Check ($n['001|19|172800|1B'] -eq 1 -and (Test-Save 'undo move')) 'merged: Ctrl+Z puts the ride note back as RD'
 Clear-Selection;[void]$script:selection.Add((Get-Fake '19' 1 1 4));Copy-Selection;$script:pasteCursor=@{Bar=5;Slot=0;Lane=8};Paste-Selection;$n=Get-FileNotes
 Check ($n['005|19|0|1B'] -eq 1 -and (Test-Save 'paste ride')) 'merged: copy / paste keeps RD (19)'
 Copy-WholeBar 1;Paste-WholeBar 7;$n=Get-FileNotes
 Check ($n['007|19|0|1B'] -eq 1 -and $n['007|19|172800|1B'] -eq 1 -and $n['007|16|0|0A'] -eq 1 -and $n['007|16|345600|0A'] -eq 1 -and (Test-Save 'paste bar')) 'merged: whole-bar copy / paste keeps CY and RD apart'
 # sideways: into the merged column = CY; a ride note dragged out and back comes back as CY (the column's channel)
 Clear-Selection;[void]$script:selection.Add((Get-Fake '19' 5 0 1));Move-SelectionExact $null -1;$n=Get-FileNotes
 Check ($n['005|17|0|1B'] -eq 1 -and -not $n.ContainsKey('005|19|0|1B')) 'merged: a ride note dragged one lane left becomes FT (17)'
 Clear-Selection;[void]$script:selection.Add((Get-Fake '17' 5 0 1));Move-SelectionExact $null 1;$n=Get-FileNotes
 Check ($n['005|16|0|1B'] -eq 1 -and -not $n.ContainsKey('005|17|0|1B') -and (Test-Save 'drag back')) 'merged: dragged back into the merged column it becomes CY (16) - every note dragged into that column is CY'
 Clear-Selection;[void]$script:selection.Add((Get-Fake '16' 5 0 1));Check ((Get-DragLaneDelta 400.0 40.0 $script:selection) -eq 0) 'merged: nothing can be dragged right of the merged column (BGM / 伴奏)'
 # one of the two notes at one place is deleted on its own
 $u1=$script:undoStack.Count;Save-UndoState 'x';Remove-HitNoteData (Get-Fake '19' 1 0 1);$script:dirty=$true;Complete-UndoState;$n=Get-FileNotes
 Check (-not $n.ContainsKey('001|19|0|1B') -and $n['001|16|0|0A'] -eq 1 -and (Test-Save 'delete ride half')) 'merged: deleting the RD half leaves the CY note'
 Undo-LastEdit
 Select-InRectangle ([pscustomobject]@{X=0;Y=-100000}) ([pscustomobject]@{X=100000;Y=100000})
 # (box select uses the chart size; without a window it only has to run without an error)
 # playing: no switch
 $script:playbackEditLocked=$true;Set-CyRdMerged $false;Check ($script:cyRdMerged -and $status.Text.Contains('播放中')) 'while playing: not switched, and the status bar says why'
 $script:playbackEditLocked=$false
 $sel=$script:selection.Count;$sig1=Get-StateSig;$u2=$script:undoStack.Count
 Set-CyRdMerged $false
 Check (-not $script:cyRdMerged -and (Get-StateSig) -ceq $sig1 -and $script:undoStack.Count -eq $u2 -and $script:selection.Count -eq $sel -and $script:laneHighlights[8] -and $script:laneHighlights[9]) 'split again: chart, undo, selection unchanged; CY and RD both keep the shared highlight'
 Check ([IO.File]::ReadAllText($script:laneLayoutFile) -eq 'split' -and (Get-LaneIndex '19') -eq 9) 'split again: remembered; RD has its own lane'
 Check ($appText.Contains("if(`$script:cyRdMerged -and `$ch -eq '16' -and `$script:quickActive -and [string]`$script:quickActive.Lane -eq 'RD'") -and $appText.Contains('$script:quickActive=[pscustomobject]@{Id=$id;Lane=[string]$slot.Lane}')) 'merged: a placement shortcut set to RD still places ride (19), and the status bar says so'
 Check ($appText.Contains('if(Read-LaneLayoutSetting){Set-LaneModel $true}') -and $appText.Contains("x:Name=`"LaneButtonStrip`"") -and $appText.Contains('$mb.Add_Click({UiSafe {Set-CyRdMerged (-not $script:cyRdMerged)}})')) 'editor: the 合併 / 分離 button above CY + RD, the choice read at start'
 # ---------------------------------------------------------------- property: the same random edits, with and without switching, save the same bytes
 $pOps=[ordered]@{
  place={$script:gridSlots=Pick $grids;$script:selectedWav=$names[$script:rnd.Next(5)];$b=$script:rnd.Next(0,12);$gs=Get-BarGridSlots $b;Set-Note $b (Pick $drums) ($script:rnd.Next($gs)) $false}
  erase={$n=Pick-Note;if($n){$gs=Get-BarGridSlots ([int]$n.Bar);Set-Note ([int]$n.Bar) ([string]$n.Channel) ([int][math]::Min($gs-1,[math]::Round($gs*$n.Numer/$n.Denom))) $true}}
  rightdelete=$ops['rightdelete'];deletesel=$ops['deletesel'];cutpaste=$ops['cutpaste'];copypaste=$ops['copypaste'];drag=$ops['drag'];pastebar=$ops['pastebar'];overwrite=$ops['overwrite'];undo=$ops['undo'];redo=$ops['redo']
 }
 $runs=0;$steps=0;$toggles=0
 foreach($c in 0..5){
  $script:rnd=New-Object Random (500+$c);$path=Join-Path $tmp "p$c.dtx";[IO.File]::WriteAllText($path,((@(New-Chart)) -join "`r`n"),[Text.Encoding]::GetEncoding(932))
  $hashes=@{}
  foreach($withToggle in $false,$true){
   Set-LaneModel $false;$script:laneHighlights=New-Object 'bool[]' 12;$script:undoStack.Clear();$script:redoStack.Clear()
   $script:rnd=New-Object Random (900+$c);$tr=New-Object Random (77+$c)
   Read-Dtx $path
   for($s=0;$s -lt 45;$s++){
    if($withToggle -and $tr.Next(3) -eq 0){
     $sg=Get-StateSig;$u=$script:undoStack.Count;$r=$script:redoStack.Count;$dt=[bool]$script:dirty;$sl=$script:selection.Count
     Set-CyRdMerged (-not $script:cyRdMerged);$toggles++
     if((Get-StateSig) -cne $sg -or $script:undoStack.Count -ne $u -or $script:redoStack.Count -ne $r -or [bool]$script:dirty -ne $dt -or $script:selection.Count -ne $sl){throw "FAIL switching changed something (chart $c step $s)"}
    }
    $op=Pick @($pOps.Keys);try{& $pOps[$op]}catch{try{Cancel-PendingEdit}catch{}}
    $h=[Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash([byte[]](Get-DtxSafeSavePlan $script:file).Bytes))+"|$([bool]$script:dirty)|$($script:undoStack.Count)"
    if(-not $withToggle){$hashes[$s]=$h}elseif($hashes[$s] -cne $h){throw "FAIL chart $c step $s ($op): with switching the saved file / dirty / undo differs"}
    $steps++
   }
   $runs++
  }
 }
 Set-LaneModel $false
 Check ($toggles -gt 20) "property: $steps steps on 6 random charts, $toggles switches in between: after every step the saved bytes, the dirty flag and the undo count are the same as without switching"
}finally{Set-LaneModel $false;try{[IO.Directory]::Delete($tmp,$true)}catch{}}
Write-Host ("ALL PASSED: $fixed checks (CY / RD merged view: lane model, editing in the merged column, switching changes nothing, random edits with switching)") -ForegroundColor Green
