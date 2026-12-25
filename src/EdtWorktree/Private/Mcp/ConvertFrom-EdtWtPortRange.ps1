function ConvertFrom-EdtWtPortRange {
    <#
      Диапазон портов 'от-до' (1024..65535, от <= до) -> From, To; неверный - $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$PortRange)

    [int]$from = 0
    [int]$to = 0
    if ($PortRange -notmatch '^(\d+)-(\d+)$' -or
        -not [int]::TryParse($Matches[1], [ref]$from) -or
        -not [int]::TryParse($Matches[2], [ref]$to) -or
        $from -lt 1024 -or $to -gt 65535 -or $from -gt $to) {
        return $null
    }
    return [pscustomobject]@{ From = $from; To = $to }
}
