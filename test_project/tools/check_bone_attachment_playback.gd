extends SceneTree

func _initialize() -> void:
	call_deferred("_check")

func _check() -> void:
	var scene: PackedScene = load("res://level.tscn")
	if scene == null:
		quit(1)
		return
	var level := scene.instantiate()
	root.add_child(level)
	var skeleton: Skeleton3D = level.get_node("Character/Skeleton3D")
	var follower: BoneAttachment3D = level.get_node("Character/LampAttachment")
	var lamp: Node3D = follower.get_node("Lamp")
	var player: AnimationPlayer = level.get_node("Character/AnimationPlayer")
	var grip := Transform3D(Basis.from_scale(Vector3(0.5, 1.5, 2)), Vector3(0.1, 0.25, -0.2))
	var failures: Array = []
	var sampled: Array[Transform3D] = []
	player.play("kick")
	for time: float in [0.0, 0.5]:
		player.seek(time, true)
		skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
		await process_frame
		var expected := skeleton.global_transform * skeleton.get_bone_global_pose(0) * grip
		if not lamp.global_transform.is_equal_approx(expected): failures.append("played pose %s" % time)
		sampled.append(lamp.global_transform)
	if sampled[0].is_equal_approx(sampled[1]): failures.append("no played motion")
	player.stop(true)
	skeleton.position += Vector3(3.0, -1.0, 0.5)
	skeleton.rotation.y += 0.6
	await process_frame
	await process_frame
	var frozen := skeleton.global_transform * skeleton.get_bone_global_pose(0) * grip
	if not lamp.global_transform.is_equal_approx(frozen): failures.append("frozen rig motion")
	if DirAccess.dir_exists_absolute("res://addons"): failures.append("stock fixture contains addons")
	if level.is_editable_instance(level.get_node("Character")): failures.append("character unlocked")
	var inputs := {}
	for path in ["level.tscn", "repair_sequence_fixture.tscn", "animation_toolkit/runtime/external_bone_follower_v1.gd", "tools/check_bone_attachment_playback.gd"]:
		inputs[path] = FileAccess.get_sha256("res://" + path)
	print("BONE_ATTACHMENT_STOCK=" + JSON.stringify({"failures": failures, "samples": sampled.size(), "frozen": true,
			"source_scene": OS.get_cmdline_user_args()[0], "inputs": inputs}))
	quit(0 if failures.is_empty() else 1)
