# ==============================================================================
# Интерактивное взаимодействие с пользователем (слой Interaction)
# ==============================================================================

function Test-EdtWtInteractive {
    <#
      Истина, когда есть живой пользователь: консольный хост, ввод не перенаправлен
      и не задана переменная CI. Скрипты, CI и вызовы из тестов получают ложь и
      обходятся без вопросов.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    if ($env:CI -in @('true', '1', 'yes')) { return $false }
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Console]::IsInputRedirected) { return $false }
    if ($null -eq $Host -or $null -eq $Host.UI) { return $false }
    if ($Host.Name -in @('ServerRemoteHost', 'Default Host', 'NonInteractiveHost')) { return $false }
    if ($Host.Name -notin @('ConsoleHost', 'Visual Studio Code Host')) { return $false }
    return $true
}

function Read-EdtWtAnswer {
    <#
      Задаёт вопрос и возвращает ответ. Пустой ответ означает значение по умолчанию.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [string]$Default
    )

    $suffix = $Default ? " [$Default]" : ''
    $answer = Read-Host "$Prompt$suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim()
}

function Confirm-EdtWtAction {
    <#
      Запрашивает подтверждение разрушительного или важного действия. При -Yes
      возвращает $true без опроса. В неинтерактивном режиме бросает исключение
      с подсказкой повторить команду с флагом -Yes.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [switch]$Yes,
        [string]$Hint = 'Повторите с флагом -Yes.'
    )

    if ($Yes) { return $true }
    if (-not (Test-EdtWtInteractive)) {
        $hintSuffix = $Hint ? " $Hint" : ''
        throw [InvalidOperationException]::new("Неинтерактивный режим: невозможно запросить подтверждение ($Prompt).$hintSuffix")
    }

    $answer = Read-EdtWtAnswer -Prompt "$Prompt (y/N)" -Default 'n'
    return (($answer ?? '').Trim().ToLowerInvariant() -in @('y', 'yes', 'д', 'да'))
}

function Write-EdtWtNumberedList {
    <#
      Печатает нумерованный список найденных проектов; отмеченные помечаются [x].
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][object[]]$Items = @(),
        [string[]]$Marked = @()
    )

    for ($i = 0; $i -lt @($Items).Count; $i++) {
        $mark = ($Items[$i].RelPath -in $Marked) ? '[x]' : '[ ]'
        Write-Host ("  {0} {1,2}. {2}  ({3})" -f $mark, ($i + 1), (Split-Path -Path $Items[$i].RelPath -Leaf), $Items[$i].RelPath)
    }
}

function ConvertFrom-EdtWtSelection {
    <#
      Разбирает выбор вида '1 3', '2-4', 'все', 'нет'; возвращает номера с 1
      по возрастанию без дублей.
    #>
    [CmdletBinding()]
    [OutputType([int[]])]
    param(
        [AllowEmptyString()][AllowNull()][string]$Text,
        [Parameter(Mandatory)][int]$Count
    )

    $bad = "Неверный выбор '$Text': ожидаются номера 1-$Count, диапазоны (2-4), 'все' или 'нет'."
    $t = ($Text ?? '').Trim().ToLowerInvariant()
    if ($t -in @('', 'нет', 'none')) { return [int[]]@() }
    if ($t -in @('все', 'all', '*')) {
        if ($Count -le 0) { return [int[]]@() }
        return [int[]](1..$Count)
    }

    $picked = [System.Collections.Generic.SortedSet[int]]::new()
    foreach ($token in ($t -split '[\s,]+' | Where-Object { $_ })) {
        if ($token -match '^(\d+)-(\d+)$') {
            $from = [int]$Matches[1]
            $to = [int]$Matches[2]
            if ($from -lt 1 -or $to -gt $Count -or $from -gt $to) { throw $bad }
            foreach ($i in $from..$to) { [void]$picked.Add($i) }
        } elseif ($token -match '^\d+$') {
            $n = [int]$token
            if ($n -lt 1 -or $n -gt $Count) { throw $bad }
            [void]$picked.Add($n)
        } else {
            throw $bad
        }
    }
    return [int[]]@($picked)
}

function Read-EdtWtExtensionChoice {
    <#
      Спрашивает номера расширений. $null - ответ пустой (ничего не менять).
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [AllowEmptyCollection()][object[]]$Found = @(),
        [AllowEmptyString()][string]$Default
    )

    $answer = Read-EdtWtAnswer -Prompt 'Рабочие расширения (номера через пробел, диапазон 2-4, "все", "нет")' -Default $Default
    if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
    $picked = ConvertFrom-EdtWtSelection -Text $answer -Count @($Found).Count
    return [string[]]@($picked | ForEach-Object { $Found[$_ - 1].RelPath })
}
