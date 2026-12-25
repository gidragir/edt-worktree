function Invoke-EdtCommand {
    <#
    .SYNOPSIS
        Единая точка входа и диспетчер команд EdtWorktree v5.0.

    .DESCRIPTION
        Разрешает подкоманду через Get-EdtWtCommandTable, разбирает аргументы
        через Split-EdtWtCommandArgs, вызывает соответствующий обработчик и
        форматирует вывод через Write-EdtWtOutput.

        Ошибки вызова (неизвестная команда, неизвестный ключ, неверные аргументы)
        завершаются исключением [EdtUsageException] (код возврата 2 в bin/edt.ps1).

    .PARAMETER Command
        Имя подкоманды из таблицы команд (по умолчанию 'help').

    .PARAMETER Arguments
        Вложенная подкоманда, позиционные аргументы и ключи в стиле -NoGui или --no-gui.

    .EXAMPLE
        edt help

    .EXAMPLE
        edt open my-project TASK-123 --no-gui

    .EXAMPLE
        edt status --json
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '')]
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Position = 0)]
        [string]$Command = 'help',

        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    $table = Get-EdtWtCommandTable
    $rawCommand = $Command ? $Command : 'help'
    $rawArgs = @($Arguments | Where-Object { $null -ne $_ -and $_ -ne '' })
    $allTokens = [string[]]@(@($rawCommand) + $rawArgs)

    # -h / --help / help обрабатываются до разбора команды.
    $normRoot = ConvertTo-EdtWtNormalizedFlag -Name $rawCommand
    if ($normRoot -in @('help', 'h')) {
        Show-EdtWtUsage -CommandPath $rawArgs
        return
    }

    $resolved = Resolve-EdtWtCommandDef -Tokens $allTokens -Table $table
    if ($null -eq $resolved) {
        $known = @($table | ForEach-Object { $_.Path[0] } | Select-Object -Unique) -join ', '
        throw [EdtUsageException]::new("Неизвестная подкоманда '$rawCommand'. Доступны: $known.")
    }

    $cmd = $resolved.Command
    $parsed = Split-EdtWtCommandArgs -CommandDef $cmd -Tokens $resolved.Remaining

    if ($parsed.Help) {
        Show-EdtWtUsage -CommandPath $cmd.Path
        return
    }

    # Защита от неизвестных вложенных подкоманд у project/config (например `edt project foo`).
    if ($cmd.Path.Count -eq 1 -and $cmd.Name -in @('project', 'config') -and $parsed.Positional.Count -gt 0) {
        $validSubs = @($table | Where-Object { $_.Path.Count -ge 2 -and $_.Path[0] -ieq $cmd.Name } |
            ForEach-Object { $_.Path[1] } | Select-Object -Unique)
        throw [EdtUsageException]::new("Неизвестная подкоманда '$($parsed.Positional[0])'. Доступны: edt $($cmd.Name) $($validSubs -join '|').")
    }

    $positional = @($parsed.Positional)
    $flags = $parsed.Parameters

    # Общие параметры безопасности: WhatIf / DryRun / Confirm / Yes.
    $common = @{}
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $flags['WhatIf']) {
        $common['WhatIf'] = $true
        $WhatIfPreference = $true
    }
    if ($PSBoundParameters.ContainsKey('Confirm')) {
        $common['Confirm'] = $PSBoundParameters['Confirm']
    } elseif ($flags['Yes']) {
        $common['Confirm'] = $false
    }

    if ($cmd.Handler -and -not (Get-Command -Name $cmd.Handler -ErrorAction SilentlyContinue)) {
        throw "Обработчик '$($cmd.Handler)' для команды 'edt $($cmd.Name)' не найден."
    }

    switch ($cmd.Name) {
        'help' {
            Show-EdtWtUsage -CommandPath $positional
        }

        'vr' {
            & $cmd.Handler -Arguments $positional
        }

        'open' {
            $params = $common.Clone()
            if ($flags['Yes']) { $params['Yes'] = $true }
            $params['NoGui'] = [bool]$flags['NoGui']
            $params['Refresh'] = [bool]$flags['Refresh']
            if ($flags.ContainsKey('McpPort')) { $params['McpPort'] = $flags['McpPort'] }
            if ($flags['Wait']) { $params['Wait'] = $true }
            if ($flags.ContainsKey('Timeout')) { $params['Timeout'] = [int]$flags['Timeout'] }

            Confirm-EdtWtProjectKnown -Name ($positional | Select-Object -First 1) -Params $common
            $target = Resolve-EdtWtTarget -Positional $positional -Command 'open'

            Invoke-EdtWtInLocation -Path $target.Path -Action {
                & $cmd.Handler @params
            }
        }

        'new' {
            $params = $common.Clone()
            if ($flags['Yes']) { $params['Yes'] = $true }
            Confirm-EdtWtProjectKnown -Name ($positional.Count -ge 2 ? $positional[0] : $null) -Params $common
            $target = Resolve-EdtWtTarget -Positional $positional -Command 'new'
            $params['Project'] = $target.ProjectName
            $params['Branch'] = $target.Branch
            $params['NoOpen'] = $true
            if ($flags.ContainsKey('Base')) { $params['Base'] = $flags['Base'] }

            & $cmd.Handler @params
        }

        'warmup' {
            $params = $common.Clone()
            if ($flags['SkipGit']) { $params['SkipGit'] = $true }

            Confirm-EdtWtProjectKnown -Name ($positional | Select-Object -First 1) -Params $common
            $target = Resolve-EdtWtTarget -Positional $positional -Command 'warmup'
            if ($target.ProjectName) { $params['ProjectName'] = $target.ProjectName }

            Invoke-EdtWtInLocation -Path $target.Path -Action {
                & $cmd.Handler @params
            }
        }

        'add' {
            $params = $common.Clone()
            if ($flags['Yes']) { $params['Yes'] = $true }
            $params['NoGui'] = [bool]$flags['NoGui']

            $target = Resolve-EdtWtTarget -Positional $positional -Command 'add'
            if (@($target.Extensions).Count -eq 0) {
                throw [EdtUsageException]::new('Не указано, какие расширения подключить. Пример: edt add cfe_esf')
            }
            $params['Extensions'] = $target.Extensions

            & $cmd.Handler @params
        }

        'remove' {
            $params = $common.Clone()
            if ($flags['Yes']) { $params['Yes'] = $true }
            if ($flags['DiscardChanges']) { $params['DiscardChanges'] = $true }
            $target = Resolve-EdtWtTarget -Positional $positional -Command 'remove'
            if ($target.Branch) { $params['Worktree'] = $target.Branch }

            Invoke-EdtWtInLocation -Path $target.Path -Action {
                & $cmd.Handler @params
            }
        }

        'status' {
            $handlerParams = @{}
            if ($positional.Count -gt 1) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($positional | Select-Object -Skip 1) -join ', '). Использование: edt status [проект]")
            }
            if ($positional.Count -eq 1) { $handlerParams['ProjectName'] = $positional[0] }
            $data = & $cmd.Handler @handlerParams
            Write-EdtWtOutput -Data $data -Json:$parsed.Json -CommandName $cmd.Name
        }

        { $_ -in @('mcp', 'mcp list') } {
            if ($positional.Count -gt 1) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($positional | Select-Object -Skip 1) -join ', '). Использование: edt mcp [list] [проект] [-Json]")
            }
            $handlerParams = @{}
            if ($positional.Count -eq 1) { $handlerParams['ProjectName'] = $positional[0] }

            # При -Json перенаправляем любые информационные сообщения обработчика в stderr.
            $data = if ($parsed.Json) {
                & $cmd.Handler @handlerParams 6>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.InformationRecord]) {
                        [Console]::Error.WriteLine("$_")
                    } else {
                        $_
                    }
                }
            } else {
                & $cmd.Handler @handlerParams
            }
            Write-EdtWtOutput -Data $data -Json:$parsed.Json -CommandName $cmd.Name
        }

        'mcp sync' {
            if ($positional.Count -gt 0) {
                throw [EdtUsageException]::new("Лишние аргументы: $($positional -join ', '). Использование: edt mcp sync [-Path <каталог>] [-As <имя>]")
            }
            $params = $common.Clone()
            if ($flags.ContainsKey('Path')) { $params['Path'] = $flags['Path'] }
            if ($flags.ContainsKey('As')) { $params['As'] = $flags['As'] }

            & $cmd.Handler @params
        }

        'update' {
            $params = $common.Clone()
            $params['SkipGit'] = [bool]$flags['SkipGit']
            if ($positional.Count -gt 0) { $params['Project'] = [string[]]$positional }

            $data = & $cmd.Handler @params
            Write-EdtWtOutput -Data $data -CommandName $cmd.Name
        }

        'setup' {
            $params = $common.Clone()
            foreach ($key in @('ReposRoot', 'WorktreesRoot', 'WorkspacesRoot')) {
                if ($flags.ContainsKey($key)) { $params[$key] = $flags[$key] }
            }
            if ($flags['NoProjects']) { $params['NoProjects'] = $true }

            $data = & $cmd.Handler @params
            Write-EdtWtOutput -Data $data -CommandName $cmd.Name
        }

        { $_ -in @('project', 'project list') } {
            if ($positional.Count -gt 1) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($positional | Select-Object -Skip 1) -join ', '). Использование: edt project list [проект]")
            }
            $handlerParams = @{}
            if ($positional.Count -eq 1) { $handlerParams['Name'] = $positional[0] }
            $data = & $cmd.Handler @handlerParams
            Write-EdtWtOutput -Data $data -Json:$parsed.Json -CommandName $cmd.Name
        }

        'project add' {
            $params = $common.Clone()
            if ($positional.Count -gt 0) { $params['Name'] = $positional[0] }
            if ($flags.ContainsKey('Extensions')) { $params['Extensions'] = [string[]]$flags['Extensions'] }
            if ($flags.ContainsKey('RefBranch')) { $params['RefBranch'] = $flags['RefBranch'] }
            if ($flags.ContainsKey('CfProject')) { $params['CfProject'] = $flags['CfProject'] }

            & $cmd.Handler @params
        }

        'project ext' {
            if ($positional.Count -eq 0 -or $positional[0] -match '^[+-]') {
                throw [EdtUsageException]::new('Использование: edt project ext <проект> [+имя ...] [-имя ...]')
            }
            $changes = @($positional | Select-Object -Skip 1)
            foreach ($c in $changes) {
                if ($c -notmatch '^[+-].+') {
                    throw [EdtUsageException]::new("Правка '$c' неверна: ожидается '+имя' или '-имя'.")
                }
            }
            $params = $common.Clone()
            $params['Name'] = $positional[0]
            if ($changes.Count -gt 0) { $params['Change'] = [string[]]$changes }

            & $cmd.Handler @params
        }

        'project set' {
            if ($positional.Count -eq 0) {
                throw [EdtUsageException]::new('Использование: edt project set <проект> -RefBranch <ветка> | -CfProject <путь> | -McpName <имя>')
            }
            $params = $common.Clone()
            $params['Name'] = $positional[0]
            if ($flags.ContainsKey('RefBranch')) { $params['RefBranch'] = $flags['RefBranch'] }
            if ($flags.ContainsKey('CfProject')) { $params['CfProject'] = $flags['CfProject'] }
            if ($flags.ContainsKey('McpName')) { $params['McpName'] = $flags['McpName'] }

            & $cmd.Handler @params
        }

        'project remove' {
            if ($positional.Count -eq 0) {
                throw [EdtUsageException]::new('Использование: edt project remove <проект>')
            }
            & $cmd.Handler -Name $positional[0] @common
        }

        { $_ -in @('config', 'config get') } {
            if ($flags['Path']) {
                $pathValue = & $cmd.Handler -Path
                if ($parsed.Json) {
                    Write-EdtWtOutput -Data $pathValue -Json -CommandName $cmd.Name
                } else {
                    Write-Output $pathValue
                }
            } else {
                $data = & $cmd.Handler
                Write-EdtWtOutput -Data $data -Json:$parsed.Json -CommandName $cmd.Name
            }
        }

        'config path' {
            $pathValue = & $cmd.Handler -Path
            Write-Output $pathValue
        }

        'config set' {
            if ($positional.Count -ne 2) {
                throw [EdtUsageException]::new('Использование: edt config set <ключ> <значение>')
            }
            & $cmd.Handler -Key $positional[0] -Value $positional[1] @common
        }

        'doctor' {
            $data = if ($parsed.Json) {
                & $cmd.Handler 6>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.InformationRecord]) {
                        [Console]::Error.WriteLine("$_")
                    } else {
                        $_
                    }
                }
            } else {
                & $cmd.Handler
            }
            Write-EdtWtOutput -Data $data -Json:$parsed.Json -CommandName $cmd.Name
        }

        'self-update' {
            & $cmd.Handler @common
        }

        'uninstall' {
            $params = $common.Clone()
            if ($flags['Purge']) { $params['Purge'] = $true }
            & $cmd.Handler @params
        }
    }
}
