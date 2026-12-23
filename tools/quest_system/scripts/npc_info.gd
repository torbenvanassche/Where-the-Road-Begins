class_name NpcInfo extends SceneInfo

const DEFAULT_ROLE_COLOR := Color(0.90, 0.74, 0.46)
const ROLE_COLORS := {
	"pathfinder": Color(0.51, 0.80, 0.91),
	"delver": Color(0.82, 0.65, 0.91),
	"craftsperson": Color(0.94, 0.61, 0.54),
	"tender": Color(0.66, 0.83, 0.56),
}

class QuestTerms extends RefCounted:
	var minimum_pay := -1
	var unpaid_score := 0.0
	var pay_weight := 0.0

	func score_at(pay: int) -> float:
		return unpaid_score + pay * pay_weight

@export var img: Texture;

@export_group("Identity")
@export var faction_id: StringName = &""
@export var profession: String = "generalist"
@export var role: String = "adventurer"
@export var operation_roles: Array[String] = ["adventurer"]
@export var traits: Array[AdventurerTraitDefinition] = []
## Add one individual trait to the fixed profession traits. Leave empty for fixed traits only.
@export var personality_options: Array[AdventurerTraitDefinition] = []
## Quest keys or behaviours this adventurer prefers. Examples: scout, prospect, extract.
@export var preferred_jobs: Array[String] = []
@export var disliked_jobs: Array[String] = []

@export_group("Rank")
@export var starting_rank: AdventurerRank.Rank = AdventurerRank.Rank.F
@export_range(0.0, 1.0, 0.01) var rank_move_speed_bonus_per_tier := 0.05
@export var rank_experience_thresholds: Curve = Curve.new()

@export_group("Equipment")
@export var default_equipment: NpcEquipmentSlots

@export_group("Quest Decisions")
## Minimum personal pay for nearby, safe work. Short scouting trips can be volunteered.
@export var minimum_quest_wage := 1
@export var minimum_quest_score: float = 3.0
@export var base_eligible_quest_score: float = 0.0
@export var rank_experience_reward_weight: float = 1.0
@export var offered_currency_reward_weight: float = 0.75
@export var rank_surplus_weight: float = 0.25
@export var distance_penalty_per_tile: float = 0.12
@export var preferred_job_score_bonus: float = 5.0
@export var disliked_job_score_penalty: float = -4.0

func traits_for_recruit(display_name: String) -> Array[AdventurerTraitDefinition]:
	var result := traits.duplicate()
	var options: Array[AdventurerTraitDefinition] = []
	for option: AdventurerTraitDefinition in personality_options:
		if option != null and not traits.has(option): options.append(option)
	# Stable for older saves and independent of world generation and recruitment rolls.
	if not options.is_empty(): result.append(options[display_name.hash() % options.size()])
	return result

func get_instance() -> SceneInstance:
	var scene_instance := super.get_instance()
	if scene_instance == null:
		return null
	var npc := scene_instance.node as NPC
	if npc != null:
		npc.npc_info = self
	return scene_instance

func get_profession_display_name() -> String:
	return _translate_identity_label("NPC_PROFESSION", profession, "NPC_PROFESSION_GENERALIST")

func get_role_display_name() -> String:
	return _translate_identity_label("NPC_ROLE", role, "NPC_ROLE_ADVENTURER")

func get_role_color() -> Color:
	return ROLE_COLORS.get(role, DEFAULT_ROLE_COLOR)

func get_operation_roles() -> Array[String]:
	return operation_roles.duplicate() if not operation_roles.is_empty() else ["adventurer"]

func can_perform_role(required_role: String) -> bool:
	return required_role.is_empty() or get_operation_roles().has(required_role)

func get_preferred_jobs_display_names() -> Array[String]:
	var labels: Array[String] = []
	for job_key: String in preferred_jobs:
		var translation_key := "QUEST_TYPE_%s" % job_key.to_upper()
		var translated := tr(translation_key)
		labels.append(job_key.capitalize().replace("_", " ") if translated == translation_key else translated)
	return labels

func get_rank_experience_threshold(target_rank: AdventurerRank.Rank) -> int:
	if rank_experience_thresholds == null or rank_experience_thresholds.get_point_count() == 0:
		return get_fallback_rank_experience_threshold(target_rank)
	return maxi(0, roundi(rank_experience_thresholds.sample(float(int(target_rank)))))

static func get_fallback_rank_experience_threshold(target_rank: AdventurerRank.Rank) -> int:
	var rank_index := int(target_rank)
	return rank_index * rank_index

func get_move_speed(base_move_speed: float, current_rank: AdventurerRank.Rank) -> float:
	return base_move_speed * AdventurerRank.get_speed_multiplier(current_rank, rank_move_speed_bonus_per_tier)

func get_quest_terms(
	quest: Quest,
	current_rank: AdventurerRank.Rank,
	distance_in_tiles: float,
	active_traits: Array[AdventurerTraitDefinition]
) -> QuestTerms:
	var terms := QuestTerms.new()
	var minimum_rank := quest.get_minimum_rank()
	terms.unpaid_score = base_eligible_quest_score
	terms.unpaid_score += minf(2.0, float(quest.get_rank_experience_reward())) * rank_experience_reward_weight
	terms.unpaid_score += maxf(0.0, float(int(current_rank) - int(minimum_rank))) * rank_surplus_weight
	terms.unpaid_score -= maxf(0.0, distance_in_tiles) * distance_penalty_per_tile
	terms.pay_weight = offered_currency_reward_weight
	var wage := minimum_quest_wage if quest.quest_key != "scout" else 0
	wage += floori(distance_in_tiles / 8.0)
	var job_keys := _get_quest_job_keys(quest)
	if job_keys.any(func(key: String) -> bool: return preferred_jobs.has(key)):
		terms.unpaid_score += preferred_job_score_bonus
	if job_keys.any(func(key: String) -> bool: return disliked_jobs.has(key)):
		terms.unpaid_score += disliked_job_score_penalty
		wage += 2
	var risk_key := quest.get_effective_risk_key()
	match risk_key:
		"QUEST_RISK_UNCERTAIN":
			wage += 2
			terms.unpaid_score -= 1.0
		"QUEST_RISK_DANGEROUS":
			wage += 4
			terms.unpaid_score -= 3.0
	for trait_definition: AdventurerTraitDefinition in active_traits:
		if trait_definition != null:
			terms.unpaid_score += trait_definition.get_quest_score(risk_key, job_keys, 0)
			terms.pay_weight += trait_definition.currency_reward_score_multiplier
			wage += trait_definition.minimum_wage_bonus
	terms.pay_weight = maxf(0.0, terms.pay_weight)
	wage = maxi(0, wage)
	if terms.score_at(wage) >= minimum_quest_score:
		terms.minimum_pay = wage
	elif terms.pay_weight > 0.0:
		terms.minimum_pay = maxi(wage, ceili((minimum_quest_score - terms.unpaid_score) / terms.pay_weight))
	return terms

func _get_quest_job_keys(quest: Quest) -> Array[String]:
	var keys: Array[String] = [quest.quest_key]
	var profile := quest.get_profile()
	if profile != null and profile.get_behaviour() != quest.quest_key:
		keys.append(profile.get_behaviour())
	return keys

func _translate_identity_label(prefix: String, value: String, empty_key: String) -> String:
	if value.is_empty():
		return tr(empty_key) if not empty_key.is_empty() else ""
	var normalized_value := value.strip_edges().to_upper().replace(" ", "_").replace("-", "_")
	var translation_key := "%s_%s" % [prefix, normalized_value]
	var translated := tr(translation_key)
	return value.capitalize().replace("_", " ") if translated == translation_key else translated
