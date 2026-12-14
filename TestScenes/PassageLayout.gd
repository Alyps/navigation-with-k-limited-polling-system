@tool
extends RefCounted

enum Kind { ORIGINAL, MAIN_STREET, HEXAGON, HOSPITAL, DIAMOND, GRAND_HALL }
var rooms: Array[Rect2] = []
var gate_rooms := PackedInt32Array()
var gates: Array[Vector2] = []
var normals: Array[Vector2] = []
var nodes: Array[Vector2] = []
var links: Array[Vector2i] = []
var floor_parts: Array[PackedVector2Array] = []
var holes: Array[PackedVector2Array] = []
var frame: Vector2
var half_width: float

func _init(kind: Kind, half: float) -> void:
	half_width = half
	match kind:
		Kind.ORIGINAL:
			_original()
		Kind.MAIN_STREET:
			_street()
		Kind.HEXAGON:
			_hexagon()
		Kind.HOSPITAL:
			_hospital()
		Kind.DIAMOND:
			_diamond()
		Kind.GRAND_HALL:
			_grand_hall()
	var points: Array[Vector2] = gates.duplicate()
	points.append_array(nodes)
	for edge in links:
		# Cyclic cores use an outer polygon with the bounded faces cut out.
		if not holes.is_empty() and edge.x >= gates.size():
			continue
		var a := points[edge.x]
		var b := points[edge.y]
		var axis := a.direction_to(b) * half
		var side := axis.orthogonal()
		floor_parts.append(PackedVector2Array([a-axis+side,b+axis+side,b+axis-side,a-axis-side]))

func _gate(at: Vector2, normal: Vector2, node_id: int, n: int, room: int) -> void:
	gate_rooms.append(room)
	links.append(Vector2i(gates.size(), n + node_id))
	gates.append(at)
	normals.append(normal)

func _room(at: Vector2, normal: Vector2, node_id: int, n: int) -> void:
	_gate(at, normal, node_id, n, rooms.size())
	var size := Vector2(300,280)
	rooms.append(Rect2(at - (Vector2.ONE + normal) * size * 0.5, size))

func _grand_hall() -> void:
	frame = Vector2(1500,1040)
	for i in 7:
		nodes.append(Vector2(210 + 180*i, 540))
		if i > 0:
			links.append(Vector2i(6+i,7+i))
	for i in 4:
		_room(nodes[i*2]+Vector2(0,120),Vector2.UP,i*2,7)
	rooms.append(Rect2(60,60,1380,360))
	for i in [1,3,5]:
		_gate(nodes[i]-Vector2(0,120),Vector2.DOWN,i,7,4)

func _original() -> void:
	frame = Vector2(1800,1000)
	nodes.assign([Vector2(710,470),Vector2(1130,470)])
	_room(Vector2(400,470),Vector2.RIGHT,0,6)
	_room(Vector2(1400,470),Vector2.LEFT,1,6)
	rooms[0] = Rect2(80,330,320,280)
	rooms[1] = Rect2(1400,330,320,280)
	for direction in [Vector2.DOWN,Vector2.UP]:
		for i in 2:
			_room(nodes[i]-direction*80, direction, i, 6)
	# Preserve edge IDs used in measurements.
	links.assign([Vector2i(0,6),Vector2i(6,7),Vector2i(7,1),
		Vector2i(2,6),Vector2i(3,7),Vector2i(4,6),Vector2i(5,7)])

func _street() -> void:
	frame = Vector2(2220,1100)
	for i in 7:
		var x: float = 210.0 + [0,1,2,2.5,3,4,5][i] * 360.0
		nodes.append(Vector2(x,600))
		if i:
			links.append(Vector2i(7+i-1,7+i))
	for i in 6:
		var j := i if i < 3 else i+1
		_room(nodes[j]+Vector2(0,120),Vector2.UP,j,7)
	_room(nodes[3]-Vector2(0,120),Vector2.DOWN,3,7)

func _hospital() -> void:
	frame = Vector2(2020,1160)
	for wing in 2:
		var x := 515.0 if wing == 0 else 1505.0
		var first := nodes.size()
		for y in [395,640,885]:
			nodes.append(Vector2(x,y))
		for row in [0,2]:
			var j: int = first + row
			_room(nodes[j]-Vector2(125,0),Vector2.RIGHT,j,8)
			_room(nodes[j]+Vector2(125,0),Vector2.LEFT,j,8)
		links.append(Vector2i(8+first,9+first))
		links.append(Vector2i(9+first,10+first))
	links.append(Vector2i(9,12))

func _diamond() -> void:
	# Gates A,B,C,D attach to X,Y,Z,W respectively. No Y-Z edge.
	frame = Vector2(2000,1360)
	var x := Vector2(580,720)
	var y := Vector2(1000,1140)
	var z := Vector2(1000,300)
	var w := Vector2(1420,720)
	nodes.assign([x,y,z,w])
	_room(x-Vector2(180,0),Vector2.RIGHT,0,4)
	_room(y-Vector2(180,0),Vector2.RIGHT,1,4)
	_room(z+Vector2(180,0),Vector2.LEFT,2,4)
	_room(w+Vector2(180,0),Vector2.LEFT,3,4)
	links.append_array([Vector2i(4,5),Vector2i(4,6),Vector2i(4,7),Vector2i(5,7),Vector2i(6,7)])
	var rim := PackedVector2Array([x,z,w,y])
	floor_parts.append(Geometry2D.offset_polygon(rim,half_width,Geometry2D.JOIN_MITER)[0])
	for face in [PackedVector2Array([x,z,w]), PackedVector2Array([x,w,y])]:
		holes.append(Geometry2D.offset_polygon(face,-half_width,Geometry2D.JOIN_MITER)[0])

func _hexagon() -> void:
	frame = Vector2(2020,1840)
	var center := Vector2(1010,985)
	var ring := PackedVector2Array()
	for i in 6:
		var corner := center + Vector2.RIGHT.rotated(i * TAU / 6.0) * 460.0
		nodes.append(corner)
		ring.append(corner)
		var outward: Vector2 = [Vector2.RIGHT,Vector2.DOWN,Vector2.DOWN,Vector2.LEFT,Vector2.UP,Vector2.UP][i]
		_room(corner+outward*110.0,-outward,i,6)
		links.append(Vector2i(6+i,6+(i+1)%6))
		links.append(Vector2i(6+i,12))
	nodes.append(center)
	floor_parts.append(Geometry2D.offset_polygon(ring,half_width,Geometry2D.JOIN_MITER)[0])
	for i in 6:
		var face := PackedVector2Array([center,nodes[i],nodes[(i+1)%6]])
		holes.append(Geometry2D.offset_polygon(face,-half_width,Geometry2D.JOIN_MITER)[0])

# Construct a connected strip mesh with shared portals. This avoids numerical
# failures when baking a narrow ring with six nearly touching inner contours.
func strip_mesh(clearance: float) -> NavigationPolygon:
	var mesh := NavigationPolygon.new()
	var points: Array[Vector2] = gates.duplicate()
	points.append_array(nodes)
	var vertices := PackedVector2Array()
	var portals := []
	var faces: Array[PackedInt32Array] = []
	for v in points.size():
		portals.append([])
	for edge in links:
		var strip := PackedInt32Array()
		for v in [edge.x,edge.y]:
			var other: int = edge.y if v == edge.x else edge.x
			var axis := points[v].direction_to(points[other])
			var pos := points[v] + axis * (-clearance if v < gates.size() else 5.0)
			var side := axis.orthogonal() * (half_width - clearance)
			for vertex in [pos+side,pos-side]:
				portals[v].append(vertices.size())
				strip.append(vertices.size())
				vertices.append(vertex)
		faces.append(strip)
	for v in points.size():
		var origin := points[v]
		if v < rooms.size():
			var rect := rooms[v].grow(-clearance)
			origin = rect.get_center()
			for vertex in [rect.position,rect.end,Vector2(rect.position.x,rect.end.y),Vector2(rect.end.x,rect.position.y)]:
				portals[v].append(vertices.size())
				vertices.append(vertex)
		var ids: Array = portals[v]
		ids.sort_custom(func(a,b): return (vertices[a]-origin).angle() < (vertices[b]-origin).angle())
		# Triangles preserve the two collinear portal vertices on the room wall.
		var center_id := vertices.size()
		vertices.append(origin)
		for j in ids.size():
			faces.append(PackedInt32Array([center_id,ids[j],ids[(j+1)%ids.size()]]))
	mesh.vertices = vertices
	for face in faces:
		mesh.add_polygon(face)
	return mesh
