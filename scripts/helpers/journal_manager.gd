class_name JournalManager extends Node

@export var entries: Array[Resource] = []

signal journal_changed()

func _ready() -> void:
	for index in entries.size():
		entries[index] = entries[index].duplicate(true)

func unlock_entry(entry_id: String) -> bool:
	for resource in entries:
		var entry := resource as JournalEntry
		if entry == null or entry.id != entry_id: continue
		if not entry.unlocked:
			entry.unlocked = true
			journal_changed.emit()
		return true
	return false

func complete_task(task_id: String) -> bool:
	return set_task_completed(task_id, true)

func reopen_task(task_id: String) -> bool:
	return set_task_completed(task_id, false)

func set_task_completed(task_id: String, completed: bool = true) -> bool:
	var task := get_task(task_id)
	if task == null:
		return false
	if task.completed == completed:
		return true
	task.completed = completed
	journal_changed.emit()
	return true

func is_task_completed(task_id: String) -> bool:
	var task := get_task(task_id)
	return task != null and task.completed

func get_task(task_id: String) -> JournalTask:
	# Record early work even if its page is still hidden. Only get_entries filters the UI.
	for resource: Resource in entries:
		var entry := resource as JournalEntry
		if entry == null: continue
		for task in entry.get_tasks():
			if task.id == task_id:
				return task
	return null

func get_entries() -> Array[JournalEntry]:
	var journal_entries: Array[JournalEntry] = []
	for resource: Resource in entries:
		var entry := resource as JournalEntry
		if entry != null and entry.unlocked:
			journal_entries.append(entry)
	return journal_entries
