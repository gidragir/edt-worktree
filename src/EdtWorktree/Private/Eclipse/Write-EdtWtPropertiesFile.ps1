function Write-EdtWtPropertiesFile {
    <#
      Записывает словарь в файл формата java.util.Properties (.prefs Eclipse).
      Не добавляет eclipse.preferences.version=1 — это ответственность вызывающего.
      Ключи сортируются по Ordinal (как TreeMap в Eclipse), разделитель строк CRLF,
      кодировка Latin1 (ISO-8859-1). Родительский каталог создаётся при необходимости.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Values
    )

    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    # Eclipse пишет ключи по порядку строк (TreeMap), CRLF на Windows.
    [string[]]$names = @($Values.Keys)
    [Array]::Sort($names, [StringComparer]::Ordinal)
    $text = (@($names | ForEach-Object { "$_=$($Values[$_])" }) -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::Latin1)
}
