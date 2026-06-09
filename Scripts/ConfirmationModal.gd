extends Panel
class_name CModal

@export var message_label:Label
@export var value_display_label:Label

@onready var source_center_point_place_holder = $CenterContainer/MarginContainer/VBoxContainer/Panel/source_CenterPoint_placeHolder as CenterPoint
@onready var target_center_point_place_holder = $CenterContainer/MarginContainer/VBoxContainer/Panel/target_CenterPoint_placeHolder as CenterPoint

var src_cp_ref:CenterPoint
var target_cp_ref:CenterPoint

var icon:TextureRect

var order:Callable
var value
@export var slider: HSlider


func _ready():
	for child in get_children():
		if child is TextureRect:
			icon = child
		return
	return

func initialize(message,callable:Callable):
	# Ensure message label is filled even if the scene didn't wire the export.
	if message_label == null:
		message_label = find_child("Message_Label", true, false) as Label
	if message_label != null:
			message_label.text = message
	order = callable
	# Normalize button labels via i18n (these are hardcoded in some .tscn files).
	var left_btn := find_child("Left_Button", true, false) as Button
	if left_btn:
		left_btn.text = tr("UI_CONFIRM")
	var right_btn := find_child("Right_Button", true, false) as Button
	if right_btn:
		right_btn.text = tr("UI_CANCEL")
	return

func _on_left_button_pressed():
	if value != null:
		order.call(value)
	else:
		order.call()
	queue_free()
	return

func _on_right_button_pressed():
	queue_free()
	return

func on_value_changed(val):
	# HSlider emits floats; this modal is for troop counts, so keep it integral.
	var int_val: int = int(round(val))
	value = int_val
	value_display_label.text = str(int_val)
	if source_center_point_place_holder != null:
		source_center_point_place_holder.set_troop_count(src_cp_ref.troop_count - int_val)
		target_center_point_place_holder.set_troop_count(target_cp_ref.troop_count + int_val)
	return

func setSlider(min, max):
	#var slider = get_node_or_null("CenterContainer/MarginContainer/VSplitContainer/HSplitContainer2/HSlider") as HSlider
	if slider != null:
		slider.step = 1
		slider.rounded = true
		slider.max_value = max
		slider.min_value = min
	on_value_changed(1)
	slider.value = value
	return

func set_cp(src_cp:CenterPoint, target_cp:CenterPoint):
	source_center_point_place_holder.setOwner(src_cp.Owner)
	target_center_point_place_holder.setOwner(target_cp.Owner)
	source_center_point_place_holder.set_troop_count(src_cp.troop_count-1)
	target_center_point_place_holder.set_troop_count(target_cp.troop_count+1)

	src_cp_ref = src_cp
	target_cp_ref = target_cp
	return
