# v0.9.5 self-test: two speed-ups found in the performance check.
# A. Get-BgmNoteIds is a plain loop now: it must give exactly what the old pipeline gave (same IDs, same order).
# B. Undo / redo rebuilds the sound list only when what it shows changed: it must still rebuild for every change
#    of the references, their files, the imported files, the BGM, the BGM lock or the selected sound.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$fails=0;$count=0
function Check([bool]$ok,[string]$what){$script:count++;if($ok){Write-Host ('PASS: '+$what)}else{$script:fails++;Write-Host ('FAIL '+$what)}}
$app=[IO.File]::ReadAllText((Join-Path $root 'App\DTXChartEditor.ps1'),[Text.Encoding]::UTF8)
$ast=[Management.Automation.Language.Parser]::ParseInput($app,[ref]$null,[ref]$null)
function Get-FnText([string]$name){$d=$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)|Select-Object -First 1;if(-not $d){throw "missing $name"};$d.Extent.Text}
foreach($n in 'Get-BgmNoteIds','Get-ActiveBgmId','Get-BgmProtectedWavIds','Get-SoundListSignature','Restore-EditorSnapshot','Assert-EditorSnapshotValid','MakeNote','Get-EditorSnapshot'){. ([scriptblock]::Create((Get-FnText $n)))}
# ---- A: the old version, as it was
function Get-BgmNoteIdsOld($notes) {
    return [string[]]@($notes | Where-Object {$null -ne $_ -and [string]$_.Channel -eq '01'} |
        ForEach-Object {([string]$_.Id).ToUpperInvariant()} | Sort-Object -Unique)
}
Check (-not (Get-FnText 'Get-BgmNoteIds').Contains('| Sort-Object')) 'A: Get-BgmNoteIds no longer uses the pipeline'
$rnd=New-Object Random 7;$chars='0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcz'
$same=0;$cases=300
for($c=0;$c -lt $cases;$c++){
 $notes=New-Object System.Collections.ArrayList
 $n=$rnd.Next(0,40)
 for($i=0;$i -lt $n;$i++){
  if($rnd.Next(25) -eq 0){[void]$notes.Add($null);continue}
  $id=[string]$chars[$rnd.Next($chars.Length)]+[string]$chars[$rnd.Next($chars.Length)]
  $ch=@('01','01','01','13','11','12','1A','08','03')[$rnd.Next(9)]
  [void]$notes.Add([pscustomobject]@{Bar=$rnd.Next(100);Channel=$ch;Numer=0;Denom=4;Id=$id})
 }
 $a=@(Get-BgmNoteIds $notes);$b=@(Get-BgmNoteIdsOld $notes)
 if(($a -join ',') -eq ($b -join ',') -and $a.Count -eq $b.Count){$same++}else{Write-Host ("  differs: new [{0}] old [{1}]" -f ($a -join ','),($b -join ','))}
}
Check ($same -eq $cases) "A: same IDs in the same order as before on $cases random note sets (lower case, duplicates, nulls, other channels)"
Check (@(Get-BgmNoteIds @()).Count -eq 0 -and @(Get-BgmNoteIds $null).Count -eq 0) 'A: no notes = no IDs'
$one=@(Get-BgmNoteIds @([pscustomobject]@{Channel='01';Id='zz'}));Check ($one.Count -eq 1 -and $one[0] -eq 'ZZ' -and (Get-BgmNoteIds @([pscustomobject]@{Channel='01';Id='zz'})) -is [string]) 'A: one note = its ID in upper case'
$big=New-Object System.Collections.ArrayList;for($i=0;$i -lt 3000;$i++){[void]$big.Add([pscustomobject]@{Bar=$i;Channel=$(if($i%300 -eq 0){'01'}else{'13'});Numer=0;Denom=4;Id='0A'})}
$sw=[Diagnostics.Stopwatch]::StartNew();for($k=0;$k -lt 5;$k++){[void](Get-BgmNoteIds $big)};$tNew=$sw.Elapsed.TotalMilliseconds/5
$sw.Restart();for($k=0;$k -lt 5;$k++){[void](Get-BgmNoteIdsOld $big)};$tOld=$sw.Elapsed.TotalMilliseconds/5
Check ($tNew*3 -lt $tOld) ("A: faster on 3000 notes ({0:N1} ms, was {1:N1} ms)" -f $tNew,$tOld)

# ---- B: Restore-EditorSnapshot with the window parts replaced by stand-ins
$script:refreshes=0;$script:lockUi=0;$script:quick=0
function Refresh-Sounds {$script:refreshes++;$script:soundList.Items.Clear();foreach($k in $script:sounds.Keys){[void]$script:soundList.Items.Add($k)};Update-BgmLockUI;Update-QuickPanel}   # like the real one
function Update-BgmLockUI {$script:lockUi++}
function Update-QuickPanel {$script:quick++}
function Refresh-References {}
function Draw-Chart {}
function Clear-Selection {}
function Stop-SoundPreview {}
function Log($m){$script:lastLog=$m}
function T($s){$s}
function Resolve-ReferenceSource($id){[string]$script:sourcePaths[$id]}
$script:soundList=[pscustomobject]@{Items=(New-Object System.Collections.ArrayList)}
$RefIdBox=[pscustomobject]@{Text=''};$RefPathBox=[pscustomobject]@{Text=''}
function Reset-State {
 $script:events=New-Object System.Collections.ArrayList
 [void]$script:events.Add((MakeNote 1 '01' 0 4 'ZZ'));[void]$script:events.Add((MakeNote 2 '13' 0 4 '01'))
 $script:sounds=@{'01'='kick.wav';'02'='snare.wav';'ZZ'='bgm.ogg'};$script:sourcePaths=@{};$script:pendingSoundCopies=@{};$script:audioLibrary=@{}
 $script:edited=@{};$script:lines=[string[]]@('#TITLE x');$script:selectedWav='01';$script:selectedRefId='';$script:pendingBgmId=$null;$script:dirty=$false;$script:bgmRefLocked=$false
 Refresh-Sounds
}
function Test-Restore([scriptblock]$change,[bool]$expectRefresh,[string]$what){
 Reset-State
 $snap=Get-EditorSnapshot 'x'
 & $change
 if($expectRefresh -ne $null){Refresh-Sounds}   # the list shows the changed state, as after the edit
 $script:refreshes=0;$script:lockUi=0;$script:quick=0
 Restore-EditorSnapshot $snap
 $ok=($script:refreshes -eq [int]$expectRefresh) -and ($script:lockUi -ge 1) -and ($script:quick -ge 1) -and ($script:soundList.Items.Count -eq $script:sounds.Count)
 Check $ok ("B: $what -> list rebuilt: $($script:refreshes -gt 0) (expected $expectRefresh); BGM lock and quick slots still updated")
}
Test-Restore {[void]$script:events.Add((MakeNote 3 '13' 0 4 '02'))} $false 'undo of a placed note (sounds unchanged)'
Test-Restore {$script:events.RemoveAt(1)} $false 'undo of a deleted note'
Test-Restore {$script:sounds['03']='hat.wav'} $true 'undo of a new reference'
Test-Restore {$script:sounds['02']='snare2.wav'} $true 'undo of a changed reference file name'
Test-Restore {$script:sourcePaths['02']='C:\x\snare.wav'} $true 'undo of a re-matched source file'
Test-Restore {$script:pendingSoundCopies['02']='C:\y\s.wav'} $true 'undo of a pending sound copy'
Test-Restore {$script:audioLibrary['c:\z\new.wav']='C:\z\new.wav'} $true 'undo of an imported file'
Test-Restore {$script:events[0].Id='02'} $true 'undo of a BGM change (another sound is the BGM)'
Test-Restore {$script:selectedWav='02'} $true 'undo with another selected sound'
Test-Restore {$script:bgmRefLocked=$true;[void]$script:events.Add((MakeNote 4 '13' 0 4 '02'))} $false 'BGM locked: undo of a drum note'
Test-Restore {$script:bgmRefLocked=$true;$script:pendingBgmId='02'} $true 'BGM locked: undo of a change of the protected BGM ID'
Check ($app.Contains("Log 'SOUND_LIBRARY_REFRESH_SKIPPED unchanged'")) 'B: a skipped rebuild is logged'
if($fails -eq 0){Write-Host "ALL PASSED: $count checks (v0.9.5 speed-ups: BGM note IDs, sound list on undo)";exit 0}
Write-Host "FAILED: $fails of $count";exit 1
