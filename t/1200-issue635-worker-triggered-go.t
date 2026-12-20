use strict;
use warnings;
use Test::More;
use Config ();
use File::Temp qw(tempdir);
use File::Spec;
use Time::HiRes qw(time sleep);

use Developer::Dashboard::GoRoutine qw(go wait_all channel context);

# Issue 635: a triggered go() inside a plain-go worker keeps its
# Perl record in the cloned interpreter but registers its C trigger
# process-globally, under an ID main can mint again. Main then
# dispatches its own different routine at the worker's deadline,
# the worker callback never runs, and nothing says so. The same
# clone makes a worker handle kill() cancel main's real C trigger
# (the record it finishes is the clone; the cancel is global), and
# a worker timeout() a silent no-op on a cloned record.
#
# Ruled contract (Ryan, 18 Dec 2026): in a worker, every triggered
# form of go() dies catchably naming the restriction, before IO
# validation and before any ID, record or C registration;
# worker kill() and timeout() die catchably too. Error wording is pinned
# loose (it must name the worker and the restricted thing, not an
# exact sentence). Main and plain forms are unchanged.
#
# Worker context(cancel) is IN, not refused, and pinned as a
# baseline. It is not the kill() defect: context state lives by
# name in the locked C registry (eng_ctx_cancel under
# eng_ctx_mutex, first cancel wins), no cloned Perl record and no
# ID main can mint again, and the POD contracts cancel as safe
# from several routines at once. Cooperative cancellation from a
# worker is the designed feature; a guard that refuses context()
# whole in a worker would break it and reds here.
#
# Worker context(after) is IN too (Ryan's ruling, 18 Dec 2026,
# reversing the first cut). The watcher is a plain _eng_go routine
# standing on named channels in the same locked registry: no
# triggered ID, no cloned record, nothing in main's scheduler,
# and on master a worker watcher fired on cancel. Refusing it was
# over-refusal, API discipline dressed as safety. It is pinned by
# effect and identity, not by absence of a die: the worker
# callback must fire on the cancel reading that cancel's own
# cause from the registry, and the stop sub returned to the
# worker must win over a later, proven-delivered cancel. These
# cells green on master and red under a guard that refuses the
# watcher; they are the over-refusal net, named as such.
#
# Timing is scaled down from the ticket's after=8 in a 2-3s window
# where discrimination is proven: the collision cell puts the
# worker deadline at 0.4s and main's at 4s inside a 1.2s pump, so
# on master main fires early in the window (recorded red-before),
# and a correct guard leaves a 2.8s margin to main's own deadline
# on a loaded leg. Windows IO is refusal only: the guard fires
# before validation or registration, so no real socket is staged.
#
# Every scenario is its own bounded helper process (this file
# re-invoked with a mode), so a trigger leaked on master, or a
# hang, cannot poison another scenario or this file. Workers are
# proven running by channel rendezvous before each attempt, never
# by a sleep. Kill and timeout park the worker and judge the
# premise at the release gate: main receive pumps, and a 2-3s
# worker clone on a loaded leg would fire a short routine inside
# the wait and vacate the attempt. Worker status, age and error reads are stale-clone
# reads and are out of scope here, named so nobody reads this file
# as judging them.
#
# Options are judged as first read (Ryan's ruling, 18 Dec 2026,
# on the CodeRabbit tied-hash rounds). Classification, IO
# validation and registration must all read one snapshot taken at
# the top of go(), so they cannot disagree by construction. The
# lying-hash cells below tell the truth on the first read of a key
# and lie on every later one: a valid pipe that then vanishes must
# stay a readiness trigger (not fire immediately, and fire when
# data arrives), a pipe that turns to nonsense must not die in
# registration leaving a pending record that hangs the END drain,
# and a timer whose value drops to 0 must keep its first deadline.
# No stable caller can reach any of this and it is not a sandbox;
# the snapshot simply makes the classification claim true. Each
# shape is its own bounded helper, so the pending-record hang reds
# its deadline cell instead of hanging a leg. IO shapes are POSIX
# only (Windows IO is sockets); the timer shape judges everywhere.

my $HELPER_DEADLINE = 30;

if ( @ARGV && $ARGV[0] eq 'helper' ) {
    my ( $mode, $log ) = @ARGV[ 1, 2 ];
    my $ok = eval { _run_helper( $mode, $log ); 1 };
    if ( !$ok ) {
        my $err = $@ || 'unknown';
        $err =~ s/\s+/ /g;
        _log_line( $log, "DIED $mode $err" );
        exit 1;
    }
    exit 0;
}

sub _log_line {
    my ( $log, $line ) = @_;
    if ( open my $fh, '>>', $log ) {
        print {$fh} "$line\n";
        close $fh;
    }
    return;
}

# One worker attempt: the worker proves it is running, runs $try,
# and reports whether it died, whether a handle came back, and the
# flattened error. Returns that report line.
sub _worker_attempt {
    my ( $name, $try ) = @_;
    go sub {
        channel( send => 'r635', "ran $name" );
        my $handle = eval { $try->() };
        my $err = $@ // '';
        $err =~ s/\s+/ /g;
        channel(
            send => 'r635',
            "RESULT $name died="
              . ( $err ? 1 : 0 )
              . " handle="
              . ( defined $handle ? 1 : 0 )
              . " error=$err"
        );
    };
    my $ran    = channel( receive => 'r635' );
    my $result = channel( receive => 'r635' );
    return ( $ran, $result );
}

sub _pump_until {
    my ( $seconds, $done ) = @_;
    my $end = time() + $seconds;
    while ( time() < $end ) {
        Developer::Dashboard::GoRoutine::pump(0.1);
        last if $done && $done->();
    }
    return;
}

# Bounded channel receive through choose with a default case, so a
# watcher that never fires reds its cell in seconds instead of
# hanging the helper to its deadline.
sub _receive_within {
    my ( $name, $seconds ) = @_;
    my $end = time() + $seconds;
    while ( time() < $end ) {
        my $value;
        my $which = Developer::Dashboard::GoRoutine::choose(
            { receive => $name, into => \$value },
            { default => 1 },
        );
        return $value if $which == 0;
        sleep 0.01;
    }
    return undef;
}

# A tied options hash that tells the truth on the first read of a
# key and then walks its sequence, the last value repeating.
# Iteration is provided too, so a snapshot taken by copying the
# whole hash sees the same first reads as one taken key by key.
{
    package Issue635LyingOpts;
    sub TIEHASH {
        my ( $class, $seq ) = @_;
        return bless { seq => $seq, keys => [ sort keys %$seq ] }, $class;
    }
    sub FETCH {
        my ( $self, $key ) = @_;
        my $seq = $self->{seq}{$key} or return undef;
        return @$seq > 1 ? shift @$seq : $seq->[0];
    }
    sub EXISTS { return exists $_[0]{seq}{ $_[1] } }
    sub FIRSTKEY {
        my ($self) = @_;
        $self->{at} = 0;
        return $self->NEXTKEY;
    }
    sub NEXTKEY {
        my ($self) = @_;
        return $self->{keys}[ $self->{at}++ ];
    }
    sub SCALAR { return scalar @{ $_[0]{keys} } }
}

sub _lying_opts {
    my ($seq) = @_;
    tie my %opts, 'Issue635LyingOpts', $seq;
    return \%opts;
}

sub _run_helper {
    my ( $mode, $log ) = @_;
    channel( slot => 'r635', 100 );

    if ( $mode eq 'refusals' ) {
        my @forms = (
            [ after    => { after    => 0.2 } ],
            [ every    => { every    => 0.2 } ],
            [ readable => { readable => 0 } ],
            [ writable => { writable => 1 } ],
            [ pid      => { pid      => $$ } ],
            [ repeat   => { repeat   => 1 } ],
            [ combined => { after => 0.2, every => 0.2, repeat => 1 } ],

            # The guard stands before IO validation: a bogus fd in
            # a worker must still die naming the worker restriction,
            # not the filehandle error.
            [ badfd => { readable => 'nonsense' } ],
        );
        for my $form (@forms) {
            my ( $name, $opts ) = @$form;
            my ( $ran, $result ) = _worker_attempt(
                $name,
                sub { go sub { _log_line( $log, "LEAKED-CALLBACK $name" ) }, $opts }
            );
            _log_line( $log, $ran );
            _log_line( $log, $result );
        }

        # No leaked trigger: a refusal that still registered in C
        # would show pump progress or a callback here, with zero
        # main routines standing.
        my $progress = Developer::Dashboard::GoRoutine::pump(0.8);
        _log_line( $log, "LEAKED progress=$progress" );
        return;
    }

    if ( $mode eq 'collision' ) {
        my ( $ran, $result ) = _worker_attempt(
            'collision',
            sub { go sub { 1 }, { after => 0.4 } }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );
        my $fired = 0;
        my $long  = go sub { $fired++ }, { after => 4 };
        my $progress = Developer::Dashboard::GoRoutine::pump(1.2);
        _log_line( $log, "COLLISION progress=$progress fired=$fired" );
        $long->kill;

        # Standing control: the pump itself still works, so the
        # silence above is the guard, not a dead engine.
        my $control = 0;
        go sub { $control++ }, { after => 0.1 };
        _pump_until( 3, sub { $control } );
        _log_line( $log, "CONTROL fired=$control" );
        return;
    }

    if ( $mode eq 'every' ) {
        my ( $ran, $result ) = _worker_attempt(
            'every',
            sub { go sub { 1 }, { every => 0.1 } }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );
        my $n = 0;
        my $h = go sub { $n++ }, { every => 0.6 };
        _pump_until(1.3);
        $h->kill;
        _log_line( $log, "EVERY n=$n" );
        return;
    }

    if ( $mode eq 'phantom' ) {
        my ( $ran, $result ) = _worker_attempt(
            'phantom',
            sub { go sub { 1 }, { after => 0.3 } }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );
        my $progress = Developer::Dashboard::GoRoutine::pump(0.9);
        _log_line( $log, "PHANTOM progress=$progress" );
        return;
    }

    if ( $mode eq 'kill' || $mode eq 'timeout' ) {
        my $fired = 0;

        # The handle must stand before the worker spawns, or the
        # clone never sees it, and main channel receive pumps while
        # it waits. A short deadline is therefore a race, not a
        # premise: on a loaded leg the worker clone alone can take
        # 2-3s, the routine fires inside that wait, and the worker
        # then kills a done handle and greens the standing cell on
        # master having staged nothing. Six seconds stands clear of
        # that spawn with margin, and the premise is judged at the
        # gate below, not at registration.
        my $h = go sub { $fired++ }, { after => 6 };
        channel( slot => 'r635go', 10 );

        # Parked worker: proven running, then held on a channel
        # until main releases it, so the premise is truly the state
        # at the attempt, not a state seconds before it.
        go sub {
            channel( send => 'r635', "ran $mode" );
            channel( receive => 'r635go' );
            my $handle = eval {
                $mode eq 'kill' ? $h->kill : $h->timeout(0.05);
                undef;
            };
            my $err = $@ // '';
            $err =~ s/\s+/ /g;
            channel(
                send => 'r635',
                "RESULT $mode died="
                  . ( $err ? 1 : 0 )
                  . " handle="
                  . ( defined $handle ? 1 : 0 )
                  . " error=$err"
            );
        };
        _log_line( $log, channel( receive => 'r635' ) );

        # Premise at the gate, judged not assumed: worker running
        # and parked, routine still pending and unfired in the same
        # breath as the release. A routine that never registered,
        # or fired during the spawn, reds here loudly instead of
        # greening the standing cell.
        _log_line( $log,
            "PREMISE $mode fired=$fired status=" . $h->status );
        channel( send => 'r635go', 'go' );
        _log_line( $log, channel( receive => 'r635' ) );

        # The standing control, not just the die: main's routine
        # must still fire on its own deadline. On master the worker
        # kill cancels its C trigger and it stands pending for ever.
        # The bound stands clear of the 6s deadline on a loaded leg.
        _pump_until( 12, sub { $fired } );
        _log_line( $log, "STANDING fired=$fired status=" . $h->status );
        $h->kill;
        return;
    }

    if ( $mode eq 'ctxworker' ) {

        # Worker context(after) is allowed and effective. Only
        # main ever cancels, with its own cause, and the worker
        # callback reports the state and cause it reads from the
        # registry, so the firing can come from nowhere else and
        # is not a bare absence of a die.
        context( with_cancel_cause => 'c635w' );
        channel( slot => 'r635ctxw', 10 );
        _log_line( $log,
            'PREMISE ctxworker err='
              . ( context( err => 'c635w' ) // 'live' ) );
        my ( $ran, $result ) = _worker_attempt(
            'ctxworker',
            sub {
                my $stop = context( after => 'c635w',
                    sub {
                        channel(
                            send => 'r635ctxw',
                            'WORKER-AFTER err='
                              . ( context( err => 'c635w' ) // 'live' )
                              . ' cause='
                              . ( context( cause => 'c635w' ) // 'none' )
                        );
                    } );
                return ref $stop eq 'CODE' ? 1 : undef;
            }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );

        # Not a spurious firing: while the context stands live,
        # the worker callback says nothing.
        my $early = _receive_within( 'r635ctxw', 0.4 );
        _log_line( $log,
            'CTXWORKER-BEFORE fired=' . ( defined $early ? 1 : 0 ) );
        context( cancel => 'c635w', cause => 'main-cancel-635' );
        _log_line( $log,
            _receive_within( 'r635ctxw', 5 ) // 'WORKER-AFTER none' );

        # Stop wins, from the worker's own hand: the worker stands
        # a watcher, calls the stop sub it was returned, and only
        # then does main cancel. A main watcher on the same
        # context firing proves that cancel was delivered, so the
        # stopped callback's silence is the stop winning, not a
        # cancel that did nothing.
        context( with_cancel => 'c635s' );
        channel( slot => 'r635ctxs', 10 );
        go sub {
            channel( send => 'r635', 'ran ctxstop' );
            my $stop = eval {
                context( after => 'c635s',
                    sub { channel( send => 'r635ctxs', 'stop-lost' ) } );
            };
            my $err = $@ // '';
            $err =~ s/\s+/ /g;
            my $stopped = ref $stop eq 'CODE' ? $stop->() : 'nostop';
            channel(
                send => 'r635',
                "RESULT ctxstop died="
                  . ( $err ? 1 : 0 )
                  . " handle="
                  . ( ref $stop eq 'CODE' ? 1 : 0 )
                  . " stopped=$stopped error=$err"
            );
        };
        _log_line( $log, channel( receive => 'r635' ) );
        _log_line( $log, channel( receive => 'r635' ) );
        context( after => 'c635s',
            sub { channel( send => 'r635ctxs', 'cancel-delivered' ) } );
        context( cancel => 'c635s' );

        # The control and a lost stop share one channel: collect
        # until the control stands and a bounded window after it
        # has passed, so order cannot hide either one.
        my ( $delivered, $lost ) = ( 0, 0 );
        my $end = time() + 5;
        while ( time() < $end ) {
            my $got = _receive_within( 'r635ctxs', $delivered ? 0.6 : 5 );
            last unless defined $got;
            $delivered = 1 if $got eq 'cancel-delivered';
            $lost      = 1 if $got eq 'stop-lost';
            last if $delivered && $lost;
        }
        _log_line( $log, "CTXSTOP delivered=$delivered lost=$lost" );
        return;
    }

    if ( $mode eq 'ctxcancel' ) {

        # Worker cancel is allowed and effective. Main creates the
        # context and stands a watcher on it; only the worker ever
        # cancels, so the watcher firing, the cancelled state and
        # the worker's own cause can come from nowhere else.
        context( with_cancel_cause => 'c635c' );
        channel( slot => 'r635ctx', 10 );
        context( after => 'c635c',
            sub { channel( send => 'r635ctx', 'worker-cancel-delivered' ) } );
        _log_line( $log,
            'PREMISE ctxcancel err='
              . ( context( err => 'c635c' ) // 'live' ) );
        my ( $ran, $result ) = _worker_attempt(
            'ctxcancel',
            sub {
                context( cancel => 'c635c', cause => 'worker-cancel-635' );
                return 1;
            }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );
        _log_line( $log, channel( receive => 'r635ctx' ) );
        _log_line( $log,
                'CTXCANCEL err='
              . ( context( err => 'c635c' ) // 'live' )
              . ' cause='
              . ( context( cause => 'c635c' ) // 'none' ) );
        return;
    }

    if ( $mode eq 'enddrain' ) {

        # A worker finishing must never drain or cancel main's
        # repeating services. Baseline, named honestly: engine
        # worker interpreters do not run END today (probed on
        # master, service stood), so this does not red on master.
        # It guards the day an engine change runs worker END,
        # whose cancels would reach the process-global triggers
        # through a cloned table.
        my $n = 0;
        my $h = go( sub { $n++ }, { every => 0.1 } );
        go sub { channel( send => 'r635', 'ran enddrain' ) };
        _log_line( $log, channel( receive => 'r635' ) );

        # The message proves only that the callback reached its
        # send, and the receive pumped while waiting, so a slow
        # clone can already have fired the service past any
        # absolute threshold. wait_all joins the engine thread
        # (the repeating service is not waited for), so worker
        # teardown, END included the day one runs, is finished
        # before the baseline is taken. Judgement is then
        # progress from that baseline, never an absolute count:
        # a globally cancelled trigger leaves main's record
        # pending and the count standing, which reds here.
        wait_all();
        my $before = $n;
        _pump_until( 5, sub { $n >= $before + 3 } );
        _log_line( $log,
                "ENDDRAIN before=$before after=$n status="
              . $h->status );
        $h->kill;
        return;
    }

    if ( $mode eq 'baselines' ) {

        # Plain go() inside a worker still runs.
        go sub {
            channel( send => 'r635', 'ran plain' );
            go sub { channel( send => 'r635', 'plain-inner' ) };
        };
        _log_line( $log, channel( receive => 'r635' ) );
        _log_line( $log, channel( receive => 'r635' ) );

        # Over-refusal shapes: plain go() in a worker stays plain
        # with empty options, a false repeat, or undefined trigger
        # keys. A guard keying on exists() or on any options hash
        # refuses these and reds here.
        for my $shape (
            [ empty   => {} ],
            [ norepeat => { repeat => 0 } ],
            [ undefs  => { after => undef, pid => undef } ],
          )
        {
            my ( $name, $opts ) = @$shape;
            go sub {
                my $ok = eval {
                    go sub { channel( send => 'r635', "plain-$name" ) }, $opts;
                    1;
                };
                channel( send => 'r635', "PLAIN $name ok=" . ( $ok ? 1 : 0 ) );
            };
            _log_line( $log, channel( receive => 'r635' ) );
            _log_line( $log, channel( receive => 'r635' ) );
        }

        # Triggered go() on main, and inside a main callback.
        my @order;
        go sub {
            push @order, 'outer';
            go sub { push @order, 'inner' }, { after => 0.1 };
        }, { after => 0 };
        _pump_until( 3, sub { @order >= 2 } );
        _log_line( $log, 'CALLBACK order=' . join( ',', @order ) );

        # context(after) on main starts and fires on cancel.
        context( with_cancel => 'c635m' );
        my $stop = context( after => 'c635m',
            sub { channel( send => 'r635', 'main-after-fired' ) } );
        _log_line( $log, 'CTXMAIN stop=' . ( ref $stop eq 'CODE' ? 1 : 0 ) );
        context( cancel => 'c635m' );
        _log_line( $log, channel( receive => 'r635' ) );

        # Main handle controls are not caught by the worker guard.
        my $killed_fired = 0;
        my $killed = go sub { $killed_fired++ }, { after => 0.2 };
        $killed->kill;
        my $timed = go sub { 1 }, { after => 30 };
        $timed->timeout(0.1);
        _pump_until( 3, sub { $timed->status eq 'timed_out' } );
        _log_line( $log,
                "MAINCONTROLS killed_fired=$killed_fired killed="
              . $killed->status
              . ' timed='
              . $timed->status );
        $timed->kill;
        return;
    }

    if ( $mode eq 'snapio' ) {

        # Valid pipe on the first read, absent on every later one.
        # Unsnapped, classification says triggered, registration
        # finds no trigger and installs an immediate timer, so a
        # readiness callback runs with no data anywhere.
        pipe( my $reader, my $writer ) or die "pipe: $!";
        my $fired = 0;
        my $h = go sub { $fired++ },
          _lying_opts( { readable => [ fileno($reader), undef ] } );
        Developer::Dashboard::GoRoutine::pump(0.6);
        my $before = $fired;
        print {$writer} "x";
        close $writer;
        _pump_until( 3, sub { $fired } );
        _log_line( $log,
            "SNAPIO before=$before after=$fired status=" . $h->status );
        return;
    }

    if ( $mode eq 'snappending' ) {

        # Valid pipe first, absent at validation, nonsense at
        # registration. Unsnapped this dies after the record is
        # inserted, and the pending record with no triggers hangs
        # the END drain; the helper deadline is what judges that.
        pipe( my $reader, my $writer ) or die "pipe: $!";
        my $h = eval {
            go sub { 1 },
              _lying_opts(
                { readable => [ fileno($reader), undef, 'nonsense' ] } );
        };
        my $err = $@ // '';
        $err =~ s/\s+/ /g;
        _log_line( $log,
            "SNAPPENDING died=" . ( $err ? 1 : 0 )
              . " handle=" . ( defined $h ? 1 : 0 ) . " error=$err" );
        if ($h) {
            $h->kill;
            _log_line( $log, "SNAPPENDING-KILLED status=" . $h->status );
        }
        return;
    }

    if ( $mode eq 'snapafter' ) {

        # The value, not just the presence: 2.5 on the first read,
        # 0 on every later one. Unsnapped the timer is installed at
        # now and fires in the first window.
        my $fired = 0;
        my $h = go sub { $fired++ },
          _lying_opts( { after => [ 2.5, 0 ] } );
        Developer::Dashboard::GoRoutine::pump(0.7);
        my $before = $fired;
        _pump_until( 6, sub { $fired } );
        _log_line( $log,
            "SNAPAFTER before=$before after=$fired status=" . $h->status );

        # The snapshot stands in front of the worker guard too: a
        # triggered first read is refused however plain the hash
        # claims to be afterwards.
        my ( $ran, $result ) = _worker_attempt(
            'snapworker',
            sub { go sub { 1 }, _lying_opts( { after => [ 0.2, undef ] } ) }
        );
        _log_line( $log, $ran );
        _log_line( $log, $result );
        return;
    }

    if ( $mode eq 'mainonly' ) {

        # Threadless: no worker can exist, so what stands to judge
        # is that triggered main work is unaffected and plain go()
        # still dies loudly instead of pretending.
        my $fired = 0;
        go sub { $fired++ }, { after => 0.1 };
        _pump_until( 3, sub { $fired } );
        my $ok  = eval { go sub { 1 }; 1 };
        my $err = $@ // '';
        $err =~ s/\s+/ /g;
        _log_line( $log,
            "MAINONLY fired=$fired plain_died=" . ( $ok ? 0 : 1 ) . " error=$err" );
        return;
    }

    die "unknown helper mode $mode\n";
}

sub _run_mode {
    my ( $mode, $deadline ) = @_;
    $deadline //= $HELPER_DEADLINE;
    my $dir    = tempdir( CLEANUP => 1 );
    my $log    = File::Spec->catfile( $dir, 'helper.log' );
    my $script = File::Spec->rel2abs($0);
    my @inc    = map { File::Spec->rel2abs($_) } @INC;
    my $started = time();
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, ( map { "-I$_" } @inc ), $script, 'helper', $mode, $log ], {} );
    my $exited = 0;
    while ( time() < $started + $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
            $exited = 1;
            last;
        }
        sleep 0.1;
    }
    if ( !$exited ) {

        # Bounded kill: TERM, a short bounded wait, then KILL. An
        # unbounded wait_process on a hung helper would hang the
        # whole leg instead of redding this file.
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' ) };
        my $grace = time() + 3;
        while ( time() < $grace
            && !Developer::Dashboard::GoRoutine::process_exited($pid) )
        {
            sleep 0.1;
        }
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) }
          if !Developer::Dashboard::GoRoutine::process_exited($pid);
    }
    my $exit = Developer::Dashboard::GoRoutine::wait_process($pid);

    # Exited is not clean: a helper that died exits 1 and must red
    # the completed cell, not pass it.
    $exited = 0 if !defined $exit || $exit != 0;
    my $content = '';
    if ( open my $fh, '<', $log ) {
        local $/;
        $content = <$fh> // '';
        close $fh;
    }
    diag("$mode helper exit=$exit log: $content") if !$exited || $content =~ /^DIED/m;
    return ( $exited, $content );
}

sub _result {
    my ( $log, $name ) = @_;
    my ($line) = $log =~ /^(RESULT \Q$name\E .*)$/m;
    return $line // '';
}

sub _refused {
    my ( $log, $name, $what, $also ) = @_;
    my $line = _result( $log, $name );
    like( $line, qr/died=1 handle=0/,
        "$what dies catchably in a worker and returns no handle" );
    my ($error) = $line =~ /error=(.*)\z/;
    $error //= '';
    ok( $error =~ /worker|engine thread/i && $error =~ $also,
        "$what error names the worker restriction" )
      or diag("error was: $error");
    return;
}

if ( !$Config::Config{useithreads} ) {
    my ( $exited, $log ) = _run_mode('mainonly');
    ok( $exited, 'threadless helper completed inside its deadline' );
    like( $log, qr/MAINONLY fired=1 /,
        'threadless triggered go() on main is unaffected' );
    like( $log, qr/plain_died=1 /,
        'threadless plain go() still dies loudly' );
    done_testing();
    exit 0;
}

{
    my ( $exited, $log ) = _run_mode('refusals');
    ok( $exited, 'refusals helper completed inside its deadline' );
    my $ran = () = $log =~ /^ran /mg;
    is( $ran, 8, 'premise: all eight workers proved running by rendezvous' );
    for my $name (qw(after every readable writable pid repeat combined badfd)) {
        _refused( $log, $name, "triggered go() form $name",
            qr/trigger|main/i );
    }
    like( $log, qr/LEAKED progress=0/,
        'no leaked C trigger after the refusals, pump progress 0' );
    unlike( $log, qr/LEAKED-CALLBACK/,
        'no refused callback ever fires' );
}

{
    my ( $exited, $log ) = _run_mode('collision');
    ok( $exited, 'collision helper completed inside its deadline' );
    like( $log, qr/^ran collision$/m, 'premise: collision worker ran' );
    _refused( $log, 'collision', 'worker after trigger', qr/trigger|main/i );
    like( $log, qr/COLLISION progress=0 fired=0/,
        'main long timer is not fired at the worker deadline and pump progress is 0' );
    like( $log, qr/CONTROL fired=1/,
        'standing control: a short main timer still fires' );
}

{
    my ( $exited, $log ) = _run_mode('every');
    ok( $exited, 'every helper completed inside its deadline' );
    _refused( $log, 'every', 'worker every trigger', qr/trigger|main/i );
    my ($n) = $log =~ /EVERY n=(\d+)/;
    $n = -1 unless defined $n;
    ok( $n >= 1 && $n <= 3,
        "main every keeps its own cadence, not the worker one (n=$n in 1.3s at 0.6s)" );
}

{
    my ( $exited, $log ) = _run_mode('phantom');
    ok( $exited, 'phantom helper completed inside its deadline' );
    _refused( $log, 'phantom', 'worker phantom trigger', qr/trigger|main/i );
    like( $log, qr/PHANTOM progress=0/,
        'no phantom pump progress with zero main routines' );
}

for my $mode (qw(kill timeout)) {
    my ( $exited, $log ) = _run_mode($mode);
    ok( $exited, "$mode helper completed inside its deadline" );
    like( $log, qr/^ran $mode$/m, "premise: $mode worker ran" );
    like( $log, qr/PREMISE $mode fired=0 status=pending/,
        "premise: main routine standing pending before the worker $mode" );
    _refused( $log, $mode, "worker $mode()",
        qr/main|handle|kill|timeout|trigger/i );
    like( $log, qr/STANDING fired=1 status=done/,
        "main routine stands after the worker $mode attempt and fires on time" );
}

{
    my ( $exited, $log ) = _run_mode('ctxworker');
    ok( $exited, 'context worker helper completed inside its deadline' );
    like( $log, qr/^ran ctxworker$/m, 'premise: context worker ran' );
    like( $log, qr/PREMISE ctxworker err=live/,
        'premise: the context was live before the worker watcher' );
    like( _result( $log, 'ctxworker' ), qr/died=0 handle=1/,
        'worker context(after) is not refused and returns its stop sub' );
    like( $log, qr/CTXWORKER-BEFORE fired=0/,
        'the worker watcher does not fire while the context stands live' );
    like( $log, qr/WORKER-AFTER err=cancelled cause=main-cancel-635/,
        'the worker watcher fires on the cancel, reading its own cause from the registry' );
    like( $log, qr/^ran ctxstop$/m, 'premise: stop worker ran' );
    like( _result( $log, 'ctxstop' ), qr/died=0 handle=1 stopped=1/,
        'the stop sub returned to the worker stops its watcher' );
    like( $log, qr/CTXSTOP delivered=1/,
        'control: the cancel was delivered, a main watcher on the same context fired' );
    like( $log, qr/CTXSTOP delivered=\d+ lost=0/,
        'stop wins: the stopped worker callback never fires on that cancel' );
}

{
    my ( $exited, $log ) = _run_mode('ctxcancel');
    ok( $exited, 'context cancel helper completed inside its deadline' );
    like( $log, qr/^ran ctxcancel$/m, 'premise: cancel worker ran' );
    like( $log, qr/PREMISE ctxcancel err=live/,
        'premise: the context was live before the worker cancel' );
    like( _result( $log, 'ctxcancel' ), qr/died=0 handle=1/,
        'worker context(cancel) is not refused by the worker guard' );
    like( $log, qr/^worker-cancel-delivered$/m,
        'the main watcher fires on the worker cancel, the only cancel made' );
    like( $log, qr/CTXCANCEL err=cancelled cause=worker-cancel-635/,
        'main reads the cancelled state and the worker cause from the registry' );
}

{
    my ( $exited, $log ) = _run_mode('enddrain');
    ok( $exited, 'end drain helper completed inside its deadline' );
    like( $log, qr/^ran enddrain$/m, 'premise: the worker ran' );
    my ( $before, $after ) =
      $log =~ /ENDDRAIN before=(\d+) after=(\d+) status=pending/;
    my ($enddrain) = $log =~ /^(ENDDRAIN .*)$/m;
    ok( defined $before && defined $after && $after >= $before + 3,
        'main repeating service keeps firing after worker teardown, judged from its baseline' )
      or diag( 'ENDDRAIN line: ' . ( $enddrain // '(not found)' ) );
}

{
    my ( $exited, $log ) = _run_mode('baselines');
    ok( $exited, 'baselines helper completed inside its deadline' );
    like( $log, qr/^plain-inner$/m, 'plain go() inside a worker still runs' );
    for my $name (qw(empty norepeat undefs)) {
        like( $log, qr/PLAIN $name ok=1/,
            "over-refusal: plain $name shape is not refused in a worker" );
        like( $log, qr/^plain-$name$/m,
            "over-refusal: plain $name callback actually runs" );
    }
    like( $log, qr/CALLBACK order=outer,inner/,
        'triggered go() on main and inside a main callback still runs' );
    like( $log, qr/CTXMAIN stop=1/,
        'context(after) on main starts and returns its stop sub' );
    like( $log, qr/^main-after-fired$/m,
        'context(after) on main fires on cancel' );
    like( $log, qr/MAINCONTROLS killed_fired=0 killed=killed timed=timed_out/,
        'main kill() and timeout() are unchanged by the worker guard' );
}

{
    my ( $exited, $log ) = _run_mode('snapafter');
    ok( $exited, 'snapshot timer helper completed inside its deadline' );
    like( $log, qr/SNAPAFTER before=0 /,
        'options as first read: a timer that later claims 0 does not fire immediately' );
    like( $log, qr/SNAPAFTER before=\d+ after=1 status=done/,
        'the same timer still fires at its first-read deadline' );
    like( $log, qr/^ran snapworker$/m, 'premise: snapshot worker ran' );
    _refused( $log, 'snapworker', 'worker triggered first read',
        qr/trigger|main/i );
}

SKIP: {
    skip 'Windows IO is sockets, no pipe staged', 6 if $^O eq 'MSWin32';

    my ( $exited, $log ) = _run_mode('snapio');
    ok( $exited, 'snapshot pipe helper completed inside its deadline' );
    like( $log, qr/SNAPIO before=0 /,
        'a valid pipe that then vanishes does not fire with no data' );
    like( $log, qr/SNAPIO before=\d+ after=1 status=done/,
        'the same pipe fires when data actually arrives' );

    # A shorter deadline: healthy this helper is seconds, and the
    # pending-record shape hangs the END drain for ever, so the
    # deadline itself is the judgement and need not be generous.
    ( $exited, $log ) = _run_mode( 'snappending', 15 );
    ok( $exited,
        'pending-record helper completed inside its deadline, no END drain hang' );
    like( $log, qr/SNAPPENDING died=0 handle=1/,
        'a pipe that turns to nonsense does not die in registration' );
    like( $log, qr/SNAPPENDING-KILLED status=killed/,
        'the routine it returned is a real one, killable by its handle' );
}

done_testing();

__END__

=head1 NAME

t/1200-issue635-worker-triggered-go.t - triggered go() in a worker is refused, main is never corrupted

=head1 PURPOSE

Pins issue 635: every triggered form of go() in a plain-go worker
dies catchably naming the restriction and worker handle kill()
and timeout() die the same way, main scheduling is never
affected, and main and plain forms are unchanged. Worker
context(cancel) and context(after) stay in: the locked registry
by name and a plain watcher on named channels, pinned by effect
and identity, stop included. Options are judged as first read:
one snapshot for classification, validation and registration, so
a lying hash can neither fire a readiness callback with no data,
strand a pending record that hangs the END drain, nor move a
timer deadline.

=head1 WHY IT EXISTS

A worker triggered go() registered its C trigger process-globally
under an ID main could mint again, so main dispatched its own
routine at the worker deadline in silence. A worker kill()
cancelled main's real trigger. Both are silent corruption of a
public API.

=head1 WHEN TO USE

On every proof leg. Ithreads legs judge the whole contract,
Windows included, where IO forms are refusal only and no socket
is staged. A threadless perl judges the main-only baseline: no
worker can exist there.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1200-issue635-worker-triggered-go.t

=head1 WHAT USES IT

The branch proof for issue 635 and any later change to GoRoutine
worker, trigger or handle code.

=head1 EXAMPLES

A worker after trigger at 0.4s is refused and main's 4s timer
shows pump progress 0 in a 1.2s window, with a short main timer
still firing as the standing control.

=head1 EXPECTED STATE

Red on master in the refusal, collision, every, phantom, kill,
timeout cells, with baselines green, worker context(cancel) and
context(after) among them: designed cross-routine cancellation
in the locked C registry and a plain watcher on named channels,
not corruption. Those cells red under a guard that refuses the
watcher and must stay green once it does not. The snapshot cells red at
the guarded head (immediate pipe, pending-record hang, moved
timer) and green once options are snapshotted once. All green
once the worker guard and the snapshot land. A skip is never a pass; the
threadless shape is a different, named judgement, not a skip.
