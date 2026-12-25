#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Прогоняет тесты Pester и статический анализ модуля EdtWorktree.

.DESCRIPTION
    Запускается без профиля оболочки, поэтому годится и для локальной проверки,
    и для CI:

        pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1

    Берёт строго закреплённые версии Pester и PSScriptAnalyzer из .tools/Modules
    (ставятся через mise run setup или scripts/Install-EdtWtDevTools.ps1).
    По умолчанию тест-файлы прогоняются параллельно с изолированным temp-конфигом
    на каждого воркера.

    Код возврата 0 - всё чисто, 1 - есть провалившиеся тесты, замечания
    анализатора или отсутствуют обязательные инструменты в .tools/Modules.

.PARAMETER SkipAnalyzer
    Пропустить PSScriptAnalyzer.

.PARAMETER ModulePath
    Манифест модуля, над которым гонять тесты (например, собранный out\EdtWorktree\...\EdtWorktree.psd1).
    На время прогона выставляется в EDT_TEST_MODULE; по умолчанию - src\EdtWorktree\EdtWorktree.psd1.
    Анализатор в любом случае идёт по src, scripts и Tests.

.PARAMETER Fast
    Исключить тесты с тегом Slow.

.PARAMETER Coverage
    Собрать покрытие кода по src/EdtWorktree и записать coverage.xml в корень репозитория.
    Отключает параллельный режим.

.PARAMETER Sequential
    Прогнать тесты последовательно в текущем процессе (удобно для отладки).

.PARAMETER ThrottleLimit
    Число параллельных воркеров (по умолчанию min(max(2, ProcessorCount), 8)).
#>
[CmdletBinding()]
param(
    [switch]$SkipAnalyzer,
    [string]$ModulePath,
    [switch]$Fast,
    [switch]$Coverage,
    [switch]$Sequential,
    [int]$ThrottleLimit = [Math]::Max(2, [Math]::Min([Environment]::ProcessorCount, 4))
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { $null = $_ }

$repoRoot = Split-Path -Parent $PSScriptRoot
$toolsModules = Join-Path $repoRoot '.tools\Modules'
$toolsManifestPath = Join-Path $repoRoot 'scripts\tools.psd1'
$setupHint = 'Выполните: mise run setup (или pwsh -NoProfile -File scripts/Install-EdtWtDevTools.ps1)'
$failed = 0

function Get-EdtWtPinnedModuleVersion {
    param(
        [hashtable]$ToolsData,
        [string]$Name
    )
    if ($ToolsData.Count -eq 0) { return $null }
    $source = if ($ToolsData.ContainsKey('Modules') -and $ToolsData.Modules -is [hashtable]) {
        $ToolsData.Modules
    } else {
        $ToolsData
    }
    if (-not $source.ContainsKey($Name)) { return $null }
    $val = $source[$Name]
    if ($val -is [string]) { return $val }
    if ($val -is [hashtable] -and $val.ContainsKey('Version')) { return [string]$val.Version }
    return [string]$val
}

function Resolve-EdtWtPinnedModule {
    param(
        [string]$ModulesDir,
        [string]$Name,
        [string]$Version
    )
    $base = Join-Path $ModulesDir $Name
    if (-not (Test-Path -LiteralPath $base)) { return $null }
    if ($Version) {
        $psd1 = Join-Path $base "$Version\$Name.psd1"
        if (Test-Path -LiteralPath $psd1) { return $psd1 }
        return $null
    }
    $latest = Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
        Sort-Object {
            $parsed = $null
            if ([version]::TryParse($_.Name, [ref]$parsed)) { $parsed } else { [version]'0.0.0' }
        } -Descending |
        Select-Object -First 1
    if ($latest) {
        $psd1 = Join-Path $latest.FullName "$Name.psd1"
        if (Test-Path -LiteralPath $psd1) { return $psd1 }
    }
    return $null
}

# Если git не в PATH (при запуске под pwsh -NoProfile), ищем в стандартных путях
$gitDir = ''
if (-not (Get-Command 'git' -ErrorAction SilentlyContinue)) {
    foreach ($candidate in @("${env:ProgramFiles}\Git\cmd", "${env:ProgramFiles(x86)}\Git\cmd")) {
        if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'git.exe'))) {
            $gitDir = $candidate
            $env:Path = "$gitDir;$env:Path"
            break
        }
    }
}

if (-not (Test-Path -LiteralPath $toolsModules)) {
    Write-Host "Не найден каталог инструментов: $toolsModules. $setupHint" -ForegroundColor Red
    exit 1
}

$toolsData = @{}
if (Test-Path -LiteralPath $toolsManifestPath) {
    $toolsData = Import-PowerShellDataFile -LiteralPath $toolsManifestPath
}

$pesterVersion = Get-EdtWtPinnedModuleVersion -ToolsData $toolsData -Name 'Pester'
$pesterPsd1 = Resolve-EdtWtPinnedModule -ModulesDir $toolsModules -Name 'Pester' -Version $pesterVersion
if (-not $pesterPsd1) {
    $label = if ($pesterVersion) { "Pester $pesterVersion" } else { 'Pester' }
    Write-Host "Не найден закреплённый модуль $label в $toolsModules. $setupHint" -ForegroundColor Red
    exit 1
}

$pssaPsd1 = $null
if (-not $SkipAnalyzer) {
    $pssaVersion = Get-EdtWtPinnedModuleVersion -ToolsData $toolsData -Name 'PSScriptAnalyzer'
    $pssaPsd1 = Resolve-EdtWtPinnedModule -ModulesDir $toolsModules -Name 'PSScriptAnalyzer' -Version $pssaVersion
    if (-not $pssaPsd1) {
        $label = if ($pssaVersion) { "PSScriptAnalyzer $pssaVersion" } else { 'PSScriptAnalyzer' }
        Write-Host "Не найден закреплённый модуль $label в $toolsModules. $setupHint" -ForegroundColor Red
        exit 1
    }
}

$env:PSModulePath = "$toolsModules;$env:PSModulePath"

$resolvedModulePath = ''
if ($ModulePath) {
    $resolvedModulePath = (Resolve-Path -LiteralPath $ModulePath).Path
}

$testsDir = Join-Path $repoRoot 'Tests'
$testFiles = @(
    Get-ChildItem -LiteralPath $testsDir -File -Filter '*.Tests.ps1' |
        Where-Object {
            $_.Name -ne 'TestHelpers.ps1' -and
            (-not $resolvedModulePath -or $_.Name -ne 'Build.Tests.ps1')
        } |
        Sort-Object Name
)

# В режиме -Fast пропускаем файлы, где все Describe помечены -Tag 'Slow',
# чтобы не тратить время на их discovery и загрузку.
if ($Fast) {
    $testFiles = @($testFiles | Where-Object {
        $text = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
        $describes = [regex]::Matches($text, "(?m)^[ \t]*Describe[ \t]+[^\r\n]+")
        if ($describes.Count -eq 0) { return $true }
        $hasFast = $false
        foreach ($m in $describes) {
            if ($m.Value -notmatch "-Tag\s+['""]?Slow['""]?") {
                $hasFast = $true
                break
            }
        }
        return $hasFast
    })
}

$wallSw = [System.Diagnostics.Stopwatch]::StartNew()
$totalPassed = 0
$totalFailed = 0
$totalSkipped = 0

if (-not $Sequential -and -not $Coverage) {
    $workerCount = [Math]::Max(1, [Math]::Min($ThrottleLimit, $testFiles.Count))
    $modeLabel = if ($Fast) { ' [Fast]' } else { '' }
    Write-Host "==> Pester (parallel, workers=$workerCount, files=$($testFiles.Count))$modeLabel" -ForegroundColor Cyan

    # Балансировка файлов по весу (самые тяжёлые первыми, змейкой по бакетам),
    # чтобы 4 процесса pwsh загрузили Pester и модуль по одному разу вместо 30 спавнов.
    $weightMap = @{
        'FastWorktree.Tests.ps1'     = 100
        'FastWorktree.Cli.Tests.ps1' = 95
        'Mcp.Integration.Tests.ps1'  = 80
        'Cli.Integration.Tests.ps1'  = 75
        'Install.Tests.ps1'          = 60
        'Warmup.Tests.ps1'           = 55
        'Remove.Tests.ps1'           = 50
        'Update.Tests.ps1'           = 45
        'Context.Tests.ps1'          = 40
        'Doctor.Tests.ps1'           = 35
        'Mcp.Unit.Tests.ps1'         = 30
        'Dispatcher.Tests.ps1'       = 28
        'Build.Tests.ps1'            = 25
        'SourceTimes.Tests.ps1'      = 22
        'ProjectCommands.Tests.ps1'  = 20
        'Jvm.Tests.ps1'              = 18
    }
    $sortedFiles = @($testFiles | Sort-Object @{ Expression = { $weightMap.ContainsKey($_.Name) ? $weightMap[$_.Name] : 10 }; Descending = $true }, Name)
    $buckets = @(for ($i = 0; $i -lt $workerCount; $i++) { ,([System.Collections.Generic.List[string]]::new()) })
    $bucketWeights = [int[]]::new($workerCount)
    foreach ($f in $sortedFiles) {
        $minIdx = 0
        for ($i = 1; $i -lt $workerCount; $i++) {
            if ($bucketWeights[$i] -lt $bucketWeights[$minIdx]) { $minIdx = $i }
        }
        $buckets[$minIdx].Add($f.FullName)
        $bucketWeights[$minIdx] += ($weightMap.ContainsKey($f.Name) ? $weightMap[$f.Name] : 10)
    }

    $pwshExe = (Get-Process -Id $PID).Path
    $workerScript = @'
param(
    [string]$FilesListPath,
    [string]$PesterPsd1,
    [string]$ToolsModules,
    [string]$ResultJsonPath,
    [string]$ProgressPath,
    [string]$FastFlag,
    [string]$ResolvedModulePath,
    [string]$GitDir
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { $null = $_ }

$filePaths = @([IO.File]::ReadAllLines($FilesListPath, [Text.Encoding]::UTF8) | Where-Object { $_ })
$results = [System.Collections.Generic.List[object]]::new()

try {
    if ($GitDir -and -not (Get-Command 'git' -ErrorAction SilentlyContinue)) {
        $env:Path = "$GitDir;$env:Path"
    }
    $env:PSModulePath = "$ToolsModules;$env:PSModulePath"
    if ($ResolvedModulePath) {
        $env:EDT_TEST_MODULE = $ResolvedModulePath
    }

    Import-Module -Name $PesterPsd1 -Force

    foreach ($testFile in $filePaths) {
        if ($ProgressPath) {
            [IO.File]::WriteAllText($ProgressPath, (Split-Path -Leaf $testFile), [Text.UTF8Encoding]::new($false))
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $errors = [System.Collections.Generic.List[string]]::new()
        $passed = 0
        $failedCount = 0
        $skipped = 0
        try {
            $cfg = New-PesterConfiguration
            $cfg.Run.Path = $testFile
            $cfg.Run.PassThru = $true
            $cfg.Output.Verbosity = 'Detailed'
            if ($FastFlag -eq '1') {
                $cfg.Filter.ExcludeTag = @('Slow')
            }

            $res = Invoke-Pester -Configuration $cfg
            $passed = [int]$res.PassedCount
            $failedCount = [int]$res.FailedCount
            $skipped = [int]$res.SkippedCount

            foreach ($f in @($res.Failed)) {
                $testName = if ($f.PSObject.Properties['ExpandedPath'] -and $f.ExpandedPath) {
                    $f.ExpandedPath
                } elseif ($f.PSObject.Properties['Name'] -and $f.Name) {
                    $f.Name
                } else {
                    '<unknown>'
                }
                $msg = ''
                $line = ''
                if ($f.PSObject.Properties['ErrorRecord'] -and $f.ErrorRecord) {
                    $er = if ($f.ErrorRecord -is [array]) { $f.ErrorRecord[0] } else { $f.ErrorRecord }
                    if ($er.Exception) { $msg = $er.Exception.Message }
                    if ($er.InvocationInfo -and $er.InvocationInfo.ScriptLineNumber) {
                        $line = " (строка $($er.InvocationInfo.ScriptLineNumber))"
                    }
                }
                $errors.Add("${testName}${line}: $msg")
            }

            foreach ($propName in 'FailedContainers', 'FailedBlocks') {
                if ($res.PSObject.Properties[$propName]) {
                    foreach ($item in @($res.$propName)) {
                        $name = if ($item.PSObject.Properties['Name'] -and $item.Name) { $item.Name } else { $propName }
                        $msg = ''
                        $line = ''
                        if ($item.PSObject.Properties['ErrorRecord'] -and $item.ErrorRecord) {
                            $er = if ($item.ErrorRecord -is [array]) { $item.ErrorRecord[0] } else { $item.ErrorRecord }
                            if ($er.Exception) { $msg = $er.Exception.Message }
                            if ($er.InvocationInfo -and $er.InvocationInfo.ScriptLineNumber) {
                                $line = " (строка $($er.InvocationInfo.ScriptLineNumber))"
                            }
                        }
                        $errors.Add("[${propName}] ${name}${line}: $msg")
                        if ($failedCount -eq 0) { $failedCount = 1 }
                    }
                }
            }
        } catch {
            $failedCount = [Math]::Max(1, $failedCount)
            $errors.Add("Ошибка запуска $(Split-Path -Leaf $testFile): $($_.Exception.Message)")
        } finally {
            $sw.Stop()
        }

        $results.Add([PSCustomObject]@{
            File       = (Split-Path -Leaf $testFile)
            Passed     = $passed
            Failed     = $failedCount
            Skipped    = $skipped
            DurationMs = [int]$sw.ElapsedMilliseconds
            Errors     = @($errors)
        })
        [IO.File]::WriteAllText($ResultJsonPath, (ConvertTo-Json -InputObject @($results) -Depth 4 -Compress), [Text.UTF8Encoding]::new($false))
    }
} catch {
    $results.Add([PSCustomObject]@{
        File       = '<worker>'
        Passed     = 0
        Failed     = 1
        Skipped    = 0
        DurationMs = 0
        Errors     = @("Ошибка воркера: $($_.Exception.Message)")
    })
}

[IO.File]::WriteAllText($ResultJsonPath, (ConvertTo-Json -InputObject @($results) -Depth 4 -Compress), [Text.UTF8Encoding]::new($false))
'@
    $workerScriptPath = Join-Path ([IO.Path]::GetTempPath()) ('edtwt-worker-' + [guid]::NewGuid().ToString('N') + '.ps1')
    [IO.File]::WriteAllText($workerScriptPath, $workerScript, [Text.UTF8Encoding]::new($true))

    try {
        $bucketItems = for ($i = 0; $i -lt $workerCount; $i++) {
            [PSCustomObject]@{ Id = $i; Files = @($buckets[$i]) }
        }
        $workerResults = @($bucketItems | ForEach-Object -ThrottleLimit $workerCount -Parallel {
            Set-StrictMode -Version Latest
            $ErrorActionPreference = 'Stop'

            $bucket = $_
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $workerTemp = Join-Path ([IO.Path]::GetTempPath()) ('edtwt-test-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $workerTemp -Force | Out-Null
            $filesListPath = Join-Path $workerTemp 'files.txt'
            $resultJsonPath = Join-Path $workerTemp 'result.json'
            $progressPath = Join-Path $workerTemp 'current-file.txt'
            [IO.File]::WriteAllLines($filesListPath, [string[]]$bucket.Files, [Text.UTF8Encoding]::new($false))

            try {
                $psi = [System.Diagnostics.ProcessStartInfo]::new()
                $psi.FileName = $using:pwshExe
                $psi.UseShellExecute = $false
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError = $true
                $psi.CreateNoWindow = $true
                $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
                $psi.StandardErrorEncoding = [Text.Encoding]::UTF8

                $argList = @(
                    '-NoProfile', '-NonInteractive', '-File', $using:workerScriptPath,
                    '-FilesListPath', $filesListPath,
                    '-PesterPsd1', $using:pesterPsd1,
                    '-ToolsModules', $using:toolsModules,
                    '-ResultJsonPath', $resultJsonPath,
                    '-ProgressPath', $progressPath,
                    '-FastFlag', $(if ($using:Fast) { '1' } else { '0' }),
                    '-ResolvedModulePath', $using:resolvedModulePath,
                    '-GitDir', $using:gitDir
                )
                foreach ($a in $argList) { $psi.ArgumentList.Add([string]$a) }

                $psi.Environment['EDT_CONFIG_PATH'] = Join-Path $workerTemp 'config.json'
                $psi.Environment['EDT_SHIM_DIR'] = Join-Path $workerTemp 'shim'
                $psi.Environment['EDT_MODULES_DIR'] = Join-Path $workerTemp 'Modules'
                $psi.Environment['EDT_PATH_SCOPE'] = 'Process'
                if ($using:resolvedModulePath) {
                    $psi.Environment['EDT_TEST_MODULE'] = $using:resolvedModulePath
                }

                $proc = [System.Diagnostics.Process]::Start($psi)
                $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
                $stderrTask = $proc.StandardError.ReadToEndAsync()
                if (-not $proc.WaitForExit(480000)) {
                    try { $proc.Kill($true) } catch { $null = $_ }
                    $sw.Stop()
                    $currentFile = if (Test-Path -LiteralPath $progressPath) {
                        [IO.File]::ReadAllText($progressPath, [Text.Encoding]::UTF8).Trim()
                    } else { '<unknown>' }
                    $tailOut = ''
                    try {
                        if ($stdoutTask.Wait(3000)) {
                            $lines = @($stdoutTask.Result -split '\r?\n' | Where-Object { $_.Trim() })
                            if ($lines.Count -gt 0) {
                                $tailOut = ' | хвост вывода: ' + (($lines | Select-Object -Last 8) -join ' / ')
                            }
                        }
                    } catch { $null = $_ }
                    [PSCustomObject]@{
                        File       = "worker-$($bucket.Id)"
                        Passed     = 0
                        Failed     = 1
                        Skipped    = 0
                        DurationMs = [int]$sw.ElapsedMilliseconds
                        Errors     = @("Воркер $($bucket.Id) превысил таймаут 480 с на файле '$currentFile' (файлы: $(($bucket.Files | ForEach-Object { Split-Path -Leaf $_ }) -join ', '))$tailOut")
                    }
                    return
                }
                $null = $stdoutTask.GetAwaiter().GetResult()
                $stderrText = $stderrTask.GetAwaiter().GetResult()

                if (Test-Path -LiteralPath $resultJsonPath) {
                    $parsed = @([IO.File]::ReadAllText($resultJsonPath, [Text.Encoding]::UTF8) | ConvertFrom-Json)
                    foreach ($item in $parsed) {
                        [PSCustomObject]@{
                            File       = [string]$item.File
                            Passed     = [int]$item.Passed
                            Failed     = [int]$item.Failed
                            Skipped    = [int]$item.Skipped
                            DurationMs = [int]$item.DurationMs
                            Errors     = @($item.Errors)
                        }
                    }
                    return
                }

                $sw.Stop()
                $errDetail = if ($stderrText) { $stderrText.Trim() } else { "exit code $($proc.ExitCode)" }
                [PSCustomObject]@{
                    File       = "worker-$($bucket.Id)"
                    Passed     = 0
                    Failed     = 1
                    Skipped    = 0
                    DurationMs = [int]$sw.ElapsedMilliseconds
                    Errors     = @("Воркер $($bucket.Id) завершился без отчёта: $errDetail")
                }
            } catch {
                $sw.Stop()
                [PSCustomObject]@{
                    File       = "worker-$($bucket.Id)"
                    Passed     = 0
                    Failed     = 1
                    Skipped    = 0
                    DurationMs = [int]$sw.ElapsedMilliseconds
                    Errors     = @("Ошибка запуска воркера $($bucket.Id): $($_.Exception.Message)")
                }
            } finally {
                if (Test-Path -LiteralPath $workerTemp) {
                    Remove-Item -LiteralPath $workerTemp -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        })
    } finally {
        if (Test-Path -LiteralPath $workerScriptPath) {
            Remove-Item -LiteralPath $workerScriptPath -Force -ErrorAction SilentlyContinue
        }
    }

    $topSlow = @($workerResults | Sort-Object DurationMs -Descending | Select-Object -First 10)
    foreach ($r in $topSlow) {
        $totalTag = if ($r.Failed -gt 0) { 'FAIL' } else { 'ok' }
        $color = if ($r.Failed -gt 0) { 'Red' } else { 'DarkGray' }
        Write-Host ("    [{0,4}] {1,6:N2} с | {2,-28} | +{3} -{4} ~{5}" -f $totalTag, ($r.DurationMs / 1000.0), $r.File, $r.Passed, $r.Failed, $r.Skipped) -ForegroundColor $color
    }

    foreach ($r in $workerResults) {
        $totalPassed += $r.Passed
        $totalFailed += $r.Failed
        $totalSkipped += $r.Skipped
        foreach ($err in @($r.Errors)) {
            Write-Host ("    FAIL {0}: {1}" -f $r.File, $err) -ForegroundColor Red
        }
    }
} else {
    $modeName = if ($Coverage) { 'coverage' } else { 'sequential' }
    $modeLabel = if ($Fast) { ' [Fast]' } else { '' }
    Write-Host "==> Pester ($modeName)$modeLabel" -ForegroundColor Cyan

    Import-Module -Name $pesterPsd1 -Force
    $cfg = New-PesterConfiguration
    $cfg.Run.Path = $testsDir
    $cfg.Run.PassThru = $true
    $cfg.Output.Verbosity = 'Normal'
    if ($Fast) {
        $cfg.Filter.ExcludeTag = @('Slow')
    }

    $prevTestModule = $env:EDT_TEST_MODULE
    if ($resolvedModulePath) {
        $env:EDT_TEST_MODULE = $resolvedModulePath
        # Build.Tests собирает модуль из src: над готовым выпуском он не нужен и ушёл бы в рекурсию.
        $cfg.Run.ExcludePath = @(Join-Path $testsDir 'Build.Tests.ps1')
    }

    $coverageXml = Join-Path $repoRoot 'coverage.xml'
    if ($Coverage) {
        $srcFiles = @(
            Get-ChildItem -LiteralPath (Join-Path $repoRoot 'src\EdtWorktree') -Recurse -File |
                Where-Object { $_.Extension -in '.ps1', '.psm1' -and $_.FullName -notmatch '\\Tests\\' } |
                Select-Object -ExpandProperty FullName
        )
        $cfg.CodeCoverage.Enabled = $true
        $cfg.CodeCoverage.Path = $srcFiles
        $cfg.CodeCoverage.OutputFormat = 'JaCoCo'
        $cfg.CodeCoverage.OutputPath = $coverageXml
    }

    try {
        $result = Invoke-Pester -Configuration $cfg
    } finally {
        $env:EDT_TEST_MODULE = $prevTestModule
    }

    $totalPassed = [int]$result.PassedCount
    $totalFailed = [int]$result.FailedCount
    $totalSkipped = [int]$result.SkippedCount

    foreach ($propName in 'FailedContainersCount', 'FailedBlocksCount') {
        if ($result.PSObject.Properties[$propName] -and [int]$result.$propName -gt 0 -and $totalFailed -eq 0) {
            $totalFailed = [int]$result.$propName
        }
    }

    if ($Coverage -and $result.PSObject.Properties['CodeCoverage'] -and $result.CodeCoverage) {
        $cc = $result.CodeCoverage
        $executed = if ($cc.PSObject.Properties['CommandsExecutedCount']) {
            [int]$cc.CommandsExecutedCount
        } elseif ($cc.PSObject.Properties['NumberOfCommandsExecuted']) {
            [int]$cc.NumberOfCommandsExecuted
        } else { 0 }
        $missed = if ($cc.PSObject.Properties['CommandsMissedCount']) {
            [int]$cc.CommandsMissedCount
        } elseif ($cc.PSObject.Properties['NumberOfCommandsMissed']) {
            [int]$cc.NumberOfCommandsMissed
        } else { 0 }
        $analyzed = $executed + $missed
        $percent = if ($cc.PSObject.Properties['CoveragePercent'] -and $null -ne $cc.CoveragePercent) {
            [double]$cc.CoveragePercent
        } elseif ($analyzed -gt 0) {
            [Math]::Round(($executed * 100.0) / $analyzed, 2)
        } else { 0.0 }
        Write-Host ("    покрытие: {0}/{1} ({2:N2}%), пропущено: {3}, отчёт: {4}" -f $executed, $analyzed, $percent, $missed, $coverageXml) -ForegroundColor Cyan
    }
}

$wallSw.Stop()
Write-Host ("    пройдено: {0}, провалено: {1}, пропущено: {2}, время: {3:N2} с" -f $totalPassed, $totalFailed, $totalSkipped, $wallSw.Elapsed.TotalSeconds)
if ($totalFailed -gt 0) { $failed = 1 }

if (-not $SkipAnalyzer) {
    Write-Host '==> PSScriptAnalyzer' -ForegroundColor Cyan
    Import-Module -Name $pssaPsd1 -Force
    $settings = Join-Path $repoRoot 'PSScriptAnalyzerSettings.psd1'
    $issues = @(foreach ($dir in 'src', 'scripts', 'Tests') {
        Invoke-ScriptAnalyzer -Path (Join-Path $repoRoot $dir) -Recurse -Severity Error, Warning -Settings $settings
    })

    if ($issues.Count -eq 0) {
        Write-Host '    замечаний нет' -ForegroundColor Green
    } else {
        $failed = 1
        $issues | ForEach-Object {
            Write-Host ("    {0} | {1}:{2} | {3}" -f $_.RuleName, (Split-Path -Leaf $_.ScriptPath), $_.Line, $_.Message) -ForegroundColor Yellow
        }
    }
}

if ($failed -eq 0) {
    Write-Host '✓ Проверки пройдены' -ForegroundColor Green
} else {
    Write-Host '✗ Проверки не пройдены' -ForegroundColor Red
}
exit $failed
