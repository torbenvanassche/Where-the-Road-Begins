class_name QuestListItemUI extends VBoxContainer

signal details_requested(quest: Quest, expanded: bool)

@export var column_header := false

@onready var title_label: Label = $Margin/Columns/Commission/Title
@onready var target_label: Label = $Margin/Columns/Commission/Target
@onready var crew_label: Label = $Margin/Columns/Crew
@onready var status_label: Label = $Margin/Columns/Status
@onready var details_button: Button = $Margin/Columns/Actions/Details
@onready var collect_button: Button = $Margin/Columns/Actions/CollectSlot/Collect
@onready var details_panel: MarginContainer = $DetailsPanel
@onready var detail_target: Label = $DetailsPanel/Content/Target
@onready var detail_status: Label = $DetailsPanel/Content/Status
@onready var summary_label: Label = $DetailsPanel/Content/Summary
@onready var waiting_details: VBoxContainer = $DetailsPanel/Content/Waiting
@onready var waiting_reason: Label = $DetailsPanel/Content/Waiting/Reason
@onready var waiting_next_step: Label = $DetailsPanel/Content/Waiting/NextStep
@onready var detail_crew: Label = $DetailsPanel/Content/Facts/Crew
@onready var detail_payment: Label = $DetailsPanel/Content/Facts/Payment
@onready var detail_risk: Label = $DetailsPanel/Content/Facts/Risk
@onready var pay_controls: VBoxContainer = $DetailsPanel/Content/PayControls
@onready var pay_total: SpinBox = $DetailsPanel/Content/PayControls/Offer/Total
@onready var pay_cost: Label = $DetailsPanel/Content/PayControls/Adjustment/Cost
@onready var raise_pay_button: Button = $DetailsPanel/Content/PayControls/Adjustment/RaisePay
@onready var pay_feedback: Label = $DetailsPanel/Content/PayFeedback
@onready var withdraw_button: Button = $DetailsPanel/Content/Withdraw

var quest: Quest
var _refresh_gate: RefreshGate
var _pay_current_total := -1
var _pay_draft_total := 0

func _ready() -> void:
	if column_header:
		$Margin/Columns.custom_minimum_size.y = 28
		title_label.text = "QUEST_COMMISSION_COLUMN_TITLE"
		crew_label.text = "QUEST_COMMISSION_COLUMN_CREW"
		status_label.text = "QUEST_COMMISSION_COLUMN_STATUS"
		for heading: Label in [title_label, crew_label, status_label]:
			heading.theme_type_variation = &"SectionHeading"
			heading.uppercase = true
		target_label.hide()
		details_button.hide()
		return
	_refresh_gate = RefreshGate.new(self, refresh)
	details_button.toggled.connect(func(expanded: bool) -> void:
		details_requested.emit(quest, expanded)
	)
	collect_button.pressed.connect(func() -> void: quest.parse_reward())
	var pay_field := pay_total.get_line_edit()
	pay_field.tooltip_text = tr("COMMISSION_PAY_TOTAL")
	pay_field.text_changed.connect(_preview_typed_pay)
	pay_total.value_changed.connect(func(value: float) -> void: _update_pay_cost(roundi(value)))
	raise_pay_button.pressed.connect(_raise_pay)
	withdraw_button.pressed.connect(_withdraw_commission)
	if Manager.instance != null and Manager.instance.hub != null:
		var hub := Manager.instance.hub
		hub.changed.connect(_queue_waiting_refresh)
		hub.faction_activity_changed.connect(_queue_waiting_refresh)
		hub.mapped_changed.connect(_queue_waiting_refresh)
		var player := Manager.instance.player_instance
		if is_instance_valid(player):
			player.currency_amount_changed.connect(_queue_waiting_refresh)

func _can_withdraw() -> bool:
	return quest != null and quest.is_state(Quest.QuestState.WAITING) and quest.party.is_empty()

func _withdraw_commission() -> void:
	if _can_withdraw():
		Manager.instance.quests.cancel_quest(quest)

func setup(value: Quest) -> void:
	quest = value
	quest.state_machine.state_entered.connect(_queue_refresh.unbind(1))
	refresh()

func _queue_refresh() -> void:
	_refresh_gate.request()

func _queue_waiting_refresh() -> void:
	if details_panel.is_visible_in_tree() and _can_withdraw():
		_queue_refresh()

func refresh() -> void:
	if quest == null or SaveGames.is_loading:
		return
	title_label.text = get_title(quest)
	target_label.text = get_target(quest)
	crew_label.text = get_crew(quest)
	status_label.text = get_status(quest)
	status_label.add_theme_color_override("font_color", QuestStatePresentation.get_color(quest.state_machine.get_current_state()))
	collect_button.visible = quest.is_state(Quest.QuestState.COMPLETE)
	for label: Label in [title_label, target_label, crew_label, status_label]:
		label.tooltip_text = label.text
	if details_panel.visible:
		_refresh_details()

func set_expanded(expanded: bool) -> void:
	details_button.set_pressed_no_signal(expanded)
	details_button.text = "QUEST_COMMISSION_HIDE_DETAILS" if expanded else "QUEST_COMMISSION_DETAILS"
	details_panel.visible = expanded
	if expanded:
		_refresh_details()
	else:
		_pay_current_total = -1
		pay_feedback.hide()

func _refresh_details() -> void:
	detail_target.text = target_label.text
	detail_status.text = status_label.text
	detail_status.add_theme_color_override("font_color", status_label.get_theme_color("font_color"))
	var complete := quest.is_state(Quest.QuestState.COMPLETE)
	var profile := quest.get_profile()
	summary_label.text = quest.outcome.get_summary() if complete and quest.outcome != null else ""
	if summary_label.text.is_empty() and profile != null:
		summary_label.text = profile.get_description()
	summary_label.visible = not summary_label.text.is_empty()
	var waiting_status := Manager.instance.quests.get_waiting_commission_status(quest) if _can_withdraw() else PackedStringArray()
	waiting_details.visible = not waiting_status.is_empty()
	if waiting_details.visible:
		waiting_reason.text = waiting_status[0]
		waiting_next_step.text = waiting_status[1]
		waiting_next_step.visible = not waiting_next_step.text.is_empty()
	detail_crew.text = tr("QUEST_COMMISSION_CREW_DETAIL") % crew_label.text
	detail_payment.text = tr("QUEST_PAYMENT_OFFERED") % quest.get_offered_currency_reward()
	var risk_key := quest.get_effective_risk_key()
	detail_risk.visible = not risk_key.is_empty()
	detail_risk.text = tr("QUEST_DETAIL_RISK") % tr(risk_key) if detail_risk.visible else ""
	_refresh_pay_controls()
	withdraw_button.visible = _can_withdraw()

func _refresh_pay_controls() -> void:
	var limit := Manager.instance.quests.get_commission_pay_limit(quest) if _can_withdraw() else -1
	var focus_owner := get_viewport().gui_get_focus_owner()
	var pay_had_focus := focus_owner != null and pay_controls.is_ancestor_of(focus_owner)
	pay_controls.visible = limit >= 0
	if not pay_controls.visible:
		_pay_current_total = -1
		if pay_had_focus: details_button.grab_focus()
		return
	var current := quest.get_offered_currency_reward()
	if _pay_current_total != current or roundi(pay_total.max_value) != limit:
		var draft := clampi(_pay_draft_total, current, limit) if _pay_current_total == current else current
		_pay_current_total = current
		pay_total.max_value = limit
		pay_total.min_value = current
		pay_total.set_value_no_signal(draft)
		pay_total.get_line_edit().text = str(draft)
		pay_total.editable = limit > current
		pay_total.get_line_edit().focus_mode = Control.FOCUS_ALL if pay_total.editable else Control.FOCUS_NONE
		_update_pay_cost(draft)
	if pay_had_focus and not pay_total.editable: details_button.grab_focus()

func _preview_typed_pay(text: String) -> void:
	# Preview a draft before SpinBox clamps individual digits to its bounds.
	_update_pay_cost(text.to_int() if text.is_valid_int() else _pay_current_total)

func _update_pay_cost(total: int) -> void:
	_pay_draft_total = total
	var over_budget := total > roundi(pay_total.max_value)
	var increase := maxi(0, total - _pay_current_total)
	if not pay_total.editable:
		pay_cost.text = tr("COMMISSION_PAY_NO_BUDGET")
	elif over_budget:
		pay_cost.text = tr("COMMISSION_PAY_NOT_ENOUGH")
	else:
		pay_cost.text = tr("COMMISSION_PAY_ADDITIONAL_COST_ONE") if increase == 1 else tr("COMMISSION_PAY_ADDITIONAL_COST") % increase
	raise_pay_button.disabled = not pay_total.editable or increase == 0 or over_budget

func _raise_pay() -> void:
	var had_focus := raise_pay_button.has_focus()
	var error := Manager.instance.quests.raise_commission_pay(quest, _pay_draft_total)
	pay_feedback.text = tr("COMMISSION_PAY_UPDATED") % quest.get_offered_currency_reward() if error.is_empty() else tr(error)
	pay_feedback.theme_type_variation = &"StatusSuccessLabel" if error.is_empty() else &"StatusWarningLabel"
	pay_feedback.show()
	refresh()
	if had_focus and (raise_pay_button.disabled or not raise_pay_button.is_visible_in_tree()):
		if pay_controls.is_visible_in_tree() and pay_total.editable:
			pay_total.get_line_edit().grab_focus()
		else:
			details_button.grab_focus()

static func get_title(commission: Quest) -> String:
	var profile := commission.get_profile()
	if profile != null:
		return profile.get_display_name()
	var key := "QUEST_TYPE_%s" % commission.quest_key.to_upper()
	var title := str(TranslationServer.translate(key))
	return commission.quest_key.capitalize() if title == key else title

static func get_target(commission: Quest) -> String:
	if commission.quest_key == "scout":
		var direction_key := str(commission.context.get("scout_direction_key", ""))
		var direction := str(TranslationServer.translate(direction_key)) if not direction_key.is_empty() else ""
		var distance := int(commission.context.get("scout_distance", 0))
		if not direction.is_empty() and direction != direction_key and distance > 0:
			return TranslationServer.translate("QUEST_LOCATION_SCOUT_BOARD") % [direction, distance]
		return TranslationServer.translate("QUEST_LOCATION_UNCHARTED_FRONTIER")
	var location := commission.location
	if is_instance_valid(location) and location.structure != null and location.structure.structure_info != null:
		return location.structure.structure_info.get_display_name()
	return TranslationServer.translate("UNKNOWN")

static func get_crew(commission: Quest) -> String:
	var names := PackedStringArray()
	for member: NPC in commission.party:
		if is_instance_valid(member):
			names.append(member.get_display_name())
	return str(TranslationServer.translate("QUEST_PARTY_UNASSIGNED")) if names.is_empty() else ", ".join(names)

static func get_status(commission: Quest) -> String:
	var state := commission.state_machine.get_current_state()
	if state == "waiting":
		var departure_day := commission.get_scout_departure_day()
		if departure_day > Manager.instance.time_of_day.get_day_number():
			return TranslationServer.translate("QUEST_SCOUT_SCHEDULED") % departure_day
	if state == "complete":
		return TranslationServer.translate("QUEST_COMMISSION_READY_TO_COLLECT")
	var key := "QUEST_STATE_%s" % state.to_upper()
	var status := str(TranslationServer.translate(key))
	return state.capitalize() if status == key else status
