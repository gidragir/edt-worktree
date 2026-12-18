function Invoke-EdtWtRobocopy {
    <#
      robocopy каталога вместе с датами файлов и каталогов. Исключения - полные
      пути. Возвращает код robocopy: 0-7 успех, 8 и больше сбой. Вывод не
      выдаётся.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [string[]]$ExcludeDirs = @(),
        [string[]]$ExcludeFiles = @()
    )

    $rc = @($Source, $Destination, '/E', '/COPY:DAT', '/DCOPY:DAT', '/MT:8', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($ExcludeDirs.Count -gt 0) { $rc += '/XD'; $rc += $ExcludeDirs }
    if ($ExcludeFiles.Count -gt 0) { $rc += '/XF'; $rc += $ExcludeFiles }
    & robocopy @rc 2>&1 | Out-Null
    return $LASTEXITCODE
}
