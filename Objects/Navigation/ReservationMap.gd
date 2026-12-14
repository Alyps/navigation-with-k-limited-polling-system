extends RefCounted

var counts := PackedInt32Array()

func _init(size: int) -> void:
	counts.resize(size)

func accepts(path: Array) -> bool:
	for link: Vector2i in path:
		if counts[link.x] * link.y < 0:
			return false
	return true

func add(path: Array) -> bool:
	if not accepts(path):
		return false
	for link: Vector2i in path:
		counts[link.x] += link.y
	return true

func release(link: Vector2i) -> void:
	assert(counts[link.x] * link.y > 0)
	counts[link.x] -= link.y

func merge(other: PackedInt32Array) -> void:
	for i in counts.size():
		assert(counts[i] * other[i] >= 0)
		counts[i] += other[i]
