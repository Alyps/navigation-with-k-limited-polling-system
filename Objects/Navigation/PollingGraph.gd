extends RefCounted
## Gates occupy vertex indices [0, gate_count). Edge order defines sign and ID.
var points: Array[Vector2]
var edges: Array[Vector2i]
var gate_count: int
var routes := {}

func _init(vertices: Array[Vector2], links: Array[Vector2i], n: int) -> void:
	points = vertices.duplicate()
	edges = links.duplicate()
	gate_count = n
	assert(n <= points.size())
	var neighbors := []
	for i in points.size():
		neighbors.append([])
	for i in edges.size():
		var pair := edges[i]
		assert(points[pair.x] != points[pair.y])
		neighbors[pair.x].append(Vector2i(i, 1))
		neighbors[pair.y].append(Vector2i(i, -1))
	for root in n:
		_build_tree(root, neighbors)

func endpoint(link: Vector2i) -> int:
	var pair := edges[link.x]
	return pair.y if link.y > 0 else pair.x

func route(source: int, target: int) -> Array:
	return routes.get(Vector2i(source, target), [])

func _build_tree(root: int, neighbors: Array) -> void:
	var dist := PackedFloat64Array()
	dist.resize(points.size())
	dist.fill(INF)
	dist[root] = 0.0
	var visited := {}
	var parent := {}
	# Stable ties: lowest vertex ID first, then first edge in definition order.
	while true:
		var u := -1
		for i in points.size():
			if not visited.has(i) and dist[i] < INF and (u < 0 or dist[i] < dist[u]):
				u = i
		if u < 0:
			break
		visited[u] = true
		for link: Vector2i in neighbors[u]:
			var v := endpoint(link)
			var cost := dist[u] + points[u].distance_to(points[v])
			if cost < dist[v]:
				dist[v] = cost
				parent[v] = link
	for target in gate_count:
		if not parent.has(target):
			continue
		var path: Array[Vector2i] = []
		var v := target
		while v != root:
			var link: Vector2i = parent[v]
			path.append(link)
			v = endpoint(Vector2i(link.x, -link.y))
		path.reverse()
		path.make_read_only()
		routes[Vector2i(root, target)] = path
