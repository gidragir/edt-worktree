# ==============================================================================
# Services/Eclipse.ps1 — Eclipse workspace metadata, .prefs, .epf, .location, .project
# Слой: Eclipse (может вызывать Common..Config; без зависимостей вверх).
# ==============================================================================

function Get-EdtWtSettingsDir {
    <#
      Возвращает каталог настроек рабочей области Eclipse
      (<WorkspaceDir>\.metadata\.plugins\org.eclipse.core.runtime\.settings).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    return (Join-Path -Path $WorkspaceDir -ChildPath '.metadata' -AdditionalChildPath '.plugins', 'org.eclipse.core.runtime', '.settings')
}

function ConvertFrom-EdtWtEclipseLocationUri {
    <#
      Декодирует URI из .location Eclipse в локальный путь Windows.
      Снимает префикс 'URI//file:/' и разэкранирует percent-encoding (%20, %D0%... и т.д.).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$UriValue
    )

    $prefix = 'URI//file:/'
    if (-not $UriValue.StartsWith($prefix, [System.StringComparison]::Ordinal)) {
        return $null
    }
    $raw = $UriValue.Substring($prefix.Length)
    return ([System.Uri]::UnescapeDataString($raw) -replace '/', '\')
}

function ConvertTo-EdtWtEclipseLocationUri {
    <#
      Формирует канонический URI для файла .location Eclipse.
      Формат: 'URI//file:/' + путь с прямыми слешами и экранированными пробелами (%20).
      Eclipse LocalMetaArea.readPrivateDescription парсит URI через java.net.URI.create(),
      поэтому неэкранированные пробелы вызывают IllegalArgumentException.
      Символы Unicode/кириллицы сохраняются как есть.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Path
    )

    $normalized = $Path.TrimEnd('\') -replace '\\', '/'
    # '%' экранируется первым, иначе повторно закодируются уже вставленные последовательности.
    $escaped = $normalized.Replace('%', '%25')
    foreach ($ch in @(' ', '#', '[', ']', '{', '}', '^', '`', '"', '<', '>', '|')) {
        $escaped = $escaped.Replace($ch, ('%{0:X2}' -f [int][char]$ch))
    }
    return "URI//file:/$($escaped.TrimStart('/'))"
}

function Read-EdtWtPropertiesFile {
    <#
      Читает файл формата java.util.Properties (.prefs Eclipse, экспорт настроек .epf)
      как упорядоченный словарь "ключ -> значение" в экранированном виде: текст
      ключей и значений не декодируется, чтобы записать его обратно байт в байт.
      Eclipse пишет такие файлы в ISO-8859-1 с \uXXXX, поэтому чтение - Latin1.
      Строки, оканчивающиеся нечётным числом '\', продолжаются на следующей.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][string]$Path
    )

    $result = [ordered]@{}
    if (-not (Test-Path -LiteralPath $Path)) { return $result }

    $lines = [System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::Latin1)
    $logical = ''
    foreach ($raw in $lines) {
        $line = $logical ? $raw.TrimStart() : $raw
        $trailing = ([regex]::Match($line, '\\*$')).Length
        if ($trailing % 2 -eq 1) {
            $logical += $line.Substring(0, $line.Length - 1)
            continue
        }
        $logical += $line
        $entry = $logical.TrimStart()
        $logical = ''

        if (-not $entry -or $entry[0] -in '#', '!') { continue }
        $m = [regex]::Match($entry, '^((?:\\.|[^=:\\])*)[=:](.*)$')
        if (-not $m.Success) { continue }
        $result[$m.Groups[1].Value.TrimEnd()] = $m.Groups[2].Value.TrimStart()
    }
    return $result
}

function Write-EdtWtPropertiesFile {
    <#
      Записывает словарь в файл формата java.util.Properties (.prefs Eclipse).
      Не добавляет eclipse.preferences.version=1 — это ответственность вызывающего.
      Ключи сортируются по Ordinal (как TreeMap в Eclipse), разделитель строк CRLF,
      кодировка Latin1 (ISO-8859-1). Родительский каталог создаётся при необходимости.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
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
    [Array]::Sort($names, [System.StringComparer]::Ordinal)
    $text = (@($names | ForEach-Object { "$_=$($Values[$_])" }) -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::Latin1)
}

function Get-EdtWtEclipseProjectName {
    <#
      Читает имя проекта из <ProjectDir>\.project; при отсутствии или ошибке разбора
      возвращает имя каталога проекта.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$ProjectDir
    )

    $dotProject = Join-Path $ProjectDir '.project'
    if (Test-Path -LiteralPath $dotProject) {
        try {
            [xml]$x = Get-Content -Raw -LiteralPath $dotProject -Encoding UTF8
            $name = $x.projectDescription.name
            if ($name) { return $name.Trim() }
        } catch {
            Write-Verbose "Не удалось прочитать $dotProject, имя берётся по каталогу: $($_.Exception.Message)"
        }
    }
    return (Split-Path -Leaf $ProjectDir)
}

function Get-EdtWtWorkspaceProjectNames {
    <#
      Возвращает имена проектов, зарегистрированных в метаданных рабочей области Eclipse.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $projectsDir = Join-Path -Path $WorkspaceDir -ChildPath '.metadata' -AdditionalChildPath '.plugins', 'org.eclipse.core.resources', '.projects'
    if (-not (Test-Path -LiteralPath $projectsDir)) { return [string[]]@() }
    return [string[]]@(Get-ChildItem -LiteralPath $projectsDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
}

function Get-EdtWtLocationUri {
    <#
      Читает .location проекта Eclipse.
      Формат: 16 байт BEGIN_CHUNK, затем writeUTF (2 байта длины big-endian + UTF-8 строка),
      затем постоянный хвост (END_CHUNK и служебные поля).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$LocationFile
    )

    $bytes = [System.IO.File]::ReadAllBytes($LocationFile)
    if ($bytes.Length -lt 20) { return $null }

    $len = ([int]$bytes[16] * 256) + [int]$bytes[17]
    if ($len -le 0 -or (18 + $len) -gt $bytes.Length) { return $null }

    $value = [System.Text.Encoding]::UTF8.GetString($bytes, 18, $len)
    return [PSCustomObject]@{
        Bytes  = $bytes
        Offset = 18
        Length = $len
        Value  = $value
    }
}

function Set-EdtWtLocationUri {
    <#
      Перезаписывает URI внутри бинарного файла .location Eclipse,
      сохраняя 16-байтный заголовок и неизменяемый хвост.
      Запись идёт внутри операции перепривязки, уже закрытой ShouldProcess вызывающей команды.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string]$LocationFile,
        [Parameter(Mandatory)]$Parsed,
        [Parameter(Mandatory)][string]$NewValue
    )

    $newBytes = [System.Text.Encoding]::UTF8.GetBytes($NewValue)
    $tailStart = $Parsed.Offset + $Parsed.Length

    $out = [System.Collections.Generic.List[byte]]::new()
    # Нарезка массива в PowerShell даёт Object[], AddRange требует IEnumerable[byte].
    $out.AddRange([byte[]]($Parsed.Bytes[0..15]))
    $out.Add([byte](($newBytes.Length -shr 8) -band 0xFF))
    $out.Add([byte]($newBytes.Length -band 0xFF))
    $out.AddRange([byte[]]$newBytes)
    if ($tailStart -lt $Parsed.Bytes.Length) {
        $out.AddRange([byte[]]($Parsed.Bytes[$tailStart..($Parsed.Bytes.Length - 1)]))
    }

    [System.IO.File]::WriteAllBytes($LocationFile, $out.ToArray())
}

function Repair-EdtWtWorkspaceLocations {
    <#
      После клонирования эталона все проекты в workspace указывают на пути
      исходного worktree и на каталог самого эталона. Eclipse хранит эти пути
      абсолютными, поэтому повторный import падает с конфликтом имён.
      Здесь привязки .location переписываются на текущий worktree и workspace.
      Каталог привязки EGit (org.eclipse.egit.core) НЕ удаляется.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][string]$WorktreePath,
        [Parameter(Mandatory)][string]$ReferenceWsDir
    )

    $projectsDir = Join-Path -Path $WorkspaceDir -ChildPath '.metadata' -AdditionalChildPath '.plugins', 'org.eclipse.core.resources', '.projects'
    if (-not (Test-Path -LiteralPath $projectsDir)) { return [string[]]@() }

    $prefix = 'URI//file:/'
    $wsPrefix = $WorkspaceDir.TrimEnd('\') + '\'
    $wtPrefix = $WorktreePath.TrimEnd('\') + '\'
    $refWsTrimmed = $ReferenceWsDir.TrimEnd('\')
    $refWsPrefix = $refWsTrimmed + '\'
    $repaired = [System.Collections.Generic.List[string]]::new()

    foreach ($dir in (Get-ChildItem -LiteralPath $projectsDir -Directory -ErrorAction SilentlyContinue)) {
        $locFile = Join-Path $dir.FullName '.location'
        if (-not (Test-Path -LiteralPath $locFile)) { continue }

        $parsed = Get-EdtWtLocationUri -LocationFile $locFile
        if (-not $parsed -or -not $parsed.Value.StartsWith($prefix, [System.StringComparison]::Ordinal)) { continue }

        $oldPath = ConvertFrom-EdtWtEclipseLocationUri -UriValue $parsed.Value
        if (-not $oldPath) { continue }

        $isTargetWs = $oldPath.StartsWith($wsPrefix, [System.StringComparison]::OrdinalIgnoreCase)
        $isTargetWt = $oldPath.StartsWith($wtPrefix, [System.StringComparison]::OrdinalIgnoreCase)
        # URI невалиден, если повторное кодирование декодированного пути даёт другую строку.
        $hasIllegalChars = ((ConvertTo-EdtWtEclipseLocationUri -Path $oldPath) -cne $parsed.Value)
        if (($isTargetWs -or $isTargetWt) -and -not $hasIllegalChars) {
            continue
        }

        $newPath = $null
        if ($isTargetWs -or $isTargetWt) {
            # Путь уже правильный по смыслу, но в .location сохранён невалидный URI (например, с сырыми пробелами).
            $newPath = $oldPath
        } elseif ($oldPath.StartsWith($refWsPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            # 1. Служебные проекты внутри самого эталонного workspace (например EGit cmp).
            $newPath = Join-Path $WorkspaceDir $oldPath.Substring($refWsTrimmed.Length + 1)
        } else {
            # 2. Проекты исходников: ищем самый длинный хвост пути, существующий в текущем worktree.
            $segments = @($oldPath -split '\\' | Where-Object { $_ })
            for ($i = 1; $i -le $segments.Count; $i++) {
                $suffix = ($segments[($segments.Count - $i)..($segments.Count - 1)]) -join '\'
                $candidate = Join-Path $WorktreePath $suffix
                if (Test-Path -LiteralPath (Join-Path $candidate '.project')) { $newPath = $candidate }
            }
        }

        if (-not $newPath) {
            Write-Host "    [warn] Не удалось перепривязать проект '$($dir.Name)': $oldPath" -ForegroundColor Yellow
            continue
        }

        $newUri = ConvertTo-EdtWtEclipseLocationUri -Path $newPath
        if ($newUri -ieq $parsed.Value) { continue }

        try {
            Set-EdtWtLocationUri -LocationFile $locFile -Parsed $parsed -NewValue $newUri
        } catch {
            throw "Не удалось перепривязать проект '$($dir.Name)' ($locFile): $($_.Exception.Message)"
        }
        Write-Host "    перепривязан проект '$($dir.Name)' -> $newPath" -ForegroundColor DarkGray
        # Каталог org.eclipse.egit.core проекта (привязка EGit) не удаляется: признак
        # "проект под EGit" лежит в свойствах ресурсов, и без файла привязки EGit
        # пишет в журнал NoSuchFileException при каждой отрисовке дерева.
        $repaired.Add($dir.Name)
    }

    return [string[]]@($repaired)
}

function Import-EdtWtEpf {
    <#
      Применяет экспорт настроек Eclipse (.epf) к рабочей области так же, как
      File > Import > Preferences: ключи области /instance/<узел>/<ключ> пишутся
      в .metadata\.plugins\org.eclipse.core.runtime\.settings\<узел>.prefs,
      существующие значения заменяются, прочие ключи файла сохраняются.
      Область /configuration/ относится к установке EDT и не применяется.
      Возвращает число применённых ключей, затронутые узлы и число пропущенных.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$EpfPath,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $byNode = [ordered]@{}
    $skipped = 0
    $entries = Read-EdtWtPropertiesFile -Path $EpfPath
    foreach ($key in $entries.Keys) {
        $m = [regex]::Match($key, '^/instance/([^/]+)/(.+)$')
        if (-not $m.Success) {
            if ($key -like '/*') { $skipped++ }
            continue
        }
        $node = $m.Groups[1].Value
        $name = $m.Groups[2].Value
        # \!/ - служебная отметка существования узла в экспорте, не настройка.
        if ($name.StartsWith('\!', [System.StringComparison]::Ordinal)) { continue }
        # WORKSPACE_NAME относится к исходной рабочей области экспорта.
        if ($node -eq 'org.eclipse.ui.ide' -and $name -eq 'WORKSPACE_NAME') {
            $skipped++
            continue
        }
        # mcpServerPort относится к конкретной рабочей области и назначается отдельно.
        if ($node -eq 'com.ditrix.edt.mcp.server' -and $name -eq 'mcpServerPort') {
            $skipped++
            continue
        }
        if (-not $byNode.Contains($node)) { $byNode[$node] = [ordered]@{} }
        $byNode[$node][$name] = $entries[$key]
    }

    $dir = Get-EdtWtSettingsDir -WorkspaceDir $WorkspaceDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null

    $applied = 0
    foreach ($node in $byNode.Keys) {
        $file = Join-Path $dir "$node.prefs"
        $values = Read-EdtWtPropertiesFile -Path $file
        foreach ($name in $byNode[$node].Keys) {
            $values[$name] = $byNode[$node][$name]
            $applied++
        }
        if (-not $values.Contains('eclipse.preferences.version')) { $values['eclipse.preferences.version'] = '1' }
        Write-EdtWtPropertiesFile -Path $file -Values $values
    }

    return [PSCustomObject]@{
        Applied = $applied
        Nodes   = [string[]]@($byNode.Keys)
        Skipped = $skipped
    }
}

function Set-EdtWtWorkspaceName {
    <#
      Записывает имя рабочей области (WORKSPACE_NAME) в настройки Eclipse
      (.metadata\.plugins\org.eclipse.core.runtime\.settings\org.eclipse.ui.ide.prefs).
      Отображается в заголовке окна 1C:EDT. Заголовок передаётся явно через -Title.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Title
    )

    if ([string]::IsNullOrWhiteSpace($Title)) { return }

    $settingsDir = Get-EdtWtSettingsDir -WorkspaceDir $WorkspaceDir
    $file = Join-Path $settingsDir 'org.eclipse.ui.ide.prefs'
    $values = Read-EdtWtPropertiesFile -Path $file

    $escaped = [System.Text.StringBuilder]::new()
    foreach ($ch in $Title.ToCharArray()) {
        $code = [int]$ch
        if ($code -gt 127) {
            $null = $escaped.AppendFormat('\u{0:x4}', $code)
        } else {
            $null = $escaped.Append($ch)
        }
    }
    $values['WORKSPACE_NAME'] = $escaped.ToString()

    if (-not $values.Contains('eclipse.preferences.version')) {
        $values['eclipse.preferences.version'] = '1'
    }

    Write-EdtWtPropertiesFile -Path $file -Values $values
}

function Find-EdtWtEdtProjects {
    <#
      Ищет .project на глубину до 3 уровней (без .git); возвращает конфигурации и расширения.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath
    )

    $kinds = @{
        'com._1c.g5.v8.dt.core.V8ConfigurationNature' = 'Configuration'
        'com._1c.g5.v8.dt.core.V8ExtensionNature'     = 'Extension'
    }
    $base = [System.IO.Path]::GetFullPath($RepoPath).TrimEnd('\', '/')
    $result = [System.Collections.Generic.List[PSCustomObject]]::new()

    $scan = {
        param([string]$Dir, [int]$Depth)
        $projectFile = Join-Path $Dir '.project'
        if (($Depth -gt 0) -and (Test-Path -LiteralPath $projectFile -PathType Leaf)) {
            try {
                $xml = [xml](Get-Content -LiteralPath $projectFile -Raw -Encoding utf8)
                $natures = @($xml.projectDescription.natures.nature)
                $kind = $null
                foreach ($n in $natures) {
                    if ($kinds.ContainsKey([string]$n)) { $kind = $kinds[[string]$n]; break }
                }
                if ($kind) {
                    $rel = [System.IO.Path]::GetRelativePath($base, $Dir).Replace('\', '/')
                    $result.Add([PSCustomObject]@{
                            RelPath = $rel
                            Name    = [string]$xml.projectDescription.name
                            Kind    = $kind
                        })
                }
            } catch {
                Write-Verbose "Не удалось разобрать '$projectFile': $($_.Exception.Message)"
            }
        }
        if ($Depth -ge 3) { return }
        foreach ($sub in Get-ChildItem -LiteralPath $Dir -Directory -Force -ErrorAction SilentlyContinue) {
            if ($sub.Name -eq '.git') { continue }
            & $scan $sub.FullName ($Depth + 1)
        }
    }
    & $scan $base 0

    return [PSCustomObject[]]@($result | Sort-Object -Property RelPath -Culture ([cultureinfo]::InvariantCulture) -CaseSensitive)
}
