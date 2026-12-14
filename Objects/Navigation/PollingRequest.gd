extends RefCounted

var token: int
var agent: int
var source: int
var target: int
var path: Array
var cursor := 0
var registered: int
var planned := -1
var admitted := -1
var entered := -1
var exited := -1

func _init(id: int, actor: int, start: int, end: int, route: Array, tick: int) -> void:
	token = id
	agent = actor
	source = start
	target = end
	path = route
	registered = tick
