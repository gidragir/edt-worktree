# EdtWorktree (`edt`)

**Параллельная работа с несколькими задачами в 1C:EDT без ожидания переиндексации.**

`edt` связывает каждую git-ветку (worktree) с отдельной рабочей областью 1C:EDT. Вместо того чтобы каждый раз создавать пустой workspace и ждать полную сборку индексов, область клонируется из заранее прогретого **эталона** (`_reference`).

- **Быстрый старт задачи** — рабочая область уже проиндексирована, файлы worktree копируются с сохранением дат.
- **Изоляция задач** — можно одновременно держать открытыми несколько веток одного или разных проектов (в том числе со своими портами EDT-MCP).
- **Чистые репозитории** — в папках проектов модуль ничего не создаёт, вся конфигурация хранится в одном `config.json` у пользователя.

> Справочник шаблонов: [docs/COMMANDS.md](docs/COMMANDS.md) · Архитектура: [docs/architecture.md](docs/architecture.md) · Справка в консоли: `edt help` или `edt help <команда>`

---

## Содержание

- [Что понадобится](#что-понадобится)
- [Установка](#установка)
- [Быстрый старт (4 команды)](#быстрый-старт-4-команды)
- [Пример настройки на реальной машине (обезличенно)](#пример-настройки-на-реальной-машине-обезличенно)
- [Повседневные сценарии](#повседневные-сценарии)
- [Справочник команд](#справочник-команд)
- [Конфигурация (`config.json`)](#конфигурация-configjson)
- [MCP-серверы EDT](#mcp-серверы-edt)
- [Обновление и удаление](#обновление-и-удаление)
- [Решение проблем](#решение-проблем)
- [Для разработчиков модуля](#для-разработчиков-модуля)

---

## Что понадобится

- **Windows 10/11** (права администратора не требуются).
- **PowerShell 7.4+** — `winget install Microsoft.PowerShell`.
- **git** в `PATH` — `winget install Git.Git`.
- **1C:EDT** (`1cedtcli.exe` и `1cedt.exe`).
- **JDK 17+ с поддержкой JavaFX** (для запуска GUI): полная сборка — например, **Azul Zulu FX**, **Axiom JDK Full** или **Liberica Full**. Обычный OpenJDK/Temurin не подойдёт: EDT покажет *«Поддержка JavaFX не установлена»*.
- **OneScript + vrunner** — только если планируете использовать `edt vr`.

---

## Установка

### Способ 1. PowerShell Gallery (рекомендуемый)

В PowerShell 7.4+:

```powershell
Install-PSResource EdtWorktree
edt setup
```

### Способ 2. Одной командой из GitHub Releases

Скачивает zip последнего выпуска, ставит модуль в `Documents\PowerShell\Modules\EdtWorktree\<версия>` и постоянный shim `edt` в `%LOCALAPPDATA%\Programs\EdtWorktree\bin` (добавляя его в `PATH` пользователя), проверяет окружение и запускает `edt setup`:

```powershell
irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1 | iex
```

После установки команда `edt` работает не только в `pwsh`, но и в **cmd, bash, nushell, планировщике задач и CLI-агентах**. Shim сам выбирает наибольшую установленную версию модуля, поэтому `PATH` не меняется при обновлениях. Повторный запуск безопасен и обновляет установку.

<details>
<summary>Другие варианты установки (параметры, из ветки, вручную из ZIP)</summary>

Без автозапуска `edt setup`:

```powershell
& ([scriptblock]::Create((irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1))) -NoSetup
```

Из конкретной ветки (проверка правки до выпуска):

```powershell
& ([scriptblock]::Create((irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1))) -Branch feature/my-fix
```

Доступные ключи установщика: `-ZipPath` (локальный архив), `-Branch` (архив ветки GitHub), `-Dev` (ссылка на клон разработчика), `-NoSetup`, `-NoPath` (не менять `PATH`). Под `irm | iex` те же опции задаются переменными `EDT_INSTALL_ZIP`, `EDT_INSTALL_BRANCH`, `EDT_INSTALL_DEV=1`, `EDT_INSTALL_NOSETUP=1`.

Вручную из [GitHub Releases](https://github.com/gidragir/edt-worktree/releases): скачайте `EdtWorktree.zip` и `install.ps1`, снимите блокировку Windows и запустите установщик:

```powershell
Unblock-File D:\tools\install.ps1, D:\tools\EdtWorktree.zip
pwsh -NoProfile -File D:\tools\install.ps1 -ZipPath D:\tools\EdtWorktree.zip
```

</details>

---

## Быстрый старт (4 команды)

```powershell
edt setup                       # 1. Задать 3 папки, найти 1C:EDT и поставить shim
edt project add my-project      # 2. Выбрать конфигурацию и рабочие расширения из списка
edt warmup my-project           # 3. Подтянуть эталонную ветку и собрать эталон с индексами
edt open my-project TASK-123    # 4. Создать worktree feature/TASK-123, рабочую область и открыть IDE
```

Что происходит при `edt setup`:
1. Запрашивает три каталога:
   - `repos_root` — основные git-клоны проектов (каждый стоит на своей эталонной ветке `ref_branch`);
   - `worktrees_root` — каталоги `git worktree` для задач;
   - `workspaces_root` — рабочие области 1C:EDT и эталоны `_reference`.
2. Ищет установленный 1C:EDT и при желании сразу помогает зарегистрировать все клоны из `repos_root`.
3. Проверяет/обновляет постоянный shim `edt`.

Без интерактива:

```powershell
edt setup -ReposRoot D:\projects\default -WorktreesRoot D:\projects\worktree -WorkspacesRoot D:\workspaces\worktree -NoProjects
```

> Имя проекта = имя папки клона внутри `repos_root`. Эталонная ветка (`ref_branch`) по умолчанию берётся из текущей ветки клона при регистрации. Повторно `edt open` можно вызывать **без аргументов** прямо из каталога worktree.

---

## Пример настройки на реальной машине (обезличенно)

Ниже — живой пример конфигурации рабочего хоста разработчика 1С на Windows (PowerShell 7.6, git 2.56). На машине установлены сразу несколько версий 1C:EDT (`2024.2.6`, `2025.2.6`, `2026.2.2`) и несколько JDK (`axiom-jdk-full-25`, `zulu-17`, `LibericaJDK-11-Full`), ведётся работа над **4 проектами** с разными структурами репозиториев.

### 1. Структура папок на диске

```text
D:\projects\default\                 # repos_root: основные клоны (всегда на pre-prod)
├── erp-main\                        # конфигурация в src/cf + 1 расширение (src/cfe)
├── crm-app\                         # конфигурация в src/cf_edt (без расширений)
├── wms-service\                     # конфигурация в src/cf + 1 расширение (src/cfe)
└── hr-portal\                       # вложенная конфигурация src/cf/MainApp

D:\projects\worktree\                # worktrees_root: git worktree под задачи
├── erp-main\
│   └── feature-TASK-101\
└── wms-service\
    ├── feature-TASK-204\
    └── feature-TASK-209\

D:\workspaces\worktree\              # workspaces_root: области 1C:EDT и эталоны
├── erp-main\
│   ├── _reference\                  # прогретый эталон
│   └── feature-TASK-101\
├── crm-app\
│   └── _reference\
├── wms-service\
│   ├── _reference\
│   ├── feature-TASK-204\            # до 8+ параллельных рабочих областей на проект
│   └── feature-TASK-209\
└── hr-portal\
    └── _reference\
```

### 2. Настройка окружения

Поскольку на хосте стоят три версии EDT, а в `1cedt.ini` не прописан `-vm`, версия EDT, JDK с JavaFX, память и общие настройки IDE (`settings.epf`, экспорт *«Файл → Экспорт → Параметры»*) задаются явно:

```powershell
# Базовые каталоги
edt setup -ReposRoot D:\projects\default -WorktreesRoot D:\projects\worktree -WorkspacesRoot D:\workspaces\worktree -NoProjects

# Закрепить конкретную версию 1C:EDT и JDK с JavaFX
edt config set edt.cli_path "C:/Program Files/1C/1CE/components/1c-edt-2026.2.2+21-x86_64/1cedtcli.exe"
edt config set edt.vm_path  "C:/Program Files/1C/1CE/components/axiom-jdk-full-25.0.4+5-x86_64"

# Память для CLI и GUI
edt config set edt.max_heap 16g
edt config set edt.gui_max_heap 16g

# Дополнительные флаги JVM (ускорение индексации и GC)
edt config set edt.extra_vmargs "-XX:+UseG1GC -DdisableProjectChecks=true -Dg5.dt.core.indexing.parallel=true -Dorg.eclipse.equinox.p2.reconciler.dropins.directory=NONE"

# Переносить настройки IDE (тема, шрифты, редактор BSL) из экспортированного .epf
edt config set edt.prefs_source "$env:APPDATA\EdtWorktree\settings.epf"

# Проверяем, что всё зелёное
edt doctor
```

> **Про `-DdisableFTS=true`:** на некоторых хостах в `edt.extra_vmargs` добавляют `-DdisableFTS=true` для ускорения сборки, но это отключает индекс полнотекстового поиска в эталоне (и в областях, клонированных из него). Если нужен полнотекстовый поиск в EDT — **не** добавляйте этот флаг.

### 3. Регистрация проектов и прогрев эталонов

```powershell
# Проекты с конфигурацией в src/cf и одним рабочим расширением
edt project add erp-main    -RefBranch pre-prod -CfProject src/cf     -Extensions src/cfe
edt project add wms-service -RefBranch pre-prod -CfProject src/cf     -Extensions src/cfe

# Проект без расширений и с нестандартным каталогом конфигурации
edt project add crm-app     -RefBranch pre-prod -CfProject src/cf_edt -Extensions none

# Проект с вложенной папкой конфигурации
edt project add hr-portal   -RefBranch pre-prod -CfProject src/cf/MainApp -Extensions none

# Прогреть все эталоны (можно одной командой — пересоберутся только отставшие)
edt update
```

### 4. Параллельная работа над задачами

```powershell
# Открыть задачу (ветка TASK-101 автоматически станет feature/TASK-101)
edt open erp-main TASK-101

# В другом окне / для другой задачи — своя область и свой порт EDT-MCP
edt open wms-service TASK-204 -McpPort auto -Wait

# Посмотреть все области, PID запущенных IDE и адреса MCP
edt status
edt mcp

# Завершили задачу — удалить область и git worktree
edt remove erp-main TASK-101
```

Итоговый `%APPDATA%\EdtWorktree\config.json` (значения обезличены):

```json
{
  "version": 3,
  "paths": {
    "repos_root": "D:\\projects\\default",
    "worktrees_root": "D:\\projects\\worktree",
    "workspaces_root": "D:\\workspaces\\worktree"
  },
  "edt": {
    "cli_path": "C:/Program Files/1C/1CE/components/1c-edt-2026.2.2+21-x86_64/1cedtcli.exe",
    "gui_path": null,
    "vm_path": "C:/Program Files/1C/1CE/components/axiom-jdk-full-25.0.4+5-x86_64",
    "prefs_source": "C:\\Users\\<user>\\AppData\\Roaming\\EdtWorktree\\settings.epf",
    "max_heap": "16g",
    "gui_max_heap": "16g",
    "extra_vmargs": "-XX:+UseG1GC -DdisableProjectChecks=true -Dorg.eclipse.equinox.p2.reconciler.dropins.directory=NONE -Dg5.dt.core.indexing.parallel=true",
    "timeout_sec": 7200,
    "vrunner_path": null
  },
  "git": { "remote": "origin", "branch_prefix": "feature/" },
  "mcp": { "port_range": "32911-32999" },
  "projects": {
    "erp-main":    { "ref_branch": "pre-prod", "cf_project": "src/cf",         "extensions": ["src/cfe"] },
    "crm-app":     { "ref_branch": "pre-prod", "cf_project": "src/cf_edt",     "extensions": [] },
    "wms-service": { "ref_branch": "pre-prod", "cf_project": "src/cf",         "extensions": ["src/cfe"] },
    "hr-portal":   { "ref_branch": "pre-prod", "cf_project": "src/cf/MainApp", "extensions": [] }
  }
}
```

---

## Повседневные сценарии

### Начать новую задачу
```powershell
edt open erp-main TASK-123        # создаст worktree feature/TASK-123, область и запустит IDE
edt open erp-main bugfix/hotfix   # полное имя ветки (со слэшем) берётся как есть
edt open erp-main TASK-123 -NoGui # подготовить область без запуска GUI
```

### Быстро создать только `git worktree` (без открытия области)
```powershell
edt new erp-main TASK-124                    # создаёт worktree копией клона с датами и выводит путь
edt new erp-main TASK-124 -Base origin/main  # от конкретной базовой ссылки
```
Позже из этого каталога достаточно выполнить `edt open`.

### Работать с расширениями
```powershell
edt add cfe_new                        # подключить расширение к области текущего worktree (IDE перезапустится)
edt project ext erp-main +cfe_new      # включить расширение в эталон на будущее
edt project ext erp-main -cfe_old      # убрать расширение из эталона
```

### Пересоздать область из свежего эталона
```powershell
edt open erp-main TASK-123 -Refresh -WhatIf   # сначала посмотреть план без изменений
edt open erp-main TASK-123 -Refresh           # пересоздать область (порт MCP сохранится)
```

### Завершить задачу и очистить диск
```powershell
edt remove erp-main TASK-123                        # с подтверждением
edt remove erp-main TASK-123 -Yes                   # без вопроса
edt remove erp-main TASK-123 -DiscardChanges -Yes   # если остались несохранённые правки
```

### Запустить `vrunner` в текущем worktree
```powershell
edt vr validate edt            # использует autumn-properties.json и область текущего worktree
edt vr cf load src/cf          # добавляет --increment автоматически
edt vr cf load src/cf -Full    # полная загрузка без --increment
```
Обёртка временно выставляет `VRUNNER_EDT_WORKSPACE`, `VRUNNER_EDT_PATH`, `VRUNNER_EDT_VMARGS`, `VRUNNER_EDT_TIMEOUT` (уже заданные вами переменные не перезаписываются).

### Обновлять эталоны по расписанию (ночью)
```powershell
edt update        # подтянет ref_branch и пересоберёт только отставшие эталоны
edt update -Yes   # для планировщика Windows (см. пример Register-ScheduledTask в docs/COMMANDS.md)
```

---

## Справочник команд

| Команда | Назначение |
|---|---|
| `edt setup` | Мастер настройки: 3 каталога, поиск EDT, регистрация клонов, shim. Ключи: `-ReposRoot`, `-WorktreesRoot`, `-WorkspacesRoot`, `-NoProjects` |
| `edt doctor` | Диагностика окружения, JVM, EDT, shim, портов MCP и проектов с командами исправления (`-Json`) |
| `edt project list` | Список проектов: `ref_branch`, путь к конфигурации, расширения, клон (`-Json`) |
| `edt project add [имя]` | Зарегистрировать клон (без имени — все новые). Ключи: `-Extensions all\|none\|<имена>`, `-RefBranch`, `-CfProject` |
| `edt project ext <проект> [+имя] [-имя]` | Посмотреть или точечно изменить рабочие расширения проекта |
| `edt project set <проект>` | Изменить `-RefBranch`, `-CfProject` или `-McpName` |
| `edt project remove <проект>` | Убрать проект из конфига (файлы на диске не трогаются) |
| `edt warmup [проект]` | Подтянуть `ref_branch` и атомарно пересобрать эталон (`-SkipGit` — без git) |
| `edt open [проект ветка]` | Worktree, рабочая область из эталона и запуск IDE. Ключи: `-NoGui`, `-Refresh`, `-McpPort <порт\|auto>`, `-Wait`, `-Timeout <сек>` |
| `edt new [проект] <ветка>` | Быстро создать только git worktree (копией клона с датами) и вывести путь. Ключ: `-Base <ссылка>` |
| `edt add <расширения>` | Подключить расширения к области текущего worktree (`-NoGui`) |
| `edt remove [проект] [ветка]` | Удалить рабочую область и git worktree (`-DiscardChanges` при правках/недостижимых коммитах) |
| `edt status [проект]` | Открытые рабочие области, блокировки и занявшие их процессы (`-Json`) |
| `edt mcp [list] [проект]` | Порт, URL и состояние MCP-сервера каждой области (`-Json`) |
| `edt mcp sync [-Path <каталог>] [-As <имя>]` | Записать URL MCP-серверов областей этого каталога в `.mcp.json` |
| `edt update [проекты]` | Подтянуть `ref_branch` и пересобрать отставшие эталоны (`-SkipGit` — пересобрать все) |
| `edt vr <аргументы vrunner>` | Запуск vrunner с областью текущего worktree (`-Full` отключает `--increment`) |
| `edt config [get\|path\|set <ключ> <значение>]` | Показать настройки (`get` / алиас `show`, `-Json`), путь к файлу или изменить ключ |
| `edt self-update` | Обновить модуль способом, подходящим текущему виду установки |
| `edt uninstall [-Purge]` | Удалить модуль и shim (`-Purge` — также конфиг и чистый dev-клон) |

**Соглашения CLI:**
- Ключи работают в обоих стилях: `-NoGui`, `--no-gui` (или `--nogui`).
- Изменяющие команды поддерживают `-WhatIf` (`--dry-run`) и `-Yes` (`-y`).
- Глобальный `--json` / `-Json` (можно ставить и до команды: `edt --json status`) выводит в `stdout` чистый JSON, а служебные сообщения уводит в `stderr` для `status`, `mcp`, `project list`, `config`, `doctor`.
- При `CI=true` (или перенаправленном вводе) включается неинтерактивный режим: без `-Yes` подтверждающие команды завершаются ошибкой с подсказкой.
- **Коды возврата** (`bin/edt.ps1`): `0` — успех, `1` — ошибка выполнения (у `doctor` найден `Fail`), `2` — ошибка вызова (неизвестная команда/ключ/аргументы). Для `edt vr` возвращается код `vrunner`.

<details>
<summary>Как устроены ветки, эталоны и быстрое создание worktree</summary>

- **Имена веток:** имя без `/` получает префикс `git.branch_prefix` (`TASK-123` → `feature/TASK-123`). Полное имя (`bugfix/x`) берётся как есть.
- **Порядок поиска ветки:** существующий worktree → локальная ветка → ветка на `git.remote` (с отслеживанием) → новая ветка от `<remote>/<ref_branch>`. При недоступном remote (офлайн) `worktree` создаётся по локальным данным с предупреждением.
- **Пути:**
  - Worktree: `<worktrees_root>\<проект>\<ветка, / заменён на ->`.
  - Область: `<workspaces_root>\<проект>\<ветка, / заменён на ->`.
  - Эталон: `<workspaces_root>\<проект>\_reference`.
- **Атомарный прогрев:** новый эталон собирается в `_reference.building` и заменяет старый только после успешной сборки и проверки всех проектов. Логи сбоя остаются в `_reference.failed`.
- **Метки эталона:**
  - `.edtwt-reference.json` — ветка и коммит эталона (`edt open` предупреждает об отставании, `edt update` пропускает актуальные).
  - `.edtwt-source-times.tsv` — даты файлов, с которых собран эталон; при клонировании `edt open` выравнивает даты совпадающих файлов worktree, чтобы EDT не сверял весь проект заново.
- **Быстрый `edt new` / создание worktree:** `git worktree add --no-checkout` → копирование индекса и отслеживаемых файлов клона с датами через `robocopy` → `update-index -q --refresh` → `git reset --hard` → один запуск хука `post-checkout`. Игнорируемые файлы и незакоммиченные правки клона не копируются, сам клон только читается. Если клон не подходит (assume-unchanged, skip-worktree, конфликт, split index, `core.fsmonitor`, подмодули) — модуль автоматически откатывается на обычную выгрузку git.

</details>

---

## Конфигурация (`config.json`)

Файл один: `%APPDATA%\EdtWorktree\config.json` (путь: `edt config path`, переопределяется переменной `EDT_CONFIG_PATH`). Править руками не обязательно — используйте `edt setup`, `edt project ...` и `edt config set <ключ> <значение>`. Значение `null` сбрасывает ключ на автоопределение/по умолчанию.

| Ключ | Назначение |
|---|---|
| `paths.repos_root` | Каталог основных git-клонов проектов |
| `paths.worktrees_root` | Каталог для `git worktree` веток |
| `paths.workspaces_root` | Каталог рабочих областей EDT и эталонов `_reference` |
| `edt.cli_path` | Путь к `1cedtcli.exe` (`null` — автопоиск самой новой версии) |
| `edt.gui_path` | Путь к `1cedt.exe` (`null` — рядом с `1cedtcli.exe`) |
| `edt.vm_path` | Путь к JDK 17+ с JavaFX или `jvm.dll` (`null` — автовыбор) |
| `edt.prefs_source` | Файл `.epf` (экспорт настроек EDT) **или** рабочая область-донор (переносимые файлы темы, шрифтов, клавиш, редактора BSL) |
| `edt.max_heap` / `edt.gui_max_heap` | Куча JVM для CLI / GUI, например `16g` (`null` — по свободной памяти) |
| `edt.extra_vmargs` | Дополнительные аргументы JVM |
| `edt.timeout_sec` | Таймаут операций `1cedtcli` в секундах (по умолчанию `7200`) |
| `edt.vrunner_path` | Путь к `vrunner` (`null` — из `PATH`) |
| `git.remote` / `git.branch_prefix` | Имя remote (`origin`) и префикс веток (`feature/`) |
| `mcp.port_range` | Диапазон портов для `-McpPort auto` (по умолчанию `32911-32999`) |

Неизвестные ключи в `config.json` сохраняются при перезаписи.

---

## MCP-серверы EDT

Плагин EDT-MCP по умолчанию слушает порт `8765` у каждой области. Чтобы держать несколько областей открытыми одновременно (например, для AI-агентов):

```powershell
edt open erp-main TASK-123 -McpPort auto -Wait   # выделить свободный порт и дождаться ready
edt mcp                                          # показать порты, URL и состояние областей
edt mcp sync                                     # записать адреса в .mcp.json текущего каталога
```

- `-McpPort auto` сохраняет уже назначенный порт области (если он не конфликтует с другой областью или процессом), иначе берёт свободный из `mcp.port_range`. Порт переживает `-Refresh`.
- Менять порт можно только при **закрытой** IDE (EDT перезаписывает настройки области при выходе).
- `-Wait` (предел `-Timeout`, по умолчанию `600` с) ждёт, пока MCP ответит и все проекты станут `ready`. С `-NoGui` несовместим.
- `edt mcp sync` обновляет только `url` серверов областей из `-Path` (по умолчанию текущего каталога) с именем `edt-<проект>` (или `-McpName` / `-As`). Файл `.mcp.json`, отслеживаемый git или содержащий повреждённый JSON, не трогается.
- Токен авторизации EDT-MCP модуль не читает и не выводит.

---

## Обновление и удаление

`edt self-update` и `edt uninstall` сами определяют способ установки:

| Вид | Как установлен | `edt self-update` | `edt uninstall` |
|---|---|---|---|
| **Gallery** | `Install-PSResource EdtWorktree` | `Update-PSResource` / `Update-Module` + перезагрузка | `Uninstall-PSResource` всех версий, shim и `PATH` |
| **Zip** | установщик из GitHub Releases | скачивает свежий `install.ps1` и запускает с `-NoSetup` | удаляет каталог модуля, shim и `PATH` |
| **Dev** | `scripts/install.ps1 -Dev` | `git pull --ff-only` в клоне разработчика | снимает ссылку модуля, shim и `PATH` |

- `edt uninstall -Purge` дополнительно удаляет конфиг (`%APPDATA%\EdtWorktree`) и, для Dev, чистый клон без незакоммиченных правок.
- Клоны проектов, worktree и рабочие области не затрагиваются.

---

## Решение проблем

Сначала запустите **`edt doctor`** — для каждой найденной проблемы он сразу показывает команду исправления.

- **«Поддержка JavaFX не установлена» / IDE не стартует.** Порядок выбора JVM: `edt.vm_path` → `-vm` в `1cedt.ini` → `JAVA_HOME` (если JDK 17+ с JavaFX) → JDK с JavaFX в `Program Files` (Zulu, BellSoft, Axiom, Java) → запуск без `-vm` с предупреждением. Задать явно:
  `edt config set edt.vm_path "C:\Program Files\Zulu\zulu-17\bin\server\jvm.dll"`.
- **EDT не найден** или выбрана не та версия (если установлено несколько):
  `edt config set edt.cli_path "C:\Program Files\1C\1CE\components\<версия>\1cedtcli.exe"`.
- **«порт MCP N» в `edt doctor`.** Один порт записан в нескольких областях — выполните команду исправления из отчёта.
- **«Эталон занят».** Закройте IDE, в которой открыт `_reference`, и повторите `edt warmup`.
- **«Клон стоит на `<x>`, эталон собирается с `<ref>`».** Переключите клон (`git -C <клон> switch <ref>`) или поменяйте `ref_branch`: `edt project set <проект> -RefBranch <ветка>`.
- **«Клон не обновлён, эталон не пересобирается».** В клоне есть правки или расхождение с remote. Исправьте состояние клона либо соберите как есть: `edt warmup <проект> -SkipGit`.
- **«Эталон собран не полностью».** Прежний эталон сохранён; журналы неудачной сборки лежат в `_reference.failed`.
- **«Конфиг повреждён».** Исправьте JSON или удалите `%APPDATA%\EdtWorktree\config.json` и выполните `edt setup`.

---

## Для разработчиков модуля

<details>
<summary>Развёртывание dev-режима, проверки, сборка и выпуск</summary>

- **Dev-установка** (если уже стоит Gallery/Zip — сначала `edt uninstall`):
  ```powershell
  pwsh -NoProfile -File scripts/install.ps1 -Dev
  ```
- **Инструменты** (pinned `Pester` и `PSScriptAnalyzer` в `.tools/Modules`): `mise run setup` (или `pwsh -NoProfile -File scripts/Install-EdtWtDevTools.ps1`). Git-хуки описаны в `lefthook.yml`.
- **Проверки:**
  - `mise run check:fast` — быстрые тесты (без тега `Slow`) + PSScriptAnalyzer;
  - `mise run check` (`scripts/Invoke-EdtWtChecks.ps1`) — полный параллельный прогон Pester 6 и PSScriptAnalyzer;
  - `mise run coverage` — покрытие по `src/EdtWorktree`;
  - `mise run bench` — замер холодного старта.
- **Сборка:** `mise run build` (`scripts/build.ps1`) создаёт `out/EdtWorktree/<версия>/`, `out/EdtWorktree.zip` и `out/install.ps1`. Проверка собранного артефакта:
  `pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1 -SkipAnalyzer -ModulePath out/EdtWorktree/<версия>/EdtWorktree.psd1`.
- **Изоляция тестов:** задавайте `EDT_CONFIG_PATH`, `EDT_MODULES_DIR`, `EDT_SHIM_DIR`, `EDT_PATH_SCOPE=Process` во временном каталоге. Установщик локально не запускайте.
- **Выпуск** делает только CI (`.github/workflows/release.yml`) по тегу `vX.Y.Z`, совпадающему с `ModuleVersion` в `src/EdtWorktree/EdtWorktree.psd1`: проверки → `build.ps1 -Release` → `Publish-PSResource` (нужен секрет `PSGALLERY_API_KEY`, публикация необратима) → GitHub Release.
- Правила кода (PowerShell 7.4+, UTF-8 с BOM, единственные владельцы `git`/`robocopy`/`1cedt.exe`, `.location`): [AGENTS.md](AGENTS.md).
- Архитектура слоёв (`Classes` → `Services` → `Commands` → `Cli` → `Public`) и карта файлов: [docs/architecture.md](docs/architecture.md).

</details>
