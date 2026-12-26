# v0.9: UI language switch (繁體中文 / English / 日本語 / 한국어). Static checks + the REAL lookup functions; does not start WPF.
param([switch]$Pause)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root 'App\DTXChartEditor.ps1'
function Sha([string]$s){$h=[Security.Cryptography.SHA256]::Create();try{return -join @($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($s))|ForEach-Object{$_.ToString('X2')})}finally{$h.Dispose()}}

$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
try{
 Check (Test-Path -LiteralPath $source) 'App\DTXChartEditor.ps1 present'
 $bytes=[IO.File]::ReadAllBytes($source)
 Check ($bytes.Length -gt 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'editor saved as UTF-8 with BOM'
 $tokens=$null;$errs=$null
 $ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
 if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
 Check $true 'editor parses'
 $src=[IO.File]::ReadAllText($source)
 function Fn($a,$n){$m=@($a.FindAll({param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n},$true));if($m.Count -ne 1){throw ('function '+$n+' count '+$m.Count)};return $m[0].Extent.Text}
 # --- author mark preserved exactly (reference hash of the three data lines + Initialize-AuthorMark, taken from the original editor)
 $am=@('authorMarkPng','authorMarkTag','authorMarkSum' | ForEach-Object {[regex]::Match($src,'(?m)^\$script:'+$_+'=''[^'']*''').Value}) -join "`n"
 Check ((Sha ($am+"`n"+(Fn $ast 'Initialize-AuthorMark').Replace("`r`n","`n"))) -eq 'CC9B11CDE3517112A0C6B6A9E5C409CC3B9B41662B35E4B7CCE978FA6EE60D75') 'author mark data and Initialize-AuthorMark unchanged'
 Check ($src -match '(?m)^\[void\]\(Initialize-AuthorMark \$window\)') 'Initialize-AuthorMark still runs at startup'
 Check ($src.Substring(0,4000).Contains('AUTHOR ATTRIBUTION NOTICE')) 'attribution notice kept in header'
 # --- version
 Check ($src.Contains('Title="DTX Chart Editor v0.9.5"')) 'window title says v0.9.5'
 Check ($src.Contains('<TextBlock Text=" · v0.9.5"')) 'header label says v0.9.5'
 # --- DTX encodings untouched: every line that picks a text encoding matches the original editor (reference hash)
 $encRe='(?m)^.*(GetEncoding\(|Encoding\]::(Default|GetEncoding)|-Encoding\s).*$'
 $ea=@([regex]::Matches($src,$encRe) | ForEach-Object {$_.Value.Trim()} | Sort-Object)
 # 2026-12-26: only the set.def writer changed (it now reads set.def with Read-SetDefText, keeping UTF-16 and each line ending); the DTX encoding lines are the same
Check ($ea.Count -eq 5 -and (Sha ($ea -join "`n")) -eq 'AE1A31D130BF7D5DA2ECF9E5838DB6ED617942C33A6AF58762FE6F324509ED9E') ('file encoding lines unchanged ('+$ea.Count+')')
 # --- lookup table + real functions
 $asg=@($ast.FindAll({param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:uiTextData'},$true))
 Check ($asg.Count -eq 1) 'one UI text table'
 Invoke-Expression $asg[0].Extent.Text
 function Log($s){}
 foreach($n in 'ConvertFrom-UiTextField','Initialize-UiText','T','Convert-UiXaml','ConvertTo-UiXmlText'){Invoke-Expression (Fn $ast $n)}
 Initialize-UiText
 Check ($script:uiTextCount -gt 1200) ('table has '+$script:uiTextCount+' entries')
 $badRows=@(($script:uiTextData -split "`r?`n") | Where-Object {$_ -ne '' -and $_.Split("`t").Count -ne 4})
 Check ($badRows.Count -eq 0) 'every table row has zh / en / ja / ko'
 $ph=[regex]'\{\d+[^}]*\}'
 $bad=0
 foreach($k in $script:uiText['en'].Keys){
  $want=(@($ph.Matches($k) | ForEach-Object {$_.Value} | Sort-Object) -join ',')
  foreach($l in 'en','ja','ko'){ $got=(@($ph.Matches($script:uiText[$l][$k]) | ForEach-Object {$_.Value} | Sort-Object) -join ','); if($got -ne $want){$bad++;Write-Host ('  placeholder mismatch '+$l+': '+$k)} }
 }
 Check ($bad -eq 0) 'format placeholders {0} {1:D3} ... kept in every language'
 $script:uiLang='zh-TW'
 Check ((T '刪除') -ceq '刪除') 'zh-TW returns the original text'
 $script:uiLang='en'
 Check ((T '刪除') -ceq 'Delete' -and (T '刪除' 'ja') -ceq '削除' -and (T '刪除' 'ko') -ceq '삭제') 'T translates en / ja / ko'
 Check ((T 'not in table 123') -ceq 'not in table 123') 'unknown text falls back unchanged'
 Check (('{0:D3}' -f 7) -eq '007' -and ((T '小節 {0:D3}') -f 7) -eq 'Bar 007') 'translated format string still formats'
 # --- every XAML window converts to valid XML in every language
 $here=@($ast.FindAll({param($x) $x -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $x.StringConstantType -eq 'SingleQuotedHereString' -and $x.Value.TrimStart().StartsWith('<Window')},$true))
 Check ($here.Count -ge 9) ('found '+$here.Count+' XAML windows')
 foreach($l in 'zh-TW','en','ja','ko'){
  $script:uiLang=$l;$ok=0;$left=0
  foreach($h in $here){$x=Convert-UiXaml $h.Value;[void]([xml]$x);$ok++;if($l -eq 'en'){$left+=[regex]::Matches($x,'\b(?:Content|Text|ToolTip|Header|Title)="[^"]*[一-鿿][^"]*"').Count}}
  Check ($ok -eq $here.Count) ('all XAML valid after converting to '+$l)
  if($l -eq 'en'){Check ($left -eq 0) 'English XAML has no untranslated Chinese labels'}
 }
 # On Windows (STA): really load every converted window with WPF, in every language
 if($env:OS -eq 'Windows_NT' -and [Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA'){
  Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
  foreach($l in 'zh-TW','en','ja','ko'){
   $script:uiLang=$l;$n=0
   foreach($h in $here){$w=[Windows.Markup.XamlReader]::Parse((Convert-UiXaml $h.Value));if($w){$n++;try{$w.Close()}catch{}}}
   Check ($n -eq $here.Count) ('WPF loads all '+$n+' windows in '+$l)
  }
 } else {Write-Host 'INFO: WPF load check skipped (needs Windows PowerShell in STA)'}
 $script:uiLang='en'
 $mainX=Convert-UiXaml ($here | Where-Object {$_.Value.Contains('x:Name="AuthorMark"')} | Select-Object -First 1).Value
 Check ($mainX.Contains('x:Name="AuthorMark"') -and $mainX.Contains('x:Name="LangCombo"')) 'main window keeps AuthorMark and has LangCombo'
 Check ($src.Contains("[xml]`$xaml=(Convert-UiXaml @'")) 'main window XAML goes through Convert-UiXaml'
 Check (([regex]::Matches($src,'XamlReader\]::Parse\(\$xaml\)')).Count -eq 0) 'every dialog XAML goes through Convert-UiXaml'
 Check ($src.Contains("Join-Path `$script:appDir 'UiLanguage.txt'")) 'language choice saved in UiLanguage.txt'
 foreach($n in 'Set-UiLanguage'){[void](Fn $ast $n)}
 Check $true 'Set-UiLanguage defined once'
 Write-Host ('Completed: '+$script:total+' checks passed.') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}
if($Pause){Read-Host 'Press Enter to close'}
