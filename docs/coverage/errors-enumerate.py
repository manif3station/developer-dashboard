#!/usr/bin/env python3
"""Enumerate the error sites behind docs/coverage/errors.md.

Usage:
    python3 docs/coverage/errors-enumerate.py [TREE] [--list SCOPE]
    python3 docs/coverage/errors-enumerate.py --self-test

Counting rule, stated once and applied by the code below:

* One unit is one source site: a die, a warn or a direct print to
  standard error. A site counts wherever it stands in a statement,
  so "open ... or die", "close ... or die" and "print {*STDERR}"
  count exactly like a statement-initial die.
* Product Perl is lib/**/*.pm, app.psgi, bin/d2 and
  share/private-cli/*. Maintainer Perl is bin/sync-readme-from-pod,
  script/sync-wiki and the embedded Perl in script/cpan-audit-project.
* POD, __END__ and __DATA__ tails, non-Perl heredoc bodies and
  comments (full-line and trailing, outside quotes) are stripped
  first. A heredoc whose tag names Perl (PERL, PERL_EVAL,
  WATCHER_PERL) or is the BLOCK helper template is generated Perl
  that runs, so its body is scanned like the file around it, with
  an interpolating heredoc unescaped to the code it generates; the
  one match-only heredoc, the $legacy_block pattern in
  InternalCLI.pm that is searched for and replaced, never run, is
  excluded by name below. A keyword inside a quoted string on the
  same line (generated program text, a message about dying) is
  not a site; errors.md names the two generated standard-error
  prints separately rather than letting this script invent them.
* die, warn, croak (counted as die) and CORE:: forms count, in
  plain, parenthesised, q/qq, sprintf and //die shapes, and a
  standard-error print counts with or without a space before its
  braced handle. A site whose whole normalised text is one
  placeholder carries no fixed words and is non-literal.
* A literal site carries quoted text of its own. Its normalised text
  replaces interpolation, sprintf conversions and concatenated
  expressions (a join list, a parenthesised fallback such as
  ($v // "(unknown)"), a helper call) with <value>, and $! with
  <system error>. Distinct texts are distinct normalised texts.
* Sentinel sites are literal sites whose text is one internal
  __TOKEN__, with a carried message or not. Non-literal sites
  carry no quoted text of their own:
  a bare die, a re-die of $@ or an error variable, die $!, or text
  computed by a helper. They are counted, never dropped, and their
  words are counted at the site that owns them where one exists.
* User-visible, for the headline in errors.md, is every product site
  except sentinels. That is a reachability claim about the shape,
  not a proof that every site has been seen by a person: a caught
  die can still surface in a log, a JSON field or an API caller.

The script also counts the surfaces errors.md quotes beside the Perl:
literal error, message, detail and problem fields (quoted or
sprintf, in lib and in the rest of product Perl); WebSocket
refusal raising sites in lib (a client-side matcher raises nothing);
C and XS croak, ps1_die, ps1_die_errno and fprintf to standard
error, with the croak sentinel and the ps1 forwarding call named;
the bash standard-error sites in script/cpan-audit-project; and
the maintainer gate exit constants in t/lib.

This is a line-oriented scanner, not a Perl parser. Its known limits
are in errors.md. --self-test plants the shapes an earlier
enumerator missed and fails if any of them stops counting.
"""
import re
import sys
from collections import Counter
from pathlib import Path

KEYWORD = re.compile(
    r"(?<![\w$@%>&:|/-])(?:CORE::)?(die|warn|croak)\b(?!\s*=>|\s*:|\w|\|)"
    r"|(?<=//)(die|warn)\b"
    r"|\b(print|say|printf)(?:\s+(?:\{\*?STDERR\}|\$?STDERR\b)"
    r"|\s*\{\*?STDERR\})"
)

# Heredocs searched for, never run: (file name, variable) -> why.
MATCH_ONLY_HEREDOCS = {
    ("InternalCLI.pm", "legacy_block"):
        "the old helper text matched and replaced, not generated",
}


def strip_perl(text, name=""):
    out, pod, heredoc = [], False, None
    keep, interpolate = False, False
    for line in text.splitlines():
        if re.match(r"__(END|DATA)__", line) and not heredoc:
            break
        if heredoc:
            if re.match(rf"\s*{re.escape(heredoc)}\s*$", line):
                heredoc, keep = None, False
                out.append("")
            elif keep:
                body = (re.sub(r"\\([\\$@])", r"\1", line)
                        if interpolate else line)
                out.append("" if re.match(r"\s*#", body) else body)
            else:
                out.append("")
            continue
        if re.match(r"^=[a-z]", line):
            pod = True
        if pod:
            out.append("")
            if line.startswith("=cut"):
                pod = False
            continue
        m = re.search(r"<<~?\s*(['\"])?(\w+)(['\"])?", line)
        if m and (m.group(2).isupper() or m.group(1)):
            heredoc = m.group(2)
            var = re.search(r"\$(\w+)\s*=", line)
            keep = ("PERL" in heredoc or heredoc == "BLOCK") and (
                (Path(name).name, var.group(1) if var else "")
                not in MATCH_ONLY_HEREDOCS)
            interpolate = m.group(1) != "'"
        out.append("" if re.match(r"\s*#", line) else line)
    return out


def strip_comment(line):
    """Drop a trailing # comment standing outside quotes.

    $#array and an escaped hash are code, not a comment. A hash
    inside a regex or a q#..# string still truncates the line;
    errors.md names that limit.
    """
    i = 0
    while i < len(line):
        if line[i] in "'\"":
            i = scan_quoted(line, i)[1]
            continue
        if line[i] == "#" and (i == 0 or line[i - 1] not in "$\\"):
            return line[:i]
        i += 1
    return line


def scan_quoted(s, i):
    """Return (body, end) for the quoted string opening at s[i]."""
    q, j, buf = s[i], i + 1, ""
    while j < len(s):
        if s[j] == "\\" and j + 1 < len(s):
            buf += s[j:j + 2]
            j += 2
            continue
        if s[j] == q:
            break
        buf += s[j]
        j += 1
    return buf, min(j + 1, len(s))


def statement_end(s):
    i = 0
    while i < len(s):
        if s[i] in "'\"":
            i = scan_quoted(s, i)[1]
            continue
        if s[i] == ";":
            return i
        i += 1
    return None


def cut_condition(s):
    """Cut a trailing statement modifier at bracket depth zero."""
    i, depth = 0, 0
    while i < len(s):
        if s[i] in "'\"":
            i = scan_quoted(s, i)[1]
            continue
        if s[i] in "([{":
            depth += 1
        elif s[i] in ")]}":
            depth -= 1
        elif depth == 0 and i and re.match(
                r"\s+(if|unless|while|until|for|foreach)\b", s[i:]):
            return s[:i]
        i += 1
    return s


def normalise_literal(body, quote):
    t = body
    if quote == '"':
        t = re.sub(r"@\{\[[^\]]+\]\}", "<value>", t)
        t = re.sub(
            r"\$\{[^}]+\}|\$[A-Za-z_]\w*(?:(?:->)?[{[][^}\]]*[}\]])*"
            r"|\$\d+|\$\$|\$[!@]|\$#\w+|@[A-Za-z_]\w*",
            lambda m: "<system error>" if m.group(0) == "$!" else "<value>",
            t)
        t = (t.replace("\\n", " ").replace("\\t", " ")
              .replace('\\"', '"').replace("\\$", "$")
              .replace("\\@", "@").replace("\\\\", "\\"))
    else:
        t = t.replace("\\'", "'").replace("\\\\", "\\")
    return t


def template(stmt):
    """Normalised text of one statement, or None where it has none.

    Quoted literals at bracket depth zero are the words. Anything
    concatenated before, between or after them that is not a
    depth-zero literal - a join, a parenthesised fallback, a
    variable, a call - is one <value>, so a separator or a fallback
    word inside an expression never poses as fixed output and a
    dropped list never vanishes. A leading expression counts only
    where literal text follows it: a re-die of an error variable,
    with a newline glued on or not, stays non-literal.
    """
    s = cut_condition(stmt)
    # Drop the keyword and, for a standard-error print, the handle.
    s = re.sub(r"^\s*(?:CORE::)?(die|warn|croak)\b", "", s)
    s = re.sub(r"^\s*(print|say|printf)(?:\s+(?:\{\*?STDERR\}"
               r"|\$?STDERR\b)|\s*\{\*?STDERR\})", "", s)
    # die("..."), die sprintf("...", $x): the brackets are shape,
    # not an expression around the words.
    s = re.sub(r"^(\s*sprintf)\s*\(", r"\1 ", s)
    if s.strip().startswith("(") and s.strip().endswith(")") \
            and re.match(r"\s*\(\s*(['\"]|qq?\W|sprintf\b)", s):
        s = s.strip()[1:-1]
        s = re.sub(r"^(\s*sprintf)\s*\(", r"\1 ", s)
    sprintf_form = bool(re.match(r"\s*sprintf\b", s))
    parts, i, depth, seen, leading = [], 0, 0, False, None
    while i < len(s):
        c = s[i]
        if c == ',' and depth == 0 and seen and sprintf_form:
            break
        if depth == 0 and not seen and c in ".," \
                and not (c == "." and i and s[i - 1].isdigit()
                         and s[i + 1:i + 2].isdigit()):
            # An expression joined to the text that follows, by a dot
            # or as an earlier list item: die $failure . "..." and
            # print STDERR $error, "..." alike. The sprintf keyword
            # on its own is no expression.
            before = s[:i].strip()
            if sprintf_form:
                before = before[len("sprintf"):].strip()
            if any(ch.isalnum() or ch in "_$@%" for ch in before):
                leading = ("<system error>" if before == "$!"
                           else "<value>")
        qm = (re.match(r"(qq|q)([{\(\[<|/#!])", s[i:])
              if depth == 0 and (i == 0 or not (s[i - 1].isalnum()
                                                or s[i - 1] in "_$@%"))
              else None)
        if qm:
            opening = qm.group(2)
            closing = {"{": "}", "(": ")", "[": "]",
                       "<": ">"}.get(opening, opening)
            j, nest = i + len(qm.group(0)), 1
            while j < len(s) and nest:
                if s[j] == "\\":
                    j += 1
                elif s[j] == closing:
                    nest -= 1
                elif s[j] == opening and closing != opening:
                    nest += 1
                j += 1
            parts.append(normalise_literal(
                s[i + len(qm.group(0)):j - 1],
                '"' if qm.group(1) == "qq" else "'"))
            seen, i = True, j
            continue
        if c in "'\"" and depth == 0:
            body, i = scan_quoted(s, i)
            parts.append(normalise_literal(body, c))
            seen = True
            continue
        if c in "'\"":
            i = scan_quoted(s, i)[1]
            continue
        if c in "([{":
            if depth == 0 and seen and parts and parts[-1] != "<value>":
                # A bracketed expression joined to the text.
                if re.search(r"\.\s*$", s[:i]) or s[:i].rstrip().endswith(","):
                    parts.append("<value>")
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif depth == 0 and seen and re.match(
                r"\.(?!\s*[\'\"])", s[i:]) and not re.match(r"\.\s*\d", s[i:]):
            # Concatenated expression: one value, however it is built.
            rest = s[i + 1:].lstrip()
            if rest and not rest.startswith((")", "]", "}")):
                if not parts or parts[-1] not in ("<value>", "<system error>"):
                    parts.append("<system error>" if rest.startswith("$!")
                                 and not re.match(r"\$!\w", rest) else "<value>")
            i += 1
            # Skip the expression up to the next depth-zero literal
            # joined by a dot, or the end.
            while i < len(s):
                if s[i] in "'\"" and depth == 0:
                    break
                if s[i] in "'\"":
                    i = scan_quoted(s, i)[1]
                    continue
                if s[i] in "([{":
                    depth += 1
                elif s[i] in ")]}":
                    if depth == 0:
                        break
                    depth -= 1
                i += 1
            continue
        i += 1
    if not seen:
        return None
    if leading and "".join(parts).strip():
        parts.insert(0, leading)
    out = re.sub(r"\s+", " ", "".join(parts)).strip()
    out = re.sub(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?[sdfoqxXlui]",
                 "<value>", out)
    # One placeholder alone is no fixed text: die "$message\n" is
    # a relay, however it is quoted.
    return None if out in ("", "<value>", "<system error>") else out


def sites_in_lines(lines, name):
    lines = [strip_comment(l) for l in lines]
    found = []
    for i, line in enumerate(lines):
        for m in KEYWORD.finditer(line):
            before = line[:m.start()]
            # A keyword inside a quoted string is text, not a site.
            if before.count("'") % 2 or before.count('"') % 2:
                continue
            kind = m.group(1) or m.group(2) or "stderr"
            kind = "die" if kind == "croak" else kind
            stmt, j = line[m.start():], i
            while statement_end(stmt) is None and j + 1 < len(lines) \
                    and j - i < 14:
                j += 1
                stmt += " " + lines[j].strip()
            end = statement_end(stmt)
            stmt = stmt[:end] if end is not None else stmt
            stmt = re.sub(r"\s+", " ", stmt).strip()
            found.append({"file": name, "line": i + 1, "kind": kind,
                          "stmt": stmt, "msg": template(stmt)})
    return found


def perl_sites(tree, files):
    found = []
    for f in files:
        if not f.is_file():
            continue
        lines = strip_perl(f.read_text(errors="replace"), f.name)
        found += sites_in_lines(lines, str(f.relative_to(tree)))
    return found


def classify(site):
    if site["msg"] and re.fullmatch(
            r"__[A-Z0-9_]+__(?:\s*<value>)?", site["msg"]):
        return "sentinel"
    if site["msg"]:
        return "literal"
    return "non-literal"


def field_sites(tree, files):
    found = []
    for f in files:
        if not f.is_file():
            continue
        lines = strip_perl(f.read_text(errors="replace"), f.name)
        for i, line in enumerate(lines):
            m = re.search(r"(?<![\w])(error|message|detail|problem)"
                          r"\s*=>\s*(?=[\"']|sprintf\b|qq?\W)", line)
            if m:
                found.append((str(f.relative_to(tree)), i + 1, m.group(1)))
    return found


def is_native_definition(line, start):
    """True where the match at start is defined or declared, not called.

    A definition or declaration carries a return type and nothing
    else before the name - "static void ps1_die(...) {" - where a
    call stands after a statement start, a condition or an operator.
    """
    before = line[:start]
    return bool(before.strip()) and bool(re.fullmatch(
        r"\s*(?:(?:static|extern|inline)\s+)*"
        r"(?:void|int|char|long|short|unsigned|signed|size_t|bool"
        r"|double|float|struct\s+\w+|enum\s+\w+)[\w\s*]*", before))


def native_counts(tree):
    counts = Counter()
    for folder in ("xlib", "native"):
        for f in sorted((tree / folder).iterdir()):
            if not f.is_file():
                continue
            incomment, prev = False, ""
            for line in f.read_text(errors="replace").splitlines():
                s = line
                if incomment:
                    if "*/" in s:
                        s = s.split("*/", 1)[1]
                        incomment = False
                    else:
                        continue
                s = re.sub(r"/\*.*?\*/", "", s)
                if "/*" in s:
                    s = s.split("/*")[0]
                    incomment = True
                if re.match(r"\s*(//|#)", s):
                    continue
                for kind, pat in (
                        ("ps1_die_errno", r"\bps1_die_errno\s*\("),
                        ("ps1_die", r"\bps1_die\s*\("),
                        ("croak", r"\bcroak\s*\("),
                        ("fprintf-stderr", r"\bfprintf\s*\(\s*stderr\b")):
                    m = re.search(pat, s)
                    if m and not is_native_definition(s, m.start()):
                        counts[kind] += 1
                        if kind == "croak" and re.search(
                                r'"__[A-Z0-9_]+__"', s):
                            counts["croak-sentinel"] += 1
                        if kind == "ps1_die" and re.search(
                                r"\bps1_die_errno\s*\([^)]*\)\s*\{", prev):
                            counts["ps1_die-forwarding"] += 1
                        break
                prev = s
    return counts


def main():
    args = [a for a in sys.argv[1:] if a != "--self-test"]
    if "--self-test" in sys.argv:
        return self_test()
    listing = None
    if "--list" in args:
        at = args.index("--list")
        if at + 1 >= len(args) or args[at + 1] not in ("product",
                                                       "maintainer"):
            print("error: --list requires a scope argument "
                  "(product or maintainer)", file=sys.stderr)
            return 1
        listing = args[at + 1]
        args = args[:at] + args[at + 2:]
    tree = Path(args[0]) if args else Path(__file__).resolve().parents[2]
    product_files = (sorted((tree / "lib").rglob("*.pm"))
                     + [tree / "app.psgi", tree / "bin/d2"]
                     + [p for p in sorted((tree / "share/private-cli")
                                          .iterdir()) if p.is_file()])
    maintainer_files = [tree / "bin/sync-readme-from-pod",
                        tree / "script/cpan-audit-project",
                        tree / "script/sync-wiki"]
    scopes = {"product": perl_sites(tree, product_files),
              "maintainer": perl_sites(tree, maintainer_files)}
    if listing:
        for s in scopes[listing]:
            print(f"{s['file']}:{s['line']} {s['kind']} "
                  f"{classify(s)} {s['msg'] or s['stmt']}")
        return 0
    for name, sites in scopes.items():
        kinds = Counter(s["kind"] for s in sites)
        classes = Counter(classify(s) for s in sites)
        texts = {s["msg"] for s in sites
                 if s["msg"] and classify(s) == "literal"}
        print(f"{name}: {len(sites)} sites "
              f"(die {kinds['die']}, warn {kinds['warn']}, "
              f"stderr {kinds['stderr']}); "
              f"literal {classes['literal']}, "
              f"sentinel {classes['sentinel']}, "
              f"non-literal {classes['non-literal']}; "
              f"{len(texts)} distinct normalised literal texts")
        for kind in ("die", "warn", "stderr"):
            sub = [s for s in sites if s["kind"] == kind]
            if sub:
                c = Counter(classify(s) for s in sub)
                print(f"  {kind}: {len(sub)} sites, literal "
                      f"{c['literal']}, sentinel {c['sentinel']}, "
                      f"non-literal {c['non-literal']}")
    fields = field_sites(tree, product_files)
    for label, sub in (("in lib", [f for f in fields
                                   if f[0].startswith("lib/")]),
                       ("outside lib", [f for f in fields
                                        if not f[0].startswith("lib/")])):
        print(f"literal fields {label}: {len(sub)} "
              f"({', '.join(f'{k} {v}' for k, v in sorted(Counter(f[2] for f in sub).items()))})"
              + (": " + ", ".join(f"{f[0]}:{f[1]}" for f in sub)
                 if label == "outside lib" else ""))
    audit = (tree / "script/cpan-audit-project").read_text(
        errors="replace").splitlines()
    bash = [i for i, l in enumerate(audit, 1)
            if ">&2" in l and not re.match(r"\s*#", l)]
    print(f"cpan-audit-project bash standard-error sites: {len(bash)} "
          f"(lines {', '.join(str(i) for i in bash)})")
    ws = (tree / "lib/Developer/Dashboard/WebSocket.pm").read_text(
        errors="replace")
    ws = "\n".join(strip_perl(ws))
    for phrase in ("Subscription refused", "Send refused"):
        print(f"{phrase} raising sites in WebSocket.pm: "
              f"{len(re.findall(re.escape(phrase) + r':', ws))}")
    print("native: " + ", ".join(
        f"{k} {v}" for k, v in sorted(native_counts(tree).items())))
    for f in sorted((tree / "t/lib").rglob("*.pm")):
        for i, line in enumerate(f.read_text(errors="replace")
                                 .splitlines(), 1):
            m = re.search(r"\b(EXIT_\w+)\s*=>\s*(\d+)", line)
            if m:
                print(f"gate exit {f.relative_to(tree)}:{i} "
                      f"{m.group(1)} {m.group(2)}")
    return 0


def self_test():
    planted = [
        "open my $fh, '<', $path or die \"Unable to read $path: $!\";",
        "close $fh or die \"Unable to close $path: $!\";",
        "print {*STDERR} \"'$name' was not found locally.\\n\";",
        "die \"carries Markdown (\" . join( ', ', @files ) . \") here\\n\" if @files;",
        "die \"loaded version \" . ( $v // \"(unknown)\" ) . \" is older\\n\";",
        "die \"leftover span: $1\\n\";",
        "die \"broken links:\\n  \" . join( \"\\n  \", @broken ) . \"\\n\" if @broken;",
        "die '__DD_STOP__';",
        "die $@;",
        "my $text = 'die \"not a site\"';",
        "# die \"a comment\";",
        "warn \"plain warning\\n\";",
        "die $failure . \"The previous pages stand as they were.\\n\";",
        "die $usage->{error} . \"\\n\" if $usage->{error};",
        "print STDERR $error, \" and the run stops\\n\";",
    ]
    sites = sites_in_lines(
        ["" if re.match(r"\s*#", l) else l for l in planted], "planted")
    msgs = [s["msg"] for s in sites]
    checks = [
        (len(sites) == 13, f"13 planted sites, got {len(sites)}"),
        ("Unable to read <value>: <system error>" in msgs, "open or die"),
        ("Unable to close <value>: <system error>" in msgs, "close or die"),
        (any(s["kind"] == "stderr" for s in sites), "print {*STDERR}"),
        ("carries Markdown (<value>) here" in msgs, "join is a value"),
        ("loaded version <value> is older" in msgs, "fallback is a value"),
        ("leftover span: <value>" in msgs, "$1 is a value"),
        ("broken links: <value>" in msgs, "the list is not dropped"),
        (sum(classify(s) == "sentinel" for s in sites) == 1, "sentinel"),
        (sum(classify(s) == "non-literal" for s in sites) == 2,
         "re-dies stay non-literal, newline glued on or not"),
        ("<value>The previous pages stand as they were." in msgs,
         "a leading concatenated value is kept"),
        ("<value> and the run stops" in msgs,
         "a leading list item is kept"),
        (is_native_definition("static void ps1_die(const char *fmt, ...) {", 12),
         "a native definition is not a site"),
        (not is_native_definition('    ps1_die("Unable to %s", what);', 4),
         "a native call is a site"),
        (not is_native_definition("        if (!raw) ps1_die_errno(\"read\", f);", 19),
         "a guarded native call is a site"),
    ]
    shapes = {
        'die("paren text");': "paren text",
        "die qq{qq $x text};": "qq <value> text",
        "die q{q text};": "q text",
        'die sprintf("fmt %s", $x);': "fmt <value>",
        'die sprintf "bare %s", $x;': "bare <value>",
        'croak "croak text";': "croak text",
        'CORE::die "core text";': "core text",
        'my $y = $x//die "slash text";': "slash text",
        'print{*STDERR} "nospace\\n";': "nospace",
        'die "hash # inside";': "hash # inside",
    }
    for code, want in shapes.items():
        got = sites_in_lines([code], "planted")
        checks.append((len(got) == 1 and got[0]["msg"] == want,
                       f"shape {code}"))
    checks += [
        (sites_in_lines(['foo(); # die "comment"'], "p") == [],
         "a trailing-comment die is no site"),
        (len(sites_in_lines(['die "real"; # die "trailing"'], "p")) == 1,
         "only the real die before a comment counts"),
        (classify(sites_in_lines(['die "$message\\n";'], "p")[0])
         == "non-literal", "a bare placeholder is non-literal"),
    ]
    generated = sites_in_lines(strip_perl(
        "my $p = <<\"PERL\";\n"
        "die \"no input\" if !defined \\$input;\n"
        "die \"__DD_STOP__\\\\n\" . \\$message;\n"
        "PERL\n"
        "my $h = <<'HTML';\n"
        "perl.replace(/\\b(die)\\b/, f);\n"
        "HTML\n", "PageRuntime.pm"), "planted")
    legacy = sites_in_lines(strip_perl(
        "my $legacy_block = <<'BLOCK';\n"
        "die \"old text\";\nBLOCK\n", "InternalCLI.pm"), "planted")
    checks += [
        ([g["msg"] for g in generated]
         == ["no input", "__DD_STOP__ <value>"],
         "generated Perl heredoc dies count, HTML does not"),
        (classify(generated[1]) == "sentinel" if len(generated) > 1
         else False, "a sentinel carrying a message is a sentinel"),
        (legacy == [], "the match-only legacy heredoc is excluded"),
    ]
    failed = [name for ok, name in checks if not ok]
    for ok, name in checks:
        print(("ok" if ok else "FAIL") + f" - {name}")
    if failed:
        print("sites:", sites, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
