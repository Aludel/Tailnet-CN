"""Decide from GitHub metadata only. Never follow URLs from the triggering run."""

from http.client import HTTPSConnection
import json
import os
import re
from urllib.parse import urlencode


REPO = "Aludel/Tailnet-CN"
REPO_ID = 1519387282
CI_ID = 475632316
CI_PATH = ".github/workflows/ci.yml"
MAC = "macOS native"
OUTCOMES = {"PR title": "success", "Windows native": "success", MAC: "cancelled"}
FAILURE = "The job was not acquired by Runner of type hosted even after multiple attempts"


class Skip(Exception):
    """A known reason to leave the run untouched."""


def require(condition, reason):
    if not condition:
        raise Skip(reason)


def positive_id(value):
    require(type(value) is int and value > 0, "invalid GitHub ID")
    return value


def same_repo(repo):
    return repo["id"] == REPO_ID and repo["full_name"] == REPO


def verify_workflow(workflow):
    require(workflow["id"] == CI_ID and workflow["path"] == CI_PATH
            and workflow["name"] == "CI" and workflow["state"] == "active", "unexpected workflow")


def run_identity(run):
    require(run["workflow_id"] == CI_ID and run["path"] == CI_PATH
            and same_repo(run["repository"]) and same_repo(run["head_repository"])
            and run["event"] in ("push", "pull_request")
            and run["head_branch"] and re.fullmatch("[0-9a-f]{40}", run["head_sha"])
            and run["run_attempt"] == 1 and run["status"] == "completed"
            and run["conclusion"] == "failure", "not the original failed CI attempt")
    number = None
    if run["event"] == "pull_request":
        require(len(run["pull_requests"]) == 1, "missing or ambiguous PR association")
        number = positive_id(run["pull_requests"][0]["number"])
    return (positive_id(run["id"]), run["event"], run["head_branch"], run["head_sha"],
            positive_id(run["check_suite_id"]), run["created_at"], number)


def verify_source(get, run, main_sha):
    ref = get("/git/ref/heads/main")
    require(ref["ref"] == "refs/heads/main" and ref["object"]["sha"] == main_sha, "main moved")
    if run["event"] == "push":
        require(run["head_branch"] == "main" and run["head_sha"] == main_sha, "stale or non-main push")
        return

    link = run["pull_requests"][0]
    number = link["number"]
    pr = get(f"/pulls/{number}")
    require(pr["number"] == number and pr["state"] == "open" and pr["merged"] is False
            and same_repo(pr["head"]["repo"]) and same_repo(pr["base"]["repo"]), "not an open local PR")
    for record in (link, pr):
        head, base = record["head"], record["base"]
        require(head["repo"]["id"] == base["repo"]["id"] == REPO_ID
                and base["ref"] == "main" and base["sha"] == main_sha
                and head["ref"] == run["head_branch"] and head["sha"] == run["head_sha"],
                "PR source or base changed")


def ci_blob(get, sha):
    # A job rerun includes dependants. Only accept the trusted, independent CI jobs.
    files = get("/contents/.github/workflows?" + urlencode({"ref": sha}))
    blobs = [f["sha"] for f in files if f["path"] == CI_PATH and f["type"] == "file"]
    require(len(blobs) == 1 and re.fullmatch("[0-9a-f]{40}", blobs[0]), "missing CI definition")
    return blobs[0]


def mac_job(page, run):
    jobs = page["jobs"]
    require(page["total_count"] == len(jobs) == len(OUTCOMES)
            and {job["name"] for job in jobs} == OUTCOMES.keys()
            and len({positive_id(job["id"]) for job in jobs}) == len(jobs), "unexpected job set")
    for job in jobs:
        require(job["run_id"] == run["id"] and job["run_attempt"] == 1
                and job["head_sha"] == run["head_sha"] and job["head_branch"] == run["head_branch"]
                and job["status"] == "completed" and job["conclusion"] == OUTCOMES[job["name"]],
                "unexpected job identity or result")
    mac = next(job for job in jobs if job["name"] == MAC)
    require(mac["labels"] == ["macos-26"] and mac["steps"] == []
            and type(mac["runner_id"]) is int and mac["runner_id"] == 0 and mac["runner_name"] == "",
            "not an unassigned hosted Mac")
    job_id = mac["id"]
    require(mac["check_run_url"] == f"https://api.github.com/repos/{REPO}/check-runs/{job_id}",
            "unexpected job check")
    return job_id


def verify_check(get, job_id, run):
    path = f"/check-runs/{job_id}"
    check = get(path)
    require(check["id"] == job_id and check["name"] == MAC
            and check["app"]["id"] == 15368 and check["app"]["slug"] == "github-actions"
            and check["check_suite"]["id"] == run["check_suite_id"] and check["head_sha"] == run["head_sha"]
            and check["status"] == "completed" and check["conclusion"] == "cancelled"
            and check["details_url"] == f"https://github.com/{REPO}/actions/runs/{run['id']}/job/{job_id}",
            "check does not belong to this CI job")
    notes = get(path + "/annotations?per_page=100")
    errors = [(n["annotation_level"], n["path"], n["message"])
              for n in notes if n["annotation_level"] != "notice"]
    require(len(notes) == check["output"]["annotations_count"]
            and errors == [("failure", ".github", FAILURE)], "no unique runner allocation failure")


def first_delivery(get, run, handler_id):
    # Serialisation alone cannot distinguish a replay while the rerun is still propagating.
    params = urlencode({"event": "workflow_run", "created": ">=" + run["created_at"], "per_page": 100})
    page = get("/actions/workflows/retry-macos.yml/runs?" + params)
    title = f"Mac allocation check for CI {run['id']}"
    handlers = [r for r in page["workflow_runs"] if r["display_title"] == title]
    require(len(page["workflow_runs"]) == page["total_count"] and handlers,
            "incomplete delivery history")
    first = min(handlers, key=lambda r: r["run_number"])
    require(first["id"] == handler_id and first["run_attempt"] == 1, "duplicate delivery")


def candidate(get, event, main_sha, handler_id):
    require(event["action"] == "completed" and same_repo(event["repository"])
            and event["repository"]["default_branch"] == "main", "unexpected repository or event")
    verify_workflow(event["workflow"])
    run = event["workflow_run"]
    identity = run_identity(run)
    path = f"/actions/runs/{run['id']}"
    require(run_identity(get(path)) == identity, "CI run changed")
    verify_workflow(get(f"/actions/workflows/{CI_ID}"))
    job_id = mac_job(get(path + "/attempts/1/jobs"), run)
    verify_check(get, job_id, run)
    first_delivery(get, run, handler_id)
    if run["event"] == "pull_request":
        require(ci_blob(get, run["head_sha"]) == ci_blob(get, main_sha), "PR changed CI")

    # Check mutable state last. A title edit can supersede a PR run on the very same SHA.
    verify_source(get, run, main_sha)
    query = urlencode({"event": run["event"], "branch": run["head_branch"], "per_page": 1})
    latest = get(f"/actions/workflows/{CI_ID}/runs?{query}")["workflow_runs"]
    require(len(latest) == 1 and run_identity(latest[0]) == identity, "superseded by a newer CI run")
    require(mac_job(get(path + "/jobs?filter=all"), run) == job_id, "job changed")
    require(run_identity(get(path)) == identity, "CI run changed")
    return job_id


def handle(request, event, main_sha, handler_id):
    try:
        job_id = candidate(lambda route: request("GET", route), event, main_sha, handler_id)
    except Skip as reason:
        return f"Skipped: {reason}"
    except (KeyError, TypeError, ValueError):
        return "Skipped: incomplete GitHub metadata"
    # Never repeat a POST, even after a timeout or an ambiguous response.
    request("POST", f"/actions/jobs/{job_id}/rerun")
    return f"Requested one retry for macOS job {job_id}"


def github(method, route):
    # Use a fixed origin, with no automatic redirect or retry.
    connection = HTTPSConnection("api.github.com", timeout=15)
    try:
        connection.request(method, f"/repos/{REPO}{route}", headers={
            "Accept": "application/vnd.github+json",
            "Authorization": "Bearer " + os.environ["GH_TOKEN"],
            "User-Agent": "tailnet-cn-macos-retry",
            "X-GitHub-Api-Version": "2026-03-10",
        })
        response = connection.getresponse()
        if method == "GET" and response.status == 200:
            return json.load(response)
        if method == "GET" and response.status == 404:
            raise Skip("GitHub metadata unavailable")
        if method != "POST" or response.status != 201:
            raise SystemExit(f"GitHub {method} returned HTTP {response.status}. Check CI manually.")
    finally:
        connection.close()


if __name__ == "__main__":
    if (os.environ.get("GITHUB_EVENT_NAME") != "workflow_run" or os.environ.get("GITHUB_RUN_ATTEMPT") != "1"
            or os.environ.get("GITHUB_REF") != "refs/heads/main" or os.environ.get("GITHUB_REPOSITORY") != REPO):
        raise SystemExit("Only the first workflow_run delivery on main is eligible.")
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as stream:
        print(handle(github, json.load(stream), os.environ["GITHUB_SHA"], int(os.environ["GITHUB_RUN_ID"])))
