function Format-EdtWtPortOwner {
    <#
      Слушатель порта (результат Get-EdtWtPortOwner) для сообщения об ошибке:
      "PID 5151, рабочая область demo\feature-T-1". Область - из -data процесса;
      у постороннего процесса её нет, остаётся только PID.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Owner,
        [Parameter(Mandatory)][string]$WorkspacesRoot
    )

    $data = Get-EdtWtDataArgument -CommandLine $Owner.CommandLine
    if (-not $data) { return "PID $($Owner.ProcessId)" }

    $known = @(Get-EdtWtWorkspaceDirs -WorkspacesRoot $WorkspacesRoot |
            Where-Object { Test-EdtWtSamePath $_.FullName $data } |
            ForEach-Object { "$($_.Parent.Name)\$($_.Name)" })
    return "PID $($Owner.ProcessId), рабочая область $(if ($known) { $known[0] } else { $data })"
}
