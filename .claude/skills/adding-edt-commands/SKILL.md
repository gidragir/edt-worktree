---
name: adding-edt-commands
description: Используй, когда в EdtWorktree добавляется или меняется подкоманда edt, её ключ, аргумент, вывод, справка или автодополнение.
---

# Подкоманды и ключи edt

Команда готова, когда она проверена так, как её запускает пользователь: через `bin/edt.ps1`, а не только через `Invoke-EdtCommand` в Pester.

## Где прописать

| Место | Что |
|---|---|
| `Public/Invoke-EdtCommand.ps1` | `ValidateSet`, `$allowed`, ветка `switch`, справка в начале файла |
| `bin/edt.ps1` | `$known`; список подкоманд-таблиц, если команда возвращает объекты |
| `Resolve-EdtWtWrapperArgs.ps1` | ключ в `$flags` и `$flagMap` или в `$values` и `$valueMap` |
| `Register-EdtWtCompleters.ps1` | список подкоманд, аргументы; ключ со значением - в `$valueKeys` |
| `Resolve-EdtWtTarget.ps1` | если команда принимает проект или ветку |
| `Show-EdtWtUsage.ps1`, `README.md`, `docs/COMMANDS.md` | описание и пример |
| `CHANGELOG.md`, `[Unreleased]` | что получил пользователь |
| `Tests/` | Dispatcher, Arguments; списки подкоманд в Contract и Docs |

Порядок подкоманд во всех списках одинаковый: его сравнивают тесты.

## Чего тесты не заметят

1. **Вывод для подстановки.** Если результат подставляют в другую команду (`cd (edt ...)`), в stdout должна быть только нужная строка. `bin/edt.ps1` печатает ошибки через `Write-Host`, то есть тоже в stdout. Проверь случай ошибки и скажи о нём в отчёте.
2. **Второй расчёт того же.** Прежде чем писать функцию для пути, умолчания или разбора, найди, где это уже считается. Расчёт внутри другой функции вынеси и переведи на него старое место в той же работе.
3. **BOM.** Он нужен в `.ps1` и `.psm1`, но не в `.md`. После правки: `head -c3 README.md CHANGELOG.md docs/COMMANDS.md | xxd`, байтов `efbb bf` быть не должно.
4. **Имя теста.** Оно обещает ровно то, что проверяется.

## Проверка в песочнице

```powershell
# scratch/path.ps1
$ok = edt path demo T-1
$bad = edt path demo T-404
"успех: код $($ok.Exit); ошибка: код $($bad.Exit), stdout пуст: $(-not $bad.Out)"
```

`pwsh -NoProfile -File .claude/skills/adding-edt-commands/Invoke-EdtSandbox.ps1 scratch/path.ps1`

Прогони успех, ошибку работы (код 1), ошибку вызова (код 2), оба стиля ключа (`-NoGui`, `--no-gui`), а для изменяющих команд ещё `-WhatIf`. Файл сценария потом удали.

1C:EDT в песочнице нет: `open`, `warmup` и `update` дойдут только до его запуска. Дальше проверяй моками в Pester и скажи в отчёте, что осталось проверить на настоящем EDT.
