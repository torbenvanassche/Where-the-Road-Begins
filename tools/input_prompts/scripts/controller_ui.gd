extends CanvasLayer

const FOCUS_KEY := &"controller_focus_key"
const FOCUS_MEMORY := &"_controller_focus"

@onready var _dock: VBoxContainer = $Dock
@onready var _focus_clip: Control = $FocusClip
@onready var _focus_outline: Panel = $FocusClip/Outline
@onready var _hints: PanelContainer = $Dock/Hints
@onready var _prompts: BoxContainer = $Dock/Hints/Prompts
@onready var _details: PanelContainer = $Dock/Details
@onready var _details_text: Label = $Dock/Details/Text
@onready var _journal: ActionPrompt = $Dock/Hints/Prompts/Journal
@onready var _confirm: ActionPrompt = $Dock/Hints/Prompts/Confirm
@onready var _back: ActionPrompt = $Dock/Hints/Prompts/Back
@onready var _rotate_left: ActionPrompt = $Dock/Hints/Prompts/RotateLeft
@onready var _rotate_right: ActionPrompt = $Dock/Hints/Prompts/RotateRight
@onready var _special: ActionPrompt = $Dock/Hints/Prompts/Special
@onready var _scroll: ActionPrompt = $Dock/Hints/Prompts/Scroll

var _scroll_remainder := 0.0

func active_root() -> Node:
	return $Keyboard if $Keyboard.visible else SceneManager.get_front_ui()

func focusable_controls(root: Node) -> Array[Control]:
	var controls: Array[Control] = []
	_collect_controls(root, controls)
	return controls

func restore_focus(root: Node) -> Control:
	var memory: Dictionary = root.get_meta(FOCUS_MEMORY, {})
	var key: String = memory.get("key", "")
	if not key.is_empty():
		return find_focus_by_key(root, key)
	var path: NodePath = memory.get("path", NodePath())
	var control := root.get_node_or_null(path) as Control if not path.is_empty() else null
	return control if can_focus_in(root, control) else null

func remember_focus(root: Node, control: Control) -> void:
	root.set_meta(FOCUS_MEMORY, {"key": str(control.get_meta(FOCUS_KEY, "")), "path": root.get_path_to(control)})

func find_focus_by_key(root: Node, key: String) -> Control:
	for control: Control in focusable_controls(root):
		if str(control.get_meta(FOCUS_KEY, "")) == key:
			return control
	return null

func can_focus_in(root: Node, control: Control) -> bool:
	return _can_focus(control) and (root == control or root.is_ancestor_of(control))

func _can_focus(control: Control) -> bool:
	return control != null and not control.is_queued_for_deletion() and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE and not (control is BaseButton and control.disabled)

func _collect_controls(node: Node, controls: Array[Control]) -> void:
	if node.is_queued_for_deletion(): return
	if node is Control and not node.is_visible_in_tree(): return
	if node is Control and node.focus_mode == Control.FOCUS_ALL and _can_focus(node):
		controls.append(node)
	for child in node.get_children(): _collect_controls(child, controls)

func _process(delta: float) -> void:
	if not InputManager.is_device(InputManager.InputDevice.CONTROLLER):
		_dock.hide()
		_focus_clip.hide()
		ContentSlotUI.cancel_controller_transfer()
		return
	if WorldLoading.blocks_input or not is_instance_valid(Manager.instance):
		_dock.hide()
		_focus_clip.hide()
		return

	var menu := active_root()
	var focus_owner: Control = null
	if menu == null:
		ContentSlotUI.cancel_controller_transfer()
	else:
		var focused := get_viewport().gui_get_focus_owner()
		if can_focus_in(menu, focused):
			focus_owner = focused

	_update_focus_outline(focus_owner)
	var scroll := _scroll_target(focus_owner, menu) if menu != null and not InputManager.is_remapping else null
	_update_hints(menu, focus_owner, scroll != null)
	_position_dock(menu)
	if scroll != null:
		_scroll_menu(scroll, delta)

func _update_focus_outline(focus_owner: Control) -> void:
	# Texture buttons and sliders lack the shared Button focus style.
	if not (focus_owner is TextureButton or focus_owner is Slider or focus_owner is TabBar or focus_owner is ScrollBar):
		_focus_clip.hide()
		return
	var outline := focus_owner.get_global_rect()
	var clip := get_viewport().get_visible_rect().intersection(outline)
	var parent := focus_owner.get_parent() as CanvasItem
	while parent != null:
		if parent is Control and parent.clip_contents:
			clip = clip.intersection(parent.get_global_rect())
		parent = parent.get_parent() as CanvasItem
	if not clip.has_area():
		_focus_clip.hide()
		return
	_focus_clip.position = clip.position
	_focus_clip.size = clip.size
	_focus_outline.position = outline.position - clip.position
	_focus_outline.size = outline.size
	_focus_clip.show()

func _update_hints(menu: Node, focus_owner: Control, can_scroll: bool) -> void:
	var placing := menu == null and WorldPlacement.structure != null
	var remapping := menu != null and InputManager.is_remapping
	var transferring := ContentSlotUI.controller_transfer_active()
	var slot := focus_owner as ContentSlotUI
	var confirm_key := _get_confirm_key(focus_owner, transferring)
	_journal.visible = menu == null and not placing
	_confirm.visible = placing or (not remapping and not confirm_key.is_empty())
	_back.visible = placing or (menu != null and not remapping)
	_rotate_left.visible = placing
	_rotate_right.visible = placing
	_scroll.visible = can_scroll
	_special.visible = not remapping and slot is PlaceableContentSlotUI and slot.can_drag and slot._get_dragged_placeable() != null and not transferring

	if placing:
		_confirm.configure("primary_action", "PLACEMENT_PLACE")
		_back.configure("cancel", "KEYBIND_CANCEL")
	elif menu != null:
		if _confirm.visible:
			_confirm.configure("ui_accept", confirm_key)
		_back.configure("cancel", "UI_CANCEL_TRANSFER" if transferring else "UI_BACK")

	var tooltip := tr(focus_owner.tooltip_text) if focus_owner != null else ""
	if remapping:
		tooltip = tr("UI_REBIND_WAIT")
	elif focus_owner is LineEdit and focus_owner.get_parent() is SpinBox:
		var adjust := tr("UI_ADJUST_VALUE") % [InputManager.action_label("ui_left"), InputManager.action_label("ui_right"), InputManager.action_label("ui_focus_prev"), InputManager.action_label("ui_focus_next")]
		tooltip = adjust + ("\n" + tooltip if not tooltip.is_empty() else "")
	_details.visible = not tooltip.is_empty()
	_details_text.text = tooltip
	_hints.visible = not remapping
	_dock.show()

func _get_confirm_key(focus_owner: Control, transferring: bool) -> String:
	if focus_owner is LineEdit:
		return "UI_EDIT_TEXT" if focus_owner.editable else ""
	if not focus_owner is BaseButton or focus_owner.disabled:
		return ""
	if not focus_owner is ContentSlotUI:
		return "UI_CONFIRM"
	var slot := focus_owner as ContentSlotUI
	if not slot.can_drag or slot.contentSlot == null or not slot.contentSlot.is_unlocked:
		return ""
	if transferring:
		return "UI_TRANSFER_TO"
	if slot is EquipmentSlotUI:
		return "UI_EQUIP" if not slot.rank_locked else ""
	if slot.contentSlot.get_content() != null and slot.contentSlot.count > 0:
		return "UI_PICK_UP"
	return ""

func _scroll_target(focus_owner: Node, menu: Node) -> ScrollContainer:
	var node := focus_owner
	while node != null:
		if node is ScrollContainer and _has_vertical_overflow(node):
			return node
		if node == menu:
			break
		node = node.get_parent()
	for child: ScrollContainer in menu.find_children("*", "ScrollContainer", true, false):
		if _has_vertical_overflow(child):
			return child
	return null

func _has_vertical_overflow(scroll: ScrollContainer) -> bool:
	if not scroll.is_visible_in_tree() or scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
		return false
	var bar := scroll.get_v_scroll_bar()
	return bar.max_value > bar.page + 1.0

func _scroll_menu(scroll: ScrollContainer, delta: float) -> void:
	var axis := Input.get_action_strength("ui_scroll_down") - Input.get_action_strength("ui_scroll_up")
	if absf(axis) <= 0.1:
		return
	_scroll_remainder += axis * 600.0 * delta
	var pixels := int(_scroll_remainder)
	scroll.scroll_vertical += pixels
	_scroll_remainder -= pixels

func get_hint_area() -> Control:
	return _dock

func _position_dock(menu: Node) -> void:
	var viewport := get_viewport().get_visible_rect().grow(-8.0)
	_details_text.custom_minimum_size.x = clampf(viewport.size.x - 40.0, 1.0, 360.0)
	var menu_rect := _get_menu_rect(menu)
	var size := _measure_dock(false)
	var position := _find_dock_position(viewport, menu_rect, size)
	var stacked := false
	if not position.is_finite() and _hints.visible:
		var stacked_size := _measure_dock(true)
		var stacked_position := _find_dock_position(viewport, menu_rect, stacked_size)
		if stacked_position.is_finite():
			stacked = true
			size = stacked_size
			position = stacked_position
	_prompts.vertical = stacked
	_dock.size = size
	_dock.position = position if position.is_finite() else _dock_corner(viewport, _dock.size)

func _measure_dock(stacked: bool) -> Vector2:
	var size := Vector2.ZERO
	if _hints.visible:
		var count := 0
		for prompt: Control in _prompts.get_children():
			if not prompt.visible:
				continue
			var minimum := prompt.get_combined_minimum_size()
			if stacked:
				size.x = maxf(size.x, minimum.x)
				size.y += minimum.y
			else:
				size.x += minimum.x
				size.y = maxf(size.y, minimum.y)
			count += 1
		var gaps := maxi(count - 1, 0) * _prompts.get_theme_constant("separation")
		size += Vector2(0, gaps) if stacked else Vector2(gaps, 0)
		size += _hints.get_theme_stylebox("panel").get_minimum_size()
	if _details.visible:
		var details_size := _details.get_combined_minimum_size()
		size.x = maxf(size.x, details_size.x)
		size.y += details_size.y
		if _hints.visible:
			size.y += _dock.get_theme_constant("separation")
	return size

func _dock_corner(viewport: Rect2, size: Vector2) -> Vector2:
	return viewport.end - size - Vector2(12.0, 4.0)

func _find_dock_position(viewport: Rect2, menu_rect: Rect2, size: Vector2) -> Vector2:
	var corner := _dock_corner(viewport, size)
	if viewport.encloses(Rect2(corner, size)) and not Rect2(corner, size).intersects(menu_rect.grow(4.0)):
		return corner
	for candidate: Vector2 in [
		Vector2(corner.x, menu_rect.end.y + 4.0),
		Vector2(menu_rect.end.x + 8.0, corner.y),
		Vector2(menu_rect.position.x - size.x - 8.0, corner.y),
		Vector2(corner.x, menu_rect.position.y - size.y - 4.0),
	]:
		if viewport.encloses(Rect2(candidate, size)):
			return candidate
	return Vector2.INF

func _get_menu_rect(menu: Node) -> Rect2:
	if not menu is Control:
		return Rect2()
	var center := menu.get_node_or_null("CenterContainer")
	if center != null:
		for child in center.get_children():
			if child is Control and child.is_visible_in_tree():
				return child.get_global_rect()
	return menu.get_global_rect()

func _input(event: InputEvent) -> void:
	if InputManager.is_remapping or not (event is InputEventJoypadButton or event is InputEventJoypadMotion): return
	var root := active_root()
	if root == null: return
	var focus_owner := get_viewport().gui_get_focus_owner()
	if $Keyboard.visible and event.is_action_pressed("cancel"):
		$Keyboard.dismiss(false)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("cancel") and ContentSlotUI.controller_transfer_active():
		ContentSlotUI.cancel_controller_transfer()
		get_viewport().set_input_as_handled()
		return
	# Shoulder traversal is independent of spatial navigation and reaches every field.
	if event.is_action_pressed("ui_focus_next") or event.is_action_pressed("ui_focus_prev"):
		var controls := focusable_controls(root)
		if not controls.is_empty():
			var index := controls.find(focus_owner)
			var direction := 1 if event.is_action_pressed("ui_focus_next") else -1
			controls[posmod(index + direction, controls.size())].grab_focus()
		get_viewport().set_input_as_handled()
		return
	# SpinBox delegates focus to its LineEdit, whose arrows otherwise edit text.
	if focus_owner is LineEdit and focus_owner.get_parent() is SpinBox:
		var spin := focus_owner.get_parent() as SpinBox
		if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
			if spin.editable:
				spin.value += spin.step * (-1 if event.is_action_pressed("ui_left") else 1)
			get_viewport().set_input_as_handled()
	elif focus_owner is LineEdit and focus_owner.editable and event.is_action_pressed("ui_accept"):
		$Keyboard.open_for(focus_owner)
		get_viewport().set_input_as_handled()
