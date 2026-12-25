# ==============================================================================
# Единая таблица команд, флагов и подкоманд EdtWorktree v5.0 (слой Cli)
# Источник истины для Parser, Help, Completers и Invoke-EdtCommand.
# Зависимости: Classes (Types).
# ==============================================================================

function ConvertTo-EdtWtNormalizedFlag {
    <#
      Нормализует имя ключа или токен флага: убирает ведущие '-'/'--',
      приводит к нижнему регистру и удаляет дефисы.
      Примеры: '-NoGui', '--no-gui', '--nogui' -> 'nogui'.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Name
    )

    return (($Name -replace '^--?', '').ToLowerInvariant() -replace '-', '')
}

function Get-EdtWtCommandTable {
    <#
      Возвращает полную декларативную таблицу команд [EdtCommandDef[]] для CLI.
      Все подкоманды (включая вложенные) описаны здесь единожды.
    #>
    [CmdletBinding()]
    [OutputType([EdtCommandDef[]])]
    param()

    $helpFlag = [EdtFlagDef]::new('Help', @('help', 'h'), [EdtFlagKind]::Switch, 'Показать справку по команде.')
    $jsonFlag = [EdtFlagDef]::new('Json', @('json'), [EdtFlagKind]::Switch, 'Вывести результат в формате JSON.')
    $whatIfFlag = [EdtFlagDef]::new('WhatIf', @('what-if', 'dry-run'), [EdtFlagKind]::Switch, 'Показать план действий без изменений.')
    $yesFlag = [EdtFlagDef]::new('Yes', @('yes', 'y'), [EdtFlagKind]::Switch, 'Подтвердить действия без интерактивных вопросов.')
    $skipGitFlag = [EdtFlagDef]::new('SkipGit', @('skip-git'), [EdtFlagKind]::Switch, 'Не выполнять git fetch / обновление ветки.')
    $noGuiFlag = [EdtFlagDef]::new('NoGui', @('no-gui'), [EdtFlagKind]::Switch, 'Не запускать графический интерфейс 1C:EDT.')
    $refBranchFlag = [EdtFlagDef]::new('RefBranch', @('ref-branch'), [EdtFlagKind]::Value, 'Эталонная ветка проекта.')
    $cfProjectFlag = [EdtFlagDef]::new('CfProject', @('cf-project'), [EdtFlagKind]::Value, 'Относительный путь к проекту конфигурации.')

    return [EdtCommandDef[]]@(
        [EdtCommandDef]@{
            Name    = 'help'
            Path    = @('help')
            Aliases = @('h')
            Usage   = 'edt help [команда]'
            Summary = 'Показать общую справку или справку по конкретной команде.'
            Flags   = @($helpFlag)
            Handler = ''
        }

        [EdtCommandDef]@{
            Name    = 'setup'
            Path    = @('setup')
            Usage   = 'edt setup [-ReposRoot <путь>] [-WorktreesRoot <путь>] [-WorkspacesRoot <путь>] [-NoProjects]'
            Summary = 'Задать каталоги, найти 1C:EDT и зарегистрировать клоны.'
            Flags   = @(
                [EdtFlagDef]::new('ReposRoot', @('repos-root'), [EdtFlagKind]::Value, 'Каталог с основными git-клонами проектов.')
                [EdtFlagDef]::new('WorktreesRoot', @('worktrees-root'), [EdtFlagKind]::Value, 'Каталог для git worktree веток.')
                [EdtFlagDef]::new('WorkspacesRoot', @('workspaces-root'), [EdtFlagKind]::Value, 'Каталог для рабочих областей 1C:EDT.')
                [EdtFlagDef]::new('NoProjects', @('no-projects'), [EdtFlagKind]::Switch, 'Не предлагать регистрацию найденных клонов.')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Invoke-EdtSetup'
        }

        [EdtCommandDef]@{
            Name         = 'doctor'
            Path         = @('doctor')
            Usage        = 'edt doctor [-Json]'
            Summary      = 'Проверить окружение, JVM, EDT, shim и зарегистрированные проекты.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Test-EdtEnvironment'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name         = 'config'
            Path         = @('config')
            Usage        = 'edt config [get|path|set] [аргументы]'
            Summary      = 'Показать или изменить настройки в config.json.'
            Flags        = @(
                [EdtFlagDef]::new('Path', @('path'), [EdtFlagKind]::Switch, 'Показать только путь к config.json.')
                $jsonFlag
                $helpFlag
            )
            Handler      = 'Get-EdtConfig'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name         = 'config get'
            Path         = @('config', 'get')
            Aliases      = @('config show')
            Usage        = 'edt config get [-Path] [-Json]'
            Summary      = 'Показать текущую конфигурацию (алиас: show).'
            Flags        = @(
                [EdtFlagDef]::new('Path', @('path'), [EdtFlagKind]::Switch, 'Показать только путь к config.json.')
                $jsonFlag
                $helpFlag
            )
            Handler      = 'Get-EdtConfig'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name    = 'config path'
            Path    = @('config', 'path')
            Usage   = 'edt config path'
            Summary = 'Показать путь к файлу config.json.'
            Flags   = @($helpFlag)
            Handler = 'Get-EdtConfig'
        }

        [EdtCommandDef]@{
            Name    = 'config set'
            Path    = @('config', 'set')
            Usage   = 'edt config set <ключ> <значение>'
            Summary = 'Изменить один ключ в config.json (null сбрасывает значение).'
            Flags   = @($whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Set-EdtConfig'
        }

        [EdtCommandDef]@{
            Name         = 'project'
            Path         = @('project')
            Usage        = 'edt project [list|add|set|ext|remove] [аргументы]'
            Summary      = 'Управление зарегистрированными проектами.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Get-EdtProject'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name         = 'project list'
            Path         = @('project', 'list')
            Usage        = 'edt project list [проект] [-Json]'
            Summary      = 'Показать таблицу зарегистрированных проектов.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Get-EdtProject'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name    = 'project add'
            Path    = @('project', 'add')
            Usage   = 'edt project add [имя] [-Extensions <список>] [-RefBranch <ветка>] [-CfProject <путь>]'
            Summary = 'Зарегистрировать клон из repos_root (без имени — все новые).'
            Flags   = @(
                [EdtFlagDef]::new('Extensions', @('extensions'), [EdtFlagKind]::List, 'Рабочие расширения: all, none или список через запятую.')
                $refBranchFlag
                $cfProjectFlag
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Add-EdtProject'
        }

        [EdtCommandDef]@{
            Name    = 'project set'
            Path    = @('project', 'set')
            Usage   = 'edt project set <проект> [-RefBranch <ветка>] [-CfProject <путь>] [-McpName <имя>]'
            Summary = 'Изменить параметры зарегистрированного проекта.'
            Flags   = @(
                $refBranchFlag
                $cfProjectFlag
                [EdtFlagDef]::new('McpName', @('mcp-name'), [EdtFlagKind]::Value, 'Имя MCP-сервера проекта для mcp sync.')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Set-EdtProject'
        }

        [EdtCommandDef]@{
            Name    = 'project ext'
            Path    = @('project', 'ext')
            Usage   = 'edt project ext <проект> [+имя ...] [-имя ...]'
            Summary = 'Посмотреть или точечно изменить список рабочих расширений проекта.'
            Flags   = @($whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Set-EdtProjectExtension'
        }

        [EdtCommandDef]@{
            Name    = 'project remove'
            Path    = @('project', 'remove')
            Usage   = 'edt project remove <проект>'
            Summary = 'Убрать проект из config.json (файлы на диске не удаляются).'
            Flags   = @($whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Remove-EdtProject'
        }

        [EdtCommandDef]@{
            Name    = 'warmup'
            Path    = @('warmup')
            Usage   = 'edt warmup [проект] [-SkipGit]'
            Summary = 'Подтянуть ref_branch и атомарно пересобрать эталонную рабочую область.'
            Flags   = @($skipGitFlag, $whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Invoke-EdtWorktreeWarmup'
        }

        [EdtCommandDef]@{
            Name    = 'open'
            Path    = @('open')
            Usage   = 'edt open [проект ветка] [-Refresh] [-NoGui] [-McpPort <порт|auto>] [-Wait] [-Timeout <сек>]'
            Summary = 'Открыть рабочую область ветки и запустить 1C:EDT.'
            Flags   = @(
                [EdtFlagDef]::new('Refresh', @('refresh', 'r'), [EdtFlagKind]::Switch, 'Пересоздать рабочую область из текущего эталона.')
                $noGuiFlag
                [EdtFlagDef]::new('McpPort', @('mcp-port'), [EdtFlagKind]::Value, 'Порт EDT-MCP области (число или auto).')
                [EdtFlagDef]::new('Wait', @('wait'), [EdtFlagKind]::Switch, 'Ждать готовности MCP-сервера и всех проектов.')
                [EdtFlagDef]::new('Timeout', @('timeout'), [EdtFlagKind]::Value, 'Таймаут ожидания -Wait в секундах.')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Invoke-EdtWorktreeOpen'
        }

        [EdtCommandDef]@{
            Name    = 'new'
            Path    = @('new')
            Usage   = 'edt new [проект] <ветка> [-Base <ссылка>]'
            Summary = 'Создать git worktree ветки (копией клона с датами) без открытия области.'
            Flags   = @(
                [EdtFlagDef]::new('Base', @('base'), [EdtFlagKind]::Value, 'Базовая ссылка для создания новой ветки.')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Invoke-EdtWorktreeNew'
        }

        [EdtCommandDef]@{
            Name    = 'add'
            Path    = @('add')
            Usage   = 'edt add <расширения> [-NoGui]'
            Summary = 'Подключить расширения к рабочей области текущего worktree.'
            Flags   = @($noGuiFlag, $whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Invoke-EdtWorktreeAdd'
        }

        [EdtCommandDef]@{
            Name    = 'remove'
            Path    = @('remove')
            Usage   = 'edt remove [проект] [ветка] [-DiscardChanges]'
            Summary = 'Удалить рабочую область и связанный git worktree.'
            Flags   = @(
                [EdtFlagDef]::new('DiscardChanges', @('discard-changes'), [EdtFlagKind]::Switch, 'Удалить worktree даже при наличии незафиксированных изменений.')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Invoke-EdtWorktreeClean'
        }

        [EdtCommandDef]@{
            Name         = 'status'
            Path         = @('status')
            Usage        = 'edt status [проект] [-Json]'
            Summary      = 'Показать открытые рабочие области и занимающие их процессы.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Get-EdtWorktreeList'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name         = 'mcp'
            Path         = @('mcp')
            Usage        = 'edt mcp [list|sync] [аргументы]'
            Summary      = 'Показать адреса MCP-серверов рабочих областей или записать их в .mcp.json.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Get-EdtMcpEndpoint'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name         = 'mcp list'
            Path         = @('mcp', 'list')
            Usage        = 'edt mcp list [проект] [-Json]'
            Summary      = 'Показать адреса и состояние MCP-серверов рабочих областей.'
            Flags        = @($jsonFlag, $helpFlag)
            Handler      = 'Get-EdtMcpEndpoint'
            SupportsJson = $true
        }

        [EdtCommandDef]@{
            Name    = 'mcp sync'
            Path    = @('mcp', 'sync')
            Usage   = 'edt mcp sync [-Path <каталог>] [-As <имя>]'
            Summary = 'Записать адреса MCP-серверов областей в .mcp.json каталога.'
            Flags   = @(
                [EdtFlagDef]::new('Path', @('path'), [EdtFlagKind]::Value, 'Каталог с .mcp.json (по умолчанию текущий).')
                [EdtFlagDef]::new('As', @('as'), [EdtFlagKind]::Value, 'Имя сервера в .mcp.json (когда область одна).')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Sync-EdtMcpConfig'
        }

        [EdtCommandDef]@{
            Name    = 'update'
            Path    = @('update')
            Usage   = 'edt update [проекты] [-SkipGit]'
            Summary = 'Подтянуть ref_branch и пересобрать эталоны (для запуска по расписанию).'
            Flags   = @($skipGitFlag, $whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Update-EdtWtReference'
        }

        [EdtCommandDef]@{
            Name        = 'vr'
            Path        = @('vr')
            Usage       = 'edt vr <аргументы vrunner>'
            Summary     = 'Запустить vrunner в текущем worktree с рабочей областью EDT.'
            Flags       = @(
                [EdtFlagDef]::new('Full', @('full'), [EdtFlagKind]::Switch, 'Отключить --increment для cf load / cfe load (не передаётся в vrunner).')
            )
            Handler     = 'Invoke-EdtWtVrunner'
            Passthrough = $true
        }

        [EdtCommandDef]@{
            Name    = 'self-update'
            Path    = @('self-update')
            Usage   = 'edt self-update'
            Summary = 'Обновить модуль способом, подходящим текущему виду установки.'
            Flags   = @($whatIfFlag, $yesFlag, $helpFlag)
            Handler = 'Update-EdtSelf'
        }

        [EdtCommandDef]@{
            Name    = 'uninstall'
            Path    = @('uninstall')
            Usage   = 'edt uninstall [-Purge]'
            Summary = 'Убрать модуль и shim edt из PATH (с -Purge удаляет также конфиг).'
            Flags   = @(
                [EdtFlagDef]::new('Purge', @('purge'), [EdtFlagKind]::Switch, 'Удалить также файл конфигурации (и чистый dev-клон).')
                $whatIfFlag
                $yesFlag
                $helpFlag
            )
            Handler = 'Uninstall-EdtWorktree'
        }
    )
}

function Resolve-EdtWtCommandDef {
    <#
      Сопоставляет входные токены с самой длинной подходящей командой из
      Get-EdtWtCommandTable (включая вложенные пути и алиасы, например
      'project add', 'mcp sync', 'config show').
      Возвращает @{ Command = [EdtCommandDef]; Remaining = [string[]] } или $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [AllowEmptyCollection()][string[]]$Tokens = @(),
        [EdtCommandDef[]]$Table
    )

    $list = @($Tokens | Where-Object { $null -ne $_ -and $_ -ne '' })
    if ($list.Count -eq 0) { return $null }

    $commands = $Table ? $Table : (Get-EdtWtCommandTable)

    # Строим все пары (токен-путь, определение) и сортируем по длине пути (длинные первыми).
    $candidates = [System.Collections.Generic.List[object]]::new()
    foreach ($cmd in $commands) {
        if ($cmd.Path -and $cmd.Path.Count -gt 0) {
            $candidates.Add([PSCustomObject]@{
                    Parts   = [string[]]$cmd.Path
                    Command = $cmd
                })
        }
        foreach ($alias in @($cmd.Aliases | Where-Object { $_ })) {
            $parts = [string[]]@($alias -split '\s+' | Where-Object { $_ })
            if ($parts.Count -gt 0) {
                $candidates.Add([PSCustomObject]@{
                        Parts   = $parts
                        Command = $cmd
                    })
            }
        }
    }

    $ordered = @($candidates | Sort-Object -Property { $_.Parts.Count } -Descending)
    foreach ($entry in $ordered) {
        $len = $entry.Parts.Count
        if ($list.Count -lt $len) { continue }
        $matched = $true
        for ($i = 0; $i -lt $len; $i++) {
            if ($list[$i] -ine $entry.Parts[$i]) {
                $matched = $false
                break
            }
        }
        if ($matched) {
            $remaining = ($list.Count -gt $len) ? [string[]]@($list[$len..($list.Count - 1)]) : [string[]]@()
            return [PSCustomObject]@{
                Command   = $entry.Command
                Remaining = $remaining
            }
        }
    }

    return $null
}
