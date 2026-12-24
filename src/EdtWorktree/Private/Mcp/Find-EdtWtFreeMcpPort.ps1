function Find-EdtWtFreeMcpPort {
    <#
      Подбирает свободный TCP-порт MCP-сервера в диапазоне start-end (1024..65535).
      Исключает порты, уже записанные в .prefs других рабочих областей
      <WorkspacesRoot>\<project>\<ws> (кроме ExcludeWorkspace), и проверяет
      доступность на loopback через TcpListener (или переданный ProbeScript).
    #>
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [Parameter(Mandatory)][string]$PortRange,
        [string]$ExcludeWorkspace = '',
        [scriptblock]$ProbeScript
    )

    if ($PortRange -notmatch '^(\d+)-(\d+)$') {
        throw "Некорректный диапазон портов MCP: '$PortRange'. Ожидается формат 'start-end' (1024..65535)."
    }

    [int]$start = 0
    [int]$end = 0
    if (-not [int]::TryParse($Matches[1], [ref]$start) -or -not [int]::TryParse($Matches[2], [ref]$end) -or
        $start -lt 1024 -or $end -gt 65535 -or $start -gt $end) {
        throw "Диапазон портов MCP '$PortRange' вне допустимых границ 1024..65535 или start > end."
    }

    $excludeFull = if ($ExcludeWorkspace) {
        [System.IO.Path]::GetFullPath($ExcludeWorkspace).TrimEnd('\', '/')
    } else {
        $null
    }

    $used = [System.Collections.Generic.HashSet[int]]::new()
    if (Test-Path -LiteralPath $WorkspacesRoot -PathType Container) {
        foreach ($projDir in Get-ChildItem -LiteralPath $WorkspacesRoot -Directory -ErrorAction SilentlyContinue) {
            foreach ($wsDir in Get-ChildItem -LiteralPath $projDir.FullName -Directory -ErrorAction SilentlyContinue) {
                $wsFull = [System.IO.Path]::GetFullPath($wsDir.FullName).TrimEnd('\', '/')
                if ($excludeFull -and [string]::Equals($wsFull, $excludeFull, [StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
                $assigned = Get-EdtWtMcpPort -WorkspaceDir $wsDir.FullName
                if ($null -ne $assigned) {
                    [void]$used.Add([int]$assigned)
                }
            }
        }
    }

    for ($port = $start; $port -le $end; $port++) {
        if ($used.Contains($port)) { continue }

        $isFree = $false
        if ($ProbeScript) {
            $isFree = [bool](& $ProbeScript $port)
        } else {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $port)
            try {
                $listener.Start()
                $isFree = $true
            } catch [System.Net.Sockets.SocketException] {
                $isFree = $false
            } finally {
                $listener.Stop()
            }
        }

        if ($isFree) {
            return $port
        }
    }

    throw "Не найден свободный порт MCP в диапазоне '$PortRange' (все заняты или назначены другим рабочим областям)."
}
