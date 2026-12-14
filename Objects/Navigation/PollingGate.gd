extends RefCounted
## Separate physical FIFO per gate, spanning multiple logical admissions.
var waiting: Array[Node2D] = []
var launching: Node2D
var predecessor: Node2D

func launch(gate: Dictionary) -> void:
	if launching != null:
		return
	if is_instance_valid(predecessor):
		var distance: float = (predecessor.position - gate.center).dot(gate.normal)
		if distance < predecessor.radius * 2.0 + 2.0:
			return
	predecessor = null
	if waiting.is_empty() or not waiting[0].ready_for_entry():
		return
	launching = waiting.pop_front()
	launching.grant_entry()

func entered(body: Node2D) -> void:
	assert(launching == body)
	predecessor = body
	launching = null
