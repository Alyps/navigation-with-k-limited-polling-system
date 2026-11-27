extends SceneTree
const Body = preload("res://TestScenes/MultiDoorBody.gd")

class TestLevel extends Node2D:
	var interests: Array = []

func _init() -> void:
	var level := TestLevel.new()
	for room in range(6):
		level.interests.append([Vector2(room, 0), Vector2(room, 1)])
	for agent_id in range(40):
		var ordinary := make_body(level, agent_id, false)
		var polling := make_body(level, agent_id, true)
		for trip in range(100):
			var previous_room: int = ordinary.room
			ordinary.choose_destination()
			# Unrelated agents may consume any amount of global randomness.
			for unused in range(trip % 7):
				randi()
			polling.choose_destination()
			assert(ordinary.target_room != previous_room)
			assert(ordinary.target_room == polling.target_room)
			assert(ordinary.destination == polling.destination)
			ordinary.room = ordinary.target_room
			polling.room = polling.target_room
		ordinary.free()
		polling.free()
	level.free()
	print("PASS mode-independent goals: 40 agents x 100 trips")
	quit()

func make_body(level: Node2D, agent_id: int, polling: bool) -> CharacterBody2D:
	var body := Body.new()
	body.level = level
	body.polling_enabled = polling
	body.room = agent_id % 6
	body.route_seed = 42 + agent_id * 1000003
	body.route_rng.seed = body.route_seed
	body.navigator = NavigationAgent2D.new()
	body.add_child(body.navigator)
	return body
