use strict;
use warnings;

# Issue 633: Jenkins legs provision no Node, so every node cell in
# the suite can skip under a green proof. Rulings (Michael 19 Dec
# 2026 10:20 GMT, Ryan same pass): Peter provisions test legs only,
# Jenkins routes gain no Node (ordinary product routes already
# install it, untouched here); node only, not npm or jsdom;
# a pinned current LTS; suite census, not t/1191 alone; Windows
# x64 included; node on the agent PATH; named legs fail loud
# without Node. In 6.59 all-broken scope.
#
# This file is the in-repo half, census pins only. Peter's jobs
# stand outside the repo (no Jenkinsfile), so nothing here pretends
# to provision a leg or name one: a named leg sets DD_REQUIRE_NODE=1
# and DD_NODE_MAJOR to the pinned LTS major, and this file then
# refuses every shape in which the node cells could still skip or
# run unjudged. Without DD_REQUIRE_NODE (CPAN, a laptop) it judges
# the census only and skips nothing.
#
# What the census first measured at master 98da9183f, trued at
# every recompose below (latest 737fb356), and why presence is
# not enough. The register is judged both directions against the
# tree it runs in, never against that first base:
# - 22 files resolve a node binary (t/1196 landed with 624 after
#   the first census, hand-rolled detector and all; recompose
#   registers it and moves it, with t/1140, to the direct resolver.
#   t/1170 landed with 544 by the 5e46d29c recompose: node alone,
#   shared Platform command_in_path imported unshadowed, list
#   spawn, 25 cells skip without node, so it registers as found.
#   t/1221 landed with 631 by the 215d77fd recompose: node alone
#   (66 cells, its own 90 second driver bound, DD_REQUIRE_NODE
#   bail already standing), hand-rolled _find_node moved to the
#   shared direct resolver - Win32 path() prepends '.' and an
#   extensionless node was tried before node.exe. t/1225 landed
#   with 687 by the 51f24a72 recompose: node alone, shared direct
#   resolver imported unshadowed, DD_REQUIRE_NODE bail standing,
#   16 click cells skip without node; t/1208 (620) resolves no
#   node - inode and Timeout are not a binary. t/1223 landed
#   with 672 by the 737fb356 recompose: node alone (22 alert
#   cells, no timeout gate), hand-rolled _find_node moved to
#   the shared direct resolver and the DD_REQUIRE_NODE bail
#   added, same hazards as t/1221; t/1222 (672 guide) resolves
#   no node). t/35 also needs npm and t/1124
#   jsdom; under the node-only ruling they are named exclusions,
#   never counted as judged by a node leg. t/1124 already fails
#   loud unstaged; t/35 skips whole.
# - 7 files also gate on a bare 'timeout'. macOS ships none, and
#   Windows System32 timeout.exe is a sleep, not GNU timeout: it
#   satisfies command_in_path and cannot run the driver. So a
#   required leg must prove its timeout runs a command, or those
#   cells are unjudged with node standing right there.
# - t/1095 and t/1125 looked for a file named exactly 'node' and
#   t/1140 asked a POSIX shell where node was: on a provisioned
#   Windows x64 leg all three still skipped. 549 then fixed
#   t/1095 and t/1125 in master with its stricter platform-name
#   search, kept whole here (633 split skip reasons only);
#   t/1140 moves to the shared direct resolver, list spawns.
# - Interpreter threads are a separate skip (595 is the product
#   answer). A node leg on a threadless perl still skips those
#   cells; this file names that limit and does not claim zero
#   skips it cannot deliver. Peter's named legs must be threaded
#   perls for the AC as written, or Ryan names the gap per proof.

use Config ();
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/../lib";
use Developer::Dashboard::Platform qw(command_in_path command_in_path_direct);

my $ROOT = File::Spec->catdir( $Bin, '..' );

# The register. Class: node, node+timeout, or excluded:<why>.
my %REGISTER = (
    '1059-websocket-js-bridge-behaviour.t'      => 'node+timeout',
    '1062-websocket-js-send.t'                  => 'node+timeout',
    '1066-websocket-js-frame-routing.t'         => 'node+timeout',
    '1069-websocket-js-liveness.t'              => 'node+timeout',
    '1071-websocket-js-callback-errors.t'       => 'node+timeout',
    '1080-websocket-js-late-subscriber.t'       => 'node',
    '1091-header-ws-label-driver.t'             => 'node',
    '1095-websocket-js-longform-routing.t'      => 'node',
    '1124-design-conformance-editor-workspace.t' => 'excluded:jsdom',
    '1125-websocket-js-run-command.t'           => 'node',
    '1134-websocket-typed-frames.t'             => 'node+timeout',
    '1140-issue376-empty-block-state-line.t'    => 'node',
    '1152-websocket-error-armed-settlement.t'   => 'node+timeout',
    '1170-issue544-top-status-xss.t'            => 'node',
    # 547 mixed shape: seventeen backoff cells run with node
    # alone (own caller deadline, no external timeout); five
    # DOM cells additionally need jsdom and skip by name, so an
    # ordinary node leg never claims them judged.
    '1174-issue547-wss-bridge.t'                => 'node',
    '1177-issue549-websocket-unicode-liveness.t' => 'node',
    '1191-issue612-play-after-typing.t'         => 'node',
    '1196-issue624-editor-wording.t'           => 'node',
    '1221-issue631-client-robustness.t'         => 'node',
    '1223-issue672-editor-saving-alerts.t'      => 'node',
    '1225-issue687-icon-rail-add.t'             => 'node',
    '1261-issue728-ws-proto-identity.t'         => 'node',
    '1268-issue741-collector-labels.t'          => 'node',
    '1271-issue744-unsub-after-closing.t'       => 'node',
    '19-skill-system.t'                         => 'node',
    '35-js-fast-check.t'                        => 'excluded:npm',
);

sub _slurp_code {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    $text =~ s/^__END__$.*//ms;    # POD mentions node freely
    $text =~ s/^\s*#.*$//gm;       # whole-line comments likewise
    return $text;
}

sub _resolves_node {
    my ($code) = @_;
    return $code =~ /command_in_path(?:_direct)?\(\s*['"]node['"]\s*\)/
      || $code =~ /_find_command\(\s*['"]node['"]\s*\)/
      || $code =~ /_find_node\(\)|_node_binary\(\)/
      || $code =~ /(?:system|exec|open[^;]*'-\|',)\s*\(?\s*['"]node['"]/
      # Timeout-first, the suite's own shape: system('timeout',
      # '60', 'node', ...) with no detector at all must not hide.
      || $code =~ /(?:system|exec)\s*\([^;]*['"]node(?:\.exe)?['"]/
      || $code =~ /open[^;]*'-\|'[^;]*['"]node(?:\.exe)?['"]/
      || $code =~ /\bopen3\s*\([^;]*['"]node(?:\.exe)?['"]/
      || $code =~ /\bqx\s*[\(\{\[\<\/\|\!\~\#]\s*(?:timeout\s+\S+\s+)?node(?:\.exe)?\b/
      || $code =~ /`\s*(?:timeout\s+\S+\s+)?node(?:\.exe)?\b/
      || $code =~ /command -v node\b/
      # Ordinary shapes the next driver could be written in
      # (Nora, 19 Dec): a shell string, qw, and which. Variable,
      # nodejs and npx stay named residuals, not the minimum.
      || $code =~ /(?:system|exec)\s*\(\s*['"]\s*(?:[^'";]*?(?:&&|;)\s*)?(?:env\s+(?:\w+=\S+\s+)*|timeout\s+\S+\s+)?node(?:\.exe)?(?:\s|['"])/
      || $code =~ /\bqw\s*[\(\{\[\<\/\|\!\~\#]\s*(?:timeout\s+\S+\s+)?node(?:\.exe)?\b/
      || $code =~ /\bwhich\s+node(?:\.exe)?\b/
      # 549's platform-name road (t/1177, t/1095, t/1125): the
      # name is chosen by $^O and joined by variable, so no
      # quoted node ever stands in a spawn or resolver call.
      # The census greened exact over t/1177's 42 node cells
      # until this shape stood (19 Dec 2026 recompose).
      || $code =~ /\$\^O\s+eq\s+['"]MSWin32['"]\s*\?\s*['"]node\.exe['"]\s*:\s*['"]node['"]/
      || $code =~ /DD_REQUIRE_NODE/;
}

# A stub assertion is not a driver: t/84 stages a fake node on
# PATH and asserts the product resolver's answer. Exempt that
# shape, never the file - a driver added beside the stub must
# still red the census (Nora, 19 Dec).
sub _without_node_stubs {
    my ($code) = @_;
    # Statement only, never the whole line: a driver after the
    # semicolon on the same line must still register.
    $code =~ s/^\s*is\(\s*Developer::Dashboard::Platform::_node_binary\(\)[^;\n]*;//gm;
    $code =~ s/^\s*only_commands\(\s*'node'\s*\);//gm;
    return $code;
}

# The require checks, factored so the anti-cheat children below run
# exactly this code against a staged PATH, never a copy of it.
# Returns a list of failure strings; empty means the leg can judge.
sub _require_failures {
    my @fail;
    my $node = command_in_path_direct('node');    # extensionless Windows node cannot spawn
    if ( !$node ) {
        return ('DD_REQUIRE_NODE is set and no node is on the agent PATH');
    }
    # Bare names, exactly as the files invoke them: a resolved
    # path can green while bare 'timeout' still reaches System32.
    my $version = _capture( 'node', '--version' );
    if ( !defined $version || $version !~ /\Av(\d+)\.(\d+)\.(\d+)\s*\z/ ) {
        push @fail,
          "node at $node does not run and name a version (got: "
          . ( defined $version ? $version : 'nothing' ) . ')';
    }
    else {
        my $major = $1;
        if ( !$ENV{DD_NODE_MAJOR} ) {
            push @fail,
              'DD_REQUIRE_NODE without DD_NODE_MAJOR: the pinned LTS major is unnamed, so any node at all would pass';
        }
        elsif ( $ENV{DD_NODE_MAJOR} !~ /\A\d+\z/ ) {
            push @fail, "DD_NODE_MAJOR '$ENV{DD_NODE_MAJOR}' is not a major number";
        }
        elsif ( $major != $ENV{DD_NODE_MAJOR} ) {
            push @fail,
              "node major $major is not the pinned LTS major $ENV{DD_NODE_MAJOR}";
        }
        # It must execute JavaScript, not merely print a version.
        # No quotes or spaces in the eval: Windows Perl list spawn
        # strips embedded double quotes (proof 1363, ReferenceError
        # on a good node), so the marker is arithmetic alone.
        my $ran = _capture( 'node', '-e', 'process.stdout.write(String(63300+6*7))' );
        push @fail, 'node names a version but does not run JavaScript'
          if !defined $ran || $ran ne '63342';
        # Selected path too: command_in_path tests -f, so a
        # non-executable first on PATH wins the selection while a
        # bare spawn reaches the good later one (CodeRabbit).
        # t/1140 spawns the selection, so it must run itself.
        my $sel = _capture( $node, '-e', 'process.stdout.write(String(63300+6*7))' );
        push @fail, "selected node at $node does not run JavaScript"
          if !defined $sel || $sel ne '63342';
    }
    my $timeout = command_in_path('timeout');
    if ( !$timeout ) {
        push @fail,
          'no timeout on PATH: the 7 node+timeout files skip whole with node standing there';
    }
    else {
        # GNU timeout runs the command; Windows timeout.exe sleeps
        # and refuses these arguments. Presence proves nothing.
        my $ran = _capture( 'timeout', '10', 'node', '-e',
            'process.stdout.write(String(63399))' );
        push @fail,
          "timeout at $timeout does not run a command (not GNU timeout)"
          if !defined $ran || $ran ne '63399';
    }
    return @fail;
}

sub _capture {
    my (@cmd) = @_;
    # Bounded without alarm: alarm interrupting a blocking pipe
    # read is unproven on Windows, and broken tools are this
    # file's expected input. The parent polls waitpid
    # and kills at the deadline. A pipe open WITH a command
    # spawns that command, not a pseudo-fork of this perl;
    # Windows WNOHANG behaviour is still proof-judged, never
    # locally claimed - the hanging and good-tool cells below
    # run unskipped on every leg and red if the poll lies.
    my $bound = ( $ENV{DD_633_CAPTURE_BOUND} // '' ) =~ /\A\d+\z/
      ? $ENV{DD_633_CAPTURE_BOUND} : 20;
    # Sanctioned pipe spawn, never direct fork (t/246; Windows
    # pseudo-fork is the shape this bound exists to avoid). Poll
    # before reading: every output here is a version or marker
    # line, far under a pipe buffer, so a tool that floods the
    # pipe is killed at the bound and refused, never deadlocked.
    my $pid = open my $fh, '-|', @cmd;
    return undef if !$pid;
    require POSIX;
    my $deadline = time() + $bound;
    my $done;
    while ( time() <= $deadline ) {
        $done = waitpid( $pid, POSIX::WNOHANG() );
        last if $done == $pid;
        select undef, undef, undef, 0.05;
    }
    if ( !$done || $done != $pid ) {
        kill 'KILL', $pid;
        waitpid( $pid, 0 );
        close $fh;
        return undef;
    }
    my $status = $?;
    my $out;
    if ( $^O ne 'MSWin32' ) {
        # A descendant retaining stdout keeps the pipe open past
        # the child's exit: drain what stands, never wait for EOF.
        require Fcntl;
        my $flags = fcntl( $fh, Fcntl::F_GETFL(), 0 );
        fcntl( $fh, Fcntl::F_SETFL(), $flags | Fcntl::O_NONBLOCK() );
        $out = '';
        while (1) { my $n = sysread( $fh, my $buf, 8192 );
            last if !$n; $out .= $buf; }
    }
    else { $out = do { local $/; <$fh> } }  # Windows pipe: proof-judged, named
    close $fh;
    return undef if $status != 0;
    $out = '' if !defined $out;
    $out =~ s/\s+\z//;
    return $out;
}

# Child mode for the anti-cheat cells: print the verdict, exit.
if ( $ENV{DD_633_PROBE_ONLY} ) {
    my @fail = _require_failures();
    print "FAIL: $_\n" for @fail;
    print "OK\n" if !@fail;
    exit( @fail ? 1 : 0 );
}

# Windows credit, judged not claimed (Nora, 19 Dec 2026). The
# NAME command_in_path is not the shared resolver: t/1152 defined
# its own exact-name twin, saw neither node.exe nor GNU
# timeout.exe, and skipped 62 cells under a green census. Bare
# shared-name credit therefore needs the Platform import of that
# exact symbol and no local sub shadowing it. A qualified
# Platform call, or a hand-rolled search naming node.exe itself
# in a candidate road, still sees a provisioned leg for real.
sub _sees_windows_node {
    my ($bare) = @_;
    return 1
      if $bare =~ /Developer::Dashboard::Platform::command_in_path(?:_direct)?\(\s*['"]node['"]\s*\)/;
    # 549's platform-name road, credited whole or not at all:
    # the $^O ternary alone is a string, not a search. It must
    # stand with the variable join and a regular-file test, the
    # shape t/1177, t/1095 and t/1125 actually run.
    return 1
      if $bare =~ /\$\^O\s+eq\s+['"]MSWin32['"]\s*\?\s*['"]node\.exe['"]\s*:\s*['"]node['"]/
      && $bare =~ /catfile\(\s*\$dir\s*,\s*\$name\s*\)/
      && $bare =~ /-f\s+\$candidate/;
    return 0 if $bare =~ /\bsub\s+command_in_path(?:_direct)?\b/;
    my ($import) = $bare =~ /use\s+Developer::Dashboard::Platform\b(.*?);/s;
    return 0 if !defined $import;
    for my $symbol (qw(command_in_path_direct command_in_path)) {
        return 1
          if $import =~ /\b\Q$symbol\E\b/
          && $bare =~ /(?<![\w:])\Q$symbol\E\(\s*['"]node['"]\s*\)/;
    }
    return 0;
}

sub _has_required_guard {
    my ($code) = @_;
    ( my $bare = $code ) =~ s/#.*$//gm;
    return $bare =~ /BAIL_OUT\(\s*'DD_REQUIRE_NODE[^']*'\)\s*if\s+\$ENV\{DD_REQUIRE_NODE\}\s*&&\s*!/s ? 1 : 0;
}

# --- Census: exact, both directions -------------------------------
opendir my $dh, $Bin or die "cannot list $Bin: $!";
my @suite = sort grep {/\.t\z/} readdir $dh;
closedir $dh;
ok( @suite > 400, 'the census reads the real suite (' . scalar(@suite) . ' files)' );

my %code;
my @found;
for my $file (@suite) {
    next if $file eq '1218-issue633-node-census.t';
    my $code = _slurp_code( File::Spec->catfile( $Bin, $file ) );
    $code{$file} = $code;
    push @found, $file if _resolves_node( _without_node_stubs($code) );
}
is_deeply(
    \@found,
    [ sort keys %REGISTER ],
    'every file that resolves a node binary is in the register, and no register entry is stale'
) or diag 'found: ', join( ', ', @found );

{    # Helpers too: a node resolver in t/lib must not hide a driver.
    my @helpers;
    my $walk; $walk = sub { my ($d)=@_; opendir my $h,$d or return;
        for my $e (readdir $h) { next if $e =~ /\A\./; my $p=File::Spec->catfile($d,$e);
            if (-d $p) { $walk->($p) } elsif (-f $p) { push @helpers,$p } } closedir $h };
    $walk->( File::Spec->catdir( $Bin, 'lib' ) );
    is_deeply( [ grep { _resolves_node( _without_node_stubs( _slurp_code($_) ) ) } @helpers ], [],
        'no t/lib helper resolves node outside the register' );
}

for my $file ( sort keys %REGISTER ) {
    my $class = $REGISTER{$file};
    my $code  = $code{$file} // '';
    if ( $class eq 'node+timeout' ) {
        like( $code, qr/command_in_path\(\s*'timeout'\s*\)/,
            "$file still gates on timeout, as registered" );
    }
    elsif ( $class =~ /\Aexcluded:(\w+)/ ) {
        my $why = $1;
        like( $code, qr/\b\Q$why\E\b/i,
            "$file is excluded for $why and still needs it (node-only ruling)" );
    }
    else {
        unlike( $code, qr/command_in_path\(\s*'timeout'\s*\)/,
            "$file needs node alone, as registered" );
    }
}

# --- Every judged file must be able to see a provisioned node ----
# The shared Platform resolver carries the Windows candidates,
# imported and unshadowed; a hand-rolled search must name
# node.exe itself. A local command_in_path twin credits nothing.
# A POSIX shell question can never see a Windows leg.
for my $file ( sort keys %REGISTER ) {
    next if $REGISTER{$file} =~ /\Aexcluded:/;
    my $code = $code{$file} // '';
    ( my $bare = $code ) =~ s/#.*$//gm;    # inline comments credit nothing
    my $sees_windows = _sees_windows_node($bare);
    ok( $sees_windows,
        "$file can see node.exe on a provisioned Windows x64 leg" );
    unlike( $code, qr/command -v node\b/,
        "$file does not ask a POSIX shell where node is" );
    ok( _has_required_guard($code),
        "$file bails loud on a required leg without node, never skips green" );
}

# The Jenkins routes gain no Node (3A: Peter provisions test legs
# only). The product installer already installs Node for users on
# its ordinary routes, and this ticket does not touch that; what is
# held here is the Jenkins package lists themselves.
{
    my $sh = _slurp_code( File::Spec->catfile( $ROOT, 'install.sh' ) );
    my @lists = $sh =~ /^(JENKINS_\w*(?:PACKAGES|EXTRA)='[^']*')/gm;
    ok( @lists >= 4, 'the Jenkins package lists are found (' . scalar(@lists) . ')' );
    unlike( join( "\n", @lists ), qr/\b(?:nodejs|node|npm)\b/i,
        'no Jenkins package list provisions Node: Peter legs only' );
    my ($route) = $sh =~ /(JENKINS_PERL_NAME=.*?)\nusage\(\)/s;
    ok( $route && length($route) > 5000, 'the whole install.sh Jenkins route is held' );
    unlike( $route // '', qr/\b(?:nodejs|npm|nvm|fnm|volta|nodesource)\b|node\.js|OpenJS/i,
        'no install.sh Jenkins function provisions Node outside the lists' );
    my $ps1 = _slurp_code( File::Spec->catfile( $ROOT, 'install.ps1' ) );
    my ($win) = $ps1 =~ /(\$JenkinsStrawberryRoot.*?)\nShow-ProgressBoard/s;
    ok( $win && length($win) > 5000, 'the whole install.ps1 Jenkins route is held' );
    unlike( $win // '', qr/\b(?:nodejs|npm|nvm|fnm|volta|nodesource)\b|node\.js|node\.exe|OpenJS/i,
        'the Windows Jenkins route provisions no Node: Peter legs only' );
    # Plain 'node' too: brew/choco/winget/apt install node, node@24
    # and node-v24 carry none of the words above. 'Jenkins test
    # node' prose is legitimate, so judge provisioning lines and
    # versioned names, never the bare word.
    for my $pair ( [ 'install.sh', $route ], [ 'install.ps1', $win ] ) {
        my @bad = grep {
            /\bnode\@\d|\bnode-v?\d+\.\d/i
              || ( /\b(?:apt|apt-get|brew|winget|choco(?:latey)?|dnf|yum|apk|pacman|scoop|msiexec|tar|curl|wget|install|Install-\w+|Invoke-\w+)\b/i
                && /\bnode\b/i
                && !/test node|node settings/i )
        } split /\n/, $pair->[1] // '';
        is_deeply( \@bad, [],
            "no $pair->[0] Jenkins line provisions plain node" )
          or diag join( "\n", @bad );
    }
}

# The census shapes themselves, so widening is judged not claimed.
{
    my @shapes = (
        q{system('node driver.js')},
        q{system("node $d")},
        q{system(qw(node driver.js))},
        q{system(qw(timeout 60 node driver.js))},
        q{command_in_path_direct('node')},
        q{my $n = `which node`;},
    );
    ok( _resolves_node($_), "census sees ordinary shape: $_" ) for @shapes;
    my $stub = "    only_commands('node');\n"
      . "    is( Developer::Dashboard::Platform::_node_binary(), 'node', 'x' );\n";
    ok( !_resolves_node( _without_node_stubs($stub) ),
        'the t/84 stub shape alone is no driver' );
    ok( _resolves_node( _without_node_stubs( $stub . q{system('node d.js')} ) ),
        'a driver added beside the stub still reds the census' );
    ok( _resolves_node( _without_node_stubs(
            q{    only_commands('node'); system('node d.js');} . "\n" ) ),
        'a driver after only_commands on the same line registers' );
    ok( _resolves_node( _without_node_stubs(
            q{    is( Developer::Dashboard::Platform::_node_binary(), 'node', 'x' ); system('node d.js');} . "\n" ) ),
        'a driver after the stub is() on the same line registers' );
    my $guard = q{BAIL_OUT('DD_REQUIRE_NODE is set') if $ENV{DD_REQUIRE_NODE} && !$NODE;};
    ok( _has_required_guard($guard), 'the required guard shape is seen' );
    ok( !_has_required_guard("skip 'node is not available', 78 if !\$NODE;"),
        'a bare node skip is no required guard (t/1125 shape)' );
    ok( !_has_required_guard("# $guard\n"),
        'a commented guard credits nothing' );

    # The t/1152 twin and its neighbours (Nora, 19 Dec 2026): the
    # shared name alone credits nothing.
    my $call = q{skip 'no node' if !command_in_path('node');} . "\n";
    ok( _sees_windows_node(
            "use Developer::Dashboard::Platform qw(command_in_path);\n" . $call ),
        'imported shared command_in_path sees node.exe' );
    ok( _sees_windows_node(
            "use Developer::Dashboard::Platform qw(command_in_path_direct);\n"
              . q{my $n = command_in_path_direct('node');} ),
        'imported shared direct resolver sees node.exe' );
    ok( !_sees_windows_node(
            'sub command_in_path { my ($c)=@_; return -x File::Spec->catfile($_,$c) }' . "\n" . $call ),
        'a local exact-name command_in_path twin credits nothing' );
    ok( !_sees_windows_node($call),
        'bare command_in_path with no Platform import credits nothing' );
    ok( !_sees_windows_node(
            "use Developer::Dashboard::Platform qw(is_windows);\n" . $call ),
        'a Platform import without the resolver symbol credits nothing' );
    ok( !_sees_windows_node(
            "use Developer::Dashboard::Platform qw(command_in_path);\n"
              . "sub command_in_path { 0 }\n" . $call ),
        'a local sub shadowing the import credits nothing' );
    ok( !_sees_windows_node(q{my @candidates = qw(node node.exe);}),
        'an unexecuted node.exe name list credits no Windows leg' );
    my $ternary = q{my $name = $^O eq 'MSWin32' ? 'node.exe' : 'node';} . "\n";
    ok( _resolves_node($ternary),
        'census sees the platform-name ternary road' );
    ok( !_sees_windows_node($ternary),
        'the ternary alone, no search, credits no Windows leg' );
    ok( _sees_windows_node( $ternary
          . q{my $candidate = File::Spec->catfile( $dir, $name ); return $candidate if -f $candidate && -x $candidate;} ),
        'the whole platform-name search sees node.exe' );
}

# Source/Jenkins only: registered files are excluded from the
# release dist, so a shipped census reds exactness on CPAN.
{
    for my $f (qw(MANIFEST.SKIP dist.ini)) {
        my $t = _slurp_code( File::Spec->catfile( $ROOT, $f ) );
        like( $t, qr/1218-issue633-node-census/,
            "$f excludes the census itself from the distribution" );
    }
}

# --- Anti-cheat: the require checks refuse staged lies -----------
# Children run this file's own _require_failures against a PATH
# carrying only what the cell stages. POSIX staging; the checks
# themselves are platform code and run for real on every leg below.
SKIP: {
    skip 'staged PATH children are POSIX-shaped; the real checks run below on every leg', 8
      if $^O eq 'MSWin32';

    my $self = File::Spec->catfile( $Bin, '1218-issue633-node-census.t' );
    my $probe = sub {
        my (%opt) = @_;
        my $dir = tempdir( CLEANUP => 1 );
        for my $name ( keys %{ $opt{files} || {} } ) {
            my $p = File::Spec->catfile( $dir, $name );
            open my $fh, '>', $p or die "stage $name: $!";
            print {$fh} $opt{files}{$name};
            close $fh;
            chmod 0755, $p;
        }
        my $dir2;
        if ( $opt{files2} ) { $dir2 = tempdir( CLEANUP => 1 );
            for my $n ( keys %{ $opt{files2} } ) { my $q=File::Spec->catfile($dir2,$n);
                open my $g,'>',$q or die $!; print {$g} $opt{files2}{$n}; close $g; chmod 0755,$q } }
        chmod 0644, File::Spec->catfile($dir,'node') if $opt{nonexec};
        local $ENV{PATH} = $dir2 ? "$dir:$dir2" : $dir;
        local $ENV{DD_633_PROBE_ONLY} = 1;
        local $ENV{DD_REQUIRE_NODE}   = 1;
        local $ENV{DD_NODE_MAJOR}     = $opt{major} // 24;
        delete local $ENV{DD_NODE_MAJOR} if $opt{no_major};
        my $pid = open my $fh, '-|', $^X, $self;
        return '(no child)' if !$pid;
        my $out = '';
        my $done = eval { local $SIG{ALRM}=sub{die "bound\n"}; alarm 90;  # over 3x20 captures, verdict survives
            $out = do { local $/; <$fh> } // ''; alarm 0; 1 };
        kill 'KILL', $pid if !$done;
        close $fh;
        return $out . ' exit=' . ( $? >> 8 );
    };
    my $fake_node = "#!/bin/sh\n"
      . "if [ \"\$1\" = --version ]; then echo v24.1.0; exit 0; fi\n"
      . "echo not-javascript; exit 0\n";

    like( $probe->(), qr/no node is on the agent PATH.*exit=[1-9]/s,
        'a required leg with no node fails loud, never skips' );
    like( $probe->( files => { node => $fake_node } ),
        qr/does not run JavaScript.*exit=[1-9]/s,
        'a node that only prints a version is refused' );
    like( $probe->( files => { node => $fake_node }, major => 22 ),
        qr/not the pinned LTS major.*exit=[1-9]/s,
        'the wrong LTS major is refused' );
    like( $probe->( files => { node => $fake_node }, no_major => 1 ),
        qr/pinned LTS major is unnamed.*exit=[1-9]/s,
        'an unnamed pinned major is refused' );
    my $good_node = "#!/bin/sh\n"
      . "if [ \"\$1\" = --version ]; then echo v24.1.0; exit 0; fi\n"
      . "case \"\$2\" in *63399*) printf 63399;; *) printf 63342;; esac\n";
    my $good_timeout = "#!/bin/sh\nshift; exec \"\$@\"\n";
    like(
        $probe->( files => { node => $good_node, timeout => "#!/bin/sh\nexit 1\n" } ),
        qr/does not run a command.*exit=[1-9]/s,
        'a timeout that cannot run a command is refused, node good beside it'
    );
    like(
        $probe->( files => { node => $good_node, timeout => $good_timeout } ),
        qr/\AOK\n exit=0\z/,
        'a faithful good leg answers OK: the checks are not always-failing'
    );
    like(
        $probe->( files => { node => $good_node, timeout => $good_timeout },
            files2 => { node => $good_node }, nonexec => 1 ),
        qr/selected node at .* does not run JavaScript.*exit=[1-9]/s,
        'a non-executable selected node is refused though bare node is good'
    );
    like(
        $probe->( files => { node => $good_node, timeout => $good_timeout }, major => '24abc' ),
        qr/not a major number.*exit=[1-9]/s,
        'a malformed pinned major is refused, never numerified'
    );
}

# The bound itself, on every leg: a hanging tool reds fast.
{
    local $ENV{DD_633_CAPTURE_BOUND} = 2;
    my $t0 = time();
    is( _capture( $^X, '-e', 'sleep 60' ), undef,
        'a hanging tool is refused by the capture bound' );
    ok( time() - $t0 < 15, 'the bound held without alarm (' . ( time() - $t0 ) . 's)' );
    is( _capture( $^X, '-e', 'print q(dd633-ok)' ), 'dd633-ok',
        'a good tool still captures whole' );
}

# --- The leg itself -----------------------------------------------
if ( $ENV{DD_REQUIRE_NODE} ) {
    my @fail = _require_failures();
    is_deeply( \@fail, [],
        'this named leg has the capability for the register; zero Node skips is judged by Peter proof skip counts, threaded gap named' )
      or diag join( "\n", @fail );
    diag 'perl threads: '
      . ( $Config::Config{useithreads} ? 'yes' : 'NO - threaded cells still skip, gap must be named per proof' );
    diag 'node: ' . ( command_in_path_direct('node') // 'absent' ) . ' '
      . ( _capture( command_in_path_direct('node') // 'node', '--version' ) // '?' );
}
else {
    pass('DD_REQUIRE_NODE unset: census judged, no leg claimed');
}

done_testing();

__END__

=head1 NAME

t/1218-issue633-node-census.t - the suite node census and the named-leg gate

=head1 PURPOSE

Pin issue 633 in-repo: every test file that resolves a node binary
stands in one exact register, classified node, node+timeout, or
excluded under the node-only ruling (t/35 npm, t/1124 jsdom);
every judged file can see node.exe on a provisioned Windows x64
leg; the Jenkins routes gain no Node; and a leg that sets
DD_REQUIRE_NODE=1 with DD_NODE_MAJOR fails loud unless node is on
the agent PATH, runs JavaScript at the pinned LTS major, and its
timeout actually runs a command.

=head1 WHY IT EXISTS

Neither Jenkins route provisioned Node and DD_REQUIRE_NODE was set
nowhere, so hundreds of client cells could skip under a green
proof. Presence checks alone would keep lying: macOS has no GNU
timeout, Windows timeout.exe cannot run a driver, and three files
could not see node.exe at all.

=head1 WHEN TO USE

When adding a node driver to any test, changing a node detector,
provisioning a Jenkins leg, or moving the pinned LTS major.

=head1 HOW TO USE

prove -Ilib t/1218-issue633-node-census.t

On a named leg Peter sets DD_REQUIRE_NODE=1 and DD_NODE_MAJOR to
the pinned LTS major in the agent environment; this file then
judges the leg itself.

=head1 WHAT USES IT

The issue 633 TDD cycle. Provisioning, leg naming and proof skip
reporting are Peter's machinery outside the repo; threaded-perl
skips stay a named limit until 595.

=head1 EXAMPLES

A new test resolving node without a register entry reds the exact
census. A required leg with a version-printing fake node, the
wrong major, no timeout, or Windows timeout.exe fails loud with
the reason named.

=cut
