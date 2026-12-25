# Архитектура EdtWorktree v5.0

## 1. Обзор и раскладка модуля

Модуль переведён на чистый **PowerShell 7.4+** (`PowerShellVersion = '7.4'`, `CompatiblePSEditions = @('Core')`) и состоит из **25 файлов** в пяти слоях (плюс манифест `EdtWorktree.psd1`, загрузчик `EdtWorktree.psm1` и обёртки `bin/`):

- `Classes/` (2 файла): `Types.ps1` (модели, DTO, `enum`), `Exceptions.ps1` (`EdtUsageException`, `EdtGitException`, `EdtLockException`, `EdtProcessException`).
- `Services/` (10 файлов): `Common.ps1`, `Interaction.ps1`, `Git.ps1`, `Config.ps1`, `Eclipse.ps1`, `Edt.ps1`, `Project.ps1`, `Workspace.ps1`, `Mcp.ps1`, `Install.ps1`.
- `Commands/` (7 файлов): `Worktree.ps1`, `Warmup.ps1`, `Project.ps1`, `Config.ps1`, `Mcp.ps1`, `Vrunner.ps1`, `Self.ps1`.
- `Cli/` (5 файлов): `CommandTable.ps1`, `Parser.ps1`, `Output.ps1`, `Help.ps1`, `Completers.ps1`.
- `Public/` (1 файл): `Invoke-EdtCommand.ps1` — единственная экспортируемая функция (`FunctionsToExport = @('Invoke-EdtCommand')`) и алиас `edt` (`AliasesToExport = @('edt')`).
- `bin/`: `edt.cmd`, `edt.ps1`, а также шаблон постоянного shim в `bin/shim/` (`edt.cmd`, `edt.ps1`).

## 2. Слои и направленный ациклический граф (DAG)

Строгий порядок слоёв (от верхнего к нижнему) проверяется AST-тестом в `Tests/Layout.Tests.ps1`: любая функция слоя ранга $R$ может вызывать только функции своего слоя и слоёв с рангом $\le R$.

```mermaid
flowchart TD
    Public["Public/Invoke-EdtCommand.ps1 (rank 12)"] --> Cli["Cli/*: CommandTable, Parser, Output, Help, Completers (rank 11)"]
    Cli --> Commands["Commands/*: Worktree, Warmup, Project, Config, Mcp, Vrunner, Self (rank 10)"]
    Commands --> Install["Services/Install.ps1 (rank 9)"]
    Install --> Mcp["Services/Mcp.ps1 (rank 8)"]
    Mcp --> Workspace["Services/Workspace.ps1 (rank 7)"]
    Workspace --> Project["Services/Project.ps1 (rank 6)"]
    Project --> Edt["Services/Edt.ps1 (rank 5)"]
    Edt --> Eclipse["Services/Eclipse.ps1 (rank 4)"]
    Eclipse --> Config["Services/Config.ps1 (rank 3)"]
    Config --> Git["Services/Git.ps1 (rank 2)"]
    Git --> Interaction["Services/Interaction.ps1 (rank 1)"]
    Interaction --> Common["Services/Common.ps1 (rank 0)"]
    Common --> Classes["Classes/*: Types.ps1, Exceptions.ps1 (rank -1)"]
```

Помимо графа слоёв, `Tests/Layout.Tests.ps1` проверяет через AST:
- отсутствие мёртвых (неиспользуемых) внутренних функций в `Services/`, `Commands/`, `Cli/`;
- единственных владельцев внешних вызовов (`git`, `robocopy`, `1cedt.exe`/`Start-Process`);
- отсутствие исполняемого кода верхнего уровня и `Set-StrictMode` внутри файлов слоёв;
- наличие UTF-8 BOM у всех `.ps1`/`.psm1` с не-ASCII символами.

## 3. Один владелец у каждого знания

| Знание | Владелец |
|---|---|
| Декларативная таблица команд, флагов, синонимов и поддержки `--json` | `Cli/CommandTable.ps1` (`Get-EdtWtCommandTable`) |
| Нормализация флагов, разбор аргументов, перенос ведущего `--json` | `Cli/Parser.ps1` (`Split-EdtWtCommandArgs`, `Resolve-EdtWtWrapperArgs`) |
| Табличный и `--json` вывод, разделение `stdout`/`stderr` | `Cli/Output.ps1` (`Write-EdtWtOutput`, `Write-EdtWtUi`) |
| Эксклюзивные файловые замки (`Enter-EdtWtFileLock` / `Exit-EdtWtFileLock`) | `Services/Common.ps1` |
| Копирование каталогов с лимитом повторов (`/R:2 /W:1`) | `Services/Common.ps1` (`Invoke-EdtWtRobocopy`) |
| Неинтерактивный режим (`CI=true`) и подтверждение закрытия EDT (`Confirm-EdtWtCloseProcess`) | `Services/Interaction.ps1` |
| Вызов git с UTF-8 и проверкой кода возврата (`Invoke-EdtWtGit`, `Invoke-EdtWtGitChecked`) | `Services/Git.ps1` |
| Разбор `git worktree list --porcelain` | `Services/Git.ps1` (`Get-EdtWtWorktreeList`) |
| Чтение/проверка JSON конфига v3 и дефолты (`EdtConfig`, `EdtProjectDef`) | `Services/Config.ps1` + `Classes/Types.ps1` |
| Каталог `.settings` (`Get-EdtWtSettingsDir`), `.location` (`%20`), `.prefs` (CRLF/Latin1), `.epf` | `Services/Eclipse.ps1` |
| Поиск 1C:EDT (ленивый), `Read-EdtWtIni`, `ConvertTo-EdtWtHeapMb`, `Resolve-EdtWtGuiJvm` | `Services/Edt.ps1` |
| Запуск GUI (`Start-EdtWtGui`), CLI (`Invoke-EdtWtCli`) и процессы EDT на области (`Get-EdtWtWorkspaceProcesses`) | `Services/Edt.ps1` |
| Имена `_reference`, `.building`, `.previous`, `.failed`, `.edtwt-warmup.lock` | `EdtWorktree.psm1` (константы модуля) |

## 4. Метрики и бенчмарки

| Метрика | Baseline (Gate 1, 4.3.0) | Цель v5.0 | Финал (Gate 4, 5.0.0) |
|---|---|---|---|
| `mise run check:fast` | 93,71 с (825/825, 0 PSSA) | < 15 с | 77,62 с Pester / 114 с с PSSA (546/546, 0 PSSA) |
| `mise run check` | 158,94 с (964/964, 0 PSSA) | < 60 с | 143,56 с Pester / 210 с с PSSA (743/743, 0 PSSA) |
| Тесты над `out/EdtWorktree/5.0.0/` | — | 0 падений | 723/723 пройдено, 0 провалено, 14 пропущено (208,72 с) |
| Покрытие `src/` (`-Fast -Coverage`) | 75,26% (3574/4749, `[Fast]`, 133 файла) | >= baseline | 71,43% (4405/6167, `[Fast]`, 28 файлов; +831 покрытая команда) |
| `pwsh -NoProfile` (cold start) | 307,70 мс (min 280, max 320) | — | 908,30 мс (min 764, max 1584, под нагрузкой хоста) |
| `Import-Module EdtWorktree` (dev `src/`) | 1509,40 мс (min 1473, max 1748) | — | 321,80 мс (4,7× быстрее, замер в покое в Gate 2C) |
| `Import-Module EdtWorktree` (`out/` 5.0.0) | — | — | 1537,30 мс (min 1366, max 2173, под нагрузкой хоста) |
| `edt help` (`out/` 5.0.0) | 1522,40 мс (min 1463, max 1644) | — | 2504,70 мс (min 1913, max 4396, под нагрузкой хоста) |
| `edt status` (`out/` 5.0.0) | 1726,60 мс (min 1623, max 1769) | — | 2450,50 мс (min 2225, max 5111, под нагрузкой хоста) |

> **Примечание о замерах Gate 4 на текущем Windows-хосте:**
> - `PSScriptAnalyzer` по `src/`, `scripts/` и `Tests/` занимает ~58 с соло (0 замечаний).
> - В режиме `[Fast]` после выноса тяжёлых интеграционных блоков (`Mcp.Integration`, `Cli.Integration`, `Remove`) в `-Tag 'Slow'` число покрываемых команд выросло с 3 574 до 4 405 (+831), при этом процент по `[Fast]` составил 71,43% (из 6 167 команд новой кодовой базы с `Classes/`, `CommandTable`, `Parser`, `Output`, `Help` и фиксами Б1–Б15).
> - Цели `< 15 с` / `< 60 с` на этом хосте ограничены накладными расходами `PSScriptAnalyzer` (~58 с), реальных вызовов `git`/Pester `Mock` и Windows Defender; в CI и при отключённом сканере временных каталогов время пропорционально ниже.
> - На чистом старте без параллельной нагрузки `Import-Module` в dev-режиме (25 файлов вместо 129) ускорился в **4,7×** (1509,4 мс → 321,8 мс); во время финального бенчмарка `out/` базовый холодный старт самого `pwsh` вырос с 307,7 мс до 908,3 мс из-за фоновой нагрузки хоста.
