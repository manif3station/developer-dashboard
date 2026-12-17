# Developer Dashboard

<p align="center">
  <img src="docs/assets/banner.png" alt="Developer Dashboard — a home for day-to-day development" width="100%">
</p>

<p align="center">
  <a href="https://metacpan.org/pod/Developer::Dashboard"><img src="https://img.shields.io/cpan/v/Developer-Dashboard.svg" alt="CPAN version"></a>
  <img src="https://img.shields.io/badge/Perl-5.40.0%2B-2e6ea6?logo=perl&amp;logoColor=white" alt="Perl 5.40.0 and later">
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Windows-1f2933" alt="macOS, Linux and Windows">
  <a href="LICENSE"><img src="https://img.shields.io/badge/Licence-MIT-green.svg" alt="MIT licence"></a>
</p>

Developer Dashboard brings the everyday tools of local development into one place. Its browser interface, shell commands, prompt status, and scheduled checks share the same saved pages, settings, and runtime data.

## Choose a starting point

| Goal | Start here |
| --- | --- |
| Install it | [Installation](#installation) |
| Open it for the first time | [First Run](#first-run) |
| Save pages, links and actions | [Working With Pages](https://metacpan.org/pod/Developer::Dashboard::Guide::Pages) |
| Run scheduled checks in the prompt and browser | [Working With Collectors](https://metacpan.org/pod/Developer::Dashboard::Guide::Collectors) |
| Manage containers | [Docker Compose](https://metacpan.org/pod/Developer::Dashboard::Guide::Docker) |
| Add reusable commands and integrations | [Skills System](https://metacpan.org/pod/Developer::Dashboard::Guide::Skills) |
| Contribute | [Maintainer Guide](lib/Developer/Dashboard/Guide/Maintainer.pod) |

## Quick start

Bootstrap a blank Alpine, Debian, Ubuntu, Fedora or macOS machine with the streamed installer. The streamed form is the primary route; running `./install.sh` from a checkout or an extracted tarball also works, and by default the installer then uses that checkout. The streamed form needs `curl` already present; where it is not, install it first with the system package manager (on Alpine, `apk add curl` as root, or `sudo apk add curl` where `sudo` is already available):

```sh
curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh
```

On Windows PowerShell the streamed form is the primary route. Running the script from a checkout also works, but by default it does not install that checkout: unless `DD_INSTALL_CPAN_TARGET` names another target, `install.ps1` clones the current GitHub `master` head into a temporary checkout and installs that, streamed or from a checkout alike. Set `DD_INSTALL_CPAN_TARGET` to a tree first to install that tree.

```powershell
irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex
powershell -ExecutionPolicy Bypass -File .\install.ps1   # from a checkout; still clones master by default
```

```sh
cpanm --no-wget --notest Developer::Dashboard   # from CPAN
```

```sh
d2 init
d2 serve      # starts the web interface
```

## What's inside

- **Browser pages** for links, notes, forms, and reusable actions.
- **Command line tools** for opening files, navigating to project paths, querying structured data, managing pages, and running repeatable tasks.
- **Collectors and prompt status** for scheduled checks whose latest results can appear in the browser and shell prompt.
- **Project configuration** for path aliases, command extensions, API settings, and Docker Compose overlays, with project settings layered over shared settings.
- **Skills and integrations** for reusable commands, pages, and runtime extensions, including workspace-aware conversations through supported AI command line tools.
- **Cross-platform use** with installers and runtime support for macOS, Linux, and Windows.

## Repository map

```
bin/         the d2 command line entry point and the README sync script
lib/         Developer::Dashboard modules, including the guides under Guide/
script/      maintainer helpers, such as the diagram and audit scripts
share/       private CLI helpers and browser assets
xlib/        the XS and C sources for the native bundle
native/      native system menu helpers
t/           test suite, with a coverage gate
docs/        the README header, authored wiki templates (wiki/), coverage
             denominators and their enumerators (coverage/), the gate map,
             images and assets
app.psgi     PSGI entry point for the web stack
install.sh   Unix and macOS bootstrap
install.ps1  Windows bootstrap
```

## Contributing

See the [Maintainer Guide](lib/Developer/Dashboard/Guide/Maintainer.pod) for local development, testing and coverage. Open a pull request as a draft while work is in progress, and mark it ready only when it is done and verified.

## Licence

[MIT](LICENSE)
