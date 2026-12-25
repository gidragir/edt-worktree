# ==============================================================================
# Динамическая справка CLI EdtWorktree v5.0 (слой Cli)
# Генерируется исключительно из Get-EdtWtCommandTable без ручного дублирования.
# Зависимости: Classes (Types, Exceptions), Cli/CommandTable.
# ==============================================================================

function Format-EdtWtFlagHelp {
    <#
      Форматирует описание одного флага [EdtFlagDef] для справки команды.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][EdtFlagDef]$Flag
    )

    $variants = [System.Collections.Generic.List[string]]::new()
    $variants.Add("-$($Flag.Name)")
    foreach ($alias in @($Flag.Aliases | Where-Object { $_ })) {
        $prefix = $alias.Length -eq 1 ? '-' : '--'
        $rendered = "$prefix$alias"
        if (-not $variants.Contains($rendered)) {
            $variants.Add($rendered)
        }
    }

    $kindTag = switch ($Flag.Kind) {
        ([EdtFlagKind]::Value) { ' <значение>' }
        ([EdtFlagKind]::List)  { ' <список>' }
        default                { '' }
    }

    $left = ($variants -join ', ') + $kindTag
    return ('  {0,-32} {1}' -f $left, $Flag.Description)
}

function Show-EdtWtUsage {
    <#
      Выводит общую справку `edt help` или справку по конкретной команде
      `edt help <команда>`, формируя текст из Get-EdtWtCommandTable.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$CommandPath = @()
    )

    $table = Get-EdtWtCommandTable
    $query = @($CommandPath | Where-Object { $_ })

    if ($query.Count -gt 0) {
        $resolved = Resolve-EdtWtCommandDef -Tokens $query -Table $table
        if ($null -eq $resolved) {
            $known = @($table | ForEach-Object { $_.Path[0] } | Select-Object -Unique) -join ', '
            throw [EdtUsageException]::new("Неизвестная команда '$($query -join ' ')'. Доступны: $known.")
        }

        $cmd = $resolved.Command
        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add($cmd.Usage ? $cmd.Usage : "edt $($cmd.Name)")
        if ($cmd.Summary) {
            $lines.Add('')
            $lines.Add($cmd.Summary)
        }
        if ($cmd.Aliases -and $cmd.Aliases.Count -gt 0) {
            $lines.Add('')
            $lines.Add("Алиасы: $($cmd.Aliases -join ', ')")
        }

        # Показываем вложенные подкоманды, если запрошен родитель (например `edt help project`).
        $children = @($table | Where-Object {
                $_.Path.Count -gt $cmd.Path.Count -and
                $_.Path[0] -ieq $cmd.Path[0]
            })
        if ($cmd.Path.Count -eq 1 -and $children.Count -gt 0) {
            $lines.Add('')
            $lines.Add('Подкоманды:')
            foreach ($child in $children) {
                $lines.Add(('  {0,-28} {1}' -f $child.Name, $child.Summary))
            }
        }

        $flags = @($cmd.Flags | Where-Object { $null -ne $_ })
        if ($flags.Count -gt 0) {
            $lines.Add('')
            $lines.Add('Ключи:')
            foreach ($flag in $flags) {
                $lines.Add((Format-EdtWtFlagHelp -Flag $flag))
            }
        }

        Write-Output ($lines -join [Environment]::NewLine)
        return
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('edt <подкоманда> [аргументы] [ключи]')
    $lines.Add('')

    $sections = [ordered]@{
        'Первые шаги и диагностика:' = @('setup', 'doctor', 'config', 'config get', 'config path', 'config set')
        'Проекты:'                   = @('project', 'project list', 'project add', 'project set', 'project ext', 'project remove')
        'Работа с областями:'        = @('open', 'new', 'warmup', 'add', 'remove', 'status', 'update')
        'MCP и vrunner:'             = @('mcp', 'mcp list', 'mcp sync', 'vr')
        'Обслуживание:'              = @('self-update', 'uninstall', 'help')
    }

    $byName = @{}
    foreach ($cmd in $table) { $byName[$cmd.Name] = $cmd }
    $printed = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($section in $sections.GetEnumerator()) {
        $sectionItems = @($section.Value | Where-Object { $byName.ContainsKey($_) })
        if ($sectionItems.Count -eq 0) { continue }
        $lines.Add($section.Key)
        foreach ($name in $sectionItems) {
            $cmd = $byName[$name]
            $null = $printed.Add($name)
            $lines.Add(('  {0,-20} {1}' -f $cmd.Name, $cmd.Summary))
        }
        $lines.Add('')
    }

    # Если в таблицу добавлены новые команды вне секций — показываем и их.
    $extras = @($table | Where-Object { -not $printed.Contains($_.Name) })
    if ($extras.Count -gt 0) {
        $lines.Add('Прочее:')
        foreach ($cmd in $extras) {
            $lines.Add(('  {0,-20} {1}' -f $cmd.Name, $cmd.Summary))
        }
        $lines.Add('')
    }

    $lines.Add('Ключи пишутся в стиле -NoGui или --no-gui. Изменяющие команды принимают -WhatIf (--dry-run) и -Yes (-y).')
    $lines.Add('Справка по конкретной команде: edt help <команда>')

    Write-Output ($lines -join [Environment]::NewLine)
}
