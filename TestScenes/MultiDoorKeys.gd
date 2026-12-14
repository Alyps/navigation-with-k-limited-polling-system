extends Node

func _unhandled_key_input(event: InputEvent) -> void:
	get_parent().handle_keys(event)
