# 2026-12-10: (1) BPM-change marks (red line, "!" by the bar number, "145.5 BPM") and anchor tempo
# suspects (orange "?") stay visible WHILE PLAYING (the C# playback renderer draws them too);
# (2) the new-file window shows a clickable Discord (DC) link at the top right + a questions / bug-report
# note, with no link hidden inside a button.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$src=[IO.File]::ReadAllText($source,[Text.Encoding]::UTF8)
try{
# ---------------- A. which marks the playback renderer gets
function Log([string]$s){}
foreach($n in 'Get-BpmChangeLines','Format-BpmValue','Get-RendererTempoMarks','Sync-RendererMarks','Sync-RendererTempoMarks'){Invoke-Expression (Fn $n)}
$script:bpmMarkMap=[pscustomobject]@{BarBeats=[double[]]@(0,4,8,12,16,20)}
function Get-BpmMarksCached{@{2=@([pscustomobject]@{Beat=1.0;From=120.0;To=145.5},[pscustomobject]@{Beat=3.0;From=145.5;To=150.0})}}
$script:anchors=@()
$tm=Get-RendererTempoMarks
Check ($tm.Count -eq 2 -and $tm[0].Bar -eq 2 -and $tm[0].Fraction -eq 0 -and $tm[0].Label -eq '145.5 BPM' -and $tm[0].Kind -eq 0 -and $tm[1].Fraction -eq 0.5 -and $tm[1].Label -eq '150 BPM') 'BPM changes -> red marks for playback, same positions and labels as the edit view'
$script:tempoSuspectRatio=0.02;$script:tempoSuspectMs=50.0
$script:anchors=@(1,2,3)
function Get-AnchorViewMap{$script:bpmMarkMap}
function Get-BgmAudioZero($m){0.0}
function Get-AnchorTempoSuspects($a,$m,$z,$r,$ms){$o=@([pscustomobject]@{Bar=3;Beat=2.0;Change=0.031},[pscustomobject]@{Bar=4;Beat=0.0;Change=-0.05});return ,$o}
$tm=Get-RendererTempoMarks
$q=@($tm | Where-Object {$_.Kind -eq 1})
Check ($q.Count -eq 2 -and $q[1].Label.Contains('-5.0%') -and $q[0].Bar -eq 3 -and $q[0].Fraction -eq 0.5 -and $q[0].Label.Contains('+3.1%')) 'anchor tempo suspect -> orange "?" mark for playback'
function Get-BpmMarksCached{throw 'broken map'}
$script:anchors=@()
Check ((Get-RendererTempoMarks).Count -eq 0) 'a broken tempo map gives no marks instead of stopping playback'
Check ((Fn 'Sync-RendererMarks').Contains('Sync-RendererTempoMarks')) 'every marks refresh (playback start, bookmarks, anchors) also sends the BPM marks'
Check ($src.Contains("'DtxMarkLine','DtxTempoMark'")) 'the editor checks the new C# type after compiling'
$dc=Fn 'Draw-ChartCore'
Check (-not $src.Contains('in @(Get-BpmChangeLines') -and -not $src.Contains('in @(Get-AnchorTempoSuspects') -and -not $src.Contains('in @(Get-RendererTempoMarks')) 'two BPM changes / suspects in one bar no longer break drawing (lists are not wrapped in @())'
Check ($dc.Contains('if($script:smoothRenderer){return}')) '(why) the edit-view drawing is skipped while the C# renderer plays'

# ---------------- B. the real C# renderer draws them
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
Add-Type -Path (Join-Path $root 'Modules\DtxSmoothRenderer.cs') -ReferencedAssemblies PresentationFramework,PresentationCore,WindowsBase,System.Xaml,System.Core
Add-Type -TypeDefinition 'public class DtxFakeClock { public double PositionSeconds { get { return 4.0; } } }'
$canvas=New-Object System.Windows.Controls.Canvas
$canvas.Width=700;$canvas.Height=800
$canvas.Measure((New-Object System.Windows.Size(700,800)));$canvas.Arrange((New-Object System.Windows.Rect(0,0,700,800)))
$tp=New-Object DtxTempoPoint;$tp.Beat=0;$tp.Seconds=0;$tp.Bpm=120
$lanes=[string[]]@('#FF0000','#00FF00','#0000FF','#FFFF00','#FF00FF','#00FFFF','#888888','#AA0000','#00AA00','#0000AA','#AAAA00')
$r=New-Object DtxSmoothRenderer($canvas,(New-Object DtxFakeClock),[double[]]@(0,4,8,12,16,20,24,28),[DtxTempoPoint[]]@($tp),[DtxVisualNote[]]@(),$lanes,288.0,24.0)
function Get-DrawCount{$img=$canvas.Children[0].Children[0];return $img.Source.Drawing.Children.Count}
$before=Get-DrawCount
$m1=New-Object DtxTempoMark;$m1.Bar=2;$m1.Fraction=0.25;$m1.Label='145.5 BPM';$m1.Kind=0
$m2=New-Object DtxTempoMark;$m2.Bar=3;$m2.Fraction=0.5;$m2.Label='⚠ +3.1%';$m2.Kind=1
$r.SetTempoMarks([DtxTempoMark[]]@($m1,$m2))
$after=Get-DrawCount
Check ($r.TempoMarkCount -eq 2 -and $after -ge $before+6) ('playback renderer draws the red line, "!", BPM label and the orange "?" ('+$before+' -> '+$after+' drawing items)')
$many=[DtxTempoMark[]]@(for($i=0;$i -lt 400;$i++){$x=New-Object DtxTempoMark;$x.Bar=($i%7);$x.Fraction=($i%16)/16.0;$x.Label='150 BPM';$x.Kind=($i%2);$x})
$sw=[Diagnostics.Stopwatch]::StartNew();$r.SetTempoMarks($many);$sw.Stop()
Check ($sw.ElapsedMilliseconds -lt 250) ('400 marks redraw in '+$sw.ElapsedMilliseconds+' ms (redraw happens only every 2 bars while playing)')
$r.SetTempoMarks($null)
Check ($r.TempoMarkCount -eq 0 -and (Get-DrawCount) -eq $before) 'clearing the marks removes them again'
$r.Dispose()
$cs=[IO.File]::ReadAllText((Join-Path $root 'Modules\DtxSmoothRenderer.cs'))
Check ($cs.Contains('#CCFF3B3B') -and $cs.Contains('#FF9F1C') -and $cs.Contains('#FF8A8A')) 'same colours as the edit view (red line, orange "?", pink label)'

# ---------------- C. new-file window: DC link at the top right, no link in a button
$fn=Fn 'Show-NewProjectBgmReminder'
$x=[regex]::Match($fn,"(?s)@'(.*?)'@").Groups[1].Value
Check ($x.Contains('<Hyperlink x:Name="DcLink"') -and $x.Contains('HorizontalAlignment="Right" VerticalAlignment="Top"')) 'clickable DC link text at the top right'
Check (-not $x.Contains('DcBtn') -and -not ([regex]::IsMatch($x,'<Button[^>]*(DC|Discord)'))) 'no DC button (the link is not hidden inside a button)'
Check ($x.Contains('使用上有問題，可以到 DC 提問') -and $x.Contains('Bug／修改建議回報')) 'questions + bug / suggestion report notes'
Check ($fn.Contains('$dcLink.Add_Click({UiSafe {Log ''NEW_FILE_DC_LINK_CLICK'';Open-DiscordLink}})') -and $fn.Contains('$dcLink.ToolTip=$script:discordUrl')) 'clicking the link opens Discord in the default browser; hovering shows the address'
Check ((Fn 'Open-DiscordLink').Contains('Start-Process $script:discordUrl')) 'one shared Discord address for every DC link'
$url=[regex]::Match($src,"(?m)^\`$script:discordUrl='([^']*)'").Groups[1].Value
Check ($url -match '^https://discord\.gg/[A-Za-z0-9]+$') ('Discord address is a public invite link: '+$url)
Check (([regex]::Matches($src,'https://discord\.gg/[A-Za-z0-9]+') | ForEach-Object Value | Sort-Object -Unique).Count -eq 1) 'only one Discord invite in the program'
Add-Type -AssemblyName PresentationFramework
$w=[Windows.Markup.XamlReader]::Parse($x)
Check ($null -ne $w.FindName('DcLink') -and $null -ne $w.FindName('DcLinkText') -and $null -ne $w.FindName('OkBtn')) 'new-file window XAML loads'
foreach($k in '💬 Discord（DC）','❓ 使用上有問題，可以到 DC 提問。','🐞 Bug／修改建議回報：請到 DC 說明你做了什麼、看到什麼，最好附上 Logs 資料夾裡的紀錄檔。','（DC 連結在這個視窗的右上角，點一下會用預設瀏覽器開啟）','🔊 匯入音效檔','📁 匯入音效資料夾'){
 $row=[regex]::Match($src,'(?m)^'+[regex]::Escape($k)+'\t([^\t\n]+)\t([^\t\n]+)\t([^\t\n]+)$')
 Check ($row.Success) ('EN / JA / KO text for: '+$k)
}
# ---------------- W. 2026-12-23: pressing 〰 (waveform) while playing crashed the editor
# (Checked -> put back -> Unchecked -> put back -> ... call-depth overflow). Real WPF CheckBox
# with the editor's own handler lines, toggled while the playback lock is on and off.
Add-Type -AssemblyName PresentationFramework
function UiSafe([scriptblock]$b){& $b}
$script:wvLog=@();function Log([string]$s){$script:wvLog+=$s}
$script:wvCalls=@();function Set-WaveformVisible([bool]$on){$script:wvCalls+=$on;$script:waveEnabled=$on}
$script:playbackEditLocked=$true;function Test-PlaybackEditLocked{[bool]$script:playbackEditLocked}
$status=New-Object System.Windows.Controls.TextBlock
$WaveBox=New-Object System.Windows.Controls.CheckBox
$script:waveEnabled=$false
Invoke-Expression (Fn 'Invoke-WaveBoxToggle')
$script:waveBoxReverting=$false
$hl=@(($src -split "`r?`n") | Where-Object {$_ -match '^\$WaveBox\.Add_(Un)?Checked\('})
Check ($hl.Count -eq 2) 'the waveform box has exactly one Checked and one Unchecked handler'
foreach($h in $hl){Invoke-Expression $h}
$WaveBox.IsChecked=$true
Check ($WaveBox.IsChecked -eq $false -and $script:wvCalls.Count -eq 0) 'while playing: ticking 〰 does not crash, the box goes back to off, the waveform is not switched'
Check ($status.Text -eq '播放中不能切換波形，請先按「⏸ 暫停」（F3）。' -and @($script:wvLog | Where-Object {$_ -like 'WAVEFORM_TOGGLE_REFUSED_PLAYING*'}).Count -eq 1) 'while playing: a short status-bar note instead of a message box, logged once'
$script:playbackEditLocked=$false
$WaveBox.IsChecked=$true
Check ($WaveBox.IsChecked -eq $true -and $script:waveEnabled -and $script:wvCalls.Count -eq 1) 'stopped: ticking 〰 shows the waveform'
$script:playbackEditLocked=$true;$status.Text=''
$WaveBox.IsChecked=$false
Check ($WaveBox.IsChecked -eq $true -and $script:waveEnabled -and $script:wvCalls.Count -eq 1 -and $status.Text -ne '') 'while playing: unticking 〰 does not crash and the box stays on, matching the visible waveform'
for($k=0;$k -lt 50;$k++){$WaveBox.IsChecked=-not $WaveBox.IsChecked}
Check ($WaveBox.IsChecked -eq $true -and $script:wvCalls.Count -eq 1 -and -not $script:waveBoxReverting) '50 fast clicks while playing: no crash, state unchanged, guard released'
$script:playbackEditLocked=$false
$WaveBox.IsChecked=$false
Check ($WaveBox.IsChecked -eq $false -and -not $script:waveEnabled -and $script:wvCalls.Count -eq 2) 'after playback: unticking hides the waveform again'
Check ($src -notmatch 'Add_(Un)?Checked\(\{[^\n]*Test-PlaybackEditLocked\)\{\$(\w+)\.IsChecked=') 'no checkbox handler puts its own box back without a guard'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red
 Write-Host $_.ScriptStackTrace
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}
if($Pause){Read-Host 'Press Enter to close'}
