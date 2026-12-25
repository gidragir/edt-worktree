---
name: releasing-edt-worktree
description: Используй, когда готовится выпуск EdtWorktree - поднять версию, собрать релиз, поставить тег vX.Y.Z, опубликовать в PowerShell Gallery - или когда упал workflow release или checks.
---

# Выпуск EdtWorktree

Тег ставится только на коммит, для которого workflow `checks` в GitHub уже зелёный. Зелёные проверки на своей машине этого не заменяют: в CI у git `core.autocrlf=true`, чистый профиль и свежие версии Pester и анализатора.

Отправка, тег и публикация - только по прямому указанию пользователя. Без него подготовь коммит и отдай команды.

## Подготовка

1. Рабочее дерево чистое, изменения уже закоммичены отдельно от выпуска.
2. Версия по SemVer: изменилось поведение команд или коды возврата - старшая, новая возможность - средняя, исправления - младшая.
3. Версия меняется в трёх местах: `ModuleVersion` в `src/EdtWorktree/EdtWorktree.psd1`, тест версии в `Tests/Contract.Tests.ps1` (название и значение), раздел `## [X.Y.Z] - ГГГГ-ММ-ДД` в `CHANGELOG.md` вместо `[Unreleased]`.
4. Проверки с настройкой git как в CI:

   ```powershell
   $env:GIT_CONFIG_COUNT = '1'; $env:GIT_CONFIG_KEY_0 = 'core.autocrlf'; $env:GIT_CONFIG_VALUE_0 = 'true'
   pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1
   Remove-Item Env:GIT_CONFIG_COUNT, Env:GIT_CONFIG_KEY_0, Env:GIT_CONFIG_VALUE_0
   ```

5. Сборка и проверки над ней:

   ```powershell
   pwsh -NoProfile -File scripts/build.ps1 -Release
   pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1 -SkipAnalyzer -ModulePath out/EdtWorktree/X.Y.Z/EdtWorktree.psd1
   ```

   Над сборкой пропускаются только тесты `Layout`: два на каждый файл функции и ещё три. Другое число пропусков - разберись, почему.
6. Прочитай `out/release-notes.md`: это текст релиза.
7. Коммит `chore(release): X.Y.Z` только с тремя файлами из шага 3.

## Отправка: строго по порядку

1. `git push origin main`, без тега.
2. `gh run list --commit <полный SHA> --workflow checks.yml`: ждать `completed success`. Упало - исправить, снова с шага 1.
3. `git tag vX.Y.Z <SHA>` и `git push origin vX.Y.Z`.
4. `gh run list --workflow release.yml --limit 1`: дождаться успеха, затем проверить `gh release view vX.Y.Z` и `Find-PSResource EdtWorktree`.

## Упал release

Посмотри, дошёл ли он до шага «Публикация в PowerShell Gallery».

| Состояние | Что делать |
|---|---|
| До Gallery не дошёл | Версия свободна. Исправить, дождаться зелёного `checks`, затем с согласия пользователя перенести тег на новый коммит |
| Gallery опубликовала, GitHub Release не создан | Код не менять. Создать Release из той же сборки |
| Опубликовано с ошибкой | Номер занят навсегда. Исправление выходит следующей версией |

## Передача пользователю

Напиши версию, SHA, числа «пройдено / провалено / пропущено» для `src` и `out`, что не проверено (например, работа на настоящем EDT) и команды отправки в порядке выше, вместе с ожиданием `checks` перед тегом.
