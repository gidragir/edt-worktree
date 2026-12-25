# ==============================================================================
# Сервис рабочих областей (workspace), эталона и батчей 1cedtcli (слой Workspace)
# Зависимости: Common, Interaction, Git, Config, Eclipse, Edt, Project
# ==============================================================================

function Assert-EdtWtReferenceFree {
    <#
      Эталон не должен быть занят EDT. Процессы не закрываются: занятый эталон - отказ.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][EdtContext]$Context)

    $busy = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $Context.ReferenceDir)
    if ($busy.Count -gt 0) {
        $holders = ($busy | ForEach-Object { "$($_.Name):$($_.ProcessId)" }) -join ', '
        $lockFile = Join-Path $Context.ReferenceDir '.metadata' '.lock'
        throw [EdtLockException]::new("Эталон занят: $holders. Закройте EDT и повторите.", $lockFile)
    }
}

function Get-EdtWtExtensionNames {
    <# Имена (папки) рабочих расширений проекта из Context.Extensions (пути относительно клона). #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][EdtContext]$Context)

    return [string[]]@($Context.Extensions | Where-Object { $_ } | ForEach-Object { Split-Path -Leaf $_ })
}

function Get-EdtWtUnusedExtensions {
    <#
      Расширения, найденные в клоне, но не включённые в рабочие (Context.Extensions).
      Возвращает относительные пути (RelPath). Нужна warmup и doctor.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][EdtContext]$Context)

    $working = @($Context.Extensions | Where-Object { $_ } | ForEach-Object { $_.Replace('\', '/').Trim('/') })
    $found = @(Find-EdtWtEdtProjects -RepoPath $Context.CloneDir | Where-Object { $_.Kind -eq 'Extension' })
    return [string[]]@($found | Where-Object { $working -inotcontains $_.RelPath } | ForEach-Object { $_.RelPath })
}

function Get-EdtWtImportTargets {
    <#
      Каталоги проектов, которые нужно импортировать в рабочую область.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Extensions,
        [switch]$IncludeConfiguration,
        [string]$WorkspaceDir
    )

    $ws = $WorkspaceDir ? $WorkspaceDir : $Context.WorkspaceDir
    $existing = @(Get-EdtWtWorkspaceProjectNames -WorkspaceDir $ws)

    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($IncludeConfiguration) {
        $candidates.Add((Join-Path $Context.WorktreePath $Context.CfProject))
    }
    foreach ($ext in $Extensions) {
        # Имя расширения -> путь из конфига проекта; иначе трактуется как путь от корня worktree.
        $rel = @($Context.Extensions | Where-Object { (Split-Path -Leaf $_) -ieq $ext } | Select-Object -First 1)
        $targetRel = $rel.Count -gt 0 ? $rel[0] : $ext
        $candidates.Add((Join-Path $Context.WorktreePath ($targetRel.Replace('/', '\'))))
    }

    $targets = [System.Collections.Generic.List[string]]::new()
    $skipped = [System.Collections.Generic.List[string]]::new()

    foreach ($dir in $candidates) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir '.project'))) {
            Write-Host "    [skip] Не EDT-проект или каталог отсутствует: $dir" -ForegroundColor Yellow
            $skipped.Add($dir)
            continue
        }

        $name = Get-EdtWtEclipseProjectName -ProjectDir $dir
        if ($existing -contains $name) {
            Write-Host "    [skip] Проект '$name' уже в рабочей области." -ForegroundColor DarkGray
            $skipped.Add($dir)
            continue
        }

        $targets.Add($dir)
    }

    return [PSCustomObject]@{
        Targets  = @($targets)
        Skipped  = @($skipped)
        Existing = $existing
    }
}

function Get-EdtWtPrefsSource {
    <#
      Донор настроек IDE: только edt.prefs_source из config.json - файл экспорта
      настроек Eclipse (.epf), корень рабочей области или сам каталог .settings.
      Не задан или не найден - $null.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][EdtContext]$Context)

    $cfg = $Context.Config ?? (Get-EdtWtConfig)
    $extra = $cfg.edt?.extra
    $prefsSource = ($null -ne $extra -and $extra.ContainsKey('prefs_source')) ? [string]$extra['prefs_source'] : ''
    if ([string]::IsNullOrWhiteSpace($prefsSource)) { return $null }

    $candidate = $prefsSource.Replace('/', '\')
    if ($candidate -match '\.epf$') {
        return (Test-Path -LiteralPath $candidate -PathType Leaf) ? $candidate : $null
    }

    $direct = ($candidate -match '\.settings$') ? $candidate : (Get-EdtWtSettingsDir -WorkspaceDir $candidate)
    return (Test-Path -LiteralPath $direct) ? $direct : $null
}

function Copy-EdtWtPreferences {
    <#
      Переносит пользовательские настройки IDE в рабочую область: из экспорта
      .epf - все ключи рабочей области, из каталога-донора - только переносимые
      файлы ($script:EdtWtPortablePrefs).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [string]$SourceDir,
        [switch]$Force
    )

    $title = Get-EdtWtWorkspaceTitle -Context $Context -WorkspaceDir $WorkspaceDir
    $src = if ($SourceDir) {
        ($SourceDir -match '\.(settings|epf)$') ? $SourceDir : (Get-EdtWtSettingsDir -WorkspaceDir $SourceDir)
    } else {
        Get-EdtWtPrefsSource -Context $Context
    }

    if (-not $src -or -not (Test-Path -LiteralPath $src)) {
        Write-Host '    [skip] Донор настроек IDE не найден (edt.prefs_source в config.json).' -ForegroundColor DarkGray
        Set-EdtWtWorkspaceName -WorkspaceDir $WorkspaceDir -Title $title
        return @()
    }

    if (Test-Path -LiteralPath $src -PathType Leaf) {
        # Экспорт .epf применяется один раз на версию файла: хеш лежит в .metadata.
        $marker = Join-Path $WorkspaceDir '.metadata' '.edtwt-prefs'
        $hash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
        if (-not $Force -and (Test-Path -LiteralPath $marker) -and (Get-Content -LiteralPath $marker -Raw).Trim() -eq $hash) {
            Write-Host "    Настройки IDE из $src уже применены." -ForegroundColor DarkGray
            Set-EdtWtWorkspaceName -WorkspaceDir $WorkspaceDir -Title $title
            return @()
        }
        $busy = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $WorkspaceDir)
        if ($busy.Count -gt 0) {
            Write-Host '    [skip] Настройки IDE не применены: рабочая область открыта в EDT, он перезапишет их при выходе.' -ForegroundColor Yellow
            return @()
        }
        $result = Import-EdtWtEpf -EpfPath $src -WorkspaceDir $WorkspaceDir
        Set-Content -LiteralPath $marker -Value $hash -Encoding ascii
        Set-EdtWtWorkspaceName -WorkspaceDir $WorkspaceDir -Title $title
        $note = $result.Skipped -gt 0 ? ", вне рабочей области пропущено: $($result.Skipped)" : ''
        Write-Host "    Настройки IDE применены из $src (ключей: $($result.Applied), узлов: $($result.Nodes.Count)$note)." -ForegroundColor DarkGray
        return $result.Nodes
    }

    $dst = Get-EdtWtSettingsDir -WorkspaceDir $WorkspaceDir
    New-Item -ItemType Directory -Force -Path $dst | Out-Null

    $copied = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $script:EdtWtPortablePrefs) {
        $from = Join-Path $src $name
        if (-not (Test-Path -LiteralPath $from)) { continue }
        $to = Join-Path $dst $name
        if ((Test-Path -LiteralPath $to) -and -not $Force) { continue }
        Copy-Item -LiteralPath $from -Destination $to -Force
        $copied.Add($name)
    }

    Set-EdtWtWorkspaceName -WorkspaceDir $WorkspaceDir -Title $title

    if ($copied.Count -gt 0) {
        Write-Host "    Настройки IDE перенесены из $src ($($copied.Count) файлов)." -ForegroundColor DarkGray
    } else {
        Write-Host '    Настройки IDE уже на месте (перенос не требуется).' -ForegroundColor DarkGray
    }
    return @($copied)
}

function Get-EdtWtReferenceStamp {
    <#
      Отметка сборки эталона (.edtwt-reference.json в корне рабочей области):
      ветка, коммит клона и время сборки. Нет файла или он битый - $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][string]$WorkspaceDir)

    $file = Join-Path $WorkspaceDir $script:EdtWtReferenceStampName
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try {
        return (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        Write-Verbose "Не удалось прочитать отметку эталона '$file': $($_.Exception.Message)"
        return $null
    }
}

function Get-EdtWtUnbuiltProjects {
    <#
      Проекты рабочей области без результатов сборки и проверки: нет индекса
      проверок (com._1c.g5.v8.dt.validation\project\<имя>\index) или кэша
      проверенных объектов (cache\object_checkid_cache).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$ProjectNames
    )

    $root = Join-Path $WorkspaceDir '.metadata' '.plugins' 'com._1c.g5.v8.dt.validation' 'project'
    $missing = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $ProjectNames) {
        $index = Join-Path $root $name 'index'
        $cache = Join-Path $root $name 'cache' 'object_checkid_cache'
        $hasIndex = (Test-Path -LiteralPath $index) -and @(Get-ChildItem -LiteralPath $index -File -ErrorAction SilentlyContinue).Count -gt 0
        if (-not $hasIndex -or -not (Test-Path -LiteralPath $cache)) { $missing.Add($name) }
    }
    return , [string[]]@($missing)
}

function Get-EdtWtWorkspaceDirs {
    <#
      Каталоги рабочих областей <WorkspacesRoot>\<project>\<ws>, включая
      эталоны _reference; с ProjectName - только этого проекта. Нет корня - пусто.
    #>
    [CmdletBinding()]
    [OutputType([IO.DirectoryInfo])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [string]$ProjectName = ''
    )

    Get-ChildItem -LiteralPath $WorkspacesRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { -not $ProjectName -or $_.Name -eq $ProjectName } |
        Get-ChildItem -Directory -ErrorAction SilentlyContinue
}

function Save-EdtWtSourceTimes {
    <#
      Записывает рядом с отметкой сборки эталона даты файлов, из которых он
      собран (строки "ticks<TAB>путь"). По ним edt open выравнивает даты файлов
      worktree: см. Sync-EdtWtSourceTimes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $times = Get-EdtWtSourceTimes -RepoPath $RepoPath -Commit $Commit
    if ($null -eq $times) { return }
    $lines = [System.Collections.Generic.List[string]]::new($times.Count)
    foreach ($pair in $times.GetEnumerator()) { $lines.Add("$($pair.Value)`t$($pair.Key)") }
    $target = Join-Path $WorkspaceDir $script:EdtWtSourceTimesName
    [IO.File]::WriteAllLines($target, $lines, [Text.UTF8Encoding]::new($false))
}

function Sync-EdtWtSourceTimes {
    <#
      Ставит файлам worktree, совпадающим с коммитом эталона, даты, которые эти
      файлы имели при сборке эталона. Вызывается только для новой области,
      только что склонированной из эталона. Без файла дат выравнивание не выполняется.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)][EdtContext]$Context)

    $stamp = Get-EdtWtReferenceStamp -WorkspaceDir $Context.ReferenceDir
    $commit = ($null -ne $stamp -and $null -ne $stamp.PSObject.Properties['commit']) ? [string]$stamp.commit : ''
    if (-not $commit) { return 0 }

    $file = Join-Path $Context.ReferenceDir $script:EdtWtSourceTimesName
    if (-not (Test-Path -LiteralPath $file)) {
        Write-Host "    [warn] Эталон собран прежней версией модуля: первая загрузка EDT будет долгой. Пересоберите его: edt warmup $($Context.ProjectName)" -ForegroundColor Yellow
        return 0
    }

    $times = [System.Collections.Generic.Dictionary[string, long]]::new([StringComparer]::Ordinal)
    foreach ($line in [IO.File]::ReadLines($file)) {
        $tab = $line.IndexOf("`t")
        if ($tab -gt 0) { $times[$line.Substring($tab + 1)] = [long]$line.Substring(0, $tab) }
    }

    $changed = Get-EdtWtChangedFiles -RepoPath $Context.WorktreePath -Commit $commit
    if ($null -eq $changed) {
        Write-Host "    [warn] Не удалось сравнить worktree с эталоном (коммит $commit): первая загрузка EDT будет долгой." -ForegroundColor Yellow
        return 0
    }

    $aligned = 0
    $failed = 0
    foreach ($pair in $times.GetEnumerator()) {
        if ($changed.Contains($pair.Key)) { continue }
        $path = Join-Path $Context.WorktreePath $pair.Key
        if (-not [IO.File]::Exists($path)) { continue }
        try {
            if ([IO.File]::GetLastWriteTimeUtc($path).Ticks -eq $pair.Value) { continue }
            [IO.File]::SetLastWriteTimeUtc($path, [datetime]::new($pair.Value, [DateTimeKind]::Utc))
            $aligned++
        } catch {
            $failed++
        }
    }

    # git помнит прежние даты: без обновления индекса первый git status перечитал бы все файлы.
    if ($aligned -gt 0) {
        Invoke-EdtWtGit -C $Context.WorktreePath update-index -q --refresh 2>$null | Out-Null
    }

    Write-Host "    ✓ Даты файлов выровнены по эталону: $aligned, отличаются от эталона: $($changed.Count)." -ForegroundColor Green
    if ($failed -gt 0) {
        Write-Host "    [warn] Не удалось изменить дату файлов: $failed (заняты или только для чтения)." -ForegroundColor Yellow
    }
    return $aligned
}

function Test-EdtWtReferenceFreshness {
    <#
      Сравнивает коммит, с которого собран эталон, с последним известным клону
      состоянием эталонной ветки на remote (без fetch). Возвращает число коммитов
      отставания (0 - актуален) или $null, если сравнить не с чем.
    #>
    [CmdletBinding()]
    [OutputType([Nullable[int]])]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [switch]$Quiet
    )

    $stamp = Get-EdtWtReferenceStamp -WorkspaceDir $Context.ReferenceDir
    $commit = ($null -ne $stamp -and $null -ne $stamp.PSObject.Properties['commit']) ? [string]$stamp.commit : ''
    if (-not $commit) {
        if (-not $Quiet) {
            Write-Host "    [warn] У эталона нет отметки сборки (собран прежней версией): пересоберите его, edt warmup $($Context.ProjectName)" -ForegroundColor Yellow
        }
        return $null
    }

    $cfg = $Context.Config ?? (Get-EdtWtConfig)
    $remote = $cfg.git.remote ? $cfg.git.remote : 'origin'
    $refBranch = $Context.Project?.ref_branch ?? 'pre-prod'
    $behindOut = @(Invoke-EdtWtGit -C $Context.CloneDir rev-list --count "$commit..refs/remotes/$remote/$refBranch" 2>$null)
    if ($LASTEXITCODE -ne 0 -or $behindOut.Count -eq 0 -or -not $behindOut[0]) { return $null }

    $behindCount = [int]$behindOut[0]
    if ($behindCount -gt 0 -and -not $Quiet) {
        $builtAtRaw = ($null -ne $stamp.PSObject.Properties['built_at']) ? $stamp.built_at : ''
        $built = try { ([datetime]$builtAtRaw).ToString('dd.MM.yyyy HH:mm') } catch { [string]$builtAtRaw }
        Write-Host "    [warn] Эталон собран $built и отстал от $remote/$refBranch на $behindCount коммит(ов): обновите его, edt warmup $($Context.ProjectName)" -ForegroundColor Yellow
    }
    return $behindCount
}

function Test-EdtWtWorkspaceFreshness {
    <#
      Сравнивает состав рабочей области с эталоном.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [switch]$Quiet
    )

    $refProjects = @(Get-EdtWtWorkspaceProjectNames -WorkspaceDir $Context.ReferenceDir)
    $wsProjects = @(Get-EdtWtWorkspaceProjectNames -WorkspaceDir $Context.WorkspaceDir)
    $missing = [string[]]@($refProjects | Where-Object { $wsProjects -notcontains $_ })

    if ($missing.Count -gt 0 -and -not $Quiet) {
        Write-Host "    [warn] Рабочая область отстала от эталона: нет проектов $($missing -join ', ')" -ForegroundColor Yellow
        Write-Host '           Быстрее пересобрать её из эталона: edt open <проект> <ветка> -Refresh' -ForegroundColor Yellow
    }

    return , $missing
}

function Initialize-EdtWtWorkspace {
    <#
      Готовит рабочую область к синхронизации: при необходимости пересоздаёт её
      и клонирует из готового эталона через Invoke-EdtWtRobocopy.
      Не запускает warmup и не пишет порт MCP — это задача слоя команд.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [switch]$Refresh
    )

    $wsExists = Test-Path -LiteralPath $Context.WorkspaceDir
    if ($wsExists -and -not $Refresh) {
        Write-Host '    Рабочая область уже существует — только синхронизация.' -ForegroundColor Gray
        return $true
    }

    if (-not (Test-Path -LiteralPath $Context.ReferenceDir)) {
        throw "Эталонная рабочая область не найдена: $($Context.ReferenceDir). Сначала выполните прогрев: edt warmup $($Context.ProjectName)"
    }

    if ($Refresh -and $wsExists) {
        if (-not $PSCmdlet.ShouldProcess($Context.WorkspaceDir, 'Удалить рабочую область и склонировать заново из эталона')) {
            return $false
        }
        Write-Host '    Пересоздание рабочей области из эталона (-Refresh)...' -ForegroundColor Yellow
        Stop-EdtWtProcesses -WorkspaceDir $Context.WorkspaceDir | Out-Null
        Remove-Item -LiteralPath $Context.WorkspaceDir -Recurse -Force
    }

    if (-not $PSCmdlet.ShouldProcess($Context.WorkspaceDir, "Склонировать эталон $($Context.ReferenceDir)")) {
        return $false
    }

    Write-Host '==> Клонирование эталона (robocopy)...' -ForegroundColor Cyan
    $projectWsRoot = Split-Path -Parent $Context.WorkspaceDir
    New-Item -ItemType Directory -Force -Path $projectWsRoot | Out-Null
    $excludeFiles = @(
        '.lock'
        $script:EdtWtReferenceStampName
        $script:EdtWtSourceTimesName
        $script:EdtWtValidationReportName
    )
    $tmpDir = "$($Context.WorkspaceDir).cloning"
    if (Test-Path -LiteralPath $tmpDir) {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force
    }

    $rc = 0
    try {
        $rc = Invoke-EdtWtRobocopy -Source $Context.ReferenceDir -Destination $tmpDir -ExcludeFiles $excludeFiles
        if ($rc -ge 8) {
            throw "robocopy завершился с ошибкой (ExitCode $rc). Убедитесь, что эталон не занят работающим EDT."
        }
        if (-not (Test-Path -LiteralPath $tmpDir)) {
            throw "robocopy не создал временный каталог клонирования: $tmpDir"
        }
        Rename-Item -LiteralPath $tmpDir -NewName (Split-Path -Leaf $Context.WorkspaceDir) -Force
    } catch {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw
    }
    Write-Host "    ✓ Клонирование завершено (robocopy rc=$rc)." -ForegroundColor Green

    $timesFile = Join-Path $Context.ReferenceDir $script:EdtWtSourceTimesName
    if (Test-Path -LiteralPath $timesFile) {
        Write-Host '==> Выравнивание дат файлов worktree по эталону...' -ForegroundColor Cyan
        Sync-EdtWtSourceTimes -Context $Context | Out-Null
    } else {
        Write-Host "    [warn] Эталон собран прежней версией модуля: первая загрузка EDT будет долгой. Пересоберите его: edt warmup $($Context.ProjectName)" -ForegroundColor Yellow
    }

    Set-EdtWtWorkspaceName -WorkspaceDir $Context.WorkspaceDir -Title (Get-EdtWtWorkspaceTitle -Context $Context -WorkspaceDir $Context.WorkspaceDir)
    Test-EdtWtReferenceFreshness -Context $Context | Out-Null
    return $true
}

function New-EdtWtBatch {
    <#
      Builder батча для 1cedtcli. Команды собираются как значение, поэтому их
      можно напечатать под -WhatIf и сравнить в тесте, не запуская EDT.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $batch = [PSCustomObject]@{
        Commands = [System.Collections.Generic.List[string]]::new()
    }

    $batch | Add-Member -MemberType ScriptMethod -Name AddImport -Value {
        param([Parameter(Mandatory)][string]$ProjectDir)
        $this.Commands.Add("import --project `"$($ProjectDir.Replace('\', '/'))`"")
        return $this
    }

    $batch | Add-Member -MemberType ScriptMethod -Name AddExport -Value {
        param(
            [Parameter(Mandatory)][string]$ProjectDir,
            [Parameter(Mandatory)][string]$ConfigurationFiles
        )
        $this.Commands.Add("export --project `"$($ProjectDir.Replace('\', '/'))`" --configuration-files `"$($ConfigurationFiles.Replace('\', '/'))`"")
        return $this
    }

    $batch | Add-Member -MemberType ScriptMethod -Name AddBuild -Value {
        $this.Commands.Add('build --yes true')
        return $this
    }

    $batch | Add-Member -MemberType ScriptMethod -Name AddValidate -Value {
        param(
            [Parameter(Mandatory)][string[]]$ProjectNames,
            [Parameter(Mandatory)][string]$ResultFile
        )
        $names = ($ProjectNames | ForEach-Object { "`"$_`"" }) -join ' '
        $this.Commands.Add("validate --file `"$($ResultFile.Replace('\', '/'))`" --project-name-list [$names]")
        return $this
    }

    $batch | Add-Member -MemberType ScriptMethod -Name IsEmpty -Value {
        return $this.Commands.Count -eq 0
    }

    $batch | Add-Member -MemberType ScriptMethod -Name ToArray -Value {
        return , $this.Commands.ToArray()
    }

    $batch | Add-Member -MemberType ScriptMethod -Name Print -Value {
        foreach ($c in $this.Commands) {
            Write-Host "       $c" -ForegroundColor DarkGray
        }
    }

    return $batch
}

function Invoke-EdtWtSafeWarmup {
    <#
      Пересборка эталона без окна простоя: новый эталон собирается рядом
      (<эталон>.building), а действующий остаётся на месте до успеха сборки.
      Сериализуется файловым замком (.edtwt-warmup.lock), если не передан -SkipLock
      (когда вызывающий уже держит замок на уровне операции). При сбое журналы EDT
      и дампы JVM сохраняются в <эталон>.failed, после чего каталог сборки удаляется.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [Parameter(Mandatory)][scriptblock]$Build,
        [switch]$SkipLock
    )

    $ref = $Context.ReferenceDir
    $wsRoot = Split-Path -Parent $ref
    $building = "$ref$($script:EdtWtReferenceBuildingSuffix)"
    $backup = "$ref$($script:EdtWtReferencePreviousSuffix)"
    $failedDir = "$ref$($script:EdtWtReferenceFailedSuffix)"
    $lockPath = Join-Path $wsRoot $script:EdtWtWarmupLockName

    $lock = $null
    if (-not $SkipLock) {
        $lock = Enter-EdtWtFileLock -Path $lockPath -Description "прогрев эталона $($Context.ProjectName)"
    }
    try {
        foreach ($stale in $building, $backup) {
            if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Recurse -Force }
        }

        try {
            & $Build $building
        } catch {
            $evidence = @(
                @(Get-ChildItem -LiteralPath (Join-Path $building '.metadata') -Filter '*.log' -File -Force -ErrorAction SilentlyContinue)
                @(Get-ChildItem -LiteralPath $building -Filter 'hs_err_pid*.log' -File -ErrorAction SilentlyContinue)
            )
            if ($evidence.Count -gt 0) {
                if (Test-Path -LiteralPath $failedDir) { Remove-Item -LiteralPath $failedDir -Recurse -Force }
                New-Item -ItemType Directory -Path $failedDir | Out-Null
                $evidence | Copy-Item -Destination $failedDir -Force
                Write-Host "    Журналы EDT сохранены: $failedDir" -ForegroundColor Yellow
            } else {
                Write-Host '    EDT журналов не оставил: процесс завершился до открытия рабочей области.' -ForegroundColor Yellow
            }
            if (Test-Path -LiteralPath $building) { Remove-Item -LiteralPath $building -Recurse -Force }
            if (Test-Path -LiteralPath $ref) { Write-Host '    Прежний эталон не тронут.' -ForegroundColor Yellow }
            throw
        }

        Assert-EdtWtReferenceFree -Context $Context
        $moved = $false
        if (Test-Path -LiteralPath $ref) {
            Rename-Item -LiteralPath $ref -NewName (Split-Path -Leaf $backup) -Force
            $moved = $true
        }
        try {
            Rename-Item -LiteralPath $building -NewName (Split-Path -Leaf $ref) -Force
        } catch {
            if ($moved) { Rename-Item -LiteralPath $backup -NewName (Split-Path -Leaf $ref) -Force }
            throw "Не удалось поставить новый эталон на место ($($_.Exception.Message)). Сборка оставлена в $building."
        }
        Repair-EdtWtWorkspaceLocations -WorkspaceDir $ref -WorktreePath $Context.CloneDir -ReferenceWsDir $building | Out-Null
        if ($moved) { Remove-Item -LiteralPath $backup -Recurse -Force }
    } finally {
        if (-not $SkipLock -and $null -ne $lock) {
            Exit-EdtWtFileLock -Handle $lock -Path $lockPath
        }
    }
}
