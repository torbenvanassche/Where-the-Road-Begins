class_name AdventurerChronicle
extends RefCounted

signal changed

var records: Dictionary[String, Dictionary] = {}
var timber_lead_id := ""

func identity(npc: NPC) -> String:
	if npc.career_id.is_empty():
		npc.career_id = Crypto.new().generate_random_bytes(16).hex_encode()
	return npc.career_id

func record(npc: NPC, milestone: String, detail := "") -> void:
	var id := identity(npc)
	if not records.has(id):
		records[id] = {"name": npc.get_display_name(), "milestones": {}}
	record_existing(id, milestone, detail)

func record_existing(id: String, milestone: String, detail: String) -> void:
	if not records.has(id): return
	var milestones: Dictionary = records[id].milestones
	if milestones.has(milestone): return
	milestones[milestone] = detail
	changed.emit()

func record_commission(npc: NPC, quest: Quest, promoted: bool, injured: bool) -> void:
	var milestones := get_milestones(npc.career_id)
	var campaign := Manager.instance.campaign
	if quest.outcome == null or not quest.outcome.is_dangerous:
		if not milestones.has("first_commission"):
			record(npc, "first_commission", quest.get_display_name())
		elif npc.career_id == timber_lead_id and not milestones.has("after_timber") and quest.get_display_name() != milestones.first_commission:
			record(npc, "after_timber", quest.get_display_name())
			campaign.play_reaction(campaign.conversations.timber_followup, npc.get_display_name(), {"job": quest.get_display_name()})
		if not injured and milestones.has("injury"):
			record(npc, "return_after_injury", quest.get_display_name())
	if promoted and not milestones.has("promotion"):
		var rank := npc.get_rank_label()
		record(npc, "promotion", rank)
		campaign.play_reaction(campaign.conversations.first_promotion, npc.get_display_name(), {"rank": rank, "job": quest.get_display_name()})
	if injured: record(npc, "injury", quest.get_display_name())

func record_timber(npc: NPC) -> void:
	if not timber_lead_id.is_empty(): return
	timber_lead_id = identity(npc)
	record(npc, "timber")

func get_milestones(id: String) -> Dictionary:
	return records.get(id, {}).get("milestones", {})

func get_career_notes(id: String) -> String:
	var notes := PackedStringArray()
	var milestones := get_milestones(id)
	for milestone: String in milestones:
		var line := TranslationServer.translate("CAREER_%s" % milestone.to_upper())
		var detail: String = milestones[milestone]
		notes.append(line if detail.is_empty() else line % detail)
	return "\n".join(notes)

func get_journal_notes() -> String:
	var notes := PackedStringArray()
	if records.has(timber_lead_id):
		var timber_notes := get_career_notes(timber_lead_id)
		notes.append("%s\n%s" % [records[timber_lead_id].name, timber_notes])
	for id: String in records:
		if id == timber_lead_id: continue
		var milestones := get_milestones(id)
		if milestones.has("retired") or milestones.has("fallen"):
			notes.append("%s\n%s" % [records[id].name, get_career_notes(id)])
	return "\n\n".join(notes)
