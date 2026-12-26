# Random editing on random charts with the REAL editor functions, then: would the saved file hold exactly what is on screen?
# The saved bytes are read back by a separate small parser in this file (not by the editor's own code). No window; temp files only.
# -Seed / -Charts / -Steps: longer runs.  -Report: list every problem instead of stopping at the first one.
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
try{
 $script:rnd=New-Object Random 1
 # paste: triplets and 1/32 notes keep their distances; two close notes do not fall on one place
 $null=Open-Text @('#00112: 020202','#00113: 0202000000000000000000000000000000000000000000000000000000000000')
 Clear-Selection;foreach($n in $script:events){[void]$script:selection.Add($n)};Copy-Selection;$script:pasteCursor=@{Bar=4;Slot=0;Lane=1};Paste-Selection
 $n=Get-FileNotes;foreach($k in '004|12|0|02','004|12|230400|02','004|12|460800|02','004|13|0|02','004|13|21600|02'){Check ($n[$k] -eq 1) "pasted note exactly at $k"}
 Check ($n.Count -eq 10) 'paste: five notes became ten'
 # v0.9.2 box-select drag across lanes: open hi-hat (18) moved two lanes right becomes snare (12); the old snare note in that range is replaced; undo restores; save matches the screen
 $null=Open-Text @('#00118: 0303','#00112: 01','#00111: 0002','#00113: 0A')
 Clear-Selection;foreach($n in @($script:events|Where-Object {$_.Channel -eq '18'})){[void]$script:selection.Add($n)}
 $before=Get-StateSig;$u0=$script:undoStack.Count
 Check ((Get-DragLaneDelta 85.0 40.0 $script:selection) -eq 2 -and (Get-DragLaneDelta 39.0 40.0 $script:selection) -eq 0 -and (Get-DragLaneDelta (-39.0) 40.0 $script:selection) -eq 0) 'lane drag: needs one whole lane width, then counts whole lanes'
 Check ([string]$script:channels[$script:drumLaneMax] -eq '19' -and $script:drumLaneMax -eq 9 -and (Get-DragLaneDelta (-400.0) 40.0 $script:selection) -eq -1 -and (Get-DragLaneDelta 4000.0 40.0 $script:selection) -eq 8) 'lane drag: clamped at LC and RD (v0.9.5 ride lane), never into BGM / 伴奏'
 Move-SelectionExact $null 2
 $n=Get-FileNotes
 Check ($n['001|12|0|03'] -eq 1 -and $n['001|12|345600|03'] -eq 1 -and -not $n.ContainsKey('001|12|0|01') -and @($n.Keys|Where-Object {$_ -like '*|18|*'}).Count -eq 0) 'lane drag: open HH notes land on SN as SN notes and replace the SN note in that range'
 Check ($n['001|11|345600|02'] -eq 1 -and $n['001|13|0|0A'] -eq 1 -and $script:undoStack.Count -eq $u0+1 -and (Test-Save 'lane drag')) 'lane drag: other lanes untouched, one undo step, save = screen'
 Undo-LastEdit
 Check ((Get-StateSig) -eq $before -and (Test-Save 'undo lane drag')) 'lane drag: Ctrl+Z brings back the open HH notes and the snare note exactly'
 Clear-Selection;foreach($n in @($script:events|Where-Object {$_.Channel -eq '18'})){[void]$script:selection.Add($n)}
 Move-SelectionExact $null 0
 Check ((Get-StateSig) -eq $before) 'no lane change and no vertical change: nothing happens'
 $bgmSel=New-Object System.Collections.ArrayList;[void]$bgmSel.Add((MakeNote 1 '01' 0 1 'ZZ'));[void]$bgmSel.Add((MakeNote 1 '13' 0 1 '05'))
 Check ((Get-DragLaneDelta 200.0 40.0 $bgmSel) -eq 0) 'a selection with a BGM note never moves sideways'
 # v0.9.5 ride lane: 19 has its own RD lane (right of CY 16). Old charts save back unchanged; RD notes are written on 19;
 # moving a sound's notes CY <-> RD keeps every note (a taken place stays put), is one undo step and saves what is shown.
 $p=Open-Text @('#00116: 0A000A00','#00119: 00001B00','#00218: 01','#00319: 1B1B')
 Check ((Get-LaneIndex '19') -eq 9 -and (Get-LaneIndex '16') -eq 8 -and $script:laneCount -eq 12) 'ride lane: 19 = RD (lane 9), 16 = CY (lane 8)'
 Check ([Convert]::ToBase64String((Get-DtxSafeSavePlan $p).Bytes) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($p))) 'ride lane: an old chart with CY + ride notes saves back byte for byte when nothing was edited'
 $script:gridSlots=16;$script:beatGrid=$false;$script:selectedWav='1B';$u0=$script:undoStack.Count
 Set-Note 4 '19' 4 $false;$n=Get-FileNotes
 Check ($n['004|19|172800|1B'] -eq 1 -and $n['001|16|0|0A'] -eq 1 -and $script:undoStack.Count -eq $u0+1 -and (Test-Save 'place on RD')) 'ride lane: a note placed on the RD lane is saved on channel 19; CY untouched'
 function Confirm-SoundChannelMove([string]$m){$script:moveAsk=$m;$true}
 $before=Get-StateSig;$u0=$script:undoStack.Count
 Move-SoundNotesToChannel '0A' '16' '19';$n=Get-FileNotes
 Check ($n['001|19|0|0A'] -eq 1 -and $n['001|16|345600|0A'] -eq 1 -and $n['001|19|345600|1B'] -eq 1 -and -not $n.ContainsKey('001|16|0|0A') -and $script:undoStack.Count -eq $u0+1 -and (Test-Save 'move CY to RD')) 'CY -> RD: free places move, a taken place stays on CY, nothing lost, one undo step'
 Check ($script:moveAsk.Contains('1') -and $script:moveAsk.Contains('Ctrl+Z')) 'CY -> RD: the question says how many stay and that Ctrl+Z undoes it'
 Undo-LastEdit;Check ((Get-StateSig) -eq $before -and (Test-Save 'undo CY to RD')) 'CY -> RD: Ctrl+Z gives the chart back exactly'
 $script:prompts.Clear();$sig=Get-StateSig;Move-SoundNotesToChannel '1B' '19' '16'
 $n=Get-FileNotes;Check ($n['001|19|345600|1B'] -eq 1 -and $n['001|16|345600|0A'] -eq 1 -and $n['003|16|0|1B'] -eq 1 -and $n['003|16|345600|1B'] -eq 1 -and $n['004|16|172800|1B'] -eq 1 -and -not $n.ContainsKey('003|19|0|1B') -and (Test-Save 'move RD to CY')) 'RD -> CY: the notes move back; the one whose CY place is taken stays on RD'
 Undo-LastEdit;Undo-LastEdit;$null=Open-Text @('#00116: 0A','#00119: 1B');$script:prompts.Clear();$sig=Get-StateSig;Move-SoundNotesToChannel '1B' '19' '16'
 Check ((Get-StateSig) -eq $sig -and $script:prompts.Count -eq 1 -and $script:prompts[0].Contains('1')) 'nothing can move (every place taken): a message, no change'
 $null=Open-Text @('#00116: 0A00','#00113: 01')
 Clear-Selection;foreach($x in @($script:events|Where-Object {$_.Channel -eq '16'})){[void]$script:selection.Add($x)}
 Check ((Get-DragLaneDelta 45.0 40.0 $script:selection) -eq 1 -and (Get-DragLaneDelta 400.0 40.0 $script:selection) -eq 1) 'CY notes can be dragged one lane right onto RD, never further (BGM / 伴奏)'
 Move-SelectionExact $null 1;$n=Get-FileNotes
 Check ($n['001|19|0|0A'] -eq 1 -and -not $n.ContainsKey('001|16|0|0A') -and $n['001|13|0|01'] -eq 1 -and (Test-Save 'drag CY to RD')) 'a CY note dragged onto RD becomes a channel 19 note'
 # two notes at one place (two lines for one lane): another edit in that bar can be saved and keeps both
 $null=Open-Text @('#00212: 01000000','#00212: 02000000','#00212: 00000100');$hit=@($script:events|Where-Object {$_.Numer -eq 1 -and $_.Denom -eq 2})[0]
 Save-UndoState 'x';Remove-HitNoteData $hit;$script:dirty=$true;Complete-UndoState;$n=Get-FileNotes;Check ($n.Count -eq 2 -and $n['002|12|0|01'] -eq 1 -and $n['002|12|0|02'] -eq 1) 'both notes at one place are saved, only the deleted one is gone'
 # fractions that do not fit in one line
 $null=Open-Text @('#00312: 01');foreach($d in 125,81,49,64){[void]$script:events.Add((MakeNote 3 '12' 1 $d '02'))};$script:edited['003_12']=$true;Check ((Get-FileNotes).Count -eq 5) 'odd fractions are written on several lines'
 # 02 is a bar length, also when it looks like note data
 $null=Open-Text @('#00102: 10','#00112: 01');Check (@($script:events|Where-Object {$_.Channel -eq '02'}).Count -eq 0 -and (Test-Save 'bar length 10')) 'a bar length is not read as notes'
 # a label after the sound name
 $p=Open-Text @('#WAV0B: s02.wav	;Snare label','#00112: 0B');Check ($script:sounds['0B'] -eq 's02.wav') 'a label is not part of the file name'
 $script:dirty=$true;Commit-EditorSave $p 'save';Check ([IO.File]::ReadAllText($p).Contains("#WAV0B: s02.wav`t;Snare label")) 'the label is still there after a save'
 $script:selectedRefId='0B';$RefIdBox.Text='0C';$RefPathBox.Text='s02.wav';Apply-ReferenceEdit;Check (@((Get-DtxSafeSavePlan $p).ExportLines) -contains "#WAV0C: s02.wav`t;Snare label") 'and after a new ID'
 # damaged line on a shared-lane channel
 foreach($ch in '12','18','19','1C'){Check ((Get-Fail {Open-Text @("#001$ch`: 01020")}) -ne '') "a damaged line on channel $ch stops the opening"}
 # the check itself: every kind of damage stops the save
 $p=Open-Text @('#00102: 0.75','#00112: 01000200','#BGMADJUST: -5');$sig=[IO.File]::ReadAllText($p)
 $plan=Get-DtxSafeSavePlan $p;$ex=[string[]]$plan.ExportLines;$nm=$plan.NewSounds;$by=$plan.Bytes
 Check ((Get-Fail {Assert-DtxExportLinesComplete $ex $nm $by}) -eq '') 'a correct output passes'
 foreach($d in @('#WAV02: s02.wav','#WAV02: other.wav','sound file'),@('#00102: 0.75','#00102: 0.5','bar length'),@('#BPM: 120','#BPM: 121','BPM'),@('#BGMADJUST: -5','#BGMADJUST: 5','BGM offset'),@('#TITLE: t','#TITLE: u','title')){
  $bad2=[string[]]@($ex|ForEach-Object {if($_ -eq $d[0]){$d[1]}else{$_}});Check (($bad2 -join '') -cne ($ex -join '') -and (Get-Fail {Assert-DtxExportLinesComplete $bad2 $nm $by}) -ne '') "a changed $($d[2]) is found"
  $bad3=[string[]]@($ex|Where-Object {$_ -ne $d[0]});Check ((Get-Fail {Assert-DtxExportLinesComplete $bad3 $nm $by}) -ne '') "a lost $($d[2]) is found"}
 $b4=[byte[]]$by.Clone();$b4[$b4.Length-1]=[byte][char]'9';Check ((Get-Fail {Assert-DtxExportLinesComplete $ex $nm $b4}) -ne '') 'a wrong byte is found'
 # a missed mark: the message names the note; nothing is written; the edits are kept, also over a restart
 $hit=@($script:events|Where-Object {$_.Id -eq '02'})[0];[void]$script:events.Remove($hit);$script:dirty=$true
 $m=Get-Fail {Commit-EditorSave $p 'save'};Check ($m.Contains('001 [12] 1/2 WAV02 +1')) "the message names the note: $m"
 Check ([IO.File]::ReadAllText($p) -ceq $sig) 'the file is unchanged after a refused save';Check ([IO.File]::Exists((Get-RecoveryFile)) -and $m.Contains('復原')) 'a refused save keeps the edits in the recovery file'
 $script:file=$null;$script:dirty=$false;[FuzzBox]::Answer='Yes';Show-RecoveryOffer;Check ($script:events.Count -eq 1 -and $script:dirty) 'next start: the edits are back'
 Check ([FuzzBox]::Last.Contains('上次存檔沒有成功')) 'the offer says why';Check ([IO.File]::Exists((Get-RecoveryFile))) 'the recovery file stays until the edits are saved'
 $p2=Join-Path $tmp 'another.dtx';Remove-RecoveryFile @($p2);Check ([IO.File]::Exists((Get-RecoveryFile))) 'saving another song does not touch it'
 Commit-EditorSave $p 'save';Check (-not [IO.File]::Exists((Get-RecoveryFile)) -and (Read-Saved ([IO.File]::ReadAllBytes($p))).Notes.Count -eq 1) 'after the save the file is right and the recovery file is gone'
 # missing sound files: warn, then save with the references unchanged; cancel writes nothing
 $p=Open-Text @("#WAV0M: lost.ogg`t;Crash",'#WAV0N: bad<name>.wav','#00112: 0M0N0101');$sig=[IO.File]::ReadAllText($p);$plan=Get-DtxSafeSavePlan $p
 Check ((@($plan.Missing|ForEach-Object {$_.Id}) -join ',') -eq '0M,0N' -and @($plan.Assets|Where-Object {$_.Name -match 'lost|bad'}).Count -eq 0) 'the plan lists the two missing sounds and copies nothing for them'
 $hit=@($script:events|Where-Object {$_.Id -eq '01'})[0];Save-UndoState 'x';Remove-HitNoteData $hit;$script:dirty=$true;Complete-UndoState
 foreach($a in 1,-1){$script:missAnswer=$a;Commit-EditorSave $p 'save';Check ([IO.File]::ReadAllText($p) -ceq $sig -and $script:dirty -and -not $script:saveCommitted) "cancel ($a) writes nothing and keeps the edit"}
 Check ($script:missText.Contains('WAV0M  lost.ogg') -and $script:missText.Contains('WAV0N  bad<name>.wav') -and -not $script:missText.Contains('WAV01')) 'the warning names the missing sounds only'
 $script:missAnswer=0;Commit-EditorSave $p 'save';$f=Read-Saved ([IO.File]::ReadAllBytes($p));$x=[IO.File]::ReadAllText($p)
 Check ($script:saveCommitted -and -not $script:dirty -and $x.Contains("#WAV0M: lost.ogg`t;Crash") -and $x.Contains('#WAV0N: bad<name>.wav')) 'save anyway: the references are unchanged'
 Check ($f.Notes.Count -eq 3 -and $f.Notes['001|12|0|0M'] -eq 1 -and $f.Notes['001|12|172800|0N'] -eq 1) 'and the notes are right'
 $script:missText=$null;$p=Open-Text @('#00112: 01');$script:dirty=$true;Commit-EditorSave $p 'save';Check ($null -eq $script:missText) 'no warning when every file is there'
 # a copied sound must not take the name of a missing one (also not with another extension)
 $q=Join-Path $tmp 'elsewhere';[void][IO.Directory]::CreateDirectory($q);[IO.File]::WriteAllText((Join-Path $q 'lost.wav'),'another sound')
 $p=Open-Text @('#WAV0M: lost.ogg','#00112: 0M01');$script:sounds['01']='lost.wav';$script:sourcePaths['01']=(Join-Path $q 'lost.wav');$plan=Get-DtxSafeSavePlan $p
 Check ($plan.NewSounds['0M'] -eq 'lost.ogg' -and $plan.NewSounds['01'] -eq 'lost_import01.wav') 'a copied file gets another name than the missing sound'
 # the chosen file is gone, but a different one with the same name lies in the folder: still refused
 $p=Open-Text @('#00112: 01');$script:sourcePaths['01']=(Join-Path $q 's01.wav');Check ((Get-Fail {Get-DtxSafeSavePlan $p}) -ne '') 'a reference is never swapped to a different file with the same name'
 $undoStack.Clear();$redoStack.Clear()
 for($c=0;$c -lt $Charts;$c++){
  $script:rnd=New-Object Random ($Seed*1000+$c);$enc=$(if($c%2){[Text.Encoding]::GetEncoding(932)}else{New-Object Text.UTF8Encoding($true)});$nl=$(if($c%3){"`r`n"}else{"`n"})
  $path=Join-Path $tmp "c$c.dtx";$ls=@(New-Chart);if($c%2){$ls[1]='#TITLE: '+[char]0x30C6+[char]0x30B9+[char]0x30C8};[IO.File]::WriteAllText($path,($ls -join $nl),$enc)
  Read-Dtx $path;$trail=@("seed $Seed chart $c");if(-not (Test-Save 'open')){continue}
  for($s=0;$s -lt $Steps;$s++){
   $op=$(if($Only -and $script:rnd.Next(3)){$Only}else{Pick @($ops.Keys)});$count[$op]=1+[int]$count[$op];$trail=@($trail)+$op
   $before=Get-StateSig;$u0=$script:undoStack.Count;$prompts.Clear();$script:checkShape=$false;$script:mustKeep=-1;$err=$null
   try{& $ops[$op]}catch{$err=[string]$_.Exception.Message;$refused["$op : $err"]=1+[int]$refused["$op : $err"];try{Cancel-PendingEdit}catch{Problem "rollback failed after $op" ([string]$_)}}
   foreach($q in $prompts){$refused["$op (message) : $q"]=1+[int]$refused["$op (message) : $q"]}
   if($null -ne $script:pendingEdit){Problem "edit left open after $op" '';break}
   $checks++;if($err -and $op -notin 'undo' -and (Get-StateSig) -cne $before){Problem "refused $op still changed the chart" $err;break}
   if(-not $err -and $script:checkShape -and -not $prompts.Count){
    $t0=($script:shape|Measure-Object T -Minimum).Minimum;$p0=[double]::PositiveInfinity;foreach($n in $script:selection){$p0=[math]::Min($p0,[double]$n.Bar+$n.Numer/$n.Denom)}
    $a=(@($script:shape|ForEach-Object {'{0:0.00000}|{1}|{2}' -f ($_.T-$t0),$_.C,$_.I}|Sort-Object) -join ' ');$b=(@($script:selection|ForEach-Object {'{0:0.00000}|{1}|{2}' -f ([double]$_.Bar+$_.Numer/$_.Denom-$p0),$_.Channel,$_.Id}|Sort-Object) -join ' ')
    if($a -cne $b){Problem 'pasted notes are not where they were copied from' "$(($a -split ' ')[0..4] -join ' ') => $(($b -split ' ')[0..4] -join ' ')";break}}
   if(-not (Test-Save $op)){break}
   if($op -notin 'undo','redo','cutpaste' -and -not $err -and $script:undoStack.Count -gt 0 -and $script:rnd.Next(4) -eq 0){
    $after=Get-StateSig;if($after -cne $before){Undo-LastEdit;if((Get-StateSig) -cne $before){Problem "undo of $op does not give the chart back" '';break};if(-not (Test-Save "undo of $op")){break};Redo-LastEdit;if((Get-StateSig) -cne $after){Problem "redo of $op differs" '';break};if(-not (Test-Save "redo of $op")){break}}}
   if($script:rnd.Next(12) -eq 0){
    $scr=Get-Screen;$ts=Get-TempoSig;if($script:rnd.Next(3) -eq 0){$nd=Join-Path $tmp ('as'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($nd);$path=Join-Path $nd 'saved as.dtx';$trail=@($trail)+'SAVE AS'};$snd=@{};foreach($k in $script:sounds.Keys){$sp0=Resolve-ReferenceSource $k;$snd[$k]=$(if($sp0){Get-FileSha256 $sp0}else{'MISSING '+$script:sounds[$k]})};Commit-EditorSave $path 'save';if($script:dirty){Problem 'save did not finish' '';break};$d=@(Get-Diff $scr (Read-Saved ([IO.File]::ReadAllBytes($path))).Notes);if($d.Count){Problem 'file on disk differs' ($d[0]);break}
    Read-Dtx $path;$trail=@($trail)+'SAVE+OPEN';$d=@(Get-Diff $scr (Get-Screen));if($d.Count){Problem 'opened again: notes differ' ($d[0]);break};$ws=@(foreach($k in @(@($snd.Keys)+@($script:sounds.Keys)|Sort-Object -Unique)){$p=Resolve-ReferenceSource $k;if($(if($p){Get-FileSha256 $p}else{'MISSING '+$script:sounds[$k]}) -ne [string]$snd[$k]){$k}});if($ws.Count){Problem 'opened again: another sound file' ($ws -join ' ');break};if((Get-TempoSig) -cne $ts){Problem 'opened again: BPM / bar length / BGM offset differ' "$ts => $(Get-TempoSig)";break}}
   elseif($script:rnd.Next(25) -eq 0 -and $script:dirty){
    $scr=Get-Screen;[void](Write-RecoveryFile 'test');$rec=Read-RecoveryState (Get-RecoveryFile);Read-Dtx $rec.File;Restore-EditorSnapshot $rec.State;Sync-EditedMarks;$script:dirty=$true;$trail=@($trail)+'RECOVERED';$d=@(Get-Diff $scr (Get-Screen));if($d.Count){Problem 'recovered notes differ' ($d[0]);break};if(-not (Test-Save 'recovery')){break}}
  }
 }
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
if($Report){"seed $Seed : $checks steps, $Charts charts, $([int]$sw.Elapsed.TotalSeconds) s, problems $($bad.Count)";$bad|Group-Object {$_.Kind+' :: '+($_.Text -replace '[0-9A-F]{3}\|[^ ]+','#' -replace '\d+','#')}|Sort-Object Count -Descending|ForEach-Object {"$($_.Count) x $($_.Group[0].Kind) :: $($_.Group[0].Text)`n     $($_.Group[0].Trail)"};'--- refused by the editor';$refused.Keys|ForEach-Object {"$($refused[$_]) x $_"};'--- steps: '+(@($count.Keys|Sort-Object|ForEach-Object {"$_ $($count[$_])"}) -join ', ')}
elseif($bad.Count){exit 1}else{Write-Host ("ALL PASSED: $($checks+$fixed) checks ($fixed fixed cases; random edits on $Charts charts, every step compared with the saved file)") -ForegroundColor Green}
