"""Run the external Godot AI MCP registration probe against a live editor.

CI starts a fresh Godot 4.7.2 headless editor with the toolkit and core addons
enabled. The probe crosses the Python attach bridge, backend, WebSocket editor
session, custom-tool registry and toolkit handlers before/after core reload.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import uuid
from gate_diagnostics import bounded_run
from operation_case_collector import record_native_result


def port_open(port: int) -> bool:
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except OSError:
        return False


def tail(path: Path, count: int = 50) -> str:
    if not path.exists():
        return "(editor log was not created)"
    return "\n".join(path.read_text(encoding="utf-8", errors="replace").splitlines()[-count:])


def godot_executable(requested: str) -> str:
    if os.name == "nt" and not Path(requested).is_file():
        # setup-godot adds an extensionless hard link named `godot` to PATH.
        # Bash can launch it, but Win32 CreateProcess cannot.
        version = os.environ.get("GODOT_VERSION", "4.7.2")
        installed = Path.home() / "godot" / f"Godot_v{version}-stable_win64.exe"
        if not installed.is_file():
            raise FileNotFoundError(f"setup-godot executable not found: {installed}")
        return str(installed)
    return requested


def probe(args: argparse.Namespace, reload: bool = False) -> subprocess.CompletedProcess[str]:
    cmd = [
        sys.executable, str(Path(__file__).with_name("mcp_probe.py")),
        "--core-root", str(args.core_root),
        "--port", str(args.port), "--ws-port", str(args.ws_port),
        "--activate-auto", "--valid-pulse-scene", "res://repair_mcp_ci/route.tscn",
    ]
    if reload:
        cmd.append("--reload")
    return subprocess.run(cmd, capture_output=True, text=True, timeout=35, check=False)


def motion_gate(args: argparse.Namespace) -> bool:
    """Check every saved motion variant through the external MCP route."""
    ops = ("walk_cycle", "idle_cycle", "cycle", "run_cycle", "jump", "turn_cycle",
           "strafe_cycle", "walk_start", "walk_stop")
    common = [
        "--core-root", str(args.core_root),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ]
    create = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_motion_remaining_cycles.py")),
        *common, "--project-root", str(args.project),
        "--ops", *ops,
    ], capture_output=True, text=True, timeout=90, check=False)
    prefix = "MCP_MOTION_REMAINING="
    payload = next((line[len(prefix):] for line in create.stdout.splitlines()
                    if line.startswith(prefix)), "")
    if create.returncode or not payload:
        print("MCP_CI_FAIL=motion_create")
        print((create.stdout + create.stderr)[-2500:])
        return False
    result = json.loads(payload)
    if result.get("failures"):
        print("MCP_CI_FAIL=motion_create: " + json.dumps(result["failures"]))
        return False
    expected_ops = set(ops)
    created_ops = {row.get("op") for row in result.get("operations", [])}
    if created_ops != expected_ops or len(result.get("operations", [])) != len(ops):
        print("MCP_CI_FAIL=motion_create: wrong operation set " + repr(created_ops))
        return False
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_motion_audit_saved.py")),
        *common, "--project-root", str(args.project), "--run-id", result["run_id"],
        "--ops", *ops, "--max-slide", "0.016", "--run-flight-gate",
    ], capture_output=True, text=True, timeout=90, check=False)
    summary = next((line for line in audit.stdout.splitlines()
                    if line.startswith("MCP_MOTION_SAVED_AUDIT_SUMMARY=")), "")
    if audit.returncode or not summary:
        print("MCP_CI_FAIL=motion_playback")
        print((audit.stdout + audit.stderr)[-3500:])
        return False
    audit_prefix = "MCP_MOTION_SAVED_AUDIT="
    audit_payload = next((line[len(audit_prefix):] for line in audit.stdout.splitlines()
                          if line.startswith(audit_prefix)), "")
    if not audit_payload:
        print("MCP_CI_FAIL=motion_playback: missing audit rows")
        return False
    rows = json.loads(audit_payload)
    expected_rows = {(op, fps) for op in expected_ops for fps in (30, 60, 120)}
    actual_rows = {(row.get("op"), row.get("fps")) for row in rows}
    translating = {"walk_cycle", "cycle", "run_cycle", "jump", "strafe_cycle",
                   "walk_start", "walk_stop"}
    inert = [f"{row.get('op')}@{row.get('fps')}" for row in rows
             if row.get("op") in translating
             and float(row.get("body_travel") or 0.0) <= 0.1]
    if len(rows) != len(expected_rows) or actual_rows != expected_rows or inert:
        print("MCP_CI_FAIL=motion_playback: missing or inert samples "
              + json.dumps({"actual": sorted(actual_rows), "inert": inert}))
        return False
    print("MCP_CI_PASS=motion_playback " + summary, flush=True)
    for row in result["operations"]:
        op = row["op"]
        command = [
            godot_executable(args.godot), "--headless", "--path",
            str(args.project), "--script",
            "res://tools/check_motion_remaining_runtime.gd", "--",
            row["scene"], op,
        ]
        playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
        record_native_result("animation_motion." + op, row["scene"], command, playback)
        marker = "MOTION_REMAINING_RUNTIME="
        reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                         if line.startswith(marker)), "")
        if playback.returncode or not reported:
            print("MCP_CI_FAIL=motion_saved_runtime:" + op)
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        runtime = json.loads(reported)
        if runtime.get("failures") or runtime.get("moving", 0) < 1:
            print("MCP_CI_FAIL=motion_saved_runtime:" + op + " " + reported)
            return False
        print("MCP_CI_PASS=motion_saved_runtime:" + op, flush=True)
    return True


def short_run_default_gate(args: argparse.Namespace) -> bool:
    """Keep the public small-rig default reachable and airborne on both OSes."""
    common = [
        "--core-root", str(args.core_root),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ]
    create = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_motion_remaining_cycles.py")),
        *common, "--project-root", str(args.project),
        "--fixture", "repair_synthetic_short.tscn",
        "--ops", "run_cycle", "--use-default-duration",
    ], capture_output=True, text=True, timeout=90, check=False)
    marker = "MCP_MOTION_REMAINING="
    payload = next((line[len(marker):] for line in create.stdout.splitlines()
                    if line.startswith(marker)), "")
    if create.returncode or not payload:
        print("MCP_CI_FAIL=short_run_create")
        print((create.stdout + create.stderr)[-2500:])
        return False
    result = json.loads(payload)
    rows = result.get("operations", [])
    write = rows[0].get("write", {}) if len(rows) == 1 else {}
    if (result.get("failures") or len(rows) != 1
            or not 0.68 < float(write.get("length", 0)) < 0.78
            or float(write.get("clamp_shortfall_m", 1)) > 0.001):
        print("MCP_CI_FAIL=short_run_create: " + json.dumps({
            "failures": result.get("failures"), "write": write}))
        return False
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_motion_audit_saved.py")),
        *common, "--project-root", str(args.project), "--run-id", result["run_id"], "--ops", "run_cycle",
        "--run-flight-gate", "--max-slide", "0.016",
    ], capture_output=True, text=True, timeout=90, check=False)
    audit_marker = "MCP_MOTION_SAVED_AUDIT="
    audit_payload = next((line[len(audit_marker):] for line in audit.stdout.splitlines()
                          if line.startswith(audit_marker)), "")
    played = json.loads(audit_payload) if audit_payload else []
    if (audit.returncode or len(played) != 3
            or {row.get("fps") for row in played} != {30, 60, 120}
            or any(row.get("passed") is not True or row.get("open_error")
                   or row.get("error") or row.get("failed_checks") for row in played)):
        print("MCP_CI_FAIL=short_run_playback")
        print((audit.stdout + audit.stderr)[-3500:])
        return False
    print("MCP_CI_PASS=short_run_default 3/3 played rows", flush=True)
    return True


def motion_setup_gate(args: argparse.Namespace) -> bool:
    """Check saved locomotion tree and baked secondary track through Godot AI."""
    route = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_motion_setup_secondary.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=90, check=False)
    marker = "MCP_MOTION_SETUP_SECONDARY="
    reported = next((line[len(marker):] for line in route.stdout.splitlines()
                     if line.startswith(marker)), "")
    if route.returncode or not reported:
        print("MCP_CI_FAIL=motion_setup_route")
        print((route.stdout + route.stderr)[-2500:])
        return False
    result = json.loads(reported)
    if result.get("failures"):
        print("MCP_CI_FAIL=motion_setup_route "
              + json.dumps(result["failures"]))
        return False
    print("MCP_CI_PASS=motion_setup_route", flush=True)
    command = [
        godot_executable(args.godot), "--headless", "--path",
        str(args.project), "--script",
        "res://tools/check_motion_setup_runtime.gd", "--",
        result["row"]["scene"],
    ]
    playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
    for op in ("character_setup", "secondary_motion"):
        record_native_result("animation_motion." + op, result["row"]["scene"], command, playback)
    marker = "MOTION_SETUP_RUNTIME="
    reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                     if line.startswith(marker)), "")
    if playback.returncode or not reported:
        print("MCP_CI_FAIL=motion_setup_saved_runtime")
        print((playback.stdout + playback.stderr)[-2500:])
        return False
    runtime = json.loads(reported)
    if (runtime.get("failures") or runtime.get("thigh_change", 0.0) < 0.001
            or runtime.get("root_extraction", 0.0) < 0.01
            or runtime.get("jaw_range", 0.0) < 0.001):
        print("MCP_CI_FAIL=motion_setup_saved_runtime " + reported)
        return False
    print("MCP_CI_PASS=motion_setup_saved_runtime", flush=True)
    return True


def character_history_gate(args: argparse.Namespace) -> bool:
    result = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_character_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_CHARACTER_HISTORY="
    report = next((line[len(marker):] for line in result.stdout.splitlines()
                   if line.startswith(marker)), "")
    if result.returncode or not report or not json.loads(report).get("passed"):
        print("MCP_CI_FAIL=character_history")
        print((result.stdout + result.stderr)[-5000:])
        return False
    print("MCP_CI_PASS=character_history", flush=True)
    return True


def graph_playback_gate(args: argparse.Namespace) -> bool:
    history = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_graph_history.py")),
        "--core-root", str(args.core_root), "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
        "--godot", godot_executable(args.godot), "--project-root", str(args.project),
    ], capture_output=True, text=True, timeout=120, check=False)
    prefix = "MCP_GRAPH_HISTORY="
    payload = next((line[len(prefix):] for line in history.stdout.splitlines()
                    if line.startswith(prefix)), "")
    if history.returncode or not payload or not json.loads(payload).get("passed"):
        print("MCP_CI_FAIL=graph_history")
        print((history.stdout + history.stderr)[-4500:])
        return False
    print("MCP_CI_PASS=graph_history", flush=True)
    playable_graphs = ("state_machine", "blend_space", "blend_space_2d",
                       "blend_tree", "graph_get", "locomotion",
                       "locomotion_state_machine", "one_shot_layer",
                       "additive_lean", "wire_parameter")
    audited_graphs = (*playable_graphs, "wire")
    check = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_graph_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
        "--only", *audited_graphs,
    ], capture_output=True, text=True, timeout=60, check=False)
    prefix = "MCP_GRAPH_AUDIT="
    payload = next((line[len(prefix):] for line in check.stdout.splitlines()
                    if line.startswith(prefix)), "")
    if check.returncode or not payload:
        print("MCP_CI_FAIL=graph_get")
        print((check.stdout + check.stderr)[-2500:])
        return False
    result = json.loads(payload)
    operations = result.get("operations", [])
    expected_graphs = set(audited_graphs)
    if (result.get("failures") or len(operations) != len(expected_graphs)
            or {row.get("op") for row in operations} != expected_graphs):
        print("MCP_CI_FAIL=graph_get: " + json.dumps(result.get("failures", [])))
        return False
    print("MCP_CI_PASS=graph_topology", flush=True)
    for row in operations:
        if row["op"] == "wire":
            continue
        command = [
            godot_executable(args.godot), "--headless", "--path", str(args.project),
            "--script", "res://tools/verify_saved_graph_playback.gd", "--",
            row["scene"],
        ]
        playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
        canonical_op = {"blend_space_2d":"blend_space", "locomotion_state_machine":"locomotion", "wire_parameter":"wire"}.get(row["op"],row["op"])
        record_native_result("animation_graph." + canonical_op, row["scene"], command, playback)
        if playback.returncode or "GRAPH_SAVED_PLAYBACK_PASS:" not in playback.stdout:
            print("MCP_CI_FAIL=graph_saved_playback:" + row["op"])
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        print("MCP_CI_PASS=graph_saved_playback:" + row["op"], flush=True)
    return True


def modifier_playback_gate(args: argparse.Namespace) -> bool:
    """Exercise every modifier through Godot AI and activate its saved scene."""
    common = [
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ]
    script_dir = Path(__file__).parent
    cases = (
        ("mcp_rig_modifiers_audit.py", "MCP_RIG_MODIFIERS=",
         "res://tools/check_rig_modifiers_runtime.gd", "RIG_MODIFIER_RUNTIME=",
         {"ik_setup", "spring_setup", "look_at_setup", "twist_setup"}),
        ("mcp_retarget_audit.py", "MCP_RETARGET=",
         "res://tools/check_retarget_runtime.gd", "RETARGET_RUNTIME=",
         {"retarget_setup"}),
    )
    for audit_script, marker, runtime_script, runtime_marker, expected in cases:
        audit = subprocess.run(
            [sys.executable, str(script_dir / audit_script), *common],
            capture_output=True, text=True, timeout=90, check=False,
        )
        payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                        if line.startswith(marker)), "")
        if audit.returncode or not payload:
            print("MCP_CI_FAIL=modifier_route:" + audit_script)
            print((audit.stdout + audit.stderr)[-3000:])
            return False
        result = json.loads(payload)
        rows = result.get("rows", [result["row"]] if "row" in result else [])
        ops = {row.get("op", "retarget_setup") for row in rows}
        if result.get("failures") or len(rows) != len(expected) or ops != expected:
            print("MCP_CI_FAIL=modifier_route:" + audit_script + " "
                  + json.dumps({"failures": result.get("failures"), "ops": sorted(ops)}))
            return False
        for row in rows:
            op = row.get("op", "retarget_setup")
            command = [godot_executable(args.godot), "--headless", "--path",
                       str(args.project), "--script", runtime_script, "--", row["scene"]]
            if op != "retarget_setup":
                command.append(op)
            playback = subprocess.run(command, capture_output=True, text=True,
                                      timeout=30, check=False)
            record_native_result("animation_rig_modifiers." + op, row["scene"], command, playback)
            reported = next((line[len(runtime_marker):]
                             for line in playback.stdout.splitlines()
                             if line.startswith(runtime_marker)), "")
            if playback.returncode or not reported:
                print("MCP_CI_FAIL=modifier_saved_playback:" + op)
                print((playback.stdout + playback.stderr)[-2500:])
                return False
            runtime = json.loads(reported)
            if runtime.get("failures") or float(runtime.get("response",
                    runtime.get("target_head_change", 0.0))) < 0.001:
                print("MCP_CI_FAIL=modifier_saved_playback:" + op + " " + reported)
                return False
            print("MCP_CI_PASS=modifier_saved_playback:" + op, flush=True)
    return True


def fx_playback_gate(args: argparse.Namespace) -> bool:
    """Play every saved FX result after a live Godot AI invocation."""
    history = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_fx_history.py")),
        "--core-root", str(args.core_root), "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
        "--godot", godot_executable(args.godot), "--project-root", str(args.project),
    ], capture_output=True, text=True, timeout=180, check=False)
    history_marker = "MCP_FX_HISTORY="
    history_payload = next((line[len(history_marker):] for line in history.stdout.splitlines()
                            if line.startswith(history_marker)), "")
    if history.returncode or not history_payload or not json.loads(history_payload).get("passed"):
        print("MCP_CI_FAIL=fx_history")
        print((history.stdout + history.stderr)[-3500:])
        return False
    print("MCP_CI_PASS=fx_history", flush=True)
    expected = {"shake", "zoom_punch", "hit_flash", "damage_bar",
                "typewriter", "progress_fill", "counter", "dialog_pop",
                "transition", "wave", "spring", "pendulum", "path_follow",
                "flipbook", "sprite_frames", "sprite_frames_stopped", "audio_cue"}
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_fx_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_FX_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=fx_route")
        if payload:
            diagnostic = json.loads(payload)
            print("MCP_CI_FX_DIAGNOSTIC=" + json.dumps({
                "failures": diagnostic.get("failures"),
                "ops": [row.get("op") for row in diagnostic.get("operations", [])],
                "failed_state": [{"op": row.get("op"),
                                  "after": row.get("after"),
                                  "persisted": row.get("persisted")}
                                 for row in diagnostic.get("operations", [])
                                 if any(str(failure).startswith(str(row.get("op")) + ":")
                                        for failure in diagnostic.get("failures", []))],
            }))
        else:
            print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    rows = result.get("operations", [])
    actual = {row.get("op") for row in rows}
    if result.get("failures") or len(rows) != len(expected) or actual != expected:
        print("MCP_CI_FAIL=fx_route: " + json.dumps({
            "failures": result.get("failures"), "actual": sorted(actual)}))
        return False
    print("MCP_CI_PASS=fx_route", flush=True)
    for row in rows:
        command = [
            godot_executable(args.godot), "--headless", "--path",
            str(args.project), "--script", "res://tools/check_fx_runtime.gd",
            "--", row["scene"], row["op"],
        ]
        playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
        canonical_op = "sprite_frames" if row["op"] == "sprite_frames_stopped" else row["op"]
        record_native_result("animation_fx." + canonical_op, row["scene"], command, playback)
        marker = "FX_RUNTIME="
        reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                         if line.startswith(marker)), "")
        if playback.returncode or not reported:
            print("MCP_CI_FAIL=fx_saved_playback:" + row["op"])
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        runtime = json.loads(reported)
        if runtime.get("failures") or not runtime.get("checks"):
            print("MCP_CI_FAIL=fx_saved_playback:" + row["op"] + " " + reported)
            return False
        print("MCP_CI_PASS=fx_saved_playback:" + row["op"], flush=True)
    return True


def edit_playback_gate(args: argparse.Namespace) -> bool:
    """Check edited clips through Godot AI and engine interpolation."""
    history = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_edit_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
    ], capture_output=True, text=True, timeout=150, check=False)
    prefix = "MCP_EDIT_HISTORY="
    report = next((line[len(prefix):] for line in history.stdout.splitlines()
                   if line.startswith(prefix)), "")
    if history.returncode or not report or not json.loads(report).get("passed") or json.loads(report).get("saved_states") != 146:
        print("MCP_CI_FAIL=edit_history")
        print((history.stdout + history.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=edit_history", flush=True)
    simple = {"retime", "reverse", "mirror", "trim", "amplitude",
              "resample", "layer", "offset", "loop", "key_edit", "overlap"}
    remaining = {"retarget", "ease_range", "set_interp", "split_at",
                 "merge", "cleanup", "smooth", "reduce", "add_noise"}
    rejected = {"offset_wrap_reject", "overlap_wrap_reject"}
    expected = simple | remaining | rejected
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_edit_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_EDIT_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=edit_route")
        print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    rows = result.get("operations", [])
    actual = {row.get("op") for row in rows}
    if result.get("failures") or len(rows) != len(expected) or actual != expected:
        print("MCP_CI_FAIL=edit_route: " + json.dumps({
            "failures": result.get("failures"), "actual": sorted(actual)}))
        return False
    print("MCP_CI_PASS=edit_route", flush=True)
    for row in rows:
        op = row["op"]
        if op in rejected:
            continue
        checker = ("res://tools/check_edit_runtime.gd" if op in simple
                   else "res://tools/check_edit_remaining_runtime.gd")
        marker = "EDIT_RUNTIME=" if op in simple else "EDIT_REMAINING="
        command = [
            godot_executable(args.godot), "--headless", "--path",
            str(args.project), "--script", checker,
            "--", row["scene"], op,
        ]
        playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
        record_native_result("animation_edit." + op, row["scene"], command, playback)
        reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                         if line.startswith(marker)), "")
        if playback.returncode or not reported:
            print("MCP_CI_FAIL=edit_saved_playback:" + op)
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        runtime = json.loads(reported)
        if not runtime.get("samples") or float(runtime.get("worst_error", 100.0)) >= 1.0:
            print("MCP_CI_FAIL=edit_saved_playback:" + op + " " + reported)
            return False
        print("MCP_CI_PASS=edit_saved_playback:" + op, flush=True)
    return True


def rig_pose_history_gate(args: argparse.Namespace) -> bool:
    history = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_pose_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_RIG_POSE_HISTORY="
    payload = next((line[len(marker):] for line in history.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if history.returncode or report.get("passed") is not True or report.get("saved_states") != 96:
        print("MCP_CI_FAIL=rig_pose_history")
        print((history.stdout + history.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=rig_pose_history", flush=True)
    return True


def rig_bake_state_gate(args: argparse.Namespace) -> bool:
    record = rig_audit_record(args, 'rig_bake_state')
    check = bounded_run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_bake_state.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
        "--record", str(record),
    ], 90, record, 'rig_bake_state')
    marker = "MCP_RIG_BAKE_STATE="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or report.get("runtime", {}).get("saved_states") != 16:
        print("MCP_CI_FAIL=rig_bake_state")
        print((check.stdout + check.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=rig_bake_state", flush=True)
    return True


def motion_sequence_history_gate(args: argparse.Namespace) -> bool:
    diagnostic_root = Path(args.log).resolve().parent / "gate-diagnostics"
    if getattr(args,"case_output_dir",None): diagnostic_root = args.case_output_dir.resolve() / "gate-diagnostics"
    record = diagnostic_root / ("motion-sequence-" + args.project.name + "-" + uuid.uuid4().hex + ".json")
    command = [
        sys.executable, str(Path(__file__).with_name("mcp_motion_sequence_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
        "--record", str(record),
    ]
    check = bounded_run(command,420,record,"motion_sequence_history")
    marker = "MCP_MOTION_SEQUENCE_HISTORY="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or len(report.get("phases", [])) != 2 or report.get("runtime", {}).get("saved_states") != 819 or report.get("runtime", {}).get("playback_runs") != 2457:
        print("MCP_CI_FAIL=motion_sequence_history")
        print((check.stdout + check.stderr)[-7000:])
        return False
    print("MCP_CI_PASS=motion_sequence_history 273 cases / 819 states / 2457 native runs / reload", flush=True)
    return True


def rig_bake_restoration_gate(args: argparse.Namespace) -> bool:
    check = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_bake_restoration.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
    ], capture_output=True, text=True, timeout=180, check=False)
    marker = "MCP_RIG_BAKE_RESTORATION="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or len(report.get("phases", [])) != 2 or report.get("runtime", {}).get("saved_states") != 603:
        print("MCP_CI_FAIL=rig_bake_restoration")
        print((check.stdout + check.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=rig_bake_restoration 201 cases / 603 saved states / direct calls before and after reload", flush=True)
    return True


def rig_clip_history_gate(args: argparse.Namespace) -> bool:
    from gate_diagnostics import bounded_run
    record = Path(args.log).resolve().with_name(Path(args.log).stem + '-rig-clip-history.json')
    check = bounded_run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_clip_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
        "--record", str(record),
    ], 120, record, 'rig_clip_history')
    marker = "MCP_RIG_CLIP_HISTORY="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or report.get("saved_states") != 90:
        print("MCP_CI_FAIL=rig_clip_history")
        print((check.stdout + check.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=rig_clip_history", flush=True)
    return True


def rig_modifier_allocation_gate(args: argparse.Namespace) -> bool:
    root = (args.case_output_dir.resolve() if getattr(args, "case_output_dir", None)
            else Path(args.log).resolve().parent)
    record = root / "gate-diagnostics" / (Path(args.log).stem + "-modifier-allocation-" + uuid.uuid4().hex + ".json")
    check = bounded_run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_modifier_allocation.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
        "--record", str(record),
    ], 120, record, 'rig_modifier_allocation')
    marker = "MCP_RIG_MODIFIER_ALLOCATION="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or report.get("runtime", {}).get("played_states") != 4:
        print("MCP_CI_FAIL=rig_modifier_allocation")
        print((check.stdout + check.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=rig_modifier_allocation", flush=True)
    return True


def rig_modifier_history_gate(args: argparse.Namespace) -> bool:
    check = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_modifier_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
    ], capture_output=True, text=True, timeout=180, check=False)
    marker = "MCP_RIG_MODIFIER_HISTORY="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or report.get("passed") is not True or report.get("runtime", {}).get("saved_states") != 828:
        print("MCP_CI_FAIL=rig_modifier_history")
        print((check.stdout + check.stderr)[-9000:])
        return False
    print("MCP_CI_PASS=rig_modifier_history", flush=True)
    return True


def rig_modifier_reload_gate(args: argparse.Namespace) -> bool:
    from mcp_rig_modifier_ui_history import valid_route
    check = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_rig_modifier_ui_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--mode", "route",
        "--record", str(args.project / "modifier_reload_report.json"),
    ], capture_output=True, text=True, timeout=180, check=False)
    marker = "MCP_RIG_MODIFIER_UI_HISTORY="
    payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if check.returncode or not valid_route(report):
        print("MCP_CI_FAIL=rig_modifier_reload")
        print((check.stdout + check.stderr)[-9000:])
        return False
    print("MCP_CI_PASS=rig_modifier_reload", flush=True)
    return True


def rig_deferred_pose_gate(args: argparse.Namespace) -> bool:
    """Observe poses on later tool requests, after deferred editor refreshes."""
    for op, later_pose in (("blink", False), ("clip2d", False), ("bake", False), ("blink", True)):
        name = "later_pose" if later_pose else op
        command = [
            sys.executable, str(Path(__file__).with_name("mcp_rig_pose_ui_history.py")),
            "--core-root", str(args.core_root), "--project-root", str(args.project),
            "--session-hint", args.project.name, "--port", str(args.port),
            "--ws-port", str(args.ws_port), "--mode", "setup", "--op", op,
            "--record", str(args.project / "repair_ui_undo" / ("deferred_" + name + ".json")),
        ]
        if later_pose:
            command.append("--later-pose")
        check = subprocess.run(command, capture_output=True, text=True, timeout=60, check=False)
        marker = "MCP_RIG_UI_HISTORY="
        payload = next((line[len(marker):] for line in check.stdout.splitlines() if line.startswith(marker)), "")
        report = json.loads(payload) if payload else {}
        contract = "later_pose_preserved" if later_pose else "source_pose_preserved"
        if check.returncode or report.get("passed") is not True or report.get(contract) is not True:
            print("MCP_CI_FAIL=rig_deferred_pose:" + name)
            print((check.stdout + check.stderr)[-6000:])
            return False
        print("MCP_CI_PASS=rig_deferred_pose:" + name, flush=True)
    return True


def preset_library_history_gate(args: argparse.Namespace) -> bool:
    """Require history and fresh-engine playback as well as the older audits."""
    from gate_diagnostics import bounded_run
    record = Path(args.log).resolve().with_name(Path(args.log).stem + '-preset-library-history.json')
    history = bounded_run([
        sys.executable, str(Path(__file__).with_name("mcp_preset_library_history.py")),
        "--core-root", str(args.core_root), "--project-root", str(args.project),
        "--session-hint", args.project.name, "--port", str(args.port),
        "--ws-port", str(args.ws_port), "--godot", godot_executable(args.godot),
        "--record", str(record),
    ], 120, record, 'preset_library_history')
    marker = "MCP_PRESET_LIBRARY_HISTORY="
    payload = next((line[len(marker):] for line in history.stdout.splitlines() if line.startswith(marker)), "")
    report = json.loads(payload) if payload else {}
    if history.returncode or report.get("passed") is not True or report.get("saved_states") != 126:
        print("MCP_CI_FAIL=preset_library_history")
        print((history.stdout + history.stderr)[-6000:])
        return False
    print("MCP_CI_PASS=preset_library_history", flush=True)
    return True


def preset_playback_gate(args: argparse.Namespace) -> bool:
    """Play all saved preset clips, including the seven-clip showcase."""
    expected = {"pulse", "bounce", "orbit", "sweep", "drift", "spin",
                "float", "stagger", "showcase"}
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_presets_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_PRESETS_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=preset_route")
        print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    rows = result.get("operations", [])
    actual = {row.get("op") for row in rows}
    if result.get("failures") or len(rows) != len(expected) or actual != expected:
        print("MCP_CI_FAIL=preset_route: " + json.dumps({
            "failures": result.get("failures"), "actual": sorted(actual)}))
        return False
    print("MCP_CI_PASS=preset_route", flush=True)
    for row in rows:
        op = row["op"]
        command = [
            godot_executable(args.godot), "--headless", "--path",
            str(args.project), "--script",
            "res://tools/check_presets_saved_playback.gd",
            "--", row["scene"], op,
        ]
        playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
        record_native_result("animation_presets." + op, row["scene"], command, playback)
        marker = ("PRESET_SHOWCASE_PLAYBACK=" if op == "showcase"
                  else "PRESET_SAVED_PLAYBACK=")
        reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                         if line.startswith(marker)), "")
        if playback.returncode or not reported:
            print("MCP_CI_FAIL=preset_saved_playback:" + op)
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        runtime = json.loads(reported)
        if runtime.get("failures") or (op == "showcase" and len(runtime.get("rows", [])) != 7) \
                or (op != "showcase" and float(runtime.get("maximum_change", 0.0)) <= 0.001):
            print("MCP_CI_FAIL=preset_saved_playback:" + op + " " + reported)
            return False
        print("MCP_CI_PASS=preset_saved_playback:" + op, flush=True)
    return True


def library_playback_gate(args: argparse.Namespace) -> bool:
    """Check library file operations and play both imported saved clips."""
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_library_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=90, check=False)
    marker = "MCP_LIBRARY_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=library_route")
        print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    rows = result.get("rows", {})
    required = {"template_save", "template_list", "template_apply",
                "template_delete", "spec_export", "spec_import", "spec_apply",
                "typed_errors", "save", "reopen"}
    if result.get("failures") or not required.issubset(rows):
        print("MCP_CI_FAIL=library_route: " + json.dumps({
            "failures": result.get("failures"),
            "missing": sorted(required - rows.keys())}))
        return False
    print("MCP_CI_PASS=library_route", flush=True)
    command = [
        godot_executable(args.godot), "--headless", "--path",
        str(args.project), "--script", "res://tools/check_library_runtime.gd",
        "--", result["scene"],
    ]
    playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
    for op in ("template_apply", "spec_apply"):
        record_native_result("animation_library." + op, result["scene"], command, playback)
    marker = "LIBRARY_RUNTIME="
    reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                     if line.startswith(marker)), "")
    if playback.returncode or not reported:
        print("MCP_CI_FAIL=library_saved_playback")
        print((playback.stdout + playback.stderr)[-2500:])
        return False
    runtime = json.loads(reported)
    if len(runtime.get("samples", [])) != 2 or float(runtime.get("worst_error", 100.0)) >= 0.1:
        print("MCP_CI_FAIL=library_saved_playback: " + reported)
        return False
    print("MCP_CI_PASS=library_saved_playback", flush=True)
    return True


def inspect_gate(args: argparse.Namespace) -> bool:
    """Assert all twelve inspector operations and their typed errors."""
    expected = {"describe", "timeline", "audit", "compare", "stats",
                "motion_report", "dry_run", "help"}
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_inspect_audit.py")),
        "--core-root", str(args.core_root),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=120, check=False)
    marker = "MCP_INSPECT_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=inspect_route")
        print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    rows = result.get("operations", [])
    actual = {row.get("op") for row in rows}
    if result.get("failures") or len(rows) != len(expected) or actual != expected:
        print("MCP_CI_FAIL=inspect_route: " + json.dumps({
            "failures": result.get("failures"), "actual": sorted(actual)}))
        return False
    print("MCP_CI_PASS=inspect_route", flush=True)
    extra = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_inspect_3d.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
        "--expect-headless-preview",
    ], capture_output=True, text=True, timeout=60, check=False)
    marker = "MCP_INSPECT_3D="
    payload = next((line[len(marker):] for line in extra.stdout.splitlines()
                    if line.startswith(marker)), "")
    if extra.returncode or not payload:
        print("MCP_CI_FAIL=inspect_3d_route")
        print((extra.stdout + extra.stderr)[-3000:])
        return False
    result = json.loads(payload)
    preview_error = str(result.get("preview", {}).get("error", ""))
    if result.get("failures") or not preview_error.startswith("INVALID_PARAMS:") \
            or "headless" not in preview_error \
            or result.get("audit", {}).get("passed") is not True:
        print("MCP_CI_FAIL=inspect_3d_route: " + json.dumps(result.get("failures")))
        return False
    print("MCP_CI_PASS=inspect_3d_route", flush=True)
    return True


def sequence_playback_gate(args: argparse.Namespace) -> bool:
    """Compose through custom_manage, then play the saved character-owned clip."""
    audit = subprocess.run([
        sys.executable, str(Path(__file__).with_name("mcp_sequence_audit.py")),
        "--core-root", str(args.core_root),
        "--project-root", str(args.project),
        "--session-hint", args.project.name,
        "--port", str(args.port), "--ws-port", str(args.ws_port),
    ], capture_output=True, text=True, timeout=60, check=False)
    marker = "MCP_SEQUENCE_AUDIT="
    payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                    if line.startswith(marker)), "")
    if audit.returncode or not payload:
        print("MCP_CI_FAIL=sequence_route")
        print((audit.stdout + audit.stderr)[-3000:])
        return False
    result = json.loads(payload)
    if result.get("failures") or not result.get("row", {}).get("scene"):
        print("MCP_CI_FAIL=sequence_route: " + json.dumps(result.get("failures")))
        return False
    print("MCP_CI_PASS=sequence_route", flush=True)
    command = [
        godot_executable(args.godot), "--headless", "--path",
        str(args.project), "--script", "res://tools/check_sequence_runtime.gd",
        "--", result["row"]["scene"],
    ]
    playback = subprocess.run(command, capture_output=True, text=True, timeout=30, check=False)
    record_native_result("animation_sequence.compose", result["row"]["scene"], command, playback)
    marker = "SEQUENCE_RUNTIME="
    reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                     if line.startswith(marker)), "")
    if playback.returncode or not reported:
        print("MCP_CI_FAIL=sequence_saved_playback")
        print((playback.stdout + playback.stderr)[-2500:])
        return False
    runtime = json.loads(reported)
    if not runtime.get("contact_impact") or float(runtime.get("late_angle", 0)) \
            <= float(runtime.get("early_angle", 0)) + 0.25:
        print("MCP_CI_FAIL=sequence_saved_playback: " + reported)
        return False
    print("MCP_CI_PASS=sequence_saved_playback", flush=True)
    return True


def rig_audit_record(args: argparse.Namespace, label: str) -> Path:
    root = (args.case_output_dir.resolve() if getattr(args, "case_output_dir", None)
            else Path(args.log).resolve().parent)
    return root / "gate-diagnostics" / f"{label}-{uuid.uuid4().hex}.json"


def rig_playback_gate(args: argparse.Namespace) -> bool:
    """Exercise all rig operations through the live route and saved playback."""
    common = ["--core-root", str(args.core_root),
              "--project-root", str(args.project),
              "--session-hint", args.project.name,
              "--port", str(args.port), "--ws-port", str(args.ws_port)]
    audits = (
        ("mcp_rig_pose_crud.py", "MCP_RIG_POSE_CRUD=", "pose_crud"),
        ("mcp_rig_pose_apply_audit.py", "MCP_RIG_POSE_APPLY=", "pose_apply"),
        ("mcp_rig_chain_audit.py", "MCP_RIG_CHAIN=", "rig_chain"),
        ("mcp_rig_bake.py", "MCP_RIG_BAKE=", "bake_pose_sequence"),
        ("mcp_rig_recipes.py", "MCP_RIG_RECIPES=", "recipes"),
    )
    results = {}
    for script, marker, label in audits:
        record = rig_audit_record(args, label)
        command = [sys.executable, str(Path(__file__).with_name(script)), *common]
        if label == "pose_crud":
            command.extend(["--record", str(record)])
        audit = bounded_run(command, 90, record, label)
        payload = next((line[len(marker):] for line in audit.stdout.splitlines()
                        if line.startswith(marker)), "")
        if audit.returncode or not payload:
            print("MCP_CI_FAIL=rig_route:" + label)
            print((audit.stdout + audit.stderr)[-3000:])
            return False
        result = json.loads(payload)
        if result.get("failures"):
            print("MCP_CI_FAIL=rig_route:" + label + " "
                  + json.dumps(result["failures"]))
            return False
        results[label] = result
        print("MCP_CI_PASS=rig_route:" + label, flush=True)
    recipes = results["recipes"].get("operations", [])
    expected_recipes = {"walk_cycle", "idle_breathing", "blink",
                        "jumping_jack", "squat", "punch"}
    if len(recipes) != 6 or {row.get("op") for row in recipes} != expected_recipes:
        print("MCP_CI_FAIL=rig_route:recipes_missing")
        return False
    playback_cases = [
        ("pose_apply", results["pose_apply"]["scene"],
         "res://tools/check_rig_saved_structure_runtime.gd", "RIG_SAVED_STRUCTURE="),
        ("rig_chain", results["rig_chain"]["scene"],
         "res://tools/check_rig_saved_structure_runtime.gd", "RIG_SAVED_STRUCTURE="),
        ("pose_to_clip", results["pose_crud"]["scene"],
         "res://tools/check_rig_pose_clip_runtime.gd", "RIG_POSE_CLIP="),
        ("bake_pose_sequence", results["bake_pose_sequence"]["scene"],
         "res://tools/check_rig_bake_runtime.gd", "RIG_BAKE_RUNTIME="),
    ]
    playback_cases.extend((row["op"], row["scene"],
        "res://tools/check_rig_recipe_runtime.gd", "RIG_RECIPE_RUNTIME=")
        for row in recipes)
    for op, scene, checker, marker in playback_cases:
        command = [godot_executable(args.godot), "--headless", "--path",
                   str(args.project), "--script", checker, "--", scene]
        if checker.endswith(("check_rig_recipe_runtime.gd", "check_rig_saved_structure_runtime.gd")):
            command.append(op)
        playback = subprocess.run(command, capture_output=True, text=True,
                                  timeout=30, check=False)
        record_native_result("animation_rig." + op, scene, command, playback)
        reported = next((line[len(marker):] for line in playback.stdout.splitlines()
                         if line.startswith(marker)), "")
        if playback.returncode or not reported:
            print("MCP_CI_FAIL=rig_saved_playback:" + op)
            print((playback.stdout + playback.stderr)[-2500:])
            return False
        runtime = json.loads(reported)
        if runtime.get("failures") or float(runtime.get("worst_error", 100.0)) >= 0.02:
            print("MCP_CI_FAIL=rig_saved_playback:" + op + " " + reported)
            return False
        print("MCP_CI_PASS=rig_saved_playback:" + op, flush=True)
    return True


def run(args: argparse.Namespace) -> int:
    editor: subprocess.Popen[bytes] | None = None
    backend: subprocess.Popen[bytes] | None = None
    log_stream = None
    backend_stream = None
    log_path = Path(args.log).resolve()
    try:
        fixture = args.project / "repair_mcp_ci" / "route.tscn"
        fixture.parent.mkdir(parents=True, exist_ok=True)
        fixture.write_text(
            '[gd_scene format=3]\n\n'
            '[node name="RouteFixture" type="Node2D"]\n\n'
            '[node name="Anim" type="AnimationPlayer" parent="."]\n\n'
            '[node name="Target" type="Node2D" parent="."]\n',
            encoding="utf-8",
        )
        if not args.existing:
            env = os.environ.copy()
            env["GODOT_AI_ALLOW_HEADLESS"] = "1"
            env["GODOT_AI_DISABLE_TELEMETRY"] = "true"
            env["GODOT_AI_VENV_PYTHON"] = sys.executable
            source = str((args.core_root / "src").resolve())
            env["PYTHONPATH"] = os.pathsep.join(filter(None, [source, env.get("PYTHONPATH", "")]))
            log_path.parent.mkdir(parents=True, exist_ok=True)
            log_stream = log_path.open("wb")
            # The harness owns the backend across core reload. Plugin-managed
            # restarts on hosted Windows can fail process-identity discovery;
            # an externally owned authenticated endpoint follows the same
            # supported attach/adoption path used by local editor sessions.
            if port_open(args.port) or port_open(args.ws_port):
                raise RuntimeError("CI requires unused backend ports before startup")
            backend_path = log_path.with_name(log_path.stem + "-backend.log")
            backend_stream = backend_path.open("wb")
            backend = subprocess.Popen(
                [sys.executable, "-m", "godot_ai", "--transport", "streamable-http",
                 "--port", str(args.port), "--ws-port", str(args.ws_port)],
                cwd=args.core_root, stdout=backend_stream,
                stderr=subprocess.STDOUT, env=env,
            )
            backend_deadline = time.monotonic() + 45
            while not (port_open(args.port) and port_open(args.ws_port)):
                if backend.poll() is not None or time.monotonic() >= backend_deadline:
                    raise RuntimeError("CI backend failed to start: " + tail(backend_path))
                time.sleep(0.25)
            print(f"MCP_CI_BACKEND_PID={backend.pid}", flush=True)
            command = [godot_executable(args.godot), "--headless", "--editor", "--path", str(args.project)]
            editor = subprocess.Popen(
                command,
                stdout=log_stream, stderr=subprocess.STDOUT, env=env,
            )
            print(f"MCP_CI_EDITOR_PID={editor.pid}", flush=True)

        deadline = time.monotonic() + args.timeout
        while time.monotonic() < deadline:
            if editor is not None and editor.poll() is not None:
                print(f"MCP_CI_EDITOR_EXIT={editor.returncode}")
                print(tail(log_path))
                return 1
            if port_open(args.port):
                break
            time.sleep(1)
        else:
            print("MCP_CI_FAIL: Godot AI backend port did not open")
            print(tail(log_path))
            return 1

        for stage in ("before_reload", "reload", "after_reload"):
            while time.monotonic() < deadline:
                try:
                    result = probe(args, reload=stage == "reload")
                except subprocess.TimeoutExpired:
                    print(f"MCP_CI_RETRY={stage}: probe timeout", flush=True)
                    time.sleep(2)
                    continue
                if result.returncode == 0:
                    print(f"MCP_CI_PASS={stage}", flush=True)
                    print(result.stdout, flush=True)
                    break
                print(f"MCP_CI_RETRY={stage}: exit {result.returncode}", flush=True)
                print(result.stdout[-1200:], flush=True)
                print(result.stderr[-1200:], flush=True)
                time.sleep(2)
            else:
                print(f"MCP_CI_FAIL={stage}")
                print(tail(log_path))
                return 1
        if args.install_selection:
            selection = subprocess.run([
                sys.executable, str(Path(__file__).with_name("mcp_install_selection.py")),
                "--core-root", str(args.core_root), "--project", str(args.project),
                "--port", str(args.port), "--ws-port", str(args.ws_port),
            ], capture_output=True, text=True, timeout=75)
            print(selection.stdout, flush=True)
            if selection.returncode:
                print(selection.stderr, flush=True)
                return 1
        bone_command = [
            sys.executable, str(Path(__file__).with_name("mcp_bone_attachment.py")),
            "--project", str(args.project), "--core-root", str(args.core_root),
            "--port", str(args.port), "--ws-port", str(args.ws_port),
            "--godot", godot_executable(args.godot),
        ]
        bone = subprocess.run(bone_command, capture_output=True, text=True, timeout=90)
        print(bone.stdout, flush=True)
        if bone.returncode:
            print("MCP_CI_FAIL=bone_attachment", bone.stderr, flush=True)
            return 1
        if not motion_gate(args):
            print(tail(log_path))
            return 1
        if not short_run_default_gate(args):
            print(tail(log_path))
            return 1
        if not motion_setup_gate(args):
            print(tail(log_path))
            return 1
        if not character_history_gate(args):
            print(tail(log_path))
            return 1
        if not graph_playback_gate(args):
            print(tail(log_path))
            return 1
        if not modifier_playback_gate(args):
            print(tail(log_path))
            return 1
        if not fx_playback_gate(args):
            print(tail(log_path))
            return 1
        if not edit_playback_gate(args):
            print(tail(log_path))
            return 1
        if not preset_playback_gate(args):
            print(tail(log_path))
            return 1
        if not preset_library_history_gate(args):
            print(tail(log_path))
            return 1
        if not library_playback_gate(args):
            print(tail(log_path))
            return 1
        if not inspect_gate(args):
            print(tail(log_path))
            return 1
        if not sequence_playback_gate(args):
            print(tail(log_path))
            return 1
        if not motion_sequence_history_gate(args):
            print(tail(log_path))
            return 1
        if not rig_playback_gate(args):
            print(tail(log_path))
            return 1
        if not rig_pose_history_gate(args):
            print(tail(log_path))
            return 1
        if not rig_bake_state_gate(args):
            print(tail(log_path))
            return 1
        if not rig_bake_restoration_gate(args):
            print(tail(log_path))
            return 1
        if not rig_clip_history_gate(args):
            print(tail(log_path))
            return 1
        if not rig_modifier_allocation_gate(args):
            print(tail(log_path))
            return 1
        if not rig_modifier_history_gate(args):
            print(tail(log_path))
            return 1
        if not rig_modifier_reload_gate(args):
            print(tail(log_path))
            return 1
        if not rig_deferred_pose_gate(args):
            print(tail(log_path))
            return 1
        if not args.existing:
            # Deferred callbacks can fail after the synchronous test runner has
            # removed its error logger. Keep those failures visible to CI too.
            if "SCRIPT ERROR:" in log_path.read_text(encoding="utf-8", errors="replace"):
                print("MCP_CI_FAIL=deferred_script_errors")
                print(tail(log_path))
                return 1
            print("MCP_CI_PASS=deferred_script_errors", flush=True)
        return 0
    finally:
        if editor is not None and editor.poll() is None:
            editor.terminate()
            try:
                editor.wait(timeout=10)
            except subprocess.TimeoutExpired:
                editor.kill()
                editor.wait(timeout=5)
        if backend is not None and backend.poll() is None:
            backend.terminate()
            try:
                backend.wait(timeout=10)
            except subprocess.TimeoutExpired:
                backend.kill()
                backend.wait(timeout=5)
        if log_stream is not None:
            log_stream.close()
        if backend_stream is not None:
            backend_stream.close()


def run_with_case_collection(args: argparse.Namespace) -> int:
    """Opt-in exact-call artifacts; never manufacture per-operation suite passes."""
    if not args.case_output_dir:
        return run(args)
    if args.existing:
        raise ValueError('case collection requires the editor launched by this runner')
    from operation_case_collector import prepare, collect
    from operation_derived_gate import derived_failures
    output = args.case_output_dir.resolve()
    output.mkdir(parents=True, exist_ok=False)
    root = Path(__file__).resolve().parents[1]
    context = output / 'operation-context.json'
    traces = output / 'public-calls'
    traces.mkdir()
    prepare(root, args.core_root, Path(godot_executable(args.godot)), context)
    names = ('TOOLKIT_OPERATION_CONTEXT', 'TOOLKIT_OPERATION_TRACE_DIR')
    previous = {name:os.environ.get(name) for name in names}
    os.environ[names[0]] = str(context)
    os.environ[names[1]] = str(traces)
    report = None
    result = None
    try:
        result = run(args)
    finally:
        for name, value in previous.items():
            if value is None: os.environ.pop(name, None)
            else: os.environ[name] = value
        try:
            report = collect(context, traces, root)
        except Exception as error:
            # A timed-out route can leave half a begin/end pair. Keep the raw
            # traces and the route's failure visible alongside the collector error.
            with (output / 'operation-collection-failure.json').open('x', encoding='utf-8') as file:
                json.dump({'route_returncode': result, 'collector_error': str(error)}, file, indent=2)
            if result == 0:
                raise
        if report is not None:
            with (output / 'operation-case-results.json').open('x', encoding='utf-8') as file:
                json.dump(report, file, indent=2)
    if report is None:
        return result
    failed_derived=derived_failures(report)
    print('MCP_OPERATION_COVERAGE=' + json.dumps({
        'successful':len(report['successful_public_operations']),
        'missing':report['missing_successful_public_operations'],
        'core_qualification':report['core_qualification'],
        'failed_derived_checks':len(failed_derived)}), flush=True)
    if failed_derived:
        return 1
    if args.require_all_public_operations and (report['missing_successful_public_operations'] or report['core_qualification'] != 'released'):
        return 1
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-root", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=Path("test_project"))
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--port", type=int, default=8000)
    parser.add_argument("--ws-port", type=int, default=9500)
    parser.add_argument("--timeout", type=int, default=150)
    parser.add_argument("--log", default="mcp-editor.log")
    parser.add_argument("--existing", action="store_true", help="Probe an already-running editor")
    parser.add_argument("--install-selection", action="store_true", help="Probe clean-install companion family selection")
    parser.add_argument("--case-output-dir", type=Path, help="New directory for source-bound raw public calls and operation cases")
    parser.add_argument("--require-all-public-operations", action="store_true", help="Fail if the actual trace lacks any of 104 successful operation choices")
    args = parser.parse_args()
    args.core_root = args.core_root.resolve()
    args.project = args.project.resolve()
    return run_with_case_collection(args)


if __name__ == "__main__":
    raise SystemExit(main())
