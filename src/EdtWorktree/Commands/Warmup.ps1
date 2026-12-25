# ==============================================================================
# Команды прогрева и обновления эталонных рабочих областей (слой Commands)
# Зависимости: Services/*
# ==============================================================================

function Invoke-EdtWorktreeWarmup {
    <#
      Собирает эталонную рабочую область _reference из клона проекта.
      Захватывает файловый замок на уровне операции ($script:EdtWtWarmupLockName)
      перед обновлением клона и удерживает его непрерывно до завершения замены
      эталона (передаёт -SkipLock в Invoke-EdtWtSafeWarmup). При -SkipLock
      ожидается, что замок уже удерживается вызывающим.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Position = 0)]
        [string]$ProjectName,

        [string]$Path,

        [switch]$SkipGit,

        [switch]$DryRun,

        [switch]$SkipLock
    )

    $isDryRun = $WhatIfPreference -or $DryRun

    $ctx = Get-EdtWtContext -Path $Path -ProjectName $ProjectName
    if ($null -eq $ctx) { return }

    Write-Host "==> Сборка эталона: $($ctx.ProjectName)" -ForegroundColor Green
    Write-Host "    Reference WS: $($ctx.ReferenceDir)" -ForegroundColor Cyan

    $projectWsRoot = Split-Path -Parent $ctx.ReferenceDir
    $lockPath = Join-Path $projectWsRoot $script:EdtWtWarmupLockName
    $lock = $null

    try {
        if (-not $isDryRun -and -not $SkipLock) {
            $lock = Enter-EdtWtFileLock -Path $lockPath -Description "прогрев эталона $($ctx.ProjectName)"
        }

        # 1. Источник - сам клон на эталонной ветке.
        $refBranch = $ctx.Project.ref_branch
        $cloneBranch = Get-EdtWtCloneBranch -RepoPath $ctx.CloneDir
        if ($cloneBranch -ne $refBranch) {
            $shown = $cloneBranch ? $cloneBranch : '(detached HEAD)'
            throw "Клон $($ctx.CloneDir) стоит на '$shown', эталон собирается с '$refBranch'. Переключите: git -C $($ctx.CloneDir) switch $refBranch"
        }
        Write-Host "    Источник:     $($ctx.CloneDir) [$refBranch]" -ForegroundColor Cyan

        # 2. Занятый эталон не трогаем, процессы не закрываем.
        Assert-EdtWtReferenceFree -Context $ctx

        # 4. Клон актуализируется до сборки: при отказе git эталон остаётся прежним.
        if ($SkipGit) {
            Write-Host '    [skip] git: клон не обновляется (-SkipGit).' -ForegroundColor Yellow
        } else {
            $remote = $ctx.Config.git.remote ? $ctx.Config.git.remote : 'origin'
            if (-not $isDryRun -and $PSCmdlet.ShouldProcess($ctx.CloneDir, "git fetch и перемотка ветки $refBranch ($remote)")) {
                $git = Update-EdtWtBranch -WorktreePath $ctx.CloneDir -Branch $refBranch -Remote $remote
                if (-not $git.Success) {
                    throw [EdtGitException]::new("Клон не обновлён, эталон не пересобирается: $($git.Message)")
                }
                Write-Host "    git:          $($git.Message)" -ForegroundColor Cyan
            }
        }

        # 5. Батч: конфигурация, рабочие расширения, сборка всех проектов, проверка.
        $cfDir = Join-Path $ctx.CloneDir ($ctx.CfProject.Replace('/', '\'))
        $batch = New-EdtWtBatch
        $batch.AddImport($cfDir) | Out-Null
        $projectDirs = [System.Collections.Generic.List[string]]@($cfDir)
        $imported = [System.Collections.Generic.List[string]]::new()

        foreach ($rel in @($ctx.Extensions)) {
            $extDir = Join-Path $ctx.CloneDir ($rel.Replace('/', '\'))
            if (Test-Path -LiteralPath (Join-Path $extDir '.project')) {
                $batch.AddImport($extDir) | Out-Null
                $projectDirs.Add($extDir)
                $imported.Add((Split-Path -Leaf $rel))
            } else {
                Write-Host "    [skip] Не EDT-проект или каталог отсутствует: $rel" -ForegroundColor Yellow
            }
        }
        Write-Host "    Расширения:   $($imported.Count ? ($imported -join ', ') : '<нет>')" -ForegroundColor Cyan

        $batch.AddBuild() | Out-Null

        # validate (EDT 2025.2+) ищет проект по имени каталога, а не по имени из .project.
        $allNames = [System.Collections.Generic.List[string]]::new()
        $projectNames = [System.Collections.Generic.List[string]]::new()
        $unchecked = [System.Collections.Generic.List[string]]::new()
        foreach ($dir in $projectDirs) {
            $name = Get-EdtWtEclipseProjectName -ProjectDir $dir
            $allNames.Add($name)
            $folder = Split-Path -Leaf $dir
            if ($name -ceq $folder) {
                $projectNames.Add($name)
            } else {
                $unchecked.Add("$name (каталог $folder)")
            }
        }

        $buildDir = "$($ctx.ReferenceDir)$($script:EdtWtReferenceBuildingSuffix)"
        if ($projectNames.Count -gt 0) {
            $batch.AddValidate($projectNames.ToArray(), (Join-Path $buildDir $script:EdtWtValidationReportName)) | Out-Null
            Write-Host "    Проверки:     build, validate: $($projectNames -join ', ')" -ForegroundColor Cyan
        } else {
            Write-Host '    Проверки:     build' -ForegroundColor Cyan
        }
        if ($unchecked.Count -gt 0) {
            Write-Host "    [skip] validate: имя проекта не совпадает с каталогом, проверяется только сборкой: $($unchecked -join ', ')" -ForegroundColor Yellow
        }

        # Проверки и индекс полнотекстового поиска должны построиться по-настоящему.
        $toolCfg = $ctx.Config?.edt
        $xmx = ${toolCfg}?.max_heap ? "-Xmx$($toolCfg.max_heap) " : ''
        $baseJvmArgs = "$xmx-Xms2g $(${toolCfg}?.extra_vmargs)".Trim()
        $cliContext = $ctx
        if ($baseJvmArgs -match '-D{1,2}isable(?:ProjectChecks|FTS)') {
            $cleanJvmArgs = ($baseJvmArgs -replace '\s*-D{1,2}isable(?:ProjectChecks|FTS)(?:=\S+)?', '').Trim()
            $inst = Find-EdtWtInstallation -ToolConfig $toolCfg
            $cliContext = [PSCustomObject]@{
                EdtCliPath = ($null -ne $inst) ? $inst.CliPath : $null
                VmPath     = ${toolCfg}?.vm_path
                TimeoutSec = ${toolCfg}?.timeout_sec ?? 7200
                JvmArgs    = $cleanJvmArgs
            }
        }

        # 6. Найденные, но не рабочие расширения.
        $unused = @(Get-EdtWtUnusedExtensions -Context $ctx | ForEach-Object { Split-Path -Leaf $_ })
        if ($unused.Count -gt 0) {
            Write-Host "    Не в рабочих: $($unused -join ', '). Включить: edt project ext $($ctx.ProjectName)" -ForegroundColor Yellow
        }

        if ($isDryRun -or -not $PSCmdlet.ShouldProcess($ctx.ReferenceDir, "Собрать эталон заново (команд 1cedtcli: $($batch.Commands.Count))")) {
            $batch.Print()
            return
        }

        # 7. Замок остаётся удержанным непрерывно до завершения замены эталона.
        $commit = (@(Invoke-EdtWtGit -C $ctx.CloneDir rev-parse HEAD 2>$null) -join '').Trim()
        $allNamesArr = $allNames.ToArray()
        Invoke-EdtWtSafeWarmup -Context $ctx -SkipLock -Build {
            param($dir)
            Invoke-EdtWtCli -Context $cliContext -WorkspaceDir $dir -Commands $batch.ToArray() -BatchName 'warmup_batch.txt'
            $missing = Get-EdtWtUnbuiltProjects -WorkspaceDir $dir -ProjectNames $allNamesArr
            if ($missing.Count -gt 0) {
                throw "Эталон собран не полностью: нет результатов проверки проектов $($missing -join ', ')."
            }
            Copy-EdtWtPreferences -Context $ctx -WorkspaceDir $dir | Out-Null
            $stamp = [ordered]@{
                branch   = $refBranch
                commit   = $commit
                built_at = (Get-Date).ToString('o')
                projects = [string[]]$allNamesArr
            }
            [System.IO.File]::WriteAllText((Join-Path $dir $script:EdtWtReferenceStampName), ($stamp | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
            if ($commit) {
                Save-EdtWtSourceTimes -RepoPath $ctx.CloneDir -Commit $commit -WorkspaceDir $dir
            }
        }

        $shortCommit = $commit.Substring(0, [Math]::Min(9, $commit.Length))
        Write-Host "✓ Эталон собран: $($ctx.ReferenceDir) [$refBranch $shortCommit]" -ForegroundColor Green
    } catch [EdtLockException] {
        throw [EdtLockException]::new("Эталон проекта '$($ctx.ProjectName)' уже собирается или занят: $($_.Exception.Message)", $_.Exception.LockPath)
    } finally {
        if ($null -ne $lock) {
            Exit-EdtWtFileLock -Handle $lock -Path $lockPath
        }
    }
}

function Update-EdtWtReference {
    <#
      Подтягивает эталонную ветку клонов и пересобирает эталоны проектов.
      Заблокированные проекты ([EdtLockException]) и ошибки не останавливают
      обход: проект получает статус 'skipped' с причиной.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Position = 0)]
        [string[]]$Project,

        [switch]$SkipGit,

        [switch]$DryRun
    )

    $isDryRun = $WhatIfPreference -or $DryRun

    $cfg = Get-EdtWtConfig
    $knownProjects = ($null -ne $cfg.projects) ? @($cfg.projects.Keys | Sort-Object) : @()
    $names = $Project ? @($Project) : $knownProjects
    $remote = $cfg.git.remote ? $cfg.git.remote : 'origin'
    $started = Get-Date
    $report = [System.Collections.Generic.List[PSCustomObject]]::new()

    Write-Host '==> Обновление эталонов' -ForegroundColor Green

    foreach ($name in $names) {
        $row = [PSCustomObject]@{
            PSTypeName = 'EdtWorktree.ReferenceUpdate'
            Project    = $name
            Status     = 'skipped'
            Detail     = ''
            Seconds    = 0
        }
        $stepStarted = Get-Date
        $lockPath = ''
        $lock = $null

        try {
            if ($null -eq $cfg.projects -or -not $cfg.projects.ContainsKey($name)) {
                throw "проект не зарегистрирован (edt project add $name)"
            }

            $projDef = Get-EdtWtProjectDef -Config $cfg -Name $name
            $refBranch = $projDef.ref_branch
            $repo = Join-Path $cfg.paths.repos_root $name
            if (-not (Test-Path -LiteralPath $repo)) {
                throw "каталог проекта не найден: $repo"
            }

            $ctx = Get-EdtWtContext -Path $repo -ProjectName $name
            if (-not $isDryRun) {
                $lockPath = Join-Path (Split-Path -Parent $ctx.ReferenceDir) $script:EdtWtWarmupLockName
                $lock = Enter-EdtWtFileLock -Path $lockPath -Description "прогрев эталона $name"
            }
            Assert-EdtWtReferenceFree -Context $ctx

            if (-not $SkipGit) {
                Write-Host "    [$name] обновление ветки $refBranch в клоне..." -ForegroundColor Cyan
                if (-not $isDryRun -and $PSCmdlet.ShouldProcess($repo, "git fetch и перемотка ветки $refBranch ($remote)")) {
                    $git = Update-EdtWtBranch -WorktreePath $repo -Branch $refBranch -Remote $remote
                    if (-not $git.Success) {
                        throw [EdtGitException]::new($git.Message)
                    }
                    Write-Host "    [$name] $($git.Message)" -ForegroundColor Gray
                    $row.Detail = $git.Message
                }
            }

            $stamp = Get-EdtWtReferenceStamp -WorkspaceDir $ctx.ReferenceDir
            $head = (@(Invoke-EdtWtGit -C $repo rev-parse HEAD 2>$null) -join '').Trim()
            if (-not $SkipGit -and $stamp -and $head -and $stamp.commit -eq $head) {
                $shortHead = $head.Substring(0, [Math]::Min(9, $head.Length))
                Write-Host "    [$name] эталон уже собран с $shortHead, пропуск." -ForegroundColor Gray
                $row.Status = 'current'
                $row.Seconds = [int]((Get-Date) - $stepStarted).TotalSeconds
                $report.Add($row)
                continue
            }

            $warmupParams = @{
                ProjectName = $name
                Path        = $repo
                SkipGit     = $true
                SkipLock    = $true
            }
            if ($isDryRun) {
                $warmupParams['DryRun'] = $true
                $warmupParams['WhatIf'] = $true
            }
            if ($PSBoundParameters.ContainsKey('Confirm')) {
                $warmupParams['Confirm'] = $PSBoundParameters['Confirm']
            }

            Invoke-EdtWorktreeWarmup @warmupParams
            $row.Status = $isDryRun ? 'planned' : 'updated'
        } catch [EdtLockException] {
            $row.Status = 'skipped'
            $row.Detail = $_.Exception.Message
            Write-Host "    [$name] пропуск (заблокирован): $($_.Exception.Message)" -ForegroundColor Yellow
        } catch {
            $row.Status = 'skipped'
            $row.Detail = $_.Exception.Message
            Write-Host "    [$name] пропуск: $($_.Exception.Message)" -ForegroundColor Yellow
        } finally {
            if ($null -ne $lock) {
                Exit-EdtWtFileLock -Handle $lock -Path $lockPath
            }
        }

        $row.Seconds = [int]((Get-Date) - $stepStarted).TotalSeconds
        $report.Add($row)
    }

    $total = [int]((Get-Date) - $started).TotalMinutes
    $ok = @($report | Where-Object Status -eq 'updated').Count
    Write-Host "==> Готово за $total мин: обновлено $ok из $($report.Count)" -ForegroundColor Green

    return [PSCustomObject[]]@($report)
}
