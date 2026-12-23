class_name DraggableControl
extends Control

@export_group("Identity")
@export var id: String = "";

@export_group("Appearance")
@export var appearance: WindowAppearance = preload("res://tools/custom_window/default_appearance.tres")

@onready var vp := get_viewport()
@onready var top_bar: ColorRect = $NinePatchRect/VBoxContainer/topbar;
@onready var lock_button: Button = $NinePatchRect/VBoxContainer/topbar/MarginContainer2/HBoxContainer/LockButton;
@onready var close_button: Button = $NinePatchRect/VBoxContainer/topbar/MarginContainer2/HBoxContainer/CloseButton;
@onready var title_margin: MarginContainer = $NinePatchRect/VBoxContainer/topbar/MarginContainer2/MarginContainer;
@onready var title: Label = $NinePatchRect/VBoxContainer/topbar/MarginContainer2/MarginContainer/Title;
@onready var v_box_container: VBoxContainer = $NinePatchRect/VBoxContainer
@onready var content_panel: Control = $NinePatchRect/VBoxContainer/contentPanel;
@onready var npr: NinePatchRect = $NinePatchRect;
@onready var resize_handle_x: Control = $NinePatchRect/ResizeHandleX
@onready var resize_handle_y: Control = $NinePatchRect/ResizeHandleY
@onready var resize_handle_xy: Control = $NinePatchRect/ResizeHandleXY

@export_enum("fullscreen", "display", "no_header", "none") var display_mode: String = "display"
@export_enum("mouse", "center", "override") var position_options: String = "center";
var initial_position: Vector2;

@export_group("Layout")
@export var store_position: bool = false;
@export_enum("center", "right") var initial_dock := "center"
@export var override_position: Vector2;
## Preferred outer size, reduced to fit the viewport when needed.
@export var preferred_window_size := Vector2.ZERO
## Space between this window and the window that opened it.
@export_range(0, 32, 1) var companion_gap := 8
## Zero uses the appearance resource's header height.
@export var topbar_height: int = 0;
@export var topbar_transparent: bool = false;
@export var show_title: bool = true;

@export_group("Behavior")
@export var resizable: bool = true;
@export var enforce_content_minimum_size: bool = true;
@export var blocks_camera_scroll := true
@export var can_lock := false
var close_locked := false
var scene_instance: SceneInstance

@export_group("Content")
@export var content: Control;
## Optional scrolling body: fit its natural height up to the viewport, while
## sibling headers/actions remain visible outside the scroll area.
@export var fit_scroll: ScrollContainer

## Extension slots for inherited scenes; existing content paths remain compatible.
@onready var header_actions: HBoxContainer = $NinePatchRect/VBoxContainer/topbar/MarginContainer2/HBoxContainer
@onready var footer: MarginContainer = $NinePatchRect/VBoxContainer/Footer

signal close_requested();
signal change_title(name: String);

var dragging := false
var stored_position := Vector2.INF
var resizing := false
var resize_start_mouse := Vector2.ZERO
var resize_start_size := Vector2.ZERO
var stored_size := Vector2.ZERO
var resize_axis := Vector2.ONE
var _fit_request_id := 0
var _is_fitting := false
var _companion: DraggableControl
var _host: DraggableControl
var _source: Control
var _enter_serial := 0
var _moving_group := false
var _undocked_position := Vector2.INF

func _ready() -> void:
	visible = false
	_prepare_floating_layout()
	apply_appearance()
	lock_button.toggled.connect(_set_close_locked)
	close_button.pressed.connect(close_window.bind(true));
	close_requested.connect(close_window)
	top_bar.gui_input.connect(handle_input)

	resize_handle_x.gui_input.connect(_handle_resize_input.bind(Vector2(1, 0)))
	resize_handle_y.gui_input.connect(_handle_resize_input.bind(Vector2(0, 1)))
	resize_handle_xy.gui_input.connect(_handle_resize_input.bind(Vector2(1, 1)))

	change_title.connect(_change_title)

	_change_title(id);
	_update_lock_availability()
	_set_close_locked(close_locked)
	
	top_bar.custom_minimum_size.y = topbar_height if topbar_height > 0 else appearance.header_height
	_update_resize_handles()
	get_viewport().size_changed.connect(_on_viewport_size_changed)
	visibility_changed.connect(_on_window_visibility_changed)

static func containing_window(source: Node) -> DraggableControl:
	while source != null and not source is DraggableControl:
		source = source.get_parent()
	return source as DraggableControl

## Keep managed windows in the scene manager's stack so dragging, Back and focus still work.
func attach_to(source: Control) -> void:
	var host := containing_window(source)
	if host == null: return
	var ancestor := host
	while is_instance_valid(ancestor):
		if ancestor == self: return
		ancestor = ancestor._host
	_detach()
	host.dismiss_companion()
	_host = host
	_source = source
	host._companion = self
	host.item_rect_changed.connect(_dock)
	source.visibility_changed.connect(_check_source)
	source.tree_exiting.connect(_dismiss)
	if is_visible_in_tree(): _dock()

func dismiss_companion() -> void:
	if is_instance_valid(_companion):
		_companion._dismiss()

func raise_companion() -> void:
	if is_instance_valid(_companion) and _companion.is_visible_in_tree() and _companion.scene_instance != null:
		SceneManager.promote_scene_instance(_companion.scene_instance)

func _check_source() -> void:
	if not is_instance_valid(_source) or not _source.is_visible_in_tree(): _dismiss()

func _dismiss() -> void:
	# The parent may close during the deferred sizing pass, before we become visible.
	_enter_serial += 1
	close_window(true)
	_detach()

func _on_window_visibility_changed() -> void:
	if not visible:
		_detach()
		_undocked_position = Vector2.INF
		scale = Vector2.ONE
	elif is_instance_valid(_host):
		_dock()

func _detach() -> void:
	var previous_host := _host
	if is_instance_valid(_host):
		_host.item_rect_changed.disconnect(_dock)
		_host._companion = null
	if is_instance_valid(_source):
		_source.visibility_changed.disconnect(_check_source)
		_source.tree_exiting.disconnect(_dismiss)
	_source = null
	_host = null
	if is_instance_valid(previous_host) and previous_host.is_visible_in_tree():
		previous_host._group_root()._keep_on_screen()

func _dock() -> void:
	if is_visible_in_tree() and is_instance_valid(_host):
		_group_root()._keep_on_screen()

func _visible_group() -> Array[DraggableControl]:
	var windows: Array[DraggableControl] = [self]
	var child := _companion
	while is_instance_valid(child) and child.is_visible_in_tree():
		windows.append(child)
		child = child._companion
	return windows

func _fit_scale(screen: Vector2, extent: Vector2) -> float:
	var ratio := screen / extent.max(Vector2.ONE)
	return minf(1.0, minf(ratio.x, ratio.y))

func _measure_companions(windows: Array[DraggableControl], available: float) -> Vector2:
	# Measure in layout units. Only the embedded details pane has flexible width.
	var row := Vector2.ZERO
	for window in windows:
		row.x += window.companion_gap
		var width := window.size.x
		if window.get_parent() == window._host:
			width = clampf(available - row.x, window.custom_minimum_size.x, window.preferred_window_size.x)
		window.size = Vector2(width, size.y)
		row.x += window.size.x
		row.y = maxf(row.y, window.size.y)
	return row

func _keep_on_screen() -> void:
	if _moving_group or is_instance_valid(_host) or not is_visible_in_tree(): return
	var screen := get_viewport_rect().size
	if screen.x <= 0 or screen.y <= 0: return
	_moving_group = true
	var windows := _visible_group()
	windows.pop_front()
	var origin := _undocked_position if _undocked_position.is_finite() else global_position
	if windows.is_empty():
		_undocked_position = Vector2.INF
		scale = Vector2.ONE * _fit_scale(screen, size)
		global_position = origin.round().clamp(Vector2.ZERO, (screen - size * scale).max(Vector2.ZERO))
	else:
		_undocked_position = origin
		_place_companions(windows, screen, origin)
	_moving_group = false

func _place_companions(windows: Array[DraggableControl], screen: Vector2, origin: Vector2) -> void:
	# Keep the board and its details together if they fit better below the journal.
	var row := _measure_companions(windows, maxf(origin.x, screen.x - origin.x - size.x))
	var gap := windows[0].companion_gap
	var extent := Vector2(size.x + row.x, maxf(size.y, row.y))
	var factor := _fit_scale(screen, extent)
	var stacked := Vector2(maxf(size.x, row.x - gap), size.y + gap + row.y)
	var stacked_factor := _fit_scale(screen, stacked)
	var use_two_rows := stacked_factor > factor
	if use_two_rows:
		extent = stacked
		factor = stacked_factor
	extent *= factor
	var right_space := screen.x - origin.x - size.x * factor
	var extra := extent.x - size.x * factor
	var on_left := not use_two_rows and right_space < extra and origin.x > right_space
	var inset := extra if on_left else 0.0
	if use_two_rows:
		inset = extra * 0.5
		origin.x += (size.x - extent.x) * 0.5
	else:
		origin.x -= inset
	origin.y += (size.y - extent.y) * 0.5
	origin = origin.round().clamp(Vector2.ZERO, (screen - extent).max(Vector2.ZERO))
	scale = Vector2.ONE * factor
	global_position = origin + Vector2(inset, 0.0)
	var cursor := global_position
	if use_two_rows:
		cursor = origin + Vector2((extent.x - (row.x - gap) * factor) * 0.5, (size.y + gap) * factor)
	elif not on_left:
		cursor.x += size.x * factor
	for window in windows:
		# Scene-managed siblings need their own transform. Embedded children inherit it.
		window.scale = Vector2.ONE if window.get_parent() == window._host else Vector2.ONE * factor
		var width := window.size.x * factor
		if not use_two_rows or window != windows[0]:
			cursor.x += window.companion_gap * factor * (-1 if on_left else 1)
		if on_left: cursor.x -= width
		window.global_position = cursor
		if not on_left: cursor.x += width

func _prepare_floating_layout() -> void:
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 0.0
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_END

func apply_appearance() -> void:
	if appearance == null:
		appearance = preload("res://tools/custom_window/default_appearance.tres")
	theme = appearance.theme
	top_bar.color = appearance.header_color
	top_bar.custom_minimum_size.y = topbar_height if topbar_height > 0 else appearance.header_height
	title.horizontal_alignment = appearance.title_alignment
	title.add_theme_font_size_override("font_size", appearance.title_size)
	for button: Button in [lock_button, close_button]:
		button.custom_minimum_size = Vector2.ONE * appearance.action_size
		button.theme_type_variation = &"WindowAction"
		button.add_theme_constant_override("icon_max_width", appearance.icon_size)
		button.update_minimum_size()
		button.queue_redraw()
	header_actions.queue_sort()
	header_actions.queue_redraw()
	var margins := appearance.content_margins
	for entry in [["margin_left", margins.x], ["margin_top", margins.y], ["margin_right", margins.z], ["margin_bottom", margins.w]]:
		content_panel.add_theme_constant_override(entry[0], entry[1])
	if appearance.frame_style != null:
		$NinePatchRect/Surface.add_theme_stylebox_override("panel", appearance.frame_style)
	else:
		$NinePatchRect/Surface.remove_theme_stylebox_override("panel")
	_update_lock_availability()

## Mount a page from code, or assign Content in an inherited scene.
func set_content(page: Control) -> void:
	if content == page:
		return
	if is_instance_valid(content):
		content_panel.remove_child(content)
	content = page
	if content != null:
		content_panel.add_child(content)
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	request_fit_to_content()

func set_footer(page: Control) -> void:
	for child in footer.get_children():
		footer.remove_child(child)
	footer.visible = page != null
	if page != null:
		footer.add_child(page)
	request_fit_to_content()

func _fit_to_content() -> void:
	if _is_fitting:
		return
	_is_fitting = true
	var previous_size := size
	size = _clamp_window_size(_get_content_fit_size())
	if visible and size != previous_size:
		if is_instance_valid(_host):
			_dock()
		elif position_options == "center" and initial_dock == "center" and not stored_position.is_finite():
			initial_position = get_viewport_rect().size / 2
			position = _get_initial_position()
		_keep_on_screen()
	_is_fitting = false

func _get_content_fit_size() -> Vector2:
	var fit_size := custom_minimum_size
	if preferred_window_size != Vector2.ZERO:
		var available := (get_viewport_rect().size - Vector2(24.0, 32.0)).max(Vector2.ZERO)
		fit_size = fit_size.max(preferred_window_size.min(available))
	if is_instance_valid(_host):
		fit_size.y = _host.size.y
	var content_size := v_box_container.get_combined_minimum_size()
	if content != null:
		content_size = content.get_combined_minimum_size() + _get_content_panel_margins()
		if top_bar.visible:
			content_size.y += top_bar.get_combined_minimum_size().y
		if footer.visible:
			content_size.y += footer.get_combined_minimum_size().y
	# The content VBox sits one pixel inside each edge of the outer frame.
	content_size += Vector2(v_box_container.offset_left - v_box_container.offset_right,
		v_box_container.offset_top - v_box_container.offset_bottom)
	if is_instance_valid(fit_scroll) and fit_scroll.get_child_count() > 0:
		var body := fit_scroll.get_child(0) as Control
		if body != null:
			content_size.y += maxf(0.0, body.get_combined_minimum_size().y - fit_scroll.get_combined_minimum_size().y)
			content_size.y = minf(content_size.y, get_viewport_rect().size.y - 32.0)
	fit_size = fit_size.max(content_size)
	return fit_size

func _get_content_panel_margins() -> Vector2:
	return Vector2(
		content_panel.get_theme_constant("margin_left") + content_panel.get_theme_constant("margin_right"),
		content_panel.get_theme_constant("margin_top") + content_panel.get_theme_constant("margin_bottom")
	)

func request_fit_to_content(wait_frames: int = 2) -> void:
	_fit_request_id += 1
	_fit_to_content_deferred(_fit_request_id, max(0, wait_frames))

func fit_to_content_settled(wait_frames: int = 2) -> void:
	_fit_request_id += 1
	await _fit_to_content_deferred(_fit_request_id, max(0, wait_frames))

func fit_to_content_after_draw() -> void:
	_fit_request_id += 1
	var request_id := _fit_request_id
	await RenderingServer.frame_post_draw
	if request_id != _fit_request_id:
		return
	_fit_to_content()

func _fit_to_content_deferred(request_id: int, wait_frames: int) -> void:
	for _i in range(wait_frames + 1):
		if not is_inside_tree(): return
		await get_tree().process_frame
		if not is_inside_tree() or request_id != _fit_request_id:
			return
		_fit_to_content()
	
func on_enter() -> void:
	if not is_inside_tree(): return
	_enter_serial += 1
	var serial := _enter_serial
	if scene_instance != null:
		SceneManager.promote_scene_instance(scene_instance)
	visible = false
	_prepare_floating_layout()
	$NinePatchRect/Surface.visible = display_mode != "none"
	match display_mode:
		"fullscreen":
			top_bar.visible = false;
			size = get_viewport_rect().size;
		"display":
			top_bar.visible = true;
			size = custom_minimum_size
		"no_header":
			top_bar.visible = false;
			size = custom_minimum_size
		"none":
			top_bar.visible = false;
			$NinePatchRect/Surface.hide()
			size = custom_minimum_size
	
	match position_options:
		"mouse":
			initial_position = get_tree().root.get_viewport().get_mouse_position();
		"center":
			initial_position = get_viewport_rect().size / 2
		"override":
			initial_position = override_position;
	if topbar_transparent:
		top_bar.self_modulate = Color.TRANSPARENT;
	title.visible = show_title;
	_update_resize_handles()

	for child in Helpers.flatten_children(content_panel, true):
		if not is_instance_valid(child) or not child is Control:
			continue
		var control := child as Control
		if control.has_method("on_enter"):
			control.on_enter();

	await get_tree().process_frame;
	if not is_inside_tree() or serial != _enter_serial: return

	if resizable and store_position and stored_size != Vector2.ZERO:
		size = _clamp_window_size(stored_size)
	else:
		await fit_to_content_settled(2)
	if not is_inside_tree() or serial != _enter_serial: return

	var previous_modulate := modulate
	var hidden_layout_modulate := modulate
	hidden_layout_modulate.a = 0.0
	modulate = hidden_layout_modulate
	if not is_instance_valid(_host):
		position = stored_position if store_position and stored_position.is_finite() else _get_initial_position()
	visible = true;
	await get_tree().process_frame;
	if not is_inside_tree(): return
	modulate = previous_modulate
	if serial != _enter_serial or not visible: return
	_fit_to_content()
	if is_instance_valid(_host):
		_dock()
	elif store_position and stored_position.is_finite():
		position = stored_position;
	else:
		position = _get_initial_position()
	_keep_on_screen()
	if scene_instance != null:
		SceneManager.promote_scene_instance(scene_instance)

func _get_initial_position() -> Vector2:
	if initial_dock == "right":
		return Vector2(maxf(0.0, get_viewport_rect().size.x - size.x - 20.0), 66.0).round()
	return (initial_position - size / 2).round()

func _on_viewport_size_changed() -> void:
	if not visible: return
	if get_parent() == _host:
		_dock()
		return
	if display_mode == "fullscreen":
		size = get_viewport_rect().size
		return
	await fit_to_content_settled(1)
	if not is_inside_tree() or not visible: return
	if is_instance_valid(_host):
		_dock()
	elif position_options == "center" and not stored_position.is_finite():
		initial_position = get_viewport_rect().size / 2
		_undocked_position = Vector2.INF
		position = _get_initial_position()
	_keep_on_screen()

func _change_title(s: String) -> void:
	title.text = tr(s);

func _group_root() -> DraggableControl:
	var root := self
	while is_instance_valid(root._host):
		root = root._host
	return root

func _drag_group(delta: Vector2) -> void:
	var root := _group_root()
	var bounds := root.get_global_rect()
	var windows := root._visible_group()
	for window in windows:
		bounds = bounds.merge(window.get_global_rect())
	# Clamp once for the whole group. Moving each window independently can flip sides.
	var limit := (get_viewport_rect().size - bounds.size).max(Vector2.ZERO)
	var shift := (bounds.position + delta).round().clamp(Vector2.ZERO, limit) - bounds.position
	root._moving_group = true
	for window in windows:
		if window.get_parent() == window._host: continue # Already moves with its parent.
		window.global_position += shift
	root._moving_group = false
	if root._undocked_position.is_finite():
		# Keep the original anchor on axes where the group could not move.
		var anchor := root.get_global_rect().get_center() - root.size * 0.5
		if not is_zero_approx(shift.x): root._undocked_position.x = anchor.x
		if not is_zero_approx(shift.y): root._undocked_position.y = anchor.y
	root.stored_position = root._undocked_position if root._undocked_position.is_finite() else root.position

func handle_input(event: InputEvent) -> void:
	if resizing:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			SceneManager.promote_scene_instance(_group_root().scene_instance)
		dragging = event.pressed
	elif dragging and event is InputEventMouseMotion:
		_drag_group(get_global_transform().basis_xform(event.relative))
	else:
		return
	vp.set_input_as_handled()

func _handle_resize_input(event: InputEvent, axis: Vector2) -> void:
	if not resizable:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and scene_instance != null:
			SceneManager.promote_scene_instance(scene_instance)
		resizing = event.pressed
		if resizing:
			dragging = false
			resize_start_mouse = get_global_mouse_position()
			resize_start_size = size
			resize_axis = axis
		else:
			_store_window_size()
		vp.set_input_as_handled()

func _input(event: InputEvent) -> void:
	if resizing and event is InputEventMouseMotion:
		var delta := get_global_mouse_position() - resize_start_mouse
		size = _clamp_window_size(resize_start_size + delta * resize_axis)
		_store_window_size()
		vp.set_input_as_handled()

func close_window(force_close: bool = false) -> void:
	if not force_close and not can_close():
		return
	if force_close:
		_set_close_locked(false)
	if store_position and _host == null:
		stored_position = position;
	if scene_instance != null and scene_instance.scene_info != null and scene_instance.scene_info.allow_multiple_instances:
		scene_instance.hide()
		return
	SceneManager.remove_scene(DataManager.instance.node_to_info(self), false);

func can_close() -> bool:
	return not can_lock or not close_locked
	
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("cancel") and SceneManager.get_front_ui() == self:
		vp.set_input_as_handled()
		if content == null or not content.has_method("handle_ui_back") or not content.handle_ui_back():
			close_requested.emit()

func _clamp_window_size(target_size: Vector2, include_content_minimum: bool = true) -> Vector2:
	var min_size := custom_minimum_size
	if enforce_content_minimum_size and include_content_minimum:
		min_size = min_size.max(_get_content_fit_size())
	var clamped := Vector2(
		maxf(target_size.x, min_size.x),
		maxf(target_size.y, min_size.y)
	)
	if custom_maximum_size.x > 0.0:
		clamped.x = minf(clamped.x, custom_maximum_size.x)
	if custom_maximum_size.y > 0.0:
		clamped.y = minf(clamped.y, custom_maximum_size.y)
	return clamped

func _store_window_size() -> void:
	if store_position or resizable:
		stored_size = size

func _update_resize_handles() -> void:
	resize_handle_x.visible = resizable
	resize_handle_y.visible = resizable
	resize_handle_xy.visible = resizable

func _set_close_locked(locked: bool) -> void:
	close_locked = can_lock and locked
	lock_button.button_pressed = close_locked
	lock_button.icon = appearance.locked_icon if close_locked else appearance.unlocked_icon
	lock_button.tooltip_text = tr("WINDOW_KEEP_OPEN") if not close_locked else tr("WINDOW_ALLOW_CLOSE")

func _update_lock_availability() -> void:
	lock_button.visible = can_lock
	var action_space := (appearance.action_size + 8) * (2 if can_lock else 1)
	# Centered titles reserve equal space on both sides of the header actions.
	var header_margin := title_margin.get_parent() as MarginContainer
	var content_inset := maxi(0, appearance.content_margins.x - header_margin.get_theme_constant("margin_left"))
	title_margin.add_theme_constant_override("margin_left", action_space if appearance.title_alignment == HORIZONTAL_ALIGNMENT_CENTER else content_inset)
	title_margin.add_theme_constant_override("margin_right", action_space)
