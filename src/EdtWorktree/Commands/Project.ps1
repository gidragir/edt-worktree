# ==============================================================================
# Команды управления проектами EdtWorktree v5.0
# Слой: Commands (может вызывать Services/* и Commands/*; без Cli/* и Public/*).
# ==============================================================================

function Get-EdtProject {
    <#
    .SYNOPSIS
        Возвращает зарегистрированные проекты в виде типизированных [EdtProjectDef].
    .DESCRIPTION
        Для каждого проекта применяются значения по умолчанию через Get-EdtWtProjectDef.
        Без параметра -Name возвращаются все проекты в алфавитном порядке имён.
    .PARAMETER Name
        Имя проекта. Без параметра выводятся все проекты.
    .EXAMPLE
        Get-EdtProject | Format-Table
    .EXAMPLE
        Get-EdtProject -Name my-project
    #>
    [CmdletBinding()]
    [OutputType([EdtProjectDef[]])]
    param(
        [Parameter(Position = 0)][string]$Name
    )

    $cfg = Get-EdtWtConfig
    if ($Name) {
        return [EdtProjectDef[]]@((Get-EdtWtProjectDef -Config $cfg -Name $Name))
    }

    $names = @($cfg.projects.Keys | Sort-Object)
    $result = foreach ($n in $names) {
        Get-EdtWtProjectDef -Config $cfg -Name $n
    }
    return [EdtProjectDef[]]@($result)
}

function Add-EdtProject {
    <#
    .SYNOPSIS
        Регистрирует клон из repos_root как проект.
    .DESCRIPTION
        Находит в клоне конфигурацию и расширения EDT, выбирает рабочие расширения
        и запоминает эталонную ветку (по умолчанию текущую ветку клона).
        Без -Name обрабатываются все незарегистрированные клоны repos_root.
        В неинтерактивном сеансе вопросов нет: нужны -Extensions и, если в клоне
        несколько конфигураций, -CfProject.
    .PARAMETER Name
        Имя папки клона в repos_root.
    .PARAMETER Extensions
        'all', 'none' либо имена расширений (папка или относительный путь). Без параметра
        в интерактивном сеансе показывается нумерованный список.
    .PARAMETER RefBranch
        Эталонная ветка. По умолчанию текущая ветка клона (интерактивно с вопросом).
    .PARAMETER CfProject
        Конфигурация (папка или относительный путь), если в клоне их несколько.
    .EXAMPLE
        Add-EdtProject my-project
    .EXAMPLE
        Add-EdtProject -Name demo -Extensions cfe,cfe_ad -RefBranch pre-prod
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Position = 0)][string]$Name,
        [string[]]$Extensions,
        [string]$RefBranch,
        [string]$CfProject
    )

    $cfg = Get-EdtWtConfig
    $reposRoot = $cfg.paths.repos_root
    $interactive = Test-EdtWtInteractive

    if ($Name) {
        Assert-EdtWtProjectName -Name $Name
        $names = @($Name)
    } else {
        $names = @()
        if (Test-Path -LiteralPath $reposRoot) {
            $names = @(Get-ChildItem -LiteralPath $reposRoot -Directory -Force |
                    Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName '.git')) -and -not $cfg.projects.ContainsKey($_.Name) } |
                    ForEach-Object { $_.Name })
        }
        if (-not $names.Count) {
            Write-Host "Нет незарегистрированных клонов в $reposRoot." -ForegroundColor Gray
            return
        }
    }

    foreach ($n in $names) {
        if ($cfg.projects.ContainsKey($n)) {
            Write-Warning "Проект '$n' уже зарегистрирован, пропущен. Изменить: edt project set / edt project ext."
            continue
        }
        $repo = Join-Path $reposRoot $n
        if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
            throw "Клон '$n' не найден: нет $repo (с каталогом .git). Склонируйте репозиторий в repos_root."
        }

        $found = @(Find-EdtWtEdtProjects -RepoPath $repo)
        $configs = @($found | Where-Object Kind -eq 'Configuration')
        $exts = @($found | Where-Object Kind -eq 'Extension')
        Write-Host "Проект '$n':" -ForegroundColor Cyan

        # Конфигурация
        if (-not $configs.Count) {
            throw "В клоне '$n' не найдена конфигурация 1С (.project с V8ConfigurationNature)."
        }
        if ($CfProject) {
            $cf = Resolve-EdtWtExtensionRef -Found $configs -Ref $CfProject
        } elseif ($configs.Count -eq 1) {
            $cf = [string]$configs[0].RelPath
        } elseif ($interactive) {
            for ($i = 0; $i -lt $configs.Count; $i++) {
                Write-Host ("  {0}. {1}" -f ($i + 1), $configs[$i].RelPath)
            }
            $answer = Read-EdtWtAnswer -Prompt 'Конфигурация (номер)' -Default '1'
            $idx = 0
            if (-not [int]::TryParse($answer, [ref]$idx) -or $idx -lt 1 -or $idx -gt $configs.Count) {
                throw [EdtUsageException]::new("Неверный номер конфигурации '$answer': ожидается 1-$($configs.Count).")
            }
            $cf = [string]$configs[$idx - 1].RelPath
        } else {
            throw [EdtUsageException]::new("В клоне '$n' несколько конфигураций ($(($configs.RelPath) -join ', ')): укажите -CfProject <путь>.")
        }

        # Расширения
        $picked = $null
        if ($Extensions) {
            if ($Extensions.Count -eq 1 -and $Extensions[0] -in @('all', 'все')) {
                $picked = [string[]]@($exts.RelPath)
            } elseif ($Extensions.Count -eq 1 -and $Extensions[0] -in @('none', 'нет')) {
                $picked = [string[]]@()
            } else {
                $picked = [string[]]@($Extensions | ForEach-Object { Resolve-EdtWtExtensionRef -Found $exts -Ref $_ } | Select-Object -Unique)
            }
        } elseif (-not $exts.Count) {
            $picked = [string[]]@()
        } elseif ($interactive) {
            Write-EdtWtNumberedList -Items $exts
            $picked = (Read-EdtWtExtensionChoice -Found $exts) ?? [string[]]@()
        } else {
            $extList = ($exts | ForEach-Object { Split-Path $_.RelPath -Leaf }) -join ', '
            throw [EdtUsageException]::new("Проект '$n': неинтерактивный сеанс, укажите -Extensions all|none|<имена>. Найдены: $extList.")
        }

        # Эталонная ветка
        $ref = $RefBranch
        if (-not $ref) {
            $current = Get-EdtWtCloneBranch -RepoPath $repo
            $ref = $interactive ? (Read-EdtWtAnswer -Prompt 'Эталонная ветка' -Default $current) : $current
            if (-not $ref) {
                throw [EdtUsageException]::new("Проект '$n': не удалось определить эталонную ветку (HEAD отсоединён?): укажите -RefBranch.")
            }
        }

        if ($PSCmdlet.ShouldProcess($n, "Зарегистрировать проект (ветка $ref, конфигурация $cf, расширений: $(@($picked).Count))")) {
            $def = [EdtProjectDef]::new()
            $def.name = $n
            $def.ref_branch = $ref
            $def.cf_project = $cf
            $def.extensions = [string[]]@($picked)
            $cfg.projects[$n] = $def
            Save-EdtWtConfig -Config $cfg | Out-Null
            Write-Host "✓ Проект '$n' зарегистрирован." -ForegroundColor Green
        }
    }
}

function Set-EdtProject {
    <#
    .SYNOPSIS
        Меняет эталонную ветку, конфигурацию или имя MCP-сервера проекта.
    .PARAMETER Name
        Имя зарегистрированного проекта.
    .PARAMETER RefBranch
        Новая эталонная ветка.
    .PARAMETER CfProject
        Конфигурация (папка или относительный путь), найденная в клоне.
    .PARAMETER McpName
        Имя MCP-сервера для проекта (например, edt-amadeo).
    .EXAMPLE
        Set-EdtProject demo -RefBranch pre-prod
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [string]$RefBranch,
        [string]$CfProject,
        [string]$McpName
    )

    if (-not $RefBranch -and -not $CfProject -and -not $McpName) {
        throw [EdtUsageException]::new('Укажите -RefBranch <ветка>, -CfProject <путь> и/или -McpName <имя>.')
    }

    $cfg = Get-EdtWtConfig
    $def = Get-EdtWtProjectDef -Config $cfg -Name $Name

    $cf = $null
    if ($CfProject) {
        $repo = Join-Path $cfg.paths.repos_root $Name
        if (-not (Test-Path -LiteralPath $repo)) {
            throw "Клон проекта '$Name' не найден: $repo."
        }
        $configs = @(Find-EdtWtEdtProjects -RepoPath $repo | Where-Object Kind -eq 'Configuration')
        $cf = Resolve-EdtWtExtensionRef -Found $configs -Ref $CfProject
    }

    $what = @()
    if ($RefBranch) { $what += "ветка $RefBranch" }
    if ($cf) { $what += "конфигурация $cf" }
    if ($McpName) { $what += "MCP $McpName" }
    if ($PSCmdlet.ShouldProcess($Name, "Изменить: $($what -join ', ')")) {
        if ($RefBranch) { Set-EdtWtProjectProperty -Def $def -Name 'ref_branch' -Value $RefBranch }
        if ($cf) { Set-EdtWtProjectProperty -Def $def -Name 'cf_project' -Value $cf }
        if ($McpName) { Set-EdtWtProjectProperty -Def $def -Name 'mcp_name' -Value $McpName }
        # Get-EdtWtProjectDef возвращает копию, поэтому обновлённый объект кладётся обратно.
        $cfg.projects[$Name] = $def
        Save-EdtWtConfig -Config $cfg | Out-Null
        Write-Host "✓ Проект '$Name' обновлён." -ForegroundColor Green
    }
}

function Set-EdtProjectExtension {
    <#
    .SYNOPSIS
        Меняет набор рабочих расширений проекта.
    .DESCRIPTION
        С -Change вносит точечные правки без диалога: '+имя' добавляет, '-имя' убирает.
        Имя - папка расширения (cfe_ad) или относительный путь (src/cfe_ad).
        Без -Change в интерактивном сеансе показывает список найденных расширений
        с отметками [x]; введённые номера заменяют набор, пустой ответ оставляет как есть.
    .PARAMETER Name
        Имя зарегистрированного проекта.
    .PARAMETER Change
        Правки вида '+cfe_new', '-cfe_old'.
    .EXAMPLE
        Set-EdtProjectExtension demo -Change '+cfe_new','-cfe_old'
    .EXAMPLE
        Set-EdtProjectExtension demo
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [string[]]$Change
    )

    $cfg = Get-EdtWtConfig
    $def = Get-EdtWtProjectDef -Config $cfg -Name $Name
    $repo = Join-Path $cfg.paths.repos_root $Name
    if (-not (Test-Path -LiteralPath $repo)) {
        throw "Клон проекта '$Name' не найден: $repo."
    }

    $found = @(Find-EdtWtEdtProjects -RepoPath $repo | Where-Object Kind -eq 'Extension')
    $current = [string[]]@($def.extensions ?? @())

    if ($Change) {
        $set = [System.Collections.Generic.List[string]]::new()
        $set.AddRange([string[]]$current)
        foreach ($item in $Change) {
            $text = $item.Trim()
            if ($text -notmatch '^([+-])(.+)$') {
                throw [EdtUsageException]::new("Правка '$item' неверна: ожидается '+имя' или '-имя'.")
            }
            $sign = $Matches[1]
            $ref = $Matches[2]
            if ($sign -eq '-') {
                # Убрать можно и расширение, которого уже нет на диске.
                $rel = $null
                try {
                    $rel = Resolve-EdtWtExtensionRef -Found $found -Ref $ref
                } catch {
                    $norm = $ref.Trim().Replace('\', '/').Trim('/')
                    $rel = $set | Where-Object { $_ -ieq $norm -or (Split-Path $_ -Leaf) -ieq $norm } | Select-Object -First 1
                    if (-not $rel) { throw }
                }
                [void]$set.RemoveAll([Predicate[string]]{ param($s) $s -ieq $rel })
            } else {
                $rel = Resolve-EdtWtExtensionRef -Found $found -Ref $ref
                if (-not ($set | Where-Object { $_ -ieq $rel })) { $set.Add($rel) }
            }
        }
        $new = [string[]]$set.ToArray()
    } elseif (Test-EdtWtInteractive) {
        Write-EdtWtNumberedList -Items $found -Marked $current
        $new = Read-EdtWtExtensionChoice -Found $found
        if ($null -eq $new) {
            Write-Host 'Набор расширений не изменён.' -ForegroundColor Gray
            return
        }
    } else {
        $extList = ($found | ForEach-Object { Split-Path $_.RelPath -Leaf }) -join ', '
        throw [EdtUsageException]::new("Проект '$Name': неинтерактивный сеанс, укажите -Change '+имя','-имя'. Найдены: $extList.")
    }

    if ($PSCmdlet.ShouldProcess($Name, "Рабочие расширения: $(@($new) -join ', ')")) {
        Set-EdtWtProjectProperty -Def $def -Name 'extensions' -Value ([string[]]@($new))
        $cfg.projects[$Name] = $def
        Save-EdtWtConfig -Config $cfg | Out-Null
        Write-Host "✓ Рабочие расширения проекта '$Name': $(@($new).Count)." -ForegroundColor Green
    }
}

function Remove-EdtProject {
    <#
    .SYNOPSIS
        Убирает проект из конфига.
    .DESCRIPTION
        Клон, рабочие области и эталон на диске не затрагиваются.
    .PARAMETER Name
        Имя зарегистрированного проекта.
    .EXAMPLE
        Remove-EdtProject demo
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name
    )

    $cfg = Get-EdtWtConfig
    Get-EdtWtProjectDef -Config $cfg -Name $Name | Out-Null

    if ($PSCmdlet.ShouldProcess($Name, 'Убрать проект из конфига (файлы не удаляются)')) {
        [void]$cfg.projects.Remove($Name)
        Save-EdtWtConfig -Config $cfg | Out-Null
        Write-Host "✓ Проект '$Name' убран из конфига; файлы не тронуты." -ForegroundColor Green
    }
}

function Confirm-EdtWtProjectKnown {
    <#
      open и warmup для клона из repos_root, который ещё не зарегистрирован:
      интерактивно запускается регистрация (Add-EdtProject -Name), без диалога
      ничего не делается, и вызывающий получит ошибку Get-EdtWtProjectDef.
      Имя не задано - проект берётся по текущему каталогу.
    #>
    [CmdletBinding()]
    param(
        [string]$Name,
        [hashtable]$Params = @{}
    )

    $cfg = Get-EdtWtConfig
    if ($Name) {
        if ($cfg.projects.ContainsKey($Name)) { return }
        if (-not (Test-Path -LiteralPath (Join-Path $cfg.paths.repos_root $Name '.git'))) { return }
    } else {
        $resolved = Resolve-EdtWtProjectFromPath -Path (Get-Location).Path -Config $cfg
        if (-not $resolved -or $resolved.Registered) { return }
        $Name = $resolved.Name
    }

    if (-not (Test-EdtWtInteractive)) { return }
    Write-Host "Проект '$Name' ещё не зарегистрирован." -ForegroundColor Yellow
    Add-EdtProject -Name $Name @Params
}
