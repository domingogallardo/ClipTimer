import http.server
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch


CLI = Path(__file__).resolve().parents[1] / "cliptimer"
TASK_ID = "c84605f2-c0e7-4e84-9dd2-e7b424d409e7"
TASK = {"id": TASK_ID, "name": "Synthetic café", "elapsedSeconds": 90.5, "isActive": True}
TIMER = {"activeTask": TASK, "isRunning": True, "totalElapsedSeconds": 90.5}


class TestHandler(http.server.BaseHTTPRequestHandler):
    def handle_request(self):
        length = int(self.headers.get("Content-Length", 0))
        data = json.loads(self.rfile.read(length)) if length else None
        self.server.calls.append((self.command, self.path, data, self.headers["Authorization"]))
        status, response = self.server.replies.get((self.command, self.path), (404, {}))
        body = json.dumps(response).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        if status == 302:
            self.send_header("Location", "http://127.0.0.1:1/unexpected")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = handle_request
    do_POST = handle_request
    do_DELETE = handle_request

    def log_message(self, *_):
        pass


class CLIIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), TestHandler)
        self.server.calls = []
        self.server.replies = {
            ("GET", "/api/v1/status"): (200, TIMER),
            ("GET", "/api/v1/tasks"): (200, [TASK]),
            ("POST", "/api/v1/tasks"): (201, TASK),
            ("DELETE", "/api/v1/tasks"): (200, {"deletedCount": 2}),
            ("POST", f"/api/v1/tasks/{TASK_ID}/start"): (200, TASK),
            ("DELETE", f"/api/v1/tasks/{TASK_ID}"): (200, {"id": TASK_ID, "name": TASK["name"]}),
            ("POST", "/api/v1/timer/pause"): (200, dict(TIMER, activeTask=None, isRunning=False)),
            ("POST", "/api/v1/timer/resume"): (200, TIMER),
        }
        thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02})
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(self.server.shutdown)
        self.env = dict(os.environ, CLIPTIMER_TOKEN="synthetic-token",
                        CLIPTIMER_URL=f"http://127.0.0.1:{self.server.server_port}")

    def command(self, *args):
        return subprocess.run([sys.executable, CLI, *args], env=self.env, check=False,
                              capture_output=True, text=True, timeout=8)

    def test_help_requires_no_credentials(self):
        self.env["CLIPTIMER_TOKEN"] = ""
        result = self.command("--help")
        self.assertEqual(result.returncode, 0)
        self.assertIn("resume", result.stdout)

    def test_status_and_list_return_json(self):
        self.assertEqual(json.loads(self.command("status", "--json").stdout), TIMER)
        self.assertEqual(json.loads(self.command("--json", "list").stdout), [TASK])
        self.assertEqual(self.server.calls[0][-1], "Bearer synthetic-token")

    def test_start_accepts_exact_name_and_uuid(self):
        result = self.command("start", TASK["name"], "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), TASK)
        self.assertEqual([call[:2] for call in self.server.calls], [
            ("GET", "/api/v1/tasks"), ("POST", f"/api/v1/tasks/{TASK_ID}/start")
        ])

        self.server.calls.clear()
        result = self.command("start", "--create", TASK_ID.upper())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([call[:2] for call in self.server.calls], [
            ("POST", f"/api/v1/tasks/{TASK_ID}/start")
        ])

    def test_start_create_sends_one_atomic_request(self):
        result = self.command("start", "--create", "Synthetic task")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.server.calls, [
            ("POST", "/api/v1/tasks", {
                "name": "Synthetic task", "start": True, "reuseExisting": True
            }, "Bearer synthetic-token")
        ])

    def test_delete_uses_exact_name_or_uuid(self):
        result = self.command("delete", TASK["name"], "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"id": TASK_ID, "name": TASK["name"]})
        self.assertEqual([call[:2] for call in self.server.calls], [
            ("GET", "/api/v1/tasks"), ("DELETE", f"/api/v1/tasks/{TASK_ID}")
        ])

        self.server.calls.clear()
        result = self.command("delete", TASK_ID.upper())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(TASK["name"], result.stdout)
        self.assertEqual([call[:2] for call in self.server.calls], [("DELETE", f"/api/v1/tasks/{TASK_ID}")])

    def test_clear_deletes_all_in_one_request(self):
        result = self.command("clear", "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"deletedCount": 2})
        self.assertEqual(self.server.calls, [("DELETE", "/api/v1/tasks", None, "Bearer synthetic-token")])

    def test_ambiguous_or_missing_name_does_not_send_mutation(self):
        self.server.replies[("GET", "/api/v1/tasks")] = (200, [
            TASK, dict(TASK, id="98178bb3-2767-46d3-a412-596e2bcc930d")
        ])
        ambiguous = self.command("start", TASK["name"])
        missing = self.command("start", TASK["name"].lower())
        self.assertEqual(ambiguous.returncode, 1)
        self.assertIn("Use a UUID", ambiguous.stderr)
        self.assertEqual(missing.returncode, 1)
        self.assertIn("No task named", missing.stderr)
        delete = self.command("delete", TASK["name"])
        self.assertEqual(delete.returncode, 1)
        self.assertIn("Use a UUID", delete.stderr)
        self.assertTrue(all(call[0] == "GET" for call in self.server.calls))

    def test_add_pause_resume_and_http_errors(self):
        result = self.command("add", TASK["name"])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.server.calls[-1][2], {"name": TASK["name"]})
        self.assertFalse(json.loads(self.command("pause", "--json").stdout)["isRunning"])
        self.assertTrue(json.loads(self.command("resume", "--json").stdout)["isRunning"])

        self.server.replies[("GET", "/api/v1/status")] = (401, {"error": {"message": "Token rejected"}})
        denied = self.command("status", "--json")
        self.assertEqual(denied.returncode, 1)
        self.assertIn("Token rejected (HTTP 401)", denied.stderr)
        self.assertEqual(denied.stdout, "")

    def test_non_loopback_and_redirect_are_rejected(self):
        self.server.replies[("GET", "/api/v1/status")] = (302, {})
        redirected = self.command("status")
        self.assertEqual(redirected.returncode, 3)
        self.assertIn("unexpected redirect", redirected.stderr)
        self.assertEqual(len(self.server.calls), 1)

        self.env["CLIPTIMER_URL"] = "http://192.0.2.1:8095"
        invalid = self.command("status")
        self.assertEqual(invalid.returncode, 2)
        self.assertIn("127.0.0.1", invalid.stderr)
        self.assertEqual(len(self.server.calls), 1)

    def test_config_file_requires_private_permissions(self):
        module = runpy.run_path(str(CLI))
        with tempfile.TemporaryDirectory() as temporary, patch.object(Path, "home", return_value=Path(temporary)):
            with patch.dict(os.environ, {}, clear=True):
                token = Path(temporary) / ".config" / "cliptimer" / "token"
                token.parent.mkdir(parents=True)
                token.write_text("synthetic-token\n", encoding="utf-8")
                token.chmod(0o644)
                with self.assertRaises(module["CLIError"]):
                    module["setting"]("token")
                token.chmod(0o600)
                self.assertEqual(module["setting"]("token"), "synthetic-token")


if __name__ == "__main__":
    unittest.main()
