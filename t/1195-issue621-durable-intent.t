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
# - Detection is named, and the start RECONCILES: a
#   warning naming the interrupted or pending transition
#   beside the reconciled state. Refusing the start until
#   the operator re-runs the command was in the first
#   draft of these pins and is removed (Sana's pin attack,
#   18 Dec 2026): no ruling records it, and the ticket AC
#   is detection plus fail-closed reconciliation, not a
#   wedge with a recovery road. Refusal stands only where
#   the record itself cannot be read (corrupt intent) or
#   the files moved under it - doubt, not the ordinary
#   interrupted save. Silent reconciliation does not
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
#   project stays read-only on the old pair whole,
#   however much of the new bind landed.
#   A closing reconciles closed: the new pair read-only,
#   never back to editable.
# - After reconciliation the next read is clean: no
#   repeated warning, no intent left standing. That is
#   judged exactly, not by silence (Sana, final-stop
#   intent): the tree's shape - relative files, JSON key
#   paths and value types, path keys normalised - must
#   equal a completed save's shape. A stop after the LAST
#   atomic write can still leave the record standing,
#   where clearing it is an unlink or a later step no
#   atomic-write count sees; a whole-looking pair beside
#   a standing record owes the named message, and a
#   record left after reconciliation (its own file, or a
#   key inside the operator file) reds, however silently
#   later reads ignore it.
# - A flagless save and a fresh explicit save arriving
#   while an interruption stands detect it by name
#   first, never silently overwrite the evidence.
# - One project's interrupted transition neither closes
#   nor blocks another project sharing the operator file.
#
# Sana's pin attack grounds, mapped (18 Dec 2026):
#
# - Flagless save: a warning beside damage reds. The cell
#   saves one field only, so reconcile-then-apply (the
#   reconciled pair with that field moved) is told apart
#   from warn-and-clear (the old pair), and a refused save
#   must leave the evidence for the next read to reconcile.
# - Corrupt intent: staged without knowing the schema.
#   The first atomic write of a closing save is, in any
#   intent design, the record itself; the test discovers
#   which file that write touched by diffing the tree, then
#   garbles it, and separately leaves it valid JSON of the
#   wrong shape. Both fail closed on every read, never
#   editable, never cleared into an opening. What this
#   cannot stage schema-free is a record corrupt in one
#   field only (a malformed choice inside a well-formed
#   record), and a repo-shipped intent; those two need the
#   design's schema and are owed as post-design pins before
#   implementation is accepted, not silently dropped.
# - Concurrent saves: one save paused hard mid-transition
#   under the lock, a second explicit save attempted
#   against it; serialised means the second lands whole
#   after the first, clean and silent. An unlocked design
#   lets the second finish first and the paused save
#   overwrite it.
# - Stale intent: age alone decides nothing. The record
#   is backdated over a year; a closing still reconciles
#   closed by name, an opening still never completes.
#   Stale by supersession (a generation a later save
#   replaced) is the concurrent cell's final state: no
#   record of the first save may speak after the second.
# - Reconciliation clobber: unrelated keys in both files
#   and another root's marker, standing before the
#   interruption and added after it, survive whatever
#   reconciliation does.
# - Refusal unrecorded: removed as an ordinary outcome,
#   above. No POD: written at the end of this file.
#
# Still not staged: the .d2/canonical alias and
# CONFIGS/overlay roots (the record must be found where
# the marker is found; t/1175 judges that discipline for
# the marker and the hostile read should demand the
# record's cells once its home is known), and power-loss
# durability (process interruption is what the ticket
# steps stage; fsync is its own class).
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
my %save =
    $direction eq 'closing'         ? ( no_editor => 1, %wide )
  : $direction eq 'partial-closing' ? ( no_editor => 1, host => '0.0.0.0' )
  : $direction eq 'partial-opening' ? ( no_editor => 0, host => '127.0.0.1' )
  : $direction eq 'choice-closing'  ? ( no_editor => 1 )
  :                                   ( no_editor => 0, %narrow );
$cfg->save_global_web_settings(%save);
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

# Tree snapshot and diff, locks aside: how the corrupt
# and stale cells find the record without knowing its
# name or schema. The first atomic write of an explicit
# save touches it, whatever it is called and whether it
# stands alone or inside the operator file.
sub _snapshot {
    my ($fx) = @_;
    require File::Find;
    my %files;
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $_ || /\.lock\z/;
                $files{$_} = _bytes($_);
            },
        },
        $fx->{fresh}
    );
    return \%files;
}

sub _changed {
    my ( $before, $after ) = @_;
    return sort grep {
        !exists $before->{$_} || $before->{$_} ne $after->{$_}
    } keys %{$after};
}

# The tree's shape, schema-free: relative files, and for
# JSON files every key path with its value type. Root-path
# keys normalise to one spelling (duplicates kept, so a
# second root still counts), values themselves are not
# compared, so generations and timestamps may differ.
# A standing record - its own file, or a key inside the
# operator file, cleared to null or an empty hash - is a
# shape a completed save does not have.
sub _tree_shape {
    my ($fx) = @_;
    my $files = _snapshot($fx);
    my @shape;
    for my $file ( sort keys %{$files} ) {
        my $rel = $file;
        $rel =~ s/^\Q$fx->{fresh}\E//;
        my $decoded = eval { $json->decode( $files->{$file} ) };
        if ( !defined $decoded ) { push @shape, "$rel unparseable"; next }
        my @walk = ( [ '', $decoded ] );
        while (@walk) {
            my ( $path, $value ) = @{ pop @walk };
            my $type = !defined $value ? 'undef'
              : ref $value eq 'HASH'  ? 'hash'
              : ref $value eq 'ARRAY' ? 'array'
              : ref $value            ? 'bool'
              :                         'scalar';
            push @shape, "$rel $path $type";
            if ( ref $value eq 'HASH' ) {
                for my $key ( keys %{$value} ) {
                    my $name = $key =~ m{[/\\]} ? '<path>' : $key;
                    push @walk, [ "$path/$name", $value->{$key} ];
                }
            }
            elsif ( ref $value eq 'ARRAY' ) {
                push @walk, [ "$path/[]", $_ ] for @{$value};
            }
        }
    }
    return join "\n", sort @shape;
}

sub _shape_diff {
    my ( $want, $got ) = @_;
    my %want; $want{$_}++ for split /\n/, $want;
    my %got;  $got{$_}++  for split /\n/, $got;
    return join '; ',
      ( map { "extra: $_" }   grep { ( $got{$_}  || 0 ) > ( $want{$_} || 0 ) } sort keys %got ),
      ( map { "missing: $_" } grep { ( $want{$_} || 0 ) > ( $got{$_}  || 0 ) } sort keys %want );
}

# One corrupt-record read, exact: named, and either a
# loud refusal or the exact old pair read-only. Any die
# is not enough, and closed defaults are not the pair.
sub _corrupt_exact {
    my ( $settings, $said, $error, $want ) = @_;
    return 0
      if "$said$error" !~ /$named|corrupt|unreadable|malformed|invalid/i;
    return $error ne '' if !$settings;
    return $settings->{no_editor} == 1 && _fields_are( $settings, $want );
}

sub _tree_same {
    my ( $one, $two ) = @_;
    return join( "\0", sort keys %{$one} ) eq join( "\0", sort keys %{$two} )
      && !grep { $one->{$_} ne $two->{$_} } keys %{$one};
}

sub _wait_file {
    my ( $path, $seconds ) = @_;
    my $waited = 0;
    while ( !-f $path && $waited < $seconds ) {
        select undef, undef, undef, 0.1;
        $waited += 0.1;
    }
    return -f $path ? 1 : 0;
}

# Backdate a record honestly: mtime alone is vacuous
# against a design carrying its own timestamp, so any
# epoch (seconds or milliseconds) near now and any ISO
# date inside the touched files moves back with it.
sub _backdate {
    my (@files) = @_;
    my $old = time - 400 * 24 * 60 * 60;
    for my $file (@files) {
        my $bytes = _bytes($file) // next;
        $bytes =~ s/(?<![0-9])(1[0-9]{9})([0-9]{3})?(?![0-9])/
            abs( $1 - time ) < 30 * 86400
              ? $old . ( $2 \/\/ '' )
              : $1 . ( $2 \/\/ '' )
        /ge;
        $bytes =~ s/\b20(?:2[6-9]|[3-9][0-9])-[0-9]{2}-[0-9]{2}\b/2025-01-01/g;
        _wfile( $file, $bytes );
    }
    utime $old, $old, @files;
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
    my $completed_shape = _tree_shape($probe);

    for my $stop ( 1 .. $total ) {
        my $fx = _standing($direction);
        my $tree_before = _snapshot($fx);
        my ( $out, $err, $exit ) = _child( $fx, $stop, $direction );
        my @tree_changed = _changed( $tree_before, _snapshot($fx) );
        my $before = _raw_pair($fx);
        my $marker_landed = $direction eq 'opening'
          && defined $before->{_marker} && $before->{_marker} == 0 ? 1 : 0;
        ok( $out =~ /INTERRUPTED/ && $out !~ /COMPLETED/ && $exit != 0,
            "$direction stop $stop premise: stopped hard after atomic write $stop of $total" )
          or diag "exit=$exit out=$out err=$err " . _describe($before);

        # A whole-looking pair is not a whole save: an
        # opening stopped after its record alone leaves
        # the old pair standing, and silent discard of
        # that record is the user not told. Any stop
        # before the last write that changed the tree
        # owes a named message - and so does the FINAL
        # stop where the tree's shape is not a completed
        # save's: both writes landed but the record still
        # stands, clearing being an unlink or later step
        # the atomic-write count never saw. Only a stop
        # already indistinguishable from a completed save
        # is silent.
        my $standing_shape = _tree_shape($fx);
        my $was_whole = _acceptable( $direction, $before, $marker_landed )
          && !( $stop < $total && @tree_changed )
          && $standing_shape eq $completed_shape;
        my ( $settings, $said, $error ) = _read($fx);
        ok( _acceptable( $direction, $settings, $marker_landed )
              && ( $was_whole || $said =~ $named ),
            "$direction stop $stop: detected and reconciled whole"
              . ( $direction eq 'opening'
                  ? ', the opening never auto-completed'
                  : ', never back to editable' )
              . ' with a named message' )
          or diag "said=$said error=$error before=" . _describe($before)
          . ' after=' . _describe($settings)
          . " marker_landed=$marker_landed was_whole=$was_whole";
        my ( $again, $said2, $error2 ) = _read($fx);
        ok( $again && $said2 !~ $named
              && _acceptable( $direction, $again, $marker_landed )
              && $again->{no_editor} == $settings->{no_editor}
              && $again->{host} eq $settings->{host}
              && _acceptable( $direction, _raw_pair($fx), $marker_landed ),
            "$direction stop $stop: the read after reconciliation is clean, nothing left standing" )
          or diag "said=$said2 error=$error2 " . _describe($again);
        my $after_shape = _tree_shape($fx);
        ok( $after_shape eq $completed_shape,
            "$direction stop $stop: no intent left standing, the tree is a completed save's shape" )
          or diag _shape_diff( $completed_shape, $after_shape );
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
            $fx->{mk}->()->save_global_web_settings( host => '127.0.0.1' );
            1;
        };
        $error = $saved ? '' : ( $@ // 'died' );
    };
    # Naming it is not enough (Sana): a warning beside
    # damage must red. One field only is saved, so the
    # outcomes are told apart by every other field.
    # Reconcile-then-apply leaves the reconciled wide pair
    # with the host moved, read-only and clean after.
    # Warn-and-clear, or warn-and-overwrite, leaves the old
    # narrow fields and reds. A refused save is honest only
    # if the evidence stands untouched for the next read
    # to reconcile wide by name.
    my %applied = ( %wide, host => '127.0.0.1' );
    my ( $after, $asaid, $aerr ) = _read($fx);
    ok( "$sout$serr$error" =~ $named
          && ( $saved
            ? ( $after && $after->{no_editor} == 1
                && _fields_are( $after, \%applied ) && $asaid !~ $named )
            : ( $after && $after->{no_editor} == 1
                && _fields_are( $after, \%wide ) && $asaid =~ $named ) ),
        'a flagless save names the interruption and leaves no damage beside the warning' )
      or diag "saved=" . ( $saved // 'undef' ) . " said=$sout$serr error=$error"
      . " asaid=$asaid aerr=$aerr after=" . _describe($after);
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
    # design that refuses the save instead of reconciling
    # first wedges the operator's own recovery command.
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
    ok( $saved && $after && $after->{no_editor} == 1
          && _fields_are( $after, \%wide ) && $said2 =~ $named,
        'confinement: the other project saves ordinary and cannot clear this interruption' )
      or diag "saved=" . ( $saved // 'undef' )
      . " serror=$serror said=$said2 error=$error2 " . _describe($after);
}

# Corrupt intent, schema-free. A closing save stopped
# after its first atomic write: in any intent design that
# write is the record, and the old narrow pair still
# stands editable behind it, so a design that ignores a
# record it cannot read serves editable and reds. Two
# shapes: garbled bytes, and valid JSON of the wrong
# shape (the changed keys alone where the record rides
# inside an existing file). Fail closed on every read:
# a record cleared on the first read into an opening on
# the second reds too.
for my $shape (qw(garbled malformed)) {
    my $fx     = _standing('closing');
    my $before = _snapshot($fx);
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    my $after   = _snapshot($fx);
    my @touched = _changed( $before, $after );
    ok( $out =~ /INTERRUPTED/ && $exit != 0 && @touched == 1,
        "corrupt $shape premise: stopped after the first write, exactly one record file discovered by diff" )
      or diag "exit=$exit out=$out err=$err touched=@touched";
    for my $file (@touched) {
        if ( $shape eq 'garbled' ) {
            _wfile( $file, "not json {\n" );
            next;
        }
        my $was = eval { $json->decode( $before->{$file} // '' ) };
        my $now = eval { $json->decode( $after->{$file}  // '' ) };
        if ( ref $was eq 'HASH' && ref $now eq 'HASH' ) {
            my @keys = grep {
                $json->encode( [ $was->{$_} ] ) ne $json->encode( [ $now->{$_} ] )
            } keys %{$now};
            $now->{$_} = 'corrupt-621' for @keys;
            _wfile( $file, $json->encode($now) . "\n" );
        }
        else {
            _wfile( $file, qq|{"issue621":"corrupt"}\n| );
        }
    }
    my $corrupt_tree = _snapshot($fx);
    my ( $one, $said,  $error )  = _read($fx);
    my ( $two, $said2, $error2 ) = _read($fx);
    ok( _corrupt_exact( $one, $said, $error, \%narrow )
          && _corrupt_exact( $two, $said2, $error2, \%narrow )
          && _tree_same( $corrupt_tree, _snapshot($fx) ),
        "corrupt $shape intent exact: named refusal or the old pair read-only on every read, evidence byte-identical" )
      or diag "said=$said/$said2 error=$error/$error2 one=" . _describe($one)
      . ' two=' . _describe($two)
      . ' tree_same=' . ( _tree_same( $corrupt_tree, _snapshot($fx) ) ? 1 : 0 );
}

# Stale intent: age alone decides nothing. The record
# backdated over a year still reconciles a closing closed
# by name, and an opening still never completes, however
# old the doubt is.
{
    my $fx     = _standing('closing');
    my $before = _snapshot($fx);
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    my @touched = _changed( $before, _snapshot($fx) );
    _backdate(@touched);
    my ( $settings, $said, $error ) = _read($fx);
    ok( $out =~ /INTERRUPTED/ && @touched >= 1 && $settings
          && $settings->{no_editor} == 1
          && _fields_are( $settings, \%wide ) && $said =~ $named,
        'stale closing: a year-old record still reconciles closed by name, never discarded by age' )
      or diag "said=$said error=$error touched=@touched " . _describe($settings);
}
{
    my $fx     = _standing('opening');
    my $before = _snapshot($fx);
    my ( $out, $err, $exit ) = _child( $fx, 1, 'opening' );
    my @touched = _changed( $before, _snapshot($fx) );
    _backdate(@touched);
    my ( $settings, $said, $error ) = _read($fx);
    my ( $again, $said2, $error2 ) = _read($fx);
    ok( $out =~ /INTERRUPTED/ && @touched >= 1 && $settings && $again
          && $settings->{no_editor} == 1
          && _fields_are( $settings, \%wide ) && $said =~ $named
          && $again->{no_editor} == 1 && $said2 !~ $named,
        'stale opening: a year-old record never auto-completes, old pair read-only and clean after' )
      or diag "said=$said/$said2 error=$error/$error2 " . _describe($settings);
}

# Reconciliation clobber: unrelated keys in both files
# and another root's marker, standing before the
# interruption and added after it, survive. A record
# carrying whole-file snapshots, or a reconciliation
# writing fresh files from the web fields alone, reds.
# The later edits are doubt, so a named refusal is honest
# here; clobbering or opening never is.
{
    my $fx    = _standing('closing');
    my $other = File::Spec->catdir( $fx->{fresh}, 'other-root' );
    make_path($other);
    my $op = $json->decode( _bytes( $fx->{operator} ) );
    $op->{unrelated_operator} = 'keep';
    $op->{web}{no_editor_explicit}{$other} = { no_editor => 1 };
    _wfile( $fx->{operator}, $json->encode($op) . "\n" );
    my $layer = $json->decode( _bytes( $fx->{layer} ) );
    $layer->{unrelated_layer} = 'keep';
    _wfile( $fx->{layer}, $json->encode($layer) . "\n" );
    my ( $out, $err, $exit ) = _child( $fx, 1, 'closing' );
    ok( $out =~ /INTERRUPTED/ && $exit != 0,
        'clobber premise: a closing save stopped mid-transition beside unrelated keys' )
      or diag "exit=$exit out=$out err=$err";
    $op = $json->decode( _bytes( $fx->{operator} ) );
    $op->{later_operator} = 'keep';
    _wfile( $fx->{operator}, $json->encode($op) . "\n" );
    $layer = $json->decode( _bytes( $fx->{layer} ) );
    $layer->{later_layer} = 'keep';
    _wfile( $fx->{layer}, $json->encode($layer) . "\n" );
    my ( $settings, $said, $error ) = _read($fx);
    my $op_after    = eval { $json->decode( _bytes( $fx->{operator} ) ) } || {};
    my $layer_after = eval { $json->decode( _bytes( $fx->{layer} ) ) }    || {};
    my $marker      = $op_after->{web}{no_editor_explicit}{$other};
    ok( ( $op_after->{unrelated_operator} // '' ) eq 'keep'
          && ( $op_after->{later_operator} // '' ) eq 'keep'
          && ( $layer_after->{unrelated_layer} // '' ) eq 'keep'
          && ( $layer_after->{later_layer} // '' ) eq 'keep'
          && ref $marker eq 'HASH' && $marker->{no_editor}
          && ( $settings
            ? ( $settings->{no_editor} == 1
                && _fields_are( $settings, \%wide ) && $said =~ $named )
            : $error =~ $named ),
        'reconciliation clobbers nothing: unrelated keys and the other marker survive, never editable' )
      or diag "said=$said error=$error settings=" . _describe($settings)
      . ' operator=' . ( _bytes( $fx->{operator} ) // '' )
      . ' layer=' . ( _bytes( $fx->{layer} ) // '' );
}

# Partial saves: an explicit save carrying one field, or
# the choice alone, is still split. A record that
# snapshots defaults for the fields nobody sent, or a
# reconciliation that only knows whole invocations, reds:
# the unsent fields stay exactly the old pair's.
{
    my @partial = (
        [ 'partial-closing', 'closing', { %narrow, host => '0.0.0.0' }, 1 ],
        [ 'partial-opening', 'opening', \%wide,                          1 ],
        [ 'choice-closing',  'closing', \%narrow,                        1 ],
    );
    for my $cell (@partial) {
        my ( $name, $standing, $want, $policy ) = @{$cell};
        my $probe = _standing($standing);
        my ( $pout, $perr, $pexit ) = _child( $probe, 0, $name );
        my ($total) = $pout =~ /COMPLETED WRITES=(\d+)/;
        my $fx = _standing($standing);
        my ( $out, $err, $exit ) = _child( $fx, 1, $name );
        my ( $settings, $said, $error ) = _read($fx);
        my ( $again, $said2 ) = _read($fx);
        ok( $total && $out =~ /INTERRUPTED/ && $exit != 0 && $settings
              && $settings->{no_editor} == $policy
              && _fields_are( $settings, $want )
              && ( $total < 2 || $said =~ $named )
              && $again && $said2 !~ $named
              && _fields_are( _raw_pair($fx), $want ),
            "$name interrupted: unsent fields stay the old pair's, named, clean after" )
          or diag "total=" . ( $total // 'undef' )
          . " said=$said/$said2 error=$error " . _describe($settings)
          . ' raw=' . _describe( _raw_pair($fx) );
    }
}

# Corrupt opening record: doubt beside a read-only pair
# must be named and closed on every read, never ignored
# silently and never cleared into the opening.
{
    my $fx     = _standing('opening');
    my $before = _snapshot($fx);
    my ( $out, $err, $exit ) = _child( $fx, 1, 'opening' );
    my @touched = _changed( $before, _snapshot($fx) );
    _wfile( $_, "not json {\n" ) for @touched;
    my $corrupt_tree = _snapshot($fx);
    my ( $one, $said,  $error )  = _read($fx);
    my ( $two, $said2, $error2 ) = _read($fx);
    ok( $out =~ /INTERRUPTED/ && @touched == 1
          && _corrupt_exact( $one, $said, $error, \%wide )
          && _corrupt_exact( $two, $said2, $error2, \%wide )
          && _tree_same( $corrupt_tree, _snapshot($fx) ),
        'corrupt opening intent exact: named refusal or the old pair read-only on every read, evidence byte-identical, never completed' )
      or diag "said=$said/$said2 error=$error/$error2 touched=@touched one="
      . _describe($one) . ' two=' . _describe($two)
      . ' tree_same=' . ( _tree_same( $corrupt_tree, _snapshot($fx) ) ? 1 : 0 );
}

# Concurrent saves serialised under the existing save
# lock. The first save pauses hard after its first atomic
# write, still holding the lock; the second explicit save
# is attempted against it. Serialised, the second cannot
# finish first and lands whole after the first, with no
# record of either left speaking - which is also stale by
# supersession judged. Unlocked, the second finishes
# during the pause and the resumed first overwrites it.
{
    my $fx      = _standing('closing');
    my $signals = tempdir( CLEANUP => 1 );
    my $race    = File::Spec->catfile( $signals, 'race621.pl' );
    _wfile( $race, <<'RACE' );
use strict;
use warnings;
use File::Spec;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $repo, $signals, $role ) = @ARGV;
$ENV{HOME} = $fresh;
delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
chdir $repo or die "chdir $repo: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $cfg   = Developer::Dashboard::Config->new(
    files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    paths => $paths, repo_root => $repo );
sub touch {
    open my $fh, '>', File::Spec->catfile( $signals, $_[0] ) or die $!;
    print {$fh} "1\n";
    close $fh;
}
if ( $role eq 'first' ) {
    my $orig   = \&Developer::Dashboard::Config::_write_json_atomic;
    my $writes = 0;
    no warnings 'redefine';
    *Developer::Dashboard::Config::_write_json_atomic = sub {
        my $result = $orig->(@_);
        if ( ++$writes == 1 ) {
            touch('paused');
            my $waited = 0;
            while ( !-f File::Spec->catfile( $signals, 'go' ) && $waited < 60 ) {
                select undef, undef, undef, 0.1;
                $waited += 0.1;
            }
        }
        return $result;
    };
    $cfg->save_global_web_settings(
        no_editor => 1, host => '0.0.0.0', port => 17891,
        websocket_port => 17532, workers => 3, ssl => 1,
        no_indicators => 1, ssl_subject_alt_names => ['wide.example'] );
}
else {
    touch('attempting');
    $cfg->save_global_web_settings(
        no_editor => 0, host => '127.0.0.1', port => 17890,
        websocket_port => 17531, workers => 1, ssl => 0,
        no_indicators => 0, ssl_subject_alt_names => ['narrow.example'] );
}
touch("done-$role");
RACE
    require IPC::Open3;
    my @handles;
    my $spawn = sub {
        my ($role) = @_;
        open my $fh, '>', File::Spec->catfile( $signals, "$role.log" )
          or die "log $role: $!";
        push @handles, $fh;
        return IPC::Open3::open3(
            undef, $fh, $fh, $^X,
            '-I' . File::Spec->catdir( $root, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $root, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $root, 'lib' ),
            $race, $fx->{fresh}, $fx->{repo}, $signals, $role );
    };
    my $first   = $spawn->('first');
    my $paused  = _wait_file( File::Spec->catfile( $signals, 'paused' ), 30 );
    my $second  = $spawn->('second');
    my $tried   = _wait_file( File::Spec->catfile( $signals, 'attempting' ), 30 );
    my $early   = _wait_file( File::Spec->catfile( $signals, 'done-second' ), 5 );
    _wfile( File::Spec->catfile( $signals, 'go' ), "1\n" );
    waitpid $first,  0;
    my $first_exit = $?;
    waitpid $second, 0;
    my $second_exit = $?;
    ok( $paused && $tried && $first_exit == 0 && $second_exit == 0,
        'concurrent premise: first save paused mid-transition, second attempted against it, both ended clean' )
      or diag "paused=$paused tried=$tried exits=$first_exit/$second_exit early=$early";
    my ( $settings, $said, $error ) = _read($fx);
    my ( $again, $said2 ) = _read($fx);
    ok( !$early && $settings && $again
          && $settings->{no_editor} == 0
          && _fields_are( $settings, \%narrow )
          && "$said$said2" !~ $named,
        'concurrent saves serialised: the second lands whole after the first, no record left speaking' )
      or diag "early=$early said=$said/$said2 error=$error " . _describe($settings);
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

__END__

=head1 NAME

t/1195-issue621-durable-intent.t - an interrupted split config save is detected and reconciled fail-closed

=head1 PURPOSE

Stops a real explicit editor-choice save hard after every
atomic write it makes, both directions, and judges the
next web_settings read, which is the startup road before
the listener preflight, any save and any bind. The pair
must come back whole with a named message: a closing
reconciles to the new pair read-only, an opening is never
auto-completed and stays read-only on the old pair unless
the editable marker itself had already landed. Every field
the save carried is judged, so an endpoint-only record
fails. Beside the sweep it pins the roads that could
destroy the evidence (a one-field flagless save, a fresh
explicit save, another project sharing the operator
file), a corrupt record garbled and malformed, a record
backdated over a year, unrelated keys and another root's
marker surviving reconciliation, concurrent saves
serialised under the save lock, and the same-file guard.
No intent filename or schema is named: the record is
discovered by diffing the tree around the first write,
and no record left standing is judged by the tree's shape
against a completed save's, so a stop after the last
atomic write, before an unlink clear, cannot pass by
silence. A corrupt record must be named as corruption or
transition, return at most the exact old pair read-only,
and stand byte-identical afterwards.

=head1 WHY IT EXISTS

Issue 546 split the explicit choice across the layered
config and the operator marker with cheap safe ordering,
so an interruption never leaves the dangerous pair, but
it leaves a silent mixed one: no pending record tells
interruption from intent, the user is not told, and no
owner reconciles it. CodeRabbit raised it as a major
architecture finding on PR 554; issue 621 is the full
atomicity follow-up. Ryan ruled on 18 Dec 2026 that an
interrupted opening is never auto-completed.

=head1 WHEN TO USE

Run when changing save_global_web_settings, the operator
marker, the config save lock, web_settings, or any intent
or reconciliation record.

=head1 HOW TO USE

Build first with perl Makefile.PL and make, then run
prove -Iblib/lib -Iblib/arch -Ilib
t/1195-issue621-durable-intent.t from the repository root.
The child saves run the built tree, so a stale blib judges
the wrong code; no server, port or network is touched, and
every fixture is a temporary home and project.

=head1 WHAT USES IT

The issue 621 TDD cycle: Elif's pins, Sana's cross-pair pin
attack, Yusuf's implementation, the hostile read and the
branch proof.

=head1 EXAMPLES

A closing save stopped after its first write leaves the
marker landed and the old narrow bind standing today, and
the next read serves that mixed pair in silence, so the
cell fails. With a durable record the same read names the
interrupted transition and returns the new pair whole and
read-only, and the read after it is clean.

A partial closing carrying the host alone reconciles with
every unsent field still the old pair's, and a record
backdated in its own timestamp as well as its mtime, or
garbled outright, is named and closed on every read.

=cut
