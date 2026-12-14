extends RefCounted
const Graph = preload("PollingGraph.gd")
const Map = preload("ReservationMap.gd")
const Request = preload("PollingRequest.gd")

signal event(kind: String, request: Request, step: int)
signal batch(primary: int, extras: int)

var graph: Graph
var extended: bool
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
	var first := -1
	for offset in queues.size():
		var i := (last + 1 + offset) % queues.size()
		if queues[i].is_empty():
			continue
		if last >= 0:
			return i
		if first < 0 or queues[i][0].token < queues[first][0].token:
			first = i
	return first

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
	primary_size = mini(k, queues[main].size())
	for j in primary_size:
		_include(queues[main][j])
	for e in conflicts.size():
		if current.counts[e] * pending.counts[e] < 0:
			conflicts[e] = 1
			conflict_count += 1
	if extended:
		for offset in range(1, queues.size()):
			var q: Array = queues[(main + offset) % queues.size()]
			for j in mini(k, q.size()):
				if not _compatible(q[j]):
					break
				_include(q[j])

func dispatch(k: int) -> void:
	# Non-recursive. Each successful iteration consumes at least one request.
	while true:
		if plan.is_empty():
			main = _select()
			if main < 0:
				return
			_build(maxi(1, k))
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
