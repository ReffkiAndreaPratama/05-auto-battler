# Pocket Auto-Battler

An idle/auto-battler RPG in Godot 4.7: a four-hero party fights an endless
ladder of waves entirely on its own while you spend the spoils on upgrades —
and the gold keeps flowing while the game is closed.

![Screenshot](docs/screenshot.png)

## How it plays

- **Your party fights itself.** Knight, Rogue, Mage and Cleric act on an energy
  clock (speed fills the bar, a full bar means an action). Crits, skills and
  healing all happen without input.
- **Formation matters.** Front-row attackers can only reach the enemy front
  row; the Mage and Rogue have reach and can touch the back row. Enemy Dark
  Mages do the same to you — kill the front line or die trying.
- **Skills fire every 4th action:** Knight self-heals, Rogue assassinates the
  weakest reachable enemy, Mage novas the whole enemy team, Cleric heals the
  most-injured ally (and tops people up between attacks).
- **Endless waves, boss every 5th.** Enemy stats scale exponentially; a Warlord
  leads every fifth wave.
- **Three upgrade tracks** bought with battle gold: Might (+8% attack/level),
  Vitality (+10% HP/level), Greed (+10% gold/level). Costs grow ×1.65 per level.
- **Idle earnings, honestly computed.** Gold/XP accrue per second based on your
  current wave and Greed level — while the game runs *and* while it's closed
  (capped at 8 hours of offline time). Hit COLLECT to bank them.
- **Party levels.** XP level-ups fully heal the party.
- **Speed control:** AUTO on/off, 1x/2x/4x simulation speed.

Progress saves automatically every few seconds to `user://auto_battler.cfg`.

## Layout

```
project.godot
scenes/main.tscn     Game (Node2D) + UI (CanvasLayer)
scripts/sim.gd       deterministic battle sim: classes, skills, targeting,
                     damage formula, wave generation, idle math, XP curve
scripts/game.gd      run loop at 1x/2x/4x, economy, persistence,
                     battlefield rendering with floating combat text
scripts/ui.gd        resource bar, battle log, upgrade shop
tests/smoke.tscn     headless suite (36 checks)
tests/screenshot.tscn  captures docs/screenshot.png
```

## Running

Open the project in Godot 4.7+ and run `scenes/main.tscn`, or:

```sh
godot --path . res://scenes/main.tscn
```

## Tests

```sh
godot --headless --path . res://tests/smoke.tscn
```

36 checks: the damage formula (mitigation cap, crits, the damage floor),
bit-exact determinism for a fixed seed (same battle length, same remaining HP,
same rewards), front/back-row targeting rules, the Mage's nova and the Cleric's
triage, boss-wave generation, the idle-earnings curve including its 8-hour cap,
and the economy end to end — buying upgrades with and without funds, collecting
idle payouts, fast-forwarding a whole battle.

```
SMOKE TEST PASSED  (36 checks)
```

## Design notes

**One seeded RNG.** Every combat roll and every wave composition draws from a
single `RandomNumberGenerator` with a fixed seed. That makes battles
reproducible, which is both a testing superpower and a design tool: balance
changes can be regression-checked by watching outcomes move.

**Energy, not cooldowns.** Speed-as-energy means a fast unit acts often but a
slow unit's actions stay meaningful, and "who goes next" is always legible from
the bars. The 60-action guard per tick keeps pathological energy dumps from
stalling a frame.

**Idle earnings are a curve, not a timer.** Payout is `rate(wave, greed) ×
seconds`, capped at 8 hours. Because it is a pure function of elapsed time, the
offline reward is exactly the same math as the online trickle — no special
cases, and the cap is one `clampf` away in both paths.

## Screenshot

![Mid-battle with floating combat text](docs/screenshot.png)
