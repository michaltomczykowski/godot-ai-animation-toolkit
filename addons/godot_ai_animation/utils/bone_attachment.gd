@tool
extends RefCounted

const ErrorCodes := preload("res://addons/godot_ai_animation/utils/error_codes.gd")
const ValueCodec := preload("res://addons/godot_ai_animation/utils/value_codec.gd")
const RUNTIME_TEMPLATE := "res://addons/godot_ai_animation/runtime/external_bone_follower_v1.gd"
const PROJECT_RUNTIME := "res://animation_toolkit/runtime/external_bone_follower_v1.gd"
const MAX_BONE_HINTS := 20
const MAX_BONE_HINT_LENGTH := 120

var _undo_redo: EditorUndoRedoManager


func _init(undo_redo: EditorUndoRedoManager) -> void:
	_undo_redo = undo_redo


func attach_to_bone_3d(params: Dictionary) -> Dictionary:
	for key in ["prop_path", "skeleton_path", "bone_name", "scene_file"]:
		var value: Variant = params.get(key, "")
		if value is not String:
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "%s must be a string" % key)
		if key != "scene_file" and String(value).is_empty():
			return ErrorCodes.make(ErrorCodes.MISSING_REQUIRED_PARAM, "Missing required param: %s" % key)
	var offset := _parse_bone_grip(params.get("grip_offset", {}))
	if offset.has("error"):
		return offset

	for flag in ["allow_project_runtime", "dry_run"]:
		if params.has(flag) and params[flag] is not bool:
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "%s must be a boolean" % flag)
	var dry_run: bool = params.get("dry_run", false)
	var root := EditorInterface.get_edited_scene_root()
	if root == null or _undo_redo == null:
		return ErrorCodes.make(ErrorCodes.EDITOR_NOT_READY, "Open an editable scene with the toolkit enabled.")
	if not str(params.get("scene_file", "")).is_empty() and params.scene_file != root.scene_file_path:
		return ErrorCodes.make(ErrorCodes.EDITED_SCENE_MISMATCH, "The active scene differs from scene_file.")
	var node := ValueCodec.resolve_scene_path(params.prop_path, root)
	var target := ValueCodec.resolve_scene_path(params.skeleton_path, root)
	if node == null or target == null:
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, "Check prop_path and skeleton_path in the edited scene.")
	if node == root:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Cannot attach the scene root.")
	if not root.is_ancestor_of(node):
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, "path must resolve within the edited scene: %s" % params.prop_path)
	if target != root and not root.is_ancestor_of(target):
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, "skeleton_path must resolve within the edited scene: %s" % params.skeleton_path)
	if node is not Node3D or target is not Skeleton3D:
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "path (%s) must identify a Node3D and skeleton_path (%s) must identify a Skeleton3D" % [params.prop_path, params.skeleton_path])
	var prop := node as Node3D
	var skeleton := target as Skeleton3D
	if prop == skeleton or prop.is_ancestor_of(skeleton) or prop.top_level:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Cannot attach %s to %s: the prop must not be top_level, the skeleton itself, or an ancestor of the skeleton" % [params.prop_path, params.skeleton_path])
	var skeleton_world := skeleton.get_world_3d()
	if prop.get_world_3d() != skeleton_world:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Prop %s and skeleton %s must share a World3D" % [params.prop_path, params.skeleton_path])
	if not _has_scene_owners(skeleton, root):
		return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, "skeleton_path must identify a skeleton persisted in the edited scene: %s" % params.skeleton_path)
	var write_error := _writable_error(prop, root)
	if not write_error.is_empty():
		return write_error
	if prop.owner != root:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Only locally placed props can be reparented.")
	var old_parent := prop.get_parent()
	var old_index := prop.get_index()
	if (
		not _has_scene_owners(prop, root) or old_index < 0
		or old_index >= old_parent.get_child_count() or old_parent.get_child(old_index) != prop
	):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "path must identify a movable scene-owned node: %s" % params.prop_path)

	var bone_name := String(params.bone_name)
	var bone_idx := skeleton.find_bone(bone_name)
	if bone_idx < 0:
		return _missing_bone_error(skeleton, params.skeleton_path, bone_name)
	var attachment := old_parent as BoneAttachment3D
	var original := prop.transform
	var local_scale := prop.scale
	var position: Vector3 = offset.position
	var rotation: Vector3 = offset.rotation
	var target_basis := Basis.from_euler(rotation, prop.rotation_order) * Basis.from_scale(local_scale)
	if not target_basis.is_finite():
		return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "grip_offset and the local scale of %s must produce a finite transform" % params.prop_path)

	if (
		attachment != null and not attachment.override_pose and attachment.bone_name == bone_name
		and attachment.bone_idx == bone_idx and attachment.get_skeleton() == skeleton
		and (not attachment.top_level or attachment.use_external_skeleton)
	):
		var grip_changed := original.origin != position or not original.basis.is_equal_approx(target_basis)
		if attachment.use_external_skeleton and not _is_project_follower(attachment):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS,
				"The existing external attachment has a different runtime. Move the prop to a local parent before using the toolkit follower.")
		if grip_changed and not dry_run:
			_undo_redo.create_action("Adjust bone grip for %s" % prop.name, UndoRedo.MERGE_DISABLE, root)
			_record_bone_grip(prop, position, rotation, local_scale, original)
			_undo_redo.commit_action()
		return _result(ValueCodec.from_node(prop, root), ValueCodec.from_node(attachment, root), skeleton, root, bone_name, grip_changed, attachment.use_external_skeleton, dry_run)

	# Locked instance internals cannot store a local child. Walk up to the
	# nearest ancestor whose children the edited scene can save.
	var parent: Node = skeleton
	while not _writable_error(parent, root).is_empty():
		if parent.owner == root:
			return ErrorCodes.make(ErrorCodes.NODE_NOT_FOUND, "The path to skeleton %s crosses a local node beneath a locked instance that would be lost on save" % params.skeleton_path)
		parent = parent.get_parent()
	if parent.get_viewport().find_world_3d() != skeleton_world:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "No writable attachment parent shares the World3D of skeleton %s" % params.skeleton_path)

	# Only owners outside the moved subtree are cleared by remove_child.
	# Instance sub-scenes and intentionally unowned children keep their owners.
	var external_owners: Dictionary[Node, Node] = {prop: prop.owner}
	for child in _collect_descendants(prop, true):
		var owner := child.owner
		if owner == null or owner == prop or prop.is_ancestor_of(owner):
			continue
		if owner != parent and not owner.is_ancestor_of(parent):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Moving %s would detach %s from its scene owner" % [params.prop_path, ValueCodec.from_node(child, root)])
		external_owners[child] = owner

	var inherited_error := _bone_attachment_inherited_error(prop, root)
	if not inherited_error.is_empty():
		return inherited_error

	var attachment_name := String(prop.name) + "Attachment"
	var preferred := attachment_name
	var suffix := 2
	while parent.has_node(NodePath(attachment_name)):
		attachment_name = preferred + str(suffix)
		suffix += 1
	var attachment_path := ValueCodec.from_node(parent, root) + "/" + attachment_name
	var external := parent != skeleton
	var result := _result(attachment_path + "/" + str(prop.name), attachment_path, skeleton, root, bone_name, true, external, dry_run)
	var runtime: Dictionary = {}
	if external:
		runtime = _project_runtime(dry_run, bool(params.get("allow_project_runtime", false)))
		if runtime.has("error"):
			return runtime
		result.data["runtime_file_created"] = runtime.get("created", false)
		result.data["runtime_file_planned"] = runtime.get("planned", false)
	if dry_run:
		return result
	attachment = BoneAttachment3D.new()
	attachment.name = attachment_name
	attachment.bone_name = bone_name
	if external:
		attachment.external_skeleton = NodePath("../" + str(parent.get_path_to(skeleton)))
		attachment.use_external_skeleton = true
		attachment.set_script(runtime.script)

	# Every history target is a native node, so undo remains valid after the
	# handler is freed. Only the new attachment needs a do reference.
	_undo_redo.create_action("MCP: Attach %s to %s" % [prop.name, bone_name], UndoRedo.MERGE_DISABLE, root)
	_undo_redo.add_do_method(parent, "add_child", attachment)
	_undo_redo.add_do_method(attachment, "set_owner", root)
	_undo_redo.add_do_method(old_parent, "remove_child", prop)
	_undo_redo.add_do_method(attachment, "add_child", prop)
	for child in external_owners:
		_undo_redo.add_do_method(child, "set_owner", external_owners[child])
	_undo_redo.add_do_reference(attachment)
	_undo_redo.add_undo_method(attachment, "remove_child", prop)
	_undo_redo.add_undo_method(old_parent, "add_child", prop)
	_undo_redo.add_undo_method(old_parent, "move_child", prop, old_index)
	for child in external_owners:
		_undo_redo.add_undo_method(child, "set_owner", external_owners[child])
	_record_bone_grip(prop, position, rotation, local_scale, original)
	_undo_redo.add_undo_method(parent, "remove_child", attachment)
	_undo_redo.commit_action()
	return result


static func _bone_attachment_inherited_error(prop: Node3D, root: Node) -> Dictionary:
	var scene_file := root.scene_file_path
	if scene_file.is_empty() or EditorInterface.get_unsaved_scenes().has(scene_file):
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Save the current scene first so the toolkit can verify which nodes are inherited.")
	var packed := ResourceLoader.load(scene_file, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Could not verify the scene's saved inheritance.")
	var path := String(root.get_path_to(prop)).trim_prefix("./")
	var base := packed.get_state().get_base_scene_state()
	while base != null:
		for index in range(1, base.get_node_count()):
			if String(base.get_node_path(index)).trim_prefix("./") == path:
				return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Edit the inherited prop in its defining scene %s or use a local prop." % base.get_path())
		base = base.get_base_scene_state()
	return {}


static func _writable_error(node: Node, root: Node) -> Dictionary:
	var current := node
	while current != root:
		if current.owner != null and current.owner != root and not root.is_editable_instance(current.owner):
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Cannot store a local child beneath a locked instance.")
		current = current.get_parent()
	return {}


static func _is_project_follower(attachment: BoneAttachment3D) -> bool:
	var script: Script = attachment.get_script()
	return script != null and script.resource_path == PROJECT_RUNTIME


static func _project_runtime(dry_run: bool, allow: bool) -> Dictionary:
	var exists := FileAccess.file_exists(PROJECT_RUNTIME)
	var source := FileAccess.get_file_as_string(RUNTIME_TEMPLATE)
	if source.is_empty():
		return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "The toolkit runtime template is unavailable.")
	if exists and FileAccess.get_file_as_string(PROJECT_RUNTIME) != source:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "The existing project file differs from the v1 template. Preserve or relocate it before attaching: %s" % PROJECT_RUNTIME)
	if dry_run:
		return {"planned": not exists}
	if not allow:
		return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "This locked rig needs a project-owned follower at %s. Review dry_run and set allow_project_runtime=true." % PROJECT_RUNTIME)
	if not exists:
		if DirAccess.make_dir_recursive_absolute(PROJECT_RUNTIME.get_base_dir()) != OK:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Cannot create the project runtime directory.")
		var copy_error := DirAccess.copy_absolute(RUNTIME_TEMPLATE, PROJECT_RUNTIME)
		if copy_error != OK:
			return ErrorCodes.make(ErrorCodes.INVALID_PARAMS, "Cannot copy the project runtime: %s" % error_string(copy_error))
	var script := ResourceLoader.load(PROJECT_RUNTIME, "GDScript") as GDScript
	if script == null or not script.can_instantiate():
		return ErrorCodes.make(ErrorCodes.OPERATION_UNAVAILABLE, "The project-owned runtime could not load: %s" % PROJECT_RUNTIME)
	return {"script": script, "created": not exists}


# PackedScene skips an unowned ancestor's entire subtree.
static func _has_scene_owners(node: Node, root: Node) -> bool:
	var current := node
	while current != root:
		if current.owner == null:
			return false
		current = current.get_parent()
	return true


static func _parse_bone_grip(value: Variant) -> Dictionary:
	if value is not Dictionary:
		return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "grip_offset must be an object")
	for key in value:
		if key not in ["position", "rotation_degrees"]:
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "Unknown grip_offset key: %s" % str(key))
	var offset := {}
	for key in ["position", "rotation_degrees"]:
		var raw: Variant = value.get(key, [0, 0, 0])
		var components: Array = []
		if raw is Array and raw.size() == 3:
			components = raw
		elif raw is Dictionary and raw.size() == 3 and raw.has_all(["x", "y", "z"]):
			components = [raw.x, raw.y, raw.z]
		else:
			return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "grip_offset.%s must have three components" % key)
		for component in components:
			if component is not int and component is not float:
				return ErrorCodes.make(ErrorCodes.WRONG_TYPE, "grip_offset.%s must contain numbers" % key)
		var vector := Vector3(components[0], components[1], components[2])
		if not vector.is_finite():
			return ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "grip_offset.%s must contain only finite Vector3 values" % key)
		offset[key] = vector
	var degrees: Vector3 = offset.rotation_degrees
	return {"position": offset.position, "rotation": Vector3(deg_to_rad(degrees.x), deg_to_rad(degrees.y), deg_to_rad(degrees.z))}


static func _missing_bone_error(skeleton: Skeleton3D, path: String, bone_name: String) -> Dictionary:
	var count := skeleton.get_bone_count()
	var names: Array[String] = []
	for index in mini(count, MAX_BONE_HINTS):
		var name := skeleton.get_bone_name(index)
		names.append(name.left(MAX_BONE_HINT_LENGTH) + "…" if name.length() > MAX_BONE_HINT_LENGTH else name)
	var result := ErrorCodes.make(ErrorCodes.VALUE_OUT_OF_RANGE, "Bone %s was not found in skeleton %s" % [bone_name, path])
	result.error.data = {"available_bones": names, "bone_count": count}
	return result


func _record_bone_grip(prop: Node3D, position: Vector3, rotation: Vector3, local_scale: Vector3, original: Transform3D) -> void:
	_undo_redo.add_do_property(prop, "position", position)
	_undo_redo.add_do_property(prop, "rotation", rotation)
	_undo_redo.add_do_property(prop, "scale", local_scale)
	# A raw transform assignment can change the decomposition of signed scales.
	# Restore the saved components when they reproduce the exact original basis.
	var original_rotation := prop.rotation
	if Basis.from_euler(original_rotation, prop.rotation_order) * Basis.from_scale(local_scale) == original.basis:
		_undo_redo.add_undo_property(prop, "position", original.origin)
		_undo_redo.add_undo_property(prop, "rotation", original_rotation)
		_undo_redo.add_undo_property(prop, "scale", local_scale)
	else:
		_undo_redo.add_undo_property(prop, "transform", original)


static func _result(prop: String, attachment: String, skeleton: Skeleton3D, root: Node, bone: String, changed: bool, external: bool, dry_run: bool) -> Dictionary:
	return {"data": {
		"prop_path": prop, "attachment_path": attachment, "skeleton_path": ValueCodec.from_node(skeleton, root),
		"bone_name": bone, "changed": changed and not dry_run, "would_change": changed,
		"undoable": changed and not dry_run, "dry_run": dry_run, "external": external,
		"runtime_path": PROJECT_RUNTIME if external else "", "runtime_version": 1 if external else 0,
	}}


static func _collect_descendants(node: Node, include_internal: bool = false) -> Array[Node]:
	var out: Array[Node] = []
	for child in node.get_children(include_internal):
		out.append(child)
		out.append_array(_collect_descendants(child, include_internal))
	return out
