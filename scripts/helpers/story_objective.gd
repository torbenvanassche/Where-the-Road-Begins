class_name StoryObjective
extends Resource

enum Condition {
	ROUTE_REPAIRED, REPEAT_TRADE_ORDER, EXPEDITION_RETURNED, HANDOVER_RETURNED,
	OPENING_COMPLETE, COMMUNITY_PROJECT, SUCCESSFUL_COMMISSION, RECIPE_UNLOCKED,
	SETTLEMENT_SERVICE, JOURNAL_TASK, INCIDENT_RESOLVED,
}

@export_multiline var text := ""
@export var condition: Condition
## Project or incident ID, quest key, recipe unlock key, service name, or journal task ID.
@export var target_id := ""
## Optional location kind for Successful Commission, such as forest or mines.
@export var quest_site_kind := ""
## Existing campaign action to offer while this objective is pending.
@export var action := ""
