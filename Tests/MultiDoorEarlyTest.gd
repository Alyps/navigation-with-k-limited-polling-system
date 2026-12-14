extends SceneTree
const Level = preload("res://TestScenes/MultiDoorLevel.gd")
const Body = preload("res://TestScenes/MultiDoorBody.gd")

func _init() -> void:
	run.call_deferred()

func spawn(level: Level, id: int, source: int, target: int) -> Body:
	var body := Body.new()
	body.level = level
	body.agent_id = id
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
		var level := Level.new()
		level.navigation_mode = mode
		level.agent_count = 0
		root.add_child(level)
		await physics_frame
		await physics_frame
		var first := spawn(level,0,2,1)
		var core := level.dispatcher.core
		for i in 600:
			await physics_frame
			if first.state == Body.State.CROSS:
				break
		assert(first.state == Body.State.CROSS and first.ticket.cursor == 0)
		first.set_physics_process(false)
		first.step = 0.0
		first.halt()
		var second := spawn(level,1,4,2)
		for i in 420:
			await physics_frame
			assert(core.current.counts[3] == 1 and second.ticket == null and core.valid())
		assert(core.conflict_count == 1 and level.metrics.stalls > 0)
		first.set_physics_process(true)
		for i in 300:
			await physics_frame
			if second.ticket != null:
				break
		assert(second.ticket != null and first.state == Body.State.CROSS)
		assert(first.ticket.cursor == 1 and core.current.counts[3] == -1)
		assert(first.position.y - first.radius >= level.centers[0].y - Level.HALF_PASSAGE)
		level.queue_free()
		await physics_frame
	print("PASS physical A/B: stopped agent retained reservation, early admission after full clearance")
	quit()
