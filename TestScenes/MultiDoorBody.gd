extends CharacterBody2D
const BODY_RADIUS := 7.0
const JOIN_DISTANCE := 12.0
const SLOT_TOLERANCE := 3.0
enum State { TRAVEL, QUEUE, WAIT, ALIGN, ENTER, CROSS }
var state := State.TRAVEL
var level: Node2D
var dispatcher: PollingArea2D
var polling_enabled := true
var route_seed := 42
var route_rng := RandomNumberGenerator.new()
var start_position := Vector2.ZERO
var navigator: NavigationAgent2D
var room := 0
var destinations: Array[PackedInt32Array] = []
var target_room := 0
var destination := Vector2.ZERO
var speed := 360.0
var entry_gate := -1
var exit_gate := -1
var slot_index := -1
var agent_id := 0
var ticket: PollingArea2D.Dispatcher.Request
var waypoint := 0
var slot_position := Vector2.ZERO
var registered := false
var completed_trips := 0
var next := Vector2.ZERO
var step := 0.0
var color := Color.WHITE
var radius := BODY_RADIUS
var local_path := PackedVector2Array()
var progress_position := Vector2.ZERO
var stalled_time := 0.0
var wall_contact_time := 0.0
var wall_repaths := 0

func _ready() -> void:
	start_position = position
	route_rng.seed = route_seed
	collision_layer = 2
	collision_mask = 3
	var shape := CircleShape2D.new()
	shape.radius = radius
	var collider := CollisionShape2D.new()
	collider.shape = shape
	add_child(collider)
	navigator = NavigationAgent2D.new()
	# Less than the 2px navmesh/body clearance: don't skip a corner too early.
	navigator.path_desired_distance = 1.0
	navigator.target_desired_distance = 2.0
	navigator.radius = radius + 1.0
	navigator.avoidance_enabled = true
	navigator.neighbor_distance = 100.0
	navigator.max_neighbors = 40
	navigator.time_horizon_agents = 0.3
	navigator.max_speed = speed
	add_child(navigator)
	navigator.velocity_computed.connect(_move)
	choose_destination()

func choose_destination() -> void:
	local_path.clear()
	if destinations.is_empty():
		# Standalone bodies created by the navigation tests.
		var count: int = level.interests.size()
		target_room = (room + 1 + route_rng.randi_range(0, count - 2)) % count
	else:
		var options := destinations[room]
		target_room = options[route_rng.randi_range(0, options.size() - 1)]
	destination = level.interests[target_room][route_rng.randi_range(0, level.interests[target_room].size() - 1)]
	navigator.target_position = destination
	state = State.TRAVEL
	registered = false
	entry_gate = -1
	exit_gate = -1

func assign_slot(index: int, point: Vector2) -> void:
	local_path.clear()
	slot_index = index
	slot_position = point
	state = State.QUEUE
	navigator.target_position = point

func ready_for_entry() -> bool:
	return registered and slot_index == 0 and position.distance_to(slot_position) < SLOT_TOLERANCE

func grant_entry() -> void:
	local_path.clear()
	state = State.ALIGN
	var gate: Dictionary = dispatcher.gates[entry_gate]
	navigator.target_position = gate.center - gate.normal * 28.0

func halt() -> void:
	velocity = Vector2.ZERO
	navigator.velocity = Vector2.ZERO
	next = position

func _physics_process(delta: float) -> void:
	step = delta
	if NavigationServer2D.map_get_iteration_id(navigator.get_navigation_map()) == 0:
		return
	next = navigator.get_next_path_position()
	if not polling_enabled:
		# Room membership is geometric here: there are no admission events.
		room = -1
		for g in range(level.rooms.size()):
			if level.rooms[g].grow(-radius - 1.0).has_point(position):
				room = g
				break
		if room == -1:
			local_path.clear()
	if state == State.TRAVEL:
		if position.distance_to(destination) < 5.0:
			room = target_room
			completed_trips += 1
			level.trips += 1
			choose_destination()
			halt()
			return
		if polling_enabled:
			var remaining := PackedVector2Array([position])
			var path := navigator.get_current_navigation_path()
			for i in range(navigator.get_current_navigation_path_index(), path.size()):
				remaining.append(path[i])
			var intent := dispatcher.detect(remaining)
			if intent.x != -1:
				dispatcher.reserve(self, intent.x, intent.y)
				halt()
				return
	elif state == State.QUEUE or state == State.WAIT:
		next = slot_position
		# Claim the tail in a small approach zone, then settle precisely.
		var distance := position.distance_to(slot_position)
		if not registered and distance < JOIN_DISTANCE:
			dispatcher.arrive(self)
		if registered and distance < SLOT_TOLERANCE:
			local_path.clear()
			state = State.WAIT
			next = position
		else:
			state = State.QUEUE
	elif state == State.ALIGN:
		next = navigator.target_position
		if position.distance_to(navigator.target_position) < 3.0:
			state = State.ENTER
			var gate: Dictionary = dispatcher.gates[entry_gate]
			navigator.target_position = gate.center + gate.normal * 20.0
			next = position
	elif state == State.ENTER:
		var gate: Dictionary = dispatcher.gates[entry_gate]
		if (position - gate.center).dot(gate.normal) >= -radius:
			dispatcher.confirm_entry(self)
			state = State.CROSS
			waypoint = 0
			_set_waypoint()
			next = position
	elif state == State.CROSS:
		var graph := dispatcher.core.graph
		var output: Dictionary = dispatcher.gates[exit_gate]
		if waypoint < ticket.path.size() - 1 and position.distance_to(navigator.target_position) < (0.25 if level.junction_yield else 3.25):
			waypoint += 1
			_set_waypoint()
			next = position
		# The old branch ends at the near side of the junction square.
		# A turn is safe once the entire disc has crossed that boundary.
		var cursor := ticket.cursor
		while cursor < ticket.path.size() - 1:
			var link: Vector2i = ticket.path[cursor]
			var junction := graph.points[graph.endpoint(link)]
			var origin := graph.points[graph.endpoint(Vector2i(link.x, -link.y))]
			var axis := origin.direction_to(junction)
			if (position - junction).dot(axis) < radius + 0.25 - level.HALF_PASSAGE:
				break
			dispatcher.cleared(self, cursor, false)
			cursor += 1
		if cursor == ticket.path.size() - 1 and (position - output.center).dot(output.normal) < -radius - 2.0 and level.rooms[level.network.gate_rooms[exit_gate]].has_point(position):
			dispatcher.cleared(self, cursor, true)
			room = level.network.gate_rooms[exit_gate]
			state = State.TRAVEL
			navigator.target_position = destination
			next = position
	if state == State.TRAVEL and room == target_room:
		next = destination
	var ordinary_room_step: bool = not polling_enabled and room >= 0 and level.rooms[room].grow(-10.0).has_point(next)
	if not polling_enabled and not ordinary_room_step and room != target_room:
		local_path.clear()
	if state in [State.QUEUE, State.WAIT, State.ALIGN] or (state == State.TRAVEL and room == target_room) or ordinary_room_step:
		var goal := next
		if position.distance_to(progress_position) > 4.0:
			progress_position = position
			stalled_time = 0.0
		else:
			stalled_time += delta
		if position.distance_to(goal) > 3.0 and stalled_time > 0.6:
			_plan_room_detour(goal)
			stalled_time = 0.0
		while not local_path.is_empty() and position.distance_to(local_path[0]) < (6.0 if state != State.ALIGN and local_path.size() > 1 else 1.5):
			local_path.remove_at(0)
		if not local_path.is_empty():
			next = local_path[0]
	navigator.avoidance_priority = 1.0 if next.distance_to(position) < 0.01 else 0.5
	# Approaching bodies yield to the advancing line and the departing head.
	if state == State.QUEUE:
		navigator.avoidance_priority = 0.8 if registered else 0.3
	elif state == State.ALIGN:
		navigator.avoidance_priority = 0.9
	navigator.velocity = (next - position).limit_length(speed * delta) / delta
	queue_redraw()

func _set_waypoint() -> void:
	var graph := dispatcher.core.graph
	if waypoint == ticket.path.size() - 1:
		var output: Dictionary = dispatcher.gates[exit_gate]
		navigator.target_position = output.center - output.normal * 28.0
	else:
		navigator.target_position = graph.points[graph.endpoint(ticket.path[waypoint])]

## Local recovery routes around stationary queue bodies; RVO alone can deadlock.
func _plan_room_detour(goal: Vector2) -> void:
	var bounds: Rect2 = level.rooms[room].grow(-10.0)
	# A 10 px grid with a 19 px margin closes a 34 px aisle even when
	# a 14 px disc can fit. Resolve narrow gaps on the approach to the gate.
	var fine := state == State.ALIGN
	var spacing := 3.0 if fine else 10.0
	var clearance := radius * 2.0 + 0.6 if fine else 19.0
	var reach := ceili(clearance / spacing)
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i.ZERO, Vector2i(bounds.size / spacing) + Vector2i.ONE)
	grid.cell_size = Vector2.ONE * spacing
	grid.offset = bounds.position
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	for other in level.bodies:
		if other == self or not bounds.grow(20.0).has_point(other.position):
			continue
		var cell := Vector2i(((other.position - bounds.position) / spacing).round())
		for y in range(cell.y - reach, cell.y + reach + 1):
			for x in range(cell.x - reach, cell.x + reach + 1):
				var id := Vector2i(x, y)
				if grid.is_in_boundsv(id) and grid.get_point_position(id).distance_to(other.position) < clearance:
					grid.set_point_solid(id)
	var start := Vector2i(((position - bounds.position) / spacing).round()).clamp(Vector2i.ZERO, grid.region.size - Vector2i.ONE)
	var end := Vector2i(((goal - bounds.position) / spacing).round()).clamp(Vector2i.ZERO, grid.region.size - Vector2i.ONE)
	grid.set_point_solid(start, false)
	if not grid.is_point_solid(end):
		local_path = grid.get_point_path(start, end)
		if not local_path.is_empty():
			local_path.remove_at(0)
			local_path.append(goal)

# Local steering only. A nearer NPC takes the turn first, ties by stable ID.
# Keep the approach clear while an outgoing disc still overlaps the crossing.
func _junction_motion(displacement: Vector2) -> Vector2:
	var graph := dispatcher.core.graph
	if waypoint < ticket.path.size() - 1:
		var center := graph.points[graph.endpoint(ticket.path[waypoint])]
		var distance := position.distance_to(center)
		if distance < 42.0:
			for other in dispatcher.inside:
				if other == self or other.state != State.CROSS:
					continue
				var ahead: float = other.position.distance_to(center)
				if ahead > distance or (ahead == distance and other.agent_id > agent_id):
					continue
				if ahead < 22.0 or (other.waypoint < other.ticket.path.size()-1 and other.navigator.target_position == center):
					return Vector2.ZERO
			return (center - position).limit_length(speed * step)
	if waypoint == ticket.path.size() - 1:
		var gate: Dictionary = dispatcher.gates[exit_gate]
		if position.distance_to(gate.center) < 32.0:
			# Pass the exit plane fully, even if a cached navmesh point
			# coincides with the clearance threshold. Collision stays enabled.
			return (navigator.target_position - position).limit_length(speed * step)
	if waypoint > 0:
		var prev := graph.points[graph.endpoint(ticket.path[waypoint-1])]
		if position.distance_to(prev) < 30.0:
			return (navigator.target_position - position).limit_length(speed * step)
	# A direct turn can bypass a navmesh corner. Never chase that stale
	# waypoint backwards along the straight segment after leaving the junction.
	if (next - position).dot(navigator.target_position - position) <= 0.0:
		return (navigator.target_position - position).limit_length(speed * step)
	return displacement

func _move(safe_velocity: Vector2) -> void:
	if step <= 0:
		return
	# The grid detour already accounts for nearby bodies. RVO can otherwise
	# hold an agent indefinitely between stationary reservations. Physics still
	# resolves every movement; refresh the avoidance velocity after this step.
	if not local_path.is_empty():
		safe_velocity = (next - position).limit_length(speed * step) / step
	var displacement := safe_velocity.limit_length(position.distance_to(next) / step) * step
	# Hard admission guard AFTER avoidance, including whole body and fast steps.
	if polling_enabled and state in [State.TRAVEL, State.QUEUE, State.WAIT, State.ALIGN]:
		var bounds: Rect2 = level.rooms[room].grow(-radius - 1.0)
		var candidate := position + displacement
		candidate = candidate.clamp(bounds.position, bounds.end)
		displacement = candidate - position
	if state == State.CROSS and level.junction_yield:
		displacement = _junction_motion(displacement)
	if state == State.CROSS and ticket.cursor > 0 and not level.is_acute_turn(ticket, waypoint):
		# Avoidance cannot push the disc back into a released branch.
		var graph := dispatcher.core.graph
		var link: Vector2i = ticket.path[ticket.cursor - 1]
		var end := graph.points[graph.endpoint(link)]
		var axis := graph.points[graph.endpoint(Vector2i(link.x, -link.y))].direction_to(end)
		displacement += axis * maxf(0.0, radius + 0.25 - level.HALF_PASSAGE - (position + displacement - end).dot(axis))
	velocity = displacement / step
	# Do not let collision sliding redirect the already-clipped step across a gate.
	var hit := move_and_collide(displacement)
	if hit != null and hit.get_collider() is StaticBody2D:
		wall_contact_time += step
		if wall_contact_time >= 0.25 and state in [State.TRAVEL, State.ENTER, State.CROSS]:
			# Avoidance may displace us off the path near a corner. Rebuild from
			# the actual position instead of chasing an old waypoint through a wall.
			local_path.clear()
			navigator.target_position = navigator.target_position
			wall_repaths += 1
			wall_contact_time = 0.0
	else:
		wall_contact_time = 0.0
	if not local_path.is_empty():
		navigator.set_velocity_forced(velocity)

func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color)
	if state == State.WAIT:
		draw_arc(Vector2.ZERO, radius + 3.0, 0, TAU, 16, Color.WHITE, 1.5)
	if state in [State.ALIGN, State.ENTER, State.CROSS]:
		draw_circle(Vector2.ZERO, 3.0, Color.WHITE)
