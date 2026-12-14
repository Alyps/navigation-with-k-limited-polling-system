extends SceneTree

class Client extends Node2D:
	var agent_id: int
	var entry_gate: int
	var exit_gate: int
	var registered := false
	var slot_index := -1
	var slot_position: Vector2
	var ticket: PollingArea2D.Dispatcher.Request
	var radius := 7.0
	var launched := false

	func assign_slot(index: int, point: Vector2) -> void:
		slot_index = index
		slot_position = point

	func ready_for_entry() -> bool:
		return registered and slot_index == 0 and position == slot_position

	func grant_entry() -> void:
		launched = true

	func halt() -> void:
		pass

func _init() -> void:
	for extended in [false, true]:
		check_line(extended)
	print("PASS ordered positions A/B: simultaneous arrival, capacity, cancellation, advance and release")
	quit()

func check_line(extended: bool) -> void:
	var area := PollingArea2D.new()
	var slots := [Vector2(-40, 30), Vector2(-80, 30), Vector2(-120, 30)]
	var graph := PollingArea2D.Graph.new([Vector2.ZERO, Vector2(100, 0)], [Vector2i(0, 1)], 2)
	area.configure([{"slots": slots, "center": Vector2.ZERO, "normal": Vector2.RIGHT},
		{"slots": [], "center": Vector2(100, 0), "normal": Vector2.LEFT}], graph, extended)
	var clients: Array[Client] = []
	for id in 4:
		var client := Client.new()
		client.agent_id = id
		clients.append(client)
		area.add_child(client)
	for id in [2, 1, 0]:
		assert(area.reserve(clients[id], 0, 1))
		clients[id].position = slots[0]
		area.arrive(clients[id])
	assert(not area.reserve(clients[3], 0, 1))
	area._physics_process(0)
	assert(area.lines[0] == [clients[0]] and clients[0].launched)
	assert(clients[1].slot_index == 1 and clients[2].slot_index == 1)
	assert(area.cancel(clients[2]))
	assert(area.reserve(clients[3], 0, 1))
	for id in [1, 3]:
		clients[id].position = clients[id].slot_position
		area.arrive(clients[id])
		area._physics_process(0)
	assert(area.lines[0] == [clients[0], clients[1], clients[3]])
	assert(not area.cancel(clients[1]))
	clients[0].position = Vector2(20, 0)
	area.confirm_entry(clients[0])
	area._physics_process(0)
	assert(clients[1].slot_position == slots[0] and clients[3].slot_position == slots[1])
	assert(not clients[1].launched)
	clients[1].position = slots[0]
	area._physics_process(0)
	assert(clients[1].launched and not clients[3].launched and area.core.valid())
	area.free()
