extends SceneTree
const D = preload("res://Objects/Navigation/PollingDispatcher.gd")
const Area = preload("res://Objects/Navigation/PollingArea2D.gd")

func _init() -> void:
	var graph := D.Graph.new([Vector2.LEFT, Vector2.UP, Vector2(2,-1), Vector2(2,1), Vector2.ZERO, Vector2.RIGHT],
		[Vector2i(0,4), Vector2i(1,4), Vector2i(4,5), Vector2i(5,2), Vector2i(5,3)], 4)
	var area := Area.new()
	area.configure([{"a":Vector2(0,-1),"b":Vector2(0,1),"normal":Vector2.RIGHT},
		{"a":Vector2(1,-1),"b":Vector2(1,1),"normal":Vector2.LEFT}], graph, false)
	assert(area.detect(PackedVector2Array([Vector2.LEFT, Vector2(2,0)])) == Vector2i(0,1))
	area.free()
	for mode in [false, true]:
		_example(graph, mode)
		_stress(graph, mode)
	_schedule()
	_extras(graph)
	_fifo(graph)
	_early(graph)
	_cycle()
	print("PASS polling A/B: section 7, FIFO, custom limits and cyclic visits, counters, early admission, cycles, stress")
	quit()

func _example(graph: D.Graph, mode: bool) -> void:
	var d := D.new(graph, mode)
	var old := d.register(0,2,0)
	d.dispatch(2)
	d.enter(old.token)
	for i in 2:
		d.register(i+1,0,3)
	var extra := d.register(3,1,3)
	var refused := d.register(4,1,2)
	var behind := d.register(5,1,3)
	d.dispatch(2)
	assert(d.main == 0 and d.last == 2 and d.primary_size == 2)
	assert(d.plan.size() == (3 if mode else 2) and d.plan.has(extra) == mode)
	assert(d.conflicts == PackedByteArray([1,0,1,0,0]) and d.valid())
	assert(not d.cancel(1) and not d.cancel(0))
	d.clear_edge(old.token,0)
	d.clear_edge(old.token,0)
	d.register(6,0,3)
	d.dispatch(10)
	assert(refused.planned < 0 and behind.planned < 0 and d.primary_size == 2 and d.valid())
	d.clear_edge(old.token,1)
	assert(d.conflict_count == 1)
	d.clear_edge(old.token,2)
	assert(d.finish(old.token))
	# Record first admission separately: dispatch drains all compatible batches.
	var sizes := []
	d.batch.connect(func(n, m): sizes.append(n+m))
	d.dispatch(10)
	assert(sizes[0] == (3 if mode else 2) and d.valid())

func _early(graph: D.Graph) -> void:
	var d := D.new(graph)
	assert(d.register(1,0,0) == null)
	var one := d.register(1,0,2)
	var two := d.register(2,0,2)
	assert(d.register(1,0,3) == null)
	d.dispatch(1)
	assert(d.visits[0] == 2 and d.active.size() == 2)
	d.enter(one.token)
	d.enter(two.token)
	var opposite := d.register(3,1,0)
	d.dispatch(2)
	d.clear_edge(one.token,0)
	d.dispatch(2)
	assert(opposite.admitted < 0 and d.current.counts[0] == 1)
	d.clear_edge(two.token,0)
	d.dispatch(2)
	assert(opposite.admitted >= 0 and d.active.size() == 3 and d.valid())
	d.clear_edge(two.token,2)
	assert(d.errors == 1 and d.valid())

func _cycle() -> void:
	var g := D.Graph.new([Vector2.ZERO,Vector2.ONE,Vector2.RIGHT,Vector2.DOWN,Vector2.UP],
		[Vector2i(0,2),Vector2i(0,3),Vector2i(2,1),Vector2i(3,1)],5)
	assert(g.route(0,1) == [Vector2i(0,1),Vector2i(2,1)] and g.route(0,4).is_empty())
	for i in 5:
		var m := D.Map.new(4)
		for j in 5:
			assert(m.add(g.route(i,j)))

func _stress(graph: D.Graph, mode: bool) -> void:
	var d := D.new(graph, mode)
	var rng := RandomNumberGenerator.new()
	rng.seed = 420
	for t in 1500:
		d.tick = t
		for r: D.Request in d.active.values():
			if r.entered < 0:
				d.enter(r.token)
			if rng.randf() < 0.6:
				d.clear_edge(r.token, r.cursor)
				if r.cursor == r.path.size():
					assert(d.finish(r.token))
		if t < 1200:
			for i in 3:
				d.register(rng.randi_range(0,39),rng.randi_range(0,3),rng.randi_range(0,3))
		d.dispatch(rng.randi_range(1,5))
		assert(d.valid() and d.errors == 0)
	assert(d.requests.is_empty())

func _fifo(graph: D.Graph) -> void:
	var d := D.new(graph, true)
	var removed := d.register(0,0,2)
	assert(d.cancel(removed.agent))
	var a := d.register(1,0,2)
	var refused := d.register(2,2,0)
	var blocked := d.register(3,2,3)
	var accepted := d.register(4,3,2)
	d.dispatch(2)
	assert(a.admitted >= 0 and accepted.admitted >= 0)
	assert(refused.admitted < 0 and blocked.admitted < 0 and d.last == 0)
	assert(d.main == 2 and d.plan == [refused,blocked] and d.valid())
	var late := d.register(5,1,0)
	assert(late.planned < 0)
	for r in [a,accepted]:
		d.enter(r.token)
		for index in r.path.size():
			d.clear_edge(r.token,index)
		assert(d.finish(r.token))
	d.dispatch(1)
	assert(d.visits[2] == 1 and d.last == 1 and d.valid())

func _schedule() -> void:
	var graph := D.Graph.new([Vector2.LEFT, Vector2.UP, Vector2.RIGHT, Vector2.ZERO],
		[Vector2i(0,3), Vector2i(1,3), Vector2i(2,3)], 3)
	var d := D.new(graph)
	assert(not d.configure_polling([], [1,2,1]))
	assert(not d.configure_polling([], [1,2,3,4]))
	assert(not d.configure_polling([-1], []))
	assert(d.configure_polling([2,1,0], [1,2,1,3]))
	var batches := []
	var record := func(n, _extras): batches.append([d.last + 1,n])
	d.batch.connect(record)
	for gate in [2,1,0]:
		for j in [8,2,6][gate]:
			d.register(10*gate+j,gate,(gate+1)%3)
	for step in 8:
		d.dispatch(3)
		assert(d.valid())
		for r in d.active.values():
			d.enter(r.token)
			for edge in r.path.size():
				d.clear_edge(r.token,edge)
			assert(d.finish(r.token))
	var cycle := [[1,2],[2,1],[1,2],[3,3]]
	d.batch.disconnect(record)
	assert(batches == cycle + cycle and d.requests.is_empty())

func _extras(graph: D.Graph) -> void:
	for cap in [0, 2, 5, -1, -7]:
		var test := D.new(graph, true)
		test.k_max_b = cap
		assert(test.configure_polling([1,1], [1,2,1,2,3,4]))
		for i in 6:
			test.register(i,0,3)
		for i in 3:
			test.register(i+6,1,3)
		var sizes := []
		test.batch.connect(func(n, extras): sizes.append([n,extras]))
		test.dispatch(1)
		assert(sizes[0] == [1,8 if cap < 0 else cap])
		assert(test.active.size() == 9 and test.valid())
	var d := D.new(graph, true)
	d.k_max_b = 2
	assert(d.configure_polling([1,2], [1,2,1,2,3,4]))
	for i in 4:
		d.register(i,1,3)
	d.register(4,0,3)
	var batches := []
	var record := func(n, extras): batches.append([d.last,n,extras])
	d.batch.connect(record)
	d.dispatch(5)
	d.batch.disconnect(record)
	assert(batches == [[0,1,2],[1,2,0]] and d.valid())
