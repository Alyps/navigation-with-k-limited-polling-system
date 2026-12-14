class_name PollingArea2D
extends Node2D
const Dispatcher = preload("PollingDispatcher.gd")
const Gate = preload("PollingGate.gd")
const Graph = preload("PollingGraph.gd")
var core: Dispatcher
var k_max := 5
var gates: Array[Dictionary]
var controls: Array[Gate] = []
# Reservations include approaching bodies. Only members of lines own slots.
var reservations := []
var lines := []
var dirty_gates := {}
var inside := []
var completed := PackedInt32Array()
var actors := {}
var arrivals := []
var moves := []
var entries := []
var cost_us := 0

func configure(definitions: Array[Dictionary], graph: Graph, extended: bool) -> void:
	gates = definitions
	core = Dispatcher.new(graph, extended)
	core.event.connect(_on_event)
	for gate in gates:
		controls.append(Gate.new())
		reservations.append([])
		lines.append([])
	completed.resize(gates.size())
	process_physics_priority = 100

## Ordered segment intersections detect intent even if no path vertex is inside.
func detect(path: PackedVector2Array) -> Vector2i:
	var entry := -1
	for i in range(1, path.size()):
		var hits: Array[Dictionary] = []
		for g in range(gates.size()):
			var gate: Dictionary = gates[g]
			var hit = Geometry2D.segment_intersects_segment(path[i - 1], path[i], gate.a, gate.b)
			if hit != null:
				var direction: float = (path[i] - path[i - 1]).dot(gate.normal)
				if absf(direction) > 0.001:
					hits.append({"gate": g, "distance": path[i - 1].distance_squared_to(hit), "enter": direction > 0})
		hits.sort_custom(func(a, b): return a.distance < b.distance)
		for hit in hits:
			if entry == -1 and hit.enter:
				entry = hit.gate
			elif entry != -1 and not hit.enter:
				return Vector2i(entry, hit.gate)
	return Vector2i(-1, -1)

func reserve(body: Node2D, entry: int, exit_gate: int) -> bool:
	if core.graph.route(entry, exit_gate).is_empty() or actors.has(body.agent_id):
		return false
	if reservations[entry].size() >= gates[entry].slots.size():
		return false
	actors[body.agent_id] = body
	body.entry_gate = entry
	body.exit_gate = exit_gate
	reservations[entry].append(body)
	var tail: int = lines[entry].size()
	body.assign_slot(tail, gates[entry].slots[tail])
	return true

func arrive(body: Node2D) -> void:
	if reservations[body.entry_gate].has(body) and not arrivals.has(body.agent_id):
		arrivals.append(body.agent_id)

func _remove_from_line(body: Node2D) -> void:
	var gate: int = body.entry_gate
	reservations[gate].erase(body)
	lines[gate].erase(body)
	dirty_gates[gate] = true

func _refresh_line(gate: int) -> void:
	var line: Array = lines[gate]
	var slots: Array = gates[gate].slots
	for i in line.size():
		if line[i].slot_index != i:
			line[i].assign_slot(i, slots[i])
	# Approaching agents aim for the first vacant place, never a hole near the head.
	for body in reservations[gate]:
		if not body.registered and body.slot_index != line.size():
			body.assign_slot(line.size(), slots[line.size()])

func cancel(body: Node2D) -> bool:
	var id: int = body.agent_id
	if actors.get(id) != body or (core.requests.has(id) and not core.cancel(id)):
		return false
	body.halt()
	body.registered = false
	arrivals.erase(id)
	actors.erase(id)
	_remove_from_line(body)
	return true

func _on_event(kind: String, r: Dispatcher.Request, _step: int) -> void:
	if kind == "admit":
		var body: Node2D = actors[r.agent]
		body.ticket = r
		controls[r.source].waiting.append(body)

func confirm_entry(body: Node2D) -> void:
	controls[body.entry_gate].entered(body)
	_remove_from_line(body)
	inside.append(body)
	entries.append(body.ticket.token)

func cleared(body: Node2D, step: int, exiting: bool) -> void:
	moves.append([body.ticket.token, step, exiting])

func _physics_process(_delta: float) -> void:
	core.tick += 1
	var start := Time.get_ticks_usec()
	moves.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	for move in moves:
		core.clear_edge(move[0], move[1])
		if move[2]:
			var r: Dispatcher.Request = core.active[move[0]]
			if core.finish(move[0]):
				var body: Node2D = actors[r.agent]
				inside.erase(body)
				actors.erase(r.agent)
				completed[r.source] += 1
				body.ticket = null
	moves.clear()
	entries.sort()
	for token in entries:
		core.enter(token)
	entries.clear()
	arrivals.sort()
	for id in arrivals:
		var body: Node2D = actors[id]
		var gate: int = body.entry_gate
		# Resolve simultaneous arrivals by ID. A moving tail invalidates stale arrivals.
		if body.registered or body.slot_index != lines[gate].size():
			continue
		if core.register(id, gate, body.exit_gate) != null:
			body.registered = true
			lines[gate].append(body)
			dirty_gates[gate] = true
	arrivals.clear()
	for gate in dirty_gates:
		_refresh_line(gate)
	dirty_gates.clear()
	core.dispatch(k_max)
	cost_us = Time.get_ticks_usec() - start
	for i in gates.size():
		controls[i].launch(gates[i])
