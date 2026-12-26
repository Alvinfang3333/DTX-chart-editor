# v0.7.9 patch 16: sound volume window (#VOLUMExx / #WAVVOLxx) and missing-file re-link. Executes the REAL helpers.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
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
$txt=[IO.File]::ReadAllText($source)
foreach($line in ($txt -split "`n")){
    if($line -match '^\$script:(regexWav|regexEvent|lanes|channels|channelAlias|displayChannels|wavChannelRegex|volLineRegex)='){Invoke-Expression $line.TrimEnd("`r")}
}
foreach($name in 'ConvertTo-WavVolume','Get-WavVolumeMap','Set-WavVolumeLine','Get-WavLaneLabel','Get-SoundVolumeRows','Get-ChartAudioIndex','Find-SoundCandidates',
    'Get-ChartRelativePath','Set-SoundRelinkCore','Invoke-SoundRelink','Test-PlainPcmWav','Get-DtxTempoMap','Next-WavId','Get-SoundFilePath','Sync-WavReferenceLines',
    'Move-WavIdOptions','Assert-SafeWavIdOptionMove','Assert-BgmReferenceEditable','Invoke-VolumeApply','Get-EditorSnapshot','Restore-EditorSnapshot','Get-SoundListSignature','Get-ActiveBgmId','Get-BgmNoteIds','Get-BgmProtectedWavIds','Assert-EditorSnapshotValid','MakeNote','Gcd',
    'Brush','Get-VolTicked','Get-EvenVolumes','Set-VolTickAll','Initialize-LoudnessType','New-VolText','New-VolRowUi','Get-VolCurrent','Read-VolBox','Set-VolPending','Update-VolRowLook','Update-VolSummary','Update-VolFilter','Build-VolRows','Set-VolStatus'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Log([string]$s){}
function Write-OperationHistory{}
function Add-AudioLibraryFile([string]$p){$script:audioLibrary[$p]=$p}
function Refresh-Sounds{};function Refresh-References{};function Draw-Chart{};function Clear-Selection{};function Stop-SoundPreview{}
function Test-PlaybackEditLocked{return $false}
function Get-BgmProtectedWavIds($ev){return @('ZZ')}
function UiSafe([scriptblock]$a){& $a}
function Resolve-ReferenceSource([string]$id){
    if(-not $script:sounds.ContainsKey($id)){return $null}
    if($script:sourcePaths.ContainsKey($id)){$b=[string]$script:sourcePaths[$id];if([IO.File]::Exists($b)){return [IO.Path]::GetFullPath($b)};return $null}
    return Get-SoundFilePath ([string]$script:sounds[$id])
}
$script:undoSaves=0;$script:undoDone=0
function Save-UndoState([string]$r){$script:undoSaves++;$script:undoReason=$r}
function Complete-UndoState{$script:undoDone++}
$status=[pscustomobject]@{Text=''}
$script:brushCache=@{}
$RefIdBox=[pscustomobject]@{Text=''};$RefPathBox=[pscustomobject]@{Text=''}
function N($bar,$ch,$id){[pscustomobject]@{Bar=$bar;Channel=$ch;Numer=0;Denom=1;Id=$id}}

$tmp=Join-Path ([IO.Path]::GetTempPath()) ('vol_'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
try{
 # ---- parsing ----
 Check ((ConvertTo-WavVolume '80') -eq 80 -and (ConvertTo-WavVolume '150') -eq 100 -and (ConvertTo-WavVolume '-5') -eq 0 -and (ConvertTo-WavVolume '0007') -eq 7 -and $null -eq (ConvertTo-WavVolume 'abc')) 'volume text: clamp 0-100, leading zeros, junk ignored'
 $script:lines=[string[]]@('#TITLE: t','#BPM: 120','#WAV01: kick.wav','#VOLUME01: 80','#WAV02: snare.wav','#WAVVOL02 50','#WAV03: gone.wav','#VOLUME01: 70','#00112: 01')
 $vm=Get-WavVolumeMap
 Check ($vm['01'] -eq 70 -and $vm['02'] -eq 50 -and -not $vm.ContainsKey('03')) 'reads #VOLUME and #WAVVOL; the last line wins (like DTXMania)'
 $script:events=New-Object System.Collections.ArrayList
 $tm=Get-DtxTempoMap
 Check ([math]::Abs($tm.Volumes['01']-0.7) -lt 1e-9 -and [math]::Abs($tm.Volumes['02']-0.5) -lt 1e-9) 'editor playback uses the same volumes (incl. #WAVVOL)'
 $script:lines=[string[]]@('#VOLUME05: 250')
 Check ((Get-DtxTempoMap).Volumes['05'] -eq 1.0) 'playback gain capped at 100 like DTXMania'
 # ---- writing ----
 $script:lines=[string[]]@('#TITLE: t','#WAV01: kick.wav','#VOLUME01: 80','#WAV02: snare.wav','#WAVVOL02 50','#WAV03: hat.wav','#VOLUME01: 70','#00112: 01')
 Set-WavVolumeLine '02' 30
 Check (($script:lines -join '|') -eq '#TITLE: t|#WAV01: kick.wav|#VOLUME01: 80|#WAV02: snare.wav|#WAVVOL02: 30|#WAV03: hat.wav|#VOLUME01: 70|#00112: 01') 'change keeps the chart own spelling and position'
 Set-WavVolumeLine '01' 100
 Check (-not (($script:lines -join '|') -match 'VOLUME01')) '100 = default: every line of that ID removed'
 Set-WavVolumeLine '03' 45
 Check ([array]::IndexOf($script:lines,'#VOLUME03: 45') -eq ([array]::IndexOf($script:lines,'#WAV03: hat.wav')+1)) 'new line goes right after its #WAV line'
 Set-WavVolumeLine '0Z' 10
 Check ([array]::IndexOf($script:lines,'#VOLUME0Z: 10') -lt [array]::IndexOf($script:lines,'#00112: 01') -and [array]::IndexOf($script:lines,'#VOLUME0Z: 10') -gt [array]::IndexOf($script:lines,'#WAV03: hat.wav')) 'ID without #WAV: placed in the header, before the note lines'
 # ---- ID moves / reuse ----
 $script:lines=[string[]]@('#WAV02: snare.wav','#WAVVOL02 50','#WAVPAN02 -20')
 Move-WavIdOptions '02' '07'
 Check ($script:lines -contains '#WAVVOL07 50' -and $script:lines -contains '#WAVPAN07 -20') 'renaming a WAV ID carries #WAVVOL / #WAVPAN too'
 $script:sounds=@{'01'='a.wav'};$script:events=New-Object System.Collections.ArrayList;$script:lines=[string[]]@('#WAV01: a.wav','#VOLUME02: 40')
 Check ((Next-WavId) -eq '03') 'a new reference never reuses an ID that still has a leftover #VOLUME line'
 Check ((Fn 'Remove-Reference').Contains('VOLUME|WAVVOL|PAN|WAVPAN') -and (Fn 'Remove-LibrarySound').Contains('VOLUME|WAVVOL|PAN|WAVPAN')) 'deleting a reference also drops its volume/pan lines'
 # ---- rows ----
 $song=Join-Path $tmp 'song';[void][IO.Directory]::CreateDirectory($song)
 $script:file=Join-Path $song 'chart.dtx';[IO.File]::WriteAllText($script:file,'')
 foreach($f in 'kick.wav','snare.wav','bgm.ogg'){[IO.File]::WriteAllBytes((Join-Path $song $f),[byte[]](1,2,3))}
 [void][IO.Directory]::CreateDirectory((Join-Path $song 'Sounds\deep'))
 [IO.File]::WriteAllBytes((Join-Path $song 'Sounds\deep\gone.wav'),[byte[]](1))
 [IO.File]::WriteAllBytes((Join-Path $song 'Sounds\gone.wav'),[byte[]](2))
 [IO.File]::WriteAllBytes((Join-Path $song 'Sounds\gone.ogg'),[byte[]](3))
 $script:sounds=@{'01'='kick.wav';'02'='snare.wav';'03'='gone.wav';'04'='unused.wav';'ZZ'='bgm.ogg'};$script:sourcePaths=@{};$script:audioLibrary=@{};$script:pendingSoundCopies=@{}
 $script:lines=[string[]]@('#WAV01: kick.wav','#WAV02: snare.wav','#VOLUME02: 60','#WAV03: gone.wav','#WAV04: unused.wav','#WAVZZ: bgm.ogg')
 $script:events=New-Object System.Collections.ArrayList
 foreach($n in (N 1 '13' '01'),(N 1 '13' '01'),(N 1 '12' '02'),(N 2 '18' '02'),(N 1 '11' '03'),(N 0 '01' 'ZZ'),(N 1 '11' 'AA'),(N 1 '03' '78'),(N 1 '54' '05')){[void]$script:events.Add($n)}
 $rows=@(Get-SoundVolumeRows)
 $ids=@($rows | ForEach-Object {$_.Id})
 Check (($ids -join ',') -eq '03,AA,01,02,ZZ') 'only Note-used sounds listed (BPM/movie channels and unused #WAV04 left out); missing ones on top'
 $r1=$rows | Where-Object {$_.Id -eq '01'};$r2=$rows | Where-Object {$_.Id -eq '02'};$r3=$rows | Where-Object {$_.Id -eq '03'};$ra=$rows | Where-Object {$_.Id -eq 'AA'};$rz=$rows | Where-Object {$_.Id -eq 'ZZ'}
 Check ($r1.State -eq 'OK' -and $r1.Count -eq 2 -and $r1.Lanes -eq 'BD' -and $r1.Volume -eq 100) 'row: state, note count, lane, default volume 100'
 Check ($r2.Volume -eq 60 -and $r2.Lanes -eq 'SN, HH') 'row: current volume from the DTX, shared lanes (open HH alias) listed'
 Check ($r3.State -eq 'Missing' -and $ra.State -eq 'NoDef' -and $rz.IsBgm) 'missing file / missing #WAV line / BGM detected'
 $idx=Get-ChartAudioIndex
 $c=@(Find-SoundCandidates 'gone.wav' $idx)
 Check ($c.Count -eq 3 -and $c[0].EndsWith('Sounds\gone.wav') -and $c[1].EndsWith('Sounds\deep\gone.wav') -and $c[2].EndsWith('gone.ogg')) 'folder search: same name (nearest first), then same name with another extension'
 Check ((Get-ChartRelativePath $c[0]) -eq 'Sounds\gone.wav' -and $null -eq (Get-ChartRelativePath $tmp)) 'relative path inside the chart folder only'
 # ---- re-link ----
 $script:undoSaves=0;$script:undoDone=0
 Invoke-SoundRelink @([pscustomobject]@{Id='03';Path=$c[0]}) 'relink'
 Check ($script:sounds['03'] -eq 'Sounds\gone.wav' -and $script:lines -contains '#WAV03: Sounds\gone.wav' -and $script:undoSaves -eq 1 -and $script:undoDone -eq 1 -and $script:events.Count -eq 9) 're-link: #WAV path updated, Notes untouched, one undo step'
 Check ((@(Get-SoundVolumeRows) | Where-Object {$_.Id -eq '03'}).State -eq 'OK') 're-linked sound no longer missing'
 Invoke-SoundRelink @([pscustomobject]@{Id='AA';Path=(Join-Path $song 'snare.wav')}) 'relink'
 Check ($script:lines -contains '#WAVAA: snare.wav') 're-link of an ID without #WAV creates the line'
 $script:bgmRefLocked=$true;$before=($script:lines -join '|');$blocked=$false
 try{Invoke-SoundRelink @([pscustomobject]@{Id='ZZ';Path=(Join-Path $song 'kick.wav')}) 'relink'}catch{$blocked=$true}
 Check ($blocked -and ($script:lines -join '|') -eq $before) 'BGM lock respected: locked BGM cannot be re-linked'
 $script:bgmRefLocked=$false
 $bad=$false;try{Set-SoundRelinkCore 'ZZ' (Join-Path $song 'x.mp3')}catch{$bad=$true}
 Check $bad 'BGM re-link refuses missing files / non WAV-OGG'
 # ---- apply + undo snapshot ----
 $script:edited=@{};$script:selectedWav='';$script:selectedRefId='';$script:pendingBgmId='ZZ';$script:dirty=$false
 $snap=Get-EditorSnapshot 'before'
 $script:volPending=@{'01'=40;'02'=100}
 function Build-VolRows([bool]$x){};function Set-VolStatus([string]$t){}
 $script:undoSaves=0
 [void](Invoke-VolumeApply)
 Check ($script:lines -contains '#VOLUME01: 40' -and -not (($script:lines -join '|') -match 'VOLUME02') -and $script:volPending.Count -eq 0 -and $script:dirty -and $script:undoSaves -eq 1) 'apply: all changes in one undo step, 100 removes the line'
 Restore-EditorSnapshot $snap
 Check (-not ($script:lines -contains '#VOLUME01: 40') -and ($script:lines -contains '#VOLUME02: 60')) 'undo snapshot restores the old volumes'
 # ---- WAV header check ----
 $pcm=Join-Path $tmp 'p.wav';$adp=Join-Path $tmp 'a.wav'
 function WavBytes([int]$tag){$ms=New-Object IO.MemoryStream;$bw=New-Object IO.BinaryWriter($ms);$bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF'));$bw.Write([int]36);$bw.Write([Text.Encoding]::ASCII.GetBytes('WAVE'));$bw.Write([Text.Encoding]::ASCII.GetBytes('LIST'));$bw.Write([int]4);$bw.Write([int]0);$bw.Write([Text.Encoding]::ASCII.GetBytes('fmt '));$bw.Write([int]16);$bw.Write([uint16]$tag);$bw.Write((New-Object byte[] 14));$bw.Flush();return $ms.ToArray()}
 [IO.File]::WriteAllBytes($pcm,(WavBytes 1));[IO.File]::WriteAllBytes($adp,(WavBytes 2))
 Check ((Test-PlainPcmWav $pcm) -and -not (Test-PlainPcmWav $adp) -and -not (Test-PlainPcmWav (Join-Path $song 'kick.wav'))) 'preview: plain PCM played directly, ADPCM/broken WAV decoded first'
 # ---- window UI (real WPF controls) ----
 $wx=[regex]::Match((Fn 'Show-SoundVolumeWindow'),"(?s)@'\r?\n(.*?)\r?\n'@").Groups[1].Value
 $win=[Windows.Markup.XamlReader]::Parse($wx)
 Check ($null -ne $win.FindName('RowsPanel') -and $null -ne $win.FindName('ApplyBtn') -and $null -ne $win.FindName('UseAllFound')) 'window XAML loads'
 Invoke-Expression (Fn 'Build-VolRows');Invoke-Expression (Fn 'Set-VolStatus')
 $script:volUi=[pscustomobject]@{Rows=@{}}
 foreach($n in 'HelpText','FilterBox','MissingOnly','UseAllFound','RescanBtn','Summary','RowsPanel','StatusText','RevertBtn','ApplyBtn','CloseBtn','TickAllBtn','TickNoneBtn','EvenBtn','SeqBtn'){$script:volUi | Add-Member -NotePropertyName $n -NotePropertyValue $win.FindName($n)}
 $script:sounds['03']='lost.wav';$script:sourcePaths.Remove('03');[IO.File]::WriteAllBytes((Join-Path $song 'Sounds\lost.wav'),[byte[]](1))
 $script:volPending=@{};$script:volIndex=$null;$script:volSync=$false;$script:volSel=@{}
 Build-VolRows $true
 Check ($script:volUi.RowsPanel.Children.Count -eq 5 -and $script:volUi.UseAllFound.IsEnabled -and -not $script:volUi.ApplyBtn.IsEnabled) 'rows built; a found file enables "use all found"'
 $u=$script:volUi.Rows['01']
 Set-VolPending '01' 35 'box'
 Check ([int]$u.Slider.Value -eq 35 -and $script:volPending['01'] -eq 35 -and $script:volUi.ApplyBtn.IsEnabled) 'typing a value moves the slider and marks the row as changed'
 $u.Slider.Value=60
 Set-VolPending '01' 100 'slider'
 Check ($script:volPending.Count -eq 0 -and $u.Box.Text -eq '100') 'back to the original value = no pending change'
 $script:volUi.MissingOnly.IsChecked=$true;Update-VolFilter
 Check ($script:volUi.Rows['01'].Border.Visibility -eq 'Collapsed' -and $script:volUi.Rows['03'].Border.Visibility -eq 'Visible') '"missing only" filter'
 $script:volUi.MissingOnly.IsChecked=$false;$script:volUi.FilterBox.Text='snare';Update-VolFilter
 Check ($script:volUi.Rows['02'].Border.Visibility -eq 'Visible' -and $script:volUi.Rows['ZZ'].Border.Visibility -eq 'Collapsed') 'search by file name'
 # ---- patch 17: tick / even out ----
 $script:volUi.FilterBox.Text='';Update-VolFilter
 Set-VolTickAll $true
 $tk=@(Get-VolTicked)
 Check (($tk -join ',') -eq '01,02,AA' -and -not $script:volUi.Rows['03'].Tick.IsEnabled -and $script:volUi.EvenBtn.IsEnabled) 'select all: every playable sound except BGM and missing ones'
 Set-VolTickAll $false
 Check (@(Get-VolTicked).Count -eq 0 -and -not $script:volUi.EvenBtn.IsEnabled) 'select none'
 $ev=Get-EvenVolumes @{'01'=-6.0;'02'=-12.0;'03'=-6.0206}
 Check ($ev['02'] -eq 100 -and $ev['01'] -eq 50 -and $ev['03'] -eq 50) 'even out: quietest stays 100, 6 dB louder -> 50'
 $ev=Get-EvenVolumes @{'A'=0.0;'B'=-60.0}
 Check ($ev['A'] -eq 1 -and $ev['B'] -eq 100) 'even out never goes below 1'
 # real loudness measurement (C# helper) on generated WAVs
 Initialize-LoudnessType
 function SineWav([string]$p,[double]$amp,[int]$bits){
  $rate=22050;$n=$rate;$ch=2;$bps=$bits/8
  $ms=New-Object IO.MemoryStream;$bw=New-Object IO.BinaryWriter($ms)
  $bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF'));$bw.Write([int](36+$n*$ch*$bps));$bw.Write([Text.Encoding]::ASCII.GetBytes('WAVE'))
  $bw.Write([Text.Encoding]::ASCII.GetBytes('fmt '));$bw.Write([int]16);$bw.Write([uint16]$(if($bits -eq 32){3}else{1}));$bw.Write([uint16]$ch);$bw.Write([int]$rate);$bw.Write([int]($rate*$ch*$bps));$bw.Write([uint16]($ch*$bps));$bw.Write([uint16]$bits)
  $bw.Write([Text.Encoding]::ASCII.GetBytes('data'));$bw.Write([int]($n*$ch*$bps))
  for($i=0;$i -lt $n;$i++){
   $env=$(if($i -lt $rate/4){1.0}else{0.1})
   $v=$amp*$env*[math]::Sin(2*[math]::PI*440*$i/$rate)
   for($c=0;$c -lt $ch;$c++){if($bits -eq 32){$bw.Write([single]$v)}else{$bw.Write([int16][math]::Round($v*32767))}}
  }
  $bw.Flush();[IO.File]::WriteAllBytes($p,$ms.ToArray())
 }
 $w1=Join-Path $tmp 'loud.wav';$w2=Join-Path $tmp 'quiet.wav';$w3=Join-Path $tmp 'float.wav'
 SineWav $w1 0.5 16;SineWav $w2 0.25 16;SineWav $w3 0.25 32
 $d1=[DtxLoudness]::MaxWindowRmsDb($w1,0.05);$d2=[DtxLoudness]::MaxWindowRmsDb($w2,0.05);$d3=[DtxLoudness]::MaxWindowRmsDb($w3,0.05)
 Check ([math]::Abs($d1-(20*[math]::Log10(0.5/[math]::Sqrt(2))))-lt 0.2 -and [math]::Abs(($d1-$d2)-6.02) -lt 0.1 -and [math]::Abs($d2-$d3) -lt 0.1) 'loudness: attack window measured (not the quiet tail), 16-bit and float WAV agree'
 Check ([DtxLoudness]::MaxWindowRmsDb((Join-Path $song 'kick.wav'),0.05) -le -199) 'unreadable file -> no measurement (skipped, not guessed)'
 # ---- XML import -> automatic BGM alignment offer ----
 Invoke-Expression (Fn 'Find-DrumStemNear')
 function Get-ActiveBgmId{return 'ZZ'}
 $big=New-Object byte[] 1200000
 [IO.File]::WriteAllBytes((Join-Path $song 'song-drums.wav'),$big)
 [IO.File]::WriteAllBytes((Join-Path $song 'drum_kick.wav'),[byte[]](1,2,3))
 [IO.File]::WriteAllBytes((Join-Path $song 'song-other.wav'),$big)
 $script:sounds['ZZ']='bgm.ogg';$script:sourcePaths.Remove('ZZ')
 $ds=Find-DrumStemNear
 Check ($ds -and $ds.EndsWith('song-drums.wav')) 'drum stem found beside the chart (one-shot drum samples and other stems ignored)'
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
$imp=Fn 'Invoke-MusicXmlImport';$off=Fn 'Invoke-XmlAlignOffer'
Check ($imp.Contains('Start-XmlAutoAlign') -and (Fn 'Complete-XmlAutoAlign').Contains('Invoke-AutoAlignFallback') -and (Fn 'Invoke-AutoAlignFallback').Contains('Invoke-XmlAlignOffer') -and $off.Contains("'YesNo'") -and $off.Contains('Commit-EditorSave') -and $off.Contains('saveCommitted') -and $off.Contains('Show-BpmDiagWindow ([string]$drums)') -and (Fn 'Show-BpmDiagWindow').Contains('DrumsBox.Text=$prefillDrums')) 'after XML import: automatic alignment first; when it is not sure, the old offer asks, saves first and opens diagnosis with the drum stem filled in'
Check ($txt.Contains('x:Name="VolumeBtn"') -and $txt.Contains('$VolumeBtn.Add_Click({UiSafe {Show-SoundVolumeWindow}})') -and $txt.Contains('$soundList,$VolumeBtn)) {')) 'button wired, disabled during playback'
Check ((Fn 'Invoke-TrimFinish').Contains('Invoke-TrimVolumeOffer') -and (Fn 'Invoke-TrimVolumeOffer').Contains('Show-SoundVolumeWindow') -and (Fn 'Step-VolSequence').Contains('Get-VolCurrent')) 'after finish-trim: offer the volume window; in-turn preview uses the unapplied values'
Check ((Fn 'Show-SoundVolumeWindow').Contains('Test-PlaybackEditLocked') -and (Fn 'Confirm-VolClose').Contains('YesNoCancel')) 'window refuses to open while playing; unapplied changes are asked about on close'
$leave=Fn 'Confirm-SaveBeforeLeave'
Check ($leave.Contains("'YesNoCancel'") -and $leave.Contains('Commit-EditorSave') -and $leave.Contains('saveCommitted') -and (Fn 'Confirm-DiscardUnsaved').Contains('Confirm-SaveBeforeLeave') -and ($txt.Contains("if(-not (Confirm-SaveBeforeLeave '關閉編輯器')){`$e.Cancel=`$true}") -or $txt.Contains("if(-not (Confirm-SaveBeforeLeave (T '關閉編輯器'))){`$e.Cancel=`$true}"))) 'closing / opening / new file with unsaved edits offers Save first (failed or cancelled save keeps the editor open)'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}
