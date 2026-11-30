"""Author a locked-rig attachment, then play its saved scene in a stock project."""
import argparse
import asyncio
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

from fastmcp import Client
from fastmcp.client.transports import StdioTransport
from mcp_presets_audit import call
from operation_case_collector import record_native_result

RUNTIME = Path("animation_toolkit/runtime/external_bone_follower_v1.gd")
OPERATION = "animation_rig.attach_to_bone_3d"


async def verify(args):
    project = args.project.resolve()
    folder = project / "animation_toolkit" / ("bone_attachment_" + uuid.uuid4().hex)
    folder.mkdir(parents=True)
    level = folder / "level.tscn"
    shutil.copyfile(project / "tests/fixtures/bone_attachment/level.tscn", level)
    character = project / "repair_sequence_fixture.tscn"
    original = hashlib.sha256(character.read_bytes()).hexdigest()
    path = "res://" + level.relative_to(project).as_posix()
    params = {"op": "attach_to_bone_3d", "prop_path": "/Level/Lamp",
              "skeleton_path": "/Level/Character/Skeleton3D", "bone_name": "Root",
              "grip_offset": {"position": [0.1, 0.25, -0.2]}, "scene_file": path}
    transport = StdioTransport(sys.executable, ["-m", "godot_ai", "attach", "--port", str(args.port),
        "--ws-port", str(args.ws_port)], cwd=str(args.core_root), keep_alive=False)
    async with Client(transport) as client:
        sessions = (await call(client, "session_manage", {"op": "list"}))["sessions"]
        if len(sessions) != 1:
            raise ValueError("Qualification requires an isolated editor session")
        await client.call_tool("session_activate", {"session_id": sessions[0]["session_id"]})
        opened = await call(client, "scene_open", {"path": path})
        if opened.get("error"):
            raise ValueError(opened)
        preview = await call(client, "custom_animation_rig", dict(params, dry_run=True))
        if not preview.get("would_change") or preview.get("changed") or not preview.get("external"):
            raise ValueError(preview)
        denied = await call(client, "custom_animation_rig", params)
        if not denied.get("error"):
            raise ValueError("Locked rig accepted without runtime opt-in")
        attached = await call(client, "custom_animation_rig", dict(params, allow_project_runtime=True))
        if attached.get("prop_path") != "/Level/Character/LampAttachment/Lamp" or not attached.get("undoable"):
            raise ValueError(attached)
        params["prop_path"] = attached["prop_path"]
        repeated = await call(client, "custom_animation_rig", params)
        if repeated.get("changed") is not False or repeated.get("undoable") is not False:
            raise ValueError(repeated)
        for tool, request in [("scene_save", {}), ("scene_open", {"path": path, "force_reload": True})]:
            response = await call(client, tool, request)
            if response.get("error"):
                raise ValueError(response)
    if hashlib.sha256(character.read_bytes()).hexdigest() != original:
        raise ValueError("Character fixture changed")
    with tempfile.TemporaryDirectory(prefix="bone-attachment-stock-") as temp:
        stock = Path(temp)
        (stock / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Stock bone attachment"\n')
        (stock / RUNTIME.parent).mkdir(parents=True)
        for source, dest in [(level, "level.tscn"), (character, character.name), (project / RUNTIME, RUNTIME),
                             (project / "tools/check_bone_attachment_playback.gd", "verify.gd")]:
            shutil.copyfile(source, stock / dest)
        command = [args.godot, "--headless", "--path", str(stock), "--script", "res://verify.gd"]
        played = subprocess.run(command, capture_output=True, text=True, timeout=40, check=False)
        record_native_result(OPERATION, path, command, played)
        prefix = "BONE_ATTACHMENT_STOCK="
        marker = next((line[len(prefix):] for line in played.stdout.splitlines() if line.startswith(prefix)), "")
        if played.returncode or not marker or json.loads(marker)["failures"] or "ERROR:" in played.stderr:
            raise RuntimeError(played.stdout + played.stderr)
        print("MCP_BONE_ATTACHMENT_PASS=" + json.dumps({"scene": path, "stock": json.loads(marker)}))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--core-root", type=Path, required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--ws-port", type=int, required=True)
    parser.add_argument("--godot", required=True)
    asyncio.run(verify(parser.parse_args()))
