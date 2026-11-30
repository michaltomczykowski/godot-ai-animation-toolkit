# Op index (generated)

Generated from `registry/op_registry.gd` by `tools/gen_docs.ps1` — do not edit by hand.

Scene-writing operations use editor undo when supported; direct file writes and read-only calls have different effects. Every operation returns the same
error codes as the core tools (`INVALID_PARAMS`, `VALUE_OUT_OF_RANGE`,
`WRONG_TYPE`, `NODE_NOT_FOUND`, `PROPERTY_NOT_ON_CLASS`, `EDITOR_NOT_READY`, `OPERATION_UNAVAILABLE`).

## `animation_presets`

One-call animation presets for an AnimationPlayer.

Handler: `res://addons/godot_ai_animation/handlers/generate.gd`

| op | What it does | Params |
| --- | --- | --- |
| `pulse` | Breathing / ping-pong on any property (scale shortcut, or typed from_value/to_value). | `player_path`, `target_path`, `property`, `from_scale`, `to_scale`, `from_value`, `to_value`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `bounce` | Center-pivot scale overshoot with settle-back — UI press feedback. | `player_path`, `target_path`, `intensity`, `duration`, `animation_name`, `overwrite`, `dry_run` |
| `orbit` | Circular position orbit (XZ plane for 3D, screen space for 2D/Control). | `player_path`, `target_path`, `radius`, `clockwise`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `sweep` | Full-turn rotation sweep — radar scans, cooldown rings. | `player_path`, `target_path`, `turns`, `clockwise`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `drift` | One-axis position offset — scanlines, marquee, conveyor. | `player_path`, `target_path`, `axis`, `distance`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `spin` | 3D quaternion turn around local Y. | `player_path`, `target_path`, `turns`, `clockwise`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `float` | 3D bob: rise + scale + turn through the transform. | `player_path`, `target_path`, `height`, `scale`, `turns`, `duration`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `stagger` | Reveal a list of targets one after another in one clip. | `player_path`, `target_paths`, `use_selection`, `effect`, `direction`, `distance`, `stagger`, `duration`, `animation_name`, `overwrite`, `dry_run` |
| `showcase` | Build a runnable demo of every preset (7 nodes + 7 autoplaying clips). | `parent_path`, `name`, `overwrite`, `dry_run` |

### `animation_presets` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: pulse \| bounce \| orbit \| sweep \| drift \| spin \| float \| stagger \| showcase | Which preset to build. |
| `player_path` | string | Scene path to the AnimationPlayer (it must already exist). Not used by showcase. |
| `target_path` | string | Node to animate: relative to the player's root_node (e.g. "Button") or scene-absolute (e.g. "/Main/Button"). Not used by showcase. |
| `parent_path` | string | showcase: parent node for the demo subtree (default: the edited scene root). |
| `name` | string | showcase: name for the demo subtree (default "AnimationShowcase"). |
| `animation_name` | string | Clip name; defaults to the preset name. |
| `overwrite` | boolean (default `false`) | Replace an existing clip with the same name. |
| `property` | string | pulse: property to breathe (default "scale"). |
| `from_scale` | number (default `1.0`) |  |
| `to_scale` | number (default `1.1`) |  |
| `from_value` | any | pulse: start value for a non-scale property (typed to the property). |
| `to_value` | any | pulse: end value. |
| `intensity` | number | bounce: peak overshoot fraction (default 0.15). |
| `radius` | number | orbit: circle radius (default 1.0 for 3D, 100.0 for 2D). |
| `clockwise` | boolean (default `true`) |  |
| `turns` | number | sweep/spin/float: full turns (spin/sweep default 1.0; float default 0.0). |
| `height` | number | float: vertical offset (default 0.7; negative bobs down). |
| `scale` | number | float: peak scale factor (default 1.25). |
| `target_paths` | array | stagger: ordered targets to reveal, each relative to the player's root_node or scene-absolute. |
| `use_selection` | boolean (default `false`) | stagger: use the editor's selection (in selection order) instead of target_paths. |
| `effect` | string: fade_in \| slide_in \| pop_in | stagger: reveal effect applied to every target. |
| `stagger` | number | stagger: seconds between targets (default 0.06). |
| `direction` | string: left \| right \| up \| down | stagger slide_in: direction the items travel from (default left). |
| `axis` | string: x \| y \| z | drift: axis to offset along (z only for 3D targets). |
| `distance` | number | orbit/sweep/drift distance (defaults by dimension). |
| `duration` | number | Clip length in seconds. |
| `loop_mode` | string: none \| linear \| pingpong | Drift refuses "linear" (the clip ends at a net offset). |
| `dry_run` | boolean (default `false`) | Report what the call would build without committing anything (no undo action). |

Required: `op`.

### Examples

```json
{"duration":1.2,"from_value":0.2,"loop_mode":"pingpong","op":"pulse","player_path":"/Main/HUD","property":"modulate:a","target_path":"Label","to_value":1.0}
{"intensity":0.2,"op":"bounce","player_path":"/Main/HUD","target_path":"Button"}
{"duration":3.0,"loop_mode":"linear","op":"orbit","player_path":"/Main/HUD","radius":80.0,"target_path":"Satellite"}
{"loop_mode":"linear","op":"sweep","player_path":"/Main/HUD","target_path":"CooldownRing","turns":1.0}
{"axis":"x","distance":480.0,"duration":2.0,"loop_mode":"pingpong","op":"drift","player_path":"/Main","target_path":"Scanline"}
{"loop_mode":"linear","op":"spin","player_path":"/Main","target_path":"Pickup","turns":1.0}
{"duration":2.4,"height":0.4,"loop_mode":"pingpong","op":"float","player_path":"/Main","scale":1.1,"target_path":"Pickup"}
{"direction":"left","duration":0.3,"effect":"slide_in","op":"stagger","player_path":"/Main/HUD","stagger":0.08,"target_paths":["Item1","Item2","Item3"]}
{"op":"showcase","parent_path":"/Main"}
```

## `animation_fx`

One-call generators for game feel, UI, sprites and audio.

Handler: `res://addons/godot_ai_animation/handlers/fx.gd`

| op | What it does | Params |
| --- | --- | --- |
| `shake` | Seeded decaying screen shake on a camera/control position. | `player_path`, `target_path`, `intensity`, `duration`, `frequency`, `decay`, `seed`, `axis`, `property`, `animation_name`, `overwrite`, `dry_run` |
| `zoom_punch` | Camera punch: overshoot then settle (Camera2D zoom / Camera3D fov). | `player_path`, `target_path`, `amount`, `duration`, `peak_ratio`, `animation_name`, `overwrite`, `dry_run` |
| `hit_flash` | Flash a CanvasItem's modulate and back (damage feedback). | `player_path`, `target_path`, `color`, `duration`, `count`, `animation_name`, `overwrite`, `dry_run` |
| `damage_bar` | Delayed follow-up bar: hold, then ease to the new value. | `player_path`, `target_path`, `property`, `from`, `to`, `delay`, `duration`, `animation_name`, `overwrite`, `dry_run` |
| `typewriter` | Reveal text with visible_ratio, smoothly or in character steps. | `player_path`, `target_path`, `property`, `duration`, `steps`, `delay`, `from_ratio`, `to_ratio`, `animation_name`, `overwrite`, `dry_run` |
| `progress_fill` | Fill a numeric property (ProgressBar value, modulate:a, custom float). | `player_path`, `target_path`, `property`, `from`, `to`, `duration`, `delay`, `animation_name`, `overwrite`, `dry_run` |
| `counter` | Rolling numbers via a method track calling a setter with formatted text. | `player_path`, `target_path`, `from`, `to`, `steps`, `duration`, `format`, `prefix`, `suffix`, `method`, `animation_name`, `overwrite`, `dry_run` |
| `dialog_pop` | Modal entrance: scale through an overshoot, optionally fading in. | `player_path`, `target_path`, `from_scale`, `overshoot`, `duration`, `fade`, `animation_name`, `overwrite`, `dry_run` |
| `transition` | Full-screen fade or wipe on an overlay Control. | `player_path`, `target_path`, `mode`, `duration`, `animation_name`, `overwrite`, `dry_run` |
| `wave` | Cascading sine bob for a list of targets (or the editor selection). | `player_path`, `target_paths`, `use_selection`, `axis`, `amplitude`, `period`, `phase_step`, `cycles`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `spring` | Damped spring settle from the current position to position + offset. | `player_path`, `target_path`, `offset`, `frequency`, `damping`, `duration`, `samples`, `animation_name`, `overwrite`, `dry_run` |
| `pendulum` | Swinging rotation with optional decay (2D rotation, 3D local Z). | `player_path`, `target_path`, `amplitude`, `period`, `duration`, `decay`, `animation_name`, `overwrite`, `dry_run` |
| `path_follow` | Follow a Path2D/Path3D curve by sampling it into position keys. | `player_path`, `target_path`, `path_node`, `duration`, `samples`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `flipbook` | Step a Sprite2D's frame through a range with nearest interpolation. | `player_path`, `target_path`, `property`, `frames`, `fps`, `from_frame`, `loop_mode`, `animation_name`, `overwrite`, `dry_run` |
| `sprite_frames` | Slice a spritesheet into a SpriteFrames resource and assign it to an AnimatedSprite2D. | `sprite_path`, `texture`, `hframes`, `vframes`, `fps`, `loop`, `from_frame`, `to_frame`, `play`, `animation_name`, `overwrite`, `dry_run` |
| `audio_cue` | Schedule an audio stream as a one-key audio clip on the player. | `player_path`, `target_path`, `stream`, `time`, `start_offset`, `end_offset`, `animation_name`, `overwrite`, `dry_run` |

### `animation_fx` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: shake \| zoom_punch \| hit_flash \| damage_bar \| typewriter \| progress_fill \| counter \| dialog_pop \| transition \| wave \| spring \| pendulum \| path_follow \| flipbook \| sprite_frames \| audio_cue | Which generator to run. |
| `player_path` | string | Scene path to the AnimationPlayer (not used by sprite_frames). |
| `target_path` | string | Node to animate, relative to the player's root_node or scene-absolute. |
| `animation_name` | string | Clip name; defaults to the op name. |
| `overwrite` | boolean (default `false`) | Replace an existing clip with the same name. |
| `property` | string | Property to animate when the op allows one (shake: position; typewriter: visible_ratio; damage_bar/progress_fill: value; flipbook: frame). |
| `duration` | number | Clip length in seconds (defaults per op: 0.4 shake, 0.25 zoom_punch, 0.18 hit_flash, 0.4 damage_bar, 1.5 typewriter, 0.8 progress_fill, 1.0 counter, 0.35 dialog_pop, 0.5 transition, 1.0 spring, 2.0 pendulum, 2.0 path_follow). |
| `intensity` | number | shake: peak offset in pixels/units (default 8). |
| `frequency` | number | shake/spring: oscillations per second (default 20 / 2). |
| `decay` | number | shake/pendulum: falloff per clip (1.0 = none, 0.1 = settled; default 0.15 / 1.0). |
| `seed` | integer | shake: deterministic noise seed (default 0). |
| `axis` | string | shake/wave: axes to move along, any of "x", "y", "z" (default xy for 2D, xyz for 3D). |
| `amount` | number | zoom_punch: fractional punch (0.08 = +8%). |
| `peak_ratio` | number | zoom_punch: when the peak happens, 0-1 (default 0.3). |
| `color` | any | hit_flash: explicit modulation color (hex string or {r,g,b[,a]}), differing from baseline. Omit for an automatic contrast pulse; a transparent baseline pulses at alpha 1 then restores. Both endpoints transparent are refused. transition: overlay color. |
| `count` | integer | hit_flash: number of flashes (default 1). |
| `steps` | integer | typewriter: discrete characters (0 = smooth). counter: number of increments. |
| `delay` | number | typewriter/progress_fill/damage_bar: seconds to hold before the motion. |
| `from_ratio` | number | typewriter: starting visible_ratio (default 0). |
| `to_ratio` | number | typewriter: ending visible_ratio (default 1). |
| `from` | number | progress_fill/damage_bar: starting value defaults to current property; equal from/to are refused. counter: starting value defaults to 0. |
| `to` | number | progress_fill/counter/damage_bar: ending value. |
| `format` | string | counter: printf format for the number (default "%d"); all sampled formatted outputs must not be identical. |
| `prefix` | string | counter: text before the number. |
| `suffix` | string | counter: text after the number. |
| `method` | string | counter: setter called with the formatted string (default "set_text"). |
| `target_paths` | array | wave: ordered targets to bob (relative to the player's root_node or scene-absolute). |
| `use_selection` | boolean (default `false`) | wave: use the editor's selection instead of target_paths. |
| `amplitude` | number | wave: bob height (default 12). pendulum: swing in degrees (default 18). |
| `period` | number | wave/pendulum: seconds per cycle (default 1.2 / 1.0). |
| `phase_step` | number | wave: seconds each following target lags (default 0.12). |
| `cycles` | integer | wave: loops of the sine in the clip (default 1). |
| `offset` | any | spring: nonzero travel offset as {x,y[,z]} matching the target's position type; zero offsets are refused. |
| `damping` | number | spring: 0-1 damping ratio (default 0.35; >= 1 is critically damped). |
| `samples` | integer | spring/path_follow: key samples (default 30 / 24). |
| `path_node` | string | path_follow: scene path to the Path2D/Path3D to follow. |
| `frames` | integer | flipbook: number of frames to step through. |
| `fps` | number | flipbook/sprite_frames: frames per second (default 12). |
| `from_frame` | integer | flipbook/sprite_frames: first frame index (default 0). |
| `to_frame` | integer | sprite_frames: last frame index (default: the last cell). |
| `sprite_path` | string | sprite_frames: scene path to the AnimatedSprite2D. |
| `texture` | string | sprite_frames: res:// path of the spritesheet texture. |
| `hframes` | integer | sprite_frames: sheet columns (default 4). |
| `vframes` | integer | sprite_frames: sheet rows (default 1). |
| `loop` | boolean (default `true`) | sprite_frames: loop the animation. |
| `play` | boolean (default `true`) | sprite_frames: start playing after assigning. |
| `stream` | string | audio_cue: res:// path of the audio stream. |
| `time` | number | audio_cue: when the cue fires (default 0). |
| `start_offset` | number | audio_cue: trim from the start of the stream. |
| `end_offset` | number | audio_cue: trim from the end of the stream. |
| `mode` | string: fade_in \| fade_out \| wipe_right \| wipe_left \| wipe_up \| wipe_down | transition: which effect to build. |
| `from_scale` | number | dialog_pop: starting scale factor (default 0.85). |
| `overshoot` | number | dialog_pop: peak scale factor (default 1.06). |
| `fade` | boolean (default `true`) | dialog_pop: also fade the alpha in. |
| `loop_mode` | string: none \| linear \| pingpong | wave/path_follow/flipbook: loop mode (default linear / none / linear). |
| `dry_run` | boolean (default `false`) | Report what the call would build without committing anything (no undo action). |

Required: `op`.

### Examples

```json
{"duration":0.4,"intensity":10,"op":"shake","player_path":"/Main","seed":7,"target_path":"Camera2D"}
{"amount":0.12,"op":"zoom_punch","player_path":"/Main","target_path":"Camera2D"}
{"count":2,"op":"hit_flash","player_path":"/Main","target_path":"Player"}
{"delay":0.3,"op":"damage_bar","player_path":"/Main/HUD","target_path":"GhostBar","to":40}
{"duration":1.6,"op":"typewriter","player_path":"/Main/HUD","steps":40,"target_path":"DialogLabel"}
{"duration":0.6,"op":"progress_fill","player_path":"/Main/HUD","target_path":"HealthBar","to":100}
{"from":0,"op":"counter","player_path":"/Main/HUD","prefix":"$","target_path":"ScoreLabel","to":1250}
{"duration":0.35,"op":"dialog_pop","player_path":"/Main/HUD","target_path":"DialogPanel"}
{"duration":0.5,"mode":"fade_out","op":"transition","player_path":"/Main","target_path":"FadeOverlay"}
{"amplitude":10,"op":"wave","phase_step":0.15,"player_path":"/Main/HUD","target_paths":["Card1","Card2","Card3"]}
{"damping":0.3,"frequency":2.5,"offset":{"x":0,"y":-60},"op":"spring","player_path":"/Main","target_path":"Player"}
{"amplitude":22,"duration":3.0,"op":"pendulum","period":1.4,"player_path":"/Main","target_path":"Sign"}
{"duration":4.0,"loop_mode":"linear","op":"path_follow","path_node":"/Main/PatrolPath","player_path":"/Main","target_path":"Drone"}
{"fps":12,"frames":8,"op":"flipbook","player_path":"/Main","target_path":"Sprite2D"}
{"fps":12,"hframes":6,"op":"sprite_frames","sprite_path":"/Main/Player","texture":"res://art/run.png","vframes":1}
{"op":"audio_cue","player_path":"/Main","stream":"res://sfx/land.wav","target_path":"Player","time":0.2}
```

## `animation_graph`

AnimationTree authoring: state machines, blend spaces, blend trees.

Handler: `res://addons/godot_ai_animation/handlers/graph.gd`

| op | What it does | Params |
| --- | --- | --- |
| `state_machine` | Build a state machine (states + transitions with xfade, conditions and modes) as the tree root. | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `states`, `transitions`, `advance_mode`, `allow_transition_to_self`, `reset_ends`, `state_machine_type`, `start`, `dry_run` |
| `blend_space` | Build a 1D or 2D blend space from clips at positions (speed, direction, ...). | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `dimensions`, `points`, `min`, `max`, `snap`, `sync`, `dry_run` |
| `blend_tree` | Build a blend tree from a recursive spec (blend2/blend3/add2/add3/one_shot/time_scale/animation). | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `root`, `dry_run` |
| `wire` | Ensure an AnimationTree exists for the player; optionally activate it or set an existing parameter. | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `create`, `parameter_path`, `parameter_value`, `dry_run` |
| `graph_get` | Dump a graph: states, transitions, blend points, tree structure, parameters, and missing-clip issues. | `player_path`, `tree_path`, `dry_run` |
| `locomotion` | Ready-made idle/walk/run setup: a speed blend space or a walking/running state machine. | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `mode`, `idle`, `walk`, `run`, `start`, `dry_run` |
| `one_shot_layer` | Layer a one-shot clip (jump/attack/hit) on top of the existing tree root. | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `animation`, `base`, `fadein`, `fadeout`, `autorestart`, `mix_mode`, `dry_run` |
| `additive_lean` | Additively layer a clip (lean/tilt) on top of the existing tree root. | `player_path`, `tree_path`, `name`, `parent_path`, `active`, `animation`, `base`, `dry_run` |

### `animation_graph` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: state_machine \| blend_space \| blend_tree \| wire \| graph_get \| locomotion \| one_shot_layer \| additive_lean | Which graph op to run. |
| `player_path` | string | Scene path to the AnimationPlayer that owns the clips (graph_get: optional, used to validate references). |
| `tree_path` | string | Scene path to the AnimationTree. Missing trees are created at that path; omit to reuse or create one next to the player. |
| `name` | string | Name for a created tree (default "AnimationTree"), or for the layer node in one_shot_layer/additive_lean. |
| `parent_path` | string | Where to create a new AnimationTree (default: the player's parent). |
| `active` | boolean (default `false`) | Activate the tree. Off by default because an active AnimationTree also drives the scene while you edit it - turn it on when the scene is ready to play. |
| `create` | boolean (default `true`) | wire: create the tree when missing. |
| `parameter_path` | string | wire: existing tree parameter to set after building a graph (e.g. "parameters/conditions/walking"). |
| `parameter_value` | any | wire: value for parameter_path. |
| `states` | array | state_machine: [{name, animation, position?}] — one AnimationNodeAnimation per state. |
| `advance_mode` | string: auto \| enabled \| disabled | Per transition: "auto" fires when its condition/expression is true (Godot only evaluates conditions in auto mode), "enabled" is reachable by travel() only, "disabled" blocks it. |
| `transitions` | array | state_machine: [{from, to, xfade?, advance_mode?, switch_mode?, condition?, advance_expression?, priority?, reset?}]. |
| `allow_transition_to_self` | boolean (default `false`) |  |
| `reset_ends` | boolean (default `false`) |  |
| `state_machine_type` | string: root \| nested \| grouped | state_machine: graph role (default root). |
| `start` | string | state_machine/locomotion: initial state connected from Start (first state or idle by default). |
| `dimensions` | integer | blend_space: 1 (float axis) or 2 (Vector2 axis). |
| `points` | array | blend_space: [{animation, position, name?}] — position is a float (1D) or {x,y} (2D). |
| `min` | any | blend_space: minimum space (number for 1D, {x,y} for 2D). |
| `max` | any | blend_space: maximum space (number for 1D, {x,y} for 2D). |
| `snap` | any | blend_space: snap step (number for 1D, {x,y} for 2D). |
| `sync` | boolean (default `true`) | blend_space: sync the blended clips' time. |
| `root` | object | blend_tree: recursive node spec, e.g. {type: "blend2", inputs: [{type: "animation", animation: "walk"}, ...]}. |
| `animation` | string | one_shot_layer/additive_lean: the clip to layer (jump/attack/lean). |
| `base` | string | one_shot_layer/additive_lean: clip to layer onto when the tree has no root yet. |
| `fadein` | number | one_shot_layer: fade-in seconds (default 0.1). |
| `fadeout` | number | one_shot_layer: fade-out seconds (default 0.2). |
| `autorestart` | boolean (default `false`) | one_shot_layer: restart automatically. |
| `mix_mode` | string: blend \| add | one_shot_layer: blend the shot over the base or add it (default blend). |
| `mode` | string: blend_space \| state_machine | locomotion: how to blend idle/walk/run (default blend_space on speed 0-2). |
| `idle` | string | locomotion: idle clip name (default "idle"). |
| `walk` | string | locomotion: walk clip name (default "walk"). |
| `run` | string | locomotion: run clip name (default "run"). |
| `dry_run` | boolean (default `false`) | Report what the graph would look like without committing anything (no undo action). |

Required: `op`, `player_path`.

### Examples

```json
{"op":"state_machine","player_path":"/Main","states":[{"animation":"idle","name":"idle"},{"animation":"walk","name":"walk"}],"transitions":[{"condition":"walking","from":"idle","to":"walk","xfade":0.2},{"advance_expression":"!walking","from":"walk","to":"idle","xfade":0.2}]}
{"dimensions":1,"max":2,"min":0,"op":"blend_space","player_path":"/Main","points":[{"animation":"idle","position":0},{"animation":"walk","position":1},{"animation":"run","position":2}]}
{"op":"blend_tree","player_path":"/Main","root":{"inputs":[{"animation":"walk","type":"animation"},{"animation":"run","type":"animation"}],"type":"blend2"}}
{"op":"wire","player_path":"/Main/Rig/AnimationPlayer"}
{"op":"graph_get","tree_path":"/Main/AnimationTree"}
{"mode":"state_machine","op":"locomotion","player_path":"/Main","start":"idle"}
{"animation":"jump","fadein":0.1,"fadeout":0.2,"op":"one_shot_layer","player_path":"/Main"}
{"animation":"lean","name":"Lean","op":"additive_lean","player_path":"/Main"}
```

## `animation_edit`

Edit an existing Animation clip in place.

Handler: `res://addons/godot_ai_animation/handlers/edit.gd`

| op | What it does | Params |
| --- | --- | --- |
| `retime` | Scale the clip's timeline by `factor` or to `length` (optionally keys_only). | `player_path`, `animation_name`, `factor`, `length`, `keys_only`, `dry_run` |
| `retarget` | Rewrite track paths — rename a node, or bulk-remap a subtree prefix after a refactor. | `player_path`, `animation_name`, `from_path`, `to_path`, `mode`, `paths`, `dry_run` |
| `reverse` | Mirror every key time about the length so the clip plays backwards. | `player_path`, `animation_name`, `dry_run` |
| `mirror` | Mirror position/rotation (and optionally scale) across a plane, about an optional pivot. | `player_path`, `animation_name`, `axis`, `pivot`, `include_scale`, `dry_run` |
| `offset` | Shift every key in time; positive unwrapped shifts hold the first pose until motion starts. Wrapping rejects clips whose distinct seam keys would merge. | `player_path`, `animation_name`, `delta`, `wrap`, `dry_run` |
| `ease_range` | Set the per-key transition on every value key inside a time range. | `player_path`, `animation_name`, `from`, `to`, `transition`, `dry_run` |
| `set_interp` | Set track-level interpolation (linear/nearest/cubic) on value tracks, optionally one track. | `player_path`, `animation_name`, `interpolation`, `track_path`, `dry_run` |
| `trim` | Keep only a time range, shifted to 0, with optional sampled boundary keys. | `player_path`, `animation_name`, `from`, `to`, `keep_bounds`, `dry_run` |
| `split_at` | Cut one clip into two at a time; the tail keeps the name, the head gets head_name. | `player_path`, `animation_name`, `time`, `head_name`, `overwrite`, `dry_run` |
| `merge` | Concatenate clips (optionally across players) into one, with an optional gap. | `player_path`, `animation_name`, `sources`, `new_name`, `gap`, `overwrite`, `dry_run` |
| `amplitude` | Scale key deltas about a baseline — soften or exaggerate a clip without rebuilding it. | `player_path`, `animation_name`, `factor`, `baseline`, `dry_run` |
| `loop` | Set the loop mode, optionally making a linear loop seamless. | `player_path`, `animation_name`, `loop_mode`, `make_seamless`, `dry_run` |
| `key_edit` | Add, set, remove or move a single key on a track. | `player_path`, `animation_name`, `action`, `track_path`, `track_index`, `time`, `value`, `transition`, `new_time`, `tolerance`, `dry_run` |
| `cleanup` | Drop redundant keys and empty tracks (dedupe holds, optional minimum gap). | `player_path`, `animation_name`, `tolerance`, `min_gap`, `drop_empty_tracks`, `dry_run` |
| `smooth` | Soften key values toward their neighbours - follow-through cleanup for noisy captures. | `player_path`, `animation_name`, `strength`, `passes`, `track_path`, `dry_run` |
| `resample` | Rebuild value tracks at a fixed sample rate, keeping the curve (engine-exact interpolation). | `player_path`, `animation_name`, `fps`, `interpolation`, `track_path`, `dry_run` |
| `reduce` | Drop the keys a clip does not need, inside a measured error budget: `angle` degrees for rotation tracks, `value` units for the rest. The dense procedural cycles (70+ keys per bone) shrink to a fraction of their keys with the shape intact - unlike `resample`, no key moves onto a new grid. Reports keys removed and the worst measured error. | `player_path`, `animation_name`, `angle`, `value_tolerance`, `max_keys`, `track_path`, `dry_run` |
| `add_noise` | Add seeded, smooth micro-motion to value keys (breathing, tremor, life). | `player_path`, `animation_name`, `amount`, `frequency`, `seed`, `track_path`, `dry_run` |
| `overlap` | Delay one node/subtree's tracks; positive unwrapped delay holds the first pose. Wrapping rejects distinct seam keys that would merge. | `player_path`, `animation_name`, `track_path`, `delay`, `wrap`, `dry_run` |
| `layer` | Combine another clip: add its delta from its first key (jiggle/breathing) or mix toward it. | `player_path`, `animation_name`, `source_animation`, `source_player_path`, `layer_mode`, `weight`, `remap_node`, `dry_run` |

### `animation_edit` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: retime \| retarget \| reverse \| mirror \| offset \| ease_range \| set_interp \| trim \| split_at \| merge \| amplitude \| loop \| key_edit \| cleanup \| smooth \| resample \| reduce \| add_noise \| overlap \| layer | Which edit to apply. |
| `player_path` | string | Scene path to the AnimationPlayer that owns the clip. |
| `animation_name` | string | Name of the clip to edit (merge: the default player for sources without one). |
| `factor` | number | retime: time multiplier (>0). amplitude: value multiplier (1.0 = unchanged, 0.0 = flat). |
| `length` | number | retime: target clip length in seconds (alternative to factor). |
| `keys_only` | boolean (default `false`) | retime: change the clip length but leave key times alone. |
| `from_path` | string | retarget: track path (mode=exact) or node path (mode=node/prefix) to rewrite. |
| `to_path` | string | retarget: replacement path. |
| `mode` | string: node \| prefix \| exact | retarget: node = same node part, property kept; prefix = node path or subtree; exact = whole track path. |
| `paths` | array | retarget: batch of {from, to, mode} remaps applied in order (alternative to from_path/to_path). |
| `axis` | string | mirror: plane(s) to mirror across — any of "x", "y", "z" (e.g. "x" or "xy"). |
| `pivot` | any | mirror: pivot for position tracks ({x,y[,z]}); default origin. |
| `include_scale` | boolean (default `false`) | mirror: also negate scale components on the mirrored axes. |
| `delta` | number | offset: seconds to shift every key (may be negative). |
| `wrap` | boolean (default `false`) | offset: rotate the shift inside the clip length (loop phase shift) instead of extending it. |
| `from` | number | ease_range/trim: start of the time range (default 0). |
| `to` | number | ease_range/trim: end of the time range (default clip length). |
| `transition` | any | ease_range/key_edit: per-key transition — "linear", "ease_in", "ease_out", "ease_in_out", or a number. |
| `interpolation` | string: linear \| nearest \| cubic | set_interp: track interpolation (cubic only for position/rotation/scale 3D tracks). |
| `track_path` | string | set_interp/key_edit: track to target (e.g. "Sprite:position"). key_edit also accepts track_index. |
| `track_index` | integer | key_edit: track index (alternative to track_path). |
| `keep_bounds` | boolean (default `true`) | trim: sample keys at both cut edges so the motion at the edges survives. |
| `time` | number | split_at: cut time. key_edit: key time to add/set/remove/move. |
| `head_name` | string | split_at: name for the head clip (default "<name>_a"; the tail keeps the original name). |
| `sources` | array | merge: clips to concatenate as {animation_name, player_path?}; defaults to the edited player. |
| `new_name` | string | merge/split_at: name for the produced clip (merge default "<first>_merged"). |
| `gap` | number | merge: seconds of silence inserted between clips. |
| `overwrite` | boolean (default `false`) | merge/split_at: replace an existing clip with the produced name. |
| `baseline` | any | amplitude: value the deltas are measured from (default: each track's first key). |
| `loop_mode` | string: none \| linear \| pingpong | loop: new loop mode. |
| `make_seamless` | boolean (default `false`) | loop: append a final key equal to the first so a linear loop wraps without a jump. |
| `action` | string: add \| set \| remove \| move | key_edit: what to do with the key. |
| `value` | any | key_edit add/set: new key value (typed to the track); for method tracks, the method name. |
| `new_time` | number | key_edit move: new key time. |
| `tolerance` | number | key_edit/cleanup: match/equality tolerance in seconds or units (default 0.001 / 0.0001). |
| `min_gap` | number | cleanup: drop keys closer than this to the previous kept key (default 0 = keep all). |
| `drop_empty_tracks` | boolean (default `true`) | cleanup: remove tracks that end up with no keys. |
| `strength` | number | smooth: 0-1 lerp toward the neighbour midpoint (0.5). |
| `passes` | integer | smooth: passes over the keys (1). |
| `fps` | number | resample: samples per second (30; 0-120). |
| `angle` | number | reduce: error budget for rotation tracks, degrees (0.5). |
| `value_tolerance` | number | reduce: error budget for other value tracks, units (0.001). |
| `max_keys` | integer | reduce: key cap per track (0 = no cap). |
| `amount` | number | add_noise: degrees for rotations, units for position/scale (2). |
| `frequency` | number | add_noise: noise cycles across the track (3). |
| `seed` | integer | add_noise: deterministic noise seed (0). |
| `delay` | number | overlap: seconds to delay the matched tracks (needed for follow-through). |
| `weight` | number | layer: 0-1 blend toward the source clip (1). |
| `source_animation` | string | layer: clip to combine in. |
| `source_player_path` | string | layer: player holding the source clip (default: the edited player). |
| `layer_mode` | string: add \| mix | layer: add applies the source's delta from its first key, mix blends toward it. |
| `remap_node` | string | layer: rewrite the source's node path to this node before matching. |
| `dry_run` | boolean (default `false`) | Report what the edit would produce without committing anything (no undo action). |

Required: `op`, `player_path`, `animation_name`.

### Examples

```json
{"animation_name":"open","factor":0.5,"op":"retime","player_path":"/Main/HUD"}
{"animation_name":"open","from_path":"Panel","mode":"prefix","op":"retarget","player_path":"/Main/HUD","to_path":"Popup/Panel"}
{"animation_name":"open","op":"reverse","player_path":"/Main/HUD"}
{"animation_name":"walk","axis":"x","op":"mirror","pivot":{"x":0,"y":0},"player_path":"/Main"}
{"animation_name":"pulse","delta":0.3,"op":"offset","player_path":"/Main/HUD","wrap":false}
{"animation_name":"open","from":0.0,"op":"ease_range","player_path":"/Main/HUD","to":0.4,"transition":"ease_out"}
{"animation_name":"walk","interpolation":"nearest","op":"set_interp","player_path":"/Main","track_path":"Sprite:frame"}
{"animation_name":"walk","from":0.2,"op":"trim","player_path":"/Main","to":0.8}
{"animation_name":"walk","op":"split_at","player_path":"/Main","time":0.5}
{"animation_name":"intro","gap":0.1,"new_name":"full","op":"merge","player_path":"/Main","sources":[{"animation_name":"intro"},{"animation_name":"loop"}]}
{"animation_name":"bounce","factor":0.5,"op":"amplitude","player_path":"/Main/HUD"}
{"animation_name":"walk","loop_mode":"linear","make_seamless":true,"op":"loop","player_path":"/Main"}
{"action":"set","animation_name":"open","op":"key_edit","player_path":"/Main/HUD","time":0.2,"track_path":"Panel:position","value":{"x":10,"y":0}}
{"animation_name":"walk","min_gap":0.01,"op":"cleanup","player_path":"/Main","tolerance":0.0001}
{"animation_name":"walk","op":"smooth","passes":2,"player_path":"/Main","strength":0.5}
{"animation_name":"walk","fps":30,"interpolation":"linear","op":"resample","player_path":"/Main"}
{"angle":0.5,"animation_name":"walk","op":"reduce","player_path":"/Main/Rig/AnimationPlayer","value_tolerance":0.001}
{"amount":0.4,"animation_name":"idle","frequency":2.0,"op":"add_noise","player_path":"/Main","track_path":"Skeleton3D:B-head"}
{"animation_name":"walk","delay":0.08,"op":"overlap","player_path":"/Main","track_path":"Skeleton3D:B-forearm.L","wrap":false}
{"animation_name":"walk","layer_mode":"add","op":"layer","player_path":"/Main","source_animation":"idle","weight":0.4}
```

## `animation_inspect`

Read-only inspection, auditing and dry runs.

Handler: `res://addons/godot_ai_animation/handlers/inspect.gd`

| op | What it does | Params |
| --- | --- | --- |
| `describe` | Human-readable summary of one clip or every clip on a player. | `player_path`, `animation_name`, `max_tracks` |
| `timeline` | Per-track key table (times, values, transitions) for one clip. | `player_path`, `animation_name`, `track_path`, `include_values`, `max_keys` |
| `audit` | Scene or player health check: broken paths, dead clips, loop seams, autoplay conflicts. | `player_path`, `severity`, `include_info` |
| `compare` | Diff two clips: length, loop mode, track paths, key counts and value deltas. | `player_path`, `animation_name`, `other_animation_name`, `other_player_path`, `tolerance`, `max_keys` |
| `stats` | Clip/track/key totals, track-type histogram and loop-mode breakdown. | `player_path` |
| `motion_report` | Per-track motion quality: key density, peak speed/acceleration, loop-seam pops, hemisphere flips, constant tracks - each with a fix hint. | `player_path`, `animation_name`, `max_tracks` |
| `motion_audit` | Play a 3D transform clip on a private scene copy and grade foot contact, stance slide, ground penetration, knee-pole flips, hip bob and travel. Reports descriptive world-frame hip-to-support offsets and flight states for weight-transfer review; this is not a centre-of-mass estimate. Needs foot/hips roles (auto-detected or via roles/profile). | `player_path`, `animation_name`, `skeleton_path`, `roles`, `profile`, `samples`, `contact_threshold`, `max_slide`, `max_hip_bob`, `max_penetration`, `motion_kind` |
| `rig_profile` | Understand a rig: detected roles with candidates, T/A pose, limb lengths/reach, facing/lateral axes, capabilities, missing roles and suggested ops; save=true writes a reusable profile. | `skeleton_path`, `roles`, `profile`, `save`, `name`, `overwrite`, `dry_run` |
| `sample` | FK probe: world positions (and optional euler rotations) of requested bones at N times, plus derived foot heights and ground-contact windows. Pose is restored afterwards. | `player_path`, `animation_name`, `skeleton_path`, `roles`, `profile`, `bones`, `times`, `samples`, `include_rotation`, `contact_threshold` |
| `preview` | Render the posed character offscreen to PNGs at clip times so an agent can see contact, foot planting and follow-through. A private copy of the character subtree is posed in an offscreen viewport; the edited scene is never touched. The reply is deferred (one editor frame per image) and needs a rendering device. | `player_path`, `animation_name`, `skeleton_path`, `character_path`, `times`, `samples`, `width`, `height`, `output_dir`, `basename`, `yaw`, `elevation`, `margin`, `background`, `overwrite` |
| `dry_run` | Run any presets/edit op and report the result without committing. | `tool`, `forward_op`, `player_path`, `animation_name` |
| `help` | Op index from the registry: names, summaries, params and examples. | `tool`, `op_name` |

### `animation_inspect` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: describe \| timeline \| audit \| compare \| stats \| motion_report \| motion_audit \| rig_profile \| sample \| preview \| dry_run \| help | Which inspection to run. |
| `player_path` | string | Scene path to an AnimationPlayer. Omit for audit/stats to scan every player in the edited scene. |
| `animation_name` | string | Clip to inspect (describe/timeline/compare). Omit for describe to summarise every clip on the player. |
| `other_animation_name` | string | compare: the clip to diff against. |
| `other_player_path` | string | compare: player holding the other clip (default: the same player). |
| `track_path` | string | timeline: only this track (e.g. "Sprite:position"). |
| `include_values` | boolean (default `true`) | timeline: include each key's value. |
| `max_keys` | integer | timeline/compare: cap on returned keys (default 200). |
| `max_tracks` | integer | describe: cap on returned tracks per clip (default 64). |
| `severity` | string: all \| error \| warning \| info | audit: only findings of this severity (default all). |
| `include_info` | boolean (default `true`) | audit: include info-level findings (unused clips, constant tracks). |
| `tolerance` | number | compare: value comparison tolerance (default 0.0001). |
| `tool` | string: animation_presets \| animation_fx \| animation_graph \| animation_edit \| animation_library \| animation_rig \| animation_motion | dry_run: which tool to run. help: which tool's ops to list (omit for all). |
| `forward_op` | string | dry_run: the generator or edit op to run (e.g. "retime"); its own params go in the same call. |
| `op_name` | string | help: only this op (omit to list the tool's whole index). |
| `skeleton_path` | string | rig_profile/sample/preview: scene path to the Skeleton3D (default: the first one in the scene). |
| `character_path` | string | preview: node copied into the frame, props included (default: the skeleton's outermost ancestor). |
| `roles` | object | rig_profile/sample: explicit bone roles, e.g. {"thigh_l": "B-thigh.L"}; they win over detection. |
| `profile` | string | rig_profile/sample: a saved rig profile (name or res:// path) whose roles are reused. |
| `save` | boolean (default `false`) | rig_profile: write the profile to res://animation_toolkit/rig_profiles/<name>.json. |
| `name` | string | rig_profile: profile file name (default: the skeleton node name). |
| `overwrite` | boolean (default `false`) | rig_profile: replace an existing profile file. preview: replace existing PNGs (on). |
| `bones` | array | sample: bones to probe (["*"] = every bone; default: the detected role bones). |
| `times` | array | sample/preview: explicit sample times in seconds (alternative to samples). |
| `samples` | integer | sample/preview: evenly spaced samples over the clip (sample 24, preview 4; max 240). |
| `include_rotation` | boolean (default `false`) | sample: also report each bone's euler rotation in degrees. |
| `contact_threshold` | number | sample: foot contact height tolerance (0.02 m); motion_audit: distance from each foot's rest height (up to 0.005 m, scaled down for short rigs). |
| `max_slide` | number | motion_audit: worst foot travel while planted to pass, metres (0.05). |
| `max_hip_bob` | number | motion_audit: hips' vertical range to pass, metres (gait default 0.12; transition default 18% of leg length; jump only capped if supplied). |
| `motion_kind` | string: gait \| run \| jump \| turn \| transition \| strafe | motion_audit: action type for contact grading (gait default; run checks simultaneous airborne clearance; strafe checks crossed feet; jump skips gait hip-bob cap). |
| `max_penetration` | number | motion_audit: maximum foot penetration below rest ground, metres (default 1% of leg length). |
| `width` | integer | preview: frame width in pixels (480). |
| `height` | integer | preview: frame height in pixels (270). |
| `output_dir` | string | preview: directory for the PNGs (res://animation_toolkit/previews). |
| `basename` | string | preview: file name prefix (default: the clip name). |
| `yaw` | number | preview: camera yaw in degrees, 0 = front (28). |
| `elevation` | number | preview: camera elevation in degrees (8). |
| `margin` | number | preview: framing margin around the bones (1.35). |
| `background` | string | preview: frame background colour (#2b2f36). |
| `dry_run` | boolean | rig_profile: report without writing the profile file (off). |

Required: `op`.

### Examples

```json
{"animation_name":"open","op":"describe","player_path":"/Main/HUD"}
{"animation_name":"walk","max_keys":50,"op":"timeline","player_path":"/Main"}
{"op":"audit","severity":"warning"}
{"animation_name":"walk","op":"compare","other_animation_name":"walk_fast","player_path":"/Main"}
{"op":"stats"}
{"animation_name":"walk","op":"motion_report","player_path":"/Main"}
{"animation_name":"walk","max_slide":0.03,"op":"motion_audit","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"name":"hero","op":"rig_profile","save":true,"skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"walk","bones":["B-foot.L","B-foot.R"],"op":"sample","player_path":"/Main/Rig/AnimationPlayer","samples":24}
{"animation_name":"reach","op":"preview","output_dir":"res://animation_toolkit/previews","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D","times":[0.0,0.4],"yaw":28}
{"animation_name":"walk","factor":0.5,"forward_op":"retime","op":"dry_run","player_path":"/Main","tool":"animation_edit"}
{"op":"help","tool":"animation_edit"}
```

## `animation_library`

Project library: reusable templates and JSON clip specs.

Handler: `res://addons/godot_ai_animation/handlers/library.gd`

| op | What it does | Params |
| --- | --- | --- |
| `template_save` | Save a presets/fx/motion/rig call (its op and params) as a named template in the project library. | `name`, `tool`, `forward_op`, `description`, `library_path`, `overwrite`, `dry_run` |
| `template_apply` | Apply a saved template through its original tool, with per-call overrides. | `name`, `library_path`, `player_path`, `target_path`, `animation_name`, `overwrite`, `dry_run` |
| `template_list` | List the saved templates with their tool, op, description and params. | `library_path` |
| `template_delete` | Remove a template from the library file. | `name`, `library_path`, `dry_run` |
| `spec_export` | Write a clip to a JSON spec file (typed values, method and audio tracks included). | `player_path`, `animation_name`, `path`, `overwrite` |
| `spec_import` | Read and validate a spec file or inline spec, reporting tracks, keys and issues. | `path`, `spec` |
| `spec_apply` | Build a clip from a spec file or inline spec, optionally remapping every track onto another node. | `player_path`, `animation_name`, `path`, `spec`, `target_path`, `overwrite`, `dry_run` |

### `animation_library` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: template_save \| template_apply \| template_list \| template_delete \| spec_export \| spec_import \| spec_apply | Which library op to run. |
| `name` | string | Template name (save/apply/delete). |
| `tool` | string: animation_presets \| animation_fx \| animation_motion \| animation_rig | template_save: which tool the stored op belongs to. |
| `forward_op` | string | template_save: the presets/fx/motion/rig op to store (e.g. "bounce"); its params go in the same call. |
| `description` | string | template_save: a note for other agents/users. |
| `library_path` | string | Template library file (default res://animation_toolkit/library.json). |
| `path` | string | spec_export/import/apply: JSON spec file. Export defaults to res://animation_toolkit/clips/<clip>.json. |
| `spec` | object | spec_import/spec_apply: an inline clip spec instead of a file. |
| `player_path` | string | Scene path to the AnimationPlayer (spec_export/apply). |
| `animation_name` | string | Clip to export, or the name to create when applying. |
| `target_path` | string | spec_apply: rewrite every track's node part to this node (apply a spec to another node). |
| `overwrite` | boolean (default `false`) | Replace an existing template/clip/file with the same name. |
| `dry_run` | boolean (default `false`) | Report what the call would do without writing anything. |

Required: `op`.

### Examples

```json
{"duration":0.5,"forward_op":"bounce","intensity":0.2,"name":"button_pop","op":"template_save","tool":"animation_presets"}
{"name":"button_pop","op":"template_apply","player_path":"/Main/HUD","target_path":"MenuButton"}
{"op":"template_list"}
{"name":"button_pop","op":"template_delete"}
{"animation_name":"open","op":"spec_export","player_path":"/Main/HUD"}
{"op":"spec_import","path":"res://animation_toolkit/clips/open.json"}
{"animation_name":"open_2","op":"spec_apply","path":"res://animation_toolkit/clips/open.json","player_path":"/Main/HUD","target_path":"/Main/HUD/Panel2"}
```

## `animation_rig`

Rig authoring: poses, clips from poses, rig inspection, recipes.

Handler: `res://addons/godot_ai_animation/handlers/rig.gd`

| op | What it does | Params |
| --- | --- | --- |
| `attach_to_bone_3d` | Attach a local prop to an animated 3D bone, preserving scale and instance ownership. Locked rigs require an explicitly allowed project-owned runtime. Scene edits use one Undo. | `prop_path`, `skeleton_path`, `bone_name`, `grip_offset`, `scene_file`, `allow_project_runtime`, `dry_run` |
| `pose_save` | Capture a skeleton's pose as portable rest-relative data (inline and/or a pose file). | `skeleton_path`, `name`, `path`, `pose_dir`, `bones`, `overwrite`, `dry_run` |
| `pose_apply` | Write a saved or inline pose onto a skeleton, with blend / mirror / reset options. | `skeleton_path`, `name`, `path`, `pose_dir`, `pose`, `blend`, `mirror`, `reset_first`, `bones`, `dry_run` |
| `pose_blend` | Blend two poses (slerp rotations, lerp positions) into a new pose. | `from`, `to`, `factor`, `mirror`, `name`, `path`, `pose_dir`, `overwrite`, `dry_run` |
| `pose_to_clip` | Keyframe a pose sequence into an Animation clip; a key's `aim` solves a three-bone chain so the end bone's origin lands on a world `target`, bending into the `pole` half-plane (or the base pose's bend when `pole` is omitted). The skeleton pose is left untouched, so contact keys bake exact contact into the clip. | `player_path`, `skeleton_path`, `animation_name`, `keys`, `positions`, `scales`, `loop_mode`, `pose_dir`, `overwrite`, `dry_run` |
| `pose_list` | List the pose files saved in the project's pose directory. | `directory`, `dry_run` |
| `rig_get` | Dump a skeleton's bones, rests, pose, modifiers and springs, plus issues. | `skeleton_path`, `include_pose`, `dry_run` |
| `rig_chain` | Build bones on a skeleton from a bone spec, or turn a Node3D/Node2D subtree into a skeleton. | `skeleton_path`, `bones`, `node_path`, `kind`, `name`, `overwrite`, `dry_run` |
| `walk_cycle` | Build a looping in-place walk cycle (legs, knees, counter-swinging arms, hip bob) from bone roles. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `stride`, `knee_bend`, `arm_swing`, `arm_down`, `bob`, `swing_axis`, `roles`, `profile`, `loop_mode`, `overwrite`, `dry_run` |
| `idle_breathing` | Build a subtle looping idle: the whole torso chain breathes (ramping from the lower spine to the chest), the head counter-moves, and an optional hip bob rides along. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `amplitude`, `head_amplitude`, `bob`, `axis`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |
| `blink` | Build a quick blink clip on the eye/eyelid bones, scale or rotate, optionally several blinks. | `player_path`, `skeleton_path`, `animation_name`, `bones`, `mode`, `closed_scale`, `angle`, `axis`, `blinks`, `duration`, `roles`, `profile`, `loop_mode`, `overwrite`, `dry_run` |
| `jumping_jack` | Build a looping jumping jack: arms swing down to overhead while the legs spread apart and back together, with a small rise. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `amplitude`, `stride`, `bob`, `roles`, `profile`, `loop_mode`, `overwrite`, `dry_run` |
| `squat` | Build a looping squat with planted feet: the hips drop, the knees bend forward and the leg chains are solved to keep the ankles in place. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `bob`, `amplitude`, `roles`, `profile`, `loop_mode`, `overwrite`, `dry_run` |
| `punch` | Build a looping boxing combo: guard, then alternating straight punches. `amplitude` is the *total* torso twist in degrees, spread up the spine chain (most of it in the upper chest); `cycles` punches fit in the clip. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `cycles`, `amplitude`, `bob`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |
| `bake_pose_sequence` | Bake one skeleton's final weighted pose using a private clip or deterministic AnimationTree replay; live playback and solver state remain untouched. Boundary: Custom processors/expressions, unsupported native configurations, grouped AUTO boundaries and unsafe event sample spacing are refused by the isolated sampler. Use supported native graphs and explicit events with safe sample spacing. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `fps`, `bones`, `positions`, `scales`, `source_animation`, `source_tree_path`, `tree_parameters`, `tree_starts`, `tree_events`, `output_player_path`, `root_motion_mode`, `root_motion_target_path`, `loop_mode`, `overwrite`, `dry_run` |

### `animation_rig` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: attach_to_bone_3d \| pose_save \| pose_apply \| pose_blend \| pose_to_clip \| pose_list \| rig_get \| rig_chain \| walk_cycle \| idle_breathing \| blink \| jumping_jack \| squat \| punch \| bake_pose_sequence | Rig op to run. |
| `prop_path` | string | Scene path of the locally placed Node3D prop. |
| `bone_name` | string | Exact Skeleton3D bone name. |
| `scene_file` | string | Optional guard for the active res:// scene. |
| `grip_offset` | object | Bone-local position and rotation_degrees as numeric triples. Scale is preserved. |
| `allow_project_runtime` | boolean | Allow a versioned project-owned follower on locked rigs. Preview its path with dry_run. |
| `roles` | object | Recipes: bone roles {"thigh_l": "B-thigh.L"}; rest auto-detect. |
| `stride` | number | walk_cycle: leg swing deg (25); jumping_jack: spread (18). |
| `knee_bend` | number | walk_cycle: knee bend, degrees (30). |
| `arm_swing` | number | walk_cycle: arm counter-swing deg (20). |
| `arm_down` | number | walk_cycle: lower arms this many degrees from rest (T-pose). |
| `bob` | number | Metres: walk/idle bob, jumping_jack rise, squat depth, punch crouch. |
| `swing_axis` | string: x \| y \| z | walk_cycle: swing axis (x). |
| `axis` | string: x \| y \| z | idle_breathing / blink: rotation axis (x). |
| `amplitude` | number | Degrees: idle_breathing chest (2), jumping_jack arms (80), squat arms (65), punch twist (12). |
| `head_amplitude` | number | idle_breathing: head counter-rotation, deg (1). |
| `mode` | string: scale \| rotate | blink: how the lid closes (scale). |
| `closed_scale` | number | blink scale: closed Y scale (0.05). |
| `angle` | number | blink rotate: closing angle, deg (25). |
| `blinks` | integer | blink: blinks per clip (1). |
| `cycles` | integer | punch: punches per clip (2; odd ends mid-combo). |
| `fps` | integer | bake_pose_sequence: samples/s (30). |
| `source_animation` | string | bake_pose_sequence: clip to sample. |
| `source_tree_path` | string | bake: replay this tree from zero; exclusive with source_animation. |
| `tree_parameters` | object | bake: writable parameters/... overrides. Vector2 uses {kind:vector2,x,y}. Transient requests default to cleared. |
| `tree_starts` | array | bake: [{playback_path,state}]. Nested machines use their own playback path; grouped machines use parent travel events. |
| `tree_events` | array | bake: ordered [{time,action:set|start|travel,path,value?/state?}]. Event times become sample keys. |
| `output_player_path` | string | bake: existing inactive, stopped, unlinked destination. Otherwise graph sources get a new inactive output player. |
| `root_motion_mode` | string: preserve \| pose_only \| apply | bake: extraction carrier (default), in-place pose, or movement-owner transform tracks. |
| `root_motion_target_path` | string | bake preserve/apply: explicit Node3D movement owner of the skeleton. |
| `skeleton_path` | string | Skeleton3D/2D path (default: first one). |
| `bones` | array | rig_chain: [{name, parent?, position?, rotation?, scale?, length?}]; else a bone filter. |
| `node_path` | string | rig_chain: Node3D/Node2D subtree to become a skeleton (locals = rests). |
| `kind` | string: 3d \| 2d \| two_bone \| ccdik \| fabrik \| spline | rig_chain: 3d|2d. ik_setup: two_bone|ccdik|fabrik|spline (Path3D). Jacobian is unavailable: native 4.7.2 reach exceeds tolerance. |
| `spine_chain` | array | Recipes: torso chain, hips first (auto-detected). |
| `duration` | number | look_at: turn time, seconds (0 = instant). |
| `profile` | string | retarget_setup: auto|humanoid|res:// path; recipes: saved rig profile. |
| `name` | string | Pose name under res://animation_toolkit/poses/. |
| `path` | string | Explicit pose JSON path. |
| `pose` | object | Inline pose (as pose_save returns). |
| `from` | any | pose_blend: first pose (inline|name). |
| `to` | any | pose_blend: second pose (inline|name). |
| `factor` | number | pose_blend: 0=from, 1=to (0.5). |
| `mirror` | boolean | Mirror across X (off; swaps L/R). |
| `blend` | number | pose_apply: 0-1 blend toward target (1). |
| `reset_first` | boolean | pose_apply: reset poses first (off). |
| `player_path` | string | pose_to_clip: AnimationPlayer for the clip. |
| `animation_name` | string | pose_to_clip: clip name (pose_clip). |
| `keys` | array | pose_to_clip: [{pose|name|path, time, transition?, mirror?, aim?}]. |
| `positions` | boolean | pose_to_clip: also key positions (off). |
| `scales` | boolean | pose_to_clip: also key scales (off). |
| `loop_mode` | string: none \| linear \| pingpong | pose_to_clip: loop mode (none). |
| `directory` | string | pose_list: directory to scan. |
| `pose_dir` | string | Directory for named pose files. |
| `include_pose` | boolean | rig_get: include pose deltas (on). |
| `overwrite` | boolean | Replace an existing pose or clip (off). |
| `dry_run` | boolean | Report without committing (off). |

Required: `op`.

### Examples

```json
{"bone_name":"RightHand","dry_run":true,"op":"attach_to_bone_3d","prop_path":"/Level/Flashlight","skeleton_path":"/Level/Character/Skeleton3D"}
{"name":"wave_mid","op":"pose_save","skeleton_path":"/Main/Rig/Skeleton3D"}
{"blend":0.5,"name":"wave_mid","op":"pose_apply","skeleton_path":"/Main/Rig/Skeleton3D"}
{"factor":0.35,"from":"idle","name":"wave_low","op":"pose_blend","to":"wave_mid"}
{"animation_name":"wave","keys":[{"name":"idle","time":0.0},{"name":"wave_mid","time":0.5,"transition":"ease_in_out"},{"name":"idle","time":1.0}],"loop_mode":"linear","op":"pose_to_clip","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"op":"pose_list"}
{"op":"rig_get","skeleton_path":"/Main/Rig/Skeleton3D"}
{"bones":[{"name":"spine","position":[0,0.2,0]},{"name":"chest","parent":"spine","position":[0,0.3,0]}],"op":"rig_chain","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"walk","duration":1.0,"loop_mode":"linear","op":"walk_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"idle","duration":3.0,"loop_mode":"linear","op":"idle_breathing","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"blink","bones":["eyelid.L","eyelid.R"],"op":"blink","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"jack","duration":1.0,"loop_mode":"linear","op":"jumping_jack","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"squat","bob":0.25,"duration":2.0,"loop_mode":"linear","op":"squat","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"boxing","cycles":2,"duration":0.8,"loop_mode":"linear","op":"punch","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"walk_baked","duration":1.0,"loop_mode":"linear","op":"bake_pose_sequence","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
```

## `animation_motion`

Procedural locomotion and idle cycles for a humanoid skeleton.

Handler: `res://addons/godot_ai_animation/handlers/motion.gd`

| op | What it does | Params |
| --- | --- | --- |
| `walk_cycle` | Build a looping walk with planted feet: pelvis bob/sway/yaw/roll, counter-rotating torso, arm swing with elbow follow-through, head stabilisation. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `style`, `overrides`, `samples`, `root_motion`, `set_root_motion`, `speed`, `stride`, `knee_bend`, `arm_swing`, `arm_down`, `bob`, `sway`, `lean`, `roles`, `profile`, `spine_chain`, `twist_spread`, `loop_mode`, `overwrite`, `dry_run` |
| `run_cycle` | Build a looping run: flight phase, forward lean, bigger stride and arm swing, bent elbows. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `style`, `overrides`, `samples`, `root_motion`, `set_root_motion`, `speed`, `stride`, `knee_bend`, `arm_swing`, `arm_down`, `bob`, `sway`, `lean`, `roles`, `profile`, `spine_chain`, `twist_spread`, `loop_mode`, `overwrite`, `dry_run` |
| `idle_cycle` | Build a looping idle: a pronounced look-around and torso twist over subtle breathing, weight shift and seeded micro-motion. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `style`, `overrides`, `samples`, `amplitude`, `head_amplitude`, `bob`, `sway`, `lean`, `roles`, `profile`, `spine_chain`, `twist_spread`, `planted`, `loop_mode`, `overwrite`, `dry_run` |
| `cycle` | Generic entry point for walk/run/idle/strafe loops or jump/turn one-shots; identical timing, contacts and ownership to the dedicated op. | `preset`, `player_path`, `skeleton_path`, `animation_name`, `duration`, `style`, `overrides`, `samples`, `root_motion`, `set_root_motion`, `speed`, `stride`, `knee_bend`, `arm_swing`, `arm_down`, `bob`, `sway`, `lean`, `roles`, `profile`, `spine_chain`, `twist_spread`, `loop_mode`, `overwrite`, `amplitude`, `head_amplitude`, `angle`, `direction`, `steps`, `height`, `crouch`, `distance`, `dry_run` |
| `character_setup` | One undo builds idle/walk/run (+jump/turn), Tree/root extraction and an owned level-plane grounding modifier. Refuses foreign active modifier/mixer conflicts; returns speed, helper path and controller snippet. | `player_path`, `skeleton_path`, `roles`, `profile`, `style`, `samples`, `speed`, `run_speed`, `duration`, `run_duration`, `idle_duration`, `root_motion`, `include_jump`, `include_turn`, `height`, `crouch`, `distance`, `jump_duration`, `angle`, `direction`, `turn_duration`, `tree_path`, `active`, `overwrite`, `dry_run` |
| `secondary_motion` | Bake unkeyed bone rotations from private native parent playback with an offline angular spring. Preserves authored rest rotations. Paused destination; active linked trees, scripted sources and source events are refused. Modifiers are excluded; use bake_pose_sequence for final stacks. | `player_path`, `skeleton_path`, `animation_name`, `bones`, `stiffness`, `damping`, `samples`, `dry_run` |
| `jump` | Build a one-shot jump: anticipation crouch, launch, air arc, landing absorb and recovery; feet planted before takeoff and after landing, and the lean is spread up `spine_chain`. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `height`, `crouch`, `distance`, `style`, `overrides`, `samples`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |
| `turn_cycle` | Build a one-shot skeletal turn with alternating pivot stages and a final stance-recovery footfall. Moving feet release/replant before contact resumes; contacts and reach evaluation are reported and contact markers are saved. Direction left/right, 1..8 steps, at most 100 degrees per stage. Torso/head lead uses animated parent frames. This clip owns skeletal heading and does not extract actor yaw; avoid applying that yaw a second time to the actor. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `angle`, `direction`, `steps`, `style`, `overrides`, `samples`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |
| `strafe_cycle` | Build a looping sideways step with the leading foot out, trailing foot closing and one extracted character-root translation track; root_motion defaults on. Set root_motion=false for an in-place shuffle. Requested speed is bounded by leg reach. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `direction`, `speed`, `stride`, `style`, `overrides`, `samples`, `root_motion`, `set_root_motion`, `roles`, `profile`, `loop_mode`, `overwrite`, `dry_run` |
| `walk_start` | Build a one-shot from accepted idle to the walk at phase; gait_duration/gait_samples describe the separate reference. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `phase`, `gait_duration`, `gait_samples`, `speed`, `root_motion`, `set_root_motion`, `style`, `overrides`, `samples`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |
| `walk_stop` | Build a one-shot from the walk at phase to accepted idle; gait_duration/gait_samples describe the separate reference. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `phase`, `gait_duration`, `gait_samples`, `speed`, `root_motion`, `set_root_motion`, `style`, `overrides`, `samples`, `roles`, `profile`, `spine_chain`, `loop_mode`, `overwrite`, `dry_run` |

### `animation_motion` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: walk_cycle \| run_cycle \| idle_cycle \| cycle \| character_setup \| secondary_motion \| jump \| turn_cycle \| strafe_cycle \| walk_start \| walk_stop | Cycle/move to build, character_setup for the whole locomotion set, or secondary_motion to bake spring bones into an existing clip. |
| `preset` | string: walk \| run \| idle \| turn \| strafe \| jump | cycle: walk/run/idle/strafe loops or jump/turn one-shots. Dedicated-op timing, contact and ownership contracts apply. |
| `player_path` | string | Scene path to the AnimationPlayer that receives the clip. |
| `skeleton_path` | string | Scene path to the Skeleton3D (default: the first one). |
| `animation_name` | string | Clip name (default: the cycle name). |
| `duration` | number | Seconds per clip. Omitted: idle 3s; run rig-relative cadence (0.6-1.5s); jump max(1s, ballistic flight/0.55); turn scales with stages; walk/strafe/start-stop 1s. Explicit duration is honored or refused with a typed error. |
| `style` | string: default \| responsive \| grounded \| relaxed \| heavy \| sneaky | default = responsive; grounded optional; relaxed/heavy/sneaky retune responsive. Overrides win. Results report applied/omitted anatomy features. |
| `overrides` | object | Gait: stride,knee_bend,arm_swing,arm_twist,bob,sway,hip_yaw,hip_roll,chest_yaw,twist_spread,lean,foot_lift,elbow,elbow_swing,lag,stance,crouch. Gait/idle hands (turn also consumes wrist_swing, forearm_twist, wrist_sway and hand_relax): elbow_swing,elbow_lag/wrist_lag (0..0.25 cycles), wrist_swing/forearm_twist (+/-20 deg), wrist_sway (+/-10), arm_variation (0..3), variation_seed (integer 0..2147483647), hand_relax (0..45; validated fingers/palm). Gait upper body: torso_twist (+/-45), torso_flex/torso_roll/head_nod/head_roll (+/-10), head_lag (0..0.25), head_stabilize (0..1). Idle: amplitude,head_amplitude,look,twist,bob,sway,shift,noise,lean,arm_sway,elbow,arm_twist,twist_spread,planted. |
| `samples` | number | Keys/s (60; 4-120). Walk/run need >=24 intervals; jump/turn/start/stop use >=120/s. At most 1200 intervals; results report effective density. |
| `root_motion` | boolean | Key character-root translation at the cycle's implied speed (on by default for strafe_cycle, off for other operations); wires player.root_motion_track unless set_root_motion=false. Set false for an in-place strafe shuffle. |
| `set_root_motion` | boolean | root_motion: also set AnimationPlayer.root_motion_track in the same action (on). |
| `speed` | number | Gait: target ground speed in m/s. Walk rejects unreachable explicit speeds with VALUE_OUT_OF_RANGE; omit for a rig-relative default. Other gaits report any cap. |
| `direction` | string: left \| right | turn_cycle / strafe_cycle: which way to turn or step (left). |
| `angle` | number | turn_cycle: turn angle in degrees (90). |
| `steps` | integer | turn_cycle: 1..8 dominant pivot stages (1), each at most 100 degrees; one final stance-recovery footfall is reported separately. |
| `height` | number | jump: apex height in metres; omitted scales to the measured rig. |
| `crouch` | number | jump: anticipation/landing crouch depth in metres; omitted scales to the measured rig. |
| `distance` | number | jump: forward travel in metres over the clip (0 = in place). |
| `phase` | number | walk_start/walk_stop: gait phase (0-1) the transition meets, e.g. 0 = left contact (0). |
| `gait_duration` | number | walk_start/walk_stop: period of the walk being joined, seconds (1.0), independent of transition duration. |
| `gait_samples` | number | walk_start/walk_stop: walk reference samples per second (60, clamped 4-120 and raised to at least 24 intervals), independent of transition density. |
| `stride` | number | Gait: leg swing, degrees (walk 18, run 25). |
| `knee_bend` | number | Gait: planted crouch control, degrees (walk 8, run 36). |
| `arm_swing` | number | Gait: arm counter-swing, degrees (responsive walk 20, run 28). |
| `arm_down` | number | Lower the arms this many degrees from the rest pose (T-pose rigs). |
| `bob` | number | Pelvis bob, metres peak-to-peak (walk 0.05; idle 0.006). |
| `sway` | number | Pelvis lateral sway, metres (walk 0.02; idle 0.012). |
| `lean` | number | Forward lean, degrees (walk 3, run 15; idle 1.5). |
| `amplitude` | number | idle_cycle: breathing chest rotation, degrees (1.6). |
| `head_amplitude` | number | idle_cycle: head nod/drift, degrees (0.8). |
| `spine_chain` | array | Torso chain for twist/lean, hips first (auto-detected; must be one parent chain). |
| `twist_spread` | number | 0 keeps the twist on the hips, 1 spreads it over the whole chain (1; also an override key). |
| `planted` | boolean (default `true`) | idle_cycle: solve both legs against their rest ankles so the feet stay on the floor while the pelvis moves (on; pass false for the old pelvis-only clip, e.g. when you key the feet yourself). |
| `roles` | object | Bone roles, e.g. {"thigh_l": "B-thigh.L"}; missing ones auto-detect. |
| `profile` | string | Saved rig profile (name or res:// path) from animation_inspect rig_profile; supplies the roles. |
| `bones` | array | secondary_motion: jiggle bones to bake (must be unkeyed in the clip). |
| `stiffness` | number | secondary_motion: spring stiffness, 1/s^2 (120; hair ~120, heavy tail ~30). |
| `damping` | number | secondary_motion: spring damping, 1/s (12; lower swings longer). |
| `loop_mode` | string: none \| linear \| pingpong | Loop mode (none; cycles use linear). |
| `overwrite` | boolean | Replace an existing clip with the same name (off; character_setup defaults to on). |
| `active` | boolean | character_setup: enable the AnimationTree right away (off; an active tree drives the scene while you edit). |
| `tree_path` | string | character_setup: scene path for the AnimationTree (default: an existing tree wired to the player, else a new sibling). |
| `idle_duration` | number | character_setup: idle clip length in seconds (3.0). |
| `run_duration` | number | character_setup: explicit run length; omitted uses shared rig-relative run timing. |
| `run_speed` | number | character_setup: explicit run speed; omitted uses shared resolver. Solved speed must exceed walk and fit rig reach. |
| `include_jump` | boolean | character_setup: also build a jump clip and a one-shot layer with a request parameter (off). |
| `include_turn` | boolean | character_setup: also build a turn_<direction> clip (off). |
| `jump_duration` | number | character_setup: jump clip length in seconds (1.2). |
| `turn_duration` | number | character_setup: explicit turn length; omitted uses automatic staging. Clip only, no actor-yaw controller. |
| `dry_run` | boolean | Report without committing (off). |

Required: `op`.

### Examples

```json
{"animation_name":"walk","duration":1.0,"loop_mode":"linear","op":"walk_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"run","duration":0.6,"loop_mode":"linear","op":"run_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"idle","duration":3.0,"loop_mode":"linear","op":"idle_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"run","duration":0.6,"loop_mode":"linear","op":"cycle","player_path":"/Main/Rig/AnimationPlayer","preset":"run","skeleton_path":"/Main/Rig/Skeleton3D"}
{"include_jump":true,"op":"character_setup","player_path":"/Main/Rig/AnimationPlayer","run_speed":2.0,"skeleton_path":"/Main/Rig/Skeleton3D","speed":1.1}
{"animation_name":"walk","bones":["B-hair01","B-hair02"],"damping":12.0,"op":"secondary_motion","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D","stiffness":120.0}
{"animation_name":"jump","crouch":0.25,"duration":1.2,"height":0.6,"op":"jump","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"angle":90,"animation_name":"turn_left","direction":"left","duration":0.7,"op":"turn_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"strafe_left","direction":"left","duration":0.9,"loop_mode":"linear","op":"strafe_cycle","player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"walk_start","duration":0.35,"op":"walk_start","phase":0.0,"player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
{"animation_name":"walk_stop","duration":0.35,"op":"walk_stop","phase":0.5,"player_path":"/Main/Rig/AnimationPlayer","skeleton_path":"/Main/Rig/Skeleton3D"}
```

## `animation_rig_modifiers`

Skeleton modifier setup: IK, springs, look-at, retarget, twist.

Handler: `res://addons/godot_ai_animation/handlers/rig.gd`

| op | What it does | Params |
| --- | --- | --- |
| `ik_setup` | Attach a 3D IK modifier to a skeleton and wire it to a target node. kind=spline follows a Path3D (target_path) instead, because SplineIK3D solves against a path. Boundary: Native Godot 4.7.2 Jacobian exceeds the validated point-target accuracy tolerance. Use two_bone, ccdik or fabrik. | `skeleton_path`, `kind`, `chain`, `target_path`, `target_name`, `pole_path`, `use_virtual_end`, `end_bone_length`, `name`, `active`, `dry_run` |
| `spring_setup` | Attach SpringBoneSimulator3D settings with a root and descendant end bone. Single leaf bones are unavailable. Collisions require world_origin center; node/bone centers with collisions fail native 4.7.2 contact checks. Redo resets the restored simulator from the current pose. Boundary: Node/bone centers with collisions exceed native contact tolerance on rotated rigs. Use world_origin for collisions, or omit collisions for relative centers. | `skeleton_path`, `springs`, `name`, `active`, `mutable_bone_axes`, `dry_run` |
| `look_at_setup` | Attach a look-at modifier so one bone tracks a target node (created in front of the bone when omitted). | `skeleton_path`, `bone`, `target_path`, `target_name`, `forward_axis`, `origin_from`, `origin_bone`, `origin_node`, `origin_offset`, `origin_safe_margin`, `use_angle_limitation`, `primary_limit_angle`, `secondary_limit_angle`, `use_secondary_rotation`, `primary_axis`, `relative`, `duration`, `name`, `active`, `dry_run` |
| `retarget_setup` | Retarget a source onto child skeletons through RetargetModifier3D and a bone-name profile. Reconfigure toolkit-created modifiers or native modifiers with rest-pose children. Existing native authored-child poses without the persistence helper cannot survive Undo/reopen on Godot 4.7.2 and are unavailable. Boundary: Existing native retargets with non-rest child inputs and no persistence helper cannot preserve exact Undo. Use a toolkit-created retarget or rest child inputs. | `skeleton_path`, `target_path`, `profile`, `position`, `rotation`, `scale`, `use_global_pose`, `move_target`, `name`, `active`, `dry_run` |
| `twist_setup` | Attach a BoneTwistDisperser3D to spread a reference bone's twist toward the chain root. The reference is the end bone's parent unless disperse.extend_end_bone=true. The root/end default to the detected spine chain; mode picks even or weighted distribution. Godot builds the joint list at runtime, so custom amounts live in the Inspector. Created inactive. | `skeleton_path`, `disperse`, `spine_chain`, `name`, `active`, `influence`, `mutable_bone_axes`, `dry_run` |

### `animation_rig_modifiers` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: ik_setup \| spring_setup \| look_at_setup \| retarget_setup \| twist_setup | Rig op to run. |
| `skeleton_path` | string | Skeleton3D/2D path (default: first one). |
| `kind` | string: 3d \| 2d \| two_bone \| ccdik \| fabrik \| spline | rig_chain: 3d|2d. ik_setup: two_bone|ccdik|fabrik|spline (Path3D). Jacobian is unavailable: native 4.7.2 reach exceeds tolerance. |
| `chain` | array | ik_setup: bones root -> effector (3 for two_bone, else root + end). |
| `target_path` | string | ik_setup: target node (Path3D for spline); created at the current effector if omitted. |
| `target_name` | string | ik_setup: name of the created target (IKTarget). |
| `pole_path` | string | ik_setup two_bone: pole node for the bend. |
| `use_virtual_end` | boolean | ik_setup two_bone: last chain bone = effector (off). |
| `end_bone_length` | number | ik_setup: virtual end length (0.1). |
| `active` | boolean | Modifier setups: enable now (off). |
| `springs` | array | spring_setup: [{root_bone, end_bone?, stiffness?, drag?, gravity?, radius?}]; end_bone = leaf. |
| `mutable_bone_axes` | boolean | spring_setup/twist_setup: update axes from the current pose (engine default). |
| `influence` | number | twist_setup: blend weight, clamped 0-1 (1). |
| `bone` | string | look_at: bone that tracks the target. |
| `spine_chain` | array | Recipes: torso chain, hips first (auto-detected). |
| `disperse` | object | twist_setup: {root_bone, end_bone?, mode? even|weighted, weight_position?, damping?, twist_from_rest?}; root/end default to the chain. |
| `forward_axis` | string: +x \| -x \| +y \| -y \| +z \| -z | look_at: look direction (+z). |
| `origin_from` | string: self \| bone \| external_node | look_at: look-direction source (self). |
| `origin_bone` | string | look_at: origin bone (origin_from=bone). |
| `origin_node` | string | look_at: origin node (with external_node). |
| `origin_offset` | any | look_at: origin offset. |
| `origin_safe_margin` | number | look_at: origin dead zone. |
| `use_angle_limitation` | boolean | look_at: clamp the rotation (off). |
| `primary_limit_angle` | number | look_at: primary limit, degrees. |
| `secondary_limit_angle` | number | look_at: secondary limit, degrees. |
| `use_secondary_rotation` | boolean | look_at: secondary axis rotation (off). |
| `primary_axis` | string: x \| y \| z | look_at: primary rotation axis (y). |
| `relative` | boolean | look_at: relative to rest (off). |
| `duration` | number | look_at: turn time, seconds (0 = instant). |
| `profile` | string | retarget_setup: auto|humanoid|res:// path; recipes: saved rig profile. |
| `position` | boolean | retarget_setup: bone positions (off). |
| `rotation` | boolean (default `true`) | retarget_setup: bone rotations (on). |
| `scale` | boolean | retarget_setup: bone scales (off). |
| `use_global_pose` | boolean | retarget_setup: global poses (off; length match). |
| `move_target` | boolean | retarget_setup: move target under modifier (on). |
| `name` | string | Pose name under res://animation_toolkit/poses/. |
| `dry_run` | boolean | Report without committing (off). |

Required: `op`.

### Examples

```json
{"chain":["B-upperArm.L","B-forearm.L","B-hand.L"],"kind":"two_bone","op":"ik_setup","skeleton_path":"/Main/Rig/Skeleton3D","target_name":"HandTarget"}
{"op":"spring_setup","skeleton_path":"/Main/Rig/Skeleton3D","springs":[{"drag":0.2,"end_bone":"B-hand.L","gravity":0.1,"radius":0.05,"root_bone":"B-forearm.L","stiffness":0.3}]}
{"bone":"B-head","forward_axis":"+z","op":"look_at_setup","skeleton_path":"/Main/Rig/Skeleton3D","target_name":"HeadTarget"}
{"op":"retarget_setup","profile":"auto","skeleton_path":"/Main/Source/Skeleton3D","target_path":"/Main/Target/Skeleton3D"}
{"disperse":{"end_bone":"B-chest","mode":"even","root_bone":"B-hips"},"op":"twist_setup","skeleton_path":"/Main/Rig/Skeleton3D"}
```

## `animation_sequence`

Compose character clips and saved poses on one timeline.

Handler: `res://addons/godot_ai_animation/handlers/sequence.gd`

| op | What it does | Params |
| --- | --- | --- |
| `compose` | Compose native 3D curves and saved poses with timed fades and contact markers. Missing channels hold authored/prior values. Pause the destination and deactivate linked trees; only two concurrent fade contributors and translation extraction are supported. | `player_path`, `skeleton_path`, `animation_name`, `duration`, `segments`, `samples`, `overwrite`, `dry_run` |

### `animation_sequence` parameters

| Param | Type | Notes |
| --- | --- | --- |
| `op` | string: compose | Compose a timed character clip. |
| `player_path` | string | AnimationPlayer receiving the clip. |
| `skeleton_path` | string | Skeleton3D animated by the clips and poses. |
| `animation_name` | string | Output clip name (sequence). |
| `duration` | number | Authored timeline seconds. Extracted outputs append a reported 67.667 ms stationary tail for complete Player/Tree travel at 30/60/120 FPS. |
| `segments` | array | Ordered timeline segments: {start, duration, source_animation or pose_name or inline pose, source_start?, source_end?, fade_in?, contacts?: [{name,time}]}. The first starts at 0; gaps hold the previous pose. A saved pose comes from animation_rig pose_save. |
| `samples` | integer | Output samples per second (30, max 1200 keys per track). |
| `overwrite` | boolean | Replace an existing output clip (false). |
| `dry_run` | boolean | Validate and report without a scene change (false). |

Required: `op`, `player_path`, `skeleton_path`, `duration`, `segments`.

### Examples

```json
{"animation_name":"action","duration":2.0,"op":"compose","player_path":"/Main/Rig/AnimationPlayer","segments":[{"duration":1.0,"source_animation":"walk","start":0.0},{"contacts":[{"name":"impact","time":0.4}],"duration":1.2,"fade_in":0.2,"source_animation":"kick","start":0.8}],"skeleton_path":"/Main/Rig/Skeleton3D"}
```
