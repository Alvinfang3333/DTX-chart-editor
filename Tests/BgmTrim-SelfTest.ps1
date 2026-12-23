# v0.7.9 patch 13-14: BGM trim grid (bar / beat / 1/16), zoom, always-snap, shared cut lines (chart <-> trim window), 完成剪裁.
# Executes the REAL helpers.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
Add-Type -AssemblyName WindowsBase,PresentationCore,PresentationFramework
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
foreach($name in 'Get-TrimGridLevels','Get-TrimLevelFor','Get-TrimSnapListFor','Get-TrimSnapTime','Get-TrimSnapPoint','ConvertTo-BarFraction','Get-TrimGrid',
    'Get-TimelineSecondsAtBar','Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineBarAtSeconds','Get-TrimPlacement',
    'Format-BgmCutPos','Get-BgmCutKeepBar','Invoke-BgmCutAction','Get-TrimColumns','Get-TrimX','Get-TrimTimeAtX',
    'Get-BgmCutFades','Get-BgmCutState','Test-BgmCutActive','Get-TrimSecAtPos','Sync-TrimFromCut','Set-TrimLine',
    'Get-TrimOut','Get-TrimOutNow','Get-TrimEndBar','ConvertFrom-BgmCutLines','Get-TrimFinishPlan','Format-TrimFinishPlan','Set-ChartLastBar','Get-DtxTempoMap','Get-BarRatioText'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Near([double]$a,[double]$b){return ([math]::Abs($a-$b) -lt 1e-9)}
function Log([string]$s){}
function Draw-Chart{}
function Save-BgmCut{$script:cutSaves++}
function Prompt([string]$s){$script:prompts+=@($s)}
function Test-PlaybackEditLocked{return $false}
$status=[pscustomobject]@{Text=''}
$script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})(?:\s*:\s*|\s+)(?<data>[0-9A-Za-z]+)\s*$',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
# map: bars at beats 0,4,6,10 (bar 1 is 2/4); 120 BPM, 60 BPM from beat 6  => bar times 0, 2, 3, 7 s
$map=[pscustomobject]@{BarBeats=[double[]]@(0,4,6,10);Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=6.0;Sec=3.0;Bpm=60.0});ChartLastBar=3}
$lv=Get-TrimGridLevels $map 0.0 6.5
Check (@($lv.Bars).Count -eq 2 -and (Near $lv.Bars[0].T 2.0) -and (Near $lv.Bars[1].T 3.0) -and $lv.Bars[0].Pos -eq 1.0) 'grid: bar lines in file time with their chart position, 0 s and past-the-end lines dropped'
Check (@($lv.Beats).Count -eq 7 -and (Near $lv.Beats[0].T 0.5) -and (Near $lv.Beats[3].T 2.5) -and (Near $lv.Beats[3].Pos 1.5) -and (Near $lv.Beats[6].T 6.0)) 'grid: beat lines follow the 2/4 bar and the BPM change'
Check (@($lv.Slots).Count -eq 36 -and (Near $lv.Slots[0].T 0.125) -and (Near $lv.Slots[0].Pos 0.0625)) 'grid: 1/16 = bar split in 16 (same as chart cells), beat lines not repeated'
$m34=[pscustomobject]@{BarBeats=[double[]]@(0,3,7);Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=60.0})}
$l34=Get-TrimGridLevels $m34 0.0 6.9
Check (@($l34.Beats | Where-Object {$_.Bar -eq 0}).Count -eq 2 -and (Near $l34.Beats[0].T 1.0) -and (Near $l34.Beats[0].Pos (1.0/3.0)) -and @($l34.Slots | Where-Object {$_.Bar -eq 0}).Count -eq 15) 'grid: 3/4 bar gets its 2 beat lines (they are not on 1/16 cells)'
$old=Get-TrimGrid $map 0.0 6.5
Check (@($old).Count -eq 2 -and (Near $old[0].T $lv.Bars[0].T) -and (Near $old[1].T $lv.Bars[1].T)) 'grid walk matches the bar-only grid'
$lv2=Get-TrimGridLevels $map 0.75 6.5
Check ((Near $lv2.Bars[0].T 1.25) -and (Near $lv2.Beats[0].T 0.25)) 'grid: BGM start offset (#BGMADJUST / note position) shifts every line'
Check ((Get-TrimLevelFor $lv 0 6.5 736) -eq 'Slot' -and (Get-TrimLevelFor $lv 0 6.5 70) -eq 'Beat' -and (Get-TrimLevelFor $lv 0 6.5 21) -eq 'Bar') 'zoom: finer grid appears only when there is room'
$snapBar=Get-TrimSnapListFor $lv 'Bar';$snapSlot=Get-TrimSnapListFor $lv 'Slot'
Check (@($snapBar).Count -eq 2 -and @($snapSlot).Count -eq 45 -and (Get-TrimSnapListFor $lv 'Beat').Count -eq 9) 'snap list follows the visible grid'
Check ((Near (Get-TrimSnapTime 2.05 $snapSlot 6.5) 2.0625) -and (Near (Get-TrimSnapTime 2.05 $snapBar 6.5) 2.0) -and (Get-TrimSnapTime 0.04 $snapSlot 6.5) -eq 0.0 -and (Get-TrimSnapTime 6.45 $snapSlot 6.5) -eq 6.5) 'snap: nearest line of the visible grid, file start/end still reachable'
$sp=Get-TrimSnapPoint 2.05 $snapSlot 6.5;$s0=Get-TrimSnapPoint 0.04 $snapSlot 6.5;$s1=Get-TrimSnapPoint 6.45 $snapSlot 6.5
Check ((Near $sp.T 2.0625) -and (Near $sp.Pos 1.0625) -and $null -eq $s0.Pos -and $null -eq $s1.Pos -and $s1.T -eq 6.5) 'snap point carries the chart position; file start / end = no line'
$f1=ConvertTo-BarFraction 0.3125;$f2=ConvertTo-BarFraction (1.0/3.0);$f0=ConvertTo-BarFraction 0.0
Check ($f1[0] -eq 5 -and $f1[1] -eq 16 -and $f2[0] -eq 1 -and $f2[1] -eq 3 -and $f0[0] -eq 0 -and $f0[1] -eq 1 -and $null -eq (ConvertTo-BarFraction 0.4142135)) 'bar fraction -> Note numerator / denominator'
# view mapping + waveform columns
$script:trView=@{S=2.0;L=1.0};$script:trW=100.0;$script:trDuration=6.5
Check ((Near (Get-TrimX 2.5) 50.0) -and (Near (Get-TrimTimeAtX 25) 2.25) -and (Get-TrimTimeAtX -1000) -eq 0.0) 'view: x <-> seconds through the zoomed view'
$script:trPeaks=[pscustomobject]@{Peaks=[float[]]@(0.1,0.9,0.2,0.3,0.0,0.5,0.4,0.1);PerSecond=2.0}
$script:trView=@{S=0.0;L=4.0}
$c=Get-TrimColumns 4
Check ($c.Count -eq 4 -and (Near $c[0] ([double][float]0.9)) -and (Near $c[2] ([double][float]0.5))) 'waveform columns: max peak per column (C# helper compiles)'
# chart cut lines at 1/16
Check ((Format-BgmCutPos 12.3125) -eq '小節 012 +5/16' -and (Format-BgmCutPos 13.0) -eq '小節 013' -and (Format-BgmCutPos 12.99999999) -eq '小節 013') 'cut position label'
Check ((Get-BgmCutKeepBar 12.3125) -eq 12 -and (Get-BgmCutKeepBar 13.0) -eq 12 -and (Get-BgmCutKeepBar 0.0625) -eq 0) 'tail inside a bar keeps that bar; tail on a bar line keeps the bar before'
$script:file='x.dtx';$script:bgmCut=$null;$script:prompts=@();$script:cutSaves=0
Invoke-BgmCutAction 'SetHead' 2.3
Check ($script:bgmCut.Head -eq 2.3125 -and $null -eq $script:bgmCut.Tail -and $script:cutSaves -eq 1) 'head line snaps to the 1/16 cell and is saved beside the chart'
Invoke-BgmCutAction 'SetTail' 2.0
Check ($null -eq $script:bgmCut.Tail -and $script:prompts.Count -eq 1) 'tail before the head is refused'
Invoke-BgmCutAction 'SetTail' 9.5
Check ($script:bgmCut.Tail -eq 9.5 -and (Test-BgmCutActive)) 'tail line inside a bar accepted'
Invoke-BgmCutAction 'SetHead' 9.5
Check ($script:bgmCut.Head -eq 2.3125 -and $script:prompts.Count -eq 2) 'head on/after the tail is refused'
$script:bgmCut.FadeIn=2.0
Invoke-BgmCutAction 'Clear' 0
Check ($script:bgmCut.FadeIn -eq 2.0 -and -not (Test-BgmCutActive)) 'clearing the lines keeps the fade settings'
$script:bgmCut=$null;Invoke-BgmCutAction 'SetTail' 0.03
Check ($null -eq $script:bgmCut -and $script:prompts.Count -eq 3) 'tail at the very start is refused'
$cc=ConvertFrom-BgmCutLines @('# x',"Head`t1.5","Tail`t2.5","FadeIn`t2","FadeOut`t9","bad line")
Check ($cc.Head -eq 1.5 -and $cc.Tail -eq 2.5 -and $cc.FadeIn -eq 2.0 -and $cc.FadeOut -eq 5.0) 'cut line file: read back, fades clamped to 5 s'
$cc=ConvertFrom-BgmCutLines @("Head`t3","Tail`t2")
Check ($cc.Head -eq 3.0 -and $null -eq $cc.Tail) 'cut line file: tail before head dropped'
# shared lines: chart positions <-> trim window seconds
$script:trMap=$map;$script:trEff=0.0;$script:trDuration=6.5;$script:trSt=@{Start=0.0;End=6.5}
$script:bgmCut=@{Head=1.5;Tail=2.5;FadeIn=0.005;FadeOut=0.005}
Sync-TrimFromCut
Check ((Near $script:trSt.Start 2.5) -and (Near $script:trSt.End 5.0)) 'window shows the chart lines at their file time'
$ok=Set-TrimLine 'end' ([pscustomobject]@{T=6.5;Pos=$null})
Check ($ok -and $null -eq $script:bgmCut.Tail -and $script:trSt.End -eq 6.5) 'window: tail at the file end = no tail line'
$ok=Set-TrimLine 'start' ([pscustomobject]@{T=7.0;Pos=3.0})
Check (-not $ok -and $script:bgmCut.Head -eq 1.5) 'window: head can not pass the tail'
$ok=Set-TrimLine 'end' ([pscustomobject]@{T=5.0;Pos=2.5})
Check ($ok -and $script:bgmCut.Tail -eq 2.5) 'window: line written back as a chart position (syncs to the chart)'
# finish plan: head mid-bar -> BGM Note moved there with #BGMADJUST 0; tail inside the chart -> bars after it cut
function MakeNote($b,$c,$n,$d,$i){[pscustomobject]@{Bar=$b;Channel=$c;Numer=$n;Denom=$d;Id=$i}}
$script:events=New-Object System.Collections.ArrayList
foreach($e in @((MakeNote 0 '01' 0 1 'ZZ'),(MakeNote 1 '11' 0 1 '02'),(MakeNote 2 '12' 1 2 '03'),(MakeNote 3 '13' 0 1 '04'))){[void]$script:events.Add($e)}
$script:lines=[string[]]@('#BPM: 120','#00001: ZZ','#00111: 02','#00212: 0003','#00313: 04')
$script:trSrc=[pscustomobject]@{Pos=0.0};$script:bgmAdjustSign=1.0
$pl=Get-TrimFinishPlan
Check ($pl.HeadCut -and $pl.BgmBar -eq 1 -and $pl.BgmNumer -eq 1 -and $pl.BgmDenom -eq 2 -and $pl.AdjMs -eq 0) 'finish: BGM Note goes exactly on the head line, #BGMADJUST 0'
Check ($pl.KeepBar -eq 2 -and $pl.Mode -eq 'Prune' -and $pl.CutEvents -eq 1 -and $pl.CutNotes -eq 1 -and $pl.CutLines -eq 1 -and $pl.InBarAfter -eq 1) 'finish: tail inside the chart cuts the bars after it, notes after the line in its bar are reported'
Check ((Format-TrimFinishPlan $pl).Contains('DTX 保留到小節 002')) 'finish summary text'
$script:bgmCut.Tail=5.5
$pl=Get-TrimFinishPlan
Check ($pl.Mode -eq 'Pad' -and $pl.KeepBar -eq 5) 'finish: tail after the chart end pads empty bars'
$script:bgmCut=@{Head=$null;Tail=$null;FadeIn=0.005;FadeOut=0.005};$script:trSt=@{Start=0.0;End=6.5}
$pl=Get-TrimFinishPlan
Check (-not $pl.HeadCut -and $null -eq $pl.KeepBar -and $pl.Mode -eq 'None') 'finish: no lines = nothing to cut'
$script:edited=@{'002_12'=$true;'003_13'=$true}
Set-ChartLastBar 2
Check (@($script:events | Where-Object {$_.Bar -gt 2}).Count -eq 0 -and -not ($script:lines -contains '#00313: 04') -and -not $script:edited.ContainsKey('003_13') -and -not ($script:lines | Where-Object {$_ -like '#00202*'})) 'Set-ChartLastBar: cuts after the bar, keeps a bar that has data as it is'
Set-ChartLastBar 5
Check ($script:lines -contains '#00502: 1') 'Set-ChartLastBar: padding writes #NNN02 so DTXMania plays to that bar'
$script:lines=[string[]]@($script:lines+@('#00602: 0.75'))
Set-ChartLastBar 8
Check ($script:lines -contains '#00802: 0.75') 'Set-ChartLastBar: padding keeps the bar length in effect (DTX ratios carry over, no hidden 4/4 reset)'
# wiring
$txt=[IO.File]::ReadAllText($source)
$dlg=Fn 'Show-BgmTrimDialog'
Check (-not $dlg.Contains('SnapBox') -and -not $dlg.Contains('<TextBox x:Name="StartBox"') -and -not $txt.Contains('function Read-TrimBoxes')) 'trim window: no manual seconds input, no snap on/off'
Check ($dlg.Contains("Key -eq 'C'){Set-TrimLineFromKey 'start'") -and $dlg.Contains("Key -eq 'V'){Set-TrimLineFromKey 'end'") -and -not $dlg.Contains("Key -eq 'S'")) 'trim window: C = head line, V = tail line (S / E removed)'
Check ($dlg.Contains('完成剪裁<LineBreak/>輸出新檔') -and $dlg.Contains('從裁頭線播放') -and $dlg.Contains('僅為編輯器內預覽') -and $dlg.Contains('x:Name="HelpText"')) 'trim window: texts and buttons'
Check ($dlg.Contains('Switch-TrimPreviewAt') -and (Fn 'Switch-TrimPreviewAt').Contains('Test-SameClick') -and -not (Fn 'Switch-TrimPreviewAt').Contains('Out.Play()') -and (Fn 'Update-TrimPlayhead').Contains('-ne [NAudio.Wave.PlaybackState]::Stopped')) 'trim window: right-click plays from the mouse (same place again = pause), never resumes elsewhere'
Check ((Fn 'Render-TrimWave').Contains('Get-TrimOutNow') -and (Fn 'Render-TrimWave').Contains('譜面結尾')) 'trim window: waveform follows the fades, chart end marked'
Check (-not $txt.Contains('function Invoke-BgmCutBake') -and -not (Fn 'Commit-EditorSaveInner').Contains('儲存前套用 BGM 裁切')) 'save no longer cuts: lines are preview marks, only 完成剪裁 cuts'
$fin=Fn 'Invoke-TrimFinish'
Check ($fin.Contains('Set-ChartLastBar ([int]$pl.KeepBar)') -and $fin.Contains('Move-AnchorsForNewBgm') -and $fin.Contains('$script:bgmCut.Head=$null') -and $fin.Contains('$script:undoStack.RemoveAt($nU-1)')) 'finish: bars, anchors, lines cleared, one Ctrl+Z step'
Check ((Fn 'Undo-LastEdit').Contains('Restore-TrimExtraState $script:trimUndoExtra.Before') -and (Fn 'Redo-LastEdit').Contains('Restore-TrimExtraState $script:trimUndoExtra.After')) 'Ctrl+Z / Ctrl+Y of 完成剪裁 also restore anchors and cut lines'
Check ($txt.Contains('Load-BgmCut') -and (Fn 'Read-Dtx').Contains('Load-BgmCut')) 'cut lines reload with the chart'
Check ((Fn 'New-BlankDtx').Contains('Show-NewProjectBgmReminder') -and $txt.Contains('https://discord.gg/3U9CawX2P') -and $txt.Contains('x:Name="DiscordBtn"')) 'new project reminder and DC link'
Check (-not $txt.Contains('Key]::C){Set-TrimLine') -and $txt.Contains('if($control -and $e.Key -eq [System.Windows.Input.Key]::C){Copy-Selection')) 'chart keeps Ctrl+C; C / V only act in the trim window'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}
