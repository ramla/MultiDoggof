extends Node
class_name GameConfig

var settings = {}
var debug = {}
var config_path = "user://game_config.cfg"

func _ready():

	init()

func init():

	# Copy all game settings and debug info from Overseer
	settings = Overseer.game_settings

	debug = Overseer.debug

	if key == null:
		return settings[section]
	if section in settings:
		return settings[section][key]
	return null

func get_all():
	return settings
func set_setting(section, key, value):
	if not (section in settings):
		settings[section] = {}
	settings[section][key] = value
