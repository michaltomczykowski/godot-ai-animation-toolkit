@tool
extends "res://addons/godot_ai_animation/handlers/bone_animation.gd"

## Rig authoring — the `animation_rig` tool.
##
## Phase 6a: poses. Capture a skeleton's pose as portable rest-relative data,
## apply/blend/mirror poses, keyframe poses into clips, and inspect rigs. Bone
## clips are ordinary 3D transform tracks (`Skeleton3D:bone`) or 2D value tracks
## (`Skeleton2D/Bone:rotation`), so every existing toolkit op works on them.

const BoneAttachment := preload("res://addons/godot_ai_animation/utils/bone_attachment.gd")
const PoseMath := preload("res://addons/godot_ai_animation/spec/pose_math.gd")
const PoseSolver := preload("res://addons/godot_ai_animation/spec/pose_solver.gd")
const SpineTwist := preload("res://addons/godot_ai_animation/spec/spine_twist.gd")
const SpecJson := preload("res://addons/godot_ai_animation/spec/spec_json.gd")
const OpRegistry := preload("res://addons/godot_ai_animation/registry/op_registry.gd")
const ModifierAllocation := preload("res://addons/godot_ai_animation/utils/modifier_allocation.gd")
const PoseBakeSampler := preload("res://addons/godot_ai_animation/utils/pose_bake_sampler.gd")
const BakeGraphReplay := preload("res://addons/godot_ai_animation/utils/bake_graph_replay.gd")
const BakeRootMotion := preload("res://addons/godot_ai_animation/utils/bake_root_motion.gd")

const POSE_DIR := "res://animation_toolkit/poses"
## bake_pose_sequence cost is duration * fps samples, each a full skeleton
## update; a runaway bake would sit past the tool timeout, so it is refused.
const MAX_BAKE_SAMPLES := 1200


## Rollup entry registered with the Godot AI tool registry.
func run(params: Dictionary, ctx) -> Dictionary:
	var family_name := OpRegistry.FAMILY_RIG
	if ctx != null and ctx.get("spec") != null:
		family_name = str(ctx.spec.name)
	elif OpRegistry.op_names(OpRegistry.FAMILY_RIG_MODIFIERS).has(str(params.get("op", ""))):
		family_name = OpRegistry.FAMILY_RIG_MODIFIERS
	var availability := OpRegistry.preflight(family_name, params)
	if not availability.is_empty():
		return availability
	_dry_run = bool(params.get("dry_run", false))
	var result := _dispatch(params, ctx)
	if _dry_run and result.has("data"):
		result.data["dry_run"] = true
		result.data["undoable"] = false
	return result


func _dispatch(params: Dictionary, ctx = null) -> Dictionary:
	var op: String = params.get("op", "")
	for field in ["bones", "chain", "keys", "springs"]:
		if params.has(field) and not params[field] is Array:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s must be an array" % field)
	# Both public tool families share this script. Godot AI forwards params to
	# handlers without checking the advertised schema, especially through
	# custom_manage. Refuse a cross-family op before it can mutate the scene.
	var family_name := OpRegistry.FAMILY_RIG
	if ctx != null and ctx.get("spec") != null:
		family_name = str(ctx.spec.name)
	if ctx != null and not OpRegistry.op_names(family_name).has(op):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Unknown op '%s'. Valid: %s" % [op, ", ".join(OpRegistry.op_names(family_name))])
	match op:
		"attach_to_bone_3d":
			return BoneAttachment.new(ToolContext.undo_redo).attach_to_bone_3d(params)
		"pose_save":
			return rig_pose_save(params)
		"pose_apply":
			return rig_pose_apply(params)
		"pose_blend":
			return rig_pose_blend(params)
		"pose_to_clip":
			return rig_pose_to_clip(params)
		"pose_list":
			return rig_pose_list(params)
		"rig_get":
			return rig_get(params)
		"rig_chain":
			return rig_chain(params)
		"ik_setup":
			return ik_setup(params)
		"spring_setup":
			return spring_setup(params)
		"look_at_setup":
			return look_at_setup(params)
		"retarget_setup":
			return retarget_setup(params)
		"twist_setup":
			return twist_setup(params, ctx)
		"walk_cycle":
			return walk_cycle(params)
		"idle_breathing":
			return idle_breathing(params)
		"blink":
			return blink(params)
		"jumping_jack":
			return jumping_jack(params)
		"squat":
			return squat(params)
		"punch":
			return punch(params)
		"bake_pose_sequence":
			return bake_pose_sequence(params)
	return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
		"Unknown op '%s'. Valid: %s" % [op, ", ".join(OpRegistry.op_names(OpRegistry.FAMILY_RIG))])


# ============================================================================
# pose_save
# ============================================================================

## Capture the skeleton's current pose (rest-relative), inline and/or to a file.
func rig_pose_save(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	var bones_filter: Array = params.get("bones", [])
	var captured := _capture_pose(resolved, bones_filter)
	if captured.has("error"):
		return captured
	var pose: Dictionary = captured.pose
	var name := str(params.get("name", ""))
	var path := str(params.get("path", ""))
	var saved := ""
	if not path.is_empty() or not name.is_empty():
		if path.is_empty():
			path = "%s/%s.json" % [_pose_dir(params), name]
		var written := _write_pose_file(path, pose, bool(params.get("overwrite", true)))
		if written.has("error"):
			return written
		saved = path
	return {"data": {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"pose": PoseMath.to_json(pose),
		"bone_count": PoseMath.bone_count(pose),
		"saved_path": saved,
		"undoable": false,
		"note": "pose files are not part of the undo stack",
	}}


# ============================================================================
# pose_apply
# ============================================================================

## Write a pose onto a skeleton (optionally blended with the current pose).
func rig_pose_apply(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	var loaded := _resolve_pose(params)
	if loaded.has("error"):
		return loaded
	var pose: Dictionary = loaded.pose
	var mirror := bool(params.get("mirror", false))
	var unmapped: Array = []
	if mirror:
		var mirrored := PoseMath.mirror_pose(pose)
		pose = mirrored.pose
		unmapped = mirrored.unmapped
	var bones_filter: Array = params.get("bones", [])
	if not bones_filter.is_empty():
		var subset := PoseMath.subset(pose, bones_filter)
		pose = subset.pose
		if not (subset.missing as Array).is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The pose has no bones: %s" % ", ".join(subset.missing))
	var weight := _pose_weight(params, "blend", 1.0)
	if weight.has("error"): return weight
	var blend: float = weight.value
	var reset_first := bool(params.get("reset_first", false))
	var applied := _apply_pose(resolved, pose, blend, reset_first)
	if applied.has("error"):
		return applied
	return {"data": {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"pose_source": str(loaded.get("source", "")),
		"bone_count": int(applied.applied),
		"missing_bones": applied.missing,
		"unmapped_bones": unmapped,
		"blend": blend,
		"reset_first": reset_first,
		"undoable": true,
	}}


# ============================================================================
# pose_blend
# ============================================================================

## Blend two poses into a third (optionally mirrored / saved).
func rig_pose_blend(params: Dictionary) -> Dictionary:
	var from_loaded := _resolve_pose(params, "from")
	if from_loaded.has("error"):
		return from_loaded
	var to_loaded := _resolve_pose(params, "to")
	if to_loaded.has("error"):
		return to_loaded
	var weight := _pose_weight(params, "factor", 0.5)
	if weight.has("error"): return weight
	var factor: float = weight.value
	var a: Dictionary = from_loaded.pose
	var b: Dictionary = to_loaded.pose
	if bool(params.get("mirror", false)):
		a = PoseMath.mirror_pose(a).pose
		b = PoseMath.mirror_pose(b).pose
	var blended := PoseMath.blend_pose(a, b, factor)
	var pose: Dictionary = blended.pose
	var saved := ""
	var name := str(params.get("name", ""))
	var path := str(params.get("path", ""))
	if not path.is_empty() or not name.is_empty():
		if path.is_empty():
			path = "%s/%s.json" % [_pose_dir(params), name]
		var written := _write_pose_file(path, pose, bool(params.get("overwrite", true)))
		if written.has("error"):
			return written
		saved = path
	return {"data": {
		"pose": PoseMath.to_json(pose),
		"bone_count": PoseMath.bone_count(pose),
		"factor": factor,
		"only_in_from": blended.only_a,
		"only_in_to": blended.only_b,
		"saved_path": saved,
		"undoable": false,
	}}


# ============================================================================
# pose_to_clip
# ============================================================================

## Keyframe a sequence of poses into a clip on an AnimationPlayer.
func rig_pose_to_clip(params: Dictionary) -> Dictionary:
	var player_path := str(params.get("player_path", ""))
	if player_path.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM, "pose_to_clip needs 'player_path'")
	var context_error := _context_error()
	if not context_error.is_empty():
		return context_error
	var resolved_player := _resolve_player(player_path)
	if resolved_player.has("error"):
		return resolved_player
	var player: AnimationPlayer = resolved_player.player
	var library: AnimationLibrary = resolved_player.library
	var created_library := false
	if library == null:
		library = AnimationLibrary.new()
		created_library = true
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	var keys: Array = params.get("keys", [])
	if keys.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"pose_to_clip needs 'keys': [{pose|name|path, time, transition?}]")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var root_node := ValueCodec.player_root_node(player)
	if root_node == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"AnimationPlayer at %s has no resolvable root_node" % player_path)
	var track_root := str(root_node.get_path_to(resolved.node))
	if track_root.is_empty() or track_root == ".":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The skeleton must live under the player's root_node")
	# Resolve every key's pose first so a bad reference fails before any commit.
	var resolved_keys: Array = []
	var bones: Array = []
	var contacts: Array = []
	var length := 0.0
	for index in keys.size():
		var key: Dictionary = keys[index]
		var key_params: Dictionary = key.duplicate()
		if not key_params.has("pose_dir"):
			key_params["pose_dir"] = params.get("pose_dir", "")
		# An aim-only key defaults to a rest pose over its chain bones.
		if key.get("aim", null) != null and not key_params.has("pose") \
				and not key_params.has("name") and not key_params.has("path"):
			var base := PoseMath.make_pose()
			for aim in key.aim:
				if not (aim is Dictionary):
					continue
				for bone in (aim as Dictionary).get("chain", []):
					PoseMath.set_bone(base, str(bone), Quaternion.IDENTITY, Vector3.ZERO, Vector3.ONE)
			if PoseMath.bone_count(base) > 0:
				key_params["pose"] = PoseMath.to_json(base)
		var pose_loaded := _resolve_pose(key_params)
		if pose_loaded.has("error"):
			return ErrorCodes.make(pose_loaded.error.code,
				"keys[%d]: %s" % [index, str(pose_loaded.error.message)])
		var time := float(key.get("time", -1.0))
		if time < 0.0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "keys[%d] needs 'time'" % index)
		var pose: Dictionary = pose_loaded.pose
		if bool(key.get("mirror", false)):
			pose = PoseMath.mirror_pose(pose).pose
		var aimed := _apply_aims(resolved, pose, key.get("aim", []))
		if aimed.has("error"):
			return ErrorCodes.make(aimed.error.code,
				"keys[%d]: %s" % [index, str(aimed.error.message)])
		pose = aimed.pose
		for contact in aimed.get("contacts", []):
			contact["time"] = time
			contacts.append(contact)
		for bone in PoseMath.bone_names(pose):
			if not bones.has(bone):
				bones.append(bone)
		resolved_keys.append({
			"time": time,
			"pose": pose,
			"transition": ValueCodec.parse_transition(key.get("transition", "linear")),
		})
		length = maxf(length, time)
	if bones.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The poses contain no bones")
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "The keys need at least one time > 0")
	var include_positions := bool(params.get("positions", false))
	var include_scales := bool(params.get("scales", false))
	var anim_name := str(params.get("animation_name", "pose_clip"))
	var spec := ClipSpec.make(length, loop_result.ok)
	if resolved.kind == "3d":
		var skeleton: Skeleton3D = resolved.node
		for bone in bones:
			var rest := _bone_rest(skeleton, str(bone))
			if rest.has("error"):
				continue
			var rotation_keys: Array = []
			var position_keys: Array = []
			var scale_keys: Array = []
			var moves_rotation := false
			var moves_position := false
			var moves_scale := false
			for entry in resolved_keys:
				if not PoseMath.has_bone(entry.pose, str(bone)):
					continue
				var delta: Dictionary = entry.pose.bones[bone]
				var absolute := PoseMath.delta_to_pose(delta, rest.rotation, rest.position)
				rotation_keys.append({"time": entry.time, "value": absolute.rotation, "transition": entry.transition})
				position_keys.append({"time": entry.time, "value": absolute.position, "transition": entry.transition})
				scale_keys.append({"time": entry.time, "value": absolute.scale, "transition": entry.transition})
				var rotation_delta: Quaternion = delta.get("rotation", Quaternion.IDENTITY)
				if absf(rotation_delta.get_angle()) > 0.0001:
					moves_rotation = true
				if (delta.get("position", Vector3.ZERO) as Vector3).length() > 0.0001:
					moves_position = true
				if not (delta.get("scale", Vector3.ONE) as Vector3).is_equal_approx(Vector3.ONE):
					moves_scale = true
			if rotation_keys.is_empty():
				continue
			# Static bones stay out of the clip entirely, so a pose pair that only
			# moves an arm produces one track instead of one per bone.
			if not (moves_rotation or (include_positions and moves_position) or (include_scales and moves_scale)):
				continue
			if moves_rotation:
				ClipSpec.add_value_track(spec, "%s:%s" % [track_root, bone], rotation_keys,
					Animation.INTERPOLATION_LINEAR, Animation.TYPE_ROTATION_3D)
			if include_positions and moves_position:
				ClipSpec.add_value_track(spec, "%s:%s" % [track_root, bone], position_keys,
					Animation.INTERPOLATION_LINEAR, Animation.TYPE_POSITION_3D)
			if include_scales and moves_scale:
				ClipSpec.add_value_track(spec, "%s:%s" % [track_root, bone], scale_keys,
					Animation.INTERPOLATION_LINEAR, Animation.TYPE_SCALE_3D)
	else:
		var skeleton_2d: Skeleton2D = resolved.node
		for bone in bones:
			var rest_2d := _bone_rest_2d(skeleton_2d, str(bone))
			if rest_2d.has("error"):
				continue
			var rotation_keys_2d: Array = []
			var moves_rotation_2d := false
			for entry in resolved_keys:
				if not PoseMath.has_bone(entry.pose, str(bone)):
					continue
				var delta_2d: Dictionary = entry.pose.bones[bone]
				var delta_angle: float = _quaternion_to_angle(delta_2d.get("rotation", Quaternion.IDENTITY))
				if absf(delta_angle) > 0.0001:
					moves_rotation_2d = true
				rotation_keys_2d.append({
					"time": entry.time,
					"value": rest_2d.angle + delta_angle,
					"transition": entry.transition,
				})
			if rotation_keys_2d.is_empty() or not moves_rotation_2d:
				continue
			ClipSpec.add_value_track(spec, "%s/%s:rotation" % [track_root, bone], rotation_keys_2d)
	var valid := SpecBuilder.validate(spec)
	if valid.has("error"):
		return valid
	var overwrite := bool(params.get("overwrite", false))
	var existing := _existing_animation(library, anim_name, overwrite)
	if existing.has("error"):
		return existing.error
	var anim := SpecBuilder.to_animation(spec)
	_commit_animation_add("MCP: Pose clip %s" % anim_name, player, library,
		created_library, anim_name, anim, existing.old_anim, _bone_pose_history_props(resolved.node))
	return {"data": {
		"player_path": player_path,
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"animation_name": anim_name,
		"length": float(spec.length),
		"loop_mode": ValueCodec.loop_mode_to_string(int(spec.loop_mode)),
		"track_count": (spec.tracks as Array).size(),
		"key_count": ClipSpec.total_key_count(spec),
		"bone_count": bones.size(),
		"bones": bones,
		"positions": include_positions,
		"scales": include_scales,
		"library_created": created_library,
		"overwritten": existing.old_anim != null,
		"aim_contacts": contacts.size(),
		"aim_clamped": contacts.any(func(contact): return bool(contact.clamped)),
		"contacts": contacts,
		"undoable": true,
	}}


# ============================================================================
# pose_list
# ============================================================================

## List the pose files saved in the project's pose directory.
func rig_pose_list(params: Dictionary) -> Dictionary:
	var directory_field := "directory" if params.has("directory") else "pose_dir"
	if params.has(directory_field) and not params[directory_field] is String:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "'%s' must be a String" % directory_field)
	var directory := str(params.get("directory", _pose_dir(params)))
	var entries: Array = []
	var dir := DirAccess.open(directory)
	if dir != null:
		dir.list_dir_begin()
		var file_name := dir.get_next()
		while not file_name.is_empty():
			if not dir.current_is_dir() and file_name.ends_with(".json"):
				var path := "%s/%s" % [directory, file_name]
				var raw := _read_json(path)
				var summary := {}
				if not raw.has("error"):
					var decoded := PoseMath.from_json(raw.data)
					if not decoded.has("error"):
						summary = PoseMath.summarize(decoded.pose)
				entries.append({
					"name": file_name.get_basename(),
					"path": path,
					"bone_count": int(summary.get("bone_count", 0)),
					"source": str(summary.get("source", "")),
				})
			file_name = dir.get_next()
		dir.list_dir_end()
	entries.sort_custom(func(a, b): return str(a.name) < str(b.name))
	return {"data": {
		"directory": directory,
		"exists": dir != null,
		"pose_count": entries.size(),
		"poses": entries,
	}}


# ============================================================================
# rig_get
# ============================================================================

## Dump a skeleton's bones/rests/pose, modifiers, springs, plus issues.
func rig_get(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	var include_pose := bool(params.get("include_pose", true))
	var bones: Array = []
	var issues: Array = []
	if resolved.kind == "3d":
		var skeleton: Skeleton3D = resolved.node
		var captured := _capture_pose(resolved, [])
		var pose: Dictionary = captured.get("pose", PoseMath.make_pose())
		for index in skeleton.get_bone_count():
			var rest := skeleton.get_bone_rest(index)
			var entry := {
				"name": skeleton.get_bone_name(index),
				"index": index,
				"parent": skeleton.get_bone_parent(index),
				"rest_position": ValueCodec.serialize(rest.origin),
				"rest_scale": ValueCodec.serialize(rest.basis.get_scale()),
			}
			if include_pose and PoseMath.has_bone(pose, skeleton.get_bone_name(index)):
				var delta: Dictionary = pose.bones[skeleton.get_bone_name(index)]
				entry["pose_rotation"] = ValueCodec.serialize(delta.get("rotation", Quaternion.IDENTITY))
				entry["pose_position"] = ValueCodec.serialize(delta.get("position", Vector3.ZERO))
			bones.append(entry)
		if not skeleton.scale.is_equal_approx(Vector3.ONE):
			issues.append({"severity": "warning", "code": "scaled_skeleton",
				"message": "the Skeleton3D is scaled (%s); spring bones and IK assume unit scale" % str(skeleton.scale)})
	else:
		var skeleton_2d: Skeleton2D = resolved.node
		for index in skeleton_2d.get_bone_count():
			var bone := skeleton_2d.get_bone(index)
			bones.append({
				"name": str(bone.name),
				"index": index,
				"parent": str(bone.get_parent().name),
				"rest_position": ValueCodec.serialize(bone.rest.origin),
				"length": bone.get_length(),
			})
	var modifiers: Array = []
	var twists: Array = []
	for child in resolved.node.get_children():
		if child is SkeletonModifier3D:
			var modifier := child as SkeletonModifier3D
			modifiers.append({
				"name": str(modifier.name),
				"type": modifier.get_class(),
				"active": modifier.active,
				"influence": modifier.influence,
			})
			# Godot builds a disperser's per-joint list on the frame after the
			# modifier enters the tree, so this is where the real list is read
			# back - twist_setup can only report the predicted one.
			if modifier is BoneTwistDisperser3D:
				var disperser := modifier as BoneTwistDisperser3D
				for setting in disperser.get_setting_count():
					var joints: Array = []
					for joint in disperser.get_joint_count(setting):
						joints.append(str(disperser.get_joint_bone_name(setting, joint)))
					twists.append({
						"modifier": str(disperser.name),
						"setting": setting,
						"root_bone": str(disperser.get_root_bone_name(setting)),
						"end_bone": str(disperser.get_end_bone_name(setting)),
						"mode": disperser.get_disperse_mode(setting),
						"joint_count": joints.size(),
						"joint_bones": joints,
						# Godot resolves the bone names into a joint list on a
						# deferred frame, so a freshly added disperser reports an
						# empty list until one has passed.
						"joints_pending": joints.is_empty(),
						"extend_end_bone": disperser.is_end_bone_extended(setting),
						"twist_from_rest": disperser.is_twist_from_rest(setting),
					})
	var springs: Array = []
	var stack_summary := {}
	if resolved.kind == "2d":
		var stack := (resolved.node as Skeleton2D).get_modification_stack()
		if stack != null:
			stack_summary = {
				"enabled": stack.enabled,
				"strength": stack.strength,
				"modification_count": stack.modification_count,
				"is_setup": stack.get_is_setup(),
			}
	var issues_found := _bone_track_issues(resolved)
	issues.append_array(issues_found)
	return {"data": {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"bone_count": bones.size(),
		"bones": bones,
		"modifiers": modifiers,
		"spring_settings": springs,
		"twist_settings": twists,
		"modification_stack": stack_summary,
		"issues": issues,
	}}


# ============================================================================
# rig_chain
# ============================================================================

const IK_3D_KINDS := {
	"two_bone": "TwoBoneIK3D",
	"ccdik": "CCDIK3D",
	"fabrik": "FABRIK3D",
	"spline": "SplineIK3D",
}

## Build bones on a skeleton: from a bone spec (`bones`), or by turning a
## Node3D / Node2D subtree into a skeleton (`node_path`).
func rig_chain(params: Dictionary) -> Dictionary:
	var undo_ready := _require_undo("rig_chain")
	if not undo_ready.is_empty():
		return undo_ready
	var from_node := str(params.get("node_path", ""))
	if not from_node.is_empty():
		return _rig_chain_from_subtree(params, from_node)
	return _rig_chain_from_spec(params)


## `rig_chain` from a bone spec. The skeleton is created at `skeleton_path`
## when nothing is there yet, otherwise the bones are appended to it.
func _rig_chain_from_spec(params: Dictionary) -> Dictionary:
	var scene_root := EditorInterface.get_edited_scene_root()
	if scene_root == null:
		return ErrorCodes.make(ErrorCodes.EDITOR_NOT_READY, "No edited scene open")
	var spec: Array = params.get("bones", [])
	if spec.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"rig_chain needs 'bones': [{name, parent?, position?, rotation?, scale?, length?}]")
	var skeleton_path := str(params.get("skeleton_path", ""))
	if skeleton_path.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"rig_chain needs 'skeleton_path' (where the skeleton is, or should be)")
	var existing := ValueCodec.resolve_scene_path(skeleton_path, scene_root)
	var kind := str(params.get("kind", "3d"))
	if existing is Skeleton2D:
		kind = "2d"
	elif existing is Skeleton3D:
		kind = "3d"
	elif existing != null:
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
			"Node at %s is not a Skeleton3D or Skeleton2D (got %s)" % [skeleton_path, existing.get_class()])
	if kind != "2d" and kind != "3d":
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid kind '%s'. Valid: 3d, 2d" % kind)
	var holder: Node = null
	if existing == null:
		holder = ValueCodec.resolve_scene_path(skeleton_path.get_base_dir(), scene_root)
		if holder == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
				"Cannot create a skeleton at %s: its parent does not exist" % skeleton_path)
	return _build_chain(params, spec, kind, existing, holder,
		str(params.get("name", skeleton_path.get_file())), "spec", "")


## `rig_chain` from a Node3D / Node2D subtree: the subtree's local transforms
## become bone rests on a new skeleton placed under the subtree root.
func _rig_chain_from_subtree(params: Dictionary, from_node: String) -> Dictionary:
	var scene_root := EditorInterface.get_edited_scene_root()
	if scene_root == null:
		return ErrorCodes.make(ErrorCodes.EDITOR_NOT_READY, "No edited scene open")
	var root := ValueCodec.resolve_scene_path(from_node, scene_root)
	if root == null:
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(from_node, scene_root))
	if not (root is Node3D) and not (root is Node2D):
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
			"Node at %s is not a Node3D or Node2D (got %s)" % [from_node, root.get_class()])
	var kind := "3d" if root is Node3D else "2d"
	var spec: Array = [{"name": str(root.name), "parent": ""}]
	var seen := {str(root.name): true}
	var duplicates: Array = []
	var queue: Array = []
	for child in root.get_children():
		queue.append({"node": child, "parent": str(root.name)})
	while not queue.is_empty():
		var item: Dictionary = queue.pop_front()
		var node: Node = item.node
		if (node is Node3D and kind != "3d") or (node is Node2D and kind != "2d"):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "A subtree rig must use one spatial dimension")
		var spatial := node is Node3D or node is Node2D
		if spatial:
			var name := str(node.name)
			if seen.has(name):
				duplicates.append(name)
			else:
				seen[name] = true
				spec.append({
					"name": name,
					"parent": str(item.parent),
					"position": _node_offset(node, kind),
					"rotation": _node_rotation(node, kind),
					"_source_rest": node.transform,
				})
		for child in node.get_children():
			queue.append({"node": child, "parent": str(node.name) if spatial else str(item.parent)})
	if not duplicates.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Duplicate node names cannot become bones: %s" % ", ".join(duplicates))
	return _build_chain(params, spec, kind, null, root,
		str(params.get("name", "%sSkeleton" % root.name)), "subtree",
		ValueCodec.from_node(root, scene_root))


## Shared chain build: append bones to `existing`, or create the skeleton under
## `holder` first. One undo action either way.
func _build_chain(
	params: Dictionary, spec: Array, kind: String, existing: Node, holder: Node,
	default_name: String, mode: String, source_path: String,
) -> Dictionary:
	var scene_root := EditorInterface.get_edited_scene_root()
	var occupied := {}
	var offset := 0
	if existing is Skeleton3D:
		var skeleton_3d: Skeleton3D = existing
		offset = skeleton_3d.get_bone_count()
		for index in offset:
			occupied[skeleton_3d.get_bone_name(index)] = true
	elif existing is Skeleton2D:
		var skeleton_2d: Skeleton2D = existing
		offset = skeleton_2d.get_bone_count()
		for index in offset:
			occupied[str(skeleton_2d.get_bone(index).name)] = true
	var validated := _validate_bone_spec(spec, occupied)
	if validated.has("error"):
		return validated
	for bone in spec:
		var bone_name := str((bone as Dictionary).name)
		var transform_error := _chain_transform_error(bone, kind)
		if not transform_error.is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s: %s" % [bone_name, transform_error])
		if kind == "2d" and bone_name.validate_node_name() != bone_name:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "2D bone name '%s' is not a valid Godot node name" % bone_name)
		if occupied.has(bone_name):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"Bone '%s' already exists on the skeleton" % bone_name)
	var created := existing == null
	if created:
		if default_name.is_empty() or default_name.validate_node_name() != default_name:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Skeleton name '%s' is not a valid Godot node name" % default_name)
		for child in holder.get_children():
			if str(child.name) == default_name:
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "A child named '%s' already exists at the destination" % default_name)
	var warnings: Array = []
	var scale := _skeleton_scale(existing if existing != null else holder)
	if not is_equal_approx(scale, 1.0):
		warnings.append("the skeleton is scaled (%.2f): springs and IK assume unit scale" % scale)
	var skeleton_path := ValueCodec.from_node(existing, scene_root) if not created else ValueCodec.from_node(holder, scene_root).path_join(default_name)
	var data := {
		"skeleton_path": skeleton_path,
		"kind": kind,
		"skeleton_created": created,
		"mode": mode,
		"bones_created": spec.size(),
		"bones": spec.map(func(entry): return str((entry as Dictionary).name)),
		"warnings": warnings,
		"undoable": true,
	}
	if not source_path.is_empty():
		data["source_path"] = source_path
		data["note"] = "bone rests mirror the subtree's local transforms"
	else:
		data["note"] = "pose these bones with pose_apply and key them with pose_to_clip, or drive them with ik_setup"
	# Plan without allocating off-tree Nodes: dry commits do not retain/free them.
	if _dry_run:
		return {"data": data}
	var skeleton_node: Node = existing
	if created:
		skeleton_node = Skeleton3D.new() if kind == "3d" else Skeleton2D.new()
		skeleton_node.name = default_name
	var label := "MCP: Rig chain (%d bones)" % spec.size()
	if kind == "3d":
		var skeleton_3d_new: Skeleton3D = skeleton_node
		var by_name := {}
		for index in spec.size():
			by_name[str((spec[index] as Dictionary).name)] = offset + index
		var calls: Array = []
		# New skeleton nodes retain their bones while detached by Undo. Rebuild
		# them on Redo instead of attempting to add the same names again.
		if created: calls.append({"method": "clear_bones", "args": []})
		for index in spec.size():
			var bone: Dictionary = spec[index]
			var rest := _spec_rest_3d(bone)
			var bone_index := offset + index
			calls.append({"method": "add_bone", "args": [str(bone.name)]})
			calls.append({"method": "set_bone_rest", "args": [bone_index, rest]})
			calls.append({"method": "set_bone_pose_position", "args": [bone_index, rest.origin]})
			calls.append({"method": "set_bone_pose_rotation", "args": [bone_index, rest.basis.get_rotation_quaternion()]})
			calls.append({"method": "set_bone_pose_scale", "args": [bone_index, rest.basis.get_scale()]})
		for index in spec.size():
			var parent_name := str((spec[index] as Dictionary).get("parent", ""))
			if not parent_name.is_empty():
				var parent_index: int = by_name[parent_name] if by_name.has(parent_name) \
					else skeleton_3d_new.find_bone(parent_name)
				calls.append({"method": "set_bone_parent", "args": [offset + index, parent_index]})
		var entries: Array = []
		if created:
			entries.append({"parent": holder, "node": skeleton_3d_new, "setup": []})
		entries.append({"parent": skeleton_3d_new, "node": skeleton_3d_new,
			"existing": true, "setup": calls,
			"undo_setup": _skeleton_restore_calls(skeleton_3d_new) if not created else []})
		_commit_node_add_many(label, entries)
	else:
		var entries_2d: Array = []
		if created:
			entries_2d.append({"parent": holder, "node": skeleton_node, "setup": []})
		var bone_nodes := {}
		for index in spec.size():
			var bone_node := Bone2D.new()
			bone_node.set_autocalculate_length_and_angle(false)
			bone_node.name = str((spec[index] as Dictionary).name)
			bone_nodes[str((spec[index] as Dictionary).name)] = bone_node
		for index in spec.size():
			var bone_spec: Dictionary = spec[index]
			var parent_name := str(bone_spec.get("parent", ""))
			var bone_holder: Node = skeleton_node
			if not parent_name.is_empty():
				bone_holder = bone_nodes.get(parent_name)
				if bone_holder == null:
					for bone_index in (skeleton_node as Skeleton2D).get_bone_count():
						var candidate := (skeleton_node as Skeleton2D).get_bone(bone_index)
						if str(candidate.name) == parent_name:
							bone_holder = candidate
							break
			entries_2d.append({"parent": bone_holder, "node": bone_nodes[str(bone_spec.name)],
				"setup": _bone_2d_setup(bone_spec)})
		_commit_node_add_many(label, entries_2d)
	data["skeleton_path"] = ValueCodec.from_node(skeleton_node, scene_root)
	return {"data": data}


## Skeleton3D exposes clear_bones but no remove_bone in Godot 4.7.2. Undo an
## append by reconstructing the original hierarchy in the same index order.
static func _skeleton_restore_calls(skeleton: Skeleton3D) -> Array:
	var calls: Array = [{"method": "clear_bones", "args": []}]
	for index in skeleton.get_bone_count():
		calls.append({"method": "add_bone", "args": [skeleton.get_bone_name(index)]})
	for index in skeleton.get_bone_count():
		calls.append({"method": "set_bone_rest", "args": [index, skeleton.get_bone_rest(index)]})
		calls.append({"method": "set_bone_pose_position", "args": [index,
			skeleton.get_bone_pose_position(index)]})
		calls.append({"method": "set_bone_pose_rotation", "args": [index,
			skeleton.get_bone_pose_rotation(index)]})
		calls.append({"method": "set_bone_pose_scale", "args": [index,
			skeleton.get_bone_pose_scale(index)]})
		calls.append({"method": "set_bone_enabled", "args": [index,
			skeleton.is_bone_enabled(index)]})
		for key in skeleton.get_bone_meta_list(index):
			calls.append({"method": "set_bone_meta", "args": [index, key,
				skeleton.get_bone_meta(index, key)]})
	for index in skeleton.get_bone_count():
		var parent := skeleton.get_bone_parent(index)
		if parent >= 0:
			calls.append({"method": "set_bone_parent", "args": [index, parent]})
	return calls


# ============================================================================
# ik_setup
# ============================================================================

## Attach an IK modifier to a Skeleton3D and point it at a target node. The
## modifier is created inactive unless active=true.
func ik_setup(params: Dictionary) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var undo_ready := _require_undo("ik_setup")
	if not undo_ready.is_empty():
		return undo_ready
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"ik_setup supports Skeleton3D for now: the 2D skeleton modification stack is Experimental in Godot 4.7. Build 2D chains with rig_chain and pose them with pose_apply / pose_to_clip.")
	var kind := str(params.get("kind", "two_bone"))
	if kind == "jacobian":
		return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE,
			"Jacobian IK is disabled: independent Godot 4.7.2 playback stalls 9.8 mm short on a reachable 0.9 m chain, exceeding this toolkit's 0.5% reach tolerance. Use two_bone, ccdik or fabrik for point targets. Re-enable only after native playback meets that tolerance.")
	if not IK_3D_KINDS.has(kind):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid kind '%s'. Valid: %s" % [kind, ", ".join(IK_3D_KINDS.keys())])
	var chain: Array = params.get("chain", [])
	if chain.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"ik_setup needs 'chain': bone names from the chain root to the effector")
	var use_virtual_end := bool(params.get("use_virtual_end", false))
	var scene_root := EditorInterface.get_edited_scene_root()
	var skeleton: Skeleton3D = resolved.node
	var chain_error := _ik_chain_error(skeleton, chain, kind, use_virtual_end)
	if not chain_error.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, chain_error)
	if kind == "spline":
		return _ik_setup_spline(skeleton, scene_root, params, chain)
	var warnings: Array = []
	var scale := _skeleton_scale(skeleton)
	if not is_equal_approx(scale, 1.0):
		warnings.append("the skeleton is scaled (%.2f): IK assumes unit scale" % scale)
	var taken_names := {}
	var target_path := str(params.get("target_path", ""))
	var target: Node3D = null
	if not target_path.is_empty():
		var found := ValueCodec.resolve_scene_path(target_path, scene_root)
		if found == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(target_path, scene_root))
		if not (found is Node3D):
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
				"The IK target must be a Node3D (got %s)" % found.get_class())
		target = found
	var end_index := skeleton.find_bone(str(chain[chain.size() - 1]))
	var pole: Node3D = null
	var pole_path := str(params.get("pole_path", ""))
	if kind == "two_bone" and not pole_path.is_empty():
		var found_pole := ValueCodec.resolve_scene_path(pole_path, scene_root)
		if found_pole == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(pole_path, scene_root))
		if not (found_pole is Node3D):
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
				"The IK pole must be a Node3D (got %s)" % found_pole.get_class())
		pole = found_pole
	var pole_created := false
	var pole_entries: Array = []
	var pole_direction := Vector3.ZERO
	if kind == "two_bone" and pole == null:
		# TwoBoneIK3D requires a pole target: without one it solves nothing.
		# Default it to a point behind the middle joint (Godot's humanoid
		# convention faces +Z), projected perpendicular to the chain.
		var root_index := skeleton.find_bone(str(chain[0]))
		var middle_index := skeleton.find_bone(str(chain[1]))
		var root_pose := skeleton.get_bone_global_rest(root_index)
		var middle_pose := skeleton.get_bone_global_rest(middle_index)
		var end_pose := skeleton.get_bone_global_rest(end_index)
		var chain_dir := end_pose.origin - root_pose.origin
		if chain_dir.length() < 0.001:
			chain_dir = middle_pose.basis.y
		chain_dir = chain_dir.normalized()
		var back := Vector3(0, 0, -1)
		var side := back - chain_dir * back.dot(chain_dir)
		if side.length() < 0.001:
			side = middle_pose.basis.x
		side = side.normalized()
		var pole_position := middle_pose.origin + side * 0.5
		pole_direction = (middle_pose.basis.inverse() * side).normalized()
		var marker := Marker3D.new()
		marker.name = _unique_child_name(scene_root, str(params.get("pole_name", "IKPole")), taken_names)
		allocation.track(marker)
		pole_entries.append({"parent": scene_root, "node": marker,
			"setup": [{"method": "set_global_position", "args": [skeleton.global_transform * pole_position]}]})
		pole = marker
		pole_created = true
	# An ordinary IK effector is the last bone's origin, not its child's
	# origin/virtual tip. Generated targets start at the current authored pose.
	var tip := {"position": skeleton.global_transform * skeleton.get_bone_global_pose(end_index).origin}
	if kind == "two_bone" and use_virtual_end:
		var middle_index := skeleton.find_bone(str(chain[1]))
		var middle_pose := skeleton.get_bone_global_pose(middle_index)
		var middle_rest := skeleton.get_bone_global_rest(middle_index)
		var root_rest := skeleton.get_bone_global_rest(skeleton.find_bone(str(chain[0])))
		var axis := (middle_rest.basis.inverse() * (middle_rest.origin - root_rest.origin)).normalized()
		tip.position = skeleton.global_transform * (middle_pose.origin + middle_pose.basis * axis * float(params.get("end_bone_length", 0.1)))
	var modifier: SkeletonModifier3D = ClassDB.instantiate(IK_3D_KINDS[kind])
	if modifier == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"%s is not available in this Godot build" % IK_3D_KINDS[kind])
	allocation.track(modifier)
	modifier.name = _unique_child_name(skeleton, str(params.get("name", "IK%s" % kind.capitalize())), {})
	var active := bool(params.get("active", false))
	var entries: Array = []
	var target_created := false
	var target_node: Node3D = target
	if target_node == null:
		var marker := Marker3D.new()
		marker.name = _unique_child_name(scene_root, str(params.get("target_name", "IKTarget")), taken_names)
		allocation.track(marker)
		entries.append({"parent": scene_root, "node": marker,
			"setup": [{"method": "set_global_position", "args": [tip.position]}]})
		target_node = marker
		target_created = true
	var setup: Array = [{"property": "active", "value": active}]
	var target_rel := _modifier_target_path(skeleton, modifier, target_node, scene_root)
	setup.append({"method": "set_setting_count", "args": [1]})
	setup.append({"method": "set_root_bone_name", "args": [0, str(chain[0])]})
	if kind == "two_bone":
		setup.append({"method": "set_middle_bone_name", "args": [0, str(chain[1])]})
		if use_virtual_end:
			setup.append({"method": "set_use_virtual_end", "args": [0, true]})
			setup.append({"method": "set_extend_end_bone", "args": [0, true]})
			setup.append({"method": "set_end_bone_length", "args": [0, float(params.get("end_bone_length", 0.1))]})
		else:
			setup.append({"method": "set_end_bone_name", "args": [0, str(chain[2])]})
		if pole != null:
			setup.append({"method": "set_pole_node", "args": [0, _modifier_target_path(skeleton, modifier, pole, scene_root)]})
			if pole_created:
				setup.append({"method": "set_pole_direction", "args": [0, SkeletonModifier3D.SECONDARY_DIRECTION_CUSTOM]})
				setup.append({"method": "set_pole_direction_vector", "args": [0, pole_direction]})
	else:
		setup.append({"method": "set_end_bone_name", "args": [0, str(chain[chain.size() - 1])]})
	setup.append({"method": "set_target_node", "args": [0, target_rel]})
	var setup_error := _setup_calls_error(modifier, setup)
	if not setup_error.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, setup_error)
	# Markers first: the commit runs each entry's setup calls right after adding
	# it, so a pole wired before its Marker3D exists would make Godot warn
	# "Pole node not found" and leave the solver without a bend direction.
	entries.append_array(pole_entries)
	entries.append({"parent": skeleton, "node": modifier, "setup": setup})
	_commit_node_add_many("MCP: IK setup (%s)" % kind, entries)
	if not _dry_run: allocation.transfer_to_history()
	# Failsafe: the settings are readable once the action has run, so confirm the
	# modifier really points at the markers it was given.
	if not _dry_run:
		var wiring := _verify_setting_node(modifier, "get_target_node", [0], target_node)
		if wiring.is_empty() and pole != null:
			wiring = _verify_setting_node(modifier, "get_pole_node", [0], pole)
		if not wiring.is_empty():
			return _undo_and_fail(ErrorCodes.INVALID_PARAMS, wiring)
	var data := {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"ik_kind": kind,
		"modifier_class": IK_3D_KINDS[kind],
		"modifier_path": _planned_modifier_path(modifier, skeleton, scene_root),
		"target_path": _planned_modifier_path(target_node, scene_root, scene_root),
		"target_created": target_created,
		"chain": chain,
		"pole_path": "" if pole == null else _planned_modifier_path(pole, scene_root, scene_root),
		"pole_created": pole_created,
		"active": active,
		"warnings": warnings,
		"undoable": true,
	}
	if not active:
		data["active_note"] = "inactive: an active IK modifier also drives the skeleton while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


## ik_setup's chain contract: unique bone names that form the chain the solver
## will actually use. `two_bone` needs exactly three bones (or two with a
## virtual end) and each must be the direct parent of the next; the chain
## solvers take a root and an end and let Godot derive the joints between them,
## so those only have to be ancestor-ordered. "" means the chain is usable.
func _ik_chain_error(skeleton: Skeleton3D, chain: Array, kind: String, use_virtual_end: bool) -> String:
	var names: Array = []
	for bone_name in chain:
		var bone_str := str(bone_name)
		if names.has(bone_str):
			return "the chain repeats the bone '%s'" % bone_str
		if skeleton.find_bone(bone_str) < 0:
			return "bone '%s' not found on %s" % [bone_str, skeleton.get_path()]
		names.append(bone_str)
	if kind == "two_bone":
		var wanted := 2 if use_virtual_end else 3
		if names.size() != wanted:
			return ("two_bone IK needs exactly three bones [root, middle, end] (or two with "
				+ "use_virtual_end=true), got %d" % names.size())
		if not _is_bone_parent(skeleton, names[0], names[1]):
			return "'%s' is not the parent of '%s' - give the chain root to end" % [names[0], names[1]]
		if not use_virtual_end and not _is_bone_parent(skeleton, names[1], names[2]):
			return "'%s' is not the parent of '%s' - give the chain root to end" % [names[1], names[2]]
		return ""
	if names.size() < 2:
		return "%s IK needs a chain with at least a root and an end bone" % kind
	# Walk up from the end bone: the root has to be somewhere on its parent path.
	var root_str := str(names[0])
	var cursor := skeleton.find_bone(str(names[names.size() - 1]))
	while cursor >= 0 and skeleton.get_bone_name(cursor) != root_str:
		cursor = skeleton.get_bone_parent(cursor)
	if cursor < 0:
		return "'%s' is not a descendant of '%s' - give the chain root to end" % [str(names[names.size() - 1]), root_str]
	return ""


static func _is_bone_parent(skeleton: Skeleton3D, parent_name: String, child_name: String) -> bool:
	var child := skeleton.find_bone(child_name)
	return child >= 0 and skeleton.get_bone_parent(child) == skeleton.find_bone(parent_name)


## SplineIK3D is a ChainIK3D that follows a Path3D: its class chain
## (SplineIK3D -> ChainIK3D -> IKModifier3D) has no `set_target_node` at all, so
## the marker target the other solvers use would leave it unconfigured. It gets
## a path instead - the caller's `target_path`, or a straight two-point path
## created at the end bone so the modifier can solve straight away.
func _ik_setup_spline(skeleton: Skeleton3D, scene_root: Node, params: Dictionary, chain: Array) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var warnings: Array = []
	var scale := _skeleton_scale(skeleton)
	if not is_equal_approx(scale, 1.0):
		warnings.append("the skeleton is scaled (%.2f): IK assumes unit scale" % scale)
	var taken_names := {}
	var entries: Array = []
	var path_node: Path3D = null
	var path_created := false
	var path_ref := str(params.get("target_path", ""))
	if not path_ref.is_empty():
		var found := ValueCodec.resolve_scene_path(path_ref, scene_root)
		if found == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(path_ref, scene_root))
		if not (found is Path3D):
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
				"spline IK follows a Path3D, not a %s - point target_path at a Path3D with a Curve3D" % found.get_class())
		# A path with no curve is a path the solver cannot follow, so refuse it
		# before anything is added to the scene.
		if (found as Path3D).curve == null or (found as Path3D).curve.point_count < 1:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The Path3D '%s' has no curve points, so SplineIK3D would have nothing to follow - add points to its Curve3D first" % str(found.name))
		path_node = found
	if path_node == null:
		var tip := _bone_tip_3d(skeleton, skeleton.find_bone(str(chain[chain.size() - 1])))
		if tip.get("warning") != null:
			warnings.append(str(tip.warning))
		var root_pose: Transform3D = skeleton.get_bone_global_rest(skeleton.find_bone(str(chain[0])))
		var span: float = (tip.position - skeleton.global_transform * root_pose.origin).length()
		if span < 0.001:
			span = 0.1
		var curve := Curve3D.new()
		curve.add_point(Vector3.ZERO)
		curve.add_point(skeleton.global_transform.basis.z.normalized() * span)
		var created := Path3D.new()
		allocation.track(created)
		created.curve = curve
		created.name = _unique_child_name(scene_root, str(params.get("path_name", "IKPath")), taken_names)
		entries.append({"parent": scene_root, "node": created,
			"setup": [{"method": "set_global_position", "args": [tip.position]}]})
		path_node = created
		path_created = true
		warnings.append("created a straight path at the end bone - author a Curve3D on %s to steer the chain" % created.name)
	var modifier: SkeletonModifier3D = ClassDB.instantiate(IK_3D_KINDS["spline"])
	if modifier == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "SplineIK3D is not available in this Godot build")
	allocation.track(modifier)
	modifier.name = _unique_child_name(skeleton, str(params.get("name", "IKSpline")), {})
	var active := bool(params.get("active", false))
	var setup: Array = [
		{"property": "active", "value": active},
		{"method": "set_setting_count", "args": [1]},
		{"method": "set_root_bone_name", "args": [0, str(chain[0])]},
		{"method": "set_end_bone_name", "args": [0, str(chain[chain.size() - 1])]},
		{"method": "set_path_3d", "args": [0, _modifier_target_path(skeleton, modifier, path_node, scene_root)]},
	]
	var setup_error := _setup_calls_error(modifier, setup)
	if not setup_error.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, setup_error)
	entries.append({"parent": skeleton, "node": modifier, "setup": setup})
	_commit_node_add_many("MCP: IK setup (spline)", entries)
	if not _dry_run: allocation.transfer_to_history()
	# Failsafe: a spline solver needs both a path it can resolve and a curve with
	# something in it, so confirm both instead of reporting an inert modifier.
	if not _dry_run:
		var wiring := _verify_setting_node(modifier, "get_path_3d", [0], path_node)
		if not wiring.is_empty():
			return _undo_and_fail(ErrorCodes.INVALID_PARAMS, wiring)
		if (path_node as Path3D).curve == null or (path_node as Path3D).curve.point_count < 1:
			return _undo_and_fail(ErrorCodes.INVALID_PARAMS,
				"The path '%s' has no curve points, so the spline solver has nothing to follow"
					% str(path_node.name))
	var data := {
		"skeleton_path": str(skeleton.get_path()),
		"kind": "3d",
		"ik_kind": "spline",
		"modifier_class": IK_3D_KINDS["spline"],
		"modifier_path": _planned_modifier_path(modifier, skeleton, scene_root),
		"path_path": _planned_modifier_path(path_node, scene_root, scene_root),
		"path_created": path_created,
		"target_path": "",
		"target_created": false,
		"chain": chain,
		"pole_path": "",
		"pole_created": false,
		"active": active,
		"warnings": warnings,
		"undoable": true,
		"spline_note": "spline IK solves against a Path3D (target_path), not a marker target - SplineIK3D has no target setting",
	}
	if not active:
		data["active_note"] = "inactive: an active IK modifier also drives the skeleton while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


# ============================================================================
# spring_setup
# ============================================================================

## Attach a SpringBoneSimulator3D to a Skeleton3D, one spring setting per entry
## in `springs`. Created inactive unless active=true.
func spring_setup(params: Dictionary) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var undo_ready := _require_undo("spring_setup")
	if not undo_ready.is_empty():
		return undo_ready
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"spring_setup supports Skeleton3D (SpringBoneSimulator3D); 2D jiggle bones live on the Experimental SkeletonModificationStack2D and are not supported yet")
	var springs: Array = params.get("springs", [])
	if springs.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"spring_setup needs 'springs': [{root_bone, end_bone?, stiffness?, drag?, gravity?, radius?, rotation_axis?, collisions?}]")
	var scene_root := EditorInterface.get_edited_scene_root()
	var skeleton: Skeleton3D = resolved.node
	var warnings: Array = []
	var scale := _skeleton_scale(skeleton)
	if not is_equal_approx(scale, 1.0):
		warnings.append("the skeleton is scaled (%.2f): spring bones assume unit scale and may misbehave" % scale)
	var planned: Array = []
	for index in springs.size():
		if not (springs[index] is Dictionary):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "springs[%d] must be an object" % index)
		var spring: Dictionary = springs[index]
		var root_name := str(spring.get("root_bone", ""))
		if root_name.is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "springs[%d] needs 'root_bone'" % index)
		var root_index := skeleton.find_bone(root_name)
		if root_index < 0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"springs[%d]: bone '%s' not found" % [index, root_name])
		var end_name := str(spring.get("end_bone", ""))
		if end_name.is_empty():
			end_name = _last_descendant(skeleton, root_index)
			warnings.append("springs[%d]: no end_bone, using the leaf '%s'" % [index, end_name])
		elif skeleton.find_bone(end_name) < 0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"springs[%d]: end bone '%s' not found" % [index, end_name])
		var end_index := skeleton.find_bone(end_name)
		var on_chain := end_index == root_index
		var ancestor := skeleton.get_bone_parent(end_index)
		while ancestor >= 0 and not on_chain:
			if ancestor == root_index:
				on_chain = true
				break
			ancestor = skeleton.get_bone_parent(ancestor)
		if not on_chain:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"springs[%d]: end bone '%s' must be the root bone or its descendant" % [index, end_name])
		if end_index == root_index:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"springs[%d]: root and end resolve to the same leaf bone '%s'; this toolkit requires a two-bone chain because a single-bone spring did not move in Godot 4.7.2 playback. Add a child bone and pass it as end_bone."
					% [index, root_name])
		if spring.has("rotation_axis"):
			var axis := _rotation_axis(str(spring.rotation_axis))
			if axis < 0:
				return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
					"springs[%d]: invalid rotation_axis '%s'. Valid: x, y, z, all, custom" % [index, str(spring.rotation_axis)])
		if spring.has("center_from"):
			var center := _spring_center_from(str(spring.center_from))
			if center < 0:
				return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
					"springs[%d]: invalid center_from '%s'. Valid: world_origin, node, bone" % [index, str(spring.center_from)])
			if center == SpringBoneSimulator3D.CENTER_FROM_NODE and not spring.has("center_node"):
				return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM, "springs[%d]: center_from=node needs center_node" % index)
			if center == SpringBoneSimulator3D.CENTER_FROM_BONE and not spring.has("center_bone"):
				return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM, "springs[%d]: center_from=bone needs center_bone" % index)
		if spring.has("center_bone") and skeleton.find_bone(str(spring.center_bone)) < 0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "springs[%d]: center_bone '%s' not found" % [index, str(spring.center_bone)])
		for field in ["collisions", "exclude_collisions"]:
			if spring.has(field) and not spring[field] is Array:
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "springs[%d].%s must be an array" % [index, field])
		if _spring_center_from(str(spring.get("center_from", "world_origin"))) != SpringBoneSimulator3D.CENTER_FROM_WORLD_ORIGIN and not (spring.get("collisions", []) as Array).is_empty():
			return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE,
				"springs[%d]: node/bone centers with collisions are disabled: native Godot 4.7.2 contact penetrates by up to 8 cm on rotated rigs. Use center_from=world_origin for collisions, or omit collisions for relative-center simulation." % index)
		var collisions: Array = []
		for path in spring.get("collisions", []):
			var collider := ValueCodec.resolve_scene_path(str(path), scene_root)
			if collider == null:
				return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
					"springs[%d]: collision %s" % [index, ValueCodec.format_node_error(str(path), scene_root)])
			collisions.append({"node": collider, "path": _spring_path_to(skeleton, collider)})
		var exclude: Array = []
		for path in spring.get("exclude_collisions", []):
			var excluded := ValueCodec.resolve_scene_path(str(path), scene_root)
			if excluded == null:
				return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
					"springs[%d]: exclude collision %s" % [index, ValueCodec.format_node_error(str(path), scene_root)])
			exclude.append({"node": excluded, "path": _spring_path_to(skeleton, excluded)})
		var center_node: Node
		if spring.has("center_node"):
			center_node = ValueCodec.resolve_scene_path(str(spring.center_node), scene_root)
			if center_node == null:
				return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
					"springs[%d]: center node %s" % [index, ValueCodec.format_node_error(str(spring.center_node), scene_root)])
			if not center_node is Node3D:
				return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "springs[%d]: center_node must be a Node3D (got %s)" % [index, center_node.get_class()])
		planned.append({
			"spec": spring, "root": root_name, "end": end_name,
			"collisions": collisions, "exclude": exclude, "center_node": center_node,
		})
	var collider_moves: Array = []
	var seen_colliders := {}
	for entry: Dictionary in planned:
		for kind_key in ["collisions", "exclude"]:
			for collision: Dictionary in entry.get(kind_key, []):
				var collider: Node = collision.node
				if not collider is SpringBoneCollision3D:
					return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "Collision '%s' must be a SpringBoneCollision3D" % collider.name)
				var ancestor: Node = collider
				while ancestor != null and ancestor != scene_root:
					if not ancestor.scene_file_path.is_empty():
						return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
							"Collision '%s' lives inside an instanced scene; move it into the edited scene first" % collider.name)
					ancestor = ancestor.get_parent()
				if not seen_colliders.has(collider.get_instance_id()):
					seen_colliders[collider.get_instance_id()] = true
					collider_moves.append({"node": collider, "parent": collider.get_parent(), "transform": collider.transform})
	var active := bool(params.get("active", false))
	var simulator := SpringBoneSimulator3D.new()
	allocation.track(simulator)
	simulator.name = _unique_child_name(skeleton, str(params.get("name", "SpringBones")), {})
	var collision_names := {}
	var taken_names := {}
	for move in collider_moves:
		move.old_name = str(move.node.name)
		move.new_name = _unique_child_name(simulator, move.old_name, taken_names)
		# Preserve unique engine-generated names without assigning them again:
		# Godot sanitizes '@' on assignment, making exact Undo impossible.
		if move.new_name != move.old_name and move.old_name.validate_node_name() != move.old_name:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"Collisions share the generated name '%s'. Give them distinct editor names before setup." % move.old_name)
		collision_names[move.node.get_instance_id()] = move.new_name
	var setup: Array = [{"property": "active", "value": active}]
	setup.append({"method": "set_setting_count", "args": [planned.size()]})
	if params.has("mutable_bone_axes"):
		setup.append({"method": "set_mutable_bone_axes", "args": [bool(params.mutable_bone_axes)]})
	var collision_setup: Array = []
	for index in planned.size():
		var entry: Dictionary = planned[index]
		var spec: Dictionary = entry.spec
		setup.append({"method": "set_root_bone_name", "args": [index, str(entry.root)]})
		setup.append({"method": "set_end_bone_name", "args": [index, str(entry.end)]})
		if spec.has("stiffness"):
			setup.append({"method": "set_stiffness", "args": [index, float(spec.stiffness)]})
		if spec.has("drag"):
			setup.append({"method": "set_drag", "args": [index, float(spec.drag)]})
		if spec.has("gravity"):
			setup.append({"method": "set_gravity", "args": [index, float(spec.gravity)]})
		if spec.has("radius"):
			setup.append({"method": "set_radius", "args": [index, float(spec.radius)]})
		if spec.has("rotation_axis"):
			setup.append({"method": "set_rotation_axis", "args": [index, _rotation_axis(str(spec.rotation_axis))]})
		if spec.has("rotation_axis_vector"):
			setup.append({"method": "set_rotation_axis_vector", "args": [index, _spec_vector3(spec.rotation_axis_vector, Vector3.UP)]})
		if spec.has("gravity_direction"):
			setup.append({"method": "set_gravity_direction", "args": [index, _spec_vector3(spec.gravity_direction, Vector3.DOWN)]})
		if spec.has("center_from"):
			setup.append({"method": "set_center_from", "args": [index, _spring_center_from(str(spec.center_from))]})
		if spec.has("center_bone"):
			setup.append({"method": "set_center_bone_name", "args": [index, str(spec.center_bone)]})
		if spec.has("center_node"):
			setup.append({"method": "set_center_node",
				"args": [index, NodePath(_spring_path_to(skeleton, entry.center_node))]})
		if spec.has("enable_all_child_collisions"):
			setup.append({"method": "set_enable_all_child_collisions", "args": [index, bool(spec.enable_all_child_collisions)]})
		if not entry.collisions.is_empty():
			collision_setup.append({"method": "set_collision_count", "args": [index, (entry.collisions as Array).size()]})
			for collision_index in (entry.collisions as Array).size():
				collision_setup.append({"method": "set_collision_path",
					"args": [index, collision_index, NodePath(collision_names[entry.collisions[collision_index].node.get_instance_id()])]})
		if not entry.exclude.is_empty():
			collision_setup.append({"method": "set_exclude_collision_count", "args": [index, (entry.exclude as Array).size()]})
			for collision_index in (entry.exclude as Array).size():
				collision_setup.append({"method": "set_exclude_collision_path",
					"args": [index, collision_index, NodePath(collision_names[entry.exclude[collision_index].node.get_instance_id()])]})
	var modifier_path := str(ValueCodec.from_node(skeleton, scene_root)).path_join(str(simulator.name))
	var moved_collisions: Array = []
	for move in collider_moves: moved_collisions.append(modifier_path.path_join(move.new_name))
	if not _dry_run:
		_create_scene_pinned_action("MCP: Spring bones (%d)" % planned.size())
		var undo := ToolContext.undo_redo
		for level in _instance_levels(skeleton):
			undo.add_do_method(level.parent, "set_editable_instance", level.instance, true)
			undo.add_undo_method(level.parent, "set_editable_instance", level.instance, false)
		undo.add_do_method(skeleton, "add_child", simulator, true)
		undo.add_do_property(simulator, "owner", scene_root)
		undo.add_do_reference(simulator)
		for call in setup:
			if call.has("property"): undo.add_do_property(simulator, call.property, call.value)
			else: _add_do_call(undo, simulator, call.method, call.get("args", []))
		# Godot validates collision paths immediately. Move first, wire afterward.
		for move in collider_moves:
			undo.add_do_method(move.node, "reparent", simulator, true)
			if move.new_name != move.old_name: undo.add_do_property(move.node, "name", move.new_name)
			undo.add_undo_method(move.node, "reparent", move.parent, false)
			undo.add_undo_property(move.node, "transform", move.transform)
			if move.new_name != move.old_name: undo.add_undo_property(move.node, "name", move.old_name)
		for call in collision_setup: _add_do_call(undo, simulator, call.method, call.args)
		# Redo reuses the history-held node. Drop its old simulation momentum
		# after reattachment/settings/colliders, relative to the current pose.
		undo.add_do_method(simulator, "reset")
		undo.add_undo_method(skeleton, "remove_child", simulator)
		undo.commit_action()
		allocation.transfer_to_history()
		moved_collisions.clear()
		for move in collider_moves: moved_collisions.append(ValueCodec.from_node(move.node, scene_root))
	var data := {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"modifier_class": "SpringBoneSimulator3D",
		"modifier_path": modifier_path if _dry_run else ValueCodec.from_node(simulator, scene_root),
		"spring_count": planned.size(),
		"springs": planned.map(func(entry): return {"root_bone": str(entry.root), "end_bone": str(entry.end)}),
		"collisions_moved": moved_collisions,
		"active": active,
		"warnings": warnings,
		"undoable": true,
	}
	if not moved_collisions.is_empty():
		data["collisions_note"] = "Godot only reads a collision that is a child of the simulator, so %d node(s) were moved under it (one undo puts them back)" % moved_collisions.size()
	if not active:
		data["active_note"] = "inactive: an active spring simulator also drives the skeleton while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


# ============================================================================
# look_at_setup
# ============================================================================

## Attach a LookAtModifier3D to a Skeleton3D so one bone tracks a target node.
func look_at_setup(params: Dictionary) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var undo_ready := _require_undo("look_at_setup")
	if not undo_ready.is_empty():
		return undo_ready
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"look_at_setup supports Skeleton3D (LookAtModifier3D); the 2D look-at modification lives on the Experimental SkeletonModificationStack2D and is not supported yet")
	var bone_name := str(params.get("bone", ""))
	if bone_name.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"look_at_setup needs 'bone': the bone that should track the target")
	var scene_root := EditorInterface.get_edited_scene_root()
	var skeleton: Skeleton3D = resolved.node
	var bone_index := skeleton.find_bone(bone_name)
	if bone_index < 0:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Bone '%s' not found on %s" % [bone_name, resolved.path])
	var forward_spec := str(params.get("forward_axis", "+z"))
	var forward := _bone_axis(forward_spec)
	if forward < 0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid forward_axis '%s'. Valid: +x, -x, +y, -y, +z, -z" % forward_spec)
	var warnings: Array = []
	var scale := _skeleton_scale(skeleton)
	if not is_equal_approx(scale, 1.0):
		warnings.append("the skeleton is scaled (%.2f): look-at assumes unit scale" % scale)
	var target_path := str(params.get("target_path", ""))
	var target: Node3D = null
	if not target_path.is_empty():
		var found := ValueCodec.resolve_scene_path(target_path, scene_root)
		if found == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(target_path, scene_root))
		if not (found is Node3D):
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
				"The look-at target must be a Node3D (got %s)" % found.get_class())
		target = found
	# Validate settings that need no new nodes before allocating the modifier
	# or generated target. The allocation scope still covers engine API refusals.
	var origin_setup: Array = []
	if params.has("origin_from"):
		var origin_from := _look_at_origin_from(str(params.origin_from))
		if origin_from < 0:
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
				"Invalid origin_from '%s'. Valid: self, bone, external_node" % str(params.origin_from))
		origin_setup.append({"method": "set_origin_from", "args": [origin_from]})
	if params.has("origin_bone"):
		var origin_bone := str(params.origin_bone)
		if skeleton.find_bone(origin_bone) < 0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"origin_bone '%s' not found on %s" % [origin_bone, resolved.path])
		origin_setup.append({"method": "set_origin_bone_name", "args": [origin_bone]})
	var origin_node: Node = null
	if params.has("origin_node"):
		origin_node = ValueCodec.resolve_scene_path(str(params.origin_node), scene_root)
		if origin_node == null:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
				"origin_node %s" % ValueCodec.format_node_error(str(params.origin_node), scene_root))
		if not origin_node is Node3D:
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "origin_node must be a Node3D (got %s)" % origin_node.get_class())
	if params.has("primary_axis"):
		var primary := _vector_axis(str(params.primary_axis))
		if primary < 0:
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
				"Invalid primary_axis '%s'. Valid: x, y, z" % str(params.primary_axis))
		origin_setup.append({"method": "set_primary_rotation_axis", "args": [primary]})
	var primary_spec := str(params.get("primary_axis", "y"))
	if forward_spec.right(1) == primary_spec:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "primary_axis must differ from forward_axis so look-at can rotate toward its target")
	var bone_pose := skeleton.get_bone_global_pose(bone_index)
	var ahead := bone_pose.basis * _bone_axis_vector(forward) * 1.0
	var target_created := false
	var entries: Array = []
	var target_node: Node3D = target
	if target_node == null:
		var marker := Marker3D.new()
		# A second look-at asking for the same marker name used to get renamed by
		# Godot on add ("LookAtTarget2") while the modifier's target_node still
		# pointed at "LookAtTarget" - so the second look-at drove the FIRST
		# target. The modifier and the marker are wired by name, so the name has to
		# be unique up front, like the IK markers already are.
		var taken_names := {}
		marker.name = _unique_child_name(scene_root, str(params.get("target_name", "LookAtTarget")), taken_names)
		allocation.track(marker)
		entries.append({"parent": scene_root, "node": marker,
			"setup": [{"method": "set_global_position", "args": [skeleton.global_transform * (bone_pose.origin + ahead)]}]})
		target_node = marker
		target_created = true
	var active := bool(params.get("active", false))
	var modifier := LookAtModifier3D.new()
	allocation.track(modifier)
	modifier.name = _unique_child_name(skeleton, str(params.get("name", "LookAt")), {})
	var target_rel := _modifier_target_path(skeleton, modifier, target_node, scene_root)
	var setup: Array = [
		{"property": "active", "value": active},
		{"method": "set_bone_name", "args": [bone_name]},
		{"method": "set_target_node", "args": [target_rel]},
		{"method": "set_forward_axis", "args": [forward]},
	]
	setup.append_array(origin_setup)
	if origin_node != null:
		setup.append({"method": "set_origin_external_node", "args": [_modifier_target_path(skeleton, modifier, origin_node, scene_root)]})
	if params.has("origin_offset"):
		setup.append({"method": "set_origin_offset", "args": [_spec_vector3(params.origin_offset)]})
	if params.has("origin_safe_margin"):
		setup.append({"method": "set_origin_safe_margin", "args": [float(params.origin_safe_margin)]})
	if bool(params.get("use_angle_limitation", false)):
		setup.append({"method": "set_use_angle_limitation", "args": [true]})
		# Godot documents these limits in radians; the op advertises degrees (the
		# unit an author thinks in), so the value is converted here rather than
		# forwarded - 45 degrees used to reach the modifier as 45 radians.
		if params.has("primary_limit_angle"):
			setup.append({"method": "set_primary_limit_angle",
				"args": [deg_to_rad(float(params.primary_limit_angle))]})
		if params.has("secondary_limit_angle"):
			setup.append({"method": "set_secondary_limit_angle",
				"args": [deg_to_rad(float(params.secondary_limit_angle))]})
	setup.append({"method": "set_use_secondary_rotation", "args": [bool(params.get("use_secondary_rotation", false))]})
	if bool(params.get("relative", false)):
		setup.append({"method": "set_relative", "args": [true]})
	if params.has("duration"):
		setup.append({"method": "set_duration", "args": [float(params.duration)]})
	var setup_error := _setup_calls_error(modifier, setup)
	if not setup_error.is_empty(): return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, setup_error)
	entries.append({"parent": skeleton, "node": modifier, "setup": setup})
	_commit_node_add_many("MCP: Look-at setup", entries)
	if not _dry_run: allocation.transfer_to_history()
	if not _dry_run:
		var wiring := _verify_setting_node(modifier, "get_target_node", [], target_node)
		if wiring.is_empty() and origin_node != null:
			wiring = _verify_setting_node(modifier, "get_origin_external_node", [], origin_node)
		if not wiring.is_empty(): return _undo_and_fail(ErrorCodes.INVALID_PARAMS, wiring)
	var data := {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"modifier_class": "LookAtModifier3D",
		"modifier_path": _planned_modifier_path(modifier, skeleton, scene_root),
		"bone": bone_name,
		"forward_axis": forward_spec,
		"target_path": _planned_modifier_path(target_node, scene_root, scene_root),
		"target_created": target_created,
		"active": active,
		"warnings": warnings,
		"undoable": true,
	}
	if not active:
		data["active_note"] = "inactive: an active look-at modifier also drives the skeleton while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


# ============================================================================
# retarget_setup
# ============================================================================

## Attach a RetargetModifier3D under a source Skeleton3D so a child target
## skeleton follows its poses in model space (different rests are fine).
# ============================================================================
# twist_setup
# ============================================================================

## Attach a BoneTwistDisperser3D to a Skeleton3D so a twist applied to one bone
## is spread over the bones above it. The root/end default to the detected
## (or explicit) spine chain, and the joint amounts default to the same
## distribution the motion recipes use, so the modifier and the clips agree.
func twist_setup(params: Dictionary, ctx = null) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var undo_ready := _require_undo("twist_setup")
	if not undo_ready.is_empty():
		return undo_ready
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"twist_setup supports Skeleton3D (BoneTwistDisperser3D)")
	var scene_root := EditorInterface.get_edited_scene_root()
	var skeleton: Skeleton3D = resolved.node
	var spec = params.get("disperse", {})
	if not (spec is Dictionary):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "'disperse' must be an object")
	var spec_dict: Dictionary = spec
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var chain := _torso_chain(params, skeleton, roles)
	if chain.has("error"):
		return chain
	var chain_bones: Array = chain.chain
	if chain_bones.size() < 2:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"twist_setup needs at least two torso bones; pass 'spine_chain': [hips, spine, chest]")
	var root_name := str(spec_dict.get("root_bone", ""))
	if root_name.is_empty():
		root_name = str(chain_bones[0])
	if skeleton.find_bone(root_name) < 0:
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
			"disperse.root_bone '%s' is not on this skeleton" % root_name)
	var end_name := str(spec_dict.get("end_bone", ""))
	if end_name.is_empty():
		end_name = str(chain_bones[chain_bones.size() - 1])
	if skeleton.find_bone(end_name) < 0:
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
			"disperse.end_bone '%s' is not on this skeleton" % end_name)
	# The joint list the modifier exposes is root -> end inclusive. Godot only
	# builds it once the modifier has been in the tree for a frame, and the
	# per-joint amounts are index-based, so `joints` is not accepted here: the
	# even/weighted modes do the distributing, and the Inspector owns custom.
	var joint_bones := _twist_joint_bones(skeleton, root_name, end_name)
	if joint_bones.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"disperse.end_bone '%s' is not a descendant of root_bone '%s'" % [end_name, root_name])
	var mode_name := str(spec_dict.get("mode", "weighted"))
	if spec_dict.has("joints"):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Godot builds a disperser's per-joint list at runtime, so twist_setup distributes for you: use disperse.mode even|weighted (or set custom amounts in the modifier's Inspector). Mode: %s, joints: %s" % [mode_name, ", ".join(joint_bones)])
	var mode := -1
	match mode_name:
		"even":
			mode = BoneTwistDisperser3D.DISPERSE_MODE_EVEN
		"weighted":
			mode = BoneTwistDisperser3D.DISPERSE_MODE_WEIGHTED
		"custom":
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"disperse.mode=custom needs per-joint amounts, which Godot builds at runtime - set them in the modifier's Inspector, or use even|weighted. Joints here: %s" % ", ".join(joint_bones))
		_:
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
				"Unknown disperse.mode '%s'. Valid: even, weighted" % mode_name)
	var active := bool(params.get("active", false))
	var twist_from_rest := bool(spec_dict.get("twist_from_rest", true))
	if not twist_from_rest and not spec_dict.has("twist_from"):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"disperse.twist_from_rest=false needs disperse.twist_from: the quaternion the chain is measured against, otherwise Godot measures against identity and the disperser does nothing useful. Read one from pose_save on the reference pose, or drop twist_from_rest.")
	var setup: Array = [
		{"property": "active", "value": active},
		{"method": "set_setting_count", "args": [1]},
		{"method": "set_root_bone_name", "args": [0, root_name]},
		{"method": "set_end_bone_name", "args": [0, end_name]},
		{"method": "set_disperse_mode", "args": [0, mode]},
	]
	if spec_dict.has("weight_position"):
		if mode != BoneTwistDisperser3D.DISPERSE_MODE_WEIGHTED:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"disperse.weight_position only applies to mode=weighted (this is mode=%s)" % mode_name)
		setup.append({"method": "set_weight_position", "args": [0, clampf(float(spec_dict.weight_position), 0.0, 1.0)]})
	if spec_dict.has("damping"):
		# Damping curves are read in custom mode only; accepting it elsewhere
		# would queue a resource Godot never looks at.
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"disperse.damping only applies to mode=custom, and custom amounts are built by Godot at runtime - drop damping, or set the damping curve in the modifier's Inspector")
	if twist_from_rest:
		setup.append({"method": "set_twist_from_rest", "args": [0, true]})
	else:
		var reference: Dictionary = SpecJson.decode_value(spec_dict.twist_from)
		if reference.has("error"):
			return reference
		if not (reference.ok is Quaternion):
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
				"disperse.twist_from must be a quaternion value ({kind: quaternion, x, y, z, w})")
		if not (reference.ok as Quaternion).is_normalized():
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "disperse.twist_from must be a normalized rotation quaternion")
		setup.append({"method": "set_twist_from_rest", "args": [0, false]})
		setup.append({"method": "set_twist_from", "args": [0, reference.ok]})
	# A two-bone range has no joint between the ends, so there is nothing to
	# distribute across: extend past the end bone instead, which is what
	# extend_end_bone is for. Three or more joints distribute as asked.
	var extend_end := bool(spec_dict.get("extend_end_bone", joint_bones.size() < 3))
	setup.append({"method": "set_extend_end_bone", "args": [0, extend_end]})
	var reference_name := end_name if extend_end else skeleton.get_bone_name(
		skeleton.get_bone_parent(skeleton.find_bone(end_name)))
	var warnings: Array = []
	if joint_bones.size() < 3:
		warnings.append("the range %s -> %s has %d joint(s), so the twist is applied whole rather than shared; pass a longer disperse.root_bone/end_bone pair to share it"
			% [root_name, end_name, joint_bones.size()])
	if params.has("mutable_bone_axes"):
		setup.append({"method": "set_mutable_bone_axes", "args": [bool(params.mutable_bone_axes)]})
	if params.has("influence"):
		setup.append({"property": "influence", "value": clampf(float(params.influence), 0.0, 1.0)})
	var disperser := BoneTwistDisperser3D.new()
	allocation.track(disperser)
	disperser.name = _unique_child_name(skeleton, str(params.get("name", "TwistDisperser")), {})
	var setup_error := _setup_calls_error(disperser, setup)
	if not setup_error.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, setup_error)
	_commit_node_add("MCP: Twist disperser", skeleton, disperser, setup)
	if not _dry_run: allocation.transfer_to_history()
	var data := {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"modifier_class": "BoneTwistDisperser3D",
		"modifier_path": _planned_modifier_path(disperser, skeleton, scene_root),
		"root_bone": root_name,
		"end_bone": end_name,
		"reference_bone": reference_name,
		"mode": mode_name,
		"joint_bones": joint_bones,
		"joint_bones_predicted": true,
		"extend_end_bone": extend_end,
		"chain": chain_bones,
		"active": active,
		"warnings": warnings,
		"undoable": true,
		"note": "the modifier disperses root -> end inclusive (%s); twist is read from reference bone '%s' (the end's parent unless extend_end_bone=true). Godot builds the joint list on the next frame; read it with rig_get's twist_settings" % [", ".join(joint_bones), reference_name],
	}
	if not active:
		data["active_note"] = "inactive: an active disperser also rewrites the twist while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


## True when at least one bone the profile names exists on the target: a profile
## whose bones are all missing would leave the modifier driving nothing.
static func _profile_bones_resolve(profile: SkeletonProfile, target: Skeleton3D) -> bool:
	for index in profile.get_bone_size():
		if target.find_bone(str(profile.get_bone_name(index))) >= 0:
			return true
	return false


## A `NodePath` to `node` as the SpringBoneSimulator3D - a child of the
## skeleton - will read it. Godot resolves `center_node` and the collision paths
## from the simulator, so a path measured from the skeleton points one level off
## (and silently resolves to the wrong node, or to nothing).
static func _spring_path_to(skeleton: Skeleton3D, node: Node) -> String:
	var from_skeleton := str(skeleton.get_path_to(node))
	if from_skeleton == ".":
		return ".."
	if from_skeleton.is_empty():
		return ""
	return "../" + from_skeleton


## The bones a disperser will expose as joints: the root, everything between it
## and the end, and the end, in that order. Empty when the end is not below the
## root.
func _twist_joint_bones(skeleton: Skeleton3D, root_name: String, end_name: String) -> Array:
	var root_index := skeleton.find_bone(root_name)
	var end_index := skeleton.find_bone(end_name)
	if root_index < 0 or end_index < 0:
		return []
	var bones: Array = []
	var current := end_index
	while current >= 0:
		bones.push_front(str(skeleton.get_bone_name(current)))
		if current == root_index:
			break
		current = skeleton.get_bone_parent(current)
	return bones if not bones.is_empty() and str(bones[0]) == root_name else []


## A damping curve from one 0-1 number: flat 1.0 at 1, easing to 0.4 at 0.
func _damping_curve(amount: float) -> Curve:
	var curve := Curve.new()
	var value := clampf(amount, 0.0, 1.0)
	curve.add_point(Vector2(0.0, lerpf(0.4, 1.0, value)))
	curve.add_point(Vector2(1.0, 1.0))
	return curve


func retarget_setup(params: Dictionary) -> Dictionary:
	var allocation := ModifierAllocation.new()
	var undo_ready := _require_undo("retarget_setup")
	if not undo_ready.is_empty():
		return undo_ready
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"retarget_setup supports Skeleton3D (RetargetModifier3D)")
	var scene_root := EditorInterface.get_edited_scene_root()
	var source: Skeleton3D = resolved.node
	var target_path := str(params.get("target_path", ""))
	if target_path.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"retarget_setup needs 'target_path': the Skeleton3D that receives the poses")
	var found := ValueCodec.resolve_scene_path(target_path, scene_root)
	if found == null:
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, ValueCodec.format_node_error(target_path, scene_root))
	if not (found is Skeleton3D):
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE,
			"The retarget target must be a Skeleton3D (got %s)" % found.get_class())
	var target: Skeleton3D = found
	if target == source:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The target skeleton cannot be the source skeleton")
	# A target that already hangs off a RetargetModifier3D on this source is being
	# re-targeted, not placed: it is legitimately inside the source subtree, and
	# any other target inside the source would be cyclic.
	var already_under_modifier := target.get_parent() is RetargetModifier3D and source.is_ancestor_of(target)
	if not already_under_modifier and source.is_ancestor_of(target):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The target skeleton is already inside the source skeleton (%s)" % target_path)
	if target.is_ancestor_of(source):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The target skeleton is an ancestor of the source, so moving the target under a retarget modifier would make a parent cycle (%s)" % target_path)
	var resolved_profile := _resolve_retarget_profile(params, source, target)
	if resolved_profile.has("error"):
		return resolved_profile
	# A map that matches nothing (or only the head) produces a modifier that
	# looks set up and moves nothing, so refuse it with the reason.
	var mapped_bones: Array = resolved_profile.mapped
	if mapped_bones.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The '%s' profile maps no bones: its %d bones are not named the same way in both skeletons. Use profile=auto for same-name rigs, or author a SkeletonProfile with the target rig's names - unmatched profile bones: %s"
				% [str(resolved_profile.source), (resolved_profile.profile as SkeletonProfile).get_bone_size(),
					", ".join((resolved_profile.unmapped as Array).slice(0, 6))])
	var missing_core := _retarget_missing_core(mapped_bones, source, target)
	if not missing_core.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The '%s' profile maps %d bone(s) but misses the body core (%s), so the target would not be posed. Rename/profile the missing bones, or retarget a rig whose names match."
				% [str(resolved_profile.source), mapped_bones.size(), ", ".join(missing_core)])
	# The modifier lives under the source skeleton and the target moves under the
	# modifier, so both have to be scene-owned: inside a non-editable instance
	# the editor would drop the new nodes (and can free them again) on save/undo.
	var source_levels := _instance_levels(source)
	if not source_levels.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The source skeleton lives inside the instanced scene '%s' and that instance is not editable, so the retarget modifier would not survive the scene save - enable Editable Children on it, or use a skeleton that belongs to the edited scene" % str(source_levels[0].instance.scene_file_path))
	var profile: SkeletonProfile = resolved_profile.profile
	var warnings: Array = []
	if not (resolved_profile.unmapped as Array).is_empty():
		warnings.append("%d of %d profile bones are not in both skeletons and will not retarget: %s" % [
			(resolved_profile.unmapped as Array).size(), profile.get_bone_size(),
			", ".join((resolved_profile.unmapped as Array).slice(0, 8))])
	if not (resolved_profile.topology as Array).is_empty():
		warnings.append("%d mapped bone(s) have different parents in the two skeletons, so the target pose will differ from the source: %s" % [
			(resolved_profile.topology as Array).size(),
			", ".join((resolved_profile.topology as Array).slice(0, 4))])
	var source_scale := _skeleton_scale(source)
	var target_scale := _skeleton_scale(target)
	if not is_equal_approx(source_scale, 1.0):
		warnings.append("the source skeleton is scaled (%.2f): retargeting assumes unit scale" % source_scale)
	if not is_equal_approx(target_scale, 1.0):
		warnings.append("the target skeleton is scaled (%.2f): retargeting assumes unit scale" % target_scale)
	var flags := 0
	if bool(params.get("position", false)):
		flags |= RetargetModifier3D.TRANSFORM_FLAG_POSITION
	if bool(params.get("rotation", true)):
		flags |= RetargetModifier3D.TRANSFORM_FLAG_ROTATION
	if bool(params.get("scale", false)):
		flags |= RetargetModifier3D.TRANSFORM_FLAG_SCALE
	if flags == 0:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Enable at least one of position/rotation/scale (rotation is on by default)")
	var active := bool(params.get("active", false))
	var move_target := bool(params.get("move_target", true))
	# Move the target's scene root (its instance root when it comes from an
	# instanced scene) rather than the bare skeleton: a skinned mesh is bound to
	# its skeleton by a path inside its own scene, so pulling the skeleton out
	# would leave the mesh behind.
	var move_node: Node = target
	while move_node.scene_file_path.is_empty() and move_node.get_parent() != null \
			and move_node.get_parent() != scene_root:
		move_node = move_node.get_parent()
	# A RetargetModifier3D transfers to its child *Skeleton3D*, so moving a
	# wrapper (the usual instanced-character root) leaves the skeleton a
	# grandchild and the modifier drives nothing. Evidence (phase 15): a wrapped
	# target's pose never changed, while the op reported success. Refuse the
	# arrangement instead of returning an inert modifier. Only relevant when the
	# target is actually about to be moved - a target that already sits under the
	# modifier needs no move.
	if move_target and not already_under_modifier and move_node != target:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The target Skeleton3D is wrapped in '%s', and RetargetModifier3D only drives a Skeleton3D that is a direct child of the modifier - moving the wrapper would leave the skeleton outside its reach. Pass a target skeleton that is its own scene root, or reparent it next to the source skeleton first."
				% str(move_node.name))
	if not already_under_modifier and not move_target:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"The target skeleton must be a child of the RetargetModifier3D. Pass move_target=true to move it there, or parent it under a RetargetModifier3D yourself.")
	if move_target and not already_under_modifier:
		var move_parent := move_node.get_parent()
		if move_parent == null or not _instance_levels(move_parent).is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The target lives inside a nested instanced scene, so moving it would not survive the scene save - move it into the edited scene first (or pass move_target=false and parent it yourself)")
		if move_node.is_ancestor_of(source):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The target's scene root is an ancestor of the source skeleton, so reparenting it under a retarget modifier would make a parent cycle")
	# A target that already sits under a RetargetModifier3D is reconfigured in
	# place: adding a second modifier under the source would do nothing, because
	# the modifier only drives its own children.
	var existing_modifier: RetargetModifier3D = null
	if already_under_modifier:
		existing_modifier = target.get_parent() as RetargetModifier3D
		if existing_modifier == null:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The target's parent is not a RetargetModifier3D after all - re-run retarget_setup")
		# Reconfiguring in place only works for the source the modifier was built
		# for. Its profile's names come from one skeleton's bone list, so applying
		# another skeleton's map here reports success and silently retargets
		# against bones that do not exist.
		if existing_modifier.get_parent() != source:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"That RetargetModifier3D belongs to '%s', not '%s'. Each modifier is bound to the source it was built for - pass move_target=true with a target that is not already under a modifier, or re-run against the original source."
				% [existing_modifier.get_parent().name, source.name])
	var modifier: RetargetModifier3D = existing_modifier if existing_modifier != null else RetargetModifier3D.new()
	var modifier_created := existing_modifier == null
	if modifier_created:
		allocation.track(modifier)
		modifier.name = _unique_child_name(source, str(params.get("name", "Retarget")), {})
	var restore_script: Script = preload("res://addons/godot_ai_animation/utils/retarget_pose_restore.gd")
	var pose_restore: Node = null
	for child in modifier.get_children():
		if child.get_script() == restore_script: pose_restore = child
	var restore_created := pose_restore == null
	if existing_modifier != null and restore_created:
		for child in modifier.get_children():
			if not child is Skeleton3D: continue
			for bone in child.get_bone_count():
				if not child.get_bone_pose(bone).is_equal_approx(child.get_bone_rest(bone)):
					return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE,
						"This existing native retarget has authored child poses without a persistence helper. Godot 4.7.2 resets those inputs when its original Undo scene reopens; preserving them would change the original scene. Reconfigure a toolkit-created retarget, or a native modifier whose children use their rest pose.")
	if restore_created:
		pose_restore = Node.new()
		pose_restore.name = _unique_child_name(modifier, "ToolkitRetargetPoseRestore", {})
		pose_restore.set_script(restore_script)
		allocation.track(pose_restore)
	var previous := {
		"active": modifier.active,
		"profile": modifier.profile,
		"enable_flags": modifier.get_enable_flags(),
		"use_global_pose": modifier.use_global_pose,
	}
	var use_global_pose := bool(params.get("use_global_pose", false))
	var setup: Array = [
		{"property": "active", "value": active, "previous": previous.active},
		{"property": "profile", "value": profile, "previous": previous.profile},
		{"method": "set_enable_flags", "args": [flags],
			"previous_args": [previous.enable_flags]},
		{"method": "set_use_global_pose", "args": [use_global_pose],
			"previous_args": [previous.use_global_pose]},
	]
	if use_global_pose:
		# In global mode Godot retargets the whole pose, so the per-transform
		# enable flags are ignored - say so rather than echoing a lie.
		warnings.append("use_global_pose=true retargets the whole pose: position/rotation/scale enable flags are ignored in that mode")
	var setup_error := _setup_calls_error(modifier, setup)
	if not setup_error.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, setup_error)
	var target_pose_props := _bone_pose_history_props(target)
	if existing_modifier != null:
		for child in existing_modifier.get_children():
			if child is Skeleton3D and child != target:
				target_pose_props.append_array(_bone_pose_history_props(child))
	if not _dry_run:
		_create_scene_pinned_action("MCP: Retarget setup")
		var undo := ToolContext.undo_redo
		if modifier_created:
			undo.add_do_method(source, "add_child", modifier, true)
			undo.add_do_method(modifier, "set_owner", scene_root)
			undo.add_do_reference(modifier)
		if restore_created:
			undo.add_do_method(modifier, "add_child", pose_restore, true)
			undo.add_do_property(pose_restore, "owner", scene_root)
			undo.add_do_reference(pose_restore)
			undo.add_undo_method(modifier, "remove_child", pose_restore)
		for call in setup:
			if call.has("property"):
				undo.add_do_property(modifier, call.property, call.value)
				# Reconfiguring snapshots the old value so undo restores it.
				if not modifier_created:
					undo.add_undo_property(modifier, call.property, call.previous)
			else:
				_add_do_call(undo, modifier, call.method, call.get("args", []))
				if not modifier_created:
					_add_undo_call(undo, modifier, call.method, call.previous_args)
		if move_target and not already_under_modifier:
			var old_parent := move_node.get_parent()
			var old_index := move_node.get_index()
			undo.add_do_method(move_node, "reparent", modifier, true)
			# Undo methods run in registration order, so the target goes back to
			# its old parent before the modifier (its current parent) is removed.
			undo.add_undo_method(move_node, "reparent", old_parent, true)
			undo.add_undo_method(old_parent, "move_child", move_node, old_index)
			undo.add_undo_method(source, "remove_child", modifier)
		elif modifier_created:
			undo.add_undo_method(source, "remove_child", modifier)
		# Retarget resets cached child poses when its profile, flags, children or
		# tree attachment changes. Restore AFTER all structural/settings calls,
		# then after the engine's deferred child-cache reset as well. Use the
		# existing scene/version ticket so later authored edits still win.
		for entry in target_pose_props:
			undo.add_do_property(entry.object, entry.property, entry.value)
			undo.add_undo_property(entry.object, entry.property, entry.old)
		var history: UndoRedo = undo.get_history_undo_redo(undo.get_object_history_id(scene_root))
		var version := history.get_version()
		undo.add_do_method(self, "_queue_pose_restore", target_pose_props, history, scene_root.get_instance_id(), version + 1, false)
		undo.add_undo_method(self, "_queue_pose_restore", target_pose_props, history, scene_root.get_instance_id(), version, true)
		undo.commit_action()
		allocation.transfer_to_history()
	# Failsafe: the modifier is only useful if the target skeleton is a direct
	# child of it, and a profile is only useful if its bones resolved. Check
	# after the commit (the settings are readable then) and roll the whole thing
	# back rather than reporting a setup that cannot work.
	if not _dry_run:
		var direct := false
		for child in modifier.get_children():
			if child == target:
				direct = true
		if not direct:
			return _undo_and_fail(ErrorCodes.INVALID_PARAMS,
				"The retarget modifier was created but the target skeleton is not one of its children, so it would drive nothing")
		if modifier.profile != null and modifier.get_profile().get_bone_size() > 0 \
				and not _profile_bones_resolve(modifier.get_profile(), target):
			return _undo_and_fail(ErrorCodes.INVALID_PARAMS,
				"The retarget profile's bones do not resolve on the target skeleton, so the modifier would drive nothing")
	var modifier_path := _planned_modifier_path(modifier, source, scene_root)
	var resulting_target_path := modifier_path.path_join(str(target.name)) if _dry_run and move_target and not already_under_modifier else ValueCodec.from_node(target, scene_root)
	var data := {
		"skeleton_path": resolved.path,
		"kind": resolved.kind,
		"modifier_class": "RetargetModifier3D",
		"modifier_path": modifier_path,
		"modifier_created": modifier_created,
		"target_path": resulting_target_path,
		"moved_target": move_target and not already_under_modifier,
		"moved_path": resulting_target_path if move_target and not already_under_modifier else "",
		"profile_source": str(resolved_profile.source),
		"profile_bones": profile.get_bone_size(),
		"mapped_bones": mapped_bones.size(),
		"unmapped_bones": resolved_profile.unmapped,
		"source_only_bones": resolved_profile.source_only,
		"target_only_bones": resolved_profile.target_only,
		"parent_mismatches": resolved_profile.topology,
		"source_scale": source_scale,
		"target_scale": target_scale,
		"enable_flags": flags if not use_global_pose else 0,
		"effective_flags": "global pose (per-transform flags ignored)" if use_global_pose \
			else "position/rotation/scale enable flags",
		"use_global_pose": use_global_pose,
		"active": active,
		"warnings": warnings,
		"undoable": true,
	}
	if not active:
		data["active_note"] = "inactive: an active retarget modifier also drives the target while you edit the scene - pass active=true (or enable the modifier) when it is ready"
	return {"data": data}


# ============================================================================
# walk_cycle / idle_breathing / blink
# ============================================================================

## Procedural recipes: build a looping clip on a skeleton from bone roles.
func walk_cycle(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"walk_cycle needs a Skeleton3D (bone roles are matched by name)")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var missing: Array = []
	for role in ["thigh_l", "thigh_r", "shin_l", "shin_r", "arm_l", "arm_r"]:
		if not roles.has(role):
			missing.append(role)
	if not missing.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find bones for: %s. Pass 'roles' to name them explicitly (e.g. {\"thigh_l\": \"B-thigh.L\"})." % ", ".join(missing))
	var length := float(params.get("duration", 1.0))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var stride := float(params.get("stride", 25.0))
	var knee := float(params.get("knee_bend", 30.0))
	var arm := float(params.get("arm_swing", 20.0))
	var arm_down := float(params.get("arm_down", 0.0))
	var bob := float(params.get("bob", 0.05))
	var axis_name := str(params.get("swing_axis", "x"))
	var axis := _spec_vector3(axis_name_to_vector(axis_name))
	if axis == Vector3.ZERO:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid swing_axis '%s'. Valid: x, y, z" % axis_name)
	var down_l := _aim_delta(skeleton, str(roles.arm_l), Vector3.DOWN, arm_down)
	var down_r := _aim_delta(skeleton, str(roles.arm_r), Vector3.DOWN, arm_down)
	var half := length * 0.5
	var keys := {}
	keys[roles.thigh_l] = {"rotation": [
		{"time": 0.0, "delta": Quaternion(axis, deg_to_rad(stride))},
		{"time": half, "delta": Quaternion(axis, deg_to_rad(-stride))},
		{"time": length, "delta": Quaternion(axis, deg_to_rad(stride))},
	]}
	keys[roles.thigh_r] = {"rotation": [
		{"time": 0.0, "delta": Quaternion(axis, deg_to_rad(-stride))},
		{"time": half, "delta": Quaternion(axis, deg_to_rad(stride))},
		{"time": length, "delta": Quaternion(axis, deg_to_rad(-stride))},
	]}
	keys[roles.shin_l] = {"rotation": [
		{"time": 0.0, "delta": Quaternion(axis, deg_to_rad(-knee * 0.15))},
		{"time": length * 0.4, "delta": Quaternion(axis, deg_to_rad(-knee))},
		{"time": length * 0.6, "delta": Quaternion(axis, deg_to_rad(-knee * 0.35))},
		{"time": length, "delta": Quaternion(axis, deg_to_rad(-knee * 0.15))},
	]}
	keys[roles.shin_r] = {"rotation": [
		{"time": 0.0, "delta": Quaternion(axis, deg_to_rad(-knee * 0.35))},
		{"time": length * 0.4, "delta": Quaternion(axis, deg_to_rad(-knee * 0.15))},
		{"time": length * 0.6, "delta": Quaternion(axis, deg_to_rad(-knee))},
		{"time": length, "delta": Quaternion(axis, deg_to_rad(-knee * 0.35))},
	]}
	keys[roles.arm_l] = {"rotation": [
		{"time": 0.0, "delta": (down_l * Quaternion(axis, deg_to_rad(-arm))).normalized()},
		{"time": half, "delta": (down_l * Quaternion(axis, deg_to_rad(arm))).normalized()},
		{"time": length, "delta": (down_l * Quaternion(axis, deg_to_rad(-arm))).normalized()},
	]}
	keys[roles.arm_r] = {"rotation": [
		{"time": 0.0, "delta": (down_r * Quaternion(axis, deg_to_rad(arm))).normalized()},
		{"time": half, "delta": (down_r * Quaternion(axis, deg_to_rad(-arm))).normalized()},
		{"time": length, "delta": (down_r * Quaternion(axis, deg_to_rad(arm))).normalized()},
	]}
	if roles.has("hips"):
		keys[roles.hips] = {"position": [
			{"time": 0.0, "delta": Vector3.ZERO},
			{"time": length * 0.25, "delta": Vector3(0, bob, 0)},
			{"time": length * 0.5, "delta": Vector3.ZERO},
			{"time": length * 0.75, "delta": Vector3(0, bob, 0)},
			{"time": length, "delta": Vector3.ZERO},
		]}
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "walk")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["roles"] = roles
	committed.data["arm_down"] = arm_down
	committed.data["note"] = "in-place cycle: no root motion is keyed"
	return committed


## The torso chain a rig recipe distributes over. An explicit `spine_chain` is
## honoured as given - it used to be validated and then replaced by a
## role-derived chain, which dropped the neck and any named intermediate. Without
## one, the detected chain is used, falling back to the scalar roles.
func _torso_chain(params: Dictionary, skeleton: Skeleton3D, roles: Dictionary) -> Dictionary:
	var resolved := resolve_spine_chain(params, skeleton, roles)
	if resolved.has("error"):
		return resolved
	# The detected chain already includes intermediates (a neck, an upper chest);
	# rebuilding it from the four scalar roles dropped them, so the roles are only
	# a fallback for a rig where detection found nothing.
	var detected: Array = resolved.chain
	if not detected.is_empty():
		return resolved
	var chain: Array = []
	for role in ["hips", "spine", "chest", "head"]:
		var bone := str(roles.get(role, ""))
		if not bone.is_empty() and not chain.has(bone):
			chain.append(bone)
	return {"chain": chain}


## A subtle looping idle: chest/spine breathing, a light head counter-move and
## an optional hip bob.
func idle_breathing(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "idle_breathing needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var chest := str(roles.get("chest", ""))
	if chest.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find a chest/spine bone. Pass 'roles': {\"chest\": \"B-chest\"}.")
	var length := float(params.get("duration", 3.0))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var amplitude := deg_to_rad(float(params.get("amplitude", 2.0)))
	var head_amplitude := deg_to_rad(float(params.get("head_amplitude", 1.0)))
	var bob := float(params.get("bob", 0.01))
	var axis := _spec_vector3(axis_name_to_vector(str(params.get("axis", "x"))))
	if axis == Vector3.ZERO:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid axis '%s'. Valid: x, y, z" % str(params.get("axis", "x")))
	var breathe := func(amount: float) -> Array:
		return [
			{"time": 0.0, "delta": Quaternion(axis, 0.0)},
			{"time": length * 0.35, "delta": Quaternion(axis, amount)},
			{"time": length * 0.6, "delta": Quaternion(axis, amount * 0.85)},
			{"time": length, "delta": Quaternion(axis, 0.0)},
		]
	var keys := {}
	# The breathing moves the whole chain, not just a spine/chest pair: the
	# lowest torso bone takes 0.6 of the amplitude and it ramps to the chest,
	# the head counter-moves. Before, a 6-bone spine only breathed in two places.
	var chain := _torso_chain(params, skeleton, roles)
	if chain.has("error"):
		return chain
	var chain_bones: Array = chain.chain
	var breathe_by_bone := {}
	for index in chain_bones.size():
		var bone := str(chain_bones[index])
		if bone.is_empty() or bone == str(roles.get("hips", "")):
			continue
		var amount := amplitude
		if bone == str(roles.get("head", "")):
			amount = -head_amplitude
		elif chain_bones.size() > 1:
			amount = amplitude * lerpf(0.6, 1.0, float(index) / float(chain_bones.size() - 1))
		breathe_by_bone[bone] = breathe.call(amount)
	for bone in breathe_by_bone:
		keys[bone] = {"rotation": breathe_by_bone[bone]}
	if roles.has("hips") and not is_zero_approx(bob):
		keys[str(roles.hips)] = {"position": [
			{"time": 0.0, "delta": Vector3.ZERO},
			{"time": length * 0.5, "delta": Vector3(0, bob, 0)},
			{"time": length, "delta": Vector3.ZERO},
		]}
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "idle")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["roles"] = roles
	return committed


## A quick eye blink: scale (default) or rotate the eyelid/eye bones closed and
## back, optionally several blinks per clip.
func blink(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "blink needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var eye_bones: Array = params.get("bones", [])
	if eye_bones.is_empty():
		for role in ["eye_l", "eye_r", "eyelid_l", "eyelid_r"]:
			if roles.has(role):
				eye_bones.append(str(roles[role]))
	if eye_bones.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find eye/eyelid bones. Pass 'bones': [\"eyelid.L\", \"eyelid.R\"].")
	var mode := str(params.get("mode", "scale"))
	if mode != "scale" and mode != "rotate":
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid mode '%s'. Valid: scale, rotate" % mode)
	var length := float(params.get("duration", 0.18))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var blinks := maxi(1, int(params.get("blinks", 1)))
	var closed_scale := float(params.get("closed_scale", 0.05))
	var angle := deg_to_rad(float(params.get("angle", 25.0)))
	var axis := _spec_vector3(axis_name_to_vector(str(params.get("axis", "x"))))
	if axis == Vector3.ZERO:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid axis '%s'. Valid: x, y, z" % str(params.get("axis", "x")))
	var keys := {}
	for bone_name in eye_bones:
		var span := length / float(blinks)
		var rotation_keys: Array = []
		var scale_keys: Array = []
		for index in blinks:
			var start := index * span
			rotation_keys.append({"time": start, "delta": Quaternion(axis, 0.0)})
			rotation_keys.append({"time": start + span * 0.4, "delta": Quaternion(axis, angle)})
			rotation_keys.append({"time": start + span * 0.55, "delta": Quaternion(axis, angle)})
			rotation_keys.append({"time": start + span, "delta": Quaternion(axis, 0.0)})
			scale_keys.append({"time": start, "value": Vector3.ONE})
			scale_keys.append({"time": start + span * 0.4, "value": Vector3(1.0, closed_scale, 1.0)})
			scale_keys.append({"time": start + span * 0.55, "value": Vector3(1.0, closed_scale, 1.0)})
			scale_keys.append({"time": start + span, "value": Vector3.ONE})
		if mode == "scale":
			keys[str(bone_name)] = {"scale": scale_keys}
		else:
			keys[str(bone_name)] = {"rotation": rotation_keys}
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "blink")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["bones"] = eye_bones
	committed.data["mode"] = mode
	return committed


# ============================================================================
# jumping_jack / squat / punch
# ============================================================================

## Direction from a bone to the next role in its limb, in the bone's local
## rest frame. Imported rigs can use any axis and may have twist bones between
## the two roles. An unrelated or coincident endpoint leaves the axis unknown.
static func _rest_segment_axis(skeleton: Skeleton3D, bone: int, endpoint: int) -> Vector3:
	var offset := Transform3D.IDENTITY
	var index := endpoint
	while index >= 0 and index != bone:
		offset = skeleton.get_bone_rest(index) * offset
		index = skeleton.get_bone_parent(index)
	if index != bone or not offset.origin.is_finite() or offset.origin.length_squared() < 1e-12:
		return Vector3.ZERO
	return offset.origin.normalized()


static func _recipe_parent_basis(skeleton: Skeleton3D, bone: int, at_rest := false) -> Basis:
	var parent := skeleton.get_bone_parent(bone)
	if parent < 0:
		return Basis.IDENTITY
	if at_rest:
		return skeleton.get_bone_global_rest(parent).basis
	return skeleton.get_bone_global_pose(parent).basis


static func _segment_aim_delta(
	skeleton: Skeleton3D, bone: String, endpoint: String, target: Vector3, degrees: float,
) -> Quaternion:
	var index := skeleton.find_bone(bone)
	if index < 0 or is_zero_approx(degrees):
		return Quaternion.IDENTITY
	var segment := _rest_segment_axis(skeleton, index, skeleton.find_bone(endpoint))
	if segment == Vector3.ZERO:
		return _aim_delta(skeleton, bone, target, degrees)
	var rest := skeleton.get_bone_rest(index).basis
	var parent_basis := _recipe_parent_basis(skeleton, index, true)
	var from := (parent_basis * rest * segment).normalized()
	var toward := target.normalized()
	var angle := from.angle_to(toward)
	var axis := from.cross(toward)
	if axis.length_squared() < 1e-8:
		if from.dot(toward) >= 0.0:
			return Quaternion.IDENTITY
		axis = from.cross(Vector3.RIGHT)
		if axis.length_squared() < 1e-8:
			axis = from.cross(Vector3.UP)
	var swung := from.rotated(axis.normalized(), clampf(deg_to_rad(degrees), -angle, angle))
	var in_parent := (parent_basis.inverse() * swung).normalized()
	var rotation := rest.get_rotation_quaternion()
	return Quaternion((rest.get_scale() * segment).normalized(), rotation.inverse() * in_parent).normalized()


## Point the real limb segment through the current parent pose. Change only
## rotation so the temporary solve and the resulting rotation tracks agree.
static func _point_segment(skeleton: Skeleton3D, bone: int, endpoint: int, direction: Vector3) -> void:
	if direction.length_squared() < 1e-12:
		return
	var segment := _rest_segment_axis(skeleton, bone, endpoint)
	if segment == Vector3.ZERO:
		_point_bone(skeleton, str(skeleton.get_bone_name(bone)), direction)
		return
	var in_parent := (_recipe_parent_basis(skeleton, bone).inverse() * direction).normalized()
	var rotation := skeleton.get_bone_pose_rotation(bone)
	var current := (rotation * (skeleton.get_bone_pose_scale(bone) * segment)).normalized()
	skeleton.set_bone_pose_rotation(bone, (Quaternion(current, in_parent) * rotation).normalized())


static func _jack_arm_keys(
	skeleton: Skeleton3D, arm: String, forearm: String, outward: Vector3, amount: float, length: float,
) -> Array:
	var down := _segment_aim_delta(skeleton, arm, forearm, Vector3.DOWN, amount)
	var overhead := _segment_aim_delta(skeleton, arm, forearm, Vector3.UP, amount)
	var half := length * 0.5
	if absf(down.dot(overhead)) > 0.0001:
		return [{"time": 0.0, "delta": down}, {"time": half, "delta": overhead}, {"time": length, "delta": down}]

	# Near a half-turn either quaternion hemisphere can win a shortest-path
	# comparison. Choose the one that points the elbow away from the torso.
	var index := skeleton.find_bone(arm)
	var segment := _rest_segment_axis(skeleton, index, skeleton.find_bone(forearm))
	if segment == Vector3.ZERO:
		segment = Vector3.UP
	var rest := skeleton.get_bone_rest(index).basis
	var parent_rotation := _recipe_parent_basis(skeleton, index, true) * Basis(rest.get_rotation_quaternion())
	var local_segment := (rest.get_scale() * segment).normalized()
	var positive := parent_rotation * (down.slerpni(overhead, 0.5) * local_segment)
	var negative := parent_rotation * (down.slerpni(-overhead, 0.5) * local_segment)
	if negative.dot(outward) > positive.dot(outward):
		overhead = -overhead

	# Intermediate keys make both halves follow the chosen arc in Godot's
	# ordinary rotation tracks. Sample the same easing used by the recipe.
	var steps := 30
	var transition := ValueCodec.parse_transition("ease_in_out")
	var keys: Array = []
	for step in range(steps * 2 + 1):
		var progress := float(mini(step, steps * 2 - step)) / steps
		var delta := down.slerpni(overhead, ease(progress, transition)).normalized()
		keys.append({"time": length * step / (steps * 2), "delta": delta, "transition": "linear"})
	return keys


## A jumping-jack rep: the arms swing down -> overhead while the legs spread
## apart and back together, with a small rise when open. Needs a standing rest
## pose (T- or A-pose arms both work).
func jumping_jack(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "jumping_jack needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var missing: Array = []
	for role in ["arm_l", "arm_r", "thigh_l", "thigh_r"]:
		if not roles.has(role):
			missing.append(role)
	if not missing.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find bones for: %s. Pass 'roles' to name them explicitly (e.g. {\"thigh_l\": \"B-thigh.L\"})." % ", ".join(missing))
	var length := float(params.get("duration", 1.0))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var arm_amount := float(params.get("amplitude", 80.0))
	var spread := float(params.get("stride", 18.0))
	var hop := float(params.get("bob", 0.04))
	var half := length * 0.5
	var left_out := Vector3.RIGHT
	var thigh_l := skeleton.find_bone(str(roles.thigh_l))
	var thigh_r := skeleton.find_bone(str(roles.thigh_r))
	if thigh_l >= 0 and thigh_r >= 0:
		var across := skeleton.get_bone_global_rest(thigh_l).origin - skeleton.get_bone_global_rest(thigh_r).origin
		across.y = 0.0
		if across.length_squared() > 1e-8:
			left_out = across.normalized()
	var keys := {}
	for side in ["l", "r"]:
		var arm := str(roles["arm_" + side])
		var forearm := str(roles.get("forearm_" + side, ""))
		var outward := left_out if side == "l" else -left_out
		keys[arm] = {"rotation": _jack_arm_keys(skeleton, arm, forearm, outward, arm_amount, length)}
		var thigh := str(roles["thigh_" + side])
		var shin := str(roles.get("shin_" + side, ""))
		keys[thigh] = {"rotation": [
			{"time": 0.0, "delta": Quaternion.IDENTITY},
			{"time": half, "delta": _segment_aim_delta(skeleton, thigh, shin, outward, spread)},
			{"time": length, "delta": Quaternion.IDENTITY},
		]}
	if roles.has("hips"):
		keys[roles.hips] = {"position": [
			{"time": 0.0, "delta": Vector3.ZERO},
			{"time": half, "delta": Vector3(0, hop, 0)},
			{"time": length, "delta": Vector3.ZERO},
		]}
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "jumping_jack")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["roles"] = roles
	return committed


## A squat rep with planted feet: the hips drop, the knees bend forward and the
## leg chains are solved so the ankles stay at their rest positions. The arms
## ease forward for balance. Needs thighs, shins, feet and a hips bone.
func squat(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "squat needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var missing: Array = []
	for role in ["thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "hips"]:
		if not roles.has(role):
			missing.append(role)
	if not missing.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find bones for: %s. Pass 'roles' to name them explicitly." % ", ".join(missing))
	var length := float(params.get("duration", 2.0))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var depth := float(params.get("bob", 0.25))
	if depth <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "bob (squat depth in metres) must be > 0")
	var arm_amount := float(params.get("amplitude", 65.0))
	var snapshot := _pose_snapshot(skeleton)
	# The ankle drifts if the player interpolates only the standing and bottom
	# rotations. Bake intermediate solves through descent and ascent.
	const PHASE_STEPS := 12
	var times: Array[float] = []
	var poses: Array[Dictionary] = []
	for step in range(PHASE_STEPS + 1):
		var progress := float(step) / PHASE_STEPS
		var factor := ease(progress, -2.0)
		times.append(length * 0.35 * progress)
		poses.append(_squat_deltas(skeleton, roles, depth * factor, arm_amount * factor))
	for step in range(PHASE_STEPS, -1, -1):
		times.append(length - times[step])
		poses.append(poses[step])
	_pose_restore(skeleton, snapshot)
	var keys := {}
	for index in times.size():
		for bone in poses[index]:
			var entry: Dictionary = poses[index][bone]
			var kind := "rotation" if entry.has("rotation") else "position"
			if not keys.has(bone):
				keys[bone] = {kind: []}
			var track: Array = keys[bone][kind]
			track.append({"time": times[index], "delta": entry[kind], "transition": "linear"})
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "squat")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["roles"] = roles
	committed.data["depth"] = depth
	return committed


## Pose the squat at `depth` metres (arms forward by `arm_amount` degrees) and
## return rest-relative deltas per bone.
static func _squat_deltas(skeleton: Skeleton3D, roles: Dictionary, depth: float, arm_amount: float) -> Dictionary:
	skeleton.reset_bone_poses()
	var out := {}
	var hips_index := skeleton.find_bone(str(roles.hips))
	if hips_index >= 0:
		var hips_delta := _recipe_parent_basis(skeleton, hips_index).inverse() * (Vector3.DOWN * depth)
		skeleton.set_bone_pose_position(hips_index, skeleton.get_bone_rest(hips_index).origin + hips_delta)
		out[str(roles.hips)] = {"position": hips_delta}
	var forward := _forward_dir(skeleton, roles)
	for side in ["l", "r"]:
		var thigh := str(roles.get("thigh_" + side, ""))
		var shin := str(roles.get("shin_" + side, ""))
		var foot := str(roles.get("foot_" + side, ""))
		var thigh_index := skeleton.find_bone(thigh)
		var shin_index := skeleton.find_bone(shin)
		var foot_index := skeleton.find_bone(foot)
		if thigh_index < 0 or shin_index < 0 or foot_index < 0:
			continue
		var foot_rest := skeleton.get_bone_global_rest(foot_index)
		if depth > 0.0:
			var hip := skeleton.get_bone_global_pose(thigh_index).origin
			var knee_rest := skeleton.get_bone_global_rest(shin_index).origin
			var upper := knee_rest.distance_to(skeleton.get_bone_global_rest(thigh_index).origin)
			var lower := knee_rest.distance_to(foot_rest.origin)
			if minf(upper, lower) > 0.001:
				var knee := _knee_position(hip, foot_rest.origin, upper, lower, forward)
				_point_segment(skeleton, thigh_index, shin_index, knee - hip)
				_point_segment(skeleton, shin_index, foot_index,
					foot_rest.origin - skeleton.get_bone_global_pose(shin_index).origin)
				var foot_basis := _recipe_parent_basis(skeleton, foot_index).inverse() * foot_rest.basis
				skeleton.set_bone_pose_rotation(foot_index, foot_basis.get_rotation_quaternion())
		out[thigh] = {"rotation": _pose_delta_rotation(skeleton, thigh_index)}
		out[shin] = {"rotation": _pose_delta_rotation(skeleton, shin_index)}
		out[foot] = {"rotation": _pose_delta_rotation(skeleton, foot_index)}
		var arm := str(roles.get("arm_" + side, ""))
		if not arm.is_empty():
			var forearm := str(roles.get("forearm_" + side, ""))
			var arm_target := forward * 0.8 + Vector3.DOWN * 0.35
			out[arm] = {"rotation": _segment_aim_delta(skeleton, arm, forearm, arm_target, arm_amount)}
	return out


## A boxing combo: guard, then alternating straight punches with a torso twist.
## `cycles` punches fit in the clip; `amplitude` is the twist in degrees and
## `bob` the stance crouch in metres.
func punch(params: Dictionary) -> Dictionary:
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"):
		return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "punch needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var roles := _resolve_roles(params, skeleton)
	if roles.has("_error"):
		return roles["_error"]
	var missing: Array = []
	for role in ["arm_l", "arm_r", "forearm_l", "forearm_r"]:
		if not roles.has(role):
			missing.append(role)
	if not missing.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot find bones for: %s. Pass 'roles' to name them explicitly." % ", ".join(missing))
	var length := float(params.get("duration", 0.8))
	if length <= 0.0:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be > 0")
	var loop_result := _loop_mode(params)
	if loop_result.has("error"):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var cycles := maxi(1, int(params.get("cycles", 2)))
	var twist := float(params.get("amplitude", 12.0))
	var crouch := float(params.get("bob", 0.05))
	var span := length / float(cycles)
	var snapshot := _pose_snapshot(skeleton)
	var times: Array = [0.0]
	var states: Array = [""]
	for cycle in cycles:
		var base := cycle * span
		times.append(base + span * 0.35)
		states.append("l" if cycle % 2 == 0 else "r")
		times.append(base + span)
		states.append("")
	var chain := _torso_chain(params, skeleton, roles)
	if chain.has("error"):
		return chain
	var keys := {}
	for index in times.size():
		var deltas := _punch_deltas(skeleton, roles, str(states[index]), twist, crouch, chain.chain)
		for bone in deltas:
			var entry: Dictionary = deltas[bone]
			if not keys.has(bone):
				keys[bone] = {}
			var kind := "rotation" if entry.has("rotation") else "position"
			if not (keys[bone] as Dictionary).has(kind):
				(keys[bone] as Dictionary)[kind] = []
			((keys[bone] as Dictionary)[kind] as Array).append({"time": times[index], "delta": entry[kind]})
	_pose_restore(skeleton, snapshot)
	var committed := _commit_procedural_clip(params, resolved,
		str(params.get("animation_name", "punch")), length, loop_result.ok, keys)
	if committed.has("error"):
		return committed
	committed.data["roles"] = roles
	committed.data["cycles"] = cycles
	return committed


## Pose the boxing stance at one moment (`punching` is "l", "r" or "" for the
## guard) and return rest-relative deltas per bone.
static func _punch_deltas(skeleton: Skeleton3D, roles: Dictionary, punching: String, twist: float, crouch: float, chain: Array) -> Dictionary:
	skeleton.reset_bone_poses()
	var out := {}
	var hips := str(roles.get("hips", ""))
	if not hips.is_empty():
		var hips_index := skeleton.find_bone(hips)
		if hips_index >= 0:
			var hips_delta := Vector3(0, -crouch, 0)
			skeleton.set_bone_pose_position(hips_index, skeleton.get_bone_rest(hips_index).origin + hips_delta)
			out[hips] = {"position": hips_delta}
	var forward := _forward_dir(skeleton, roles)
	var twist_sign := 0.0
	if punching == "l":
		twist_sign = 1.0
	elif punching == "r":
		twist_sign = -1.0
	# `amplitude` is the *total* torso twist in degrees, shared over the chain:
	# mostly in the upper chest, a little in the lower spine, so a long spine
	# gets a smooth rotation instead of one bone snapping the whole torso.
	var torso: Array = []
	for slot in chain:
		var name := str(slot)
		if not name.is_empty() and name != hips:
			torso.append(name)
	var weights: Array = []
	for index in torso.size():
		weights.append(0.2 if torso.size() < 2 else lerpf(0.2, 1.0, float(index) / float(torso.size() - 1)))
	var degrees: Array = SpineTwist.amplitudes(maxi(1, torso.size()), twist, weights) if not torso.is_empty() else []
	for index in torso.size():
		var bone := str(torso[index])
		var delta := Quaternion(Vector3.UP, deg_to_rad(float(degrees[index]) * twist_sign))
		out[bone] = {"rotation": delta}
		var bone_index := skeleton.find_bone(bone)
		if bone_index >= 0:
			var rest := skeleton.get_bone_rest(bone_index).basis.get_rotation_quaternion()
			skeleton.set_bone_pose_rotation(bone_index, (rest * delta).normalized())
	for side in ["l", "r"]:
		var arm := str(roles.get("arm_" + side, ""))
		var forearm := str(roles.get("forearm_" + side, ""))
		var arm_index := skeleton.find_bone(arm)
		var forearm_index := skeleton.find_bone(forearm)
		if arm_index < 0 or forearm_index < 0:
			continue
		var hand_index := skeleton.find_bone(str(roles.get("hand_" + side, "")))
		if side == punching:
			_point_segment(skeleton, arm_index, forearm_index, forward + Vector3.DOWN * 0.08)
			_point_segment(skeleton, forearm_index, hand_index, forward)
		else:
			_point_segment(skeleton, arm_index, forearm_index, Vector3.DOWN * 0.8 + forward * 0.4)
			_point_segment(skeleton, forearm_index, hand_index, Vector3.UP * 0.45 + forward * 0.85)
		out[arm] = {"rotation": _pose_delta_rotation(skeleton, arm_index)}
		out[forearm] = {"rotation": _pose_delta_rotation(skeleton, forearm_index)}
	return out


# ============================================================================
# bake_pose_sequence
# ============================================================================

## Sample a skeleton over time into a clip. Any AnimationPlayer on the skeleton
## is seeked to each sample first, then the skeleton is updated so modifiers
## (IK, springs, retarget) run - the baked clip plays without them.
func bake_pose_sequence(params: Dictionary) -> Dictionary:
	for field in ["animation_name", "source_animation", "source_tree_path", "output_player_path", "root_motion_mode", "root_motion_target_path"]:
		if params.has(field) and not params[field] is String:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s must be a string" % field)
	for field in ["duration", "fps"]:
		if params.has(field) and not (params[field] is int or params[field] is float):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s must be numeric" % field)
	var length := float(params.get("duration", 1.0))
	var fps_value := float(params.get("fps", 30))
	if not is_finite(length) or length < 0.001:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration must be finite and >= 0.001")
	if not is_finite(fps_value) or fps_value < 1.0 or fps_value != floor(fps_value):
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "fps must be a positive integer")
	if not is_finite(length * fps_value) or length * fps_value > MAX_BAKE_SAMPLES - 1:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration x fps exceeds the 1200-pose bake budget")
	var fps := int(fps_value)
	var samples := int(ceil(length * fps_value)) + 1
	if samples > MAX_BAKE_SAMPLES:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "duration x fps exceeds the %d-pose bake budget" % MAX_BAKE_SAMPLES)
	for field in ["positions", "scales", "overwrite", "dry_run"]:
		if params.has(field) and not params[field] is bool:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s must be a boolean" % field)
	var resolved := _resolve_skeleton(params)
	if resolved.has("error"): return resolved
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "bake_pose_sequence needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var player_resolved := _resolve_player(str(params.get("player_path", "")))
	if player_resolved.has("error"): return player_resolved
	var source_player: AnimationPlayer = player_resolved.player
	var root_node := ValueCodec.player_root_node(source_player)
	if root_node == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The source AnimationPlayer has no resolvable root_node")
	var source := str(params.get("source_animation", ""))
	var source_tree: AnimationTree
	var replay := BakeGraphReplay.new()
	var tree_path := str(params.get("source_tree_path", ""))
	if not tree_path.is_empty():
		if params.has("source_animation"):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "source_tree_path and source_animation are mutually exclusive")
		var tree_node := ValueCodec.resolve_scene_path(tree_path, EditorInterface.get_edited_scene_root())
		if not tree_node is AnimationTree:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "source_tree_path must resolve an AnimationTree")
		source_tree = tree_node
		if source_tree.get_node_or_null(source_tree.anim_player) != source_player:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "source tree must link player_path")
		var configured := replay.configure(source_tree, params, length)
		if configured.has("error"): return configured
	elif params.has("tree_parameters") or params.has("tree_starts") or params.has("tree_events"):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "tree controls require source_tree_path")
	else:
		if source.is_empty(): source = str(source_player.current_animation)
		if source.is_empty(): source = str(source_player.assigned_animation)
	if not source.is_empty() and not source_player.has_animation(source):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Animation '%s' not found. Available: %s" % [source, ", ".join(source_player.get_animation_list())])
	var root_mode := str(params.get("root_motion_mode", "preserve"))
	if root_mode not in ["preserve", "pose_only", "apply"]:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "root_motion_mode must be preserve, pose_only or apply")
	var source_mixer: AnimationMixer = source_tree if source_tree != null else source_player
	var motion: RefCounted
	var motion_owner: Node3D
	if not source_mixer.root_motion_track.is_empty():
		var owner_path := str(params.get("root_motion_target_path", ""))
		if root_mode != "pose_only" and owner_path.is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "preserve/apply extraction requires root_motion_target_path")
		if not owner_path.is_empty():
			var owner_node := ValueCodec.resolve_scene_path(owner_path, EditorInterface.get_edited_scene_root())
			if not owner_node is Node3D or owner_node != skeleton and not owner_node.is_ancestor_of(skeleton):
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "root_motion_target_path must be a Node3D owning the selected skeleton")
			motion_owner = owner_node
		motion = BakeRootMotion.new()
		var motion_ready: Dictionary = motion.configure(source_mixer, source_player, motion_owner, source, root_mode)
		if motion_ready.has("error"): return motion_ready
	var loop_result := _loop_mode(params)
	if loop_result.has("error"): return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, loop_result.error)
	var include_positions := bool(params.get("positions", true))
	var include_scales := bool(params.get("scales", false))
	var bones_filter: Array = params.get("bones", [])
	for name in bones_filter:
		if not name is String or skeleton.find_bone(name) < 0:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Unknown bake bone '%s'" % str(name))
	var indices: Array = []
	for index in skeleton.get_bone_count():
		if bones_filter.is_empty() or bones_filter.has(skeleton.get_bone_name(index)): indices.append(index)
	if indices.is_empty(): return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "No bones to bake")
	var scene_root := EditorInterface.get_edited_scene_root()
	var protected_trees: Array = []
	for tree in scene_root.find_children("*", "AnimationTree", true, false):
		if tree.get_node_or_null(tree.anim_player) == source_player: protected_trees.append(tree)
	var allocation := ModifierAllocation.new()
	var player: AnimationPlayer = source_player
	var player_created := false
	var output_path := str(params.get("output_player_path", ""))
	if not output_path.is_empty():
		var destination := _resolve_player(output_path)
		if destination.has("error"): return destination
		player = destination.player
		if player.active or player.is_playing():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Explicit bake output must be inactive and stopped")
		for tree in scene_root.find_children("*", "AnimationTree", true, false):
			if tree.get_node_or_null(tree.anim_player) == player:
				return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "Explicit output is linked to an AnimationTree")
	elif not protected_trees.is_empty() or motion != null:
		player = AnimationPlayer.new()
		allocation.track(player)
		player_created = true
		player.name = _unique_child_name(source_player.get_parent(), "AnimationBakeOutput", {})
		player.root_node = source_player.root_node
		player.active = false
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		output_path = ValueCodec.from_node(source_player.get_parent(), scene_root) + "/" + str(player.name)
	if output_path.is_empty(): output_path = ValueCodec.from_node(player, scene_root)
	var destination_root := root_node if player_created else ValueCodec.player_root_node(player)
	if destination_root == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Output AnimationPlayer has no resolvable root_node")
	if player.get_script() != null:
		return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "Custom output animation processors cannot reproduce the baked result")
	var track_root := str(destination_root.get_path_to(skeleton))
	if track_root.is_empty() or track_root == ".":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The skeleton must have a valid path from the output player's root")
	var library: AnimationLibrary = player.get_animation_library("") if player.has_animation_library("") else null
	var created_library := library == null
	if created_library: library = AnimationLibrary.new()
	var anim_name := str(params.get("animation_name", "baked"))
	if anim_name.is_empty() or anim_name.contains("/") or anim_name.contains(":"):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "animation_name must be a plain nonempty clip name")
	var existing := _existing_animation(library, anim_name, bool(params.get("overwrite", false)))
	if existing.has("error"): return existing.error
	var reusable_carrier: Skeleton3D
	if motion != null and root_mode == "preserve" and not player_created and not player.root_motion_track.is_empty():
		var candidate := destination_root.get_node_or_null(NodePath(player.root_motion_track.get_concatenated_names()))
		if candidate is Skeleton3D and candidate.get_meta("godot_ai_animation_motion_carrier", false) and candidate.get_meta("godot_ai_animation_motion_owner", "") == ValueCodec.from_node(motion_owner, scene_root) and player.root_motion_track.get_concatenated_subnames() == "motion":
			reusable_carrier = candidate
	var extraction_changes := motion != null and root_mode == "preserve" and reusable_carrier == null or (motion == null or root_mode != "preserve") and not player.root_motion_track.is_empty()
	if not player_created and extraction_changes:
		for name in player.get_animation_list():
			if str(name) != anim_name:
				return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "Changing output extraction would invalidate another clip; choose an unused output player or a compatible toolkit carrier")
	if not _dry_run:
		var undo_error := _require_undo("Baking a clip")
		if not undo_error.is_empty(): return undo_error
	var sampler := PoseBakeSampler.new()
	var times: Array = replay.sample_times(length, fps) if source_tree != null else []
	if source_tree != null and not replay.sampling_problem.is_empty(): return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, replay.sampling_problem)
	if source_tree == null:
		for i in samples: times.append(minf(float(i) / fps, length))
	for i in times.size() - 1:
		if float(times[i + 1]) - float(times[i]) <= 0.00002 * maxf(1.0, absf(times[i + 1])):
			return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "sample spacing is below Godot's distinct-key tolerance; adjust duration, event timing or FPS")
	if times.size() + replay.events.size() > MAX_BAKE_SAMPLES:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "samples and graph events exceed the 1200-evaluation budget")
	samples = times.size()
	var opened := sampler.open(scene_root, skeleton, source_player, source, source_tree, replay, motion, motion_owner)
	if opened.has("error"): return opened
	var keys := {}
	for index in indices: keys[skeleton.get_bone_name(index)] = {"rotation": [], "position": [], "scale": []}
	var step := 1.0 / fps
	var previous := 0.0
	var motion_keys := {"rotation": [], "position": [], "scale": []}
	for time_value in times:
		var time := float(time_value)
		# Hold the infinitesimal event bridge. Native approximate key lookup
		# can select this key just before its time; linear interpolation would
		# then extrapolate the abrupt event backward by a large pose delta.
		var transition: Variant = 0.0 if replay.pre_event_times.has(time_value) else "linear"
		var sampled := sampler.sample(time - previous, time)
		if sampled.has("error"): return sampled
		previous = time
		for channel in sampled.motion:
			motion_keys[channel].append({"time": time, "value": sampled.motion[channel], "transition": transition})
		for bone in indices:
			var entry: Dictionary = keys[skeleton.get_bone_name(bone)]
			var pose: Dictionary = sampled.poses[bone]
			entry.rotation.append({"time": time, "value": pose.rotation, "transition": transition})
			if include_positions: entry.position.append({"time": time, "value": pose.position, "transition": transition})
			if include_scales: entry.scale.append({"time": time, "value": pose.scale, "transition": transition})
	var modifier_classes := sampler.modifiers.duplicate()
	var reset_classes := sampler.reset_modifiers.duplicate()
	var exclusions := sampler.sandbox.excluded_tracks.duplicate(true)
	var preserved_paths: Array = [resolved.path]
	var retarget_paths: Array = []
	for node in sampler.preserved:
		if node != skeleton:
			var path := ValueCodec.from_node(node, scene_root)
			preserved_paths.append(path)
			if skeleton.is_ancestor_of(node): retarget_paths.append(path)
	sampler.close()
	# AnimationPlayer clears extraction on the finishing tick. A stationary tail
	# keeps the last moving interval readable without shifting any captured key.
	var terminal_hold := 0.001 if motion != null and root_mode == "preserve" and int(loop_result.ok) == Animation.LOOP_NONE else 0.0
	var spec := ClipSpec.make(length + terminal_hold, loop_result.ok)
	for bone_name in keys:
		var entry: Dictionary = keys[bone_name]
		for channel in ["rotation", "position", "scale"]:
			if entry[channel].is_empty(): continue
			var type: int = {"rotation": Animation.TYPE_ROTATION_3D, "position": Animation.TYPE_POSITION_3D, "scale": Animation.TYPE_SCALE_3D}[channel]
			ClipSpec.add_value_track(spec, "%s:%s" % [track_root, bone_name], entry[channel], Animation.INTERPOLATION_LINEAR, type)
	var carrier: Skeleton3D
	var movement_track := ""
	var node_entries: Array = []
	var output_props := _bone_pose_history_props(skeleton)
	if motion != null:
		if root_mode == "preserve":
			if reusable_carrier != null:
				carrier = reusable_carrier
				movement_track = str(player.root_motion_track)
			else:
				carrier = Skeleton3D.new()
				allocation.track(carrier)
				carrier.name = _unique_child_name(player, "RootMotionCarrier", {})
				carrier.add_bone("motion")
				carrier.set_bone_rest(0, Transform3D.IDENTITY)
				carrier.set_bone_pose(0, Transform3D.IDENTITY)
				carrier.set_meta("godot_ai_animation_motion_carrier", true)
				carrier.set_meta("godot_ai_animation_motion_owner", ValueCodec.from_node(motion_owner, scene_root))
				var player_track_path := str(destination_root.get_path_to(source_player.get_parent())) + "/" + str(player.name) if player_created else str(destination_root.get_path_to(player))
				movement_track = player_track_path.trim_prefix("./") + "/" + str(carrier.name) + ":motion"
				node_entries.append({"parent": player, "node": carrier})
		elif root_mode == "apply": movement_track = str(destination_root.get_path_to(motion_owner))
		for channel in motion_keys:
			if motion_keys[channel].is_empty(): continue
			var type: int = {"rotation": Animation.TYPE_ROTATION_3D, "position": Animation.TYPE_POSITION_3D, "scale": Animation.TYPE_SCALE_3D}[channel]
			ClipSpec.add_value_track(spec, movement_track, motion_keys[channel], Animation.INTERPOLATION_LINEAR, type)
		var extraction_path := NodePath(movement_track) if root_mode == "preserve" else NodePath()
		if player_created:
			player.root_motion_track = extraction_path
			player.root_motion_local = root_mode == "preserve"
		else:
			output_props.append({"object": player, "property": "root_motion_track", "old": player.root_motion_track, "value": extraction_path})
			output_props.append({"object": player, "property": "root_motion_local", "old": player.root_motion_local, "value": root_mode == "preserve"})
	elif player != source_player and not player.root_motion_track.is_empty():
		output_props.append({"object": player, "property": "root_motion_track", "old": player.root_motion_track, "value": NodePath()})
	var valid := SpecBuilder.validate(spec)
	if valid.has("error"): return valid
	var anim := SpecBuilder.to_animation(spec)
	if player_created:
		player.add_animation_library("", library)
		library.add_animation(anim_name, anim)
		node_entries.push_front({"parent": source_player.get_parent(), "node": player})
		_commit_node_add_many("MCP: Baked clip %s" % anim_name, node_entries)
		if not _dry_run: allocation.transfer_to_history()
	else:
		_commit_animation_add("MCP: Baked clip %s" % anim_name, player, library, created_library, anim_name, anim, existing.old_anim, output_props, node_entries)
		if not _dry_run: allocation.transfer_to_history()
	return {"data": {
		"player_path": output_path, "source_player_path": ValueCodec.from_node(source_player, scene_root),
		"output_player_created": player_created, "skeleton_path": resolved.path,
		"animation_name": anim_name, "length": length + terminal_hold, "capture_duration": length,
		"root_motion_terminal_hold": terminal_hold, "fps": fps, "samples": samples,
		"bone_count": indices.size(), "track_count": spec.tracks.size(),
		"positions": include_positions, "scales": include_scales, "source_animation": source,
		"source_tree_path": ValueCodec.from_node(source_tree, scene_root) if source_tree != null else "",
		"graph_restart_from_zero": source_tree != null, "graph_events": replay.events.size(),
		"loop_mode": ValueCodec.loop_mode_to_string(int(spec.loop_mode)),
		"library_created": created_library, "overwritten": existing.old_anim != null,
		"undoable": true, "modifiers": modifier_classes, "reset_modifiers": reset_classes,
		"reset_scope": "private_copy", "sample_delta": step,
		"evaluation_isolated": true, "live_state_untouched": true,
		"excluded_tracks": exclusions, "root_motion_mode": root_mode,
		"root_motion_target_path": ValueCodec.from_node(motion_owner, scene_root) if motion_owner != null else "",
		"root_motion_track": movement_track if root_mode == "preserve" else "",
		"root_motion_local": motion != null and root_mode == "preserve",
		"travel_omitted": motion != null and root_mode == "pose_only",
		"movement_owner_count": 1 if motion != null and root_mode != "pose_only" else 0,
		"restored_skeletons": preserved_paths, "retarget_targets": retarget_paths,
		"note": "Sampling used a private scene. Disable source playback and source modifiers when playing the baked clip.",
	}}


## Class names of the modifier stack that participated, for the reply.
static func _modifier_names(modifiers: Array) -> Array:
	var names: Array = []
	for modifier in modifiers:
		names.append((modifier as SkeletonModifier3D).get_class())
	return names


## Put every skeleton the bake touched back the way it was:
## the source pose and each retarget target's pose. Sampling never changes the
## author's player, so its private playback state needs no reconstruction.
func _restore_bake_state(skeleton: Skeleton3D, restore: Array, retarget_restores: Array) -> void:
	for entry in retarget_restores:
		_pose_restore(entry.skeleton, entry.pose)
	for index in skeleton.get_bone_count():
		skeleton.set_bone_pose_rotation(index, restore[index].rotation)
		skeleton.set_bone_pose_position(index, restore[index].position)
		skeleton.set_bone_pose_scale(index, restore[index].scale)


## The Skeleton3D at or below a node (a retarget modifier drives its target's
## skeleton, which may sit inside the target's own scene).
static func _skeleton_below(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var found := _skeleton_below(child)
		if found != null:
			return found
	return null


## Scene paths of the snapshot entries built for retarget targets.
static func _skeleton_paths(entries: Array, scene_root: Node) -> Array:
	var paths: Array = []
	for entry in entries:
		paths.append(ValueCodec.from_node(entry.skeleton, scene_root))
	return paths


# ============================================================================
# Helpers
# ============================================================================

## Capture a rest-relative pose. `bones_filter` empty captures every bone.
func _capture_pose(resolved: Dictionary, bones_filter: Array) -> Dictionary:
	var pose := PoseMath.make_pose(resolved.path)
	if resolved.kind == "3d":
		var skeleton: Skeleton3D = resolved.node
		for index in skeleton.get_bone_count():
			var name := skeleton.get_bone_name(index)
			if not bones_filter.is_empty() and not bones_filter.has(name):
				continue
			var rest := skeleton.get_bone_rest(index)
			var delta := PoseMath.pose_to_delta(
				skeleton.get_bone_pose_rotation(index),
				skeleton.get_bone_pose_position(index),
				skeleton.get_bone_pose_scale(index),
				rest.basis.get_rotation_quaternion(),
				rest.origin,
			)
			PoseMath.set_bone(pose, name, delta.rotation, delta.position, delta.scale)
	else:
		var skeleton_2d: Skeleton2D = resolved.node
		for index in skeleton_2d.get_bone_count():
			var bone := skeleton_2d.get_bone(index)
			if not bones_filter.is_empty() and not bones_filter.has(str(bone.name)):
				continue
			var angle := bone.rotation - bone.rest.get_rotation()
			var offset := bone.position - bone.rest.get_origin()
			PoseMath.set_bone(pose, str(bone.name),
				Quaternion(Vector3(0, 0, 1), angle),
				Vector3(offset.x, offset.y, 0.0),
				Vector3(bone.scale.x, bone.scale.y, 1.0))
	if PoseMath.bone_count(pose) == 0:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The skeleton has no bones to capture")
	return {"pose": pose}


## Solve every `aim` entry on top of `pose` and return the resolved pose.
##
## Each entry is `{chain: [root, mid, end], target: [x, y, z], pole?: [x, y, z]}`:
## the end bone's origin lands on `target` (world space) and the mid bone bends
## into the `pole` half-plane, or keeps the base pose's bend without one. The
## skeleton pose is always restored afterwards.
func _apply_aims(resolved: Dictionary, pose: Dictionary, aims) -> Dictionary:
	if not (aims is Array) or (aims as Array).is_empty():
		return {"pose": pose}
	if resolved.kind != "3d":
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "'aim' needs a Skeleton3D")
	var skeleton: Skeleton3D = resolved.node
	var bones: Array = PoseMath.bone_names(pose)
	for aim in aims:
		var entry := _aim_entry(aim)
		if entry.has("error"):
			return entry
		for bone in entry.chain:
			if skeleton.find_bone(str(bone)) < 0:
				return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND,
					"aim chain bone '%s' is not on this skeleton" % str(bone))
			if not bones.has(bone):
				bones.append(bone)
	var snapshot := _pose_snapshot(skeleton)
	for bone in PoseMath.bone_names(pose):
		var index := skeleton.find_bone(bone)
		if index < 0:
			continue
		var rest := skeleton.get_bone_rest(index)
		var absolute := PoseMath.delta_to_pose(
			pose.bones[bone], rest.basis.get_rotation_quaternion(), rest.origin)
		skeleton.set_bone_pose_rotation(index, absolute.rotation)
		skeleton.set_bone_pose_position(index, absolute.position)
		skeleton.set_bone_pose_scale(index, absolute.scale)
	var world := skeleton.global_transform
	var contacts: Array = []
	for aim in aims:
		var entry := _aim_entry(aim)
		var target: Vector3 = world.affine_inverse() * (entry.target as Vector3)
		# The pole is a world point like the target, so it needs the same full
		# inverse: basis.inverse() alone left the skeleton's world translation in
		# the pole, which moved the bend direction on any translated skeleton.
		var pole: Vector3 = world.affine_inverse() * (entry.pole as Vector3)
		var root_index := skeleton.find_bone(entry.chain[0])
		var parent_delta := Transform3D.IDENTITY
		var parent_index := skeleton.get_bone_parent(root_index)
		if parent_index >= 0:
			parent_delta = skeleton.get_bone_global_pose(parent_index) \
				* skeleton.get_bone_global_rest(parent_index).affine_inverse()
		var rest_globals: Array = []
		var base_deltas: Array = []
		for slot in 3:
			var index := skeleton.find_bone(entry.chain[slot])
			rest_globals.append(skeleton.get_bone_global_rest(index))
			base_deltas.append(_pose_delta_rotation(skeleton, index))
		var solved := PoseSolver.solve_chain(rest_globals, parent_delta, base_deltas, target, pole)
		if solved.has("error"):
			_pose_restore(skeleton, snapshot)
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "aim: %s" % str(solved.error))
		for slot in 3:
			var index := skeleton.find_bone(entry.chain[slot])
			# The solver returns rest-relative deltas; the skeleton wants rest * delta.
			var rest_quat: Quaternion = skeleton.get_bone_rest(index).basis.get_rotation_quaternion()
			skeleton.set_bone_pose_rotation(index,
				(rest_quat * (solved.rotations[slot] as Quaternion)).normalized())
		contacts.append({
			"chain": (entry.chain as Array).duplicate(),
			"target": [entry.target.x, entry.target.y, entry.target.z],
			"reach": snappedf(float(solved.reach), 0.0001),
			"clamped": bool(solved.clamped),
		})
	var captured := _capture_pose(resolved, bones)
	_pose_restore(skeleton, snapshot)
	if captured.has("error"):
		return captured
	return {"pose": captured.pose, "contacts": contacts}


## Validate one aim entry into `{chain: Array, target: Vector3, pole: Vector3}`.
func _aim_entry(aim) -> Dictionary:
	if not (aim is Dictionary):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "each aim entry must be an object")
	var chain: Array = (aim as Dictionary).get("chain", [])
	if chain.size() != 3:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"aim.chain needs exactly three bone names (root, mid, end)")
	var names: Array = []
	for bone in chain:
		names.append(str(bone))
	if not (aim as Dictionary).has("target"):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "aim needs 'target': [x, y, z]")
	var target_value = (aim as Dictionary).get("target")
	if not (target_value is Array or target_value is Dictionary or target_value is Vector3):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "aim.target must be [x, y, z]")
	return {
		"chain": names,
		"target": _spec_vector3(target_value),
		"pole": _spec_vector3((aim as Dictionary).get("pole", Vector3.ZERO)),
	}


## Apply a pose as one undo action. `blend` lerps from the current pose.
func _apply_pose(resolved: Dictionary, pose: Dictionary, blend: float, reset_first: bool) -> Dictionary:
	var skeleton: Node = resolved.node
	var names := {}
	for index in skeleton.get_bone_count():
		var name: String = skeleton.get_bone_name(index) if skeleton is Skeleton3D else str(skeleton.get_bone(index).name)
		names[name] = index
	var missing: Array = []
	var matched := {}
	for bone in PoseMath.bone_names(pose):
		if names.has(bone): matched[names[bone]] = pose.bones[bone]
		else: missing.append(bone)
	if matched.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The pose matches no bones on the target skeleton")
	if _dry_run: return {"applied": matched.size(), "missing": missing}
	var undo_ready := _require_undo("pose_apply")
	if not undo_ready.is_empty(): return undo_ready
	_create_scene_pinned_action("MCP: Apply pose")
	var undo := ToolContext.undo_redo
	for level in _instance_levels(skeleton):
		undo.add_do_method(level.parent, "set_editable_instance", level.instance, true)
		undo.add_undo_method(level.parent, "set_editable_instance", level.instance, false)
	# Resolve all final values before committing. Reset-first blends from rest;
	# Undo restores each original pose once, including unlisted reset bones.
	for index in skeleton.get_bone_count():
		if not reset_first and not matched.has(index): continue
		if skeleton is Skeleton3D:
			var rig := skeleton as Skeleton3D
			var rest := rig.get_bone_rest(index)
			var old_rotation := rig.get_bone_pose_rotation(index)
			var old_position := rig.get_bone_pose_position(index)
			var old_scale := rig.get_bone_pose_scale(index)
			var rotation := rest.basis.get_rotation_quaternion() if reset_first else old_rotation
			var position := rest.origin if reset_first else old_position
			var scale := rest.basis.get_scale() if reset_first else old_scale
			if matched.has(index):
				var absolute := PoseMath.delta_to_pose(matched[index], rest.basis.get_rotation_quaternion(), rest.origin)
				rotation = rotation.slerp(absolute.rotation, blend)
				position = position.lerp(absolute.position, blend)
				scale = scale.lerp(absolute.scale, blend)
			undo.add_do_method(rig, "set_bone_pose_rotation", index, rotation)
			undo.add_do_method(rig, "set_bone_pose_position", index, position)
			undo.add_do_method(rig, "set_bone_pose_scale", index, scale)
			undo.add_undo_method(rig, "set_bone_pose_rotation", index, old_rotation)
			undo.add_undo_method(rig, "set_bone_pose_position", index, old_position)
			undo.add_undo_method(rig, "set_bone_pose_scale", index, old_scale)
		else:
			var bone := (skeleton as Skeleton2D).get_bone(index)
			var before := bone.transform
			var after := bone.rest if reset_first else before
			if matched.has(index):
				var delta: Dictionary = matched[index]
				var offset: Vector3 = delta.position
				var target_scale: Vector3 = delta.scale
				var angle := bone.rest.get_rotation() + _quaternion_to_angle(delta.rotation)
				after = Transform2D(lerp_angle(after.get_rotation(), angle, blend),
					after.get_scale().lerp(Vector2(target_scale.x, target_scale.y), blend),
					after.get_skew(), after.origin.lerp(bone.rest.origin + Vector2(offset.x, offset.y), blend))
			undo.add_do_method(bone, "set_transform", after)
			undo.add_undo_method(bone, "set_transform", before)
	undo.commit_action()
	return {"applied": matched.size(), "missing": missing}


## Resolve a pose from `pose` (inline), `name` (pose dir) or `path`, with an
## optional key prefix ("from"/"to" for pose_blend).
func _resolve_pose(params: Dictionary, prefix: String = "") -> Dictionary:
	var key := prefix if prefix.is_empty() else prefix
	var inline = params.get("pose") if prefix.is_empty() else params.get("%s_pose" % key)
	var shorthand := ""
	if not prefix.is_empty():
		var bare = params.get(key)
		if bare is String:
			shorthand = str(bare)
		elif inline == null:
			inline = bare
	if inline is Dictionary and not (inline as Dictionary).is_empty():
		var decoded := PoseMath.from_json(inline)
		if decoded.has("error"):
			return decoded
		return {"pose": decoded.pose, "source": "inline"}
	var name := str(params.get("name", "")) if prefix.is_empty() else str(params.get("%s_name" % key, shorthand))
	var path := str(params.get("path", "")) if prefix.is_empty() else str(params.get("%s_path" % key, ""))
	if path.is_empty() and not name.is_empty():
		path = "%s/%s.json" % [_pose_dir(params), name]
	if path.is_empty():
		return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM,
			"Pass a pose as 'pose' (inline), 'name' (saved pose) or 'path' (file)")
	if not FileAccess.file_exists(path):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Pose file not found: %s" % path)
	var raw := _read_json(path)
	if raw.has("error"):
		return raw
	var loaded := PoseMath.from_json(raw.data)
	if loaded.has("error"):
		return ErrorCodes.make(loaded.error.code, "%s: %s" % [path, str(loaded.error.message)])
	return {"pose": loaded.pose, "source": path}


## Pose files live in res://animation_toolkit/poses by default; `pose_dir`
## redirects them (tests use a scratch directory).
static func _pose_dir(params: Dictionary) -> String:
	var directory := str(params.get("pose_dir", POSE_DIR))
	return directory if not directory.is_empty() else POSE_DIR

func _write_pose_file(path: String, pose: Dictionary, overwrite: bool) -> Dictionary:
	# A pose path is a caller's string, so it is confined to the toolkit's own
	# directory before anything touches the disk.
	var problem := ValueCodec.check_write_path(path)
	if not problem.is_empty():
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, problem)
	# A dry run reports the path it WOULD write and leaves the disk alone. The
	# pose still comes back in the reply, so the caller loses nothing.
	if not overwrite and FileAccess.file_exists(path):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"%s already exists. Pass overwrite=true to replace it." % path)
	if _dry_run:
		return {"ok": true, "dry_run": true}
	var directory := path.get_base_dir()
	if not directory.is_empty() and not DirAccess.dir_exists_absolute(directory):
		var made := DirAccess.make_dir_recursive_absolute(directory)
		if made != OK:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"Cannot create %s (%s)" % [directory, error_string(made)])
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
	file.store_string(JSON.stringify(PoseMath.to_json(pose), "  "))
	file.close()
	return {"ok": true}


func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
			"Cannot read %s (%s)" % [path, error_string(FileAccess.get_open_error())])
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s is not valid JSON" % path)
	return {"data": json.data}


static func _pose_weight(params: Dictionary, name: String, fallback: float) -> Dictionary:
	var value: Variant = params.get(name, fallback)
	if not (value is int or value is float) or not is_finite(float(value)):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s must be a finite number" % name)
	return {"value": clampf(float(value), 0.0, 1.0)}


func _bone_rest(skeleton: Skeleton3D, bone: String) -> Dictionary:
	var index := skeleton.find_bone(bone)
	if index < 0:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Bone '%s' not found" % bone)
	var rest := skeleton.get_bone_rest(index)
	return {"rotation": rest.basis.get_rotation_quaternion(), "position": rest.origin}


func _bone_rest_2d(skeleton: Skeleton2D, bone: String) -> Dictionary:
	for index in skeleton.get_bone_count():
		var candidate := skeleton.get_bone(index)
		if str(candidate.name) == bone:
			return {"angle": candidate.rest.get_rotation(), "position": candidate.rest.get_origin()}
	return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Bone '%s' not found" % bone)


## Track paths in the scene's clips that name bones this skeleton does not have.
func _bone_track_issues(resolved: Dictionary) -> Array:
	var issues: Array = []
	var scene_root := EditorInterface.get_edited_scene_root()
	if scene_root == null:
		return issues
	var bone_names := {}
	if resolved.kind == "3d":
		var skeleton: Skeleton3D = resolved.node
		for index in skeleton.get_bone_count():
			bone_names[skeleton.get_bone_name(index)] = true
	else:
		var skeleton_2d: Skeleton2D = resolved.node
		for index in skeleton_2d.get_bone_count():
			bone_names[str(skeleton_2d.get_bone(index).name)] = true
	for player in scene_root.find_children("*", "AnimationPlayer", true, false):
		var animation_player := player as AnimationPlayer
		var player_root := ValueCodec.player_root_node(animation_player)
		if player_root == null:
			continue
		for library_name in animation_player.get_animation_library_list():
			var library := animation_player.get_animation_library(library_name)
			if library == null:
				continue
			for clip_name in library.get_animation_list():
				var anim: Animation = library.get_animation(clip_name)
				for index in anim.get_track_count():
					var path := str(anim.track_get_path(index))
					var node_part := ClipSpec.node_path_of(path)
					if player_root.get_node_or_null(NodePath(node_part)) != resolved.node:
						continue
					var bone := ClipSpec.property_of(path)
					if bone.is_empty() or bone_names.has(bone):
						continue
					issues.append({"severity": "warning", "code": "unknown_bone",
						"message": "clip '%s' animates bone '%s', which this skeleton does not have"
							% [clip_name, bone]})
	return issues


static func _quaternion_to_angle(q: Quaternion) -> float:
	return q.get_euler().z


# --- chain spec helpers -----------------------------------------------------

## Validate a bone spec: unique names, known parents (in the spec or already on
## the skeleton), no parent cycles.
static func _validate_bone_spec(spec: Array, existing_names: Dictionary = {}) -> Dictionary:
	var names: Array = []
	for index in spec.size():
		if not (spec[index] is Dictionary):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "bones[%d] must be an object" % index)
		var name := str((spec[index] as Dictionary).get("name", ""))
		if name.is_empty():
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "bones[%d] needs a 'name'" % index)
		# A bone name ends up inside every track path that touches it
		# (`Skeleton3D:<bone>:quaternion`). '/' or ':' there makes the path parse
		# as a different node path, so the clip's tracks would silently point at
		# the wrong thing. '.' is fine and is what real rigs use (B-upperArm.L).
		for forbidden in ["/", ":"]:
			if name.contains(str(forbidden)):
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
					"bones[%d] name '%s' contains '%s', which breaks the `Skeleton3D:<bone>:<property>` track path. Rename it (dots are fine)." % [index, name, str(forbidden)])
		if names.has(name):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Duplicate bone name '%s'" % name)
		names.append(name)
	for index in spec.size():
		var bone: Dictionary = spec[index]
		var bone_name := str(bone.name)
		var parent_name := str(bone.get("parent", ""))
		if parent_name.is_empty():
			continue
		if not names.has(parent_name) and not existing_names.has(parent_name):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"bones[%d] ('%s') has unknown parent '%s'" % [index, bone_name, parent_name])
		var cursor := parent_name
		var hops := 0
		while not cursor.is_empty() and hops <= names.size():
			if cursor == bone_name:
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
					"bones[%d] ('%s') has a parent cycle" % [index, bone_name])
			if existing_names.has(cursor):
				break
			var entry := _spec_entry(spec, cursor)
			cursor = str(entry.get("parent", "")) if not entry.is_empty() else ""
			hops += 1
	return {"names": names}


static func _spec_entry(spec: Array, name: String) -> Dictionary:
	for entry in spec:
		if str((entry as Dictionary).get("name", "")) == name:
			return entry
	return {}


static func _chain_transform_error(bone: Dictionary, kind: String) -> String:
	for field in ["position", "rotation", "scale"]:
		if not bone.has(field): continue
		var value: Variant = bone[field]
		if field == "rotation" and kind == "2d" and (value is int or value is float):
			if not is_finite(float(value)): return "rotation must be finite"
			continue
		var parts: Array = []
		if value is Vector3: parts = [value.x, value.y, value.z]
		elif value is Vector2 and kind == "2d": parts = [value.x, value.y]
		elif value is Array and value.size() >= 2 and value.size() <= 3: parts = value
		elif value is Dictionary:
			for component in ["x", "y", "z"]:
				if value.has(component): parts.append(value[component])
		if parts.is_empty(): return "%s must contain numeric vector components" % field
		for component in parts:
			if not (component is int or component is float) or not is_finite(float(component)):
				return "%s must contain finite numeric components" % field
			if field == "scale" and is_zero_approx(float(component)): return "scale components must be nonzero"
	for field in ["length", "skew"]:
		if not bone.has(field): continue
		var value: Variant = bone[field]
		if not (value is int or value is float) or not is_finite(float(value)):
			return "%s must be finite" % field
		if field == "length" and float(value) <= 0.0: return "length must be positive"
	return ""


## Bone rest from a spec entry: position/scale as arrays or dicts, rotation in
## degrees (3D: XYZ euler, 2D: about Z).
static func _spec_rest_3d(bone: Dictionary) -> Transform3D:
	if bone.get("_source_rest") is Transform3D: return bone._source_rest
	var origin := _spec_vector3(bone.get("position", null))
	var rotation := _spec_vector3(bone.get("rotation", null))
	var scale := _spec_vector3(bone.get("scale", null), Vector3.ONE)
	return Transform3D(Basis.from_euler(rotation * (PI / 180.0)).scaled(scale), origin)


static func _spec_rest_2d(bone: Dictionary) -> Transform2D:
	if bone.get("_source_rest") is Transform2D: return bone._source_rest
	return Transform2D(deg_to_rad(_spec_rotation_2d(bone)), _spec_vector2(bone.get("scale"), Vector2.ONE), float(bone.get("skew", 0.0)), _spec_vector2(bone.get("position")))


static func _spec_rotation_2d(bone: Dictionary) -> float:
	var value = bone.get("rotation", null)
	if value == null:
		return 0.0
	if value is float or value is int:
		return float(value)
	return _spec_vector3(value).z


static func _spec_vector2(value, fallback := Vector2.ZERO) -> Vector2:
	if value == null:
		return fallback
	if value is Vector2:
		return value
	if value is Array:
		var parts: Array = value
		return Vector2(
			float(parts[0]) if parts.size() > 0 else fallback.x,
			float(parts[1]) if parts.size() > 1 else fallback.y)
	if value is Dictionary:
		return Vector2(
			float((value as Dictionary).get("x", fallback.x)),
			float((value as Dictionary).get("y", fallback.y)))
	return fallback


## Setup calls for one Bone2D: rest (and its pose), manual length.
static func _bone_2d_setup(bone: Dictionary) -> Array:
	var rest := _spec_rest_2d(bone)
	return [
		{"property": "rest", "value": rest},
		{"property": "transform", "value": rest},
		{"method": "set_autocalculate_length_and_angle", "args": [false]},
		{"method": "set_length", "args": [float(bone.get("length", 32.0))]},
	]


## Local transform of a subtree node, in the shape the bone spec takes.
static func _node_offset(node: Node, kind: String) -> Variant:
	if kind == "2d" and node is Node2D:
		return (node as Node2D).position
	if node is Node3D:
		return (node as Node3D).position
	return Vector3.ZERO


static func _node_rotation(node: Node, kind: String) -> Variant:
	if kind == "2d" and node is Node2D:
		return (node as Node2D).rotation_degrees
	if node is Node3D:
		return (node as Node3D).rotation_degrees
	return Vector3.ZERO


## World position of a 3D chain's tip: the end bone's first child, or a 10 cm
## virtual tip along the bone when it has no child. Read from the global *rest*
## frame, so a default marker does not land wherever the editor happened to be
## playing or posing.
func _bone_tip_3d(skeleton: Skeleton3D, bone_index: int) -> Dictionary:
	var children := skeleton.get_bone_children(bone_index)
	if not children.is_empty():
		return {"position": skeleton.global_transform * skeleton.get_bone_global_rest(children[0]).origin, "warning": null}
	var pose := skeleton.get_bone_global_rest(bone_index)
	var tip := pose.origin + pose.basis.y.normalized() * 0.1
	return {
		"position": skeleton.global_transform * tip,
		"warning": "the end bone '%s' has no child bone, so the target uses a 10 cm virtual tip - move it where it belongs" % skeleton.get_bone_name(bone_index),
	}


# --- modifier enum helpers --------------------------------------------------

## Scene path of an existing node or a not-yet-parented generated node.
static func _planned_modifier_path(node: Node, parent: Node, scene_root: Node) -> String:
	if node.is_inside_tree(): return ValueCodec.from_node(node, scene_root)
	return ValueCodec.from_node(parent, scene_root).path_join(str(node.name))


## NodePath from a modifier (a child of `skeleton`) to a target node. Generated
## targets land under target_parent; existing targets retain their scene path.
static func _modifier_target_path(skeleton: Skeleton3D, modifier: Node, target: Node, target_parent: Node) -> NodePath:
	if target.is_inside_tree() and modifier.is_inside_tree():
		return modifier.get_path_to(target)
	# The modifier is not in the tree yet, so the path is derived from the skeleton
	# (where the modifier will hang) to the target, and needs one `..` more.
	#
	# A target the op CREATES is not in the tree either, so its path is built from
	# the parent it is about to be added to plus its name. The old code used the
	# target's bare name against the scene root, which resolved only for a marker
	# placed directly there: a target the caller pointed at (say
	# Rig/Targets/HandTarget) produced a path to some other node, and the modifier
	# drove nothing.
	var relative := ""
	if target.is_inside_tree():
		relative = str(skeleton.get_path_to(target))
	elif target_parent != null and target_parent.is_inside_tree():
		relative = "%s/%s" % [str(skeleton.get_path_to(target_parent)), str(target.name)]
	if relative == ".": return NodePath("..")
	if relative.is_empty():
		return NodePath(str(target.name))
	return NodePath("../%s" % relative)


## "x" / "y" / "z" / "all" / "custom" -> SkeletonModifier3D.RotationAxis, or -1.
static func _rotation_axis(value: String) -> int:
	match value.to_lower():
		"x": return SkeletonModifier3D.ROTATION_AXIS_X
		"y": return SkeletonModifier3D.ROTATION_AXIS_Y
		"z": return SkeletonModifier3D.ROTATION_AXIS_Z
		"all": return SkeletonModifier3D.ROTATION_AXIS_ALL
		"custom": return SkeletonModifier3D.ROTATION_AXIS_CUSTOM
	return -1


## "world_origin" / "node" / "bone" -> SpringBoneSimulator3D.CenterFrom, or -1.
static func _spring_center_from(value: String) -> int:
	match value.to_lower():
		"world_origin": return SpringBoneSimulator3D.CENTER_FROM_WORLD_ORIGIN
		"node": return SpringBoneSimulator3D.CENTER_FROM_NODE
		"bone": return SpringBoneSimulator3D.CENTER_FROM_BONE
	return -1


## "+x" / "-y" ... -> SkeletonModifier3D.BoneAxis, or -1.
static func _bone_axis(value: String) -> int:
	match value.to_lower().replace(" ", ""):
		"+x": return SkeletonModifier3D.BONE_AXIS_PLUS_X
		"-x": return SkeletonModifier3D.BONE_AXIS_MINUS_X
		"+y": return SkeletonModifier3D.BONE_AXIS_PLUS_Y
		"-y": return SkeletonModifier3D.BONE_AXIS_MINUS_Y
		"+z": return SkeletonModifier3D.BONE_AXIS_PLUS_Z
		"-z": return SkeletonModifier3D.BONE_AXIS_MINUS_Z
	return -1


static func _bone_axis_vector(axis: int) -> Vector3:
	match axis:
		SkeletonModifier3D.BONE_AXIS_PLUS_X: return Vector3.RIGHT
		SkeletonModifier3D.BONE_AXIS_MINUS_X: return Vector3.LEFT
		SkeletonModifier3D.BONE_AXIS_PLUS_Y: return Vector3.UP
		SkeletonModifier3D.BONE_AXIS_MINUS_Y: return Vector3.DOWN
		SkeletonModifier3D.BONE_AXIS_PLUS_Z: return Vector3.BACK
		SkeletonModifier3D.BONE_AXIS_MINUS_Z: return Vector3.FORWARD
	return Vector3.BACK


## "self" / "bone" / "external_node" -> LookAtModifier3D.OriginFrom, or -1.
static func _look_at_origin_from(value: String) -> int:
	match value.to_lower():
		"self": return LookAtModifier3D.ORIGIN_FROM_SELF
		"bone": return LookAtModifier3D.ORIGIN_FROM_SPECIFIC_BONE
		"external_node": return LookAtModifier3D.ORIGIN_FROM_EXTERNAL_NODE
	return -1


## "x" / "y" / "z" -> Vector3.Axis, or -1.
static func _vector_axis(value: String) -> int:
	match value.to_lower():
		"x": return Vector3.AXIS_X
		"y": return Vector3.AXIS_Y
		"z": return Vector3.AXIS_Z
	return -1


## Deepest last child of a bone (the natural spring end when none is given).
static func _last_descendant(skeleton: Skeleton3D, bone_index: int) -> String:
	var current := bone_index
	while true:
		var children := skeleton.get_bone_children(current)
		if children.is_empty():
			break
		current = children[children.size() - 1]
	return skeleton.get_bone_name(current)


## Build or load the SkeletonProfile a retarget modifier matches bones by, and
## report which of its bones exist in both skeletons.
func _resolve_retarget_profile(params: Dictionary, source: Skeleton3D, target: Skeleton3D) -> Dictionary:
	var spec := str(params.get("profile", "auto"))
	var profile: SkeletonProfile = null
	var profile_source := spec
	if spec.is_empty() or spec == "auto":
		profile = SkeletonProfile.new()
		var count := source.get_bone_count()
		profile.set_bone_size(count)
		var root_name := ""
		for index in count:
			var bone_name := source.get_bone_name(index)
			profile.set_bone_name(index, bone_name)
			var parent_index := source.get_bone_parent(index)
			profile.set_bone_parent(index, "" if parent_index < 0 else source.get_bone_name(parent_index))
			if parent_index < 0 and root_name.is_empty():
				root_name = bone_name
		if not root_name.is_empty():
			profile.set_root_bone(root_name)
			profile.set_scale_base_bone(root_name)
		profile_source = "auto"
	elif spec == "humanoid":
		if not ClassDB.can_instantiate("SkeletonProfileHumanoid"):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"SkeletonProfileHumanoid is not available in this Godot build")
		profile = ClassDB.instantiate("SkeletonProfileHumanoid")
		profile_source = "humanoid"
	elif spec.begins_with("res://"):
		if not ResourceLoader.exists(spec):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Profile not found: %s" % spec)
		var loaded = load(spec)
		if not (loaded is SkeletonProfile):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "%s is not a SkeletonProfile" % spec)
		profile = loaded
	else:
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE,
			"Invalid profile '%s'. Valid: auto, humanoid, or a res:// path to a SkeletonProfile" % spec)
	var mapped: Array = []
	var unmapped: Array = []
	for index in profile.get_bone_size():
		var bone_name := str(profile.get_bone_name(index))
		if source.find_bone(bone_name) >= 0 and target.find_bone(bone_name) >= 0:
			mapped.append(bone_name)
		else:
			unmapped.append(bone_name)
	# Bones that only one side has, and mapped bones whose parents disagree:
	# both mean the modifier will drive a different shape than the source.
	var source_only: Array = []
	var target_only: Array = []
	for index in source.get_bone_count():
		var bone_name := str(source.get_bone_name(index))
		if target.find_bone(bone_name) < 0:
			source_only.append(bone_name)
	for index in target.get_bone_count():
		var bone_name := str(target.get_bone_name(index))
		if source.find_bone(bone_name) < 0:
			target_only.append(bone_name)
	var topology: Array = []
	for bone_name in mapped:
		var source_parent := source.get_bone_parent(source.find_bone(str(bone_name)))
		var target_parent := target.get_bone_parent(target.find_bone(str(bone_name)))
		var source_parent_name := "" if source_parent < 0 else str(source.get_bone_name(source_parent))
		var target_parent_name := "" if target_parent < 0 else str(target.get_bone_name(target_parent))
		if source_parent_name != target_parent_name:
			topology.append("%s: source parent '%s' vs target parent '%s'" % [
				str(bone_name), source_parent_name, target_parent_name])
	return {
		"profile": profile,
		"source": profile_source,
		"mapped": mapped,
		"unmapped": unmapped,
		"source_only": source_only,
		"target_only": target_only,
		"topology": topology,
	}


## Bones a map has to cover or the modifier cannot pose the body: the roles both
## skeletons actually have, hips first and then the leg chain. A role only the
## source has is not a gap - retargeting onto a reduced proxy skeleton (Godot
## explicitly supports dummy bones for that) is a legitimate setup.
func _retarget_missing_core(mapped: Array, source: Skeleton3D, target: Skeleton3D) -> Array:
	var source_names: Array = []
	for index in source.get_bone_count():
		source_names.append(str(source.get_bone_name(index)))
	var source_roles := (RigAnalysis.detect_roles(source_names) as Dictionary).get("roles", {}) as Dictionary
	var target_names: Array = []
	for index in target.get_bone_count():
		target_names.append(str(target.get_bone_name(index)))
	var target_roles := (RigAnalysis.detect_roles(target_names) as Dictionary).get("roles", {}) as Dictionary
	var required: Array = []
	for key in ["hips", "thigh_l", "thigh_r", "shin_l", "shin_r"]:
		var bone_name := str(source_roles.get(key, ""))
		if bone_name.is_empty() or not required.has(bone_name):
			continue
		# Both sides need the role, and it has to be the same bone, or there is
		# nothing to map it to.
		if str(target_roles.get(key, "")) != bone_name:
			continue
		required.append(bone_name)
	var missing: Array = []
	for bone_name in required:
		if not mapped.has(bone_name):
			missing.append(bone_name)
	return missing
