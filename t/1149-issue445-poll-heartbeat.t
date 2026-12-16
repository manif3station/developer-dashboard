use strict;
use warnings;
use utf8;

# Issue 445 pins: the foreground menu poll must record a
# heartbeat for every cycle, so a refresh that fails silently
# forever stops being indistinguishable from a quiet one.
#
# The ticket, from Maya's report (4) with June and Stefan's
# staged work folded in: the macOS summary menu's only refresh
# path is the poll closure in share/private-cli/_dashboard-core,
# driven by a 2-second timer inside the worker. The whole cycle
# runs inside one eval whose failure is a bare return - no
# record, no error, no counter. A standing fault in any feed
# (the staged instance: a merged config carrying macmenu as the
# string "true", which makes refresh_summary die on its boolean
# check) therefore kills every cycle identically and silently,
# and the menu stays frozen at spawn state while clicks still
# refresh in place and mask the dead poll.
#
# The ruled fix is the heartbeat, June's design as confirmed by
# Ryan: one small record per worker, under the same state root
# the worker already resolves for its status records,
# overwritten each cycle, carrying the outcome (advanced,
# skipped-failed, membership-changed), the error text when a
# cycle failed, and a stamp or cycle count a report can watch
# move. Deliberately not the indicator store: the heartbeat
# must never surface in a projection, and the indicator records
# belong to collectors.
#
# The pins come in six parts, A to F, plus premises (Part F,
# pinning the heartbeat writer itself, was added at the hostile
# read on the implementation head). Because
# the poll is a closure inside the _dashboard-core script whose
# menu needs the native helper - the foreground process cannot
# run in a test on this platform, as t/1085 states - parts A to
# D are source pins on the poll block itself, in the t/1085
# shape, and each one is built adversarially: the premise
# subtest first proves, at master, that the block the pins read
# is the real poll (it holds the four-feed refresh call and the
# membership comparison; the silent bare return it held at
# master is recorded in the premise as the observation the fix
# retired, not asserted, because Part B pins its absence), and
# that the staged throw really kills a refresh, so no pin here
# can pass on an empty reading. Part E is behavioural, on the
# t/1085 file-layer harness: the heartbeat must leave the
# projection and the indicator records exactly as they are.
#
# Out of scope, as settled on the ticket: the title face
# precedence (the done bucket beating collecting) and the
# ok/running per-entry glyph identity are Michael's settled
# shapes. No pin here promises a change to either.

use Test::More;
use JSON::XS ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

# --- the poll block, read as text -------------------------------------

sub _poll_block {
    my $script = File::Spec->catfile( $REPO, 'share', 'private-cli', '_dashboard-core' );
    open my $fh, '<', $script or die "read _dashboard-core: $!";
    local $/;
    my $source = <$fh>;
    close $fh;
    my ($poll) = $source =~ /(\$poll = sub \{.*?\n        \};)/s;
    return ( $source, $poll );
}

# --- the t/1085 fixture, for the premise and Part E -------------------

sub _fixture_home {
    my $home = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $home, 'work' ) );
    my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Config;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => File::Spec->catdir( $home, 'work' ),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    return ( $home, $paths, $config );
}

sub _set_indicator_fields {
    my ( $paths, $name, %fields ) = @_;
    require Developer::Dashboard::JSON;
    for my $root ( $paths->indicators_roots ) {
        my $file = File::Spec->catfile( $root, $name, 'status.json' );
        next if !-f $file;
        open my $fh, '<', $file or die $!;
        local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$fh>);
        close $fh;
        $rec->{$_} = $fields{$_} for keys %fields;
        open my $out, '>', $file or die $!;
        print {$out} Developer::Dashboard::JSON::json_encode($rec);
        close $out;
        return $file;
    }
    die "no indicator record file for $name";
}

sub _skill_entries {
    return [
        {
            skill_name => 'alpha-skill',
            config     => {
                collectors => [
                    {
                        name      => 'menustat',
                        command   => 'true',
                        cwd       => 'home',
                        interval  => 60,
                        indicator => { label => 'Alpha Menu', icon => 'M', macmenu => JSON::XS::true() },
                    },
                ],
            },
        },
    ];
}

sub _projected {
    my ( $home, $paths, $config ) = _fixture_home();

    my $global = $config->load_global;
    $global->{collectors} = [
        {
            name      => 'file.status',
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => { label => 'File Status', icon => 'F', macmenu => JSON::XS::true() },
        },
    ];
    $config->save_global($global);

    my $entries = _skill_entries();
    my $merged  = $config->merged( skill_config_entries => $entries );
    my $fleet   = $config->collectors(
        merged_config        => $merged,
        skill_config_entries => $entries,
    );

    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::SystemMenu;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors($fleet);
    _set_indicator_fields( $paths, 'file.status',        status => 'ok' );
    _set_indicator_fields( $paths, 'alpha-skill.menustat', status => 'ok' );
    my @states = $store->list_indicators;

    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    $collectors->mark_run_finished( 'file.status',          exit_code => 0 );
    $collectors->mark_run_finished( 'alpha-skill.menustat', exit_code => 0 );

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $merged,
        indicators => \@states,
        platform   => 'macos',
    );
    return ( $paths, $merged, \@states, $items, $collectors, $store );
}

sub _source_for {
    my ( $collectors, $job ) = @_;
    my $record = eval { $collectors->read_status( $job->{name} ) } || {};
    return {
        name              => Developer::Dashboard::SystemMenu::_record_name_for($job),
        running           => $record->{running},
        last_exit_code    => $record->{last_exit_code},
        stopped_at        => $record->{stopped_at},
        last_started_at   => $record->{last_started_at},
        last_completed_at => $record->{last_completed_at},
    };
}

sub _indicator_files_text {
    my ($paths) = @_;
    my %text;
    for my $root ( $paths->indicators_roots ) {
        opendir my $dh, $root or next;
        for my $name ( sort readdir $dh ) {
            next if $name =~ /\A\./;
            my $file = File::Spec->catfile( $root, $name, 'status.json' );
            next if !-f $file;
            open my $fh, '<', $file or die $!;
            local $/;
            $text{$file} = <$fh>;
            close $fh;
        }
        closedir $dh;
    }
    return \%text;
}

# --- premises: the reading is real, at master --------------------------

subtest 'premise: the poll block read here is the real poll, and the staged throw kills a refresh' => sub {
    my ( $source, $poll ) = _poll_block();
    ok( $poll, 'premise: the foreground poll block is found in _dashboard-core' );
    SKIP: {
        skip 'poll block not found', 2 if !$poll;
        like( $poll, qr/refresh_summary\( \$current, \\\@sources, \\\@records, \$merged \)/,
            'premise: the poll refreshes from its four feeds' );
        like( $poll, qr/\$next_names ne \$spawned_names/,
            'premise: the poll holds the membership comparison' );
        # Recorded, not asserted: at master (60528bed) this block
        # ended a failed cycle in a bare "} or return;" with no
        # record - the silence itself. That was a master-state
        # observation, proven by the red run at pin time; it is not
        # a standing assertion, because Part B pins its absence and
        # the two cannot both stand. The observation stays here as
        # the premise the fix retired.
        note('premise at master, recorded: a failed cycle was a bare return, with no record');
    }
    like( $source, qr/\$SIG\{ALRM\} = sub \{ \$poll->\(\)/,
        'premise: the timer calls this same poll closure every cycle, so a record written inside it is written every cycle' );

    # The staged instance of the failure class: a merged config
    # carrying macmenu as the string "true" reaches the poll
    # through the post-spawn re-read, and refresh_summary dies
    # on its boolean check. Proven behaviourally here so Part B
    # pins a real death, not a supposed one.
    my ( $paths, $merged, $states, $items, $collectors ) = _projected();
    my $summary = $items->[0];
    my @sources = map { _source_for( $collectors, $_ ) }
      @{ Developer::Dashboard::SystemMenu::_menu_collectors($merged) };
    my %bad = %{$merged};
    $bad{collectors} = [
        map {
            my %c = %{$_};
            $c{indicator} = { %{ $c{indicator} }, macmenu => 'true' } if $c{name} eq 'file.status';
            \%c;
        } @{ $merged->{collectors} }
    ];
    my $next = eval {
        Developer::Dashboard::SystemMenu->refresh_summary( $summary, \@sources, $states, \%bad );
    };
    ok( !defined $next, 'premise: the staged macmenu-string refresh dies' );
    like( $@, qr/macmenu selector must be boolean/,
        'premise: the death is the boolean check, with its own error text' );
};

# --- Part A: a healthy cycle records advanced --------------------------

subtest 'A: a healthy cycle records advanced, in a per-worker record under the state root' => sub {
    my ( undef, $poll ) = _poll_block();
    ok( $poll, 'A premise: the poll block is found' );
    SKIP: {
        skip 'poll block not found', 4 if !$poll;
        like( $poll, qr/heartbeat/i,
            'A: the poll names a heartbeat record' );
        like( $poll, qr/(?:state_root[^;]{0,240}heartbeat|heartbeat[^;]{0,240}state_root)/is,
            'A: the heartbeat record resolves under the same state root the worker uses for its status records' );
        like( $poll, qr/['"]advanced['"]/,
            'A: a successful cycle records the outcome advanced' );
        like( $poll, qr/(?:heartbeat[^;]{0,300}(?:cycle|stamp|time\(\)|epoch)|(?:cycle|stamp)[^;]{0,300}heartbeat)/is,
            'A: the record carries a stamp or cycle count, so a watcher can see it move' );
    }
};

# --- Part B: a failed cycle records skipped-failed, with its error -----

subtest 'B: a failed cycle records skipped-failed with the error text, and the silence is gone' => sub {
    my ( undef, $poll ) = _poll_block();
    ok( $poll, 'B premise: the poll block is found' );
    SKIP: {
        skip 'poll block not found', 4 if !$poll;
        like( $poll, qr/['"]skipped-failed['"]/,
            'B: a failed cycle records the outcome skipped-failed' );
        like( $poll, qr/(?:skipped-failed[^;]{0,400}\$\@|\$\@[^;]{0,400}skipped-failed)/s,
            'B: the recorded failure carries the eval error text, not a bare flag' );
        unlike( $poll, qr/\}\s*or\s*return\s*;/,
            'B: the bare silent return is gone - a failed cycle records before it returns, so consecutive cycles each leave their record' );
        like( $poll, qr/(?:skipped-failed[^;]{0,400}heartbeat|heartbeat[^;]{0,400}skipped-failed)/is,
            'B: the failure record is the heartbeat record, the same per-worker record as every other outcome' );
    }
};

# --- Part C: a membership change records its own outcome ---------------

subtest 'C: a membership change records membership-changed, on the respawn path' => sub {
    my ( undef, $poll ) = _poll_block();
    ok( $poll, 'C premise: the poll block is found' );
    SKIP: {
        skip 'poll block not found', 2 if !$poll;
        like( $poll, qr/['"]membership-changed['"]/,
            'C: a membership change records the outcome membership-changed, distinct from advanced and from skipped-failed' );
        my $cmp_idx = index( $poll, '$next_names ne $spawned_names' );
        my $chg_idx = index( $poll, 'membership-changed' );
        ok( $cmp_idx >= 0 && $chg_idx > $cmp_idx && ( $chg_idx - $cmp_idx ) < 1200,
            'C: the membership-changed record is written on the membership path itself, after the comparison that detects the change' );
    }
};

# --- Part D: the heart - a quiet cycle still advances the record -------

subtest 'D: a quiet cycle still records advanced - the record advances even when the menu does not' => sub {
    my ( undef, $poll ) = _poll_block();
    ok( $poll, 'D premise: the poll block is found' );
    SKIP: {
        skip 'poll block not found', 2 if !$poll;
        my $refresh_idx = index( $poll, 'refresh_summary' );
        my $adv_idx     = index( $poll, 'advanced' );
        my $cmp_idx     = index( $poll, '$next_names ne $spawned_names' );
        ok( $refresh_idx >= 0 && $adv_idx > $refresh_idx && $adv_idx < $cmp_idx,
            'D: the advanced record is written straight after a successful refresh, before the membership comparison and before any diff is pushed - so a cycle that pushes nothing still records' );
        my $diff_idx = index( $poll, 'for my $index' );
        ok( $adv_idx >= 0 && ( $diff_idx < 0 || $adv_idx < $diff_idx ),
            'D: the advanced record does not wait on the per-entry diff loop - an empty diff cannot leave the record unmoved' );
    }
};

# --- Part E: projection guards ------------------------------------------

subtest 'E: the heartbeat never reaches the projection or the indicator records' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $store ) = _projected();
    my $summary = $items->[0];

    is( scalar @{ $summary->{menu} }, 2, 'E premise: the projection lists the two fixture collectors' );
    is( $summary->{counts}{good}, 2, 'E premise: both count as good at spawn' );

    my $before = _indicator_files_text($paths);
    ok( scalar keys %{$before} >= 2, 'E premise: the indicator records stand on disk before the cycle' );

    my @sources = map { _source_for( $collectors, $_ ) }
      @{ Developer::Dashboard::SystemMenu::_menu_collectors($merged) };
    my $next = Developer::Dashboard::SystemMenu->refresh_summary(
        $summary, \@sources, $states, $merged );

    is( scalar @{ $next->{menu} }, 2, 'E guard: a refresh cycle adds no entry to the projection' );
    my @heartbeat_entries = grep { $_->{name} =~ /heartbeat/i || ( $_->{label} // '' ) =~ /heartbeat/i } @{ $next->{menu} };
    is( scalar @heartbeat_entries, 0, 'E guard: no projected entry is a heartbeat artefact' );
    is( $next->{counts}{good}, 2, 'E guard: the title counts are exactly as the collectors alone make them' );
    ok( !exists $next->{heartbeat}, 'E guard: the refreshed summary carries no heartbeat field' );

    my $after = _indicator_files_text($paths);
    is_deeply( $after, $before,
        'E guard: a refresh cycle leaves every indicator record byte for byte as it stood' );

    my ( undef, $poll ) = _poll_block();
    SKIP: {
        skip 'poll block not found', 1 if !$poll;
        unlike( $poll, qr/(?:heartbeat[^;]{0,200}indicators_roots|indicators_roots[^;]{0,200}heartbeat)/is,
            'E guard: the poll does not route the heartbeat through the indicator roots' );
    }
};

# --- Part F: the writer itself cannot take the menu down ---------------
#
# Added at the hostile read on the implementation head: parts A
# to E read the poll block, but the writer stands beside it, and
# a mutation that stripped the writer's eval - letting a failed
# heartbeat write die into the timer handler - passed every pin
# above. The writer is an artefact too, and it is pinned here:
# its failure must stay inside it, each cycle's record must
# replace the last, and no outcome but a failed one may carry
# an error text.

subtest 'F: the heartbeat writer is best effort, overwrites, and keeps error text for failed cycles only' => sub {
    my ($source) = _poll_block();
    my ($writer) = $source =~ /(my \$write_poll_heartbeat = sub \{.*?\n        \};)/s;
    ok( $writer, 'F premise: the heartbeat writer is found beside the poll' );
    SKIP: {
        skip 'writer not found', 4 if !$writer;
        my $eval_at = index( $writer, 'eval {' );
        my $open_at = index( $writer, 'open my $fh' );
        ok( $eval_at >= 0 && $open_at > $eval_at,
            'F: the writer wraps its file work in an eval, so a write that fails cannot take the menu down' );
        like( $writer, qr/open my \$fh, '>', \$path/,
            'F: the writer opens the record for overwrite, so each cycle replaces the last and no stale error text lingers' );
        like( $writer, qr/\$record\{error\} = \$error if defined \$error/,
            'F: the error text is recorded only when a cycle carried one, so an advanced record never inherits a failure' );
        like( $writer, qr/my \%record = \(/,
            'F: the record is built fresh on every call, not carried across cycles' );
    }
};

done_testing();

__END__

=pod

=head1 NAME

t/1149-issue445-poll-heartbeat.t - the foreground menu poll records a heartbeat for every cycle

=head1 PURPOSE

Pins issue 445: the macOS summary menu's foreground poll must
write one small heartbeat record per worker for every cycle -
advanced on a successful cycle, skipped-failed with the error
text on a failed one, membership-changed when the member set
changes - overwritten each cycle under the worker's state
root, carrying a stamp or cycle count, and never surfacing in
the menu projection or the indicator records.

=head1 WHY IT EXISTS

At master the whole poll cycle runs inside one eval whose
failure is a bare return, so a standing fault in any feed
freezes the menu at spawn state forever with nothing recorded:
a dead refresh and a quiet one are indistinguishable. The
heartbeat is the ruled fix - it makes such a failure name
itself, whatever the freeze's production cause turns out to
be on the affected machine.

=head1 WHEN TO USE

Run it when the system-menu-foreground branch of
_dashboard-core changes, when the poll's feeds or the refresh
change, or when the heartbeat record's shape is revisited.

=head1 HOW TO USE

Run with prove in the usual way. The behavioural guards run
against fixture homes in the t/1085 pattern; the cycle
outcomes are source pins on the poll block, because the poll
is a closure whose menu needs the native helper and the
foreground process cannot run in a test on this platform.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1149-issue445-poll-heartbeat.t

=head1 EXPECTED STATE

At master 60528bed the premise and Part E tests pass and the
Part A to D and Part F source pins fail: the poll block names
no heartbeat, no outcome and no state-root record, the failed
cycle is still a bare return, and no heartbeat writer stands
beside the poll. When the heartbeat is implemented to the
ruled shape, every test passes.

=cut
