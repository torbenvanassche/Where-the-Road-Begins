class_name ContextMenu
extends PopupMenu

var menu_items: Array[ContextMenuItem]
var minimum_width := 100

func _init(data: Array[ContextMenuItem] = []) -> void:
	for item in data:
		add(item)

func _ready() -> void:
	close_requested.connect(_on_close)
	popup_hide.connect(_on_close)
	index_pressed.connect(_on_idx)

func add(cmi: ContextMenuItem) -> void:
	if cmi.submenu != null and cmi.submenu.menu_items.is_empty():
		return

	menu_items.append(cmi)
	var idx: int = menu_items.size() - 1;
	cmi.idx = idx;
	
	if cmi.submenu == null: 
		add_item(tr(cmi.id), cmi.idx);
		set_item_disabled(cmi.idx, !cmi.enabled)
	else:
		add_submenu_node_item(tr(cmi.id), cmi.submenu, cmi.idx)

func _on_idx(index: int) -> void:
	var found_item: Array[ContextMenuItem] = menu_items.filter(func(x: ContextMenuItem) -> bool: return x.idx == index)
	for item in found_item:
		if item.function.is_valid():
			item.function.call()
	close_requested.emit();

func _on_close() -> void:
	queue_free()

func open_beside(slot: Control) -> void:
	if menu_items.is_empty():
		queue_free()
		return
	popup_beside(self, slot, minimum_width)

## Context actions stay next to the item they affect, including for controller selection.
static func popup_beside(menu: PopupMenu, slot: Control, min_width: int) -> void:
	menu.reset_size()
	var bounds := slot.get_global_rect()
	var screen := slot.get_viewport_rect().size
	var extent := Vector2(maxi(min_width, menu.size.x), menu.size.y).min(screen)
	var point := Vector2(bounds.end.x + 8, bounds.position.y)
	if point.x + extent.x > screen.x:
		point.x = bounds.position.x - extent.x - 8
	point = point.clamp(Vector2.ZERO, screen - extent)
	slot.visibility_changed.connect(menu.hide, CONNECT_ONE_SHOT)
	menu.popup(Rect2i(Vector2i(point), Vector2i(extent)))
