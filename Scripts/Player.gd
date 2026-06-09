extends Object
class_name Player

var uniqueID:int
var nickname:String
var turn_order:int
var color:Color

func _init(id, name, turn, clr):
	uniqueID = id
	nickname = name
	turn_order = turn
	color = clr
	return

func to_dict()->Dictionary:
	return {
		"uniqueID":uniqueID,
		"nickname":nickname,
		"turn_order":turn_order,
		"color":color
	}
