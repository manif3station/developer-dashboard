use strict;
use warnings;
use utf8;

# Issue 722: a Windows directory junction home splits the C and
# Perl ps1 state trees. Perl identity resolves symlinks and
# junctions component-wise (-l/readlink in PathIdentity), the C
# engine uses lexical _fullpath on Windows, and the state key is
# md5 of that identity string in both engines - so the same home
# hashes to two trees, collectors missing and the stopped record
# ignored, silently.
#
# AC1 REPRODUCED, build 1452, Windows, 20 Dec 2026, at the
# staging head: premises green (-l=1, readlink the real home,
# spellings differ, Perl key through the junction the real key,
# exactly one hashed root before), then the junction render lost
# the ok indicator, brought the stopped collector back and made
# a second hashed root beside the Perl one. runtime.json bytes
# were green there only because the C render wrote its NEW tree
# and left Perl's file alone; a one-tree fix that still spells
# the runtime root through the link rewrites that file (probed
# on POSIX, where one tree already stands and the spelling
# rewrite is pre-existing behaviour, requirement 5, recorded
# exact in the diags and never silently waived). AC2 on Windows
# is bytes unchanged, strict, in every linked cell below.
#
# The full pins: junction home, junctioned ancestor, physical
# cwd against linked home and the reverse (ancestor layers
# judged by a broken layer config that must be read, the
# t/1186 12b shape), chained links, a relative target, a
# self-referential link spelled repeatedly, loop and dangling
# loud with no tree and no hang, forward-slash junction
# spelling (585 separator parity beside the link), spaces and
# non-ASCII, and same-spelling case and 8.3 controls. Case and
# 8.3 are judged as Perl and C agreeing on the SAME supplied
# spelling, never as a folded hash: miscased descendant layers
# are issue 723, and a same-spelling disagreement red here is
# reported to Ryan, not absorbed into this ticket.
# GetFinalPathNameByHandle alone is not accepted by the ticket
# (on-disk case, expanded 8.3, prefix): the case and 8.3
# same-spelling cells are where that road reds, because Perl
# hashes the supplied spelling and the final path does not.
#
# The 722 and 723 composition is pinned at the end: an
# extended-length junction home and an extended 8.3 spelling,
# Perl answer derived in-cell, C equals Perl never a prescribed
# order. Ordinary extended stays t/1258 section 7.
#
# Named unrun, never passes: device and extended UNC spellings,
# malformed native reparse data (cannot be staged without
# corrupting NTFS; failed target reads are covered by a mocked
# link-resolution test), UNC
# where the leg offers no share, 8.3 where the volume makes no
# short name, a true unresolvable junction loop where mklink
# refuses to build one, and a Windows relative symlink target
# (junctions store an absolute target; a directory symlink
# needs rights the leg is not assumed to have - the relative
# junction argument is pinned, the relative symlink target is
# pinned on POSIX), and a different drive where the leg offers
# neither a subst letter nor a writable second drive. Skips
# below name the class; no skip is a pass claim.
# Windows ARM64 is named unrun: the native hosted ARM64 runner
# reported only MSWin32-x64 Perl, so that lane cannot compile or run
# this ticket test without replacing native execution with emulation.

use Config ();
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp ();
use IPC::Open3 ();
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/../lib";

my $REPO     = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $TEST_FILE = File::Spec->rel2abs($0);
my $HELPER   = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};
my $WIN      = $^O eq 'MSWin32';
my $base     = '' . File::Temp->newdir( CLEANUP => 0 );
my $seq      = 0;
delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
# The test renders the ordinary prompt, independent of the shell
# running the test. A contributor may run prove inside tmux; its
# inherited TMUX/TICKET_REF/WORKSPACE_REF would activate status mode
# and intentionally hide the indicator assertions below.
delete @ENV{qw(TMUX TMUX_PANE TICKET_REF WORKSPACE_REF)};
my $STAMP = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::PathIdentity;
require Cwd;

# Child fixture mode keeps filesystem setup and its per-drive CRT
# state out of the parent test process. The parent launches this file
# through _run_limit and judges the returned state key and metadata.
if ( delete $ENV{DASHBOARD_ISSUE722_FIXTURE_CHILD} ) {
    my ( $home, $cwd, $state ) = @ARGV;
    my $key = _build_fixture( $home, $cwd, $state );
    print STDOUT $key;
    exit 0;
}
if ( delete $ENV{DASHBOARD_ISSUE722_UNC_IDENTITY_CHILD} ) {
    my ($home) = @ARGV;
    print 'UNC_IDENTITY:' . _identity($home) . "\n";
    print 'UNC_ABS_PATH:' . ( Cwd::abs_path($home) // '' ) . "\n";
    exit 0;
}

ok( File::Spec->file_name_is_absolute($TEST_FILE) && -f $TEST_FILE,
    'fixture child launch path is absolute before directory changes' );

# C must reject a best-fit conversion when a reparse target cannot
# round-trip through the active code page. A substitute name that
# changes during ACP conversion can point at a different existing tree.
my $ps1_source_path = File::Spec->catfile( $REPO, 'xlib', 'Ps1Engine.h' );
open my $ps1_source_fh, '<:raw', $ps1_source_path
  or die "$ps1_source_path: $!";
my $ps1_source;
{
    local $/;
    $ps1_source = <$ps1_source_fh>;
}
close $ps1_source_fh or die "$ps1_source_path: $!";
ok( $ps1_source =~ qr/UINT\s+code_page\s*=\s*GetACP\(\)/,
    'C link target conversion detects the active Windows code page' );
ok( $ps1_source =~ qr/code_page\s*==\s*CP_UTF8\s*\?\s*WC_ERR_INVALID_CHARS\s*:\s*WC_NO_BEST_FIT_CHARS/,
    'C link target conversion uses flags valid for UTF-8 and legacy ACP' );
ok( $ps1_source =~ qr/code_page\s*==\s*CP_UTF8\s*\?\s*NULL\s*:\s*&used_default/,
    'C link target conversion passes no default-character pointer for UTF-8' );
ok( $ps1_source =~
      qr/WideCharToMultiByte\(code_page,\s*flags,\s*wide,\s*wlen,\s*NULL,\s*0,\s*NULL,\s*used_default_ptr\)/s,
    'C link target sizing uses the active code page and valid flags' );
ok( $ps1_source =~
      qr/int\s+converted\s*=\s*WideCharToMultiByte\(code_page,\s*flags,\s*wide,\s*wlen,\s*target,\s*need,\s*NULL,\s*used_default_ptr\)/s,
    'C link target conversion uses the same strict code page settings' );
ok( $ps1_source =~
      qr/if\s*\(\s*converted\s*!=\s*need\s*\|\|\s*\(\s*used_default_ptr\s*&&\s*used_default\s*\)\s*\)/s,
    'C link target conversion rejects default-character substitution' );
ok( $ps1_source =~
      qr/memcpy\(&sub_off,\s*buf\s*\+\s*8,\s*2\).*?memcpy\(&sub_len,\s*buf\s*\+\s*10,\s*2\).*?size_t\s+base\s*=\s*tag/s
      && $ps1_source !~ /\bprint_(?:off|len)\b/,
    'C junction resolution reads substitute-name fields and does not depend on print-name fields' );
ok( $ps1_source =~
      qr/if\s*\(\s*strict_links\s*&&\s*link_error\s*\).*?Unable to resolve Windows reparse target for runtime state root/s,
    'C state-root resolution exposes a named failure for unreadable reparse targets' );
ok( $ps1_source =~
      qr/char\s+\*hrr\s*=\s*home_runtime_path\(p\).*?char\s+\*hrr_identity\s*=\s*path_identity\(hrr,\s*1\).*?ensure_dir\(p,\s*hrr\)/s,
    'C validates the home runtime link before creating its directory' );
ok( $ps1_source =~
      qr/if\s*\(\s*strict_links\s*&&\s*GetFileAttributesA\(current\)\s*==\s*INVALID_FILE_ATTRIBUTES\).*?link_error/s,
    'C state-root resolution rejects a missing target at the reparse component' );
ok( $ps1_source =~ qr/size_t\s+data_end\s*=\s*8\s*\+\s*\(size_t\)data_len.*?data_end\s*>\s*got/s,
    'C reparse parser validates the declared record length' );
ok( $ps1_source =~ qr/sub_off\s*%\s*sizeof\(WCHAR\).*?sub_len\s*%\s*sizeof\(WCHAR\)/s,
    'C reparse parser rejects unaligned substitute-name fields' );
ok( $ps1_source =~ qr/\*is_link\s*=\s*0;\s*return NULL;\s*\}/,
    'C reparse parser leaves unsupported tags spelled as ordinary paths' );

# An undefined symlink walk means this spelling cannot be answered.
# abs_path(undef) can resolve to cwd, so keep the supplied spelling.
{
    no warnings qw(once redefine);
    local *Developer::Dashboard::PathIdentity::_resolve_symlinks = sub { return; };
    is(
        Developer::Dashboard::PathIdentity::_path_identity(
            'Z:leaf722', empty_fallback => 1
        ),
        File::Spec->canonpath('Z:leaf722'),
        'an unresolved Perl walk preserves the supplied drive-relative spelling'
    );
}

# A state key and its metadata must use one path-identity resolution. A
# junction can change between independent resolutions, so a mocked second
# identity makes that race deterministic on every platform.
{
    my $base = File::Temp::tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => File::Spec->catdir( $base, 'home' ), cwd => $base,
        workspace_roots => [$base], project_roots => [$base] );
    my @identities = qw(identity-A identity-B);
    my $calls = 0;
    my $original_identity = \&Developer::Dashboard::PathRegistry::_path_identity;
    no warnings qw(once redefine);
    local *Developer::Dashboard::PathRegistry::_native_windows_paths = sub { 1 };
    local *Developer::Dashboard::PathRegistry::_path_identity = sub {
        my ( $self, $path ) = @_;
        if ( $path eq 'junction-home722' ) {
            ++$calls;
            return shift @identities;
        }
        return $original_identity->(@_);
    };
    my $root = $paths->_state_root_for_layer('junction-home722');
    is( $calls, 1, 'state root resolves the runtime identity exactly once' );
    is( File::Spec->catdir( $base, 'state', Digest::MD5::md5_hex('identity-A') ), $root,
        'state directory key uses the one resolved runtime identity' );
    require Developer::Dashboard::JSON;
    my $meta = Developer::Dashboard::JSON::json_decode(
        _slurp( File::Spec->catfile( $root, 'runtime.json' ) ) );
    is( $meta->{runtime_root}, 'identity-A',
        'runtime metadata records the identity used for the state directory key' );
}

{
    my $base = File::Temp::tempdir( CLEANUP => 1 );
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => File::Spec->catdir( $base, 'home' ), cwd => $base,
        workspace_roots => [$base], project_roots => [$base] );
    my $runtime_root = File::Spec->catdir( $base, 'runtime-root722' );
    local $paths->{_runtime_layer_candidate_scope} = {
        runtime_layers => [$runtime_root], runtime_root => $runtime_root,
    };
    my @identities = qw(state-identity-A state-identity-B);
    my $calls = 0;
    my $original_identity = \&Developer::Dashboard::PathRegistry::_path_identity;
    no warnings qw(once redefine);
    local *Developer::Dashboard::PathRegistry::_native_windows_paths = sub { 1 };
    local *Developer::Dashboard::PathRegistry::_path_identity = sub {
        my ( $self, $path ) = @_;
        if ( defined $path && $path eq $runtime_root ) {
            ++$calls;
            return shift @identities;
        }
        return $original_identity->(@_);
    };
    my $root = $paths->state_root;
    is( $calls, 1, 'state_root resolves the runtime identity exactly once' );
    is( $root, File::Spec->catdir( $base, 'state', Digest::MD5::md5_hex('state-identity-A') ),
        'state_root directory key uses its resolved identity' );
    require Developer::Dashboard::JSON;
    my $meta = Developer::Dashboard::JSON::json_decode(
        _slurp( File::Spec->catfile( $root, 'runtime.json' ) ) );
    is( $meta->{runtime_root}, 'state-identity-A',
        'state_root metadata records the identity used for its directory key' );
}

# A recognized link whose target read fails must stop before a lexical state
# key or metadata directory is created.
SKIP: {
    my $base = File::Temp::tempdir( CLEANUP => 1 );
    my $target = File::Spec->catdir( $base, 'target722' );
    my $link = File::Spec->catdir( $base, 'link722' );
    make_path($target);
    if ( !symlink( $target, $link ) ) {
        skip 'symbolic-link target failure fixture unavailable on this platform', 2;
    }
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $base, workspace_roots => [$base], project_roots => [$base] );
    no warnings qw(once redefine);
    local *Developer::Dashboard::PathIdentity::_read_link_component = sub { return ( 1, undef ); };
    my $error;
    eval { $paths->_state_root_for_layer($link); 1 } or $error = $@;
    like( $error || '', qr/Unable to read symbolic-link target in runtime path/,
        'unreadable recognized link target produces a named error' );
    ok( !-d File::Spec->catdir( $base, 'state' ),
        'unreadable recognized link target creates no state root' );
}

# A readable link target can still be dangling. Strict state-root identity
# must reject that target before its lexical link spelling can key a tree.
SKIP: {
    my $base = File::Temp::tempdir( CLEANUP => 1 );
    my $link = File::Spec->catdir( $base, 'dangling-link722' );
    my $missing = File::Spec->catdir( $base, 'missing-target722' );
    if ( !symlink( $missing, $link ) ) {
        skip 'dangling symbolic-link fixture unavailable on this platform', 2;
    }
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $base, workspace_roots => [$base], project_roots => [$base] );
    my $error;
    eval { $paths->_state_root_for_layer($link); 1 } or $error = $@;
    like( $error || '', qr/Unable to resolve symbolic-link target (?:in runtime path|for runtime state path)/,
        'dangling recognized link target produces a named error' );
    ok( !-d File::Spec->catdir( $base, 'state' ),
        'dangling recognized link target creates no lexical state root' );
}

# A missing runtime-layer suffix beneath a valid symlink target is allowed:
# the layer itself is intentionally created only in the hashed state area.
SKIP: {
    my $base = File::Temp::tempdir( CLEANUP => 1 );
    my $target = File::Spec->catdir( $base, 'linked-parent-target722' );
    my $link = File::Spec->catdir( $base, 'linked-parent722' );
    make_path($target);
    if ( !symlink( $target, $link ) ) {
        skip 'linked-parent runtime-layer fixture unavailable on this platform', 2;
    }
    my $runtime_root = File::Spec->catdir( $link, 'missing-runtime-layer722' );
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $base, workspace_roots => [$base], project_roots => [$base] );
    my $state_root = eval { $paths->_state_root_for_layer($runtime_root) };
    ok( defined $state_root && -d $state_root,
        'missing runtime-layer suffix beneath a valid link gets a hashed state root' );
    ok( !-e $runtime_root,
        'missing runtime-layer suffix is not created in the linked filesystem tree' );
}

# Native Windows Perl reads a junction's print name, which can be empty.
# Build that exact mount-point buffer and pin Perl/C identity parity.
SKIP: {
    skip 'blank-print-name mount-point reparse data is a Windows class, unrun on this leg', 19 if !$WIN;
    my $base = _cell_base();
    my $home = File::Spec->catdir( $base, 'blank-print-home722' );
    my $cwd = File::Spec->catdir( $home, 'work' );
    my $link = File::Spec->catdir( $base, 'blank-print-link722' );
    make_path($cwd);
    ok( mkdir($link), 'premise blank print: empty junction directory created' );
    my $buffer = _install_blank_print_junction( $link, $home );
    pass('premise blank print: substitute target installed and queried back');
    my $tag = unpack( 'V', substr( $buffer, 0, 4 ) );
    my ( $substitute_offset, $substitute_length, $print_offset, $print_length )
      = unpack( 'v4', substr( $buffer, 8, 8 ) );
    is( $tag, 0xA0000003, 'premise blank print: queried tag is mount-point' );
    ok( $substitute_length > 0 && $substitute_offset == 0,
        'premise blank print: substitute target is present at offset zero' );
    is( $print_length, 0, 'premise blank print: queried print name is empty' );
    ok( -d $link, 'premise blank print: Windows follows the junction directory' );
    ok( !-l $link, 'premise blank print: Perl -l does not recognise an empty print name' );
    my $native_readlink = readlink $link;
    ok( !defined $native_readlink, 'premise blank print: Perl readlink has no print-name target' );
    is( _identity($link), _identity($home),
        'Perl path identity uses the substitute target when the print name is empty' );
    my $fx = _fixture( label => 'blank-print', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $base, 'state' ) );
    _judge( $fx, 'blank-print-name junction', $link, $cwd );
}

# A dangling mount-point target remains recognisable from its reparse buffer
# even when normal attribute lookup cannot follow it.
SKIP: {
    skip 'dangling mount-point target is a Windows class, unrun on this leg', 6 if !$WIN;
    my $base = _cell_base();
    my $target = File::Spec->catdir( $base, 'dangling-target722' );
    my $link = File::Spec->catdir( $base, 'dangling-mount722' );
    make_path($target);
    ok( -d $target, 'premise dangling mount-point: target directory exists' );
    ok( mkdir($link), 'premise dangling mount-point: link directory created' );
    _install_blank_print_junction( $link, $target );
    pass('premise dangling mount-point: reparse target installed');
    remove_tree($target);
    ok( !-e $target, 'premise dangling mount-point: target removed after reparse install' );

    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $base, workspace_roots => [$base], project_roots => [$base] );
    my $error;
    eval { $paths->_state_root_for_layer($link); 1 } or $error = $@;
    like( $error || '', qr/Unable to resolve symbolic-link target in runtime path/,
        'dangling mount-point target produces a named identity error' );
    ok( !-d File::Spec->catdir( $base, 'state' ),
        'dangling mount-point target creates no lexical state root' );
}

# A substitute target that cannot round-trip through the active Windows code
# page must fail before a lexical state root is created.
SKIP: {
    skip 'non-ACP reparse target is a Windows class, unrun on this leg', 9 if !$WIN;
    require Encode;
    require Win32::API;
    my $get_acp = Win32::API->new( 'kernel32', 'GetACP', '', 'I' )
      or die "cannot load GetACP for non-ACP junction case\n";
    my $code_page = $get_acp->Call();
    my $encoding = $code_page == 65001 ? 'UTF-8' : 'cp' . $code_page;
    my $non_acp_character = "\x{1F4A9}";
    my $representable = eval {
        Encode::encode( $encoding, $non_acp_character, Encode::FB_CROAK() | Encode::LEAVE_SRC() );
        1;
    };
    skip "active code page $code_page represents the chosen target character", 5 if $representable;

    my $base = _cell_base();
    my $target = File::Spec->catdir( $base, "non-acp-target-$non_acp_character" );
    my $link = File::Spec->catdir( $base, 'non-acp-link722' );
    make_path($target);
    ok( -d $target, 'premise non-ACP: Unicode target directory exists' );
    ok( mkdir($link), 'premise non-ACP: reparse link directory created' );
    _install_blank_print_junction( $link, $target, unicode_target => 1 );
    pass('premise non-ACP: substitute target installed in reparse data');

    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $link, cwd => $base, workspace_roots => [$base], project_roots => [$base] );
    my $error;
    eval { $paths->_state_root_for_layer($link); 1 } or $error = $@;
    like( $error || '', qr/Unable to read symbolic-link target in runtime path/,
        'non-ACP substitute target produces a named identity error' );
    ok( !-d File::Spec->catdir( $base, 'state' ),
        'non-ACP substitute target creates no lexical state root' );
    my ( $rc, $sig, $out, $err ) = _run_ps1(
        File::Spec->catdir( $base, 'state' ), $link, $base );
    isnt( $rc, 0, 'C non-ACP substitute target fails state-root setup' );
    is( $sig, 0, 'C non-ACP substitute target exits without a signal' );
    like( $err, qr/Unable to resolve Windows reparse target for runtime state root/,
        'C non-ACP substitute target reports a named identity error' );
    ok( !-d File::Spec->catdir( $base, 'state' ),
        'C non-ACP substitute target creates no lexical state root' );
}

# Bounded poll and kill on every leg, the CommandRunner
# await_windows_command shape: Windows dispatches Perl alarm
# emulation only at operation boundaries (t/122), so an alarm
# around a blocking pipe read decides nothing there and a
# looping render would eat the leg. Output goes to files, never
# a pipe this process must drain, the child is polled with
# waitpid WNOHANG against a deadline, and expiry kills the tree
# (taskkill /T on Windows, kill 9 elsewhere) and names TIMED OUT.
# taskkill itself is bounded: on the collapsing Windows ARM64
# node of build 1542 a plain system taskkill took 230 seconds,
# so an unbounded expiry kill makes the child bound a fiction.
# Spawn it, poll five seconds, kill it if it is still standing.
sub _bounded_taskkill {
    my ($pid) = @_;
    return if $pid !~ /\A\d+\z/;
    my ( $fh, undef ) = File::Temp::tempfile( UNLINK => 1 );
    my $kpid = IPC::Open3::open3( undef, '>&' . fileno($fh), '>&' . fileno($fh),
                                  'taskkill', '/PID', $pid, '/T', '/F' );
    return if !$kpid;
    my $by = time() + 5;
    while ( time() < $by ) {
        return if waitpid( $kpid, 1 ) > 0;
        select undef, undef, undef, 0.05;
    }
    diag "bounded taskkill for pid $pid expired at five seconds: the "
      . 'tree may stand, the kill that follows takes the direct '
      . 'child only, and a grandchild such as icacls can orphan '
      . 'holding the share';
    kill 9, $kpid;
    my $reap_by = time() + 2;
    while ( time() < $reap_by ) {
        return if waitpid( $kpid, 1 ) > 0;
        select undef, undef, undef, 0.05;
    }
    return;
}

sub _run_limit {
    my ( $limit, @cmd ) = @_;
    # Windows list spawn wraps a spaced argument in double
    # quotes without escaping quotes inside it, and the C
    # runtime then re-splits it: the first hang guard passed
    # a -e script holding print "..." and the child silently
    # ran print looping722 (a bareword filehandle), exit 0,
    # no output, build 1464. A spaced argument ending in a
    # backslash escapes its closing quote the same way. No
    # lawful argument here holds either shape (Windows paths
    # cannot hold a double quote), so refuse loudly rather
    # than run a different command than the cell names.
    if ($WIN) {
        for my $a (@cmd) {
            die "harness: Windows argument holds a double quote: $a"
              if $a =~ /"/;
            die "harness: spaced Windows argument ends in a backslash: $a"
              if $a =~ /\s/ && $a =~ /\\\z/;
        }
    }
    my ( $out_fh, $out_name ) = File::Temp::tempfile( UNLINK => 1 );
    my ( $err_fh, $err_name ) = File::Temp::tempfile( UNLINK => 1 );
    binmode $out_fh, ':raw'; binmode $err_fh, ':raw';
    my $pid = IPC::Open3::open3( undef, '>&' . fileno($out_fh),
                                 '>&' . fileno($err_fh), @cmd );
    die "cannot run @cmd: $!" if !$pid;
    my $deadline = time() + $limit;
    my ( $status, $timed_out );
    while (1) {
        my $reaped = waitpid( $pid, 1 );
        if ( $reaped > 0 ) { $status = $?; last }
        if ( time() >= $deadline ) {
            $timed_out = 1;
            _bounded_taskkill($pid) if $WIN;
            kill 9, $pid;
            my $reap_by = time() + 10;
            while ( time() < $reap_by ) {
                my $r = waitpid( $pid, 1 );
                if ( $r > 0 ) { $status = $?; last }
                select undef, undef, undef, 0.05;
            }
            $status = 9 if !defined $status;
            last;
        }
        select undef, undef, undef, 0.02;
    }
    my %got;
    for my $pair ( [ out => $out_fh ], [ err => $err_fh ] ) {
        seek $pair->[1], 0, 0;
        local $/; $got{ $pair->[0] } = readline $pair->[1];
        $got{ $pair->[0] } = '' if !defined $got{ $pair->[0] };
    }
    my ( $out, $err ) = @got{qw(out err)};
    $err .= "\nTIMED OUT after $limit seconds\n" if $timed_out;
    utf8::decode($out) if !utf8::is_utf8($out);
    utf8::decode($err) if !utf8::is_utf8($err);
    return ( $status >> 8, $status & 127, $out, $err );
}

sub _run { return _run_limit( 60, @_ ) }

# Path spelling normalised for premise comparison only: extended
# prefix off, one separator, no trailing separator, case folded
# on Windows where the volume folds it.
sub _norm {
    my ($p) = @_;
    return '<undef>' if !defined $p;
    $p =~ s{\A\\\\\?\\}{};
    $p =~ tr{/}{\\} if $WIN;
    $p =~ s{[\\/]+\z}{};
    return $WIN ? lc $p : $p;
}

sub _identity {
    return Developer::Dashboard::PathIdentity::_path_identity(
        $_[0], empty_fallback => 1 );
}

sub _run_ps1 {
    my ( $state, $home, $cwd, %o ) = @_;
    local %ENV = %ENV;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    $ENV{HOME} = $home;
    if ( my $he = $o{home_env} ) {
        # Cell 21 only: no home variable survives from the leg
        # session, so the child can answer from the named road
        # alone and never from a standing HOME or USERPROFILE.
        delete @ENV{qw(HOME USERPROFILE HOMEDRIVE HOMEPATH)};
        @ENV{ keys %$he } = values %$he;
    }
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    $ENV{PERL5LIB} = join $PATH_SEP,
      File::Spec->catdir( $REPO, 'blib', 'lib' ),
      File::Spec->catdir( $REPO, 'blib', 'arch' ),
      File::Spec->catdir( $REPO, 'lib' ),
      ( $ENV{PERL5LIB} || '' );
    return _run( $^X, $HELPER, '--cwd', $cwd, '--mode', 'compact' );
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "$file: $!";
    local $/; my $bytes = <$fh>; close $fh;
    return defined $bytes ? $bytes : '';
}

# One isolated fixture per cell: a Perl-built home holding an ok
# collector and a stopped collector, exactly as t/1186 12b
# builds it, so a second tree in one cell can never poison or
# green the next.
sub _build_fixture {
    my ( $home, $cwd, $state ) = @_;
    make_path($cwd);
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $home, cwd => $cwd,
        workspace_roots => [$cwd], project_roots => [$cwd] );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    my $global = $config->load_global;
    $global->{collectors} = [
        map { +{ name => $_->[0], command => 'true', cwd => 'home', interval => 60,
                 indicator => { name => $_->[0], icon => $_->[1], priority => 1 } } }
        [ 'okprobe722', 'K' ], [ 'stopprobe722', 'X' ] ];
    $config->save_global($global);
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $n (qw(okprobe722 stopprobe722)) {
        $collector->mark_run_started( $n, { last_started_at => '2026-01-01T00:00:00' } );
        $collector->mark_run_finished( $n, exit_code => 0 );
    }
    $collector->record_stopped('stopprobe722');
    require Developer::Dashboard::JSON;
    my $rec_file = File::Spec->catfile( $paths->collector_dir('stopprobe722'), 'status.json' );
    my $rec = Developer::Dashboard::JSON::json_decode( _slurp($rec_file) );
    $rec->{$_} = '2026-01-01T00:00:01' for qw(last_completed_at last_run last_success_at);
    open my $wfh, '>', $rec_file or die "$rec_file: $!";
    print {$wfh} Developer::Dashboard::JSON::json_encode($rec);
    close $wfh or die "$rec_file: $!";
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $n (qw(okprobe722 stopprobe722)) {
        my $r = $store->get_indicator($n);
        $store->set_indicator( $n, %{ $r || {} }, status => 'ok' );
    }
    return $paths->state_root_key;
}

sub _fixture_child_key {
    my (%a) = @_;
    local $ENV{DASHBOARD_ISSUE722_FIXTURE_CHILD} = 1;
    my ( $rc, $sig, $key, $err ) = _run_limit(
        $a{timeout} || 60,
        $^X, $TEST_FILE, @a{qw(home cwd state)} );
    return ( undef,
        "fixture child rc=$rc sig=$sig err=$err"
      ) if $rc != 0 || $sig != 0 || $err ne '' || !defined $key || $key !~ /\A[0-9a-f]{32}\z/;
    return ( $key, undef );
}

sub _fixture {
    my (%a) = @_;
    my ( $home, $cwd, $state ) = @a{qw(home cwd state)};
    my $key;
    if ( $a{isolated} ) {
        my $err;
        ( $key, $err ) = _fixture_child_key(%a);
        die "fixture child failed: $err" if defined $err;
    }
    else {
        $key = _build_fixture( $home, $cwd, $state );
    }
    my $fx = { home => $home, cwd => $cwd, state => $state, key => $key,
               meta_file => File::Spec->catfile( $state, $key, 'runtime.json' ) };
    is_deeply( _roots($fx), [$key], "premise $a{label}: Perl built exactly its one hashed root" );
    $fx->{meta} = _slurp( $fx->{meta_file} );
    ok( length $fx->{meta}, "premise $a{label}: runtime metadata stands" );
    return $fx;
}

sub _roots {
    my ($fx) = @_;
    return [] if !-d $fx->{state};
    opendir my $dh, $fx->{state} or die "$fx->{state}: $!";
    my @d = sort grep { /\A[0-9a-f]{32}\z/ } readdir $dh;
    closedir $dh; return \@d;
}

sub _judge {
    my ( $fx, $label, $h, $c, %o ) = @_;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $fx->{state}, $h, $c,
        ( $o{home_env} ? ( home_env => $o{home_env} ) : () ) );
    { my $d = $out; utf8::encode($d); diag "$label stdout: $d"; }
    diag "$label stderr: $err" if $err ne '';
    is( $rc, 0, "$label: exit code 0" );
    is( $sig, 0, "$label: no signal" );
    like( $out, $STAMP, "$label: timestamp, never empty success" );
    is( $err, '', "$label: stderr empty" );
    like( $out, qr/\x{2705}K/, "$label: the Perl ok indicator is read, not a fresh missing one" );
    unlike( $out, qr/[\x{2705}\x{1F6A8}]X/, "$label: the Perl stopped record keeps its collector off the line" );
    is_deeply( _roots($fx), [ $fx->{key} ], "$label: no second hashed root - one tree both engines" );
    my $after = _slurp( $fx->{meta_file} );
    if ( $WIN || ( $o{meta_strict} && !$o{meta_record} ) ) {
        # AC2 strict on Windows, every linked cell: one tree is
        # not enough if the render still spells the runtime root
        # through the link and rewrites Perl's metadata.
        is( $after, $fx->{meta}, "$label: runtime.json bytes unchanged" );
    }
    else {
        # POSIX pre-existing, requirement 5: one tree stands and
        # the C render may rewrite only the runtime_root spelling.
        # Recorded exact, judged that nothing else moves, never a
        # green-by-skip and not a 722 fix.
        my ($before_root) = $fx->{meta} =~ /"runtime_root"\s*:\s*"([^"]*)"/;
        my ($after_root)  = $after =~ /"runtime_root"\s*:\s*"([^"]*)"/;
        diag "$label runtime_root before=[$before_root] after=[$after_root]";
        my $strip = sub { my $s = shift; $s =~ s/"runtime_root"\s*:\s*"[^"]*"/"runtime_root":"X"/; $s };
        is( $strip->($after), $strip->( $fx->{meta} ),
            "$label: metadata moves in the runtime_root spelling at most, recorded above" );
        ok( defined $after_root && length $after_root, "$label: runtime_root still named whole" );
    }
    return $out;
}

# A layer is judged by its config, t/1186 12b: a malformed
# config.json in a layer above the cwd must die loudly naming
# that file. The clean render of the same tree ran first, so a
# layer never found reds here and nothing else can answer.
sub _broken_layer_read {
    my ( $fx, $label, $layer_parent, $marker, $h, $c ) = @_;
    my $dir = File::Spec->catdir( $layer_parent, '.developer-dashboard', 'config' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'config.json' );
    open my $fh, '>', $file or die $!;
    print {$fh} '{broken722';
    close $fh;
    my ( $rc, $sig, $out, $err ) = _run_ps1( $fx->{state}, $h, $c );
    isnt( $rc, 0, "$label: a broken ancestor layer above the cwd is read, not lost" );
    is( $sig, 0, "$label: no signal" );
    like( $err, qr/decode/i, "$label: stderr names the decode failure" );
    like( $err,
        qr/\Q$marker\E[\\\/]\.developer-dashboard[\\\/]config[\\\/]config\.json/,
        "$label: stderr names the ancestor layer file whole" );
}

sub _link {
    my ( $link, $target, $label ) = @_;
    if ($WIN) {
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', $link, $target );
        diag "mklink /J $label rc=$rc out=$out err=$err";
        is( $rc, 0, "premise $label: mklink /J made the junction, no admin assumed" );
    }
    else {
        ok( symlink( $target, $link ), "premise $label: symlink made" ) or diag "symlink: $!";
    }
    ok( -d $link, "premise $label: the link is a directory" );
    my $is_l = -l $link ? 1 : 0;
    my $read = readlink $link;
    diag "premise $label: -l=$is_l readlink=" . ( defined $read ? $read : '<undef>' )
      . " link=$link target=$target";
    ok( $is_l, "premise $label: -l sees the link, as PathIdentity walks it" );
    return $link;
}

# _install_blank_print_junction($link, $target)
# Starts with a native junction, then writes its substitute name back with an
# empty print name and returns the queried record. Any unsupported Win32
# operation is a test failure.
# Input: an empty link directory and an existing absolute target directory.
# Output: verified FSCTL_GET_REPARSE_POINT byte buffer.
sub _install_blank_print_junction {
    my ( $link, $target, %options ) = @_;
    require Encode;
    require Win32API::File;
    my $junction_target = $target;
    if ( $options{unicode_target} ) {
        my ( $volume, $directories ) = File::Spec->splitpath($target);
        $junction_target = File::Spec->catpath( $volume, $directories, 'non-acp-seed722' );
        make_path($junction_target);
    }
    rmdir($link) or die "cannot remove empty blank-print fixture directory: $^E\n";
    my ( $mklink_rc, $mklink_sig, $mklink_out, $mklink_err )
      = _run( 'cmd', '/c', 'mklink', '/J', $link, $junction_target );
    die "cannot create native blank-print fixture junction: rc=$mklink_rc sig=$mklink_sig "
      . "stdout=[$mklink_out] stderr=[$mklink_err]\n"
      if $mklink_rc != 0 || $mklink_sig != 0;
    my $constant = \&Win32API::File::fileConstant;
    my $flags = $constant->('FILE_FLAG_OPEN_REPARSE_POINT')
      | $constant->('FILE_FLAG_BACKUP_SEMANTICS');
    my $handle = Win32API::File::CreateFile(
        $link, $constant->('GENERIC_WRITE'),
        $constant->('FILE_SHARE_READ') | $constant->('FILE_SHARE_WRITE')
          | $constant->('FILE_SHARE_DELETE'), [], $constant->('OPEN_EXISTING'), $flags, [] );
    die "cannot open blank-print junction for reparse write: $^E\n" if !$handle;

    my ( $buffer, $bytes, $substitute ) = ( '', 0, undef );
    if ( $options{unicode_target} ) {
        my $nt_target = $target;
        $nt_target =~ tr{/}{\\};
        $nt_target = '\\??\\' . $nt_target;
        $substitute = Encode::encode( 'UTF-16LE', $nt_target );
    }
    else {
        my $get_ok = Win32API::File::DeviceIoControl(
            $handle, 0x000900A8, [], 0, $buffer, 16384, $bytes, [] );
        if (!$get_ok || !defined $bytes || $bytes < 16) {
            my $error = "$^E";
            Win32API::File::CloseHandle($handle);
            die "cannot read native junction reparse data: $error\n";
        }
        my $tag = unpack( 'V', substr( $buffer, 0, 4 ) );
        my ( $substitute_offset, $substitute_length ) = unpack( 'v2', substr( $buffer, 8, 4 ) );
        if ( $tag != 0xA0000003 || !$substitute_length
            || 16 + $substitute_offset + $substitute_length > $bytes ) {
            Win32API::File::CloseHandle($handle);
            die "native junction has invalid substitute-name data\n";
        }
        $substitute = substr( $buffer, 16 + $substitute_offset, $substitute_length );
    }
    my $path_buffer = $substitute . "\0\0\0\0";
    my $record = pack( 'V v v v v v v', 0xA0000003, 8 + length($path_buffer),
        0, 0, length($substitute), length($substitute) + 2, 0 ) . $path_buffer;
    my $written = 0;
    my $set_ok = Win32API::File::DeviceIoControl(
        $handle, 0x000900A4, $record, length($record), [], 0, $written, [] );
    if (!$set_ok) {
        my $error = "$^E";
        Win32API::File::CloseHandle($handle);
        die "cannot install blank-print junction reparse data: $error\n";
    }

    ( $buffer, $bytes ) = ( '', 0 );
    my $get_ok = Win32API::File::DeviceIoControl(
        $handle, 0x000900A8, [], 0, $buffer, 16384, $bytes, [] );
    my $error = $get_ok ? '' : "$^E";
    my $close_ok = Win32API::File::CloseHandle($handle);
    die "cannot query blank-print junction reparse data: $error\n" if !$get_ok;
    die "cannot close blank-print junction reparse handle: $^E\n" if !$close_ok;
    die "blank-print junction returned a truncated reparse buffer\n"
      if !defined $bytes || $bytes < 16;
    return substr( $buffer, 0, $bytes );
}

sub _perl_key {
    my ( $fx, $h, $c ) = @_;
    local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $fx->{state};
    return Developer::Dashboard::PathRegistry->new(
        home => $h, cwd => $c,
        workspace_roots => [$c], project_roots => [$c] )->state_root_key;
}

# Set only where cell 12 really staged a short name in this run.
# Every cell base is a subdirectory of $base, so that is the
# same volume proved short-name enabled, mechanically - never
# an architecture or volume classifier. Cell 15 reads it: a
# no-short answer after a staged cell 12 is a hard red, so the
# deciding pack cannot green on a transient skip; where cell 12
# itself skipped, the named unrun skip stands.
my $short_name_staged = 0;
sub _cell_base { my $d = File::Spec->catdir( $base, 'c' . ++$seq ); make_path($d); $d }

# 0. The hang guard itself, on this leg: a helper that prints
#    and then loops for ever is killed at the limit and named,
#    in bounded wall time. Without this the loop cells below
#    could green by never returning, or eat the leg.
{
    # A script file, never -e: an inline script holds spaces
    # and quotes, and Windows list spawn silently re-splits
    # it (build 1464, see _run_limit).
    my $loop = File::Spec->catfile( $base, 'looping722.pl' );
    open my $lfh, '>', $loop or die "$loop: $!";
    print {$lfh} "\$| = 1;\nprint \"looping722 ready\\n\";\n1 while 1;\n";
    close $lfh or die "$loop: $!";
    my $t0 = time();
    my ( $rc, $sig, $out, $err ) = _run_limit( 3, $^X, $loop );
    my $elapsed = time() - $t0;
    diag "hang guard: rc=$rc sig=$sig elapsed=$elapsed err=$err";
    like( $out, qr/looping722 ready/, 'hang guard: the looping helper really ran' );
    like( $err, qr/TIMED OUT after 3 seconds/, 'hang guard: expiry is named, never a silent return' );
    # The true stated bound for _run_limit(3) on Windows: three
    # seconds to the deadline (four where integer time() rounds
    # that way), the bounded taskkill poll five, its reap two,
    # and the child reap ten - 20 to 21 seconds where taskkill
    # hangs and the killed child is unreapable for the full ten,
    # the collapsing node of build 1542 exactly. Under 25 names
    # that total with the spawn, so a correct bound never reds
    # this cell on the leg the bound exists for.
    ok( $elapsed >= 3 && $elapsed < 25,
        "hang guard: killed at the limit in bounded time (${elapsed}s)" );
}

# 1. AC1/AC2, the reproduced cell: junction home, control first.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'home', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, 'real home control', $home, $cwd, meta_strict => 1 );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'home' );
    isnt( $link, $home, 'premise home: link and real spellings differ, so one tree is a real judgement' );
    my $lcwd = File::Spec->catdir( $link, 'work' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key},
        'premise home: Perl state key through the link is the real key' );
    is_deeply( _roots($fx), [ $fx->{key} ], 'premise home: exactly one hashed root before the C linked render' );
    _judge( $fx, $WIN ? 'junction home' : 'symlink home control', $link, $lcwd );
}

# 2. A junctioned ancestor of home and project, with the layer
#    between home and cwd read through the link.
{
    my $b = _cell_base();
    my $anc  = File::Spec->catdir( $b, 'anc722' );
    my $home = File::Spec->catdir( $anc, 'home722' );
    my $proj = File::Spec->catdir( $home, 'proj722' );
    my $cwd  = File::Spec->catdir( $proj, 'sub', 'deep' );
    my $fx = _fixture( label => 'ancestor', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $lanc = _link( File::Spec->catdir( $b, 'linkanc722' ), $anc, 'ancestor' );
    my $lhome = File::Spec->catdir( $lanc, 'home722' );
    my $lcwd  = File::Spec->catdir( $lhome, 'proj722', 'sub', 'deep' );
    is( _perl_key( $fx, $lhome, $lcwd ), $fx->{key}, 'premise ancestor: Perl key through the linked ancestor' );
    _judge( $fx, 'junctioned ancestor', $lhome, $lcwd );
    _broken_layer_read( $fx, 'junctioned ancestor layer', $proj, 'proj722', $lhome, $lcwd );
}

# 3/4. Physical cwd against linked home, and the reverse. The
# descendant check is the seam: lexical identity makes home stop
# being the stop directory, the layer vanishes, and the broken
# config cell reds even where the hash cell alone might be read
# as the whole story.
for my $arm ( [ 'physical cwd, linked home', 1 ], [ 'linked cwd, physical home', 0 ] ) {
    my ( $label, $linked_home ) = @{$arm};
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $proj = File::Spec->catdir( $home, 'proj722' );
    my $cwd  = File::Spec->catdir( $proj, 'sub', 'deep' );
    my $fx = _fixture( label => $label, home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, $label );
    my $lcwd = File::Spec->catdir( $link, 'proj722', 'sub', 'deep' );
    my ( $h, $c ) = $linked_home ? ( $link, $cwd ) : ( $home, $lcwd );
    is( _perl_key( $fx, $h, $c ), $fx->{key}, "premise $label: Perl key is the real key" );
    _judge( $fx, $label, $h, $c );
    _broken_layer_read( $fx, "$label layer", $proj, 'proj722', $h, $c );
}

# 5. Chained links within the bound: four links deep, each
#    premise recorded. A fix that resolves one hop, or only the
#    leaf component, reds here.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'chain', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $target = $home;
    my $link;
    my $collapsed = 0;
    for my $n ( 1 .. 4 ) {
        $link = _link( File::Spec->catdir( $b, "chain722-$n" ), $target, "chain $n" );
        # Each hop must name the previous link, or a collapsed
        # chain would green a one-hop fix as four hops.
        my $stored = _norm( readlink $link );
        if ( $stored eq _norm($target) ) {
            pass("premise chain $n: readlink names the previous link whole");
        }
        elsif ( $WIN && $stored eq _norm($home) ) {
            $collapsed++;
            diag "premise chain $n: NTFS collapsed the hop to the real home";
        }
        else {
            is( $stored, _norm($target),
                "premise chain $n: readlink names the previous link whole" );
        }
        $target = $link;
    }
    # A collapsed hop prints no premise TAP, so the named skip
    # carries the collapsed hops plus the Perl-key is and the
    # eight Windows _judge cells: both arms print the same
    # total, and the skip stands inside its labelled block
    # (outside one, Test::More dies and the whole file is lost).
    SKIP: {
        skip 'chained links unstageable: NTFS collapsed a junction hop to the real home, named unrun',
            $collapsed + 9
            if $collapsed;
        my $lcwd = File::Spec->catdir( $link, 'work' );
        is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise chain: Perl key through four links' );
        _judge( $fx, 'chained links', $link, $lcwd );
    }
}

# 6. Relative target. POSIX: the symlink target itself is
#    relative. Windows: junctions store an absolute target, so
#    the junction is made with relative arguments from its own
#    directory and the stored spelling is recorded; a relative
#    directory symlink needs rights not assumed here, named in
#    the head comment, never claimed.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'relative', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = File::Spec->catdir( $b, 'rellink722' );
    require Cwd;
    my $here = Cwd::getcwd();
    chdir $b or die "chdir $b: $!";
    if ($WIN) {
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', 'rellink722', 'realhome722' );
        diag "mklink /J relative rc=$rc out=$out err=$err";
        is( $rc, 0, 'premise relative: junction made from relative arguments' );
    }
    else {
        ok( symlink( 'realhome722', 'rellink722' ), 'premise relative: relative symlink target made' );
        is( readlink($link), 'realhome722', 'premise relative: the stored target is relative whole' );
    }
    chdir $here or die "chdir back: $!";
    ok( -l $link && -d $link, 'premise relative: the link stands as a directory' );
    diag 'premise relative: readlink=' . ( readlink($link) // '<undef>' );
    is( _norm( readlink $link ), _norm($home),
        'premise relative: stored target judged whole (junction absolute, POSIX relative resolved by the link)'
      ) if $WIN;
    my $lcwd = File::Spec->catdir( $link, 'work' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise relative: Perl key is the real key' );
    _judge( $fx, 'relative target', $link, $lcwd );
}

# 7. Self-referential link spelled repeatedly: home/j is home,
#    HOME is home/j/j/j. Finite, correct, and a hop counter that
#    refuses a repeated component instead of a true loop reds.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'selfref', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _link( File::Spec->catdir( $home, 'j722' ), $home, 'selfref' );
    my $h = File::Spec->catdir( $home, 'j722', 'j722', 'j722' );
    my $c = File::Spec->catdir( $h, 'work' );
    ok( -d $c, 'premise selfref: the repeated spelling is a real directory' );
    is( _perl_key( $fx, $h, $c ), $fx->{key}, 'premise selfref: Perl key is the real key' );
    _judge( $fx, 'self-referential repeated', $h, $c );
}

# 8. Loop and dangling: loud named failure, no tree, no hang
#    (the 60 second alarm in _run names a hang in stderr).
sub _loud_no_tree {
    my ( $label, $b, $h ) = @_;
    my $state = File::Spec->catdir( $b, 'state-loud' );
    my $cwd = File::Spec->catdir( $b, 'work' );
    make_path($cwd);
    # Real-home control in this same fixture first, so a broken
    # helper or environment can never green the loud cell.
    my $real = File::Spec->catdir( $b, 'loudcontrol722' );
    make_path( File::Spec->catdir( $real, 'work' ) );
    my ( $crc, $csig, $cout, $cerr ) = _run_ps1(
        File::Spec->catdir( $b, 'state-control' ), $real,
        File::Spec->catdir( $real, 'work' ) );
    is( $crc, 0, "$label control: the same helper renders a real home" );
    like( $cout, $STAMP, "$label control: a real render, timestamp whole" );
    my ( $rc, $sig, $out, $err ) = _run_ps1( $state, $h, $cwd );
    diag "$label rc=$rc err=$err";
    isnt( $rc, 0, "$label: loud failure, never a silent render" );
    ok( length $err, "$label: stderr names the failure" );
    like( $err, qr/\Q$h\E/i,
        "$label: stderr identifies the failing home link spelling" );
    unlike( $err, qr/TIMED OUT/, "$label: no hang" );
    is_deeply( _roots( { state => $state } ), [], "$label: no hashed state tree minted" );
}
{
    my $b = _cell_base();
    my $target = File::Spec->catdir( $b, 'gonetarget722' );
    make_path($target);
    my $link = _link( File::Spec->catdir( $b, 'dangle722' ), $target, 'dangling' );
    remove_tree($target);
    ok( -l $link && !-d $link, 'premise dangling: the link stands, its target is gone' );
    _loud_no_tree( 'dangling link home', $b, $link );
}
{
    my $b = _cell_base();
    if ($WIN) {
        # Try to build a true loop for real: L to T, T removed,
        # T as a junction back to L. If mklink refuses, the class
        # is unstageable on this leg and named, never a pass.
        my $t = File::Spec->catdir( $b, 'loopt722' );
        make_path($t);
        my $l = _link( File::Spec->catdir( $b, 'loopl722' ), $t, 'loop first' );
        remove_tree($t);
        my ( $rc, $sig, $out, $err ) = _run( 'cmd', '/c', 'mklink', '/J', $t, $l );
        diag "mklink /J loop second rc=$rc out=$out err=$err";
        SKIP: {
            if ( $rc == 0 && -l $t ) {
                ok( !-d $l, 'premise loop: the junction loop resolves to no directory' );
                _loud_no_tree( 'junction loop home', $b, $l );
            }
            else {
                skip 'true unresolvable junction loop unstageable: mklink refused the second junction, named unrun', 8;
            }
        }
    }
    else {
        my $l1 = File::Spec->catdir( $b, 'loop1' );
        my $l2 = File::Spec->catdir( $b, 'loop2' );
        symlink( $l2, $l1 ) or die $!;
        symlink( $l1, $l2 ) or die $!;
        ok( -l $l1 && !-d $l1, 'premise loop: the symlink loop resolves to no directory' );
        _loud_no_tree( 'symlink loop home', $b, $l1 );
    }
}

# 9. Forward-slash linked spelling: 585 separator parity beside
#    the link, so a reparse walk that only splits on backslash
#    reds. POSIX this is the native spelling and a control.
{
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $fx = _fixture( label => 'separators', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'separators' );
    my $h = $link; $h =~ tr{\\}{/};
    my $c = "$h/work";
    diag "premise separators: HOME=$h";
    is( _perl_key( $fx, $h, $c ), $fx->{key},
        'premise separators: Perl key through the forward-slash link is the real key' );
    _judge( $fx, 'forward-slash linked home', $h, $c );
}

# 10. Spaces and non-ASCII in the real and linked names.
{
    my $b = _cell_base();
    # Bytes whole: a flagged string downgrades in %ENV and the
    # engines would judge different names, a fixture fault.
    my $e = "\x{e9}"; utf8::encode($e);
    my $home = File::Spec->catdir( $b, "ho me caf${e}722" );
    my $cwd  = File::Spec->catdir( $home, 'wo rk' );
    my $fx = _fixture( label => 'spaces non-ASCII', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    # Metadata bytes are recorded, not gated, in this cell only:
    # the real-home control itself proved Perl JSON and C spell a
    # non-ASCII runtime_root in different encodings before any
    # link exists (20 Dec 2026, Linux). That pre-existing
    # encoding disagreement is named to Ryan in the record; the
    # link is judged by tree, ok and stopped, and every ASCII
    # linked cell keeps AC2 bytes strict.
    _judge( $fx, 'spaces non-ASCII control', $home, $cwd, meta_record => 1 );
    my $link = _link( File::Spec->catdir( $b, "li nk caf${e}722" ), $home, 'spaces non-ASCII' );
    my $lcwd = File::Spec->catdir( $link, 'wo rk' );
    is( _perl_key( $fx, $link, $lcwd ), $fx->{key}, 'premise spaces non-ASCII: Perl key is the real key' );
    _judge( $fx, 'spaces non-ASCII linked', $link, $lcwd, meta_record => 1 );
}

# 11. Case, same supplied spelling both engines. Perl builds
#     with the miscased HOME on Windows and C renders the same
#     spelling: one tree or a same-spelling disagreement for
#     Ryan (723), never a folded hash demanded here. A
#     final-path-only fix reds: it answers on-disk case.
{
    my $b = _cell_base();
    my $ondisk = File::Spec->catdir( $b, 'MixedCaseHome722' );
    make_path( File::Spec->catdir( $ondisk, 'Work' ) );
    my $supplied = $WIN ? uc($ondisk) : $ondisk;
    diag "premise case: on disk=$ondisk supplied=$supplied";
    ok( -d $supplied, 'premise case: the supplied spelling is a directory on this leg' );
    if ($WIN) {
        # Settled by 723 staging build 1455: Windows abs_path and
        # Perl identity preserve the SUPPLIED case (lower stayed
        # lower, upper stayed upper, disk MixedCase723 different;
        # drive letter uppercased, already upper here - drive-
        # letter case itself is issue 723, never gated in 722).
        # Asserted,
        # so a leg answering on-disk case reds loudly here rather
        # than silently reversing what the cell below demands.
        my $abs = Cwd::abs_path($supplied);
        my $id  = _identity($supplied);
        diag "premise case: abs_path=$abs identity=$id";
        is( $id, $supplied,
            'premise case: Perl identity hashes the supplied spelling whole (1455)' );
        my $fwd = $supplied; $fwd =~ tr{\\}{/};
        is( $abs, $fwd, 'premise case: abs_path preserves supplied case (1455)' );
        isnt( $id, $ondisk, 'premise case: identity is not the on-disk spelling' );
    }
    my $cwd = File::Spec->catdir( $supplied, $WIN ? 'WORK' : 'Work' );
    my $fx = _fixture( label => 'case', home => $supplied, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, 'case same spelling', $supplied, $cwd, meta_strict => 1 );
}

# 12. 8.3 short name, same supplied spelling both engines, and
#     a junction to the long home rendered through the link
#     beside it. No short name on the volume is named unrun.
SKIP: {
    skip '8.3 short names are a Windows class, unrun on this leg', 13 if !$WIN;
    my $b = _cell_base();
    my $ondisk = File::Spec->catdir( $b, 'longhome722directory' );
    make_path( File::Spec->catdir( $ondisk, 'work' ) );
    my $short = eval { require Win32; Win32::GetShortPathName($ondisk) };
    diag "premise 8.3: long=$ondisk short=" . ( $short // '<none>' )
      . ' Win32::GetShortPathName' . ( $@ ? " error=$@" : '' );
    skip '8.3 unstageable: this volume made no short name, named unrun', 13
      if !defined $short || $short eq $ondisk || !-d $short;
    $short_name_staged = 1;
    # Unsettled until this leg answers: does Perl identity keep
    # the short spelling or expand it? Diagged and asserted to
    # be one of the two known spellings, so the direction the
    # fix must take is read off this run, and a third spelling
    # reds loudly. The cell demands engine agreement either way.
    my $id = _identity($short);
    diag "premise 8.3: abs_path=" . ( Cwd::abs_path($short) // '<undef>' )
      . " identity=$id direction="
      . ( $id eq $short ? 'short preserved' : $id eq $ondisk ? 'expanded long' : 'OTHER' );
    ok( $id eq $short || $id eq $ondisk,
        'premise 8.3: Perl identity is the short or the long spelling, direction diagged above' );
    my $link = _link( File::Spec->catdir( $b, 'link83home722' ), $ondisk, '8.3 long-home junction' );
    ok( -d $link, 'premise 8.3 junction: the link reaches the long home' );
    my $link_short = eval { Win32::GetShortPathName($link) };
    diag "premise 8.3 junction: link=$link short=" . ( $link_short // '<none>' );
    ok( defined $link_short && $link_short ne $link && -d $link_short,
        'premise 8.3 junction: the junction also has a usable short spelling' );
    skip '8.3 junction short spelling unavailable on this volume, named unrun', 10
      if !defined $link_short || $link_short eq $link || !-d $link_short;
    my $cwd = File::Spec->catdir( $link_short, 'work' );
    my $fx = _fixture( label => '8.3 junction', home => $link_short, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    _judge( $fx, '8.3 junction home', $link_short, $cwd, meta_strict => 1 );
}

# 13. UNC stands LAST in this file, after cell 20 and the named
#     unrun skips (build 1542, Ryan ruling 20 Dec 2026): it is
#     independent - its own cell base, no shared flag - so a
#     collapsing share can never eat sections 14-20 again.
# 14. Extended-length spelling composed with a junction (722 and
#     723 together, Ryan 20 Dec 2026). 723's guard preserves an
#     extended spelling Perl preserves; 722's walk resolves a
#     junction Perl resolves. Guard first whole can mint a second
#     tree if Perl -l fires under the extended prefix, and walk
#     then _fullpath whole folds the ordinary extended spelling
#     t/1258 section 7 pins. Neither order is prescribed here: the
#     Perl answer is derived in-cell (-l, readlink, identity and
#     state key diagged), the fixture is Perl-built under the
#     spelling that answer selects (plain where Perl resolves the
#     junction, extended where it does not, so the ok and stopped
#     cells are load-bearing in both directions), and C must equal
#     Perl exactly - one root, ok read, stopped off, runtime.json
#     bytes strict. Ordinary extended stays t/1258 section 7,
#     unweakened and not duplicated here.
SKIP: {
    skip 'extended-length junction is a Windows class, unrun on this leg', 17 if !$WIN;
    my $b = _cell_base();
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    make_path( $cwd, File::Spec->catdir( $home, '.developer-dashboard' ) );
    my $link = _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'extended junction' );
    my $ext  = '\\\\?\\' . $link;
    ok( -d $ext, 'premise extended junction: the extended spelling is a directory' );
    my $state     = File::Spec->catdir( $b, 'state' );
    my $id        = _identity($ext);
    my $ext_key   = _perl_key( { state => $state }, $ext,  $cwd );
    my $plain_key = _perl_key( { state => $state }, $home, $cwd );
    diag 'premise extended junction: -l=' . ( -l $ext ? 1 : 0 )
      . ' readlink=' . ( readlink($ext) // '<undef>' )
      . " identity=$id perl_key=$ext_key plain_key=$plain_key direction="
      . ( $ext_key eq $plain_key ? 'Perl resolves under the prefix' : 'Perl stays extended' );
    ok( $id eq _identity($home) || $id =~ /\A\\\\\?\\/,
        'premise extended junction: Perl identity is the plain real home or still carries the extended prefix, and any prefixed spelling (extended link, extended real or name moved) is judged by the exact key agreement below, none prescribed' );
    isnt( _identity($home), File::Spec->canonpath($ext),
        'premise extended junction: plain real and extended link spellings differ, so one tree can tell the orders apart' );
    my $fx = _fixture( label => 'extended junction',
                       home => ( $ext_key eq $plain_key ? $home : $ext ),
                       cwd => $cwd, state => $state );
    is( _perl_key( $fx, $ext, $cwd ), $fx->{key},
        'premise extended junction: the Perl-derived key for the extended spelling is the fixture root' );
    _judge( $fx, 'extended junction home', $ext, $cwd );
}

# 15. Extended 8.3 same spelling: the short name under the
#     extended prefix, Perl key derived in-cell, C exactly that
#     root. A walk that folds the prefix, or a guard that expands
#     or preserves against Perl, reds. No short name is the named
#     skip only where cell 12 also made none in this run; cell 12
#     staged one on this same volume and a no-short answer here
#     (transient included) is a hard red of all 15, never a skip
#     the deciding pack can green on. Observability is the Perl
#     state key itself differing from the plain long key, asserted
#     before the fixture - spellings differing by the prefix alone
#     prove nothing about the key a folding C would hash.
SKIP: {
    skip 'extended 8.3 is a Windows class, unrun on this leg', 15 if !$WIN;
    my $b = _cell_base();
    my $ondisk = File::Spec->catdir( $b, 'longhome722directory' );
    make_path( File::Spec->catdir( $ondisk, 'work' ),
               File::Spec->catdir( $ondisk, '.developer-dashboard' ) );
    my $short = eval { require Win32; Win32::GetShortPathName($ondisk) };
    diag "premise extended 8.3: long=$ondisk short=" . ( $short // '<none>' )
      . ' Win32::GetShortPathName' . ( $@ ? " error=$@" : '' );
    if ( !defined $short || $short eq $ondisk || !-d $short ) {
        if ($short_name_staged) {
            fail( "extended 8.3: cell 12 staged a short name in this run on this volume, so no short name here is a hard red, never a skip (cell $_ of 15 unjudged)" )
              for 1 .. 15;
            last SKIP;
        }
        skip 'extended 8.3 unstageable: this volume made no short name and cell 12 made none either, named unrun', 15;
    }
    my $ext = '\\\\?\\' . $short;
    my $cwd = File::Spec->catdir( $ondisk, 'work' );
    ok( -d $ext, 'premise extended 8.3: the extended short spelling is a directory' );
    my $id = _identity($ext);
    diag "premise extended 8.3: identity=$id direction="
      . ( $id eq File::Spec->canonpath($ext) ? 'short and prefix preserved'
        : $id =~ /\A\\\\\?\\/ ? 'prefix preserved, name moved' : 'OTHER' );
    like( $id, qr/\A\\\\\?\\/,
        'premise extended 8.3: Perl identity still carries the extended prefix (t/1258 section 7)' );
    isnt( _identity($ondisk), File::Spec->canonpath($ext),
        'premise extended 8.3: plain long and extended short spellings differ' );
    my $state = File::Spec->catdir( $b, 'state' );
    isnt( _perl_key( { state => $state }, $ext, $cwd ),
          _perl_key( { state => $state }, $ondisk, $cwd ),
        'premise extended 8.3: the Perl state key for the extended spelling differs from the plain long key, so a folding C keys a second tree and reds' );
    my $fx = _fixture( label => 'extended 8.3', home => $ext, cwd => $cwd,
                       state => $state );
    is( _perl_key( $fx, $ext, $cwd ), $fx->{key},
        'premise extended 8.3: the Perl-derived key is the fixture root' );
    _judge( $fx, 'extended 8.3 same spelling', $ext, $cwd, meta_strict => 1 );
}
# 16. Drive-relative junction home (hostile read 68cad586, Ryan
#     20 Dec 2026). HOME as supplied may be C:linkleaf, no
#     separator: paths.home is getenv HOME verbatim, Perl rel2abs
#     resolves it against that drive's current directory and then
#     walks the junction to the real identity, and master C
#     _fullpath did the same. A component walk that treats it as
#     ordinary relative cats the cwd in front of the whole
#     C:linkleaf component, finds nothing there and falls back to
#     the supplied spelling - a silent second tree for a spelling
#     that worked before 722, req3/req4. The test process chdirs
#     to the cell base (the helper never chdirs; --cwd is a path
#     only, so the child inherits this process cwd and both
#     engines resolve the drive-relative spelling against the
#     same directory), restores after, and no fix is prescribed:
#     absolutising a two-character root through the CRT before
#     the walk, or any equivalent that lands on Perl's key,
#     greens.
SKIP: {
    skip 'drive-relative junction is a Windows class, unrun on this leg', 17 if !$WIN;
    my $b = _cell_base();
    skip 'drive-relative unstageable: the cell base is not on a drive letter, named unrun', 17
      if $b !~ /\A([A-Za-z]):\\/;
    my $drive = $1;
    my $home  = File::Spec->catdir( $b, 'realhome722' );
    my $cwd   = File::Spec->catdir( $home, 'work' );
    my $fx    = _fixture( label => 'drive-relative', home => $home, cwd => $cwd,
                          state => File::Spec->catdir( $b, 'state' ) );
    _link( File::Spec->catdir( $b, 'linkhome722' ), $home, 'drive-relative' );
    my $spelling = $drive . ':linkhome722';
    my $restore  = Cwd::getcwd();
    chdir $b or die "chdir $b: $!";
    diag 'premise drive-relative: spelling=' . $spelling
      . ' process cwd=' . Cwd::getcwd()
      . ' identity=' . _identity($spelling)
      . ' real=' . _identity($home);
    ok( -d $spelling, 'premise drive-relative: the drive-relative spelling is a directory from this cwd' );
    ok( -l $spelling, 'premise drive-relative: -l sees the junction through that spelling' );
    isnt( _identity($home), File::Spec->canonpath($spelling),
        'premise drive-relative: real identity and supplied spelling differ, so a supplied-spelling fallback keys a second tree and reds' );
    is( _perl_key( $fx, $spelling, $cwd ), $fx->{key},
        'premise drive-relative: the Perl-derived key for the drive-relative junction is the plain real key' );
    _judge( $fx, 'drive-relative junction home', $spelling, $cwd );
    chdir $restore or die "chdir $restore: $!";
}
# A subst letter staged by cell 18 is removed even if a death
# aborts the file before its asserted cleanup.
my $subst_cleanup;
END { system 'subst', "$subst_cleanup:", '/d' if $subst_cleanup }

# 17. Bare same-drive spelling (cell 16 attack, Ryan ruling
#     20 Dec 2026): HOME is letter and colon alone, the fixture
#     home is the cell base the process chdirs to, so that
#     drive's current directory is the home and the empty
#     remainder must land there - never the drive root, never
#     an empty or supplied fallback. Staged unconditionally
#     wherever cell 16 stages; the only skips are cell 16's own
#     named arms.
SKIP: {
    skip 'bare drive is a Windows class, unrun on this leg', 16 if !$WIN;
    my $b = _cell_base();
    skip 'bare drive unstageable: the cell base is not on a drive letter, named unrun', 16
      if $b !~ /\A([A-Za-z]):\\/;
    my $spelling = $1 . ':';
    my $cwd = File::Spec->catdir( $b, 'work' );
    my $fx  = _fixture( label => 'bare drive', home => $b, cwd => $cwd,
                        state => File::Spec->catdir( $b, 'state' ) );
    my $restore = Cwd::getcwd();
    chdir $b or die "chdir $b: $!";
    my $bare_paths = Developer::Dashboard::PathRegistry->new(
        home => $spelling, cwd => $cwd,
        workspace_roots => [$cwd], project_roots => [$cwd] );
    is( $bare_paths->home_runtime_path,
        File::Spec->catdir( $b, '.developer-dashboard' ),
        'bare drive home: the runtime layer is joined to the drive current directory' );
    diag 'premise bare drive: spelling=' . $spelling
      . ' process cwd=' . Cwd::getcwd() . ' identity=' . _identity($spelling);
    ok( -d $spelling, 'premise bare drive: the bare spelling is a directory from this cwd' );
    is( _identity($spelling), _identity($b),
        'premise bare drive: Perl resolves the empty remainder to that drive current directory whole' );
    isnt( _identity($b), File::Spec->canonpath($spelling),
        'premise bare drive: real identity and supplied spelling differ, so a supplied fallback keys a second tree and reds' );
    is( _perl_key( $fx, $spelling, $cwd ), $fx->{key},
        'premise bare drive: the Perl-derived key for the bare spelling is the plain home key' );
    _judge( $fx, 'bare drive home', $spelling, $cwd );
    chdir $restore or die "chdir $restore: $!";
    is( Cwd::getcwd(), $restore, 'bare drive: process cwd restored' );
}

# 18. Different-drive drive-relative junction home (cell 16
#     attack, Ryan ruling 20 Dec 2026). The smallest partial
#     fix for cell 16 - strip the two drive characters and
#     resolve against the process cwd - greens the same drive
#     and silently resolves a different drive on the wrong
#     drive, so this cell stages one: a subst of a demonstrably
#     unused letter to a cell-owned base, or an existing second
#     drive where subst offers nothing. That drive's current
#     directory is a non-root cell directory (a root cwd would
#     green with no inheritance at all), the process returns to
#     the base drive, a decoy of the same leaf stands in the
#     process cwd, and =X: inheritance to the child is proven
#     by a child probe under the same environment copy the
#     helper gets, never assumed. Only the real identity
#     greens; the Perl answer is derived in-cell, so a junction
#     target stored through a subst in either spelling is
#     judged by agreement, never prescribed. A leg offering
#     neither subst nor a writable second drive skips by name
#     with the evidence diagged, never a pass; once staging
#     succeeds every premise reds hard. Whatever a leg cannot
#     stage stays named unrun in the POD, and the hostile read
#     of the fix is bound regardless to judge the two-character
#     root road whole in code: strip-drive, a process-cwd
#     fallback or an empty-remainder accident is refused there,
#     drive-relative resolves per-drive by the CRT or a proven
#     equivalent, outcome bound here.
SKIP: {
    skip 'different drive is a Windows class, unrun on this leg', 28 if !$WIN;
    my $b = _cell_base();
    skip 'different drive unstageable: the cell base is not on a drive letter, named unrun', 28
      if $b !~ /\A([A-Za-z]):\\/;
    my $base_drive = uc $1;
    my ( $letter, $xbase, $gone, $subst, $unique );
    my $evidence = '';
    my $target = File::Spec->catdir( $b, 'substbase722' );
    make_path( File::Spec->catdir( $target, 'cell722' ) );
    for my $l ( grep { $_ ne $base_drive } reverse 'D' .. 'Z' ) {
        next if -d "$l:\\";
        my ( $rc, $sig, $out, $err ) = _run( 'subst', "$l:", $target );
        $evidence .= " subst $l: rc=$rc out=$out err=$err";
        if ( $rc == 0 && -d "$l:\\cell722" ) {
            ( $letter, $xbase, $gone, $subst ) = ( $l, "$l:\\cell722", "$l:\\", 1 );
            $subst_cleanup = $l;
            last;
        }
        _run( 'subst', "$l:", '/d' ) if $rc == 0;
    }
    if ( !$letter ) {
        for my $l ( grep { $_ ne $base_drive && -d "$_:\\" } 'D' .. 'Z' ) {
            my $u = "$l:\\dd722-$$-$seq";
            if ( -e $u ) {
                $evidence .= " second drive $l: $u already exists, not adopted or removed";
                next;
            }
            my $ok = eval { make_path( File::Spec->catdir( $u, 'cell722' ) ); 1 };
            $evidence .= " second drive $l: " . ( $ok ? 'made' : "refused $@" );
            if ( $ok && -d File::Spec->catdir( $u, 'cell722' ) ) {
                ( $letter, $unique, $gone ) = ( $l, $u, $u );
                $xbase = File::Spec->catdir( $u, 'cell722' );
                last;
            }
        }
    }
    diag 'premise different drive staging: ' . ( length $evidence ? $evidence : '<none>' );
    skip 'different drive unstageable on this leg: no subst letter and no writable second drive, evidence above, named unrun', 28
      if !$letter;
    ok( $letter ne $base_drive,
        "premise different drive: drive $letter staged, not the process drive $base_drive" );
    ok( -d $xbase, 'premise different drive: the non-root cell directory on that drive stands' );
    my $real = File::Spec->catdir( $xbase, 'realhome722' );
    make_path($real);
    _link( File::Spec->catdir( $xbase, 'linkhome722' ), $real, 'different drive' );
    my $decoy = File::Spec->catdir( $b, 'linkhome722' );
    make_path($decoy);
    my $spelling = $letter . ':linkhome722';
    my $restore  = Cwd::getcwd();
    chdir $xbase or die "chdir $xbase: $!";
    chdir $b     or die "chdir $b: $!";
    $ENV{"=$letter:"} = $xbase;
    # Build 1548, Windows x64, proved the staging seam: Perl
    # chdir is SetCurrentDirectory only and never writes the
    # CRT per-drive bookkeeping, and a =$letter: assigned after
    # CRT start is ignored in this process - in-process
    # getdcwd answered the drive ROOT, rel2abs walked
    # Z:\linkhome722, identity fell back supplied, while the
    # C child, whose CRT starts from the inherited =$letter:,
    # keyed the real tree whole. A shell sets =$letter: before
    # it spawns anything, so the Perl answers here are derived
    # in a child Perl under the same environment copy the
    # helper gets - the process shape a real HOME arrives in,
    # never assumed and never in-process.
    my $probe = File::Spec->catfile( $b, 'dcwd722.pl' );
    open my $pfh, '>', $probe or die "$probe: $!";
    print {$pfh} <<'PROBE722';
use strict;
use warnings;
use Cwd ();
my ( $mode, @a ) = @ARGV;
if ( $mode eq 'dcwd' ) { print Cwd::getdcwd( $a[0] ); }
elsif ( $mode eq 'link' ) { print( -l $a[0] ? 1 : 0 ); }
elsif ( $mode eq 'perl-state' ) {
    require Developer::Dashboard::PathRegistry;
    my ( $state, $home, $cwd ) = @a;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $home, cwd => $cwd,
        workspace_roots => [$cwd], project_roots => [$cwd] );
    my $root = $paths->state_root;
    my $file = File::Spec->catfile( $root, 'runtime.json' );
    open my $rfh, '<:raw', $file or die "$file: $!";
    local $/;
    my $bytes = <$rfh>;
    close $rfh or die "$file: $!";
    print STDOUT $bytes;
}
elsif ( $mode eq 'identity' ) {
    require Developer::Dashboard::PathIdentity;
    print Developer::Dashboard::PathIdentity::_path_identity(
        $a[0], empty_fallback => 1 );
}
elsif ( $mode eq 'key' ) {
    require Developer::Dashboard::PathRegistry;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $a[0];
    print Developer::Dashboard::PathRegistry->new(
        home => $a[1], cwd => $a[2],
        workspace_roots => [ $a[2] ], project_roots => [ $a[2] ]
    )->state_root_key;
}
elsif ( $mode eq 'runtime-details' ) {
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::PathIdentity;
    $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $a[0];
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $a[1], cwd => $a[2],
        workspace_roots => [ $a[2] ], project_roots => [ $a[2] ]
    );
    my ($drive) = $a[1] =~ /\A([A-Za-z]:)/;
    my $home_before = $paths->home;
    my $dcwd_before = Cwd::getdcwd($drive);
    my $root = $paths->runtime_root;
    my $dcwd_after_root = Cwd::getdcwd($drive);
    my @layers = $paths->runtime_layers;
    my $dcwd_after_layers = Cwd::getdcwd($drive);
    my $home_layer = $paths->home_runtime_path;
    print "home=$a[1]\ncwd=$a[2]\nhome_identity="
      . Developer::Dashboard::PathIdentity::_path_identity(
          $a[1], empty_fallback => 1 )
      . "\nhome_snapshot=$home_before\ndrive=[$drive]\ndcwd_before=$dcwd_before\n"
      . "dcwd_after_root=$dcwd_after_root\n"
      . "dcwd_after_layers=$dcwd_after_layers\nhome_layer=$home_layer\nruntime_layers="
      . join( "\n", @layers )
      . "\nruntime_root=$root\nidentity="
      . Developer::Dashboard::PathIdentity::_path_identity(
          $root, empty_fallback => 1 )
      . "\nkey=" . $paths->state_root_key;
}
elsif ( $mode eq 'home-runtime-path' ) {
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::PathIdentity;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home => $a[0], cwd => $a[1],
        workspace_roots => [ $a[1] ], project_roots => [ $a[1] ]
    );
    print Developer::Dashboard::PathIdentity::_path_identity(
        $paths->home_runtime_path, empty_fallback => 1 );
}
else { die "unknown probe mode $mode" }
PROBE722
    close $pfh or die "$probe: $!";
    my $child_perl = sub {
        my (@args) = @_;
        local %ENV = %ENV;
        delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
        my ( $rc, $sig, $out, $err ) = _run(
            $^X,
            '-I' . File::Spec->catdir( $REPO, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $REPO, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $REPO, 'lib' ),
            $probe, @args );
        die "different drive child probe @args rc=$rc sig=$sig err=$err"
          if $rc != 0 || $sig != 0;
        return $out;
    };
    my $child_dcwd = $child_perl->( 'dcwd', "$letter:" );
    diag "premise different drive child probe: dcwd=$child_dcwd";
    is( _norm($child_dcwd), _norm($xbase),
        'premise different drive: that drive current directory is the cell directory in a spawned process' );
    is( _norm( Cwd::getcwd() ), _norm($b),
        'premise different drive: the process is back on the base drive' );
    ok( -d $spelling, 'premise different drive: the spelling is a directory from the base drive' );
    is( $child_perl->( 'link', $spelling ), '1',
        'premise different drive: -l sees the junction through that spelling in a spawned Perl' );
    my $home  = $child_perl->( 'identity', $spelling );
    my $cwd   = File::Spec->catdir( $home, 'work' );
    my $state = File::Spec->catdir( $b, 'state' );
    diag "premise different drive: spelling=$spelling identity=$home decoy=$decoy";
    isnt( $home, File::Spec->canonpath($spelling),
        'premise different drive: real identity and supplied spelling differ, so a supplied fallback reds' );
    is( _norm( $child_perl->( 'home-runtime-path', $spelling, $cwd ) ),
        _norm( File::Spec->catdir( $xbase, 'linkhome722', '.developer-dashboard' ) ),
        'different-drive junction home: the layer name is joined to an absolute junction spelling' );
    isnt( $child_perl->( 'key', $state, $spelling, $cwd ),
          $child_perl->( 'key', $state, $decoy, $cwd ),
        'premise different drive: the Perl key differs from the process-cwd decoy, so strip-drive keys the wrong tree and reds' );
    # Isolate fixture construction from the drive context used by the
    # following application probe. The child prints its state key only.
    my $fx = _fixture( label => 'different drive', home => $home,
                       cwd => $cwd, state => $state, isolated => 1,
                       timeout => 30 );
    is( _norm( $child_perl->( 'dcwd', "$letter:" ) ), _norm($xbase),
        'premise different drive: isolated fixture preserves the staged child drive directory' );
    is( $child_perl->( 'perl-state', $state, $spelling, $cwd ), $fx->{meta},
        'different-drive junction home: Perl state writer preserves the shared runtime.json bytes' );
    diag 'different drive registry details: '
      . $child_perl->( 'runtime-details', $state, $spelling, $cwd );
    is( $child_perl->( 'key', $state, $spelling, $cwd ), $fx->{key},
        'premise different drive: the Perl-derived key is the plain real key' );
    _judge( $fx, 'different-drive junction home', $spelling, $cwd );
    delete $ENV{"=$letter:"};
    chdir $restore or die "chdir $restore: $!";
    is( Cwd::getcwd(), $restore, 'different drive: process cwd restored' );
    my $clean;
    if ($subst) {
        my ( $rc, $sig, $out, $err ) = _run( 'subst', "$letter:", '/d' );
        diag "different drive cleanup: subst /d rc=$rc err=$err";
        $clean = $rc == 0;
        $subst_cleanup = undef if $clean;
    }
    else {
        $clean = eval { remove_tree($unique); 1 } ? 1 : 0;
        diag "different drive cleanup: remove $unique " . ( $clean ? 'ok' : $@ );
    }
    ok( $clean, 'different drive: staging cleaned up, no letter or tree left behind' );
    ok( !-d $gone, 'different drive: the staged drive or tree is gone' );
}
# 19. A junction before a dot-dot in a non-absolute spelling
#     (hostile read 3a9703f4). Perl _resolve_symlinks sends a
#     non-absolute path through File::Spec::Win32 rel2abs
#     first, and its canonpath collapses xx\yy\..\zz to xx\zz
#     TEXTUALLY (probed: C:junc\..\real and junc\..\real against
#     C:\work\base both answer C:\work\base\real), so the
#     junction is never walked and Perl keys the lexical home.
#     A C walk that joins the remainder uncollapsed resolves
#     the junction, climbs from its TARGET and keys the decoy
#     home standing beside the target - a silent second tree,
#     drive-relative and ordinary relative alike. Absolute
#     spellings are the other road in both engines (no rel2abs,
#     the link is walked) and are not this cell. The decoy
#     layer exists, so the physical road resolves whole and
#     reds by keying it, never by a missing-path fallback. No
#     identity fix prescribed: any C identity landing on
#     Perl's lexical key is the outcome judged.
#     Identity is lexical, file IO is physical (Lena pin
#     attack, 20 Dec 2026): every open, stat and ensure through
#     link722\..\realhome722 resolves the junction in the OS,
#     climbs from its target and lands on the decoy, in BOTH
#     engines - the registries keep runtime roots as spelled
#     and the real ancestor layer is excluded because its
#     identity equals the lexical home identity. Config is
#     therefore read from the decoy layer, so the fixture
#     collectors config is mirrored there byte for byte after
#     _fixture: _judge stays whole, IO reads the decoy config,
#     and state must still be the one real lexical tree. The
#     physical identity road still mints the decoy hashed root
#     beside the real one and reds. HOME is never canonicalised
#     at registry intake here; nobody ruled that and it would
#     diverge from Perl. Do not re-add the ok indicator blind
#     without the mirrored config: parity without it is lexical
#     key plus decoy IO plus no K.
#     Bounds named for the hostile re-read, not pinned by this
#     cell: the C collapse must match _canon_cat whole -
#     repeated dot-dots, the root clamp, and a leading dot-dot
#     against the drive current directory.
SKIP: {
    skip 'junction before dot-dot is a Windows class, unrun on this leg', 34 if !$WIN;
    my $probe = _cell_base();
    skip 'junction before dot-dot unstageable: the cell base is not on a drive letter, named unrun', 34
      if $probe !~ /\A([A-Za-z]):\\/;
    my $drive = $1;
    for my $case ( [ 'drive-relative dot-dot', $drive . ':link722\..\realhome722' ],
                   [ 'relative dot-dot',       'link722\..\realhome722' ] ) {
        my ( $label, $spelling ) = @$case;
        my $b      = _cell_base();
        my $home   = File::Spec->catdir( $b, 'realhome722' );
        my $cwd    = File::Spec->catdir( $home, 'work' );
        my $target = File::Spec->catdir( $b, 'elsewhere722', 'target722' );
        my $decoy  = File::Spec->catdir( $b, 'elsewhere722', 'realhome722' );
        make_path( $target, File::Spec->catdir( $decoy, '.developer-dashboard' ) );
        my $fx = _fixture( label => $label, home => $home, cwd => $cwd,
                           state => File::Spec->catdir( $b, 'state' ) );
        # IO through the spelling is physical (above), so the
        # config the render reads is the decoy layer's. Mirror
        # the fixture collectors config there byte for byte;
        # state identity alone decides the tree.
        my $cfg = _slurp( File::Spec->catfile(
            $home, '.developer-dashboard', 'config', 'config.json' ) );
        my $decoy_cfg_dir = File::Spec->catdir(
            $decoy, '.developer-dashboard', 'config' );
        make_path($decoy_cfg_dir);
        my $decoy_cfg = File::Spec->catfile( $decoy_cfg_dir, 'config.json' );
        open my $cfh, '>:raw', $decoy_cfg or die "$decoy_cfg: $!";
        print {$cfh} $cfg or die "$decoy_cfg: $!";
        close $cfh or die "$decoy_cfg: $!";
        die "decoy collectors config mirror is not byte for byte"
          if _slurp($decoy_cfg) ne $cfg;
        _link( File::Spec->catdir( $b, 'link722' ), $target, $label );
        my $restore = Cwd::getcwd();
        chdir $b or die "chdir $b: $!";
        diag "premise $label: spelling=$spelling process cwd=" . Cwd::getcwd()
          . ' identity=' . _identity($spelling)
          . ' real=' . _identity($home) . ' decoy=' . _identity($decoy);
        is( _identity($spelling), _identity($home),
            "premise $label: Perl collapses the dot-dot textually and keys the lexical home, junction unwalked" );
        isnt( _identity($decoy), _identity($home),
            "premise $label: the decoy beside the junction target is a different directory, so a physical walk keys a second tree and reds" );
        is( _perl_key( $fx, $spelling, $cwd ), $fx->{key},
            "premise $label: the Perl-derived key is the plain lexical home key" );
        _judge( $fx, "$label home", $spelling, $cwd );
        chdir $restore or die "chdir $restore: $!";
        is( Cwd::getcwd(), $restore, "$label: process cwd restored" );
    }
}
# 20. A drive the CRT cannot answer for (hostile read 3a9703f4,
#     Ryan ruling 20 Dec 2026: neither copy the dangerous Perl
#     fallback into C, nor park it). File::Spec::Win32 rel2abs,
#     where getdcwd answers undef for the volume, falls back to
#     the process cwd and strips the volume, so HOME=Q:leaf722
#     with no Q: and cwd\leaf722\.developer-dashboard standing
#     keys that cwd coincidence tree in Perl identity while C
#     keeps the supplied spelling. The ruling is safe parity in
#     this ticket: a drive-relative spelling whose drive is
#     unanswerable leaves the supplied spelling standing in
#     BOTH engines, never the volume stripped onto the process
#     cwd and never a cwd tree adopted. The expected identity
#     below is the supplied literal itself, derived from no code
#     under test. Both registries then refuse loudly ensuring a
#     home layer on a drive that is not there, so the C cells
#     judge refusal, no hashed tree and the decoy untouched;
#     the identity and key cells are where the old Perl road
#     reds. Bound, named: a stale per-drive cwd where the CRT
#     answers the same stale string to both engines - the walk
#     misses and both fall back supplied - is not this cell and
#     is not claimed run. No unused letter demonstrably is the
#     named skip only, never a pass.
SKIP: {
    skip 'nonexistent drive is a Windows class, unrun on this leg', 18 if !$WIN;
    my $b = _cell_base();
    my $letter;
    my $evidence = '';
    for my $l ( reverse 'D' .. 'Z' ) {
        if ( -d "$l:\\" ) { $evidence .= " $l: root stands"; next }
        if ( exists $ENV{"=$l:"} ) {
            $evidence .= " $l: skipped, =$l: stands in env";
            next;
        }
        my $dcwd = eval { Cwd::getdcwd("$l:") };
        $evidence .= " $l: getdcwd=" . ( defined $dcwd && length $dcwd ? $dcwd : '<unanswerable>' )
          . ( $@ ? " error=$@" : '' );
        next if defined $dcwd && length $dcwd;
        $letter = $l;
        last;
    }
    diag 'premise nonexistent drive staging:' . ( length $evidence ? $evidence : ' <every letter stands>' );
    skip 'nonexistent drive unstageable on this leg: no demonstrably unused letter, evidence above, named unrun', 18
      if !$letter;
    my $decoy_layer = File::Spec->catdir( $b, 'leaf722', '.developer-dashboard' );
    make_path($decoy_layer);
    my $marker = File::Spec->catfile( $decoy_layer, 'decoy722.txt' );
    # Raw: a text-mode write spells the newline CRLF on
    # Windows and the raw slurp below reds untouched (1548).
    open my $mfh, '>:raw', $marker or die "$marker: $!";
    print {$mfh} "decoy722 whole\n";
    close $mfh or die "$marker: $!";
    my $spelling = $letter . ':leaf722';
    my $layer    = $letter . ':leaf722\.developer-dashboard';
    my $restore  = Cwd::getcwd();
    chdir $b or die "chdir $b: $!";
    my $dcwd = eval { Cwd::getdcwd("$letter:") };
    diag "premise nonexistent drive: spelling=$spelling process cwd=" . Cwd::getcwd()
      . ' getdcwd=' . ( defined $dcwd && length $dcwd ? $dcwd : '<unanswerable>' )
      . ' identity=' . _identity($layer) . " decoy=$decoy_layer";
    ok( !-d "$letter:\\", "premise nonexistent drive: drive $letter does not stand" );
    ok( !defined $dcwd || !length $dcwd,
        'premise nonexistent drive: the CRT cannot answer a current directory for that drive' );
    ok( -d $decoy_layer,
        'premise nonexistent drive: the cwd coincidence tree stands whole, so stripping the volume would key it' );
    ok( !-d $spelling, 'premise nonexistent drive: the supplied spelling is no directory' );
    is( _identity($spelling), $spelling,
        'nonexistent drive: Perl identity leaves the supplied home spelling standing whole' );
    is( _identity($layer), $layer,
        'nonexistent drive: Perl identity leaves the supplied layer spelling standing, volume never stripped' );
    isnt( _identity($layer), _identity($decoy_layer),
        'nonexistent drive: the identity is not the cwd decoy tree' );
    require Digest::MD5;
    is( Digest::MD5::md5_hex( _identity($layer) ), Digest::MD5::md5_hex($layer),
        'nonexistent drive: the state key hashes the supplied spelling itself' );
    isnt( Digest::MD5::md5_hex( _identity($layer) ),
          Digest::MD5::md5_hex( _identity($decoy_layer) ),
        'nonexistent drive: the state key is not the decoy key, so the old road reds by tree' );
    my $real = File::Spec->catdir( $b, 'loudcontrol722' );
    make_path( File::Spec->catdir( $real, 'work' ) );
    my ( $crc, $csig, $cout, $cerr ) = _run_ps1(
        File::Spec->catdir( $b, 'state-control' ), $real,
        File::Spec->catdir( $real, 'work' ) );
    is( $crc, 0, 'nonexistent drive control: the same helper renders a real home' );
    like( $cout, $STAMP, 'nonexistent drive control: a real render, timestamp whole' );
    my $state = File::Spec->catdir( $b, 'state' );
    my ( $rc, $sig, $out, $err ) = _run_ps1( $state, $spelling,
                                             File::Spec->catdir( $b, 'loudcontrol722', 'work' ) );
    diag "nonexistent drive C: rc=$rc sig=$sig err=$err";
    isnt( $rc, 0, 'nonexistent drive: C refuses loudly, never a silent cwd render' );
    is( $sig, 0, 'nonexistent drive: no signal' );
    like( $err, qr/\Q$letter:\E/, 'nonexistent drive: stderr names the supplied drive' );
    unlike( $err, qr/TIMED OUT/, 'nonexistent drive: no hang' );
    is_deeply( _roots( { state => $state } ), [],
        'nonexistent drive: no hashed state tree minted, decoy or supplied' );
    is( _slurp($marker), "decoy722 whole\n", 'nonexistent drive: the decoy tree is untouched' );
    chdir $restore or die "chdir $restore: $!";
    is( Cwd::getcwd(), $restore, 'nonexistent drive: process cwd restored' );
}
# 21. HOMEDRIVE+HOMEPATH in C (1548 delta attack, Lena, Ryan
#     ruling 20 Dec 2026). The bare-drive layer fault is a
#     two-character drive root joined with a separator, and the
#     smallest enumerated C fix - spec_cat joins a two-character
#     drive root with no separator - is exactly the shape of
#     both HOMEDRIVE seats (resolved_home_from_env and the
#     ps1_run HOME fixup), because spec_cat drops the leading
#     separator of later parts: catdir2("C:", "\Users\x") stands
#     today as C:\Users\x and that fix alone makes it C:Users\x,
#     drive-relative, silently resolved against that drive's
#     current directory on a real session with no HOME or
#     USERPROFILE. Naming it must-not-move in a record is not a
#     pin, and no C test staged it. Perl is covered elsewhere
#     (t/07 exact catdir); this cell is the C road alone.
#     HOME and USERPROFILE are deleted from the child, HOMEDRIVE
#     is the fixture drive and colon, HOMEPATH the rooted
#     remainder of the fixture home. The process chdirs to a
#     nested decoy first, never the drive root, so the
#     drive-relative mutant spelling lands under the decoy (or
#     nowhere) and its identity is asserted different before the
#     render: a mutant C keys a second tree or loses the ok
#     indicator, it cannot green by the cwd happening to be the
#     root. No fix is prescribed: a rooted-next-part guard, or
#     any road that keeps the rooted home absolute while the
#     bare layer join goes drive-relative, greens.
SKIP: {
    skip 'HOMEDRIVE home is a Windows class, unrun on this leg', 14 if !$WIN;
    my $b = _cell_base();
    skip 'HOMEDRIVE unstageable: the cell base is not on a drive letter, named unrun', 14
      if $b !~ /\A[A-Za-z]:\\/;
    my $home = File::Spec->catdir( $b, 'realhome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my ( $hd, $hp ) = $home =~ /\A([A-Za-z]:)(\\.*)\z/;
    die "fixture home does not split drive and rooted remainder: $home"
      if !defined $hp;
    my $fx = _fixture( label => 'homedrive', home => $home, cwd => $cwd,
                       state => File::Spec->catdir( $b, 'state' ) );
    is( $hd . $hp, $home,
        'premise homedrive: HOMEDRIVE and the rooted HOMEPATH spell the fixture home exact' );
    my $decoy = File::Spec->catdir( $b, 'decoycwd722' );
    make_path($decoy);
    my $restore = Cwd::getcwd();
    chdir $decoy or die "chdir $decoy: $!";
    my $mutant = $hd . substr( $hp, 1 );
    diag "premise homedrive: HOMEDRIVE=$hd HOMEPATH=$hp process cwd="
      . Cwd::getcwd() . " drive-relative mutant=$mutant"
      . ' mutant identity=' . _identity($mutant)
      . ' real=' . _identity($home);
    is( _norm( Cwd::getcwd() ), _norm($decoy),
        'premise homedrive: the process cwd is the nested decoy, never the drive root' );
    isnt( _identity($mutant), _identity($home),
        'premise homedrive: the drive-relative spelling keys elsewhere from this cwd, so a no-separator fix reds' );
    _judge( $fx, 'HOMEDRIVE and HOMEPATH home', $home, $cwd,
            home_env => { HOMEDRIVE => $hd, HOMEPATH => $hp } );
    chdir $restore or die "chdir $restore: $!";
    is( Cwd::getcwd(), $restore, 'homedrive: process cwd restored' );
}
SKIP: {
    skip 'device spelling home unstageable in an isolated leg tree, named unrun', 1;
}
SKIP: {
    skip 'extended UNC home needs a share under the extended prefix, named unrun', 1;
}
SKIP: {
    skip 'drive-root home is a Windows class, unrun on this leg', 13 if !$WIN;
    my $b = _cell_base();
    my ($base_drive) = $b =~ /\A([A-Za-z]):\\/;
    skip 'drive-root home unstageable: the cell base has no drive letter, named unrun', 13
      if !defined $base_drive;
    my $root_target = File::Spec->catdir( $b, 'rootdrive722' );
    make_path($root_target);
    my ( $letter, $evidence );
    for my $candidate ( reverse 'D' .. 'Z' ) {
        next if uc($candidate) eq uc($base_drive) || -d "$candidate:\\";
        my ( $rc, $sig, $out, $err ) = _run( 'subst', "$candidate:", $root_target );
        $evidence = "subst $candidate: rc=$rc sig=$sig out=$out err=$err";
        if ( $rc == 0 && !$sig && -d "$candidate:\\" ) {
            $letter = $candidate;
            $subst_cleanup = $candidate;
            last;
        }
        _run( 'subst', "$candidate:", '/d' ) if $rc == 0;
    }
    diag 'drive-root staging: ' . ( $evidence // 'no unused drive letter' );
    skip 'drive-root home unstageable: no isolated subst drive could be made, named unrun', 13
      if !defined $letter;
    my $home = "$letter:\\";
    my $fx = _fixture( label => 'drive-root', home => $home, cwd => $b,
                       state => File::Spec->catdir( $b, 'state-root' ) );
    is( $home, "$letter:\\", 'premise drive-root: home is the isolated volume root' );
    _judge( $fx, 'drive-root home', $home, $b, meta_strict => 1 );
    my ( $crc, $csig, $cout, $cerr ) = _run( 'subst', "$letter:", '/d' );
    is( $crc, 0, 'drive-root: isolated subst mapping is removed' );
    is( $csig, 0, 'drive-root: subst cleanup has no signal' );
    $subst_cleanup = undef if $crc == 0 && !$csig;
}
SKIP: {
    skip 'malformed native reparse data unstageable without corrupting NTFS, named unrun', 1;
}

# 13. UNC where the leg offers one, LAST by ruling (see the note
#     at its old seat). Build 1542, Windows ARM64: the premise
#     greened inside one second, then the in-process _fixture
#     stalled unbounded over SMB - the ancestor .git walk up to
#     the bare server and dozens of blocking icacls spawns - on
#     a node collapsing under load, and sections 14-20 never
#     ran. No infinite loop, the C child never ran in the cell.
#     The correction is a bounded OS-only child probe first, no
#     product code, doing every unbounded thing the fixture
#     will do over the share: the base directory, the .git stat
#     at every ancestor the product walk stats (share root and
#     bare server included, dirname climb mirrored), make_path,
#     write, rename-over, read and delete in a scratch tree, and
#     one icacls read plus one owner-only set. Timeout or
#     non-zero is a named skip of the exact 11 with the evidence
#     diagged - UNC unavailable or stalling on this leg, never a
#     pass and never a hang. The judged Windows arm prints 11
#     under done_testing (premise, fixture two, judge eight),
#     every skip arm 11, nothing emitted before any skip
#     decision: a deciding pack expects 11 judged, not skip.
#     A green probe proves the share, so
#     the cell then runs whole and any later stall stays a hard
#     FAIL-SAFE failure, never a skip that would mask a product
#     hang; diags before _fixture and _judge name the seat. The
#     A second child bounds Perl identity and abs_path after the
#     staging probe; timeout there is a failure, not an unrun skip.
#     The icacls deadline and the bare-server stat in product are
#     separate follow-up candidates, not 722.
SKIP: {
    skip 'UNC is a Windows class, unrun on this leg', 11 if !$WIN;
    my $b = _cell_base();
    my ( $volume, $dirs ) = File::Spec->splitpath( $b, 1 );
    my ($drive) = $volume =~ /\A([A-Za-z]):/;
    my $unc_base = defined $drive ? "\\\\localhost\\$drive\$" . $dirs : undef;
    diag 'premise UNC: ' . ( $unc_base // '<no drive>' );
    skip 'UNC unstageable: the cell base is not on a drive letter, named unrun', 11
      if !defined $unc_base;
    my $home = File::Spec->catdir( $unc_base, 'unchome722' );
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my $probe = File::Spec->catfile( $b, 'uncprobe722.pl' );
    open my $pfh, '>', $probe or die "$probe: $!";
    print {$pfh} <<'PROBE';
use strict; use warnings;
use File::Basename qw(dirname);
use File::Path qw(make_path remove_tree);
use File::Spec;
$| = 1;
my ( $base, $cwd ) = @ARGV;
print "step base\n";
die "UNC base is no directory: $base\n" if !-d $base;
print "step make_path\n";
make_path($cwd);
print "step ancestor .git walk\n";
my $dir = $cwd;
while ($dir) {
    my $git = File::Spec->catdir( $dir, '.git' );
    my $is = -d $git ? 1 : 0;
    print "  stat $git = $is\n";
    my $parent = dirname($dir);
    last if $parent eq $dir;
    $dir = $parent;
}
my $scratch = File::Spec->catdir( $base, 'uncprobe722' );
print "step scratch io\n";
make_path($scratch);
my $a = File::Spec->catfile( $scratch, 'a722.tmp' );
my $f = File::Spec->catfile( $scratch, 'f722.json' );
for my $pair ( [ $f, "old722\n" ], [ $a, "probe722\n" ] ) {
    open my $w, '>', $pair->[0] or die "$pair->[0]: $!";
    print {$w} $pair->[1]; close $w or die "$pair->[0]: $!";
}
rename $a, $f or die "rename-over $a to $f: $!";
open my $r, '<', $f or die "$f: $!";
my $got = <$r>; close $r;
die "probe read back [$got]\n" if !defined $got || $got ne "probe722\n";
print "step icacls read\n";
my $rc = system( 'icacls', $scratch );
die "icacls read status=$rc\n" if $rc != 0;
print "step icacls owner-only set\n";
# The product _windows_current_user road whole, never narrower:
# the environment first, whoami for a service logon without it
# (a Jenkins agent is exactly that class), or this probe would
# skip UNC for ever on a leg where the fixture icacls works.
# whoami lower-cases the spelling, which icacls accepts.
my $user = defined $ENV{USERNAME} && $ENV{USERNAME} ne ''
  ? ( defined $ENV{USERDOMAIN} && $ENV{USERDOMAIN} ne ''
      ? "$ENV{USERDOMAIN}\\$ENV{USERNAME}" : $ENV{USERNAME} )
  : undef;
if ( !defined $user ) {
    my $who = `whoami`;
    my $wrc = $?;
    $who = '' if !defined $who;
    $who =~ s/\A\s+//; $who =~ s/\s+\z//;
    $user = $who if $wrc == 0 && $who ne '' && $who !~ /[\r\n]/;
}
die "no Windows user from the environment or whoami\n" if !defined $user;
$rc = system( 'icacls', $scratch, '/inheritance:r', '/grant:r', "$user:(OI)(CI)F" );
die "icacls set status=$rc\n" if $rc != 0;
print "step delete\n";
remove_tree($scratch);
die "scratch stands after delete\n" if -e $scratch;
print "UNC probe whole\n";
PROBE
    close $pfh or die "$probe: $!";
    my ( $prc, $psig, $pout, $perr ) = _run_limit( 30, $^X, $probe, $unc_base, $cwd );
    diag "UNC probe: rc=$prc sig=$psig spelling=$unc_base";
    diag "UNC probe stdout: $pout";
    diag "UNC probe stderr: $perr" if $perr ne '';
    skip 'UNC unstageable: the bounded share probe timed out or failed on this leg, evidence above, named unrun', 11
      if $perr =~ /TIMED OUT/ || $prc != 0 || $psig != 0 || $pout !~ /UNC probe whole/;
UNC_CHECK: {
        local $ENV{DASHBOARD_ISSUE722_UNC_IDENTITY_CHILD} = 1;
        my ( $irc, $isig, $iout, $ierr ) = _run_limit( 30, $^X, $TEST_FILE, $home );
        if ( $ierr =~ /TIMED OUT/ || $irc != 0 || $isig != 0
            || $iout !~ /\AUNC_IDENTITY:([^\r\n]*)\r?\nUNC_ABS_PATH:([^\r\n]*)\r?\n\z/ ) {
            fail("UNC identity and abs_path checks failed under their 30-second deadline: rc=$irc sig=$isig stdout=[$iout] stderr=[$ierr]");
            skip 'UNC fixture not run after bounded identity check failed', 10;
            last UNC_CHECK;
        }
        my ( $id, $abs ) = ( $1, $2 );
        my $drive_home = File::Spec->catdir( $b, 'unchome722' );
        diag "premise UNC: abs_path=$abs identity=$id drive=$drive_home direction="
          . ( _norm($id) eq _norm($home) ? 'UNC preserved'
            : _norm($id) eq _norm($drive_home) ? 'drive spelling' : 'OTHER' );
        ok( _norm($id) eq _norm($home) || _norm($id) eq _norm($drive_home),
            'premise UNC: Perl identity is the UNC or the drive spelling, direction diagged above' );
        diag 'UNC: probe green, entering deadline-bounded isolated fixture';
        my ( $key, $fixture_err ) = _fixture_child_key(
            home => $home, cwd => $cwd, state => File::Spec->catdir( $b, 'state' ),
            timeout => 30 );
        if ( defined $fixture_err ) {
            fail("UNC fixture child failed under its 30-second deadline: $fixture_err");
            fail('UNC fixture runtime metadata was created by the completed child');
            skip 'UNC render not run after fixture child failure', 8;
            last UNC_CHECK;
        }
        my $fx = { home => $home, cwd => $cwd,
                   state => File::Spec->catdir( $b, 'state' ), key => $key,
                   meta_file => File::Spec->catfile(
                       File::Spec->catdir( $b, 'state' ), $key, 'runtime.json' ) };
        is_deeply( _roots($fx), [$key], 'premise UNC: Perl built exactly one hashed root' );
        $fx->{meta} = _slurp( $fx->{meta_file} );
        ok( length $fx->{meta}, 'premise UNC: runtime metadata stands' );
        diag 'UNC: isolated fixture whole, entering _judge';
        _judge( $fx, 'UNC same spelling', $home, $cwd, meta_strict => 1 );
    }
}

done_testing();

__END__

=pod

=head1 NAME

t/1256-issue722-junction-state.t - a junction or symlink home keeps one C and Perl ps1 state tree

=head1 PURPOSE

Issue 722 whole: junction home, junctioned ancestor, physical
cwd against linked home and the reverse with ancestor layers
judged by a broken layer config, chained links, a relative
target, a self-referential link spelled repeatedly, loop and
dangling loud with no tree and no hang, forward-slash linked
spelling, spaces and non-ASCII, and same-spelling case, an 8.3
short-spelling junction and UNC controls, plus the 722 and 723 composition: an
extended-length junction home, an extended 8.3 spelling with
the Perl answer derived in-cell, and a drive-relative junction
home same-drive, bare and on a different drive, which worked
before the walk and must not regress. Runtime-layer names are
appended after resolving answerable drive-relative homes. The
test also covers a junction before a dot-dot in a non-absolute
spelling judged by Perl lexical
collapse, and a drive the CRT cannot answer for, where the
supplied spelling stands in both engines and a cwd coincidence
tree is never adopted (a stale per-drive cwd the CRT answers
identically to both engines is named bound, not run). The
undefined-walk guard also proves that C<abs_path(undef)> cannot
select the current directory. AC2 runtime.json bytes are
strict on Windows in every linked cell. Each state-root call uses one identity
for its key and metadata, and failed recognised-link reads stop before state
creation. Unstageable classes - device and extended UNC spellings,
malformed native reparse data,
UNC where the bounded share or identity probe times out or
fails (the UNC cell runs last, build 1542), 8.3 without a short
name, a true junction loop mklink refuses, a Windows relative
symlink target, a different drive where the leg offers neither
a subst letter nor a writable second drive, and Windows ARM64
where the native runner exposes only x64 Perl - are named unrun,
never passes.

=head1 WHY IT EXISTS

Perl identity resolves symlinks and junctions component-wise
while the C engine used lexical _fullpath on Windows, and the
state key is md5 of the identity string in both engines, so one
home hashed to two trees: collectors missing, stopped records
ignored, runtime.json duplicated, ancestor layers lost, all
silent. AC1 reproduced on Windows build 1452 on 20 Dec 2026:
premises green, then the junction render lost the ok indicator,
brought the stopped collector back and made a second hashed
root. Its runtime.json cell was green only because the new tree
was written and Perl's file left alone, so the bytes cell stays
strict against a one-tree fix that still spells the runtime
root through the link.

=head1 WHEN TO USE

Run when changing PathIdentity, the C ps1 realpath or identity
seats in xlib/Ps1Engine.h, or the state root key. The Windows
leg judges the junctions; a POSIX green is the control and
proves nothing about reparse points. Miscased descendant layers
are issue 723; the case cell here is same-spelling agreement
only.

=head1 HOW TO USE

Run it under prove from the repository root, in a built tree:

  prove -Ilib -Iblib/lib -Iblib/arch t/1256-issue722-junction-state.t

The test clears inherited tmux status variables before spawning the prompt
helper, so ordinary indicator checks behave the same inside and outside tmux.
Fixture construction can run in a separate child under a deadline. This
keeps filesystem setup from changing the staged per-drive startup context and
bounds UNC share setup. A fresh child probe verifies drive inheritance, and a
second child checks the Perl state writer's runtime metadata bytes.

=head1 WHAT USES IT

t/15 requires the POD heads this file carries. t/1186 section
12b is the separator one-tree and broken-layer shape this file
mirrors; the 585 separator parity must stay intact beside it.

=head1 EXAMPLES

Example: before the fix on Windows, the junction render created
a second hashed root beside the Perl one, lost the ok fragment
and brought the stopped collector back; after it, every linked
spelling reads the Perl tree whole, the ancestor layer is read
in both cwd directions, and runtime.json bytes do not move.

=cut
