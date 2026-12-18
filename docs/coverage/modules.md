# Documentation coverage: modules and API (issue 555 AC2)

Enumerated from code at master 413db3b91 merged into this branch, using the
hostile enumeration method, applied again on the merged tree. This file is the list,
not just a number: every unit below can be re-counted from it.

## Rule

- Perl code is a file minus POD, minus the __END__/__DATA__ tail, minus heredoc
  bodies. Heredocs are enumerated separately below, because two of them are
  real user APIs (the CODE-block sandpit and the saved-Ajax wrapper).
- A named sub is a column-0 `sub NAME` in that code, attributed to the package
  in force. Public means the name does not start with an underscore. Specials
  (AUTOLOAD, DESTROY, import, tied-handle verbs) are counted in and shown
  separately; they are not quietly subtracted to make a total fit.
- Heading means the identifier is named in a =head2/3/4 or =item identifier
  list or signature in its own file's POD (grouped comma headings split, so
  heading means named in a heading, not always its own entry). Prose-only
  means the bare name occurs in that POD body and nowhere in a heading.
  **Prose-only is not coverage.** A name in a SYNOPSIS line documents no
  arguments, no return and no error behaviour, and it is reported here as
  uncovered, never folded into a percent as done.
- Name-only matching conflates same-file collisions. Known cases: Handle
  AUTOLOAD twice, GoRoutine DESTROY twice, System::Menu `menu` and `remove`
  against Item's. Item now has its own entries saying so; the menu's own
  `menu`/`remove` still ride on those headings for counting purposes and are
  flagged here rather than claimed.
- A module with no public Perl sub scores 0/0, which is vacuously complete
  and proves nothing. Those 12 are listed by name below with what their real
  surface is; they are not counted as covered modules.

## Counts

- 91 modules (lib/**/*.pm), every one with a package matching its path.
  The earlier 90 dropped one of the sub-less modules and predated
  WriteSequence landing.
- 97 distinct packages, 99 declarations (GoRoutine.pm and Handle.pm each
  declare their main package twice). 91 file packages plus 6 inner: env,
  GoRoutine::Channel, GoRoutine::Routine, GoRoutine::Transport::DBIProxy,
  Handle::Proxy, System::Menu::Item. Plus 4 runtime-only packages no
  declaration scan sees: GoRoutine::Transport::Marker (blessed only),
  Developer::Dashboard::Sandpit::PID::TIME::N (generated), Folder
  (skill-supplied), MY (Makefile.PL postamble).
- 14 guide PODs under lib/Developer/Dashboard/Guide/, plus CONTRIBUTING.pod
  and SECURITY.pod at the root.
- 2,225 named Perl subs: 657 public, 1,568 underscore.
- Public subs by POD state on this branch: **657 heading,
  0 prose-only, 0 absent**, re-counted from code after the last 91 were
  written up (2,225 named subs and 657 public reproduced exactly under the
  rule above). Each of those 91 now has a =head2 entry in its own file with
  its signature, arguments, return and error behaviour read from the code
  body; the one shared heading is Handle's AUTOLOAD, whose entry names and
  describes both packages' methods, and env::include already had a full
  entry under a heading spelling no identifier scan could read, so its
  heading is now the bare name with the env->include signature under it.
  Heading still means named in a heading, not always its own entry: the
  System::Menu menu/remove collision flagged above stands as flagged.
  The earlier 646 does not reproduce under any stated rule (657 less the 14
  specials is 643; less AUTOLOAD, DESTROY and import is 647) and is retired.
- Config has 43 public subs, not 12; 12 was one grouped heading. All 43 are
  now named in a heading, the last five (file_aliases, save_skill_path_alias,
  save_skill_file_alias, save_global_file_alias, ssl_warn_days) with their
  own entries in this pass.
- 56 underscore exported entries, 56 distinct package::name, owned by the
  underscore-exports branch. Two are re-exports of OpenFileUtil subs
  (_unique_matches, _unique_existing_dirs), so 54 implementations.
- WriteSequence: its own POD was already complete on master (NAME to
  EXAMPLES, headings for next_write_number and destination_state_root, the
  standing counter that is never reset, the torn-counter failure and the
  18446744073709551615 maximum). What was missing was its place in the
  denominator, which this list fixes. Its state files and fields
  (<state>/write-sequence, .lock, per-writer .pending, last_run.seq,
  write_seq/write_domain, capture_seq/capture_domain,
  terminal_capture_seq/domain/marker) belong to the file-layout and formats
  surfaces, not this one, and are named here so nobody assumes they are
  covered by a modules percent.

## Specials (14, counted in the 657)

AUTOLOAD x5: File, Folder, Handle, Handle::Proxy,
GoRoutine::Transport::DBIProxy. DESTROY x4: GoRoutine::Routine, DBIProxy,
SkillDispatcher, Web::App. import: Developer::Dashboard. Tied handle verbs
x4: PageRuntime::StreamHandle TIEHANDLE, PRINT, PRINTF, CLOSE (tied to
STDOUT and STDERR). The seven that were named nowhere in their own POD
(File::AUTOLOAD, Folder::AUTOLOAD, Routine::DESTROY, DBIProxy::AUTOLOAD,
DBIProxy::DESTROY, SkillDispatcher::DESTROY, Web::App::DESTROY) now have
entries. Also generated, so in no sub count: GoRoutine::import (typeglob,
wrapping the Filter::Simple import), the source-filter syntax itself
(`go name(ARGS)` and `go sub { }`), Exporter::import in 29 modules,
Win32::Process::CLONE_SKIP installed into a foreign package, and END blocks
in GoRoutine (30 second shutdown drain), Platform::TempSteward and
System::Menu. No generated accessors, no Moo/Moose/Class::Tiny, no
@EXPORT_TAGS, no exported variables. Inheritance: Web::StarmanHandler,
Web::StarmanServer, Developer::Dashboard @ISA Exporter. The Dancer2 DSL in
Web::DancerApp is not own API.

## AUTOLOAD open sets (unbounded; no denominator closes over them)

- Handle and Handle::Proxy: any d2 subcommand as a bareword chain,
  underscores rewritten to hyphens, dotted form for installed skills,
  even-arity arguments translated to --key value. The unit is the whole CLI
  tree again. Proxy overloads x4, the only overload in the codebase: &{}
  (terminator), stringification, 0+ (0), bool (1), fallback 1.
- File::AUTOLOAD: 8 fixed accessors, configured aliases,
  DEVELOPER_DASHBOARD_FILE_<NAME>. Documented in File.pm in this pass.
- Folder::AUTOLOAD: 3 legacy names that are not subs (runtime_root,
  bookmarks_root, config_root), configured aliases,
  DEVELOPER_DASHBOARD_PATH_<NAME>, and it creates the directory. Documented
  in Folder.pm in this pass.
- DBIProxy::AUTOLOAD: any DBI method, marshalled to the owning interpreter.
  Documented in GoRoutine.pm in this pass.

## Zero-public-Perl-sub modules (12; 0/0 is not coverage)

CLI::OpenFileChooser, CLI::OpenFileJavaSource, CLI::OpenFileUtil, HtmlEscape,
IsoTimestamp, ProcessSupervision (exports 24 underscore names), Ps1 (its whole
API is the XS run_ps1), SKILLS (documentation), StreamDrain, TextUtils,
TimeUtils, Version (its API is the $VERSION scalar). Their surface is XS,
underscore exports, a scalar or prose, and each is owned where that surface
is listed, not by a public-sub percent.

## XS public XSUBs (15 of 66; 51 underscore, internal)

GoRoutine: spawn, write_stdin, close_stdin, close_job, subreaper_syscall,
process_running, process_exited, wait_process, terminate_process,
process_table, process_row, descendants_of, validate_and_signal,
process_table_capabilities. Ps1: run_ps1. close_job and subreaper_syscall
were public, cross-package and named in no POD; both now have entries in
GoRoutine.pm. spawn, process_running and wait_process are replaced by Perl
wrappers by typeglob, so the documented behaviour is the wrapper's. The 51
underscore XSUBs (GoRoutine engine and event calls, HtmlEscape, Crypto::PBKDF2,
IndicatorStore::Watch, System::Menu) are internal by decision: underscore,
not exported, called only from their own module. All C functions in xlib/*.h
are static and the headers are not installed, so the C public API is exactly
these XSUBs plus the native helper protocol below.

## Constants (9)

IndicatorStore::Watch EVENT_MASK, MACOS_EVENT_READ_BOUND_US; WebSocket
INPUT_QUEUE_MAX, WS_GUID, RECENT_LINES, MAX_FRAME_PAYLOAD,
MAX_HANDSHAKE_BYTES, MAX_CLIENTS, MAX_OUT_BUFFER. All nine now have their own
heading with their value. The WebSocket limits are user-visible behaviour
with no configuration key, and MAX_HANDSHAKE_BYTES is not a cap on a complete
header, as its entry states.

## Verb and option APIs inside counted subs (29 units)

Channel verbs slot/send/receive/close plus the object form; context verbs
(background, todo, with_cancel, with_cancel_cause, with_timeout,
with_deadline, without_cancel, cancel, err, cause, deadline, set, get, after)
plus the "N:done" channel naming; waitgroup add/done/wait; choose cases
receive/send/default; go triggers after/every/readable/writable/pid/repeat.
One sub each in the denominator, 29 behaviours. Owned by GoRoutine.pm POD and
the GoRoutine guide, named here so a sub count is not read as covering them.

## Injected page and Ajax Perl API (heredocs)

CODE-block sandpit: stash, hide, void, stop, params, plus our $stash, $runtime
and @errors, auto-imported Zipper Ajax/acmdx/zip/unzip and DataHelper j/je per
CODE block, and stash keys as lexicals. Internal, excluded by decision:
__add_error, __errors, __initial_context, __run_code. Saved-Ajax wrapper: the
same five names with a different stop (a plain die, not the __DD_STOP__
sentinel), plus $AJAX_STASH and $AJAX_PARAMS. stash/hide/void/stop/params are
documented in Guide/Namespacing.pod for the CODE-block form; the Ajax form's
differing stop, $AJAX_*, $stash/$runtime/@errors are the named residual of
this surface, not silently covered.

## JavaScript public API

- D2WS (share/public/js/websocket.js), 9 methods: connect, subscribe,
  unsubscribe, resubscribe, send, runCommand, onstate, unsubscribeAll, close.
  All nine are documented in Guide/WebSocket.pod. They sit outside any Perl
  modules denominator, so this file is where their ownership is recorded:
  the WebSocket guide owns them, including the {raw,json} frame shape, the
  runCommand error kinds (refused, connection, timeout, cancelled, error,
  invalid), ws:liveness and the 45 second stale rule.
- Page bootstrap injected into every rendered page, 11 globals plus
  window.configs and window.__dashboardAjaxSingletons: set_chain_value,
  dashboard_ajax_singleton_cleanup, dashboard_target_nodes,
  dashboard_render_value, dashboard_write_target, fetch_value,
  dashboard_stream_settings, stream_data, stream_value, ready_status, ready.
  Documented for page authors: fetch_value, stream_value, stream_data,
  set_chain_value, ready, window.configs. Decision: the dashboard_* five,
  ready_status and __dashboardAjaxSingletons are page machinery, not a promised
  page-author API; they are named here as excluded-internal rather than left
  undocumented by omission, and a page relying on them is relying on internals.
- Shims served as assets: window.marked.parse and window.Tiff, stubs that
  silently do nothing. Vendored jquery-4.0.0.min.js is third-party, excluded
  by decision.

## Editor inline JS globals (48, excluded-internal by decision)

Page-private in intent, global in fact, in Web::App's editor page. Not a
promised API and not documented as one; named so the exclusion is explicit:
ddForm, ddSource, ddMode, ddBlocks, ddPlayButton, ddLegacySep, ddBlockSeq,
ddEscapeHtml, ddStoreToken, ddRestoreTokens, ddHighlightInstruction,
ddHighlightLine, ddHighlightSectionText, ddHighlightNoteLine,
ddHighlightHtmlLine, ddHighlightMarkupText, ddHighlightCssText,
ddHighlightJsText, ddHighlightPerlLine, ddOverlayHtml, ddTrimSectionText,
ddSplitInstruction, ddBlockBody, ddBlockStateText, ddBlockText,
ddSetBlockHead, ddRemovePlaceholder, ddSyncBlock, ddInsertBlockInOrder,
ddComposeInstruction, ddDirectiveName, ddHighestCodeDirective,
ddNextDirectiveForContext, ddApplyDirectiveAssist, ddSyncEditorOverlay,
ddAutoResizeEditor, ddRenderEditor, ddBlockLabel, ddFocusBlock,
ddCreateEditorBlock, ddNextBlockSeed, ddRefreshBlockLabels,
ddInsertBlockAfter, ddSectionRank, ddAddSection, ddLoadBlocks,
ddPreviewButton, ddSaveButton. Inline CSS classes (dashboard-nav-items, pill,
runtime-error, editor-*, tok-*, chrome-button) are likewise not a promised
API, though page authors can target them. There are no template files and no
.css file: HTML, CSS and JS are heredocs and strings.

## Skill and model protocols (contracts D2 defines)

A skill's lib/Folder.pm `package Folder;` methods plus Folder::__list__; a
skill's lib/Dashboard.pm Dancer2 routes, settings and hooks; the Ask model
tools read_file and grep_repo, which are documented as =item entries and are
exactly what a heading-versus-sub diff reports as documented-nonexistent.
Template Toolkit runs with EVAL_PERL and INCLUDE_PATH roots, no custom
plugins, filters or vmethods; page context keys are a format surface.

## Package variables

47 non-underscore our variables (excluding $VERSION, $AUTOLOAD, @ISA and
@EXPORT*), plus 91 $VERSION and 7 underscore. Decision: none is a
promised user API. Seven are cross-package referenced (CollectorRunner
$PROCFS_ROOT, EnvAudit %AUDIT, EnvLoader $INHERITED_ENV_KEYS, GoRoutine
@EXPORT, HtmlEscape $XS_LOADED, PageDocument $LEGACY_SEP, Zipper
$AJAX_CONTEXT) and several are test seams ($PROCFS_ROOT x4, $OS_NAME,
$EXEC_LAUNCHER, $SETPGID, $DEV_FD_DIR): maintainer API, documented where the
tests use them, not in user POD. Version::$VERSION is that module's entire API
and is the one exception. In full:

- Developer::Dashboard::ActionRunner::$PROCFS_ROOT (lib/Developer/Dashboard/ActionRunner.pm:370)
- Developer::Dashboard::CollectorRunner::$SIGNAL_RUNNER (lib/Developer/Dashboard/CollectorRunner.pm:52)
- Developer::Dashboard::CollectorRunner::$SIGNAL_LOOP_NAME (lib/Developer/Dashboard/CollectorRunner.pm:53)
- Developer::Dashboard::CollectorRunner::$SIGNAL_LOOP_WORKERS (lib/Developer/Dashboard/CollectorRunner.pm:54)
- Developer::Dashboard::CollectorRunner::$PROCFS_ROOT (lib/Developer/Dashboard/CollectorRunner.pm:58)
- Developer::Dashboard::Crypto::PBKDF2::$BACKEND (lib/Developer/Dashboard/Crypto/PBKDF2.pm:7)
- Developer::Dashboard::EnvAudit::%AUDIT (lib/Developer/Dashboard/EnvAudit.pm:10)
- Developer::Dashboard::EnvLoader::$INHERITED_ENV_KEYS (lib/Developer/Dashboard/EnvLoader.pm:16)
- Developer::Dashboard::File::$FILES (lib/Developer/Dashboard/File.pm:15)
- Developer::Dashboard::File::%ALIASES (lib/Developer/Dashboard/File.pm:16)
- Developer::Dashboard::File::%CONFIG_ALIASES (lib/Developer/Dashboard/File.pm:17)
- Developer::Dashboard::File::$CONFIG_ALIASES_KEY (lib/Developer/Dashboard/File.pm:18)
- Developer::Dashboard::Folder::$PATHS (lib/Developer/Dashboard/Folder.pm:19)
- Developer::Dashboard::Folder::%ALIASES (lib/Developer/Dashboard/Folder.pm:20)
- Developer::Dashboard::Folder::%CONFIG_ALIASES (lib/Developer/Dashboard/Folder.pm:21)
- Developer::Dashboard::Folder::$CONFIG_ALIASES_KEY (lib/Developer/Dashboard/Folder.pm:22)
- Developer::Dashboard::GoRoutine::%_ENG_CB_POOL (lib/Developer/Dashboard/GoRoutine.pm:17)
- Developer::Dashboard::GoRoutine::$_ENG_WORKER (lib/Developer/Dashboard/GoRoutine.pm:18)
- Developer::Dashboard::GoRoutine::$_AUTO_CHAN_ID (lib/Developer/Dashboard/GoRoutine.pm:19)
- Developer::Dashboard::GoRoutine::$_PUMP_DEPTH (lib/Developer/Dashboard/GoRoutine.pm:493)
- Developer::Dashboard::GoRoutine::$_DISPATCHING_ID (lib/Developer/Dashboard/GoRoutine.pm:500)
- Developer::Dashboard::GoRoutine::%DBI_OWNED (lib/Developer/Dashboard/GoRoutine.pm:1518)
- Developer::Dashboard::GoRoutine::$_DBI_NEXT_TOKEN (lib/Developer/Dashboard/GoRoutine.pm:1519)
- Developer::Dashboard::GoRoutine::$_DBI_CHAIN (lib/Developer/Dashboard/GoRoutine.pm:1520)
- Developer::Dashboard::HtmlEscape::$XS_LOADED (lib/Developer/Dashboard/HtmlEscape.pm:8)
- Developer::Dashboard::InternalCLI::$MODULE_SOURCE_PATH (lib/Developer/Dashboard/InternalCLI.pm:13)
- Developer::Dashboard::PageDocument::$LEGACY_STASH_CACHE_MAX_ENTRIES (lib/Developer/Dashboard/PageDocument.pm:16)
- Developer::Dashboard::PageDocument::$LEGACY_STASH_CACHE_MAX_TEXT_BYTES (lib/Developer/Dashboard/PageDocument.pm:17)
- Developer::Dashboard::PageDocument::@STASH_SAFE_OPS (lib/Developer/Dashboard/PageDocument.pm:27)
- Developer::Dashboard::PageDocument::$LEGACY_SEP (lib/Developer/Dashboard/PageDocument.pm:32)
- Developer::Dashboard::PageDocument::@LEGACY_KEYS (lib/Developer/Dashboard/PageDocument.pm:34)
- Developer::Dashboard::PageRuntime::$SETPGID (lib/Developer/Dashboard/PageRuntime.pm:35)
- Developer::Dashboard::PageRuntime::$SAVED_AJAX_TERM_GRACE_SECONDS (lib/Developer/Dashboard/PageRuntime.pm:42)
- Developer::Dashboard::PageRuntime::$SAVED_AJAX_TERM_POLL_SECONDS (lib/Developer/Dashboard/PageRuntime.pm:43)
- Developer::Dashboard::Platform::$OS_NAME (lib/Developer/Dashboard/Platform.pm:37)
- Developer::Dashboard::Platform::$EXEC_LAUNCHER (lib/Developer/Dashboard/Platform.pm:38)
- Developer::Dashboard::Platform::$SYSTEM_LAUNCHER (lib/Developer/Dashboard/Platform.pm:39)
- Developer::Dashboard::ProcessSupervision::$PERL_LIBRARY_BASE (lib/Developer/Dashboard/ProcessSupervision.pm:27)
- Developer::Dashboard::ProcessSupervision::$PROCFS_ROOT (lib/Developer/Dashboard/ProcessSupervision.pm:493)
- Developer::Dashboard::Runtime::Result::$DEV_FD_DIR (lib/Developer/Dashboard/Runtime/Result.pm:20)
- Developer::Dashboard::Runtime::Result::$CHANNEL_USE_NAMED_PATH (lib/Developer/Dashboard/Runtime/Result.pm:27)
- Developer::Dashboard::RuntimeManager::$SIGNAL_MANAGER (lib/Developer/Dashboard/RuntimeManager.pm:48)
- Developer::Dashboard::RuntimeManager::$COLLECTOR_SUPERVISOR_MANAGER (lib/Developer/Dashboard/RuntimeManager.pm:49)
- Developer::Dashboard::RuntimeManager::$PROCFS_ROOT (lib/Developer/Dashboard/RuntimeManager.pm:52)
- Developer::Dashboard::SkillDispatcher::$MODULE_SOURCE_PATH (lib/Developer/Dashboard/SkillDispatcher.pm:31)
- Developer::Dashboard::Web::App::$MODULE_SOURCE_PATH (lib/Developer/Dashboard/Web/App.pm:33)
- Developer::Dashboard::Web::App::$ORIG_CWD (lib/Developer/Dashboard/Web/App.pm:34)
- Developer::Dashboard::Web::App::$MACHINE_IP_CACHE_TTL_SECONDS (lib/Developer/Dashboard/Web/App.pm:35)
- Developer::Dashboard::Web::DancerApp::$BACKEND_APP (lib/Developer/Dashboard/Web/DancerApp.pm:14)
- Developer::Dashboard::Web::Server::$SSL_BACKEND_PID (lib/Developer/Dashboard/Web/Server.pm:27)
- Developer::Dashboard::Web::Server::%SSL_BACKEND_REAPED (lib/Developer/Dashboard/Web/Server.pm:28)
- Developer::Dashboard::Web::Server::$SSL_SHUTDOWN_REQUESTED (lib/Developer/Dashboard/Web/Server.pm:29)
- Developer::Dashboard::Web::Server::%SSL_PREVIOUS_SIGNAL (lib/Developer/Dashboard/Web/Server.pm:30)
- Developer::Dashboard::Zipper::$AJAX_CONTEXT (lib/Developer/Dashboard/Zipper.pm:21)

## Cross-package underscore names not exported (44, plus 3 process entries)

Decision, stated once for all of them: **internal, not public API, and not to
be documented in user POD.** An underscore name called from another package is
a coupling inside the distribution, not a promise; documenting it would invite
reliance and freeze the coupling. They are listed here so the boundary is a
decision on the record, and so a future rename knows its callers. The 56
exported underscore names are the opposite case, exported on purpose, and are
documented on the underscore-exports branch.

Fully-qualified calls from another package (25): Auth::_secure_compare;
CLI::Paths::_skill_folder_path_aliases, _skill_folder_alias_target;
CLI::RuntimeControl::_read_log_sources, _render_log_sources,
_follow_log_sources, _timestamp_log_text, _tail_log_text, _render_table,
_render_csv (all seven called from share/private-cli/_dashboard-core);
CollectorRunner::_effective_interval_seconds, _process_creation_epoch_posix,
_process_start_ticks_posix, _read_proc_file; EnvLoader::_path_identity;
GoRoutine::_keep_spawn_handle; InternalCLI::_managed_helper_content,
_helper_uses_dashboard_core, _helper_asset_path;
PathIdentity::_same_or_descendant_identity;
PathRegistry::_resolved_home_from_env; RuntimeManager::_pkill_perl;
StreamDrain::_windows_pipe_available; SystemMenu::_record_name_for,
_menu_collectors.

Method calls on another package's object (19): Web::App::_web_settings,
_decorate_skill_page_routes, _page_response, _page_with_runtime_state,
_page_status_payload; PathRegistry::_state_root_for_layer, _expand_home;
Config::_global_config_files; CollectorRunner::_run_loop_child,
_run_loop_worker, _process_title, _is_managed_loop;
PageRuntime::_normalize_saved_ajax_singleton, _kill_saved_ajax_singleton;
SkillDispatcher::_load_skill_page;
RuntimeManager::_run_collector_supervisor_child;
Web::Server::_run_ssl_backend_process; _read_process_state (three copies,
called from ProcessSupervision); _replace_path_via_powershell (two copies).

Process-entry underscore names invoked by a perl -e string (3):
PageRuntime::_run_saved_ajax_perl_file, Platform::_exec_go_source,
Platform::_exec_java_source. Plus TempSteward::steward_main, public and
counted, but only reachable as a process entry point. Duplication a name count
hides: _path_identity x3, _same_or_descendant_path x3, _read_process_state x3,
_pid_is_running x2, _iso8601_to_epoch x2, _windows_pipe_available x2.
The remaining underscore Perl subs, and t/lib Local::* test modules and
fixtures (not shipped), are internal by the same decision.

## Entrypoints, native protocol, assets

bin/d2 (the only EXE_FILES), bin/sync-readme-from-pod (excluded from the dist),
app.psgi, share/private-cli/ 41 files (_dashboard-core plus 40 staged helpers,
each a 12-line exec shim with its own POD), updates/01 to 03,
.dd-perl5lib-runner.pl, Makefile.PL, script/sync-wiki (19 public subs,
maintainer and dist-excluded, but it generates the wiki so its prose_only rule
decides what users see), script/cpan-audit-project, script/draw-*.py x6,
integration runners, docs/images/embed-demo.pl. No script has a caller guard,
so their subs are not API; the files are surfaces owned by the CLI and
maintainer surfaces. Native helpers (mac, linux, win): JSON-lines stdin ops,
mac run/icon/payloads/detail/remove/stop against linux and win
run/icon/remove/stop only, a platform difference in the protocol itself;
events click, and on mac detail-failed, detail-presented, detail-closed; item
spec keys name/icon/hint/detail/click/children. No exported C API. Assets:
websocket.js, jquery, favicon.ico, share/jenkins module lists.

## Dead, stub and test-only

- GoRoutine::share has a =head2 that says Retired. Correct as documentation,
  but a heading counter credits a sub that does not exist; it is not in the 657.
- CLI::Ask POD called `dashboard` the only public executable the distribution
  installs. There is no bin/dashboard; EXE_FILES is bin/d2 only. Fixed in this
  pass to name d2.
- PageDocument::render_template is `return shift`, a compatibility no-op; this
  branch already corrects the master comment that claimed it expands
  placeholders.
- Web::StarmanServer::pre_server_close_hook has no in-repo caller by design
  (a Net::Server hook).
- Test-only public subs, no production caller (23): CLI::SeededPages::page_for_id,
  known_managed_page_md5s; Config::save_global_defaults, global_path_aliases,
  global_file_aliases, web_workers; FileRegistry::locate_files;
  GoRoutine::Channel::is_closed; IndicatorStore::mark_stale;
  IndicatorStore::Watch::event_mask; PageDocument::canonical_json,
  instruction_text, render_template; PageResolver::resolution_report;
  PathRegistry::installed_skill_docker_roots,
  installed_skill_docker_roots_for_runtime, resolve_any, with_dir,
  is_home_runtime_path; Runtime::Result::last_entry;
  SeedSync::file_matches_content_md5; SkillDispatcher::config_fragment,
  resolve_ajax_route_path; WebSocket::producer_count. They stay in the
  denominator, but nobody should read their POD as a promise of exercised
  production behaviour.
- Heading identifiers with no sub that are real other things: Ask read_file and
  grep_repo (tools), four DEVELOPER_DASHBOARD_* env names, SKILLS format names,
  the XS headings, SeededPages states.

## The 91 formerly prose-only subs (now heading, in full)

These 91 public subs were named in their file's POD body and in no heading,
and were reported uncovered while they stood. Every one now has a =head2
signature entry in its own file, Handle's two AUTOLOAD methods sharing the
one heading that describes both. The list stays so the close can be audited
name by name, not taken from the count.

- Developer::Dashboard::CLI::Complete::complete (lib/Developer/Dashboard/CLI/Complete.pm:21)
- Developer::Dashboard::CLI::Files::run_files_command (lib/Developer/Dashboard/CLI/Files.pm:47)
- Developer::Dashboard::CLI::Help::overview_text (lib/Developer/Dashboard/CLI/Help.pm:322)
- Developer::Dashboard::CLI::Help::actions_for (lib/Developer/Dashboard/CLI/Help.pm:343)
- Developer::Dashboard::CLI::Help::options_for (lib/Developer/Dashboard/CLI/Help.pm:356)
- Developer::Dashboard::CLI::Help::help_text (lib/Developer/Dashboard/CLI/Help.pm:369)
- Developer::Dashboard::CLI::Help::help_request (lib/Developer/Dashboard/CLI/Help.pm:392)
- Developer::Dashboard::CLI::OpenFile::run_open_file_command (lib/Developer/Dashboard/CLI/OpenFile.pm:55)
- Developer::Dashboard::CLI::OpenFileGrep::grep_matching_files (lib/Developer/Dashboard/CLI/OpenFileGrep.pm:20)
- Developer::Dashboard::CLI::OpenFileGrep::native_grep_usage (lib/Developer/Dashboard/CLI/OpenFileGrep.pm:88)
- Developer::Dashboard::CLI::OpenFileRg::rg_matching_files (lib/Developer/Dashboard/CLI/OpenFileRg.pm:35)
- Developer::Dashboard::CLI::Query::run_query_command (lib/Developer/Dashboard/CLI/Query.pm:22)
- Developer::Dashboard::CLI::RuntimeControl::run_runtime_command (lib/Developer/Dashboard/CLI/RuntimeControl.pm:21)
- Developer::Dashboard::CLI::Skills::run_skills_command (lib/Developer/Dashboard/CLI/Skills.pm:22)
- Developer::Dashboard::CLI::Source::run_source_command (lib/Developer/Dashboard/CLI/Source.pm:19)
- Developer::Dashboard::CLI::Suggest::new (lib/Developer/Dashboard/CLI/Suggest.pm:20)
- Developer::Dashboard::CLI::Suggest::unknown_command_message (lib/Developer/Dashboard/CLI/Suggest.pm:41)
- Developer::Dashboard::CLI::Suggest::unknown_skill_command_message (lib/Developer/Dashboard/CLI/Suggest.pm:57)
- Developer::Dashboard::CLI::TableHelpers::build_paths (lib/Developer/Dashboard/CLI/TableHelpers.pm:26)
- Developer::Dashboard::CLI::TableHelpers::aliases_table (lib/Developer/Dashboard/CLI/TableHelpers.pm:41)
- Developer::Dashboard::CLI::TableHelpers::list_table (lib/Developer/Dashboard/CLI/TableHelpers.pm:51)
- Developer::Dashboard::CLI::TableHelpers::render_table (lib/Developer/Dashboard/CLI/TableHelpers.pm:85)
- Developer::Dashboard::CLI::Upgrade::run_upgrade (lib/Developer/Dashboard/CLI/Upgrade.pm:22)
- Developer::Dashboard::CLI::Which::run_which_command (lib/Developer/Dashboard/CLI/Which.pm:25)
- Developer::Dashboard::Collector::new_from_all_folders (lib/Developer/Dashboard/Collector.pm:49)
- Developer::Dashboard::CommandRunner::run_command (lib/Developer/Dashboard/CommandRunner.pm:35)
- Developer::Dashboard::CommandRunner::terminate_command_process (lib/Developer/Dashboard/CommandRunner.pm:586)
- Developer::Dashboard::DirEntries::sorted_dir_entries (lib/Developer/Dashboard/DirEntries.pm:17)
- Developer::Dashboard::EnvAudit::clear (lib/Developer/Dashboard/EnvAudit.pm:17)
- Developer::Dashboard::EnvAudit::forget (lib/Developer/Dashboard/EnvAudit.pm:46)
- Developer::Dashboard::EnvAudit::key (lib/Developer/Dashboard/EnvAudit.pm:60)
- Developer::Dashboard::EnvAudit::keys (lib/Developer/Dashboard/EnvAudit.pm:73)
- Developer::Dashboard::EnvInclude::include (lib/Developer/Dashboard/EnvInclude.pm:24)
- Developer::Dashboard::EnvLoader::load_runtime_layers (lib/Developer/Dashboard/EnvLoader.pm:27)
- Developer::Dashboard::EnvLoader::load_skill_runtime_layers (lib/Developer/Dashboard/EnvLoader.pm:79)
- Developer::Dashboard::EnvLoader::load_skill_layers (lib/Developer/Dashboard/EnvLoader.pm:96)
- Developer::Dashboard::EnvLoader::load_files (lib/Developer/Dashboard/EnvLoader.pm:188)
- Developer::Dashboard::FileRegistry::named_files (lib/Developer/Dashboard/FileRegistry.pm:71)
- Developer::Dashboard::FileSlurp::slurp_file (lib/Developer/Dashboard/FileSlurp.pm:23)
- Developer::Dashboard::Folder::postman (lib/Developer/Dashboard/Folder.pm:96)
- Developer::Dashboard::Handle::paths (lib/Developer/Dashboard/Handle.pm:34)
- Developer::Dashboard::Handle::run (lib/Developer/Dashboard/Handle.pm:51)
- Developer::Dashboard::Handle::AUTOLOAD (lib/Developer/Dashboard/Handle.pm:109)
- Developer::Dashboard::Handle::Proxy::AUTOLOAD (lib/Developer/Dashboard/Handle.pm:198)
- Developer::Dashboard::Housekeeper::new (lib/Developer/Dashboard/Housekeeper.pm:25)
- Developer::Dashboard::Housekeeper::run (lib/Developer/Dashboard/Housekeeper.pm:40)
- Developer::Dashboard::IndicatorStore::Watch::new (lib/Developer/Dashboard/IndicatorStore/Watch.pm:27)
- Developer::Dashboard::IndicatorStore::Watch::configure (lib/Developer/Dashboard/IndicatorStore/Watch.pm:61)
- Developer::Dashboard::IndicatorStore::Watch::unchanged (lib/Developer/Dashboard/IndicatorStore/Watch.pm:122)
- Developer::Dashboard::JSON::json_decode_state (lib/Developer/Dashboard/JSON.pm:290)
- Developer::Dashboard::PathIdentity::current_working_directory (lib/Developer/Dashboard/PathIdentity.pm:20)
- Developer::Dashboard::PathRegistry::named_paths (lib/Developer/Dashboard/PathRegistry.pm:119)
- Developer::Dashboard::PathRegistry::runtime_roots (lib/Developer/Dashboard/PathRegistry.pm:253)
- Developer::Dashboard::PathRegistry::runtime_layers (lib/Developer/Dashboard/PathRegistry.pm:285)
- Developer::Dashboard::PathRegistry::all_paths (lib/Developer/Dashboard/PathRegistry.pm:436)
- Developer::Dashboard::PathRegistry::skills_roots (lib/Developer/Dashboard/PathRegistry.pm:546)
- Developer::Dashboard::PathRegistry::installed_skill_roots (lib/Developer/Dashboard/PathRegistry.pm:705)
- Developer::Dashboard::PathRegistry::atomic_write_secure (lib/Developer/Dashboard/PathRegistry.pm:2059)
- Developer::Dashboard::PathsRegistryArg::require_paths_arg (lib/Developer/Dashboard/PathsRegistryArg.pm:18)
- Developer::Dashboard::Platform::TempSteward::register (lib/Developer/Dashboard/Platform/TempSteward.pm:308)
- Developer::Dashboard::SeedSync::content_md5 (lib/Developer/Dashboard/SeedSync.pm:15)
- Developer::Dashboard::SeedSync::same_content_md5 (lib/Developer/Dashboard/SeedSync.pm:25)
- Developer::Dashboard::SeedSync::file_matches_content_md5 (lib/Developer/Dashboard/SeedSync.pm:34)
- Developer::Dashboard::SkillDispatcher::new (lib/Developer/Dashboard/SkillDispatcher.pm:37)
- Developer::Dashboard::SkillDispatcher::dispatch (lib/Developer/Dashboard/SkillDispatcher.pm:73)
- Developer::Dashboard::SkillDispatcher::execute_hooks (lib/Developer/Dashboard/SkillDispatcher.pm:197)
- Developer::Dashboard::SkillDispatcher::get_skill_config (lib/Developer/Dashboard/SkillDispatcher.pm:816)
- Developer::Dashboard::SkillDispatcher::get_skill_path (lib/Developer/Dashboard/SkillDispatcher.pm:857)
- Developer::Dashboard::SkillDispatcher::route_response (lib/Developer/Dashboard/SkillDispatcher.pm:920)
- Developer::Dashboard::SkillDispatcher::skill_static_roots (lib/Developer/Dashboard/SkillDispatcher.pm:2259)
- Developer::Dashboard::SkillManager::new (lib/Developer/Dashboard/SkillManager.pm:42)
- Developer::Dashboard::SkillManager::install (lib/Developer/Dashboard/SkillManager.pm:125)
- Developer::Dashboard::SkillManager::uninstall (lib/Developer/Dashboard/SkillManager.pm:274)
- Developer::Dashboard::SkillManager::update (lib/Developer/Dashboard/SkillManager.pm:315)
- Developer::Dashboard::SkillManager::list (lib/Developer/Dashboard/SkillManager.pm:397)
- Developer::Dashboard::SkillManager::get_skill_path (lib/Developer/Dashboard/SkillManager.pm:413)
- Developer::Dashboard::System::Menu::run (lib/Developer/Dashboard/System/Menu.pm:64)
- Developer::Dashboard::System::Menu::stop (lib/Developer/Dashboard/System/Menu.pm:301)
- Developer::Dashboard::SystemMenu::Runner::new (lib/Developer/Dashboard/SystemMenu/Runner.pm:31)
- Developer::Dashboard::SystemMenu::Runner::start (lib/Developer/Dashboard/SystemMenu/Runner.pm:81)
- Developer::Dashboard::SystemMenu::Runner::stop (lib/Developer/Dashboard/SystemMenu/Runner.pm:1029)
- Developer::Dashboard::SystemMenu::Runner::run_with (lib/Developer/Dashboard/SystemMenu/Runner.pm:1102)
- Developer::Dashboard::SystemMenu::wire_items (lib/Developer/Dashboard/SystemMenu.pm:1325)
- Developer::Dashboard::SystemMenu::refresh_summary (lib/Developer/Dashboard/SystemMenu.pm:1576)
- Developer::Dashboard::SystemMenu::items_for_platform (lib/Developer/Dashboard/SystemMenu.pm:1718)
- Developer::Dashboard::WebSocket::new (lib/Developer/Dashboard/WebSocket.pm:64)
- Developer::Dashboard::WebSocket::start (lib/Developer/Dashboard/WebSocket.pm:111)
- Developer::Dashboard::WebSocket::stop (lib/Developer/Dashboard/WebSocket.pm:239)
- Developer::Dashboard::WebSocket::port (lib/Developer/Dashboard/WebSocket.pm:256)
- Developer::Dashboard::WebSocket::producer_count (lib/Developer/Dashboard/WebSocket.pm:270)
- env::include (lib/Developer/Dashboard.pm:65)

## Every public Perl sub (657), with POD state

### Developer::Dashboard (2)

- import - heading (lib/Developer/Dashboard.pm:23)
- d2 - heading (lib/Developer/Dashboard.pm:41)

### Developer::Dashboard::ActionRunner (7)

- new - heading (lib/Developer/Dashboard/ActionRunner.pm:22)
- run_page_action - heading (lib/Developer/Dashboard/ActionRunner.pm:36)
- encode_action_payload - heading (lib/Developer/Dashboard/ActionRunner.pm:71)
- decode_action_payload - heading (lib/Developer/Dashboard/ActionRunner.pm:95)
- run_encoded_action - heading (lib/Developer/Dashboard/ActionRunner.pm:108)
- run_command_action - heading (lib/Developer/Dashboard/ActionRunner.pm:156)
- run_background_supervisor - heading (lib/Developer/Dashboard/ActionRunner.pm:278)

### Developer::Dashboard::Auth (11)

- new - heading (lib/Developer/Dashboard/Auth.pm:48)
- trust_tier - heading (lib/Developer/Dashboard/Auth.pm:63)
- add_user - heading (lib/Developer/Dashboard/Auth.pm:86)
- verify_user - heading (lib/Developer/Dashboard/Auth.pm:154)
- get_user - heading (lib/Developer/Dashboard/Auth.pm:251)
- list_users - heading (lib/Developer/Dashboard/Auth.pm:266)
- remove_user - heading (lib/Developer/Dashboard/Auth.pm:286)
- login_page - heading (lib/Developer/Dashboard/Auth.pm:296)
- helper_users_enabled - heading (lib/Developer/Dashboard/Auth.pm:344)
- host_is_local_alias - heading (lib/Developer/Dashboard/Auth.pm:423)
- ip_is_loopback - heading (lib/Developer/Dashboard/Auth.pm:532)

### Developer::Dashboard::CLI::API (1)

- run_api_command - heading (lib/Developer/Dashboard/CLI/API.pm:21)

### Developer::Dashboard::CLI::Ask (1)

- run_ask - heading (lib/Developer/Dashboard/CLI/Ask.pm:54)

### Developer::Dashboard::CLI::Complete (1)

- complete - heading (lib/Developer/Dashboard/CLI/Complete.pm:21)

### Developer::Dashboard::CLI::Files (1)

- run_files_command - heading (lib/Developer/Dashboard/CLI/Files.pm:47)

### Developer::Dashboard::CLI::Help (7)

- command_names - heading (lib/Developer/Dashboard/CLI/Help.pm:314)
- overview_text - heading (lib/Developer/Dashboard/CLI/Help.pm:322)
- aliases - heading (lib/Developer/Dashboard/CLI/Help.pm:337)
- actions_for - heading (lib/Developer/Dashboard/CLI/Help.pm:343)
- options_for - heading (lib/Developer/Dashboard/CLI/Help.pm:356)
- help_text - heading (lib/Developer/Dashboard/CLI/Help.pm:369)
- help_request - heading (lib/Developer/Dashboard/CLI/Help.pm:392)

### Developer::Dashboard::CLI::OpenFile (2)

- build_path_registry - heading (lib/Developer/Dashboard/CLI/OpenFile.pm:42)
- run_open_file_command - heading (lib/Developer/Dashboard/CLI/OpenFile.pm:55)

### Developer::Dashboard::CLI::OpenFileGrep (2)

- grep_matching_files - heading (lib/Developer/Dashboard/CLI/OpenFileGrep.pm:20)
- native_grep_usage - heading (lib/Developer/Dashboard/CLI/OpenFileGrep.pm:88)

### Developer::Dashboard::CLI::OpenFileRg (2)

- rg_not_installed_message - heading (lib/Developer/Dashboard/CLI/OpenFileRg.pm:21)
- rg_matching_files - heading (lib/Developer/Dashboard/CLI/OpenFileRg.pm:35)

### Developer::Dashboard::CLI::Paths (1)

- run_paths_command - heading (lib/Developer/Dashboard/CLI/Paths.pm:52)

### Developer::Dashboard::CLI::Progress (7)

- new - heading (lib/Developer/Dashboard/CLI/Progress.pm:12)
- callback - heading (lib/Developer/Dashboard/CLI/Progress.pm:49)
- add_tasks - heading (lib/Developer/Dashboard/CLI/Progress.pm:62)
- update - heading (lib/Developer/Dashboard/CLI/Progress.pm:87)
- finish - heading (lib/Developer/Dashboard/CLI/Progress.pm:123)
- render - heading (lib/Developer/Dashboard/CLI/Progress.pm:135)
- render_text - heading (lib/Developer/Dashboard/CLI/Progress.pm:160)

### Developer::Dashboard::CLI::Query (1)

- run_query_command - heading (lib/Developer/Dashboard/CLI/Query.pm:22)

### Developer::Dashboard::CLI::RuntimeControl (1)

- run_runtime_command - heading (lib/Developer/Dashboard/CLI/RuntimeControl.pm:21)

### Developer::Dashboard::CLI::SeededPages (5)

- page_for_id - heading (lib/Developer/Dashboard/CLI/SeededPages.pm:17)
- seed_manifest_path - heading (lib/Developer/Dashboard/CLI/SeededPages.pm:27)
- known_managed_page_md5s - heading (lib/Developer/Dashboard/CLI/SeededPages.pm:38)
- is_known_managed_page_md5 - heading (lib/Developer/Dashboard/CLI/SeededPages.pm:47)
- ensure_seeded_page - heading (lib/Developer/Dashboard/CLI/SeededPages.pm:61)

### Developer::Dashboard::CLI::Skills (1)

- run_skills_command - heading (lib/Developer/Dashboard/CLI/Skills.pm:22)

### Developer::Dashboard::CLI::Source (1)

- run_source_command - heading (lib/Developer/Dashboard/CLI/Source.pm:19)

### Developer::Dashboard::CLI::Suggest (7)

- new - heading (lib/Developer/Dashboard/CLI/Suggest.pm:20)
- unknown_command_message - heading (lib/Developer/Dashboard/CLI/Suggest.pm:41)
- unknown_skill_command_message - heading (lib/Developer/Dashboard/CLI/Suggest.pm:57)
- top_level_candidates - heading (lib/Developer/Dashboard/CLI/Suggest.pm:88)
- top_level_suggestions - heading (lib/Developer/Dashboard/CLI/Suggest.pm:98)
- skill_commands - heading (lib/Developer/Dashboard/CLI/Suggest.pm:108)
- skill_command_suggestions - heading (lib/Developer/Dashboard/CLI/Suggest.pm:122)

### Developer::Dashboard::CLI::TableHelpers (6)

- build_paths - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:26)
- aliases_table - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:41)
- list_table - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:51)
- mutation_table - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:61)
- removal_table - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:73)
- render_table - heading (lib/Developer/Dashboard/CLI/TableHelpers.pm:85)

### Developer::Dashboard::CLI::Ticket (18)

- split_workspace_change_dir_args - heading (lib/Developer/Dashboard/CLI/Ticket.pm:46)
- registered_workspace_dir - heading (lib/Developer/Dashboard/CLI/Ticket.pm:77)
- resolve_workspace_request - heading (lib/Developer/Dashboard/CLI/Ticket.pm:114)
- resolve_ticket_request - heading (lib/Developer/Dashboard/CLI/Ticket.pm:133)
- workspace_environment - heading (lib/Developer/Dashboard/CLI/Ticket.pm:148)
- ticket_environment - heading (lib/Developer/Dashboard/CLI/Ticket.pm:172)
- tmux_command - heading (lib/Developer/Dashboard/CLI/Ticket.pm:219)
- exec_workspace_attach - heading (lib/Developer/Dashboard/CLI/Ticket.pm:249)
- resolve_attach_runner - heading (lib/Developer/Dashboard/CLI/Ticket.pm:320)
- apply_workspace_environment - heading (lib/Developer/Dashboard/CLI/Ticket.pm:558)
- apply_workspace_status - heading (lib/Developer/Dashboard/CLI/Ticket.pm:599)
- apply_ticket_status - heading (lib/Developer/Dashboard/CLI/Ticket.pm:618)
- session_exists - heading (lib/Developer/Dashboard/CLI/Ticket.pm:675)
- list_sessions - heading (lib/Developer/Dashboard/CLI/Ticket.pm:733)
- build_workspace_plan - heading (lib/Developer/Dashboard/CLI/Ticket.pm:753)
- build_ticket_plan - heading (lib/Developer/Dashboard/CLI/Ticket.pm:801)
- run_workspace_command - heading (lib/Developer/Dashboard/CLI/Ticket.pm:814)
- run_ticket_command - heading (lib/Developer/Dashboard/CLI/Ticket.pm:934)

### Developer::Dashboard::CLI::Upgrade (1)

- run_upgrade - heading (lib/Developer/Dashboard/CLI/Upgrade.pm:22)

### Developer::Dashboard::CLI::Which (1)

- run_which_command - heading (lib/Developer/Dashboard/CLI/Which.pm:25)

### Developer::Dashboard::Codec (2)

- encode_payload - heading (lib/Developer/Dashboard/Codec.pm:19)
- decode_payload - heading (lib/Developer/Dashboard/Codec.pm:34)

### Developer::Dashboard::Collector (21)

- readfile - heading (lib/Developer/Dashboard/Collector.pm:28)
- new - heading (lib/Developer/Dashboard/Collector.pm:39)
- new_from_all_folders - heading (lib/Developer/Dashboard/Collector.pm:49)
- collector_paths - heading (lib/Developer/Dashboard/Collector.pm:61)
- write_job - heading (lib/Developer/Dashboard/Collector.pm:80)
- read_job - heading (lib/Developer/Dashboard/Collector.pm:90)
- write_result - heading (lib/Developer/Dashboard/Collector.pm:105)
- write_status - heading (lib/Developer/Dashboard/Collector.pm:265)
- update_status - heading (lib/Developer/Dashboard/Collector.pm:285)
- mark_run_started - heading (lib/Developer/Dashboard/Collector.pm:309)
- mark_run_finished - heading (lib/Developer/Dashboard/Collector.pm:332)
- mark_stopped - heading (lib/Developer/Dashboard/Collector.pm:359)
- record_stopped - heading (lib/Developer/Dashboard/Collector.pm:374)
- read_status - heading (lib/Developer/Dashboard/Collector.pm:395)
- read_output - heading (lib/Developer/Dashboard/Collector.pm:408)
- collector_exists - heading (lib/Developer/Dashboard/Collector.pm:424)
- append_log_entry - heading (lib/Developer/Dashboard/Collector.pm:437)
- rotate_log - heading (lib/Developer/Dashboard/Collector.pm:474)
- read_log - heading (lib/Developer/Dashboard/Collector.pm:527)
- inspect_collector - heading (lib/Developer/Dashboard/Collector.pm:540)
- list_collectors - heading (lib/Developer/Dashboard/Collector.pm:553)

### Developer::Dashboard::CollectorRunner (6)

- new - heading (lib/Developer/Dashboard/CollectorRunner.pm:64)
- run_once - heading (lib/Developer/Dashboard/CollectorRunner.pm:98)
- start_loop - heading (lib/Developer/Dashboard/CollectorRunner.pm:486)
- stop_loop - heading (lib/Developer/Dashboard/CollectorRunner.pm:1580)
- running_loops - heading (lib/Developer/Dashboard/CollectorRunner.pm:1709)
- loop_state - heading (lib/Developer/Dashboard/CollectorRunner.pm:1769)

### Developer::Dashboard::CommandRunner (10)

- run_command - heading (lib/Developer/Dashboard/CommandRunner.pm:35)
- await_windows_command - heading (lib/Developer/Dashboard/CommandRunner.pm:454)
- spawn_windows_command - heading (lib/Developer/Dashboard/CommandRunner.pm:485)
- record_command_pid - heading (lib/Developer/Dashboard/CommandRunner.pm:497)
- command_launcher_argv - heading (lib/Developer/Dashboard/CommandRunner.pm:512)
- command_pid_from_file - heading (lib/Developer/Dashboard/CommandRunner.pm:532)
- await_command_pid - heading (lib/Developer/Dashboard/CommandRunner.pm:548)
- forward_command_signal - heading (lib/Developer/Dashboard/CommandRunner.pm:563)
- terminate_command_process - heading (lib/Developer/Dashboard/CommandRunner.pm:586)
- exit_code_from_status - heading (lib/Developer/Dashboard/CommandRunner.pm:643)

### Developer::Dashboard::Config (43)

- new - heading (lib/Developer/Dashboard/Config.pm:17)
- for_paths - heading (lib/Developer/Dashboard/Config.pm:34)
- for_path_config - heading (lib/Developer/Dashboard/Config.pm:46)
- load_global - heading (lib/Developer/Dashboard/Config.pm:58)
- save_global - heading (lib/Developer/Dashboard/Config.pm:116)
- save_global_defaults - heading (lib/Developer/Dashboard/Config.pm:145)
- ensure_global_file - heading (lib/Developer/Dashboard/Config.pm:158)
- load_repo - heading (lib/Developer/Dashboard/Config.pm:169)
- merged - heading (lib/Developer/Dashboard/Config.pm:187)
- collectors - heading (lib/Developer/Dashboard/Config.pm:295)
- indicator_collectors - heading (lib/Developer/Dashboard/Config.pm:307)
- path_aliases - heading (lib/Developer/Dashboard/Config.pm:483)
- file_aliases - heading (lib/Developer/Dashboard/Config.pm:578)
- split_skill_alias_name - heading (lib/Developer/Dashboard/Config.pm:720)
- save_skill_path_alias - heading (lib/Developer/Dashboard/Config.pm:746)
- save_skill_file_alias - heading (lib/Developer/Dashboard/Config.pm:747)
- remove_skill_path_alias - heading (lib/Developer/Dashboard/Config.pm:818)
- remove_skill_file_alias - heading (lib/Developer/Dashboard/Config.pm:819)
- global_path_aliases - heading (lib/Developer/Dashboard/Config.pm:882)
- global_file_aliases - heading (lib/Developer/Dashboard/Config.pm:893)
- watchdog_restart_limit - heading (lib/Developer/Dashboard/Config.pm:909)
- watchdog_restart_window_seconds - heading (lib/Developer/Dashboard/Config.pm:924)
- watchdog_stall_grace_seconds - heading (lib/Developer/Dashboard/Config.pm:939)
- web_workers - heading (lib/Developer/Dashboard/Config.pm:953)
- ssl_validity_days - heading (lib/Developer/Dashboard/Config.pm:989)
- ssl_warn_days - heading (lib/Developer/Dashboard/Config.pm:1015)
- save_global_web_workers - heading (lib/Developer/Dashboard/Config.pm:1029)
- web_settings - heading (lib/Developer/Dashboard/Config.pm:1049)
- save_global_web_settings - heading (lib/Developer/Dashboard/Config.pm:1078)
- save_global_path_alias - heading (lib/Developer/Dashboard/Config.pm:1164)
- remove_global_path_alias - heading (lib/Developer/Dashboard/Config.pm:1189)
- save_global_file_alias - heading (lib/Developer/Dashboard/Config.pm:1211)
- remove_global_file_alias - heading (lib/Developer/Dashboard/Config.pm:1236)
- save_path_alias - heading (lib/Developer/Dashboard/Config.pm:1262)
- save_file_alias - heading (lib/Developer/Dashboard/Config.pm:1263)
- remove_path_alias - heading (lib/Developer/Dashboard/Config.pm:1285)
- remove_file_alias - heading (lib/Developer/Dashboard/Config.pm:1286)
- docker_config - heading (lib/Developer/Dashboard/Config.pm:1371)
- api_keys - heading (lib/Developer/Dashboard/Config.pm:1382)
- api_registry - heading (lib/Developer/Dashboard/Config.pm:1403)
- writable_api_registry - heading (lib/Developer/Dashboard/Config.pm:1431)
- save_writable_api_registry - heading (lib/Developer/Dashboard/Config.pm:1443)
- providers - heading (lib/Developer/Dashboard/Config.pm:1462)

### Developer::Dashboard::CronSchedule (9)

- parse_cron_expression - heading (lib/Developer/Dashboard/CronSchedule.pm:24)
- parse_cron_field - heading (lib/Developer/Dashboard/CronSchedule.pm:52)
- cron_value - heading (lib/Developer/Dashboard/CronSchedule.pm:98)
- cron_wday_normalize - heading (lib/Developer/Dashboard/CronSchedule.pm:109)
- cron_match - heading (lib/Developer/Dashboard/CronSchedule.pm:119)
- cron_fields_match_now - heading (lib/Developer/Dashboard/CronSchedule.pm:157)
- cron_fields_within_window_now - heading (lib/Developer/Dashboard/CronSchedule.pm:176)
- cron_expression_matches_now - heading (lib/Developer/Dashboard/CronSchedule.pm:190)
- cron_expression_within_window_now - heading (lib/Developer/Dashboard/CronSchedule.pm:204)

### Developer::Dashboard::Crypto::PBKDF2 (2)

- native_available - heading (lib/Developer/Dashboard/Crypto/PBKDF2.pm:14)
- derive_sha256 - heading (lib/Developer/Dashboard/Crypto/PBKDF2.pm:28)

### Developer::Dashboard::DataHelper (2)

- j - heading (lib/Developer/Dashboard/DataHelper.pm:18)
- je - heading (lib/Developer/Dashboard/DataHelper.pm:26)

### Developer::Dashboard::DirEntries (1)

- sorted_dir_entries - heading (lib/Developer/Dashboard/DirEntries.pm:17)

### Developer::Dashboard::DockerCompose (9)

- new - heading (lib/Developer/Dashboard/DockerCompose.pm:25)
- resolve - heading (lib/Developer/Dashboard/DockerCompose.pm:102)
- disable_service - heading (lib/Developer/Dashboard/DockerCompose.pm:782)
- enable_service - heading (lib/Developer/Dashboard/DockerCompose.pm:808)
- enable_service_development - heading (lib/Developer/Dashboard/DockerCompose.pm:835)
- disable_service_development - heading (lib/Developer/Dashboard/DockerCompose.pm:861)
- list_services - heading (lib/Developer/Dashboard/DockerCompose.pm:888)
- run - heading (lib/Developer/Dashboard/DockerCompose.pm:927)
- run_streaming - heading (lib/Developer/Dashboard/DockerCompose.pm:968)

### Developer::Dashboard::Doctor (2)

- new - heading (lib/Developer/Dashboard/Doctor.pm:23)
- run - heading (lib/Developer/Dashboard/Doctor.pm:35)

### Developer::Dashboard::EnvAudit (5)

- clear - heading (lib/Developer/Dashboard/EnvAudit.pm:17)
- record - heading (lib/Developer/Dashboard/EnvAudit.pm:28)
- forget - heading (lib/Developer/Dashboard/EnvAudit.pm:46)
- key - heading (lib/Developer/Dashboard/EnvAudit.pm:60)
- keys - heading (lib/Developer/Dashboard/EnvAudit.pm:73)

### Developer::Dashboard::EnvInclude (1)

- include - heading (lib/Developer/Dashboard/EnvInclude.pm:24)

### Developer::Dashboard::EnvLoader (8)

- load_runtime_layers - heading (lib/Developer/Dashboard/EnvLoader.pm:27)
- load_skill_runtime_layers - heading (lib/Developer/Dashboard/EnvLoader.pm:79)
- load_skill_layers - heading (lib/Developer/Dashboard/EnvLoader.pm:96)
- load_skill_cli_layers - heading (lib/Developer/Dashboard/EnvLoader.pm:108)
- load_skill_layers_into_hash - heading (lib/Developer/Dashboard/EnvLoader.pm:148)
- load_files - heading (lib/Developer/Dashboard/EnvLoader.pm:188)
- inherited_key_names - heading (lib/Developer/Dashboard/EnvLoader.pm:268)
- load_files_into_hash - heading (lib/Developer/Dashboard/EnvLoader.pm:328)

### Developer::Dashboard::File (10)

- configure - heading (lib/Developer/Dashboard/File.pm:25)
- all - heading (lib/Developer/Dashboard/File.pm:41)
- exists - heading (lib/Developer/Dashboard/File.pm:52)
- read - heading (lib/Developer/Dashboard/File.pm:62)
- cat - heading (lib/Developer/Dashboard/File.pm:75)
- resolve - heading (lib/Developer/Dashboard/File.pm:84)
- write - heading (lib/Developer/Dashboard/File.pm:93)
- touch - heading (lib/Developer/Dashboard/File.pm:110)
- rm - heading (lib/Developer/Dashboard/File.pm:125)
- AUTOLOAD - heading (lib/Developer/Dashboard/File.pm:210)

### Developer::Dashboard::FileRegistry (25)

- new - heading (lib/Developer/Dashboard/FileRegistry.pm:18)
- paths - heading (lib/Developer/Dashboard/FileRegistry.pm:32)
- register_named_files - heading (lib/Developer/Dashboard/FileRegistry.pm:38)
- unregister_named_file - heading (lib/Developer/Dashboard/FileRegistry.pm:54)
- named_files - heading (lib/Developer/Dashboard/FileRegistry.pm:71)
- all_files - heading (lib/Developer/Dashboard/FileRegistry.pm:90)
- all_file_aliases - heading (lib/Developer/Dashboard/FileRegistry.pm:104)
- locate_files - heading (lib/Developer/Dashboard/FileRegistry.pm:122)
- locate_files_under - heading (lib/Developer/Dashboard/FileRegistry.pm:133)
- resolve_file - heading (lib/Developer/Dashboard/FileRegistry.pm:186)
- read - heading (lib/Developer/Dashboard/FileRegistry.pm:234)
- write - heading (lib/Developer/Dashboard/FileRegistry.pm:247)
- append - heading (lib/Developer/Dashboard/FileRegistry.pm:261)
- touch - heading (lib/Developer/Dashboard/FileRegistry.pm:275)
- remove - heading (lib/Developer/Dashboard/FileRegistry.pm:293)
- last_remove_error - heading (lib/Developer/Dashboard/FileRegistry.pm:309)
- prompt_log - heading (lib/Developer/Dashboard/FileRegistry.pm:315)
- collector_log - heading (lib/Developer/Dashboard/FileRegistry.pm:324)
- dashboard_log - heading (lib/Developer/Dashboard/FileRegistry.pm:333)
- global_config - heading (lib/Developer/Dashboard/FileRegistry.pm:342)
- dashboard_index - heading (lib/Developer/Dashboard/FileRegistry.pm:351)
- auth_log - heading (lib/Developer/Dashboard/FileRegistry.pm:360)
- web_pid - heading (lib/Developer/Dashboard/FileRegistry.pm:369)
- web_state - heading (lib/Developer/Dashboard/FileRegistry.pm:378)
- ajax_spawn_records_dir - heading (lib/Developer/Dashboard/FileRegistry.pm:393)

### Developer::Dashboard::FileSlurp (1)

- slurp_file - heading (lib/Developer/Dashboard/FileSlurp.pm:23)

### Developer::Dashboard::Folder (12)

- configure - heading (lib/Developer/Dashboard/Folder.pm:29)
- home - heading (lib/Developer/Dashboard/Folder.pm:42)
- tmp - heading (lib/Developer/Dashboard/Folder.pm:50)
- dd - heading (lib/Developer/Dashboard/Folder.pm:58)
- bookmarks - heading (lib/Developer/Dashboard/Folder.pm:67)
- configs - heading (lib/Developer/Dashboard/Folder.pm:76)
- all - heading (lib/Developer/Dashboard/Folder.pm:85)
- postman - heading (lib/Developer/Dashboard/Folder.pm:96)
- cd - heading (lib/Developer/Dashboard/Folder.pm:154)
- ls - heading (lib/Developer/Dashboard/Folder.pm:186)
- locate - heading (lib/Developer/Dashboard/Folder.pm:212)
- AUTOLOAD - heading (lib/Developer/Dashboard/Folder.pm:278)

### Developer::Dashboard::GoRoutine (11)

- reap_child - heading (lib/Developer/Dashboard/GoRoutine.pm:221)
- is_spawn_child - heading (lib/Developer/Dashboard/GoRoutine.pm:240)
- release_child - heading (lib/Developer/Dashboard/GoRoutine.pm:257)
- reap_any_exited - heading (lib/Developer/Dashboard/GoRoutine.pm:273)
- go - heading (lib/Developer/Dashboard/GoRoutine.pm:609)
- pump - heading (lib/Developer/Dashboard/GoRoutine.pm:738)
- wait_all - heading (lib/Developer/Dashboard/GoRoutine.pm:862)
- channel - heading (lib/Developer/Dashboard/GoRoutine.pm:891)
- choose - heading (lib/Developer/Dashboard/GoRoutine.pm:1725)
- context - heading (lib/Developer/Dashboard/GoRoutine.pm:1858)
- waitgroup - heading (lib/Developer/Dashboard/GoRoutine.pm:2012)

### Developer::Dashboard::GoRoutine::Channel (6)

- send - heading (lib/Developer/Dashboard/GoRoutine.pm:2112)
- receive - heading (lib/Developer/Dashboard/GoRoutine.pm:2124)
- close - heading (lib/Developer/Dashboard/GoRoutine.pm:2135)
- is_closed - heading (lib/Developer/Dashboard/GoRoutine.pm:2142)
- size - heading (lib/Developer/Dashboard/GoRoutine.pm:2157)
- capacity - heading (lib/Developer/Dashboard/GoRoutine.pm:2167)

### Developer::Dashboard::GoRoutine::Routine (9)

- is_running - heading (lib/Developer/Dashboard/GoRoutine.pm:2188)
- age - heading (lib/Developer/Dashboard/GoRoutine.pm:2193)
- kill - heading (lib/Developer/Dashboard/GoRoutine.pm:2200)
- timeout - heading (lib/Developer/Dashboard/GoRoutine.pm:2206)
- status - heading (lib/Developer/Dashboard/GoRoutine.pm:2219)
- error - heading (lib/Developer/Dashboard/GoRoutine.pm:2228)
- is_killed - heading (lib/Developer/Dashboard/GoRoutine.pm:2233)
- cancel_requested - heading (lib/Developer/Dashboard/GoRoutine.pm:2243)
- DESTROY - heading (lib/Developer/Dashboard/GoRoutine.pm:2251)

### Developer::Dashboard::GoRoutine::Transport::DBIProxy (2)

- AUTOLOAD - heading (lib/Developer/Dashboard/GoRoutine.pm:2277)
- DESTROY - heading (lib/Developer/Dashboard/GoRoutine.pm:2286)

### Developer::Dashboard::Handle (4)

- new - heading (lib/Developer/Dashboard/Handle.pm:23)
- paths - heading (lib/Developer/Dashboard/Handle.pm:34)
- run - heading (lib/Developer/Dashboard/Handle.pm:51)
- AUTOLOAD - heading (lib/Developer/Dashboard/Handle.pm:109)

### Developer::Dashboard::Handle::Proxy (1)

- AUTOLOAD - heading (lib/Developer/Dashboard/Handle.pm:198)

### Developer::Dashboard::Housekeeper (2)

- new - heading (lib/Developer/Dashboard/Housekeeper.pm:25)
- run - heading (lib/Developer/Dashboard/Housekeeper.pm:40)

### Developer::Dashboard::IndicatorStore (14)

- new - heading (lib/Developer/Dashboard/IndicatorStore.pm:76)
- set_indicator - heading (lib/Developer/Dashboard/IndicatorStore.pm:89)
- get_indicator - heading (lib/Developer/Dashboard/IndicatorStore.pm:184)
- list_indicators - heading (lib/Developer/Dashboard/IndicatorStore.pm:210)
- sync_collectors - heading (lib/Developer/Dashboard/IndicatorStore.pm:292)
- collectors_need_sync - heading (lib/Developer/Dashboard/IndicatorStore.pm:646)
- collector_indicator_candidate - heading (lib/Developer/Dashboard/IndicatorStore.pm:681)
- delete_indicator - heading (lib/Developer/Dashboard/IndicatorStore.pm:761)
- mark_stale - heading (lib/Developer/Dashboard/IndicatorStore.pm:792)
- is_stale - heading (lib/Developer/Dashboard/IndicatorStore.pm:804)
- refresh_core_indicators - heading (lib/Developer/Dashboard/IndicatorStore.pm:818)
- page_header_items - heading (lib/Developer/Dashboard/IndicatorStore.pm:1011)
- page_header_payload - heading (lib/Developer/Dashboard/IndicatorStore.pm:1067)
- prompt_status_icon - heading (lib/Developer/Dashboard/IndicatorStore.pm:1085)

### Developer::Dashboard::IndicatorStore::Watch (6)

- new - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:27)
- event_mask - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:52)
- configure - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:61)
- unchanged - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:122)
- last_error - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:246)
- close - heading (lib/Developer/Dashboard/IndicatorStore/Watch.pm:256)

### Developer::Dashboard::InternalCLI (10)

- helper_names - heading (lib/Developer/Dashboard/InternalCLI.pm:19)
- helper_aliases - heading (lib/Developer/Dashboard/InternalCLI.pm:32)
- canonical_helper_name - heading (lib/Developer/Dashboard/InternalCLI.pm:47)
- helper_path - heading (lib/Developer/Dashboard/InternalCLI.pm:61)
- dashboard_core_path - heading (lib/Developer/Dashboard/InternalCLI.pm:74)
- helper_content - heading (lib/Developer/Dashboard/InternalCLI.pm:85)
- ensure_helpers - heading (lib/Developer/Dashboard/InternalCLI.pm:101)
- ensure_dashboard_core - heading (lib/Developer/Dashboard/InternalCLI.pm:137)
- ensure_helper - heading (lib/Developer/Dashboard/InternalCLI.pm:159)
- dist_dir - heading (lib/Developer/Dashboard/InternalCLI.pm:755)

### Developer::Dashboard::JSON (6)

- json_encode - heading (lib/Developer/Dashboard/JSON.pm:26)
- json_canonical_boolean - heading (lib/Developer/Dashboard/JSON.pm:175)
- json_normalize_booleans - heading (lib/Developer/Dashboard/JSON.pm:205)
- json_encode_with_options - heading (lib/Developer/Dashboard/JSON.pm:246)
- json_decode - heading (lib/Developer/Dashboard/JSON.pm:267)
- json_decode_state - heading (lib/Developer/Dashboard/JSON.pm:290)

### Developer::Dashboard::PageDocument (15)

- new - heading (lib/Developer/Dashboard/PageDocument.pm:41)
- from_hash - heading (lib/Developer/Dashboard/PageDocument.pm:66)
- from_json - heading (lib/Developer/Dashboard/PageDocument.pm:76)
- from_instruction - heading (lib/Developer/Dashboard/PageDocument.pm:89)
- merge_state - heading (lib/Developer/Dashboard/PageDocument.pm:157)
- with_mode - heading (lib/Developer/Dashboard/PageDocument.pm:172)
- id - heading (lib/Developer/Dashboard/PageDocument.pm:182)
- mode - heading (lib/Developer/Dashboard/PageDocument.pm:191)
- as_hash - heading (lib/Developer/Dashboard/PageDocument.pm:200)
- canonical_json - heading (lib/Developer/Dashboard/PageDocument.pm:222)
- canonical_instruction - heading (lib/Developer/Dashboard/PageDocument.pm:231)
- legacy_instruction - heading (lib/Developer/Dashboard/PageDocument.pm:240)
- instruction_text - heading (lib/Developer/Dashboard/PageDocument.pm:275)
- render_template - heading (lib/Developer/Dashboard/PageDocument.pm:282)
- render_html - heading (lib/Developer/Dashboard/PageDocument.pm:288)

### Developer::Dashboard::PageResolver (6)

- new - heading (lib/Developer/Dashboard/PageResolver.pm:17)
- list_pages - heading (lib/Developer/Dashboard/PageResolver.pm:41)
- load_named_page - heading (lib/Developer/Dashboard/PageResolver.pm:87)
- resolution_report - heading (lib/Developer/Dashboard/PageResolver.pm:145)
- providers - heading (lib/Developer/Dashboard/PageResolver.pm:160)
- load_provider_page - heading (lib/Developer/Dashboard/PageResolver.pm:185)

### Developer::Dashboard::PageRuntime (5)

- new - heading (lib/Developer/Dashboard/PageRuntime.pm:49)
- prepare_page - heading (lib/Developer/Dashboard/PageRuntime.pm:62)
- run_code_blocks - heading (lib/Developer/Dashboard/PageRuntime.pm:88)
- stream_code_block - heading (lib/Developer/Dashboard/PageRuntime.pm:618)
- stream_saved_ajax_file - heading (lib/Developer/Dashboard/PageRuntime.pm:690)

### Developer::Dashboard::PageRuntime::StreamHandle (4)

- TIEHANDLE - heading (lib/Developer/Dashboard/PageRuntime/StreamHandle.pm:12)
- PRINT - heading (lib/Developer/Dashboard/PageRuntime/StreamHandle.pm:21)
- PRINTF - heading (lib/Developer/Dashboard/PageRuntime/StreamHandle.pm:31)
- CLOSE - heading (lib/Developer/Dashboard/PageRuntime/StreamHandle.pm:41)

### Developer::Dashboard::PageStore (13)

- new - heading (lib/Developer/Dashboard/PageStore.pm:42)
- page_file - heading (lib/Developer/Dashboard/PageStore.pm:52)
- save_page - heading (lib/Developer/Dashboard/PageStore.pm:62)
- load_saved_page - heading (lib/Developer/Dashboard/PageStore.pm:85)
- load_nav_fragment - heading (lib/Developer/Dashboard/PageStore.pm:161)
- read_saved_entry - heading (lib/Developer/Dashboard/PageStore.pm:298)
- load_transient_page - heading (lib/Developer/Dashboard/PageStore.pm:309)
- encode_page - heading (lib/Developer/Dashboard/PageStore.pm:321)
- editable_url - heading (lib/Developer/Dashboard/PageStore.pm:336)
- render_url - heading (lib/Developer/Dashboard/PageStore.pm:345)
- source_url - heading (lib/Developer/Dashboard/PageStore.pm:354)
- list_saved_pages - heading (lib/Developer/Dashboard/PageStore.pm:363)
- migrate_legacy_json_pages - heading (lib/Developer/Dashboard/PageStore.pm:387)

### Developer::Dashboard::PathIdentity (1)

- current_working_directory - heading (lib/Developer/Dashboard/PathIdentity.pm:20)

### Developer::Dashboard::PathRegistry (82)

- new - heading (lib/Developer/Dashboard/PathRegistry.pm:42)
- new_from_all_folders - heading (lib/Developer/Dashboard/PathRegistry.pm:64)
- home - heading (lib/Developer/Dashboard/PathRegistry.pm:74)
- app_name - heading (lib/Developer/Dashboard/PathRegistry.pm:80)
- register_named_paths - heading (lib/Developer/Dashboard/PathRegistry.pm:86)
- unregister_named_path - heading (lib/Developer/Dashboard/PathRegistry.pm:100)
- named_paths - heading (lib/Developer/Dashboard/PathRegistry.pm:119)
- runtime_root - heading (lib/Developer/Dashboard/PathRegistry.pm:140)
- home_runtime_root - heading (lib/Developer/Dashboard/PathRegistry.pm:161)
- home_runtime_path - heading (lib/Developer/Dashboard/PathRegistry.pm:231)
- project_runtime_root - heading (lib/Developer/Dashboard/PathRegistry.pm:240)
- runtime_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:253)
- alias_cache_key - heading (lib/Developer/Dashboard/PathRegistry.pm:269)
- runtime_layers - heading (lib/Developer/Dashboard/PathRegistry.pm:285)
- state_root - heading (lib/Developer/Dashboard/PathRegistry.pm:310)
- state_root_key - heading (lib/Developer/Dashboard/PathRegistry.pm:328)
- state_base_root - heading (lib/Developer/Dashboard/PathRegistry.pm:337)
- cache_root - heading (lib/Developer/Dashboard/PathRegistry.pm:351)
- home_cache_root - heading (lib/Developer/Dashboard/PathRegistry.pm:364)
- logs_root - heading (lib/Developer/Dashboard/PathRegistry.pm:373)
- dashboards_root - heading (lib/Developer/Dashboard/PathRegistry.pm:382)
- dashboards_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:394)
- dashboards_layers - heading (lib/Developer/Dashboard/PathRegistry.pm:406)
- bookmarks - heading (lib/Developer/Dashboard/PathRegistry.pm:418)
- bookmarks_root - heading (lib/Developer/Dashboard/PathRegistry.pm:427)
- all_paths - heading (lib/Developer/Dashboard/PathRegistry.pm:436)
- all_path_aliases - heading (lib/Developer/Dashboard/PathRegistry.pm:484)
- cli_root - heading (lib/Developer/Dashboard/PathRegistry.pm:508)
- cli_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:517)
- cli_layers - heading (lib/Developer/Dashboard/PathRegistry.pm:527)
- skills_root - heading (lib/Developer/Dashboard/PathRegistry.pm:536)
- skills_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:546)
- validated_path_segments - heading (lib/Developer/Dashboard/PathRegistry.pm:574)
- skill_root - heading (lib/Developer/Dashboard/PathRegistry.pm:590)
- skill_layers - heading (lib/Developer/Dashboard/PathRegistry.pm:607)
- skill_roots_for - heading (lib/Developer/Dashboard/PathRegistry.pm:660)
- installed_skill_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:705)
- installed_skill_entries - heading (lib/Developer/Dashboard/PathRegistry.pm:730)
- nested_skill_dir_chain - heading (lib/Developer/Dashboard/PathRegistry.pm:783)
- nested_skill_entries - heading (lib/Developer/Dashboard/PathRegistry.pm:818)
- skill_config_write_location - heading (lib/Developer/Dashboard/PathRegistry.pm:925)
- installed_skill_docker_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:968)
- installed_skill_docker_roots_for_runtime - heading (lib/Developer/Dashboard/PathRegistry.pm:977)
- collectors_root - heading (lib/Developer/Dashboard/PathRegistry.pm:990)
- collectors_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:999)
- indicators_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1010)
- indicators_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1019)
- sessions_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1030)
- sessions_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1039)
- temp_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1248)
- config_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1258)
- config_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1274)
- config_layers - heading (lib/Developer/Dashboard/PathRegistry.pm:1296)
- auth_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1342)
- auth_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1351)
- repo_dashboard_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1360)
- users_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1369)
- users_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1378)
- runtime_local_lib_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1388)
- current_project_root - heading (lib/Developer/Dashboard/PathRegistry.pm:1397)
- current_working_directory - heading (lib/Developer/Dashboard/PathRegistry.pm:1409)
- getcwd - heading (lib/Developer/Dashboard/PathRegistry.pm:1425)
- cwd - heading (lib/Developer/Dashboard/PathRegistry.pm:1434)
- project_root_for - heading (lib/Developer/Dashboard/PathRegistry.pm:1443)
- workspace_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1464)
- project_roots - heading (lib/Developer/Dashboard/PathRegistry.pm:1473)
- resolve_dir - heading (lib/Developer/Dashboard/PathRegistry.pm:1507)
- resolve_any - heading (lib/Developer/Dashboard/PathRegistry.pm:1535)
- ls - heading (lib/Developer/Dashboard/PathRegistry.pm:1549)
- with_dir - heading (lib/Developer/Dashboard/PathRegistry.pm:1570)
- locate_projects - heading (lib/Developer/Dashboard/PathRegistry.pm:1586)
- locate_dirs_under - heading (lib/Developer/Dashboard/PathRegistry.pm:1624)
- collector_dir - heading (lib/Developer/Dashboard/PathRegistry.pm:1682)
- indicator_dir - heading (lib/Developer/Dashboard/PathRegistry.pm:1692)
- ensure_dir - heading (lib/Developer/Dashboard/PathRegistry.pm:1702)
- is_home_runtime_path - heading (lib/Developer/Dashboard/PathRegistry.pm:1711)
- runtime_layer_root_for - heading (lib/Developer/Dashboard/PathRegistry.pm:1754)
- is_runtime_layer_path - heading (lib/Developer/Dashboard/PathRegistry.pm:1794)
- secure_dir_permissions - heading (lib/Developer/Dashboard/PathRegistry.pm:1950)
- secure_file_permissions - heading (lib/Developer/Dashboard/PathRegistry.pm:1993)
- secure_path_permissions - heading (lib/Developer/Dashboard/PathRegistry.pm:2016)
- atomic_write_secure - heading (lib/Developer/Dashboard/PathRegistry.pm:2059)

### Developer::Dashboard::PathsRegistryArg (1)

- require_paths_arg - heading (lib/Developer/Dashboard/PathsRegistryArg.pm:18)

### Developer::Dashboard::PerlEnv (10)

- path_separator - heading (lib/Developer/Dashboard/PerlEnv.pm:19)
- current_perl_bin_dir - heading (lib/Developer/Dashboard/PerlEnv.pm:30)
- current_shell_bin_dir - heading (lib/Developer/Dashboard/PerlEnv.pm:50)
- core_inc_paths - heading (lib/Developer/Dashboard/PerlEnv.pm:77)
- dashboard_lib_roots - heading (lib/Developer/Dashboard/PerlEnv.pm:96)
- perl5lib_list - heading (lib/Developer/Dashboard/PerlEnv.pm:130)
- perl5lib_env - heading (lib/Developer/Dashboard/PerlEnv.pm:197)
- path_with_current_perl - heading (lib/Developer/Dashboard/PerlEnv.pm:211)
- dashboard_child_env - heading (lib/Developer/Dashboard/PerlEnv.pm:235)
- bootstrap_perl5lib - heading (lib/Developer/Dashboard/PerlEnv.pm:256)

### Developer::Dashboard::Platform (21)

- is_windows - heading (lib/Developer/Dashboard/Platform.pm:54)
- is_real_windows - heading (lib/Developer/Dashboard/Platform.pm:65)
- serve_platform - heading (lib/Developer/Dashboard/Platform.pm:76)
- serve_fork_safety_guard - heading (lib/Developer/Dashboard/Platform.pm:93)
- guard_serve_entry - heading (lib/Developer/Dashboard/Platform.pm:116)
- passwd_user_name - heading (lib/Developer/Dashboard/Platform.pm:176)
- passwd_home_directory - heading (lib/Developer/Dashboard/Platform.pm:186)
- system_menu_instance_lock_path - heading (lib/Developer/Dashboard/Platform.pm:214)
- windows_acl_is_owner_only - heading (lib/Developer/Dashboard/Platform.pm:378)
- windows_acl_set_owner_only - heading (lib/Developer/Dashboard/Platform.pm:419)
- windows_acl_can_set_owner_only - heading (lib/Developer/Dashboard/Platform.pm:464)
- effective_mode_octal - heading (lib/Developer/Dashboard/Platform.pm:502)
- native_shell_name - heading (lib/Developer/Dashboard/Platform.pm:516)
- normalize_shell_name - heading (lib/Developer/Dashboard/Platform.pm:537)
- shell_command_argv - heading (lib/Developer/Dashboard/Platform.pm:553)
- command_in_path - heading (lib/Developer/Dashboard/Platform.pm:570)
- command_in_path_direct - heading (lib/Developer/Dashboard/Platform.pm:620)
- is_runnable_file - heading (lib/Developer/Dashboard/Platform.pm:642)
- resolve_runnable_file - heading (lib/Developer/Dashboard/Platform.pm:652)
- command_argv_for_path - heading (lib/Developer/Dashboard/Platform.pm:678)
- shell_quote_for - heading (lib/Developer/Dashboard/Platform.pm:747)

### Developer::Dashboard::Platform::TempSteward (3)

- registry_root - heading (lib/Developer/Dashboard/Platform/TempSteward.pm:70)
- register - heading (lib/Developer/Dashboard/Platform/TempSteward.pm:308)
- steward_main - heading (lib/Developer/Dashboard/Platform/TempSteward.pm:371)

### Developer::Dashboard::Prompt (3)

- new - heading (lib/Developer/Dashboard/Prompt.pm:21)
- render - heading (lib/Developer/Dashboard/Prompt.pm:36)
- render_tmux_status - heading (lib/Developer/Dashboard/Prompt.pm:97)

### Developer::Dashboard::Runtime::Result (16)

- current - heading (lib/Developer/Dashboard/Runtime/Result.pm:36)
- set_current - heading (lib/Developer/Dashboard/Runtime/Result.pm:50)
- clear_current - heading (lib/Developer/Dashboard/Runtime/Result.pm:61)
- last_result - heading (lib/Developer/Dashboard/Runtime/Result.pm:69)
- set_last_result - heading (lib/Developer/Dashboard/Runtime/Result.pm:83)
- clear_last_result - heading (lib/Developer/Dashboard/Runtime/Result.pm:96)
- stop_requested - heading (lib/Developer/Dashboard/Runtime/Result.pm:105)
- names - heading (lib/Developer/Dashboard/Runtime/Result.pm:124)
- has - heading (lib/Developer/Dashboard/Runtime/Result.pm:132)
- entry - heading (lib/Developer/Dashboard/Runtime/Result.pm:142)
- stdout - heading (lib/Developer/Dashboard/Runtime/Result.pm:153)
- stderr - heading (lib/Developer/Dashboard/Runtime/Result.pm:164)
- exit_code - heading (lib/Developer/Dashboard/Runtime/Result.pm:175)
- last_name - heading (lib/Developer/Dashboard/Runtime/Result.pm:186)
- last_entry - heading (lib/Developer/Dashboard/Runtime/Result.pm:195)
- report - heading (lib/Developer/Dashboard/Runtime/Result.pm:204)

### Developer::Dashboard::RuntimeManager (17)

- new - heading (lib/Developer/Dashboard/RuntimeManager.pm:58)
- start_web - heading (lib/Developer/Dashboard/RuntimeManager.pm:80)
- serve_ssl_backend_foreground - heading (lib/Developer/Dashboard/RuntimeManager.pm:384)
- running_web - heading (lib/Developer/Dashboard/RuntimeManager.pm:865)
- stop_web - heading (lib/Developer/Dashboard/RuntimeManager.pm:970)
- start_collectors - heading (lib/Developer/Dashboard/RuntimeManager.pm:2733)
- start_named_collector - heading (lib/Developer/Dashboard/RuntimeManager.pm:2809)
- serve_all - heading (lib/Developer/Dashboard/RuntimeManager.pm:2876)
- stop_collectors - heading (lib/Developer/Dashboard/RuntimeManager.pm:2951)
- stop_all - heading (lib/Developer/Dashboard/RuntimeManager.pm:3201)
- restart_all - heading (lib/Developer/Dashboard/RuntimeManager.pm:3213)
- stop_target - heading (lib/Developer/Dashboard/RuntimeManager.pm:3249)
- restart_target - heading (lib/Developer/Dashboard/RuntimeManager.pm:3312)
- stop_progress_tasks - heading (lib/Developer/Dashboard/RuntimeManager.pm:4989)
- restart_progress_tasks - heading (lib/Developer/Dashboard/RuntimeManager.pm:5020)
- web_state - heading (lib/Developer/Dashboard/RuntimeManager.pm:5062)
- web_log - heading (lib/Developer/Dashboard/RuntimeManager.pm:5322)

### Developer::Dashboard::SeedSync (3)

- content_md5 - heading (lib/Developer/Dashboard/SeedSync.pm:15)
- same_content_md5 - heading (lib/Developer/Dashboard/SeedSync.pm:25)
- file_matches_content_md5 - heading (lib/Developer/Dashboard/SeedSync.pm:34)

### Developer::Dashboard::SessionStore (6)

- new - heading (lib/Developer/Dashboard/SessionStore.pm:20)
- create - heading (lib/Developer/Dashboard/SessionStore.pm:30)
- get - heading (lib/Developer/Dashboard/SessionStore.pm:88)
- delete - heading (lib/Developer/Dashboard/SessionStore.pm:104)
- from_cookie - heading (lib/Developer/Dashboard/SessionStore.pm:115)
- sweep_expired - heading (lib/Developer/Dashboard/SessionStore.pm:189)

### Developer::Dashboard::SkillDispatcher (24)

- new - heading (lib/Developer/Dashboard/SkillDispatcher.pm:37)
- DESTROY - heading (lib/Developer/Dashboard/SkillDispatcher.pm:51)
- dispatch - heading (lib/Developer/Dashboard/SkillDispatcher.pm:73)
- exec_command - heading (lib/Developer/Dashboard/SkillDispatcher.pm:140)
- execute_hooks - heading (lib/Developer/Dashboard/SkillDispatcher.pm:197)
- get_skill_config - heading (lib/Developer/Dashboard/SkillDispatcher.pm:816)
- config_fragment - heading (lib/Developer/Dashboard/SkillDispatcher.pm:845)
- get_skill_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:857)
- command_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:868)
- command_spec - heading (lib/Developer/Dashboard/SkillDispatcher.pm:881)
- command_hook_paths - heading (lib/Developer/Dashboard/SkillDispatcher.pm:892)
- route_response - heading (lib/Developer/Dashboard/SkillDispatcher.pm:920)
- skill_nav_pages - heading (lib/Developer/Dashboard/SkillDispatcher.pm:959)
- all_skill_nav_pages - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1001)
- all_skill_nav_literal_items_html - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1048)
- skill_env - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1602)
- resolve_route_segments - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1725)
- skill_route_spec - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1964)
- skill_ajax_route_spec - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1975)
- resolve_custom_route_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:1984)
- resolve_ajax_route_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:2039)
- skill_ajax_file_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:2239)
- skill_static_roots - heading (lib/Developer/Dashboard/SkillDispatcher.pm:2259)
- skill_static_file_path - heading (lib/Developer/Dashboard/SkillDispatcher.pm:2275)

### Developer::Dashboard::SkillManager (17)

- new - heading (lib/Developer/Dashboard/SkillManager.pm:42)
- install_progress_tasks - heading (lib/Developer/Dashboard/SkillManager.pm:67)
- dependency_progress_tasks_for_skill_path - heading (lib/Developer/Dashboard/SkillManager.pm:92)
- install_progress_tasks_for_sources - heading (lib/Developer/Dashboard/SkillManager.pm:104)
- install - heading (lib/Developer/Dashboard/SkillManager.pm:125)
- install_many - heading (lib/Developer/Dashboard/SkillManager.pm:151)
- install_from_ddfiles - heading (lib/Developer/Dashboard/SkillManager.pm:189)
- install_registered_skills - heading (lib/Developer/Dashboard/SkillManager.pm:230)
- registered_skill_sources - heading (lib/Developer/Dashboard/SkillManager.pm:262)
- uninstall - heading (lib/Developer/Dashboard/SkillManager.pm:274)
- update - heading (lib/Developer/Dashboard/SkillManager.pm:315)
- enable - heading (lib/Developer/Dashboard/SkillManager.pm:346)
- disable - heading (lib/Developer/Dashboard/SkillManager.pm:371)
- list - heading (lib/Developer/Dashboard/SkillManager.pm:397)
- get_skill_path - heading (lib/Developer/Dashboard/SkillManager.pm:413)
- is_enabled - heading (lib/Developer/Dashboard/SkillManager.pm:428)
- usage - heading (lib/Developer/Dashboard/SkillManager.pm:439)

### Developer::Dashboard::System::Menu (5)

- menu - heading (lib/Developer/Dashboard/System/Menu.pm:23)
- run - heading (lib/Developer/Dashboard/System/Menu.pm:64)
- item - heading (lib/Developer/Dashboard/System/Menu.pm:262)
- remove - heading (lib/Developer/Dashboard/System/Menu.pm:269)
- stop - heading (lib/Developer/Dashboard/System/Menu.pm:301)

### Developer::Dashboard::System::Menu::Item (5)

- name - heading (lib/Developer/Dashboard/System/Menu.pm:422)
- icon - heading (lib/Developer/Dashboard/System/Menu.pm:424)
- payloads - heading (lib/Developer/Dashboard/System/Menu.pm:431)
- menu - heading (lib/Developer/Dashboard/System/Menu.pm:438)
- remove - heading (lib/Developer/Dashboard/System/Menu.pm:440)

### Developer::Dashboard::SystemMenu (3)

- wire_items - heading (lib/Developer/Dashboard/SystemMenu.pm:1325)
- refresh_summary - heading (lib/Developer/Dashboard/SystemMenu.pm:1576)
- items_for_platform - heading (lib/Developer/Dashboard/SystemMenu.pm:1718)

### Developer::Dashboard::SystemMenu::Runner (4)

- new - heading (lib/Developer/Dashboard/SystemMenu/Runner.pm:31)
- start - heading (lib/Developer/Dashboard/SystemMenu/Runner.pm:81)
- stop - heading (lib/Developer/Dashboard/SystemMenu/Runner.pm:1029)
- run_with - heading (lib/Developer/Dashboard/SystemMenu/Runner.pm:1102)

### Developer::Dashboard::UpdateManager (3)

- new - heading (lib/Developer/Dashboard/UpdateManager.pm:19)
- updates_dir - heading (lib/Developer/Dashboard/UpdateManager.pm:38)
- run - heading (lib/Developer/Dashboard/UpdateManager.pm:47)

### Developer::Dashboard::Web::App (32)

- new - heading (lib/Developer/Dashboard/Web/App.pm:41)
- DESTROY - heading (lib/Developer/Dashboard/Web/App.pm:68)
- handle - heading (lib/Developer/Dashboard/Web/App.pm:747)
- authorize_request - heading (lib/Developer/Dashboard/Web/App.pm:840)
- dispatch_request - heading (lib/Developer/Dashboard/Web/App.pm:894)
- login_response - heading (lib/Developer/Dashboard/Web/App.pm:1099)
- logout_response - heading (lib/Developer/Dashboard/Web/App.pm:1127)
- authorized_login_redirect_response - heading (lib/Developer/Dashboard/Web/App.pm:1165)
- root_response - heading (lib/Developer/Dashboard/Web/App.pm:1179)
- apps_redirect_response - heading (lib/Developer/Dashboard/Web/App.pm:1262)
- legacy_ajax_response - heading (lib/Developer/Dashboard/Web/App.pm:1276)
- legacy_ajax_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1292)
- skill_ajax_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1310)
- prefixed_ajax_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1343)
- status_response - heading (lib/Developer/Dashboard/Web/App.pm:1367)
- jquery_js_response - heading (lib/Developer/Dashboard/Web/App.pm:1390)
- websocket_js_response - heading (lib/Developer/Dashboard/Web/App.pm:1406)
- marked_js_response - heading (lib/Developer/Dashboard/Web/App.pm:1498)
- tiff_js_response - heading (lib/Developer/Dashboard/Web/App.pm:1507)
- favicon_response - heading (lib/Developer/Dashboard/Web/App.pm:1518)
- loading_image_response - heading (lib/Developer/Dashboard/Web/App.pm:1536)
- static_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1545)
- prefixed_static_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1561)
- legacy_app_response - heading (lib/Developer/Dashboard/Web/App.pm:1586)
- skill_route_response - heading (lib/Developer/Dashboard/Web/App.pm:1604)
- skill_static_file_response - heading (lib/Developer/Dashboard/Web/App.pm:1630)
- transient_action_response - heading (lib/Developer/Dashboard/Web/App.pm:1649)
- page_source_response - heading (lib/Developer/Dashboard/Web/App.pm:1686)
- page_edit_post_response - heading (lib/Developer/Dashboard/Web/App.pm:1714)
- page_edit_response - heading (lib/Developer/Dashboard/Web/App.pm:1765)
- page_action_response - heading (lib/Developer/Dashboard/Web/App.pm:1792)
- ajax_singleton_stop_response - heading (lib/Developer/Dashboard/Web/App.pm:4590)

### Developer::Dashboard::Web::DancerApp (1)

- build_psgi_app - heading (lib/Developer/Dashboard/Web/DancerApp.pm:20)

### Developer::Dashboard::Web::Server (8)

- new - heading (lib/Developer/Dashboard/Web/Server.pm:36)
- run - heading (lib/Developer/Dashboard/Web/Server.pm:73)
- start_daemon - heading (lib/Developer/Dashboard/Web/Server.pm:181)
- listening_url - heading (lib/Developer/Dashboard/Web/Server.pm:222)
- serve_daemon - heading (lib/Developer/Dashboard/Web/Server.pm:235)
- psgi_app - heading (lib/Developer/Dashboard/Web/Server.pm:248)
- generate_self_signed_cert - heading (lib/Developer/Dashboard/Web/Server.pm:1334)
- get_ssl_cert_paths - heading (lib/Developer/Dashboard/Web/Server.pm:1543)

### Developer::Dashboard::Web::Server::Daemon (5)

- new - heading (lib/Developer/Dashboard/Web/Server/Daemon.pm:12)
- sockhost - heading (lib/Developer/Dashboard/Web/Server/Daemon.pm:26)
- sockport - heading (lib/Developer/Dashboard/Web/Server/Daemon.pm:34)
- internal_sockhost - heading (lib/Developer/Dashboard/Web/Server/Daemon.pm:42)
- internal_sockport - heading (lib/Developer/Dashboard/Web/Server/Daemon.pm:50)

### Developer::Dashboard::Web::StarmanHandler (1)

- run - heading (lib/Developer/Dashboard/Web/StarmanHandler.pm:22)

### Developer::Dashboard::Web::StarmanServer (2)

- set_close_hook - heading (lib/Developer/Dashboard/Web/StarmanServer.pm:24)
- pre_server_close_hook - heading (lib/Developer/Dashboard/Web/StarmanServer.pm:42)

### Developer::Dashboard::WebSocket (5)

- new - heading (lib/Developer/Dashboard/WebSocket.pm:64)
- start - heading (lib/Developer/Dashboard/WebSocket.pm:111)
- stop - heading (lib/Developer/Dashboard/WebSocket.pm:239)
- port - heading (lib/Developer/Dashboard/WebSocket.pm:256)
- producer_count - heading (lib/Developer/Dashboard/WebSocket.pm:270)

### Developer::Dashboard::WriteSequence (2)

- destination_state_root - heading (lib/Developer/Dashboard/WriteSequence.pm:42)
- next_write_number - heading (lib/Developer/Dashboard/WriteSequence.pm:82)

### Developer::Dashboard::Zipper (6)

- zip - heading (lib/Developer/Dashboard/Zipper.pm:27)
- unzip - heading (lib/Developer/Dashboard/Zipper.pm:41)
- acmdx - heading (lib/Developer/Dashboard/Zipper.pm:51)
- Ajax - heading (lib/Developer/Dashboard/Zipper.pm:90)
- saved_ajax_file_path - heading (lib/Developer/Dashboard/Zipper.pm:190)
- load_saved_ajax_code - heading (lib/Developer/Dashboard/Zipper.pm:201)

### env (1)

- include - heading (lib/Developer/Dashboard.pm:65)

## Issue 588 section 4: enumerated edges, dead modules

- The module lists and edges in docs/wiki/Architecture.md are a
  dated textual scan at cdf579729, with method and limits stated on
  that page: code minus POD, __END__ or __DATA__ tail and full-line
  comments, strings kept, full package names only, column-0
  `sub new` constructors, `require_paths_arg` users, modules with no
  production reference, and two-module mutual references. Every
  load-only mark in the snapshot was checked against source and is
  a bare or empty use. At cdf579729: 91 modules, 30 constructors,
  7 guard users, and no production reference for File, SKILLS and
  UpdateManager. No enumerator script ships with this documentation
  and there is no script to run; if a standing gate is wanted it is
  separate pair work. The snapshot is hand-maintained text between
  the module-snapshot markers now: when the source moves it is
  re-derived whole by the stated method at a named commit and the
  text edited to match, never single lists patched on their own.
- Dead in production, documented as dead on the wiki pages:
  UpdateManager, CLI::SeededPages (a string match in InternalCLI is
  its only production reference; no live caller), the Prompt
  renderer, File, and PageResolver's required-but-unused actions.
- A full POD-versus-code audit of all 91 modules was not part of the
  hostile read and is not claimed here; heading counts above are
  heading presence, not prose accuracy.
