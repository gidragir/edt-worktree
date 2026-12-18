BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

BeforeAll {
    Import-Module (Get-EdtWtTestModulePath) -Force

    # Файл .location Eclipse: 16 байт заголовка, writeUTF (2 байта длины + UTF-8),
    # затем неизменяемый хвост. Хвост в тестах проверяется побайтово: именно его
    # повреждение делает рабочую область нечитаемой для IDE.
    function New-TestLocationFile {
        # Тестовая фикстура во временном каталоге.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
        param([string]$Path, [string]$Uri)

        $head = [byte[]](1..16)
        $tail = [byte[]](40, 41, 42, 43)
        $body = [System.Text.Encoding]::UTF8.GetBytes($Uri)
        $hi = [byte](($body.Length -shr 8) -band 0xFF)
        $lo = [byte]($body.Length -band 0xFF)
        $len = [byte[]]@($hi, $lo)

        $bytes = [byte[]]($head + $len + $body + $tail)
        [System.IO.File]::WriteAllBytes($Path, $bytes)
        return $tail
    }

    $script:InModule = {
        param($ScriptBlock, $Arguments)
        & (Get-Module EdtWorktree) $ScriptBlock @Arguments
    }
}

Describe 'Чтение и перезапись .location' {
    BeforeEach {
        $script:File = Join-Path ([System.IO.Path]::GetTempPath()) ("loc_" + [guid]::NewGuid().ToString('N') + ".bin")
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:File) { Remove-Item -LiteralPath $script:File -Force }
    }

    It 'читает записанный URI' {
        $uri = 'URI//file:/D:/projects/worktree/proj/feature-X/src/cf'
        New-TestLocationFile -Path $script:File -Uri $uri | Out-Null

        $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        $parsed.Value | Should -Be $uri
        $parsed.Offset | Should -Be 18
    }

    It 'сохраняет заголовок и хвост при замене пути' {
        $old = 'URI//file:/D:/projects/worktree/proj/pre-prod/src/cf'
        $new = 'URI//file:/D:/projects/worktree/proj/feature-TASK-123/src/cf'
        $tail = New-TestLocationFile -Path $script:File -Uri $old

        $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        & (Get-Module EdtWorktree) { param($f, $p, $v) Set-EdtWtLocationUri -LocationFile $f -Parsed $p -NewValue $v } $script:File $parsed $new

        $bytes = [System.IO.File]::ReadAllBytes($script:File)
        $bytes[0..15] | Should -Be @(1..16)
        $bytes[($bytes.Length - 4)..($bytes.Length - 1)] | Should -Be $tail

        $again = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        $again.Value | Should -Be $new
    }

    It 'корректно пишет длину при удлинении пути' {
        # Длина хранится двумя байтами: ошибка старшего байта проявляется только
        # на путях длиннее 255 символов.
        $old = 'URI//file:/D:/x'
        $new = 'URI//file:/D:/' + ('a' * 300)
        New-TestLocationFile -Path $script:File -Uri $old | Out-Null

        $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        & (Get-Module EdtWorktree) { param($f, $p, $v) Set-EdtWtLocationUri -LocationFile $f -Parsed $p -NewValue $v } $script:File $parsed $new

        $again = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        $again.Value | Should -Be $new
        $again.Length | Should -Be $new.Length
    }

    It 'возвращает $null на слишком коротком файле' {
        [System.IO.File]::WriteAllBytes($script:File, [byte[]](1, 2, 3))
        $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $script:File
        $parsed | Should -BeNullOrEmpty
    }

    It 'экранирует пробелы и сохраняет кириллицу в ConvertTo-EdtWtEclipseLocationUri' {
        $path = 'D:\projects\worktree\Проект с пробелами\demo-app-TASK-2126\src\cf'
        $expected = 'URI//file:/D:/projects/worktree/Проект%20с%20пробелами/demo-app-TASK-2126/src/cf'
        $actual = & (Get-Module EdtWorktree) { param($p) ConvertTo-EdtWtEclipseLocationUri -Path $p } $path
        $actual | Should -Be $expected
    }

    It 'экранирует спецсимволы URI и оставляет кириллицу' {
        $path = 'D:\Проекты\C# 50%\[x]'
        $actual = & (Get-Module EdtWorktree) { param($p) ConvertTo-EdtWtEclipseLocationUri -Path $p } $path
        $actual | Should -Be 'URI//file:/D:/Проекты/C%23%2050%25/%5Bx%5D'
    }

    It 'экранирует весь набор зарезервированных символов' {
        $path = 'D:\a{b}^c`d"e<f>g|h'
        $actual = & (Get-Module EdtWorktree) { param($p) ConvertTo-EdtWtEclipseLocationUri -Path $p } $path
        $actual | Should -Be 'URI//file:/D:/a%7Bb%7D%5Ec%60d%22e%3Cf%3Eg%7Ch'
    }

    It 'round-trip To/From сохраняет путь' {
        $path = 'D:\a b\#\%\{}'
        $actual = & (Get-Module EdtWorktree) {
            param($p)
            ConvertFrom-EdtWtEclipseLocationUri -UriValue (ConvertTo-EdtWtEclipseLocationUri -Path $p)
        } $path
        $actual | Should -Be $path
    }

    It 'перепривязка работает для worktree с [ ] в пути' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('loc_' + [guid]::NewGuid().ToString('N'))
        $tempWs = Join-Path $base 'ws'
        $refWs = Join-Path $base 'ref'
        $tempWt = Join-Path $base 'wt [1] x'
        $projDir = Join-Path $tempWs '.metadata\.plugins\org.eclipse.core.resources\.projects\cf'
        $wtCfDir = Join-Path $tempWt 'src\cf'
        New-Item -ItemType Directory -Path $projDir -Force | Out-Null
        New-Item -ItemType Directory -Path $wtCfDir -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $wtCfDir '.project') -Force | Out-Null
        $locFile = Join-Path $projDir '.location'
        # Старая привязка на другой worktree: поиск хвоста должен найти src\cf в текущем
        New-TestLocationFile -Path $locFile -Uri 'URI//file:/D:/old/pre-prod/src/cf' | Out-Null
        try {
            $repaired = & (Get-Module EdtWorktree) {
                param($ws, $wt, $ref)
                Repair-EdtWtWorkspaceLocations -WorkspaceDir $ws -WorktreePath $wt -ReferenceWsDir $ref
            } $tempWs $tempWt $refWs
            $repaired | Should -Contain 'cf'
            $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $locFile
            $parsed.Value | Should -Match '%5B1%5D'
            $parsed.Value | Should -Not -Match '[\[\] ]'

            # Повторный запуск: путь верный и URI валиден, перепривязки нет
            $again = & (Get-Module EdtWorktree) {
                param($ws, $wt, $ref)
                Repair-EdtWtWorkspaceLocations -WorkspaceDir $ws -WorktreePath $wt -ReferenceWsDir $ref
            } $tempWs $tempWt $refWs
            @($again).Count | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'перепривязка проекта на другой каталог оставляет файл привязки EGit' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('loc_' + [guid]::NewGuid().ToString('N'))
        $tempWs = Join-Path $base 'ws'
        $tempWt = Join-Path $base 'wt'
        $projDir = Join-Path $tempWs '.metadata\.plugins\org.eclipse.core.resources\.projects\cf'
        $egit = Join-Path $projDir 'org.eclipse.egit.core'
        New-Item -ItemType Directory -Path $egit -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $egit 'GitProjectData.properties') -Value '.gitdir=../../.git'
        New-Item -ItemType Directory -Path (Join-Path $tempWt 'src\cf') -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $tempWt 'src\cf\.project') -Force | Out-Null
        New-TestLocationFile -Path (Join-Path $projDir '.location') -Uri 'URI//file:/D:/old/clone/src/cf' | Out-Null
        try {
            & (Get-Module EdtWorktree) {
                param($ws, $wt, $ref)
                Repair-EdtWtWorkspaceLocations -WorkspaceDir $ws -WorktreePath $wt -ReferenceWsDir $ref
            } $tempWs $tempWt (Join-Path $base 'ref') 6>$null | Out-Null
            # Без файла EGit бросает NoSuchFileException на каждую отрисовку дерева;
            # с файлом он один раз видит, что .git не каталог, и сам снимает привязку.
            Test-Path -LiteralPath (Join-Path $egit 'GitProjectData.properties') | Should -BeTrue
        } finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'исправление только экранирования не трогает привязку EGit' {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('loc_' + [guid]::NewGuid().ToString('N'))
        $tempWs = Join-Path $base 'ws'
        $tempWt = Join-Path $base 'wt x'
        $projDir = Join-Path $tempWs '.metadata\.plugins\org.eclipse.core.resources\.projects\cf'
        $egit = Join-Path $projDir 'org.eclipse.egit.core'
        New-Item -ItemType Directory -Path $egit -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tempWt 'src\cf') -Force | Out-Null
        New-TestLocationFile -Path (Join-Path $projDir '.location') -Uri "URI//file:/$((Join-Path $tempWt 'src\cf') -replace '\\', '/')" | Out-Null
        try {
            & (Get-Module EdtWorktree) {
                param($ws, $wt, $ref)
                Repair-EdtWtWorkspaceLocations -WorkspaceDir $ws -WorktreePath $wt -ReferenceWsDir $ref
            } $tempWs $tempWt (Join-Path $base 'ref') 6>$null | Out-Null
            Test-Path -LiteralPath $egit | Should -BeTrue
        } finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'декодирует URI с экранированными пробелами и кириллицей в ConvertFrom-EdtWtEclipseLocationUri' {
        $uri = 'URI//file:/D:/projects/worktree/Проект%20с%20пробелами/demo-app-TASK-2126/src/cf'
        $expected = 'D:\projects\worktree\Проект с пробелами\demo-app-TASK-2126\src\cf'
        $actual = & (Get-Module EdtWorktree) { param($u) ConvertFrom-EdtWtEclipseLocationUri -UriValue $u } $uri
        $actual | Should -Be $expected
    }

    It 'декодирует URI с percent-encoded кириллицей в ConvertFrom-EdtWtEclipseLocationUri' {
        $uri = 'URI//file:/D:/projects/worktree/%D0%9F%D1%80%D0%BE%D0%B5%D0%BA%D1%82%20%D1%81%20%D0%BF%D1%80%D0%BE%D0%B1%D0%B5%D0%BB%D0%B0%D0%BC%D0%B8/src/cf'
        $expected = 'D:\projects\worktree\Проект с пробелами\src\cf'
        $actual = & (Get-Module EdtWorktree) { param($u) ConvertFrom-EdtWtEclipseLocationUri -UriValue $u } $uri
        $actual | Should -Be $expected
    }

    It 'исправляет неэкранированные пробелы в .location через Repair-EdtWtWorkspaceLocations' {
        $tempWs = Join-Path ([System.IO.Path]::GetTempPath()) ('ws_' + [guid]::NewGuid().ToString('N'))
        $tempWt = Join-Path ([System.IO.Path]::GetTempPath()) ('wt_' + [guid]::NewGuid().ToString('N') + '\Проект с пробелами\demo-app')
        $refWs = Join-Path ([System.IO.Path]::GetTempPath()) ('ref_' + [guid]::NewGuid().ToString('N'))

        $projDir = Join-Path $tempWs '.metadata\.plugins\org.eclipse.core.resources\.projects\cf'
        $wtCfDir = Join-Path $tempWt 'src\cf'
        New-Item -ItemType Directory -Path $projDir -Force | Out-Null
        New-Item -ItemType Directory -Path $wtCfDir -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $wtCfDir '.project') -Force | Out-Null

        $locFile = Join-Path $projDir '.location'
        # Записываем старый сломанный URI с сырыми пробелами
        $brokenUri = "URI//file:/$($wtCfDir -replace '\\', '/')"
        New-TestLocationFile -Path $locFile -Uri $brokenUri | Out-Null

        try {
            $repaired = & (Get-Module EdtWorktree) {
                param($ws, $wt, $ref)
                Repair-EdtWtWorkspaceLocations -WorkspaceDir $ws -WorktreePath $wt -ReferenceWsDir $ref
            } $tempWs $tempWt $refWs

            $repaired | Should -Contain 'cf'

            $parsed = & (Get-Module EdtWorktree) { param($f) Get-EdtWtLocationUri -LocationFile $f } $locFile
            $parsed.Value | Should -Not -Match ' '
            $parsed.Value | Should -Match '%20'
        } finally {
            Remove-Item -LiteralPath $tempWs -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Split-Path (Split-Path $tempWt)) -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
