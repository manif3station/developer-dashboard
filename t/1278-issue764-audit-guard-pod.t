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
# Contract pinned here, outcome only: documentation (POD blocks
# in lib, bin and share Perl, whole .pod files, text after
# __END__ or __DATA__, full-line comments at any indent and
# trailing comments after code) never fires a guard; every real
# activation shape in code fires its guard by name and names the
# offending file, share Perl included - share/private-cli is
# production Perl, while share JavaScript is not Perl and its own
# session() must stand; benign own-store, tmux and hash-key
# session code stands; and the real tree passes the guards and
# reaches the audit. How the detector tells code from
# documentation, and Perl from JavaScript, is its own business.
# Reflowing the Ticket.pm POD cannot green this file: the
# possessive is staged fresh.
#
# Explicit bound, ruled by Ryan 20 Dec 2026, not silent:
# activation shapes inside string literals and heredocs are OUT
# of this ticket. Telling those from code needs a Perl parser,
# which is parser scope, not a guard regex. The direction is
# safe in the pinned direction only: a guard that fires on such
# a string refuses the audit loudly, by guard and file, for a
# human to judge. The interaction the other way is pinned
# exactly and no wider: a real activation later on the same
# line as $#i, a '#' string, a /#< CLIXML/ regex or an href="#"
# string must still fire, so a naive strip from the first #
# reds by name. Other # spellings inside strings, regexes or
# heredocs - a space before the # above all - are OUT with the
# rest of parser scope and may not be claimed either way. No
# cell here pins a string or heredoc green.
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
    chmod 0755, $bin or die "chmod $bin: $!";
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
    my ( $gate, $root, $tmpdir ) = @_;
    # Join defined, non-empty entries only: a trailing colon
    # would put the current directory on PATH.
    local $ENV{PATH} = join ':', grep { defined && length } $SHIM, $ENV{PATH};
    local $ENV{DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT} = 1;
    local $ENV{TMPDIR} = $tmpdir if defined $tmpdir;
    my $out = `bash \Q$gate\E \Q$root\E 2>&1`;
    return ( $? >> 8, defined $out ? $out : '' );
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
# Dancer2::Session is only a comment whose final character is $
# Plack::Middleware::XSendfile stays disabled
# File::Temp->safe_level(1) is never called
1;
PM
);
_case(
    name => 'unterminated full-line comment ending in dollar',
    file => 'lib/CommentDollar.pm',
    text => "package CommentDollar;\n# Dancer2::Session is comment text ending in \$",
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
    my $spaced_row = $store -> session('user');
    my $label = 'tmux session';
    return ( \%plan, $row, $label );
}
sub session_id { return $_[0] }
1;
PM
);


_case(
    name => 'trailing comments naming every guard',
    file => 'lib/Trailing.pm',
    text => <<'PM',
package Trailing;
sub go {
    my $x = 1; # Dancer2::Session is never used, no session('user')
    my $y = 2; # Plack::Middleware::XSendfile and X-Accel-Mapping stay off
    my $z = 3; # File::Temp->safe_level(1) is never called
    return $x + $y + $z;
}
1;
PM
);
_case(
    name => 'indented full-line comments naming the guards',
    file => 'lib/Indented.pm',
    text => <<'PM',
package Indented;
sub go {
        # Dancer2::Session is never used in this seat
            # session (issue 549), the socket session only
        # Plack::Middleware::XSendfile stays disabled
        # File::Temp->safe_level(1) is never called
    return 1;
}
1;
PM
);
_case(
    name => 'text after __DATA__',
    file => 'lib/DataEnded.pm',
    text => "package DataEnded;\n1;\n__DATA__\n\nsession 'user' => \$u;\nuse Dancer2::Session;\nFile::Temp->safe_level(1);\n",
);
_case(
    name => 'POD in bin Perl',
    file => 'bin/podtool',
    text => <<'PM',
#!/usr/bin/env perl
use strict;
print qq{ok\n};
=head1 NOTES

session's workspace is the tmux one. Dancer2::Session,
Plack::Middleware::XSendfile and File::Temp->safe_level(1)
are named only to say they are absent.

=cut
PM
);
_case(
    name => 'POD in share Perl',
    file => 'share/private-cli/podtool',
    text => <<'PM',
#!/usr/bin/env perl
use strict;
print qq{ok\n};
=head1 NOTES

session('user') is never called here and Dancer2::Session
is not used; X-Accel-Mapping is never emitted.

=cut
PM
);
_case(
    name => 'share JavaScript session stands',
    file => 'share/public/js/app.js',
    text => <<'JS',
// session (issue 549).
function who(session) {
  var u = session("user");
  var mark = session !== null;
  return session("user") || (mark && u);
}
JS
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
    [ 'spaced session call',             "session ('user');\n" ],
    [ 'returned spaced session call',    "sub who { return session ('user') }\n" ],
    [ 'set parenthesised session',       "set(session => 'Simple');\n" ],
    [ 'set session_engine',              "set session_engine => 'Simple';\n" ],
    [ 'session object read',             "session->read('user');\n" ],
    [ 'activation before trailing comment', "session('user'); # the user row\n" ],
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


_case(
    name  => 'session activation in share Perl',
    file  => 'share/private-cli/sessiontool',
    text  => "#!/usr/bin/env perl\nuse strict;\nmy \$u = session('user');\nprint \$u;\n",
    guard => $SESSION,
);
_case(
    name  => 'File::Temp safe_level in share Perl',
    file  => 'share/private-cli/temptool',
    text  => "#!/usr/bin/env perl\nuse strict;\nFile::Temp->safe_level(1);\n",
    guard => $TEMP,
);
_case(
    name  => 'enable_if XSendfile code',
    file  => 'app.psgi',
    text  => "use strict;\nenable_if sub { 1 } 'XSendfile';\nsub { [ 200, [], ['ok'] ] };\n",
    guard => $XSEND,
);
_case(
    name  => 'X-Accel-Mapping header code',
    file  => 'lib/Accel.pm',
    text  => "package Accel;\nsub h { return [ 'X-Accel-Mapping' => '/srv/=/files/' ] }\n1;\n",
    guard => $XSEND,
);

# A # in code before an activation on the same line never hides
# it, in exactly the bounded shapes the header names.
_case(
    name  => 'session call after $#i on the same line',
    file  => 'lib/DollarHash.pm',
    text  => "package DollarHash;\nmy \@i = (1);\nmy \$n = \$#i; session('user');\n1;\n",
    guard => $SESSION,
);
_case(
    name  => 'session call after a hash string on the same line',
    file  => 'lib/HashString.pm',
    text  => "package HashString;\nmy \$c = '#'; session('user');\n1;\n",
    guard => $SESSION,
);
_case(
    name  => 'session call after a hash regex on the same line',
    file  => 'lib/HashRegex.pm',
    text  => "package HashRegex;\nsub go { my (\$s) = \@_; if (\$s =~ /#< CLIXML/) { session('user') } }\n1;\n",
    guard => $SESSION,
);
_case(
    name  => 'session call after an href hash string on the same line',
    file  => 'lib/HashHref.pm',
    text  => qq{package HashHref;\nmy \$h = 'href="#"'; session('user');\n1;\n},
    guard => $SESSION,
);
_case(
    name  => 'File::Temp safe_level after $#i on the same line',
    file  => 'lib/DollarHashTemp.pm',
    text  => "package DollarHashTemp;\nmy \@i = (1);\nmy \$n = \$#i; File::Temp->safe_level(1);\n1;\n",
    guard => $TEMP,
);

# Only =cut resumes code, exactly as Perl itself reads it:
# =for and =begin/=end are POD directives and the compiler
# stays in POD past them (probed: prints before and after
# =cut run, prints after a =for paragraph and after =end do
# not). The real tree is full of =for comment FULL-POD-DOC
# inside POD, so a scanner that treats POD after =for as code
# false-fires on a future example there - this ticket's own
# trap. Activation prose there, with no =cut, must not fire;
# code after =cut is pinned above and stays code.
_case(
    name => 'activation prose after a =for comment paragraph, no =cut, is still POD',
    file => 'lib/AfterFor.pm',
    text => "package AfterFor;\n1;\n\n=for comment\nsession('user') is prose in this paragraph.\n\nsession('user');\nset session => 'Simple';\n",
);
_case(
    name => 'activation prose after =begin and =end, no =cut, is still POD',
    file => 'lib/AfterBegin.pm',
    text => "package AfterBegin;\n1;\n\n=begin html\n<p>session('user') is prose here.</p>\n\n=end html\n\nsession('user');\nset session => 'Simple';\n",
);

# The per-guard path matrix whole: no guard may drop a seat.
_case(
    name  => 'XSendfile activation in share Perl',
    file  => 'share/private-cli/sendtool',
    text  => "#!/usr/bin/env perl\nuse strict;\nuse Plack::Middleware::XSendfile;\n",
    guard => $XSEND,
);
_case(
    name  => 'XSendfile activation in bin',
    file  => 'bin/sendtool',
    text  => "#!/usr/bin/env perl\nuse strict;\nenable 'XSendfile';\n",
    guard => $XSEND,
);
_case(
    name  => 'File::Temp safe_level in bin',
    file  => 'bin/temptool',
    text  => "#!/usr/bin/env perl\nuse strict;\nFile::Temp->safe_level(1);\n",
    guard => $TEMP,
);
_case(
    name  => 'File::Temp safe_level in app.psgi',
    file  => 'app.psgi',
    text  => "use strict;\nFile::Temp->safe_level(1);\nsub { [ 200, [], ['ok'] ] };\n",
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

# A source symlink is rejected rather than followed outside the checkout or
# silently omitted from the disposition scan.
{
    my $repo = tempdir( CLEANUP => 1 );
    my $gate = File::Spec->catfile( $repo, 'script', 'cpan-audit-project' );
    _write( $gate, _slurp($GATE) );
    chmod 0755, $gate or die "chmod $gate: $!";
    _write( File::Spec->catfile( $repo, 'app.psgi' ), "use strict;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'bin', 'keep' ), "#!/usr/bin/env perl\n1;\n" );
    _write( File::Spec->catfile( $repo, 'lib', 'Keep.pm' ), "package Keep;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'share', 'keep.txt' ), "ordinary text\n" );
    my $outside = File::Spec->catfile( $repo, 'outside.pm' );
    _write( $outside, "package Outside;\nuse Dancer2::Session;\n" );
    my $linked = File::Spec->catfile( $repo, 'lib', 'source-link.pm' );
    symlink $outside, $linked or die "symlink $linked: $!";
    my ( $status, $out ) = _run( $gate, _seed_root($repo) );
    is( $status, 4, 'unresolved source symlink makes the audit unusable' );
    like( $out, qr/source scan failed|cannot scan symlink source/,
        'unresolved source symlink reports the scan failure' );
    unlike( $out, qr/SHIM-AUDIT-RAN/, 'audit does not continue after a source scan failure' );
}

# A q-like literal cannot hide code that follows its closing delimiter.
_case(
    name => 'q-like apostrophes do not hide later session activation',
    file => 'lib/QuotedActivation.pm',
    text => "package QuotedActivation;\nmy \$q = q{can't}; my \$escaped = q{a\\} b}; my \$qq = qq{can't}; my \@qw = qw(can't); session('user');\n1;\n",
    guard => $SESSION,
);

# Explicit source roots are subject to the same no-symlink rule as
# recursively discovered files.
{
    my $repo = tempdir( CLEANUP => 1 );
    my $gate = File::Spec->catfile( $repo, 'script', 'cpan-audit-project' );
    _write( $gate, _slurp($GATE) );
    chmod 0755, $gate or die "chmod $gate: $!";
    my $outside = File::Spec->catfile( $repo, 'outside.psgi' );
    _write( $outside, "use strict;\n1;\n" );
    symlink $outside, File::Spec->catfile( $repo, 'app.psgi' )
      or die "symlink top-level app.psgi: $!";
    _write( File::Spec->catfile( $repo, 'bin', 'keep' ), "#!/usr/bin/env perl\n1;\n" );
    _write( File::Spec->catfile( $repo, 'lib', 'Keep.pm' ), "package Keep;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'share', 'keep.txt' ), "ordinary text\n" );
    my ( $status, $out ) = _run( $gate, _seed_root($repo) );
    is( $status, 4, 'top-level source symlink makes the audit unusable' );
    like( $out, qr/cannot scan symlink source/, 'top-level source symlink reports the scan failure' );
    unlike( $out, qr/SHIM-AUDIT-RAN/, 'audit does not continue through a top-level source symlink' );
}

# Temporary-directory setup failures must use the scan-error status.
{
    my $repo = tempdir( CLEANUP => 1 );
    my $gate = File::Spec->catfile( $repo, 'script', 'cpan-audit-project' );
    _write( $gate, _slurp($GATE) );
    chmod 0755, $gate or die "chmod $gate: $!";
    _write( File::Spec->catfile( $repo, 'app.psgi' ), "use strict;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'bin', 'keep' ), "#!/usr/bin/env perl\n1;\n" );
    _write( File::Spec->catfile( $repo, 'lib', 'Keep.pm' ), "package Keep;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'share', 'keep.txt' ), "ordinary text\n" );
    my $bad_tmpdir = File::Spec->catdir( $repo, 'missing-tmpdir' );
    my ( $status, $out ) = _run( $gate, _seed_root($repo), $bad_tmpdir );
    is( $status, 4, 'temporary directory setup failure returns scan-error status 4' );
    like( $out, qr/source scan setup failed/, 'temporary directory setup failure is explicit' );
    unlike( $out, qr/SHIM-AUDIT-RAN/, 'audit does not continue after temporary directory setup fails' );
}

# An unreadable nested source directory must not be silently omitted.
{
    my $repo = tempdir( CLEANUP => 1 );
    my $gate = File::Spec->catfile( $repo, 'script', 'cpan-audit-project' );
    _write( $gate, _slurp($GATE) );
    chmod 0755, $gate or die "chmod $gate: $!";
    _write( File::Spec->catfile( $repo, 'app.psgi' ), "use strict;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'bin', 'keep' ), "#!/usr/bin/env perl\n1;\n" );
    my $locked = File::Spec->catdir( $repo, 'lib', 'locked' );
    _write( File::Spec->catfile( $locked, 'Hidden.pm' ), "package Hidden;\n1;\n" );
    _write( File::Spec->catfile( $repo, 'share', 'keep.txt' ), "ordinary text\n" );
    SKIP: {
        if ( $> == 0 ) {
            chmod 0755, $locked or die "restore $locked: $!";
            skip 'root can read mode-000 directories; a non-root runner is required for this permission pin', 3;
        }
        chmod 0000, $locked or die "lock $locked: $!";
        my ( $status, $out ) = _run( $gate, _seed_root($repo) );
        chmod 0755, $locked or die "restore $locked: $!";
        is( $status, 4, 'unreadable nested source directory returns scan-error status 4' );
        like( $out, qr/cannot traverse source path/, 'unreadable nested source directory reports its path' );
        unlike( $out, qr/SHIM-AUDIT-RAN/, 'audit does not continue after an unreadable source directory' );
    }
}

done_testing();

__END__

=head1 NAME

t/1278-issue764-audit-guard-pod.t - CPAN audit guards judge code, never documentation

=head1 PURPOSE

Pin both ways that the disposition guards in the isolated-root
CPAN audit gate refuse real Dancer2 session, XSendfile and
File::Temp safe_level activation in production code, and never
fire on POD in lib, bin or share Perl, guide files, text after
__END__ or __DATA__, full-line or trailing comments, share
JavaScript, or the product's own session code. Activation
shapes inside string literals and heredocs are an explicit
bound named in the file header: parser scope, with the
same-line # shapes pinned there and no wider claim.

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
