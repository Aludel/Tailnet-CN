"""Offline fixtures for the hosted read-only PR check. No real runs or tokens."""

from copy import deepcopy
import unittest

from retry_macos import handle


MAIN = "a" * 40
HEAD = "b" * 40
RUN = "/actions/runs/42"
RERUN = "/actions/jobs/902/rerun"
REPO = {"id": 1519387282, "full_name": "Aludel/Tailnet-CN", "default_branch": "main"}
WORKFLOW = {"name": "CI", "path": ".github/workflows/ci.yml", "id": 475632316, "state": "active"}


class Simulation:
    """Reduced first-attempt payload with synthetic IDs, refs, timestamps and SHAs."""

    def __init__(self, pr=False):
        sha, branch, trigger = (HEAD, "ci/test", "pull_request") if pr else (MAIN, "main", "push")
        self.link = {
            "number": 7,
            "base": {"repo": REPO, "ref": "main", "sha": MAIN},
            "head": {"repo": REPO, "ref": branch, "sha": sha},
        }
        self.pr = dict(deepcopy(self.link), state="open", merged=False)
        self.run = {
            "id": 42, "workflow_id": WORKFLOW["id"], "path": WORKFLOW["path"],
            "repository": REPO, "head_repository": REPO, "event": trigger,
            "head_branch": branch, "head_sha": sha, "pull_requests": [self.link] if pr else [],
            "status": "completed", "conclusion": "failure", "run_attempt": 1,
            "check_suite_id": 802, "created_at": "2026-01-01T00:00:00Z",
        }
        self.event = {"action": "completed", "repository": REPO, "workflow": WORKFLOW, "workflow_run": self.run}
        self.live = deepcopy(self.run)
        self.final = deepcopy(self.live)
        self.latest = deepcopy(self.live)
        self.ref = {"ref": "refs/heads/main", "object": {"sha": MAIN}}
        self.definition = {"path": WORKFLOW["path"], "type": "file", "sha": "c" * 40}

        common = dict(run_id=42, run_attempt=1, status="completed", head_sha=sha, head_branch=branch)
        self.mac = dict(common, id=902, name="macOS native", conclusion="cancelled", labels=["macos-26"],
                        runner_id=0, runner_name="", steps=[],
                        check_run_url="https://api.github.com/repos/Aludel/Tailnet-CN/check-runs/902")
        self.title = dict(common, id=901, name="PR title", conclusion="success")
        self.windows = dict(common, id=903, name="Windows native", conclusion="success")
        self.jobs = {"total_count": 3, "jobs": [self.title, self.mac, self.windows]}
        self.all_jobs = deepcopy(self.jobs)
        self.check = {
            "id": 902, "app": {"id": 15368, "slug": "github-actions"}, "check_suite": {"id": 802},
            "name": "macOS native", "head_sha": sha, "status": "completed", "conclusion": "cancelled",
            "details_url": "https://github.com/Aludel/Tailnet-CN/actions/runs/42/job/902",
            "output": {"annotations_count": 2},
        }
        self.failure = {"path": ".github", "annotation_level": "failure",
                        "message": "The job was not acquired by Runner of type hosted even after multiple attempts"}
        self.notice = {"path": ".github", "annotation_level": "notice",
                       "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."}
        self.notes = [self.failure, self.notice]
        self.handler = {"id": 101, "display_title": "Mac allocation check for CI 42", "run_number": 3, "run_attempt": 1}
        self.history = {"total_count": 1, "workflow_runs": [self.handler]}
        encoded_branch = "ci%2Ftest" if pr else "main"
        self.pages = {
            "/actions/workflows/475632316": WORKFLOW.copy(),
            RUN + "/attempts/1/jobs": self.jobs, RUN + "/jobs?filter=all": self.all_jobs,
            "/check-runs/902": self.check, "/check-runs/902/annotations?per_page=100": self.notes,
            "/git/ref/heads/main": self.ref, "/pulls/7": self.pr,
            "/contents/.github/workflows?ref=" + MAIN: [self.definition.copy()],
            "/contents/.github/workflows?ref=" + HEAD: [self.definition],
            f"/actions/workflows/475632316/runs?event={trigger}&branch={encoded_branch}&per_page=1":
                {"workflow_runs": [self.latest]},
            "/actions/workflows/retry-macos.yml/runs?event=workflow_run&created=%3E%3D2026-01-01T00%3A00%3A00Z&per_page=100":
                self.history,
        }
        self.calls = []

    def request(self, method, route):
        self.calls.append((method, route))
        if method == "POST":
            return
        if method != "GET" or (route != RUN and route not in self.pages):
            raise AssertionError(f"Unexpected request: {method} {route}")
        if route == RUN:
            return self.live if self.calls.count(("GET", RUN)) == 1 else self.final
        return self.pages[route]

    def deliver(self, handler_id=101):
        return handle(self.request, self.event, MAIN, handler_id)

    def writes(self):
        return [route for method, route in self.calls if method != "GET"]


class RetryTests(unittest.TestCase):
    def assert_skipped(self, sim):
        self.assertTrue(sim.deliver().startswith("Skipped"))
        self.assertEqual(sim.writes(), [])

    def test_only_the_failed_mac_on_main_and_local_pr(self):
        for pr in (False, True):
            with self.subTest(pr=pr):
                sim = Simulation(pr)
                sim.deliver()
                self.assertEqual(sim.writes(), [RERUN])
                self.assertEqual(sim.calls[-2:], [("GET", RUN), ("POST", RERUN)])

    def test_capacity_notice_is_optional(self):
        sim = Simulation()
        sim.notes.remove(sim.notice)
        sim.check["output"]["annotations_count"] = 1
        sim.deliver()
        self.assertEqual(sim.writes(), [RERUN])

    def test_no_second_request_after_an_ambiguous_post(self):
        sim = Simulation()

        def interrupted(method, route):
            result = sim.request(method, route)
            if method == "POST":
                raise TimeoutError()
            return result

        with self.assertRaises(TimeoutError):
            handle(interrupted, sim.event, MAIN, 101)
        self.assertEqual(sim.writes(), [RERUN])

    def test_replayed_event_even_if_github_still_reports_attempt_one(self):
        sim = Simulation()
        sim.deliver()
        sim.history["workflow_runs"].insert(0, dict(sim.handler, id=102, run_number=4))
        sim.history["total_count"] = 2
        self.assertIn("duplicate", sim.deliver(handler_id=102))
        self.assertEqual(sim.writes(), [RERUN])

    def test_manual_rerun_and_incomplete_delivery_history(self):
        for field, change in [
            ("run", {"run_attempt": 2}), ("live", {"run_attempt": 2}),
            ("final", {"run_attempt": 2}), ("final", {"status": "queued"}),
            ("final", {"status": "in_progress"}), ("final", {"conclusion": "success"}),
            ("all_jobs", {"total_count": 4}), ("handler", {"run_attempt": 2}),
            ("history", {"total_count": 101}), ("latest", {"id": 43}),
        ]:
            with self.subTest(field=field, change=change):
                sim = Simulation()
                getattr(sim, field).update(change)
                self.assert_skipped(sim)

    def test_wrong_workflow_origin_or_conclusion(self):
        for field, change in [
            ("event", {"action": "requested"}), ("event", {"workflow": dict(WORKFLOW, id=1)}),
            ("run", {"path": ".github/workflows/other.yml"}), ("live", {"workflow_id": 1}),
            ("run", {"event": "workflow_dispatch"}), ("run", {"event": "workflow_run"}),
            ("run", {"head_repository": dict(REPO, id=2)}), ("run", {"repository": dict(REPO, id=3)}),
            ("run", {"conclusion": "cancelled"}), ("run", {"conclusion": "timed_out"}),
            ("run", {"conclusion": "success"}), ("live", {"head_sha": HEAD}),
            ("ref", {"object": {"sha": HEAD}}), ("run", {"id": "42/other"}),
        ]:
            with self.subTest(field=field, change=change):
                sim = Simulation()
                getattr(sim, field).update(change)
                self.assert_skipped(sim)

    def test_non_main_push(self):
        sim = Simulation()
        for item in [sim.run, sim.live, sim.final, sim.latest, *sim.jobs["jobs"], *sim.all_jobs["jobs"]]:
            item["head_branch"] = "other"
        self.assert_skipped(sim)

    def test_pr_closed_forked_superseded_or_changing_ci(self):
        for field, change in [
            ("pr", {"state": "closed"}), ("pr", {"merged": True}),
            ("pr", {"head": {"repo": dict(REPO, id=2), "ref": "ci/test", "sha": HEAD}}),
            ("pr", {"head": {"repo": REPO, "ref": "ci/test", "sha": MAIN}}),
            ("pr", {"base": {"repo": REPO, "ref": "stable", "sha": MAIN}}),
            ("pr", {"base": {"repo": REPO, "ref": "main", "sha": HEAD}}),
            ("latest", {"id": 43}), ("definition", {"sha": "d" * 40}),
            ("run", {"pull_requests": []}), ("live", {"pull_requests": [{"number": 8}]}),
        ]:
            with self.subTest(field=field, change=change):
                sim = Simulation(pr=True)
                getattr(sim, field).update(change)
                self.assert_skipped(sim)

    def test_started_jobs_build_failures_and_unrelated_checks(self):
        for field, change in [
            ("mac", {"runner_id": 1}), ("mac", {"runner_name": "assigned"}),
            ("mac", {"steps": [{"name": "Build", "conclusion": "failure"}]}),
            ("mac", {"labels": ["self-hosted"]}), ("mac", {"conclusion": "failure"}),
            ("mac", {"conclusion": "timed_out"}), ("mac", {"run_id": 43}),
            ("mac", {"run_attempt": 2}), ("mac", {"check_run_url": "https://example.invalid/902"}),
            ("windows", {"conclusion": "failure"}), ("title", {"conclusion": "cancelled"}),
            ("jobs", {"total_count": 4}), ("windows", {"id": 902}),
            ("check", {"app": {"id": 1, "slug": "github-actions"}}),
            ("check", {"id": 903}), ("check", {"check_suite": {"id": 803}}),
            ("check", {"head_sha": HEAD}), ("check", {"conclusion": "failure"}),
            ("check", {"details_url": "https://github.com/Aludel/Tailnet-CN/actions/runs/43/job/902"}),
        ]:
            with self.subTest(field=field, change=change):
                sim = Simulation()
                getattr(sim, field).update(change)
                self.assert_skipped(sim)

    def test_notice_or_wrong_or_multiple_failures(self):
        sim = Simulation()
        for notes in [
            [sim.notice], [dict(sim.failure, annotation_level="notice")],
            [dict(sim.failure, message=sim.failure["message"] + ".")],
            [dict(sim.failure, message="The operation was canceled.")],
            [sim.failure, dict(sim.failure, message="Build failed")],
        ]:
            with self.subTest(notes=notes):
                case = Simulation()
                case.notes[:] = notes
                case.check["output"]["annotations_count"] = len(notes)
                self.assert_skipped(case)
        sim.check["output"]["annotations_count"] = 3
        self.assert_skipped(sim)
