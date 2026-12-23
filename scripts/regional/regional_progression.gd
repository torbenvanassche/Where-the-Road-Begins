class_name RegionalProgression
extends Node

signal changed()
signal commission_requested(site: QuestObjective, preferred: Array[String], scouting: bool, source: Control)
signal project_work_requested(site: QuestObjective, project: CommunityProjectDefinition, source: Control)
signal request_requested(id: String, source: Control)
@export var catalog: RegionalCatalog
var projects: Dictionary[String, CommunityProjectState] = {}
var unlocked_recipes: Dictionary[String, bool] = {}
var resolved_incidents: Dictionary[String, bool] = {}
var prevented_incidents: Dictionary[String, Dictionary] = {}
var marked_routes: Dictionary[String, Dictionary] = {}
var active_incident: IncidentState
var completed_commissions := 0
var expeditions_completed := 0
var chapter_complete := false
var incident_remaining := 0.0
var incident_serial := 0
var selected_project := "water":
	set(value):
		if selected_project == value: return
		selected_project = value
		queue_refresh()
var last_error := ""
var discoveries := DiscoveryRandomizer.new()
var _refresh_pending := false
var _grid_id := 0
var _was_unlocked := false
var _presentation := CommunityPresentation.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	# The catalog includes buildable scenes that depend on this script.
	if catalog == null:
		catalog = load("res://resources/regional/catalog.tres") as RegionalCatalog
	incident_remaining = catalog.incident_interval
	discoveries.definitions = catalog.discoveries
	_ensure_projects()
	_connect_managers.call_deferred()

func _connect_managers() -> void:
	Manager.instance.hub.mapped_changed.connect(queue_refresh)
	Manager.instance.campaign.changed.connect(_on_campaign_changed)
	Manager.instance.continuing.changed.connect(queue_refresh)
	Manager.instance.journal.journal_changed.connect(queue_refresh)
	Manager.instance.operations.operation_completed.connect(_on_operation_completed)
	queue_refresh()

func _on_campaign_changed() -> void:
	var unlocked := is_unlocked()
	if unlocked != _was_unlocked:
		_was_unlocked = unlocked
		queue_refresh()

func get_next_project_id() -> String:
	var selected := get_definition(selected_project)
	if selected != null and selected.follow_up_to == null and not project_complete(selected_project) and story_block_reason(selected).is_empty(): return selected_project
	var pending := ""
	for definition: CommunityProjectDefinition in catalog.projects:
		if definition.follow_up_to != null or project_complete(definition.id): continue
		if story_block_reason(definition).is_empty(): return definition.id
		if pending.is_empty(): pending = definition.id
	if not pending.is_empty(): return pending
	return catalog.projects[0].id if not catalog.projects.is_empty() else ""

func _ensure_projects() -> void:
	for definition: CommunityProjectDefinition in catalog.projects:
		if not projects.has(definition.id): projects[definition.id] = CommunityProjectState.new()

func register_site(site: QuestObjective) -> void:
	discoveries.register_site(site)
	var kind := DiscoveryRandomizer.get_kind(site)
	# Definitions remain shared resources; only the site's profile list is extended.
	site.quest_profiles = site.quest_profiles.duplicate()
	for commission_set: SiteCommissionSet in catalog.commissions:
		if commission_set.site_kind != kind: continue
		for profile: QuestProfile in commission_set.profiles:
			if not site.quest_profiles.has(profile): site.quest_profiles.append(profile)
	queue_refresh()

func queue_refresh() -> void:
	if _refresh_pending: return
	_refresh_pending = true
	_refresh.call_deferred()

func _refresh() -> void:
	_refresh_pending = false
	if SaveGames.is_loading: return
	var grid := Manager.instance.transport.get_grid()
	if grid == null or not grid.initialized: return
	discoveries.refresh(grid)
	_update_chapter()
	_announce_follow_ups()
	_presentation.refresh(catalog.projects, projects)
	changed.emit()

func _process(delta: float) -> void:
	if SaveGames.is_loading: return
	var grid := Manager.instance.transport.get_grid()
	if grid == null or not grid.initialized: return
	if _grid_id != grid.get_instance_id():
		_grid_id = grid.get_instance_id()
		queue_refresh()
	if _can_start_incident():
		incident_remaining = maxf(0.0, incident_remaining - delta)
		if incident_remaining <= 0.0:
			if not try_start_incident(): incident_remaining = catalog.incident_retry_seconds

func is_unlocked() -> bool:
	return is_instance_valid(Manager.instance.active_settlement) and Manager.instance.active_settlement.has_service(&"Blacksmith")

func get_definition(id: String) -> CommunityProjectDefinition:
	for definition: CommunityProjectDefinition in catalog.projects:
		if definition.id == id: return definition
	return null

func completed_project_count() -> int:
	var count := 0
	for definition: CommunityProjectDefinition in catalog.projects:
		if definition.follow_up_to == null and project_complete(definition.id): count += 1
	return count

func project_complete(id: String) -> bool:
	return projects.has(id) and projects[id].completed

func is_posted(definition: CommunityProjectDefinition) -> bool:
	return definition.follow_up_to == null or story_block_reason(definition).is_empty()

func follow_up_reports() -> PackedStringArray:
	var reports := PackedStringArray()
	for definition: CommunityProjectDefinition in catalog.projects:
		if definition.follow_up_to == null or not project_complete(definition.id): continue
		reports.append(tr("VILLAGE_RESIDENT_REPORT") % [definition.resident_name, request_text(definition)])
	return reports

func _announce_follow_ups() -> void:
	var names := PackedStringArray()
	for definition: CommunityProjectDefinition in catalog.projects:
		if definition.follow_up_to == null: continue
		var state := projects[definition.id]
		if state.completed or state.announced or not is_posted(definition): continue
		state.announced = true
		names.append(definition.resident_name)
	if names.is_empty(): return
	var message := tr("VILLAGE_RETURN_NOTICE") % ", ".join(names)
	Manager.instance.hub.record_activity(message)
	Manager.instance.toast.notify_report(message, GameUI.SUCCESS)

func request_text(definition: CommunityProjectDefinition) -> String:
	var state := projects[definition.id]
	var previous := ""
	if definition.follow_up_to != null and projects.has(definition.follow_up_to.id):
		previous = projects[definition.follow_up_to.id].fieldwork_crew
	var details: Dictionary[String, String] = {
		"previous_crew": previous if not previous.is_empty() else tr("VILLAGE_FIRST_CREW"),
		"crew": state.fieldwork_crew if not state.fieldwork_crew.is_empty() else tr("VILLAGE_RETURN_CREW"),
	}
	if state.completed and definition.resident_reply != null:
		return definition.resident_reply.render(definition.resident_name, details)
	return tr(definition.complete_key if state.completed else definition.request_key).format(details)

func story_block_reason(definition: CommunityProjectDefinition) -> String:
	var state := projects[definition.id]
	# Fieldwork and paid permits survive changes to the authored prerequisites.
	if state.completed or state.blueprint_issued: return ""
	if definition.follow_up_to != null and not project_complete(definition.follow_up_to.id):
		return tr("VILLAGE_NEEDS_IMPROVEMENT") % definition.follow_up_to.get_title()
	for requirement: StoryObjective in definition.story_requirements:
		if requirement != null and not Manager.instance.continuing.objective_met(requirement):
			return tr(requirement.text if not requirement.text.is_empty() else "COMMUNITY_STORY_REQUIREMENT")
	return ""

func completion_block_reason(id: String, funded := false) -> String:
	var definition := get_definition(id)
	if definition == null or not is_unlocked(): return tr("COMMUNITY_FORGE_FIRST")
	if projects[id].completed: return tr("COMMUNITY_FINISHED")
	if funded: return tr("COMMUNITY_NO_INSTANT_FUNDING")
	if definition.construction != null and projects[id].blueprint_issued:
		return tr("COMMUNITY_BUILD_FOUNDATION") if get_project_buildable(id) == null else tr("COMMUNITY_DELIVER_FOUNDATION")
	var story_reason := story_block_reason(definition)
	if not story_reason.is_empty(): return story_reason
	if not projects[id].fieldwork_done: return tr("COMMUNITY_FIELDWORK_REQUIRED")
	var hub := Manager.instance.hub
	if hub.prestige < definition.prestige_cost: return tr("COMMUNITY_NEED_PRESTIGE") % definition.prestige_cost
	var price := definition.coin_cost
	if hub.currency < price: return tr("COMMUNITY_NEED_COINS") % price
	if definition.construction == null and not hub.stockpile.has_all(definition.materials): return tr("COMMUNITY_NEED_MATERIALS")
	if definition.blueprint != null and hub.stockpile.get_available_slots(definition.blueprint, true).is_empty(): return tr("CRAFTING_INVENTORY_FULL")
	return ""

func complete_project(id: String, funded := false) -> bool:
	last_error = completion_block_reason(id, funded)
	if not last_error.is_empty(): return false
	var definition := get_definition(id)
	var state := projects[id]
	var hub := Manager.instance.hub
	# Guard before inventory/standing signals can call back into the action.
	if definition.construction != null: state.blueprint_issued = true
	else: state.completed = true
	hub.add_currency(-definition.coin_cost)
	hub.add_prestige(-definition.prestige_cost)
	if definition.construction != null:
		hub.stockpile.add(definition.blueprint, 1)
		Manager.instance.toast.notify_item_reward(definition.blueprint, 1, GameUI.SUCCESS)
		queue_refresh()
		changed.emit()
		return true
	hub.withdraw_items(definition.materials)
	_grant_project_rewards(definition)
	return true

func get_project_buildable(id: String) -> Buildable:
	var definition := get_definition(id)
	if definition == null or definition.construction == null: return null
	var grid := Manager.instance.transport.get_grid()
	if grid == null: return null
	for buildable: Buildable in Manager.instance.active_settlement.buildables:
		if not is_instance_valid(buildable): continue
		var hex := grid.get_hex_at_world_position(buildable.global_position)
		if hex != null and hex.structure != null and hex.structure.structure_info == definition.construction: return buildable
	return null

func remaining_materials(id: String) -> Dictionary[ItemInfo, int]:
	var definition := get_definition(id)
	var result: Dictionary[ItemInfo, int] = {}
	if definition == null: return result
	var building := get_project_buildable(id)
	var foundation := building.current_step as BuildRequest if building != null else null
	for item: ItemInfo in definition.materials:
		var delivered := foundation.quest.progress_tracker.get_count(item) if foundation != null and foundation.quest.progress_tracker != null else 0
		result[item] = maxi(0, definition.materials[item] - delivered)
	return result

func finish_construction(id: String) -> bool:
	var definition := get_definition(id)
	if definition == null or project_complete(id) or not projects[id].blueprint_issued: return false
	var building := get_project_buildable(id)
	if building == null or building.current_step is BuildRequest: return false
	projects[id].completed = true
	_grant_project_rewards(definition)
	return true

func place_project(id: String) -> void:
	var definition := get_definition(id)
	if definition == null or definition.construction == null or not projects[id].blueprint_issued: return
	var building := get_project_buildable(id)
	if building == null:
		WorldPlacement.begin(definition.construction, Manager.instance.hub.stockpile)
	elif Manager.instance.campaign.track_destination(building.current_step, definition.get_title()):
		SceneManager.remove_current_ui_scene()

func _grant_project_rewards(definition: CommunityProjectDefinition) -> void:
	var id := definition.id
	if definition.follow_up_to == null:
		Manager.instance.campaign.record_opening_project(id, projects[id].fieldwork_crew)
	var hub := Manager.instance.hub
	Manager.instance.reputation.reputation += definition.reputation_reward
	Manager.instance.reputation.changed.emit()
	hub.deposit_items(definition.reward_items)
	Manager.instance.journal.unlock_entry("community_chapter")
	Manager.instance.journal.complete_task("community_" + id)
	grant_progression_reward(definition.completion_reward, GameUI.SUCCESS)
	if definition.follow_up_to != null:
		var lead_id := projects[id].fieldwork_lead_id
		if not lead_id.is_empty() and lead_id == projects[definition.follow_up_to.id].fieldwork_lead_id:
			Manager.instance.continuing.chronicle.record_existing(lead_id, "returning_helper", definition.resident_name)
		hub.record_activity(tr("VILLAGE_RESIDENT_REPORT") % [definition.resident_name, request_text(definition)])
	else:
		hub.record_activity(tr("COMMUNITY_COMPLETED") % definition.get_title())
	Manager.instance.toast.notify_project_completed(definition)
	queue_refresh()
	changed.emit()

func _on_operation_completed(quest: Quest) -> void:
	if quest == null or not quest.uses_guild_roster(): return
	completed_commissions += 1
	var site := quest.get_objective()
	var kind := DiscoveryRandomizer.get_kind(site)
	var success := quest.outcome == null or not quest.outcome.is_dangerous
	if success:
		if quest.context.has("prevented_by"):
			var key := "PREVENTION_SUPPORTS_HELD" if site is Mineshaft else "PREVENTION_SCREEN_HELD"
			_report_prevention(tr(key) % quest.context["prevented_by"])
		for definition: CommunityProjectDefinition in catalog.projects:
			if not is_posted(definition): continue
			if definition.site_kind == kind and definition.commission_types.has(quest.quest_key) and not projects[definition.id].fieldwork_done:
				var state := projects[definition.id]
				state.fieldwork_done = true
				state.fieldwork_site = quest.location.cube_id
				state.fieldwork_crew = ", ".join(quest.get_crew_names())
				if is_instance_valid(quest.primary_member):
					state.fieldwork_lead_id = Manager.instance.continuing.chronicle.identity(quest.primary_member)
		if kind == "ancient_ruins":
			expeditions_completed += 1
			Manager.instance.journal.complete_task("community_expedition")
		var profile := quest.get_profile()
		if profile != null and not profile.marks_route.is_empty() and not marked_routes.has(profile.marks_route):
			_mark_route(profile, ", ".join(quest.get_crew_names()))
			var note := _route_note(profile.marks_route)
			if not note.is_empty(): _report_prevention(note)
		if profile != null and profile.completion_reward != null:
			var reward := profile.completion_reward
			if reward.required_quest_flag.is_empty() or quest.context.get(reward.required_quest_flag, false):
				grant_progression_reward(reward)
		if active_incident != null and quest.location != null and active_incident.site == quest.location.cube_id and active_incident.definition.repair_types.has(quest.quest_key):
			_finish_incident(true, quest.get_crew_names())
	queue_refresh()

func _update_chapter() -> void:
	if not is_unlocked(): return
	Manager.instance.journal.unlock_entry("community_chapter")
	for id: String in projects:
		if projects[id].completed: Manager.instance.journal.complete_task("community_" + id)
	if expeditions_completed > 0: Manager.instance.journal.complete_task("community_expedition")

func recipe_available(item: ItemInfo) -> bool:
	return item.recipe_unlock_key.is_empty() or unlocked_recipes.has(item.recipe_unlock_key)

func grant_progression_reward(reward: ProgressionReward, accent_color := Color.TRANSPARENT) -> void:
	if reward == null: return
	var manager := Manager.instance
	var recipe_added := false
	for item: ItemInfo in reward.recipes:
		if item == null or item.recipe_unlock_key.is_empty() or unlocked_recipes.has(item.recipe_unlock_key): continue
		unlocked_recipes[item.recipe_unlock_key] = true
		recipe_added = true
	for id: String in reward.journal_entries:
		manager.journal.unlock_entry(id)
	for id: String in reward.journal_tasks:
		manager.journal.complete_task(id)
	if reward.coins > 0: manager.hub.add_currency(reward.coins)
	if reward.prestige > 0: manager.hub.add_prestige(reward.prestige)
	if not reward.notice.is_empty() and (reward.recipes.is_empty() or recipe_added) and manager.toast != null:
		manager.toast.notify_report(tr(reward.notice), accent_color)
	queue_refresh()

func duration_multiplier(kind: String, behaviour: String) -> float:
	var multiplier := 1.0
	for definition: CommunityProjectDefinition in catalog.projects:
		if project_complete(definition.id) and (definition.duration_site_kinds.has(kind) or definition.duration_behaviours.has(behaviour)):
			multiplier = minf(multiplier, definition.work_duration_multiplier)
	return multiplier

func crafting_multiplier(item_id: String) -> float:
	var multiplier := 1.0
	for definition: CommunityProjectDefinition in catalog.projects:
		if project_complete(definition.id) and definition.crafting_item_ids.has(item_id):
			multiplier = minf(multiplier, definition.crafting_duration_multiplier)
	return multiplier

func reward_bonus(kind: String, quest_key: String) -> Dictionary[ItemInfo, int]:
	var result: Dictionary[ItemInfo, int] = {}
	for definition: CommunityProjectDefinition in catalog.projects:
		if not project_complete(definition.id) or definition.site_kind != kind or not definition.bonus_quest_keys.has(quest_key): continue
		for item: ItemInfo in definition.bonus_items:
			result[item] = result.get(item, 0) + definition.bonus_items[item]
	return result

func find_site(kind: String, quest_types: Array[String]) -> QuestObjective:
	var candidates: Array[QuestObjective] = []
	for site: QuestObjective in discoveries.sites:
		if not is_instance_valid(site) or site.hex == null or not site.hex.is_explored: continue
		if DiscoveryRandomizer.get_kind(site) != kind: continue
		if not Manager.instance.quests.is_quest_location_reachable(site.hex): continue
		if quest_types.is_empty() and not site.get_filtered_quest_types().is_empty():
			candidates.append(site)
			continue
		for key: String in quest_types:
			if site.get_filtered_quest_types().has(key):
				candidates.append(site)
				break
	if candidates.is_empty(): return null
	var origin := Manager.instance.active_settlement.get_parent() as HexBase
	candidates.sort_custom(func(a: QuestObjective, b: QuestObjective) -> bool: return GridUtils.cube_distance(origin.cube_id, a.hex.cube_id) < GridUtils.cube_distance(origin.cube_id, b.hex.cube_id))
	return candidates[0]

func open_scouting(source: Control = null) -> void:
	var jobs: Array[String] = []
	commission_requested.emit(null, jobs, true, source)

func open_project_work(id: String, source: Control = null) -> void:
	var definition := get_definition(id)
	if definition == null or not story_block_reason(definition).is_empty(): return
	selected_project = id
	var site := get_project_work_site(id)
	if site == null:
		open_scouting(source)
		return
	project_work_requested.emit(site, definition, source)

func get_project_work_site(id: String) -> QuestObjective:
	var definition := get_definition(id)
	if definition == null: return null
	var site := find_site(definition.site_kind, definition.commission_types)
	return site if site != null else find_site(definition.site_kind, [])

func route_available(profile: QuestProfile) -> bool:
	return profile != null and profile.route_danger_multiplier < 1.0 and not profile.follows_route.is_empty() and marked_routes.has(profile.follows_route)

func _mark_route(profile: QuestProfile, crew: String) -> void:
	marked_routes[profile.marks_route] = {"crew": crew, "note": profile.route_note_key}

func route_crew(id: String) -> String:
	var crew := str(marked_routes[id].crew)
	return crew if not crew.is_empty() else tr("PREVENTION_LOCAL_CREW")

func _route_note(id: String) -> String:
	var key := str(marked_routes[id].note)
	return tr(key).format({"crew": route_crew(id)}) if not key.is_empty() else ""

func restore_legacy_routes() -> void:
	# A cleared forest cannot be secured again. Recover the actual crew where history survives.
	for operation: HubOperation in Manager.instance.operations.operations:
		var quest := operation.quest
		if operation.state != HubOperation.State.COMPLETE or not operation.reward_resolved or quest == null: continue
		if not quest.uses_guild_roster() or (quest.outcome != null and quest.outcome.is_dangerous): continue
		var profile := quest.get_profile()
		if profile != null and not profile.marks_route.is_empty() and not marked_routes.has(profile.marks_route):
			_mark_route(profile, ", ".join(quest.get_crew_names()))
	# Older operations may already have been pruned from the log.
	var story := Manager.instance.continuing
	for site: QuestObjective in discoveries.sites:
		if not is_instance_valid(site): continue
		for profile: QuestProfile in site.quest_profiles:
			if profile == null or profile.marks_route.is_empty() or marked_routes.has(profile.marks_route): continue
			var kind := DiscoveryRandomizer.get_kind(site)
			var recorded_woods: bool = kind == "forest" and profile.quest_key == "secure" and story.expedition.get("route", "") == "woods"
			if recorded_woods or story.has_completed_commission(profile.quest_key, kind):
				var crew := ", ".join(story.expedition.get("crew", [])) if recorded_woods else ""
				_mark_route(profile, crew)

func _report_prevention(message: String) -> void:
	Manager.instance.hub.record_activity(message)
	Manager.instance.toast.notify_report(message, GameUI.SUCCESS)

func prevention_reports() -> PackedStringArray:
	var lines := PackedStringArray()
	for id: String in marked_routes:
		var note := _route_note(id)
		if not note.is_empty(): lines.append(note)
	for definition: IncidentDefinition in catalog.incidents:
		if definition != null and prevented_incidents.has(definition.id):
			lines.append(_prevention_report(definition))
	return lines

func _prevention_report(definition: IncidentDefinition) -> String:
	var record := prevented_incidents[definition.id]
	var reply := definition.protected_reply if record.local else definition.stewardship_reply
	if reply == null: return tr("PREVENTION_AVERTED") % definition.get_title()
	var author := _incident_requester(definition)
	var crew := str(record.crew) if not str(record.crew).is_empty() else tr("PREVENTION_LOCAL_CREW")
	return reply.render(author.resident_name if author != null else "", {"crew": crew})

func _prevent_incident(definition: IncidentDefinition, site: QuestObjective) -> void:
	# Resolve once before reward signals. No site damage, payment or charge consumption.
	resolved_incidents[definition.id] = true
	prevented_incidents[definition.id] = {"local": site.protection_remaining() > 0, "crew": site.protection_crew}
	incident_serial += 1
	incident_remaining = catalog.incident_interval
	grant_progression_reward(definition.prevention_reward, GameUI.SUCCESS)
	var message := _prevention_report(definition)
	if definition.prevention_reward != null and definition.prevention_reward.prestige > 0:
		message += "\n" + tr("PREVENTION_PRESTIGE") % definition.prevention_reward.prestige
	_report_prevention(message)
	queue_refresh()
	changed.emit()

func _can_start_incident() -> bool:
	return active_incident == null and is_unlocked() and completed_project_count() > 0 and completed_commissions >= catalog.minimum_incident_commissions

func try_start_incident() -> bool:
	if not _can_start_incident(): return false
	var grid := Manager.instance.transport.get_grid()
	if grid == null: return false
	var rng := grid.create_rng("local_incident:%d" % incident_serial)
	var options: Array[IncidentDefinition] = catalog.incidents.duplicate()
	if options.size() > 1 and rng.randf() < 0.5: options.reverse()
	for definition: IncidentDefinition in options:
		if definition == null or resolved_incidents.has(definition.id): continue
		if not Manager.instance.continuing.meets_all(definition.story_requirements): continue
		var target: QuestObjective = null
		for site: QuestObjective in discoveries.sites:
			if not is_instance_valid(site) or site.hex == null or not site.hex.is_explored: continue
			if DiscoveryRandomizer.get_kind(site) != definition.site_kind or not definition.eligible_states.has(site.state_machine.get_current_state()): continue
			if Manager.instance.quests.has_quests_for_location(site.hex): continue
			if not site.state_machine.states.has(definition.problem_state): continue
			if target == null: target = site
			# A protected source can absorb the event instead of redirecting it to a neighbour.
			if site.protection_remaining() > 0:
				target = site
				break
		if target == null: continue
		if target.protection_remaining() > 0 or definition.stewardship_prevents(Manager.instance.reputation):
			_prevent_incident(definition, target)
			return true
		active_incident = IncidentState.new()
		active_incident.definition = definition
		active_incident.site = target.hex.cube_id
		active_incident.previous_state = target.state_machine.get_current_state()
		if not target.apply_site_state(definition.problem_state):
			active_incident = null
			continue
		incident_serial += 1
		Manager.instance.toast.notify_report(definition.get_title(), GameUI.WARNING)
		Manager.instance.hub.record_activity(definition.get_title())
		changed.emit()
		return true
	return false

func open_incident_work(source: Control = null) -> void:
	if active_incident == null: return
	var hex := Manager.instance.transport.get_grid().get_hex_at_cube_id(active_incident.site)
	var site := hex.structure.instance as QuestObjective if hex != null and hex.structure != null else null
	commission_requested.emit(site, active_incident.definition.repair_types, false, source)

func fund_incident() -> bool:
	if active_incident == null: return false
	var price := active_incident.definition.funding_cost
	if Manager.instance.hub.currency < price:
		last_error = tr("COMMUNITY_NEED_COINS") % price
		return false
	var hex := Manager.instance.transport.get_grid().get_hex_at_cube_id(active_incident.site)
	if hex != null and Manager.instance.quests.has_quests_for_location(hex):
		last_error = tr("COMMUNITY_WORK_RUNNING")
		return false
	_finish_incident(false)
	return true

func _finish_incident(commissioned: bool, crew: Array[String] = []) -> void:
	var incident := active_incident
	if incident == null: return
	var definition := incident.definition
	resolved_incidents[definition.id] = true
	active_incident = null
	incident_remaining = catalog.incident_interval
	Manager.instance.continuing.record_incident(definition.title_key, commissioned, crew)
	if not commissioned:
		Manager.instance.hub.add_currency(-definition.funding_cost)
		var hex := Manager.instance.transport.get_grid().get_hex_at_cube_id(incident.site)
		var site := hex.structure.instance as QuestObjective if hex != null and hex.structure != null else null
		if site != null: site.apply_site_state(incident.previous_state)
	grant_progression_reward(definition.repair_reward if commissioned else definition.funded_reward, GameUI.SUCCESS)
	Manager.instance.toast.notify_report(tr("COMMUNITY_INCIDENT_RESOLVED") % definition.get_title(), GameUI.SUCCESS)
	changed.emit()

func restore_state(fields: Dictionary[String, Variant], codec: SaveCodec) -> void:
	codec.apply_fields(self, fields)
	_ensure_projects()
	# Old saves completed water as a decorative prop. Preserve earned progress
	# and issue a placement permit once, without charging or paying rewards again.
	for definition: CommunityProjectDefinition in catalog.projects:
		var state := projects[definition.id]
		if definition.construction != null and state.completed and not state.blueprint_issued:
			state.blueprint_issued = true
			if get_project_buildable(definition.id) == null:
				Manager.instance.hub.stockpile.add(definition.blueprint, 1, true)
	_presentation.refresh(catalog.projects, projects)
	queue_refresh()

func get_incident_requester() -> CommunityProjectDefinition:
	return _incident_requester(active_incident.definition if active_incident != null else null)

func _incident_requester(incident: IncidentDefinition) -> CommunityProjectDefinition:
	if incident != null:
		for definition: CommunityProjectDefinition in catalog.projects:
			if definition.site_kind == incident.site_kind: return definition
	return catalog.projects[0] if not catalog.projects.is_empty() else null

func open_request(id: String, source: Control = null) -> void:
	request_requested.emit(id, source)
