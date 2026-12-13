class_name ShipmentRequest
extends DeliveryDefinition

@export var story_requirements: Array[StoryObjective] = []
@export var requirement_hint := "SHIPMENT_STORY_REQUIREMENT"
@export var prepare_label := ""

@export_group("Opening Journal")
@export var campaign_step := ""
@export_multiline var campaign_guidance := ""
## Optional existing campaign action to offer when the cargo is missing.
@export var missing_cargo_action := ""

func _init() -> void:
	payment = 48
	reputation_reward = 2
	prestige_reward = 1
	return_required = true
