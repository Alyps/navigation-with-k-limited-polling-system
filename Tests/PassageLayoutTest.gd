extends SceneTree
const Layout = preload("res://TestScenes/PassageLayout.gd")
const Graph = preload("res://Objects/Navigation/PollingGraph.gd")
const Map = preload("res://Objects/Navigation/ReservationMap.gd")
const Level = preload("res://TestScenes/MultiDoorLevel.gd")

func _init() -> void:
	for kind in [Layout.Kind.MAIN_STREET, Layout.Kind.HEXAGON, Layout.Kind.HOSPITAL, Layout.Kind.DIAMOND]:
		var data := Layout.new(kind, Level.HALF_PASSAGE)
		var count := data.rooms.size()
		assert(count == [0,7,6,8,4][kind])
		var points := data.gates.duplicate()
		points.append_array(data.nodes)
		var graph := Graph.new(points, data.links, count)
		assert(graph.routes.size() == count * (count-1))
		for g in count:
			var map := Map.new(data.links.size())
			for h in count:
				if g == h:
					continue
				var path := graph.route(g,h)
				assert(map.add(path))
				var visited := [g]
				for link: Vector2i in path:
					assert(graph.endpoint(Vector2i(link.x,-link.y)) == visited.back())
					var dest := graph.endpoint(link)
					assert(not visited.has(dest))
					visited.append(dest)
				assert(visited.back() == h)
				if kind == Layout.Kind.DIAMOND:
					assert(data.links.size() == 9 and data.holes.size() == 2)
					if (g == 1 and h == 2) or (g == 2 and h == 1):
						# X wins the equal length tie with W.
						assert(visited == [g,4+g,4,4+h,h])
					else:
						assert(visited == [g,4+g,4+h,h])
				if kind == Layout.Kind.HEXAGON:
					if absi(g-h) == 3:
						assert(visited == [g,6+g,12,6+h,h])
					if absi(g-h) in [1,5]:
						assert(visited == [g,6+g,6+h,h])
				if kind == Layout.Kind.HOSPITAL:
					assert((visited.has(9) and visited.has(12)) == ((g < 4) != (h < 4)))
				if kind == Layout.Kind.MAIN_STREET and g == 0 and h == 5:
					assert(visited == [0,7,8,9,10,11,12,13,5])
	print("PASS layout graphs: 140 routes including Diamond, ring, diameters, bridge and shared street")
	quit()
