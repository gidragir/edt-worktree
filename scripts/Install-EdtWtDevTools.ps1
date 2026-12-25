#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Устанавливает локальные инструменты разработки (Pester, PSScriptAnalyzer) в .tools/Modules.

.DESCRIPTION
    Читает pinned-версии модулей из scripts/tools.psd1 и сохраняет их в
    <репозиторий>\.tools\Modules без изменения профиля пользователя и
    системного PSModulePath.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$toolsManifest = Join-Path $PSScriptRoot 'tools.psd1'
$modulesDir = Join-Path $repoRoot '.tools\Modules'

$toolsData = Import-PowerShellDataFile -LiteralPath $toolsManifest
if (-not $toolsData.ContainsKey('Modules') -or -not ($toolsData.Modules -is [hashtable])) {
    throw "В $toolsManifest отсутствует таблица Modules."
}

New-Item -ItemType Directory -Path $modulesDir -Force | Out-Null

$hasSavePSResource = [bool](Get-Command -Name 'Save-PSResource' -ErrorAction SilentlyContinue)
if (-not $hasSavePSResource -and -not (Get-Command -Name 'Save-Module' -ErrorAction SilentlyContinue)) {
    throw 'Не найдены ни Save-PSResource, ни Save-Module для загрузки модулей из PSGallery.'
}

foreach ($entry in $toolsData.Modules.GetEnumerator()) {
    $name = [string]$entry.Key
    $version = [string]$entry.Value
    $targetDir = Join-Path (Join-Path $modulesDir $name) $version

    if (Test-Path -LiteralPath $targetDir) {
        Write-Host "  [skip] $name $version (уже в .tools/Modules)" -ForegroundColor DarkGray
        continue
    }

    Write-Host "  [save] $name $version -> .tools/Modules" -ForegroundColor Cyan
    if ($hasSavePSResource) {
        Save-PSResource -Name $name -Version $version -Path $modulesDir -Repository 'PSGallery' -TrustRepository
    } else {
        Save-Module -Name $name -RequiredVersion $version -Path $modulesDir -Repository 'PSGallery' -Force
    }

    if (-not (Test-Path -LiteralPath $targetDir)) {
        throw "Модуль $name версии $version не найден после сохранения в $targetDir."
    }
}

Write-Host '✓ Инструменты разработки готовы' -ForegroundColor Green
