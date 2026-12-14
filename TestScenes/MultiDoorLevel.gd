@tool
extends Node2D
const Layout = preload("PassageLayout.gd")
enum Traffic { RANDOM, LOWER_UPPER, CROSS_WING }
enum Scenario { MultiDoorRooms, MainStreet, Hexagon, Hospital, Diamond, MainStreetHub, HospitalCross, GrandHall }
## Selecting a scenario restores its navigation and polling defaults.
@export var scenario: Scenario = Scenario.MultiDoorRooms:
	set(value):
		scenario = value
		_apply_scenario()
		if Engine.is_editor_hint() and is_node_ready():
			_load_geometry()
			queue_redraw()
var layout: Layout.Kind = Layout.Kind.ORIGINAL
var traffic: Traffic = Traffic.RANDOM
var destinations: Array[PackedInt32Array] = []
var network: Layout
var frame := Vector2(1800,1000)
const BODY = preload("res://TestScenes/MultiDoorBody.gd")
const PASSAGE_WIDTH := BODY.BODY_RADIUS * 2.0 * 1.5
const HALF_PASSAGE := PASSAGE_WIDTH / 2.0
enum NavigationMode { ORDINARY, POLLING_A, POLLING_B }
const Metrics = preload("res://Tests/PollingMetrics.gd")
var metrics: Metrics
@export var csv_prefix := ""
var benchmark := false
@export var junction_yield := true
var single_step := false
var duration := 240.0

## Choose before starting the scene; changing a running experiment needs a restart.
@export var navigation_mode: NavigationMode = NavigationMode.POLLING_A
var polling_enabled := true
@export_range(1, 50) var agent_count := 40
@export_range(100.0, 800.0) var agent_speed := 360.0
@export_range(1, 50) var k_max := 5:
	set(value):
		k_max = clampi(value, 1, 50)
		if is_instance_valid(dispatcher):
			dispatcher.k_max = k_max
## Polling B only. Negative values remove the limit.
@export var k_max_b := 5:
	set(value):
		k_max_b = value
		if is_instance_valid(dispatcher) and dispatcher.core != null:
			dispatcher.core.k_max_b = value
## Per gate in gate order. Zero or missing entries use K Max.
@export var k_per_gate := PackedInt32Array()
## One-based primary visits, e.g. [1, 2, 1, 3] for three gates. Include every gate.
@export var service_order := PackedInt32Array()
@export var random_seed := 42
var rooms: Array[Rect2] = []
var centers: Array[Vector2] = []
var normals: Array[Vector2] = []
var colors: Array[Color] = [Color("ffca70"), Color("71dbef"), Color("b9a0fa"), Color("f58ca4"), Color("9ee387"), Color("ffa879"), Color("c2d975"), Color("fbb2e4")]
var interests: Array = []
var dispatcher: PollingArea2D
var bodies: Array = []
var trips := 0
var elapsed := 0.0
var label: Label
var smoke := false
var max_inside := 0
var observed_pairs: Dictionary = {}

func _apply_scenario() -> void:
	layout = [Layout.Kind.ORIGINAL, Layout.Kind.MAIN_STREET, Layout.Kind.HEXAGON,
		Layout.Kind.HOSPITAL, Layout.Kind.DIAMOND, Layout.Kind.MAIN_STREET, Layout.Kind.HOSPITAL, Layout.Kind.GRAND_HALL][scenario]
	traffic = Traffic.RANDOM
	navigation_mode = NavigationMode.POLLING_A
	agent_speed = 360
	k_max = 5
	k_max_b = 5
	k_per_gate = PackedInt32Array()
	service_order = PackedInt32Array()
	match scenario:
		Scenario.MainStreet, Scenario.Hexagon:
			k_max = 3
		Scenario.Hospital:
			navigation_mode = NavigationMode.POLLING_B
			k_max = 1
		Scenario.GrandHall:
			traffic = Traffic.LOWER_UPPER
		Scenario.MainStreetHub:
			traffic = Traffic.LOWER_UPPER
			navigation_mode = NavigationMode.POLLING_B
			agent_speed = 600
			k_max = 20
			k_max_b = 0
			k_per_gate = PackedInt32Array([2,2,2,2,2,2,15])
		Scenario.HospitalCross:
			traffic = Traffic.CROSS_WING
			k_max = 3

func _load_geometry() -> void:
	network = Layout.new(layout, HALF_PASSAGE)
	rooms = network.rooms
	centers = network.gates
	normals = network.normals
	frame = network.frame

func outline(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)])

func interest_points(g: int) -> Array[Vector2]:
	if layout == Layout.Kind.GRAND_HALL and g == 4:
		var rect := rooms[g]
		return [rect.position + Vector2(30,30), Vector2(rect.get_center().x,rect.position.y+30),
			Vector2(rect.end.x-30,rect.position.y+30)]
	if normals[g].x != 0:
		return [Vector2(rooms[g].position.x + 30, rooms[g].end.y - 30), rooms[g].end - Vector2(30, 30)]
	return [Vector2(rooms[g].end.x - 30, rooms[g].position.y + 30), rooms[g].end - Vector2(30, 30)]

func _build_destinations() -> bool:
	if (traffic == Traffic.LOWER_UPPER and layout not in [Layout.Kind.MAIN_STREET, Layout.Kind.GRAND_HALL]) or (traffic == Traffic.CROSS_WING and layout != Layout.Kind.HOSPITAL):
		return false
	destinations.clear()
	for source in rooms.size():
		var options := PackedInt32Array()
		for offset in range(1,rooms.size()):
			var target := (source + offset) % rooms.size()
			if traffic == Traffic.LOWER_UPPER and source != rooms.size()-1 and target != rooms.size()-1:
				continue
			if traffic == Traffic.CROSS_WING and (source < 4) == (target < 4):
				continue
			options.append(target)
		destinations.append(options)
	return true

func _ready() -> void:
	if Engine.is_editor_hint():
		_load_geometry()
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--scene="):
			var index := Scenario.keys().find(arg.trim_prefix("--scene="))
			if index < 0:
				push_error("Unknown scenario " + arg)
				get_tree().quit(1)
				return
			scenario = index
	_load_geometry()
	for argument in OS.get_cmdline_user_args():
		if argument == "--no-yield":
			junction_yield = false
		elif argument == "--benchmark":
			benchmark = true
		elif argument.begins_with("--agents="):
			agent_count = clampi(argument.get_slice("=", 1).to_int(), 1, 50)
		elif argument.begins_with("--seed="):
			random_seed = argument.get_slice("=", 1).to_int()
		elif argument.begins_with("--speed="):
			agent_speed = clampf(argument.get_slice("=", 1).to_float(), 100.0, 800.0)
		elif argument.begins_with("--k-max-b="):
			k_max_b = argument.get_slice("=", 1).to_int()
		elif argument.begins_with("--k="):
			k_max = argument.get_slice("=", 1).to_int()
		elif argument == "--mode=ordinary":
			navigation_mode = NavigationMode.ORDINARY
		elif argument == "--mode=b":
			navigation_mode = NavigationMode.POLLING_B
		elif argument.begins_with("--csv="):
			csv_prefix = argument.trim_prefix("--csv=")
		elif argument.begins_with("--seconds="):
			duration = maxf(1, argument.get_slice("=", 1).to_float())
		elif argument in ["--mode=polling", "--mode=a"]:
			navigation_mode = NavigationMode.POLLING_A
	if not _build_destinations():
		push_error("Traffic scenario does not match the layout")
		get_tree().quit(1)
		return
	polling_enabled = navigation_mode != NavigationMode.ORDINARY
	seed(random_seed)
	smoke = "--multi-door-smoke" in OS.get_cmdline_user_args()
	_build_navigation_and_walls()
	dispatcher = PollingArea2D.new()
	dispatcher.name = "CorridorDispatcher"
	var definitions: Array[Dictionary] = []
	for g in centers.size():
		var tangent := normals[g].orthogonal()
		var slots: Array[Vector2] = []
		# Seven short rows of three, starting beside the exit lane.
		var lateral := Vector2.DOWN if normals[g].x != 0 else Vector2.RIGHT
		for depth in 7:
			for i in 3:
				var column := i if depth % 2 == 0 else 2 - i
				slots.append(centers[g] - normals[g] * (36.0 + depth * 32.0)
					- lateral * (34.0 + column * 34.0))
		definitions.append({"center": centers[g], "normal": normals[g],
			"a": centers[g] - tangent * HALF_PASSAGE, "b": centers[g] + tangent * HALF_PASSAGE, "slots": slots})
	for g in rooms.size():
		interests.append(interest_points(g))
		for j in interests[g].size():
			var marker := Marker2D.new()
			marker.name = "Room%d_Interest%d" % [g + 1, j + 1]
			marker.position = interests[g][j]
			add_child(marker)
	var vertices: Array[Vector2] = centers.duplicate()
	vertices.append_array(network.nodes)
	var links := network.links
	dispatcher.configure(definitions, PollingArea2D.Graph.new(vertices, links, centers.size()), navigation_mode == NavigationMode.POLLING_B)
	if polling_enabled:
		if not dispatcher.core.configure_polling(k_per_gate, service_order):
			push_error("Invalid polling settings. Use up to %d nonnegative limits and an empty order or all gates 1..%d with optional repeats." % [centers.size(), centers.size()])
			dispatcher.free()
			dispatcher = null
			set_physics_process(false)
			get_tree().quit(1)
			return
		dispatcher.core.k_max_b = k_max_b
		metrics = Metrics.new(dispatcher.core, csv_prefix)
	process_physics_priority = 200
	dispatcher.k_max = k_max
	add_child(dispatcher)
	dispatcher.set_physics_process(polling_enabled)
	var keys := KeyHandler.new()
	keys.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(keys)
	var camera := Camera2D.new()
	camera.position = frame * 0.5 if layout != Layout.Kind.ORIGINAL else Vector2(900, 440)
	var viewport_size := get_viewport_rect().size
	camera.zoom = Vector2.ONE * minf(viewport_size.x / frame.x, viewport_size.y / frame.y)
	if layout != Layout.Kind.ORIGINAL:
		var headroom := 70.0
		camera.zoom = Vector2.ONE * minf(viewport_size.x / frame.x, maxf(1, viewport_size.y - headroom) / frame.y)
		camera.position.y -= headroom * 0.5 / camera.zoom.y
	add_child(camera)
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var panel := PanelContainer.new()
	panel.position = Vector2(12, 12)
	canvas.add_child(panel)
	label = Label.new()
	label.add_theme_font_size_override("font_size", 15)
	panel.add_child(label)
	for i in range(agent_count):
		var body := CharacterBody2D.new()
		body.set_script(BODY)
		body.name = "Agent%02d" % i
		body.agent_id = i
		body.level = self
		body.dispatcher = dispatcher
		body.polling_enabled = polling_enabled
		body.destinations = destinations
		body.route_seed = random_seed + i * 1000003
		body.room = i % rooms.size()
		body.speed = agent_speed
		body.color = colors[i % rooms.size()]
		var local_index := i / rooms.size()
		var start_y := 55 if layout == Layout.Kind.DIAMOND else 95
		body.position = rooms[body.room].position + Vector2(45 + (local_index % 4) * 58, start_y + (local_index / 4) * 65)
		if layout == Layout.Kind.GRAND_HALL and body.room == 4:
			body.position.x = 150 + (local_index % 5) * 300
		add_child(body)
		bodies.append(body)
	queue_redraw()

func _build_navigation_and_walls() -> void:
	var remaining := network.floor_parts.duplicate()
	var holes := network.holes.duplicate()
	for room in rooms:
		remaining.append(outline(room))
	var merged: PackedVector2Array = remaining.pop_front()
	while not remaining.is_empty():
		var changed := false
		for part in remaining:
			var union := Geometry2D.merge_polygons(merged, part)
			# The last room closes two courtyards between its three doors.
			if layout == Layout.Kind.GRAND_HALL and remaining.size() == 1 and union.size() == 3:
				for contour in union:
					if Geometry2D.is_polygon_clockwise(contour):
						holes.append(contour)
					else:
						merged = contour
				remaining.erase(part)
				changed = true
				break
			if union.size() == 1:
				merged = union[0]
				remaining.erase(part)
				changed = true
				break
		if not changed:
			push_error("Disconnected floor")
			return
	var source := NavigationMeshSourceGeometryData2D.new()
	source.add_traversable_outline(merged)
	for hole in holes:
		source.add_obstruction_outline(hole)
	var polygon := NavigationPolygon.new()
	if network.holes.is_empty():
		polygon.agent_radius = BODY.BODY_RADIUS + 2.0
		NavigationServer2D.bake_from_source_geometry_data(polygon, source)
	else:
		polygon = network.strip_mesh(BODY.BODY_RADIUS + 2.0)
	var region := NavigationRegion2D.new()
	region.navigation_polygon = polygon
	add_child(region)
	_add_boundary(merged, true)
	for hole in holes:
		_add_boundary(hole, false)

func _add_boundary(merged: PackedVector2Array, outer: bool) -> void:
	var avoidance_outline := merged.duplicate()
	if Geometry2D.is_polygon_clockwise(avoidance_outline) != outer:
		avoidance_outline.reverse()
	var boundary := NavigationObstacle2D.new()
	boundary.name = "AvoidanceWalls" if outer else "Island"
	boundary.vertices = avoidance_outline
	boundary.avoidance_enabled = true
	boundary.avoidance_layers = 1
	add_child(boundary)
	var wall := StaticBody2D.new()
	wall.collision_layer = 1
	add_child(wall)
	for i in range(merged.size()):
		var segment := SegmentShape2D.new()
		segment.a = merged[i]
		segment.b = merged[(i + 1) % merged.size()]
		var shape := CollisionShape2D.new()
		shape.shape = segment
		wall.add_child(shape)

func is_acute_turn(ticket: PollingArea2D.Dispatcher.Request, waypoint: int) -> bool:
	# An acute fork can legitimately leave the half-plane of the previous edge.
	if layout not in [Layout.Kind.HEXAGON, Layout.Kind.DIAMOND] or waypoint == 0 or ticket.cursor != waypoint:
		return false
	var graph := dispatcher.core.graph
	var link: Vector2i = ticket.path[waypoint-1]
	var pivot := graph.points[graph.endpoint(link)]
	var back := graph.points[graph.endpoint(Vector2i(link.x,-link.y))] - pivot
	var ahead := graph.points[graph.endpoint(ticket.path[waypoint])] - pivot
	return back.dot(ahead) > 0.0

func _gate_label(index: int) -> String:
	if index < 0:
		return "-"
	return "ABCD"[index] if layout == Layout.Kind.DIAMOND else str(index + 1)

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if single_step:
		single_step = false
		get_tree().paused = true
	elapsed += delta
	if not polling_enabled:
		_update_ordinary_mode()
		return
	var core := dispatcher.core
	metrics.sample(dispatcher.cost_us)
	max_inside = maxi(max_inside, dispatcher.inside.size())
	var counts: PackedStringArray = []
	for g in centers.size():
		counts.append("%s:%d" % [_gate_label(g), core.queues[g].size()])
	label.text = "Polling %s   Default K=%d   %d NPC   %.1fs   Trips %d   Exits %d   |   Space pause   N step   R reset\n%s   Last %s   Main %s   Plan %d + %d   Conflicts %d   Active %d   Inside %d (peak %d)\nFIFO   %s     Edge labels: active / planned" % [
		"B" if core.extended else "A", k_max, agent_count, elapsed, trips, metrics.crossings.size(),
		"IDLE" if core.main < 0 else "WAITING", _gate_label(core.last), _gate_label(core.main), core.primary_size, core.plan.size() - core.primary_size,
		core.conflict_count, core.active.size(), dispatcher.inside.size(), max_inside, "  ".join(counts)]
	if not k_per_gate.is_empty() or not service_order.is_empty():
		var limits := PackedStringArray()
		for g in centers.size():
			limits.append(str(core.limit_for(g, k_max)))
		label.text += "\nK [" + ", ".join(limits) + "]   Order " + (str(service_order) if not service_order.is_empty() else "auto")
	if core.extended:
		label.text += "   K Max B=" + ("unlimited" if core.k_max_b < 0 else str(core.k_max_b))
	if traffic != Traffic.RANDOM:
		label.text += "     " + Traffic.keys()[traffic]
	for body in dispatcher.inside:
		if not destinations[network.gate_rooms[body.entry_gate]].has(network.gate_rooms[body.exit_gate]):
			_fail("Disallowed physical route")
		observed_pairs[Vector2i(body.entry_gate, body.exit_gate)] = true
		if body.ticket == null or not core.active.has(body.ticket.token):
			_fail("Missing admission")
	if (smoke or benchmark) and (core.errors or not core.valid()):
		_fail("Reservation invariant failed")
		return
	for body in bodies:
		if body.state in [body.State.TRAVEL, body.State.QUEUE, body.State.WAIT]:
			if not rooms[body.room].grow(0.1).has_point(body.position):
				_fail("Unauthorized room exit: %s room=%d state=%d position=%s" % [body.name, body.room, body.state, body.position])
	queue_redraw()
	if (smoke or benchmark) and core.tick >= roundi(duration * Engine.physics_ticks_per_second):
		if benchmark:
			print("RESULT mode=", "B" if core.extended else "A", " exits=", metrics.crossings.size(), " max_gap_ticks=", metrics.max_gap)
			get_tree().quit()
			return
		var minimum_trips := 1000000
		for body in bodies:
			minimum_trips = mini(minimum_trips, body.completed_trips)
		if duration >= 240 and agent_count >= 10 and (minimum_trips < 2 or Array(dispatcher.completed).min() < 2 or observed_pairs.size() < 12):
			print("active=", core.last, " pending=", core.plan.size(), " conflicts=", core.conflicts, " inside=", dispatcher.inside)
			for body in bodies:
				print(body.name, " state=", body.state, " pos=", body.position, " next=", body.next, " slot=", body.slot_position, " entry=", body.entry_gate, " exit=", body.exit_gate)
			_fail("Insufficient progress: min trips %d, completions %s, pairs %d" % [minimum_trips, dispatcher.completed, observed_pairs.size()])
			return
		print("PASS multi-door: agents=%d trips=%d min_trips=%d completed=%s pairs=%d max_inside=%d" % [bodies.size(), trips, minimum_trips, dispatcher.completed, observed_pairs.size(), max_inside])
		get_tree().quit()

func _update_ordinary_mode() -> void:
	var occupied := 0
	var moved := 0
	for body in bodies:
		if body.position.distance_to(body.start_position) > 20.0:
			moved += 1
		var in_passage := false
		for part in network.floor_parts:
			in_passage = in_passage or Geometry2D.is_point_in_polygon(body.position, part)
		for hole in network.holes:
			if Geometry2D.is_point_in_polygon(body.position, hole):
				in_passage = false
		occupied += int(in_passage)
		if body.state != body.State.TRAVEL:
			_fail("Ordinary agent entered a polling state")
	max_inside = maxi(max_inside, occupied)
	label.text = "ORDINARY NAVIGATION | %d agents | speed %.0f | R restart\nTrips %d | %.1fs | bodies in passages %d | peak %d\nNavigationAgent2D + avoidance | no queues or admission | K not used" % [agent_count, agent_speed, trips, elapsed, occupied, max_inside]
	queue_redraw()
	if smoke and elapsed >= 240.0:
		for g in centers.size():
			if not dispatcher.core.queues[g].is_empty() or not dispatcher.reservations[g].is_empty() or dispatcher.core.visits[g] != 0:
				_fail("Ordinary mode used the dispatcher")
				return
		if moved != agent_count or max_inside == 0 or not dispatcher.inside.is_empty() or not dispatcher.core.active.is_empty():
			_fail("Ordinary mode did not freely reach the passages")
			return
		# Congestion is an experiment outcome, not a failing wiring test.
		print("PASS ordinary-mode wiring: agents=%d moved=%d trips=%d max_inside=%d (progress not guaranteed)" % [agent_count, moved, trips, max_inside])
		get_tree().quit()

func _fail(message: String) -> void:
	push_error(message)
	if smoke or benchmark:
		get_tree().quit(1)

class KeyHandler extends Node:
	func _unhandled_key_input(event: InputEvent) -> void:
		get_parent().handle_keys(event)

func handle_keys(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_R:
				get_tree().paused = false
				get_tree().reload_current_scene()
			KEY_SPACE:
				get_tree().paused = not get_tree().paused
			KEY_N:
				if get_tree().paused:
					single_step = true
					get_tree().paused = false

func _exit_tree() -> void:
	if metrics != null:
		metrics.save(k_max, agent_count, random_seed, agent_speed, junction_yield, Traffic.keys()[traffic])

func _draw_edges() -> void:
	var core := dispatcher.core
	for i in core.graph.edges.size():
		var pair := core.graph.edges[i]
		var a := core.graph.points[pair.x]
		var b := core.graph.points[pair.y]
		var active := core.current.counts[i]
		var planned := core.pending.counts[i]
		var tint := Color("9baebc")
		if core.conflicts[i]:
			tint = Color("ff6262")
		elif active:
			tint = Color("60efad")
		elif planned:
			tint = Color("79dcff")
		var mid := (a+b)*0.5
		var axis := a.direction_to(b)
		var side := axis.orthogonal()
		draw_line(a, b, tint, 2.0)
		if active or planned:
			var forward := axis * signi(active if active else planned)
			draw_polyline(PackedVector2Array([mid-forward*9+side*6,mid,mid-forward*9-side*6]),tint,3.0)
		var offset := Vector2(-30,-18) if absf(axis.x) > 0.7 else Vector2(18,6)
		draw_string(ThemeDB.fallback_font, mid+offset, "%+d / %+d" % [active, planned], HORIZONTAL_ALIGNMENT_LEFT, -1, 17, tint)
	for r in core.plan:
		if r.source != core.main:
			draw_circle(centers[r.source], 16.0, Color.SKY_BLUE, false, 3.0)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, frame), Color("18222e"))
	for part in network.floor_parts:
		draw_colored_polygon(part, Color("536679"))
	for hole in network.holes:
		draw_colored_polygon(hole, Color("18222e"))
	for g in rooms.size():
		draw_rect(rooms[g], Color("2c3c4d"))
		draw_rect(rooms[g], colors[g].darkened(0.5), false, 2.0)
		for point in interest_points(g):
			draw_circle(point, 10.0, colors[g], false, 2.0)
			draw_line(point - Vector2(5, 0), point + Vector2(5, 0), colors[g], 2.0)
			draw_line(point - Vector2(0, 5), point + Vector2(0, 5), colors[g], 2.0)
		draw_string(ThemeDB.fallback_font, rooms[g].position + Vector2(12, -10), "ROOM " + _gate_label(g), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, colors[g])
	for g in centers.size():
		if layout == Layout.Kind.GRAND_HALL and g >= 4:
			draw_string(ThemeDB.fallback_font, centers[g]+Vector2(16,24), _gate_label(g), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, colors[g])
		var tangent := normals[g].orthogonal()
		var tint := colors[g]
		if dispatcher != null and dispatcher.core.main == g:
			tint = Color.GOLD
		draw_line(centers[g] - tangent * HALF_PASSAGE, centers[g] + tangent * HALF_PASSAGE, tint, 4.0)
		if dispatcher != null and polling_enabled:
			var slots: Array = dispatcher.gates[g].slots
			var count: int = dispatcher.lines[g].size()
			draw_polyline(PackedVector2Array(slots), Color(colors[g], 0.18), 1.0)
			for i in count:
				draw_circle(slots[i], 9.0, Color(colors[g], 0.5), false, 1.0)
			if count < slots.size():
				draw_circle(slots[count], 4.0, Color(colors[g], 0.8))
	if dispatcher != null and polling_enabled:
		_draw_edges()
	if layout == Layout.Kind.DIAMOND:
		for i in network.nodes.size():
			var center := network.nodes[i]
			var offset: Vector2 = [Vector2(-30,-20),Vector2(14,32),Vector2(-30,-18),Vector2(14,-20)][i]
			draw_string(ThemeDB.fallback_font,center+offset,"XYZW"[i],HORIZONTAL_ALIGNMENT_LEFT,-1,26,Color.WHITE)
		for g in centers.size():
			draw_string(ThemeDB.fallback_font,centers[g]-normals[g]*45+Vector2(-10,-16),_gate_label(g),HORIZONTAL_ALIGNMENT_LEFT,-1,26,colors[g])
