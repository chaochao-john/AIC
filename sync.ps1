<#
.SYNOPSIS
    Git 自动同步：本地改动自动提交 -> 拉取远程 -> 代码有变化时快照到 code_versions -> 推送远程
.PARAMETER RepoPath
    A 目录（仓库根目录，默认 E:\备用代码）
.PARAMETER Message
    自动提交的说明（默认 auto sync + 时间）
.PARAMETER NoSnapshot
    本次不做 code 目录代码快照
#>
param(
    [string]$RepoPath = "E:\备用代码",
    [string]$Message = "",
    [switch]$NoSnapshot
)
$ErrorActionPreference = "Stop"
# 禁止任何交互式弹窗：凭据缺失时直接失败写日志，不弹登录/浏览器窗口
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
    Write-Output $line
}

try {
    Set-Location -LiteralPath $RepoPath

    #1 本地有未提交的改动就先提交（log 里的新日志会在这里一起提交；code 已被 .gitignore 忽略）
    $dirty = & $git status --porcelain
    if ($dirty) {
        & $git add -A
        if ($Message) { $msg = $Message } else { $msg = "auto sync " + (Get-Date -Format "yyyy-MM-dd HH:mm") }
        & $git commit -m $msg
        Write-Log "本地改动已提交: $msg"
    }

    #2 拉取远程（rebase 方式，自动暂存本地改动，避免多余的合并提交）
    & $git pull --rebase --autostash
    if ($LASTEXITCODE -ne 0) { throw "git pull 失败 (退出码 $LASTEXITCODE)" }

    #3 代码快照：只有代码文件（非 log 目录）发生变化时，才在 code_versions 下新建一个文件夹
    if (-not $NoSnapshot) {
        $hash = (& $git rev-parse --short=7 HEAD).Trim()
        $cDir = Join-Path $RepoPath "code_versions"
        New-Item -ItemType Directory -Force -Path $cDir | Out-Null
        $marker = Join-Path $cDir ".last_hash"
        $last = ""
        if (Test-Path -LiteralPath $marker) { $last = (Get-Content -LiteralPath $marker -Raw).Trim() }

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
                    if ($f -match '^(log|code_versions)/') { continue }   # 跳过日志目录与快照目录本身
                    $src = Join-Path $RepoPath $f
                    $dst = Join-Path $snap $f
                    $dstDir = Split-Path $dst -Parent
                    if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
                    Copy-Item -LiteralPath $src -Destination $dst -Force
                }
                Write-Log "代码快照已生成: $snap"
            }
        }
        if ($hash -ne $last) { Set-Content -LiteralPath $marker -Value $hash -Encoding ascii }
    }

    #4 推送到远程
    & $git push
    if ($LASTEXITCODE -ne 0) { throw "git push 失败 (退出码 $LASTEXITCODE)" }

    Write-Log "同步成功"
    exit 0
}
catch {
    Write-Log ("同步失败: " + $_.Exception.Message)
    exit 1
}

