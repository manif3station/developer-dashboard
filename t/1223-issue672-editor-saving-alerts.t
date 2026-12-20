# Issue 672 pins, alert half: a refused save names its cause
# only when the cause is known.
#
# Ryan rulings 19 Dec 2026 (issue comment 7871896871): the
# no-BOOKMARK words key on the structured JSON error exactly
# "no BOOKMARK to save", never on 409 alone; the alerting
# carriers only are in scope (blur autosave and the Save page
# fetch - pagehide beacon and Play's form submit are named
# exclusions, no alert is possible there); existing refused
# text suppression stands; an invalid-id BOOKMARK keeps the
# generic alert and must never draw the no-BOOKMARK words;
# session-expired words stand as they are.
#
# NEW EVIDENCE, parent verified 19 Dec 2026, and it changes
# what these pins may assume: on a default install a root
# no-id autosave never reaches the 409 JSON at all. The
# transient refusal answers first, 403 text/plain
# (App.pm root_response, the no-id check before the autosave
# ack), and DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS is needed
# to meet the 409. So the ruling's premise "no server change
# needed at this master" is false for the default install -
# the exact install whose first saving experience the ticket
# exists to fix. These pins encode the acceptance criterion
# honestly and judge words, not mechanism: the no-BOOKMARK
# cells run in BOTH environment states and expect the exact
# R4 words in each, feeding the client the real server answer
# of that state, whatever it becomes. How the default state
# is made distinguishable was Ryan's ruling to make, and he
# made it 19 Dec 2026, narrowest consistent road: for the
# dd_autosave=1 no-id post only, keep the default refusal
# status 403 and return the structured autosave ack JSON with
# error exactly "no BOOKMARK to save"; beside it, 651 as merged
# refuses a form post into the editor standing (403 HTML, notice,
# typed whole, unsaved) and only a query-string instruction keeps
# the plain 403 words; the
# transient-allowed road stays as it stands (409, same JSON).
# The client keys R4 on that exact JSON error only, never on
# 403 or 409 alone, never on client BOOKMARK state alone. No
# accept or refuse change. Lena's pin attack at f52c89df
# found the first cut did not force any of that - server
# shape unpinned, and every fault injection over a
# BOOKMARK-carrying text, so a client-state mutant greened
# the file whole. This round pins the server shape exact on
# every road, autosave absent and other-valued included, and
# runs the fault injections over a no-BOOKMARK text too:
# 500, lost, 401, a different JSON error at 403, extra-words
# and shortened near misses of the exact error, and the
# exact words as plain text, none of which may draw R4.
#
# Harness, and its stated limit. t/1191's real bridge was
# considered first: it is some thirteen thousand lines, its
# driver scenarios are woven through a virtual clock and a
# loopback bridge, and 627 and 631 both modify the same
# ddFetchAutosave failure handling, so a 672 scenario inside
# it would conflict in the very file those branches rewrite.
# This file instead captures the real app's own answers in
# process - default root, transient-allowed root, empty
# BOOKMARK, skill 409, invalid id, and the success ack, each
# the exact status, content type and body the server gave
# the exact autosave post - and hands them to ddFetchAutosave
# lifted from the page as served, with every page function
# its body calls lifted beside it, so a helper the fix adds
# runs as it ships. Only the seats beside it are stood in
# for: composition, the unsaved judge, the form encoding,
# timers and navigation. Labelled fault injections stand
# apart and say so: a 500, a lost answer, a 409 carrying a
# different JSON error (the 627 shape in kind, never claimed
# in spelling), and a 401, over an instruction WITH a
# BOOKMARK and again over one WITHOUT, so no road - server
# error, status alone or client state - may blame the
# BOOKMARK for a failure whose cause is not known. The limit, plainly: the assembled DOM
# is not driven here, so "the edit is still here" is judged
# as the standing instruction text unchanged through the
# refusal and saved without retyping once a BOOKMARK joins
# it, the disk proving the marker; the DOM itself, blur
# wiring and suppression are t/1191's ground and unchanged
# by this ticket (R8). Eyeball and screenshots are proof
# work, not pins.
#
# Excluded from the CPAN release beside t/1191 and t/1170:
# node is a test leg here, never a shipped dependency. The
# guide half, CPAN-safe, is t/1222.
#
# Run record, master cd054387009f, before implementation,
# after Lena's attack round: 33 tests, exactly 7 red -
# 3-4 (default and empty no-id answers still plain 403,
# not the ruled JSON), 13-16 and 30 (the generic alert
# where R4 is owed: default blur, allowed blur, default
# Save fetch, empty BOOKMARK, refused then saved). Green:
# transient-allowed 409 JSON exact, non-autosave and
# dd_autosave=2 plain 403 word for word (at that base; 651 has
# since made both the refused editor, trued below), skill, invalid,
# every with- and no-BOOKMARK fault injection (500, lost,
# 401 session, different JSON error, extra-words and
# shortened near misses, exact words plain), and success.
# The no-BOOKMARK controls are green today by design: they
# exist to red the client-state, status-alone and substring
# fix shapes, not the unfixed client.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Platform qw(command_in_path_direct);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

plan tests => 34;

my $R4 =
    'Save failed: this page has no BOOKMARK yet. Add a BOOKMARK '
  . 'first - it names the page and where it is saved - then save '
  . 'again. The edit is still here.';
my $GENERIC = 'Save failed: the edit could not be saved.';
my $SESSION =
    'Save failed: your session has expired. Sign in again, then '
  . 'Save or Play - the edit is still here.';
# Issue 631 as merged: a 5xx or a lost answer confirmed
# nothing either way, so it may claim neither a refusal nor
# a cause. Only an explicit 4xx refusal keeps the generic
# words above, and only the exact JSON error draws R4.
my $UNKNOWN =
    'Save failed: no answer came back, so the save was not '
  . 'confirmed and whether the edit was stored is unknown. '
  . 'The edit is still here - Save or Play to try again.';
my $SEP = ':' . ( '-' x 80 ) . ':';

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _request {
    my (%args) = @_;
    my $r = $app->handle(
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
        %args,
    );
    return [ $r->[0] + 0, $r->[1], _drain( $r->[2] ) // '' ];
}

sub _escape {
    my ($text) = @_;
    $text =~ s/([^A-Za-z0-9\-._~])/sprintf '%%%02X', ord $1/ge;
    return $text;
}

sub _autosave {
    my ( $path, $instruction ) = @_;
    return _request(
        path   => $path,
        method => 'POST',
        body   => 'mode=edit&dd_autosave=1&instruction=' . _escape($instruction),
    );
}

my $editor = _request( path => '/' );
is( $editor->[0], 200, 'premise: the fresh editor serves, its script the one lifted' );
ok( index( $editor->[2], 'function ddFetchAutosave' ) >= 0,
    'premise: the served page carries ddFetchAutosave' );

# The real answers, each to the exact autosave post the client
# makes. One edit, one marker, throughout: the success cell
# adds a BOOKMARK to the refused text and retypes nothing.
my $no_bookmark = "TITLE: Alert 672\n$SEP\nHTML: <p>alert-672-marker</p>\n";
my $empty       = "TITLE: Alert 672\n$SEP\nBOOKMARK:\n$SEP\nHTML: <p>alert-672-marker</p>\n";
my $with        = "TITLE: Alert 672\n$SEP\nBOOKMARK: alert672\n$SEP\nHTML: <p>alert-672-marker</p>\n";
my $invalid     = "TITLE: Alert 672\n$SEP\nBOOKMARK: ../escaped672\n$SEP\nHTML: <p>alert-672-marker</p>\n";

# The server shape, exact on every road (Ryan ruling 19 Dec
# 2026). A plain or differently shaped answer decodes to
# nothing here and reds by meaning, not spelling of the test.
sub _shape {
    my ($answer) = @_;
    my $decoded = eval { JSON::XS->new->decode( $answer->[2] ) };
    return [ $answer->[0], $answer->[1], $decoded ];
}
my $ACK = { saved => 0, error => 'no BOOKMARK to save' };

my $default = _autosave( '/', $no_bookmark );
is_deeply( _shape($default),
    [ 403, 'application/json; charset=utf-8', $ACK ],
    'default install, dd_autosave=1 no id: 403 kept, structured JSON error exactly "no BOOKMARK to save"' );
my $empty_answer = _autosave( '/', $empty );
is_deeply( _shape($empty_answer),
    [ 403, 'application/json; charset=utf-8', $ACK ],
    'default install, empty BOOKMARK is no id: the same 403 JSON whole' );
my $allowed = do {
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    _autosave( '/', $no_bookmark );
};
is_deeply( _shape($allowed),
    [ 409, 'application/json; charset=utf-8', $ACK ],
    'transient-allowed road stays as it stands: 409, the same JSON error' );

# Only the dd_autosave=1 post is structured. As 651 merged, a
# form post beside it is refused into the editor standing, with
# the marker absent and with another value standing, so a fix
# structuring every transient refusal, or keying on truthiness
# rather than the exact 1, reds here; the refused page is
# transient with no id, so its guide must carry the cannot-save
# paragraph. A query-string instruction, no body instruction,
# keeps the plain words word for word.
my $PLAIN_403 = [
    403,
    'text/plain; charset=utf-8',
    "Transient token URLs are disabled. Save the page as a bookmark file or set DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.\n",
];
my $CANNOT_672 =
    'This page cannot save yet. Add a BOOKMARK first - it names '
  . 'the page and where it is saved. After that, edits save '
  . 'automatically when you move out of the editor, and Save '
  . 'page saves straight away.';
sub _refused_editor_672 {
    my ($answer) = @_;
    return $answer->[0] == 403
      && ( $answer->[1] // '' ) =~ m{text/html}
      && $answer->[2] =~ /id="instruction-form"/
      && $answer->[2] =~ /role="alert">\s*\S[^<]*</
      && index( $answer->[2], 'alert-672-marker' ) >= 0
      && $answer->[2] =~ /ddLoadedInstruction = null;\s*<\/script>/
      && index( $answer->[2], '<h3>How saving works</h3>' ) >= 0
      && index( $answer->[2], $CANNOT_672 ) >= 0
      && index( $answer->[2], '"no BOOKMARK to save"' ) < 0;
}
ok(
    _refused_editor_672( _request( path => '/', method => 'POST',
        body => 'mode=edit&instruction=' . _escape($no_bookmark) ) ),
    'non-autosave transient form post, no id: 651 refused editor whole, cannot-save guide, never structured JSON' );
ok(
    _refused_editor_672( _request( path => '/', method => 'POST',
        body => 'mode=edit&dd_autosave=2&instruction=' . _escape($no_bookmark) ) ),
    'dd_autosave=2 is not the autosave post: the same refused editor, never structured JSON' );
is_deeply(
    _request( path => '/', method => 'POST',
        query => 'mode=edit&instruction=' . _escape($no_bookmark) ),
    $PLAIN_403,
    'query-string instruction, no id, no body instruction: the plain 403 word for word' );

{
    my $dir = File::Spec->catdir( $home, '.developer-dashboard',
        'skills', 'skill672', 'dashboards' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'page672' );
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} "TITLE: Skill 672\n$SEP\nBOOKMARK: skill672/page672\n$SEP\nHTML: <p>skill-672</p>\n"
      or die "write $file: $!";
    close $fh or die "close $file: $!";
}
my $skill_text = "TITLE: Skill 672\n$SEP\nBOOKMARK: skill672/page672\n$SEP\nHTML: <p>alert-672-marker</p>\n";
my $skill = _autosave( '/app/skill672/page672/edit', $skill_text );
is( $skill->[0], 409, 'premise: the skill autosave is the real 409, text plain' );

my $invalid_answer = _autosave( '/', $invalid );
ok( $invalid_answer->[0] >= 400,
    "premise: the invalid-id autosave is refused ($invalid_answer->[0])" );

my $success = _autosave( '/', $with );
is( $success->[0], 200, 'premise: adding a BOOKMARK, the same edit saves' );
my $disk = '';
if ( open my $fh, '<', $store->page_file('alert672') ) {
    local $/; $disk = <$fh> // ''; close $fh;
}
ok( index( $disk, 'alert-672-marker' ) >= 0,
    'premise: the marker stands on disk, nothing retyped' );

# Node discovery through the shared Platform resolver (633):
# direct, so a Windows leg gets node.exe itself, never an
# extensionless file a list spawn cannot run, and the cwd is
# never searched (File::Spec::Win32::path prepends '.'; the
# hand-rolled search this replaces carried that hazard).
my $NODE = command_in_path_direct('node');
BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the alert cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !$NODE;
my $node_pins = 22;
SKIP: {
    skip 'node is not available, so the shipped alert path cannot be run', $node_pins
      unless $NODE;

    # ddFetchAutosave and every page function its body calls,
    # lifted as served, apart from the seats the driver stands
    # in for by name.
    my %seat = map { $_ => 1 } qw(ddCancelAutosaveTimer
      ddUnsavedInstruction ddComposeInstruction ddEncodedForm
      ddForgetServerState ddBeginNavigation);
    my %fn;
    my @queue = ('ddFetchAutosave');
    while ( my $name = shift @queue ) {
        next if exists $fn{$name} || $seat{$name};
        my ($body) = $editor->[2] =~ /(function \Q$name\E\b.*?\n\})/s;
        $fn{$name} = $body;
        next unless $body;
        push @queue, grep { !exists $fn{$_} && !$seat{$_} }
          $body =~ /\b(dd[A-Z][A-Za-z0-9]*)\s*\(/g;
    }

    my $spec = {
        texts => {
            no_bookmark => $no_bookmark,
            empty       => $empty,
            with        => $with,
            invalid     => $invalid,
            skill       => $skill_text,
        },
        answers => {
            default => $default,
            empty   => $empty_answer,
            allowed => $allowed,
            skill   => $skill,
            invalid => $invalid_answer,
            success => $success,
        },
    };

    my $dir = tempdir( CLEANUP => 1 );
    my $spec_path = File::Spec->catfile( $dir, 'spec.json' );
    open my $sfh, '>', $spec_path or die "write $spec_path: $!";
    print {$sfh} JSON::XS->new->encode($spec);
    close $sfh or die "close $spec_path: $!";

    my $driver = File::Spec->catfile( $dir, 'alerts.js' );
    open my $fh, '>', $driver or die "write $driver: $!";
    print {$fh} <<'JS';
'use strict';
const fs = require('fs');
const spec = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));

// The seats beside ddFetchAutosave, named: the standing text,
// the unsaved judge over it, the form encoding, timers and
// navigation. Everything that decides the words is the page's.
let current = '', alerts = [], queued = [];
let ddAutosavePromise = null, ddAutosaveQueued = false,
    ddAutosaveDeferred = false, ddPostedInstruction = null,
    ddSavedInstruction = null, ddLoadedInstruction = null,
    ddAutosavePlayUrl = null, ddGeneration = 0,
    ddSubmittedInstruction = null, ddSubmittedMode = null,
    ddDoubtedInstruction = null, ddPostedKeepalive = true,
    ddPostedBytes = 0, ddKeepaliveHolds = [],
    ddClosingCarrier = false, ddClosingInstruction = null,
    ddRenderOwedText = null, ddPendingRender = null,
    ddRefusedInstruction = null, ddSessionExpired = false,
    ddAutosaveTimer = null, ddReleaseTimer = null,
    ddNavigationTimer = null, ddNavigationNotice = null,
    ddNavigationInstruction = null, ddNavigationMode = null,
    ddNavigating = false, ddActionWaiting = false,
    ddActionIntent = false, ddWaitingAction = null,
    ddBlockSeq = 0, ddEditorFormAction = '/';
const ddLegacySep = ':--------------------------------------------------------------------------------:';
const ddMode = { value: 'edit' };
const ddPlayButton = null;
const ddOrderingField = null;
const window = {
  alert: m => alerts.push(String(m)),
  setTimeout: (fn, ms) => setTimeout(fn, ms),
  clearTimeout: id => clearTimeout(id),
  location: { href: '' },
};
function ddCancelAutosaveTimer() {}
function ddBeginNavigation() {}
function ddComposeInstruction() { return current; }
function ddUnsavedInstruction() {
  return current === ddSavedInstruction ? null : current;
}
function ddEncodedForm() {
  return 'mode=edit&dd_autosave=1&instruction=' + encodeURIComponent(current);
}
function ddForgetServerState() {
  ddSavedInstruction = null; ddLoadedInstruction = null;
  ddAutosavePlayUrl = null;
  if (ddSubmittedInstruction !== null)
    ddDoubtedInstruction = ddSubmittedInstruction;
  ddSubmittedInstruction = null; ddSubmittedMode = null;
}
function fetch(url, options) {
  const next = queued.shift();
  if (next === 'reject') return Promise.reject(new TypeError('lost answer'));
  const [status, type, body] = next;
  return Promise.resolve({
    status: status, ok: status >= 200 && status < 300,
    redirected: false, url: String(url),
    headers: { get: name => String(name).toLowerCase() === 'content-type' ? type : null },
    text: () => Promise.resolve(body),
  });
}
function reset(text, action) {
  current = text; alerts = []; queued = [];
  ddAutosavePromise = null; ddAutosaveQueued = false;
  ddAutosaveDeferred = false; ddPostedInstruction = null;
  ddSavedInstruction = null; ddLoadedInstruction = null;
  ddAutosavePlayUrl = null; ddGeneration = 0;
  ddSubmittedInstruction = null; ddSubmittedMode = null;
  ddDoubtedInstruction = null; ddPostedBytes = 0;
  ddKeepaliveHolds = []; ddClosingCarrier = false;
  ddClosingInstruction = null; ddRenderOwedText = null;
  ddPendingRender = null; ddRefusedInstruction = null;
  ddSessionExpired = false; ddEditorFormAction = action || '/';
  window.location.href = '';
}
JS
    # Issue 631's bounds, lifted as served beside the
    # functions that read them, never restated here: a
    # missing declaration leaves the driver to red loudly.
    # Issue 627: the ordering declaration as served, beside
    # the ack road that reads it. No field in this driver is
    # the standing editor untouched, exactly as served.
    my ($ordering) = $editor->[2] =~ /(let ddOrdering = null;)/;
    print {$fh} "$ordering\n" if $ordering;
    for my $const (qw(ddAutosaveTimeoutMs ddKeepaliveDecayMs)) {
        my ($decl) = $editor->[2] =~ /(const \Q$const\E = [0-9]+;)/;
        print {$fh} "$decl\n" if $decl;
    }
    print {$fh} "$fn{$_}\n" for grep { $fn{$_} } sort keys %fn;
    print {$fh} <<'JS';
(async () => {
  const out = {};
  const T = spec.texts, A = spec.answers;
  async function cell(name, text, answer, options) {
    options = options || {};
    reset(text, options.action);
    queued = [answer];
    const saved = await ddFetchAutosave(options.force || false);
    out[name] = { alerts: alerts.slice(), saved: saved ? 1 : 0,
                  standing: current };
  }
  // The real server answers, both environment states.
  await cell('default_blur', T.no_bookmark, A.default);
  await cell('allowed_blur', T.no_bookmark, A.allowed);
  await cell('default_save', T.no_bookmark, A.default, { force: true });
  await cell('empty_blur', T.empty, A.empty);
  await cell('skill', T.skill, A.skill,
             { action: '/app/skill672/page672/edit' });
  await cell('invalid', T.invalid, A.invalid);
  // Labelled fault injections, each over a BOOKMARK-carrying
  // instruction: a 500, a lost answer, a 409 whose JSON error
  // is a different refusal in kind, and a 401.
  await cell('fault_500', T.with, [500, 'text/plain; charset=utf-8', 'fault injection\n']);
  await cell('fault_lost', T.with, 'reject');
  await cell('fault_409_other', T.with,
             [409, 'application/json; charset=utf-8',
              JSON.stringify({ saved: 0, error: 'a different refusal' })]);
  await cell('fault_401', T.with, [401, 'text/plain; charset=utf-8', 'fault injection\n']);
  // The same failures over a text with NO BOOKMARK, where a
  // client-state or status-alone mutant would blame it: R4
  // keys on the exact JSON error only, so every one of these
  // keeps the honest words. Near misses both ways - extra
  // words around the exact error, and a shortened piece of
  // it - and the exact words as plain text, never JSON.
  const json403 = error => [403, 'application/json; charset=utf-8',
                            JSON.stringify({ saved: 0, error: error })];
  await cell('nb_500', T.no_bookmark, [500, 'text/plain; charset=utf-8', 'fault injection\n']);
  await cell('nb_lost', T.no_bookmark, 'reject');
  await cell('nb_401', T.no_bookmark, [401, 'text/plain; charset=utf-8', 'fault injection\n']);
  await cell('nb_403_other', T.no_bookmark, json403('a different refusal'));
  await cell('nb_403_extra', T.no_bookmark, json403('no BOOKMARK to save yet'));
  await cell('nb_403_short', T.no_bookmark, json403('no BOOKMARK'));
  await cell('nb_403_plain', T.no_bookmark,
             [403, 'text/plain; charset=utf-8', 'no BOOKMARK to save\n']);
  // Refused, then a BOOKMARK joins the same edit and it saves
  // on the real ack, nothing retyped.
  reset(T.no_bookmark);
  queued = [A.default];
  await ddFetchAutosave();
  const standingAfterRefusal = current;
  current = T.with;
  queued = [A.success];
  const saved = await ddFetchAutosave(true);
  out.then_saved = { alerts: alerts.slice(), saved: saved ? 1 : 0,
                     standing: standingAfterRefusal };
  // The success control: no words at all.
  await cell('success', T.with, A.success);
  console.log(JSON.stringify(out));
})().catch(e => { console.error(String(e && e.stack || e)); process.exit(1); });
JS
    close $fh or die "close $driver: $!";

    my ( $out, $err, $status ) = capture { system( $NODE, $driver, $spec_path ) };
    diag("node driver status $status: $err") if $status;
    my $got = eval { JSON::XS->new->decode($out) };
    $got = {} if ref($got) ne 'HASH';
    is( scalar( keys %$got ), 19, 'the shipped alert path answers every cell under node' );
    my $alerts = sub { ref( $got->{ $_[0] } ) eq 'HASH' ? $got->{ $_[0] }{alerts} : undef };

    is_deeply( $alerts->('default_blur'), [$R4],
        'default install, blur autosave, no BOOKMARK: exactly the R4 words' );
    is_deeply( $alerts->('allowed_blur'), [$R4],
        'transient-allowed, blur autosave, no BOOKMARK: exactly the R4 words' );
    is_deeply( $alerts->('default_save'), [$R4],
        'default install, Save page fetch, no BOOKMARK: exactly the R4 words' );
    is_deeply( $alerts->('empty_blur'), [$R4],
        'default install, empty BOOKMARK is no id: exactly the R4 words' );
    is_deeply( $alerts->('skill'), [$GENERIC],
        'skill 409 text plain: the generic words, never R4 on 409 alone' );
    is_deeply( $alerts->('invalid'), [$GENERIC],
        'invalid-id BOOKMARK, the named residual: generic, R4 never' );
    is_deeply( $alerts->('fault_500'), [$UNKNOWN],
        'fault injection 500: the 631 unknown words exact, never a refusal, the BOOKMARK never blamed' );
    is_deeply( $alerts->('fault_lost'), [$UNKNOWN],
        'fault injection lost answer: the 631 unknown words exact, never a refusal, the BOOKMARK never blamed' );
    is_deeply( $alerts->('fault_409_other'), [$GENERIC],
        'fault injection 409, a different JSON error: generic, never R4' );
    is_deeply( $alerts->('fault_401'), [$SESSION],
        'fault injection 401: the session words exactly as they stand' );
    is_deeply( $alerts->('nb_500'), [$UNKNOWN],
        'no BOOKMARK, fault injection 500: the 631 unknown words exact, client state never blames it' );
    is_deeply( $alerts->('nb_lost'), [$UNKNOWN],
        'no BOOKMARK, lost answer: the 631 unknown words exact, the cause is not known' );
    is_deeply( $alerts->('nb_401'), [$SESSION],
        'no BOOKMARK, 401: the session words, never R4' );
    is_deeply( $alerts->('nb_403_other'), [$GENERIC],
        'no BOOKMARK, 403 JSON a different error: generic, never R4 on status alone' );
    is_deeply( $alerts->('nb_403_extra'), [$GENERIC],
        'no BOOKMARK, extra words around the exact error: generic, exact means exact' );
    is_deeply( $alerts->('nb_403_short'), [$GENERIC],
        'no BOOKMARK, a shortened piece of the exact error: generic' );
    is_deeply( $alerts->('nb_403_plain'), [$GENERIC],
        'no BOOKMARK, the exact words as plain text: generic, R4 keys on the JSON error only' );
    is_deeply( $alerts->('then_saved'), [$R4],
        'refused then BOOKMARK added: R4 once, no further words' );
    ok( ( $got->{then_saved} || {} )->{saved}
          && ( $got->{then_saved} || {} )->{standing} eq $no_bookmark,
        'the edit stood unchanged through the refusal and saved without retyping' );
    is_deeply( $alerts->('success'), [],
        'success control: a saved edit alerts nothing' );
    ok( ( $got->{success} || {} )->{saved},
        'success control: the real ack is believed whole' );
}

__END__

=head1 NAME

t/1223-issue672-editor-saving-alerts.t - pins for the no-BOOKMARK save refusal words and the honest failures beside them

=head1 PURPOSE

Pin that a no-BOOKMARK save or autosave refusal shows the exact
R4 words in both environment states, default install included,
that skill, invalid-id and differently-refused 409 failures
keep the generic words, that a 500 or a lost answer keeps
issue 631's unknown words and never a refusal, that the
session-expired words stand, and that the refused edit saves without retyping once a
BOOKMARK joins it.

=head1 WHY IT EXISTS

Issue 672: a fresh page's first autosave failed with a generic
alert naming no cause. Parent evidence of 19 Dec 2026 showed
the default install meets a 403 transient refusal before any
409 JSON. Ryan ruled the mechanism 19 Dec 2026: the
dd_autosave=1 no-id post keeps 403 and answers the structured
JSON error exactly "no BOOKMARK to save", a form post beside it the 651
refused editor and a query-string instruction plain, and the
client keys the R4 words on
that exact JSON error only.

=head1 WHEN TO USE

Run when ddFetchAutosave, the autosave acknowledgement, or the
transient refusal changes - 627 and 631 included - and as part
of the issue 672 branch proof.

=head1 HOW TO USE

Run it with prove from the repository root, on a leg with node.
It captures the real app's answers in process and runs the
served client function under node; excluded from the CPAN
release beside t/1191.

=head1 WHAT USES IT

The issue 672 test branch, and the branch proofs that run the
t/ suite. The guide half stands in
t/1222-issue672-editor-saving-guide.t.

=head1 EXAMPLES

    prove -Ilib t/1223-issue672-editor-saving-alerts.t

=cut
