class_name PlayerController
extends CharacterBody3D

@onready var inventory: Inventory = $Inventory
@onready var interactor: Area3D = $Interactor
@onready var movement: PlayerMovement = $Movement
@onready var interactor_component: PlayerInteractor = $Interactor

var return_position: Vector3

signal currency_amount_changed();
var currency: int: 
	set(value):
		currency = value;
		currency_amount_changed.emit()
		

var selected_hex: HexBase:
	get:
		return interactor_component.selected_hex if interactor_component != null else null
	set(value):
		if interactor_component != null:
			interactor_component.selected_hex = value

var current_triggers: Array[Interaction]:
	get:
		if interactor_component != null:
			return interactor_component.current_triggers
		
		var empty: Array[Interaction] = []
		return empty

signal hex_picked(hex: HexBase)

func _ready() -> void:
	interactor_component.hex_picked.connect(_on_hex_picked)

func _physics_process(delta: float) -> void:
	if not _world_accepts_input():
		velocity = Vector3.ZERO
		return
	movement.physics_process(delta)

func _world_accepts_input() -> bool:
	var active := SceneManager.get_active_scene()
	return not WorldLoading.blocks_input and not SaveGames.is_loading and active != null and active.node is HexGrid and active.node.initialized

func _unhandled_input(event: InputEvent) -> void:
	if not _world_accepts_input(): return
	if event.is_action_pressed("inventory"):
		toggle_hub_tab("inventory")
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("journal"):
		toggle_journal()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("hub"):
		toggle_hub_tab("operations")
		get_viewport().set_input_as_handled()
		return
	
	if event.is_action_pressed("primary_action"):
		if Manager.instance.controller_ui_active(): return
		if not interactor_component.interact():
			pick_hex_from_mouse()

func pick_hex_from_mouse() -> HexBase:
	return interactor_component.pick_hex_from_mouse()

func add_trigger(other: Area3D) -> void:
	interactor_component.add_trigger(other)

func remove_trigger(other: Area3D) -> void:
	interactor_component.remove_trigger(other)

func get_hex() -> HexBase:
	return movement.get_hex()

func toggle_inventory() -> void:
	toggle_hub_tab("inventory")

func toggle_journal() -> void:
	var journal_scene := DataManager.instance.get_scene_by_name("hub_window")
	if journal_scene == null:
		return
	for instance in journal_scene.get_live_instances():
		if SceneManager.is_visible(instance):
			(instance.node as DraggableControl).close_requested.emit()
			return
	journal_scene.queue(_open_hub_window.bind("projects"))

func toggle_hub_tab(tab_id: String) -> void:
	if DataManager.instance == null or not Manager.instance.campaign.is_journal_tab_introduced(tab_id):
		return
	var hub_window := DataManager.instance.get_scene_by_name("hub_window")
	if hub_window == null:
		return
	for instance in hub_window.get_live_instances():
		if not SceneManager.is_visible(instance):
			continue
		var window := instance.node as DraggableControl
		var hub_ui := window.content as HubWindowUI if window != null else null
		if hub_ui != null and hub_ui.active_tab != tab_id:
			hub_ui.show_tab(tab_id)
			SceneManager.promote_scene_instance(instance)
			return
		if window != null:
			window.close_requested.emit()
		return
	hub_window.queue(_open_hub_window.bind(tab_id))

## Location interactions open a page without toggling an already-open journal shut.
func open_hub_tab(tab_id: String, faction_id: StringName = &"") -> void:
	var hub_window := DataManager.instance.get_scene_by_name("hub_window")
	if hub_window == null:
		return
	for instance: SceneInstance in hub_window.get_live_instances():
		if SceneManager.is_visible(instance):
			var journal := (instance.node as DraggableControl).content as HubWindowUI
			if tab_id == "people":
				journal.show_people(faction_id)
			else:
				journal.show_tab(tab_id)
			SceneManager.promote_scene_instance(instance)
			return
	hub_window.queue(_open_hub_window.bind(tab_id, faction_id))

func _open_hub_window(window_info: SceneInfo, tab_id: String, faction_id: StringName = &"") -> void:
	var window_instance := SceneManager.add(window_info, false)
	if window_instance == null:
		return
	var window := window_instance.node as DraggableControl
	var hub_ui := window.content as HubWindowUI if window != null else null
	if hub_ui != null:
		if tab_id == "people":
			hub_ui.show_people(faction_id)
		else:
			hub_ui.show_tab(tab_id)
	window_instance.on_enter.emit()

func set_return_position() -> void:
	return_position = global_position

func return_to_cached_position() -> void:
	global_position = return_position
	Manager.instance.spring_arm_camera.snap_to_target()

func _on_hex_picked(hex: HexBase) -> void:
	hex_picked.emit(hex)
