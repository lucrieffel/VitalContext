"""Windows-side bridge between the Swift console (in Docker) and the `claude` CLI.

Why it exists: the Swift package only builds in a Linux container here (Swift on Windows
needs the MSVC toolchain), but `claude.exe` lives on the host. So the container posts the
built context to this bridge over localhost, and the bridge shells out to the CLI.

Billing: the CLI authenticates with the Claude Code subscription. ANTHROPIC_API_KEY and
friends are stripped from the subprocess environment so a stray key can never silently
switch this to metered pay-per-token API billing.
"""

import ipaddress
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(os.environ.get("VC_BRIDGE_PORT", "8765"))
CLAUDE = shutil.which("claude") or os.path.expanduser(r"~\.local\bin\claude.exe")
# Run the CLI here, outside the cloned repo, so it has no reason to read the teammate's code.
WORKDIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# The app reads these from Secrets.xcconfig via Info.plist; the bridge reads the same file so
# there is one place credentials live. Host only, no scheme — a "//" in an xcconfig value
# starts a comment, so the scheme is added in code, exactly as SupabaseConfig does.
SECRETS = os.path.join(
    os.path.dirname(WORKDIR), "VitalContext", "frontend", "Secrets.xcconfig"
)

RESPONSE_SHAPE = (
    '{"prose": "<one or two sentences>", '
    '"value": <the single headline number, or null>, '
    '"unit": "<unit string, or null>", '
    '"direction": "increased|decreased|unchanged|notApplicable", '
    '"insufficientData": <true|false>}'
)


def subprocess_env():
    """The CLI env, with every pay-per-token credential removed."""
    env = os.environ.copy()
    for key in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
                "ANTHROPIC_MODEL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"):
        env.pop(key, None)
    return env


def run_cli(prompt, model):
    """One `claude -p` invocation. Returns {"text": ...} or {"error": ...}."""
    command = [CLAUDE, "-p", prompt, "--output-format", "json", "--max-turns", "1"]
    if model:
        command += ["--model", model]

    try:
        completed = subprocess.run(
            command, capture_output=True, text=True, timeout=150,
            env=subprocess_env(), cwd=WORKDIR,
        )
    except subprocess.TimeoutExpired:
        return {"error": "claude CLI timed out after 150s"}

    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or "").strip()[:400]
        return {"error": f"claude CLI exited {completed.returncode}: {detail}"}

    try:
        envelope = json.loads(completed.stdout)
    except json.JSONDecodeError:
        return {"error": f"CLI returned non-JSON: {completed.stdout[:300]}"}

    if envelope.get("is_error"):
        return {"error": f"CLI reported an error: {str(envelope.get('result'))[:300]}"}

    return {"text": (envelope.get("result") or "").strip()}


def parse_json_object(text):
    """Forgiving JSON extraction: strip fences, else take the outermost {...}."""
    cleaned = re.sub(r"^```(?:json)?\s*|\s*```$", "", text).strip()
    try:
        return json.loads(cleaned)
    except json.JSONDecodeError:
        pass
    match = re.search(r"\{.*\}", cleaned, re.DOTALL)
    if not match:
        return None
    try:
        return json.loads(match.group(0))
    except json.JSONDecodeError:
        return None


def call_claude(instructions, question, context, model):
    prompt = (
        f"{instructions}\n\n"
        f"Context:\n{context}\n\n"
        f"Question: {question}\n\n"
        f"Respond with ONLY a JSON object and nothing else — no prose outside it, no "
        f"markdown fences:\n{RESPONSE_SHAPE}"
    )

    raw = run_cli(prompt, model)
    if "error" in raw:
        return raw

    answer = parse_json_object(raw["text"])
    if answer is None:
        # Not JSON at all — still show the model's words rather than failing the turn.
        return {"prose": raw["text"], "value": None, "unit": None,
                "direction": "notApplicable", "insufficientData": False}

    value = answer.get("value")
    return {
        "prose": str(answer.get("prose", "")),
        # Swift reads this as Double; ints and numeric strings both need coercing.
        "value": float(value) if isinstance(value, (int, float)) else None,
        "unit": answer.get("unit") if isinstance(answer.get("unit"), str) else None,
        "direction": answer.get("direction", "notApplicable"),
        "insufficientData": bool(answer.get("insufficientData", False)),
        "refused": False,
    }


# ---------------------------------------------------------------------------
# Supabase dataset reads
#
# dataset_metric_day and dataset_person are RLS "for select to authenticated", so an anon key
# alone is refused. The bridge signs in with a real account and carries that JWT — the same
# thing the app does with its authenticated client.
# ---------------------------------------------------------------------------

def read_secrets():
    """Parses Secrets.xcconfig for the Supabase host and anon key."""
    values = {}
    try:
        with open(SECRETS, "r", encoding="utf-8-sig") as handle:
            for line in handle:
                line = line.split("//")[0].strip()
                if "=" not in line or line.startswith("#"):
                    continue
                key, _, value = line.partition("=")
                values[key.strip()] = value.strip()
    except OSError:
        return None, None
    return values.get("SUPABASE_URL_HOST"), values.get("SUPABASE_ANON_KEY")


SUPABASE_HOST, SUPABASE_ANON_KEY = read_secrets()
SUPABASE_EMAIL = os.environ.get("VC_SUPABASE_EMAIL", "")
SUPABASE_PASSWORD = os.environ.get("VC_SUPABASE_PASSWORD", "")

_access_token = None


def supabase_ready():
    return all([SUPABASE_HOST, SUPABASE_ANON_KEY, SUPABASE_EMAIL, SUPABASE_PASSWORD])


def _request(url, data=None, headers=None, method="GET"):
    payload = json.dumps(data).encode("utf-8") if data is not None else None
    request = urllib.request.Request(url, data=payload, method=method)
    request.add_header("apikey", SUPABASE_ANON_KEY)
    request.add_header("Content-Type", "application/json")
    for key, value in (headers or {}).items():
        request.add_header(key, value)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8") or "null")


def sign_in():
    """Password grant. Returns the access token, or None with a reason printed."""
    global _access_token
    url = f"https://{SUPABASE_HOST}/auth/v1/token?grant_type=password"
    try:
        body = _request(url, data={"email": SUPABASE_EMAIL, "password": SUPABASE_PASSWORD}, method="POST")
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", "replace")[:200]
        print(f"  supabase sign-in failed ({error.code}): {detail}", flush=True)
        return None
    except OSError as error:
        print(f"  supabase unreachable: {error}", flush=True)
        return None
    _access_token = body.get("access_token")
    return _access_token


def supabase_select(path, query):
    """GET against PostgREST, signing in on first use and retrying once on a 401.

    `query` is a list of (key, value) pairs, not a dict: a range filter repeats the same
    column ("local_date=gte.X" and "local_date=lte.Y"), which a dict cannot express.
    """
    global _access_token
    if _access_token is None and sign_in() is None:
        return None, "could not sign in to Supabase"

    url = f"https://{SUPABASE_HOST}/rest/v1/{path}?{urllib.parse.urlencode(query)}"
    for attempt in (1, 2):
        try:
            return _request(url, headers={"Authorization": f"Bearer {_access_token}"}), None
        except urllib.error.HTTPError as error:
            # An expired JWT is the expected failure on a long-running bridge.
            if error.code in (401, 403) and attempt == 1:
                if sign_in() is None:
                    return None, "session expired and re-authentication failed"
                continue
            detail = error.read().decode("utf-8", "replace")[:200]
            return None, f"supabase {error.code}: {detail}"
        except OSError as error:
            return None, f"supabase unreachable: {error}"
    return None, "unreachable"


def fetch_dataset_days(person_id, variable_id, date_from, date_to):
    rows, error = supabase_select("dataset_metric_day", [
        ("select", "local_date,value,sample_count,source_names"),
        ("person_id", f"eq.{person_id}"),
        ("variable_id", f"eq.{variable_id}"),
        ("local_date", f"gte.{date_from}"),
        ("local_date", f"lte.{date_to}"),
        ("order", "local_date.asc"),
    ])
    if error:
        return {"error": error}
    return {"rows": rows or []}


def fetch_persons():
    rows, error = supabase_select("dataset_person", [
        ("select", "person_id,label"),
        ("order", "person_id.asc"),
    ])
    if error:
        return {"error": error}
    return {"persons": rows or []}


# ---------------------------------------------------------------------------
# The baseline arm: one step of the model-drives-the-tool loop.
#
# The console executes the tool calls (it holds the HealthDataSource) and replays the
# transcript each round, so this endpoint stays stateless: given what has happened so far,
# decide whether to call the tool again or answer.
# ---------------------------------------------------------------------------

BASELINE_SHAPE = (
    'Reply with EXACTLY ONE of these JSON objects and nothing else:\n'
    '  {"tool": {"metric": "<name>", "days": <1-90>, "aggregation": "<name>"}}\n'
    '  {"answer": {"prose": "<one or two sentences>", "value": <number or null>, '
    '"unit": "<string or null>", "direction": "increased|decreased|unchanged|notApplicable", '
    '"insufficientData": <true|false>}}'
)


def call_claude_baseline(request):
    parts = [request.get("instructions", ""), "", "Tool available:", request.get("tool_spec", "")]
    transcript = request.get("transcript") or []
    if transcript:
        parts += ["", "So far:"] + transcript
    parts += ["", f"Question: {request.get('question', '')}", ""]
    if request.get("force_answer"):
        parts.append("You have used your tool-call budget. Answer now from what the tool returned.")
        parts.append('Reply with ONLY the {"answer": {...}} object.')
    else:
        parts.append(BASELINE_SHAPE)

    raw = run_cli("\n".join(parts), request.get("model", ""))
    if "error" in raw:
        return raw

    parsed = parse_json_object(raw["text"])
    if parsed is None:
        return {"error": f"model returned non-JSON: {raw['text'][:200]}"}

    if isinstance(parsed.get("tool"), dict) and not request.get("force_answer"):
        return {"tool": parsed["tool"]}
    if isinstance(parsed.get("answer"), dict):
        answer = parsed["answer"]
        value = answer.get("value")
        return {"answer": {
            "prose": str(answer.get("prose", "")),
            "value": float(value) if isinstance(value, (int, float)) else None,
            "unit": answer.get("unit") if isinstance(answer.get("unit"), str) else None,
            "direction": answer.get("direction", "notApplicable"),
            "insufficientData": bool(answer.get("insufficientData", False)),
        }}
    # Neither shape: treat whatever came back as prose rather than failing the turn.
    return {"answer": {"prose": raw["text"][:400], "value": None, "unit": None,
                       "direction": "notApplicable", "insufficientData": False}}


# ---------------------------------------------------------------------------
# Benchmark loading
#
# The YAML's runner_contract says: send only model_input to the model, never evaluator_only —
# not in prompts, retrieved context, logs the model sees, or retry messages.
#
# That is enforced here rather than trusted downstream. `/benchmark` returns the model-visible
# half only, so the answer keys never cross into the process that talks to the model. The
# scorer asks for them separately, through `/answer_key`, which the answering path never calls.
# ---------------------------------------------------------------------------

def load_benchmark(path):
    try:
        import yaml
    except ImportError:
        return {"error": "PyYAML is not installed: pip install pyyaml"}

    resolved = path if os.path.isabs(path) else os.path.join(WORKDIR, path)
    try:
        with open(resolved, "r", encoding="utf-8") as handle:
            document = yaml.safe_load(handle)
    except OSError as error:
        return {"error": f"cannot read {resolved}: {error}"}
    except Exception as error:  # yaml.YAMLError and friends
        return {"error": f"cannot parse {resolved}: {error}"}

    if not isinstance(document, dict) or "cases" not in document:
        return {"error": "not a benchmark file: no top-level 'cases'"}

    meta = document.get("benchmark", {}) or {}
    cases = []
    for raw in document.get("cases") or []:
        model_input = raw.get("model_input", {}) or {}
        evaluator = raw.get("evaluator_only", {}) or {}
        cases.append({
            "case_id": raw.get("case_id"),
            "set_id": raw.get("set_id"),
            "split": raw.get("split"),
            # Model-visible only. Nothing from evaluator_only is copied here.
            "person_id": model_input.get("synthetic_user_id") or model_input.get("person_id"),
            "question": model_input.get("question", "").strip(),
            "metrics": model_input.get("metrics") or [],
            "period": model_input.get("period") or {},
            # Carried so the runner can skip rather than score a 0 for something the pipeline
            # cannot express. Not a hint to the model — the model never sees it.
            "blocked": raw.get("blocked"),
            "blocked_reason": raw.get("blocked_reason"),
            # Which conditions the block applies to, e.g. ["semantic"]. Absent means every
            # condition. Skip metadata, not an answer and not a hint — the model never sees it.
            "blocked_conditions": raw.get("blocked_conditions"),
            # Scoring metadata that is not an answer: needed to total a run, safe to carry.
            "max_score": evaluator.get("max_score", 2),
            "critical": bool(evaluator.get("critical", False)),
        })

    return {
        "benchmark": {
            "id": meta.get("id"),
            "benchmark_version": meta.get("benchmark_version"),
            "dataset_version": meta.get("dataset_version"),
            "reference_date": str(meta.get("reference_date") or ""),
            "case_count": len(cases),
        },
        "cases": cases,
    }


def load_answer_key(path):
    """The evaluator half. Only the scorer calls this; the answering path must not."""
    try:
        import yaml
    except ImportError:
        return {"error": "PyYAML is not installed: pip install pyyaml"}

    resolved = path if os.path.isabs(path) else os.path.join(WORKDIR, path)
    try:
        with open(resolved, "r", encoding="utf-8") as handle:
            document = yaml.safe_load(handle)
    except Exception as error:
        return {"error": f"cannot read {resolved}: {error}"}

    keys = {}
    for raw in document.get("cases") or []:
        keys[raw.get("case_id")] = raw.get("evaluator_only", {}) or {}
    return {"answer_keys": keys}


def is_local(address):
    """Allow localhost and Docker's bridge network only — not the wider LAN."""
    try:
        ip = ipaddress.ip_address(address)
    except ValueError:
        return False
    return ip.is_loopback or ip in ipaddress.ip_network("172.16.0.0/12")


class Handler(BaseHTTPRequestHandler):
    def _send(self, payload, status=200):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not is_local(self.client_address[0]):
            self._send({"error": "forbidden"}, status=403)
            return

        length = int(self.headers.get("Content-Length", 0))
        try:
            request = json.loads(self.rfile.read(length) or b"{}")
        except json.JSONDecodeError:
            self._send({"error": "bad JSON"}, status=400)
            return

        route = self.path.rstrip("/")

        if route == "/health":
            # Reports dataset readiness too, so run.ps1 can tell a stale bridge (started
            # before the credentials existed) from a correctly configured one.
            self._send({"ok": True, "dataset": supabase_ready()})
            return

        if route == "/dataset":
            if not supabase_ready():
                self._send({"error": "Supabase not configured; see bridge startup output"})
                return
            person = request.get("person_id", "")
            variable = request.get("variable_id", "")
            print(f"  → dataset {person}/{variable} {request.get('from')}..{request.get('to')}", flush=True)
            reply = fetch_dataset_days(person, variable, request.get("from", ""), request.get("to", ""))
            count = len(reply.get("rows", []))
            print(f"  ← {reply.get('error') or f'{count} rows'}", flush=True)
            self._send(reply)
            return

        if route == "/persons":
            if not supabase_ready():
                self._send({"error": "Supabase not configured; see bridge startup output"})
                return
            self._send(fetch_persons())
            return

        if route == "/benchmark":
            path = request.get("path", "")
            print(f"  → benchmark {path}", flush=True)
            reply = load_benchmark(path)
            count = len(reply.get("cases", []))
            print(f"  ← {reply.get('error') or f'{count} cases (answer keys withheld)'}", flush=True)
            self._send(reply)
            return

        if route == "/answer_key":
            # Deliberately a separate route from /benchmark. The process that talks to the
            # model calls the first and never the second.
            print("  → answer keys (scorer)", flush=True)
            self._send(load_answer_key(request.get("path", "")))
            return

        if route == "/baseline":
            print(f"  → baseline ({len(request.get('transcript') or [])} prior lines)", flush=True)
            reply = call_claude_baseline(request)
            if "tool" in reply:
                print(f"  ← tool {reply['tool']}", flush=True)
            else:
                print(f"  ← {reply.get('error') or reply.get('answer', {}).get('prose', '')[:70]}", flush=True)
            self._send(reply)
            return

        # Only the answer route reaches the model. Anything else is a 404.
        #
        # This used to fall through, so a request to an unknown path — a typo, or a client
        # newer than the bridge — was answered by sending an empty question to the CLI and
        # returning prose. The caller then saw a well-formed reply with none of the fields it
        # expected, and a model call was spent on it.
        if route not in ("", "/", "/answer"):
            self._send({"error": f"unknown route {route}; this bridge may predate the client"}, status=404)
            return

        question = request.get("question", "")
        print(f"  → {question[:70]}", flush=True)
        reply = call_claude(
            request.get("instructions", ""),
            question,
            request.get("context", ""),
            request.get("model", ""),
        )
        print(f"  ← {reply.get('error') or reply.get('prose', '')[:70]}", flush=True)
        self._send(reply)

    def log_message(self, *args):
        pass  # The two lines above are the log we actually want.


def main():
    if not os.path.exists(CLAUDE):
        sys.exit(f"claude CLI not found at {CLAUDE}")
    if os.environ.get("ANTHROPIC_API_KEY"):
        print("  note: ANTHROPIC_API_KEY is set in this shell; it is stripped per call, "
              "so the CLI still uses your subscription.", flush=True)

    # 0.0.0.0 so the container can reach it; do_POST restricts who may actually use it.
    server = HTTPServer(("0.0.0.0", PORT), Handler)
    print(f"vc-bridge listening on :{PORT}  →  {CLAUDE}", flush=True)
    print("  (subscription auth; API-key vars stripped from every call)", flush=True)

    # Say plainly which half of the bridge is available. A missing dataset config should read
    # as "person profiles are off" rather than surfacing later as an empty database.
    if not SUPABASE_HOST or not SUPABASE_ANON_KEY:
        print(f"  dataset: OFF — could not read host/key from {SECRETS}", flush=True)
    elif not SUPABASE_EMAIL or not SUPABASE_PASSWORD:
        print("  dataset: OFF — set VC_SUPABASE_EMAIL and VC_SUPABASE_PASSWORD", flush=True)
        print("           (dataset tables are RLS 'to authenticated'; an anon key is refused)", flush=True)
    else:
        print(f"  dataset: {SUPABASE_HOST} as {SUPABASE_EMAIL}", flush=True)
        if sign_in():
            print("  dataset: signed in OK", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nbridge stopped.")


if __name__ == "__main__":
    main()
