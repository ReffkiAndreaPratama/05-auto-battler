class_name AutoGame
extends Node2D

## Auto-battler controller: runs the simulation at 1x/2x/4x, spends rewards,
## sells upgrades, accrues idle earnings (including while the app is closed),
## and renders the battlefield with floating combat text.

const VIEW_W := 1280
const VIEW_H := 720
const TOP_H := 84
const BOT_H := 150
const STEP := AutoSim.STEP_DT
const SAVE_PATH := "user://auto_battler.cfg"

const COLOR_BG := Color("#0d1117")
const COLOR_FLOOR := Color("#151d29")
const COLOR_FLOOR_LINE := Color("#243146")
const COLOR_TEXT := Color("#e8eef7")

const HERO_SLOTS: Array[Vector2] = [
	Vector2(310, 300), Vector2(310, 470), Vector2(175, 240), Vector2(175, 525),
]

var sim := AutoSim.new(777)
var ui: AutoUI = null

var gold := 0
var xp := 0
var level := 1
var auto_on := true
var speed := 1
var pending_idle := Vector2.ZERO
var draw_count := 0
var process_count := 0
var waves_won := 0

var _accum := 0.0
var _between_timer := 0.0
var _save_timer := 0.0
var _floater_list: Array[Dictionary] = []
var _log_lines: Array[String] = []
var _over_handled := false


func _ready() -> void:
	_load()
	sim.might_lvl = _cfg_might
	sim.vitality_lvl = _cfg_vit
	sim.greed_lvl = _cfg_greed
	sim.heroes = sim.make_heroes()
	sim.start_wave(wave)
	_push_log("Welcome back, commander. Wave %d awaits." % wave)
	if int(pending_idle.x) > 0 or int(pending_idle.y) > 0:
		_push_log("Away earnings ready: %dg, %dxp." % [int(pending_idle.x), int(pending_idle.y)])


func attach_ui(p_ui: AutoUI) -> void:
	ui = p_ui
	sync_ui()


func sync_ui() -> void:
	if ui != null:
		ui.refresh(self)


# ------------------------------------------------------------------ config

var _cfg_might := 0
var _cfg_vit := 0
var _cfg_greed := 0
var wave := 1


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	gold = int(cfg.get_value("run", "gold", 0))
	xp = int(cfg.get_value("run", "xp", 0))
	level = int(cfg.get_value("run", "level", 1))
	wave = int(cfg.get_value("run", "wave", 1))
	_cfg_might = int(cfg.get_value("run", "might", 0))
	_cfg_vit = int(cfg.get_value("run", "vitality", 0))
	_cfg_greed = int(cfg.get_value("run", "greed", 0))
	waves_won = int(cfg.get_value("run", "waves_won", 0))
	var last_seen := int(cfg.get_value("run", "last_seen", 0))
	if last_seen > 0:
		var elapsed := float(Time.get_unix_time_from_system()) - float(last_seen)
		pending_idle = AutoSim.idle_payout(elapsed, wave, _cfg_greed)


func save_now() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("run", "gold", gold)
	cfg.set_value("run", "xp", xp)
	cfg.set_value("run", "level", level)
	cfg.set_value("run", "wave", wave)
	cfg.set_value("run", "might", sim.might_lvl)
	cfg.set_value("run", "vitality", sim.vitality_lvl)
	cfg.set_value("run", "greed", sim.greed_lvl)
	cfg.set_value("run", "waves_won", waves_won)
	cfg.set_value("run", "last_seen", int(Time.get_unix_time_from_system()))
	cfg.save(SAVE_PATH)


# ------------------------------------------------------------------ actions

func toggle_auto() -> void:
	auto_on = not auto_on
	sync_ui()


func cycle_speed() -> void:
	speed = 2 if speed == 1 else (4 if speed == 2 else 1)
	sync_ui()


func buy_upgrade(track: String) -> bool:
	var lvl := 0
	match track:
		"might":
			lvl = sim.might_lvl
		"vitality":
			lvl = sim.vitality_lvl
		"greed":
			lvl = sim.greed_lvl
	var cost := sim.hero_upgrade_cost(track, lvl)
	if gold < cost:
		return false
	gold -= cost
	match track:
		"might":
			sim.might_lvl += 1
		"vitality":
			sim.vitality_lvl += 1
		"greed":
			sim.greed_lvl += 1
	# Forging new gear refits the party at full strength.
	sim.heroes = sim.make_heroes()
	_push_log("Upgrade bought: %s now level %d." % [track.capitalize(), lvl + 1])
	save_now()
	sync_ui()
	return true


func collect_idle() -> bool:
	if int(pending_idle.x) <= 0 and int(pending_idle.y) <= 0:
		return false
	gold += int(pending_idle.x)
	_gain_xp(int(pending_idle.y))
	_push_log("Collected idle earnings: %dg, %dxp." % [int(pending_idle.x), int(pending_idle.y)])
	pending_idle = Vector2.ZERO
	save_now()
	sync_ui()
	return true


func _gain_xp(amount: int) -> void:
	xp += amount
	while xp >= AutoSim.xp_for_level(level):
		xp -= AutoSim.xp_for_level(level)
		level += 1
		for h in sim.heroes:
			h["hp"] = int(h["max_hp"])
		_push_log("Party reached level %d!" % level)


## Synchronous stepping hook for tests: runs the battle without rendering.
func fast_forward(seconds: float) -> void:
	var steps := int(seconds / STEP)
	for i in steps:
		if not sim.battle_active:
			break
		sim.step(STEP)
	_drain_events()
	_handle_battle_end()


# ------------------------------------------------------------------ loop

func _process(delta: float) -> void:
	process_count += 1

	if auto_on:
		var rates := AutoSim.idle_rates(wave, sim.greed_lvl)
		pending_idle += Vector2(rates.x, rates.y) * delta

		if sim.battle_active:
			_accum = minf(_accum + delta * float(speed), STEP * 40.0)
			while _accum >= STEP and sim.battle_active:
				_accum -= STEP
				sim.step(STEP)
			_drain_events()
			if not sim.battle_active:
				_handle_battle_end()
		elif _between_timer > 0.0:
			_between_timer -= delta
			if _between_timer <= 0.0 and auto_on:
				sim.heroes = sim.make_heroes() if not _party_alive() else sim.heroes
				sim.start_wave(wave)

	for unit in sim.heroes:
		unit["flash"] = maxf(0.0, float(unit["flash"]) - delta * 3.0)
	for unit in sim.enemies:
		unit["flash"] = maxf(0.0, float(unit["flash"]) - delta * 3.0)

	_update_floaters(delta)

	_save_timer += delta
	if _save_timer > 4.0:
		_save_timer = 0.0
		save_now()

	queue_redraw()
	sync_ui()


func _party_alive() -> bool:
	for h in sim.heroes:
		if int(h["hp"]) > 0:
			return true
	return false


func _handle_battle_end() -> void:
	if _over_handled or sim.battle_active:
		return
	_over_handled = true
	if sim.victory:
		gold += sim.reward_gold
		_gain_xp(sim.reward_xp)
		waves_won += 1
		sim.recover_heroes(0.30)
		wave += 1
		_push_log("Wave cleared! +%dg +%dxp" % [sim.reward_gold, sim.reward_xp])
	else:
		sim.heroes = sim.make_heroes()
		_push_log("The party regroups and tries wave %d again." % wave)
	_between_timer = 1.1
	_over_handled = false
	save_now()
	sync_ui()


func _drain_events() -> void:
	for ev in sim.events:
		var kind := str(ev.get("kind", ""))
		var side := int(ev.get("side", -1))
		var idx := int(ev.get("idx", -1))
		if kind == "hit" or kind == "crit" or kind == "heal" or kind == "death":
			var col := Color.WHITE
			match kind:
				"crit":
					col = Color("#ffb454")
				"heal":
					col = Color("#3ddc84")
				"death":
					col = Color("#ff5a5a")
			_floater_list.append({
				"pos": unit_pos(side, idx),
				"text": str(ev.get("text", "")),
				"color": col,
				"life": 0.95,
				"max_life": 0.95,
				"big": kind == "crit" or kind == "death",
			})
		if ev.has("log"):
			_push_log(str(ev["log"]))
	sim.events.clear()


func _update_floaters(delta: float) -> void:
	var alive: Array[Dictionary] = []
	for f in _floater_list:
		f["life"] = float(f["life"]) - delta
		f["pos"] = Vector2(f["pos"]) + Vector2(0, -34) * delta
		if float(f["life"]) > 0.0:
			alive.append(f)
	_floater_list = alive


func _push_log(line: String) -> void:
	_log_lines.append(line)
	while _log_lines.size() > 5:
		_log_lines.pop_front()


func log_text() -> String:
	return "\n".join(_log_lines)


# ------------------------------------------------------------------ positions & drawing

func unit_pos(side: int, idx: int) -> Vector2:
	if side == 0:
		if idx >= 0 and idx < HERO_SLOTS.size():
			return HERO_SLOTS[idx]
		return Vector2(240, 380)
	var row := 0
	var row_index := 0
	var row_total := 0
	for i in sim.enemies.size():
		if int(sim.enemies[i]["row"]) == 0:
			row_total += 1
	if idx >= 0 and idx < sim.enemies.size():
		row = int(sim.enemies[idx]["row"])
		for i in idx:
			if int(sim.enemies[i]["row"]) == row:
				row_index += 1
	var total := 0
	for e in sim.enemies:
		if int(e["row"]) == row:
			total += 1
	var x := 975.0 if row == 0 else 1115.0
	var y := 380.0 + float(row_index - (total - 1)) * 62.0
	return Vector2(x, y)


func _draw() -> void:
	draw_count += 1
	draw_rect(Rect2(0, 0, VIEW_W, VIEW_H), COLOR_BG)
	var field := Rect2(0, TOP_H, VIEW_W, VIEW_H - TOP_H - BOT_H)
	draw_rect(field, COLOR_FLOOR)
	for i in 9:
		var x := float(i) * 160.0
		draw_line(Vector2(x, TOP_H), Vector2(x, field.end.y), COLOR_FLOOR_LINE, 1.0)
	# Centre divider
	var cx := VIEW_W * 0.5
	var dash_y := float(TOP_H) + 8.0
	while dash_y < field.end.y - 8.0:
		draw_line(Vector2(cx, dash_y), Vector2(cx, dash_y + 14.0), Color("#46597a"), 3.0)
		dash_y += 28.0

	for i in sim.enemies.size():
		_draw_unit(sim.enemies[i], unit_pos(1, i))
	for i in sim.heroes.size():
		_draw_unit(sim.heroes[i], unit_pos(0, i))

	for f in _floater_list:
		var alpha := clampf(float(f["life"]) / float(f["max_life"]), 0.0, 1.0)
		var col: Color = f["color"]
		col.a = alpha
		var font_size := 24 if bool(f["big"]) else 18
		draw_string(ThemeDB.fallback_font, Vector2(f["pos"]) + Vector2(-10, -44), str(f["text"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


func _draw_unit(unit: Dictionary, pos: Vector2) -> void:
	var alive := int(unit["hp"]) > 0
	var radius := 44.0 if bool(unit.get("boss", false)) else 34.0
	var col := Color(str(unit["color"])) if alive else Color("#5a6572")
	# shadow
	draw_circle(pos + Vector2(0, radius * 0.85), radius * 0.8, Color(0, 0, 0, 0.25))
	draw_circle(pos, radius, col.darkened(0.35))
	draw_circle(pos, radius - 4.0, col)
	if not alive:
		draw_line(pos - Vector2(radius * 0.5, radius * 0.5), pos + Vector2(radius * 0.5, radius * 0.5), Color("#e8eef7"), 3.0)
		draw_line(pos - Vector2(radius * 0.5, -radius * 0.5), pos + Vector2(radius * 0.5, -radius * 0.5), Color("#e8eef7"), 3.0)
	else:
		var letter := str(unit["name"]).substr(0, 1)
		# Dark Mage would collide with Knight's K only for heroes; enemies use D.
		draw_string(ThemeDB.fallback_font, pos + Vector2(-8, 8), letter,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color("#10151d"))
	var flash := float(unit["flash"])
	if flash > 0.0:
		draw_circle(pos, radius - 2.0, Color(1, 1, 1, flash * 0.55))
	# HP bar
	var w := radius * 2.0
	var ratio := clampf(float(unit["hp"]) / float(unit["max_hp"]), 0.0, 1.0)
	draw_rect(Rect2(pos - Vector2(w * 0.5, radius + 14.0), Vector2(w, 7.0)), Color("#2b1116"))
	draw_rect(Rect2(pos - Vector2(w * 0.5, radius + 14.0), Vector2(w * ratio, 7.0)),
		Color("#46d17a") if ratio > 0.35 else Color("#ff4d4d"))
	# Energy bar
	var eratio := clampf(float(unit["energy"]) / 100.0, 0.0, 1.0)
	draw_rect(Rect2(pos - Vector2(w * 0.5, radius + 4.0), Vector2(w, 4.0)), Color("#1c2735"))
	draw_rect(Rect2(pos - Vector2(w * 0.5, radius + 4.0), Vector2(w * eratio, 4.0)), Color("#ffd166"))
	# Name under the unit
	draw_string(ThemeDB.fallback_font, pos + Vector2(-w * 0.5, radius + 30), str(unit["name"]),
		HORIZONTAL_ALIGNMENT_LEFT, w, 13, COLOR_TEXT.darkened(0.25))
