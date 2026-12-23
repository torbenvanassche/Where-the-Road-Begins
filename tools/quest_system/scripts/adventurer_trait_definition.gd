class_name AdventurerTraitDefinition
extends Resource

@export var id: StringName = &""
@export var translation_key_name := ""
@export var description_key := ""
@export var job_score_modifiers: Dictionary[String, float] = {}
@export var risk_score_modifiers: Dictionary[String, float] = {}
@export var currency_reward_score_multiplier := 0.0
@export var minimum_wage_bonus := 0

@export_group("Assignment preferences")
## These bonuses rank eligible volunteers without changing their minimum pay.
@export var prepared_job_bonus := 0.0
@export var village_request_bonus := 0.0
@export var challenging_job_bonus := 0.0
@export var novice_support_bonus := 0.0
@export var novice_max_rank: AdventurerRank.Rank = AdventurerRank.Rank.F

@export_group("Village")
## Optional remark when the player talks to this adventurer between jobs.
@export var village_remark: StoryLine

static func describe(traits: Array[AdventurerTraitDefinition]) -> String:
	var lines := PackedStringArray()
	for entry: AdventurerTraitDefinition in traits:
		if entry == null: continue
		var line := entry.get_display_name()
		if not entry.description_key.is_empty():
			line = TranslationServer.translate("UI_LABEL_VALUE") % [line, TranslationServer.translate(entry.description_key)]
		lines.append(line)
	return "\n".join(lines)

func get_display_name() -> String:
	if not translation_key_name.is_empty():
		var translated := tr(translation_key_name)
		if translated != translation_key_name:
			return translated
	return String(id).capitalize().replace("_", " ")

func get_quest_score(risk_key: String, job_keys: Array[String], offered_currency: int) -> float:
	var score := float(risk_score_modifiers.get(risk_key, 0.0))
	for job_key: String in job_keys:
		score += float(job_score_modifiers.get(job_key, 0.0))
	return score + float(offered_currency) * currency_reward_score_multiplier
