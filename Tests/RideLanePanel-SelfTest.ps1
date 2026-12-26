# v0.9.5: the RD (ride) lane, the wider lanes and the 音效調整 side panel.
# Runs the REAL editor functions without the main window (no file of the user is touched; temp files only).
# Note editing / saving with the ride lane is tested in EditSaveFuzz-SelfTest.ps1 (fixed cases + random edits).
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){& powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $PSCommandPath;exit $LASTEXITCODE}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appPath=Join-Path $root 'App/DTXChartEditor.ps1'
$appText=[IO.File]::ReadAllText($appPath)
$csText=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxSmoothRenderer.cs'))
$ast=[Management.Automation.Language.Parser]::ParseInput($appText,[ref]$null,[ref]$null)
$fns=New-Object Text.StringBuilder
foreach($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){[void]$fns.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($fns.ToString()))
# plain values of the editor (lists, numbers, texts); nothing that touches files or windows
foreach($st in $ast.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'appDir|logFile|fxPanelFile'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 1500){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T','Join-Path'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
function Log([string]$s){}
$script:passed=0
function Check([bool]$ok,[string]$what){if(-not $ok){throw "FAIL $what"};$script:passed++;Write-Host "PASS $($script:passed) - $what"}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxPanel_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
try{
 # ---------------------------------------------------------------- A. lane model
 Check ($script:laneCount -eq 12 -and ($script:lanes -join ',') -eq 'LC,HH,LP,SN,BD,HT,MT,FT,CY,RD,BGM,伴奏') '12 lanes: 10 drum lanes (RD right of CY) + BGM + 伴奏'
 Check (($script:channels -join ',') -eq '1A,11,1B,12,13,14,15,17,16,19,01,66') 'RD lane writes channel 19, CY stays 16 (standard DTX channels)'
 Check (-not $script:channelAlias.ContainsKey('19') -and $script:channelAlias['18'] -eq '11' -and $script:channelAlias['1C'] -eq '1B') 'ride is no longer drawn on the CY lane; open HH and left bass still share their lanes'
 Check ($script:drumLaneMax -eq 9 -and $script:bgmLane -eq 10 -and $script:accompLane -eq 11) 'named lane indices: last drum lane 9, BGM 10, 伴奏 11'
 Check ($script:laneHex.Count -eq 12 -and $script:noteHex.Count -eq 12 -and $script:laneHex[9] -ne $script:laneHex[8]) 'every lane has its own colour (RD differs from CY)'
 $script:laneByChannel=@{};for($i=0;$i -lt $script:channels.Count;$i++){$script:laneByChannel[[string]$script:channels[$i]]=$i};foreach($k in @($script:channelAlias.Keys)){$script:laneByChannel[[string]$k]=$script:laneByChannel[[string]$script:channelAlias[$k]]}
 Check ((Get-LaneIndex '19') -eq 9 -and (Get-LaneIndex '16') -eq 8 -and (Get-LaneIndex '18') -eq 1 -and (Get-LaneIndex '1c') -eq 2 -and (Get-LaneIndex '01') -eq 10 -and (Get-LaneIndex '99') -eq -1) 'Get-LaneIndex: 19 -> RD, 16 -> CY, 18 -> HH, 1C -> LP, 01 -> BGM, unknown -> -1'
 Check ((Get-WavLaneLabel '19') -eq 'RD' -and (Get-WavLaneLabel '16') -eq 'CY' -and (Get-WavLaneLabel '18') -eq 'HH') 'lane labels in lists: RD / CY / HH'
 Check ($script:xmlKindChannel['RD'] -eq '19' -and $script:xmlKindChannel['RDB'] -eq '19' -and $script:xmlKindChannel['CY'] -eq '16' -and (Get-LaneIndex $script:xmlKindChannel['RD']) -eq 9) 'XML import: Ride / ride bell -> 19 (now its own RD lane), Crash -> 16 (CY)'
 Check ($script:displayChannels -contains '19' -and @($script:displayChannels|Where-Object {$_ -eq '19'}).Count -eq 1) '19 is shown exactly once'
 # ---------------------------------------------------------------- B. no lane count left hard-coded
 Check (-not ($appText -match '/11\.0|-lt 11;|-ge 11\)|''bool\[\]'' 11|\$i -eq 9\b|\$i -ge 9\b|\$(mx|nl) -gt 8\b|8-\$mx')) 'editor: no hard-coded 11 lanes / lane 9 / lane 8 left'
 Check (-not ($csText -match 'new bool\[11\]|new Brush\[11\]|/11\.0|lane<11|>=11\)|>=9\?')) 'playback renderer: lane count comes from the colour list'
 Check ($csText.Contains('laneCount = laneColors.Length;') -and $csText.Contains('lane>=laneCount-2?')) 'playback renderer: BGM / 伴奏 are the last two lanes'
 # ---------------------------------------------------------------- C. centred lanes, side panels in the blank space
 $script:fxDockMin=280.0
 $L=Get-ChartLayout 1363 0 $false 330;Check ($L.Lane -eq 57 -and $L.Left -eq 301 -and $L.Panel -eq 0) '1920 window: lanes 57 px (1.5 x the old 38), centred with blank space both sides'
 $L2=Get-ChartLayout 1363 150 $false 330;Check ($L2.Lane -eq 57 -and $L2.Left -eq 301) 'waveform on: lanes do not move or change width (it shows in the blank space)'
 $L3=Get-ChartLayout 2200 150 $true 330;Check ($L3.Lane -eq 57 -and $L3.Left -eq (Get-ChartLayout 2200 0 $false 330).Left -and $L3.Panel -eq 330) 'wide window, waveform + panel: lanes stay put, panel at its own width'
 $L4=Get-ChartLayout 1363 150 $true 330;Check ($L4.Lane -eq 57 -and $L4.Panel -eq 280 -and $L4.Left -eq [math]::Floor(1363-760-150-289)) '1920 window, waveform + panel: panel shrinks to its minimum, then the lanes move left only as far as needed'
 $L5=Get-ChartLayout 793 150 $false 330;Check ($L5.Left -eq 0 -and $L5.Lane -eq [math]::Floor((793-76-150)/12)) '1366 window with waveform: lanes get narrower only after moving left is not enough'
 $L6=Get-ChartLayout 793 150 $true 330;Check ($L6.Float -and $L6.Panel -eq 0) '1366 window: the panel pops out (lanes would go under 30 px)'
 $ok=$true;foreach($m in 300..2600){foreach($wv in 0,150){foreach($pn in $false,$true){$x=Get-ChartLayout $m $wv $pn 330;$used=$x.Left+76+12*$x.Lane+$wv+$(if($x.Panel){$x.Panel+9}else{0});if($x.Lane -lt 24 -or $x.Lane -gt 57 -or [math]::Floor($x.Lane) -ne $x.Lane -or $x.Left -lt 0 -or ($x.Lane -gt 24 -and $used -gt $m+0.01) -or ($x.Panel -and $x.Panel -lt 280)){$ok=$false}}}}
 Check $ok 'every width from 300 to 2600 px: whole-pixel lanes 24..57, nothing past the right edge, panel never under 280'
 $ok=$true;foreach($m in 1000..2600){$a0=Get-ChartLayout $m 0 $false 330;$a1=Get-ChartLayout $m 150 $true 330;if(-not $a1.Float -and $a1.Lane -eq 57 -and ($m-$a0.Left-760) -ge 150+289 -and $a1.Left -ne $a0.Left){$ok=$false}}
 Check $ok 'whenever the waveform and the (minimum) panel fit on the right, opening them never moves the lanes'
 Check ($appText.Contains('$ChartPanel.Margin=New-Object System.Windows.Thickness($left,0,0,0)') -and $appText.Contains('$FxDock.Margin=New-Object System.Windows.Thickness(($left+$cw+9.0),0,0,0)') -and -not $appText.Contains('$ChartPanel.Width=494.0')) 'chart placed from the left edge of the middle area; the panel sits right after the chart + waveform' # ---------------------------------------------------------------- D. panel state file
 $script:fxPanelFile=Join-Path $tmp 'SoundPanel.txt';$script:fxFloat=$null
 $script:fxOpen=$true;$script:fxMode='float';$script:fxDockWidth=412.0;$script:fxFloatWidth=520.0;$script:fxFloatHeight=650.0
 Save-FxPanelState
 $script:fxWantOpen=$false;$script:fxMode='dock';$script:fxDockWidth=330.0;$script:fxFloatWidth=430.0;$script:fxFloatHeight=720.0
 Read-FxPanelState
 Check ($script:fxWantOpen -and $script:fxMode -eq 'float' -and $script:fxDockWidth -eq 412 -and $script:fxFloatWidth -eq 520 -and $script:fxFloatHeight -eq 650) 'panel state round trip: open, popped out, widths'
 [IO.File]::WriteAllText($script:fxPanelFile,'open=0;mode=evil;width=99999;floatWidth=10;floatHeight=abc')
 $script:fxMode='dock';Read-FxPanelState
 Check (-not $script:fxWantOpen -and $script:fxMode -eq 'dock' -and $script:fxDockWidth -eq $script:fxDockMax -and $script:fxFloatWidth -eq 520) 'bad values in the state file are clamped or ignored'
 Remove-Item $script:fxPanelFile;$script:fxWantOpen=$false;Read-FxPanelState;Check (-not $script:fxWantOpen) 'no state file: the panel starts closed'
 Check ($appText.Contains("`$script:fxPanelFile=Join-Path `$script:appDir 'SoundPanel.txt'")) 'state file sits next to UiLanguage.txt (editor folder, not the song folder)'
 # ---------------------------------------------------------------- E. values are kept per sound
 $script:fxUi=[pscustomobject]@{Sliders=@{};Boxes=@{}}
 foreach($d in $script:fxDefs){$script:fxUi.Sliders[$d.Key]=[pscustomobject]@{Value=[double]$d.Def};$script:fxUi.Boxes[$d.Key]=[pscustomobject]@{Text=''}}
 $script:fxParamsById=@{};$script:fxCurId=$null;$script:fxRebuilding=$false
 $k1=[string]$script:fxDefs[0].Key;$k2=[string]$script:fxDefs[1].Key
 Switch-FxParamsTo ([pscustomobject]@{Id='0A'})
 $script:fxUi.Sliders[$k1].Value=3.0;$script:fxUi.Sliders[$k2].Value=-2.0
 Switch-FxParamsTo ([pscustomobject]@{Id='0B'})
 $p=Get-FxParams;Check ($script:fxCurId -eq '0B' -and [double]$p[$k1] -eq [double]$script:fxDefs[0].Def) 'switching to another sound starts from neutral values'
 $script:fxUi.Sliders[$k1].Value=1.5
 Switch-FxParamsTo ([pscustomobject]@{Id='0A'})
 $p=Get-FxParams;Check ([double]$p[$k1] -eq 3.0 -and [double]$p[$k2] -eq -2.0) 'switching back brings the first sound''s unsaved values back'
 Switch-FxParamsTo ([pscustomobject]@{Id='0B'});Check ([double](Get-FxParams)[$k1] -eq 1.5) 'and the second sound keeps its own'
 $script:fxRebuilding=$true;Switch-FxParamsTo ([pscustomobject]@{Id='0A'});$script:fxRebuilding=$false
 Check ($script:fxCurId -eq '0B' -and [double](Get-FxParams)[$k1] -eq 1.5) 'a list refresh in progress does not switch or lose values'
 Check ($appText.Contains('$script:fxParamsById=@{};$script:fxVolPending=@{};$script:fxCurId=$null;') -and $appText.Contains('if($script:fxVolPending.ContainsKey([string]$r.Id))')) 'kept values are dropped when another chart is opened; an unapplied volume survives list refreshes'
 # ---------------------------------------------------------------- F. the panel content builds in every language
 foreach($lang in 'zh-TW','en','ja','ko'){
  $script:uiLang=$lang
  $x=[regex]::Match($appText,"(?s)function New-FxContent \{\s*\`$xaml=@'\s*(.*?)\s*'@").Groups[1].Value
  $el=[Windows.Markup.XamlReader]::Parse((Convert-UiXaml $x))
  $names='FxCloseBtn','FxPopBtn','SoundCombo','OrigBtn','VolSlider','VolBox','VolApplyBtn','AdvBtn','AdvPanel','FxRows','PreviewBtn','ResetBtn','SavePresetBtn','LoadPresetBtn','OutA','OutB','OutBText','OutC','OutCText','OverwriteBtn','StatusText'
  Check (@($names|Where-Object {-not $el.FindName($_)}).Count -eq 0) "panel content parses and has all its controls ($lang)"
 }
 $script:uiLang='zh-TW'
 # every new text has its four languages
 $rows=@{};foreach($ln in ($appText -split "`n")){$c=$ln.Split("`t");if($c.Count -eq 4){$rows[$c[0]]=$c}}
 foreach($s in '⇱ 彈出','⇲ 放回旁邊','收起音效調整','拖曳調整面板寬度','視窗太窄，音效調整已改成獨立視窗。','播放中不能試聽，請先按「⏸ 暫停」（F3）。','↪ 把 WAV{0} 在 CY 軌的 Note 移到 RD（Ride）軌（{1} 個）','↩ 把 WAV{0} 在 RD 軌的 Note 移回 CY 軌（{1} 個）','把 WAV{0} 的 {1} 個 Note 從 {2} 軌移到 {3} 軌？','鼓譜編輯區  ·  10 DRUM + BGM + 伴奏'){
  Check ($rows.ContainsKey($s) -and @($rows[$s]|Where-Object {-not $_.Trim()}).Count -eq 0) "four languages: $s"
 }
 # ---------------------------------------------------------------- G. main window wiring
 $win=[regex]::Match($appText,'(?s)<Window [^>]*Title="DTX Chart Editor v.*?</Window>').Value
 Check ($win.Contains('x:Name="MidGrid"') -and $win.Contains('x:Name="FxDock"') -and $win.Contains('x:Name="FxDockHost"') -and $win.Contains('x:Name="FxResizeThumb"')) 'main window has the docked panel next to the chart'
 Check ($appText.Contains("'SoundFxBtn','MidGrid','FxDock','FxDockHost','FxResizeThumb')){Set-Variable")) 'panel controls are looked up by name'
 Check ($appText.Contains('$MidGrid.Add_SizeChanged({UiSafe {Update-ChartLayout}})') -and $appText.Contains('try{Update-ChartLayout}catch')) 'lane width follows window size changes and the first layout'
 Check ([regex]::Matches($appText,'(?m)^\s+Update-ChartLayout$').Count -ge 2) 'waveform on / off recomputes the lane width'
 Check ($appText.Contains('$MidGrid.Parent.Add_SizeChanged({UiSafe {Update-ChartLayout}})') -and $appText.Contains('$mid=[double]$pg.ActualWidth-$fixed')) 'a shrinking window shrinks the lanes (space measured on the main grid, not on the chart itself)'
 Check ($appText.Contains("`$script:fxMode='float';`$script:fxAutoFloated=`$true;Place-FxContent`n") -and $appText.Contains("Log ('SOUNDPANEL_AUTO_DOCK mid='") -and $appText.Contains("`$(if(`$script:fxAutoFloated){'dock'}else{`$script:fxMode})")) 'too narrow: the panel pops out only for now; it docks back when there is room and the saved choice stays docked'
 $script:fxOpen=$true;$script:fxMode='float';$script:fxAutoFloated=$true;$script:fxPanelFile=Join-Path $tmp 'SoundPanel.txt';Save-FxPanelState
 Check ([IO.File]::ReadAllText($script:fxPanelFile) -match 'mode=dock') 'saved while auto-popped-out: the file still says docked'
 $script:fxAutoFloated=$false;$script:fxOpen=$false
 # keyboard: typing in a box never edits the chart; panel keys stay in the panel
 $kd=[regex]::Match($appText,'(?s)\$window\.Add_PreviewKeyDown\(\{param\(\$sender,\$e\).*?\n\}\)').Value
 $iF3=$kd.IndexOf('Key]::F3');$iFx=$kd.IndexOf('if($inFx -and $typing){return}');$iLock=$kd.IndexOf('if(Test-PlaybackEditLocked){$e.Handled=$true;return}')
 Check ($iF3 -ge 0 -and $iFx -gt $iF3 -and $iLock -gt $iFx) 'F3 works everywhere; typing in the panel is not swallowed by the playback lock'
 Check ($kd.Contains('$inFx=[bool]($script:fxOpen -and $FxDock -and $FxDock.IsKeyboardFocusWithin)') -and $kd.Contains('if($inFx){')) 'panel focus: only undo / redo still reach the chart'
 Check ($kd.Contains("if(`$script:toolMode -ne 'Select' -or -not `$script:file -or `$typing){return}")) 'Delete / Ctrl+C/X/V inside any text box edit the text, never the chart'
 Check ($appText.Contains("if(`$e.Key -eq [System.Windows.Input.Key]::F3){if(-not `$e.IsRepeat -and `$script:file){UiSafe {Toggle-DtxPlayback 'F3'}};`$e.Handled=`$true}")) 'F3 also plays / pauses from the popped-out window'
 # library click and right-click
 Check ([regex]::Matches($appText,'Select-FxSound \(@\(\[string\]\$script:selectedWav\)\+@\(\$ids\)\)').Count -eq 2) 'clicking / selecting a library sound switches the panel to it'
 Check ($appText.Contains("@{From='16';To='19';") -and $appText.Contains("@{From='19';To='16';") -and $appText.Contains('Move-SoundNotesToChannel $p[0] $p[1] $p[2]')) 'library right-click: move a sound''s notes CY -> RD and back'
 # preview never runs while the chart plays
 Check ([regex]::Matches($appText,"Set-FxStatus \(T '播放中不能試聽，請先按「⏸ 暫停」（F3）。'\);return").Count -eq 2) 'both previews refuse (with a message) while the chart plays'
 Check ($appText.Contains('function Show-SoundFxWindow { Open-FxPanel }') -and -not ($appText -match 'Title="🎚 音效調整"[^>]*>\s*<Grid Margin="14">')) 'the modal 音效調整 window is gone; toolbar and right-click open the panel'
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
Write-Host ("ALL PASSED: $($script:passed) checks (ride lane, lane width, side panel)") -ForegroundColor Green
