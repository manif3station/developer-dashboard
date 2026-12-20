use strict;
use warnings;

# Issue 761: a just-closed config file's ctime can refine forward by tens to
# hundreds of microseconds with no write (btrfs/noatime), and the config
# snapshot signature carries Time::HiRes stat field 10 for every directory
# and file, so an unchanged snapshot rebuilds and t/03 reuse cells flake
# (407/409 watcher, 549/550 portable, 804 native, 862 watcher-rejected
# fallback; build 1480). It fails safe - an extra merge, never stale - and
# a settle sleep is not a sound fix (2/200 still unstable, ticket evidence).
#
# The deciding cells stage the refinement deterministically through the
# product's own _config_snapshot_stat/_lstat seams: ctime moves 0.5ms, across
# a whole-second boundary so a floor-to-seconds coarse fix cannot pass by
# bucket luck, with mtime, size, inode and content held. Unchanged must be
# reused on every road: portable digest, metadata-only watcher, and the
# watcher-rejected fallback, for the global file, a watched directory, a
# skill config file, repeated refinements, and a refinement that lands
# during the merge itself (the store road, where today no cache is stored).
#
# The other direction stands whole: a same-size in-place edit and a
# utime-disguised edit (mtime restored exactly, ctime moved well past any
# refinement window, watcher reporting no event yet) must rebuild and serve
# the new content on every road, so blindly dropping ctime on the
# metadata-only road reds by name. Ryan's ruling after the pin attack: no
# watcher delayed window is accepted. A disguised edit inside the
# sub-millisecond refinement window itself, event still silent, must also
# rebuild the new content on both roads (Req2 every road, AC4 no stale);
# a digest-verify shape satisfies it, metadata tolerance alone cannot.
# Refinements are also swept across bucket edges, so no fixed bucket
# width up to seconds (floor or rounding, 10ms rounding named) can pass
# by bucket luck.
#
# AC1 runs the real filesystem: 200 fresh-write iterations per road, zero
# rebuilds. That cell may pass on a quiet leg today; the staged cells are
# the deterministic reds. Crash reds a cell, never the file.

# Fixed plan: the only conditional cell is the FIFO control, a named
# MSWin32 skip counting 1, so 101 holds on every leg and a dropped or
# early-exiting cell reds the count.
use Test::More tests => 101;
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Time::HiRes ();

use lib 'lib';

use Developer::Dashboard::IndicatorStore::Watch;
use Developer::Dashboard::Web::App;

my $BASE = 1760000000.9999;    # refinement crosses a whole second
my $STEP = 0.0005;

{
    package Local::I761Watch;
    sub new { return bless { stable => 0, signature => undef, reject => $_[1] }, $_[0] }
    sub configure {
        my ( $self, $signature, $paths ) = @_;
        return 0 if $self->{reject};
        $self->{signature} = $signature;
        $self->{stable}    = 1;
        return 1;
    }
    sub unchanged {
        my ( $self, $signature ) = @_;
        return 0 if !defined $self->{signature} || $self->{signature} ne $signature;
        return $self->{stable} ? 1 : 0;
    }
    sub invalidate { $_[0]->{stable} = 0; return 1 }
    sub last_error { return 'injected rejection' }
    sub close      { return 1 }
}
{
    package Local::I761Paths;
    sub installed_skill_entries { return @{ $_[0]->{skills} || [] } }
    sub current_project_root    { return undef }
}
{
    package Local::I761Config;
    sub _global_config_files { return ( $_[0]->{file} ) }
    sub merged {
        my ($self) = @_;
        my $s = $self->{state};
        $s->{merges}++;
        if ( $s->{refine_on_merge} ) {
            $s->{refine_on_merge} = 0;
            $s->{forced}{ $s->{file} }{ctime} += $STEP;
        }
        my $content = '';
        for my $path ( $s->{file}, $s->{skill_file} ) {
            if ( open my $fh, '<:raw', $path ) {
                local $/;
                $content .= '<' . ( <$fh> // '' ) . '>';
                close $fh;
            }
            else { $content .= '<absent>' }
        }
        return { content => $content, merge => $s->{merges} };
    }
}

sub write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $content or die "write $path: $!";
    close $fh or die "close $path: $!";
    return;
}

# One fresh scenario per cell, so a red never cascades into the next count.
sub scenario {
    my ( $road, $code, $opts ) = @_;
    $opts ||= {};
    my $root       = tempdir( CLEANUP => 1 );
    my $skill_root = File::Spec->catdir( $root, 'skill-one' );
    my $skill_dir  = File::Spec->catdir( $skill_root, 'config' );
    make_path($skill_dir);
    my $s = {
        root       => $root,
        file       => File::Spec->catfile( $root, 'config.json' ),
        skill_dir  => $skill_dir,
        skill_file => File::Spec->catfile( $skill_dir, 'config.json' ),
        merges     => 0,
        forced     => {},
        watch      => $road eq 'portable' ? undef : Local::I761Watch->new( $road eq 'reject' ? 1 : 0 ),
    };
    write_file( $s->{file},       '{"value":"a"}' );
    write_file( $s->{skill_file}, '{"skill":"a"}' );
    if ( !$opts->{real} ) {
        $s->{forced}{$_} = { mtime => $BASE, ctime => $BASE }
          for ( $root, $skill_dir, $s->{file}, $s->{skill_file} );
    }
    my $skills = [ { skill_name => 'skill-one', layers => [$skill_root] } ];
    my $config = bless {
        paths => bless( { skills => $skills }, 'Local::I761Paths' ),
        file  => $s->{file},
        state => $s,
    }, 'Local::I761Config';
    my $app = bless { config => $config, pages => {}, _request_config_snapshot => undef },
      'Developer::Dashboard::Web::App';
    $s->{app} = $app;

    my $apply = sub {
        my ( $path, @stat ) = @_;
        return @stat if !@stat || !$s->{forced}{$path};
        $stat[9]  = $s->{forced}{$path}{mtime};
        $stat[10] = $s->{forced}{$path}{ctime};
        return @stat;
    };
    no warnings qw(redefine once);
    local *Developer::Dashboard::IndicatorStore::Watch::new = sub { return $s->{watch} };
    local *Developer::Dashboard::Web::App::_config_snapshot_environment_signature = sub { 'i761' };
    local *Developer::Dashboard::Web::App::_config_snapshot_watch_paths = sub {
        my ( $self, $entries ) = @_;
        @{$entries} = @{$skills} if ref $entries eq 'ARRAY';
        return [ $root, $skill_dir ];
    };
    local *Developer::Dashboard::Web::App::_config_snapshot_stat =
      sub { return $apply->( $_[1], Time::HiRes::stat( $_[1] ) ) };
    local *Developer::Dashboard::Web::App::_config_snapshot_lstat =
      sub { return $apply->( $_[1], Time::HiRes::lstat( $_[1] ) ) };
    $s->{request} = sub {
        local $app->{_request_config_snapshot} = undef;
        my $snapshot = eval { $app->_request_config_snapshot };
        return $@ ? { error => "$@" } : $snapshot;
    };
    # The rejection warning is expected product noise on that road.
    local $SIG{__WARN__} = sub { $s->{warnings} .= join '', @_ };
    return $code->($s);
}

sub content_of { my ($snap) = @_; return ref $snap eq 'HASH' && $snap->{merged_config} ? $snap->{merged_config}{content} : 'ERROR:' . ( $snap->{error} // 'none' ) }

for my $road (qw(portable watcher)) {
    scenario( $road, sub {
        my ($s) = @_;
        my @stat = $s->{app}->_config_snapshot_stat( $s->{file} );
        is( $stat[10], $BASE, "$road premise: the staged ctime is what the product seam reads" );
        my $first = $s->{request}->();
        $s->{forced}{ $s->{file} }{ctime} += $STEP;
        my $second = $s->{request}->();
        ok( $s->{merges} == 1 && content_of($second) eq content_of($first),
            "$road: a 0.5ms ctime refinement across a second, nothing else moved, reuses the unchanged snapshot" )
          or diag "merges=$s->{merges} content=" . content_of($second);
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        $s->{forced}{ $s->{root} }{ctime} += $STEP;
        $s->{request}->();
        is( $s->{merges}, 1, "$road: a watched directory ctime refinement alone does not rebuild" );
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        $s->{forced}{ $s->{skill_file} }{ctime} += $STEP;
        $s->{request}->();
        is( $s->{merges}, 1, "$road: a skill config ctime refinement alone does not rebuild" );
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{refine_on_merge} = 1;
        $s->{request}->();
        $s->{request}->();
        is( $s->{merges}, 1, "$road: refinement landing during the merge still stores a reusable snapshot" );
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        for ( 1 .. 3 ) {
            $s->{forced}{ $s->{file} }{ctime} += 0.0004;
            $s->{request}->();
        }
        is( $s->{merges}, 1, "$road: repeated small refinements never accumulate into a rebuild" );
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        write_file( $s->{file}, '{"value":"b"}' );
        $s->{forced}{ $s->{file} } = { mtime => $BASE + 1, ctime => $BASE + 1 };
        my $snap = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /"b"/,
            "$road control: a same-size in-place edit rebuilds and serves the new content" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        write_file( $s->{file}, '{"value":"b"}' );
        # utime restored exactly; only ctime moved, well past refinement.
        $s->{forced}{ $s->{file} } = { mtime => $BASE, ctime => $BASE + 2 };
        my $snap = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /value":"b/ && content_of($snap) !~ /value":"a/,
            "$road: a utime-disguised same-size edit is detected, never stale" . ( $road eq 'watcher' ? ' (blind ctime drop reds here)' : ' (digest detects it here)' ) )
          or diag "merges=$s->{merges} content=" . content_of($snap);
        $s->{forced}{ $s->{file} }{ctime} += $STEP;
        my $again = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($again) =~ /"b"/,
            "$road: refinement after a real edit reuses the new snapshot, not the old" )
          or diag "merges=$s->{merges} content=" . content_of($again);
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        write_file( $s->{skill_file}, '{"skill":"b"}' );
        $s->{forced}{ $s->{skill_file} } = { mtime => $BASE, ctime => $BASE + 2 };
        my $snap = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /skill":"b/,
            "$road: a disguised skill config edit is detected too" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    } );
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        unlink $s->{file} or die "unlink: $!";
        my $snap = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /absent/,
            "$road control: a removed config file rebuilds, no latch on the old snapshot" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    } );
}

# Bucket edges: each refinement is the same realistic 0.5ms, starting
# 0.1ms below an edge. Edges include floor and rounding boundaries for
# millisecond, centisecond, decisecond, second and multi-second buckets
# (sprintf %.3f/%.2f/%.1f/%.0f, int(ctime*N), 10ms rounding at .005/.01),
# so no fixed bucket width up to seconds greens by luck.
my @EDGES = ( 0.0005, 0.001, 0.002, 0.0025, 0.003, 0.004, 0.005, 0.008,
    0.01, 0.02, 0.025, 0.03, 0.04, 0.05, 0.08, 0.1, 0.125, 0.2, 0.25,
    0.3, 0.4, 0.5, 0.8, 1, 2, 5, 10 );
for my $road (qw(portable watcher)) {
    for my $edge (@EDGES) {
        scenario( $road, sub {
            my ($s) = @_;
            $s->{forced}{ $s->{file} }{ctime} = 1760000000 + $edge - 0.0001;
            my $first = $s->{request}->();
            $s->{forced}{ $s->{file} }{ctime} += $STEP;
            my $second = $s->{request}->();
            ok( $s->{merges} == 1 && content_of($second) eq content_of($first),
                "$road: a 0.5ms refinement crossing the $edge bucket edge reuses (fixed-bucket quantise, 10ms rounding named, reds here)" )
              or diag "edge=$edge merges=$s->{merges} content=" . content_of($second);
        } );
    }
    # Sub-window disguised edits: content changed same-size, mtime exact,
    # ctime moved only as far as refinement itself moves it, watcher event
    # silent. Tolerance or bucket metadata alone serves stale here.
    for my $delta ( 0.0005, 0.00005 ) {
        scenario( $road, sub {
            my ($s) = @_;
            $s->{request}->();
            write_file( $s->{file}, '{"value":"b"}' );
            $s->{forced}{ $s->{file} } = { mtime => $BASE, ctime => $BASE + $delta };
            my $snap = $s->{request}->();
            ok( $s->{merges} == 2 && content_of($snap) =~ /value":"b/ && content_of($snap) !~ /value":"a/,
                "$road: a same-size disguised edit with only a ${delta}s ctime delta, event silent, rebuilds the new content, never stale" )
              or diag "delta=$delta merges=$s->{merges} content=" . content_of($snap);
        } );
    }
    scenario( $road, sub {
        my ($s) = @_;
        $s->{request}->();
        write_file( $s->{skill_file}, '{"skill":"b"}' );
        $s->{forced}{ $s->{skill_file} } = { mtime => $BASE, ctime => $BASE + 0.0005 };
        my $snap = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /skill":"b/,
            "$road: a sub-millisecond disguised skill edit rebuilds the new content too" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    } );
}

scenario( 'reject', sub {
    my ($s) = @_;
    $s->{request}->();
    $s->{forced}{ $s->{file} }{ctime} += $STEP;
    $s->{request}->();
    is( $s->{merges}, 1, 'watcher-rejected fallback: ctime refinement alone does not rebuild' );
} );
scenario( 'watcher', sub {
    my ($s) = @_;
    $s->{request}->();
    $s->{watch}->invalidate;
    $s->{request}->();
    is( $s->{merges}, 2, 'watcher control: a native event still invalidates an otherwise unchanged snapshot' );
} );

# AC1, real filesystem, bounded: fresh write, two immediate requests.
for my $road (qw(portable watcher)) {
    my $rebuilds = 0;
    my $errors   = 0;
    for ( 1 .. 200 ) {
        scenario( $road, sub {
            my ($s) = @_;
            my $first  = $s->{request}->();
            my $second = $s->{request}->();
            $errors++ if $first->{error} || $second->{error};
            $rebuilds += $s->{merges} - 1;
        }, { real => 1 } );
    }
    is( "$rebuilds/$errors", '0/0', "AC1 $road: 200 fresh-write iterations on the real filesystem, zero rebuilds" );
}

# Hostile read: every config input the merge reads must be in the deciding
# signature, not only the installed layers. A nested skill's
# config/config.json is merged (Config _skill_config_entries walks
# nested_skill_entries) but the signature's file list carries installed
# layers only, and its directories do not move on an in-place edit, so a
# nested edit - plain or disguised - served stale indefinitely on the
# portable and rejected roads and until an event on the watcher road
# (AC4, no stale config road). These cells drive the real
# _config_snapshot_watch_paths, so the fix may seat the nested inputs in
# either enumerator. FIFO and merge-race controls stand beside them: a
# non-regular input is never opened, and a change landing during the
# merge is never cached as the old snapshot.
{
    package Local::I761RealPaths;
    sub runtime_roots             { return @{ $_[0]->{roots} } }
    sub config_roots              { return () }
    sub skills_roots              { return () }
    sub home                      { return $_[0]->{root} }
    sub current_working_directory { return $_[0]->{root} }
    sub current_project_root      { return undef }
    sub installed_skill_entries   { return @{ $_[0]->{skills} } }
    sub nested_skill_entries      { return @{ $_[0]->{nested} } }
}
{
    package Local::I761RealConfig;
    sub _global_config_files { return ( $_[0]->{state}{file} ) }
    sub merged {
        my ($self) = @_;
        my $s = $self->{state};
        $s->{merges}++;
        $s->{on_merge}->() if $s->{on_merge};
        my $content = '';
        for my $path ( grep { defined } $s->{file}, $s->{skill_file}, $s->{nested_file}, $s->{deep_file} ) {
            if ( -f $path && open my $fh, '<:raw', $path ) {
                local $/;
                $content .= '<' . ( <$fh> // '' ) . '>';
                close $fh;
            }
            else { $content .= '<absent>' }
        }
        return { content => $content };
    }
}

sub real_scenario {
    my ( $road, $code, $opts ) = @_;
    $opts ||= {};
    my $root        = tempdir( CLEANUP => 1 );
    my $skill_root  = File::Spec->catdir( $root, 'skill-one' );
    my $nested_root = File::Spec->catdir( $skill_root, 'skills', 'inner' );
    make_path( File::Spec->catdir( $skill_root, 'config' ),
        File::Spec->catdir( $nested_root, 'config' ) );
    my $s = {
        root        => $root,
        merges      => 0,
        forced      => {},
        file        => File::Spec->catfile( $root, 'config.json' ),
        skill_file  => File::Spec->catfile( $skill_root, 'config', 'config.json' ),
        nested_file => File::Spec->catfile( $nested_root, 'config', 'config.json' ),
        watch       => $road eq 'portable' ? undef : Local::I761Watch->new( $road eq 'reject' ? 1 : 0 ),
    };
    write_file( $s->{file},        '{"v":"a"}' );
    write_file( $s->{skill_file},  '{"s":"a"}' );
    write_file( $s->{nested_file}, '{"n":"a"}' );
    my @nested = ( { segments => [ 'skill-one', 'inner' ], dir => $nested_root } );
    if ( $opts->{deep} ) {

        # nested_skill_entries is a recursive queue and Config skips only
        # segments < 2, so a 3-segment skill-one/skills/inner/skills/deep
        # config is merged exactly as the 2-segment one is. Both entries
        # stand, as the real enumerator returns them.
        my $deep_root = File::Spec->catdir( $nested_root, 'skills', 'deep' );
        make_path( File::Spec->catdir( $deep_root, 'config' ) );
        $s->{deep_file} = File::Spec->catfile( $deep_root, 'config', 'config.json' );
        write_file( $s->{deep_file}, '{"d":"a"}' );
        push @nested, { segments => [ 'skill-one', 'inner', 'deep' ], dir => $deep_root };
    }
    my $paths = bless {
        root   => $root,
        roots  => [$root],
        skills => [ { skill_name => 'skill-one', layers => [$skill_root] } ],
        nested => \@nested,
    }, 'Local::I761RealPaths';
    my $config = bless { paths => $paths, state => $s }, 'Local::I761RealConfig';
    my $app = bless { config => $config, pages => $paths, _request_config_snapshot => undef },
      'Developer::Dashboard::Web::App';
    $s->{app} = $app;
    my $apply = sub {
        my ( $path, @stat ) = @_;
        $stat[10] = $s->{forced}{$path} if @stat && defined $s->{forced}{$path};
        return @stat;
    };
    no warnings qw(redefine once);
    local *Developer::Dashboard::IndicatorStore::Watch::new = sub { return $s->{watch} };
    local *Developer::Dashboard::Web::App::_config_snapshot_environment_signature = sub { 'i761-real' };
    local *Developer::Dashboard::Web::App::_config_snapshot_stat =
      sub { return $apply->( $_[1], Time::HiRes::stat( $_[1] ) ) };
    local *Developer::Dashboard::Web::App::_config_snapshot_lstat =
      sub { return $apply->( $_[1], Time::HiRes::lstat( $_[1] ) ) };
    $s->{request} = sub {
        local $app->{_request_config_snapshot} = undef;
        my $snapshot;
        my $ok = eval {
            local $SIG{ALRM} = sub { die "bounded timeout\n" };
            alarm 10;
            $snapshot = $app->_request_config_snapshot;
            alarm 0;
            1;
        };
        alarm 0;
        return $ok ? $snapshot : { error => "$@" };
    };
    local $SIG{__WARN__} = sub { };
    return $code->($s);
}


# Build 1526: Time::HiRes::utime() is unimplemented on Windows, so the
# nested and deep disguised cells died before cell 87 there. Core utime
# alone would not be an honest swap: restoring an original mtime that
# carried sub-second parts at integer resolution changes the mtime, and
# detection could then ride the mtime and the pin go vacuous. So the
# target is staged to an exact integer-second mtime BEFORE the first
# read (an even second, so even a 2-second-resolution filesystem holds
# it exactly), edited same size in place, and restored to that same
# integer; the disguise premise is asserted in every cell, on every
# platform - size, mtime, device, inode and mode after the restore
# equal the staged values exactly, read through the product stat seam,
# so only the content can decide the cell.
my $STAGED_MTIME = 1760000000;

sub disguise_stage {
    my ( $s, $path ) = @_;
    utime( $STAGED_MTIME, $STAGED_MTIME, $path ) == 1 or die "utime $path: $!";
    return [ $s->{app}->_config_snapshot_stat($path) ];
}

sub disguise_edit {
    my ( $s, $path, $content ) = @_;
    write_file( $path, $content );
    utime( $STAGED_MTIME, $STAGED_MTIME, $path ) == 1 or die "utime $path: $!";
    return [ $s->{app}->_config_snapshot_stat($path) ];
}

sub disguise_holds {
    my ( $before, $after ) = @_;
    return 0 if !@{$before} || !@{$after};
    return 0 if $before->[9] != $STAGED_MTIME;
    for my $field ( 0, 1, 2, 7, 9 ) {    # dev, inode, mode, size, mtime
        return 0 if $after->[$field] != $before->[$field];
    }
    return 1;
}

sub disguise_diag {
    my ( $before, $after ) = @_;
    return 'staged=[' . join( ',', @{$before}[ 0, 1, 2, 7, 9 ] )
      . '] restored=[' . join( ',', @{$after}[ 0, 1, 2, 7, 9 ] ) . ']';
}

for my $road (qw(portable watcher reject)) {
    real_scenario( $road, sub {
        my ($s) = @_;
        my $staged = disguise_stage( $s, $s->{nested_file} );
        my $first  = $s->{request}->();
        # Same size, integer mtime restored exactly, event silent: only
        # the nested file's own content can decide this.
        my $restored = disguise_edit( $s, $s->{nested_file}, '{"n":"b"}' );
        ok( disguise_holds( $staged, $restored ),
            "$road premise: the nested disguise is exact, size and mtime and identity equal the staged values" )
          or diag disguise_diag( $staged, $restored );
        my $snap = $s->{request}->();
        ok( content_of($first) =~ /n\":\"a/ && $s->{merges} == 2 && content_of($snap) =~ /n\":\"b/,
            "$road: a disguised nested skill config edit rebuilds the new content, never stale" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    } );
}
real_scenario( 'watcher', sub {
    my ($s) = @_;
    $s->{forced}{ $s->{nested_file} } = $BASE;
    $s->{request}->();
    $s->{forced}{ $s->{nested_file} } += $STEP;
    $s->{request}->();
    is( $s->{merges}, 1, 'watcher: a nested config ctime refinement alone does not rebuild' );
} );
SKIP: {
    skip 'FIFO staging is POSIX only; Windows non-regular road unjudged here, never a pass', 1
      if $^O eq 'MSWin32';
    real_scenario( 'watcher', sub {
        my ($s) = @_;
        $s->{request}->();
        unlink $s->{file} or die "unlink: $!";
        require POSIX;
        POSIX::mkfifo( $s->{file}, 0600 ) or die "mkfifo: $!";
        my $snap = $s->{request}->();
        my $again = $s->{request}->();
        ok( $s->{merges} == 2 && content_of($snap) =~ /absent/ && content_of($again) =~ /absent/,
            'watcher control: a FIFO config input is never opened, bounded, and the old snapshot is not served' )
          or diag "merges=$s->{merges} content=" . content_of($again);
    } );
}
real_scenario( 'portable', sub {
    my ($s) = @_;
    my $once = 1;
    $s->{on_merge} = sub {
        return if !$once;
        $once = 0;
        write_file( $s->{file}, '{"v":"b"}' );
    };
    $s->{request}->();
    my $snap  = $s->{request}->();
    my $again = $s->{request}->();
    ok( $s->{merges} == 2 && content_of($snap) =~ /v\":\"b/ && content_of($again) =~ /v\":\"b/,
        'portable control: a change landing during the merge is not cached stale, and then reuses' )
      or diag "merges=$s->{merges} content=" . content_of($again);
} );

# June's re-attack: a fix signing nested config only where segments == 2
# (or a one-level skills/*/config scan) greens every cell above while a
# 3-segment disguised edit stays stale indefinitely. One deeper cell per
# road decides the enumerator at every depth the merge reaches.
for my $road (qw(portable watcher reject)) {
    real_scenario( $road, sub {
        my ($s) = @_;
        my $staged = disguise_stage( $s, $s->{deep_file} );
        my $first  = $s->{request}->();
        my $restored = disguise_edit( $s, $s->{deep_file}, '{"d":"b"}' );
        ok( disguise_holds( $staged, $restored ),
            "$road premise: the 3-segment disguise is exact, size and mtime and identity equal the staged values" )
          or diag disguise_diag( $staged, $restored );
        my $snap = $s->{request}->();
        ok( content_of($first) =~ /d\":\"a/ && $s->{merges} == 2 && content_of($snap) =~ /d\":\"b/,
            "$road: a disguised 3-segment nested skill config edit rebuilds the new content, never stale" )
          or diag "merges=$s->{merges} content=" . content_of($snap);
    }, { deep => 1 } );
}

__END__

=head1 NAME

t/1277-issue761-ctime-reuse.t - issue 761: ctime refinement never rebuilds an unchanged config snapshot

=head1 PURPOSE

Pin deterministic reuse when only ctime refines by sub-millisecond steps,
across a second boundary, repeatedly, during the merge, for global, skill
and directory inputs, on portable, watcher and rejected-fallback roads;
same-size and utime-disguised edits, removal and native events still
rebuild; 200 real fresh-write iterations per road rebuild zero times.

=head1 WHY IT EXISTS

Build 1480 flaked t/03 reuse cells because a just-closed file's ctime
refined with no write and the signature carries stat field 10. A settle
sleep was measured unsound, and blindly dropping ctime would lose
disguised-edit detection on the metadata-only road.

=head1 WHEN TO USE

Run when the config snapshot signature, watcher, or cache store/reuse
roads change.

=head1 HOW TO USE

prove -Ilib t/1277-issue761-ctime-reuse.t

=head1 WHAT USES IT

Nothing in the product. It is a test.

=head1 EXAMPLES

A config file written and immediately read twice merges once; the same
file edited same-size with its mtime restored merges again and serves the
new value.

=head1 EXPECTED STATE

On master 7a67221382ba the staged refinement cells red for the reasons
named in the file head; premises, edit, removal and event controls green.
Windows and Mac unrun locally are never passes.

=cut
