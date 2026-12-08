class_name AutoUI
extends CanvasLayer

## HUD for the auto-battler: top resources bar, battle log, idle earnings and
## the upgrade shop row. Refreshed from game state every frame.

const VIEW_W := 1280
const BOT_Y := 720 - 150

const DARK := Color("#121926")
const PANEL := Color("#0d1219")
const TEXT := Color("#e8eef7")
const DIM := Color("#8fa3c0")
const GOLD := Color("#ffd166")
const GREEN := Color("#3ddc84")

var game: AutoGame = null

var wave_label: Label = null
var gold_label: Label = null
var xp_label: Label = null
var log_label: Label = null
var idle_label: Label = null
var auto_button: Button = null
var speed_button: Button = null
var might_button: Button = null
var vitality_button: Button = null
var greed_button: Button = null
var collect_button: Button = null


func _ready() -> void:
	layer = 10
	_build()
	game = get_node("../Game") as AutoGame
	if game != null:
		game.attach_ui(self)


func _build() -> void:
	_rect(Vector2(0, 0), Vector2(VIEW_W, 84), DARK)
	_rect(Vector2(0, 83), Vector2(VIEW_W, 1), Color("#33415c"))

	wave_label = _label(Vector2(24, 12), Vector2(420, 34), 26, TEXT)
	xp_label = _label(Vector2(24, 50), Vector2(560, 24), 15, DIM)
	gold_label = _label(Vector2(VIEW_W - 420, 18), Vector2(396, 34), 24, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	var gold_hint := _label(Vector2(VIEW_W - 420, 54), Vector2(396, 20), 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	gold_hint.text = "gold funds party upgrades"

	_rect(Vector2(0, BOT_Y), Vector2(VIEW_W, 150), PANEL)
	_rect(Vector2(0, BOT_Y), Vector2(VIEW_W, 1), Color("#33415c"))

	log_label = _label(Vector2(24, BOT_Y + 8), Vector2(760, 86), 14, TEXT)
	log_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	idle_label = _label(Vector2(24, BOT_Y + 96), Vector2(760, 24), 15, GREEN)

	auto_button = _button(Vector2(812, BOT_Y + 10), Vector2(140, 40), "AUTO")
	auto_button.pressed.connect(func() -> void: game.toggle_auto())
	speed_button = _button(Vector2(964, BOT_Y + 10), Vector2(100, 40), "1x")
	speed_button.pressed.connect(func() -> void: game.cycle_speed())

	might_button = _button(Vector2(812, BOT_Y + 60), Vector2(210, 40), "Might")
	might_button.pressed.connect(func() -> void: game.buy_upgrade("might"))
	vitality_button = _button(Vector2(1034, BOT_Y + 60), Vector2(222, 40), "Vitality")
	vitality_button.pressed.connect(func() -> void: game.buy_upgrade("vitality"))

	greed_button = _button(Vector2(812, BOT_Y + 108), Vector2(210, 34), "Greed")
	greed_button.pressed.connect(func() -> void: game.buy_upgrade("greed"))
	collect_button = _button(Vector2(1034, BOT_Y + 108), Vector2(222, 34), "COLLECT IDLE")
	collect_button.pressed.connect(func() -> void: game.collect_idle())


func refresh(g: AutoGame) -> void:
	if g == null or wave_label == null:
		return
	var sim := g.sim
	var hero_txt := "Party Lv %d · %d/%d XP to next" % [g.level, g.xp, AutoSim.xp_for_level(g.level)]
	wave_label.text = "Wave %d" % g.wave
	xp_label.text = hero_txt
	gold_label.text = "%d gold   ·   %d waves won" % [g.gold, g.waves_won]
	log_label.text = g.log_text()
	idle_label.text = "Idle earnings pending: %d gold · %d XP (also accrues while you are away)" % [
		int(g.pending_idle.x), int(g.pending_idle.y)]

	auto_button.text = "AUTO ON" if g.auto_on else "AUTO OFF"
	speed_button.text = "%dx" % g.speed
	might_button.text = "Might Lv%d — %dg" % [sim.might_lvl, sim.hero_upgrade_cost("might", sim.might_lvl)]
	vitality_button.text = "Vitality Lv%d — %dg" % [sim.vitality_lvl, sim.hero_upgrade_cost("vitality", sim.vitality_lvl)]
	greed_button.text = "Greed Lv%d — %dg" % [sim.greed_lvl, sim.hero_upgrade_cost("greed", sim.greed_lvl)]
	collect_button.text = "COLLECT (%dg)" % int(g.pending_idle.x)

	might_button.modulate = Color.WHITE if g.gold >= sim.hero_upgrade_cost("might", sim.might_lvl) else Color(0.7, 0.7, 0.7)
	vitality_button.modulate = Color.WHITE if g.gold >= sim.hero_upgrade_cost("vitality", sim.vitality_lvl) else Color(0.7, 0.7, 0.7)
	greed_button.modulate = Color.WHITE if g.gold >= sim.hero_upgrade_cost("greed", sim.greed_lvl) else Color(0.7, 0.7, 0.7)


# ------------------------------------------------------------------ widgets

func _rect(pos: Vector2, size: Vector2, col: Color) -> ColorRect:
	var r := ColorRect.new()
	r.position = pos
	r.size = size
	r.color = col
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	return r


func _label(pos: Vector2, size: Vector2, font_size: int, col: Color, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l


func _button(pos: Vector2, size: Vector2, text: String) -> Button:
	var b := Button.new()
	b.position = pos
	b.size = size
	b.text = text
	b.focus_mode = Control.FOCUS_NONE

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#1e2836")
	normal.border_color = Color("#3b465c")
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(6)

	var hover := normal.duplicate()
	hover.bg_color = Color("#2a3648")
	var pressed := normal.duplicate()
	pressed.bg_color = Color("#35445a")

	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_font_size_override("font_size", 14)
	add_child(b)
	return b
