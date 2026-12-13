class_name TradeDemand
extends RefCounted

static func rotation_index(coord: Vector3i, cycle: int, count: int) -> int:
	return posmod(coord.x * 7 + coord.z * 11 + cycle, count)

static func bonus_payment(base: int, reputation: int, influence: int) -> int:
	# A modest earned benefit; manifests snapshot the agreed payout on dispatch.
	var bonus := minf(0.2, float(maxi(0, reputation)) * 0.005 + float(maxi(0, influence)) * 0.01)
	return roundi(base * (1.0 + bonus))
