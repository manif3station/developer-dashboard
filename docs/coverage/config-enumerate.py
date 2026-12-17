#!/usr/bin/env python3
"""Mechanical check behind docs/coverage/config-env.md (issue 588).

Usage:
    python3 docs/coverage/config-enumerate.py [TREE]
    python3 docs/coverage/config-enumerate.py [TREE] --check
    python3 docs/coverage/config-enumerate.py [TREE] --candidates
    python3 docs/coverage/config-enumerate.py --self-test

What is mechanical here, and what is not, stated plainly because
the difference is the whole value of the script.

Mechanical, re-derived from source on every run:

* Strict environment accesses. A name read, tested, assigned or
  deleted as $ENV{NAME} or a quoted $ENV{'NAME'} in Perl,
  getenv("NAME") or setenv("NAME", ...) in C, or $env:NAME in
  PowerShell, in lib/, bin/, share/, xlib/, native/, script/,
  integration/, .github/, app.psgi, install.sh, install.ps1 and
  Makefile.PL. POD, __END__ tails and full-line comments are
  stripped first, so a POD example (GREETING in GoRoutine.pm)
  never counts. Heredoc bodies are NOT stripped: generated
  bootstraps and child programs in them set real names.
* The namespaced spelling sweep: every DD_* and
  DEVELOPER_DASHBOARD_* spelling in that scope, minus C macros
  (a name a #define introduces is a constant, not environment).
  This catches names that only ever stand in a child-environment
  hash, a qw list, a shell installer or a container -e flag,
  where no strict access exists.
* Candidate config keys: literal hash accesses ({key},
  ->{key}, {'key'}) in the modules that read authored input,
  named in CONFIG_MODULES below.
* Candidate shell names: $NAME, ${NAME}, export NAME= and
  line-initial NAME= in the installers and integration scripts.
* The denominator itself: the numbered lists in config-env.md
  are parsed, their counts checked against the numbers their
  headings state, the six supported classes summed, and every
  listed name searched for as a spelling in the source scope.

Hand-adjudicated, and never claimed as derived:

* Position and class. A hash access does not say what its
  receiver is: {body} stands for a page, a layout, a code block,
  an HTTP response and a test fixture alike, and no line scanner
  can tell authored config from state, API arguments or PSGI.
  Which positions exist, which are supported, injection,
  boundary or inert, and the per-position counting in
  config-env.md are read from the loaders by a person. The
  candidate list is the sweep that person adjudicates; it is
  printed with --candidates, not folded into any total.
* Environment class. A strict access proves a name is touched,
  not whether it is a supported setting, internal, a test seam
  or CI, and not read versus set in every shape (a hash entry
  handed to a child is a set no $ENV pattern sees). Shell locals
  are indistinguishable from exported names by spelling, so
  shell candidates are likewise a sweep, not a list.
* Patterns. <name>, <target>, CODE<n>, DEVELOPER_DASHBOARD_PATH_
  <NAME> and the like have no literal spelling; PATTERN_TOKENS
  names the literal token whose presence evidences each one, and
  that table is hand-written. Spelling evidence for a common
  word (id, body, test) is weak by construction: it catches a
  name that has vanished or was invented, it does not prove the
  position.

--check fails when a heading count stops matching its list, the
supported classes stop summing to the stated total, a listed
name has no spelling in source, or a strict environment name or
namespaced spelling stands in source and in no list or named
exclusion in config-env.md. That last failure is the point: a
new environment name cannot land silently.
"""
import re
import sys
from pathlib import Path

SCOPE_DIRS = ["lib", "bin", "share", "xlib", "native", "script",
              "integration", ".github"]
SCOPE_FILES = ["app.psgi", "install.sh", "install.ps1", "Makefile.PL"]
SKIP_SUFFIX = {".md", ".pod", ".png", ".jpg", ".gif", ".ico", ".json"}

CONFIG_MODULES = [
    "Config.pm", "DockerCompose.pm", "Housekeeper.pm", "Collector.pm",
    "CollectorRunner.pm", "IndicatorStore.pm", "PageDocument.pm",
    "PageResolver.pm", "SkillDispatcher.pm", "SkillManager.pm",
    "EnvLoader.pm", "EnvInclude.pm", "PathRegistry.pm",
    "FileRegistry.pm", "ActionRunner.pm", "SystemMenu.pm",
    "RuntimeManager.pm", "Auth.pm",
]

STRICT = [
    re.compile(r"\$ENV\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}"),
    re.compile(r"""\$ENV\{\s*['"]([A-Za-z_][A-Za-z0-9_() ]*)['"]\s*\}"""),
    re.compile(r"""\b(?:getenv|setenv|unsetenv)\(\s*"([A-Za-z_][A-Za-z0-9_]*)\""""),
    re.compile(r"\$env:([A-Za-z_][A-Za-z0-9_]*)"),
]
NAMESPACED = re.compile(r"\b((?:DD|DEVELOPER_DASHBOARD)_[A-Z0-9_]+)\b")
DEFINE = re.compile(r"^\s*#\s*define\s+([A-Za-z_][A-Za-z0-9_]*)", re.M)
HASH_KEY = re.compile(
    r"(?:->|\$[\w:]+|\]|\})\s*\{\s*'?([a-z_][a-z0-9_]*)'?\s*\}"
    r"|\{\s*'([a-z_][a-z0-9_]*)'\s*\}")
SHELL = [
    re.compile(r"\$\{?([A-Z_][A-Z0-9_]*)\}?"),
    re.compile(r"^\s*(?:export\s+)?([A-Z_][A-Z0-9_]*)=", re.M),
]

# Listed units with no literal spelling of their own, and the
# literal token that evidences the pattern. Hand-written, above.
PATTERN_TOKENS = {
    "api:<client-name>": "api.json",
    "routes-flat:/<custom-path>": "routes.json",
    "routes-flat:version": "routes.json",
    "routes-typed:version": "routes.json",
    "compose:services": "services",
    "compose:services.<name>": "services",
    "#include<skill.path[.*]>": "include",
    "env->include": "include",
    "page:CODE<n>": "CODE",
    "DEVELOPER_DASHBOARD_PATH_<NAME>": "DEVELOPER_DASHBOARD_PATH_",
    "DEVELOPER_DASHBOARD_FILE_<NAME>": "DEVELOPER_DASHBOARD_FILE_",
    "<skill-name>_DDDC": "_DDDC",
    "VERSION(container)": "VERSION",
    "USERNAME(container)": "USERNAME",
    "PASSWORD(container)": "PASSWORD",
}


def strip(text):
    out, pod = [], False
    for line in text.splitlines():
        if re.match(r"__(?:END|DATA)__\s*$", line):
            break
        if re.match(r"=[a-z]", line):
            pod = True
        if pod:
            if line.startswith("=cut"):
                pod = False
            continue
        if not re.match(r"[ \t]*#", line) or re.match(r"[ \t]*#\s*define\b", line):
            out.append(line)
    return "\n".join(out)


def source_files(tree):
    out = []
    for d in SCOPE_DIRS:
        for f in sorted((tree / d).rglob("*")):
            if f.is_file() and f.suffix not in SKIP_SUFFIX:
                out.append(f)
    out += [tree / f for f in SCOPE_FILES if (tree / f).is_file()]
    return out


def scan(tree):
    corpus, strict, namespaced, macros = {}, {}, {}, set()
    for f in source_files(tree):
        rel = str(f.relative_to(tree))
        text = strip(f.read_text(errors="ignore"))
        corpus[rel] = text
        macros.update(DEFINE.findall(text))
        for pat in STRICT:
            for m in pat.finditer(text):
                strict.setdefault(m.group(1), set()).add(rel)
        for m in NAMESPACED.finditer(text):
            namespaced.setdefault(m.group(1), set()).add(rel)
    for name in macros:
        namespaced.pop(name, None)
    return corpus, strict, namespaced, macros


def parse_lists(doc):
    """(heading, stated count or None, [units]) per numbered list."""
    out = []
    for sec in re.split(r"\n## ", doc):
        heading = sec.splitlines()[0].strip() if sec.splitlines() else ""
        units = re.findall(r"^\d+\. `([^`]+)`", sec, re.M)
        if not units:
            continue
        m = re.search(r",\s*(\d+)(?:\s|,|$)", heading)
        out.append((heading, int(m.group(1)) if m else None, units))
    return out


def token_of(unit):
    if unit in PATTERN_TOKENS:
        return PATTERN_TOKENS[unit]
    unit = unit.split(" in ")[0]
    # Terminal name: after the last dot or colon, brackets off.
    tail = re.split(r"[.:]", unit)[-1]
    tail = tail.replace("[]", "")
    if tail.startswith("<") or not tail:
        # A named-map pattern: its parent key is the literal.
        parts = [p for p in re.split(r"[.:]", unit)
                 if p and not p.startswith("<")]
        tail = parts[-1].replace("[]", "") if parts else unit
    return tail


# Windows environment names are case insensitive; the integration
# scripts spell PATH as $env:Path. One variable, not two.
ALIASES = {"Path": "PATH"}


def evidenced(token, words, corpus_text):
    return token in words or token in corpus_text


def main(argv):
    if "--self-test" in argv:
        return self_test()
    args = [a for a in argv if not a.startswith("--")]
    tree = Path(args[0]) if args else Path(".")
    corpus, strict, namespaced, macros = scan(tree)
    corpus_text = "\n".join(corpus.values())
    words = set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", corpus_text))
    doc = (tree / "docs/coverage/config-env.md").read_text()
    lists = parse_lists(doc)
    problems = []

    supported = lists[:6]
    total = sum(len(u) for _, _, u in supported)
    m = re.search(r"Supported config total \| (\d+)", doc)
    stated = int(m.group(1)) if m else None
    print(f"- Source files scanned: {len(corpus)}")
    for heading, count, units in lists:
        flag = ""
        if count is not None and count != len(units):
            flag = f"  MISMATCH heading says {count}"
            problems.append(f"{heading}: {len(units)} listed, {count} stated")
        print(f"- {heading}: {len(units)}{flag}")
    print(f"- Supported config, six classes summed: {total} "
          f"(file states {stated})")
    if total != stated:
        problems.append(f"supported total {total} != stated {stated}")
    dup = [u for u in {x for _, _, us in supported for x in us}
           if sum(us.count(u) for _, _, us in supported) > 1]
    if dup:
        problems.append(f"unit listed twice in supported classes: {dup}")
    print(f"- Duplicate supported positions: {dup or 'none'}")

    missing = []
    for heading, _, units in lists:
        for u in units:
            if not evidenced(token_of(u), words, corpus_text):
                missing.append(u)
    print(f"- Listed names with no spelling in source: "
          f"{missing or 'none'}")
    problems += [f"listed but absent from source: {u}" for u in missing]

    # A name is accounted for when config-env.md spells it at all:
    # a list, a named exclusion or the boundary. Class is by hand.
    unlisted_strict = sorted(n for n in strict if ALIASES.get(n, n) not in doc)
    unlisted_ns = sorted(n for n in namespaced if n not in doc)
    print(f"- Strict environment accesses: {len(strict)} names; "
          f"unaccounted: {unlisted_strict or 'none'}")
    ns_macros = sorted(m for m in macros if m.startswith(("DD_", "DEVELOPER_DASHBOARD_")))
    print(f"- Namespaced DD_/DEVELOPER_DASHBOARD_ spellings: "
          f"{len(namespaced)}, C macros out {ns_macros}; "
          f"unaccounted: {unlisted_ns or 'none'}")
    for n in unlisted_strict:
        problems.append(f"strict env {n} in {sorted(strict[n])} unlisted")
    for n in unlisted_ns:
        problems.append(f"namespaced {n} in {sorted(namespaced[n])} unlisted")

    keys = {}
    for rel, text in corpus.items():
        if Path(rel).name in CONFIG_MODULES:
            for mm in HASH_KEY.finditer(text):
                keys.setdefault(mm.group(1) or mm.group(2), set()).add(rel)
    listed_tails = {token_of(u) for _, _, us in lists for u in us}
    key_candidates = sorted(set(keys) - listed_tails)
    shell = {}
    for rel, text in corpus.items():
        if rel.endswith((".sh", ".ps1")) or rel.startswith("integration/"):
            for pat in SHELL:
                for mm in pat.finditer(text):
                    shell.setdefault(mm.group(1), set()).add(rel)
    shell_candidates = sorted(n for n in shell if n not in doc)
    print(f"- Candidate hash keys in the config-reading modules: "
          f"{len(keys)}, of which {len(key_candidates)} are no listed "
          f"terminal name (state, API arguments, PSGI and locals "
          f"included; adjudicated by hand, --candidates)")
    print(f"- Candidate shell names in installers and integration: "
          f"{len(shell)}, of which {len(shell_candidates)} stand in no "
          f"list (locals included; adjudicated by hand, --candidates)")
    if "--candidates" in argv:
        print("\nHash-key candidates, no listed terminal name:")
        for k in key_candidates:
            print(f"  {k}  {', '.join(sorted(keys[k]))}")
        print("\nShell candidates, in no list:")
        for n in shell_candidates:
            print(f"  {n}  {', '.join(sorted(shell[n]))}")
    if problems:
        print("\nProblems:")
        for p in problems:
            print(f"  - {p}")
        return 1 if "--check" in argv else 0
    print("\nNo problems: counts reproduce, every listed name is "
          "spelled in source, and no strict or namespaced "
          "environment name is unaccounted for.")
    return 0


def self_test():
    # Planted shapes: strict reads in three languages, a POD example
    # that must not count, a C macro, a child-hash-only name, and
    # pattern tokens.
    perl = strip("my $a = $ENV{DD_PLANTED};\n"
                 "delete $ENV{'ProgramFiles(x86)'};\n"
                 "env => { DEVELOPER_DASHBOARD_CHILD_ONLY => 1 },\n"
                 "=pod\n\n$ENV{GREETING_EXAMPLE}\n\n=cut\n"
                 "# $ENV{COMMENTED_OUT}\n")
    names = {m.group(1) for p in STRICT for m in p.finditer(perl)}
    assert names == {"DD_PLANTED", "ProgramFiles(x86)"}, names
    assert "DEVELOPER_DASHBOARD_CHILD_ONLY" in NAMESPACED.findall(perl)
    c = '#define DD_MAX_THINGS 4\nx = getenv("DD_NATIVE");\n'
    assert DEFINE.findall(c) == ["DD_MAX_THINGS"]
    assert {m.group(1) for p in STRICT for m in p.finditer(c)} == {"DD_NATIVE"}
    assert {m.group(1) for p in STRICT
            for m in p.finditer("$env:DD_PS = 1")} == {"DD_PS"}
    assert token_of("docker.services.<name>") == "services"
    assert token_of("collectors[].rotation.lines") == "lines"
    assert token_of("page:TITLE") == "TITLE"
    assert token_of("page:CODE<n>") == "CODE"
    lists = parse_lists("# t\n\n## Core, 2\n\n1. `a`\n2. `b.c`\n")
    assert lists == [("Core, 2", 2, ["a", "b.c"])], lists
    print("self-test ok")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
