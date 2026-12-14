extends RefCounted
const Graph = preload("PollingGraph.gd")
const Map = preload("ReservationMap.gd")
const Request = preload("PollingRequest.gd")

signal event(kind: String, request: Request, step: int)
signal batch(primary: int, extras: int)

var graph: Graph
var extended: bool
var k_max_b := 5
var queues := []
var requests := {} # agent -> live request, including the frozen plan
var active := {} # token -> admitted request, including agents still outside
var current: Map
var pending: Map
var conflicts := PackedByteArray()
var conflict_count := 0
var plan: Array[Request] = []
var main := -1
var last := -1
var _limits := PackedInt32Array()
var _order := PackedInt32Array()
var _slot := -1
var primary_size := 0
var serial := 0
var tick := 0
var errors := 0
var visits := PackedInt32Array()

func _init(network: Graph, mode_b := false) -> void:
	graph = network
	extended = mode_b
	current = Map.new(graph.edges.size())
	pending = Map.new(graph.edges.size())
	conflicts.resize(graph.edges.size())
	visits.resize(graph.gate_count)
	for i in graph.gate_count:
		queues.append([])

# Public gate numbers start at 1. Keep an empty order for oldest-first startup.
func configure_polling(limits: PackedInt32Array, order: PackedInt32Array) -> bool:
	if serial != 0 or limits.size() > queues.size():
		return false
	for value in limits:
		if value < 0:
			return false
	var seen := {}
	for number in order:
		if number < 1 or number > queues.size():
			return false
		seen[number] = true
	if not order.is_empty() and seen.size() != queues.size():
		return false
	_limits = limits.duplicate()
	_order = order.duplicate()
	return true

func limit_for(gate: int, fallback: int) -> int:
	return _limits[gate] if gate < _limits.size() and _limits[gate] > 0 else maxi(1, fallback)

func service_order() -> PackedInt32Array:
	return _order.duplicate()

func _gate_at(slot: int) -> int:
	return slot % queues.size() if _order.is_empty() else _order[slot % _order.size()] - 1

func _cycle_size() -> int:
	return queues.size() if _order.is_empty() else _order.size()

# The adapter submits each tick's registrations in ascending agent order.
func register(agent: int, source: int, target: int) -> Request:
	var path := graph.route(source, target)
	if path.is_empty() or requests.has(agent):
		return null
	serial += 1
	var r := Request.new(serial, agent, source, target, path, tick)
	requests[agent] = r
	queues[source].append(r)
	event.emit("register", r, -1)
	return r

func cancel(agent: int) -> bool:
	var r: Request = requests.get(agent)
	if r == null or r.planned >= 0:
		return false
	queues[r.source].erase(r)
	requests.erase(agent)
	event.emit("cancel", r, -1)
	return true

func _select() -> int:
	var chosen := -1
	for offset in _cycle_size():
		var slot := (_slot + 1 + offset) % _cycle_size()
		var gate := _gate_at(slot)
		if queues[gate].is_empty():
			continue
		if _slot >= 0 or not _order.is_empty():
			chosen = slot
			break
		if chosen < 0 or queues[gate][0].token < queues[chosen][0].token:
			chosen = slot
	if chosen < 0:
		return -1
	# A frozen plan resumes without selecting a second time.
	_slot = chosen
	return _gate_at(_slot)

func _include(r: Request) -> void:
	var accepted := pending.add(r.path)
	assert(accepted)
	r.planned = tick
	plan.append(r)
	event.emit("plan", r, -1)

func _compatible(r: Request) -> bool:
	for link: Vector2i in r.path:
		if current.counts[link.x] * link.y < 0 and not conflicts[link.x]:
			return false
	return pending.accepts(r.path)

func _build(k: int) -> void:
	primary_size = mini(limit_for(main, k), queues[main].size())
	for j in primary_size:
		_include(queues[main][j])
	for e in conflicts.size():
		if current.counts[e] * pending.counts[e] < 0:
			conflicts[e] = 1
			conflict_count += 1
	if extended and k_max_b != 0:
		_collect_extras()

func _collect_extras() -> void:
	# Give the other queues first access, then resume after the primary prefix.
	var seen := {}
	var cycle := _cycle_size()
	for offset in range(1, cycle + 1):
		var gate := _gate_at(_slot + offset)
		if (gate == main and offset < cycle) or seen.has(gate):
			continue
		seen[gate] = true
		var q: Array = queues[gate]
		for j in range(primary_size if gate == main else 0, q.size()):
			if not _compatible(q[j]):
				break
			_include(q[j])
			if k_max_b >= 0 and plan.size() - primary_size >= k_max_b:
				return

func dispatch(k: int) -> void:
	# Non-recursive. Each successful iteration consumes at least one request.
	while true:
		if plan.is_empty():
			main = _select()
			if main < 0:
				return
			_build(k)
		if conflict_count > 0:
			return
		var granted := plan
		current.merge(pending.counts)
		for r in granted:
			var head: Request = queues[r.source].pop_front()
			assert(head == r)
			r.admitted = tick
			active[r.token] = r
		last = main
		visits[last] += 1
		main = -1
		plan = []
		pending.counts.fill(0)
		batch.emit(primary_size, granted.size() - primary_size)
		primary_size = 0
		for r in granted:
			event.emit("admit", r, -1)

func enter(token: int) -> void:
	var r: Request = active[token]
	assert(r.entered < 0)
	r.entered = tick
	event.emit("entry", r, -1)

func clear_edge(token: int, step: int) -> void:
	var r: Request = active.get(token)
	if r == null or step < r.cursor:
		return
	if step != r.cursor or step >= r.path.size() or r.entered < 0:
		errors += 1
		return
	var link: Vector2i = r.path[step]
	current.release(link)
	r.cursor += 1
	if current.counts[link.x] == 0 and conflicts[link.x]:
		conflicts[link.x] = 0
		conflict_count -= 1
	event.emit("clear", r, step)

func finish(token: int) -> bool:
	var r: Request = active.get(token)
	if r == null or r.cursor != r.path.size():
		return false
	r.exited = tick
	active.erase(token)
	requests.erase(r.agent)
	event.emit("exit", r, -1)
	return true

# Independent reconstruction from the remaining routes, for tests only.
func valid() -> bool:
	var expected := Map.new(conflicts.size())
	var planned := Map.new(conflicts.size())
	for r: Request in active.values():
		if not expected.add(r.path.slice(r.cursor)):
			return false
	for r in plan:
		if not planned.add(r.path):
			return false
	var count := 0
	for e in conflicts.size():
		var flag := int(expected.counts[e] * planned.counts[e] < 0)
		if conflicts[e] != flag:
			return false
		count += flag
	return count == conflict_count and current.counts == expected.counts and pending.counts == planned.counts
