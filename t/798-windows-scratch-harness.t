use strict;
use warnings;
use utf8;
use FindBin;
use File::Spec;
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );
use Developer::Dashboard::PerlEnv;
use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::JSON qw(json_decode json_encode);
use Developer::Dashboard::PathRegistry;
use Encode qw(encode);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Test::More;
use Time::HiRes qw(sleep);
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::NativeCommand qw(run_shell_command);
# SCRATCH ONLY (798 Windows deciding harness): never lands in PR801 or
# master. The block below is t/05 lines 3736-4240 verbatim except the
# three CRLF-indifferent Capture::Tiny stops on the bounded road; the
# progress stop is verbatim Capture::Tiny so its Windows board bytes
# (CRLF shape) are exactly what real t/05 captures, bound is Jenkins
# FAIL-SAFE no-output kill, a hang there is a real block named never
# softened. See equivalence record.
my $UNDER_COVER = exists $INC{'Devel/Cover.pm'};
my $repo = getcwd();
my $COMMAND_TIMEOUT_SECONDS = 120;
local $ENV{HOME} = tempdir(CLEANUP => 1);
local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
my @built_perl_libs = grep { -d $_ } map { File::Spec->catdir( $repo, 'blib', $_ ) } qw(arch lib);
local $ENV{PERL5LIB} = join Developer::Dashboard::PerlEnv::path_separator(), grep { defined && $_ ne '' } ( @built_perl_libs, $ENV{PERL5LIB} || () );
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
my $perl = $^X;
chdir $ENV{HOME} or die "Unable to chdir to $ENV{HOME}: $!";
my $lib = File::Spec->catdir( $repo, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );
sub _sh_capture { my ($cmd,$o)=@_; $o={%{$o||{}},timeout=>$COMMAND_TIMEOUT_SECONDS}; my @r=run_shell_command($cmd,$o); diag "command timed out after $COMMAND_TIMEOUT_SECONDS seconds: $cmd" if $r[3]; return @r[0..2]; }
sub _bounded_stop_798 {
    my ($progress,@words)=@_;
    my %env; $env{DEVELOPER_DASHBOARD_PROGRESS}=1 if $progress;
    if (_coverage_requested()) { $env{PERL5OPT}=undef; $env{HARNESS_PERL_SWITCHES}=undef; }
    my $cmd = "$perl -I'$lib' '$dashboard' " . join ' ', @words;
    return _sh_capture($cmd,{env=>\%env});
}
my (undef,undef,$init_exit) = _sh_capture("$perl -I'$lib' '$dashboard' init");
is($init_exit,0,'wrapper: d2 init succeeds');
my $global_config_file = File::Spec->catfile( $ENV{HOME}, '.developer-dashboard', 'config', 'config.json' );
# t/05 seeded collectors (lines 220-238, manual vpn/docker.collector)
# plus web.workers=3. In t/05 workers is persisted by 'serve workers 3'
# (an earlier serve/stop this harness must not replay); the config
# content the 798 premise reads is the same. Path/file aliases t/05
# adds later name no collector and no web key.
my $seeded = json_encode({ collectors => [
  { name=>'vpn', code=>'return 0;', cwd=>'home', indicator=>{icon=>"\x{1F511}"} },
  { name=>'docker.collector', command=>'docker ps', cwd=>'home', indicator=>{icon=>"\x{1F433}"} },
], web => { workers => 3 } });
$seeded = encode('UTF-8',$seeded) if utf8::is_utf8($seeded);
open my $cfh,'>:raw',$global_config_file or die $!; print {$cfh} $seeded; close $cfh;
# Issue 798, Michael option 1: macOS has no census listing (619
# loud limit, ships named), so stopping a standing serve there
# warns exactly this one line and nothing else. A stop/restart
# with no standing serve has no roots and stays clean on every
# platform (json/progress/trust-first restarts below, each after
# a stop). Linux/Windows clean stderr is unchanged. Nothing is
# suppressed: a changed, extra or missing Mac line reds.
my $census_warning_798 = "d2 stop: no process listing could census the stopped serve's family, so family cleanup is incomplete - a worker no route named may still stand\n";
# Mac solo 1582 (798 loop-back): with no census, the listener route
# also names each worker on the stopped port unproven and left
# standing - product-correct loud lines, never suppressed. Their
# count is premised, not guessed: 'd2 serve workers 3' above
# persists web.workers=3 in the global config and nothing in this
# file changes it after; the premise cell below reds by name if
# that ever stops being true. Linux never showed them because its
# census proves the workers. Exact shape only: that many distinct
# non-master pids, the premised stopped port, then the census line
# once, and not one other byte.
my $workers_798 = do {
    open my $fh, '<:raw', $global_config_file or die "Unable to read $global_config_file: $!";
    my $cfg = json_decode( do { local $/; <$fh> } ); close $fh;
    $cfg->{web}{workers};
};
is( $workers_798, 3, 'configured web workers are the persisted 3 the Mac unproven-listener cells premise (798)' );
my $unproven_line_798 = sub {    # (line, port) -> pid or undef
    my ( $line, $port ) = @_;
    return $line =~ /^d2 stop: listener pid ([1-9]\d*) on port \Q$port\E is unproven; left standing\n$/ ? $1 + 0 : undef;
};
my $stop_stderr_ok_798 = sub {    # (stderr, port, master pid, os)
    my ( $stderr, $port, $master, $os ) = @_;
    return $stderr !~ /\S/ ? 1 : 0 if $os ne 'darwin';
    return 0 if substr( $stderr, -length $census_warning_798 ) ne $census_warning_798;
    my $head = substr( $stderr, 0, length($stderr) - length $census_warning_798 );
    my @lines = $head =~ /.*\n/g;
    return 0 if join( '', @lines ) ne $head || @lines != $workers_798;
    my %seen;
    for my $line (@lines) {
        my $pid = $unproven_line_798->( $line, $port );
        return 0 if !$pid || $pid == $master || $seen{$pid}++;
    }
    return 1;
};
my $assert_stop_stderr_798 = sub {
    my ( $stderr, $port, $master, $name ) = @_;
    ok( $stop_stderr_ok_798->( $stderr, $port, $master, $^O ), $name )
      or diag "stderr was: [$stderr]";
};
# Same class inside a noisier stderr (progress board, trust family):
# every listener line present must be the exact premised-port shape,
# distinct non-master pids, workers many on Mac and none elsewhere.
my $assert_unproven_798 = sub {
    my ( $stderr, $port, $master, $name ) = @_;
    # Unterminated tail included (798 hostile 5): a final listener
    # line with no newline is a line present, never dropped.
    my @lines = grep { /listener pid/ } $stderr =~ /.*\n|.+\z/g;
    my %seen; my $good = @lines == ( $^O eq 'darwin' ? $workers_798 : 0 );
    for my $line (@lines) {
        my $pid = $unproven_line_798->( $line, $port );
        $good = 0 if !$pid || $pid == $master || $seen{$pid}++;
    }
    ok( $good, $name ) or diag "stderr was: [$stderr]";
};
# On Mac the count judges the exact line, newline included. Elsewhere
# the claim is absence, so count the warning text itself: a spurious
# line on Windows arrives CRLF from text-mode STDERR and an exact-\n
# count would never see it (798 hostile read 2).
my $census_text_798 = $census_warning_798; chomp $census_text_798;
my $census_count_798 = sub {
    my $text = () = $_[0] =~ /\Q$census_text_798\E/g;
    return $text if $^O ne 'darwin';
    # Darwin exactness without blindness (798 hostile 5): an extra
    # CRLF or unterminated census line makes text exceed exact, and
    # -1 never equals an expected count.
    my $exact = () = $_[0] =~ /\Q$census_warning_798\E/g;
    return $text == $exact ? $exact : -1;
};

# Faye premise (798): an exact-warning cell needs a staged, asserted
# standing serve (recorded web state for its port, pid running, port
# accepting), never leftovers from earlier checks; a clean cell needs
# the prior serve observably gone (pid not running, port refusing).
my $port_accepting_798 = sub {
    my $probe = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $_[0], Proto => 'tcp', Timeout => 1 );
    return 0 if !$probe; close $probe; return 1;
};
my $standing_pid_798 = sub {
    my ($port) = @_;
    my $files = Developer::Dashboard::FileRegistry->new(
        paths => Developer::Dashboard::PathRegistry->new_from_all_folders );
    my $base = dirname( dirname( $files->web_state ) );
    opendir my $dh, $base or return undef;
    my @dirs = grep { $_ ne '.' && $_ ne '..' } readdir $dh; closedir $dh;
    # Every match, never first in readdir order (798 loop-back 2): a
    # stale retained record whose ephemeral port was reused must not
    # shadow the live serve, and a stale pid reused by an unrelated
    # running process must not pass for it either - running first,
    # then the record written last, which is the serve just started.
    # Non-hash, pidless and malformed records name nobody.
    my @matches;
    for my $dir (@dirs) {
        my $candidate = File::Spec->catfile( $base, $dir, 'web.json' );
        open my $fh, '<:raw', $candidate or next;
        my $decoded = eval { json_decode( do { local $/; <$fh> } ) }; close $fh;
        next if ref $decoded ne 'HASH' || !defined $decoded->{port}
          || $decoded->{port} !~ /^\d+$/ || $decoded->{port} != $port
          || !defined $decoded->{pid} || $decoded->{pid} !~ /^[1-9]\d*$/;
        push @matches, { pid => $decoded->{pid} + 0,
            running => Developer::Dashboard::GoRoutine::process_running( $decoded->{pid} ) ? 1 : 0,
            mtime => ( Time::HiRes::stat($candidate) )[9] || 0 };
    }
    @matches = sort { $b->{running} <=> $a->{running} || $b->{mtime} <=> $a->{mtime} } @matches;
    return @matches ? $matches[0]{pid} : undef;
};
my $assert_standing_798 = sub {
    my ( $port, $name ) = @_; my $pid; my $deadline = time + 30;
    while ( time < $deadline ) {
        $pid = $standing_pid_798->($port);
        last if $pid && Developer::Dashboard::GoRoutine::process_running($pid) && $port_accepting_798->($port);
        sleep 1;
    }
    ok( $pid && Developer::Dashboard::GoRoutine::process_running($pid) && $port_accepting_798->($port), $name );
    return $pid;
};
my $assert_gone_798 = sub {
    my ( $pid, $port, $name ) = @_; my $deadline = time + 30;
    while ( $pid && ( Developer::Dashboard::GoRoutine::process_running($pid) || $port_accepting_798->($port) ) && time < $deadline ) { sleep 1 }
    ok( $pid && !Developer::Dashboard::GoRoutine::process_running($pid) && !$port_accepting_798->($port), $name );
};

my $plain_repo = File::Spec->catdir( $ENV{HOME}, 'projects', 'plain-restart-project' );
make_path( File::Spec->catdir( $plain_repo, '.git' ) );
my $plain_restart_port = _find_free_port();

# A restart spawns the runtime server, which must not inherit the
# coverage switches: the server would run under Devel::Cover and write
# its cover database into the served directory. The switches are
# cleared only when coverage was requested, matching the original
# capture blocks.
my %restart_env;
if ( _coverage_requested() ) {
    %restart_env = ( PERL5OPT => undef, HARNESS_PERL_SWITCHES => undef );
}
# Stage the standing serve the plain restart stops (798). Whatever
# earlier checks left is unpremised; see the unjudged-stderr note below.
my $stage_port_798 = _find_free_port();
my ( undef, $stage_stderr_798, $stage_exit_798 ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart --host 127.0.0.1 --port $stage_port_798",
    { env => \%restart_env },
);
is( $stage_exit_798, 0, 'staging restart succeeds before the plain restart check (798)' );
# Its stderr is deliberately unjudged: whatever earlier checks left
# is unpremised and may carry its own named stop warnings (798 hostile
# read). The premised exact cells follow.
my $stage_pid_798 = $assert_standing_798->( $stage_port_798, 'a recorded serve is standing, pid running and port accepting, before the plain restart (798)' );
my ( $plain_restart_stdout, $plain_restart_stderr, $plain_restart_exit ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart --host 127.0.0.1 --port $plain_restart_port",
    { env => \%restart_env },
);
is( $plain_restart_exit, 0, 'd2 restart succeeds from a repo without a project-local dashboard root' );
$assert_stop_stderr_798->( $plain_restart_stderr, $stage_port_798, $stage_pid_798, 'd2 restart stderr is exactly the premised Mac unproven workers plus census warning, clean elsewhere (798)' );
like( $plain_restart_stdout, qr/Component\s+Target\s+Status/, 'd2 restart prints a table summary by default' );
like( $plain_restart_stdout, qr/\bweb\b/, 'd2 restart table summary includes the web row' );
ok( !-d File::Spec->catdir( $plain_repo, '.developer-dashboard' ), 'd2 restart does not create a project-local .developer-dashboard tree in repos that have not opted in' );
my $plain_pid_798 = $assert_standing_798->( $plain_restart_port, 'the plain serve is standing before its stop (798)' );
my ( $plain_stop_stdout, $plain_stop_stderr, $plain_stop_exit ) = _bounded_stop_798( 0, 'stop' );
is( $plain_stop_exit, 0, 'd2 stop succeeds after the plain-repo restart check' );
$assert_stop_stderr_798->( $plain_stop_stderr, $plain_restart_port, $plain_pid_798, 'd2 stop stderr is exactly the premised Mac unproven workers plus census warning, clean elsewhere (798)' );
like( $plain_stop_stdout, qr/Component\s+Target\s+Status/, 'd2 stop prints a table summary by default' );
like( $plain_stop_stdout, qr/\bweb\b/, 'd2 stop table summary includes the web row' );

$assert_gone_798->( $plain_pid_798, $plain_restart_port, 'the plain serve is gone, pid and port, before the clean json restart (798)' );
my $json_restart_port = _find_free_port();
my ( $json_restart_stdout, $json_restart_stderr, $json_restart_exit ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart -o json --host 127.0.0.1 --port $json_restart_port",
    { env => \%restart_env },
);
is( $json_restart_exit, 0, 'd2 restart -o json succeeds from a repo without a project-local dashboard root' );
# No standing serve (plain stop above), so no roots and no warning on Mac either (798).
unlike( $json_restart_stderr, qr/\S/, 'd2 restart -o json keeps stderr clean in a repo without a project-local dashboard root' );
like( $json_restart_stdout, qr/"web_pid"\s*:/, 'd2 restart -o json prints the legacy machine-readable payload' );
my $json_pid_798 = $assert_standing_798->( $json_restart_port, 'the json serve is standing before its stop (798)' );
my ( $json_stop_stdout, $json_stop_stderr, $json_stop_exit ) = _bounded_stop_798( 0, 'stop', '-o', 'json' );
is( $json_stop_exit, 0, 'd2 stop -o json succeeds after the json restart check' );
$assert_stop_stderr_798->( $json_stop_stderr, $json_restart_port, $json_pid_798, 'd2 stop -o json stderr is exactly the premised Mac unproven workers plus census warning, clean elsewhere (798)' );
like( $json_stop_stdout, qr/"collectors"\s*:/, 'd2 stop -o json prints the legacy machine-readable payload' );

$assert_gone_798->( $json_pid_798, $json_restart_port, 'the json serve is gone, pid and port, before the clean progress restart (798)' );
# Board labels premised, never any name in a charset (798 loop-back
# 11): stop rows can only be loops with a pidfile standing before the
# command (running_loops reads exactly those; a loop dying in between
# only shrinks the board, subset stays true), start rows only the
# non-manual configured collectors - builtin, layered and skill alike
# through Config itself - with disabled named, since a disabled start
# row legitimately never leaves pending. Plain repo has no local root
# (asserted above), so this cwd resolves the same layers both commands do.
my $board_names_798 = sub {
    my $paths = Developer::Dashboard::PathRegistry->new_from_all_folders;
    require Developer::Dashboard::Config;
    my ( %stop, %start );
    # Every hashed state root, not this process's cached one: the
    # restart runs from the plain repo and its loops land under that
    # root, which a HOME-cwd registry never sees (shown live: a healthy
    # housekeeper stop board red against an empty premise).
    my $base = dirname( dirname( Developer::Dashboard::FileRegistry->new( paths => $paths )->web_state ) );
    my @roots = ( $paths->collectors_root );
    if ( opendir my $dh, $base ) {
        push @roots, map { File::Spec->catdir( $base, $_, 'collectors' ) } grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
    }
    for my $root (@roots) {
        next if !opendir my $dh, $root;
        for my $entry ( readdir $dh ) { $stop{$1} = 1 if $entry =~ /^(.+)\.pid$/ }
        closedir $dh;
    }
    for my $job ( @{ Developer::Dashboard::Config->for_paths($paths)->collectors } ) {
        next if ref($job) ne 'HASH';
        my $schedule = $job->{schedule} || ( $job->{cron} ? 'cron' : $job->{interval} ? 'interval' : 'manual' );
        next if $schedule eq 'manual';
        $start{ $job->{name} || '(unnamed)' } = $job->{disable} ? 1 : 0;
    }
    return { stop => \%stop, start => \%start };
};
my $restart_names_798 = $board_names_798->();
my $progress_restart_port = _find_free_port();
my ( $progress_restart_stdout, $progress_restart_stderr, $progress_restart_exit ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart --host 127.0.0.1 --port $progress_restart_port",
    { env => { DEVELOPER_DASHBOARD_PROGRESS => 1, %restart_env } },
);
is( $progress_restart_exit, 0, 'd2 restart still succeeds when forced terminal progress output is enabled' );
like( $progress_restart_stderr, qr/d2 restart progress/, 'd2 restart progress output prints the task-board title when enabled' );
like( $progress_restart_stderr, qr/\[ \] Stop dashboard web service/, 'd2 restart progress output prints the full task list before work begins' );
like( $progress_restart_stderr, qr/-> Start dashboard web service|\[OK\] Start dashboard web service/, 'd2 restart progress output updates the web start task while work runs' );
my $progress_pid_798 = $assert_standing_798->( $progress_restart_port, 'the progress serve is standing before its stop (798)' );
my $stop_names_798 = $board_names_798->();
my ( $progress_stop_stdout, $progress_stop_stderr, $progress_stop_exit ) = capture {
    local $ENV{DEVELOPER_DASHBOARD_PROGRESS} = 1;
    local $ENV{PERL5OPT} if _coverage_requested();
    local $ENV{HARNESS_PERL_SWITCHES} if _coverage_requested();
    system $perl, '-I' . $lib, $dashboard, 'stop';
    return $? >> 8;
};
is( $progress_stop_exit, 0, 'd2 stop still succeeds when forced terminal progress output is enabled' );
is( $census_count_798->($progress_restart_stderr), 0, 'progress restart with no standing serve carries no census warning (798)' );
# The board is noise an exact cell cannot judge, so absence is counted
# by substring over the warning seats this restart process can reach,
# enumerated whole (798 loop-back 8), stop AND start phase:
# RuntimeManager every prefix (d2 stop:, d2 collector supervisor:,
# d2 web end:, d2: pid/termination from _pkill_perl, Dashboard ajax
# spawn record, Dashboard websocket companion - a companion failure
# exits 0 with the port standing, Dashboard web staging cleanup,
# Unable to remove), CollectorRunner (d2 stop: only), CommandRunner
# (d2 command:), PathRegistry (Warning: folder/file could not be
# locked), IndicatorStore watcher disabled, Platform Unable to
# restore, TempSteward native watch. Daemon-only seats (saved ajax,
# websocket serving, menu, skills, web app) write to logs, never this
# CLI stderr. No board title, label or detail legitimately contains
# any of these (titles 'd2 restart progress', labels 'Stop/Start
# dashboard web service', 'Start/Stop collector <name>'). CRLF,
# unterminated or mid-line after ANSI, any hiding in the board reds.
my $restart_warning_798 = qr/d2 (?:stop|command|collector supervisor|web end):|d2: (?:pid|termination)|Dashboard (?:ajax spawn record|websocket companion|web staging cleanup)|Unable to (?:remove|restore) |Warning: (?:folder|file) could not be locked|IndicatorStore optional filesystem watcher disabled|TempSteward native watch gave no verdict/;
is( scalar( () = $progress_restart_stderr =~ /$restart_warning_798/g ), 0, 'progress restart with no standing serve carries no stop or start warning of any enumerated class in its board (798)' );
is( $census_count_798->($progress_stop_stderr), $^O eq 'darwin' ? 1 : 0, 'progress stop carries the exact Mac census warning once, none elsewhere (798)' );
$assert_unproven_798->( $progress_stop_stderr, $progress_restart_port, $progress_pid_798, 'progress stop listener lines are exactly the premised Mac workers, none elsewhere (798)' );
# Whole warning accounting in the stop board (798 hostile 5): the
# census line plus premised workers are the only warnings any
# enumerated class may contribute on Mac, none elsewhere - an extra
# family/companion/IO warning hiding in board noise reds.
is( scalar( () = $progress_stop_stderr =~ /$restart_warning_798/g ), $^O eq 'darwin' ? 1 + $workers_798 : 0, 'progress stop board carries no warning beyond the premised Mac census and workers (798)' );
# Whole-stderr accounting, not known warnings only (798 CodeRabbit
# loop-back 10): an unknown line - a Perl uninitialized-value warning,
# say - matched no alternation above and hid in board noise with every
# count unchanged. The captured board shape is exact on evidence, so
# nothing needs tolerating: capture is never a tty, so Progress runs
# non-dynamic and uncoloured (no ANSI, no redraw, no trailing blank);
# lifecycle events carry no detail lines and add no tasks, so every
# render is the title plus the same fixed label sequence, first all
# pending, statuses only advancing pending -> running -> done (a
# failed row in a successful run reds, never passes). Labels are the
# two web services or Stop/Start collector <name> in the name charset
# collectors use. Render count and collector rows are NOT fixed - they
# follow the loops actually standing - so no timing, count or order
# beyond that structure is judged. The only non-board lines allowed
# are the premised Mac stop warnings themselves, exact; remaining
# stderr must be boards and not one other byte. Windows text-mode
# STDERR may end board lines CRLF; elsewhere LF only.
my $board_stderr_ok_798 = sub {    # (stderr, title, port, master, expect warnings, os, premised names)
    my ( $stderr, $title, $port, $master, $expect, $os, $names ) = @_;
    my @lines = $stderr =~ /.*\n/g;
    return 0 if !@lines || join( '', @lines ) ne $stderr;
    my ( @boards, @warnings, @warning_at );
    for my $line (@lines) {
        if ( $expect && ( $line eq $census_warning_798 || defined $unproven_line_798->( $line, $port ) ) ) {
            # Placement (798 loop-back 11): the initial board renders
            # before any stop work and the warnings fire during
            # stop_web, before its done render - never before the
            # first board, never inside a render, never after the last.
            return 0 if !@boards;
            push @warnings, $line;
            push @warning_at, [ scalar @boards, scalar @{ $boards[-1] } ];
            next;
        }
        my $text = $line; $text =~ s/\n\z//;
        $text =~ s/\r\z// if $os eq 'MSWin32';
        if ( $text eq $title ) { push @boards, []; next }
        return 0 if !@boards;
        return 0 if $text !~ m{^(\[ \]|->|\[OK\]) (Stop dashboard web service|Start dashboard web service|(?:Stop|Start) collector (?:[A-Za-z0-9._-]+|\(unnamed\)))$};
        push @{ $boards[-1] }, [ $1, $2 ];
    }
    if ($expect) {
        return 0 if @warnings != $workers_798 + 1 || $warnings[-1] ne $census_warning_798;
        my %seen;
        for my $line ( @warnings[ 0 .. $#warnings - 1 ] ) {
            my $pid = $unproven_line_798->( $line, $port );
            return 0 if !$pid || $pid == $master || $seen{$pid}++;
        }
    }
    return 0 if @boards < 2 || grep { !@{$_} } @boards;
    my @labels = map { $_->[1] } @{ $boards[0] };
    return 0 if $labels[0] ne 'Stop dashboard web service';
    return 0 if $title eq 'd2 restart progress' && $labels[-1] ne 'Start dashboard web service';
    return 0 if $title eq 'd2 stop progress' && grep { /^Start / } @labels;
    my %rank = ( '[ ]' => 0, '->' => 1, '[OK]' => 2 );
    my @standing = (0) x @labels;
    for my $board (@boards) {
        return 0 if join( "\0", map { $_->[1] } @{$board} ) ne join( "\0", @labels );
        for my $i ( 0 .. $#labels ) {
            return 0 if $rank{ $board->[$i][0] } < $standing[$i];
            $standing[$i] = $rank{ $board->[$i][0] };
        }
    }
    return 0 if grep { $_->[0] ne '[ ]' } @{ $boards[0] };
    # No duplicate label, product order only (stop web, stop collectors,
    # start collectors, start web), every collector premised by name,
    # and every row finished in the final board - a disabled start row
    # alone stays pending, exactly as the product leaves it (798
    # loop-back 11). A consistent extra row reds here.
    my %label_seen;
    return 0 if grep { $label_seen{$_}++ } @labels;
    my $phase = 0;
    for my $i ( 0 .. $#labels ) {
        my $label = $labels[$i];
        my $row_phase =
            $label eq 'Stop dashboard web service'  ? 0
          : $label =~ /^Stop collector /             ? 1
          : $label =~ /^Start collector /            ? 2
          :                                            3;
        return 0 if $row_phase < $phase;
        $phase = $row_phase;
        my $want = '[OK]';
        if ( $label =~ /^Stop collector (.+)$/ ) { return 0 if !$names->{stop}{$1} }
        elsif ( $label =~ /^Start collector (.+)$/ ) {
            return 0 if !exists $names->{start}{$1};
            $want = '[ ]' if $names->{start}{$1};
        }
        return 0 if $boards[-1][$i][0] ne $want;
    }
    return 0 if grep { $_->[0] >= @boards || $_->[1] != @labels } @warning_at;
    return 1;
};
ok( $board_stderr_ok_798->( $progress_restart_stderr, 'd2 restart progress', $progress_restart_port, $progress_pid_798, 0, $^O, $restart_names_798 ),
    'progress restart stderr is permitted boards only, no other byte (798)' )
  or diag "stderr was: [$progress_restart_stderr]";
ok( $board_stderr_ok_798->( $progress_stop_stderr, 'd2 stop progress', $progress_restart_port, $progress_pid_798, $^O eq 'darwin' ? 1 : 0, $^O, $stop_names_798 ),
    'progress stop stderr is permitted boards plus the premised Mac warnings only, no other byte (798)' )
  or diag "stderr was: [$progress_stop_stderr]";
like( $progress_stop_stderr, qr/d2 stop progress/, 'd2 stop progress output prints the task-board title when enabled' );
like( $progress_stop_stderr, qr/\[OK\] Stop dashboard web service/, 'd2 stop progress output marks the web shutdown task complete' );

# R445: a restart must not kill a process that is not a d2 web
# server just because the recorded web state names its pid (the
# R441 root cause: the stop phase signals the recorded pid with no
# identity check, so a recycled pid makes it kill an unrelated
# process - or the restart's own tree). Seed the state with a
# bystander's pid, as the R441 reproduction did on the Windows
# ARM64 sandbox: the bystander must survive, and the restart must
# still complete and print its table.
$assert_gone_798->( $progress_pid_798, $progress_restart_port, 'the progress serve is gone, pid and port, before the clean trust-first restart (798)' );
my $trust_port_first = _find_free_port();
my ( $trust_first_stdout, $trust_first_stderr, $trust_first_exit ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart --host 127.0.0.1 --port $trust_port_first",
    { env => \%restart_env },
);
is( $trust_first_exit, 0, 'd2 restart succeeds before the recorded-pid trust seed' );
unlike( $trust_first_stderr, qr/\S/, 'trust-first restart with no standing serve is clean on every platform (798)' );
my $trust_files = Developer::Dashboard::FileRegistry->new(
    paths => Developer::Dashboard::PathRegistry->new_from_all_folders
);
# The restart subprocess resolves its runtime layer from its own
# working directory, which need not match the layer this test
# process resolves, so find the state file the restart actually
# wrote by its content: the one recorded for the first trust port.
my $trust_state_base = dirname( dirname( $trust_files->web_state ) );
my ( $trust_state_file, $trust_state );
opendir my $trust_base_dh, $trust_state_base or die "Unable to open $trust_state_base: $!";
my @trust_state_dirs = grep { $_ ne '.' && $_ ne '..' } readdir $trust_base_dh;
closedir $trust_base_dh;
for my $trust_dir (@trust_state_dirs) {
    my $candidate = File::Spec->catfile( $trust_state_base, $trust_dir, 'web.json' );
    open my $candidate_fh, '<:raw', $candidate or next;
    my $decoded = eval { json_decode( do { local $/; <$candidate_fh> } ) };
    close $candidate_fh;
    next if !$decoded || !defined $decoded->{port} || $decoded->{port} != $trust_port_first;
    ( $trust_state_file, $trust_state ) = ( $candidate, $decoded );
    last;
}
BAIL_OUT("Unable to locate the web state written for port $trust_port_first under $trust_state_base")
  if !$trust_state_file;
my $trust_real_pid = $trust_state->{pid};
ok( $trust_real_pid && Developer::Dashboard::GoRoutine::process_running($trust_real_pid),
    'the genuine web server is running before the recorded-pid trust seed' );
# Issue 479: TERM, not KILL, and the port itself is the proof
# the server is gone. KILL to the recorded master alone left
# its Starman workers serving the recorded and realtime ports:
# a worker title carries no own runtime marker (the title
# write wipes the environ it stood in) and no recorded token
# names it, so the identity gate rightly leaves that listener
# unproven and standing, retains the record, and the restart
# below truthfully refuses a second serve beside it (exit 9,
# proved live at 4a1d70c256). That survivor is not this
# check's subject: R445 is a recycled pid over a server that
# is gone. TERM ends the master with its workers (on Windows
# terminate_process ends the one serve process either way),
# the state copy read above is what the bystander is seeded
# into, and the recorded port refusing connections is what
# makes "gone" a fact rather than the master's pid alone.
ok( Developer::Dashboard::GoRoutine::terminate_process( $trust_real_pid, 'TERM' ),
    'the genuine web server is killed out from under its recorded state' );
my $trust_port_accepting = sub {
    my $probe = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1',
        PeerPort => $trust_port_first,
        Proto    => 'tcp',
        Timeout  => 1,
    );
    return 0 if !$probe;
    close $probe;
    return 1;
};
my $trust_deadline = time + 30;
while (
    ( Developer::Dashboard::GoRoutine::process_running($trust_real_pid) || $trust_port_accepting->() )
    && time < $trust_deadline )
{
    sleep 1;
}
ok( !Developer::Dashboard::GoRoutine::process_running($trust_real_pid) && !$trust_port_accepting->(),
    'the genuine web server is gone, master and recorded port, its recorded state held by this check' );
my $trust_bystander = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'sleep 600' ],
    {},
);
ok( Developer::Dashboard::GoRoutine::process_running($trust_bystander)
      && !Developer::Dashboard::GoRoutine::process_exited($trust_bystander),
    'the bystander process is running before its pid is seeded into the web state' );
$trust_state->{pid} = $trust_bystander;
open my $trust_seed_fh, '>:raw', $trust_state_file or die "Unable to seed $trust_state_file: $!";
print {$trust_seed_fh} json_encode($trust_state);
close $trust_seed_fh or die "Unable to close $trust_state_file: $!";
my $trust_pid_file = File::Spec->catfile( dirname($trust_state_file), 'web.pid' );
open my $trust_pid_fh, '>:raw', $trust_pid_file or die "Unable to seed $trust_pid_file: $!";
print {$trust_pid_fh} "$trust_bystander\n";
close $trust_pid_fh or die "Unable to close $trust_pid_file: $!";
my $trust_port_second = _find_free_port();
my ( $trust_restart_stdout, $trust_restart_stderr, $trust_restart_exit ) = _sh_capture(
    "cd '$plain_repo' && $perl -I'$repo/lib' '$repo/bin/d2' restart --host 127.0.0.1 --port $trust_port_second",
    { env => \%restart_env },
);
diag "recorded-pid trust restart stderr: $trust_restart_stderr" if $trust_restart_exit != 0;
is( $trust_restart_exit, 0, 'd2 restart still succeeds when the recorded web pid names a bystander process' );
like( $trust_restart_stdout, qr/Component\s+Target\s+Status/, 'd2 restart prints a table summary when the recorded web pid names a bystander process' );
like( $trust_restart_stdout, qr/\bweb\b/, 'd2 restart table summary includes the web row when the recorded web pid names a bystander process' );
# process_exited, not process_running: process_running reports
# existence, and a killed child of this test process still exists
# as an unreaped zombie, so only the completion state separates a
# killed bystander from a live one.
ok( !Developer::Dashboard::GoRoutine::process_exited($trust_bystander),
    'd2 restart does not kill the bystander process named by the recorded web pid' );
my $trust_pid_798 = $assert_standing_798->( $trust_port_second, 'the trust serve is standing before its stop (798)' );
my ( $trust_stop_stdout, $trust_stop_stderr, $trust_stop_exit ) = _bounded_stop_798( 0, 'stop' );
is( $trust_stop_exit, 0, 'd2 stop succeeds after the recorded-pid trust restart check' );
# Not an exact cell (798 hostile read, shown live on Linux): the seeded
# trust family can carry named unproven-pid stop warnings of its own,
# so only the census warning itself is judged here, once on Mac and
# never elsewhere. Plain, json and progress stops are the exact cells.
is( $census_count_798->($trust_stop_stderr), $^O eq 'darwin' ? 1 : 0, 'trust stop carries the exact Mac census warning once, none elsewhere (798)' );
$assert_unproven_798->( $trust_stop_stderr, $trust_port_second, $trust_pid_798, 'trust stop listener lines are exactly the premised Mac workers, none elsewhere (798)' );
if ( Developer::Dashboard::GoRoutine::process_running($trust_bystander) ) {
    Developer::Dashboard::GoRoutine::terminate_process( $trust_bystander, 'KILL' );
    Developer::Dashboard::GoRoutine::wait_process($trust_bystander);
}

done_testing();
sub _find_free_port {
    my $socket = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        Listen    => 1,
        ReuseAddr => 1,
    ) or die "Unable to reserve a free local TCP port: $!";
    my $port = $socket->sockport();
    close $socket or die "Unable to release reserved local TCP port $port: $!";
    return $port;
}

sub _coverage_requested {
    return 1 if $UNDER_COVER;
    my $perl5opt = join ' ', grep { defined $_ && $_ ne '' } ( $ENV{PERL5OPT}, $ENV{HARNESS_PERL_SWITCHES} );
    return $perl5opt =~ /Devel::Cover/ ? 1 : 0;
}
