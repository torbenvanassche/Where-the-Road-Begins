extends Node3D

const VISIT := preload("res://scenes/campaign/village_visit.tscn")

@export var rules: VillageLifeRules
@onready var campaign := get_parent() as SettlementCampaign

var _rng := RandomNumberGenerator.new()
var _next_visit := 0.0
var _breaks: Dictionary[int, float] = {}

func _ready() -> void:
	_next_visit = rules.initial_delay if rules != null else 0.0

func _physics_process(delta: float) -> void:
	if SaveGames.is_loading or rules == null or rules.max_visitors <= 0: return
	if not is_instance_valid(campaign.settlement) or campaign.stage in [
		SettlementCampaign.Stage.FIND_TIMBER, SettlementCampaign.Stage.ORDER_TIMBER
	]: return
	for id: int in _breaks.keys():
		_breaks[id] -= delta
		if _breaks[id] <= 0.0: _breaks.erase(id)
	_next_visit -= delta
	if _next_visit > 0.0: return
	_next_visit = rules.visit_interval
	if not Manager.instance.continuing.meets_all(rules.story_requirements): return
	_arrange_visit()

func _arrange_visit() -> void:
	var capacity := rules.max_visitors
	var taken: Array[Vector3] = []
	var busy: Array[VillageActivity] = []
	var reserved: Array[NPC] = []
	for visit: VillageVisit in get_children():
		capacity -= visit.visitors.size()
		reserved.append_array(visit.visitors)
		taken.append_array(visit.spots)
		busy.append(visit.activity)
	if capacity < 1: return
	var manager := Manager.instance
	var mentor := manager.continuing.mentor_for_visit()
	var free: Array[NPC] = []
	for faction: FactionState in manager.hub.factions.values():
		for member: NPC in faction.members:
			if not is_instance_valid(member) or member.is_queued_for_deletion(): continue
			if member.arrival_walking or member == mentor or reserved.has(member) or _breaks.has(member.get_instance_id()): continue
			if member.is_available_for_quest(): free.append(member)
	if free.is_empty(): return

	var hour := manager.time_of_day.get_clock_hour()
	var selected: VillageActivity = null
	var volunteer: NPC = null
	var companion: NPC = null
	var total := 0.0
	for activity: VillageActivity in rules.activities:
		if activity == null or busy.has(activity) or not activity.active_at(hour): continue
		var paired := activity.company != VillageActivity.Company.SOLO
		if paired and (capacity < 2 or free.size() < 2): continue
		if activity.service == &"QuestBoard" and is_instance_valid(mentor): continue
		if not manager.continuing.meets_all(activity.story_requirements): continue
		if not activity.project_id.is_empty():
			if not manager.regional.project_complete(activity.project_id): continue
		elif not campaign.settlement.has_service(activity.service): continue
		for speaker: NPC in free:
			var weight := activity.weight_for(speaker)
			if weight <= 0.0: continue
			var partner: NPC = null
			if paired:
				partner = _find_partner(speaker, free, activity.company)
				if partner == null: continue
			# Weighted reservoir sampling keeps just one eligible group.
			total += weight
			if _rng.randf() * total <= weight:
				selected = activity
				volunteer = speaker
				companion = partner
	if selected == null: return
	var visit := VISIT.instantiate() as VillageVisit
	add_child(visit)
	if not visit.begin(campaign, selected, volunteer, companion, taken, rules, _rng):
		visit.queue_free()
		return
	visit.finished.connect(_on_finished)

func _find_partner(speaker: NPC, free: Array[NPC], company: VillageActivity.Company) -> NPC:
	var eligible: Array[NPC] = []
	for member: NPC in free:
		if member == speaker: continue
		if company == VillageActivity.Company.TEACH_NOVICE and member.rank_experience >= speaker.rank_experience: continue
		eligible.append(member)
	return eligible[_rng.randi_range(0, eligible.size() - 1)] if not eligible.is_empty() else null

func _on_finished(member: NPC) -> void:
	_breaks[member.get_instance_id()] = rules.home_break
