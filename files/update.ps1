param([string]$Instance = "launcher", [string]$Server = "none")
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$base = "https://raw.githubusercontent.com/jinhoaod/jinho-server-pack/main"
$statePath = Join-Path $root "update-state.json"

function Start-Game {
    $exe = Join-Path $root "prismlauncher.exe"
    if ($Instance -eq "launcher") { Start-Process -FilePath $exe -WorkingDirectory $root; return }
    $a = @('-l', $Instance)
    if ($Server -and $Server -ne "none") { $a += @('-s', $Server) }
    $a += '--show-window'
    Start-Process -FilePath $exe -ArgumentList $a -WorkingDirectory $root
}

function Get-LocalPath([string]$rel) {
    if ($rel -match '\.\.' -or $rel -match '^[\\/]' -or $rel -match ':') { throw "bad path: $rel" }
    return Join-Path $root ($rel -replace '/', '\')
}

try {
    $ErrorActionPreference = "Stop"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Host "업데이트 확인 중..."
    $wc = New-Object Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $manifest = $wc.DownloadString("$base/manifest.json") | ConvertFrom-Json

    $files = @{}
    $shortcuts = @{}
    if (Test-Path $statePath) {
        $s = Get-Content $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($s.files) { $s.files.PSObject.Properties | ForEach-Object { $files[$_.Name] = $_.Value } }
        if ($s.shortcuts) { $s.shortcuts.PSObject.Properties | ForEach-Object { $shortcuts[$_.Name] = $_.Value } }
    }

    $todo = @($manifest.files | Where-Object { $files[$_.path] -ne $_.sha256 -or -not (Test-Path (Get-LocalPath $_.path)) })
    $i = 0
    foreach ($f in $todo) {
        $i++
        $dest = Get-LocalPath $f.path
        Write-Host ("[{0}/{1}] {2}" -f $i, $todo.Count, (Split-Path $f.path -Leaf))
        try {
            $dir = Split-Path -Parent $dest
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $tmp = "$dest.download"
            $wc.DownloadFile($f.url, $tmp)
            if ((Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower() -ne $f.sha256) { Remove-Item $tmp -Force; throw "hash mismatch" }
            Move-Item $tmp $dest -Force
            $files[$f.path] = $f.sha256
        } catch {
            Write-Host "  실패: $($_.Exception.Message)"
        }
    }

    foreach ($d in $manifest.cleanDirs) {
        $dir = Get-LocalPath $d
        if (Test-Path $dir) {
            $keep = @($manifest.files | Where-Object { $_.path.StartsWith("$d/") } | ForEach-Object { Split-Path $_.path -Leaf })
            Get-ChildItem $dir -Filter *.jar -File | Where-Object { $keep -notcontains $_.Name } | ForEach-Object {
                Write-Host "삭제: $($_.Name)"
                Remove-Item $_.FullName -Force
            }
        }
    }

    $desktop = [Environment]::GetFolderPath("Desktop")
    $wsh = New-Object -ComObject WScript.Shell
    foreach ($sc in $manifest.shortcuts) {
        $key = "$($sc.instance)|$($sc.server)"
        if ($shortcuts[$sc.name] -eq $key) { continue }
        $l = $wsh.CreateShortcut((Join-Path $desktop "$($sc.name).lnk"))
        $l.TargetPath = "powershell.exe"
        $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $root 'update.ps1')`" -Instance $($sc.instance) -Server $($sc.server)"
        $l.WorkingDirectory = $root
        $l.IconLocation = Join-Path $root "prismlauncher.exe"
        $l.Save()
        $shortcuts[$sc.name] = $key
    }
    foreach ($old in $manifest.removeShortcuts) {
        $p = Join-Path $desktop "$old.lnk"
        if (Test-Path $p) { Remove-Item $p -Force }
    }

    if ($manifest.knownHosts) {
        $khPath = Join-Path $env:LOCALAPPDATA "automodpack\data\known-hosts.json"
        $hosts = @{}
        if (Test-Path $khPath) {
            $kh = Get-Content $khPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($kh.hosts) { $kh.hosts.PSObject.Properties | ForEach-Object { $hosts[$_.Name] = $_.Value } }
        }
        $changed = $false
        $manifest.knownHosts.PSObject.Properties | ForEach-Object {
            if (-not $hosts[$_.Name] -or $hosts[$_.Name].fingerprint -ne $_.Value) {
                $hosts[$_.Name] = @{ fingerprint = $_.Value; reason = "TOFU" }
                $changed = $true
            }
        }
        if ($changed) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $khPath) -Force | Out-Null
            [IO.File]::WriteAllText($khPath, (@{ hosts = $hosts } | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
        }
    }

    @{ version = $manifest.version; files = $files; shortcuts = $shortcuts } | ConvertTo-Json -Depth 5 | Set-Content $statePath -Encoding UTF8
    Write-Host "완료 (버전 $($manifest.version))"
} catch {
    Write-Host "업데이트 확인 실패, 그대로 실행합니다: $($_.Exception.Message)"
    Start-Sleep -Seconds 2
}
Start-Game
