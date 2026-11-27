@tool
extends Node2D
## Six rooms share one protected corridor; geometry is generated from these rectangles.
const BODY = preload("res://TestScenes/MultiDoorBody.gd")
const PASSAGE_WIDTH := BODY.BODY_RADIUS * 2.0 * 1.5
const HALF_PASSAGE := PASSAGE_WIDTH / 2.0
enum NavigationMode { ORDINARY, POLLING }
## Choose before starting the scene; changing a running experiment needs a restart.
@export var navigation_mode: NavigationMode = NavigationMode.POLLING
var polling_enabled := true
@export_range(30, 50) var agent_count := 40
@export_range(100.0, 800.0) var agent_speed := 360.0
@export_range(1, 50) var k_max := 5:
	set(value):
		k_max = clampi(value, 1, 50)
		if is_instance_valid(dispatcher):
			dispatcher.k_max = k_max
@export var random_seed := 42
var rooms: Array[Rect2] = [
	Rect2(80, 330, 320, 280), Rect2(1400, 330, 320, 280),
	Rect2(560, 110, 300, 280), Rect2(980, 110, 300, 280),
	Rect2(560, 550, 300, 280), Rect2(980, 550, 300, 280)]
var corridor := Rect2(400, 470 - HALF_PASSAGE, 1000, PASSAGE_WIDTH)
var doors: Array[Rect2] = [
	Rect2(710 - HALF_PASSAGE, 390, PASSAGE_WIDTH, 80 - HALF_PASSAGE),
	Rect2(1130 - HALF_PASSAGE, 390, PASSAGE_WIDTH, 80 - HALF_PASSAGE),
	Rect2(710 - HALF_PASSAGE, 470 + HALF_PASSAGE, PASSAGE_WIDTH, 80 - HALF_PASSAGE),
	Rect2(1130 - HALF_PASSAGE, 470 + HALF_PASSAGE, PASSAGE_WIDTH, 80 - HALF_PASSAGE)]
var centers: Array[Vector2] = [Vector2(400, 470), Vector2(1400, 470),
	Vector2(710, 390), Vector2(1130, 390), Vector2(710, 550), Vector2(1130, 550)]
var normals: Array[Vector2] = [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.DOWN, Vector2.UP, Vector2.UP]
var colors: Array[Color] = [Color("ffca70"), Color("71dbef"), Color("b9a0fa"), Color("f58ca4"), Color("9ee387"), Color("ffa879")]
var interests: Array = []
var dispatcher: PollingArea2D
var bodies: Array = []
var trips := 0
var elapsed := 0.0
var label: Label
var smoke := false
var max_inside := 0
var observed_pairs: Dictionary = {}

func outline(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)])

func interest_points(g: int) -> Array[Vector2]:
	if g < 2:
		return [Vector2(rooms[g].position.x + 30, rooms[g].end.y - 30), rooms[g].end - Vector2(30, 30)]
	return [Vector2(rooms[g].end.x - 30, rooms[g].position.y + 30), rooms[g].end - Vector2(30, 30)]

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--agents="):
			agent_count = clampi(argument.get_slice("=", 1).to_int(), 30, 50)
		elif argument.begins_with("--seed="):
			random_seed = argument.get_slice("=", 1).to_int()
		elif argument.begins_with("--speed="):
			agent_speed = clampf(argument.get_slice("=", 1).to_float(), 100.0, 800.0)
		elif argument.begins_with("--k="):
			k_max = argument.get_slice("=", 1).to_int()
		elif argument == "--mode=ordinary":
			navigation_mode = NavigationMode.ORDINARY
		elif argument == "--mode=polling":
			navigation_mode = NavigationMode.POLLING
	polling_enabled = navigation_mode == NavigationMode.POLLING
	seed(random_seed)
	smoke = "--multi-door-smoke" in OS.get_cmdline_user_args()
	_build_navigation_and_walls()
	dispatcher = PollingArea2D.new()
	dispatcher.name = "CorridorDispatcher"
	var definitions: Array[Dictionary] = []
	for g in range(6):
		var tangent := normals[g].orthogonal()
		var slots: Array[Vector2] = []
		# Waiting pockets are to one side of the door, leaving its centerline free.
		for depth in range(7):
			for column in range(3):
				var point: Vector2
				if g < 2:
					point = centers[g] - normals[g] * (40.0 + depth * 34.0) + Vector2(0, -110 + column * 40)
				else:
					point = centers[g] - normals[g] * (35.0 + depth * 34.0) + Vector2(-120 + column * 40, 0)
				slots.append(point)
		definitions.append({"center": centers[g], "normal": normals[g],
			"a": centers[g] - tangent * HALF_PASSAGE, "b": centers[g] + tangent * HALF_PASSAGE, "slots": slots})
		interests.append(interest_points(g))
		for j in range(2):
			var marker := Marker2D.new()
			marker.name = "Room%d_Interest%d" % [g + 1, j + 1]
			marker.position = interests[g][j]
			add_child(marker)
	dispatcher.configure(definitions)
	dispatcher.k_max = k_max
	add_child(dispatcher)
	dispatcher.set_physics_process(polling_enabled)
	var camera := Camera2D.new()
	camera.position = Vector2(900, 440)
	var viewport_size := get_viewport_rect().size
	camera.zoom = Vector2.ONE * minf(viewport_size.x / 1800.0, viewport_size.y / 1000.0)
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
		body.level = self
		body.dispatcher = dispatcher
		body.polling_enabled = polling_enabled
		body.route_seed = random_seed + i * 1000003
		body.room = i % 6
		body.speed = agent_speed
		body.color = colors[i % 6]
		var local_index := i / 6
		body.position = rooms[i % 6].position + Vector2(45 + (local_index % 4) * 58, 95 + (local_index / 4) * 65)
		add_child(body)
		bodies.append(body)
	queue_redraw()

func _build_navigation_and_walls() -> void:
	var floor_rects: Array[Rect2] = rooms.duplicate()
	floor_rects.append(corridor)
	floor_rects.append_array(doors)
	# Merge touching floor rectangles before baking and building the boundary walls.
	var merged := outline(corridor)
	var remaining := floor_rects.duplicate()
	remaining.erase(corridor)
	while not remaining.is_empty():
		var changed := false
		for rect in remaining:
			var union := Geometry2D.merge_polygons(merged, outline(rect))
			if union.size() == 1:
				merged = union[0]
				remaining.erase(rect)
				changed = true
				break
		assert(changed, "Disconnected test floor")
	var source := NavigationMeshSourceGeometryData2D.new()
	source.add_traversable_outline(merged)
	var polygon := NavigationPolygon.new()
	polygon.agent_radius = BODY.BODY_RADIUS + 2.0
	NavigationServer2D.bake_from_source_geometry_data(polygon, source)
	var region := NavigationRegion2D.new()
	region.navigation_polygon = polygon
	add_child(region)
	# The navmesh and physics walls do not automatically constrain RVO velocities.
	# A clockwise boundary keeps avoidance agents INSIDE the walkable floor.
	var avoidance_outline := merged.duplicate()
	if not Geometry2D.is_polygon_clockwise(avoidance_outline):
		avoidance_outline.reverse()
	var boundary := NavigationObstacle2D.new()
	boundary.name = "AvoidanceWalls"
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

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	elapsed += delta
	if not polling_enabled:
		_update_ordinary_mode()
		return
	max_inside = maxi(max_inside, dispatcher.inside.size())
	var counts: PackedStringArray = []
	for g in range(6):
		counts.append("%d:%d" % [g + 1, dispatcher.queues[g].size()])
	label.text = "POLLING | %d agents | speed %.0f | K=%d | R restart\nTrips %d | %.1fs | active entry %d | batch left %d\nQueues %s\nInside %d | peak %d | current batch %d | K changes apply next batch" % [agent_count, agent_speed, k_max, trips, elapsed, dispatcher.active + 1, dispatcher.pending.size(), "  ".join(counts), dispatcher.inside.size(), max_inside, dispatcher.visit_size]
	for body in dispatcher.inside:
		observed_pairs[Vector2i(body.entry_gate, body.exit_gate)] = true
		if body.entry_gate != dispatcher.active:
			_fail("An agent from another entrance is inside")
	if dispatcher.inside.size() + dispatcher.pending.size() + int(dispatcher.permitted != null) > dispatcher.visit_size:
		_fail("Fixed batch size exceeded")
	for body in bodies:
		if body.state in [body.State.TRAVEL, body.State.QUEUE, body.State.WAIT]:
			if not rooms[body.room].grow(0.1).has_point(body.position):
				_fail("Unauthorized room exit: %s room=%d state=%d position=%s" % [body.name, body.room, body.state, body.position])
	queue_redraw()
	if smoke and elapsed >= 240.0:
		if (k_max == 1 and max_inside != 1) or (k_max > 1 and max_inside < 2):
			_fail("Expected occupancy for K=%d, observed peak=%d" % [k_max, max_inside])
			return
		var minimum_trips := 1000000
		for body in bodies:
			minimum_trips = mini(minimum_trips, body.completed_trips)
		if minimum_trips < 2 or dispatcher.completed.min() < 2 or observed_pairs.size() < 12:
			print("active=", dispatcher.active, " pending=", dispatcher.pending, " permit=", dispatcher.permitted, " inside=", dispatcher.inside)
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
		var in_passage := corridor.has_point(body.position)
		for door in doors:
			in_passage = in_passage or door.has_point(body.position)
		occupied += int(in_passage)
		if body.state != body.State.TRAVEL:
			_fail("Ordinary agent entered a polling state")
	max_inside = maxi(max_inside, occupied)
	label.text = "ORDINARY NAVIGATION | %d agents | speed %.0f | R restart\nTrips %d | %.1fs | bodies in passages %d | peak %d\nNavigationAgent2D + avoidance | no queues or admission | K not used" % [agent_count, agent_speed, trips, elapsed, occupied, max_inside]
	queue_redraw()
	if smoke and elapsed >= 240.0:
		for g in range(6):
			if not dispatcher.queues[g].is_empty() or not dispatcher.reservations[g].is_empty() or dispatcher.visits[g] != 0:
				_fail("Ordinary mode used the dispatcher")
				return
		if moved != agent_count or max_inside == 0 or not dispatcher.inside.is_empty() or dispatcher.permitted != null:
			_fail("Ordinary mode did not freely reach the passages")
			return
		# Congestion is an experiment outcome, not a failing wiring test.
		print("PASS ordinary-mode wiring: agents=%d moved=%d trips=%d max_inside=%d (progress not guaranteed)" % [agent_count, moved, trips, max_inside])
		get_tree().quit()

func _fail(message: String) -> void:
	push_error(message)
	if smoke:
		get_tree().quit(1)

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_R:
		get_tree().reload_current_scene()

func _draw() -> void:
	draw_rect(Rect2(0, 0, 1800, 940), Color("18222e"))
	draw_rect(corridor, Color("536679"))
	for door in doors:
		draw_rect(door, Color("536679"))
	for g in range(6):
		draw_rect(rooms[g], Color("2c3c4d"))
		draw_rect(rooms[g], colors[g].darkened(0.5), false, 2.0)
		for point in interest_points(g):
			draw_circle(point, 10.0, colors[g], false, 2.0)
			draw_line(point - Vector2(5, 0), point + Vector2(5, 0), colors[g], 2.0)
			draw_line(point - Vector2(0, 5), point + Vector2(0, 5), colors[g], 2.0)
		var tangent := normals[g].orthogonal()
		var tint := colors[g]
		if dispatcher != null and dispatcher.active == g:
			tint = Color.WHITE
		draw_line(centers[g] - tangent * HALF_PASSAGE, centers[g] + tangent * HALF_PASSAGE, tint, 4.0)
		draw_string(ThemeDB.fallback_font, rooms[g].position + Vector2(12, -10), "ROOM %d" % (g + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, colors[g])
		if dispatcher != null:
			for body in dispatcher.reservations[g]:
				draw_circle(body.slot_position, 9.0, Color(colors[g], 0.35), false, 1.0)
