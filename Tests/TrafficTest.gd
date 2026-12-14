extends SceneTree

func _init() -> void:
	run.call_deferred()

func run() -> void:
	for name in ["MainStreetHub","HospitalCross"]:
		var hub: bool = name == "MainStreetHub"
		var expected := 12 if hub else 32
		var pairs := {}
		var baseline := []
		for mode in [0,1,2]:
			var level = load("res://TestScenes/" + name + ".tscn").instantiate()
			level.navigation_mode = mode
			root.add_child(level)
			var graph = level.dispatcher.core.graph
			var bridge: int = graph.edges.find(Vector2i(9,12)) if not hub else graph.edges.find(Vector2i(6,10))
			assert(bridge >= 0)
			var sequence := []
			for body in level.bodies:
				for trip in 100:
					var src: int = body.room
					var dst: int = body.target_room
					if hub:
						assert((src == 6) != (dst == 6))
					else:
						assert((src < 4) != (dst < 4))
					var sign_dir := 1 if (src == 6 if hub else src < 4) else -1
					assert(graph.route(src,dst).has(Vector2i(bridge,sign_dir)))
					pairs[Vector2i(src,dst)] = true
					sequence.append(body.destination)
					body.room = dst
					body.choose_destination()
			assert(pairs.size() == expected)
			if mode == 0:
				baseline = sequence
			else:
				assert(sequence == baseline)
			level.free()
		print("PASS ", name, " pairs=", pairs.size(), " 40 agents x 100 goals x 3 modes")
	quit()
