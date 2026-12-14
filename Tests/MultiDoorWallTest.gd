extends SceneTree
const Level = preload("res://TestScenes/MultiDoorLevel.gd")
const Body = preload("res://TestScenes/MultiDoorBody.gd")

func _init() -> void:
	run.call_deferred()

func run() -> void:
	var completed := 0
	var layout := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--layout="):
			layout = arg.get_slice("=",1).to_int()
	for mode in [0, 1, 2]:
		var level := Level.new()
		level.layout = layout
		if layout == Level.Layout.Kind.GRAND_HALL:
			level.scenario = Level.Scenario.GrandHall
		level.agent_count = 0
		level.navigation_mode = mode
		root.add_child(level)
		await physics_frame
		await physics_frame
		for source in level.rooms.size():
			for target in level.rooms.size():
				if not level.destinations[source].has(target):
					continue
				for corner in level.interests[target].size():
					var body := Body.new()
					body.level = level
					body.dispatcher = level.dispatcher
					body.polling_enabled = mode != 0
					body.room = source
					body.position = level.interests[source][(corner+1) % level.interests[source].size()]
					body.speed = 600.0
					level.add_child(body)
					level.bodies.append(body)
					body.target_room = target
					body.destination = level.interests[target][corner]
					body.navigator.target_position = body.destination
					var ticks := 0
					while body.completed_trips == 0 and ticks < 1800:
						await physics_frame
						ticks += 1
					if body.completed_trips == 0:
						push_error("Wall route failed: mode=%d source=%d target=%d corner=%d pos=%s next=%s" % [mode, source, target, corner, body.position, body.next])
						quit(1)
						return
					completed += 1
					body.set_physics_process(false)
					# The frame may already have reserved the following random trip.
					if mode != 0:
						level.dispatcher.cancel(body)
					level.bodies.erase(body)
					body.queue_free()
					await physics_frame
		level.queue_free()
		await physics_frame
	print("PASS wall routes: %d crossings, allowed pairs / all goals / all three modes, speed=600" % completed)
	quit()
