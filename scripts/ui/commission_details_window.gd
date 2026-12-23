class_name CommissionDetailsWindow extends DraggableControl

signal dismissed

func _ready() -> void:
	super()
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

func display(row: QuestListItemUI) -> void:
	attach_to(get_parent())
	title.text = row.title_label.text
	title.tooltip_text = title.text
	row.details_panel.reparent(content, false)
	row.set_expanded(true)
	(content as ScrollContainer).scroll_vertical = 0
	show()

func close_window(_force_close := false) -> void:
	# The board owns this child window and its selection, including Back and X.
	dismissed.emit()
