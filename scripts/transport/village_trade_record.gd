class_name VillageTradeRecord
extends RefCounted

const LEGACY_ORDER_IDS := ["workshop_supplies", "travel_supplies"]

var cycle := 0
var completed := 0
var influence := 0
var phase := "available"
var request_id := ""
# Older saves did not keep the agreed payment after the horse returned.
var last_payment := -1
var deliveries: Dictionary[String, int] = {}
var partnership_reward_applied := false

func is_empty() -> bool:
	return request_id.is_empty()

static func from_legacy(data: Dictionary[String, Variant]) -> VillageTradeRecord:
	var record := VillageTradeRecord.new()
	record.cycle = int(data.get("cycle", 0))
	record.completed = int(data.get("completed", 0))
	record.influence = int(data.get("influence", 0))
	record.phase = str(data.get("phase", "available"))
	record.request_id = str(data.get("request_id", ""))
	if record.request_id.is_empty():
		record.request_id = LEGACY_ORDER_IDS[posmod(record.cycle, LEGACY_ORDER_IDS.size())]
	if data.has("deliveries"):
		record.deliveries.assign(data.deliveries)
	elif record.completed > 0:
		record.deliveries[LEGACY_ORDER_IDS[0]] = 1
	record.partnership_reward_applied = bool(data.get("partnership_reward_applied", false))
	return record
