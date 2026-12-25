# ==============================================================================
# Команды конфигурации, настройки и диагностики окружения EdtWorktree v5.0
# Слой: Commands (может вызывать Services/* и Commands/*; без Cli/* и Public/*).
# ==============================================================================

function Get-EdtConfig {
    <#
    .SYNOPSIS
        Возвращает конфигурацию [EdtConfig], значение конкретного ключа или путь к config.json.
    .PARAMETER Key
        Ключ вида раздел.имя (например, edt.max_heap, paths.repos_root, edt.prefs_source).
    .PARAMETER Path
        Вернуть только путь к config.json.
    .EXAMPLE
        Get-EdtConfig
    .EXAMPLE
        Get-EdtConfig -Key edt.max_heap
    .EXAMPLE
        Get-EdtConfig -Path
    #>
    [CmdletBinding()]
    [OutputType([EdtConfig], [object])]
    param(
        [Parameter(Position = 0)][string]$Key,
        [switch]$Path
    )

    if ($Path) {
        return (Get-EdtWtUserConfigPath)
    }

    $cfg = Get-EdtWtConfig
    if (-not $Key) {
        return $cfg
    }

    if ($Key -eq 'version') {
        return $cfg.version
    }

    $knownKeys = @(
        'paths.repos_root'
        'paths.worktrees_root'
        'paths.workspaces_root'
        'edt.cli_path'
        'edt.gui_path'
        'edt.vm_path'
        'edt.prefs_source'
        'edt.max_heap'
        'edt.gui_max_heap'
        'edt.extra_vmargs'
        'edt.timeout_sec'
        'edt.vrunner_path'
        'git.remote'
        'git.branch_prefix'
        'mcp.port_range'
    )

    $parts = $Key -split '\.', 2
    if ($parts.Count -ne 2) {
        throw [EdtUsageException]::new("Неизвестный ключ '$Key'. Допустимые ключи: $($knownKeys -join ', ').")
    }

    $section, $name = $parts
    if ($section -notin @('paths', 'edt', 'git', 'mcp')) {
        throw [EdtUsageException]::new("Неизвестный ключ '$Key'. Допустимые ключи: $($knownKeys -join ', ').")
    }

    $sectionObj = $cfg.$section
    if ($sectionObj.PSObject.Properties[$name] -and $name -ne 'extra') {
        return $sectionObj.$name
    }
    if ($null -ne $sectionObj.extra -and $sectionObj.extra.ContainsKey($name)) {
        return $sectionObj.extra[$name]
    }
    if ($Key -in $knownKeys) {
        return $null
    }

    throw [EdtUsageException]::new("Неизвестный ключ '$Key'. Допустимые ключи: $($knownKeys -join ', ').")
}

function Set-EdtConfig {
    <#
    .SYNOPSIS
        Меняет один параметр конфигурации по ключу и сохраняет config.json v3.
    .DESCRIPTION
        Допустимые ключи: paths.repos_root, paths.worktrees_root, paths.workspaces_root,
        edt.cli_path, edt.gui_path, edt.vm_path, edt.prefs_source, edt.max_heap,
        edt.gui_max_heap, edt.extra_vmargs, edt.timeout_sec, edt.vrunner_path,
        git.remote, git.branch_prefix, mcp.port_range.
        Значение 'null' или пустое сбрасывает параметр (авто или значение по умолчанию).
    .PARAMETER Key
        Ключ вида раздел.имя.
    .PARAMETER Value
        Новое значение.
    .EXAMPLE
        Set-EdtConfig -Key edt.max_heap -Value 16g
    .EXAMPLE
        Set-EdtConfig -Key edt.cli_path -Value null
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Key,
        [Parameter(Mandatory, Position = 1)][AllowNull()][AllowEmptyString()][string]$Value
    )

    $kinds = [ordered]@{
        'paths.repos_root'      = 'string'
        'paths.worktrees_root'  = 'string'
        'paths.workspaces_root' = 'string'
        'edt.cli_path'          = 'path'
        'edt.gui_path'          = 'path'
        'edt.vm_path'           = 'path'
        'edt.prefs_source'      = 'path'
        'edt.max_heap'          = 'heap'
        'edt.gui_max_heap'      = 'heap'
        'edt.extra_vmargs'      = 'string'
        'edt.timeout_sec'       = 'positiveInt'
        'edt.vrunner_path'      = 'path'
        'git.remote'            = 'string'
        'git.branch_prefix'     = 'string'
        'mcp.port_range'        = 'portRange'
    }
    if (-not $kinds.Contains($Key)) {
        throw [EdtUsageException]::new("Неизвестный ключ '$Key'. Допустимые ключи: $($kinds.Keys -join ', ').")
    }

    $newValue = $null
    if (-not [string]::IsNullOrWhiteSpace($Value) -and $Value.Trim() -ne 'null') {
        $newValue = $Value
        switch ($kinds[$Key]) {
            'heap' {
                if ($Value -notmatch '^\d+[gGmM]$') {
                    throw [EdtUsageException]::new("Недопустимое значение '$Value' для $Key. Ожидается число с суффиксом g или m, например 16g.")
                }
            }
            'positiveInt' {
                [int]$n = 0
                if ($Value -notmatch '^\d+$' -or -not [int]::TryParse($Value, [ref]$n) -or $n -le 0) {
                    throw [EdtUsageException]::new("Недопустимое значение '$Value' для $Key. Ожидается целое число больше нуля.")
                }
                $newValue = $n
            }
            'portRange' {
                if (-not (ConvertFrom-EdtWtPortRange -PortRange $Value)) {
                    throw [EdtUsageException]::new("Недопустимое значение '$Value' для $Key. Ожидается диапазон портов от-до (1024..65535, начало <= конец), например 32911-32999.")
                }
            }
            'path' {
                if (-not (Test-Path -LiteralPath $Value)) {
                    Write-Warning "Путь для $Key не существует: $Value"
                }
            }
        }
    }

    $cfg = Get-EdtWtConfig
    $section, $name = $Key -split '\.', 2
    $sectionObj = $cfg.$section
    if ($sectionObj.PSObject.Properties[$name] -and $name -ne 'extra') {
        $sectionObj.$name = $newValue
    } else {
        $sectionObj.extra ??= @{}
        if ($null -eq $newValue) {
            [void]$sectionObj.extra.Remove($name)
        } else {
            $sectionObj.extra[$name] = $newValue
        }
    }

    if ($PSCmdlet.ShouldProcess((Get-EdtWtUserConfigPath), "Установить $Key")) {
        Save-EdtWtConfig -Config $cfg | Out-Null
        $shown = ($null -eq $newValue) ? 'null (по умолчанию)' : "$newValue"
        Write-Host "✓ $Key = $shown" -ForegroundColor Green
    }
}

function Invoke-EdtSetup {
    <#
    .SYNOPSIS
        Первичная настройка: три каталога, поиск EDT, регистрация проектов и установка shim.
    .DESCRIPTION
        Для каждого не переданного пути интерактивно спрашивает значение (по умолчанию
        текущее), неинтерактивно оставляет текущее. Отсутствующие каталоги создаются
        (интерактивно после вопроса). Затем показывается найденный EDT и сохраняется
        конфиг; повторный запуск не трогает зарегистрированные проекты и прочие ключи.
        Интерактивно и без -NoProjects в конце предлагается зарегистрировать клоны.
    .PARAMETER ReposRoot
        Каталог клонов репозиториев.
    .PARAMETER WorktreesRoot
        Каталог git-worktree.
    .PARAMETER WorkspacesRoot
        Каталог рабочих областей EDT.
    .PARAMETER NoProjects
        Не предлагать регистрацию проектов.
    .EXAMPLE
        Invoke-EdtSetup
    .EXAMPLE
        Invoke-EdtSetup -ReposRoot D:\git -WorktreesRoot D:\wt -WorkspacesRoot D:\ws
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([EdtConfig])]
    param(
        [string]$ReposRoot,
        [string]$WorktreesRoot,
        [string]$WorkspacesRoot,
        [switch]$NoProjects
    )

    # Сначала чтение: повреждённый конфиг должен остановить setup до любых действий.
    $cfg = Get-EdtWtConfig
    $interactive = Test-EdtWtInteractive
    Write-Host "`n=== [EdtWorktree] Настройка окружения ===" -ForegroundColor Cyan

    $items = @(
        @{ Key = 'repos_root'; Value = $ReposRoot; Prompt = 'Каталог клонов репозиториев' }
        @{ Key = 'worktrees_root'; Value = $WorktreesRoot; Prompt = 'Каталог git-worktree' }
        @{ Key = 'workspaces_root'; Value = $WorkspacesRoot; Prompt = 'Каталог рабочих областей EDT' }
    )
    foreach ($item in $items) {
        if ($item.Value) {
            $cfg.paths.($item.Key) = $item.Value
        } elseif ($interactive) {
            $answer = Read-EdtWtAnswer -Prompt $item.Prompt -Default $cfg.paths.($item.Key)
            if ($answer) { $cfg.paths.($item.Key) = $answer }
        }
    }

    foreach ($item in $items) {
        $dir = $cfg.paths.($item.Key)
        if (-not $dir -or (Test-Path -LiteralPath $dir)) { continue }
        $create = $true
        if ($interactive) {
            $reply = Read-EdtWtAnswer -Prompt "Каталог '$dir' не существует. Создать? (Y/n)" -Default 'Y'
            $create = (-not $reply) -or ($reply -match '^[yYдД]')
        }
        if ($create -and $PSCmdlet.ShouldProcess($dir, 'Создать каталог')) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Write-Host "  Создан: $dir" -ForegroundColor Gray
        }
    }

    $found = @(Find-EdtWtCli)
    if ($cfg.edt.cli_path) {
        Write-Host "EDT: $($cfg.edt.cli_path) (задан в конфиге)" -ForegroundColor Gray
    } elseif ($found.Count -gt 0) {
        Write-Host "EDT найден: $($found[0].Version) ($($found[0].Path))" -ForegroundColor Gray
    } else {
        Write-Host 'EDT не найден - укажите: edt config set edt.cli_path <путь>' -ForegroundColor Yellow
    }

    if ($PSCmdlet.ShouldProcess((Get-EdtWtUserConfigPath), 'Сохранить конфигурацию')) {
        $saved = Save-EdtWtConfig -Config $cfg
        Write-Host "✓ Настройки сохранены: $saved" -ForegroundColor Green
        if ($interactive -and -not $NoProjects) {
            Add-EdtProject
        }
    }

    if ($PSCmdlet.ShouldProcess((Get-EdtWtShimDir), 'Установить shim edt')) {
        # Установщик с -NoPath (EDT_INSTALL_NOPATH=1): shim ставится без записи в PATH.
        $shimDir = Install-EdtWtShim -NoPath:($env:EDT_INSTALL_NOPATH -eq '1')
        Write-Host "✓ Shim edt (nushell, cmd, планировщик): $shimDir" -ForegroundColor Green
    }

    return (Get-EdtConfig)
}

function Test-EdtEnvironment {
    <#
    .SYNOPSIS
        Проверяет окружение и зарегистрированные проекты; для каждой проблемы даёт подсказку.
    .DESCRIPTION
        Только чтение: не запускает процессов EDT, не ходит в сеть и ничего не пишет.
        Возвращает [EdtDoctorItem[]] со статусами Ok, Warn, Fail. Не бросает исключений
        на пустом или повреждённом конфиге — такое состояние отражается строкой Fail.
    .EXAMPLE
        Test-EdtEnvironment | Format-Table -AutoSize
    #>
    [CmdletBinding()]
    [OutputType([EdtDoctorItem[]])]
    param()

    $rows = [System.Collections.Generic.List[EdtDoctorItem]]::new()
    $add = {
        param([string]$Name, [EdtDoctorStatus]$Status, [string]$Detail = '', [string]$Hint = '')
        $item = [EdtDoctorItem]::new()
        $item.Name = $Name
        $item.Status = $Status
        $item.Detail = $Detail
        $item.Hint = $Hint
        $rows.Add($item)
    }
    $quote = { param([string]$p) ($p -match '\s') ? "`"$p`"" : $p }

    # Повреждённый конфиг - единственная строка отчёта.
    try {
        $cfg = Get-EdtWtConfig
    } catch {
        & $add 'Конфиг' ([EdtDoctorStatus]::Fail) $_.Exception.Message 'Исправьте файл или удалите его и выполните edt setup'
        return $rows.ToArray()
    }

    # PowerShell и git
    $psVer = $PSVersionTable.PSVersion
    if ($psVer.Major -ge 7) {
        & $add 'PowerShell 7+' ([EdtDoctorStatus]::Ok) "$psVer"
    } else {
        & $add 'PowerShell 7+' ([EdtDoctorStatus]::Fail) "Версия $psVer" 'winget install Microsoft.PowerShell'
    }

    $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
        & $add 'git в PATH' ([EdtDoctorStatus]::Ok) $git.Source
    } else {
        & $add 'git в PATH' ([EdtDoctorStatus]::Fail) 'git не найден' 'winget install Git.Git'
    }

    # Постоянный shim для nushell, cmd, планировщика
    if ((Test-EdtWtShim) -eq 'ok') {
        & $add 'shim' ([EdtDoctorStatus]::Ok) (Get-EdtWtShimDir)
    } else {
        & $add 'shim' ([EdtDoctorStatus]::Warn) "Shim edt для других оболочек не установлен: $(Get-EdtWtShimDir)" 'edt setup'
    }

    # EDT
    $edtCli = $null
    $edtDetail = ''
    $cliPath = $cfg.edt.cli_path
    if ($cliPath) {
        if (Test-Path -LiteralPath $cliPath) {
            $edtCli = $cliPath
            $edtDetail = "$cliPath (edt.cli_path)"
        } else {
            & $add 'EDT' ([EdtDoctorStatus]::Fail) "edt.cli_path указывает на несуществующий файл: $cliPath" 'edt config set edt.cli_path null'
        }
    } else {
        $found = @(Find-EdtWtCli)
        if ($found.Count -gt 0) {
            $edtCli = $found[0].Path
            $edtDetail = "$($found[0].Path) (версия $($found[0].Version), автопоиск)"
        } else {
            & $add 'EDT' ([EdtDoctorStatus]::Fail) '1cedtcli не найден' 'edt config set edt.cli_path <путь к 1cedtcli.exe>'
        }
    }
    if ($edtCli) {
        & $add 'EDT' ([EdtDoctorStatus]::Ok) $edtDetail
    }

    # JVM для GUI
    $vmPath = $cfg.edt.vm_path
    if ($edtCli) {
        $gui = Join-Path (Split-Path -Parent ($edtCli -replace '/', '\')) '1cedt.exe'
        try {
            $jvm = Resolve-EdtWtGuiJvm -EdtGuiPath $gui -VmPath $vmPath
            if ($jvm.Reason -eq 'none') {
                & $add 'JVM для GUI' ([EdtDoctorStatus]::Warn) 'JDK 17 с JavaFX не найдена, EDT запустится без -vm' 'edt config set edt.vm_path <путь к JDK с JavaFX>'
            } else {
                $what = $jvm.Path ? $jvm.Path : 'без -vm (задан в 1cedt.ini)'
                & $add 'JVM для GUI' ([EdtDoctorStatus]::Ok) "$what (причина: $($jvm.Reason))"
            }
        } catch {
            & $add 'JVM для GUI' ([EdtDoctorStatus]::Fail) "Не удалось определить JVM: $($_.Exception.Message)" 'edt config set edt.vm_path <путь к JDK с JavaFX>'
        }
    }
    if ($vmPath) {
        $dll = $vmPath -replace '/', '\'
        if ($dll -notmatch '\.dll$') {
            $dll = Join-Path $dll 'bin' 'server' 'jvm.dll'
        }
        if (-not (Test-Path -LiteralPath $dll)) {
            & $add 'edt.vm_path' ([EdtDoctorStatus]::Warn) "jvm.dll не найден по edt.vm_path: $vmPath" 'edt config set edt.vm_path <путь> (или edt config set edt.vm_path null)'
        }
    }

    # Пути конфига
    foreach ($key in 'repos_root', 'worktrees_root', 'workspaces_root') {
        $dir = [string]$cfg.paths.$key
        if ($dir -and (Test-Path -LiteralPath $dir)) {
            & $add "paths.$key" ([EdtDoctorStatus]::Ok) $dir
        } else {
            & $add "paths.$key" ([EdtDoctorStatus]::Fail) "Каталог не существует: $dir" 'edt setup'
        }
    }

    # Порты MCP: только настройки рабочих областей, без сети.
    $range = [string]::IsNullOrEmpty($cfg.mcp.port_range) ? '32911-32999' : $cfg.mcp.port_range
    if (ConvertFrom-EdtWtPortRange -PortRange $range) {
        & $add 'mcp.port_range' ([EdtDoctorStatus]::Ok) $range
    } else {
        & $add 'mcp.port_range' ([EdtDoctorStatus]::Fail) "Неверный диапазон '$range': нужно от-до, 1024..65535, начало <= конец" 'edt config set mcp.port_range null'
    }

    try {
        $wsRoot = [string]($cfg.paths.workspaces_root ?? '') -replace '/', '\'
        $holders = @(if ($wsRoot) {
                foreach ($dir in Get-EdtWtWorkspaceDirs -WorkspacesRoot $wsRoot) {
                    # Эталоны и их сборочные копии (_reference*) как задачи не открывают.
                    if ($dir.Name -like '_reference*') { continue }
                    $port = Get-EdtWtMcpPort -WorkspaceDir $dir.FullName
                    if ($null -ne $port) {
                        [pscustomobject]@{ Port = $port; Project = $dir.Parent.Name; Worktree = $dir.Name }
                    }
                }
            })
        foreach ($group in @($holders | Group-Object Port | Where-Object Count -gt 1)) {
            $where = @($group.Group | ForEach-Object { "$($_.Project)\$($_.Worktree)" }) -join ', '
            & $add "порт MCP $($group.Name)" ([EdtDoctorStatus]::Warn) "Записан в нескольких рабочих областях: $where" (Get-EdtWtMcpPortFix -Config $cfg -Holders $group.Group)
        }
    } catch {
        & $add 'порты MCP' ([EdtDoctorStatus]::Fail) "Проверка портов прервалась: $($_.Exception.Message)" 'edt mcp'
    }

    # Проекты
    $names = @($cfg.projects.Keys | Sort-Object)
    if ($names.Count -eq 0) {
        & $add 'Проекты' ([EdtDoctorStatus]::Warn) 'Нет зарегистрированных проектов' 'edt project add'
    }
    foreach ($n in $names) {
        # Сбой одной проверки - строка Fail, остальные проекты проверяются дальше.
        try {
            $def = Get-EdtWtProjectDef -Config $cfg -Name $n
            $repo = Join-Path $cfg.paths.repos_root $n
            $ref = [string]$def.ref_branch

            if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
                & $add "[$n] клон" ([EdtDoctorStatus]::Fail) "Клон не найден: $repo" "edt project remove $n (или клонируйте репозиторий в $repo)"
                continue
            }
            & $add "[$n] клон" ([EdtDoctorStatus]::Ok) $repo

            $branch = Get-EdtWtCloneBranch -RepoPath $repo
            if ($branch -eq $ref) {
                & $add "[$n] ветка клона" ([EdtDoctorStatus]::Ok) $branch
            } else {
                $shown = $branch ? $branch : 'HEAD отсоединён'
                & $add "[$n] ветка клона" ([EdtDoctorStatus]::Fail) "Клон на '$shown', ожидается '$ref'" "git -C $(& $quote $repo) switch $ref"
            }

            $working = @($def.extensions | Where-Object { $_ })
            foreach ($ext in $working) {
                if (-not (Test-Path -LiteralPath (Join-Path $repo $ext))) {
                    & $add "[$n] расширение $ext" ([EdtDoctorStatus]::Warn) "Рабочее расширение отсутствует на диске: $ext" "edt project ext $n -$(Split-Path -Leaf $ext)"
                }
            }

            $context = [EdtContext]@{ CloneDir = $repo; Extensions = [string[]]$working }
            $unused = @(Get-EdtWtUnusedExtensions -Context $context)
            if ($unused.Count -gt 0) {
                & $add "[$n] новые расширения" ([EdtDoctorStatus]::Warn) "Не в списке рабочих: $($unused -join ', ')" "edt project ext $n"
            }

            $reference = Join-Path $cfg.paths.workspaces_root $n '_reference'
            if (Test-Path -LiteralPath $reference) {
                & $add "[$n] эталон" ([EdtDoctorStatus]::Ok) $reference
            } else {
                & $add "[$n] эталон" ([EdtDoctorStatus]::Warn) 'Эталонная рабочая область не собрана' "edt warmup $n"
            }
        } catch {
            & $add "[$n] проверка" ([EdtDoctorStatus]::Fail) "Проверка проекта прервалась: $($_.Exception.Message)" 'edt project list'
        }
    }

    return $rows.ToArray()
}
