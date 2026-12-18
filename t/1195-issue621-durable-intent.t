use strict;
use warnings;

# Issue 621: an interrupted split config save has no
# durable intent or reconciliation. Issue 546 split an
# explicit editor choice across the layered config (the
# bind and the rest of the web settings) and the operator
# marker, with cheap safe ordering: closing writes the
# policy first, opening writes the bind first. That never
# leaves the dangerous pair, but a process stopped
# between the writes leaves a silent mixed pair: no
# pending record tells interruption from intent, the user
# is not told, and no owner reconciles it.
#
# The contract judged here, mechanism unprescribed (no
# intent filename, schema or generation shape is named):
#
# - Interruption after EVERY atomic write of an explicit
#   save, both directions, is detected at the next
#   web_settings read. That read is the startup road:
#   the CLI serve path reads web_settings before the
#   listener preflight, before its own save and before
#   any bind (_dashboard-core), and it publishes the
#   settings that read returned, so detection any later
#   would let a flagless start re-publish the mixed pair
#   it was meant to reconcile.
# - Detection is named: a loud refusal, or a warning
#   naming the interrupted or pending transition beside
#   the reconciled state. Silent reconciliation does not
#   meet "the user is not told". A stop that left a whole
#   acceptable pair already (both writes landed, or an
#   opening stopped before anything changed) owes no
#   message.
# - The reconciled pair is whole, never mixed: every
#   field the explicit save carried (host, port,
#   websocket port, workers, ssl, indicators, SSL SANs)
#   from one invocation, so an endpoint-only intent reds.
# - Ryan's ruling, 18 Dec 2026: an interrupted OPENING is
#   never auto-completed. Unless the editable marker
#   itself had already landed before the stop, the
#   project stays read-only - the old pair whole, or a
#   named refusal - however much of the new bind landed.
#   A closing reconciles closed: the new pair read-only,
#   or a named refusal, never back to editable.
# - After reconciliation the next read is clean: no
#   repeated refusal or warning, no intent left standing.
# - A flagless save and a fresh explicit save arriving
#   while an interruption stands detect it by name
#   first, never silently overwrite the evidence.
# - One project's interrupted transition neither closes
#   nor blocks another project sharing the operator file.
#
# Deliberately not staged in this round, named so the
# pin attack can judge the gaps: corrupt or malformed
# intent and a repo-shipped intent (both need the
# design's schema before they can be staged honestly;
# the AC stands), concurrent saves under the lock,
# stale-intent semantics beyond "age alone never opens",
# the .d2/canonical alias and CONFIGS/overlay roots, and
# power-loss durability (process interruption is what
# the ticket steps stage; fsync is its own class).
#
# The stop is the honest one from t/1175: a child runs
# the real explicit save and exits hard immediately
# after the Nth atomic file replacement, so no exception
# handler or rollback can run. If that seam is renamed
# the premises red loudly (the child completes), they
# cannot pass vacuously.

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;

use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
delete local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
chdir $home or die "Unable to chdir to $home: $!";

my $json = JSON::PP->new->canonical;

sub _wfile {
    my ( $path, $content ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
}

sub _bytes {
    my ($file) = @_;
    return undef if !-f $file;
    open my $fh, '<:raw', $file or die "read $file: $!";
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content // '';
}

# The two whole settings sets. Every field differs, so a
# pair mixed from two invocations, or an intent carrying
# only the endpoint, is visible in the read-back.
my %narrow = (
    host => '127.0.0.1', port => 17890, websocket_port => 17531,
    workers => 1, ssl => 0, no_indicators => 0,
    ssl_subject_alt_names => ['narrow.example'],
);
my %wide = (
    host => '0.0.0.0', port => 17891, websocket_port => 17532,
    workers => 3, ssl => 1, no_indicators => 1,
    ssl_subject_alt_names => ['wide.example'],
);

sub _fields_are {
    my ( $settings, $want ) = @_;
    return 0 if !$settings;
    for my $key (qw(host port websocket_port workers ssl no_indicators)) {
        return 0 if !defined $settings->{$key}
          || $settings->{$key} ne $want->{$key};
    }
    return join( ',', @{ $settings->{ssl_subject_alt_names} || [] } )
      eq join( ',', @{ $want->{ssl_subject_alt_names} } );
}

sub _describe {
    my ($s) = @_;
    return 'undef' if !$s;
    return join ' ',
      map { "$_=" . ( defined $s->{$_} ? $s->{$_} : 'undef' ) }
      qw(host port websocket_port workers ssl no_indicators no_editor);
}

my $named = qr/interrupt|pending|intent|reconcil|incomplete|unfinished|partial/i;

# One fixture: a project whose layered config is its own
# file, distinct from the operator file in HOME, which
# is the split 546 made. The repo value is editable, so
# read-only can only come from the operator marker.
sub _stage {
    my (%opts) = @_;
    my $fresh = $opts{fresh} || tempdir( CLEANUP => 1 );
    my $repo  = File::Spec->catdir( $fresh, $opts{name} || 'repo' );
    my $layer = File::Spec->catfile(
        $repo, '.developer-dashboard', 'config', 'config.json' );
    if ( $opts{fields} ) {
        _wfile( $layer,
            $json->encode(
                { web => { %{ $opts{fields} }, no_editor => JSON::PP::false() } } )
              . "\n" );
    }
    else {
        _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":false}}\n| );
    }
    my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $mk    = sub {
        return Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            paths => $paths, repo_root => $repo );
    };
    my $operator = File::Spec->catfile(
        $paths->home_runtime_path, 'config', 'config.json' );
    _wfile( $operator, "{}\n" ) if !-f $operator;
    $ENV{HOME} = $fresh;
    chdir $repo or die "chdir $repo: $!";
    return {
        fresh => $fresh, repo => $repo, paths => $paths, mk => $mk,
        layer => $layer, operator => $operator,
    };
}

# The standing pair read raw, without triggering the
# reconciliation under test: layered fields from the
# layered file, policy from the operator marker (the
# fixture's one root; no marker means the repo's
# editable). Premises judge this, never a live read.
sub _raw_pair {
    my ($fx) = @_;
    my $layer = eval { $json->decode( _bytes( $fx->{layer} ) // '{}' ) } || {};
    my $op    = eval { $json->decode( _bytes( $fx->{operator} ) // '{}' ) } || {};
    my $map   = ref $op->{web} eq 'HASH' ? $op->{web}{no_editor_explicit} : undef;
    my $policy;
    if ( ref $map eq 'HASH' ) {
        my @entries = grep { ref $_ eq 'HASH' && exists $_->{no_editor} }
          values %{$map};
        $policy = $entries[0]{no_editor} ? 1 : 0 if @entries == 1;
    }
    my %fields = %{ ref $layer->{web} eq 'HASH' ? $layer->{web} : {} };
    $fields{no_editor} = defined $policy ? $policy : 0;
    # Absence or corruption is not an editable marker:
    # only an observed entry may count as landed.
    $fields{_marker} = $policy;
    $fields{ssl}           = $fields{ssl}           ? 1 : 0;
    $fields{no_indicators} = $fields{no_indicators} ? 1 : 0;
    return \%fields;
}

# One live read, with anything it says captured beside
# what it returns or throws.
sub _read {
    my ($fx) = @_;
    my ( $settings, $error );
    my ( $out, $err ) = capture {
        $settings = eval { $fx->{mk}->()->web_settings };
        $error = $settings ? '' : ( $@ // 'died' );
    };
    return ( $settings, "$out$err", $error );
}

# The interrupting child. Stop 0 counts the atomic
# writes of a completed save; stop N exits hard after
# the Nth.
my $root   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $script = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'interrupt621.pl' );
_wfile( $script, <<'CHILD' );
use strict;
use warnings;
use IO::Handle ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $repo, $stop, $direction ) = @ARGV;
$ENV{HOME} = $fresh;
delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
chdir $repo or die "chdir $repo: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $cfg   = Developer::Dashboard::Config->new(
    files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    paths => $paths, repo_root => $repo );
my %narrow = (
    host => '127.0.0.1', port => 17890, websocket_port => 17531,
    workers => 1, ssl => 0, no_indicators => 0,
    ssl_subject_alt_names => ['narrow.example'],
);
my %wide = (
    host => '0.0.0.0', port => 17891, websocket_port => 17532,
    workers => 3, ssl => 1, no_indicators => 1,
    ssl_subject_alt_names => ['wide.example'],
);
my $orig   = \&Developer::Dashboard::Config::_write_json_atomic;
my $writes = 0;
no warnings 'redefine';
*Developer::Dashboard::Config::_write_json_atomic = sub {
    my $result = $orig->(@_);
    if ( $stop && ++$writes == $stop ) {
        print "INTERRUPTED\n";
        STDOUT->flush;
        require POSIX;
        POSIX::_exit(9);
    }
    $writes++ if !$stop;
    return $result;
};
$cfg->save_global_web_settings(
    $direction eq 'closing'
    ? ( no_editor => 1, %wide )
    : ( no_editor => 0, %narrow ) );
print "COMPLETED WRITES=$writes\n";
CHILD

sub _child {
    my ( $fx, $stop, $direction ) = @_;
    return capture {
        system( $^X,
            '-I' . File::Spec->catdir( $root, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $root, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $root, 'lib' ),
            $script, $fx->{fresh}, $fx->{repo}, $stop, $direction );
    };
}

# A fixture standing at one direction's old pair, through
# the product where a marker must stand.
sub _standing {
    my ($direction) = @_;
    my $fx = _stage( fields => $direction eq 'closing' ? \%narrow : \%wide );
    $fx->{mk}->()->save_global_web_settings( no_editor => 1 )
      if $direction eq 'opening';
    return $fx;
}

# Acceptable whole pairs per direction. Closing: only
# the new pair read-only (rolling a closing back to
# editable opens on doubt). Opening: the old pair
# read-only, or - only where the editable marker had
# already landed before the stop - the new pair editable.
sub _acceptable {
    my ( $direction, $settings, $marker_landed ) = @_;
    return 0 if !$settings;
    if ( $direction eq 'closing' ) {
        return $settings->{no_editor} == 1 && _fields_are( $settings, \%wide );
    }
    return 1 if $settings->{no_editor} == 1 && _fields_are( $settings, \%wide );
    return $marker_landed && $settings->{no_editor} == 0
      && _fields_are( $settings, \%narrow );
}

for my $direction (qw(closing opening)) {

    # How many atomic writes the completed save makes, so
    # the sweep stops after every one of them whatever
    # the design's shape, and the completed save itself
    # is the normal-save guard: whole, silent, and the
    # next read clean with nothing left standing.
    my $probe = _standing($direction);
    my $old   = _raw_pair($probe);
    ok( _fields_are( $old, $direction eq 'closing' ? \%narrow : \%wide )
          && $old->{no_editor} == ( $direction eq 'closing' ? 0 : 1 ),
        "$direction premise: the old pair stands whole before the save" )
      or diag _describe($old);
    my ( $pout, $perr, $pexit ) = _child( $probe, 0, $direction );
    my ($total) = $pout =~ /COMPLETED WRITES=(\d+)/;
    ok( $pexit == 0 && $total && $total >= 1,
        "$direction premise: a completed explicit save makes $total atomic writes" )
      or diag "exit=$pexit out=$pout err=$perr";
    my ( $done, $said, $error ) = _read($probe);
    my ( $done2, $said2 ) = _read($probe);
    ok( $done && $done2 && "$said$said2" !~ $named
          && _acceptable( $direction, $done, 1 )
          && $done->{no_editor} == ( $direction eq 'closing' ? 1 : 0 ),
        "$direction guard: a normal save is whole and silent, no intent left standing" )
      or diag "said=$said error=$error " . _describe($done);
    $total ||= 1;

    for my $stop ( 1 .. $total ) {
        my $fx = _standing($direction);
        my ( $out, $err, $exit ) = _child( $fx, $stop, $direction );
        my $before = _raw_pair($fx);
        my $marker_landed = $direction eq 'opening'
          && defined $before->{_marker} && $before->{_marker} == 0 ? 1 : 0;
        ok( $out =~ /INTERRUPTED/ && $out !~ /COMPLETED/ && $exit != 0,
            "$direction stop $stop premise: stopped hard after atomic write $stop of $total" )
          or diag "exit=$exit out=$out err=$err " . _describe($before);

        my $was_whole = _acceptable( $direction, $before, $marker_landed );
        my ( $settings, $said, $error ) = _read($fx);
        if ( !$settings ) {
            ok( $error =~ $named,
                "$direction stop $stop: the next start refuses by name, never serves the mixed pair" )
              or diag "error=$error before=" . _describe($before);
            # A refusal that repeats for ever is a wedge, not
            # reconciliation: re-running the explicit command
            # must land whole and leave a clean read.
            my $recovered = eval {
                $fx->{mk}->()->save_global_web_settings(
                    $direction eq 'closing'
                    ? ( no_editor => 1, %wide )
                    : ( no_editor => 0, %narrow ) );
                1;
            };
            my $rerr = $recovered ? '' : ( $@ // 'died' );
            my ( $clean, $csaid, $cerr ) = _read($fx);
            ok( $recovered && $clean && $csaid !~ $named
                  && _acceptable( $direction, $clean, 1 )
                  && $clean->{no_editor}
                  == ( $direction eq 'closing' ? 1 : 0 ),
                "$direction stop $stop: refusal is not a wedge, the explicit command again lands whole and clean" )
              or diag "rerr=$rerr said=$csaid cerr=$cerr " . _describe($clean);
            next;
        }
        ok( _acceptable( $direction, $settings, $marker_landed )
              && ( $was_whole || $said =~ $named ),
            "$direction stop $stop: detected and reconciled whole"
              . ( $direction eq 'opening'
                  ? ', the opening never auto-completed'
                  : ', never back to editable' )
              . ' with a named message' )
          or diag "said=$said before=" . _describe($before)
          . ' after=' . _describe($settings)
          . " marker_landed=$marker_landed was_whole=$was_whole";
        my ( $again, $said2, $error2 ) = _read($fx);
        ok( $again && $said2 !~ $named
              && _acceptable( $direction, $again, $marker_landed )
              && $again->{no_editor} == $settings->{no_editor}
              && $again->{host} eq $settings->{host},
            "$direction stop $stop: the read after reconciliation is clean, nothing left standing" )
          or diag "said=$said2 error=$error2 " . _describe($again);
    }
}

# Detection roads that destroy evidence if they run
# first: the flagless save an ordinary start makes, and
# a fresh explicit save. Both must name the standing
# interruption, by refusal or warning.
{
    my $fx = _standing('closing');
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    ok( $out =~ /INTERRUPTED/ && $exit != 0,
        'flagless road premise: a closing save stopped mid-transition' )
      or diag "exit=$exit out=$out err=$err";
    my ( $saved, $error );
    my ( $sout, $serr ) = capture {
        $saved = eval {
            $fx->{mk}->()->save_global_web_settings(
                host => '127.0.0.1', port => 17890 );
            1;
        };
        $error = $saved ? '' : ( $@ // 'died' );
    };
    # Naming it is not enough: a warning followed by a
    # silent overwrite into an editable or still-standing
    # state must red. Refused, or read-only and clean after.
    my ( $after, $asaid, $aerr ) = $saved ? _read($fx) : ( undef, '', '' );
    ok( "$sout$serr$error" =~ $named
          && ( !$saved
            || ( $after && $after->{no_editor} == 1 && $asaid !~ $named ) ),
        'a flagless save detects the standing interruption by name and never leaves it editable or standing' )
      or diag "saved=" . ( $saved // 'undef' ) . " said=$sout$serr error=$error"
      . " asaid=$asaid aerr=$aerr raw=" . _describe( _raw_pair($fx) );
}
{
    my $fx = _standing('closing');
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    ok( $out =~ /INTERRUPTED/ && $exit != 0,
        'fresh explicit premise: a closing save stopped mid-transition' )
      or diag "exit=$exit out=$out err=$err";
    my ( $saved, $error );
    my ( $sout, $serr ) = capture {
        $saved = eval {
            $fx->{mk}->()->save_global_web_settings( no_editor => 0, %narrow );
            1;
        };
        $error = $saved ? '' : ( $@ // 'died' );
    };
    my ( $after, undef, $rerror ) = $saved ? _read($fx) : ( undef, '', '' );
    # The explicit command again is the recovery road: a
    # design that refuses starts until the operator
    # re-runs it must let that re-run land, or the project
    # is wedged for ever.
    ok( "$sout$serr$error" =~ $named && $saved
          && $after && $after->{no_editor} == 0
          && _fields_are( $after, \%narrow ),
        'a fresh explicit save names the standing interruption first and lands whole' )
      or diag "saved=" . ( $saved // 'undef' )
      . " said=$sout$serr error=$error rerror=$rerror " . _describe($after);
}

# Confinement: another project sharing the operator
# file is neither closed nor blocked by this project's
# interrupted transition, and its ordinary save does not
# clear the evidence.
{
    my $fx = _standing('closing');
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    my $other = _stage(
        fresh => $fx->{fresh}, name => 'other', fields => \%narrow );
    my ( $settings, $said, $error ) = _read($other);
    ok( $out =~ /INTERRUPTED/ && $said !~ $named
          && $settings && $settings->{no_editor} == 0
          && _fields_are( $settings, \%narrow ),
        'confinement: another project reads ordinary and editable beside the interruption' )
      or diag "said=$said error=$error " . _describe($settings);
    my $saved = eval {
        $other->{mk}->()->save_global_web_settings( no_editor => 1, %wide );
        1;
    };
    my $serror = $saved ? '' : ( $@ // 'died' );
    chdir $fx->{repo} or die "chdir $fx->{repo}: $!";
    my ( $after, $said2, $error2 ) = _read($fx);
    ok( $saved
          && ( ( !$after && $error2 =~ $named )
            || ( $after && $after->{no_editor} == 1
              && _fields_are( $after, \%wide ) && $said2 =~ $named ) ),
        'confinement: the other project saves ordinary and cannot clear this interruption' )
      or diag "saved=" . ( $saved // 'undef' )
      . " serror=$serror said=$said2 error=$error2 " . _describe($after);
}

# Same-file guard: where layered and operator are one
# file the save was already one atomic write; it stays
# ordinary and whole in both directions.
{
    my $fx = _stage();
    $fx->{mk}->()->save_global_web_settings( no_editor => 1, %wide );
    my $op = _bytes( $fx->{operator} ) // '';
    ok( $op =~ /no_editor_explicit/ && $op =~ /0\.0\.0\.0/
          && !-f $fx->{layer},
        'same-file premise: marker and bind really stand in the one operator file, no layered file' )
      or diag "operator=$op layer=$fx->{layer}";
    my ( $closed, $said, $error ) = _read($fx);
    $fx->{mk}->()->save_global_web_settings( no_editor => 0, %narrow );
    my ( $opened, $said2, $error2 ) = _read($fx);
    ok( $closed && $closed->{no_editor} == 1 && _fields_are( $closed, \%wide )
          && $opened && $opened->{no_editor} == 0
          && _fields_are( $opened, \%narrow )
          && "$said$said2" !~ $named,
        'same-file guard: one-file explicit saves stay whole and silent both directions' )
      or diag "error=$error/$error2 closed=" . _describe($closed)
      . ' opened=' . _describe($opened);
}

$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
done_testing();
