class_name TavernRosterUI
extends PanelContainer

const ROSTER_ROW_SCENE := preload("res://scenes/ui/components/tavern_roster_row.tscn")

@onready var roster_rows: VBoxContainer = $MarginContainer/VBoxContainer/RosterRows
@onready var empty_label: Label = $MarginContainer/VBoxContainer/EmptyRosterLabel

var roster_source: Interaction

func setup_interaction(interaction: Interaction) -> void:
	var refresh_callable := Callable(self, "_refresh_roster")
	if roster_source != null and is_instance_valid(roster_source):
		if roster_source.has_signal("npc_roster_changed") and roster_source.is_connected("npc_roster_changed", refresh_callable):
			roster_source.disconnect("npc_roster_changed", refresh_callable)
	roster_source = interaction
	if roster_source != null and roster_source.has_signal("npc_roster_changed"):
		if not roster_source.is_connected("npc_roster_changed", refresh_callable):
			roster_source.connect("npc_roster_changed", refresh_callable)

func _ready() -> void:
	if Manager.instance != null and Manager.instance.quests != null and not Manager.instance.quests.quest_list_changed.is_connected(_refresh_roster):
		Manager.instance.quests.quest_list_changed.connect(_refresh_roster)

func on_enter() -> void:
	_refresh_roster()

func _refresh_roster() -> void:
	if roster_rows == null:
		return
	for child in roster_rows.get_children():
		roster_rows.remove_child(child)
		child.queue_free()

	var roster: Array[SceneInstance] = []
	if roster_source != null and is_instance_valid(roster_source) and roster_source.has_method("get_roster_npcs"):
		for scene_instance: SceneInstance in roster_source.call("get_roster_npcs"):
			roster.append(scene_instance)
	empty_label.visible = roster.is_empty()

	for npc_scene_instance in roster:
		var npc := npc_scene_instance.node as NPC
		if npc != null:
			var row := _create_roster_row(npc) as TavernRosterRowUI
			roster_rows.add_child(row)
			row.setup(npc)

func _create_roster_row(npc: NPC) -> Control:
	var row := ROSTER_ROW_SCENE.instantiate() as TavernRosterRowUI
	row.details_requested.connect(_open_npc_details.bind(npc))
	return row

func _open_npc_details(npc: NPC) -> void:
	NpcDetailsUI.open_for(npc, self)
