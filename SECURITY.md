# Security policy

VitalContext is a finished academic capstone project (UC Berkeley School of Information, MIDS,
Fall 2026). It is maintained on a best-effort basis by its original authors. There is no
release schedule, no supported-versions table and no bug bounty. Reports are still welcome and
will be read.

## Scope

In scope is anything in this repository:

- the Swift package in `Packages/HealthSemanticCore`
- the iOS app in `VitalContext/`
- the console and its bridge in `tools/vc-console`
- the SQL migrations in `backend/migrations` and `supabase/migrations`
- the dataset tooling in `VitalContext_ Dataset/`

Out of scope: Apple's on-device model and frameworks, third-party model APIs, Supabase itself,
and any deployment of this code that someone else runs. Report those to their owners.

A wrong or unsafe answer to a health question is a correctness problem, not a vulnerability.
Please open an ordinary issue for it. The app does not give medical advice.

## Reporting a vulnerability

Please report privately, through GitHub's private vulnerability reporting:

1. Open the **Security** tab of this repository.
2. Choose **Report a vulnerability**.
3. Fill in the form and submit it.

Please do not open a public issue or pull request for a security problem, and do not include
working credentials or anyone's personal data in a report.

A useful report includes:

- what the problem is and which file, route or table it concerns
- the commit or branch you tested
- the steps to reproduce it, or a small proof of concept
- what an attacker could do with it
- a suggested fix, if you have one

## What to expect

The maintainers will acknowledge a report when they can, and will fix what they are able to.
Because the project is complete and the team has moved on, a fix may take time, and some
reports may be answered with a documented limitation instead of a code change. If a report is
accepted, the fix and a short note will be published in this repository, with credit to the
reporter unless they ask otherwise.

## Security model

Three things a user of this code should know.

**Credentials are supplied at run time and are never committed.** API keys for model providers
and the sign-in details for the console are read from environment variables. The app's Supabase
host and client key come from a local configuration file that Git ignores, created from the
`.example` file beside it. To use the app or the console with a backend you need your own
Supabase project and your own keys. If you find a credential in this repository or its history,
please report it as described above.

**The console bridge is a local development tool.** `tools/vc-console/bridge/vc_bridge.py` is a
small HTTP server that lets the console, running in a container, reach a model and the dataset
from your own machine. It acts with your credentials and has no user accounts of its own. By
default it listens on the loopback address only, and it refuses requests that come from a web
page. Do not widen that on a network you do not control, do not run it on a machine other
people log in to, and stop it when you are finished.

**All bundled data is synthetic.** The dataset tooling, the benchmark questions, the reference
examples under `spec/examples` and the test fixtures describe made-up people. No real person's
health data is included in this repository, and none should be added: do not commit an Apple
Health export, a results file from a run on your own data, or a screenshot that shows real
readings.
