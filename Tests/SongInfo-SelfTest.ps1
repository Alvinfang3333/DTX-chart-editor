# v0.9.5 song info: #ARTIST field, header block at the top (#TITLE #ARTIST #PREVIEW #PREIMAGE #BPM #DLEVEL), set.def labels kept.
# Runs the REAL functions from DTXChartEditor.ps1 on temporary copies only.
param([switch]$Pause)
$ErrorActionPreference='Stop'
function T([string]$s){$s}
function Log([string]$s){}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$src=[IO.File]::ReadAllText($source,[Text.Encoding]::UTF8)
foreach($n in 'Get-SongHeaderPattern','Set-SongHeaderLines','Get-SongHeaderLineValue','Test-ChartTextFits','Apply-SongMetaToHeader','Get-SetDefLabels','Read-SetDefLines','Write-SetDef','Get-HeaderValue','Copy-SongAsset','Find-SetDefSlot','Read-SetDefText','Test-SongHeaderLine','Test-DtxBodyLine','Get-SongHeaderEndIndex','Repair-SongHeaderPlacement','Sync-WavReferenceLines'){Invoke-Expression (Fn $n)}
function Get-FileSha256([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash}
$script:songHeaderOrder=@('TITLE','ARTIST','PREVIEW','PREIMAGE','BPM','DLEVEL')
$script:setDefLabels=@('BASIC','ADVANCED','EXTREME','MASTER','ULTIMATE')
$script:editorCreatorLine='; Created by DTX Chart Editor v0.9.5'
$script:regexWav=[regex]'(?i)^\s*#WAV(?<id>[0-9A-Z]{2})\s*[:\s]\s*(?<path>.*?)(?<note>\s*;.*)?$'
$status=[pscustomobject]@{Text=''}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dtx_songinfo_'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tmp)
try{
# ---- header block
$script:lines=[string[]]@('#TITLE: a','#ARTIST: ','#BPM: 120','#DLEVEL: 1','#WAV01: k.wav','#00113: 01')
Set-SongHeaderLines @{TITLE='a';ARTIST='Band A';PREVIEW='pre.mp3';PREIMAGE='pre.jpg';DLEVEL='70'}
Check (($script:lines[0..5] -join '|') -eq '#TITLE: a|#ARTIST: Band A|#PREVIEW: pre.mp3|#PREIMAGE: pre.jpg|#BPM: 120|#DLEVEL: 70') 'editor chart: TITLE ARTIST PREVIEW PREIMAGE BPM DLEVEL in this order at the top'
$dtxc=[string[]]@('; Created by DTXCreator 024','','#TITLE: t','#BPM: 138','#DLEVEL: 70','','#WAV01: a.wav','#00113: 01','','#DTXC_CHIPPALETTE: ')
$script:lines=$dtxc;Set-SongHeaderLines @{PREVIEW='p.ogg';PREIMAGE='p.png';ARTIST='X'}
Check (($script:lines -join '|') -eq '; Created by DTXCreator 024||#TITLE: t|#ARTIST: X|#PREVIEW: p.ogg|#PREIMAGE: p.png|#BPM: 138|#DLEVEL: 70||#WAV01: a.wav|#00113: 01||#DTXC_CHIPPALETTE: ') 'DTXCreator chart: missing lines go into the top block, not after the #DTXC lines at the end (the old bug)'
$script:lines=$dtxc;Set-SongHeaderLines @{}
Check (($script:lines -join '|') -eq ($dtxc -join '|')) 'nothing given: chart unchanged'
$script:lines=[string[]]@('#TITLE: t','#ARTIST: ','#BPM: 1');Set-SongHeaderLines @{ARTIST=''}
Check (($script:lines -join '|') -eq '#TITLE: t|#ARTIST: |#BPM: 1') 'empty artist with an existing empty line: left alone'
$script:lines=[string[]]@('#TITLE: t','#BPM: 1');Set-SongHeaderLines @{ARTIST='';PREVIEW=''}
Check (($script:lines -join '|') -eq '#TITLE: t|#BPM: 1') 'empty field: no empty header line added'
$script:lines=[string[]]@('#TITLE: t','#ARTIST: Old','#BPM: 1');Set-SongHeaderLines @{ARTIST=''}
Check (($script:lines -join '|') -eq '#TITLE: t|#BPM: 1') 'artist cleared by the user: line removed'
$script:lines=[string[]]@('#TITLE: t','#BPM: 1','#WAV01: a.wav','#00113: 01','#PREIMAGE: old.png','#ARTIST: A','#ARTIST: B')
Set-SongHeaderLines @{PREIMAGE='old.png';ARTIST='A'}
Check (($script:lines -join '|') -eq '#TITLE: t|#ARTIST: A|#PREIMAGE: old.png|#BPM: 1|#WAV01: a.wav|#00113: 01') 'lines left after the notes by older versions move up; no duplicates'
$script:lines=[string[]]@('#title x','#BPM01: 150','#BPM: 100','#ARTIST:  a ');Set-SongHeaderLines @{TITLE='y';ARTIST='b'}
Check (($script:lines -join '|') -eq '#TITLE: y|#BPM01: 150|#BPM: 100|#ARTIST: b') 'existing lines updated in place (any spelling); #BPM01 is not #BPM'
$script:lines=[string[]]@('#WAV01: a.wav','#00113: 01');Set-SongHeaderLines @{TITLE='無';ARTIST='某人'}
Check (($script:lines -join '|') -eq '#TITLE: 無|#ARTIST: 某人|#WAV01: a.wav|#00113: 01') 'chart without header lines: block goes before the first header line'
# ---- encoding check
$script:encoding=[Text.Encoding]::GetEncoding(932)
Check (-not (Test-ChartTextFits '한국어') -and (Test-ChartTextFits 'ロック Band')) 'Shift-JIS chart: Korean text flagged before saving'
$script:encoding=New-Object Text.UTF8Encoding($false)
Check (Test-ChartTextFits '한국어 樂團 ロック') 'UTF-8 chart: CJK text fine'
# ---- Apply at save: files copied, plain names; a missing file keeps the existing line
$song=Join-Path $tmp 'song';$else=Join-Path $tmp '其他 地方';[void][IO.Directory]::CreateDirectory($song);[void][IO.Directory]::CreateDirectory($else)
[IO.File]::WriteAllText((Join-Path $else '封面 圖.png'),'png');[IO.File]::WriteAllText((Join-Path $else '預覽.ogg'),'ogg')
$script:lines=[string[]]@('#TITLE: a','#BPM: 1','#00113: 01')
$script:songMeta=@{Title='a';Artist='某人';DLevel='';PreImage=(Join-Path $else '封面 圖.png');Preview=(Join-Path $else '預覽.ogg')}
Apply-SongMetaToHeader $song
Check (($script:lines -join '|') -eq '#TITLE: a|#ARTIST: 某人|#PREVIEW: 預覽.ogg|#PREIMAGE: 封面 圖.png|#BPM: 1|#00113: 01' -and [IO.File]::Exists((Join-Path $song '封面 圖.png')) -and [IO.File]::Exists((Join-Path $song '預覽.ogg'))) 'save: files copied into the song folder, plain names in the header block'
$script:lines=[string[]]@('#TITLE: a','#PREVIEW: pre.mp3','#PREIMAGE: pre.jpg','#BPM: 1')
$script:songMeta=@{Title='a';Artist='';DLevel='';PreImage=(Join-Path $song 'pre.jpg');Preview=(Join-Path $song 'pre.mp3')}
Apply-SongMetaToHeader $song
Check (($script:lines -join '|') -eq '#TITLE: a|#PREVIEW: pre.mp3|#PREIMAGE: pre.jpg|#BPM: 1') 'save: an untouched PREVIEW / PREIMAGE whose file is missing is not lost'
$script:songMeta=@{Title='a';Artist='';DLevel='';PreImage='';Preview=''}
Apply-SongMetaToHeader $song
Check (($script:lines -join '|') -eq '#TITLE: a|#BPM: 1') 'save: cleared picture / sound removes the lines'
# ---- set.def: custom label kept, other difficulties kept (the ArrayList bug dropped them)
$sj=[Text.Encoding]::GetEncoding(932)
[IO.File]::WriteAllBytes((Join-Path $song 'set.def'),$sj.GetBytes("#TITLE: x`r`n`r`n#L1LABEL: やさしい`r`n#L1FILE: bsc.dtx`r`n`r`n#L4LABEL: 鬼 MASTER`r`n#L4FILE: mstr.dtx`r`n"))
$lab=Get-SetDefLabels $song
Check ($lab[1] -eq 'やさしい' -and $lab[4] -eq '鬼 MASTER' -and -not $lab.ContainsKey(2)) 'labels read from set.def'
$script:lines=[string[]]@('#TITLE: x2');$script:songMeta=@{Title='x2';Slot=4;Label='';SyncSetDef=$true}
Write-SetDef (Join-Path $song 'mstr.dtx')
$sd=$sj.GetString([IO.File]::ReadAllBytes((Join-Path $song 'set.def')))
Check ($sd -eq "#TITLE: x2`r`n`r`n#L1LABEL: やさしい`r`n#L1FILE: bsc.dtx`r`n`r`n#L4LABEL: 鬼 MASTER`r`n#L4FILE: mstr.dtx`r`n") 'set.def: other difficulty and custom label kept exactly, only the title changed'
Check ([IO.File]::Exists((Join-Path $song '_editor\set.def.bak'))) 'set.def backed up before writing'
$script:songMeta=@{Title='x2';Slot=2;Label='';SyncSetDef=$true}
Write-SetDef (Join-Path $song 'adv.dtx')
$sd=$sj.GetString([IO.File]::ReadAllBytes((Join-Path $song 'set.def')))
Check ($sd.Contains('#L1FILE: bsc.dtx') -and $sd.Contains('#L4LABEL: 鬼 MASTER') -and $sd.Contains('#L2LABEL: ADVANCED') -and $sd.Contains('#L2FILE: adv.dtx')) 'set.def: adding a second difficulty keeps the others'
Check ((Find-SetDefSlot (Join-Path $song 'adv.dtx')) -eq 2) 'the new difficulty is found again'
# ---- header block below the #WAV list (charts from 開新檔案 + sounds): moved to the top at save
$script:lines=[string[]]@('#WAVZZ: bgm.ogg','#WAV01: kick.ogg','#TITLE: song one','#ARTIST: someone','#PREVIEW: p.ogg','#PREIMAGE: i.jpg','#BPM: 149','#DLEVEL: 70','#BGMADJUST: 100','','#00001: ZZ','#00113: 01')
Check (Repair-SongHeaderPlacement) 'header below the #WAV list is detected'
Check (($script:lines -join '|') -eq '; Created by DTX Chart Editor v0.9.5||#TITLE: song one|#ARTIST: someone|#PREVIEW: p.ogg|#PREIMAGE: i.jpg|#BPM: 149|#DLEVEL: 70||#WAVZZ: bgm.ogg|#WAV01: kick.ogg|#BGMADJUST: 100||#00001: ZZ|#00113: 01') 'moved to the top: comment, blank, the six lines, blank, then #WAV and the rest in order'
$before=$script:lines;Check (-not (Repair-SongHeaderPlacement) -and (($script:lines -join '|') -eq ($before -join '|'))) 'a chart with its header at the top is left exactly as it is'
$script:lines=[string[]]@('; Created by DTXCreator 025(verK)','','#WAV01: a.ogg','#TITLE: t','#BPM: 100','#00113: 01','#DTXC_CHIPPALETTE: ')
[void](Repair-SongHeaderPlacement)
Check (($script:lines -join '|') -eq '; Created by DTXCreator 025(verK)||#TITLE: t|#BPM: 100||#WAV01: a.ogg|#00113: 01|#DTXC_CHIPPALETTE: ') 'an existing comment (DTXCreator) is kept, never replaced'
$script:lines=[string[]]@('#TITLE: t','#BPM: 1','#WAV01: a.ogg','#00113: 01','#PREIMAGE: x.png','#PREIMAGE: x.png')
[void](Repair-SongHeaderPlacement)
Check (($script:lines -join '|') -eq '; Created by DTX Chart Editor v0.9.5||#TITLE: t|#PREIMAGE: x.png|#BPM: 1||#WAV01: a.ogg|#00113: 01') 'line after the notes moved up, duplicate dropped'
# ---- the first #WAV goes below the header block, never above #TITLE
$script:lines=[string[]]@('; Created by DTX Chart Editor v0.9.5','','#TITLE: n','#ARTIST: ','#BPM: 120','#DLEVEL: 1','')
Sync-WavReferenceLines 'ZZ' 'bgm.ogg' 'ZZ';Sync-WavReferenceLines '01' 'kick.ogg' '01'
Check (($script:lines -join '|') -eq '; Created by DTX Chart Editor v0.9.5||#TITLE: n|#ARTIST: |#BPM: 120|#DLEVEL: 1||#WAVZZ: bgm.ogg|#WAV01: kick.ogg') 'new chart + sounds: #WAV lines after the header block'
$script:lines=[string[]]@('#TITLE: n','#BPM: 120')
Sync-WavReferenceLines '01' 'kick.ogg' '01'
Check (($script:lines -join '|') -eq '#TITLE: n|#BPM: 120||#WAV01: kick.ogg') 'old-style chart without blank line: one blank line, then #WAV'
$script:lines=[string[]]@()
Sync-WavReferenceLines '01' 'kick.ogg' '01'
Check (($script:lines -join '|') -eq '#WAV01: kick.ogg') 'empty chart: #WAV is the only line'
$nb=Fn 'New-BlankDtx';$ao=Fn 'Save-ArrAudioOnly'
Check ($nb.Contains('$script:editorCreatorLine') -and $src.Contains("`$script:editorCreatorLine,'',('#TITLE: '+`$title)")) 'new charts (開新檔案 and audio-only) start with the creator comment and a blank line'
Check ((Fn 'Commit-EditorSave').Contains('Repair-SongHeaderPlacement')) 'the repair runs at every save'
# ---- set.def like the reference song pack: UTF-16LE with BOM, CRLF plus stray bare-LF blank lines, four levels
$ref="#TITLE: 歌名`r`n#L1LABEL: BASIC`r`n#L1FILE: bsc.dtx`r`n#L2LABEL: ADVANCED`r`n`n#L2FILE: adv.dtx`r`n#L3LABEL: EXTREME`r`n`n#L3FILE: ext.dtx`r`n#L4LABEL: MASTER`r`n`n#L4FILE: mstr.dtx`r`n`r`n"
$u16=New-Object System.Text.UnicodeEncoding($false,$true);$song2=Join-Path $tmp 'pack';[void][IO.Directory]::CreateDirectory($song2)
$refBytes=[byte[]]($u16.GetPreamble()+$u16.GetBytes($ref));[IO.File]::WriteAllBytes((Join-Path $song2 'set.def'),$refBytes)
$e=$null;Check ((Read-SetDefText (Join-Path $song2 'set.def') ([ref]$e)) -eq $ref -and $e -is [System.Text.UnicodeEncoding]) 'UTF-16LE set.def read correctly'
Check ((Get-SetDefLabels $song2)[3] -eq 'EXTREME') 'UTF-16LE labels read'
$script:songMeta=@{Title='歌名';Slot=3;Label='';SyncSetDef=$true};$script:lines=[string[]]@('#TITLE: 歌名')
Write-SetDef (Join-Path $song2 'ext.dtx')
Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $song2 'set.def'))) -eq [Convert]::ToBase64String($refBytes)) 'nothing changed: the UTF-16 set.def stays byte for byte (BOM, bare LF lines, order)'
$script:songMeta=@{Title='歌名 改';Slot=3;Label='';SyncSetDef=$true}
Write-SetDef (Join-Path $song2 'ext.dtx')
$exp=$ref.Replace('#TITLE: 歌名','#TITLE: 歌名 改')
Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $song2 'set.def'))) -eq [Convert]::ToBase64String([byte[]]($u16.GetPreamble()+$u16.GetBytes($exp)))) 'title changed: only that line differs; still UTF-16LE with BOM'
$script:songMeta=@{Title='歌名 改';Slot=5;Label='';SyncSetDef=$true}
Write-SetDef (Join-Path $song2 'ult.dtx')
$got=$u16.GetString([IO.File]::ReadAllBytes((Join-Path $song2 'set.def')),2,[IO.File]::ReadAllBytes((Join-Path $song2 'set.def')).Length-2)
Check ($got.StartsWith($exp.TrimEnd("`r","`n")) -and $got.Contains("#L5LABEL: ULTIMATE`r`n#L5FILE: ult.dtx") -and $got.Contains("#L2LABEL: ADVANCED`r`n`n#L2FILE: adv.dtx")) 'new level appended; the other four untouched'# ---- dialog wiring and texts
$dlg=Fn 'Show-SongInfoDialog'
Check (-not $dlg.Contains('LabelBox') -and $dlg.Contains('ArtistBox') -and $dlg.Contains('演出者 #ARTIST') -and -not $dlg.Contains('難度名稱') -and $dlg.Contains('Title="歌曲資訊"') -and -not $dlg.Contains('歌曲資訊 / set.def')) 'the 難度名稱 box is gone; 演出者 #ARTIST in its place'
Check ($dlg.Contains('Get-SetDefLabels') -and $dlg.Contains('siLabels') -and $dlg.Contains('Test-ChartTextFits') -and $dlg.Contains('Set-SongHeaderLines')) 'drop-down labels from set.def; encoding checked at 完成; header block used'
Check ((Fn 'Commit-EditorSave').Contains("提示：歌曲資訊裡還沒填演出者")) 'empty artist: quiet hint at save, not blocked'
foreach($k in '演出者 #ARTIST','這些資料存進 DTX 譜面檔的開頭；set.def 只登記標題和難度。','BPM（只顯示，請在主視窗調整）：','演出者還沒填，可以之後再補','提示：歌曲資訊裡還沒填演出者','這份譜面的文字編碼存不下「{0}」裡的某些字，存檔時會被擋下。請改用其他字。','演出者不可換行。','（存檔時才會複製檔案、寫入譜面與 set.def）'){
 $row=@($src -split "`n" | Where-Object {$_.StartsWith($k+"`t")})
 Check ($row.Count -eq 1 -and @($row[0].Split("`t")).Count -eq 4 -and -not ($row[0].Split("`t") -contains '')) ('EN / JA / KO text: '+$k)
}
Write-Host ('SongInfo self-test: '+$script:total+' checks passed')
} finally {
 if([IO.Directory]::Exists($tmp)){[IO.Directory]::Delete($tmp,$true)}
 if($Pause){Read-Host 'Enter'}
}
