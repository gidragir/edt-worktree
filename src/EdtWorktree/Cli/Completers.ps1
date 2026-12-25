# ==============================================================================
# Динамическое автодополнение CLI EdtWorktree v5.0 (слой Cli)
# Источник истины: Get-EdtWtCommandTable и Get-EdtWtConfigForCompletion (read-only).
# Зависимости: Classes (Types), Services (Config, Git, Eclipse, Project), Cli/CommandTable.
# ==============================================================================

function Get-EdtWtCompletionBranches {
    <#
      Возвращает имена веток проекта, переживающие Resolve-EdtWtBranchName.
      Только чтение; любые сбои возвращают пустой список.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][EdtConfig]$Config,
        [Parameter(Mandatory)][string]$Project,
        [bool]$IncludeAll = $false
    )

    $reposRoot = $Config.paths?.repos_root
    if (-not $reposRoot) { return @() }
    $repo = Join-Path $reposRoot $Project
    if (-not (Test-Path -LiteralPath $repo)) { return @() }

    $remote = $Config.git?.remote ? $Config.git.remote : 'origin'
    $prefix = $Config.git?.branch_prefix ? $Config.git.branch_prefix : ''
    $refBranch = $Config.projects.ContainsKey($Project) ? ($Config.projects[$Project].ref_branch ?? '') : ''

    $names = [System.Collections.Generic.List[string]]::new()
    try {
        foreach ($line in @(Invoke-EdtWtGit -C $repo worktree list --porcelain 2>$null)) {
            if ($line -match '^branch\s+refs/heads/(.+)$') { $names.Add($Matches[1]) }
        }
        if ($IncludeAll) {
            foreach ($ref in @(Invoke-EdtWtGit -C $repo for-each-ref '--format=%(refname)' refs/heads "refs/remotes/$remote" 2>$null)) {
                $clean = $ref -replace '^refs/heads/', '' -replace "^refs/remotes/$([regex]::Escape($remote))/", ''
                $names.Add($clean)
            }
        }
    } catch {
        return @()
    }

    return [string[]]@($names | Where-Object { $_ -and $_ -ne 'HEAD' -and $_ -ne $refBranch } | ForEach-Object {
            if ($prefix -and $_.StartsWith($prefix)) {
                $short = $_.Substring($prefix.Length)
                if ($short -and -not $short.Contains('/')) { $short } elseif ($_.Contains('/')) { $_ }
            } elseif ($_.Contains('/')) {
                $_
            }
        } | Select-Object -Unique)
}

function Get-EdtWtCompletionExtensions {
    <#
      Возвращает EDT-расширения из клона проекта (только чтение).
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][EdtConfig]$Config,
        [Parameter(Mandatory)][string]$Project
    )

    if (-not $Project -or -not $Config.projects.ContainsKey($Project)) { return @() }
    $reposRoot = $Config.paths?.repos_root
    if (-not $reposRoot) { return @() }
    $repo = Join-Path $reposRoot $Project
    if (-not (Test-Path -LiteralPath $repo)) { return @() }
    return @(Find-EdtWtEdtProjects -RepoPath $repo | Where-Object Kind -eq 'Extension')
}

function Register-EdtWtCompleters {
    <#
      Регистрирует автодополнение для Invoke-EdtCommand и алиаса edt
      динамически на основе Get-EdtWtCommandTable и конфига (только чтение).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '')]
    [CmdletBinding()]
    param()

    # Подкоманда верхнего уровня (параметр Command) — только из Get-EdtWtCommandTable.
    $commandCompleter = {
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        try {
            $table = Get-EdtWtCommandTable
            @($table | ForEach-Object { $_.Path[0] } | Select-Object -Unique |
                Where-Object { $_ -and $_.StartsWith($wordToComplete, [System.StringComparison]::OrdinalIgnoreCase) } |
                Sort-Object |
                ForEach-Object {
                    [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
                })
        } catch {
            return
        }
    }

    Register-ArgumentCompleter -CommandName 'Invoke-EdtCommand', 'edt' -ParameterName 'Command' -ScriptBlock $commandCompleter

    # Вложенные подкоманды, флаги и значения (параметр Arguments).
    $argsCompleter = {
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        try {
            $table = Get-EdtWtCommandTable
            $valueFlags = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($cmd in $table) {
                foreach ($flag in @($cmd.Flags | Where-Object { $null -ne $_ -and $_.Kind -ne [EdtFlagKind]::Switch })) {
                    $null = $valueFlags.Add((ConvertTo-EdtWtNormalizedFlag -Name $flag.Name))
                    foreach ($alias in @($flag.Aliases | Where-Object { $_ })) {
                        $null = $valueFlags.Add((ConvertTo-EdtWtNormalizedFlag -Name $alias))
                    }
                }
            }

            $elements = @($commandAst.CommandElements | Select-Object -Skip 1)
            $positional = [System.Collections.Generic.List[string]]::new()
            $changes = [System.Collections.Generic.List[string]]::new()
            $skipNext = $false

            for ($i = 0; $i -lt $elements.Count; $i++) {
                $text = $elements[$i].Extent.Text
                if ($i -eq ($elements.Count - 1) -and $wordToComplete -and $text -eq $wordToComplete) { continue }
                if ($skipNext) { $skipNext = $false; continue }

                $inExt = ($positional.Count -ge 3 -and $positional[0] -ieq 'project' -and $positional[1] -ieq 'ext')
                if ($inExt -and $text -match '^[+-]') {
                    $norm = ConvertTo-EdtWtNormalizedFlag -Name $text
                    if ($norm -notin @('whatif', 'dryrun', 'yes', 'y', 'help', 'h')) {
                        $changes.Add($text)
                        continue
                    }
                }

                if ($text.StartsWith('-') -and $text.Length -gt 1) {
                    $keyPart = ($text -split '=', 2)[0]
                    if ($text.IndexOf('=') -lt 0 -and $valueFlags.Contains((ConvertTo-EdtWtNormalizedFlag -Name $keyPart))) {
                        $skipNext = $true
                    }
                    continue
                }

                $positional.Add($text)
            }

            if ($skipNext) { return }

            $candidates = [System.Collections.Generic.List[string]]::new()

            # Подсказка флагов конкретной команды из Get-EdtWtCommandTable.
            if ($wordToComplete -and $wordToComplete.StartsWith('-')) {
                $resolved = Resolve-EdtWtCommandDef -Tokens @($positional.ToArray()) -Table $table
                if ($null -ne $resolved) {
                    foreach ($flag in @($resolved.Command.Flags | Where-Object { $null -ne $_ })) {
                        $candidates.Add("-$($flag.Name)")
                        foreach ($alias in @($flag.Aliases | Where-Object { $_ -and $_.Length -gt 1 })) {
                            $candidates.Add("--$alias")
                        }
                    }
                }
            } elseif ($positional.Count -eq 0) {
                foreach ($root in @($table | ForEach-Object { $_.Path[0] } | Select-Object -Unique)) {
                    $candidates.Add($root)
                }
            } else {
                $subcommand = $positional[0].ToLowerInvariant()
                $rest = @($positional | Select-Object -Skip 1)

                # Подкоманды второго уровня берём динамически из таблицы.
                $subNames = @($table | Where-Object {
                        $_.Path.Count -ge 2 -and $_.Path[0] -ieq $subcommand
                    } | ForEach-Object { $_.Path[1] } | Select-Object -Unique)

                if ($rest.Count -eq 0 -and $subNames.Count -gt 0) {
                    foreach ($sn in $subNames) { $candidates.Add($sn) }
                }

                $cfg = Get-EdtWtConfigForCompletion
                $projects = ($null -ne $cfg -and $null -ne $cfg.projects) ? @($cfg.projects.Keys | Sort-Object) : @()

                switch ($subcommand) {
                    'help' {
                        if ($rest.Count -eq 0) {
                            foreach ($root in @($table | ForEach-Object { $_.Path[0] } | Select-Object -Unique | Where-Object { $_ -ne 'help' })) {
                                $candidates.Add($root)
                            }
                        }
                    }

                    { $_ -in @('open', 'new', 'remove') } {
                        if ($rest.Count -eq 0) {
                            foreach ($p in $projects) { $candidates.Add($p) }
                        } elseif ($rest.Count -eq 1 -and $null -ne $cfg -and $cfg.projects.ContainsKey($rest[0])) {
                            foreach ($b in (Get-EdtWtCompletionBranches -Config $cfg -Project $rest[0] -IncludeAll ($subcommand -ne 'remove'))) {
                                $candidates.Add($b)
                            }
                        }
                    }

                    { $_ -in @('warmup', 'status') } {
                        if ($rest.Count -eq 0) {
                            foreach ($p in $projects) { $candidates.Add($p) }
                        }
                    }

                    'mcp' {
                        if ($rest.Count -eq 1 -and $rest[0] -ieq 'list') {
                            foreach ($p in $projects) { $candidates.Add($p) }
                        }
                    }

                    'update' {
                        foreach ($p in $projects) {
                            if ($rest -notcontains $p) { $candidates.Add($p) }
                        }
                    }

                    'add' {
                        if ($null -ne $cfg) {
                            $here = Resolve-EdtWtProjectFromPath -Path (Get-Location).Path -Config $cfg
                            if ($here -and $here.Registered) {
                                foreach ($ext in (Get-EdtWtCompletionExtensions -Config $cfg -Project $here.Name)) {
                                    $leaf = Split-Path -Leaf $ext.RelPath
                                    if ($rest -notcontains $leaf) { $candidates.Add($leaf) }
                                }
                            }
                        }
                    }

                    'project' {
                        if ($rest.Count -ge 1 -and $null -ne $cfg) {
                            $psub = $rest[0].ToLowerInvariant()
                            $pr = @($rest | Select-Object -Skip 1)
                            switch ($psub) {
                                'add' {
                                    $reposRoot = $cfg.paths?.repos_root
                                    if ($pr.Count -eq 0 -and $reposRoot -and (Test-Path -LiteralPath $reposRoot)) {
                                        Get-ChildItem -LiteralPath $reposRoot -Directory -Force -ErrorAction SilentlyContinue |
                                            Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName '.git')) -and -not $cfg.projects.ContainsKey($_.Name) } |
                                            ForEach-Object { $candidates.Add($_.Name) }
                                    }
                                }
                                { $_ -in @('list', 'set', 'remove') } {
                                    if ($pr.Count -eq 0) {
                                        foreach ($p in $projects) { $candidates.Add($p) }
                                    }
                                }
                                'ext' {
                                    if ($pr.Count -eq 0) {
                                        foreach ($p in $projects) { $candidates.Add($p) }
                                    } elseif ($cfg.projects.ContainsKey($pr[0])) {
                                        $found = @(Get-EdtWtCompletionExtensions -Config $cfg -Project $pr[0] | ForEach-Object { Split-Path -Leaf $_.RelPath })
                                        $working = @(@($cfg.projects[$pr[0]].extensions) | Where-Object { $_ } | ForEach-Object { Split-Path -Leaf $_ })
                                        foreach ($f in $found) {
                                            if ($working -notcontains $f -and $changes -notcontains "+$f") { $candidates.Add("+$f") }
                                        }
                                        foreach ($w in $working) {
                                            if ($changes -notcontains "-$w") { $candidates.Add("-$w") }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    'config' {
                        if ($rest.Count -eq 1 -and $rest[0] -ieq 'set') {
                            $configKeys = @(
                                'paths.repos_root', 'paths.worktrees_root', 'paths.workspaces_root',
                                'edt.cli_path', 'edt.gui_path', 'edt.vm_path', 'edt.max_heap',
                                'edt.gui_max_heap', 'edt.timeout_sec', 'edt.extra_vmargs', 'edt.prefs_source',
                                'edt.vrunner_path', 'git.remote', 'git.branch_prefix', 'mcp.port_range'
                            )
                            foreach ($k in $configKeys) { $candidates.Add($k) }
                        }
                    }
                }
            }

            $prefixMatch = $wordToComplete ?? ''
            $candidates |
                Where-Object { $_ -and $_.StartsWith($prefixMatch, [System.StringComparison]::OrdinalIgnoreCase) } |
                Select-Object -Unique |
                ForEach-Object {
                    [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
                }
        } catch {
            return
        }
    }

    Register-ArgumentCompleter -CommandName 'Invoke-EdtCommand', 'edt' -ParameterName 'Arguments' -ScriptBlock $argsCompleter
}
