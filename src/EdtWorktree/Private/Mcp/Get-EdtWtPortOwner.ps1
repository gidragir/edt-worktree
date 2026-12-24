function Get-EdtWtPortOwner {
    <#
      Кто слушает TCP-порт Port. IsOwner - это процесс, работающий на WorkspaceDir
      (по -data). Слушателей на разных адресах может быть несколько: берётся
      владелец рабочей области, а без него - первый.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][int]$Port,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $result = [pscustomobject]@{
        Listening   = $false
        ProcessId   = $null
        ProcessName = ''
        CommandLine = ''
        IsOwner     = $false
    }
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)

    foreach ($processId in @($listeners | ForEach-Object { [int]$_.OwningProcess } | Select-Object -Unique)) {
        $proc = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $processId" -ErrorAction SilentlyContinue
        $isOwner = [bool]($proc -and (Test-EdtWtProcessOnWorkspace -CommandLine $proc.CommandLine -WorkspaceDir $WorkspaceDir))
        if ($result.Listening -and -not $isOwner) { continue }

        $result.Listening = $true
        $result.ProcessId = $processId
        $result.ProcessName = if ($proc) { [string]$proc.Name } else { '' }
        $result.CommandLine = if ($proc) { [string]$proc.CommandLine } else { '' }
        $result.IsOwner = $isOwner
        if ($isOwner) { break }
    }
    return $result
}
