extends SceneTree
# Headless outcome stats: godot --headless -s tools/sim.gd
func _init() -> void:
	var g = load("res://scripts/game.gd").new()
	g._setup_fielders()
	for spread in [0.06, 0.1, 0.2]:
		var counts := {}
		for i in 600:
			var err := randf_range(-spread, spread)
			var hp: Array = g._hit_params(err, true)
			g._launch(Vector3(0, 0.9, 0.35), hp[0], hp[1], hp[2], hp[3])
			counts[g.outcome] = counts.get(g.outcome, 0) + 1
		print("timing within +/-", spread, "s: ", counts)
	g.free()
	quit()
