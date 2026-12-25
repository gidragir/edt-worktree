#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Замеряет время холодного старта pwsh, импорта EdtWorktree и базовых команд edt.

.DESCRIPTION
    Выполняет чередующиеся холодные запуски в изолированном временном окружении
    (EDT_CONFIG_PATH, EDT_SHIM_DIR, EDT_MODULES_DIR, EDT_PATH_SCOPE='Process')
    и выводит сводную таблицу Median / Min / Max (мс).

.PARAMETER ModulePath
    Путь к манифесту модуля (по умолчанию src/EdtWorktree/EdtWorktree.psd1).

.PARAMETER Iterations
    Количество итераций на каждый сценарий (по умолчанию 5).
#>
[CmdletBinding()]
param(
    [string]$ModulePath = 'src/EdtWorktree/EdtWorktree.psd1',

    [ValidateRange(1, 100)]
    [int]$Iterations = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$candidatePath = if ([IO.Path]::IsPathRooted($ModulePath) -or (Test-Path -LiteralPath $ModulePath)) {
    $ModulePath
} else {
    Join-Path $repoRoot $ModulePath
}
$resolvedModule = (Resolve-Path -LiteralPath $candidatePath).Path
$moduleDir = Split-Path -Parent $resolvedModule
$edtScript = Join-Path $moduleDir 'bin\edt.ps1'
$hasEdtScript = Test-Path -LiteralPath $edtScript
$escapedModule = $resolvedModule.Replace("'", "''")

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("edtwt-bench-" + [guid]::NewGuid().ToString('N'))
$configPath = Join-Path $tempRoot 'config.json'
$shimDir = Join-Path $tempRoot 'shim'
$modulesDir = Join-Path $tempRoot 'modules'

$envNames = @('EDT_CONFIG_PATH', 'EDT_SHIM_DIR', 'EDT_MODULES_DIR', 'EDT_PATH_SCOPE')
$savedEnv = @{}
foreach ($name in $envNames) {
    $savedEnv[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

function Get-EdtWtBenchStats {
    param(
        [double[]]$Values
    )

    $sorted = @($Values | Sort-Object)
    $count = $sorted.Count
    $median = if ($count % 2 -eq 1) {
        $sorted[[int][math]::Floor($count / 2)]
    } else {
        ($sorted[($count / 2) - 1] + $sorted[$count / 2]) / 2.0
    }

    return [PSCustomObject]@{
        MedianMs = [math]::Round($median, 1)
        MinMs    = [math]::Round($sorted[0], 1)
        MaxMs    = [math]::Round($sorted[$count - 1], 1)
    }
}

try {
    New-Item -ItemType Directory -Path $tempRoot, $shimDir, $modulesDir -Force | Out-Null

    $emptyConfig = [ordered]@{
        version  = 3
        paths    = [ordered]@{
            repos_root      = Join-Path $tempRoot 'repos'
            worktrees_root  = Join-Path $tempRoot 'worktrees'
            workspaces_root = Join-Path $tempRoot 'workspaces'
        }
        projects = [ordered]@{}
    } | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($configPath, $emptyConfig, [Text.UTF8Encoding]::new($false))

    [Environment]::SetEnvironmentVariable('EDT_CONFIG_PATH', $configPath, 'Process')
    [Environment]::SetEnvironmentVariable('EDT_SHIM_DIR', $shimDir, 'Process')
    [Environment]::SetEnvironmentVariable('EDT_MODULES_DIR', $modulesDir, 'Process')
    [Environment]::SetEnvironmentVariable('EDT_PATH_SCOPE', 'Process', 'Process')

    $cases = @(
        @{
            Name   = 'pwsh (empty)'
            Action = {
                & pwsh -NoProfile -Command '' *>$null
            }
        }
        @{
            Name   = 'Import-Module'
            Action = {
                & pwsh -NoProfile -Command "Import-Module '$escapedModule'" *>$null
            }
        }
        @{
            Name   = 'edt help'
            Action = {
                if ($hasEdtScript) {
                    & pwsh -NoProfile -File $edtScript help *>$null
                } else {
                    & pwsh -NoProfile -Command "Import-Module '$escapedModule'; Invoke-EdtCommand help" *>$null
                }
            }
        }
        @{
            Name   = 'edt status'
            Action = {
                if ($hasEdtScript) {
                    & pwsh -NoProfile -File $edtScript status *>$null
                } else {
                    & pwsh -NoProfile -Command "Import-Module '$escapedModule'; Invoke-EdtCommand status" *>$null
                }
            }
        }
    )

    $timings = @{}
    foreach ($c in $cases) {
        $timings[$c.Name] = [System.Collections.Generic.List[double]]::new()
    }

    for ($i = 1; $i -le $Iterations; $i++) {
        foreach ($c in $cases) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            & $c.Action
            $sw.Stop()
            if ($LASTEXITCODE -ne 0) {
                throw "Сценарий '$($c.Name)' завершился с кодом $LASTEXITCODE на итерации $i."
            }
            $timings[$c.Name].Add($sw.Elapsed.TotalMilliseconds)
        }
    }

    Write-Host "==> Benchmark ($Iterations iterations, module: $resolvedModule)" -ForegroundColor Cyan
    $summary = foreach ($c in $cases) {
        $stats = Get-EdtWtBenchStats -Values $timings[$c.Name].ToArray()
        [PSCustomObject]@{
            Case     = $c.Name
            MedianMs = $stats.MedianMs
            MinMs    = $stats.MinMs
            MaxMs    = $stats.MaxMs
        }
    }
    $summary | Format-Table -AutoSize
} finally {
    foreach ($name in $envNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnv[$name], 'Process')
    }
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
