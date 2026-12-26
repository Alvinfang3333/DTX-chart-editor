# v0.9.5: after a freeze that left no trace (2026-12-25). Checks that
#  - every WinForms file / folder dialog is shown with the editor window as its owner (Get-FormsOwner), so it cannot end up
#    behind other windows or on another screen while the editor is locked;
#  - the UI watchdog (Modules\DtxUiWatch.cs) compiles, is started when the window loads, and writes only Logs\UiWatch.log;
#  - a blocked dispatcher is reported (UI_STALL / UI_STALL_END) by the real watchdog class, without a window.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms,System.Drawing
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$app=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'),[Text.Encoding]::UTF8)
$n=0;function Check([bool]$ok,[string]$what){$script:n++;if(-not $ok){throw "FAIL $what"};Write-Host "PASS $what"}
$ast=[Management.Automation.Language.Parser]::ParseInput($app,[ref]$null,[ref]$null)
# every .ShowDialog() whose result is compared with a WinForms DialogResult must pass an owner
$calls=@($ast.FindAll({param($x) $x -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $x.Member.Extent.Text -eq 'ShowDialog'},$true))
$forms=@($calls|Where-Object {$p=$_.Parent;$p -is [Management.Automation.Language.BinaryExpressionAst] -and $p.Right.Extent.Text -match "DialogResult\]::OK|^'OK'$"})
Check ($forms.Count -ge 20) "found the WinForms dialogs ($($forms.Count))"
$bare=@($forms|Where-Object {-not $_.Arguments -or $_.Arguments.Count -eq 0})
Check ($bare.Count -eq 0) ('every WinForms dialog has an owner'+$(if($bare.Count){': line '+(($bare|ForEach-Object {$_.Extent.StartLineNumber}) -join ',')}))
Check (@($forms|Where-Object {$_.Arguments[0].Extent.Text -ne '(Get-FormsOwner)'}).Count -eq 0) 'the owner is always Get-FormsOwner'
$fn=$ast.Find({param($x) $x -is [Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Get-FormsOwner'},$true)
Check ($null -ne $fn -and $fn.Extent.Text.Contains('OwnedWindows') -and $fn.Extent.Text.Contains("WindowState='Normal'")) 'Get-FormsOwner: the active editor window, a minimised editor is restored first'
. ([scriptblock]::Create($fn.Extent.Text));$window=$null
Check ($null -eq (Get-FormsOwner)) 'Get-FormsOwner without a window: no owner, no error'
# watchdog
$cs=Join-Path $root 'Modules/DtxUiWatch.cs'
Check (Test-Path $cs) 'Modules\DtxUiWatch.cs is there'
if(-not ('DtxUiWatch' -as [type])){Add-Type -Path $cs -ReferencedAssemblies WindowsBase,System.Windows.Forms,System.Drawing}
Check (('DtxUiWatch' -as [type]) -and ('DtxWin32Owner' -as [type])) 'the watchdog compiles'
$src=[IO.File]::ReadAllText($cs)
Check (-not $src.Contains('EditorSession.log') -and $app.Contains("Join-Path `$script:logDir 'UiWatch.log'")) 'it writes its own file (Logs\UiWatch.log), never the session log'
Check ($app.Contains("`$window.Add_Loaded({Log 'WPF_WINDOW_LOADED';Start-UiWatch;")) 'started when the window loads'
Check ($app.Contains('[DtxUiWatch]::Op=')) 'UiSafe records what is running'
# the real class against a real dispatcher thread that is blocked for 7 s
$log=Join-Path ([IO.Path]::GetTempPath()) ('UiWatchTest_'+[Guid]::NewGuid().ToString('N')+'.log')
if(-not ('UwTest' -as [type])){Add-Type -ReferencedAssemblies WindowsBase -TypeDefinition 'using System;using System.Threading;using System.Windows.Threading;public static class UwTest{public static Dispatcher Start(){var ev=new ManualResetEvent(false);Dispatcher d=null;var t=new Thread(()=>{d=Dispatcher.CurrentDispatcher;ev.Set();Dispatcher.Run();});t.SetApartmentState(ApartmentState.STA);t.IsBackground=true;t.Start();ev.WaitOne(5000);return d;}public static void Block(Dispatcher d,int ms){d.BeginInvoke(new Action(()=>Thread.Sleep(ms)));}}'}
$script:disp=[UwTest]::Start()
[DtxUiWatch]::Op='test: blocked on purpose'
[DtxUiWatch]::Start($script:disp,$log,[IntPtr]::Zero)
Start-Sleep -Seconds 3
Check (-not (Test-Path $log)) 'nothing written while the thread answers'
[UwTest]::Block($script:disp,7000)
Start-Sleep -Seconds 10
$c=@();if(Test-Path $log){$c=@(Get-Content $log -Encoding UTF8)}
Check (@($c -match 'UI_STALL over 5 s, op=test: blocked on purpose').Count -eq 1) 'a 7 s block is reported once, with what was running'
Check (@($c -match 'UI_STALL_END ms=\d+').Count -eq 1) 'and the end is reported with how long it took'
$ms=[int]([regex]::Match(($c -match 'UI_STALL_END')[0],'ms=(\d+)').Groups[1].Value)
Check ($ms -ge 5000 -and $ms -le 9000) "the length is about right ($ms ms)"
$script:disp.InvokeShutdown();try{Remove-Item $log -Force}catch{}
Write-Host "ALL PASSED: $n checks (dialog owners, UI watchdog)" -ForegroundColor Green
