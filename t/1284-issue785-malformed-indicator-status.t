use strict;
use warnings;
use utf8;

# t/1284-issue785-malformed-indicator-status.t
#
# Issue 785: a malformed indicators/<name>/status.json (derived
# state) is silently skipped on the list road and fatal, with a
# raw JSON::XS error naming no file, on every direct, write,
# sync and refresh road - and because every write re-reads it
# strictly first, the product cannot heal it. A configured
# collector's malformed indicator stands a 500 on /system/status
# and indicator page chrome and kills d2 indicator list/set
# until a human deletes the file. Valid non-hash JSON kills the
# list road itself. Ryan's ruling: forgiving and self-healing,
# like the collector twin - a missing, unreadable-as-JSON or
# non-hash status file reads exactly as missing on every road,
# write roads overwrite it with valid state, and no raw parser
# text reaches any surface. A valid file and a real IO error
# behave exactly as today: forgiving covers the decode, never
# the read.
#
# Roads staged here, each judged separately: get and list and
# page payload and the real prompt render for every malformed
# shape beside a valid control; set, mark_stale, single-root
# and multi-root configured sync, the persistent sync bytes
# cache (fresh and hit), refresh-core; the real /system/status
# route handler over a malformed configured indicator, twice;
# and the real CLI helper for indicator list, set and
# refresh-core, and a collector declared in the temp home's
# own config whose truncated indicator the helper must sync
# and list composed. The full web server and browser chrome are not
# staged - status_response is the route handler the 500 came
# from, named in the record, never claimed as a live server.

use Capture::Tiny qw(capture);
use Config ();
use Cwd qw(abs_path getcwd);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp ();
use FindBin qw($RealBin);
use Test::More tests => 84;

my $REPO = abs_path( File::Spec->catdir( $RealBin, File::Spec->updir ) );
use lib File::Spec->catdir( abs_path( File::Spec->catdir( $RealBin, File::Spec->updir ) ), 'lib' );

use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_decode_stored);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;

sub tempdir {
    my $path = File::Temp::tempdir(@_);
    return abs_path($path) // $path;
}

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = tempdir( CLEANUP => 1 );
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
# CodeRabbit PR787: an inherited overlay stands first in config
# lookup (PathRegistry config_roots), so a caller's overlay could
# redefine this fixture's collectors in the child CLI.
local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
local $ENV{TMUX};
delete $ENV{TMUX};
my $original_cwd = getcwd();
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my ($root) = $paths->indicators_roots;

sub _store { return Developer::Dashboard::IndicatorStore->new( paths => $paths ) }

sub _spit {
    my ( $file, $content ) = @_;
    my ( $volume, $dir ) = File::Spec->splitpath($file);
    make_path($dir);
    open my $fh, '>:raw', $file or die "Unable to write $file: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $file: $!";
    return $file;
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or return undef;
    local $/;
    my $raw = <$fh>;
    close $fh;
    return defined $raw ? $raw : '';
}

sub _status_file {
    my ( $name, $in_root ) = @_;
    return File::Spec->catfile( $in_root || $root, $name, 'status.json' );
}

# One attempt, judged whole: the result, the death if any, and
# every warning, so raw parser text cannot hide in any of them.
sub _attempt {
    my ($code) = @_;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $result = eval { $code->() };
    my $error  = $@;
    return ( $result, defined $error ? "$error" : '', join( '', @warnings ) );
}

my $RAW = qr/JSON::XS|malformed JSON|unexpected end of string|garbage after JSON
  |character offset|Not a HASH reference|Can't use string/x;

sub _clean {
    my ( $error, $warnings ) = @_;
    return $error eq '' && $warnings !~ $RAW;
}

# Names from a sync result, never dying on a result a wrong
# fix failed to return: that cell must red, not end the file.
sub _result_names {
    my ($result) = @_;
    return () if ref($result) ne 'HASH' || ref( $result->{indicators} ) ne 'ARRAY';
    return map { ref($_) eq 'HASH' ? ( $_->{name} || '' ) : '' } @{ $result->{indicators} };
}

sub _diag_attempt {
    my ( $label, $error, $warnings ) = @_;
    diag("$label error=[$error] warnings=[$warnings]") if $error ne '' || $warnings =~ $RAW;
    return;
}

# Premises and the valid control every malformed cell stands
# beside. The icon is a distinctive pair so the prompt cell
# judges the control itself, not a letter in a temp path.
_store()->set_indicator(
    'good',
    label => 'Good', icon => 'ZQ', status => 'ok',
    priority => 10, prompt_visible => 1,
);
ok( !defined _store()->get_indicator('never-existed'),
    'premise: a missing indicator reads as undef, the shape malformed must equal' );
is( _store()->get_indicator('good')->{label}, 'Good',
    'premise: the valid control indicator stands and reads back' );

# Part A: every malformed shape, on get, list, page payload
# and the real prompt, beside the control. One name rewritten
# per shape and a fresh store per road, so no shape masks the
# next and no cache answers for the file.
my @shapes = (
    [ empty        => '' ],
    [ whitespace   => "  \n\t\n" ],
    [ truncated    => '{"name":"bad","status":"ok","label":"Ba' ],
    [ 'not-json'   => 'not json at all' ],
    [ trailing     => '{"name":"bad","status":"ok"} garbage' ],
    [ array        => '[]' ],
    [ string       => '"x"' ],
    [ number       => '42' ],
    [ boolean      => 'true' ],
    [ null         => 'null' ],
);
for my $shape (@shapes) {
    my ( $name, $bytes ) = @{$shape};
    _spit( _status_file('bad'), $bytes );

    my ( $got, $error, $warnings ) = _attempt( sub { _store()->get_indicator('bad') } );
    ok( !defined $got && _clean( $error, $warnings ),
        "$name: get_indicator reads exactly as missing, no death, no raw parser text" )
      or _diag_attempt( "$name get", $error, $warnings );

    my ( $listed, $lerror, $lwarnings ) =
      _attempt( sub { [ map { $_->{name} } _store()->list_indicators ] } );
    is_deeply( $listed, ['good'],
        "$name: list_indicators keeps the control alone and does not die" )
      or _diag_attempt( "$name list", $lerror, $lwarnings );
    ok( _clean( $lerror, $lwarnings ), "$name: the list road carries no raw parser text" );

    my ( $payload, $perror, $pwarnings ) =
      _attempt( sub { _store()->page_header_payload } );
    ok(
        _clean( $perror, $pwarnings )
          && ref($payload) eq 'HASH'
          && ref( $payload->{array} ) eq 'ARRAY'
          && join( ',', map { ref($_) eq 'HASH' ? ( $_->{prog} || '' ) : '' } @{ $payload->{array} } ) eq 'good',
        "$name: the page payload renders the control alone"
    ) or _diag_attempt( "$name payload", $perror, $pwarnings );

    my ( $prompt, $rerror, $rwarnings ) = _attempt(
        sub {
            Developer::Dashboard::Prompt->new( paths => $paths, indicators => _store() )
              ->render( jobs => 0, cwd => $home );
        }
    );
    ok( _clean( $rerror, $rwarnings ) && defined $prompt && index( $prompt, 'ZQ' ) >= 0,
        "$name: the prompt renders with the control standing" )
      or _diag_attempt( "$name prompt", $rerror, $rwarnings );
}

# Part B: healing. Every write road succeeds over a malformed
# file and leaves valid JSON that reads back as written.
{
    _spit( _status_file('bad'), '{"name":"bad","status":"ok","label":"Ba' );
    my ( $written, $error, $warnings ) = _attempt(
        sub {
            _store()->set_indicator(
                'bad',
                label => 'Healed', icon => 'H', status => 'ok',
                priority => 20, prompt_visible => 1,
            );
        }
    );
    my ($fresh) = _attempt( sub { _store()->get_indicator('bad') } );
    ok(
        _clean( $error, $warnings )
          && ref($written) eq 'HASH'
          && ref($fresh) eq 'HASH'
          && $fresh->{label} eq 'Healed'
          && $fresh->{status} eq 'ok'
          && ref( json_decode_stored( _slurp( _status_file('bad') ) ) ) eq 'HASH',
        'set_indicator heals a truncated file in place and a fresh read returns the written state'
    ) or _diag_attempt( 'set truncated', $error, $warnings );

    _spit( _status_file('bad'), '[]' );
    my ( $written2, $error2, $warnings2 ) = _attempt(
        sub {
            _store()->set_indicator( 'bad',
                label => 'Healed Two', status => 'ok', _preserve_existing_fields => [qw(status updated_at)] );
        }
    );
    my ($fresh2) = _attempt( sub { _store()->get_indicator('bad') } );
    ok( _clean( $error2, $warnings2 ) && ref($fresh2) eq 'HASH' && $fresh2->{label} eq 'Healed Two',
        'set_indicator with preserve fields heals a non-hash file, the uncached re-read included' )
      or _diag_attempt( 'set array', $error2, $warnings2 );

    _spit( _status_file('bad'), 'not json' );
    my ( $stale, $serror, $swarnings ) = _attempt( sub { _store()->mark_stale('bad') } );
    my $stale_missing = _store()->mark_stale('never-existed');
    ok( !defined $stale && !defined $stale_missing && _clean( $serror, $swarnings ),
        'mark_stale over a malformed file equals mark_stale over a missing one' )
      or _diag_attempt( 'mark_stale', $serror, $swarnings );
    remove_tree( File::Spec->catdir( $root, 'bad' ) );
}

# Configured sync, single root: truncated and non-hash, the
# control beside them, then the cache roads in one store.
{
    _spit( _status_file('scoll-ind'), '{"name":"scoll-ind",' );
    my $jobs = [ { name => 'scoll', indicator => { name => 'scoll-ind', label => 'S Coll', icon => 'S' } } ];
    my ( $sync, $error, $warnings ) = _attempt(
        sub { _store()->sync_collectors( $jobs, return_indicators => 1 ) } );
    my ($record) = _attempt( sub { _store()->get_indicator('scoll-ind') } );
    ok(
        _clean( $error, $warnings )
          && ref($record) eq 'HASH'
          && $record->{managed_by_collector}
          && $record->{collector_name} eq 'scoll'
          && $record->{label} eq 'S Coll'
          && grep( { $_ eq 'good' } _result_names($sync) ),
        'single-root configured sync heals a truncated indicator and keeps the control'
    ) or _diag_attempt( 'sync truncated', $error, $warnings );

    _spit( _status_file('acoll-ind'), '[]' );
    my $ajobs = [ { name => 'acoll', indicator => { name => 'acoll-ind', label => 'A Coll', icon => 'A' } } ];
    my ( undef, $aerror, $awarnings ) =
      _attempt( sub { _store()->sync_collectors( $ajobs, return_indicators => 1 ) } );
    my ($arecord) = _attempt( sub { _store()->get_indicator('acoll-ind') } );
    ok( _clean( $aerror, $awarnings ) && ref($arecord) eq 'HASH' && $arecord->{label} eq 'A Coll',
        'single-root configured sync heals a non-hash indicator' )
      or _diag_attempt( 'sync array', $aerror, $awarnings );
    # Whatever the verdict, no malformed file may mask a later cell.
    remove_tree( File::Spec->catdir( $root, 'scoll-ind' ), File::Spec->catdir( $root, 'acoll-ind' ) );

    # One store through valid, unchanged, corrupted: the
    # persistent bytes cache must neither serve the stale valid
    # bytes past a change nor die decoding the fresh malformed
    # ones, and the unchanged fast path must stay byte-exact.
    my $store = _store();
    my $cjobs = [ { name => 'ccoll', indicator => { name => 'ccoll-ind', label => 'C Coll', icon => 'C' } } ];
    $store->sync_collectors( $cjobs, return_indicators => 1, return_unchanged => 1 );
    my $valid_bytes = _slurp( _status_file('ccoll-ind') );
    my $again = $store->sync_collectors( $cjobs, return_indicators => 1, return_unchanged => 1 );
    ok( $again->{unchanged} && _slurp( _status_file('ccoll-ind') ) eq $valid_bytes,
        'control: a valid configured indicator takes the unchanged fast path, bytes exact' );

    _spit( _status_file('ccoll-ind'), '{"name":"ccoll-ind","status":"ok",' );
    my ( $healed, $herror, $hwarnings ) = _attempt(
        sub { $store->sync_collectors( $cjobs, return_indicators => 1, return_unchanged => 1 ) } );
    my ($hrecord) = _attempt( sub { _store()->get_indicator('ccoll-ind') } );
    ok(
        _clean( $herror, $hwarnings )
          && ref($hrecord) eq 'HASH'
          && $hrecord->{label} eq 'C Coll'
          && grep( { $_ eq 'ccoll-ind' } _result_names($healed) ),
        'the same store sees the corruption past its bytes cache and heals it on sync'
    ) or _diag_attempt( 'sync cache corrupt', $herror, $hwarnings );

    # The cache-hit decode: a malformed unconfigured file is
    # read into the persistent bytes cache by one sync and
    # decoded from those cached bytes by the next.
    _spit( _status_file('cache-bad'), '[]' );
    _spit( _status_file('cache-trunc'), '{"name":"cache-trunc",' );
    my ( undef, $c1error, $c1warnings ) =
      _attempt( sub { $store->sync_collectors( $cjobs, return_indicators => 1 ) } );
    my ( $second, $c2error, $c2warnings ) =
      _attempt( sub { $store->sync_collectors( $cjobs, return_indicators => 1 ) } );
    ok(
        _clean( $c1error, $c1warnings )
          && _clean( $c2error, $c2warnings )
          && grep( { $_ eq 'good' } _result_names($second) )
          && !grep( { /\Acache-/ } _result_names($second) ),
        'malformed bytes served from the persistent sync cache read as missing on the next sync'
    ) or _diag_attempt( 'sync cache hit', "$c1error $c2error", "$c1warnings $c2warnings" );
    remove_tree( File::Spec->catdir( $root, 'cache-bad' ), File::Spec->catdir( $root, 'cache-trunc' ) );
}

# refresh-core over a malformed legacy docker, project and git.
{
    _spit( _status_file('docker'),  '{"name":"docker",' );
    _spit( _status_file('project'), 'not json at all' );
    _spit( _status_file('git'),     '[]' );
    my ( $items, $error, $warnings ) =
      _attempt( sub { _store()->refresh_core_indicators( cwd => $home ) } );
    my ($project) = _attempt( sub { _store()->get_indicator('project') } );
    my ($git) = _attempt( sub { _store()->get_indicator('git') } );
    ok(
        _clean( $error, $warnings )
          && ref($items) eq 'ARRAY'
          && ref($project) eq 'HASH' && defined $project->{status}
          && ref($git) eq 'HASH' && ( $git->{label} || '' ) =~ /\AGit/
          && ref( json_decode_stored( _slurp( _status_file('project') ) ) ) eq 'HASH',
        'refresh_core_indicators succeeds over malformed docker, project and git and heals what it writes'
    ) or _diag_attempt( 'refresh-core', $error, $warnings );
    remove_tree( map { File::Spec->catdir( $root, $_ ) } qw(docker project git) );
}

# Part C: no standing 500. The real /system/status route
# handler, a configured collector whose indicator is truncated,
# requested twice in one app so a cache cannot answer the
# second request for a file the first one failed on.
{
    require Developer::Dashboard::Web::App;
    _spit( _status_file('wcoll-ind'), '{"name":"wcoll-ind","status":"ok",' );
    my $config = bless {}, 'Issue785Config';
    my $app = bless {
        prompt => Developer::Dashboard::Prompt->new( paths => $paths, indicators => _store() ),
        config => $config,
    }, 'Developer::Dashboard::Web::App';
    my ( $first, $error, $warnings )  = _attempt( sub { $app->status_response } );
    my ( $second, $error2, $warnings2 ) = _attempt( sub { $app->status_response } );
    my $body = ref($second) eq 'ARRAY' ? ( $second->[2] || '' ) : '';
    ok(
        _clean( $error, $warnings ) && _clean( $error2, $warnings2 )
          && ref($first) eq 'ARRAY' && $first->[0] == 200
          && ref($second) eq 'ARRAY' && $second->[0] == 200
          && $body !~ $RAW
          && index( $body, 'wcoll-ind' ) >= 0
          && index( $body, 'good' ) >= 0,
        'the /system/status route answers 200 twice over a malformed configured indicator, control standing'
    ) or _diag_attempt( 'status route', "$error $error2", "$warnings $warnings2" );
    remove_tree( File::Spec->catdir( $root, 'wcoll-ind' ) );
}

# The real CLI helper: list over a non-hash file (the shape
# that kills the list road itself), set over a truncated one,
# refresh-core over a malformed project.
{
    my $core = File::Spec->catfile( $REPO, 'share', 'private-cli', '_dashboard-core' );
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $sep = $Config::Config{path_sep};
    local $ENV{PERL5LIB} = join $sep,
      grep { defined && length }
      ( File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
        $ENV{PERL5LIB} );
    my $run_cli = sub {
        my (@args) = @_;
        my ( $out, $err, $exit ) = capture { system( $^X, $core, @args ) };
        return ( $out, $err, $exit );
    };

    _spit( _status_file('cli-bad'), '[]' );
    my ( $out, $err, $exit ) = $run_cli->( 'indicator', 'list' );
    my $listed = eval { json_decode_stored($out) };
    ok(
        $exit == 0 && $err !~ $RAW && $out !~ $RAW
          && ref($listed) eq 'ARRAY'
          && grep( { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq 'good' } @{$listed} )
          && !grep( { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq 'cli-bad' } @{$listed} ),
        'd2 indicator list exits clean over a non-hash status file, control standing'
    ) or diag("cli list exit=$exit err=[$err] out=[" . substr( $out, 0, 200 ) . ']');

    _spit( _status_file('cli-bad'), '{"name":"cli-bad",' );
    my ( $sout, $serr, $sexit ) = $run_cli->( 'indicator', 'set', 'cli-bad', 'CliHealed', 'N', 'ok' );
    my ($cli_record) = _attempt( sub { _store()->get_indicator('cli-bad') } );
    ok(
        $sexit == 0 && $serr !~ $RAW
          && ref($cli_record) eq 'HASH' && $cli_record->{label} eq 'CliHealed',
        'd2 indicator set heals a truncated status file'
    ) or diag("cli set exit=$sexit err=[$serr]");

    _spit( _status_file('project'), '{"name":"project",' );
    my ( $rout, $rerr, $rexit ) = $run_cli->( 'indicator', 'refresh-core', $home );
    my ($cli_project) = _attempt( sub { _store()->get_indicator('project') } );
    ok( $rexit == 0 && $rerr !~ $RAW && ref($cli_project) eq 'HASH',
        'd2 indicator refresh-core exits clean over a malformed project indicator' )
      or diag("cli refresh exit=$rexit err=[$rerr]");

    # The configured CLI road whole, the ticket's CLI death: a
    # collector declared in the temp home's own config.json, its
    # indicator truncated, then the real helper - config loading,
    # _sync_configured_collector_indicators before the list, and
    # the list itself composed in one process. The healed record
    # carrying the config label and its collector proves the
    # config was truly loaded; an unconfigured file could never
    # earn either.
    my $config_file =
      File::Spec->catfile( $home, '.developer-dashboard', 'config', 'config.json' );
    _spit( $config_file,
        '{"collectors":[{"name":"kcoll","code":"return 0;","cwd":"home",'
          . '"indicator":{"name":"kcoll-ind","label":"K Coll","icon":"K"}}]}' );
    _spit( _status_file('kcoll-ind'), '{"name":"kcoll-ind","status":"ok",' );
    my ( $kout, $kerr, $kexit ) = $run_cli->( 'indicator', 'list' );
    my $klisted = eval { json_decode_stored($kout) };
    my ($krecord) = _attempt( sub { _store()->get_indicator('kcoll-ind') } );
    ok(
        $kexit == 0 && $kerr !~ $RAW && $kout !~ $RAW
          && ref($klisted) eq 'ARRAY'
          && grep( { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq 'kcoll-ind' } @{$klisted} )
          && grep( { ref($_) eq 'HASH' && ( $_->{name} || '' ) eq 'good' } @{$klisted} )
          && ref($krecord) eq 'HASH'
          && $krecord->{label} eq 'K Coll'
          && $krecord->{managed_by_collector}
          && ( $krecord->{collector_name} || '' ) eq 'kcoll'
          && ref( json_decode_stored( _slurp( _status_file('kcoll-ind') ) ) ) eq 'HASH',
        'd2 indicator list over a configured collector with a truncated indicator exits clean, healed and listed, control standing'
    ) or diag("cli configured list exit=$kexit err=[$kerr] out=[" . substr( $kout, 0, 200 ) . ']');
    unlink $config_file;
    remove_tree( File::Spec->catdir( $root, 'kcoll-ind' ) );
}

# Part D: controls. A valid file is untouched field for field,
# and a real IO error stays loud exactly as today - forgiving
# covers the decode, never the read.
{
    _store()->set_indicator(
        'rich',
        label => "Caf\x{e9} \x{2615}", icon => 'R', status => 'ok',
        priority => 5, prompt_visible => 1, custom_field => 'kept',
        nested => { deep => [ 1, 2, 3 ] },
    );
    my $bytes  = _slurp( _status_file('rich') );
    my $record = _store()->get_indicator('rich');
    _store()->list_indicators;
    ok(
        $record->{label} eq "Caf\x{e9} \x{2615}"
          && $record->{custom_field} eq 'kept'
          && join( ',', @{ $record->{nested}{deep} } ) eq '1,2,3'
          && _slurp( _status_file('rich') ) eq $bytes,
        'control: a valid file with unicode and extra fields reads field for field, bytes untouched'
    );

    _spit( _status_file('emptyhash'), '{}' );
    my $empty_hash = _store()->get_indicator('emptyhash');
    ok( ref($empty_hash) eq 'HASH' && !keys %{$empty_hash},
        'control: a valid empty hash is a hash, never swallowed as malformed' );
    remove_tree( File::Spec->catdir( $root, 'emptyhash' ) );

    make_path( File::Spec->catdir( $root, 'dirstat', 'status.json' ) );
    ok( !defined _store()->get_indicator('dirstat'),
        'control: a directory where the file should be reads as missing, as today' );
    my ( undef, $derror, undef ) =
      _attempt( sub { _store()->set_indicator( 'dirstat', label => 'X', status => 'ok' ) } );
    ok( $derror ne '' && $derror =~ /status\.json/ && $derror !~ $RAW,
        'control: writing over that directory stays loud and names the file' )
      or diag("directory set error=[$derror]");

    # The close seam the product names for this: a read whose
    # close fails is a real IO error and must not be forgiven
    # into a missing indicator.
    my $close_store = bless { paths => $paths }, 'Issue785CloseFails';
    my ( undef, $cerror, undef ) = _attempt( sub { $close_store->get_indicator('rich') } );
    like( $cerror, qr/Unable to close .*status\.json/s,
        'control: a close failure on a valid file stays loud and names the file' );

    SKIP: {
        my $file = _status_file('unreadable');
        _spit( $file, '{"name":"unreadable","status":"ok"}' );
        chmod 0000, $file;
        my $can_read = open my $probe, '<:raw', $file;
        close $probe if $can_read;
        skip 'this leg reads a mode-0000 file anyway (root or ACL), unreadable unstageable', 2
          if $can_read;
        my ( undef, $uerror, undef ) = _attempt( sub { _store()->get_indicator('unreadable') } );
        like( $uerror, qr/Unable to read .*status\.json/s,
            'control: an unreadable status file stays loud on get and names the file' );
        my ( undef, $werror, undef ) =
          _attempt( sub { _store()->set_indicator( 'unreadable', label => 'X', status => 'ok' ) } );
        like( $werror, qr/Unable to read .*status\.json/s,
            'control: an unreadable status file stays loud on the write re-read' );
        chmod 0600, $file;
    }
    remove_tree( File::Spec->catdir( $root, 'unreadable' ) );
}

# Part E: multi-root. A malformed local file reads as missing,
# so the inherited record stands; a valid local still wins;
# configured sync heals the deepest file with no inherited
# record beneath it, the unevaled _local_indicator road.
{
    my $proj = File::Spec->catdir( $home, 'proj' );
    make_path( File::Spec->catdir( $proj, '.git' ) );
    make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) );
    chdir $proj or die "Unable to chdir to $proj: $!";
    my $multi_paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my @roots = $multi_paths->indicators_roots;
    is( scalar @roots, 2, 'premise: the project layer gives two indicator roots, deepest first' );
    my $deep = $roots[0];
    my $multi = sub { Developer::Dashboard::IndicatorStore->new( paths => $multi_paths ) };

    is( $multi->()->get_indicator('good')->{label}, 'Good',
        'control: an inherited valid indicator falls back into the project layer' );

    _spit( _status_file( 'good', $deep ), '{"name":"good",' );
    my ( $got, $error, $warnings ) = _attempt( sub { $multi->()->get_indicator('good') } );
    ok( _clean( $error, $warnings ) && ref($got) eq 'HASH' && $got->{label} eq 'Good',
        'a truncated local file reads as missing and the inherited record stands' )
      or _diag_attempt( 'multi truncated', $error, $warnings );

    _spit( _status_file( 'good', $deep ), '[]' );
    my ( $got2, $error2, $warnings2 ) = _attempt( sub { $multi->()->get_indicator('good') } );
    ok( _clean( $error2, $warnings2 ) && ref($got2) eq 'HASH' && $got2->{label} eq 'Good',
        'a non-hash local file reads as missing and the inherited record stands' )
      or _diag_attempt( 'multi array', $error2, $warnings2 );

    _spit( _status_file( 'good', $deep ),
        '{"name":"good","label":"Local","status":"ok","priority":10,"prompt_visible":1}' );
    is( $multi->()->get_indicator('good')->{label}, 'Local',
        'control: a valid local record still wins over the inherited one' );

    _spit( _status_file( 'mcoll-ind', $deep ), 'not json' );
    my $mjobs = [ { name => 'mcoll', indicator => { name => 'mcoll-ind', label => 'M Coll', icon => 'M' } } ];
    my ( $sync, $merror, $mwarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $mjobs, return_indicators => 1 ) } );
    my ($record) = _attempt( sub { $multi->()->get_indicator('mcoll-ind') } );
    ok(
        _clean( $merror, $mwarnings )
          && ref($record) eq 'HASH' && $record->{label} eq 'M Coll'
          && ref( json_decode_stored( _slurp( _status_file( 'mcoll-ind', $deep ) ) ) ) eq 'HASH',
        'multi-root configured sync heals the deepest malformed file'
    ) or _diag_attempt( 'multi sync', $merror, $mwarnings );

    _spit( _status_file( 'ncoll-ind', $deep ), '"x"' );
    my $njobs = [ { name => 'ncoll', indicator => { name => 'ncoll-ind', label => 'N Coll', icon => 'N' } } ];
    my ( undef, $nerror, $nwarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $njobs, return_indicators => 1 ) } );
    my ($nrecord) = _attempt( sub { $multi->()->get_indicator('ncoll-ind') } );
    ok( _clean( $nerror, $nwarnings ) && ref($nrecord) eq 'HASH' && $nrecord->{label} eq 'N Coll',
        'multi-root configured sync heals a non-hash deepest file' )
      or _diag_attempt( 'multi sync string', $nerror, $nwarnings );

    # CodeRabbit PR787: a matching inherited record must not
    # leave malformed deepest bytes standing. Requirement 3:
    # configured sync over a malformed file leaves valid JSON.
    # Missing is the control: nothing to heal, no local file
    # is created for a matching inherited record.
    my $inherited_bytes = _slurp( _status_file( 'ncoll-ind', $deep ) );
    _spit( _status_file( 'ncoll-ind', $roots[1] ), $inherited_bytes );
    unlink _status_file( 'ncoll-ind', $deep ) or die $!;
    my ( undef, $werror, $wwarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $njobs, return_indicators => 1 ) } );
    ok( _clean( $werror, $wwarnings ) && !-e _status_file( 'ncoll-ind', $deep ),
        'control: a missing deepest file with a matching inherited record is not written' )
      or _diag_attempt( 'multi missing inherited', $werror, $wwarnings );

    _spit( _status_file( 'ncoll-ind', $deep ), '{"name":"ncoll-ind",' );
    my ( undef, $xerror, $xwarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $njobs, return_indicators => 1 ) } );
    my $healed = eval { json_decode_stored( _slurp( _status_file( 'ncoll-ind', $deep ) ) ) };
    ok(
        _clean( $xerror, $xwarnings )
          && ref($healed) eq 'HASH' && $healed->{label} eq 'N Coll'
          && $healed->{managed_by_collector} && $healed->{collector_name} eq 'ncoll',
        'multi-root configured sync heals malformed deepest bytes even when the inherited record matches'
    ) or _diag_attempt( 'multi malformed inherited', $xerror, $xwarnings );

    # Non-hash is the same heal, not malformed-only: [] present
    # under a matching inherited record must not stand forever.
    _spit( _status_file( 'ncoll-ind', $deep ), '[]' );
    my ( undef, $yerror, $ywarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $njobs, return_indicators => 1 ) } );
    my $yhealed = eval { json_decode_stored( _slurp( _status_file( 'ncoll-ind', $deep ) ) ) };
    ok(
        _clean( $yerror, $ywarnings )
          && ref($yhealed) eq 'HASH' && $yhealed->{label} eq 'N Coll'
          && $yhealed->{managed_by_collector} && $yhealed->{collector_name} eq 'ncoll',
        'multi-root configured sync heals a non-hash deepest file even when the inherited record matches'
    ) or _diag_attempt( 'multi non-hash inherited', $yerror, $ywarnings );

    # Only an undecodable present file forces a write: a valid
    # matching deepest file is not rewritten, sentinel mtime
    # and bytes exact (identical bytes alone cannot see it).
    _spit( _status_file( 'ncoll-ind', $deep ), $inherited_bytes );
    _spit( _status_file( 'ncoll-ind', $deep ), $inherited_bytes );
    my $valid_bytes = _slurp( _status_file( 'ncoll-ind', $deep ) );
    my $sentinel = 1_000_000_000;
    utime $sentinel, $sentinel, _status_file( 'ncoll-ind', $deep ) or die $!;
    my ( undef, $zerror, $zwarnings ) =
      _attempt( sub { $multi->()->sync_collectors( $njobs, return_indicators => 1 ) } );
    ok(
        _clean( $zerror, $zwarnings )
          && ( stat _status_file( 'ncoll-ind', $deep ) )[9] == $sentinel
          && _slurp( _status_file( 'ncoll-ind', $deep ) ) eq $valid_bytes,
        'control: a valid matching deepest file is not rewritten by configured sync'
    ) or _diag_attempt( 'multi valid sentinel', $zerror, $zwarnings );

    chdir $home or die "Unable to chdir to $home: $!";
}

chdir $original_cwd;

package Issue785Config;

sub collectors {
    return [ { name => 'wcoll', indicator => { name => 'wcoll-ind', label => 'W Coll', icon => 'W' } } ];
}

package Issue785CloseFails;
use parent -norequire, 'Developer::Dashboard::IndicatorStore';

sub _close_indicator_read_handle {
    my ( $self, $fh ) = @_;
    close $fh;
    return 0;
}

package main;

__END__

=head1 NAME

t/1284-issue785-malformed-indicator-status.t - a malformed indicator status file reads as missing and heals

=head1 PURPOSE

Pins issue 785: every IndicatorStore read road treats an empty,
whitespace-only, truncated, not-JSON, trailing-garbage, non-hash
or null indicators/<name>/status.json exactly as a missing file,
write roads heal it in place, no raw parser text reaches any
surface, and a valid file or a real IO error behaves as today.

=head1 WHY IT EXISTS

On master the strict readers died with a raw JSON::XS error
naming no file, every write re-read the file strictly first so
the product could not heal it, a configured collector's
malformed indicator stood a 500 on /system/status, and valid
non-hash JSON killed the list road itself. The collector twin
was already forgiving; Ryan ruled the indicator file forgiving
and self-healing to match.

=head1 WHEN TO USE

Run it when changing the IndicatorStore readers, the sync bytes
cache, collector sync, refresh-core, the status route payload,
or the CLI indicator actions.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch t/1284-issue785-malformed-indicator-status.t

The fixture builds an isolated home and state root in temporary
directories and runs the real CLI helper against them, so the
file is safe to run anywhere. The unreadable-file cells skip by
name where the leg reads a mode-0000 file anyway.

=head1 WHAT USES IT

Nothing in the product code uses this file. The test suite reads
it, and issue 785 is reviewed against it: the implementation is
done when this file passes without its assertions changing.

=head1 EXAMPLES

A truncated configured indicator, then a status request:

    200 twice, the indicator healed and standing beside the control

A non-hash status file, then d2 indicator list:

    exit 0, the control listed, the malformed name absent

An unreadable status file:

    Unable to read .../status.json, loud exactly as before

=head1 EXPECTED STATE

On master 89b1d20f6f96 this file is RED for the right reason:
deaths with raw JSON::XS text, non-hash list deaths, and
unhealed bytes, with the valid and IO controls green. When
issue 785 is implemented, all assertions pass and the file is
GREEN. Windows and Mac legs are owed at proof; named skips are
never passes.

=cut
