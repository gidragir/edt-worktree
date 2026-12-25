# ==============================================================================
# Форматирование вывода и служебных сообщений CLI EdtWorktree v5.0 (слой Cli)
# Без зависимости от format.ps1xml.
# В режиме -Json stdout содержит исключительно валидный JSON.
# ==============================================================================

function Write-EdtWtUi {
    <#
      Пишет сообщение о ходе работы в консоль. При активном JSON-режиме
      перенаправляет его в stderr, чтобы stdout оставался чистым JSON.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Message = '',
        [ConsoleColor]$ForegroundColor = [ConsoleColor]::Gray,
        [switch]$Json
    )

    if ($Json) {
        if ($Message) {
            [Console]::Error.WriteLine($Message)
        }
        return
    }
    Write-Host $Message -ForegroundColor $ForegroundColor
}

function ConvertTo-EdtWtDisplayRow {
    <#
      Преобразует объект команды (типизированный DTO v5 или PSCustomObject v4)
      в плоскую строку для табличного вывода без format.ps1xml.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][object]$Item,
        [string]$CommandName = ''
    )

    $getProp = {
        param([string]$Name)
        $p = $Item.PSObject.Properties[$Name]
        if ($null -ne $p) { return $p.Value }
        return $null
    }

    switch -Wildcard ($CommandName) {
        'status' {
            if ($Item -is [EdtWorkspaceStatus]) {
                $pids = @($Item.RunningPids | Where-Object { $null -ne $_ })
                $locked = $pids.Count -gt 0 ? 'LOCK' : ''
                return [PSCustomObject]@{
                    Project   = $Item.ProjectName
                    Worktree  = $Item.WorktreeName
                    Branch    = $Item.Branch
                    Locked    = $locked
                    Processes = $pids.Count -gt 0 ? ($pids -join ', ') : ''
                    McpPort   = $Item.McpPort
                    CodePath  = $Item.WorktreePath
                    Workspace = $Item.WorkspaceDir
                }
            }
            return [PSCustomObject]@{
                Project   = & $getProp 'Project'
                Worktree  = & $getProp 'Worktree'
                Locked    = & $getProp 'Locked'
                Processes = & $getProp 'Processes'
                CodePath  = & $getProp 'CodePath'
                Workspace = & $getProp 'Workspace'
            }
        }

        'mcp*' {
            if ($Item -is [EdtMcpEndpoint]) {
                $state = $Item.IsRunning ? ($Item.IsListening ? 'listening' : 'no-mcp') : 'closed'
                return [PSCustomObject]@{
                    Project   = $Item.Project
                    Worktree  = $Item.Worktree
                    Port      = $Item.Port
                    State     = $state
                    ProcessId = $Item.Pid
                    Url       = $Item.Url
                    Workspace = $Item.WorkspaceDir
                }
            }
            return [PSCustomObject]@{
                Project   = & $getProp 'Project'
                Worktree  = & $getProp 'Worktree'
                Port      = & $getProp 'Port'
                State     = & $getProp 'State'
                ProcessId = & $getProp 'ProcessId'
                Url       = & $getProp 'Url'
                CodePath  = & $getProp 'CodePath'
                Workspace = & $getProp 'Workspace'
            }
        }

        'project*' {
            if ($Item -is [EdtProjectDef]) {
                return [PSCustomObject]@{
                    Name       = $Item.name
                    RefBranch  = $Item.ref_branch
                    CfProject  = $Item.cf_project
                    Extensions = @($Item.extensions) -join ', '
                    RepoPath   = $Item.repo
                }
            }
            $exts = & $getProp 'Extensions'
            return [PSCustomObject]@{
                Name        = & $getProp 'Name'
                RefBranch   = & $getProp 'RefBranch'
                CloneBranch = & $getProp 'CloneBranch'
                Extensions  = ($exts -is [array]) ? ($exts -join ', ') : $exts
                Reference   = & $getProp 'Reference'
                RepoPath    = & $getProp 'RepoPath'
            }
        }

        'config*' {
            if ($Item -is [EdtConfig]) {
                return [PSCustomObject]@{
                    Version        = $Item.version
                    ReposRoot      = $Item.paths?.repos_root
                    WorktreesRoot  = $Item.paths?.worktrees_root
                    WorkspacesRoot = $Item.paths?.workspaces_root
                    EdtCli         = $Item.edt?.cli_path
                    Projects       = @($Item.projects.Keys | Sort-Object) -join ', '
                }
            }
            $projs = & $getProp 'Projects'
            return [PSCustomObject]@{
                ConfigFile     = & $getProp 'ConfigFile'
                ReposRoot      = & $getProp 'ReposRoot'
                WorktreesRoot  = & $getProp 'WorktreesRoot'
                WorkspacesRoot = & $getProp 'WorkspacesRoot'
                EdtCli         = & $getProp 'EdtCli'
                Projects       = ($projs -is [array]) ? ($projs -join ', ') : $projs
            }
        }

        default {
            return $Item
        }
    }
}

function Format-EdtWtDoctorLine {
    <#
      Форматирует одну строку отчёта doctor с однозначным префиксом [OK]/[WARN]/[FAIL].
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][object]$Item
    )

    $nameProp = $Item.PSObject.Properties['Name']
    if ($null -eq $nameProp) { $nameProp = $Item.PSObject.Properties['Check'] }
    $name = $nameProp ? [string]$nameProp.Value : ''

    $statusProp = $Item.PSObject.Properties['Status']
    $rawStatus = $statusProp ? [string]$statusProp.Value : ''
    $tag = switch ($rawStatus.ToLowerInvariant()) {
        'ok'    { '[OK]  ' }
        'warn'  { '[WARN]' }
        'fail'  { '[FAIL]' }
        'error' { '[FAIL]' }
        default { "[$rawStatus]" }
    }

    $detailProp = $Item.PSObject.Properties['Detail']
    $detail = $detailProp ? [string]$detailProp.Value : ''

    $hintProp = $Item.PSObject.Properties['Hint']
    if ($null -eq $hintProp) { $hintProp = $Item.PSObject.Properties['Fix'] }
    $hint = $hintProp ? [string]$hintProp.Value : ''

    $line = "$tag $name"
    if ($detail) { $line = "$line  $detail" }
    if ($hint) { $line = "$line  -> $hint" }
    return $line
}

function Write-EdtWtOutput {
    <#
      Единая точка вывода данных CLI.
      - С -Json всегда пишет валидный JSON (-Depth 6, -EnumsAsStrings);
        для списочных команд при пустом результате выводит [].
      - Без -Json строит читаемую таблицу или сводку без format.ps1xml.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object]$Data,
        [switch]$Json,
        [string]$CommandName = ''
    )

    $listCommands = @('status', 'mcp', 'mcp list', 'project', 'project list', 'doctor', 'update')
    $isList = $listCommands -contains $CommandName

    if ($Json) {
        if ($isList) {
            $arr = @($Data | Where-Object { $null -ne $_ })
            ConvertTo-Json -InputObject $arr -Depth 6 -EnumsAsStrings
            return
        }
        if ($null -eq $Data) {
            'null'
            return
        }
        ConvertTo-Json -InputObject $Data -Depth 6 -EnumsAsStrings
        return
    }

    if ($null -eq $Data) {
        return
    }

    if ($CommandName -eq 'doctor') {
        foreach ($item in @($Data | Where-Object { $null -ne $_ })) {
            if ($item -is [string]) {
                Write-Output $item
            } else {
                Write-Output (Format-EdtWtDoctorLine -Item $item)
            }
        }
        return
    }

    $items = @($Data | Where-Object { $null -ne $_ })
    if ($items.Count -eq 0) {
        if ($CommandName -eq 'status') {
            Write-EdtWtUi -Message 'Рабочих областей не найдено.' -ForegroundColor DarkGray -Json:$Json
        }
        return
    }

    $strings = @($items | Where-Object { $_ -is [string] })
    $objects = @($items | Where-Object { $_ -isnot [string] })

    if ($objects.Count -gt 0) {
        $rows = @($objects | ForEach-Object { ConvertTo-EdtWtDisplayRow -Item $_ -CommandName $CommandName })
        $table = ($rows | Format-Table -AutoSize | Out-String -Width 4096).TrimEnd()
        if ($table) {
            Write-Output $table
        }
    }

    foreach ($line in $strings) {
        Write-Output $line
    }
}
