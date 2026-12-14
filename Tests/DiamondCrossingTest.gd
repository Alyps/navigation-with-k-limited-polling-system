extends SceneTree
const Level = preload("res://TestScenes/MultiDoorLevel.gd")
const Body = preload("res://TestScenes/MultiDoorBody.gd")
const Scene = preload("res://TestScenes/MultiDoorRooms.tscn")

func _init() -> void:
	run.call_deferred()

func spawn(level: Level, source: int, target: int) -> Body:
	var body := Body.new()
	body.level = level
	body.agent_id = source
	body.dispatcher = level.dispatcher
	body.room = source
	body.speed = 180.0
	body.position = level.interests[source][0]
	level.bodies.append(body)
	level.add_child(body)
	body.target_room = target
	body.destination = level.interests[target][0]
	body.navigator.target_position = body.destination
	return body

func run() -> void:
	for mode in [1,2]:
		var level: Level = Scene.instantiate()
		level.scenario = Level.Scenario.Diamond
		level.navigation_mode = mode
		level.agent_count = 0
		root.add_child(level)
		await physics_frame
		await physics_frame
		var x := level.network.nodes[0]
		var a := spawn(level,0,3)
		var b := spawn(level,1,2)
		var held := false
		var released := false
		var near_x := false
		for i in 1800:
			await physics_frame
			assert(level.dispatcher.core.valid())
			# Synchronize approaches to X without moving the discs or changing permits.
			if not held and a.position.distance_to(x) < 60:
				held = true
				a.set_physics_process(false)
				a.step = 0.0
				a.halt()
			if held and not released and b.position.distance_to(x) < 60:
				assert(level.dispatcher.inside.size() == 2)
				released = true
				a.set_physics_process(true)
			if a.position.distance_to(x) < 42 and b.position.distance_to(x) < 42:
				near_x = true
			if level.dispatcher.completed[0] and level.dispatcher.completed[1]:
				break
		assert(near_x and released)
		assert(level.dispatcher.completed[0] and level.dispatcher.completed[1])
		level.queue_free()
		await physics_frame
	print("PASS Diamond: simultaneous A-D and B-C approach at X, both modes")
	quit()
