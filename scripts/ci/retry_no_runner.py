#!/usr/bin/env python3
"""Re-runs a CI run whose only problem was that GitHub had no Mac free for it.

  retry_no_runner.py OWNER/REPO RUN_ID
"""
import json
import subprocess
import sys

NO_RUNNER = "was not acquired by Runner"
FINE = ("success", "skipped", "neutral")


def api(path, *options):
    result = subprocess.run(("gh", "api", path) + options, check=True, stdout=subprocess.PIPE).stdout
    return json.loads(result) if result.strip() else None


def latest_like(run, runs):
    """The newest run in the same concurrency group, which a re-run would cancel. A pull request has its own
    group; pushes and runs started by hand share the branch's."""
    def group(r):
        return r["event"] == "pull_request"
    return max(r["id"] for r in runs + [run] if group(r) == group(run))


def reason_to_leave(run, jobs, annotations, latest_run_id, open_pulls):
    """Why this run should not be queued again, or None if it should.

    annotations: job id -> its messages. open_pulls: open pull requests from the run's branch."""
    problems = [job for job in jobs if job["conclusion"] not in FINE]
    if not problems:
        return "no job failed"
    for job in problems:
        if job["steps"] or not any(NO_RUNNER in message for message in annotations[job["id"]]):
            return f"\"{job['name']}\" {job['conclusion']} for another reason"
    if latest_run_id != run["id"]:
        return "a newer run has replaced it"
    if run["event"] == "pull_request" and not any(p["head"]["sha"] == run["head_sha"] for p in open_pulls):
        return "its pull request is closed or has newer commits"
    return None


def main():
    repo, run_id = sys.argv[1:]
    run = api(f"repos/{repo}/actions/runs/{run_id}")
    jobs = api(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=100")["jobs"]
    annotations = {job["id"]: [a["message"] for a in api(f"repos/{repo}/check-runs/{job['id']}/annotations")]
                   for job in jobs if job["conclusion"] not in FINE}
    runs = api(f"repos/{repo}/actions/workflows/{run['workflow_id']}/runs?per_page=100",
               "-X", "GET", "-f", f"branch={run['head_branch']}")["workflow_runs"]
    owner = run["head_repository"]["owner"]["login"]
    pulls = api(f"repos/{repo}/pulls", "-X", "GET", "-f", "state=open", "-f", f"head={owner}:{run['head_branch']}")
    reason = reason_to_leave(run, jobs, annotations, latest_like(run, runs), pulls)
    if reason:
        print(f"Left as it is: {reason}.")
        return
    api(f"repos/{repo}/actions/runs/{run_id}/rerun", "-X", "POST")
    print(f"No Mac was free on try {run['run_attempt']}, so it is queued again: {run['html_url']}")


if __name__ == "__main__":
    main()
