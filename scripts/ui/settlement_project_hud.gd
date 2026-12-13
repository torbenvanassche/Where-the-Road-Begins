extends PanelContainer

@export var edge_hud_panels: Array[Control] = []

@onready var step_label: Label = $Margin/Content/Step
@onready var destination_label: Label = $Margin/Content/Destination
@onready var primary_button: Button = $Margin/Content/Primary
@onready var _edge_indicator: Control = $DestinationIndicator
@onready var _edge_arrow: Node2D = $DestinationIndicator/Arrow

const MARKER_SCENE := preload("res://scenes/hud/location_marker.tscn")
const EDGE_MARGIN := 16.0
const HUD_CLEARANCE := 8.0
const OBJECTIVE_ACCENT := Color(0.85, 0.65, 0.43)

var _marker: LocationMarker
var _campaign: SettlementCampaign
var _journal_scene: SceneInfo
var _primary_action := ""
var _has_guidance := false
var _objective_key := ""
var _highlight_pending := false
var _highlight: Tween
var _panel_style: StyleBoxFlat
var _panel_rest_color: Color
var _route_hex: HexBase
var _waypoint_name := ""

func _ready() -> void:
	_panel_style = get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	_panel_rest_color = _panel_style.border_color
	add_theme_stylebox_override("panel", _panel_style)
	primary_button.pressed.connect(_perform_primary_action)
	minimum_size_changed.connect(_fit_height)
	_connect_campaign.call_deferred()

func _connect_campaign() -> void:
	_campaign = Manager.instance.campaign
	_journal_scene = DataManager.instance.get_scene_by_name("hub_window")
	_marker = MARKER_SCENE.instantiate() as LocationMarker
	Manager.instance.add_child(_marker)
	_campaign.changed.connect(_refresh)
	_campaign.destination_changed.connect(_refresh)
	_campaign.arrival_guide_changed.connect(_refresh)
	_refresh()

func _perform_primary_action() -> void:
	if _campaign.can_perform_action(_primary_action):
		_campaign.perform_action(_primary_action, false)

func _refresh() -> void:
	var objective_key := _campaign.get_objective_key()
	var has_objective := not objective_key.is_empty() and _campaign.arrival_phase != SettlementCampaign.Arrival.WAITING_TO_TALK
	var target := _campaign.destination if HexBase.is_location_mapped(_campaign.destination) else null
	if objective_key != _objective_key:
		_objective_key = objective_key
		_highlight_pending = not objective_key.is_empty()
	_has_guidance = has_objective or target != null
	step_label.visible = has_objective
	step_label.text = _campaign.get_step_text() if has_objective else ""
	_primary_action = _campaign.get_primary_action() if has_objective else ""
	var action_available := has_objective and _campaign.can_perform_action(_primary_action)
	var already_marked := target != null and target == _campaign.get_destination(_primary_action)
	primary_button.visible = action_available and not already_marked
	if primary_button.visible:
		primary_button.text = tr("CAMPAIGN_ACTION_%s" % _primary_action.to_upper())
	_update_waypoint(true)
	_update_visibility()
	_update_distance()

func _process(_delta: float) -> void:
	if _has_guidance:
		_update_visibility()
	if not visible:
		return
	if destination_label.visible and not is_instance_valid(_campaign.arrival_guide) and _campaign.stage != SettlementCampaign.Stage.FIND_TIMBER and not HexBase.is_location_mapped(_campaign.destination):
		_refresh()
		return
	_update_waypoint()
	if not destination_label.visible:
		return
	_update_distance()
	_update_destination_indicator()

func _update_waypoint(force := false) -> void:
	var target := _campaign.destination if HexBase.is_location_mapped(_campaign.destination) else null
	var guide := _campaign.arrival_guide
	var has_guide := is_instance_valid(guide)
	var waiting_to_talk := _campaign.arrival_phase == SettlementCampaign.Arrival.WAITING_TO_TALK
	var use_gate := _campaign.stage == SettlementCampaign.Stage.FIND_TIMBER and target == null and not has_guide and not waiting_to_talk
	var player := Manager.instance.player_instance
	var player_hex := player.get_hex() if use_gate and is_instance_valid(player) else null
	if not force and player_hex == _route_hex:
		return
	_route_hex = player_hex
	_waypoint_name = _campaign.destination_name
	if has_guide:
		target = guide
		_waypoint_name = guide.get_display_name()
	elif use_gate:
		target = _campaign.get_opening_gate(player_hex)
		if HexBase.is_location_mapped(target):
			_waypoint_name = tr("CAMPAIGN_DESTINATION_GATE")
		else:
			target = null
		if _campaign.arrival_phase == SettlementCampaign.Arrival.NONE and target != null:
			step_label.text = tr("CAMPAIGN_TIMBER_STEP_EXIT_VILLAGE")
		else:
			step_label.text = _campaign.get_step_text()
	_marker.track(target)
	destination_label.visible = target != null
	if target == null:
		destination_label.text = ""
		_edge_indicator.hide()

func _update_visibility() -> void:
	visible = _has_guidance and not SaveGames.is_loading and not _journal_is_open() and WorldPlacement.structure == null
	if not visible:
		_edge_indicator.hide()
	elif _highlight_pending:
		_highlight_pending = false
		if _highlight != null:
			_highlight.kill()
		_set_highlight(1.0)
		_highlight = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_highlight.tween_method(_set_highlight, 1.0, 0.0, 1.25)

func _set_highlight(strength: float) -> void:
	_panel_style.border_color = _panel_rest_color.lerp(OBJECTIVE_ACCENT, strength)
	queue_redraw()
	_edge_arrow.scale = Vector2.ONE * (1.0 + 0.22 * strength)
	if is_instance_valid(_marker):
		_marker.scale = Vector3.ONE * (1.0 + 0.22 * strength)

func _fit_height() -> void:
	size.y = get_combined_minimum_size().y

func _journal_is_open() -> bool:
	if _journal_scene == null:
		return false
	for instance: SceneInstance in _journal_scene.instances:
		if is_instance_valid(instance.node) and SceneManager.is_visible(instance):
			return true
	return false

func _update_distance() -> void:
	var target := _marker.target
	if not is_instance_valid(target):
		return
	var player := Manager.instance.player_instance
	if is_instance_valid(player):
		var distance := player.global_position.distance_to(target.global_position)
		var text := tr("CAMPAIGN_DESTINATION_DISTANCE") % [_waypoint_name, ceili(distance)]
		if destination_label.text != text:
			destination_label.text = text
	else:
		destination_label.text = _waypoint_name

func _update_destination_indicator() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not _marker.is_visible_in_tree():
		_edge_indicator.hide()
		return

	var viewport_rect := get_viewport_rect()
	if _marker.is_on_screen(camera, viewport_rect):
		_edge_indicator.hide()
		return

	var center := viewport_rect.get_center()
	var point := _marker.global_position
	var direction: Vector2
	if camera.is_position_behind(point):
		# Perspective projection reverses the direction for points behind the camera.
		var camera_point := camera.get_camera_transform().affine_inverse() * point
		direction = Vector2(camera_point.x, -camera_point.y)
		if direction.is_zero_approx():
			direction = Vector2.DOWN
	else:
		direction = camera.unproject_position(point) - center

	var indicator_half_size := _edge_indicator.size * 0.5
	var edge := viewport_rect.size * 0.5 - indicator_half_size - Vector2.ONE * EDGE_MARGIN
	if edge.x <= 0.0 or edge.y <= 0.0:
		_edge_indicator.hide()
		return

	var edge_scale := maxf(absf(direction.x) / edge.x, absf(direction.y) / edge.y)
	if is_zero_approx(edge_scale):
		_edge_indicator.hide()
		return
	var preferred := center + direction / edge_scale
	var safe_center := _find_edge_space(Rect2(center - edge, edge * 2.0), preferred, indicator_half_size)
	if not safe_center.is_finite():
		_edge_indicator.hide()
		return
	_edge_indicator.position = (safe_center - indicator_half_size).round()
	_edge_arrow.rotation = direction.angle()
	_edge_indicator.show()

func _find_edge_space(bounds: Rect2, preferred: Vector2, half_size: Vector2) -> Vector2:
	var panels := edge_hud_panels.duplicate()
	panels.append(self)
	if is_instance_valid(InputManager.controller_ui):
		panels.append(InputManager.controller_ui.get_hint_area())
	var blocked: Array[Rect2] = []
	var padding := half_size + Vector2.ONE * HUD_CLEARANCE
	for panel: Control in panels:
		if not is_instance_valid(panel) or not panel.is_visible_in_tree():
			continue
		var rect := panel.get_global_rect()
		if rect.has_area():
			blocked.append(Rect2(rect.position - padding, rect.size + padding * 2.0))
	if not _is_blocked(preferred, blocked):
		return preferred

	# The nearest open point on an edge is either opposite the preferred point
	# or where a HUD panel's clearance ends.
	var candidates: Array[Vector2] = []
	for x: float in [bounds.position.x, bounds.end.x]:
		candidates.append(Vector2(x, preferred.y))
		for rect: Rect2 in blocked:
			candidates.append(Vector2(x, rect.position.y))
			candidates.append(Vector2(x, rect.end.y))
	for y: float in [bounds.position.y, bounds.end.y]:
		candidates.append(Vector2(preferred.x, y))
		for rect: Rect2 in blocked:
			candidates.append(Vector2(rect.position.x, y))
			candidates.append(Vector2(rect.end.x, y))

	var closest := Vector2(INF, INF)
	var closest_distance := INF
	for candidate: Vector2 in candidates:
		candidate = candidate.clamp(bounds.position, bounds.end)
		var distance := preferred.distance_squared_to(candidate)
		if distance < closest_distance and not _is_blocked(candidate, blocked):
			closest = candidate
			closest_distance = distance
	return closest

func _is_blocked(point: Vector2, blocked: Array[Rect2]) -> bool:
	for rect: Rect2 in blocked:
		# A point at the outer limit already has the requested clearance.
		if rect.grow(-0.01).has_point(point):
			return true
	return false

func _exit_tree() -> void:
	if is_instance_valid(_marker):
		_marker.queue_free()
