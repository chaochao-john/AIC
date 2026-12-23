<#
.SYNOPSIS
    在 log 目录下新建一个带时间戳的日志文件夹
.PARAMETER Name
    可选后缀名，例如 p2_maze，生成 log\20261223_213000_p2_maze
.PARAMETER Sync
    创建后立刻调用 sync.ps1 提交并推送
#>
param(
    [string]$RepoPath = "E:\备用代码",
    [string]$Name = "",
    [switch]$Sync
)
$ErrorActionPreference = "Stop"

$bDir = Join-Path $RepoPath "log"
New-Item -ItemType Directory -Force -Path $bDir | Out-Null
$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
if ($Name) { $dir = Join-Path $bDir ("{0}_{1}" -f $stamp, $Name) } else { $dir = Join-Path $bDir $stamp }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Write-Output $dir

if ($Sync) {
    & (Join-Path $RepoPath "sync.ps1") -RepoPath $RepoPath
}
