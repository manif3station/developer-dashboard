<!-- verified-at: 5ce23b0f2fcf8aaf55d17a8405dd276113192dcc -->
<!-- partial pass at master 7ef67dbab30035a5a73d90f3f4f1f64bd7666dae: the legacy Latin-1/CP1252 page name check in the doctor section only; the page stamp above stands, because the rest of this page was not re-verified in that pass. -->
# Upgrading and Diagnostics

## Upgrading

```sh
d2 upgrade --dry-run
d2 upgrade
```

`d2 upgrade` is the explicit self-upgrade path, and it reuses the established
bootstrap rather than carrying installer logic of its own. It downloads the
canonical HTTPS installer for your platform - `install.sh` on Linux and
macOS, `install.ps1` on Windows - validates that the response has the
expected Developer Dashboard installer shape, writes it to a private
temporary file, and executes it as an argument list, never by interpolating
remote content through a command string. Where the installer runs and
exits, its exit code is the command's; an installer killed by a signal
reports 128 plus that signal, an installer that cannot be started dies
naming that, and everything before the installer - the download, its
bounds, the shape check, a missing PowerShell - dies in the upgrade
command itself, so not every failure code here is the installer's.

`--dry-run` prints the platform, the installer URL and the command that
would run, without downloading or executing anything. Run that first if you
want to see exactly what an upgrade will fetch.

The download is HTTPS only, bounded in size, and refused if it is empty,
oversized, or not the expected installer for the platform. On Windows it
needs `pwsh` or `powershell` on PATH and says so plainly if neither is there.

What an upgrade installs follows the installer rules in
[Installation](Installation): unless `DD_INSTALL_CPAN_TARGET` names another
target, the streamed form clones the current GitHub `master` head at install
time, which is not pinned to the installer copy that ran. To land on a
particular checkout or tarball, name it in `DD_INSTALL_CPAN_TARGET`
(on Windows that is required even when `install.ps1` is run from the
checkout itself, because the default is a fresh `master` clone; on
Unix `install.sh` from a checkout installs that checkout), or
install from CPAN:

```sh
cpanm --no-wget --notest Developer::Dashboard
```

Your runtime survives it. Re-running `d2 init` keeps an existing
`config/config.json` in the home layer intact - `~/.developer-dashboard/`,
or `~/.d2/` where only that name stands - preserves user-owned
saved pages, and refreshes only dashboard-managed helpers under that layer's
`cli/dd/` - comparing content first and skipping files
that already match. User commands and hook directories in its
`cli/` and child layers are never overwritten or
deleted by init. When helper staging reruns during an upgrade, dashboard-owned
older flat helper files are removed so the command and shell bootstrap
converge on the current helper generation instead of silently reusing stale
wrappers.

Skills upgrade separately: bare `d2 skills install` reinstalls every source
in the home root `ddfile` as an update batch with a before and after version
table, and says `No update.` when nothing changed version. That batch
writes the home skills root only and lists explicit installs only, so a
project-layer copy stays stale, and can shadow the updated home copy
because lookup checks the deepest layer first, until `d2 skills install
<source>` is run again from inside that layer; `--ddfile` manifest
installs are updated by re-running `--ddfile` where the manifest stands.
See [Skills](Skills).

`d2 update` is a different command: it runs your own user-provided update
command, `./.developer-dashboard/cli/update` in the current project first,
otherwise the home runtime fallback, after any sorted hook files. It does not
upgrade the product. See [Runtime](Runtime).

## Uninstalling and manual removal

There is no product uninstall command. That is a gap in the product, not
a design feature: `d2` has no uninstall, remove or purge action for
itself, and nothing in the installers reverses what they wrote. The
manual procedure below is verified against `install.sh`, `install.ps1`,
the distribution build and the runtime path code, so each step names a
thing those actually create. Read the "left behind" list before starting:
some of it is your data, and some of it is shared with other software and
should usually stay.

What does exist in the product:

- `d2 skills uninstall <repo-name>` removes one skill, and drops any exact
  source lines for it from the home root `ddfile` while leaving comments and
  unrelated entries untouched. `d2 skills disable <repo-name>` toggles a
  skill off without deleting its isolated runtime tree.
- `d2 stop` stops the web service, its WebSocket companion, the managed
  collector loops and, on macOS, the system-menu worker. It acts on the
  runtime layer the current directory resolves to: collector loops are
  recorded per layer, so a stop run from home leaves the loops a project
  layer started still running, and step 1 below stops each layer in turn.
  It signals only proven identity - never a title, port or pid file number
  alone - so an unrecorded, tokenless or neighbouring process is warned by
  name and left standing, and a survivor keeps its record rather than the
  stop reporting clean over it. Stop a foreground serve on an unrecorded,
  unconfigured port where you started it.

There is no service to deregister on any platform. Neither installer nor
any command writes a launch agent, a systemd or other service unit, a
Windows service or a scheduled task, so nothing restarts the dashboard at
login or boot, and removal has no service step. If you wired `d2 serve`
into your own service manager, that unit is yours and only you know where
it stands.

### 1. Stop everything, and keep what you want

```sh
d2 stop
```

Before that first stop, check two variables, in your shell and in any
service unit or startup file of your own that starts the dashboard.

`DEVELOPER_DASHBOARD_RUNTIME_LAYERS` first. The page runtime sets it for
handler children, so an ordinary shell usually has it unset, but where
yours carries it, write its entries down: one directory per line, taken
exactly as written and put before the home and ancestor layers a command
discovers, so an entry can name a layer outside every project tree you are
about to search. Those entries join the list below, to be stopped, backed
up and removed with the rest. `printf '%s\n' "$DEVELOPER_DASHBOARD_RUNTIME_LAYERS"`
shows it on Linux and macOS, `$env:DEVELOPER_DASHBOARD_RUNTIME_LAYERS` in
PowerShell. Write every entry down as an absolute path before you change
directory anywhere. Entries get no home expansion, and a relative entry
resolves against the working directory of the process that ran with it -
the service unit's working directory, or the directory you ran the command
from - not against wherever you happen to read it now. Resolve it against
that original directory; the same relative value used from two directories
named two different layers, so record both. A relative spelling carried
home and used there can name a different directory altogether, and the
check in step 4 cannot tell you it is the wrong layer if both are layers.

`DEVELOPER_DASHBOARD_STATE_ROOT` second. Where it is set it moves the base
the hashed per-layer state roots live under, and a stop reads the web
record and the collector loops from the base its own environment names:
stopped with a different value from the one its collectors started with,
or with none where they had one, a layer's stop searches a different base
and can leave those collectors running. Record
each value you have used, and which runtime it was for, as an absolute path
too - a leading home reference is expanded in this one, but any other
relative value resolves against the original working directory, exactly as
above. Unset is a case of its own, the default base. Every stop below
carries the value that layer's processes started with, set to that absolute
path or unset where they started unset; where a layer may have run under
more than one, or you are unsure, repeat its stop once per recorded value
and once unset. In the Unix form below that means adding
`DEVELOPER_DASHBOARD_STATE_ROOT='/absolute/state/base'` before `d2 stop`,
or `unset DEVELOPER_DASHBOARD_STATE_ROOT` first; in PowerShell, setting
`$env:DEVELOPER_DASHBOARD_STATE_ROOT` first, or
`Remove-Item Env:DEVELOPER_DASHBOARD_STATE_ROOT` where it was set.

Listing a layer in `DEVELOPER_DASHBOARD_RUNTIME_LAYERS` does not stop it.
Environment entries go first in the chain, the home layers and any ancestor
layers are appended after them, duplicates removed, the layer a command
acts on is the last one standing, and collector discovery reads only that
selected layer's hashed state root. A stop from home therefore does not
select a recorded layer in, say, `/srv/work/project` merely because the
variable names it. Stop each recorded entry you actually used as a layer,
other than the home names themselves, deliberately and one at a time.
Standing in its own project directory is enough only where discovery
selects it there - a `.developer-dashboard/` or `.d2/` under your home
directory or inside a git checkout, meaning a `.git` directory at or above
it, so a linked worktree or submodule does not count; a layer outside
both, or one under any other name, is not discovered from its own
directory either. The form that
does not depend on discovery at all is a chain naming both home names
first, so the home layers the registry appends are duplicates of entries
already there, and the layer to stop last, run from home so no ancestor
layer is appended after it:

```sh
cd ~
DEVELOPER_DASHBOARD_RUNTIME_LAYERS="$(printf '%s\n%s\n%s' \
  "$HOME/.d2" "$HOME/.developer-dashboard" \
  '/absolute/path/to/layer')" d2 stop
```

```powershell
$runtimeHome = if ($env:HOME) { $env:HOME }
    elseif ($env:USERPROFILE) { $env:USERPROFILE }
    else { Join-Path $env:HOMEDRIVE $env:HOMEPATH }
Set-Location $runtimeHome
$env:DEVELOPER_DASHBOARD_RUNTIME_LAYERS = "$runtimeHome\.d2`n$runtimeHome\.developer-dashboard`nC:\absolute\path\to\layer"
d2 stop
Remove-Item Env:DEVELOPER_DASHBOARD_RUNTIME_LAYERS
```

The PowerShell form does not use `$HOME`, deliberately. PowerShell's
`$HOME` is its own user profile directory, while the dashboard resolves
its home from `HOME` first, then `USERPROFILE`, then `HOMEDRIVE` with
`HOMEPATH` - the order the snippet repeats. Where `HOME` names a
different directory, a chain built from `$HOME` names neither home
layer the registry appends, so the registry's own home runtime lands
after the layer to stop and that layer is no longer the last one
standing, leaving its collectors running. That resolved directory is
also the home every stop and home-runtime path below means on Windows;
only the default install root in step 3 stays under PowerShell's
`$HOME`, which is where the installer put it.

Substitute the absolute path you recorded, and carry that layer's
state-root value as above. Entries are not checked for existence, so this
also reaches the hashed state of a layer whose directory has since gone.

Then clear `DEVELOPER_DASHBOARD_RUNTIME_LAYERS` for every stop that follows
(`unset DEVELOPER_DASHBOARD_RUNTIME_LAYERS`, or in PowerShell, where it was
set, `Remove-Item Env:DEVELOPER_DASHBOARD_RUNTIME_LAYERS`) and run the
home `d2 stop` from home, with the home runtime's state-root value.
Clearing it is not optional tidiness: a chain naming a directory you have
since moved aside still carries that stale path, and a stop can resolve to
the path that is no longer there instead of the layer in front of you.

Then, before deleting anything, find every project layer - nothing keeps a
list of them, so search your project trees for `.developer-dashboard/` and
`.d2/` now, while the dashboard is still there to show you where they
stand - and run `d2 stop` again from each such project's own directory,
with that project's state-root value. The collector loops a layer started
are recorded in that layer's own hashed state root, so only a stop that
resolves to that layer sees them; a plain `d2 stop` from home does not stop
them, and loops left running would keep running after steps 3 and 4 delete
the installed program and their state. A project outside your home
directory and outside a git checkout is not discovered from its own
directory, as above: stop a layer like that, and any layer you are in doubt
about, with the chain form above and that layer last instead.

One directory can hold two layers. Where `.developer-dashboard/` and
`.d2/` both stand in the same project - or both in your home directory -
the long name is the root a command there resolves to, so that stop sees
only its loops; a collector started while only `.d2/` existed is recorded
under `.d2/`'s own hashed state root and is not found. Stop that second
layer separately, before deleting anything: move `.developer-dashboard/`
aside under another name, run `d2 stop` from that same directory with
`DEVELOPER_DASHBOARD_RUNTIME_LAYERS` still cleared, so it resolves to
`.d2/` rather than to a stale long-name entry an inherited chain
carried, and with that layer's state-root value, then move
`.developer-dashboard/` back. Where discovery does not select that
directory at all, as above, moving anything aside changes nothing: use
the chain form with the `.d2/` path last, which names it outright. A
directory holding only `.d2/` needs no such step where discovery selects
it - it is already the root its stop resolves to.

Close any `d2 workspace` tmux sessions too; they are ordinary tmux
sessions on your tmux server and survive `d2 stop`. Then copy the home
runtime somewhere safe - `~/.developer-dashboard/`, and `~/.d2/` where
that stands, it being the home runtime itself where the long name never
did and a second home layer where both do - if there is any chance you want
your saved pages, config, skills, helper accounts or certificates back,
and do the same for any project layer whose data you want: each project's
`.developer-dashboard/` and `.d2/` can hold project-specific
configuration, pages and installed skills, and a repo-local
`.developer-dashboard.json` is configuration too; do the same for any
environment-supplied entry you wrote down that is none of those.
Step 4 deletes those layers as well as the home runtime, which is why
the search above comes first: a layer the search missed is a layer neither stopped nor backed
up. Deleting any of those trees deletes that data, and no step below
can undo it.

### 2. Remove the shell integration first

Do this before deleting the program, or every new shell tries to run a
`d2` that is gone.

Linux and macOS: the installer added lines, each once, to one startup
file - `~/.bashrc`, `~/.zshrc` or `~/.profile`, as [Setup](Setup)
describes - and, for bash, one marked bridge block in `~/.profile`.
Remove, by hand, in whichever of those files they stand:

- the bootstrap line `eval "$(~/perl5/bin/d2 shell <shell>)"` (the path is
  the installed `d2` as the installer found it, the shell name is yours);
- the bridge block in `~/.profile` marked `developer-dashboard-bashrc-bridge`,
  unless you want `~/.profile` to keep sourcing `~/.bashrc` anyway;
- only where nothing else uses them: the `local::lib` line for `~/perl5`,
  a perlbrew install's `PERLBREW_HOME` and `PATH` lines, and on macOS the
  Homebrew `openssl@3` build lines (`CPPFLAGS`, `LDFLAGS`,
  `OPENSSL_PREFIX`, `PKG_CONFIG_PATH`). Those are general Perl and build
  settings, not dashboard-only, and other Perl work on the machine may
  depend on them.

A CPAN or `make install` install configured no shell integration, so
there is only what you added yourself. Open a new shell and confirm it
starts cleanly before going on.

Windows: remove the whole marked block from the current user's PowerShell
profile (`$PROFILE.CurrentUserCurrentHost`, or the file
`DD_INSTALL_PROFILE_PATH` named at install time), from
`# >>> Developer Dashboard bootstrap >>>` to
`# <<< Developer Dashboard bootstrap <<<` inclusive. Before removing
it, note the first path in its `$ddPerlRuntimePaths` list: that is the
directory of the `perl.exe` the installer itself ran, which step 3
needs by full path. That block is the
only profile edit; it also put the install root's `bin`, the Strawberry
Perl directories and any portable Node directory on `PATH` for each
session, so no persistent `PATH` entry was written for the dashboard
itself. A manual install may have the smaller cache loader from
[Setup](Setup) instead; remove that. The current user's execution policy
is not put back: where the installer set it to `RemoteSigned` it stays
`RemoteSigned` until you change it, with
`Set-ExecutionPolicy -Scope CurrentUser` and the policy you want.

### 3. Remove the installed distribution

The installers install into a user-local Perl tree, `~/perl5` by default
on every platform (`DD_INSTALL_ROOT` can name another on Windows; the
Unix installer always uses `~/perl5`), so the distribution and
its CPAN dependencies sit there beside anything else you installed into
the same tree. Do not delete `~/perl5` wholesale unless the dashboard is
the only thing that ever used it.

Its own uninstall removes the files the distribution's packlist names,
but name the install root and the `cpanm` itself outright. Step 2 took
the `local::lib` setup and the profile block away, so a bare `cpanm`
either is not found at all or, where Perl's site directories are
writable, searches the site tree instead of `~/perl5`, reports the
distribution absent and leaves it installed. `--local-lib-contained` with the root aims the uninstall at the same tree
whatever the shell environment now says. It is not quite what both
installers installed with: the Windows installer installs the dashboard
contained, while on Unix only the bootstrap (`local::lib`,
`App::cpanminus`, `File::ShareDir::Install`) is contained and the
dashboard itself is installed by a plain `cpanm --notest` into the
local::lib environment the bootstrap activated. The tree is the same on
an ordinary install, which is why the uninstall below works; where that
environment pointed somewhere else, the packlist is where it pointed, not
necessarily in `~/perl5`.

Linux and macOS, where the installer put `App::cpanminus` into the
root beside everything else:

```sh
~/perl5/bin/cpanm --local-lib-contained ~/perl5 --uninstall -f Developer::Dashboard
```

Windows, where the installer saved `cpanm` as an extensionless script
in the root's `bin` and always ran it through the Perl it had selected
itself, so it was never a command Windows could find by name. Run it
through that same `perl.exe`, by full path - the directory noted from
the profile block in step 2, Strawberry Perl's `perl\bin` on an
ordinary install, and the Perl you installed with yourself where
there was no such block - never a bare `perl`: after step 2 another Perl can
be first on `PATH`, and where its architecture differs `cpanm` misses
the installed packlist, reports the distribution absent and leaves it
installed.

```powershell
$installerPerl = 'C:\Strawberry\perl\bin\perl.exe'  # the perl.exe noted in step 2
& $installerPerl "$HOME\perl5\bin\cpanm" --local-lib-contained "$HOME\perl5" --uninstall -f Developer::Dashboard
```

Substitute the root `DD_INSTALL_ROOT` named at install time where one
was. An install into
another Perl's tree is uninstalled with that Perl's `cpanm` and no
`--local-lib-contained`, or with that tree named the same way.

That removes the `Developer::Dashboard` modules, the compiled XS bundle,
the shared assets (the staged-helper sources among them), the manual
pages and the `d2` command (`~/perl5/bin/d2`, `d2.bat` on Windows). It
removes none of the CPAN dependencies installed alongside, and nothing in
your runtime. Where `cpanm` or the packlist is gone, the same files by
hand are `bin/d2` (and `d2.bat`), `lib/perl5/Developer/Dashboard.pm` and
`lib/perl5/Developer/Dashboard/`, the architecture tree's
`auto/Developer/Dashboard/` (the XS bundle), and
`lib/perl5/auto/share/dist/Developer-Dashboard/`, all under the install
root. A CPAN or `make install` install into another Perl's tree is the
same set under that tree, and `make install` also staged private helpers
into `~/.developer-dashboard/cli/`, which step 4 covers.

Installer leftovers inside the install root, safe to remove once nothing
uses them: on Windows `bin/cpanm`, the `bin/make.cmd` shim that delegates
to Strawberry's GNU make, and `nodejs/` where the portable Node ZIP
fallback was used; on Linux `bootstrap-cache/` and the `perlbrew/` tree
with its built Perl, where the host Perl was too old. The temporary
checkouts (`developer-dashboard-install.*` under the temp directory on
Unix, `developer-dashboard-install` and `developer-dashboard-bootstrap`
on Windows) are not cleaned up by the installers and can be deleted.

### 4. Remove the runtime and state, if you mean it

- `~/.developer-dashboard/` and `~/.d2/`, whichever of them stand - the
  home runtime entire, `.d2/` being that runtime where the long name
  never existed and a second home layer, with config and saved data of
  its own, where both do: config, saved
  pages, your own commands and hooks, the staged helpers under `cli/dd/`,
  installed skills and the `ddfile` registry, helper account records,
  API key digests, `certs/` with the self-signed certificate and its
  private key, the PowerShell cache files under `cache/`, logs, and the
  runtime-local Perl modules `d2 cpan` installed. The macOS menu helper
  needs no separate step: `system_menu_helper` is built into the
  architecture tree's `auto/Developer/Dashboard/`, beside the XS bundle
  step 3 removed, and runs as a worker process, with no application
  bundle, login item or helper installed elsewhere; its lock file,
  `~/.developer-dashboard-system-menu.lock` beside the runtime (or a
  `.developer-dashboard-system-menu-<uid>.lock` in the temp directory
  where no passwd home stood), can be deleted once the menu is stopped.
- Every project layer: each `.developer-dashboard/` and `.d2/` you created
  in a project, and any repo-local `.developer-dashboard.json`. Nothing
  keeps a list of them, and the dashboard never scans for them: a command
  takes any `DEVELOPER_DASHBOARD_RUNTIME_LAYERS` entries first, then the
  home layers, then the layers of the current directory and its
  ancestors, up to your home directory or, outside it, the project root,
  so a layer nowhere above where you stand is one it never sees unless
  that variable named it. Only you know where they all are. Search your
  project trees and check the entries you wrote down in step 1 rather
  than assuming, using the absolute paths you recorded there and never a
  relative spelling re-read from wherever you now stand: delete each
  such entry that still stands and is not
  already covered above, having first looked inside it and confirmed it
  is a dashboard runtime layer - entries are taken exactly as written,
  with no check on the name, so a mistyped entry can point at a directory
  that is not the dashboard's to delete. Remove the variable's setting
  itself from any startup file or service unit where you put it.
- Hashed state under the temp tree:
  `<tmp>/<user>/developer-dashboard/state/`, one hashed root per runtime
  layer, holding collector and indicator state, sessions and the macOS
  menu heartbeat. `DEVELOPER_DASHBOARD_STATE_ROOT` moves that base where
  it is set, so every absolute base you recorded in step 1 stands beside
  the default one, each with its own hashed roots, and a base outside the
  temp tree is cleared by no temp cleanup. Do not delete a recorded base
  whole on the variable's say-so: the value is taken as written, with no
  check that the dashboard created the directory, so it can name a
  directory that already stood and holds files that are not the
  dashboard's, and deleting it entire deletes those too. Look inside
  each base, the default one included, and remove only the confirmed
  dashboard roots in it. A root is a directory named with 32 hexadecimal
  characters, the hash of its runtime layer's path identity, holding a
  `runtime.json` that names that layer as `runtime_root` and
  `developer-dashboard` as `app_name`, with any `collectors/`,
  `indicators/` or `sessions/` state it has. A directory of that shape
  with no readable `runtime.json` is judged on its contents, not its name alone,
  and anything else in the base stays. The base directory itself goes
  only where that look shows it held nothing but those roots and was the
  dashboard's to remove. Then remove the variable's setting itself from
  any startup file or service unit where you put it.
- Docker: images, containers and volumes your Compose stacks and skill
  dockerfiles created belong to Docker, not to this product, and nothing
  here removes them. `docker compose down` in each stack, and your usual
  image pruning, are yours to run.

### 5. What is left behind, deliberately or otherwise

After all of the above, these still stand, because they are shared,
system-level, or nobody recorded them:

- System packages the installer installed: the apt, apk, dnf or Homebrew
  manifest in [Setup](Setup) - a compiler toolchain, git, Node.js, tmux,
  OpenSSL and expat development libraries and the rest - and Homebrew
  itself where the macOS installer bootstrapped it. Remove them with the
  system package manager only where nothing else uses them.
- On Windows, Git, Strawberry Perl and Node.js LTS where winget or the
  official-installer fallback installed them, with whatever `PATH`
  entries those installers wrote, and the current user's `RemoteSigned`
  execution policy.
- The CPAN dependencies in `~/perl5`, `local::lib` and `App::cpanminus`
  among them, and a perlbrew Perl where one was built, unless you removed
  the tree whole.
- Your own additions: a service unit or login script calling `d2 serve`,
  a certificate you trusted in an operating system or browser trust
  store (the product never installs one there, so only a hand-added trust
  can stand), browser cookies for the dashboard origin, shell history,
  any project layer your search missed, and any
  environment-supplied layer you never wrote down.
- Skills' own side effects: system packages, Node or Python dependencies
  and Docker images a skill's manifests installed while it was being
  installed. Uninstalling a skill removes its directory, not those.

Verify the removal the plain way: a new shell starts without error,
`d2` is not found, nothing listens on the web or WebSocket ports you used
(7890 and 7531 by default), and `~/.developer-dashboard` and `~/.d2`
are both gone, as is every environment-supplied entry you meant to
remove.

## Diagnostics: d2 doctor

```sh
d2 doctor
d2 doctor --fix
```

`d2 doctor` audits the current home runtime and any older dashboard roots
still in your home directory, and reports every root it checked as a
structured document - a clean run reads `"ok" : 1` with an issue count of
zero. The field is a number, 1 or 0, not a JSON boolean, which matters to
anything parsing it strictly.
It checks that directories are owner-only, that files are readable only by
the owner unless they are meant to stay owner-executable, and that staged
dashboard-managed helpers under the home layer's `cli/dd/` (the long or
short home name, as above) still match
the currently shipped helper assets.

`--fix` repairs what the audit found: it applies the expected 0700 and 0600
policy where needed, restages drifted helpers through the managed helper path
when the installed assets are current, and also repairs dashboard-managed
shell bootstrap lines previously appended after the non-interactive
`return` guard in `~/.bashrc`. There is no operating system, distribution
or shell check on that repair: any host carrying a `~/.bashrc` with that
guard and those lines after it gets the finding, Debian-family or not.
The comment in the code names Debian-family bash as where it was met; the
code does not test for it.

Three more checks ride in the same report. Where an SSL certificate stands,
the doctor reports it expired as a failure, near expiry inside
`web.ssl_warn_days` (30 days by default) as a warning, and a certificate
`openssl` itself refuses as its own unknown. Two edges are defects, named
so a clean report is not read as more than it is: where `openssl` succeeds
but the end date will not parse, the check returns nothing at all, which
reads as clean; and the day count is truncated toward zero, so a
certificate that expired under 24 hours ago reports that it expires in 0
days, as a warning, not a failure. No certificate at all raises nothing,
and `--fix` does not regenerate one, since generation belongs to a web
start.
And hooks on the doctor command itself are read back: a hook result carrying
a non-zero exit code is counted in `hook_failures` and makes the run not ok,
which is how a site-specific check joins the audit without the doctor knowing
about your site.

The third is saved pages whose file names are not valid UTF-8 - a page
written years ago under a Latin-1 or CP1252 name, which the report calls
invisible in listing until rescued. Inside the product the doctor is the
one explicit rescue - renaming the file yourself outside the product was
always open to you - and listing or opening a page never renames one
silently. A plain audit names the pages of that kind it finds as
`legacy-page-name` issues and renames nothing; `--fix` needs no audit
before it and renames a rescuable page, cold, in that same run, to the
UTF-8 spelling of its CP1252 reading, normalised to NFC. CP1252, never
Latin-1, so the quotes and the euro sign in bytes `0x80` to `0x9F` survive
as themselves rather than as controls. A name that is already valid UTF-8
stands, mojibake included: the doctor does not guess that a readable name
was meant to be something else.

The walk covers the dashboards roots the page store reads - the bookmarks
root where `DEVELOPER_DASHBOARD_BOOKMARKS` sets one, every layered root's
`dashboards/` otherwise - nested files included. A root that is itself a
symlink to a directory is walked, since only the entries inside a walk are
judged for that; it does not walk the static `public/` tree at a root, a
staging home marked as one (or whose marker stands but cannot be opened),
or any symlinked entry. Judgement is by location alone: any regular file
standing in the walked tree is judged, whatever its extension or content,
and nothing else is. A directory the walk cannot open is passed over in
silence, its pages neither named nor rescued and no issue raised for the
silence, so a clean report covers the directories that opened, never the
whole tree by promise. The check returns nothing at all where Perl reports
Windows or macOS: that is a bare platform gate on `$^O`, with no filesystem
test behind it and no finding about what the filesystem under it could in
fact hold, so no issue is raised there either way.

Nothing standing is ever clobbered. The refusals judged before any rename
are each named in the report with the file untouched: a standing UTF-8
entry that already holds the rescued name after NFC normalisation - an
NFD twin included - is a collision, refused with both untouched; so are a
byte CP1252 does not define, a UTF-8 basename over the 255 byte component
limit (the basename alone, not the whole target path), a target the page
id rules reject, a legacy-encoded directory component above the page - an
ASCII page under one is named too, where its directory opened - and a
relative path carrying a backslash, which listing reads as a separator.
The whitespace half of the page id rules judges the whole relative id, not
each component: the id is trimmed at its two ends alone and a rescue must
come back spelled exactly as it went in, so whitespace leading or trailing
the whole id is refused, while a space at an inner component edge - a
nested page whose own name starts with one - stands and can be rescued.
Controls and rejected structure in the target are refused the same way.
Those pre-rename refusals carry no `rescued_name`; a page that can be
rescued carries the name it would get, in an audit as well as under
`--fix`, so you can read the rename before allowing it - where you choose
to audit first, which the code never requires.

The rename itself is a hard link plus an unlink, so it cannot clobber
anything that appeared after the check, and the inode, mode and content
bytes are the same file throughout. If the filesystem refuses the link,
the file stands untouched and the report says so, `rescued_name` still
standing beside that refusal. One ending is not untouched, and no
every-refusal promise covers it: if the new name links but the legacy
spelling will not unlink, both spellings hold the one file, `fixed` stays
0, and the report says that plainly rather than claiming a clean rescue.
A rescued page still appears in that run's report, with `fixed` 1, so a
`--fix` run that rescued something does not read `"ok" : 1`. Running the
audit again earns the clean word where that re-run finds no issue and no
hook failure - the same fix may also have repaired a helper or shell
startup line, so the rescued page need not have been the only issue:
any standing issue, refusal or hook failure on the re-run keeps `ok` at 0, and a directory that still will not open is still
silent either way. The page name in the report is escaped ASCII, and
printable ASCII does not all stand: a backslash is escaped as `\x5C` with
the controls, DEL and every byte over ASCII, each spelled as a backslash-x
escape, so the very name refused for its backslash is reported without a
literal one. A path whose bytes are not UTF-8 is escaped the same way, so
the report can always carry the very names it must name.

Run the plain audit first, read it, then `--fix` - advice, not a gate:
`--fix` on its own renames what it can rescue in that run.

## The housekeeper on demand

```sh
d2 housekeeper --dry-run
d2 housekeeper
```

The built-in collector can be run by hand. One run clears stale hashed state
roots and dashboard temp files past their minimum age, rotates collector log
transcripts by their configured lines or window, and sweeps expired helper
sessions, and it reports what it scanned and what it removed. `--dry-run`
reports exactly what a real run would scan, remove and rotate, and changes
nothing - read that first where the state tree holds something you are unsure
about. An aged state root nobody can attribute - no runtime metadata, a
corrupt or unreadable record, one recording no runtime root, or one recording
no absolute runtime root - a bare name, blank space, a number or a relative
path, never judged against the collector directory - is never
deleted unconditionally: it is held whole and named in the report under
`held`, path and reason, as is a root whose recorded layer storage cannot
judge. On Windows a root-relative or drive-relative recorded root is held
too, never judged against the collector drive. No stage loses the report:
a fault in any one leaves the removals done named, the fault named beside
them, and `ok` false. Only a layer confirmed absent is stale, so judging an orphan the
report names is yours. The web log is not rotated by it, or by anything else in the product:
collector transcripts have a retention policy, the web log simply grows, and
trimming it is yours.

## The rest of the diagnostic surface

| Command or surface | What it tells you |
| --- | --- |
| `d2 version` | What is installed. |
| `d2 serve logs`, `d2 log web` | The web-service log. `-t` prefixes UTC timestamps, `--tail N` or `-n N` limits the start, `-f` follows. |
| `d2 log`, `d2 logs`, `d2 log all` | Web log plus collector logs combined (`all` is the default scope spelled out, adding and narrowing nothing), same flags: `d2 logs -f -t --tail 50`. `--tail=0` prints no lines; negative or non-integer counts are rejected with usage. |
| `d2 collector list` | Every collector, its schedule as the runner resolves it, and the running loop's uptime. A collector with no running loop shows no uptime figure. |
| `d2 collector status <name>` | One collector, including watchdog metadata: `watchdog_restart_count`, `watchdog_last_unexpected_stop_at`, `watchdog_last_restart_at` and `watchdog_attention_required`, so repeated crashes are visible instead of looking like silent disappearance. |
| `d2 collector log [name]` | One transcript where a name is given, and every collector transcript joined where none is - not a list of known streams. A configured collector that has not run yet prints an explicit no-log message, not blank output. |
| `d2 collector output <name>`, `d2 collector inspect <name>`, `d2 collector job <name>` | The latest output record, combined collector diagnostics, and the job definition. |
| `d2 indicator list` | Indicator state as the prompt and page strip read it. |
| `d2 config show` | The effective configuration. |
| `d2 housekeeper --dry-run` | What a cleanup would scan, remove and rotate, changing nothing. |
| `d2 skills list`, `d2 skills usage <repo-name>` | Installed skills, enabled or disabled, with command, page, docker, collector and indicator counts; `-o json` for the structured form. |
| `GET` or `POST /system/status` | The status payload behind the page chrome, as JSON. See [HTTP and API Routes](HTTP-API). |
| `ws:cmd@d2.ws.status` | The stream server on itself: uptime, live subscriptions and receivers, and one row per identity with owner, activity, producer state, pid, CPU and memory, refreshed every 2 seconds. See [WebSocket](WebSocket). |
| `system-menu-poll-heartbeat-<pid>.json` | macOS only: the menu worker's diagnostic record in the runtime state root, overwritten each refresh cycle with the outcome, cycle count, stamp and pid. A menu that stops moving names itself here - with the honest limit that `advanced` proves the refresh computation returned, not that the cycle reached the menu. |
| `Developer::Dashboard::EnvAudit` | A Perl API, not a command - no `d2 env` ships in a default installation. `->key('FOO')` says where one dashboard-loaded environment key came from; `->keys` is the full inventory. |
| `d2 which <cmd>` | Prints the resolved command file and every hook in execution order. `d2 which --edit <cmd>` is not that inspection with an extra: it opens the resolved file through `open-file` instead and prints no command or hook list. The target is required either way - a bare `d2 which` prints usage - and may also be `<skill>.<cmd>` or `<skill>.<sub-skill>.<cmd>`. |

Reading the failures:

- **A collector marked `attention_required`** is one of three things, and
  the recorded error says which. The job lookup itself died, so there was
  nothing to restart; stopping a stalled loop failed, so the old loop may
  still stand; or the restart budget inside the watchdog window ran out,
  a budget that counts stalled-but-alive recycles as well as deaths. Only
  the last is anything like a crash loop, and even that one may be a
  collector that keeps stalling. Read `watchdog_last_error` before
  diagnosing it.
- **A start refused, naming port holders** (POSIX) means the port is held by
  processes outside the serve just spawned - usually a previous serve's
  survivors. It will not report success on their answers. See [Runtime](Runtime).
- **`d2 ps1` dying on load** means the compiled extension cannot be loaded:
  a broken install, not a degraded one. There is no Perl fallback by design.
  See [Prompt and ps1 Modes](Prompt-Modes).
- **A 401 with no login page** means no helper user exists yet; a 403 with an
  empty body on a state-changing request, or a refused cross-site GET, is
  the cross-site defence working. See [Access](Access) and [FAQ](FAQ).
- **A `runtime-error` block on a page** is a CODE block that died, what a
  block wrote to STDERR, or any Template Toolkit failure in `HTML:` or a
  shared nav fragment - syntax, a missing include, a method or eval that
  died inside the template - shown instead of leaking raw source, on a
  request that still answers 200. The error text is Template Toolkit's
  own. A dying block stops the blocks after it; a failed template leaves
  that body empty.

The messages themselves - the counted error and warning classes verbatim, the known but uncounted returned and variable-built texts named as such, the HTTP error
responses, and the exit codes a script can rely on, including the cases
where 0 is not success - are in [Errors, Warnings and Exit Codes](Errors).
This page is the diagnostic commands; that page is what they say. [FAQ](FAQ)
covers the common cases in question form.
