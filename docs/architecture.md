# Архитектура EdtWorktree v5.0

> Черновой скелет документа (Волна 1). Схемы и итоговые замеры обновляются на этапах 2 и 4.

## 1. Обзор и слои (DAG)

Целевая раскладка v5.0 — чистый PowerShell 7.4+ со строгим направленным ациклическим графом (DAG) слоёв, проверяемым AST-тестом в `Tests/Layout.Tests.ps1`:

```mermaid
flowchart TD
    Public["Public / Cli"] --> Commands["Commands (Operations)"]
    Commands --> Install["Services/Install.ps1"]
    Commands --> Mcp["Services/Mcp.ps1"]
    Mcp --> Workspace["Services/Workspace.ps1"]
    Workspace --> Project["Services/Project.ps1"]
    Project --> Edt["Services/Edt.ps1"]
    Edt --> Eclipse["Services/Eclipse.ps1"]
    Eclipse --> Config["Services/Config.ps1"]
    Config --> Git["Services/Git.ps1"]
    Git --> Interaction["Services/Interaction.ps1"]
    Interaction --> Common["Services/Common.ps1"]
```

- `Classes/` — доменные модели, перечисления и типизированные исключения (`EdtUsageException`, `EdtGitException`, `EdtLockException`, `EdtProcessException`).
- `Services/` — функции I/O, интеграции и бизнес-логики (мокируемые через Pester `Mock`).
- `Commands/` — оркестрация сценариев (`open`, `new`, `add`, `remove`, `status`, `warmup`, `update`, `project`, `config`, `setup`, `doctor`, `mcp`, `vr`, `self-update`, `uninstall`).
- `Cli/` — декларативная таблица команд (`CommandTable.ps1`), парсер флагов, форматирование вывода (`--json` / таблицы), справка и автодополнение.
- `Public/` — единственная экспортируемая функция `Invoke-EdtCommand` (алиас `edt`).

## 2. Один владелец у каждого знания

| Знание | Владелец |
|---|---|
| Путь к EDT (из конфига или автопоиск, ленивый) | `Services/Edt.ps1` |
| Чтение/проверка JSON конфига и дефолты (`git.remote`, `branch_prefix`, `ref_branch`, `cf_project`) | `Services/Config.ps1` + `EdtConfig` / `EdtProjectDef` |
| Разбор `git worktree list --porcelain` | `Services/Git.ps1` (`Get-EdtWtWorktreeList`) |
| Вызов git с проверкой кода возврата | `Services/Git.ps1` (`Invoke-EdtWtGitChecked` поверх `Invoke-EdtWtGit`) |
| Имена `_reference`, `.building`, `.previous`, `.failed`, замок | `EdtWorktree.psm1` (константы модуля) |
| Каталог `.settings` и чтение/запись `.prefs` (сортировка, CRLF, Latin1) | `Services/Eclipse.ps1` |
| Чтение `1cedt.ini`, `jvm.dll` из `edt.vm_path`, парсинг кучи (`g`/`m`) и памяти | `Services/Edt.ps1` |
| Процессы EDT на рабочей области | `Services/Edt.ps1` (`Get-EdtWtWorkspaceProcesses`) |
| Копирование каталогов с лимитом повторов | `Services/Common.ps1` (`Invoke-EdtWtRobocopy`) |

## 3. Метрики и бенчмарки

| Метрика | Baseline (Gate 1, 4.3.0) | Цель v5.0 | Финал (Gate 4, 5.0.0) |
|---|---|---|---|
| `mise run check:fast` | 93,71 с (825/825, 0 PSSA) | < 15 с | TBD |
| `mise run check` | 158,94 с (964/964, 0 PSSA) | < 60 с | TBD |
| Покрытие `src/` (`mise run coverage`) | 75,26% (3574/4749, `[Fast]`, 133 файла) | >= baseline | TBD |
| `pwsh -NoProfile` (cold start) | 307,70 мс (min 280, max 320) | — | TBD |
| `Import-Module EdtWorktree` | 1509,40 мс (min 1473, max 1748) | — | TBD |
| `edt help` | 1522,40 мс (min 1463, max 1644) | — | TBD |
| `edt status` | 1726,60 мс (min 1623, max 1769) | — | TBD |
