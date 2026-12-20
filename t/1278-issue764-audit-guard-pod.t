#!/usr/bin/env perl
# Issue 764 pins: the CPAN audit disposition guards judge production
# code, never documentation.
#
# Mapped on master 7a67221382ba: script/cpan-audit-project exits 1
# on any lawful isolated root before auditing, because its Dancer2
# session guard allows zero spaces after the keyword and matches
# the possessive at the start of a wrapped POD line in
# CLI/Ticket.pm. t/156 and the t/172 bash cells red whole. No
# Dancer2 session activation stands in the product. The same POD
# exposure stands in principle in all three guards: a POD example
# or a prose mention of Plack::Middleware::XSendfile or
# File::Temp safe_level fires exactly as code does, and full-line
# comments naming them fire too. Two expression seats are holes
# in the other direction: a session call after return or inside
# a condition is real DSL the statement anchor never sees.
#
# Contract pinned here, outcome only: documentation (POD blocks,
# whole .pod files, text after __END__, full-line comments) never
# fires a guard; every real activation shape in code fires its
# guard by name and names the offending file; benign own-store,
# tmux and hash-key session code stands; and the real tree passes
# the guards and reaches the audit. How the detector tells code
# from documentation is its own business. Reflowing the Ticket.pm
# POD cannot green this file: the possessive is staged fresh.
#
# The audit itself is a deterministic clean shim, as in t/156, so
# these cells judge the guards and prove a green run actually
# reached the audit rather than exiting early. The real audit
# verdict after the fix is a separate acceptance step, never
# claimed here. Windows has no bash for this gate; the skip is
# named, never a pass.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $ROOT = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $GATE = File::Spec->catfile( $ROOT, 'script', 'cpan-audit-project' );

plan skip_all => "audit gate not present at $GATE" if !-f $GATE;
plan skip_all => 'cpan-audit-project is a bash script and there is no bash on Windows'
  if $^O eq 'MSWin32';

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

sub _write {
    my ( $path, $text ) = @_;
    my ( $vol, $dir ) = File::Spec->splitpath($path);
    make_path( File::Spec->catpath( $vol, $dir, '' ) );
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $text;
    close $fh or die "cannot close $path: $!";
    return $path;
}

# A clean cpan-audit double that answers --version with today's
# stamp and testifies by marker that the audit really ran.
sub _shim {
    my $dir = tempdir( CLEANUP => 1 );
    my @now = gmtime(time);
    my $stamp = sprintf '%04d%02d%02d.001', $now[5] + 1900, $now[4] + 1, $now[3];
    my $bin = File::Spec->catfile( $dir, 'cpan-audit' );
    _write( $bin, <<"SHIM" );
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "--version" ]; then
    echo "cpan-audit version 1.503 using:"
    echo "\tCPANSA::DB       $stamp"
    exit 0
  fi
done
echo "SHIM-AUDIT-RAN"
exit 0
SHIM
    chmod 0755, $bin;
    return $dir;
}

my $SHIM = _shim();

sub _seed_root {
    my ($base) = @_;
    my $root = File::Spec->catdir( $base, 'local', 'lib', 'perl5' );
    _write( File::Spec->catfile( $root, 'Pod', 'Text.pm' ),
        "package Pod::Text;\nour \$VERSION = '6.1.1';\n1;\n" );
    return $root;
}

sub _run {
    my ( $gate, $root ) = @_;
    local $ENV{PATH} = "$SHIM:$ENV{PATH}";
    local $ENV{DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT} = 1;
    my $out = `bash \Q$gate\E \Q$root\E 2>&1`;
    return ( ${^CHILD_ERROR_NATIVE} >> 8, defined $out ? $out : '' );
}

# One staged repository per case: the gate derives its repo root
# from its own location, so the copy under test scans exactly the
# staged tree and nothing of the real one.
sub _case {
    my (%case) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    _write( File::Spec->catfile( $repo, 'script', 'cpan-audit-project' ), _slurp($GATE) );
    _write( File::Spec->catfile( $repo, 'app.psgi' ), "use strict;\nsub { [ 200, [], ['ok'] ] };\n" );
    _write( File::Spec->catfile( $repo, 'bin', 'keep' ), "#!/usr/bin/env perl\nprint qq{ok\\n};\n" );
    _write( File::Spec->catfile( $repo, 'lib', 'Benign.pm' ), "package Benign;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'share', 'keep.txt' ), "ordinary share text\n" );
    _write( File::Spec->catfile( $repo, 'cpan-audit-exclusions.txt' ), '' );
    my $file = File::Spec->catfile( $repo, split m{/}, $case{file} );
    _write( $file, $case{text} );
    is( _slurp($file), $case{text}, "$case{name}: fixture stands exactly as staged" );
    my ( $status, $out ) = _run(
        File::Spec->catfile( $repo, 'script', 'cpan-audit-project' ),
        _seed_root($repo),
    );
    if ( $case{guard} ) {
        is( $status, 1, "$case{name}: guard fires with exit 1" );
        like( $out, $case{guard}, "$case{name}: fired by its own guard, by name" );
        my ($base) = $case{file} =~ m{([^/]+)\z};
        like( $out, qr/\Q$base\E/, "$case{name}: offending file named" );
        unlike( $out, qr/SHIM-AUDIT-RAN/, "$case{name}: no audit verdict behind a fired guard" );
    }
    else {
        is( $status, 0, "$case{name}: no guard fires" ) or diag $out;
        like( $out, qr/SHIM-AUDIT-RAN/, "$case{name}: the audit actually ran" );
        unlike( $out, qr/exclusion invalid/, "$case{name}: no exclusion refused" );
    }
    return;
}

my $SESSION = qr/CPANSA-Dancer2-2026-13577 exclusion invalid/;
my $XSEND   = qr/CPANSA-Plack-2026-7381 exclusion invalid/;
my $TEMP    = qr/CPANSA-File-Temp-2011-4116 exclusion invalid/;

# Documentation never fires.
_case(
    name => 'wrapped POD possessive at column 0',
    file => 'lib/TicketLike.pm',
    text => <<'PM',
package TicketLike;
1;
=head1 NOTES

Locally it creates the tmux session when absent, checks an existing
session's workspace identity before attaching, and refuses a
session" it cannot prove is its own.

=cut
PM
);
_case(
    name => 'POD session examples whole',
    file => 'lib/Examples.pm',
    text => <<'PM',
package Examples;
1;
=head1 EXAMPLES

Never do any of this here:

session 'user' => $u;
session('user');
session "user";
set session => 'Simple';
use Dancer2::Session::Simple;

=cut
PM
);
_case(
    name => 'POD XSendfile prose and example',
    file => 'lib/Sendfile.pm',
    text => <<'PM',
package Sendfile;
1;
=head1 NOTES

Plack::Middleware::XSendfile is not enabled, no X-Sendfile-Type
or X-Accel-Mapping header is emitted, and nobody writes
enable 'XSendfile'; here.

=cut
PM
);
_case(
    name => 'POD File::Temp safe_level prose',
    file => 'lib/TempNotes.pm',
    text => <<'PM',
package TempNotes;
1;
=head1 NOTES

File::Temp->safe_level(1) is never called and
File::Temp::safe_level(1) neither.

=cut
PM
);
_case(
    name => 'whole .pod guide file',
    file => 'lib/Guide.pod',
    text => <<'POD',
=head1 GUIDE

An expired session (401 or 407) stands in its own words.
session's identity is checked. Dancer2::Session is not used.
Plack::Middleware::XSendfile and File::Temp->safe_level(1)
are named only to say they are absent.

=cut
POD
);
_case(
    name => 'full-line comments naming the guards',
    file => 'lib/Comments.pm',
    text => <<'PM',
package Comments;
# outside that session (a launcher that failed to setsid)
# session (issue 552, the session kind), the exact pids only
# Dancer2::Session is never used; auth is the own store
# Plack::Middleware::XSendfile stays disabled
# File::Temp->safe_level(1) is never called
1;
PM
);
_case(
    name => 'text after __END__',
    file => 'lib/Ended.pm',
    text => "package Ended;\n1;\n__END__\n\nsession 'user' => \$u;\nuse Dancer2::Session;\n",
);
_case(
    name => 'benign own-store tmux and hash-key code',
    file => 'lib/Own.pm',
    text => <<'PM',
package Own;
use strict;
sub go {
    my ($store, $workspace) = @_;
    my %plan = (
        session => $workspace,
        session_id => session_id($workspace),
    );
    my $row = $store->session('user');
    my $label = 'tmux session';
    return ( \%plan, $row, $label );
}
sub session_id { return $_[0] }
1;
PM
);

# Every real activation shape fires, by name.
my @session_code = (
    [ 'statement session single quotes', "    session 'user' => \$u;\n" ],
    [ 'session call',                    "session('user');\n" ],
    [ 'session double quotes',           qq{session "user";\n} ],
    [ 'assigned session call',           "my \$u = session('user');\n" ],
    [ 'returned session call',           "sub who { return session('user') }\n" ],
    [ 'condition session call',          "if (session('user')) { print 1 }\n" ],
    [ 'session object write',            "session->write('user', \$u);\n" ],
    [ 'set session bareword',            "set session => 'Simple';\n" ],
    [ 'set session quoted',              "set 'session' => 'Simple';\n" ],
    [ 'Dancer2::Session use',            "use Dancer2::Session::Simple;\n" ],
);
my $n = 0;
for my $shape (@session_code) {
    $n++;
    _case(
        name  => $shape->[0],
        file  => "lib/Active$n.pm",
        text  => "package Active$n;\nuse strict;\nmy \$u = 1;\n" . $shape->[1] . "1;\n",
        guard => $SESSION,
    );
}
_case(
    name  => 'code after =cut is code again',
    file  => 'lib/AfterCut.pm',
    text  => "package AfterCut;\n=head1 X\n\nsession's prose\n\n=cut\n\nsession 'user' => 1;\n1;\n",
    guard => $SESSION,
);
_case(
    name  => 'session DSL in app.psgi',
    file  => 'app.psgi',
    text  => "use strict;\nsession 'user' => 1;\nsub { [ 200, [], ['ok'] ] };\n",
    guard => $SESSION,
);
_case(
    name  => 'session call in bin',
    file  => 'bin/tool',
    text  => "#!/usr/bin/env perl\nmy \$u = session('user');\n",
    guard => $SESSION,
);
_case(
    name  => 'enable XSendfile code',
    file  => 'app.psgi',
    text  => "use strict;\nenable 'XSendfile';\nsub { [ 200, [], ['ok'] ] };\n",
    guard => $XSEND,
);
_case(
    name  => 'XSendfile middleware use',
    file  => 'lib/Send.pm',
    text  => "package Send;\nuse Plack::Middleware::XSendfile;\n1;\n",
    guard => $XSEND,
);
_case(
    name  => 'X-Sendfile-Type header code',
    file  => 'lib/Header.pm',
    text  => "package Header;\nsub h { return [ 'X-Sendfile-Type' => 'X-Sendfile' ] }\n1;\n",
    guard => $XSEND,
);
_case(
    name  => 'File::Temp arrow safe_level code',
    file  => 'lib/TempA.pm',
    text  => "package TempA;\nFile::Temp->safe_level(1);\n1;\n",
    guard => $TEMP,
);
_case(
    name  => 'File::Temp colon safe_level code',
    file  => 'lib/TempB.pm',
    text  => "package TempB;\nFile::Temp::safe_level(1);\n1;\n",
    guard => $TEMP,
);

# The real tree: guards pass and the audit is reached. This is
# the cell the standing possessive reds today, and it also proves
# a widened detector does not fire on the standing comments,
# guide POD, hash keys or own session store.
{
    my $tmp = tempdir( CLEANUP => 1 );
    my ( $status, $out ) = _run( $GATE, _seed_root($tmp) );
    is( $status, 0, 'real tree: no disposition guard fires' ) or diag $out;
    like( $out, qr/SHIM-AUDIT-RAN/, 'real tree: the audit actually ran' );
    unlike( $out, qr/exclusion invalid/, 'real tree: no exclusion refused' );
}

done_testing();

__END__

=head1 NAME

t/1278-issue764-audit-guard-pod.t - CPAN audit guards judge code, never documentation

=head1 PURPOSE

Pin both ways that the disposition guards in the isolated-root
CPAN audit gate refuse real Dancer2 session, XSendfile and
File::Temp safe_level activation in production code, and never
fire on POD, guide files, text after __END__, full-line comments
or the product's own session code.

=head1 WHY IT EXISTS

A wrapped POD possessive broke the bash audit gate whole from
17 Dec 2026: it exited 1 before auditing anything, and the
whole-suite audit cells red with it. No pin had ever staged a
session activation fixture, so the guard was never exercised
both ways.

=head1 WHEN TO USE

Run it whenever the audit gate, its guards or the exclusions
they defend change, and before any whole-suite or release audit
verdict is claimed.

=head1 HOW TO USE

Run it with prove on Unix. It stages one repository tree per
case around a copy of the gate and a deterministic clean
cpan-audit shim, so no network or live advisory database is
involved. Windows skips by name because the gate is bash.

=head1 WHAT USES IT

The issue 764 pair, the cross-pair pin attack, and the release
proof pack that must show the audit gate reaching a real audit.

=head1 EXAMPLES

    prove -Iblib/lib -Ilib t/1278-issue764-audit-guard-pod.t

A staged POD possessive must reach the shim audit; a staged
session call in code must exit 1 naming its guard and file.

=cut
