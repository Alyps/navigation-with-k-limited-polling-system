class_name PollingArea2D
extends Node2D
## N-entry, fixed-batch FIFO dispatcher. Up to K members share the corridor.
@export_range(1, 128) var k_max := 5
var gates: Array[Dictionary] = []
var queues: Array = []
var reservations: Array = []
var pending: Array = []
var permitted: Node2D
var inside: Array = []
var active := -1
var previous := -1
var visits: Array[int] = []
var completed: Array[int] = []
var serial := 0
var visit_size := 0

func configure(definitions: Array[Dictionary]) -> void:
	gates = definitions
	for gate in gates:
		queues.append([])
		reservations.append([])
		visits.append(0)
		completed.append(0)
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
	if entry < 0 or exit_gate < 0 or entry == exit_gate:
		return false
	for list in reservations:
		if list.has(body):
			return false
	if inside.has(body) or reservations[entry].size() >= gates[entry].slots.size():
		return false
	var used: Array[int] = []
	for other in reservations[entry]:
		used.append(other.slot_index)
	var slot := 0
	while used.has(slot):
		slot += 1
	body.entry_gate = entry
	body.exit_gate = exit_gate
	reservations[entry].append(body)
	body.assign_slot(slot, gates[entry].slots[slot])
	return true

func arrive(body: Node2D) -> void:
	if not reservations[body.entry_gate].has(body) or queues[body.entry_gate].has(body):
		return
	body.registration_order = serial
	serial += 1
	queues[body.entry_gate].append(body)

func cancel(body: Node2D) -> bool:
	if inside.has(body):
		return false
	# Controller must stop first, before a permit can be revoked.
	body.halt()
	if permitted == body:
		permitted = null
	pending.erase(body)
	for g in range(gates.size()):
		queues[g].erase(body)
		reservations[g].erase(body)
	return true

func confirm_entry(body: Node2D) -> void:
	assert(permitted == body)
	permitted = null
	queues[active].erase(body)
	reservations[active].erase(body)
	inside.append(body)

func confirm_exit(body: Node2D) -> void:
	assert(inside.has(body))
	inside.erase(body)
	completed[body.entry_gate] += 1

func _physics_process(_delta: float) -> void:
	if active != -1 and pending.is_empty() and permitted == null and inside.is_empty():
		previous = active
		active = -1
	if active == -1:
		if previous == -1:
			var earliest := 9223372036854775807
			for g in range(gates.size()):
				if not queues[g].is_empty() and queues[g][0].registration_order < earliest:
					earliest = queues[g][0].registration_order
					active = g
		else:
			for offset in range(1, gates.size() + 1):
				var g := (previous + offset) % gates.size()
				if not queues[g].is_empty():
					active = g
					break
		if active == -1:
			return
		# Fixed parking cells avoid physical swaps. FIFO is the order of requests,
		# not spatial order: each chosen body leaves its own cell for the gate.
		pending = queues[active].slice(0, mini(maxi(1, k_max), queues[active].size()))
		visit_size = pending.size()
		visits[active] += 1
	# Confirmation of entry releases the next member, not confirmation of exit.
	# The fixed batch bounds occupancy; one outstanding permit preserves entry order.
	if not pending.is_empty() and permitted == null:
		var body: Node2D = pending[0]
		if body.ready_for_entry():
			permitted = pending.pop_front()
			permitted.grant_entry()
