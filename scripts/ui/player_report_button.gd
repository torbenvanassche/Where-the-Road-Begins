extends Button

var _form_url: String

func _ready() -> void:
	_form_url = String(ProjectSettings.get_setting("player_reporting/youtrack_form_url", "")).strip_edges()
	visible = _form_url.begins_with("https://")
	if visible:
		pressed.connect(_open_form)

func _open_form() -> void:
	if OS.shell_open(_form_url) != OK:
		OS.alert(tr("PLAYER_REPORT_OPEN_FAILED"), tr("PLAYER_REPORT"))
