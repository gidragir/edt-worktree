function Sync-EdtMcpConfig {
    <#
    .SYNOPSIS
        Записывает адреса MCP-серверов рабочих областей в .mcp.json.

    .DESCRIPTION
        Берёт области, чей worktree равен каталогу -Path или лежит в нём и у
        которых задан порт MCP или запущена IDE, и записывает их адреса в
        <Path>\.mcp.json. Имя сервера - projects.<проект>.mcp_name, по умолчанию
        edt-<проект>. У уже записанного сервера меняется только url, новый
        добавляется с type http. Прочие серверы и поля сохраняются.

        Файл, отслеживаемый git, не меняется: локальный порт не должен попасть в
        коммит. Повреждённый файл не меняется. Две области с одним именем
        сервера - ошибка, ничего не пишется.

    .PARAMETER Path
        Каталог, в котором лежит .mcp.json. По умолчанию - текущий.

    .PARAMETER As
        Имя сервера вместо имени по проекту. Допустимо, только если подходит
        ровно одна область.

    .EXAMPLE
        Sync-EdtMcpConfig

    .EXAMPLE
        Sync-EdtMcpConfig -Path D:\projects\worktree\retail\feature-TASK-1 -As 1c-mcp-edt
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [string]$Path = (Get-Location).Path,
        [string]$As
    )

    # GetFullPath берёт относительный путь от каталога процесса, а не PowerShell.
    $targetDir = [System.IO.Path]::GetFullPath($PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path))
    if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) { throw "Каталог не найден: $targetDir" }
    $mcpFile = Join-Path $targetDir '.mcp.json'

    # Спрашивается и без файла на диске: удалённый, но отслеживаемый остаётся в индексе.
    $null = Invoke-EdtWtGit -C $targetDir ls-files --error-unmatch '--' '.mcp.json' 2>$null
    if ($LASTEXITCODE -eq 0) { throw 'Файл .mcp.json отслеживается git: локальный порт не должен попасть в коммит.' }

    $cfg = Get-EdtWtConfig
    $base = $targetDir.TrimEnd('\') + '\'
    $matched = @(Get-EdtMcpEndpoint 6>$null | Where-Object {
            $_.CodePath -and ($_.CodePath.TrimEnd('\') + '\').StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)
        })

    if ($As -and $matched.Count -ne 1) {
        throw "Ключ -As допустим, только если подходит ровно одна область (найдено: $($matched.Count))."
    }
    if ($matched.Count -eq 0) {
        Write-Host "Нет областей с портом MCP или запущенной IDE, чей worktree лежит в $targetDir. Файл .mcp.json не изменён." -ForegroundColor Yellow
        return
    }

    $plan = @(foreach ($e in $matched) {
            $name = if ($As) { $As } else { Get-EdtWtProperty (Get-EdtWtProperty $cfg.projects $e.Project) 'mcp_name' "edt-$($e.Project)" }
            [pscustomobject]@{ Name = $name; Url = $e.Url; Workspace = "$($e.Project)\$($e.Worktree)" }
        })
    # Одна запись не может указывать на две IDE: вторая молча затёрла бы первую.
    $clashes = @($plan | Group-Object Name | Where-Object Count -gt 1 |
            ForEach-Object { "$($_.Name) ($($_.Group.Workspace -join ', '))" })
    if ($clashes.Count -gt 0) {
        throw "Несколько областей получают одно имя сервера: $($clashes -join '; '). Ничего не записано. Укажите в -Path каталог одной из них."
    }

    $isObject = { param($v) $null -ne $v -and $v.GetType().FullName -eq 'System.Management.Automation.PSCustomObject' }
    $damaged = "Файл $mcpFile повреждён:"

    $json = [pscustomobject]@{}
    if (Test-Path -LiteralPath $mcpFile -PathType Leaf) {
        $parse = @{ NoEnumerate = $true; ErrorAction = 'Stop' }
        # Без -DateKind (PowerShell 7.5+) строки с датами переписались бы в другом виде.
        if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $parse['DateKind'] = 'String' }
        try {
            $json = [System.IO.File]::ReadAllText($mcpFile) | ConvertFrom-Json @parse
        } catch {
            throw "$damaged $($_.Exception.Message)"
        }
        if (-not (& $isObject $json)) { throw "$damaged корнем должен быть JSON-объект." }
    }

    if (-not $json.PSObject.Properties['mcpServers']) {
        $json | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{})
    }
    $servers = $json.mcpServers
    if (-not (& $isObject $servers)) { throw "$damaged mcpServers должен быть JSON-объектом." }

    foreach ($item in $plan) {
        $server = $servers.PSObject.Properties[$item.Name]
        if (-not $server) {
            $servers | Add-Member -NotePropertyName $item.Name -NotePropertyValue ([pscustomobject]@{ type = 'http'; url = $item.Url })
            continue
        }
        if (-not (& $isObject $server.Value)) { throw "$damaged сервер $($item.Name) должен быть JSON-объектом." }
        if ($server.Value.PSObject.Properties['url']) { $server.Value.url = $item.Url }
        else { $server.Value | Add-Member -NotePropertyName url -NotePropertyValue $item.Url }
    }

    if ($PSCmdlet.ShouldProcess($mcpFile, "Обновить серверы MCP: $($plan.Name -join ', ')")) {
        # Обрезка по глубине теряла бы данные, поэтому предупреждение о ней - ошибка.
        $text = ConvertTo-Json -InputObject $json -Depth 100 -WarningAction Stop
        $tmp = "$mcpFile.$PID.tmp"
        try {
            [System.IO.File]::WriteAllText($tmp, $text, [System.Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath $tmp -Destination $mcpFile -Force
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        foreach ($item in $plan) { Write-Host "✓ $($item.Name): $($item.Url) ($($item.Workspace))" -ForegroundColor Green }
    }
}
