class_name AutoSim
extends RefCounted

## Deterministic auto-battler simulation.
##
## Units gain energy every tick proportional to their speed and act when it
## fills. Everything (damage rolls, crits, wave composition) flows through one
## seeded RNG, so a given seed + wave always produces the same battle — which is
## what lets the test suite assert exact outcomes.
##
## Formation matters: attackers may only reach opponents in their front rows
## unless their class has reach, so a frontrow tank genuinely protects the
## back row. Classes fire a skill on every 4th action.

const STEP_DT := 0.05
const SKILL_EVERY := 4

const CLASSES := {
	"Knight": {"hp": 520, "atk": 38, "def": 14, "spd": 8.0, "crit": 0.10, "mult": 1.6, "row": 0, "reach": 0, "color": "#5ad1ff"},
	"Rogue": {"hp": 340, "atk": 54, "def": 6, "spd": 14.0, "crit": 0.30, "mult": 1.8, "row": 0, "reach": 2, "color": "#8ce99a"},
	"Mage": {"hp": 300, "atk": 66, "def": 4, "spd": 7.0, "crit": 0.08, "mult": 1.5, "row": 1, "reach": 2, "color": "#ffa8d2"},
	"Cleric": {"hp": 380, "atk": 30, "def": 7, "spd": 9.0, "crit": 0.05, "mult": 1.5, "row": 1, "reach": 2, "color": "#ffe066"},
}

## Enemy archetypes: [name, hp, atk, def, spd, row, reach]
const ENEMIES := [
	["Slime", 200, 22, 3, 6.0, 0, 0],
	["Goblin", 260, 32, 5, 10.0, 0, 0],
	["Orc", 420, 44, 9, 7.0, 0, 0],
	["Dark Mage", 280, 58, 4, 8.0, 1, 2],
	["Wolf", 300, 40, 4, 13.0, 0, 0],
]
const BOSS := ["Warlord", 1500, 72, 16, 6.0, 0, 0]

var rng := RandomNumberGenerator.new()
var heroes: Array[Dictionary] = []
var enemies: Array[Dictionary] = []
var wave := 1
var battle_active := false
var victory := false
var reward_gold := 0
var reward_xp := 0
var events: Array[Dictionary] = []
var tick := 0

## Global upgrade levels, fed into hero stats at wave start.
var might_lvl := 0
var vitality_lvl := 0
var greed_lvl := 0


func _init(seed_value: int = 12345) -> void:
	rng.seed = seed_value


# ------------------------------------------------------------------ heroes

func make_heroes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cls_name in ["Knight", "Rogue", "Mage", "Cleric"]:
		var base: Dictionary = CLASSES[cls_name]
		var hp := int(float(base["hp"]) * (1.0 + 0.10 * float(vitality_lvl)))
		var atk := int(float(base["atk"]) * (1.0 + 0.08 * float(might_lvl)))
		out.append({
			"name": cls_name,
			"cls": cls_name,
			"max_hp": hp,
			"hp": hp,
			"atk": atk,
			"def": int(base["def"]),
			"spd": float(base["spd"]),
			"crit": float(base["crit"]),
			"mult": float(base["mult"]),
			"row": int(base["row"]),
			"reach": int(base["reach"]),
			"color": str(base["color"]),
			"energy": 0.0,
			"actions": 0,
			"flash": 0.0,
		})
	return out


func hero_upgrade_cost(track: String, lvl: int) -> int:
	return int(60.0 * pow(1.65, float(lvl)))


# ------------------------------------------------------------------ waves

func start_wave(p_wave: int) -> void:
	wave = p_wave
	enemies.clear()
	tick = 0
	victory = false
	battle_active = true
	reward_gold = 0
	reward_xp = 0
	events.clear()

	var is_boss := wave % 5 == 0
	var count := clampi(2 + wave / 3, 2, 5)
	if is_boss:
		count = 2
	var scale := pow(1.17, float(wave - 1))
	for i in count:
		var spec: Array = BOSS if is_boss and i == 0 else ENEMIES[rng.randi_range(0, ENEMIES.size() - 1)]
		enemies.append(_make_enemy(spec, scale))
	for h in heroes:
		h["energy"] = 0.0
	events.append({"kind": "info", "side": -1, "idx": -1, "text": "Wave %d — %s!" % [wave, "the WARLORD attacks" if is_boss else "enemies approach"]})


func _make_enemy(spec: Array, scale: float) -> Dictionary:
	var boss := str(spec[0]) == "Warlord"
	return {
		"name": str(spec[0]),
		"cls": str(spec[0]),
		"max_hp": int(float(spec[1]) * scale),
		"hp": int(float(spec[1]) * scale),
		"atk": int(float(spec[2]) * (1.0 + 0.5 * (scale - 1.0))),
		"def": int(spec[3]),
		"spd": float(spec[4]),
		"crit": 0.10 if boss else 0.05,
		"mult": 1.6 if boss else 1.5,
		"row": int(spec[5]),
		"reach": int(spec[6]),
		"color": "#ff7a8a" if boss else "#e08a5a",
		"energy": 0.0,
		"actions": 0,
		"flash": 0.0,
		"boss": boss,
	}


# ------------------------------------------------------------------ combat

## One damage number through the shared formula (used by tests directly).
## Each point of defence shaves 1% off, capped at 75% reduction.
static func compute_damage(atk: int, def: int, mult: float, is_crit: bool, roll: float) -> int:
	var mitigation := clampf(1.0 - 0.01 * float(def), 0.25, 1.0)
	var base := float(atk) * mult * mitigation * roll
	if is_crit:
		base *= 1.5
	return maxi(1, int(round(base)))


func step(dt: float) -> void:
	if not battle_active:
		return
	tick += 1
	for h in heroes:
		if int(h["hp"]) > 0:
			h["energy"] = float(h["energy"]) + float(h["spd"]) * dt
	for e in enemies:
		if int(e["hp"]) > 0:
			e["energy"] = float(e["energy"]) + float(e["spd"]) * dt

	var guard := 0
	while battle_active and guard < 60:
		guard += 1
		var actor := _next_actor()
		if actor.is_empty():
			break
		_act(actor["side"], actor["idx"])
	_check_end()


func _next_actor() -> Dictionary:
	var best := {}
	var best_energy := 100.0
	for i in heroes.size():
		if int(heroes[i]["hp"]) > 0 and float(heroes[i]["energy"]) >= best_energy:
			best_energy = float(heroes[i]["energy"])
			best = {"side": 0, "idx": i}
	for i in enemies.size():
		if int(enemies[i]["hp"]) > 0 and float(enemies[i]["energy"]) > best_energy:
			best_energy = float(enemies[i]["energy"])
			best = {"side": 1, "idx": i}
	return best


func _act(side: int, idx: int) -> void:
	var me: Dictionary = heroes[idx] if side == 0 else enemies[idx]
	me["energy"] = float(me["energy"]) - 100.0
	me["actions"] = int(me["actions"]) + 1
	var allies: Array = heroes if side == 0 else enemies
	var foes: Array = enemies if side == 0 else heroes

	# Cleric: heal first, attack when nobody needs it.
	if str(me["cls"]) == "Cleric":
		var patient := _weakest_ally(allies)
		if patient.size() > 0 and float(patient["hp"]) < float(patient["max_hp"]) * 0.85:
			_heal(side, allies.find(patient), patient, int(float(me["atk"]) * 2.2))
			return

	var target_here := {}
	# Skills fire on every SKILL_EVERY-th action.
	if int(me["actions"]) % SKILL_EVERY == 0:
		target_here = _skill(side, idx, me, foes)
	if side == 0 and str(me["cls"]) == "Cleric" and not target_here.is_empty():
		return
	if not target_here.is_empty():
		return

	var target := _acquire_target(me, foes)
	if target.is_empty():
		return
	_hit(side, idx, foes.find(target), target, 1.0)


func _skill(side: int, idx: int, me: Dictionary, foes: Array) -> Dictionary:
	var cls := str(me["cls"])
	var roll := rng.randf_range(0.9, 1.1)
	match cls:
		"Knight":
			var amount := int(float(me["atk"]) * 2.2)
			me["hp"] = mini(int(me["max_hp"]), int(me["hp"]) + amount)
			events.append({"kind": "heal", "side": side, "idx": idx, "text": "+%d" % amount})
			return me
		"Rogue":
			var target := _weakest_foe(me, foes)
			if not target.is_empty():
				_hit(side, idx, foes.find(target), target, 2.6)
				return target
		"Mage":
			var hit_any := {}
			for i in foes.size():
				if int(foes[i]["hp"]) > 0:
					_hit(side, idx, i, foes[i], 0.65)
					hit_any = foes[i]
			return hit_any
		"Cleric":
			var allies: Array = heroes if side == 0 else enemies
			var patient := _weakest_ally(allies)
			if patient.size() > 0:
				_heal(side, allies.find(patient), patient, int(float(me["atk"]) * 2.6))
				return patient
	return {}


func _hit(side: int, idx: int, target_idx: int, target: Dictionary, mult: float) -> void:
	var me: Dictionary = heroes[idx] if side == 0 else enemies[idx]
	var is_crit := rng.randf() < float(me["crit"])
	var roll := rng.randf_range(0.9, 1.1)
	var dmg := compute_damage(int(me["atk"]), int(target["def"]), mult, is_crit, roll)
	target["hp"] = maxi(0, int(target["hp"]) - dmg)
	target["flash"] = 1.0
	var foe_side := 1 - side
	var label := ("%s TURNS %s for %d%s" % [str(me["name"]), str(target["name"]), dmg, "!" if is_crit else ""])
	events.append({"kind": "crit" if is_crit else "hit", "side": foe_side, "idx": target_idx, "text": str(dmg), "log": label})
	if int(target["hp"]) <= 0:
		events.append({"kind": "death", "side": foe_side, "idx": target_idx, "text": "KO", "log": "%s goes down!" % str(target["name"])})


func _heal(side: int, idx: int, target: Dictionary, amount: int) -> void:
	var healed := mini(amount, int(target["max_hp"]) - int(target["hp"]))
	target["hp"] = int(target["hp"]) + healed
	events.append({"kind": "heal", "side": side, "idx": idx, "text": "+%d" % healed})


func _acquire_target(me: Dictionary, foes: Array) -> Dictionary:
	var best := {}
	var best_row := 99
	for f in foes:
		if int(f["hp"]) <= 0:
			continue
		var my_front := int(me["row"]) + int(me["reach"])
		if int(f["row"]) > my_front:
			continue
		if int(f["row"]) < best_row:
			best_row = int(f["row"])
			best = f
	return best


func _weakest_foe(me: Dictionary, foes: Array) -> Dictionary:
	var best := {}
	var best_hp := 1 << 30
	for f in foes:
		if int(f["hp"]) <= 0 or int(f["row"]) > int(me["row"]) + int(me["reach"]):
			continue
		if int(f["hp"]) < best_hp:
			best_hp = int(f["hp"])
			best = f
	return best


func _weakest_ally(allies: Array) -> Dictionary:
	var best := {}
	var best_ratio := 2.0
	for a in allies:
		if int(a["hp"]) <= 0:
			continue
		var ratio := float(a["hp"]) / float(a["max_hp"])
		if ratio < best_ratio:
			best_ratio = ratio
			best = a
	return best


# ------------------------------------------------------------------ endings

func _check_end() -> void:
	var heroes_alive := false
	for h in heroes:
		if int(h["hp"]) > 0:
			heroes_alive = true
	var enemies_alive := false
	for e in enemies:
		if int(e["hp"]) > 0:
			enemies_alive = true
	if heroes_alive and enemies_alive:
		return
	battle_active = false
	victory = enemies_alive == false
	if victory:
		var boss_bonus := 250 if wave % 5 == 0 else 0
		reward_gold = int((30 + wave * 14) * (1.0 + 0.10 * float(greed_lvl))) + boss_bonus
		reward_xp = 40 + wave * 16 + boss_bonus
		events.append({"kind": "info", "side": -1, "idx": -1, "text": "Victory! +%d gold, +%d XP" % [reward_gold, reward_xp]})
	else:
		events.append({"kind": "info", "side": -1, "idx": -1, "text": "Defeat... upgrade and retry."})


## Between-wave recovery: heroes heal a share of their max HP.
func recover_heroes(fraction: float) -> void:
	for h in heroes:
		if int(h["hp"]) > 0:
			h["hp"] = mini(int(h["max_hp"]), int(h["hp"]) + int(float(h["max_hp"]) * fraction))


# ------------------------------------------------------------------ idle math

## Pure idle-earnings curve: gold and XP per second at a given wave.
static func idle_rates(p_wave: int, p_greed_lvl: int) -> Vector2:
	var gold := (6.0 + float(p_wave) * 1.5) * (1.0 + 0.10 * float(p_greed_lvl))
	var xp := 1.0 + float(p_wave) * 0.35
	return Vector2(gold, xp)


## Seconds of idling converted into payouts, capped at 8 hours.
static func idle_payout(elapsed_seconds: float, p_wave: int, p_greed_lvl: int) -> Vector2:
	var capped := clampf(elapsed_seconds, 0.0, 8.0 * 3600.0)
	var rates := idle_rates(p_wave, p_greed_lvl)
	return Vector2(int(rates.x * capped), int(rates.y * capped))


## XP needed to go from `level` to `level + 1`.
static func xp_for_level(level: int) -> int:
	return int(100.0 * pow(float(level), 1.4)) + 50
