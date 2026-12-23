# Deleting / overwriting a note on a channel that shares its lane with another one must reach the saved DTX.
# (open hi-hat 18 -> HH lane 11, ride 19 -> CY lane 16, left bass 1C -> LP lane 1B). Runs in memory, no window.
$ErrorActionPreference='Stop'
function T([string]$s,[string]$lang){$s}
function Log([string]$s){}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$app=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'));$mod=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
$ast=[Management.Automation.Language.Parser]::ParseInput($app+"`n"+$mod,[ref]$null,[ref]$null)
$need=@('Gcd','Lcm','MakeNote','Build-EventLine','Build-EventLines','ConvertTo-ArrEventLines','Assert-DtxExportLinesComplete','Mark-Edited','Remove-HitNoteData','Sync-EditedMarks','Get-NoteHistorySignature','Get-LaneIndex','Assert-DtxExportNotesEquivalent','Get-DtxSafeSavePlan','Resolve-ReferenceSource','Get-FileSha256','Test-FileContentEqual','Test-DtxRoundTrip')
foreach($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $need},$true)){. ([scriptblock]::Create($f.Extent.Text))}
foreach($v in 'regexEvent','regexWav','channels','channelAlias','displayChannels'){$a=$ast.Find({param($q) $q -is [Management.Automation.Language.AssignmentStatementAst] -and $q.Left.Extent.Text -eq ('$script:'+$v)},$true);. ([scriptblock]::Create($a.Extent.Text))}
$script:n=0
function Check([bool]$ok,[string]$what){if(-not $ok){Write-Host ('FAIL '+$what) -ForegroundColor Red;exit 1};$script:n++;Write-Host ('PASS '+$what)}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxSaveCh_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
try{
 $script:file=Join-Path $tmp 'a.dtx';$script:encoding=[Text.Encoding]::GetEncoding(932);$script:hasBom=$false;$script:newline="`r`n"
 foreach($w in 'a.wav','b.wav'){[IO.File]::WriteAllBytes((Join-Path $tmp $w),[byte[]](1,2,[int]$w[0]))}
 $script:sounds=@{'01'='a.wav';'02'='b.wav'};$script:sourcePaths=@{'01'=(Join-Path $tmp 'a.wav');'02'=(Join-Path $tmp 'b.wav')}
 function Reset{
  $script:lines=@('#TITLE: t','#WAV01: a.wav','#WAV02: b.wav');$script:events=New-Object System.Collections.ArrayList;$script:edited=@{}
  foreach($c in @($script:channels)+@($script:channelAlias.Keys)){if($c -eq '01'){continue};$script:lines+=('#001'+$c+': 01000200');[void]$script:events.Add((MakeNote 1 $c 0 1 '01'));[void]$script:events.Add((MakeNote 1 $c 1 2 '02'))}
  [IO.File]::WriteAllText($script:file,($script:lines -join "`r`n"),$script:encoding)
 }
 foreach($c in @($script:channels)+@($script:channelAlias.Keys)){
  if($c -eq '01'){continue}
  Reset
  $hit=@($script:events | Where-Object {$_.Channel -eq $c -and $_.Id -eq '01'})[0]
  Remove-HitNoteData $hit
  $plan=Get-DtxSafeSavePlan $script:file
  $line=@($plan.ExportLines | Where-Object {$_ -match ('^#001'+$c+':')})
  Check ($line.Count -eq 1 -and $line[0] -match '^#001..: 0000000000000000020+$' -and @($plan.ExportLines).Count -eq $script:lines.Count) ('right-click delete on channel '+$c+' is saved, other lines stay')
  Remove-HitNoteData (@($script:events | Where-Object {$_.Channel -eq $c})[0])
  Check (@((Get-DtxSafeSavePlan $script:file).ExportLines | Where-Object {$_ -match ('^#001'+$c+':')}).Count -eq 0) ('last note on channel '+$c+' deleted: its line is gone')
 }
 # the protection itself stays on, and names the bar
 Reset;[void]$script:events.Remove(@($script:events | Where-Object {$_.Channel -eq '18'})[0]);$script:edited['001_11']=$true
 $msg='';try{[void](Get-DtxSafeSavePlan $script:file)}catch{$msg=$_.Exception.Message}
 Check ($msg -match '安全存檔檢查失敗' -and $msg -match '小節 001') 'a note that would come back still blocks the save and the bar is named'
 # recovery data written by an older version misses that mark: the restore adds it, and only what is needed
 Sync-EditedMarks
 $plan=Get-DtxSafeSavePlan $script:file
 Check ($script:edited.Count -eq 2 -and $script:edited.ContainsKey('001_18') -and @($plan.ExportLines | Where-Object {$_ -match '^#00118: 0000000000000000020+$'}).Count -eq 1) 'restored state with a missing mark can be saved, deleted note stays deleted'
 Reset;Sync-EditedMarks;Check ($script:edited.Count -eq 0) 'an unchanged chart gets no marks'
 $r=$app.IndexOf('Restore-EditorSnapshot $rec.State');Check ($r -gt 0 -and $app.Substring($r,80).Contains('Sync-EditedMarks')) 'the recovery offer repairs the marks'
 $h=$app.IndexOf("Save-UndoState (T '右鍵刪除 Note')");Check ($h -gt 0 -and $app.Substring($h,120).Contains('Remove-HitNoteData $hit')) 'the chart right-click uses this delete'
 Write-Host ('ALL PASSED: '+$script:n+' checks') -ForegroundColor Green
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
