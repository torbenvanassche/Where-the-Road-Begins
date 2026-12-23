class_name GameplayNavigation
extends Node

func _ready() -> void:
	Manager.instance.regional.commission_requested.connect(open_commission)
	Manager.instance.regional.project_work_requested.connect(_open_project_work)
	Manager.instance.regional.request_requested.connect(open_request)
	Manager.instance.continuing.draft_requested.connect(open_story_draft)

func _open_project_work(site: QuestObjective, project: CommunityProjectDefinition, source: Control) -> void:
	open_commission(site, project.commission_types, false, source, project)

func open_commission(site: QuestObjective, preferred: Array[String], scouting := false, source: Control = null, project: CommunityProjectDefinition = null) -> void:
	if not scouting and not is_instance_valid(site): return
	var info := DataManager.instance.get_scene_by_name("quest_creation_ui")
	info.queue(func(loaded: SceneInfo) -> void:
		if not scouting and not is_instance_valid(site): return
		var window := SceneManager.add_companion(loaded, source)
		if window == null: return
		var ui := (window.node as DraggableControl).content as QuestCreationUI
		if scouting: ui.setup_scouting_request()
		else: ui.force_data(site, project)
		window.on_enter.emit()
		if is_instance_valid(site):
			var selection := ""
			for key: String in preferred:
				if not site.get_filtered_quest_types().has(key): continue
				if selection.is_empty(): selection = key
				if site.has_required_supplies(key, Manager.instance.hub.stockpile) and _has_available_provider(site.get_profile(key)):
					selection = key
					break
			if not selection.is_empty(): ui.select_commission_type(selection)
	)

func open_story_draft(author: NPC, source: Control = null) -> void:
	if not is_instance_valid(author): return
	var author_name := author.get_display_name()
	var author_id := Manager.instance.continuing.chronicle.identity(author)
	var info := DataManager.instance.get_scene_by_name("quest_creation_ui")
	info.queue(func(loaded: SceneInfo) -> void:
		var campaign := Manager.instance.continuing
		if not campaign.has_action("story_draft") and not campaign.has_action("story_next_draft"): return
		if not is_instance_valid(author) or author.is_queued_for_deletion(): return
		var window := SceneManager.add_companion(loaded, source)
		if window == null: return
		var ui := (window.node as DraggableControl).content as QuestCreationUI
		ui.clear_forced_data()
		ui.story_draft_author = author_name
		ui.story_draft_author_id = author_id
		window.on_enter.emit()
	)

func open_request(id: String, source: Control = null) -> void:
	var info := DataManager.instance.get_scene_by_name("quest_list_ui")
	info.queue(func(loaded: SceneInfo) -> void:
		var window := SceneManager.add_companion(loaded, source)
		if window == null: return
		window.on_enter.emit()
		var board := (window.node as DraggableControl).content as QuestListUI
		board.show_request(id)
	)

func _has_available_provider(profile: QuestProfile) -> bool:
	if profile == null: return false
	for faction: FactionState in Manager.instance.hub.factions.values():
		if faction.get_available_member_count_for_role(profile.get_required_role()) > 0: return true
	return false

