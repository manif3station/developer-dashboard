# t/1261-issue728-ws-proto-identity.t
#
# Issue 728 pins (t/1261 assigned by Ryan, 20 Dec 2026): the bridge library's subscriptions is a plain
# object, so any bare inherited-member identity - the whole
# class derived from Object.getOwnPropertyNames(
# Object.prototype) plus constructor, never a hand list (the
# first five words probed left __defineGetter__ and six more
# polluting and throwing; a five-word blocklist reds here) -
# resolves to an inherited
# member and ordinary, closing and refusal frames stamp
# wireSpelling, live and serverEnded onto Object.prototype or
# the inherited functions; subscribe with a handler throws,
# bare subscribe and unheld unsubscribe pollute. Console: the
# identity is interpolated into the console.error format
# string, so %c eats the error whole and %s/%o mangle it.
#
# Every scenario runs the served library unmodified in its own
# vm realm (t/lib/Local/ws-728-driver.js): the clean premise
# is asserted in-cell before the hostile frame, the judgement
# is the whole own-property census of Object.prototype,
# Object and the inherited functions against the census taken
# before the library loaded, and no cell can pollute the next.
# A normal prefixed control routes before and after every
# hostile act, so a dead library cannot pass clean. The fix
# shape is not pinned: a null-prototype dictionary, a Map or
# own-property guards all pass, provided nothing inherited is
# resolved, nothing throws and normal behaviour stands.
#
# Other identity dictionaries on the same root, re-verified at
# master 8f50df56b74e, not assumed: latestByGroup,
# groupDeclarations and groupRollbackCount are keyed
# name + newline + base command, so no key is a bare hostile
# word; declarationFrame, refusedDeclarations,
# confirmedDeclarations and spellingMarks are keyed by whole
# ws:cmd: identities only (every caller is behind a ws:cmd:
# test or a declaration order that only holds such
# identities); rejoinedIds by prefixed bare forms; a deferred
# retirement's tracks by declared ws:cmd: identities. The
# group and replay cells below exercise the reachable ones
# with hostile names and bases; the source census cell reds
# if a new dictionary appears unjudged. tracks itself needs a
# deferred retirement a page cannot stage in this rig - named
# here, covered by the census and the code read, never
# claimed as run.
#
# CodeQL alerts 1-5 fixed, not dismissed, is a post-merge
# re-analysis AC: nothing here claims it. 595 companion and
# 729 handshake are separate. Skips never pass: node absence
# skips by name, DD_REQUIRE_NODE bails.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 ();
use JSON::PP ();
use Symbol qw(gensym);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform qw(command_in_path_direct);
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the 728 cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !command_in_path_direct('node');

my $JSON = JSON::PP->new->allow_nonref;
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user( username => 'ws728', password => 'ws728-password', role => 'helper' );
my $app = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $response = $app->handle(
    path => '/js/websocket.js', query => '', remote_addr => '127.0.0.1',
    headers => { host => '127.0.0.1:7890' } );
my ( $rstatus, undef, $rbody ) = $response ? @$response : ();
my $served = ( $rstatus // 0 ) == 200 && ( $rbody // '' ) =~ /D2WS/;
ok( $served, 'setup: the bridge library is served at /js/websocket.js' );

# Source census: every dictionary the library declares is one
# judged above, in whatever shape the fix holds it.
{
    my @dicts = sort( ( $rbody // '' ) =~
        /var\s+(\w+)\s*=\s*(?:\{\}|Object\.create\(null\)|new Map\(\))/g );
    is_deeply(
        \@dicts,
        [sort qw(connectOptions confirmedDeclarations declarationFrame
            groupDeclarations groupRollbackCount latestByGroup
            refusedDeclarations rejoinedIds spellingMarks subscriptions)],
        'census: no identity dictionary beyond the judged set' );
    my @inline = ( $rbody // '' ) =~ /(\w+):\s*\{\}/g;
    is_deeply( \@inline, ['tracks'],
        'census: the one inline dictionary is the named tracks' );
    # Nested assignment dictionaries too (spellingMarks[x] =
    # {} was invisible to the declaration regex): every such
    # seat must be one already judged - removal by a Map fix
    # is fine, a new unjudged seat reds. Its kinds are the
    # literals rebased/retired, so no identity reaches it.
    my %judged = map { $_ => 1 } @dicts, 'tracks';
    my @assigned = grep { !$judged{$_} } ( $rbody // '' ) =~
        /(\w+)\[[^\]]*\]\s*=\s*(?:\{\}|Object\.create\(null\)|new Map\(\))/g;
    is_deeply( \@assigned, [],
        'census: no nested assignment dictionary beyond the judged set' );
}

# Baseline for the skip count only; the judged list is the
# driver's derived one, asserted a superset of these twelve.
my @HOSTILE = qw(__defineGetter__ __defineSetter__ __lookupGetter__
    __lookupSetter__ __proto__ constructor hasOwnProperty
    isPrototypeOf propertyIsEnumerable toLocaleString toString valueOf);
my @FRAMES  = qw(ordinary closing refusal sendRefusal legacyRefusal);
my @ACTS    = qw(subscribe subscribeBare unsubscribeUnheld
                 subscribeUnsubscribe heldFrames);
# setup+census stand outside; driver cells:
my $CELLS = @HOSTILE * ( @FRAMES + @ACTS ) + 1 + 1 + 1 + 4 + 4 + 5 + 1;

SKIP: {
    skip 'the library was not served', $CELLS if !$served;
    my $driver = File::Spec->catfile( $Bin, 'lib', 'Local', 'ws-728-driver.js' );
    skip 'ws-728-driver.js is not in this tree (tarball shape)', $CELLS if !-f $driver;
    skip 'node is not available on this machine', $CELLS
      if !command_in_path_direct('node');

    my $dir = tempdir( CLEANUP => 1 );
    my $lib = File::Spec->catfile( $dir, 'websocket.js' );
    open my $fh, '>', $lib or die "write $lib: $!";
    print {$fh} $rbody;
    close $fh;
    my $err_fh = gensym;
    my $pid = IPC::Open3::open3( my $in, my $out_fh, $err_fh,
        command_in_path_direct('node'), $driver, $lib );
    close $in;
    my $out = do { local $/; <$out_fh> } // '';
    my $err = do { local $/; <$err_fh> } // '';
    waitpid( $pid, 0 );
    my $status = $?;
    my %obs;
    for my $line ( split /\n/, $out ) {
        next if $line !~ /^OBS (\S+) (\{.*\})$/;
        my $o = eval { $JSON->decode($2) };
        $obs{$1} = $o if $o;
    }
    is( $status, 0, 'driver: exits clean' ) or diag $err;

    my @derived = @{ ( $obs{hostileList} || {} )->{list} || [] };
    my %derived = map { $_ => 1 } @derived;
    ok( @derived >= @HOSTILE && !( grep { !$derived{$_} } @HOSTILE ),
        'hostile class derived whole from Object.prototype plus '
          . 'constructor, at least the twelve standing members' )
      or diag join ',', @derived;
    for my $id (@derived) {
        for my $kind (@FRAMES) {
            my $o = $obs{"frame_${id}_$kind"} || {};
            ok( $o->{preClean} && !$o->{err} && $o->{clean}
                  && join( ',', @{ $o->{control} || [] } ) eq 'ctl-pre,ctl-post',
                "frame $kind for unheld $id: clean premise, no throw, "
                  . 'prototype and inherited members whole, control routes' )
              or diag $JSON->encode($o);
        }
        for my $act (@ACTS) {
            my $o = $obs{"${act}_$id"} || {};
            ok( !$o->{err} && $o->{clean}
                  && join( ',', @{ $o->{control} || [] } ) eq 'ctl-pre,ctl-post',
                "$act $id: neither throws nor pollutes, control routes" )
              or diag $JSON->encode($o);
        }
    }

    my $n = $obs{normal} || {};
    is_deeply(
        [ $n->{got}, $n->{refused}, $n->{sendRef}, $n->{clean} ? 1 : 0 ],
        [ [ [ 'one', undef ], [ 'stop', 'closing' ], [ 'two', undef ] ],
          ['Subscription refused: no'],
          [ 'Send refused: no', 'still-live' ], 1 ],
        'normal: collector closing stands live, refusal ends liveness, '
          . 'send refusal does not, unsubscribe stops delivery' );

    my %group = (
        protoName    => 'ws:attach:__proto__:fix728.echo',
        ctorName     => 'ws:attach:constructor:fix728.echo',
        protoBase    => 'ws:attach:name728:__proto__',
        toStringName => 'ws:attach:toString:fix728.echo',
    );
    for my $tag ( sort keys %group ) {
        my $o = $obs{"group_$tag"} || {};
        ok( !$o->{err} && $o->{clean}
              && join( ',', @{ $o->{got} || [] } ) eq
              "declared-$tag,Subscription refused: no,revived-$tag,again:revived-$tag",
            "group dictionaries $tag: declaration, rollback and revival "
              . 'deliver whole and stay clean' )
          or diag $JSON->encode($o);
        my $r = $obs{"replay_$tag"} || {};
        ok( !$r->{err} && $r->{clean}
              && join( ',', @{ $r->{got} || [] } ) eq 'before-drop'
              && join( ',', @{ $r->{replay} || [] } ) eq $group{$tag},
            "replay $tag: exactly the attach form rejoins, realm clean" )
          or diag $JSON->encode($r);
    }

    my $b = $obs{bare} || {};
    is_deeply(
        [ $b->{err}, $b->{got}, $b->{sent}, $b->{clean} ? 1 : 0 ],
        [ undef, ['hello-bare'],
          [ 'plainbare728', 'unsubscribe plainbare728' ], 1 ],
        'plain bare control: non-ws: identity subscribes, is sent '
          . 'bare, delivers, unsubscribe stops it, realm clean' );

    for my $tag (qw(s o c all plain)) {
        my $o  = $obs{"console_$tag"} || {};
        my $id = $o->{identity} // '';
        ok( $id ne '' && $o->{identityOwnArg} && $o->{errorOwnArg}
              && index( $o->{first} // '', $id ) < 0
              && index( $o->{formatted} // '', $id ) >= 0
              && index( $o->{formatted} // '', "boom-728-$tag" ) >= 0
              && join( ',', @{ $o->{survivor} || [] } ) eq "payload-$tag",
            "console $tag: identity its own argument, never the format "
              . 'string, error shown whole, survivor runs' )
          or diag $JSON->encode($o);
    }
}

done_testing();

__END__

=head1 NAME

t/1261-issue728-ws-proto-identity.t - issue 728: hostile bare identities never resolve inherited members in the bridge library

=head1 PURPOSE

Pin that every inherited-member identity (derived from
Object.getOwnPropertyNames(Object.prototype) plus constructor)
- ordinary, closing, refusal, send-refusal
and legacy-refusal frames, subscribe and unsubscribe held and
unheld - neither throw nor stamp Object.prototype or the
inherited functions, that normal prefixed and plain bare behaviour stands (hostile
delivery itself is not required; silent refusal is allowed),
that the other identity dictionaries stay clean under hostile
names and bases, and that console.error takes the identity as
its own argument so %s, %o and %c can never eat the error.

=head1 WHY IT EXISTS

subscriptions was a plain object: a bare hostile identity
resolved to an inherited member and frames stamped
wireSpelling, live and serverEnded onto it, subscribe threw,
and the identity sat inside the console.error format string.
CodeQL alerts 1-5 under issue 518; robustness and defence in
depth, no alert dismissed.

=head1 WHEN TO USE

Run when the bridge library's subscription storage, routing,
declaration groups, replay or error reporting changes.

=head1 HOW TO USE

prove -Ilib t/1261-issue728-ws-proto-identity.t - the served
library runs unmodified in Node, one vm realm per scenario;
without node the driver cells skip by name and DD_REQUIRE_NODE
bails. Excluded from the CPAN distribution with its driver.

=head1 WHAT USES IT

Nothing in the product. It is a test.

=head1 EXAMPLES

An unheld __proto__ closing frame leaves the realm census
byte-identical while a prefixed control routes before and
after; a throwing handler for ws:collector:%c728 still shows
its error whole.

=head1 EXPECTED STATE

On master 8f50df56b74e the hostile frame, subscribe,
unsubscribe and console cells red for the reasons named in
the file head; controls, group, replay and census cells
green. After the fix the whole file passes. CodeQL
re-analysis after merge is the post-merge AC, not claimed
here.

=cut
