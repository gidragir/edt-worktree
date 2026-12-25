BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:SrcRoot = Join-Path $script:RepoRoot 'src\EdtWorktree'
    $script:LayerDirs = @('Classes', 'Services', 'Commands', 'Cli', 'Public')
    $script:LayerRanks = @{
        'Classes'     = -1
        'Common'      = 0
        'Interaction' = 1
        'Git'         = 2
        'Config'      = 3
        'Eclipse'     = 4
        'Edt'         = 5
        'Project'     = 6
        'Workspace'   = 7
        'Mcp'         = 8
        'Install'     = 9
        'Commands'    = 10
        'Cli'         = 11
        'Public'      = 12
    }

    function Get-EdtWtLayoutLayerFiles {
        [OutputType([object[]])]
        param()

        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($dirName in $script:LayerDirs) {
            $dirPath = Join-Path $script:SrcRoot $dirName
            if (-not (Test-Path -LiteralPath $dirPath -PathType Container)) { continue }
            $files = @(Get-ChildItem -LiteralPath $dirPath -Recurse -File -Filter '*.ps1' | Sort-Object -Property FullName)
            foreach ($file in $files) {
                $relPath = [IO.Path]::GetRelativePath($script:SrcRoot, $file.FullName)
                $layerName = if ($dirName -eq 'Services') { $file.BaseName } else { $dirName }
                $rank = $script:LayerRanks.ContainsKey($layerName) ? $script:LayerRanks[$layerName] : $null
                $parseErrors = $null
                $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$parseErrors)
                $items.Add([PSCustomObject]@{
                    FullName    = $file.FullName
                    RelPath     = $relPath
                    Directory   = $dirName
                    BaseName    = $file.BaseName
                    Layer       = $layerName
                    Rank        = $rank
                    Ast         = $ast
                    ParseErrors = @($parseErrors)
                })
            }
        }
        return @($items)
    }

    function Get-EdtWtTopLevelFunctions {
        [OutputType([System.Management.Automation.Language.FunctionDefinitionAst[]])]
        param(
            [Parameter(Mandatory)][System.Management.Automation.Language.ScriptBlockAst]$Ast
        )

        if (-not $Ast.EndBlock) {
            return [System.Management.Automation.Language.FunctionDefinitionAst[]]@()
        }
        return @($Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
    }

    function Get-EdtWtEnclosingFunctionName {
        [OutputType([string])]
        param(
            [Parameter(Mandatory)][System.Management.Automation.Language.Ast]$Node
        )

        $cur = $Node.Parent
        while ($null -ne $cur) {
            if ($cur -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                $cur.Parent -isnot [System.Management.Automation.Language.FunctionMemberAst]) {
                return $cur.Name
            }
            $cur = $cur.Parent
        }
        return '<top-level>'
    }

    function Get-EdtWtBuildLoadFiles {
        [OutputType([string[]])]
        param(
            [Parameter(Mandatory)][string]$Psm1Path
        )

        $content = [IO.File]::ReadAllText($Psm1Path, [System.Text.Encoding]::UTF8)
        if ($content -notmatch '(?s)#\s*<build:files>(.*?)#\s*</build:files>') {
            return @()
        }
        $blockAst = [System.Management.Automation.Language.Parser]::ParseInput($Matches[1], [ref]$null, [ref]$null)
        $assignments = @($blockAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -in @('script:EdtWtLoadFiles', 'EdtWtLoadFiles')
        }, $true))
        if ($assignments.Count -eq 0) {
            return @()
        }
        $strings = @($assignments[0].Right.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.StringConstantExpressionAst]
        }, $true))
        return @($strings | ForEach-Object { $_.Value })
    }

    $script:LayerFiles = Get-EdtWtLayoutLayerFiles
}

Describe 'Контракт манифеста и экспорта' {
    It 'манифест проходит Test-ModuleManifest и метаданные публикации корректны' {
        $psd1 = $env:EDT_TEST_MODULE ? $env:EDT_TEST_MODULE : (Join-Path $script:SrcRoot 'EdtWorktree.psd1')
        { Test-ModuleManifest -Path $psd1 -ErrorAction Stop | Out-Null } | Should -Not -Throw
        $m = Import-PowerShellDataFile -LiteralPath $psd1
        $m.CompatiblePSEditions | Should -Be @('Core')
        $m.PrivateData.PSData.ProjectUri | Should -Be 'https://github.com/gidragir/edt-worktree'
        $m.PrivateData.PSData.LicenseUri | Should -Be 'https://github.com/gidragir/edt-worktree/blob/main/LICENSE'
        $m.PrivateData.PSData.ReleaseNotes | Should -Match 'CHANGELOG.md'
        $m.PrivateData.PSData.Tags | Should -Contain 'Windows'
        $m.PrivateData.PSData.Tags | Should -Contain 'PSEdition_Core'
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'LICENSE') -PathType Leaf | Should -BeTrue
    }

    It 'версия модуля 5.0.0 и PowerShellVersion 7.4' {
        $psd1 = $env:EDT_TEST_MODULE ? $env:EDT_TEST_MODULE : (Join-Path $script:SrcRoot 'EdtWorktree.psd1')
        $m = Import-PowerShellDataFile -LiteralPath $psd1
        [string]$m.ModuleVersion | Should -Be '5.0.0'
        [string]$m.PowerShellVersion | Should -Be '7.4'
    }

    It 'FunctionsToExport содержит строго Invoke-EdtCommand' {
        $psd1 = $env:EDT_TEST_MODULE ? $env:EDT_TEST_MODULE : (Join-Path $script:SrcRoot 'EdtWorktree.psd1')
        $m = Import-PowerShellDataFile -LiteralPath $psd1
        @($m.FunctionsToExport) | Should -Be @('Invoke-EdtCommand')
        @($m.CmdletsToExport).Count | Should -Be 0
        @($m.VariablesToExport).Count | Should -Be 0
    }

    It 'AliasesToExport содержит строго edt' {
        $psd1 = $env:EDT_TEST_MODULE ? $env:EDT_TEST_MODULE : (Join-Path $script:SrcRoot 'EdtWorktree.psd1')
        $m = Import-PowerShellDataFile -LiteralPath $psd1
        @($m.AliasesToExport) | Should -Be @('edt')
    }

    It 'FormatsToProcess отсутствует или пуст' {
        $psd1 = $env:EDT_TEST_MODULE ? $env:EDT_TEST_MODULE : (Join-Path $script:SrcRoot 'EdtWorktree.psd1')
        $m = Import-PowerShellDataFile -LiteralPath $psd1
        $formatsCount = $m.ContainsKey('FormatsToProcess') ? @($m.FormatsToProcess).Count : 0
        $formatsCount | Should -Be 0
    }
}

Describe 'Раскладка файлов и порядок загрузки' {
    It 'все файлы из # <build:files> в EdtWorktree.psm1 существуют и покрывают слои модуля' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $psm1 = Join-Path $script:SrcRoot 'EdtWorktree.psm1'
        $loadFiles = @(Get-EdtWtBuildLoadFiles -Psm1Path $psm1)
        $loadFiles.Count | Should -BeGreaterThan 0

        $missing = [System.Collections.Generic.List[string]]::new()
        $loadSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($rel in $loadFiles) {
            $normalized = $rel -replace '/', '\'
            $null = $loadSet.Add($normalized)
            $full = Join-Path $script:SrcRoot $normalized
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
                $missing.Add("отсутствует на диске: $rel")
            }
        }
        foreach ($f in $script:LayerFiles) {
            if (-not $loadSet.Contains($f.RelPath)) {
                $missing.Add("не указан в # <build:files>: $($f.RelPath)")
            }
        }
        ($missing -join "`n") | Should -BeNullOrEmpty
    }

    It 'устаревшие Private/, Completers/ и EdtWorktree.format.ps1xml отсутствуют' -Skip:([bool]$env:EDT_TEST_MODULE) {
        Test-Path -LiteralPath (Join-Path $script:SrcRoot 'Private') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:SrcRoot 'Completers') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:SrcRoot 'EdtWorktree.format.ps1xml') | Should -BeFalse
    }

    It 'Public/ содержит только Invoke-EdtCommand.ps1' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $publicDir = Join-Path $script:SrcRoot 'Public'
        Test-Path -LiteralPath $publicDir -PathType Container | Should -BeTrue
        $subDirs = @(Get-ChildItem -LiteralPath $publicDir -Directory)
        $subDirs.Count | Should -Be 0
        $publicFiles = @(Get-ChildItem -LiteralPath $publicDir -File | Select-Object -ExpandProperty Name)
        $publicFiles | Should -Be @('Invoke-EdtCommand.ps1')
    }

    It 'все файлы в Classes/, Services/, Commands/, Cli/, Public/ не содержат синтаксических ошибок' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $script:LayerFiles.Count | Should -BeGreaterThan 0
        $errors = [System.Collections.Generic.List[string]]::new()
        foreach ($f in $script:LayerFiles) {
            foreach ($err in $f.ParseErrors) {
                $errors.Add("$($f.RelPath):$($err.Extent.StartLineNumber): $($err.Message)")
            }
        }
        ($errors -join "`n") | Should -BeNullOrEmpty
    }

    It 'во всём модуле нет дублирующихся имён функций' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $seen = @{}
        $dups = [System.Collections.Generic.List[string]]::new()
        foreach ($f in $script:LayerFiles) {
            foreach ($fn in (Get-EdtWtTopLevelFunctions -Ast $f.Ast)) {
                if ($seen.ContainsKey($fn.Name)) {
                    $dups.Add("$($fn.Name): $($seen[$fn.Name]) и $($f.RelPath)")
                } else {
                    $seen[$fn.Name] = $f.RelPath
                }
            }
        }
        ($dups -join "`n") | Should -BeNullOrEmpty
    }
}

Describe 'Кодировка, Set-StrictMode и чистота верхнего уровня' {
    It 'все .ps1/.psm1 с не-ASCII символами под src/EdtWorktree/ имеют UTF-8 BOM' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $files = @(Get-ChildItem -LiteralPath $script:SrcRoot -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1' })
        $missingBom = [System.Collections.Generic.List[string]]::new()
        foreach ($file in $files) {
            $bytes = [IO.File]::ReadAllBytes($file.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            if ($hasBom) { continue }
            $hasNonAscii = $false
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -ge 0x80) {
                    $hasNonAscii = $true
                    break
                }
            }
            if ($hasNonAscii) {
                $missingBom.Add([IO.Path]::GetRelativePath($script:SrcRoot, $file.FullName))
            }
        }
        ($missingBom -join "`n") | Should -BeNullOrEmpty
    }

    It 'Set-StrictMode присутствует только в EdtWorktree.psm1 и точках входа, но не в слоях модуля' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $psm1Path = Join-Path $script:SrcRoot 'EdtWorktree.psm1'
        $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$null, [ref]$null)
        $psm1Strict = @($psm1Ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-StrictMode'
        }, $true))
        $psm1Strict.Count | Should -BeGreaterThan 0

        $bad = [System.Collections.Generic.List[string]]::new()
        foreach ($f in $script:LayerFiles) {
            $hits = @($f.Ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-StrictMode'
            }, $true))
            if ($hits.Count -gt 0) {
                $bad.Add($f.RelPath)
            }
        }
        ($bad -join "`n") | Should -BeNullOrEmpty
    }

    It 'в файлах слоёв нет исполняемых выражений вне функций, классов и перечислений' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $bad = [System.Collections.Generic.List[string]]::new()
        foreach ($f in $script:LayerFiles) {
            if ($null -ne $f.Ast.ParamBlock) { $bad.Add("$($f.RelPath): найден блок param()") }
            if ($null -ne $f.Ast.DynamicParamBlock) { $bad.Add("$($f.RelPath): найден блок dynamicparam") }
            if ($null -ne $f.Ast.BeginBlock) { $bad.Add("$($f.RelPath): найден блок begin") }
            if ($null -ne $f.Ast.ProcessBlock) { $bad.Add("$($f.RelPath): найден блок process") }
            if ($f.Ast.EndBlock) {
                foreach ($stmt in $f.Ast.EndBlock.Statements) {
                    if ($stmt -isnot [System.Management.Automation.Language.FunctionDefinitionAst] -and
                        $stmt -isnot [System.Management.Automation.Language.TypeDefinitionAst]) {
                        $bad.Add("$($f.RelPath):$($stmt.Extent.StartLineNumber): $($stmt.GetType().Name)")
                    }
                }
            }
        }
        ($bad -join "`n") | Should -BeNullOrEmpty
    }
}

Describe 'Строгий DAG слоёв (AST)' {
    It 'функции вызывают только функции своего или более низкого слоя' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $unknownLayers = [System.Collections.Generic.List[string]]::new()
        $funcIndex = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($f in $script:LayerFiles) {
            if ($null -eq $f.Rank) {
                $unknownLayers.Add("$($f.RelPath) (слой '$($f.Layer)')")
                continue
            }
            foreach ($fn in (Get-EdtWtTopLevelFunctions -Ast $f.Ast)) {
                $funcIndex[$fn.Name] = [PSCustomObject]@{
                    Name    = $fn.Name
                    RelPath = $f.RelPath
                    Layer   = $f.Layer
                    Rank    = [int]$f.Rank
                }
            }
        }
        ($unknownLayers -join "`n") | Should -BeNullOrEmpty

        $violations = [System.Collections.Generic.List[string]]::new()
        foreach ($f in $script:LayerFiles) {
            $callerRank = [int]$f.Rank
            $cmds = @($f.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            foreach ($cmd in $cmds) {
                $calleeName = $cmd.GetCommandName()
                if (-not $calleeName -or -not $funcIndex.ContainsKey($calleeName)) { continue }
                $callee = $funcIndex[$calleeName]
                if ($callee.Rank -gt $callerRank) {
                    $callerFn = Get-EdtWtEnclosingFunctionName -Node $cmd
                    $violations.Add(
                        "$callerFn ($($f.RelPath), $($f.Layer)[$callerRank]) -> $($callee.Name) ($($callee.RelPath), $($callee.Layer)[$($callee.Rank)]) [строка $($cmd.Extent.StartLineNumber)]"
                    )
                }
            }
        }
        ($violations -join "`n") | Should -BeNullOrEmpty
    }
}

Describe 'Единственные владельцы внешних команд (AST)' {
    It 'прямой вызов git допускается только внутри Invoke-EdtWtGit (Services/Git.ps1)' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $psm1Path = Join-Path $script:SrcRoot 'EdtWorktree.psm1'
        $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$null, [ref]$null)
        $targets = @($script:LayerFiles) + @([PSCustomObject]@{ RelPath = 'EdtWorktree.psm1'; Ast = $psm1Ast })

        $violations = [System.Collections.Generic.List[string]]::new()
        $ownerFound = $false
        foreach ($item in $targets) {
            $cmds = @($item.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            foreach ($cmd in $cmds) {
                $name = $cmd.GetCommandName()
                if ($name -and $name -imatch '^(?:.*[/\\])?git(?:\.exe)?$') {
                    $fnName = Get-EdtWtEnclosingFunctionName -Node $cmd
                    if ($item.RelPath -eq 'Services\Git.ps1' -and $fnName -eq 'Invoke-EdtWtGit') {
                        $ownerFound = $true
                    } else {
                        $violations.Add("$($item.RelPath):$($cmd.Extent.StartLineNumber) в $fnName -> $name")
                    }
                }
            }
        }
        $ownerFound | Should -BeTrue
        ($violations -join "`n") | Should -BeNullOrEmpty
    }

    It 'прямой вызов robocopy допускается только внутри Invoke-EdtWtRobocopy (Services/Common.ps1)' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $psm1Path = Join-Path $script:SrcRoot 'EdtWorktree.psm1'
        $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$null, [ref]$null)
        $targets = @($script:LayerFiles) + @([PSCustomObject]@{ RelPath = 'EdtWorktree.psm1'; Ast = $psm1Ast })

        $violations = [System.Collections.Generic.List[string]]::new()
        $ownerFound = $false
        foreach ($item in $targets) {
            $cmds = @($item.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            foreach ($cmd in $cmds) {
                $name = $cmd.GetCommandName()
                if ($name -and $name -imatch '^(?:.*[/\\])?robocopy(?:\.exe)?$') {
                    $fnName = Get-EdtWtEnclosingFunctionName -Node $cmd
                    if ($item.RelPath -eq 'Services\Common.ps1' -and $fnName -eq 'Invoke-EdtWtRobocopy') {
                        $ownerFound = $true
                    } else {
                        $violations.Add("$($item.RelPath):$($cmd.Extent.StartLineNumber) в $fnName -> $name")
                    }
                }
            }
        }
        $ownerFound | Should -BeTrue
        ($violations -join "`n") | Should -BeNullOrEmpty
    }

    It 'прямой запуск 1cedt.exe (Start-Process) допускается только внутри Start-EdtWtGui (Services/Edt.ps1)' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $psm1Path = Join-Path $script:SrcRoot 'EdtWorktree.psm1'
        $psm1Ast = [System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$null, [ref]$null)
        $targets = @($script:LayerFiles) + @([PSCustomObject]@{ RelPath = 'EdtWorktree.psm1'; Ast = $psm1Ast })

        $violations = [System.Collections.Generic.List[string]]::new()
        $ownerFound = $false
        foreach ($item in $targets) {
            $cmds = @($item.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
            foreach ($cmd in $cmds) {
                $name = $cmd.GetCommandName()
                if (-not $name) { continue }
                $fnName = Get-EdtWtEnclosingFunctionName -Node $cmd
                $isOwner = ($item.RelPath -eq 'Services\Edt.ps1' -and $fnName -eq 'Start-EdtWtGui')

                if ($name -imatch '^(?:.*[/\\])?1cedt(?:\.exe)?$') {
                    if ($isOwner) {
                        $ownerFound = $true
                    } else {
                        $violations.Add("$($item.RelPath):$($cmd.Extent.StartLineNumber) в $fnName -> прямой вызов $name")
                    }
                    continue
                }

                if ($name -iin @('Start-Process', 'start', 'saps')) {
                    if ($isOwner) {
                        $ownerFound = $true
                    } else {
                        $argHit = $false
                        foreach ($elem in ($cmd.CommandElements | Select-Object -Skip 1)) {
                            $refs = @($elem.FindAll({
                                param($n)
                                $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
                                $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -or
                                $n -is [System.Management.Automation.Language.VariableExpressionAst]
                            }, $true))
                            foreach ($refNode in $refs) {
                                if ($refNode.Extent.Text -imatch '1cedt') {
                                    $argHit = $true
                                    break
                                }
                            }
                            if ($argHit) { break }
                        }
                        if ($argHit) {
                            $violations.Add("$($item.RelPath):$($cmd.Extent.StartLineNumber) в $fnName -> Start-Process с 1cedt")
                        }
                    }
                }
            }
        }
        $ownerFound | Should -BeTrue
        ($violations -join "`n") | Should -BeNullOrEmpty
    }
}

Describe 'Детектор мёртвых внутренних функций (AST)' {
    It 'все внутренние функции в Services/, Commands/, Cli/ используются или явно освобождены' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $internalDirs = @('Services', 'Commands', 'Cli')
        $defined = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($f in $script:LayerFiles) {
            if ($f.Directory -notin $internalDirs) { continue }
            foreach ($fn in (Get-EdtWtTopLevelFunctions -Ast $f.Ast)) {
                $defined[$fn.Name] = [PSCustomObject]@{
                    Name    = $fn.Name
                    RelPath = $f.RelPath
                }
            }
        }

        $exempt = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $null = $exempt.Add('Register-EdtWtCompleters')
        $null = $exempt.Add('Invoke-EdtCommand')

        $cmdTableFile = $script:LayerFiles | Where-Object { $_.RelPath -eq 'Cli\CommandTable.ps1' } | Select-Object -First 1
        if ($cmdTableFile) {
            $tableStrings = @($cmdTableFile.Ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.StringConstantExpressionAst]
            }, $true))
            foreach ($s in $tableStrings) {
                $null = $exempt.Add($s.Value)
            }
        }

        $scanAsts = [System.Collections.Generic.List[object]]::new()
        foreach ($f in $script:LayerFiles) {
            $scanAsts.Add($f.Ast)
        }
        foreach ($extraRel in @('EdtWorktree.psm1', 'bin\edt.ps1', 'bin\shim\edt.ps1')) {
            $extraPath = Join-Path $script:SrcRoot $extraRel
            if (Test-Path -LiteralPath $extraPath -PathType Leaf) {
                $scanAsts.Add([System.Management.Automation.Language.Parser]::ParseFile($extraPath, [ref]$null, [ref]$null))
            }
        }

        $referenced = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ast in $scanAsts) {
            foreach ($cmd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                $cmdName = $cmd.GetCommandName()
                if (-not $cmdName -or -not $defined.ContainsKey($cmdName)) { continue }
                $ownerFn = Get-EdtWtEnclosingFunctionName -Node $cmd
                if ($ownerFn -ine $cmdName) {
                    $null = $referenced.Add($cmdName)
                }
            }
            foreach ($str in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)) {
                if (-not $defined.ContainsKey($str.Value)) { continue }
                $ownerFn = Get-EdtWtEnclosingFunctionName -Node $str
                if ($ownerFn -ine $str.Value) {
                    $null = $referenced.Add($str.Value)
                }
            }
        }

        $dead = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in ($defined.Values | Sort-Object -Property RelPath, Name)) {
            if ($exempt.Contains($entry.Name)) { continue }
            if (-not $referenced.Contains($entry.Name)) {
                $dead.Add("$($entry.Name) ($($entry.RelPath))")
            }
        }
        ($dead -join "`n") | Should -BeNullOrEmpty
    }
}

Describe 'Отсутствие устаревших ссылок' {
    It 'в src/EdtWorktree/ нет ссылок на удалённые символы v4' -Skip:([bool]$env:EDT_TEST_MODULE) {
        $legacyPattern = '\b(_reference_preprod|EDT_LEGACY_CONFIG_PATH|ConvertFrom-EdtWtV2Config|Invoke-EdtWtConfigMigration|Test-EdtWtLegacyClone|Get-EdtWtProperty|Split-EdtWtArguments)\b'
        $files = @(Get-ChildItem -LiteralPath $script:SrcRoot -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.cmd' })
        $hits = [System.Collections.Generic.List[string]]::new()
        foreach ($hit in ($files | Select-String -Pattern $legacyPattern)) {
            $rel = [IO.Path]::GetRelativePath($script:SrcRoot, $hit.Path)
            $hits.Add("${rel}:$($hit.LineNumber): $($hit.Line.Trim())")
        }
        ($hits -join "`n") | Should -BeNullOrEmpty
    }
}
