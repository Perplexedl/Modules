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
    Combo.lua           цепочки по мувсету: 3 m1 -> скилл -> m2, планы на героев
    Remotes.lua         knit: getservice, re-события, fire с pcall
    Moveset.lua         character.moveset: key, service, tip, готовность
    Combat.lua          m1, скиллы, блок, дэш, чейз
    Domain.lua          workspace.domains: внутри или снаружи, точка выхода
    Agent.lua           блок/уклонение/скиллы/м1 по ситуации

  Pathfind_Executor.lua готовая сборка одним файлом (запускается сразу)
  Pathfind_Module.lua   та же сборка, но модуль (return Pathfind)
  Loader.lua            ищет сборку на github и запускает
  Check.lua             печатает, какие ссылки живые
  Diagnose.lua          состояние бота + тест ходьбы
  Diagnostic.lua        полный дамп: сервисы knit, re-события, moveset, info, контроллеры
  ClickToCombat.lua     z — приказ, x — стоп
  ClickToPath.lua       только клик по земле
  Module.lua            пример require из replicatedstorage
  Inline.lua            запуск без http, если текст вставлен руками
```

## 1.11.0 — скиллы попадают, жмутся часто, ответ на «что в тебя летит»

Сверено с реальными механиками JJS (M1-хитбокс 8×8×8 студов со стартапом 0.16–0.23 с,
блок на **F** только в передних 180°, forward-dash ≈25 студов / side-back ≈17.5 студов,
4-й m1 = рэгдолл, блокированный m1 даёт атакующему **двойной endlag**,
`DIRECTION`-варианты скиллов летят по **последнему направлению ввода**, а не по прицелу).

| Почему скиллы не попадали | Что сделано |
| --- | --- |
| каст с 20–22 студов, где хитбокса нет | `Combat:SkillRange`: `Range` из атрибута, иначе по `Tip` (TARGET 12 / DIRECTION 18 / USE AGAIN 9 / HOLD 11), дефолт 13 |
| прицел «доезжал» плавным lerp уже после каста | `Combat:AimSnap`: камера и корпус доворачиваются **мгновенно** перед каждым скиллом, камера держится 0.3 с после |
| `DIRECTION`-скиллы уходили в сторону, куда бот шёл | `Combat:NudgeToward`: шаг в цель на 0.1 с перед кастом (`cfg.directionNudge`) |
| вектор направления умножался на 20 (стрельба в стену) | `SkillArgs` отдаёт единичный вектор; `cfg.directionWorld` — вариант «точка в мире» |
| вызов шёл через remote с угаданными аргументами | сначала **клавиша** (`cfg.skillMethod = "key"`): хитбокс считает сама игра, remote — запасной путь |
| игра молча не принимала скилл | `Combat:RetrySkill`: нет роста `LastUse` за окно → повтор другим способом (до 2 раз), в лог `stats.retried` |

Частота скиллов: `Combo:Pressure` жмёт скиллы по готовности каждые 0.25 с (а не только
в окне после m1), `skillCooldown` 0.12, `skillDelay` 0.06, `skillInterval` 0.15.
Хил/каунтер из свободной ротации исключены (`Combo:Role` / `AllowSkill`), берст — можно.
На средней дистанции сначала каст, потом догон (`distance > reach`).

Ответ на удар врага (hitbox-awareness):

- `Perception:AttackTelegraph` — замах читается по `Info` (`InSkill`, `Counter`, `Hold`), по
  свежести серверного `LastM1`, по `LastM2` и по скорости дэша; возвращает `eta` до удара.
- `Perception:GetIncomingHitbox` — скан (0.08 с) частей рядом по именам `hitbox/slash/wave/…`
  и размеру: «что летит в тебя» видно до попадания.
- Приоритет ответа: **каунтер** (если скилл готов) → **идеальный блок по `eta`** (окно 0.18 с) →
  **блок** (передние 180°) → **дэш**: от дэш-атаки и летящего хитбокса уходим **вбок**, не назад.
- `Agent:TrackBlockPunish` — враг ударил в наш блок → у него двойной endlag, бот открывает окно
  0.55 с и наказывает скиллом/m1.
- Рэгдолл-кансел больше не тратится на отход: `ragdollCancelIntoEnemy` — дэш **в врага** + удар.

Прочее: `Combat:Health`/`WantsHeal` (хил только при hp ≤ 0.45), `UpdateHold` (держим скилл,
только пока игра держит `Hold`), `TrackM1` (нет пулемёта m1), дампер считает попадания:
в итогах строка `скиллы: отправлено N, попало M (%%)` и разбивка по каждому скиллу,
плюс `ПОПАДАНИЕ <цель> <- <скилл>` в таймлайне.

## 1.10.0 — что исправлено по присланному дампу боя

Дамп: бой Yuta против Ryu+Mahito, hp 90 → 1 за 41.7 с при hp цели 54–77.
Главные причины провала видны прямо в логе `FireServer`, и все они закрыты:

| Что было в дампе | Причина | Что сделано |
| --- | --- | --- |
| ~25 `YutaService.Activated(false, nil)` за 0.4 с | атрибут `LastM1` не мешал повтору, пулемёт m1 глушил анимации | жёсткий клиентский лимит `m1HardInterval` (0.16 с) + счётчик неподтверждённых ударов: 3 удара без роста `LastM1` → пауза 0.9 с (`Combat:TrackM1`) |
| удары и скиллы в `IFrame` / `Counter` / `Hold` цели | бот кормил ответку | `Agent:TargetProtected`: под `IFrame` не бьём и ждём, от `Counter`/`Hold` отходим дэшем (`backOffCounter`) |
| `Second Wind` на 5.7 с при hp 90 | хил крутился в ротации скиллов | `Combat:IsHealish` + `Combat:WantsHeal`: хил-скилл вообще не выбирается, пока hp > `healHp` (0.45) |
| `Outburst` держался по 2.2 с и блокировал все скиллы | таймер удержания не смотрел на игру | `Combat:UpdateHold`: держим только пока игра держит `Hold`/заряд, иначе `Deactivated` через 0.35 с |
| `stuck(strafe,1)` ×2, `motorStalled()` в бою | навигатор считал «застреванием» стояние в размене | `Navigator.suppressStuck` ближе 12 студов к цели |
| за 60 с бот **ни разу** не нажал ульту/домейн | ульта ждала hp цели ≤ 30% (цель так и не просела), `useAwaken=false` | `ultimateHp` 0.5 + `ultimateLosingHp` 0.4 (ульта, когда проигрываем), `DomainService.Activated` как запасной путь, `useAwaken = true` при hp ≤ 0.35 |
| бот стоял под станом/рэгдоллом | не было выхода | `Agent:SelfDisabled` + `Combat:JumpRequest` (`MovementService.JumpRequest`, иначе прыжок) |
| `BrokenBlock` не использовался | не читали флаг | `Perception:IsBlockBroken` → `TargetExposed`, добиваем в окно |
| в дампе тонули `AntiCheatService.Camera` ×40/с | шум антифлуда маскировал действия | дампер глушит `AntiCheatService`, `Characters`, `Rika`, `Heartbeat`: 2 строки + сводка раз в 5 с (`ШУМ`) |
| `КЛАВИША None` | у клика мыши нет KeyCode | теперь пишется `UserInputType` (`MouseButton1`), это не ошибка |

Проверка: `python3 tools/run_smoke.py` → 0 провалов, 5/5 стадий.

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

управление в сборке (`Pathfind_Executor.lua`) и в `ClickToCombat.lua`:

- **z** — приказ по курсору: земля → идёт туда по навигации, игрок или npc (`workspace.Characters.Dummy` тоже) → бой
- **x** — стоп (снимает путь, цель, блок)

после приказа в консоль пишется одна строка: сколько прошёл или почему стоит.
если стоит — запусти `Diagnose.lua`, он покажет персонажа, адаптер, скиллы, remotes и тест ходьбы.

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

работает через remotes игры (knit) и родные клавиши. если remote не найден — просто ничего не шлём.

главное про удары: m1 бьёт только в упор (5.5 стадов) и только когда персонаж смотрит в цель.
поэтому бой держит дистанцию вплотную, доворачивает камеру и корпус на цель, а m1 шлёт по
серверным атрибутам:

- пауза между ударами — по `LastM1` (а не по своему таймеру, иначе игра удары проглатывает);
- пока `CurrentM1 = 5` (цепочка кончилась) — не бьём, ждём `m1Recover`;
- `CurrentM1` вырос → удар засчитан, можно продолжать; не вырос — переключаемся на резервный способ.

скиллы жмутся родной клавишей из атрибута `Key` (игра сама собирает направление/цель/повтор),
remote с аргументами идёт фолбэком. `tip use again` — повторное нажатие через `againDelay`,
`tip hold` — клавиша держится `holdTime` и отпускается через `Deactivated`.
блок/уклонение включаются только когда цель реально замахивается или нас только что ударили.

события игры (по твоим логам):

| действие | событие |
| --- | --- |
| m1 | `<Moveset>Service.RE.Activated(false, nil)` |
| m2 | `<Moveset>Service.RE.RightActivated` (фолбэк `Activated(true, nil)`) |
| ульта | `<Moveset>Service.RE.Ultimate` (по низкому hp цели) |
| дэш | `MovementService.RE.Dash("Left" \| "Right" \| "Back")` |
| дэш с атакой (пробивает блок) | `<Moveset>Service.RE.Chase(false, "Front", target)` |
| блок | `BlockService.RE.Activated` / `Deactivated` |
| скилл `tip target` | `Service.RE.Activated(moveset[name], target)` |
| скилл `tip direction` | `Service.RE.Activated(moveset[name], Vector3)` |
| скилл `tip use again` | `Service.RE.Activated(moveset[name], {false, nil, Vector3, Vector3})` |
| скилл `tip hold` | `Service.RE.Activated(moveset[name], nil)` |
| скилл (основной путь) | клавиша `Key` из `Character.Moveset` через виртуальный ввод |

цель по приказу собирается из модели сама, даже если npc не попал в обычный скан восприятия.
если цель держит блок, агент бьёт рывком-атакой (`Chase`), потому что обычный хитбокс уходит в защиту.

комбо (как в игре: 3-4 m1, потом скилл, потом m2):

`game/Combo.lua` держит план на мувсет — `Yuta`, `Gojo`, `Itadori`, `Megumi`, `Hakari`, `Mahito`,
`Todo`, `Toji`, `Choso`, `Nanami`, `Naoya`, `Higuruma`, `Kurourishi`, `MeiMei`, `Hanami`, `Uraume`,
`Yuki`, `Charles`, `Haruta`, `Reggie`, `Ryu`, `Mechamaru`, `Geto`, `Sukuna`, `Heian`, `Locust`,
`Hiromi`, `Uro`, `Robert`.
скиллы из плана совпадают по имени из `Character.Moveset`, поэтому набор работает на любом герое.
цепочка держится по атрибуту `CurrentM1`: 3-4 m1 → скилл ровно в окно хитстана → добивание m2.
если призыв активен (Рика у Юты), план берётся из `SUMMON_PLANS` — бот дерётся вместе с напарником,
а не просто жмёт R и стоит.

### дампер-диагностика на 60 секунд (Dumper.lua)

Отдельный скрипт для разбора боя. Запускается поверх бота, работает 60 секунд и пишет всё в `dump.txt`.

```
loadstring(game:HttpGet("https://raw.githubusercontent.com/Perplexedl/Modules/main/Pathfind/Dumper.lua"))()
```

что попадает в дамп:

- шапка: версия Pathfind, персонаж и мувсет, ключевые настройки `config.combat`, режим и цель;
- `СМЕНА ПЕРСОНАЖА/МУВСЕТА` + перечень всех скиллов с `Key`/`Service`/`Tip`;
- `АТРИБУТ` — любые изменения атрибутов персонажа (`CurrentM1`, `LastM1`, `M2_CD`, `Ragdoll`, `Evade`,
  `Moveset`, `Toggled`...), `INFO` — флаги `Info` (`InSkill`, `Block`, `Emote`, `Stun`);
- `СКИЛЛ` / `ИСПОЛЬЗОВАН` / `КУЛДАУН` — какие скиллы реально применялись (по `LastUse`/`ReadyAt`);
- `КЛАВИША` и `СОПОСТАВЛЕНИЕ` — что ты нажал и какой скилл за это отвечает;
- `REMOTE` — все `RemoteEvent:FireServer` с аргументами, если executor умеет `getrawmetatable`
  (иначе честно пишет, что перехват недоступен);
- `ВРАГ` — состояние врагов рядом: hp, дистанция, скорость, флаги `Info`, атрибуты (телеграфы атак);
- `ПУТЬ` — все события самого Pathfind (`targetChanged`, `blackFlash`, `counter`, `perfectBlock`,
  `targetDead`, `punished`...), `PATHFIND`/`БОЙ`/`КОМБО`/`ПРОФИЛЬ` — режим, цепочка, план, причины отказов;
- `СОСТОЯНИЕ` — раз в 5 с: hp, позиция, скорость, `CurrentM1`, режим, цель;
- строки Pathfind из `print`/`warn` (там же ловятся ошибки боя).

в конце — `ИТОГИ` (скиллы, события, отказы, Info врагов, статистика `stats`, призыв) и блок
`ЧТО ПРОВЕРИТЬ ДАЛЬШЕ` с конкретными советами по настройкам. Файл пишется в папку воркспейса executor,
и полный текст дублируется в `getgenv().PathfindDumpText`; досрочно остановить — `getgenv().PathfindDumpStop()`.

### каталог сервисов игры и Z-автонаведение (1.9.0)

Разобрал твой place-файл (`place-*.rbxl`): внутри 277 сервисов Knit и 118 имён событий.
Из них собран `game/Services.lua` — рабочий каталог:

- `Services.LIST` — все сервисы игры, включая все скиллы персонажей (`RikaHaymakerService`,
  `SeveringPathService`, `HollowPurpleService`, `MalevolantShrineService`, `Mokou1..4Service` и т.д.),
  движение (`MovementService`), блок (`BlockService`), хитбоксы (`HitboxService`), домены (`DomainService`),
  кастом (`CustomService`) и античит (`AntiCheatService`);
- `Services.EVENTS` — общие имена событий: `Activated`, `Activated2`, `Awaken`, `CFix`, `Chase`, `Dash`,
  `Deactivated`, `M1`, `M2`, `Melee`, `Special`, `Ultimate`, `UltimateEnchain`, `RightActivated`,
  `RightDeactivated`, `Hitbox`, `ResetDash`, `JumpRequest` и др.;
- `Services.Match("Severing Path")` → `SeveringPathService`: если у скилла **нет атрибута `Service`**,
  бот больше не отказывается его жать, а находит сервис по имени (`serviceFallback`);
- `Services.StartingWith("Rika")` — все сервисы призыва; план боя с Рекой теперь строится по ним,
  а не по угаданным именам.

Новые возможности боя из каталога:

- `Combat:ResetDash()` — `MovementService.RE.ResetDash`: если дэш на кулдауне, бот сбрасывает его и уходит
  от удара (включается `useResetDash`);
- `Combat:Awaken()` — `<Moveset>Service.RE.Awaken` (по умолчанию **выключено**, `useAwaken = false`:
  нужно подтвердить в игре, что это не ломает мувсет, как когда-то `Special`);
- `Combat:ServiceOf(entry)` / `KnownServiceCount()` — видно в `[diag]`, какой сервис реально будет дёрнут;
- в дампе теперь есть блок «каталог игры»: версия, число сервисов, сколько раз сервис подставлялся по имени.

**Z рядом с игроком**: если клик попал в землю/аксессуар, но в радиусе `zTargetRange` (34 стада) есть живой
игрок — бот берёт бой с ним (`[pathfind] цель рядом: Имя (N стадов)`). Клик по игроку по-прежнему в приоритете,
`X` — стоп. В консоль при запуске пишется версия: `[pathfind] версия 1.9.0`.

### бой до смерти цели (1.8.0)

Раньше бой «сам выключался»: у цели был таймер `lockTime = 25`, после которого приказ тихо
снимался, `brain` уходил в `idle`, и бот просто стоял, пока его били. Плюс событие `arrived`
(«дошёл до точки») отпускало управление прямо во время боя.

теперь:

- `lockTime = 0` — цель держится **пока она жива**. Бой заканчивают только: смерть/исчезновение цели,
  новая точка (`GoTo`), новый приказ (`AttackPlayer`) и `X`/`Halt`.
- `fightToDeath` — пока цель жива, режим `engage` держится принудительно, бот не «зависает» в `idle`/`roam`.
- `arrived` больше не сбрасывает управление, если есть цель.
- по нам попали (`punishAfterHit`) → бот сразу отвечает: скилл, иначе m1 (`punishCooldown` 0.9 с).
- цель лежит/станирована/в касте (`TargetExposed`) → бот вкладывает урон или сокращает дистанцию `Chase`.
- угроза теперь видна и без флагов `Info`: по `LastM1` цели рядом (`blockOnChain`), по её скорости
  **в нашу сторону** и по свежему урону — блок/дэш/каунтер срабатывают раньше, а не после комбо.
- в блок не долбимся: `Chase` → тяжёлый удар (m2) → скилл. Блок держим чаще (`blockCooldown` 0.55).
- меньше лишних движений: в контакте бот не нарезает круги и не прыгает (стрейф снижен),
  далеко — идёт по навмешу, только если прямой путь перекрыт.

### чёрная молния, каунтеры, hp и края (1.7.0)

- **чёрная молния** — это второй ввод скилла-повтора (`tip USE AGAIN / USE TWICE / USE THRICE / HIT / VARIANTS`).
  Бот бьёт 2–3 m1, ставит скилл ровно в окно хитстана (`HitWindow`) и сразу жмёт его ещё раз через
  `againDelay` (0.24 с) — так кадр ЧМ попадает в хитстан, а не в пустоту. У Юты это `Resolute Slash` (скилл 2).
  Пауза между ЧМ — `blackFlashCooldown` (3.5 с), чтобы не сливать его в молоко.
- **идеальный блок (главный ЧМ-каунтер)** — бот жмёт блок ровно в кадр удара (`perfectBlockDelay` 0.09 с),
  отпускает и тут же бьёт m1: в Jujutsu Shenanigans именно Perfect Block → удар даёт чёрную молнию.
  Это универсально для любого персонажа, поэтому в приоритете выше обычного блока.
- **приёмы ЧМ по персонажам** (подтверждено гайдами по игре): у Юты `Resolute Slash` + повтор (как
  `Divergent Fist` у Юдзи), у Итадори `Divergent Fist` → 3 ещё раз по беллой вспышке, у Махито
  `Focus Strike` → повтор, у Годзё финишер `Rapid Punches` / `Reversal Red Max`, у Нанами пассивный
  ЧМ после Ratio Point, у Тодо `Pebble Throw` → R → `Brute Force`, у Хэйана тайминг как у Итадори.
  Профиль (`PROFILES` в `game/Combo.lua`) перекрывает автоопределение по `Tip`, а если персонажа там
  нет — ЧМ-скилл берётся автоматически: любой скилл с `Tip USE AGAIN / USE TWICE / USE THRICE / HIT / VARIANTS`.
- **ЧМ в спину** не имеет кулдауна: если бот стоит за целью (`BehindTarget`), он пробует ЧМ чаще.
- **каунтеры** — у каждого персонажа свой профиль (`Combo:Profile()`): у Юты `Outburst` (скилл 3).
  Если цель реально атакует (`Info.InSkill/Attacking/Casting`, свежий урон по нам, быстрый рывок в упор),
  бот сначала пробует каунтер, и только потом блок/дэш.
- **anti-bait** — в чужой замах бот не лезет: если мы не каунтерим, а цель бьёт в упор, бот отходит
  дэшем назад (`antiBaitCooldown`), а стойку-каунтер цели (`Info.Counter/Parry/Guard`) ломает `Chase`,
  вместо того чтобы кормить её m1.
- **hp-политика** — своё hp ниже `healHp` (0.35): сначала хил/сейв-скилл (`Second Wind` у Юты, `Stabilize`
  у Нанами), потом удары; hp цели ниже `finishHp` (0.25): добивание тяжёлым скиллом. Профиль
  собирается по именам и `Tip` из мувсета, поэтому работает и на незнакомом персонаже.
- **края и пропасти** — перед шагом `Brain` прощупывает пол вперёд на `voidProbe` (10 стадов) вниз на
  `voidDepth`: если впереди пустота или обрыв глубже `voidDrop`, бот обходит краем, отходит к центру
  или останавливается и дерётся скиллами. Если пола не видно даже под ногами (кривой меш), проверка
  отключается — бот не встаёт столбом.
- **каст не залипает** — `Info.InSkill` иногда висит после скилла и раньше блокировал всю ротацию
  («почему скилл не ушёл: идёт каст»). Теперь каст считается настоящим только `castMax` (1.2 с)
  и только если реально был наш скилл/удар; мусорный флаг игнорируется и считается в `stats.castStale`.
- **смена персонажа** — модель персонажа пересоздаётся, поэтому `init.lua` каждый тик сверяет
  `Player.Character` с привязанной моделью и перепривязывает мотор/восприятие, сбрасывая планы и кеш
  мувсета. Раньше из-за этого было `скиллов: 0`, `moveset-сервис: GojoService` и план от прошлого героя.

Рика (и любые напарники с папкой внутри `Character.Moveset`):

- её скиллы лежат во вложенной папке `Rika` (`Toggled`), поэтому `Moveset:List()` читает группы
  и показывает их только пока `Toggled ~= false` — без призыва такие скиллы в очередь не попадают;
- R жмём только родной клавишей; угаданный `Special` больше не отправляем (после него скиллы игры не работают);
  после призыва бот 0.6 с не бьёт, чтобы не перебить анимацию;
- если игра подменила `Moveset` на незнакомое имя, план строится по фактическим скиллам из мувсета,
  а не по имени персонажа — поэтому смена мувсета на `Rika` бой не ломает;
- если призыв дважды не удался, бот перестаёт жать R и дальше дерётся сам.

любое чтение полей цели идёт через `Combat:TargetRoot` и `pcall`: у `Instance` в Luau нельзя
трогать несуществующее поле (`.root`), иначе тик боя падал и бот просто кружил вокруг цели.
ошибки боя теперь ловятся в `init.lua` и пишутся в консоль одной строкой раз в 5 секунд.

дошёл до точки — управление возвращается игроку, приказ снимается, повторно бот туда не идёт.
если три раза подряд не смог сдвинуться, приказ отменяется и пишется строка в консоль.

навигация: лестницы включены (`AgentCanClimb`), вейпоинты `Climb` проходятся подъёмом,
если пути нет — ищем ближайшую достижимую точку рядом с целью, а не идём вслепую.
бег: камера сама доворачивается по ходу движения, иначе игра не выдаёт спринт.
если мы внутри `workspace.Domains`, бот сам строит цель на выход и дэшит наружу.

## пересборка

```
python3 tools/build.py       # dist/ + сборки в Pathfind/
python3 tools/run_smoke.py   # тесты на моке roblox api
```
