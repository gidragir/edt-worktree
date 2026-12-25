# ==============================================================================
# Единый парсер аргументов CLI EdtWorktree v5.0 (слой Cli)
# Без per-key regexes: нормализация флагов + поиск по [EdtCommandDef.Flags].
# Зависимости: Classes (Types, Exceptions), Cli/CommandTable.
# ==============================================================================

function Get-EdtWtFlagLookup {
    <#
      Строит таблицу быстрого поиска нормализованное имя -> [EdtFlagDef]
      для указанного определения команды.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][EdtCommandDef]$CommandDef
    )

    $lookup = @{}
    foreach ($flag in @($CommandDef.Flags | Where-Object { $null -ne $_ })) {
        $normName = ConvertTo-EdtWtNormalizedFlag -Name $flag.Name
        if ($normName) { $lookup[$normName] = $flag }
        foreach ($alias in @($flag.Aliases | Where-Object { $_ })) {
            $normAlias = ConvertTo-EdtWtNormalizedFlag -Name $alias
            if ($normAlias) { $lookup[$normAlias] = $flag }
        }
    }
    return $lookup
}

function Format-EdtWtCommandFlagsHint {
    <#
      Формирует подсказку о доступных ключах команды для сообщений об ошибках.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][EdtCommandDef]$CommandDef
    )

    $flags = @($CommandDef.Flags | Where-Object { $null -ne $_ })
    if ($flags.Count -eq 0) { return 'Эта подкоманда ключей не принимает.' }
    $names = @($flags | ForEach-Object { "-$($_.Name)" })
    return "Доступны: $($names -join ', ')."
}

function Split-EdtWtCommandArgs {
    <#
      Разбирает токены аргументов относительно [EdtCommandDef].
      Возвращает @{ Parameters = @{}; Positional = @(); Json = [bool]; Help = [bool] }.
      При неизвестном ключе или отсутствии значения бросает [EdtUsageException].
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][EdtCommandDef]$CommandDef,
        [AllowEmptyCollection()][string[]]$Tokens = @()
    )

    $items = @($Tokens | Where-Object { $null -ne $_ -and $_ -ne '' })
    $parameters = @{}
    $positional = [System.Collections.Generic.List[string]]::new()
    $json = $false
    $help = $false

    # Команды-обёртки (vr) передают аргументы без разбора.
    if ($CommandDef.Passthrough) {
        return [PSCustomObject]@{
            Parameters = $parameters
            Positional = [string[]]@($items)
            Json       = $false
            Help       = $false
        }
    }

    $lookup = Get-EdtWtFlagLookup -CommandDef $CommandDef
    # Команды со свободным вводом (-cfe_old, -1, -Xmx4g) отличают известные ключи от значений.
    $freeformTokens = $CommandDef.Name -in @('project ext', 'config set')
    $afterDoubleDash = $false

    for ($i = 0; $i -lt $items.Count; $i++) {
        $token = $items[$i]

        if ($afterDoubleDash) {
            $positional.Add($token)
            continue
        }

        if ($token -eq '--') {
            $afterDoubleDash = $true
            continue
        }

        $isFlagCandidate = $token.StartsWith('-') -and $token.Length -gt 1
        if (-not $isFlagCandidate) {
            $positional.Add($token)
            continue
        }

        # Разбираем форму --ключ=значение / -Ключ=значение.
        $rawKey = $token
        $inlineValue = $null
        $hasInlineValue = $false
        $eqIndex = $token.IndexOf('=')
        if ($eqIndex -gt 0) {
            $rawKey = $token.Substring(0, $eqIndex)
            $inlineValue = $token.Substring($eqIndex + 1)
            $hasInlineValue = $true
        }

        $normKey = ConvertTo-EdtWtNormalizedFlag -Name $rawKey
        $flag = $lookup.ContainsKey($normKey) ? $lookup[$normKey] : $null

        if ($null -eq $flag) {
            if ($freeformTokens) {
                $positional.Add($token)
                continue
            }
            $hint = Format-EdtWtCommandFlagsHint -CommandDef $CommandDef
            throw [EdtUsageException]::new("Неизвестный ключ '$rawKey' для 'edt $($CommandDef.Name)'. $hint")
        }

        switch ($flag.Kind) {
            ([EdtFlagKind]::Switch) {
                if ($hasInlineValue) {
                    throw [EdtUsageException]::new("Ключ '$rawKey' не принимает значение.")
                }
                $parameters[$flag.Name] = $true
                if ($flag.Name -eq 'Json') { $json = $true }
                if ($flag.Name -eq 'Help') { $help = $true }
            }

            ([EdtFlagKind]::Value) {
                if ($hasInlineValue) {
                    $parameters[$flag.Name] = $inlineValue
                } else {
                    if (($i + 1) -ge $items.Count) {
                        throw [EdtUsageException]::new("Ключ '$rawKey' требует значения.")
                    }
                    $next = $items[$i + 1]
                    $isNegativeNumber = $next -match '^-\d+(\.\d+)?$'
                    if ($next.StartsWith('-') -and $next.Length -gt 1 -and -not $isNegativeNumber) {
                        throw [EdtUsageException]::new("Ключ '$rawKey' требует значения.")
                    }
                    $i++
                    $parameters[$flag.Name] = $next
                }
            }

            ([EdtFlagKind]::List) {
                $rawVal = ''
                if ($hasInlineValue) {
                    $rawVal = $inlineValue
                } else {
                    if (($i + 1) -ge $items.Count) {
                        throw [EdtUsageException]::new("Ключ '$rawKey' требует значения.")
                    }
                    $next = $items[$i + 1]
                    if ($next.StartsWith('-') -and $next.Length -gt 1) {
                        throw [EdtUsageException]::new("Ключ '$rawKey' требует значения.")
                    }
                    $i++
                    $rawVal = $next
                }
                $existing = $parameters.ContainsKey($flag.Name) ? @($parameters[$flag.Name]) : @()
                $parts = @($rawVal -split '[,\s]+' | Where-Object { $_ })
                $parameters[$flag.Name] = [string[]]@($existing + $parts)
            }
        }
    }

    # PowerShell склеивает списки a,b в строку 'a b' для позиционных аргументов.
    $finalPositional = [string[]]@($positional.ToArray())
    if ($CommandDef.Name -in @('add', 'update')) {
        $finalPositional = [string[]]@($finalPositional | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
    } elseif ($CommandDef.Name -eq 'project ext' -and $finalPositional.Count -gt 1) {
        $proj = $finalPositional[0]
        $changes = @($finalPositional | Select-Object -Skip 1 | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
        $finalPositional = [string[]]@(@($proj) + $changes)
    }

    return [PSCustomObject]@{
        Parameters = $parameters
        Positional = $finalPositional
        Json       = $json
        Help       = $help
    }
}

function Resolve-EdtWtWrapperArgs {
    <#
      Определяет базовый контекст запуска для обёртки bin/edt.ps1 без
      дублирования списка подкоманд (использует Get-EdtWtCommandTable).
      Также переносит ведущий глобальный флаг --json / -Json после команды,
      если выбранная команда поддерживает JSON (SupportsJson = $true).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$Command = 'help',
        [AllowEmptyCollection()][string[]]$Arguments = @()
    )

    $cmd = $Command ? $Command : 'help'
    $allTokens = [string[]]@(@($cmd) + @($Arguments | Where-Object { $null -ne $_ -and $_ -ne '' }))

    # Поддержка --json / -Json перед именем команды (например: edt --json status demo).
    $leadingJson = [System.Collections.Generic.List[string]]::new()
    $startIdx = 0
    while ($startIdx -lt $allTokens.Count) {
        $tok = $allTokens[$startIdx]
        if ($tok -eq '--' -or -not $tok.StartsWith('-')) { break }
        $norm = ConvertTo-EdtWtNormalizedFlag -Name (($tok -split '=', 2)[0])
        if ($norm -ne 'json' -or $tok.Contains('=')) { break }
        $leadingJson.Add($tok)
        $startIdx++
    }

    $invokeTokens = $allTokens
    $resolved = $null
    $hoistedJson = $false
    if ($leadingJson.Count -gt 0 -and $startIdx -lt $allTokens.Count) {
        $tail = [string[]]@($allTokens[$startIdx..($allTokens.Count - 1)])
        $candidate = Resolve-EdtWtCommandDef -Tokens $tail
        if ($null -ne $candidate -and $candidate.Command.SupportsJson) {
            $resolved = $candidate
            $hoistedJson = $true
            $insertAt = $tail.Count
            $ddIdx = [Array]::IndexOf($tail, '--')
            if ($ddIdx -ge 0) { $insertAt = $ddIdx }
            $rebuilt = [System.Collections.Generic.List[string]]::new()
            for ($i = 0; $i -lt $insertAt; $i++) { $rebuilt.Add($tail[$i]) }
            foreach ($jf in $leadingJson) { $rebuilt.Add($jf) }
            for ($i = $insertAt; $i -lt $tail.Count; $i++) { $rebuilt.Add($tail[$i]) }
            $invokeTokens = [string[]]@($rebuilt.ToArray())
        }
    }

    if ($null -eq $resolved) {
        $resolved = Resolve-EdtWtCommandDef -Tokens $allTokens
    }

    $isJson = $hoistedJson
    $isHelp = $false
    if ($null -ne $resolved -and -not $resolved.Command.Passthrough) {
        foreach ($tok in $resolved.Remaining) {
            if ($tok -eq '--') { break }
            if (-not $tok.StartsWith('-')) { continue }
            $norm = ConvertTo-EdtWtNormalizedFlag -Name (($tok -split '=', 2)[0])
            if ($norm -eq 'json' -and $resolved.Command.SupportsJson) { $isJson = $true }
            if ($norm -in @('help', 'h')) { $isHelp = $true }
        }
    } elseif ((ConvertTo-EdtWtNormalizedFlag -Name $cmd) -in @('help', 'h')) {
        $isHelp = $true
    }

    $invokeCommand = $invokeTokens.Count -gt 0 ? $invokeTokens[0] : 'help'
    $invokeArgs = $invokeTokens.Count -gt 1 ? [string[]]@($invokeTokens[1..($invokeTokens.Count - 1)]) : [string[]]@()

    return [PSCustomObject]@{
        Command         = $resolved ? $resolved.Command.Name : $cmd
        IsPassthrough   = $null -ne $resolved -and $resolved.Command.Passthrough
        IsJson          = $isJson
        IsHelp          = $isHelp
        Tokens          = $allTokens
        InvokeCommand   = $invokeCommand
        InvokeArguments = $invokeArgs
    }
}
