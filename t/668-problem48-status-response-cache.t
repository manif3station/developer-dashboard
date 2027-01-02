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
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Platform;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

local $ENV{HOME} = tempdir( CLEANUP => 1 );
chdir $ENV{HOME} or die "Unable to enter test HOME '$ENV{HOME}': $!\n";

my $paths = Developer::Dashboard::PathRegistry->new;
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( paths => $paths, files => $files );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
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
# left these counters structurally zero and the stable-zero cell
# green vacuously. The next rename reds here, by name.
ok( Developer::Dashboard::Web::App->can('json_encode'),
    'premise: Web::App json_encode exists to hook' );
ok( Developer::Dashboard::Web::App->can('json_encode_stored'),
    'premise: Web::App json_encode_stored exists to hook' );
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
ok( Developer::Dashboard::Config->can('indicator_collectors'),
    'premise: Config indicator_collectors exists to hook' );
ok( Developer::Dashboard::Config->can('collectors'),
    'premise: Config collectors exists to forbid' );
my $original_json_encode = \&Developer::Dashboard::Web::App::json_encode;
my $original_json_encode_stored = \&Developer::Dashboard::Web::App::json_encode_stored;
my $original_status_decode = Developer::Dashboard::IndicatorStore->can($status_decode_seam);
my $original_page_header_payload = \&Developer::Dashboard::IndicatorStore::page_header_payload;
my $original_indicator_collectors = \&Developer::Dashboard::Config::indicator_collectors;
my $status_encodes = 0;
my $status_decodes = 0;
my $payload_builds = 0;
my $indicator_collector_projections = 0;
my $collector_projection_signatures = 0;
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
    # The collector-job signature is stored JSON since issue 753,
    # so its counter sits on the stored variant, the real seat.
    local *Developer::Dashboard::Web::App::json_encode_stored = sub {
        my ($payload) = @_;
        $collector_projection_signatures++
          if ref($payload) eq 'ARRAY' && @{$payload}
          && ref( $payload->[0] ) eq 'HASH' && exists $payload->[0]{indicator};
        return $original_json_encode_stored->(@_);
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
    local *Developer::Dashboard::Config::indicator_collectors = sub {
        $indicator_collector_projections++;
        return $original_indicator_collectors->(@_);
    };
    local *Developer::Dashboard::Config::collectors = sub {
        die 'The status payload must request only indicator collector declarations';
    };

    my $first_body  = $request->();
    my $decodes_before_stable_request = $status_decodes;
    my $second_body = $request->();
    is( $second_body, $first_body, 'an unchanged status response is byte-identical' );
    is( $status_encodes, 1, 'a stable status request reuses the serialized response body' );
    is( $payload_builds, 1, 'a stable status request skips rebuilding the in-memory payload' );
    is( $status_decodes - $decodes_before_stable_request, 0,
        'a stable status request validates file metadata without decoding status JSON' );

    $indicators->set_indicator( 'p48-user-status', page_status_icon => 'after' );
    my $decodes_before_changed_request = $status_decodes;
    my $updated_body = $request->();
    isnt( $updated_body, $first_body, 'a persisted status change invalidates the serialized response' );
    like( $updated_body, qr/after/, 'the fresh response contains the updated indicator data' );
    is( $status_encodes, 2, 'a changed indicator is serialized once for the new response' );
    is( $payload_builds, 2, 'a changed indicator rebuilds the in-memory payload' );
    cmp_ok( $status_decodes - $decodes_before_changed_request, '>', 0,
        'a changed status returns through the JSON decode and rebuild path' );
    is( $indicator_collector_projections, 1,
        'unchanged config reuses the minimal indicator-collector projection while status data refreshes' );
    is( $collector_projection_signatures, 1,
        'unchanged watched collector config reuses its precomputed collector-job signature' );
}

my $invalid_cache_signal_payload = $app->_page_status_payload( {}, 1 );
is(
    ref($invalid_cache_signal_payload), 'HASH',
    'a non-scalar freshness signal cannot suppress payload generation'
);

$indicators->set_indicator( 'p48-user-status', alias => 'before-summary-change' );
my $first_prompt_summary = $app->_prompt_summary;
like( $first_prompt_summary, qr/before-summary-change/, 'prompt summary includes the current indicator alias' );
is( $app->_prompt_summary, $first_prompt_summary,
    'prompt summary reuses its cached text only after unchanged indicator validation' );
$indicators->set_indicator( 'p48-user-status', alias => 'after-summary-change' );
my $updated_prompt_summary = $app->_prompt_summary;
like( $updated_prompt_summary, qr/after-summary-change/, 'changed indicator data refreshes prompt summary text' );
unlike( $updated_prompt_summary, qr/before-summary-change/, 'refreshed prompt summary drops the prior alias' );

$indicators->set_indicator( 'p48-user-status', alias => 'stale-before-config-change' );
$app->_prompt_summary;
$config->save_global(
    {
        collectors => [
            {
                name      => 'p48-status-cache',
                cwd       => 'home',
                code      => 'return 0;',
                indicator => { name => 'p48-status-cache', icon => 'config-fresh', priority => 1 },
            },
        ],
    }
);
$request->();
my $summary_after_config_sync = $app->_prompt_summary;
like( $summary_after_config_sync, qr/config-fresh/,
    'status-route collector synchronization invalidates an older prompt summary' );

my $body_before_collector_removal = $request->();
like( $body_before_collector_removal, qr/config-fresh/,
    'the status response contains the configured collector before removal' );
like( $app->_prompt_summary, qr/config-fresh/,
    'the prompt summary contains the configured collector before removal' );
$config->save_global( { %{ $config->load_global }, collectors => [] } );
my $body_without_collectors = $request->();
unlike( $body_without_collectors, qr/config-fresh/,
    'removing all collectors removes their managed indicator from the status response' );
unlike( $app->_prompt_summary, qr/config-fresh/,
    'removing all collectors removes their managed indicator from the prompt summary' );
$config->save_global(
    {
        %{ $config->load_global },
        collectors => [
            {
                name      => 'p48-status-cache',
                cwd       => 'home',
                code      => 'return 0;',
                indicator => { name => 'p48-status-cache', icon => 'config-fresh', priority => 1 },
            },
        ],
    }
);
my $body_after_collector_restore = $request->();
like( $body_after_collector_restore, qr/config-fresh/,
    'restoring the same collector configuration restores its managed indicator' );
isnt( $body_after_collector_restore, $body_without_collectors,
    'restoring collectors invalidates the cached empty status response' );
like( $app->_prompt_summary, qr/config-fresh/,
    'restoring collectors invalidates the cached empty prompt summary' );

for my $invalid_signature ( undef, [], '' ) {
    my $ok = eval {
        $indicators->sync_collectors(
            $preseed_jobs,
            collector_jobs_signature => $invalid_signature,
        );
        1;
    };
    ok( !$ok, 'invalid explicit collector-job signatures are rejected' );
    like( $@, qr/collector_jobs_signature must be a non-empty scalar/,
        'invalid collector-job signatures produce an explicit diagnostic' );
}


# Issue 871 (CodeRabbit Major 2): the system menu helper's
# liveness joins the freshness verdict. The payload builder
# reads the standing before it moves a macmenu collector, so a
# helper starting or exiting changes the payload even when the
# collector projection and the indicator files stand unchanged.
# Before the fix the standing was in neither freshness input,
# so both cached surfaces kept serving the response built
# under the old liveness state. These cells stage the standing
# through the lock seam and count payload builds: a flip must
# invalidate each cached path exactly once, and a standing
# that holds must keep the caches serving.
{
    my $lock_path = "$ENV{HOME}/system-menu-helper.lock";
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_path;

    my $write_live_record = sub {
        open my $fh, q{>}, $lock_path or die "Unable to stage helper record '$lock_path': $!\n";
        print {$fh} "$$\n" or die "Unable to write helper record '$lock_path': $!\n";
        close $fh or die "Unable to close helper record '$lock_path': $!\n";
    };

    is( Developer::Dashboard::Platform::system_menu_helper_standing(), 0,
        'premise: no helper stands while the seam record is absent' );

    my $freshness_app = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
        config   => $config,
        pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
        prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators ),
        runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    my $freshness_request = sub {
        my $response = $freshness_app->handle(
            path        => '/system/status',
            query       => '',
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
        );
        is( $response->[0], 200, 'the freshness status endpoint returns success' );
        return $response->[2];
    };

    my $freshness_builds = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::IndicatorStore::page_header_payload = sub {
        $freshness_builds++;
        return $original_page_header_payload->(@_);
    };

    $freshness_request->();
    is( $freshness_builds, 1, 'the first status request builds the payload' );
    $freshness_request->();
    is( $freshness_builds, 1, 'a standing that holds keeps the cached status body serving' );

    $write_live_record->();
    is( Developer::Dashboard::Platform::system_menu_helper_standing(), 1,
        'premise: a live record at the seam reads as a standing helper' );
    $freshness_request->();
    is( $freshness_builds, 2, 'a helper starting invalidates the cached status body exactly once' );
    my $builds_before_standing_hold = $freshness_builds;
    $freshness_request->();
    is( $freshness_builds, $builds_before_standing_hold,
        'the new standing holding keeps the status cache serving' );

    unlink $lock_path or die "Unable to remove helper record '$lock_path': $!\n";
    is( Developer::Dashboard::Platform::system_menu_helper_standing(), 0,
        'premise: removing the record reads as no helper standing' );
    $freshness_request->();
    is( $freshness_builds, 3, 'a helper exiting invalidates the cached status body exactly once' );
    my $builds_before_cleared_hold = $freshness_builds;
    $freshness_request->();
    is( $freshness_builds, $builds_before_cleared_hold,
        'the cleared standing holding keeps the status cache serving' );

    my $summary_builds_before = $freshness_builds;
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $summary_builds_before + 1, 'the first prompt summary builds the payload' );
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $summary_builds_before + 1,
        'a standing that holds keeps the cached prompt summary serving' );

    $write_live_record->();
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $summary_builds_before + 2,
        'a helper starting invalidates the cached prompt summary exactly once' );
    my $builds_before_summary_hold = $freshness_builds;
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $builds_before_summary_hold,
        'the new standing holding keeps the prompt summary cache serving' );

    unlink $lock_path or die "Unable to remove helper record '$lock_path': $!\n";
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $summary_builds_before + 3,
        'a helper exiting invalidates the cached prompt summary exactly once' );
    my $builds_before_summary_cleared_hold = $freshness_builds;
    $freshness_app->_prompt_summary;
    is( $freshness_builds, $builds_before_summary_cleared_hold,
        'the cleared standing holding keeps the prompt summary cache serving' );
}
done_testing;

__END__

=pod

=head1 NAME

668-problem48-status-response-cache.t - test freshness-guarded status-body reuse

=head1 PURPOSE

Verifies that the dashboard may reuse the serialized C</system/status> response
only after collector synchronization proves that the collector configuration,
indicator inventory, and persisted status files are unchanged. The same
freshness contract also gates reuse of the rendered top-chrome prompt summary.
It also proves that removing all collectors and restoring the same configuration
cannot leave either cached response stuck at the empty projection.

=head1 WHY IT EXISTS

The Problem 48 route profile showed JSON response encoding remained on every
stable request after collector planning and status-file reads were cached.
This test protects a final response-body cache without allowing it to hide a
persisted indicator update. It also ensures that a persisted status change
refreshes the response without needlessly rebuilding the configuration-derived
indicator collector projection. Prompt-summary assertions cover matching
reuse, invalidation after an indicator alias changes, and a status-route
collector sync that changes its configured indicator before the next render. A
removal and restoration cycle verifies that the serialized response and prompt
summary caches track collector projection changes even when the restored
configuration matches an older one.

=head1 WHEN TO USE

Run this test after changing C<Web::App::status_response>, the status payload
builder, or the unchanged-result contract of C<IndicatorStore::sync_collectors>.

=head1 HOW TO USE

  prove -lv t/668-problem48-status-response-cache.t

=head1 WHAT USES IT

The test assembles the same web app and indicator store used by dashboard
workers, then requests C</system/status> repeatedly and updates one stored
indicator between requests. It also verifies a validated config snapshot
reuses its collector-job signature rather than serializing the same collector
projection for every status request.

=head1 EXAMPLES

  d2 docker compose -f /tmp/problem48-networkless.yml run --rm --no-deps dev prove -lv t/668-problem48-status-response-cache.t

The first two requests must return identical bytes with one status-body encode;
after changing a persisted indicator, the next response must contain that new
value and perform one new encode. Removing all collectors must omit their managed
indicator; restoring that same collector configuration must return the indicator
again rather than reuse the cached empty response or prompt summary.

=cut
