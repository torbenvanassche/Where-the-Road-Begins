class_name TradeCatalog
extends Resource

## Deliver these in order to establish a village partnership.
@export var partnership_orders: Array[ShipmentRequest] = []
## Eligible orders rotate after a partnership is established.
@export var repeat_orders: Array[ShipmentRequest] = []
## Old order IDs remain readable for existing saves.
@export var retired_orders: Array[ShipmentRequest] = []

func find_order(id: String) -> ShipmentRequest:
	if not id.is_empty():
		for orders: Array[ShipmentRequest] in [partnership_orders, repeat_orders, retired_orders]:
			for order: ShipmentRequest in orders:
				if order != null and order.id == id: return order
	return null

func first_partnership_order() -> ShipmentRequest:
	for order: ShipmentRequest in partnership_orders:
		if order != null and not order.id.is_empty(): return order
	return null

func final_partnership_order() -> ShipmentRequest:
	for index in range(partnership_orders.size() - 1, -1, -1):
		var order := partnership_orders[index]
		if order != null and not order.id.is_empty(): return order
	return null

func pending_partnership_order(deliveries: Dictionary[String, int]) -> ShipmentRequest:
	for order: ShipmentRequest in partnership_orders:
		if order != null and not order.id.is_empty() and deliveries.get(order.id, 0) <= 0: return order
	return null
