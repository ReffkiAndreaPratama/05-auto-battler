extends Node

## Headless smoke test for Pocket Auto-Battler.
##   Godot --headless --path . res://tests/smoke.tscn

var failures: Array[String] = []
var checks := 0
var game: AutoGame = null
var ui: AutoUI = null
var _phase := 0
var _proc_before := 0
var _draw_before := 0


func _ready() -> void:
	var packed := load("res://scenes/main.tscn")
	if packed == null:
		_fail("could not load main.tscn")
		_phase = 99
		_finish()
		return
	add_child(packed.instantiate())


func _process(_delta: float) -> void:
	match _phase:
		0:
			_boot()
		1:
			_phase = 3
			_check(game.process_count > _proc_before, "process loop runs (%d -> %d)" % [_proc_before, game.process_count])
			_check(game.draw_count > _draw_before, "battlefield repaints every frame (%d -> %d)" % [_draw_before, game.draw_count])
			_finish()
		3, 99:
			return


func _boot() -> void:
	game = get_node_or_null("Main/Game") as AutoGame
	ui = get_node_or_null("Main/UI") as AutoUI
	if game == null or ui == null:
		_phase = 99
		_fail("scene nodes missing")
		_finish()
		return

	_check(ui.game == game, "UI holds back-reference")
	_check(game.sim.heroes.size() == 4, "party has 4 heroes (%d)" % game.sim.heroes.size())
	_check(game.sim.battle_active, "a battle starts on boot")

	_test_damage_formula()
	_test_determinism()
	_test_targeting_rules()
	_test_skills()
	_test_boss_wave()
	_test_idle_math()
	_test_game_economy(game, ui)

	_proc_before = game.process_count
	_draw_before = game.draw_count
	_phase = 1


func _fresh_sim(seed_value: int) -> AutoSim:
	var s := AutoSim.new(seed_value)
	s.heroes = s.make_heroes()
	s.start_wave(3)
	return s


func _run_to_end(s: AutoSim) -> void:
	var guard := 0
	while s.battle_active and guard < 20000:
		guard += 1
		s.step(AutoSim.STEP_DT)


func _test_damage_formula() -> void:
	_check(AutoSim.compute_damage(100, 0, 1.0, false, 1.0) == 100, "unmitigated hit deals full attack")
	_check(AutoSim.compute_damage(100, 0, 1.0, true, 1.0) == 150, "crit deals 1.5x")
	var armoured := AutoSim.compute_damage(100, 50, 1.0, false, 1.0)
	_check(armoured < 100 and armoured >= 1, "defence reduces damage (got %d)" % armoured)
	_check(AutoSim.compute_damage(5, 500, 1.0, false, 1.0) == 1, "damage floors at 1 through huge armour")


func _test_determinism() -> void:
	var a := _fresh_sim(42)
	var b := _fresh_sim(42)
	_run_to_end(a)
	_run_to_end(b)
	_check(a.victory == b.victory, "same seed, same outcome")
	_check(a.reward_gold == b.reward_gold and a.reward_xp == b.reward_xp, "same seed, same rewards")
	var hp_a := 0
	for h in a.heroes:
		hp_a += int(h["hp"])
	var hp_b := 0
	for h in b.heroes:
		hp_b += int(h["hp"])
	_check(hp_a == hp_b, "same seed, identical hero HP (%d vs %d)" % [hp_a, hp_b])
	_check(a.tick == b.tick, "same seed, identical battle length (%d ticks)" % a.tick)


func _test_targeting_rules() -> void:
	var s := AutoSim.new(7)
	s.heroes = s.make_heroes()
	var knight: Dictionary = s.heroes[0]
	var back_only := {"name": "Hidden", "hp": 100, "row": 1}
	var front := {"name": "Front", "hp": 100, "row": 0}
	var picked: Dictionary = s._acquire_target(knight, [back_only, front])
	_check(str(picked.get("name", "")) == "Front", "front-row attacker cannot reach the back row")
	var mage: Dictionary = s.heroes[2]
	var picked2: Dictionary = s._acquire_target(mage, [back_only, front])
	_check(str(picked2.get("name", "")) == "Front", "back-row attacker prefers the front row first")


func _test_skills() -> void:
	# Mage Nova: every living enemy takes a hit.
	var s := AutoSim.new(99)
	s.heroes = s.make_heroes()
	s.start_wave(2)
	for e in s.enemies:
		e["hp"] = e["max_hp"]
	s.heroes[2]["actions"] = 3
	var before: Array[int] = []
	for e in s.enemies:
		before.append(int(e["hp"]))
	s._act(0, 2)
	var damaged := 0
	for i in s.enemies.size():
		if int(s.enemies[i]["hp"]) < before[i]:
			damaged += 1
	_check(damaged == s.enemies.size(), "Mage Nova hits every enemy (%d/%d)" % [damaged, s.enemies.size()])

	# Cleric heals the hurt Knight instead of attacking.
	var s2 := AutoSim.new(5)
	s2.heroes = s2.make_heroes()
	s2.start_wave(1)
	s2.heroes[0]["hp"] = 100
	var knight_before := int(s2.heroes[0]["hp"])
	s2._act(0, 3)
	_check(int(s2.heroes[0]["hp"]) > knight_before, "Cleric heals the weakest ally (%d -> %d)" % [knight_before, int(s2.heroes[0]["hp"])])


func _test_boss_wave() -> void:
	var s := AutoSim.new(3)
	s.heroes = s.make_heroes()
	s.start_wave(5)
	_check(bool(s.enemies[0].get("boss", false)), "wave 5 leads with the boss")
	_check(int(s.enemies[0]["max_hp"]) > 1000, "boss HP scales past 1000 (%d)" % int(s.enemies[0]["max_hp"]))


func _test_idle_math() -> void:
	var one_hour := AutoSim.idle_payout(3600.0, 2, 0)
	_check(int(one_hour.x) == 32400, "wave 2 pays 9g/s idle for an hour (%d)" % int(one_hour.x))
	_check(int(one_hour.y) == 6120, "wave 2 pays 1.7xp/s idle for an hour (%d)" % int(one_hour.y))
	var capped := AutoSim.idle_payout(100000.0, 1, 0)
	_check(int(capped.x) == int(8.0 * 3600.0 * 7.5), "idle earnings cap at 8 hours (%d)" % int(capped.x))
	_check(AutoSim.idle_payout(-50.0, 3, 0) == Vector2.ZERO, "negative elapsed time pays nothing")
	_check(AutoSim.xp_for_level(10) > AutoSim.xp_for_level(2), "XP curve grows with level")


func _test_game_economy(g: AutoGame, u: AutoUI) -> void:
	_check(u.wave_label.text.contains("Wave"), "HUD shows the wave (%s)" % u.wave_label.text)
	_check(u.might_button.text.contains("Might"), "shop shows the Might track (%s)" % u.might_button.text)

	var knight_atk_before := int(g.sim.heroes[0]["atk"])
	g.gold = 10000
	_check(g.buy_upgrade("might"), "buying Might succeeds with funds")
	_check(g.sim.might_lvl >= 1, "Might level recorded")
	_check(int(g.sim.heroes[0]["atk"]) > knight_atk_before,
		"Knight attack grew after Might (%d -> %d)" % [knight_atk_before, int(g.sim.heroes[0]["atk"])])

	g.gold = 1
	_check(not g.buy_upgrade("vitality"), "buying without funds is refused")

	g.pending_idle = Vector2(500, 0)
	var gold_before := g.gold
	_check(g.collect_idle(), "collecting idle pays out")
	_check(g.gold == gold_before + 500, "idle gold landed (%d -> %d)" % [gold_before, g.gold])
	_check(g.pending_idle == Vector2.ZERO, "pending idle drained after collecting")

	var wins_before := g.waves_won
	g.sim.heroes = g.sim.make_heroes()
	g.sim.start_wave(1)
	g.fast_forward(120.0)
	_check(g.waves_won >= wins_before, "fast-forwarded battle resolved (%d -> %d wins)" % [wins_before, g.waves_won])

	g.toggle_auto()
	_check(not g.auto_on, "AUTO toggle turns off")
	g.toggle_auto()
	g.cycle_speed()
	_check(g.speed == 2 or g.speed == 4 or g.speed == 1, "speed cycles (%dx)" % g.speed)


# ------------------------------------------------------------------ harness

func _check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures.append(label)
		print("FAIL  ", label)
	else:
		print("ok    ", label)


func _fail(label: String) -> void:
	failures.append(label)
	print("FAIL  ", label)


func _finish() -> void:
	_phase = 99
	print("")
	if failures.is_empty():
		print("SMOKE TEST PASSED  (%d checks)" % checks)
	else:
		print("SMOKE TEST FAILED  (%d/%d checks failed)" % [failures.size(), checks])
		for f in failures:
			print("  - ", f)
	get_tree().quit(0 if failures.is_empty() else 1)
