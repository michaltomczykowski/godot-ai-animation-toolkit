"""Bind a saved external attachment to its public calls, disk bytes and stock playback."""
import json
import pathlib
import re

OPERATION = "animation_rig.attach_to_bone_3d"
SUITE = "animation_rig_bone_attachment"
HISTORY_TEST = "test_snap_and_one_undo_redo_preserve_linked_prop_ownership"
REFUSAL_TEST = "test_invalid_offset_bone_and_topology_leave_scene_and_history_unchanged"
CHECKER = "tools/check_bone_attachment_playback.gd"
RUNTIME = "animation_toolkit/runtime/external_bone_follower_v1.gd"
TEMPLATE = "addons/godot_ai_animation/runtime/external_bone_follower_v1.gd"
CHARACTER = "repair_sequence_fixture.tscn"


def require(condition, message):
    if not condition:
        raise ValueError("Attachment evidence: " + message)


def verify(native, context, public, support, snapshots, test_begins):
    scene = native["scene"]
    require(re.fullmatch(r"res://animation_toolkit/bone_attachment_[0-9a-f]{32}/level\.tscn", scene),
            "unexpected authored scene")
    driver = "mcp_bone_attachment.py"
    group = native["id"].rsplit(":", 1)[0]

    def related(events):
        return sorted((e for e in events if e["id"].rsplit(":", 1)[0] == group and e["driver"] == driver),
                      key=lambda e: e["sequence"])

    require(native["driver"] == driver, "native run is from another driver")
    command = native["command"]
    engine_path = pathlib.PureWindowsPath if context["platform"] == "windows" else pathlib.PurePosixPath
    require(len(command) == 8 and engine_path(command[0]) == engine_path(context["engine_command"])
            and command[1:3] == ["--headless", "--path"]
            and command[4:] == ["--script", "res://" + CHECKER, "--", scene], "stock command differs")
    matches = [s for s in related(snapshots) if s.get("validator") == "bone_attachment_v1"
               and s.get("operation") == OPERATION and s["row"].get("native_case_id") == native["id"]]
    require(len(matches) == 1 and matches[0]["sequence"] > native["sequence"]
            and matches[0]["row"]["scene"] == scene, "missing or ambiguous disk snapshot")
    disk = matches[0]["row"]["disk_states"]
    require(set(disk) == {"before", "dry_run", "refused", "applied", "reopened"}, "missing disk states")
    calls = related(public)
    require(len(calls) == 4 and all(c["operation"] == OPERATION and c["scene"] == scene for c in calls),
            "expected four public attachment requests")
    preview, denial, write, repeat = calls
    base = {"op": "attach_to_bone_3d", "prop_path": "/Level/Lamp", "skeleton_path": "/Level/Character/Skeleton3D",
            "bone_name": "Root", "grip_offset": {"position": [0.1, 0.25, -0.2]}, "scene_file": scene}
    prop = "/Level/Character/LampAttachment/Lamp"
    require([c["params"] for c in calls] ==
            [dict(base, dry_run=True), base, dict(base, allow_project_runtime=True), dict(base, prop_path=prop)],
            "requests do not describe the same prop, bone, offset and scene")
    require(preview["response"].get("would_change") is True and preview["response"].get("changed") is False
            and preview["response"].get("runtime_file_planned") is (disk["before"]["runtime"] is None)
            and denial["response"].get("error", "").startswith("INVALID_PARAMS:")
            and "allow_project_runtime" in denial["response"]["error"], "dry run or missing-consent refusal differs")
    require(write["response"].get("changed") is True and write["response"].get("external") is True
            and write["response"].get("runtime_file_created") is (disk["before"]["runtime"] is None)
            and write["response"].get("runtime_path") == "res://" + RUNTIME
            and write["response"].get("prop_path") == prop and write["response"].get("undoable") is True
            and repeat["response"].get("changed") is False and repeat["response"].get("undoable") is False,
            "mutation or repeat differs")
    support = related(support)
    opened, saved, reopened, *tests = support
    require([e["public_tool"] for e in (opened, saved, reopened)] == ["scene_open", "scene_save", "scene_open"]
            and all(e["response"].get("path") == scene for e in (opened, saved, reopened))
            and reopened["response"].get("reloaded_from_disk") is True and opened["sequence"] < preview["sequence"]
            and repeat["sequence"] < saved["sequence"] < reopened["sequence"] < native["sequence"],
            "save/reopen sequence differs")
    deps = context["dependencies"]
    dependencies = [TEMPLATE, "test_project/" + CHARACTER, "test_project/" + CHECKER,
                    "test_project/tests/fixtures/bone_attachment/level.tscn",
                    "test_project/tests/test_animation_rig_bone_attachment.gd", "tools/" + driver,
                    "tools/operation_bone_attachment_checks.py"]
    require(all(p in deps for p in dependencies), "missing test or fixture source identity")
    before, applied, final = disk["before"], disk["applied"], disk["reopened"]
    require(before == disk["dry_run"] == disk["refused"] and before["runtime"] in (None, before["template"])
            and before["level"] == deps[dependencies[3]]["sha256"] and applied["level"] == before["level"]
            and final["level"] != before["level"] and re.fullmatch(r"[0-9a-f]{64}", final["level"])
            and all(s["character"] == deps["test_project/" + CHARACTER]["sha256"] and
                    s["template"] == deps[TEMPLATE]["sha256"] for s in disk.values())
            and applied["runtime"] == final["runtime"] == before["template"], "disk hashes conflict")
    expected_tests = {HISTORY_TEST: 56, REFUSAL_TEST: 64}
    require(len(tests) == len(expected_tests), "missing individual history or refusal run")
    for test, (name, minimum) in zip(tests, expected_tests.items(), strict=True):
        request = {"suite": SUITE, "test_name": name, "verbose": True}
        begin = [e for e in related(test_begins) if e["id"] == test.get("test_run_begin_id")]
        result = test["response"]
        rows = result.get("results", [])
        require(test["public_tool"] == "test_run" and test["request"] == request and len(begin) == 1
                and begin[0]["request"] == request and reopened["sequence"] < begin[0]["sequence"] < test["sequence"]
                and result.get("failed") == 0 and not result.get("engine_errors") and not result.get("tool_route_errors")
                and len(rows) == 1 and rows[0].get("test") == name and rows[0].get("suite") == SUITE
                and rows[0].get("passed") is True and not rows[0].get("skipped")
                and rows[0].get("assertion_count", 0) >= minimum, "individual editor witness failed: " + name)
    marker = "BONE_ATTACHMENT_STOCK="
    reports = [json.loads(line[len(marker):]) for line in native["stdout"].splitlines() if line.startswith(marker)]
    require(native["returncode"] == 0 and "ERROR:" not in native["stdout"] + native["stderr"]
            and len(reports) == 1, "stock Godot checker failed")
    report = reports[0]
    require(report.get("source_scene") == scene and report.get("failures") == [] and report.get("samples") == 2
            and report.get("frozen") is True and report.get("inputs") ==
            {"level.tscn": final["level"], CHARACTER: final["character"], RUNTIME: final["runtime"],
             CHECKER: deps["test_project/" + CHECKER]["sha256"]}, "stock playback inputs or pose checks differ")
    return {"id": native["id"], "operation": OPERATION, "scope": "candidate", "route": "public_output_native_godot",
            "raw_event_id": native["id"], "public_case_ids": [write["id"]], "snapshot_case_id": matches[0]["id"],
            "editor_test_ids": [t["id"] for t in tests], "driver": driver,
            "checks": dict.fromkeys(("valid_effect", "reported_errors", "source_unchanged", "typed_errors",
                                     "dry_run", "undo_redo", "save_reopen", "playback", "file_effect"), "pass")}
