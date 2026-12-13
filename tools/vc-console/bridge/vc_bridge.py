"""Windows-side bridge between the Swift console (in Docker) and the `claude` CLI.

Why it exists: the Swift package only builds in a Linux container here (Swift on Windows
needs the MSVC toolchain), but `claude.exe` lives on the host. So the container posts the
built context to this bridge over localhost, and the bridge shells out to the CLI.

Billing: the CLI authenticates with the Claude Code subscription. ANTHROPIC_API_KEY and
friends are stripped from the subprocess environment so a stray key can never silently
switch this to metered pay-per-token API billing.

Two more engines exist for people using their own accounts: `openai` and `anthropic`, which
call the vendor's API through its official SDK with credentials from the environment. They run
only when a request names them. Nothing falls back to them, so the paragraph above stays true
of every `claude` run.
"""

import importlib.util
import ipaddress
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(os.environ.get("VC_BRIDGE_PORT", "8765"))

# Who may reach the bridge. It can spend a model subscription or a metered API key, and read
# the dataset through its own signed-in session, and it has no login of its own. So the answer
# has to be "this machine only" unless the person running it decides otherwise.
#
# It listens on loopback. Docker Desktop (Windows and macOS) delivers a container's request for
# host.docker.internal to the host's loopback, so the console in its container still reaches
# it; that was checked on Windows against a loopback-only listener. It used to listen on every
# interface and admit 172.16.0.0/12 as "Docker", which is also what a phone hotspot and many
# office networks hand out, so a neighbour on such a network could use it.
#
# Docker Engine on Linux has no such forwarding. Either run the console with --network host
# and VC_BRIDGE_URL=http://127.0.0.1:8765, or set VC_BRIDGE_BIND to the docker0 address and
# VC_BRIDGE_ALLOW to that network: VC_BRIDGE_BIND=172.17.0.1 VC_BRIDGE_ALLOW=172.17.0.0/16.
BIND = os.environ.get("VC_BRIDGE_BIND", "127.0.0.1")
ALLOW = [ipaddress.ip_network(part.strip(), strict=False)
         for part in os.environ.get("VC_BRIDGE_ALLOW", "").split(",") if part.strip()]
#: Names a request may address the bridge by. A page that reaches it through DNS rebinding
#: arrives under its own host name, which is not one of these. VC_BRIDGE_HOSTS adds more.
HOSTS = {"127.0.0.1", "localhost", "[::1]", "host.docker.internal", BIND.lower()} | {
    part.strip().lower() for part in os.environ.get("VC_BRIDGE_HOSTS", "").split(",")
    if part.strip()}
#: Largest request body accepted. The biggest real one is a benchmark push of a few megabytes.
MAX_BODY = 32 * 1024 * 1024
# Where the CLI's own installer puts it, for when it is not on PATH.
CLAUDE = shutil.which("claude") or os.path.expanduser(
    r"~\.local\bin\claude.exe" if os.name == "nt" else "~/.local/bin/claude")
# Run the CLI here, outside the cloned repo, so it has no reason to read the teammate's code.
WORKDIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def find_secrets():
    """Locates frontend/Secrets.xcconfig by walking up from this file.

    The app reads these values from Secrets.xcconfig via Info.plist; the bridge reads the same
    file so credentials live in one place. Host only, no scheme — a "//" in an xcconfig value
    starts a comment, so the scheme is added in code, exactly as SupabaseConfig does.

    Searched rather than computed: the console has already moved once (from beside the clone
    into tools/ inside it), and a hardcoded number of parent directories silently pointed at
    tools/VitalContext/frontend/ and reported "dataset: OFF" instead of failing loudly.
    """
    if os.environ.get("VC_SECRETS_PATH"):
        return os.environ["VC_SECRETS_PATH"]
    directory = os.path.dirname(os.path.abspath(__file__))
    for _ in range(6):
        candidate = os.path.join(directory, "frontend", "Secrets.xcconfig")
        if os.path.exists(candidate):
            return candidate
        parent = os.path.dirname(directory)
        if parent == directory:
            break
        directory = parent
    # Report the repo-root guess, which is the most useful thing to print when not found.
    return os.path.join(directory, "frontend", "Secrets.xcconfig")


SECRETS = find_secrets()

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
    # The prompt goes in on STDIN, not as an argv element.
    #
    # Windows caps a whole command line at 32,767 characters (CreateProcess), and the baseline
    # loop accumulates every tool result into the next round's prompt. That was comfortable
    # while the tool capped at 90 days, but it now reaches 400: one 400-day dailySeries
    # rendering is about 8,800 characters, so by the third or fourth call the prompt passes the
    # limit and the call fails for the length of the argument rather than for anything about
    # the question. `claude -p` with no positional prompt reads it from stdin instead.
    command = [CLAUDE, "-p", "--output-format", "json", "--max-turns", "1"]
    if model:
        command += ["--model", model]

    try:
        completed = subprocess.run(
            command, input=prompt, capture_output=True, text=True, timeout=150,
            env=subprocess_env(), cwd=WORKDIR,
            # text=True alone decodes with the LOCALE encoding, which is cp1252 on Windows
            # while the CLI emits UTF-8. Every en-dash, em-dash and accented character in an
            # answer came back double-encoded ("Aug 24 – Sep 20") and was written to the
            # results file and pushed to Supabase that way.
            encoding="utf-8", errors="replace",
        )
    except subprocess.TimeoutExpired:
        return {"error": "claude CLI timed out after 150s"}
    except OSError as error:
        # The process could not be started at all: the CLI is not on PATH, or Windows
        # refused the command line. Unhandled, this propagated out of the request handler
        # and the console reported the bridge as unreachable, which sent anyone debugging it
        # to the wrong place. WinError 206 in particular says "the filename or extension is
        # too long", which reads as a bad path to the executable and is not.
        return {"error": f"could not start the claude CLI ({CLAUDE}): {error}"}

    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or "").strip()[:400]
        return {"error": f"claude CLI exited {completed.returncode}: {detail}"}

    try:
        envelope = json.loads(completed.stdout)
    except json.JSONDecodeError:
        return {"error": f"CLI returned non-JSON: {completed.stdout[:300]}"}

    if envelope.get("is_error"):
        return {"error": f"CLI reported an error: {str(envelope.get('result'))[:300]}"}

    # The model's own accounting, kept beside our estimate rather than replacing it.
    #
    # Read the input figures with care: a `claude -p` call carries Claude Code's own system
    # prompt and tool definitions, so input/cache tokens are mostly harness, not our fact pack.
    # Only output_tokens and the durations describe this question. The pack's own cost is
    # estimated_tokens, measured with one reference tokenizer.
    usage = envelope.get("usage") or {}
    return {
        "text": (envelope.get("result") or "").strip(),
        "usage": {
            "input_tokens": usage.get("input_tokens"),
            "output_tokens": usage.get("output_tokens"),
            "cache_read_input_tokens": usage.get("cache_read_input_tokens"),
            "cache_creation_input_tokens": usage.get("cache_creation_input_tokens"),
            "model": next(iter(envelope.get("modelUsage") or {}), None),
            "api_ms": envelope.get("duration_api_ms"),
            "total_ms": envelope.get("duration_ms"),
            # Flagged on every record so nobody plots input_tokens as a context size.
            "includes_harness_prompt": True,
        },
    }


# ---------------------------------------------------------------------------
# API-key engines
#
# The CLI above is the default and stays the default. These two exist so that someone who
# clones the repo can use the layer with their own OpenAI or Anthropic account. They run only
# when a request names them (`--engine openai` or `--engine anthropic` on the console), never
# as a fallback, so a key that happens to be in the environment cannot move a `claude` run onto
# pay-per-token billing.
#
# Credentials come from the environment and nowhere else. Nothing here reads a key from a file
# in the repo, and nothing here prints or returns one: each SDK finds its own credentials, and
# an authentication failure is reported in this file's words rather than the vendor's, because
# a vendor's 401 message can quote part of the key it was sent.
#
# Both SDKs are imported inside the function that needs them, so the bridge still starts with
# nothing installed beyond Python for anyone using the CLI or the echo engine.
# ---------------------------------------------------------------------------

PROVIDERS = ("claude-cli", "openai", "anthropic")

#: Seconds one API call may take, and how many times the SDK may retry it. The console allows
#: a turn 180 seconds in all, so two attempts have to fit inside that.
API_TIMEOUT = 80.0
API_RETRIES = 1

#: Used when a request for the anthropic engine names no model.
ANTHROPIC_DEFAULT_MODEL = "claude-opus-5-5"

#: Models that can decline a request on a safety classifier and that accept the server-side
#: fallback for it. See `_anthropic_create`.
ANTHROPIC_FALLBACK_MODELS = (
    "claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-5", "claude-opus-5",
    "claude-sonnet-5-5",
)
ANTHROPIC_FALLBACK_BETA = "server-side-fallback-2026-07-01"


def provider_status():
    """Which engines can be attempted. Booleans only: no credential is read here."""
    return {
        "claude-cli": os.path.exists(CLAUDE),
        "openai": importlib.util.find_spec("openai") is not None,
        "anthropic": importlib.util.find_spec("anthropic") is not None,
    }


def served_by(request):
    """The engine a request asked for, as the reply reports it back."""
    return request.get("provider") or "claude-cli"


def _api_usage(started, model, input_tokens, output_tokens, cache_read=None, cache_creation=None):
    """The vendor's own accounting, in the shape `run_cli` returns."""
    elapsed = round((time.monotonic() - started) * 1000.0, 1)
    return {
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cache_read_input_tokens": cache_read,
        "cache_creation_input_tokens": cache_creation,
        # The model that answered, as the API names it, which is not always the one asked for.
        "model": model,
        "api_ms": elapsed,
        "total_ms": elapsed,
        # Unlike the CLI, an API call carries the prompt that was sent and nothing else, so
        # here input_tokens is a fair measure of it.
        "includes_harness_prompt": False,
    }


def _api_error(vendor, error):
    status = getattr(error, "status_code", None)
    detail = str(getattr(error, "message", "") or error)[:300]
    prefix = f"{vendor} API error {status}" if status else f"{vendor} API error"
    return {"error": f"{prefix}: {detail}"}


def _anthropic_create(client, anthropic, request):
    """Sends the request, with the server-side refusal fallback where the model has one.

    The newest models can decline a request on a safety classifier (`stop_reason: "refusal"`),
    and a question about someone's health data is the kind a classifier can misread. With the
    fallback, the API re-runs a declined request on another model inside the same call instead
    of returning nothing. `response.model` says which model answered, and that is what the
    usage record carries, so a row never names a model that did not write it.

    The fallback is a beta parameter. Where the installed SDK or the account does not accept
    it, the plain request is sent instead: losing the fallback is better than losing the engine.
    """
    if request["model"] not in ANTHROPIC_FALLBACK_MODELS:
        return client.messages.create(**request)
    try:
        return client.beta.messages.create(
            **request, betas=[ANTHROPIC_FALLBACK_BETA], fallbacks="default")
    except (anthropic.BadRequestError, TypeError):
        return client.messages.create(**request)


def run_anthropic(prompt, model):
    """One Messages API call through the official SDK. Returns what `run_cli` returns."""
    try:
        import anthropic
    except ImportError:
        return {"error": "the anthropic engine needs the Anthropic SDK: pip install anthropic"}

    request = {
        "model": model or ANTHROPIC_DEFAULT_MODEL,
        # Room for the model's thinking as well as the short JSON reply. A low ceiling cuts the
        # answer off mid-object, which reads downstream as a model that ignored the shape.
        "max_tokens": 16000,
        "messages": [{"role": "user", "content": prompt}],
    }
    started = time.monotonic()
    try:
        # No arguments about credentials: the SDK resolves ANTHROPIC_API_KEY, or a profile from
        # `ant auth login`, by itself.
        client = anthropic.Anthropic(timeout=API_TIMEOUT, max_retries=API_RETRIES)
        response = _anthropic_create(client, anthropic, request)
    except anthropic.AuthenticationError:
        return {"error": "Anthropic rejected the credentials. Set ANTHROPIC_API_KEY in the "
                         "shell that starts the bridge (or run `ant auth login`), then "
                         "restart the bridge."}
    except anthropic.PermissionDeniedError:
        return {"error": "the Anthropic credentials are valid but may not use model "
                         f"{request['model']!r} or this workspace"}
    except anthropic.NotFoundError:
        return {"error": f"Anthropic does not know the model {request['model']!r}; "
                         "name a current model id with --model or VC_MODEL"}
    except anthropic.RateLimitError:
        return {"error": "Anthropic rate limit reached, after the SDK's own retry; "
                         "try again shortly"}
    except anthropic.APIStatusError as error:
        return _api_error("Anthropic", error)
    except anthropic.APIConnectionError:
        return {"error": f"could not reach the Anthropic API within {API_TIMEOUT:.0f}s"}
    except (anthropic.AnthropicError, TypeError) as error:
        # Raised before any request is sent when the SDK finds no credentials at all. Current
        # SDK releases raise a plain TypeError for that, which is why it is caught by name.
        return {"error": "the Anthropic SDK could not send the request, most often because it "
                         "found no credentials: set ANTHROPIC_API_KEY in the shell that starts "
                         "the bridge (or run `ant auth login`), then restart the bridge. "
                         f"The SDK said: {str(error)[:200]}"}

    if response.stop_reason == "refusal":
        category = getattr(getattr(response, "stop_details", None), "category", None)
        suffix = f", category {category}" if category else ""
        return {"error": f"the model declined to answer (refusal{suffix})"}
    if response.stop_reason == "max_tokens":
        return {"error": "the reply was cut off at max_tokens before it finished"}

    # Thinking blocks and any fallback marker are skipped: only text is the answer.
    text = "".join(block.text for block in response.content if block.type == "text")
    usage = response.usage
    return {
        "text": text.strip(),
        "usage": _api_usage(
            started, response.model, usage.input_tokens, usage.output_tokens,
            getattr(usage, "cache_read_input_tokens", None),
            getattr(usage, "cache_creation_input_tokens", None),
        ),
    }


def run_openai(prompt, model):
    """One Chat Completions call through the official SDK. Returns what `run_cli` returns.

    Chat Completions rather than a newer endpoint because every OpenAI-compatible server
    speaks it, so OPENAI_BASE_URL can point this at one.
    """
    try:
        import openai
    except ImportError:
        return {"error": "the openai engine needs the OpenAI SDK: pip install openai"}

    if not model:
        # No default on purpose: a model id guessed here would be wrong for some accounts
        # today and for all of them eventually.
        return {"error": "the openai engine has no default model; name a chat model your "
                         "account can use with --model or VC_MODEL"}

    started = time.monotonic()
    try:
        # The SDK reads OPENAI_API_KEY, and OPENAI_BASE_URL when set, by itself.
        client = openai.OpenAI(timeout=API_TIMEOUT, max_retries=API_RETRIES)
        response = client.chat.completions.create(
            model=model, messages=[{"role": "user", "content": prompt}])
    except openai.AuthenticationError:
        return {"error": "OpenAI rejected the credentials. Set OPENAI_API_KEY in the shell "
                         "that starts the bridge, then restart the bridge."}
    except openai.PermissionDeniedError:
        return {"error": f"the OpenAI credentials are valid but may not use model {model!r}"}
    except openai.NotFoundError:
        return {"error": f"OpenAI does not know the model {model!r}; name a chat model your "
                         "account can use with --model or VC_MODEL"}
    except openai.RateLimitError:
        return {"error": "OpenAI rate limit or quota reached, after the SDK's own retry"}
    except openai.APIStatusError as error:
        return _api_error("OpenAI", error)
    except openai.APIConnectionError:
        return {"error": f"could not reach the OpenAI API within {API_TIMEOUT:.0f}s"}
    except openai.OpenAIError as error:
        # Raised before any request is sent when OPENAI_API_KEY is not set.
        return {"error": f"OpenAI SDK: {str(error)[:300]}"}

    if not response.choices:
        return {"error": "OpenAI returned no choices"}
    choice = response.choices[0]
    if getattr(choice.message, "refusal", None):
        return {"error": "the model declined to answer (refusal)"}
    if choice.finish_reason == "content_filter":
        return {"error": "the reply was withheld by OpenAI's content filter"}
    if choice.finish_reason == "length":
        return {"error": "the reply was cut off at the model's output limit"}

    usage = response.usage
    return {
        "text": (choice.message.content or "").strip(),
        "usage": _api_usage(
            started, getattr(response, "model", None) or model,
            getattr(usage, "prompt_tokens", None), getattr(usage, "completion_tokens", None),
        ),
    }


def complete(prompt, model, provider=None):
    """One prompt in, one reply out, from whichever engine the request named."""
    provider = provider or "claude-cli"
    if provider == "claude-cli":
        return run_cli(prompt, model)
    if provider == "openai":
        return run_openai(prompt, model)
    if provider == "anthropic":
        return run_anthropic(prompt, model)
    return {"error": f"unknown provider {provider!r}; this bridge knows: {', '.join(PROVIDERS)}"}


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


#: A number written with thousands separators and nothing else: "5,245" or "-1,234.5".
#: Deliberately strict, so a decimal comma ("7,5") is never read as seventy-five.
THOUSANDS = re.compile(r"^-?\d{1,3}(?:,\d{3})+(?:\.\d+)?$")


def as_number(value):
    """The model's headline figure as a float, however it wrote it, or None.

    Two ways this used to lose a figure that the model got right.

    A numeric STRING was dropped. `isinstance(value, (int, float))` is False for "5245", so a
    model answering `"value": "5245"` had its headline recorded as null and the row scored as
    having produced no number — while the comment beside that check said numeric strings were
    being coerced.

    A boolean was kept. `bool` is a subclass of `int` in Python, so `"value": true` passed that
    same check and was stored as the number 1.0, which is a figure the model never gave.
    """
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        text = value.strip()
        if THOUSANDS.match(text):
            text = text.replace(",", "")
        try:
            return float(text)
        except ValueError:
            return None
    return None


def call_claude(instructions, question, context, model, provider=None):
    prompt = (
        f"{instructions}\n\n"
        f"Context:\n{context}\n\n"
        f"Question: {question}\n\n"
        f"Respond with ONLY a JSON object and nothing else — no prose outside it, no "
        f"markdown fences:\n{RESPONSE_SHAPE}"
    )

    raw = complete(prompt, model, provider)
    if "error" in raw:
        return raw

    usage = raw.get("usage") or {}
    answer = parse_json_object(raw["text"])
    if answer is None:
        # Not JSON at all — still show the model's words rather than failing the turn.
        return {"prose": raw["text"], "value": None, "unit": None,
                "direction": "notApplicable", "insufficientData": False, "usage": usage}

    raw_prose = answer.get("prose")
    # Not str(): a null prose became the literal string "None", which is then scored as the
    # model's answer. The baseline path has always done this correctly.
    prose = raw_prose.strip() if isinstance(raw_prose, str) else ""

    reply = {
        "prose": prose,
        "value": as_number(answer.get("value")),
        "unit": answer.get("unit") if isinstance(answer.get("unit"), str) else None,
        "direction": answer.get("direction", "notApplicable"),
        "insufficientData": bool(answer.get("insufficientData", False)),
        "refused": False,
        # The model's own accounting. This was returned only when the reply failed to parse, so
        # the semantic arm recorded usage on no run that worked: results.json carries
        # reported_usage on 0 of 10 rows where the baseline file carries it on 12 of 12, and the
        # cost half of the research question was unmeasured for the arm the study is about.
        "usage": usage,
    }
    # An answer with no prose is a defective run, not an empty answer: reported, never patched,
    # because writing a sentence here would score text the model never produced.
    if not prose:
        reply["warning"] = "model returned an answer object with no prose"
    return reply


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
# query_runs.user_id is NOT NULL and foreign-keyed to auth.users, so a write needs the signed-in
# user's uuid, not just a bearer token. Sign-in used to discard it.
_user_id = None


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
    global _access_token, _user_id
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
    _user_id = (body.get("user") or {}).get("id")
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


def supabase_write(table, rows, on_conflict, want_rows=False):
    """PostgREST upsert. Returns (rows_or_None, error_or_None).

    `resolution=merge-duplicates` plus an on_conflict target makes this an upsert rather than
    an insert, so re-running a loader or a push updates in place instead of duplicating.
    """
    global _access_token
    if not rows:
        return [], None
    if _access_token is None and sign_in() is None:
        return None, "could not sign in to Supabase"

    url = f"https://{SUPABASE_HOST}/rest/v1/{table}?on_conflict={urllib.parse.quote(on_conflict)}"
    prefer = "resolution=merge-duplicates,return=" + ("representation" if want_rows else "minimal")

    for attempt in (1, 2):
        try:
            body = _request(
                url, data=rows, method="POST",
                headers={"Authorization": f"Bearer {_access_token}", "Prefer": prefer},
            )
            return (body or []), None
        except urllib.error.HTTPError as error:
            if error.code in (401, 403) and attempt == 1:
                if sign_in() is None:
                    return None, "session expired and re-authentication failed"
                continue
            detail = error.read().decode("utf-8", "replace")[:400]
            return None, f"supabase {error.code}: {detail}"
        except OSError as error:
            return None, f"supabase unreachable: {error}"
    return None, "unreachable"


def fetch_benchmark_cases(blocked_path=None):
    """Reads the official benchmark from Supabase, model-visible fields only.

    benchmark_questions is the team's source of truth: 24 questions, each bound to ONE person,
    seeded from the v1.1 spreadsheet and verified against dataset_metric_day. We read it rather
    than write to it, so the runner and the v_benchmark_results view cannot drift.
    `expected_answer` is deliberately NOT selected — the answering process never sees it.

    Blocked markers are merged from a local file instead, because which cases an arm can
    express is a property of THIS implementation, not of the benchmark. Keeping them out of
    the shared table means our coverage gaps never look like benchmark content.
    """
    # Read before the network call: a missing or broken blocked.yaml fails the run here rather
    # than after 24 questions have been answered against the wrong set of skips.
    blocked, runs, scope, blocked_error = _read_blocked(blocked_path)
    if blocked_error:
        return {"error": blocked_error}
    # This route IS the benchmark blocked.yaml judges: benchmark_questions holds the team's 24
    # official questions, each bound to one person. If that ever stops being true, the scope
    # below says so rather than the judgements silently applying to something else.
    if scope != OFFICIAL_BENCHMARK_ID:
        return {"error": f"blocked.yaml judges `{scope}`, but this route serves "
                         f"`{OFFICIAL_BENCHMARK_ID}`; the judgements do not apply"}

    rows, error = supabase_select("benchmark_questions", [
        # Note the absent column: expected_answer.
        ("select", "question_id,set_id,question_no,person_id,split,metrics,critical,question_text,max_score"),
        ("order", "question_id.asc"),
    ])
    if error:
        return {"error": error}

    # A question in neither map has not been judged by anyone. Defaulting it to unblocked is
    # the silent failure above in another guise, so it is named and the run refused.
    unjudged = [
        row.get("question_id") for row in rows or []
        if blocking_marker(row.get("question_id"), blocked, runs) is None
    ]
    if unjudged:
        return {"error": "blocked.yaml judges neither way on " + ", ".join(sorted(unjudged))
                         + "; add each to `cases` or to `runs`"}

    cases = []
    for row in rows or []:
        question_id = row.get("question_id")
        marker = blocking_marker(question_id, blocked, runs) or {}
        cases.append({
            "case_id": question_id,
            "set_id": row.get("set_id"),
            "split": row.get("split"),
            "person_id": row.get("person_id"),
            "question": (row.get("question_text") or "").strip(),
            # Stored as a single text column ("steps; heart_rate"), not an array.
            "metrics": [m.strip() for m in (row.get("metrics") or "").split(";") if m.strip()],
            "max_score": row.get("max_score", 2),
            "critical": bool(row.get("critical")),
            "blocked": marker.get("blocked"),
            "blocked_reason": marker.get("blocked_reason"),
        })

    stale = unmatched_blocked_keys(blocked, runs, [c["case_id"] for c in cases])
    if stale:
        return {"error": "blocked.yaml judges cases benchmark_questions does not have: "
                         + ", ".join(stale)}

    return {
        "benchmark": {
            "id": "benchmark_questions (supabase)",
            "benchmark_version": "1.1",
            "reference_date": "2026-09-20",
            "case_count": len(cases),
        },
        "cases": cases,
    }


#: A case id with an optional person prefix: VC003-SET-01-Q1 is SET-01-Q1 asked of VC-003.
OFFICIAL_CASE_ID = re.compile(r"^(?:VC\d{3}-)?(SET-\d{2}-Q\d+)$")

# The benchmark blocked.yaml judges: the team's 24 official questions, which is what
# benchmark_questions holds and what VitalContext_Benchmark_Terminal_v1_2.yaml carries. The
# evaluation sets are `vitalcontext-v1.2-vc-003` and `-vc-005`; they number their cases the same
# way and are NOT judged by that file. (round 4 Summary row 116)
OFFICIAL_BENCHMARK_ID = "vitalcontext-v1.2"


def _read_blocked(path=None):
    """The blocking judgements: ({case_id: marker}, {case_id judged to run}, error).

    An ERROR, never an empty dict. Every failure here used to return {}, and an empty map
    UNBLOCKS all 24 cases: the nine the semantic arm cannot express would then run, fail to
    resolve, and score zero instead of being skipped — which this file's own header calls worse
    than leaving them skipped, and which quietly moves the Accuracy Recovery denominator. A
    missing PyYAML did it silently, and so did a missing file, a wrong path and a parse error.
    load_benchmark already refuses loudly for exactly these; this now matches it.
    """
    try:
        import yaml
    except ImportError:
        return None, None, None, "PyYAML is not installed, so blocked.yaml cannot be read: pip install pyyaml"

    resolved = path or os.path.join(WORKDIR, "benchmark", "blocked.yaml")
    if not os.path.isabs(resolved):
        resolved = os.path.join(WORKDIR, resolved)
    try:
        with open(resolved, "r", encoding="utf-8") as handle:
            document = yaml.safe_load(handle) or {}
    except OSError as error:
        return None, None, None, f"blocked.yaml could not be read ({resolved}): {error}"
    except Exception as error:  # yaml.YAMLError and friends
        return None, None, None, f"blocked.yaml could not be parsed ({resolved}): {error}"

    if not isinstance(document, dict) or "cases" not in document:
        return None, None, None, f"blocked.yaml has no top-level `cases` ({resolved})"
    cases = document.get("cases") or {}
    runs = document.get("runs") or []
    if not isinstance(cases, dict) or not isinstance(runs, list):
        return None, None, None, f"blocked.yaml: `cases` must be a map and `runs` a list ({resolved})"

    runs = set(runs)
    both = sorted(runs & set(cases))
    if both:
        return None, None, None, f"blocked.yaml contradicts itself: {', '.join(both)} is in cases AND runs"
    scope = document.get("benchmark")
    if not scope:
        return None, None, None, (
            f"blocked.yaml has no top-level `benchmark` naming the benchmark its judgements are "
            f"about ({resolved}); add `benchmark: vitalcontext-v1.2`"
        )
    return cases, runs, scope, None


def blocking_marker(case_id, blocked, runs, fallback=None):
    """One case's marker, from blocked.yaml, with the person prefix stripped.

    A case blocked.yaml has never heard of falls back to whatever the caller has — which is
    nothing for the Supabase route, where an unjudged case is refused outright.

    THE CALLER MUST HAVE CHECKED THE SCOPE. The person prefix is stripped, so a bare key here
    matches the same question number in ANY benchmark: the evaluation's `VC003-SET-05-Q1`
    ("Is there anything unusual in my data lately?") strips to `SET-05-Q1`, which blocked.yaml
    holds for VC-005's August-gaps question and blocks for the semantic arm. Round 4 skipped
    the evaluation's question for both people on the strength of that, and the skip scored 0
    and read as a wrong answer. (Summary row 116)
    """
    match = OFFICIAL_CASE_ID.match(case_id or "")
    key = match.group(1) if match else case_id
    if key in blocked:
        return blocked[key]
    if key in runs:
        return {}
    return fallback


def unmatched_blocked_keys(blocked, runs, case_ids):
    """Keys judged in blocked.yaml that no case in this benchmark has.

    A stale key is how a judgement outlives the question it was written about. Silence is what
    made row 116 cost two answers, so these are named.
    """
    present = set()
    for case_id in case_ids:
        match = OFFICIAL_CASE_ID.match(case_id or "")
        present.add(match.group(1) if match else case_id)
    judged = set(blocked) | set(runs or [])
    return sorted(judged - present)


def push_runs(records, case_ids=None):
    """Upserts finished run records into query_runs.

    No benchmark_id is set. The team's v_benchmark_results view joins a run to its question by
    (person_id + normalised question text), and the foreign key was dropped with the table when
    20260929_benchmark_eval.sql rebuilt it. Our rows carry both halves of that join, so they
    land in the view without a loader step.
    """
    if _access_token is None and sign_in() is None:
        return {"error": "could not sign in to Supabase"}
    if not _user_id:
        return {"error": "signed in but no user id was returned; cannot satisfy query_runs.user_id"}

    rows = []
    skipped = 0
    for record in records:
        # A skipped case never ran, so it has no answer, no timings and no pack. Writing it as
        # a query_run would put an empty row in the results table and make the denominator
        # look larger than the work actually done.
        if record.get("status") == "skipped":
            skipped += 1
            continue
        row = dict(record)
        # Fields the runner cannot know and the table requires.
        row["user_id"] = _user_id
        # Owner-only RLS means a teammate sees nothing unless the row opts in. A benchmark run
        # is for the team by definition.
        row["shared"] = True
        # Columns that exist only in the result file, not in the table.
        #
        # period_basis and guardrail_policy are the two run settings that change an ANSWER and
        # have no column yet: the basis moves every window a calendar phrase names, and the
        # guardrail changes four of the twenty benchmark questions outright. The console writes
        # both into the row so it is complete; they are stripped here because an insert naming a
        # column that does not exist fails outright. **When the columns land, delete those two
        # names from this tuple and nothing else changes.** (tracker item 29)
        #
        #   alter table public.query_runs add column if not exists period_basis     jsonb;
        #   alter table public.query_runs add column if not exists guardrail_policy  text;
        for key in ("case_id", "set_id", "split",
                    "blocked", "blocked_reason", "status", "tool_calls", "warnings",
                    "period_basis", "guardrail_policy"):
            row.pop(key, None)
        rows.append(row)

    _, error = supabase_write("query_runs", rows, on_conflict="id")
    if error:
        return {"error": error}
    return {"pushed": len(rows), "skipped": skipped, "user_id": _user_id}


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
    # record_start and record_days are what a "full record" question needs: the resolver cannot
    # place that period from the clock, only from the day the data begins. Both columns have
    # been in dataset_person since the dataset was exported and neither reader selected them,
    # so "across my full record" silently became the default last seven days.
    rows, error = supabase_select("dataset_person", [
        ("select", "person_id,label,record_start,record_days"),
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

ANSWER_SHAPE = (
    '{"answer": {"prose": "<one or two sentences>", "value": <number or null>, '
    '"unit": "<string or null>", "direction": "increased|decreased|unchanged|notApplicable", '
    '"insufficientData": <true|false>}}'
)

BASELINE_SHAPE = (
    'Reply with EXACTLY ONE of these JSON objects and nothing else:\n'
    '  {"tool": {"metric": "<name>", "days": <1-400>, "aggregation": "<name>"}}\n'
    '  ' + ANSWER_SHAPE
)


def call_claude_baseline(request):
    parts = [request.get("instructions", ""), "", "Tool available:", request.get("tool_spec", "")]
    transcript = request.get("transcript") or []
    if transcript:
        parts += ["", "So far:"] + transcript
    parts += ["", f"Question: {request.get('question', '')}", ""]
    if request.get("force_answer"):
        parts.append("You have used your tool-call budget. Answer now from what the tool returned.")
        # The shape has to be restated here. It is otherwise stated ONLY in the else branch,
        # so on the forced round the model was asked for an answer object without ever being
        # told what goes in it: SET-05-Q1 came back with a correct value/unit/direction and no
        # prose at all, and the empty string was stored as the model's answer.
        parts.append("Reply with ONLY this JSON object and nothing else:")
        parts.append("  " + ANSWER_SHAPE)
        parts.append('The "prose" field is required and must not be empty.')
    else:
        parts.append(BASELINE_SHAPE)

    raw = complete("\n".join(parts), request.get("model", ""), request.get("provider"))
    if "error" in raw:
        return raw

    parsed = parse_json_object(raw["text"])
    if parsed is None:
        return {"error": f"model returned non-JSON: {raw['text'][:200]}"}

    # Usage is returned on every round, so the caller can total the loop: the baseline arm
    # spends several CLI calls on one question and only the sum describes the question.
    usage = raw.get("usage") or {}
    if isinstance(parsed.get("tool"), dict) and not request.get("force_answer"):
        return {"tool": parsed["tool"], "usage": usage}
    if isinstance(parsed.get("answer"), dict):
        answer = parsed["answer"]
        value = answer.get("value")
        raw_prose = answer.get("prose")
        # Not str(): a null prose would become the literal string "None".
        prose = raw_prose.strip() if isinstance(raw_prose, str) else ""
        reply = {"usage": usage, "answer": {
            "prose": prose,
            "value": as_number(value),
            "unit": answer.get("unit") if isinstance(answer.get("unit"), str) else None,
            "direction": answer.get("direction", "notApplicable"),
            "insufficientData": bool(answer.get("insufficientData", False)),
        }}
        # An answer with no prose is a defective run, not an empty answer. It is reported
        # rather than patched: writing a sentence here would put words in the model's mouth
        # and the benchmark would score text the model never produced.
        if not prose:
            reply["warning"] = "model returned an answer object with no prose"
        return reply
    # Neither shape: treat whatever came back as prose rather than failing the turn, and say so.
    #
    # The forced round reaches here whenever the model answers with a tool call — its budget is
    # spent, so the call is not honoured and the object is not an answer. Without the warning
    # the row stored a line of raw JSON as the model's prose and scored as an ordinary answer,
    # and without the usage the round's tokens went unaccounted for.
    return {
        "usage": usage,
        "warning": "model replied in neither shape; raw text stored as prose",
        "answer": {"prose": raw["text"][:400], "value": None, "unit": None,
                   "direction": "notApplicable", "insufficientData": False},
    }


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

    # Blocking comes from blocked.yaml for the benchmark that file judges, so a file run and a
    # Supabase run skip the same cases. These files carried their own `blocked:` markers,
    # written in October and never revised — still claiming sleep_efficiency has no HealthMetric
    # case and that the tool caps at 90 days — so the default bench.ps1 run skipped six cases
    # that work while `-Cases db` ran them. The markers are gone from the files; a case
    # blocked.yaml has not judged keeps whatever the file says, which is now nothing.
    #
    # ONLY for that benchmark. A file numbered the same way but holding different questions —
    # the evaluation sets are — is not judged here: `VC003-SET-05-Q1` is "Is there anything
    # unusual in my data lately?" and it strips to `SET-05-Q1`, which blocked.yaml blocks for
    # the semantic arm because that is VC-005's August-gaps question in the OFFICIAL set. Round
    # 4 skipped it for both people on that basis, and both were C4's only misses in the round.
    # (Summary row 116)
    blocked, runs, scope, blocked_error = _read_blocked()
    if blocked_error:
        return {"error": blocked_error}

    meta = document.get("benchmark", {}) or {}
    judged_here = scope == meta.get("id")
    if not judged_here:
        blocked, runs = {}, set()
    cases = []
    for raw in document.get("cases") or []:
        # evaluator_only is NOT read here, not even for metadata. It is filled in by hand so
        # the team has one place to compare the console's output against, and the answering
        # process must not touch it. load_answer_key is the only reader, and only the scorer
        # calls that. (Team rule, 2026-10-26.)
        model_input = raw.get("model_input", {}) or {}
        marker = blocking_marker(
            raw.get("case_id"), blocked, runs,
            fallback={"blocked": raw.get("blocked"), "blocked_reason": raw.get("blocked_reason")},
        ) or {}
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
            #
            # Either a string (blocked in every arm) or a mapping of condition -> reason. The
            # arms have different capabilities: the baseline arm does not use the resolver at
            # all, so "the resolver cannot parse absolute dates" is not a reason to skip a case
            # for it. The runner resolves this against the condition it is running.
            "blocked": marker.get("blocked"),
            "blocked_reason": marker.get("blocked_reason"),
            # Which conditions the block applies to, e.g. ["semantic"]. Absent means every
            # condition. Skip metadata, not an answer and not a hint — the model never sees it.
            "blocked_conditions": raw.get("blocked_conditions"),
        })

    # No stale-key check here, deliberately: a YAML file may hold a SUBSET of the benchmark it
    # belongs to — VitalContext_Benchmark_Terminal_v1_2.yaml carries 12 of the 24, and the other
    # 12 live only in benchmark_questions — so a judged key with no case in this file is normal.
    # The check belongs on the Supabase route, which serves the whole set.

    return {
        "benchmark": {
            "id": meta.get("id"),
            "benchmark_version": meta.get("benchmark_version"),
            "dataset_version": meta.get("dataset_version"),
            "reference_date": str(meta.get("reference_date") or ""),
            "case_count": len(cases),
        },
        # So a run states whether blocked.yaml applied to it rather than leaving it to be
        # inferred from which cases were skipped.
        "blocked_scope": scope,
        "blocked_applies": judged_here,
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
    """Loopback, or a network the person running the bridge named in VC_BRIDGE_ALLOW."""
    try:
        ip = ipaddress.ip_address(address)
    except ValueError:
        return False
    return ip.is_loopback or any(
        ip in network for network in ALLOW if ip.version == network.version)


def bind_is_loopback():
    try:
        return ipaddress.ip_address(BIND).is_loopback
    except ValueError:
        return BIND.lower() == "localhost"


def refusal_for(handler):
    """Why a request will not be served, as (status, message), or None when it will.

    The source address is not enough on its own. A page open in a browser on this machine can
    send a request to 127.0.0.1, and it arrives from loopback like the console's does. It
    cannot read the reply, but the model call is spent and a /runs write lands. Three things
    tell such a request apart, and each is checked:

      - a browser attaches Origin to every cross-site POST, and nothing legitimate here is a
        browser;
      - a page that reaches the bridge by DNS rebinding addresses it by the page's own host
        name, so the Host header has to be one of the bridge's;
      - a cross-site form or fetch can send text/plain without asking permission first, but
        not JSON, so JSON is required.
    """
    if not is_local(handler.client_address[0]):
        return 403, "forbidden: the bridge serves this machine only"
    if handler.headers.get("Origin"):
        return 403, "forbidden: requests from a web page are refused"
    host = (handler.headers.get("Host") or "").lower()
    name = host if host.endswith("]") else host.rsplit(":", 1)[0]
    if name not in HOSTS:
        return 403, ("forbidden: unexpected Host header; add the name to VC_BRIDGE_HOSTS "
                     "if it is yours")
    if not (handler.headers.get("Content-Type") or "").lower().startswith("application/json"):
        return 415, "send Content-Type: application/json"
    return None


class BridgeServer(HTTPServer):
    # HTTPServer sets SO_REUSEADDR. On Windows that lets a second process bind a port that is
    # already in use, so a bridge left running and a new one both listened on the same port,
    # with no error, and a request reached whichever the system picked: usually the old one,
    # without the key that had just been set. Elsewhere the option only skips the wait after a
    # restart, which is worth keeping.
    allow_reuse_address = os.name != "nt"


class Handler(BaseHTTPRequestHandler):
    def _send(self, payload, status=200):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        refused = refusal_for(self)
        if refused:
            self._send({"error": refused[1]}, status=refused[0])
            return

        try:
            length = int(self.headers.get("Content-Length", 0))
        except ValueError:
            length = -1
        if length < 0 or length > MAX_BODY:
            self._send({"error": "bad Content-Length"}, status=400)
            return
        try:
            request = json.loads(self.rfile.read(length) or b"{}")
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send({"error": "bad JSON"}, status=400)
            return
        # Every route reads the body with .get, which a list or a string does not have.
        if not isinstance(request, dict):
            self._send({"error": "the body must be a JSON object"}, status=400)
            return

        route = self.path.rstrip("/")

        if route == "/health":
            # Reports dataset readiness too, so run.ps1 can tell a stale bridge (started
            # before the credentials existed) from a correctly configured one.
            #
            # And which engines can be attempted, so a caller can tell a bridge that has the
            # API engines from one that predates them. Booleans; never a credential.
            self._send({"ok": True, "dataset": supabase_ready(), "providers": provider_status()})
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

        if route == "/benchmark_cases":
            if not supabase_ready():
                self._send({"error": "Supabase not configured; see bridge startup output"})
                return
            print("  → benchmark_cases (from supabase)", flush=True)
            reply = fetch_benchmark_cases(request.get("blocked"))
            note = reply.get("error") or "{} cases (answers withheld)".format(len(reply.get("cases", [])))
            print(f"  ← {note}", flush=True)
            self._send(reply)
            return

        if route == "/runs":
            if not supabase_ready():
                self._send({"error": "Supabase not configured; see bridge startup output"})
                return
            records = request.get("records") or []
            case_ids = request.get("case_ids") or {}
            print(f"  → runs ({len(records)} records)", flush=True)
            reply = push_runs(records, case_ids)
            note = reply.get("error") or "{} runs upserted".format(reply.get("pushed"))
            print(f"  ← {note}", flush=True)
            self._send(reply)
            return

        # NO /answer_key ROUTE, deliberately. It existed, was a separate route from /benchmark
        # so that "the process that talks to the model calls the first and never the second",
        # and was called by nothing: `compare.py` reads the key YAML directly, and the only
        # mention left in the repo is a comment in BenchmarkRunner saying nothing calls it.
        #
        # An unused route serving ANSWER KEYS on the same socket the answering path uses is a
        # standing invitation to the one mistake this project most wants to make impossible. The
        # convention was "the answering path never calls it"; removing the route makes that
        # structural instead, the same move as dropping the engine's arm default (item 42) and
        # the bare ids in blocked.yaml (item 48).
        #
        # `load_answer_key` is KEPT, because a scorer that imports this module is a reasonable
        # thing to write and the function is the honest way to do it. What is gone is the HTTP
        # surface. Restoring the route is the six lines above this comment, in git history at
        # this commit's parent. (item 25)

        if route == "/baseline":
            print(f"  → baseline ({len(request.get('transcript') or [])} prior lines)", flush=True)
            reply = call_claude_baseline(request)
            # Which engine served the turn. A console asking for an API engine checks this, so
            # a bridge older than those engines cannot answer with the CLI under their name.
            reply["provider"] = served_by(request)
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
            request.get("provider"),
        )
        reply["provider"] = served_by(request)
        print(f"  ← {reply.get('error') or reply.get('prose', '')[:70]}", flush=True)
        self._send(reply)

    def log_message(self, *args):
        pass  # The two lines above are the log we actually want.


def main():
    # The log lines below use arrows and dashes. When this output is redirected to a file, or
    # the terminal has a legacy code page, Windows gives Python a cp1252 stdout, printing an
    # arrow raises, and the exception ends the request before a reply is sent. The console then
    # reports the bridge as unreachable, which it is not.
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError):
            pass

    try:
        server = BridgeServer((BIND, PORT), Handler)
    except OSError as error:
        sys.exit(f"cannot listen on {BIND}:{PORT}: {error}\n"
                 "Is another bridge already running? Close it, or set VC_BRIDGE_PORT.")
    print(f"vc-bridge listening on {BIND}:{PORT}", flush=True)
    if not bind_is_loopback():
        admitted = ", ".join(str(network) for network in ALLOW) or "none beyond loopback"
        print("  NOT loopback: other machines on that interface can reach this port.",
              flush=True)
        print(f"  Networks admitted by VC_BRIDGE_ALLOW: {admitted}", flush=True)

    # A missing CLI used to stop the bridge here. It is one engine of three now, and someone
    # with only an OpenAI key has no reason to install it, so it is reported instead.
    status = provider_status()
    if status["claude-cli"]:
        print(f"  engine claude:     {CLAUDE}", flush=True)
        print("                     (subscription auth; API-key vars stripped from every "
              "CLI call)", flush=True)
    else:
        print("  engine claude:     OFF - the claude CLI was not found", flush=True)
    for name, variable in (("openai", "OPENAI_API_KEY"), ("anthropic", "ANTHROPIC_API_KEY")):
        label = f"engine {name}:"
        if not status[name]:
            print(f"  {label:<18} OFF - pip install {name}", flush=True)
        else:
            # Whether the variable is set, never its value.
            state = "set" if os.environ.get(variable) else "not set"
            # The Anthropic SDK also accepts a browser sign-in, which sets no variable, so
            # "not set" alone would read as "will not work".
            if name == "anthropic" and state == "not set":
                state += " (a sign-in from `ant auth login` also works)"
            print(f"  {label:<18} SDK installed, {variable} {state}; used only when a "
                  "request asks for it", flush=True)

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
