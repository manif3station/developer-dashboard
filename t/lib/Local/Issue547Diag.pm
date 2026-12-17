package Local::Issue547Diag;

use strict;
use warnings;

# Issue 547 diagnostic instrumentation, diagnostic branch only.
#
# The Windows leg of t/1174 passes every cell, completes its
# inline stops, prints its plan, and then never exits (proofs
# 1014, 1017, 1019). This module arms an external watcher
# process, writes timestamped markers to a flushed log file
# the watcher echoes into the console, and probes the engine
# join between markers. It masks nothing: no _exit road, no
# swallowed hang. The watcher bounds the run and captures
# thread and process evidence before it ends anything.

use Config ();
use File::Spec;
use Time::HiRes ();

my $LOG;
my $ARMED = 0;

sub _now {
    my $t = Time::HiRes::time();
    my @g = gmtime( int $t );
    return sprintf '%04d-%02d-%02dT%02d:%02d:%02d.%03dZ',
      $g[5] + 1900, $g[4] + 1, $g[3], $g[2], $g[1], $g[0],
      int( ( $t - int $t ) * 1000 );
}

sub marker {
    my ($text) = @_;
    return if !$LOG;
    if ( open my $fh, '>>', $LOG ) {
        print {$fh} _now() . " pid=$$ $text\n";
        close $fh;
    }
    return;
}

# Registered when this module loads, before Test::More and the
# product: END blocks run in reverse registration order, so
# this one runs after the GoRoutine shutdown drain and after
# Test::More. If END-LAST prints and the process still stands,
# the hang is in global destruction or atexit cleanup.
END { marker('END-LAST early-registered, drain and Test::More already run') }

sub arm {
    return if $ARMED;
    $ARMED = 1;
    $LOG = File::Spec->catfile( File::Spec->tmpdir,
        "issue547-diag-$$.log" );
    unlink $LOG;
    marker( 'ARM log=' . $LOG
          . " perl=$^V arch=$Config::Config{archname}"
          . " ithreads=" . ( $Config::Config{useithreads} // 'no' )
          . " os=$^O" );

    my $watcher = $INC{'Local/Issue547Diag.pm'} // '';
    $watcher =~ s{Issue547Diag\.pm\z}{issue547-diag-watcher.pl};
    my $watcher_pid;
    if ( $^O eq 'MSWin32' ) {

        # system with a leading 1 is the Windows asynchronous
        # spawn: a real separate process, never a cloned
        # interpreter, inheriting the console handles on
        # purpose so its evidence lands in the proof console.
        $watcher_pid = system( 1, $^X, $watcher, $$, $LOG );
    }
    else {
        # Degraded local road only, for syntax and marker
        # verification off Windows.
        system( $^X . ' ' . _q($watcher) . " $$ " . _q($LOG) . ' &' );
    }
    marker( 'WATCHER-SPAWNED pid=' . ( $watcher_pid // 'unknown' ) );
    return;
}

sub _q {
    my ($s) = @_;
    $s =~ s/'/'\\''/g;
    return "'$s'";
}

sub versions {
    my $ssl = eval { $IO::Socket::SSL::VERSION } // 'not-loaded';
    my $leay = eval { $Net::SSLeay::VERSION } // 'not-loaded';
    my $openssl = eval { Net::SSLeay::SSLeay_version(0) } // 'unknown';
    marker("VERSIONS IO::Socket::SSL=$ssl Net::SSLeay=$leay openssl=$openssl");
    return;
}

# The decisive probe. Called after the inline stops, before
# done_testing. _eng_active counts routines whose callback has
# not finished; _eng_running counts unjoined threads;
# _eng_join_all waits INFINITE on every unjoined engine thread
# (the context sweeper is a separate thread, not in the
# registry, so it is not waited on). A hang between JOIN-BEGIN
# and JOIN-END proves a worker thread never exited, wedged in
# its callback or its interpreter teardown. A clean return
# acquits the workers outright.
sub join_probe {
    versions();

    # Registered now, most recently, so it runs first at exit,
    # before the GoRoutine drain.
    eval q{END { Local::Issue547Diag::marker('END-FIRST late-registered, drain not yet run') } 1}
      or marker("END-FIRST registration failed: $@");

    my $active  = eval { Developer::Dashboard::GoRoutine::_eng_active() };
    my $running = eval { Developer::Dashboard::GoRoutine::_eng_running() };
    marker( 'ENGINE active=' . ( $active // 'unknown' )
          . ' unjoined=' . ( $running // 'unknown' ) );
    marker('JOIN-BEGIN _eng_join_all');
    my $joined = eval { Developer::Dashboard::GoRoutine::_eng_join_all() };
    my $err = $@;
    marker( 'JOIN-END joined=' . ( $joined // 'undef' )
          . ( $err ? " error=$err" : '' ) );
    my $after_a = eval { Developer::Dashboard::GoRoutine::_eng_active() };
    my $after_r = eval { Developer::Dashboard::GoRoutine::_eng_running() };
    marker( 'ENGINE-AFTER active=' . ( $after_a // 'unknown' )
          . ' unjoined=' . ( $after_r // 'unknown' ) );
    return;
}

sub main_done {
    marker('MAIN-DONE done_testing returned, exit roads next');
    return;
}

1;

__END__

=head1 NAME

Local::Issue547Diag - exit-hang diagnostic markers and engine join probe for issue 547

=head1 PURPOSE

Arm the external watcher, write flushed timestamped markers,
and probe the GoRoutine engine join between markers so one
Windows run names why the issue 547 pin process never exits.

=head1 WHY IT EXISTS

Proofs 1014, 1017 and 1019 passed every Windows cell and then
hung after the plan. Two teardown fixes did not clear it, and
the remaining suspects want different fixes.

=head1 WHEN TO USE

Only on the diagnostic branch, only in the diagnostic copy of
the pin file, for the one approved Windows diagnostic run.

=head1 HOW TO USE

Loaded first by the diagnostic test, armed at once, with the
join probe called after the inline stops and the main-done
marker after done_testing.

=head1 WHAT USES IT

The diagnostic copy of the issue 547 pin file and its watcher.

=head1 EXAMPLES

A hang between JOIN-BEGIN and JOIN-END proves a worker thread
never exited; END-LAST printed with the process standing puts
the hang in global destruction or atexit cleanup; the test pid
gone with a steward standing proves the pipe road.

=cut
