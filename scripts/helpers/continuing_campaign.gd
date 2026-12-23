class_name ContinuingCampaign
extends Node

signal changed()
signal draft_requested(author: NPC, source: Control)

const MINE_JOBS: Array[String] = ["deep_extract", "deepen", "prospect", "reinforce", "reopen", "quick_reopen"]
const RUINS_JOBS: Array[String] = ["catalogue", "survey", "secure", "salvage", "delve", "relic_recovery"]
const WOODS_JOBS: Array[String] = ["secure"]

var reward_paid := false
var resilience: Dictionary = {}
var repeat_order_key := ""
var expedition: Dictionary = {}
var expedition_setback: Dictionary = {}
var legacy_expedition := false
var handover: Dictionary = {}
var handover_setback := false
var legacy_author := ""
var chronicle := AdventurerChronicle.new()
@export var story: StoryCampaignDefinition
var completed_commissions: Dictionary[String, bool] = {}
var rewarded_chapters: Dictionary[String, bool] = {}

var _pending := false
var _signature := ""
var _last_chapter: StoryChapterDefinition

func _ready() -> void:
	if story == null:
		story = load("res://resources/campaign/continuing_story.tres") as StoryCampaignDefinition
	_connect.call_deferred()

func _connect() -> void:
	var manager := Manager.instance
	manager.regional.changed.connect(queue_refresh)
	manager.transport.changed.connect(queue_refresh)
	manager.hub.faction_activity_changed.connect(queue_refresh)
	manager.journal.journal_changed.connect(queue_refresh)
	manager.campaign.changed.connect(queue_refresh)
	manager.operations.operation_completed.connect(_on_operation_completed)
	manager.operations.operations_changed.connect(queue_refresh)
	manager.quests.quest_list_changed.connect(queue_refresh)
	manager.quests.quest_failed.connect(_on_quest_failed)
	chronicle.changed.connect(queue_refresh)
	queue_refresh()

func queue_refresh() -> void:
	if _pending: return
	_pending = true
	_refresh.call_deferred()

func restore_legacy_progress() -> void:
	var manager := Manager.instance
	for operation: HubOperation in manager.operations.operations:
		if operation.state == HubOperation.State.COMPLETE and operation.reward_resolved:
			_on_operation_completed(operation.quest)
	legacy_expedition = manager.regional.expeditions_completed > 0 or manager.regional.unlocked_recipes.has("delvers_harness")
	for record: VillageTradeRecord in manager.transport.villages.values():
		for id: String in record.deliveries:
			if record.deliveries[id] > 0: record_delivery(id)

func restore_legacy_careers() -> void:
	var manager := Manager.instance
	var timber_lead := _find_guild_member("", manager.campaign.get_recorded_timber_lead())
	for operation: HubOperation in manager.operations.operations:
		var quest := operation.quest
		if quest == null or not quest.uses_guild_roster() or not operation.reward_resolved: continue
		for member: NPC in quest.party:
			if is_instance_valid(member): chronicle.record_commission(member, quest, false, false)
		if timber_lead != null and quest.primary_member == timber_lead and manager.campaign._is_timber_commission(quest):
			chronicle.record_timber(timber_lead)
	if timber_lead != null: chronicle.record_timber(timber_lead)
	var expedition_lead := _find_guild_member("", str(expedition.get("lead", "")))
	if expedition_lead != null:
		chronicle.record(expedition_lead, "expedition", tr(str(expedition.get("site", ""))))
		expedition["lead_id"] = expedition_lead.career_id
	if not handover.is_empty():
		var former_mentor := _find_guild_member("", str(handover.author))
		if former_mentor != null: chronicle.record(former_mentor, "mentored", str(handover.lead))
		var new_lead := _find_guild_member("", str(handover.lead))
		if new_lead != null: chronicle.record(new_lead, "handover", str(handover.author))

func chapter() -> StoryChapterDefinition:
	var latest: StoryChapterDefinition = null
	if story == null: return latest
	for definition: StoryChapterDefinition in story.chapters:
		if definition == null: continue
		latest = definition
		if not meets_all(definition.objectives): break
	return latest

func meets_all(requirements: Array[StoryObjective]) -> bool:
	for requirement: StoryObjective in requirements:
		if requirement != null and not objective_met(requirement): return false
	return true

func objective_met(objective: StoryObjective) -> bool:
	var manager := Manager.instance
	match objective.condition:
		StoryObjective.Condition.ROUTE_REPAIRED: return _has_resilience()
		StoryObjective.Condition.REPEAT_TRADE_ORDER: return _has_repeat_delivery()
		StoryObjective.Condition.EXPEDITION_RETURNED: return not expedition.is_empty() or legacy_expedition
		StoryObjective.Condition.HANDOVER_RETURNED: return not handover.is_empty()
		StoryObjective.Condition.OPENING_COMPLETE: return manager.regional.chapter_complete
		StoryObjective.Condition.COMMUNITY_PROJECT: return manager.regional.project_complete(objective.target_id)
		StoryObjective.Condition.SUCCESSFUL_COMMISSION:
			return has_completed_commission(objective.target_id, objective.quest_site_kind)
		StoryObjective.Condition.RECIPE_UNLOCKED: return manager.regional.unlocked_recipes.has(objective.target_id)
		StoryObjective.Condition.SETTLEMENT_SERVICE:
			return is_instance_valid(manager.active_settlement) and manager.active_settlement.has_service(objective.target_id)
		StoryObjective.Condition.JOURNAL_TASK: return manager.journal.is_task_completed(objective.target_id)
		StoryObjective.Condition.INCIDENT_RESOLVED: return manager.regional.resolved_incidents.has(objective.target_id)
	return false

func objectives() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var current := chapter()
	if current == null: return rows
	if current.presentation == StoryChapterDefinition.Presentation.EPILOGUE and not handover.is_empty():
		var draft := active_draft()
		if draft != null:
			var collect := draft.is_state(Quest.QuestState.COMPLETE)
			var label := tr("STORY_COLLECT_COMMISSION_REPORT" if collect else "STORY_FOLLOW_COMMISSION")
			rows.append({"text": label % draft.get_display_name(), "done": false, "action": "board" if collect else "commissions", "ready": collect, "index": -1})
	for index in current.objectives.size():
		var objective := current.objectives[index]
		if objective == null: continue
		var done := objective_met(objective)
		var action := objective.action
		var text := tr(objective.text)
		var quest := _objective_commission(objective) if not done else null
		var ready_to_collect := quest != null and quest.is_state(Quest.QuestState.COMPLETE)
		if ready_to_collect:
			action = "board"
			text = tr("STORY_COLLECT_COMMISSION_REPORT") % quest.get_display_name()
		elif quest != null:
			action = "commissions"
			text = tr("STORY_FOLLOW_COMMISSION") % quest.get_display_name()
		elif action == "story_draft" and draft_author().is_empty():
			action = "board"
			text = tr("STORY_HANDOVER_FIND_MENTOR_STEP")
		rows.append({"text": text, "done": done, "action": action, "ready": ready_to_collect, "index": index})
	return rows

func next_objective() -> Dictionary:
	var pending: Dictionary = {}
	for row: Dictionary in objectives():
		if row.done: continue
		if row.ready: return row
		if pending.is_empty() or (pending.action.is_empty() and not row.action.is_empty()):
			pending = row
	return pending

func next_action() -> String:
	return next_objective().get("action", "")

func has_action(action: String) -> bool:
	var current := chapter()
	if current == null: return false
	match action:
		"story_incident":
			return next_action() == action
		"story_ruins", "story_mine", "story_woods":
			return current.presentation == StoryChapterDefinition.Presentation.EXPEDITION
		"story_draft":
			return next_action() == action
		"story_next_draft":
			return current.presentation == StoryChapterDefinition.Presentation.EPILOGUE and story.continue_mentoring \
				and not handover.is_empty() and active_draft() == null and _draft_mentor() != null
	return false

func perform_action(action: String, source: Control = null) -> void:
	if not has_action(action): return
	var manager := Manager.instance
	match action:
		"story_incident":
			var regional := manager.regional
			if regional.active_incident != null:
				regional.open_request("local_incident", source)
				return
			for incident: IncidentDefinition in regional.catalog.incidents:
				if incident != null and meets_all(incident.story_requirements) and _open_site(incident.site_kind, incident.maintenance_types(), source): return
			manager.regional.open_scouting(source)
		"story_ruins":
			if not _open_site("ancient_ruins", RUINS_JOBS, source): manager.regional.open_scouting(source)
		"story_mine":
			if not _open_site("mines", MINE_JOBS, source): manager.regional.open_scouting(source)
		"story_woods":
			if not _open_site("forest", WOODS_JOBS, source): manager.regional.open_scouting(source)
		"story_draft", "story_next_draft":
			draft_requested.emit(_draft_mentor(), source)

func active_draft() -> Quest:
	for quest: Quest in Manager.instance.quests.get_commissions():
		if not quest.context.has(Quest.DRAFT_AUTHOR) or quest.context.get("reward_claimed", false): continue
		if not quest.is_state(Quest.QuestState.CANCELLED) and not quest.is_state(Quest.QuestState.FAILED): return quest
	return null

func mentor_for_visit() -> NPC:
	if story == null or not story.show_mentors or not Manager.instance.regional.chapter_complete: return null
	var draft := active_draft()
	if draft != null:
		return _find_guild_member(str(draft.context.get(Quest.DRAFT_AUTHOR_ID, "")), str(draft.context[Quest.DRAFT_AUTHOR]))
	if has_action("story_draft") or has_action("story_next_draft"): return _draft_mentor()
	return null

func draft_brief(author: String) -> String:
	return tr("STORY_DRAFT_BRIEF") % author

func draft_author() -> String:
	var mentor := _draft_mentor()
	return mentor.get_display_name() if mentor != null else ""

func _draft_mentor() -> NPC:
	if not handover.is_empty():
		var latest: Dictionary = handover.get("latest", handover)
		var successor := _find_guild_member(str(latest.get("lead_id", "")), str(latest.lead))
		if successor != null: return successor
	var timber_id := chronicle.timber_lead_id
	var timber_milestones := chronicle.get_milestones(timber_id)
	if timber_milestones.has("after_timber") or timber_milestones.has("promotion") or timber_milestones.has("expedition"):
		var timber_lead := _find_guild_member(timber_id)
		if timber_lead != null: return timber_lead
	var expedition_lead := _find_guild_member(str(expedition.get("lead_id", "")), str(expedition.get("lead", "")))
	if expedition_lead != null: return expedition_lead
	var repair_crew: Array = resilience.get("crew", [])
	for member_name: String in repair_crew:
		var repairer := _find_guild_member("", member_name)
		if repairer != null: return repairer
	for state: CommunityProjectState in Manager.instance.regional.projects.values():
		for member_name: String in state.fieldwork_crew.split(", ", false):
			var worker := _find_guild_member("", member_name)
			if worker != null: return worker
	var legacy_mentor := _find_guild_member("", legacy_author)
	if legacy_mentor != null: return legacy_mentor
	for id: String in chronicle.records:
		if not chronicle.get_milestones(id).has("first_commission"): continue
		var veteran := _find_guild_member(id)
		if veteran != null: return veteran
	return null

func _find_guild_member(id: String, member_name := "") -> NPC:
	if id.is_empty() and member_name.is_empty(): return null
	for faction: FactionState in Manager.instance.hub.factions.values():
		for npc: NPC in faction.members:
			if not is_instance_valid(npc) or npc.is_queued_for_deletion(): continue
			if not id.is_empty():
				if npc.career_id == id: return npc
			elif npc.get_display_name() == member_name:
				return npc
	return null

func get_note() -> String:
	var current := chapter()
	if current == null: return ""
	var note := tr(current.veteran_note)
	match current.presentation:
		StoryChapterDefinition.Presentation.EXPEDITION:
			if expedition_setback.has("reason"):
				return tr("STORY_EXPEDITION_ROUTE_LOST") % tr(str(expedition_setback.reason))
			if not expedition_setback.is_empty():
				return tr("STORY_EXPEDITION_SETBACK") % _crew_label(expedition_setback)
		StoryChapterDefinition.Presentation.HANDOVER:
			var mentor := _draft_mentor()
			if mentor == null: return tr("STORY_HANDOVER_LEGACY_NOTE")
			var author := mentor.get_display_name()
			if handover_setback: return tr("STORY_HANDOVER_SETBACK") % author
			if mentor.career_id == chronicle.timber_lead_id and not mentor.career_id.is_empty():
				return tr("STORY_HANDOVER_TIMBER_NOTE") % author
			return note % author if "%s" in note else note
		StoryChapterDefinition.Presentation.EPILOGUE:
			if not handover.is_empty() and note.count("%s") == 2:
				return note % [handover.author, handover.lead]
	return note

func get_record() -> String:
	var entries := PackedStringArray()
	if resilience.has("incident"):
		var title := tr(str(resilience.incident))
		if resilience.get("funded", false):
			entries.append(tr("STORY_RECORD_FUNDED") % title)
		else:
			entries.append(tr("STORY_RECORD_REPAIR") % [_crew_label(resilience), title])
	elif not resilience.is_empty():
		entries.append(tr("STORY_RECORD_MAINTENANCE") % [_crew_label(resilience), tr(str(resilience.site))])
	if not repeat_order_key.is_empty():
		entries.append(tr("STORY_RECORD_TRADE") % tr(repeat_order_key))
	if not expedition.is_empty():
		entries.append(tr("STORY_RECORD_%s" % str(expedition.route).to_upper()) % [_crew_label(expedition), tr(str(expedition.site))])
	if not handover.is_empty():
		entries.append(tr("STORY_RECORD_HANDOVER") % [handover.author, handover.lead, _crew_label(handover), tr(str(handover.site))])
		if handover.has("latest"):
			var latest: Dictionary = handover.latest
			entries.append(tr("GUILD_LATEST_DRAFT") % [latest.author, latest.lead, tr(str(latest.site)), _crew_label(latest)])
	entries.append_array(Manager.instance.regional.follow_up_reports())
	entries.append_array(Manager.instance.regional.prevention_reports())
	return "\n\n".join(entries)

func record_incident(title_key: String, commissioned: bool, crew: Array[String]) -> void:
	if not resilience.is_empty(): return
	resilience = {"incident": title_key, "funded": not commissioned, "crew": crew}
	queue_refresh()

func record_delivery(request_id: String) -> void:
	if not repeat_order_key.is_empty(): return
	var request := Manager.instance.transport.get_repeat_order(request_id)
	if request == null: return
	repeat_order_key = request.title_key
	queue_refresh()

func _crew_label(record: Dictionary) -> String:
	var crew := PackedStringArray(record.get("crew", []))
	return ", ".join(crew) if not crew.is_empty() else tr("STORY_CREW_UNRECORDED")

func _has_resilience() -> bool:
	return not resilience.is_empty() or not Manager.instance.regional.resolved_incidents.is_empty()

func _has_repeat_delivery() -> bool:
	if not repeat_order_key.is_empty(): return true
	for record: VillageTradeRecord in Manager.instance.transport.villages.values():
		for id: String in record.deliveries:
			if record.deliveries[id] > 0 and Manager.instance.transport.get_repeat_order(id) != null: return true
	return false

func _objective_commission(objective: StoryObjective) -> Quest:
	var pending: Quest = null
	for quest: Quest in Manager.instance.quests.get_commissions():
		if quest.is_state(Quest.QuestState.FAILED) or quest.is_state(Quest.QuestState.CANCELLED) or quest.context.get("reward_claimed", false): continue
		if not _commission_matches_objective(quest, objective): continue
		if quest.is_state(Quest.QuestState.COMPLETE): return quest
		if pending == null: pending = quest
	return pending

func _commission_matches_objective(quest: Quest, objective: StoryObjective) -> bool:
	var kind := DiscoveryRandomizer.get_kind(quest.get_objective())
	match objective.condition:
		StoryObjective.Condition.ROUTE_REPAIRED, StoryObjective.Condition.INCIDENT_RESOLVED:
			var incident := Manager.instance.regional.active_incident
			if incident != null and quest.location != null and quest.location.cube_id == incident.site and incident.definition.repair_types.has(quest.quest_key):
				return objective.condition == StoryObjective.Condition.ROUTE_REPAIRED or objective.target_id == incident.definition.id
			return objective.condition == StoryObjective.Condition.ROUTE_REPAIRED and _is_maintenance(quest, kind)
		StoryObjective.Condition.EXPEDITION_RETURNED:
			return not _expedition_route(quest, kind).is_empty()
		StoryObjective.Condition.HANDOVER_RETURNED:
			return quest.context.has(Quest.DRAFT_AUTHOR)
		StoryObjective.Condition.SUCCESSFUL_COMMISSION:
			return quest.quest_key == objective.target_id and (objective.quest_site_kind.is_empty() or objective.quest_site_kind == kind)
	return false

func _is_maintenance(quest: Quest, kind: String) -> bool:
	for incident: IncidentDefinition in Manager.instance.regional.catalog.incidents:
		if incident != null and incident.site_kind == kind and incident.maintenance_types().has(quest.quest_key): return true
	return false

func _open_site(kind: String, preferred: Array[String], source: Control) -> bool:
	var manager := Manager.instance
	var grid := manager.transport.get_grid()
	if grid == null: return false
	var chosen: QuestObjective
	var chosen_jobs: Array[String] = []
	var chosen_priority := preferred.size()
	for site: QuestObjective in manager.regional.discoveries.sites:
		if not is_instance_valid(site) or site.hex == null or not site.hex.is_explored: continue
		if DiscoveryRandomizer.get_kind(site) != kind or manager.quests.has_quests_for_location(site.hex): continue
		if not manager.quests.is_quest_location_reachable(site.hex, grid): continue
		var available: Array[String] = []
		var site_jobs := site.get_filtered_quest_types()
		for job: String in preferred:
			# Deep extract is legal at depth one, but only deeper hauls count here.
			if site is Mineshaft:
				if job == "deep_extract" and site.depth < Mineshaft.EXPEDITION_DEPTH: continue
				if job == "deepen" and site.depth >= Mineshaft.EXPEDITION_DEPTH: continue
			if site_jobs.has(job): available.append(job)
		if available.is_empty(): continue
		var priority := preferred.find(available[0])
		if priority >= chosen_priority: continue
		chosen = site
		chosen_jobs = available
		chosen_priority = priority
	if chosen == null: return false
	manager.regional.commission_requested.emit(chosen, chosen_jobs, false, source)
	return true

func _expedition_route(quest: Quest, kind: String) -> String:
	if kind == "ancient_ruins" and RUINS_JOBS.has(quest.quest_key): return "ruins"
	if kind == "mines" and quest.quest_key == "deep_extract":
		var mine := quest.get_objective() as Mineshaft
		if mine != null and mine.depth >= Mineshaft.EXPEDITION_DEPTH: return "mine"
	if kind == "forest" and WOODS_JOBS.has(quest.quest_key): return "woods"
	return ""

func _on_quest_failed(quest: Quest, reason_key: String) -> void:
	if not quest.uses_guild_roster(): return
	if quest.context.has(Quest.DRAFT_AUTHOR) and handover.is_empty(): handover_setback = true
	var kind := DiscoveryRandomizer.get_kind(quest.get_objective())
	if expedition.is_empty() and not _expedition_route(quest, kind).is_empty():
		expedition_setback = {"reason": reason_key}
	queue_refresh()

func _on_operation_completed(quest: Quest) -> void:
	if quest == null or not quest.uses_guild_roster(): return
	var site := quest.get_objective()
	var kind := DiscoveryRandomizer.get_kind(site)
	var success := quest.outcome == null or not quest.outcome.is_dangerous
	if success: _record_successful_commission(quest, kind)
	var crew := quest.get_crew_names()
	if crew.is_empty():
		if success: queue_refresh()
		return
	var site_key := quest.location.structure.structure_info.translation_key_name if not kind.is_empty() else "STORY_SCOUTING_ROUTE"
	var lead := quest.primary_member.get_display_name() if is_instance_valid(quest.primary_member) else crew[0]
	var lead_id := chronicle.identity(quest.primary_member) if is_instance_valid(quest.primary_member) else ""
	var author := str(quest.context.get(Quest.DRAFT_AUTHOR, ""))
	var author_id := str(quest.context.get(Quest.DRAFT_AUTHOR_ID, ""))
	var route := _expedition_route(quest, kind)
	if route == "mine": success = success and quest.context.get("deep_mine_contract_succeeded", false)
	if not author.is_empty():
		var same_person := lead_id == author_id if not author_id.is_empty() else lead == author
		if success and not same_person:
			var first := handover.is_empty()
			var record := {"author": author, "lead": lead, "lead_id": lead_id, "crew": crew, "site": site_key}
			# Preserve the original ending and keep only the latest optional draft.
			if first:
				handover = record
			else:
				handover["latest"] = record
				if not SaveGames.is_loading:
					Manager.instance.hub.record_activity(tr("GUILD_LATEST_DRAFT") % [author, lead, tr(site_key), ", ".join(crew)])
			var mentor := _find_guild_member(author_id, author)
			if mentor != null: chronicle.record(mentor, "mentored", lead)
			else: chronicle.record_existing(author_id, "mentored", lead)
			if is_instance_valid(quest.primary_member): chronicle.record(quest.primary_member, "handover", author)
		elif handover.is_empty():
			handover_setback = true
	if not route.is_empty() and expedition.is_empty():
		if success:
			expedition = {"route": route, "lead": lead, "lead_id": lead_id, "crew": crew, "site": site_key}
			for member: NPC in quest.party:
				if is_instance_valid(member) and not member.is_queued_for_deletion():
					chronicle.record(member, "expedition", tr(site_key))
		else:
			expedition_setback = {"crew": crew}
	if success:
		if legacy_author.is_empty() and Manager.instance.regional.chapter_complete: legacy_author = lead
		if _is_maintenance(quest, kind):
			if resilience.is_empty(): resilience = {"crew": crew, "site": site_key}
			for member: NPC in quest.party:
				if is_instance_valid(member) and not member.is_queued_for_deletion():
					chronicle.record(member, "repair", tr(site_key))
	queue_refresh()

func has_completed_commission(quest_key: String, kind: String) -> bool:
	return completed_commissions.has(_commission_key(quest_key, kind))

func _commission_key(quest_key: String, kind: String) -> String:
	return quest_key if kind.is_empty() else kind + "/" + quest_key

func _record_successful_commission(quest: Quest, kind: String) -> void:
	completed_commissions[_commission_key(quest.quest_key, "")] = true
	if not kind.is_empty():
		completed_commissions[_commission_key(quest.quest_key, kind)] = true

func restore_commission_history() -> void:
	for operation: HubOperation in Manager.instance.operations.operations:
		var quest := operation.quest
		if operation.state != HubOperation.State.COMPLETE or not operation.reward_resolved or quest == null: continue
		if quest.uses_guild_roster() and (quest.outcome == null or not quest.outcome.is_dangerous):
			_record_successful_commission(quest, DiscoveryRandomizer.get_kind(quest.get_objective()))

func _grant_chapter_rewards() -> void:
	if story == null: return
	# Older saves recorded the network payout as a single boolean.
	if reward_paid: rewarded_chapters["network"] = true
	for definition: StoryChapterDefinition in story.chapters:
		if definition == null: continue
		if not meets_all(definition.objectives): break
		if definition.completion_reward == null or definition.id.is_empty() or rewarded_chapters.has(definition.id): continue
		rewarded_chapters[definition.id] = true
		Manager.instance.regional.grant_progression_reward(definition.completion_reward, GameUI.SUCCESS)

func _refresh() -> void:
	_pending = false
	var manager := Manager.instance
	if SaveGames.is_loading or not is_instance_valid(manager.active_settlement): return
	manager.quests.quest_availability_changed.emit()
	if not manager.regional.chapter_complete: return
	_grant_chapter_rewards()
	var current := chapter()
	var signature := str([current, objectives(), get_note(), get_record(), draft_author(), active_draft()])
	if signature == _signature: return
	var prior := _last_chapter
	_signature = signature
	_last_chapter = current
	if prior != null and current != null and current != prior and not current.arrival_notice.is_empty():
		manager.toast.notify_report(tr(current.arrival_notice), GameUI.SUCCESS)
	changed.emit()
