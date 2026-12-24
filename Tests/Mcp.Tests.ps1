BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
    $script:Mod = Get-Module EdtWorktree
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Write-EdtWtPropertiesFile и пропуск mcpServerPort в .epf' {
    It 'пишет ключи в Ordinal-порядке с CRLF и Latin1' {
        $file = Join-Path $TestDrive 'prefs\test.prefs'
        & $script:Mod {
            param($p)
            $d = [ordered]@{ 'z' = '1'; 'a' = '2'; 'eclipse.preferences.version' = '1' }
            Write-EdtWtPropertiesFile -Path $p -Values $d
        } $file
        $raw = [IO.File]::ReadAllText($file, [Text.Encoding]::Latin1)
        $raw | Should -Be "a=2`r`neclipse.preferences.version=1`r`nz=1`r`n"
    }

    It 'Import-EdtWtEpf пропускает com.ditrix.edt.mcp.server/mcpServerPort' {
        $ws = Join-Path $TestDrive 'ws-epf'
        $epf = Join-Path $TestDrive 'export.epf'
        $epfContent = @(
            'file_export_version=3.0'
            '/instance/com.ditrix.edt.mcp.server/mcpServerPort=8765'
            '/instance/com.ditrix.edt.mcp.server/someOtherKey=true'
        ) -join "`r`n"
        [IO.File]::WriteAllText($epf, $epfContent, [Text.Encoding]::Latin1)

        $res = & $script:Mod { param($e, $w) Import-EdtWtEpf -EpfPath $e -WorkspaceDir $w } $epf $ws
        $res.Skipped | Should -BeGreaterOrEqual 1

        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        $vals = & $script:Mod { param($p) Read-EdtWtPropertiesFile -Path $p } $prefs
        $vals.Contains('mcpServerPort') | Should -BeFalse
        $vals['someOtherKey'] | Should -Be 'true'
    }
}
