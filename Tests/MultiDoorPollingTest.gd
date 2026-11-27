extends SceneTree
const Dispatcher = preload("res://Objects/Navigation/PollingArea2D.gd")

class FakeBody extends Node2D:
	var entry_gate := -1
	var exit_gate := -1
	var slot_index := -1
	var registration_order := -1
	var granted := false
	func assign_slot(index: int, _point: Vector2) -> void:
		slot_index = index
	func ready_for_entry() -> bool:
		return true
	func grant_entry() -> void:
		granted = true
	func halt() -> void:
		granted = false

func _init() -> void:
	var d := Dispatcher.new()
	var definitions: Array[Dictionary] = []
	for i in range(3):
		definitions.append({"a": Vector2(i * 100, -20), "b": Vector2(i * 100, 20),
			"normal": Vector2.RIGHT if i == 0 else Vector2.LEFT,
			"slots": [Vector2.ZERO, Vector2.ONE, Vector2(2, 2), Vector2(3, 3)]})
	d.configure(definitions)
	d.k_max = 2
	assert(d.detect(PackedVector2Array([Vector2(-10, 0), Vector2(150, 0)])) == Vector2i(0, 1))
	assert(d.detect(PackedVector2Array([Vector2(-10, 40), Vector2(150, 40)])) == Vector2i(-1, -1))
	var agents: Array[FakeBody] = []
	for i in range(6):
		var body := FakeBody.new()
		agents.append(body)
		assert(d.reserve(body, i / 2, (i / 2 + 1) % 3))
		d.arrive(body)
	d._physics_process(0)
	assert(d.active == 0 and d.visit_size == 2 and d.permitted == agents[0])
	var late := FakeBody.new()
	agents.append(late)
	assert(d.reserve(late, 0, 2))
	d.arrive(late)
	d.k_max = 5
	assert(d.pending == [agents[1]])
	d._physics_process(0)
	assert(d.active == 0 and d.permitted == agents[0])
	d.confirm_entry(agents[0])
	d._physics_process(0)
	assert(d.permitted == agents[1] and d.active == 0)
	assert(not d.cancel(agents[0]))
	d.confirm_entry(agents[1])
	assert(d.inside.size() == 2)
	d._physics_process(0)
	assert(d.active == 0 and d.permitted == null and d.pending.is_empty())
	d.confirm_exit(agents[1])
	d._physics_process(0)
	assert(d.active == 0) # Cannot switch while the other member remains inside.
	d.confirm_exit(agents[0])
	d._physics_process(0)
	assert(d.active == 1 and d.permitted == agents[2])
	assert(d.cancel(agents[2]))
	d._physics_process(0)
	d.confirm_entry(agents[3])
	d.confirm_exit(agents[3])
	d._physics_process(0)
	assert(d.active == 2 and d.permitted == agents[4])
	d.confirm_entry(agents[4])
	d.confirm_exit(agents[4])
	d._physics_process(0)
	d.confirm_entry(agents[5])
	d.confirm_exit(agents[5])
	d._physics_process(0)
	assert(d.active == 0 and d.permitted == late)
	d.confirm_entry(late)
	d.confirm_exit(late)
	d._physics_process(0)
	assert(d.active == -1 and d.inside.is_empty())
	for body in agents:
		body.free()
	d.free()
	print("PASS N-entry dispatcher: intersections, FIFO, frozen batch, cancellation, occupancy, cyclic service")
	quit()
