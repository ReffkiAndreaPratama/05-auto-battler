extends Node

## Captures a real screenshot of a mid-battle moment.
##   Godot --path . res://tests/screenshot.tscn
## Writes res://docs/screenshot.png and quits.

const OUT := "res://docs/screenshot.png"

var game: AutoGame = null
var _frames := 0
var _setup_done := false


func _ready() -> void:
	var packed := load("res://scenes/main.tscn")
	add_child(packed.instantiate())
	DirAccess.make_dir_recursive_absolute("res://docs")


func _process(_delta: float) -> void:
	game = get_node_or_null("Main/Game") as AutoGame
	if game == null:
		push_error("scene nodes missing")
		get_tree().quit(1)
		return

	if not _setup_done:
		_setup_done = true
		game.auto_on = false
		game.sim.heroes = game.sim.make_heroes()
		game.sim.start_wave(4)
		# Grind the battle to a lively mid-point with floaters in flight.
		for i in 260:
			if not game.sim.battle_active:
				break
			game.sim.step(AutoSim.STEP_DT)
			if i % 26 == 0:
				game._drain_events()
		game._drain_events()
		game.gold = 1234
		game.pending_idle = Vector2(864, 321)
		game.sync_ui()
		game.queue_redraw()
		return

	_frames += 1
	if _frames < 18:
		return

	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(OUT)
	if err != OK:
		push_error("could not save screenshot")
		get_tree().quit(1)
		return
	print("screenshot written: ", OUT, "  (", img.get_width(), "x", img.get_height(), ")")
	get_tree().quit(0)
