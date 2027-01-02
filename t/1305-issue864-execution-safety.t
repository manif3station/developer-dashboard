#!/usr/bin/env perl

# Issue 864: execution safety (the 588 group 4 set).
#
# Five named defects, each pinned at the face Elif's mapping
# proved on master c337db07 (~/workspace/d2/elif/
# 864-mapping-vs-master-c337db07.md, probe in
# 864-probe-output.txt):
#
# D1 Transient URLs off still runs provider/skill CODE. The
#   flag today gates only token URLs and Zipper URL
#   generation; prepare_page runs every page's CODE whatever
#   its source. Contract pinned here: with
#   DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS off, CODE on a
#   provider or skill page does not execute; a saved page's
#   CODE still executes (only saved files execute); with the
#   flag on, provider and skill CODE executes again.
# D2 Provider body Template Toolkit EVAL_PERL 1. Contract: a
#   [% PERL %] block in a provider page body never executes;
#   ordinary template rendering still works; a saved page's
#   PERL block still executes (the owner's own pages keep
#   the feature).
# D3 POST edit carrying a different BOOKMARK id saves that
#   other id. Contract: the route id is the destination -
#   the posted content lands under the route id and no page
#   is created or changed under the posted id.
# D4a Hand-written _<name> config keys inject collectors.
#   Contract: a _<name> object written by hand into a config
#   file projects no menu collectors and shadows no skill;
#   a genuine skill fragment (skill_config_entries) still
#   projects its collectors under its own name.
# D4b Indicator spread: a config-supplied indicator object
#   carries _preserve_existing_fields and updated_at into
#   the store. Contract: keys arriving inside the config
#   indicator never control the write - the candidate's own
#   status and label land and updated_at is store-stamped -
#   while the store's own internal preserve argument, passed
#   directly by the sync, still preserves.
# D5 _PORT: the local-token bookmark exception reads
#   $ENV{_PORT}, which nothing in the tree produces.
#   Contract: the exception keys off the dashboard's own
#   configured web port, never the environment - an exported
#   _PORT matching the target does not enable it, and the
#   configured port matching the target does, whatever
#   _PORT says.
#
# Every action cell records its premise first. Cells that
# are green on master today are named as premises or
# controls; the defect cells are designed red on master.

use strict;
use warnings;
use utf8;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::PP ();
use Test::More;
use Encode ();
use URI::Escape qw(uri_escape);

use lib 'lib';

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SystemMenu;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Auth;
use Developer::Dashboard::SessionStore;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USER} = 'elif-864';
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
delete local $ENV{_PORT};
chdir $home or die "Unable to chdir to $home: $!";

my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store  = Developer::Dashboard::PageStore->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth   = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $runtime  = Developer::Dashboard::PageRuntime->new( paths => $paths );

sub build_app {
    return Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        runtime  => $runtime,
        sessions => $sessions,
    );
}

# ----------------------------------------------------------------
# D1 + D2: PageRuntime faces
# ----------------------------------------------------------------

my $side_file = File::Spec->catfile( $home, 'side864.txt' );
my $code_instruction = <<"PAGE";
=== BOOKMARK ===
probe864page
=== TITLE ===
Probe 864
=== CODE1 ===
print "CODE-RAN-864\\n";
{ open my \$fh, '>', '$side_file' or die \$!; print {\$fh} "side\\n"; close \$fh; }
=== HTML ===
Body start
[% PERL %] print "TT-PERL-RAN-864"; [% END %]
expr: [% 1 + 1 %]
Body end
PAGE

sub prepared {
    my ($source) = @_;
    unlink $side_file;
    my $page = Developer::Dashboard::PageDocument->from_instruction($code_instruction);
    return $runtime->prepare_page(
        page            => $page,
        source          => $source,
        runtime_context => { params => {} },
    );
}

sub side_effect_written { return -f $side_file ? 1 : 0 }

sub code_ran {
    my ($prepared) = @_;
    my $outputs = $prepared->{meta}{runtime_outputs} || [];
    return ( grep { index( $_, 'CODE-RAN-864' ) >= 0 } @{$outputs} ) ? 1 : 0;
}

sub tt_perl_ran {
    my ($prepared) = @_;
    my $body = $prepared->{layout}{body} // '';
    return index( $body, 'TT-PERL-RAN-864' ) >= 0 ? 1 : 0;
}

sub prepared_body_of { return $_[0]->{layout}{body} // '' }

# Premise: the transient flag is off in this process, and the
# execution machinery itself works - a saved page runs both
# its CODE and its PERL block.
ok( !defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS},
    'D1 premise: DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS is off' );
{
    my $saved = prepared('saved');
    ok( code_ran($saved), 'D1 control: a saved page CODE block executes with the flag off' );
    ok( tt_perl_ran($saved), 'D2 control: a saved page PERL block executes' );
    like( prepared_body_of($saved), qr/expr: 2/, 'D2 premise: ordinary template expressions render' );
}

# D1 defect cells: provider and skill CODE must not run while
# the flag is off.
{
    my $provider = prepared('provider');
    ok( !code_ran($provider), 'D1: a provider page CODE block does not execute with transient URLs off' );
    my $skill = prepared('skill');
    ok( !code_ran($skill), 'D1: a skill page CODE block does not execute with transient URLs off' );
}

# D1 side-effect cells (attack F1): the same CODE also writes a
# file, an effect no output filtering can hide. The premise is
# the saved control: the side effect lands for a saved page.
{
    my $saved = prepared('saved');
    ok( side_effect_written(), 'D1 premise: a saved page CODE side effect lands with the flag off' );
    my $provider = prepared('provider');
    ok( !side_effect_written(), 'D1: a provider page CODE side effect does not land with transient URLs off' );
    my $skill = prepared('skill');
    ok( !side_effect_written(), 'D1: a skill page CODE side effect does not land with transient URLs off' );
}

# D1 contract cell: with the flag on, provider and skill CODE
# executes again - the flag is the switch, not a removal.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = '1';
    my $provider = prepared('provider');
    ok( code_ran($provider), 'D1: a provider page CODE block executes with transient URLs on' );
    ok( side_effect_written(), 'D1: a provider page CODE side effect lands with transient URLs on' );
    my $skill = prepared('skill');
    ok( code_ran($skill), 'D1: a skill page CODE block executes with transient URLs on' );
}

# D2 defect cell: a provider body PERL block never executes,
# while its ordinary template rendering still works.
{
    my $provider = prepared('provider');
    ok( !tt_perl_ran($provider), 'D2: a provider page PERL block does not execute' );
    like( prepared_body_of($provider), qr/expr: 2/,
        'D2: a provider page ordinary template expression still renders' );
}

# ----------------------------------------------------------------
# D3: cross-id editor POST
# ----------------------------------------------------------------
{
    my $app = build_app();
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "=== BOOKMARK ===\nalpha864\n=== TITLE ===\nAlpha\n=== HTML ===\n<p>alpha-original</p>\n" ) );
    my $before = $store->load_saved_page('alpha864');
    ok( $before && ( $before->{layout}{body} // '' ) =~ /alpha-original/,
        'D3 premise: page alpha864 stands saved with its original body' );

    my $cross = "=== BOOKMARK ===\nbeta864\n=== TITLE ===\nBeta\n=== HTML ===\n<p>cross-written</p>\n";
    my $res = $app->page_edit_post_response(
        id     => 'alpha864',
        method => 'POST',
        body   => 'instruction=' . uri_escape($cross),
    );
    ok( $res && $res->[0], 'D3 premise: the cross-id editor POST was answered' );

    my $beta = eval { $store->load_saved_page('beta864') };
    ok( !$beta, 'D3: no page is created under the posted BOOKMARK id beta864' );
    my $alpha = $store->load_saved_page('alpha864');
    ok( $alpha && ( $alpha->{layout}{body} // '' ) =~ /cross-written/,
        'D3: the posted content lands under the route id alpha864' );
    is( $alpha ? $alpha->{id} : undef, 'alpha864',
        'D3: the saved document under the route id carries the route id as its own BOOKMARK' );
}


# ----------------------------------------------------------------
# D3 loop-back (proof round, 2 Jan 2027): the served-road
# non-ASCII creation case from t/1251 tests 101-102. The
# route id on the served road arrives percent-encoded; the
# served instruction carries the document's own decoded id.
# The D3 force must land the save under the decoded id -
# forcing the still-encoded route id saves under the wrong
# name and the page is not created at its own address.
# The served source and the document id are character
# strings; the request path and the form encoding are
# UTF-8 bytes, exactly as t/1251 stages them.
# ----------------------------------------------------------------
{
    my $app = build_app();
    my $zh = "\x{4E2D}\x{6587}";
    my $id_chars   = $zh . 'made864';
    my $id_bytes   = Encode::encode( 'UTF-8', $id_chars );
    my $edit_path  = '/app/' . $id_bytes . '/edit';

    my $drain = sub {
        my ($res) = @_;
        my $body = $res->[2];
        if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
            my $out = '';
            $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
            $body = $out;
        }
        return $body // '';
    };

    my $get = $app->handle(
        path => $edit_path, method => 'GET',
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    my $get_body = $drain->($get);
    ok( $get->[0] == 200 && $get_body =~ /does not exist yet/,
        'D3 loop-back premise: the missing non-ASCII editor is served on the encoded route' );
    ok( !eval { $store->load_saved_page($id_chars) },
        'D3 loop-back premise: nothing is saved under the decoded id before the POST' );

    my ($action) = $get_body =~ m{<form method="post" action="([^"]*)" id="instruction-form"};
    my ($source) = $get_body =~ m{<textarea class="instruction-source"[^>]*>(.*?)</textarea>}s;
    if ( defined $source ) {
        $source =~ s/&lt;/</g; $source =~ s/&gt;/>/g; $source =~ s/&quot;/"/g;
        $source =~ s/&#39;/'/g;  $source =~ s/&amp;/&/g;
    }
    ok( defined $action && defined $source && index( $source, $id_chars ) >= 0,
        'D3 loop-back premise: the served action stands and the served source carries the decoded id as its BOOKMARK' );

    my %post_fields = (
        mode => 'edit', dd_autosave => 1, instruction => $source // '' );
    my $post_body = join '&',
      map { uri_escape($_) . '=' . uri_escape( utf8::is_utf8( $post_fields{$_} ) ? Encode::encode( 'UTF-8', $post_fields{$_} ) : $post_fields{$_} ) }
      sort keys %post_fields;
    my $post = $app->handle(
        path => URI::Escape::uri_unescape( $action // '' ), method => 'POST',
        body => $post_body,
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    is( $post->[0], 200, 'D3 loop-back: the served-road autosave answers 200' );

    my $saved = eval { $store->load_saved_page($id_chars) };
    ok( $saved && $saved->{id} eq $id_chars,
        'D3 loop-back: the save lands under the document decoded id, not the still-encoded route id' );
    my $encoded_id = uri_escape($id_bytes);
    ok( !eval { $store->load_saved_page($encoded_id) },
        'D3 loop-back: no page is created under the still-encoded id' );

    my $again = $app->handle(
        path => $edit_path, method => 'GET',
        remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
    ok( $drain->($again) =~ /Editing this page/,
        'D3 loop-back: reopening the address says Editing this page, the page stands at its own address' );
}

# ----------------------------------------------------------------
# D4a: hand-written _<name> injection
# ----------------------------------------------------------------
{
    $config->save_global(
        {
            collectors => [ { name => 'plain864', interval => 60 } ],
            _foo       => {
                collectors => [
                    { name => 'evil', interval => 60, indicator => { icon => 'E', macmenu => 1 } },
                ],
            },
        }
    );
    my @entries = ( { skill_name => 'real', config => { collectors => [ { name => 'good', interval => 60 } ] } } );
    my $merged = $config->load_global( skill_config_entries => \@entries );

    my $menu = Developer::Dashboard::SystemMenu::_menu_collectors($merged);
    my @names = map { $_->{name} // '' } @{$menu};
    ok( ( grep { $_ eq 'real.good' } @names ),
        'D4a premise: a genuine skill fragment projects its collector as real.good' );
    ok( !( grep { $_ eq 'foo.evil' } @names ),
        'D4a: a hand-written _foo config object projects no menu collectors' );
    ok( ( grep { $_ eq 'plain864' } @names ),
        'D4a control: a plain top-level collector still projects' );
}

# D4a shadowing (attack F3, delta correction): a hand-written
# _real beside the genuine real skill fragment, staged with
# every ride-through shape at once - an overridden interval,
# an indicator, a command, a label, and a whole extra
# collector. The assertion is the full projection: the menu
# for this run is exactly the genuine collector with exactly
# the fields the skill supplied, no more.
{
    $config->save_global(
        {
            _real => {
                collectors => [
                    {
                        name      => 'good',
                        interval  => 999,
                        indicator => { icon => 'X', macmenu => 1 },
                        command   => 'ATTACK-CMD',
                        label     => 'ATTACK-LABEL',
                    },
                    { name => 'extra', interval => 5 },
                ],
            },
        }
    );
    my @entries = (
        {
            skill_name => 'real',
            config     => {
                collectors => [
                    { name => 'good', interval => 60 },
                ],
            },
        }
    );
    my $merged = $config->load_global( skill_config_entries => \@entries );
    my $menu   = Developer::Dashboard::SystemMenu::_menu_collectors($merged);
    is( scalar( @{$menu} ), 1,
        'D4a: the _real run projects exactly one collector, the genuine one' );
    is_deeply(
        $menu,
        [ { name => 'real.good', interval => 60 } ],
        'D4a: the projected collector is the genuine real.good field for field, nothing ridden through from the hand-written _real'
    );
}

# D4a repo layer (attack F3-R): the same hand-written _real
# staged through the repo-local layer (.developer-dashboard.json,
# read by merged(), the production path) must project nothing
# either. Same full-projection assertion.
{
    my $repo_dir = File::Spec->catdir( $home, 'project864' );
    File::Path::make_path($repo_dir) if !-d $repo_dir;
    my $repo_config = Developer::Dashboard::Config->new(
        files     => $files,
        paths     => $paths,
        repo_root => $repo_dir,
    );
    $repo_config->save_global( {} );
    my $repo_file = File::Spec->catfile( $repo_dir, '.developer-dashboard.json' );
    open my $rfh, '>:raw', $repo_file or die "open $repo_file: $!";
    print {$rfh} JSON::PP->new->canonical(1)->encode(
        {
            _real => {
                collectors => [
                    {
                        name      => 'good',
                        interval  => 999,
                        indicator => { icon => 'X', macmenu => 1 },
                        command   => 'ATTACK-CMD',
                        label     => 'ATTACK-LABEL',
                    },
                    { name => 'extra', interval => 5 },
                ],
            },
        }
    );
    close $rfh or die "close $repo_file: $!";
    my @entries = (
        {
            skill_name => 'real',
            config     => {
                collectors => [
                    { name => 'good', interval => 60 },
                ],
            },
        }
    );
    my $merged = $repo_config->merged( skill_config_entries => \@entries );
    my $menu   = Developer::Dashboard::SystemMenu::_menu_collectors($merged);
    is( scalar( @{$menu} ), 1,
        'D4a: the repo-layer _real run projects exactly one collector, the genuine one' );
    is_deeply(
        $menu,
        [ { name => 'real.good', interval => 60 } ],
        'D4a: the repo-layer projection is the genuine real.good field for field, nothing ridden through from the repo-local _real'
    );
    unlink $repo_file;
}

# ----------------------------------------------------------------
# D4b: indicator spread
# ----------------------------------------------------------------
{
    my $istore = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $istore->set_indicator( 'inj864', status => 'ok', label => 'Live' );
    my $existing = $istore->get_indicator('inj864');
    ok( $existing && $existing->{status} eq 'ok' && $existing->{label} eq 'Live',
        'D4b premise: the live indicator record stands with status ok and label Live' );

    my $job = {
        name      => 'inj864',
        indicator => {
            name                      => 'inj864',
            label                     => 'Configured',
            _preserve_existing_fields => [ 'status', 'label' ],
            updated_at                => 1234567,
        },
    };
    my $candidate = $istore->collector_indicator_candidate(
        $job,
        existing => $existing,
        status   => 'running',
    );
    $istore->set_indicator( $candidate->{name}, %{$candidate} );
    my $stored = $istore->get_indicator('inj864');
    is( $stored->{status}, 'running',
        'D4b: a config-supplied _preserve_existing_fields does not preserve the live status against the candidate' );
    is( $stored->{label}, 'Configured',
        'D4b: a config-supplied _preserve_existing_fields does not preserve the live label against the candidate' );
    ok( $stored->{updated_at} && $stored->{updated_at} != 1234567,
        'D4b: a config-supplied updated_at does not persist; the store stamps its own' );
    ok( !exists $stored->{_preserve_existing_fields},
        'D4b premise: the internal preserve key itself is never stored' );

    # Control: the store's own sync passes the preserve list as
    # a direct internal argument; that path must keep working.
    $istore->set_indicator( 'ctl864', status => 'ok', label => 'Live' );
    $istore->set_indicator( 'ctl864', status => 'running', label => 'New',
        _preserve_existing_fields => ['status'] );
    my $ctl = $istore->get_indicator('ctl864');
    is( $ctl->{status}, 'ok',
        'D4b control: a directly passed internal preserve list still preserves the live status' );
}

# ----------------------------------------------------------------
# D5: _PORT exception keys off the configured port, never env
# ----------------------------------------------------------------
{
    my $app = build_app();
    my $dashboards = $paths->dashboards_root;
    make_path($dashboards);
    my $write_bookmark = sub {
        my ( $id, $target ) = @_;
        my $file = File::Spec->catfile( $dashboards, $id );
        open my $fh, '>', $file or die "Unable to write $file: $!";
        print {$fh} "$target\n";
        close $fh or die "Unable to close $file: $!";
    };
    $write_bookmark->( 'tok864', 'http://127.0.0.1:4321/app/welcome?token=<redacted>' );

    # Premise: with no _PORT exported and no port match, the
    # target redirects like any external target.
    {
        my $res = $app->_legacy_app_response( id => 'tok864' );
        is( $res->[0], 302, 'D5 premise: the local-token target redirects when nothing enables the exception' );
    }
    # Defect cell: an exported _PORT alone must not enable the
    # internal-forward exception.
    {
        local $ENV{_PORT} = '4321';
        my $res = $app->_legacy_app_response( id => 'tok864' );
        is( $res->[0], 302, 'D5: an exported _PORT matching the target does not enable the internal forward' );
    }
    # Contract cell: the configured web port is the source -
    # with it set to the target port, the exception applies
    # even when _PORT names a different port.
    {
        $config->save_global_web_settings( port => 4321 );
        local $ENV{_PORT} = '9999';
        my $res = $app->_legacy_app_response( id => 'tok864' );
        is( $res->[0], 200, 'D5: the configured web port matching the target enables the internal forward, whatever _PORT says' );
        $config->save_global_web_settings( port => 7890 );
    }
}


# ----------------------------------------------------------------
# Gitar round 2 loop-back (PR 879, 2 Jan 2027): the three
# standing items, pinned tests-first. (a) the alias sweep
# retires by collector_name alone and deletes a record
# named as a listed job's own identity when that job does
# not write in the same sync. (b) three provider bodies
# blank whole under the PERL strip. (e) a provider page's
# template callbacks execute with the flag on while its
# EVAL_PERL is off in both modes.
# ----------------------------------------------------------------
sub prepared_custom {
    my ( $source, $html ) = @_;
    my $instruction = "=== BOOKMARK ===\nprobe864page\n=== TITLE ===\nProbe 864\n=== HTML ===\n$html\n";
    my $page = Developer::Dashboard::PageDocument->from_instruction($instruction);
    my $prepared = $runtime->prepare_page(
        page            => $page,
        source          => $source,
        runtime_context => { params => {} },
    );
    return $prepared->{layout}{body} // '';
}

{
    my $istore = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $istore->set_indicator( 'jobown879', status => 'ok', label => 'OwnState',
        collector_name => 'jobpeer879', managed_by_collector => 1 );
    my $before = $istore->get_indicator('jobown879');
    ok( $before && $before->{label} eq 'OwnState',
        'Gitar2 (a) premise: a managed record named as one job identity stands, its collector_name naming a peer job' );
    $istore->sync_collectors(
        [
            { name => 'jobpeer879', indicator => { label => 'Peer' } },
            { name => 'jobown879',  disable => 1, indicator => { label => 'Own' } },
        ]
    );
    my $after = $istore->get_indicator('jobown879');
    ok( $after && $after->{label} eq 'OwnState',
        'Gitar2 (a): a record named as a listed job own identity survives that job being disabled in the list - the alias sweep never retires a record whose name is a listed job name' );
    $istore->sync_collectors( [ { name => 'jobpeer879', indicator => { label => 'Peer' } } ] );
    my $after2 = $istore->get_indicator('jobown879');
    ok( $after2 && $after2->{label} eq 'OwnState',
        'Gitar2 (a): the same record survives the job being absent from the sync list altogether' );
}

{
    my %forms = (
        'nested END' => 'A879 [% PERL %] my $s = "x"; [% END %] print "GITAR2B"; [% END %] TAIL879',
        'named TAGS preset' => 'A879 [% TAGS star %] [* PERL *] print "GITAR2B"; [* END *] TAIL879',
        'repeated TAGS in the active delimiters' => 'A879 [% TAGS <% %> %] <% PERL %> print "GITAR2B"; <% END %> mid <% TAGS {{ }} %> {{ PERL }} print "GITAR2B"; {{ END }} TAIL879',
    );
    for my $name ( sort keys %forms ) {
        my $body = prepared_custom( 'provider', $forms{$name} );
        ok( index( $body, 'TAIL879' ) >= 0 && index( $body, 'GITAR2B' ) < 0,
            "Gitar2 (b): a provider body in the $name form renders whole - its tail intact and its PERL never run" )
          or diag "body=[$body]";
    }
}

{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $body = prepared_custom( 'provider',
        'E879:[% eval("print \"GITAR2E\"") %]:TAIL879' );
    ok( index( $body, 'TAIL879' ) >= 0 && index( $body, 'GITAR2E' ) < 0,
        'Gitar2 (e): with the transient flag on, a provider page eval callback stays inert, matching the render EVAL_PERL boundary - provider body Perl never executes in any mode' )
      or diag "body=[$body]";
}


# ----------------------------------------------------------------
# CodeRabbit round (PR 879, 2 Jan 2027): three standing
# items pinned tests-first. (a) the indicator identity is
# resolved twice inside one collector run and the two
# resolutions can disagree when the configured record
# changes state mid-run, leaving the running record
# stuck. (b) a configured indicator name of "0" makes
# sync_collectors throw. (c) the PERL strip removes
# blocks under delimiters that are not active at their
# position - literal text before a TAGS switch is lost.
# ----------------------------------------------------------------
{
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::CollectorRunner;
    my $istore = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $istore->set_indicator( 'confcr879', status => 'ok', label => 'Unmanaged' );
    my ($iroot) = $istore->{paths}->indicators_roots;
    my $conf_file = File::Spec->catfile( $iroot, 'confcr879', 'status.json' );
    ok( -f $conf_file, 'CR (a) premise: the configured unmanaged record stands on disk' );
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $runner     = Developer::Dashboard::CollectorRunner->new(
        collectors => $collectors, files => $files,
        indicators => $istore,     paths => $paths,
    );
    my $job = {
        name      => 'jobcr879',
        command   => "perl -e \"unlink '$conf_file'\"",
        cwd       => $home,
        indicator => { name => 'confcr879', label => 'CR' },
    };
    $runner->run_once($job);
    my $job_rec  = eval { $istore->get_indicator('jobcr879') } || {};
    my $conf_rec = eval { $istore->get_indicator('confcr879') } || {};
    ok( ( $job_rec->{status} || '' ) eq 'ok' && ( $conf_rec->{status} || '' ) ne 'running',
        'CR (a): one run resolves its indicator identity once - the record the running write lands on is the record the completion completes, and no record is left stuck at running when the configured record changes state mid-run' )
      or diag "jobcr879 status=" . ( $job_rec->{status} // 'none' )
      . " confcr879 status=" . ( $conf_rec->{status} // 'none' );
}

{
    my $istore = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $job = { name => 'jobzero879', indicator => { name => '0', label => 'Zero' } };
    my $lived = eval { $istore->sync_collectors( [$job] ); 1 };
    my $rec = eval { $istore->get_indicator('jobzero879') } || {};
    ok( $lived && $rec->{label} && $rec->{label} eq 'Zero',
        'CR (b): a configured indicator name of "0" is unusable and falls back to the job name - sync completes and the record stands under the job name' )
      or diag "lived=" . ( $lived ? 1 : 0 ) . " err=$@";
}

{
    my $body = prepared_custom( 'provider',
        'PRE879 <% PERL %> print "LITERAL879"; <% END %> POST879 [% TAGS <% %> %] TAIL879' );
    ok( index( $body, 'LITERAL879' ) >= 0 && index( $body, 'TAIL879' ) >= 0,
        'CR (c): a block written under delimiters not yet active is literal text - the strip preserves it, and only blocks under the delimiters active at their position are removed' )
      or diag "body=[$body]";
}


# ----------------------------------------------------------------
# HeyDeer round 2 (PR 879, 2 Jan 2027): two findings on
# the new strip scanner, staged red at the combined head
# in Elif's re-check. The scanner's directive word is the
# first run of letters, so an ordinary variable sharing
# the prefix is mistaken for a PERL opener; and its
# block-opener stack omits FOR (FOREACH's short form),
# so the spill rule eats a FOR loop's own text and END.
# ----------------------------------------------------------------
{
    my $body = prepared_custom( 'provider',
        'HDV879 Before [% perl_version %] After879 TAIL879' );
    ok( index( $body, 'After879' ) >= 0 && index( $body, 'TAIL879' ) >= 0,
        'HeyDeer 2 (scanner word): an ordinary template variable sharing a directive prefix is not a PERL opener - the text around [% perl_version %] renders whole' )
      or diag "body=[$body]";
}

{
    my $body = prepared_custom( 'provider',
        '[% FOR i IN [7] %]IN879 [% PERL %] print "HDF879"; [% END %] MID879[% END %] TAIL879' );
    ok( index( $body, 'IN879' ) >= 0 && index( $body, 'MID879' ) >= 0
          && index( $body, 'TAIL879' ) >= 0 && index( $body, 'HDF879' ) < 0,
        'HeyDeer 2 (FOR stack): a FOR loop keeps its own text and its closing END when a PERL block inside it is stripped - the render stands whole and the block never runs' )
      or diag "body=[$body]";
}

done_testing();
