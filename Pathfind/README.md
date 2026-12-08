# pathfind

всё в одной папке: модуль навигации и боя для roblox (`PathfindingService`, utility-мозг, knit-remotes игры, визуализация на `Beam`) плюс загрузчик и готовые сборки.

```
Pathfind/
  init.lua              фасад: new / start / stop / goto / бой
  core/
    Config.lua          настройки (motor, perception, nav, brain, combat, visual)
    Util.lua            лучи, миры, мелочи
    Motor.lua           тело: move, прыжки, спринт
    Perception.lua      цели, видимость, hp
    Navigator.lua       путь, вейпоинты, застревания, восстановление
    Brain.lua           выбор поведения (utility)
    Telemetry.lua       fps, dps, отчёт
  visual/
    Visual.lua          пунктирные beams, трейл, аура, фокус
    UI.lua              панель старт/стоп
  adapters/
    Generic.lua         обычные игроки из players
    JJK.lua             info-флаги, sprint, скорость игры
  game/
    Remotes.lua         knit: getservice, re-события, fire с pcall
    Moveset.lua         character.moveset: key, service, tip, готовность
    Combat.lua          m1, скиллы, блок, дэш, чейз
    Domain.lua          workspace.domains: внутри или снаружи, точка выхода
    Agent.lua           блок/уклонение/скиллы/м1 по ситуации

  Pathfind_Executor.lua готовая сборка одним файлом (запускается сразу)
  Pathfind_Module.lua   та же сборка, но модуль (return Pathfind)
  Loader.lua            ищет сборку на github и запускает
  Check.lua             печатает, какие ссылки живые
  ClickToCombat.lua     клик по земле — идёт, по игроку — файтит, пкм — стоп
  ClickToPath.lua       только клик по земле
  Module.lua            пример require из replicatedstorage
  Inline.lua            запуск без http, если текст вставлен руками
```

## заливка на github

в архиве одна папка — `Pathfind`. перетащи её целиком в репозиторий (`Add file` -> `Upload files`), ветка `main`.

после этого работают ссылки:

```
https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Pathfind_Executor.lua
https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Loader.lua
```

проверить: зайди на `https://github.com/Perplexedl/Modules/tree/main/Pathfind` — внутри должны быть видны и `init.lua`, и `Pathfind_Executor.lua`.

## запуск в executor

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Loader.lua"))()
```

или сразу сборку:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Pathfind_Executor.lua"))()
```

после запуска бот лежит в `getgenv().Pathfind` (если executor разрешает запись).

управление по умолчанию — как в примере `ClickToCombat.lua`:

- **пкм по земле** — идёт туда через pathfinding (прыгает и спринтует сам)
- **лкм по игроку** — pvp: цель залочена, бот сближается, блокирует, уклоняется, бьёт и кидает скиллы
- **лкм по земле** — стоп (снимает путь и цель)

```lua
local bot = getgenv().Pathfind
bot:GoTo(Vector3.new(0, 5, 40))   -- идти в точку
bot:AttackPlayer(character)       -- бить конкретного игрока (лок цели)
bot:Halt()                        -- стоп: путь, цель, блок
bot:ClearLock()                   -- только выйти из боя
bot:GetMode()                     -- idle / path / engage
bot:GetLock()                     -- кого держим
bot:Attack()                      -- разовый m1
bot:Block(true)                   -- блок вручную
bot:Dash("Front")                 -- дэш
bot:UseSkill("Lapse Blue")        -- скилл из character.moveset
bot:GetSkills()                   -- список скиллов
bot:InDomain()                    -- стоим ли в куполе
bot:SetVisual(false)              -- выключить линии
```

ходьбу бот не отбирает: управление игрока не отключается, тело двигается только пока есть приказ.

## в studio

папка `Pathfind` копируется в `replicatedstorage` (модуль с `init.lua` внутри),
`ClickToCombat.lua` -> `localscript` в `StarterPlayer.StarterPlayerScripts`.
готовые сборки (`Pathfind_Executor.lua`, `Pathfind_Module.lua`) в студии не нужны.

## бой

работает через remotes игры (knit). если remote не найден — просто ничего не шлём.
в бою агент сначала блокирует/уклоняется, потом кидает готовые скиллы, потом бьёт m1.
если мы внутри `workspace.Domains`, бот сам строит цель на выход и дэшит наружу.

## пересборка

```
python3 tools/build.py       # dist/ + сборки в Pathfind/
python3 tools/run_smoke.py   # тесты на моке roblox api
```
