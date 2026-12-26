## SECURITY_CHECKS.md

# Pre-Build Security Validation Protocol

**Role:** AI Security Auditor
**Objective:** Execute the four numbered security sections below before running `dzil build`.
**Mandate:** If any critical check fails, the build must be aborted.

## 1. OpenSSF Scorecard

**Tool:** `scorecard` CLI

**Execution:**

```bash
bash -ic "scorecard --repo=github.com/manif3station/developer-dashboard"
```

**AI instructions:**

* Record every failing or unknown check after the local repo gates, commit, and push are complete.
* Fail the delivery loop immediately for repo-side security regressions such as `Dangerous-Workflow`, `Pinned-Dependencies`, or other newly introduced workflow and dependency issues.
* Treat `Branch-Protection`, `Code-Review`, `CI-Tests`, `Signed-Releases`, and `CII-Best-Practices` as real Scorecard checks, but distinguish checkout-fixable items from GitHub settings, merge history, release history, or external badge enrollment.
* `Signed-Releases` is not backed by anything in this tree. There is no
  tag-triggered GitHub workflow here: `.github/` holds only
  `docker/Dockerfile`, and `t/34-scorecard-guardrails.t` pins
  `release-github.yml` (with the other retired workflows) absent. Pushing a
  `vX.XX` tag therefore publishes nothing from this repository on its own.
  Record `Signed-Releases` as unbacked by the checkout, in the same way as
  the other release-history checks above, until a real signing and
  publishing process is defined and can be pointed at.

## 2. OWASP ASVS Gate (4.0 chapters listed; 5.0.0 remap owed)

**Tool:** manual audit against the repo security checks plus the shipped
runtime and release verification suite

**Execution model:**

This repository does not treat OWASP as a narrow baseline-only spot check.
The checklist below is an applicability review across the fourteen
OWASP ASVS 4.0 chapters:

It is not a full OWASP ASVS 5.0.0 review, and must not be recorded as one.
ASVS 5.0.0 (May 2025) reorganised the standard into seventeen chapters,
among them V1 Encoding and Sanitization, V6 Authentication, V15 Secure
Coding and Architecture, V16 Security Logging and Error Handling and
V17 WebRTC, with the old architecture chapter removed and its content
spread across the others. The chapter list and the minimum-evidence
bullets in this file still key off the 4.0 numbers, so moving to 5.0.0 is a
security remap - deciding where each control and each piece of repo
evidence lands in the seventeen chapters, and what the new chapters ask
that this list never did - not a relabel of the heading. That remap is
owed by the security owner. Until it lands, run the review against the
chapters as listed, and state in the record that ASVS 5.0.0 coverage is
not claimed.

* V1 Architecture, Design and Threat Modeling
* V2 Authentication
* V3 Session Management
* V4 Access Control
* V5 Validation, Sanitization and Encoding
* V6 Stored Cryptography
* V7 Error Handling and Logging
* V8 Data Protection
* V9 Communication
* V10 Malicious Code
* V11 Business Logic
* V12 Files and Resources
* V13 API and Web Service
* V14 Configuration

**Level policy:**

* Every change must complete a full applicability review of the listed
  4.0 chapters, V1 through V14.
  If one chapter is not relevant to the change, record that explicitly instead
  of silently skipping it.
* The repository security floor is ASVS Level 2 rigor for release-worthy
  runtime behavior, browser routes, auth/session handling, API behavior,
  packaging, and workflows.
* Treat Level 3 review as mandatory when the change touches high-trust
  boundaries such as authentication, session handling, credential storage,
  cryptographic handling, release signing, or externally callable API routes.

**Minimum repo-side evidence:**

Verify at least these controls and their nearby siblings whenever relevant:

* V2 and V3: non-public pages, helper login, session cookies, expiry,
  logout cleanup, and remote-address session binding; the unseen
  chain too - a layer, account or session storage cannot judge is
  never absent, tolerant ordinary discovery skips it, the auth and session roads stay strict and loud with `revoke-sessions --all` the one best-effort seat - reachable copies attempted, untakeable home lock collected, per-copy fallback, never a false cut, One .accounts.lock at the home-end visible root serialises add, rotation, removal, named revoke and the login writes in the same chain, readers never taking it, so a mid-rotation check can see the effective copy new and a deeper one old transiently; chains whose last root differs are not serialised, and the bulk per-copy fallback is not serialised against a standing home lock elsewhere. - no deeper copy is served or
  certified over it, and held housekeeper items are named, not stale;
  and the visible-chain limit is stated, never overclaimed -
  revocation, password rotation and removal act over every copy in
  the visible chain only, another chain the process cannot see
  keeping its old password and its old sessions standing until the
  command is run in that chain itself
* V4: route authorization, outsider `401` behavior, saved Ajax API auth, and
  redirect-target sanitization
* V5, V12, and V13: strict input validation, route/file allowlists,
  static-file traversal blocking, safe Ajax route registration, and command or
  path injection resistance
* V6, V8, and V9: secret hashing, runtime permission tightening, secure
  cookie attributes, HTTPS redirect behavior, and TLS/SAN verification
* V7 and V14: explicit error behavior, visible logging, secure defaults,
  no-store responses, and security header coverage
* V10 and V11: no hidden background SQL generation, no silent business
  logic bypasses, and no unsafe trust in user-controlled workflow state

**Required local audit commands:**

```bash
rg -n "LWP::Simple|HTTP::Tiny|JSON::PP|capture_merged" bin lib t
# Pre-push scan for credential-shaped strings.
rg -n "password=|dsn=" bin lib README.md docs t
rg -n "X-Content-Type-Options|nosniff|Content-Security-Policy|X-Frame-Options|Referrer-Policy|SameSite=Strict|HttpOnly" lib docs SECURITY.md
rg -n "Transient token URLs are disabled|_transient_url_tokens_allowed|verify_user|login_response|_session_cookie" lib/Developer/Dashboard/Web lib/Developer/Dashboard/Auth.pm
rg -n "DBI->connect|\\$dbh->prepare\\(\\$sql\\)|table_info|column_info" bin/d2 lib t
rg -n "_sanitize_redirect_target|Location|redirect" lib/Developer/Dashboard/Web lib t
rg -n "\\.\\./|rel2abs|dashboards/public|dashboards/ajax|skills/.+/dashboards" lib/Developer/Dashboard/Web lib t
rg -n "system\\(|exec\\(|open STDOUT|open STDERR|timeout_ms|alarm\\(" lib/Developer/Dashboard/ActionRunner.pm lib/Developer/Dashboard/CollectorRunner.pm lib/Developer/Dashboard/Web/Server.pm t
prove -lv t/08-web-update-coverage.t t/web_app_static_files.t t/17-web-server-ssl.t
```

**AI instructions:**

* Perform the required grep-based audit across `lib/`, `bin/`, `docs/`, and `t/`.
* Use the shipped tests as evidence for ASVS controls instead of treating the
  docs as self-proving.
* Fail immediately if raw SQL paths, missing auth gates, unsafe redirects,
  directory traversal, secret leaks, weak cookie/session handling, or unsafe
  command execution paths are introduced.

**Scoped exception - JSON::PP in JSON.pm (ticket 275):**

The t/47 gate checks the forbidden `JSON::PP` pattern over the repository
code body with one file excluded for that pattern only:
`lib/Developer/Dashboard/JSON.pm`. The reason is the salvage design:
JSON.pm's pure-Perl encoder is the deliberate retry behind the main
encoder - when the XS encoder refuses a value, the encode retries once
through the pure-Perl backend under identical settings. The exception
cannot widen: the gate pins JSON.pm to exactly its four known `JSON::PP`
lines (the module load, the two salvage call sites, and the comment
naming the boolean class), and every `JSON::PP` occurrence in the whole
code body must be one of those four, so a hit in any other file still
fails the gate. Every other forbidden pattern in the gate applies to
JSON.pm in full.

## 3. OWASP Top 10 2021 Cross-Check

**Tool:** manual threat mapping against the active change

**Execution:**

Map the change against the current OWASP Top 10 2021 categories and record any
applicable risk area:

* `A01` Broken Access Control
* `A02` Cryptographic Failures
* `A03` Injection
* `A04` Insecure Design
* `A05` Security Misconfiguration
* `A06` Vulnerable and Outdated Components
* `A07` Identification and Authentication Failures
* `A08` Software and Data Integrity Failures
* `A09` Security Logging and Monitoring Failures
* `A10` Server-Side Request Forgery

At minimum, every change that touches routes, auth, sessions, Ajax handlers,
static files, command execution, packaging, or workflows must explicitly
consider `A01`, `A03`, `A05`, `A07`, `A08`, and `A09`.

## 4. OpenSSF Best Practices

**Tool:** OpenSSF Best Practices badge program

**Execution:**

The Scorecard `CII-Best-Practices` check uses the badge state published by the OpenSSF Best Practices service for the repository URL.

**AI instructions:**

* Ensure `SECURITY.md` exists and contains a clear vulnerability disclosure policy.
* Keep project docs consistent with the badge requirements, but do not pretend the badge is satisfied until the repository is actually enrolled at `bestpractices.dev`.
* If the project is not yet registered with the OpenSSF Best Practices program, record that as an external follow-up instead of claiming the repo-side work is complete.

## Final Build Trigger

Proceed to `dzil build` only after the security gates above and the repository test and coverage gates are green.

## Integration Tips

* Automation: the AI agent can run these checks sequentially.
* Dist::Zilla integration: if checkout automation is needed later, wire a dedicated security script through `[Run::BeforeBuild]` in `dist.ini`.
* Badge program: register the project at `https://www.bestpractices.dev/` when you want Scorecard to move the `CII-Best-Practices` check above zero.
