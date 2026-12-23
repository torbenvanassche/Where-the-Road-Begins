class_name HubOverviewUI
extends PanelContainer

const OPERATION_CARD_SCENE := preload("res://scenes/ui/components/operation_card.tscn")
const ATTENTION_ROW_SCENE := preload("res://scenes/ui/components/journal_attention_row.tscn")
const ATTENTION_ACTION := ^"Margin/Content/Action"

@onready var attention_section: VBoxContainer = $Margin/Scroll/VBox/Attention
@onready var attention_rows: VBoxContainer = $Margin/Scroll/VBox/Attention/Rows
@onready var operations_container: VBoxContainer = $Margin/Scroll/VBox/Operations
@onready var standing_panel: Control = $Margin/Scroll/VBox/StandingPanel
@onready var reputation_progress: ProgressBar = $Margin/Scroll/VBox/StandingPanel/Margin/Content/Metrics/Reputation/Progress
@onready var reputation_value: Label = $Margin/Scroll/VBox/StandingPanel/Margin/Content/Metrics/Reputation/Value
@onready var notoriety_progress: ProgressBar = $Margin/Scroll/VBox/StandingPanel/Margin/Content/Metrics/Notoriety/Progress
@onready var notoriety_value: Label = $Margin/Scroll/VBox/StandingPanel/Margin/Content/Metrics/Notoriety/Value
@onready var prestige_value: Label = $Margin/Scroll/VBox/StandingPanel/Margin/Content/Metrics/Prestige/Margin/Content/Value

var _refresh_gate: RefreshGate
var _attention_cards: Dictionary[String, PanelContainer] = {}

func _ready() -> void:
	_refresh_gate = RefreshGate.new(self, _refresh)
	notoriety_progress.get_parent().hide()
	if Manager.instance != null:
		if Manager.instance.hub != null and not Manager.instance.hub.changed.is_connected(_queue_refresh):
			Manager.instance.hub.changed.connect(_queue_refresh)
		if Manager.instance.hub != null and not Manager.instance.hub.faction_activity_changed.is_connected(_queue_refresh):
			Manager.instance.hub.faction_activity_changed.connect(_queue_refresh)
		if Manager.instance.hub != null:
			Manager.instance.hub.mapped_changed.connect(_queue_refresh)
		if Manager.instance.operations != null and not Manager.instance.operations.operations_changed.is_connected(_queue_refresh):
			Manager.instance.operations.operations_changed.connect(_queue_refresh)
		if Manager.instance.quests != null:
			Manager.instance.quests.quest_list_changed.connect(_queue_refresh)
		if Manager.instance.transport != null:
			Manager.instance.transport.changed.connect(_queue_refresh)
		if Manager.instance.reputation != null and not Manager.instance.reputation.changed.is_connected(_queue_refresh):
			Manager.instance.reputation.changed.connect(_queue_refresh)
	_refresh()

func _queue_refresh() -> void:
	if _refresh_gate != null: _refresh_gate.request()

func _refresh() -> void:
	if not is_node_ready() or Manager.instance == null or Manager.instance.hub == null:
		return
	var hub := Manager.instance.hub
	_refresh_standing(hub)
	_refresh_attention()
	_refresh_operations()

func _refresh_standing(hub: HubState) -> void:
	var standing: GuildReputation = Manager.instance.reputation
	var reputation: int = standing.reputation if standing != null else 0
	var notoriety: int = standing.notoriety if standing != null else 0
	reputation_progress.value = clampi(reputation, 0, int(reputation_progress.max_value))
	notoriety_progress.value = clampi(notoriety, 0, int(notoriety_progress.max_value))
	reputation_value.text = "%d / %d" % [reputation, int(reputation_progress.max_value)]
	notoriety_value.text = "%d / %d" % [notoriety, int(notoriety_progress.max_value)]
	prestige_value.text = str(hub.prestige)
	prestige_value.tooltip_text = tr("STANDING_PRESTIGE_HINT") % hub.recruitment_prestige
	standing_panel.tooltip_text = standing.get_detailed_summary() if standing != null else ""

func _refresh_attention() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	var previous_focus := focus.find_prev_valid_focus() if focus != null and attention_rows.is_ancestor_of(focus) else null
	var keys: Array[String] = []
	var waiting: Array[Quest] = []
	var quests := Manager.instance.quests
	if quests != null:
		var day := Manager.instance.time_of_day.get_day_number()
		for commission: Quest in quests.get_commissions():
			if commission.is_state(Quest.QuestState.COMPLETE) and not commission.context.get("reward_claimed", false):
				var key := "collect_%d" % commission.get_instance_id()
				_set_attention_row(keys, key, _commission_title(commission), tr("JOURNAL_ATTENTION_COLLECT"),
					"QUEST_ACTION_CLAIM_REWARD", commission.parse_reward, &"StatusSuccessLabel")
			elif commission.is_state(Quest.QuestState.WAITING) and commission.party.is_empty() and commission.get_scout_departure_day() <= day:
				waiting.append(commission)

	var transport := Manager.instance.transport
	if transport != null and not transport.active_shipment.is_empty() and transport.active_shipment.blocked:
		var destination := transport.active_shipment.destination
		var key := "shipment_%s" % destination
		_set_attention_row(keys, key, tr(transport.get_request(destination).title_key), tr("JOURNAL_ATTENTION_BLOCKED"),
			"JOURNAL_ATTENTION_VIEW_TRADE", transport.open_window.bind(destination))

	for commission: Quest in waiting:
		var key := "waiting_%d" % commission.get_instance_id()
		var waiting_status := quests.get_waiting_commission_status(commission)
		var reason := waiting_status[0] if not waiting_status.is_empty() else tr("JOURNAL_ATTENTION_WAITING")
		_set_attention_row(keys, key, _commission_title(commission), reason,
			"JOURNAL_ATTENTION_VIEW_COMMISSION", _open_commission.bind(commission))

	var focus_removed := false
	for key: String in _attention_cards.keys():
		if keys.has(key): continue
		var card := _attention_cards[key]
		focus_removed = focus_removed or (focus != null and card.is_ancestor_of(focus))
		attention_rows.remove_child(card)
		card.queue_free()
		_attention_cards.erase(key)
	attention_section.visible = not keys.is_empty()
	if focus_removed:
		if not keys.is_empty():
			(_attention_cards[keys[0]].get_node(ATTENTION_ACTION) as Button).grab_focus()
		elif is_instance_valid(previous_focus) and previous_focus.is_visible_in_tree():
			previous_focus.grab_focus()

func _set_attention_row(
	keys: Array[String], key: String, title: String, status_text: String, action_key: String,
	callback: Callable, variation: StringName = &"StatusWarningLabel"
) -> void:
	var card: PanelContainer = _attention_cards.get(key)
	if card == null:
		card = ATTENTION_ROW_SCENE.instantiate() as PanelContainer
		_attention_cards[key] = card
		attention_rows.add_child(card)
		var action := card.get_node(ATTENTION_ACTION) as Button
		action.text = action_key
		action.set_meta("controller_focus_key", key)
		action.pressed.connect(callback)
	var status := card.get_node("Margin/Content/Copy/Status") as Label
	status.text = status_text
	status.theme_type_variation = variation
	(card.get_node("Margin/Content/Copy/Title") as Label).text = title
	if card.get_index() != keys.size(): attention_rows.move_child(card, keys.size())
	keys.append(key)

func _commission_title(commission: Quest) -> String:
	return "%s · %s" % [QuestListItemUI.get_title(commission), QuestListItemUI.get_target(commission)]

func _open_commission(commission: Quest) -> void:
	var info := DataManager.instance.get_scene_by_name("quest_list_ui")
	if info != null: info.queue(_show_commission.bind(commission))

func _show_commission(info: SceneInfo, commission: Quest) -> void:
	if not is_visible_in_tree() or not Manager.instance.quests.get_commissions().has(commission): return
	var window := SceneManager.add_companion(info, self)
	if window == null: return
	var board_window := window.node as DraggableControl
	window.on_enter.emit()
	var board := board_window.content as QuestListUI
	await board.show_commission(commission)
	if board_window.is_visible_in_tree():
		board_window.visibility_changed.connect(_restore_commission_focus.bind(commission.get_instance_id()), CONNECT_ONE_SHOT)

func _restore_commission_focus(commission_id: int) -> void:
	var front := SceneManager.get_front_ui()
	if front == null or not front.is_ancestor_of(self): return
	var card: PanelContainer = _attention_cards.get("waiting_%d" % commission_id)
	if card == null: card = _attention_cards.get("collect_%d" % commission_id)
	if card != null and card.is_visible_in_tree():
		(card.get_node(ATTENTION_ACTION) as Button).grab_focus()

func _refresh_operations() -> void:
	_clear_container(operations_container)
	var active_operations: Array[HubOperation] = []
	if Manager.instance.operations != null:
		active_operations = Manager.instance.operations.get_active_operations()
	for operation: HubOperation in active_operations:
		if operation == null or operation.quest == null:
			continue
		if not operation.quest.uses_guild_roster(): continue
		var card := _create_operation_card(operation)
		operations_container.add_child(card)
		(card as OperationCardUI).setup(operation)
	if operations_container.get_child_count() == 0:
		var empty_label := Label.new()
		empty_label.text = tr("HUB_NO_ACTIVE_OPERATIONS")
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.theme_type_variation = &"MutedLabel"
		operations_container.add_child(empty_label)

func _create_operation_card(_operation: HubOperation) -> Control:
	return OPERATION_CARD_SCENE.instantiate() as OperationCardUI

func _clear_container(container: Container) -> void:
	if container == null:
		return
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
