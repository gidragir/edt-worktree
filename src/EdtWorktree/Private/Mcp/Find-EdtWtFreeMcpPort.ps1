function Find-EdtWtFreeMcpPort {
    <#
      Подбирает свободный TCP-порт MCP-сервера в диапазоне start-end (1024..65535).
      Исключает порты, уже записанные в .prefs других рабочих областей
      <WorkspacesRoot>\<project>\<ws> (кроме ExcludeWorkspace), и порты, которые
      кто-то слушает, и проверяет доступность на loopback через TcpListener (или
      вместо обеих проверок - переданным ProbeScript).
    #>
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [Parameter(Mandatory)][string]$PortRange,
        [string]$ExcludeWorkspace = '',
        [scriptblock]$ProbeScript
    )

    $range = ConvertFrom-EdtWtPortRange -PortRange $PortRange
    if (-not $range) {
        throw "Некорректный диапазон портов MCP: '$PortRange'. Ожидается 'от-до' (1024..65535, начало <= конец)."
    }

    $excludeFull = if ($ExcludeWorkspace) {
        [System.IO.Path]::GetFullPath($ExcludeWorkspace).TrimEnd('\', '/')
    } else {
        $null
    }

    $used = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($wsDir in Get-EdtWtWorkspaceDirs -WorkspacesRoot $WorkspacesRoot) {
        $wsFull = [System.IO.Path]::GetFullPath($wsDir.FullName).TrimEnd('\', '/')
        if ($excludeFull -and [string]::Equals($wsFull, $excludeFull, [StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $assigned = Get-EdtWtMcpPort -WorkspaceDir $wsDir.FullName
        if ($null -ne $assigned) {
            [void]$used.Add([int]$assigned)
        }
    }

    # Проба на 127.0.0.1 успешна и тогда, когда порт слушают на всех адресах (0.0.0.0, ::),
    # поэтому занятые порты берутся ещё и из списка слушателей.
    $listening = [System.Collections.Generic.HashSet[int]]::new()
    if (-not $ProbeScript) {
        foreach ($endpoint in [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()) {
            [void]$listening.Add($endpoint.Port)
        }
    }

    for ($port = $range.From; $port -le $range.To; $port++) {
        if ($used.Contains($port) -or $listening.Contains($port)) { continue }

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
