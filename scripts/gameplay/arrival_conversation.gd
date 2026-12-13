extends Interaction

signal talked()

var available := false

func can_interact() -> bool:
	return available

func interact() -> void:
	talked.emit()
