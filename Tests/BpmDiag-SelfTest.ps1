# v0.7.0: BPM diagnostic self-test. Compiles DtxBpmDiag.cs for real, then verifies it on synthetic audio.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
try {
$source=Join-Path $root 'Modules/DtxBpmDiag.cs'
$refs=New-Object 'System.Collections.Generic.List[string]'
foreach($name in 'System','System.Core'){
    $a=[AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq $name -and $_.Location } | Select-Object -First 1
    if(-not $a){$a=[System.Reflection.Assembly]::Load($name)}
    [void]$refs.Add([string]$a.Location)
}
# PowerShell 7 (.NET Core): Add-Type supplies its own default references; the 5.1 System/System.Core files would conflict.
if($PSVersionTable.PSEdition -eq 'Core'){$refs.Clear()}
$errs=@()
if(-not ('BpmDiag' -as [type])){if($refs.Count -gt 0){Add-Type -Path $source -ReferencedAssemblies ([string[]]$refs.ToArray()) -ErrorAction Stop -ErrorVariable errs}else{Add-Type -Path $source -ErrorAction Stop -ErrorVariable errs}}
Check ([bool]('BpmDiag' -as [type])) 'DtxBpmDiag.cs compiles and BpmDiag loads'

# Pseudo-random 16th-note chart, 40 bars, BPM 150 (fixed seed, reproducible).
$rnd=New-Object System.Random 12345
$dir=Join-Path ([IO.Path]::GetTempPath()) ('bpmdiag_test_'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $dir)
$dtx=Join-Path $dir 'test.dtx'
$sb=New-Object System.Text.StringBuilder
[void]$sb.AppendLine('#TITLE BpmDiag SelfTest');[void]$sb.AppendLine('#BPM 150');[void]$sb.AppendLine('#WAV01 bgm.wav')
for($bar=1;$bar -le 40;$bar++){
    $id=('{0:D3}' -f $bar)
    foreach($ch in '12','13','11'){
        $line=''
        for($i=0;$i -lt 16;$i++){
            $p=if($ch -eq '11'){0.5}elseif($ch -eq '12'){0.3}else{0.35}
            if($rnd.NextDouble() -lt $p){$line+='01'}else{$line+='00'}
        }
        if($line -notmatch '01'){$line='01'+$line.Substring(2)}
        [void]$sb.AppendLine(('#{0}{1}:{2}' -f $id,$ch,$line))
    }
}
[IO.File]::WriteAllText($dtx,$sb.ToString(),(New-Object System.Text.UTF8Encoding($false)))
$len=40*1.6+8   # 40 bars at 150 BPM = 64 s
$x=[BpmDiag]::SynthFromChart($dtx,1.0,0.0,$len+8,1)
$r=[BpmDiag]::AnalyseSamples($dtx,$x,22050,$null)
Check ([math]::Abs($r.StretchRatio-1.0) -lt 0.0007) ('unstretched audio: ratio stays 1 (got '+$r.StretchRatio+')')
Check ($r.HasOffset) 'unstretched audio: offset found'
Check ([math]::Abs($r.OffsetMs) -lt 15) ('unstretched audio: offset ~0 ms (got '+$r.OffsetMs+')')
Check (-not $r.HasSuggest) 'unstretched audio: no BPM suggestion'

$x=[BpmDiag]::SynthFromChart($dtx,1.03,0.0,$len*1.03+8,2)
$r=[BpmDiag]::AnalyseSamples($dtx,$x,22050,$null)
Check ([math]::Abs($r.StretchRatio-1.03) -lt 0.001) ('3% stretched audio: ratio recovered (got '+$r.StretchRatio+')')

$x=[BpmDiag]::SynthFromChart($dtx,1.0,0.08,$len+8,3)
$r=[BpmDiag]::AnalyseSamples($dtx,$x,22050,$null)
Check ([math]::Abs([math]::Abs($r.OffsetMs)-80) -lt 15) ('80 ms late audio: offset recovered (got '+$r.OffsetMs+')')
# BGM note placed off-beat (0.5 s into bar 1): audio starts at the BGM note, so true offset is 0 ms.
$dtxB=Join-Path $dir 'bgm_offbeat.dtx'
[IO.File]::WriteAllText($dtxB,([IO.File]::ReadAllText($dtx)+"#00001:0000000000ZZ00000000000000000000`n"),(New-Object System.Text.UTF8Encoding($false)))
$x=[BpmDiag]::SynthFromChart($dtxB,1.0,-0.5,$len+8,4)
$r=[BpmDiag]::AnalyseSamples($dtxB,$x,22050,$null)
Check ($r.HasBgmNote -and [math]::Abs($r.BgmNoteSec-0.5) -lt 0.002) ('BGM note time read (got '+$r.BgmNoteSec+')')
Check ([math]::Abs($r.OffsetMs) -lt 15) ('off-beat BGM, audio starts at BGM: offset ~0 (got '+$r.OffsetMs+')')
# same audio but chart header says #BGMADJUST 30 -> BGM plays 30 ms later -> audio now 30 ms late
$dtxC=Join-Path $dir 'bgm_adj.dtx'
[IO.File]::WriteAllText($dtxC,("#BGMADJUST: 30`n"+[IO.File]::ReadAllText($dtxB)),(New-Object System.Text.UTF8Encoding($false)))
[BpmDiag]::BgmAdjustSign=1.0
$r=[BpmDiag]::AnalyseSamples($dtxC,$x,22050,$null)
Check ([math]::Abs($r.CurAdjustMs-30) -lt 0.01) 'current #BGMADJUST read'
Check ([math]::Abs($r.OffsetMs-30) -lt 12) ('with #BGMADJUST 30: offset ~+30 (got '+$r.OffsetMs+')')
$txt=[BpmDiag]::Render($r)
Check (-not [string]::IsNullOrWhiteSpace($txt)) 'report renders'

# Source guards (read-only module + required warning text + warning comes after Run is pressed).
$ps=[IO.File]::ReadAllText((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
Check ($ps.Contains('不要調皮喔,故意放入不同歌曲造成BPM誤差,自行承擔')) 'warning text present (user wording)'
$i1=$ps.IndexOf('不要調皮喔');$i2=$ps.IndexOf('[BpmDiag]::Start(')
Check ($i1 -gt 0 -and $i2 -gt $i1) 'warning is shown before the analysis starts'
$cs=[IO.File]::ReadAllText($source)
Check ($cs -notmatch 'File\.(WriteAll|Delete|Move|Copy)|StreamWriter|File\.Create') 'C# module never writes or deletes files (read-only)'
# v0.7.0 apply helpers: run the REAL functions from the editor source.
$tokens=$null;$perr=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})),[ref]$tokens,[ref]$perr)
if($perr.Count -gt 0){throw ('Syntax errors: '+($perr | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
function Fn([string]$name){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
    return $m[0].Extent.Text
}
foreach($name in 'Get-BgmAdjustMs','Set-HeaderLine','Get-ChartBaseBpm'){Invoke-Expression (Fn $name)}
$script:lines=[string[]]@('#TITLE x','#BPM: 200','#WAV01: bgm.wav','#00112: 0100','#00201: 01')
Check ((Get-BgmAdjustMs) -eq 0) 'no #BGMADJUST -> 0'
Set-HeaderLine '(?i)^\s*#BGMADJUST(?:\s*:|\s+\S|\s*$)' '#BGMADJUST: 168'
Check ((Get-BgmAdjustMs) -eq 168) '#BGMADJUST inserted and read back'
Check ($script:lines.Count -eq 6) 'exactly one line added'
$idx=[array]::IndexOf($script:lines,'#BGMADJUST: 168')
Check ($idx -gt 0 -and $idx -lt [array]::IndexOf($script:lines,'#00112: 0100')) 'inserted in the header, before note data'
Set-HeaderLine '(?i)^\s*#BGMADJUST(?:\s*:|\s+\S|\s*$)' '#BGMADJUST: -40'
Check ((Get-BgmAdjustMs) -eq -40 -and $script:lines.Count -eq 6) 'replace keeps a single line (negative ok)'
Set-HeaderLine '(?i)^\s*#BGMADJUST(?:\s*:|\s+\S|\s*$)' $null
Check ((Get-BgmAdjustMs) -eq 0 -and $script:lines.Count -eq 5) 'value 0 removes the line'
Check ((Get-ChartBaseBpm) -eq 200) 'base BPM read'
Set-HeaderLine '^\s*#BPM(?:\s*:|\s+\S)' '#BPM: 200.8'
Check ((Get-ChartBaseBpm) -eq 200.8 -and $script:lines.Count -eq 5 -and $script:lines[1] -eq '#BPM: 200.8') 'base BPM replaced in place'
$tl=Fn 'Get-DtxPlaybackTimeline'
Check ($tl.Contains('Get-BgmAdjustMs') -and $tl.Contains('bgmAdjustSign')) 'playback timeline applies BGM adjust'
foreach($name in 'Apply-BgmAdjust','Apply-BaseBpm'){
    $b=Fn $name
    Check ($b.Contains('Save-UndoState') -and $b.Contains('Complete-UndoState')) ($name+' is undoable')
}
$sw=Fn 'Show-BpmDiagWindow'
$ia=Fn 'Invoke-BpmDiagApplyAdjust'
Check ($sw.Contains("'YesNo'") -and $sw.Contains('Invoke-BpmDiagApplyAdjust') -and $sw.Contains('Apply-BaseBpm') -and $ia.IndexOf('Confirm-BpmDiagApply') -gt 0 -and $ia.IndexOf('Confirm-BpmDiagApply') -lt $ia.IndexOf('Invoke-BgmPlacement')) 'apply buttons confirm before writing'
Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
$code=0
} catch {
    Write-Host ('SELF-TEST FAILED: '+$_.Exception.Message) -ForegroundColor Red
    foreach($e in @($errs)){Write-Host ('  compiler: '+$e.ToString()) -ForegroundColor Red}
    $code=1
}
if($Pause){Read-Host 'Press Enter'}
exit $code
