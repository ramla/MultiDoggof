extends Node2D

func _ready():
	pass

func make_connections():
	get_parent().recon_mission.connect("no_aviation_fuel", play_no_gasoline)
	get_parent().attack_mission.connect("no_aviation_fuel", play_no_gasoline)

func play_bombhit():
	return
	# $BombHit.play()

func play_takeoff():
	return
	# $Takeoff.play()

func play_attack_not_found():
	return
	# $AttackNotFound.play()

func play_recon_not_found():
	return
	# $ReconNotFound.play()

func play_no_munitions():
	return
	# $NoMunitions.play()

func play_no_fuel():
	return
	# $NoFuel.play()

func play_no_gasoline():
	return
	# $NoGasoline.play()

func play_got_em():
	return
	# $GotEm.play()

func play_enemy_spotted():
	return
	# $EnemySpotted.play()

func play_friendly_spotted():
	return
	# $FriendlySpotted.play()

func play_friendly_objective_struck():
	return
	# $FriendlyObjectiveStruck.play()
