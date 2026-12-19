# Wiki documentation inventory

Every documentation source in this repository, and where it stands
against the GitHub Wiki: covered by a named page, or excluded by name
with the reason. Nothing is omitted silently. This file is the coverage
record, not a wiki page; `script/sync-wiki` skips it by name.

The ruling behind the exclusions (17 Dec 2026): the wiki is
user and technical documentation, with one operator page. No ticket
history, no bug history, no internal process. The CI and maintainer
exclusion made earlier that day was reversed for operator reference:
Jenkins node setup, the coverage gate, release operation and the
repository scripts stand on Operator-Reference alone, checked against
the tree, with no live node state, address, account or credential.
Test machinery as such stays out, and a reader copies what a reference
lists, so a command the dispatch does not accept and a seam only a
test suite sets are not exhibited either. `t/1166-wiki-sync.t` pins
the boundary by page and by class.

## How the wiki is kept current

- Trigger: the documentation step of the workflow, in the same pass as
  the change that moved the documentation - never a later sweep. A
  merged change to POD, the help catalogue, a `docs/wiki/` template or
  `SECURITY.md` is not documented until the wiki has been regenerated
  from it.
- Owner: whoever lands the documentation change, in that same pass.
  Nobody edits the wiki by hand.
- Method: from a clean checkout whose HEAD is on `origin/master`, with
  the source history present, run `script/sync-wiki --out <wiki clone>`.
  A shallow checkout may lack the commits the templates'
  `verified-at` lines name, and the script dies on a hash it cannot
  find as a commit, so fetch the history first where the clone is
  shallow (`git fetch --unshallow`). Then commit and push the wiki
  clone. The script dies on a dirty tree, an unpublished HEAD, POD
  errors, leftover POD spans, a guide with no placement, a template
  with no `verified-at` line, and any broken page link, anchor or raw
  master file, so a failed run is fixed in the repository, not patched
  in the output. The output directory is guarded: the source tree or
  anything inside it is refused however the path is spelled, and a
  standing directory is cleaned only where it is empty, a wiki clone
  by its origin, or marked `.sync-wiki-output` by an earlier run, so
  the clean step can never replace Markdown that is not sync output.
- Read-back: after pushing, read the changed pages back from the wiki
  clone (and the rendered wiki where the change is visible), and check
  the footers against the commit each kind of page actually carries: a
  generated page's footer names the source commit just synced, while an
  authored page's footer keeps its own template's `verified-at` hash,
  which may predate that commit, so an authored page is compared with
  the `verified-at` line of its `docs/wiki/` template, never with the
  synced commit. The sidebar carries no footer; check it links every
  page instead. A sync is done on that evidence, not on the script
  having run.
- Authored templates: each `docs/wiki/*.md` template opens with
  `<!-- verified-at: HASH -->`, the commit a person last verified it
  against. Whoever changes the behaviour a template describes
  re-verifies the template in the documentation step and updates that
  line; the script never restamps it, so a stale template says so in
  its own footer.
- This inventory: a new documentation source gets a row here in the
  same pass that adds it, covered or excluded with a reason.

## Covered

| Source | Wiki page | How |
| --- | --- | --- |
| `lib/Developer/Dashboard.pm` POD | Manual, Installation, First-Run | Generated; Installation and First Run are extracts of its own sections |
| `lib/Developer/Dashboard/Guide/*.pod`, 14 of 15 | Access, Collectors, Docker, Embedding, EnvFiles, Errors, FAQ, Features, Namespacing, Pages, Prompt, Runtime, Skills, WebSocket | Generated, discovered from the directory; a guide with no placement in the script dies by name |
| `bin/d2` POD | CLI-Reference | Generated |
| `lib/Developer/Dashboard/CLI/Help.pm` | CLI-Commands | Generated from the help catalogue itself, switchboard forms checked against `bin/d2`; public commands only |
| `lib/**/*.pm` module POD | API-Reference | Indexed, not copied: every module, its NAME abstract, and a repository source link (the main module links to Manual); no per-module MetaCPAN link is emitted, the page prose only notes that MetaCPAN can lag. The POD beside the code stays the API reference |
| `docs/wiki/*.md` templates | Setup, All-Functionality, Dictionary, Architecture, Perl-Modules, Upgrading-and-Diagnostics, Configuration-Reference, Environment-Variables, File-Layout, Formats, HTTP-API, Prompt-Modes, Platform-Differences, What-Makes-It-Different, GoRoutine-in-Perl, WebSocket-on-GoRoutine, Native-C-and-XS, Operator-Reference | Authored, discovered from the directory, footer carries each template's own verified-at commit. Technical material with no repository POD yet; the POD should absorb it over time |
| `docs/readme-header.md` | Home | Generated, plus the documentation map the script builds |
| `SECURITY.md` | Security | Generated, the one security source |
| `CONTRIBUTING.pod` | Contributing | Generated |
| `lib/Developer/Dashboard/Guide/Maintainer.pod`, `share/jenkins/`, the installer test-node routes, `t/lib/Local/CoverageGate.pm` and its checker, `dist.ini`, `Makefile.PL`, `MANIFEST.SKIP`, `script/`, `bin/sync-readme-from-pod`, `integration/blank-env/` | Operator-Reference | Authored and tree-checked. The maintainer guide is linked, not generated verbatim: parts claim live machinery no definition in the tree proves and parts have gone stale, and the page names which is which. No Jenkinsfile, job definition or GitHub workflow stands in the tree, so no live roster is claimed |
| `docs/images/*.png`, `docs/assets/` | The pages that reference them | Raw master links, checked to exist in the source tree on every run |
| `LICENSE` | Linked from Home | Repository link, checked on every run |
| `README.md` | Manual and Home, by source | The README is itself generated from `lib/Developer/Dashboard.pm` POD and `docs/readme-header.md` by `bin/sync-readme-from-pod`, so the wiki generates from those sources directly rather than copying a copy |
| - | _Sidebar | Built from the same section structure as the Home map; no footer, because it links pages rather than stating their freshness |

Behaviour documented only in code or in helper POD (below) is covered
where a reader needs it: the authored templates and the guides carry
the user-facing behaviour of `share/private-cli/*`, `install.sh`,
`install.ps1`, `app.psgi`, `updates/*.pl` and the native helpers, and
the CLI-Commands supplements name the dispatched forms the catalogue
does not spell out, each pinned to a literal string in its source file.

## Excluded, by name

| Source | Why it stays out |
| --- | --- |
| `AGENTS.md` | Instructions to the team working in this repository, not product documentation |
| `docs/gate-map.md` | Internal workflow gates |
| `SECURITY_CHECKS.md` | Internal verification notes. The public policy is `SECURITY.md`; what a user needs of the runtime baseline is in Access and `d2 doctor` |
| `SECURITY.pod` | The release-visible copy of the same policy as `SECURITY.md`. One source in the wiki, never two policies to reconcile |
| `Changes` | Release history. It ships with the distribution and stands on MetaCPAN; the wiki describes the product as it is |
| `FIXED_BUGS.md` | Bug history, excluded by the 17 Dec 2026 ruling |
| `design/` | Design specs for work in progress, ticket-shaped and superseded by the shipped guides once built |
| `t/` POD, fixtures and the browser drivers, the coverage gate and platform selector excepted | Test documentation: what each pin holds and why. It describes the suite, not the product, and names tickets throughout. The gate an operator runs is on Operator-Reference |
| `integration/`, blank-environment run excepted | Host smoke machinery, not a standing proof roster; the blank-environment check is on Operator-Reference |
| `share/private-cli/*` POD | Helper implementation POD. The commands a user runs are documented in CLI-Commands from the catalogue; the helpers themselves are staged internals |
| `xlib/`, `native/` | XS and native helper sources; the behaviour is in the guides and the module POD the API index links |
| `docs/images/*-session.txt`, `docs/images/embed-demo.pl`, `docs/images/products.csv`, `script/draw-*.py` recipes | Screenshot and diagram sources. The images they produce are covered and the generators are named on Operator-Reference; the recipes stay in the repository |
| `cpan-audit-exclusions.txt` contents, `cpanfile`, the `*file` dependency lists, `.github/`, `.clusterfuzzlite/` | Configuration read where it lives; the operation around it, and `dist.ini`, `Makefile.PL` and `MANIFEST.SKIP`, are on Operator-Reference. `.github/` holds only a Dockerfile, no workflow |
| Test-only seams and the environment names a suite sets, internal addresses and host names, accounts and credentials | Never documentation. Banned on every page by `t/1166-wiki-sync.t`, the operator page included |
| `core-only`, `_exec` | Excluded by ruling, named here and on Operator-Reference so the exclusion is visible; their internals are documented nowhere on the wiki, and `_exec` stays off CLI-Commands by pin |
| `docs/wiki/INVENTORY.md` | This record |

Dead or undispatched command forms are excluded the same way, in the
script rather than here: a form the dispatch does not accept is omitted
from CLI-Commands with the reason in a script comment, and appears on
its own if it ever enters the help catalogue.
