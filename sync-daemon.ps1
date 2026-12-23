<#
.SYNOPSIS
    常驻同步守护：每 15 秒上传一次（提交本地改动并推送），每 60 秒下载一次（拉取远程新代码并生成快照）
#>
param(
    [string]$RepoPath = "E:\备用代码",
    [int]$UploadSec = 15,
    [int]$DownloadSec = 60
)
$ErrorActionPreference = "Continue"
$env:GIT_TERMINAL_PROMPT = "0"
$env:GCM_INTERACTIVE = "never"

$git = "C:\Program Files\Git\cmd\git.exe"
if (-not (Test-Path $git)) { $git = "git" }

$logDir = Join-Path $env:LOCALAPPDATA "git-sync"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir "sync.log"

function Write-Log($msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $msg
    $line | Out-File -FilePath $logFile -Append -Encoding utf8
}

# 单实例锁，避免重复启动多个守护进程
$created = $false
$mutex = New-Object System.Threading.Mutex($true, "aic-git-sync-daemon", [ref]$created)
if (-not $created) { Write-Log "守护进程已在运行，忽略本次启动"; exit 0 }

function Invoke-SnapshotIfNeeded {
    $hash = (& $git rev-parse --short=7 HEAD 2>$null).Trim()
    if (-not $hash) { return }
    $cDir = Join-Path $RepoPath "code_versions"
    New-Item -ItemType Directory -Force -Path $cDir | Out-Null
    $marker = Join-Path $cDir ".last_hash"
    $last = ""
    if (Test-Path -LiteralPath $marker) { $last = (Get-Content -LiteralPath $marker -Raw).Trim() }
    if ($hash -eq $last) { return }

    $needSnap = $true
    if ($last) {
        $changed = & $git diff --name-only $last $hash 2>$null
        if ($LASTEXITCODE -eq 0) {
            $codeChanged = @($changed | Where-Object { $_ -and ($_ -notmatch '^(log|code_versions)/') })
            if ($codeChanged.Count -eq 0) { $needSnap = $false }
        }
    }
    if ($needSnap) {
        $exist = Get-ChildItem -LiteralPath $cDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "${hash}_*" }
        if (-not $exist) {
            $snap = Join-Path $cDir ("{0}_{1}" -f $hash, (Get-Date -Format "yyyyMMdd_HHmmss"))
            New-Item -ItemType Directory -Force -Path $snap | Out-Null
            $files = & $git ls-files
            foreach ($f in $files) {
                if ($f -match '^(log|code_versions)/') { continue }
                $src = Join-Path $RepoPath $f
                $dst = Join-Path $snap $f
                $dstDir = Split-Path $dst -Parent
                if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
                Copy-Item -LiteralPath $src -Destination $dst -Force
            }
            Write-Log "代码快照已生成: $snap"
        }
    }
    Set-Content -LiteralPath $marker -Value $hash -Encoding ascii
}

function Do-Upload {
    try {
        Set-Location -LiteralPath $RepoPath
        $dirty = & $git status --porcelain
        if ($dirty) {
            & $git add -A 2>$null
            $msg = "auto sync " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            & $git commit -m $msg 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Log "本地改动已提交: $msg" }
        }
        $ahead = (& $git rev-list --count origin/main..HEAD 2>$null).Trim()
        if ($ahead -and [int]$ahead -gt 0) {
            & $git push 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Write-Log "上传成功（推送 $ahead 个提交）"
            } else {
                Write-Log "上传失败: push 被拒绝或网络异常（下轮下载后再试）"
            }
        }
    } catch {
        Write-Log ("上传异常: " + $_.Exception.Message)
    }
}

function Do-Download {
    try {
        Set-Location -LiteralPath $RepoPath
        & $git fetch origin --prune 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "下载失败: fetch 失败（检查代理/网络）"; return }
        $local = (& $git rev-parse HEAD 2>$null).Trim()
        $remote = (& $git rev-parse origin/main 2>$null).Trim()
        if ($local -ne $remote) {
            & $git pull --rebase --autostash 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Log "下载失败: pull --rebase 失败（可能有冲突，需手动处理）"
                return
            }
            Write-Log "下载成功: 已拉取远程新代码/日志"
        }
        Invoke-SnapshotIfNeeded
    } catch {
        Write-Log ("下载异常: " + $_.Exception.Message)
    }
}

Write-Log "同步守护启动: 上传每 $UploadSec 秒 / 下载每 $DownloadSec 秒"
$nextUp = Get-Date
$nextDown = Get-Date
while ($true) {
    $now = Get-Date
    if ($now -ge $nextUp) {
        Do-Upload
        $nextUp = (Get-Date).AddSeconds($UploadSec)
    }
    $now = Get-Date
    if ($now -ge $nextDown) {
        Do-Download
        $nextDown = (Get-Date).AddSeconds($DownloadSec)
    }
    Start-Sleep -Milliseconds 500
}

