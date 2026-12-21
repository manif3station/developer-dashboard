#!/usr/bin/env perl

use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::IndicatorStore::Watch;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Issue 315: an event-free watcher poll is never sufficient evidence
# that the indicator files are unchanged. On a platform whose
# filesystem events are delivered asynchronously, a persisted status
# change can sit on disk while the watcher has not yet reported it;
# the sync in build 671 trusted that silence, skipped its portable
# file-signature revalidation, and served the stale serialized status
# response. These pins hold that window open by construction: the
# store's watcher is a real Watch object over an injected backend
# whose poll answers are scripted by the fixture - silent, reporting
# an event, or failing - so no cell depends on timing or on a sleep.

local $ENV{HOME} = tempdir( CLEANUP => 1 );
chdir $ENV{HOME} or die "Unable to enter test HOME '$ENV{HOME}': $!\n";

my $watch_mode = 'silent';
my $backend    = {
    configure_paths => sub { return ( 'issue-315-watch-handle', undef ) },
    unchanged       => sub {
        return ( 1, undef ) if $watch_mode eq 'silent';
        return ( 0, undef ) if $watch_mode eq 'event';
        return ( undef, 'injected watcher failure (issue 315 pin)' );
    },
    close => sub { return 1 },
};
my $watcher = Developer::Dashboard::IndicatorStore::Watch->new( backend => $backend );
ok( $watcher, 'the fixture watcher builds on the injected backend' );

my $paths = Developer::Dashboard::PathRegistry->new;
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( paths => $paths, files => $files );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$indicators->{_indicator_sync_watcher} = $watcher;
$config->save_global(
    {
        collectors => [
            {
                name      => 'p48-status-cache',
                cwd       => 'home',
                code      => 'return 0;',
                indicator => { name => 'p48-status-cache', icon => 'x', priority => 1 },
            },
        ],
    }
);
$indicators->set_indicator( 'p48-user-status', page_status_icon => 'before' );

my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);

my @preseed_skill_entries;
my $preseed_config = $config->merged( skill_config_entries_out => \@preseed_skill_entries );
my $preseed_jobs = $config->indicator_collectors(
    merged_config        => $preseed_config,
    skill_config_entries => \@preseed_skill_entries,
);
$indicators->sync_collectors($preseed_jobs);

# Issue 790: every hooked name is asserted to exist BEFORE any
# reference is taken to it - taking a reference to a missing sub
# creates a stub, which is how the issue 753 stored-JSON rename
# left the decode counter structurally zero and the stable-zero
# cell green vacuously. The next rename reds here, by name.
ok( Developer::Dashboard::Web::App->can('json_encode'),
    'premise: Web::App json_encode exists to hook' );
# Issue 785 moved the status file decodes off json_decode_stored
# (which stays live for the directory inventory array) onto the
# forgiving json_decode_stored_state, behind the one
# _decode_indicator_status seam. This branch predates that merge,
# so the seam is selected by what IndicatorStore actually
# imports: the forgiving state decode where it exists, the
# stored decode before it. A future rename of the live seam
# cannot green vacuously - the fallback counts status-shaped
# decodes only, the inventory array never counts, and the
# changed-request cell below reds at zero, exactly as build
# 1569 red it; renaming both reds this premise by name.
my $status_decode_seam =
  Developer::Dashboard::IndicatorStore->can('json_decode_stored_state')
  ? 'json_decode_stored_state'
  : 'json_decode_stored';
ok( Developer::Dashboard::IndicatorStore->can($status_decode_seam),
    "premise: IndicatorStore status decode seam $status_decode_seam exists to hook" );
ok( Developer::Dashboard::IndicatorStore->can('page_header_payload'),
    'premise: IndicatorStore page_header_payload exists to hook' );
my $original_json_encode = \&Developer::Dashboard::Web::App::json_encode;
my $original_status_decode = Developer::Dashboard::IndicatorStore->can($status_decode_seam);
my $original_page_header_payload = \&Developer::Dashboard::IndicatorStore::page_header_payload;
my $status_encodes = 0;
my $status_decodes = 0;
my $payload_builds = 0;
my $request = sub {
    my $response = $app->handle(
        path        => '/system/status',
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    is( $response->[0], 200, 'the status endpoint returns success' );
    return $response->[2];
};

{
    no warnings 'redefine';
    local *Developer::Dashboard::Web::App::json_encode = sub {
        my ($payload) = @_;
        $status_encodes++ if ref($payload) eq 'HASH' && exists $payload->{array} && exists $payload->{hash};
        return $original_json_encode->(@_);
    };
    # Status-shaped decodes only: the directory inventory
    # signature decoded on every full reconciliation is a JSON
    # array, and counting it would let the changed-request cell
    # green even if the status file decodes moved to another
    # seam while this import stayed live for the inventory.
    # Status files are canonical hashes, so the first non-space
    # byte being an opening brace names the real seat exactly.
    no strict 'refs';
    local *{"Developer::Dashboard::IndicatorStore::$status_decode_seam"} = sub {
        my ($raw) = @_;
        $status_decodes++ if defined $raw && !ref $raw && $raw =~ /\A\s*\{/;
        return $original_status_decode->(@_);
    };
    use strict 'refs';
    local *Developer::Dashboard::IndicatorStore::page_header_payload = sub {
        $payload_builds++;
        return $original_page_header_payload->(@_);
    };

    subtest 'a stable state under a silent watcher reuses the serialized response' => sub {
        my $first_body = $request->();
        my $decodes_before_stable_request = $status_decodes;
        my $second_body = $request->();
        is( $second_body, $first_body, 'an unchanged status response is byte-identical' );
        is( $status_encodes, 1, 'a stable status request reuses the serialized response body' );
        is( $payload_builds, 1, 'a stable status request skips rebuilding the in-memory payload' );
        is( $status_decodes - $decodes_before_stable_request, 0,
            'a stable status request validates file metadata without decoding status JSON' );
    };

    subtest 'a persisted change under a silent watcher is still seen' => sub {
        $indicators->set_indicator( 'p48-user-status', page_status_icon => 'after' );
        my $decodes_before_changed_request = $status_decodes;
        my $updated_body = $request->();
        ok( $updated_body !~ /\Qbefore\E/, 'the stale indicator data is gone from the response' );
        like( $updated_body, qr/after/, 'the fresh response contains the updated indicator data' );
        is( $status_encodes, 2, 'a changed indicator is serialized once for the new response' );
        is( $payload_builds, 2, 'a changed indicator rebuilds the in-memory payload' );
        cmp_ok( $status_decodes - $decodes_before_changed_request, '>', 0,
            'a changed status returns through the JSON decode and rebuild path' );
    };

    subtest 'a watcher event still invalidates the cached response' => sub {
        $watch_mode = 'event';
        $indicators->set_indicator( 'p48-user-status', page_status_icon => 'third' );
        my $encodes_before = $status_encodes;
        my $updated_body = $request->();
        like( $updated_body, qr/third/, 'an event-reported change reaches the fresh response' );
        is( $status_encodes - $encodes_before, 1,
            'an event-reported change is serialized once for the new response' );
    };

    subtest 'a watcher error disables the watcher and the portable check decides' => sub {
        $watch_mode = 'error';
        $indicators->set_indicator( 'p48-user-status', page_status_icon => 'fourth' );
        my $encodes_before = $status_encodes;
        # The store warns as it disables the watcher; that warning is
        # the product's own report of the fallback, not a failure.
        my $updated_body = $request->();
        like( $updated_body, qr/fourth/, 'a change after a watcher error still reaches the fresh response' );
        is( $status_encodes - $encodes_before, 1,
            'a change after a watcher error is serialized once for the new response' );
        ok( !$indicators->{_indicator_sync_watcher},
            'the failed watcher is removed from the store' );
    };
}

done_testing;

__END__

=pod

=head1 NAME

1109-status-response-silent-watcher.t - a silent watcher cannot hold a persisted status change back

=head1 PURPOSE

Pins the issue 315 contract for the indicator sync: an event-free
watcher poll is never sufficient evidence that the persisted indicator
files are unchanged, so the portable file-signature revalidation is
always the verdict on whether the serialized status response may be
reused.

=head1 WHY IT EXISTS

Build 671's macOS leg failed t/668's persisted-change cluster: the
platform's filesystem events are delivered asynchronously, so a status
change written to disk had not yet produced an event when the next
request polled the watcher, and the sync trusted the silence, skipped
its revalidation, and served the stale response. Timing a real
platform event in a test would be flaky by construction, so this file
scripts the watcher's answers instead and holds the window open
deterministically.

=head1 WHEN TO USE

Run it whenever the indicator sync's freshness logic, the watcher
integration, or the status response cache changes. It is a regression
pin for issue 315, not a benchmark and not a platform probe.

=head1 HOW TO USE

Run it with prove like any other test file. It needs no network, no
real filesystem watcher, and no particular platform: the watcher is a
real Watch object over an injected backend whose poll answers the
fixture controls. The four subtests cover a stable state, a persisted
change under silence, an event-reported change, and a watcher error.

=head1 WHAT USES IT

Nothing in the product uses this file. The test uses
Developer::Dashboard::IndicatorStore, its Watch class with an injected
backend, and the Web::App status route, arranged the way
t/668-problem48-status-response-cache.t arranges them.

=head1 EXAMPLES

    prove -Ilib t/1109-status-response-silent-watcher.t

The silent-watcher subtest is the regression pin: before the fix it
fails exactly as build 671 failed, with the post-change response still
carrying the pre-change indicator data.

=cut
