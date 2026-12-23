# Download official NAudio 1.10.0 (.NET Framework-compatible) from NuGet.
# Explicit user action required; no untrusted executables are run.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$lib=Join-Path $root 'Lib'
$dest=Join-Path $lib 'NAudio.dll'
New-Item -ItemType Directory -Force -Path $lib | Out-Null
if(Test-Path -LiteralPath $dest) {
    $existing=[Reflection.AssemblyName]::GetAssemblyName($dest)
    if($existing.Name -eq 'NAudio' -and $existing.Version.Major -eq 1 -and $existing.Version.Minor -eq 10){
        Write-Host ('NAudio 1.10 already present: '+$dest)
        return
    }
    throw ('Lib\NAudio.dll exists but is not NAudio 1.10 ('+$existing.FullName+'). It was NOT overwritten.')
}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$work=Join-Path ([IO.Path]::GetTempPath()) ('DTX_NAudio_'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $pkg=Join-Path $work 'naudio.1.10.0.nupkg'
    $sources=@('https://api.nuget.org/v3-flatcontainer/naudio/1.10.0/naudio.1.10.0.nupkg',
               'https://www.nuget.org/api/v2/package/NAudio/1.10.0')
    $downloaded=$false
    foreach($url in $sources){
        try {
            Write-Host ('Downloading NAudio 1.10 from '+$url)
            Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $pkg -TimeoutSec 45 -ErrorAction Stop
            if((Get-Item -LiteralPath $pkg).Length -gt 10000){$downloaded=$true;break}
        } catch {Write-Warning ($_.Exception.Message)}
    }
    if(-not $downloaded){throw '無法從官方 NuGet 下載 NAudio 1.10；請確認網路連線，或將原本可運作的 NAudio.dll 複製到 Lib 資料夾。'}
    $archive=[System.IO.Compression.ZipFile]::OpenRead($pkg)
    try {
        $entry=$archive.Entries | Where-Object {$_.FullName -ieq 'lib/net35/NAudio.dll'} | Select-Object -First 1
        if(-not $entry){throw 'NuGet 封裝找不到 lib/net35/NAudio.dll，不會安裝其他版本。'}
        if($entry.Length -lt 10000 -or $entry.Length -gt 20000000){throw '下載的 NAudio.dll 大小異常。'}
        $staged=Join-Path $work 'NAudio.dll'
        $src=$entry.Open()
        try {
            $out=[IO.File]::Open($staged,[IO.FileMode]::CreateNew)
            try {$src.CopyTo($out)}finally{$out.Dispose()}
        } finally{$src.Dispose()}
        $assembly=[Reflection.AssemblyName]::GetAssemblyName($staged)
        if($assembly.Name -ne 'NAudio' -or $assembly.Version.Major -ne 1 -or $assembly.Version.Minor -ne 10){
            throw ('NAudio 組件版本不符：'+$assembly.FullName)
        }
        [IO.File]::Move($staged,$dest)
        Write-Host ('NAudio installed: '+$dest+' Version='+$assembly.Version)
    } finally {$archive.Dispose()}
} finally {
    try {Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop}catch{}
}
