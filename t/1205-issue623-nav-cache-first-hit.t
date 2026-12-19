#!/usr/bin/env perl
use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();
use lib File::Spec->catdir( $Bin, '..', 'lib' );

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::PageDocument;
require Developer::Dashboard::SkillDispatcher;

my $home  = tempdir( CLEANUP => 1 );
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $root  = File::Spec->catdir( $home, 'i623skill' );
my $nav   = File::Spec->catdir( $root, 'dashboards', 'nav' );
mkdir $root or die $!;
mkdir File::Spec->catdir( $root, 'dashboards' ) or die $!;
mkdir $nav or die $!;
my $file = File::Spec->catfile( $nav, 'file.tt' );

sub _write {
    my ($text) = @_;
    open my $fh, '>', $file or die $!;
    print {$fh} $text or die $!;
    close $fh or die $!;
}
_write("I623 literal nav fragment\n");

my %args = (
    skill_name               => 'i623skill',
    route_id                 => 'nav/file.tt',
    layers                   => [$root],
    cache_literal_nav        => 1,
    validated_route_segments => [ 'nav', 'file.tt' ],
);

# The priming read moves atime, and on a relatime overlay that
# moves ctime. Staged deterministically: the first read, after
# reading the bytes, sets atime forward with mtime untouched,
# exactly the metadata a relatime read leaves. No filesystem
# luck, no delay race.
{
    package Local::I623ReadMovesCtime;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    our ( $COUNT, $CTIME_BEFORE, $CTIME_AFTER ) = ( 0, undef, undef );
    sub _read_skill_page_instruction {
        my ( $self, $path ) = @_;
        $COUNT++;
        my $text = $self->SUPER::_read_skill_page_instruction($path);
        if ( $COUNT == 1 ) {
            Time::HiRes::sleep(0.05);
            my @before = Time::HiRes::stat($path);
            $CTIME_BEFORE = $before[10];
            utime( $before[9] + 60, $before[9], $path )
              or die "utime $path: $!";
            my @after = Time::HiRes::stat($path);
            $CTIME_AFTER = $after[10];
        }
        return $text;
    }
}

SKIP: {
    my $disp  = Local::I623ReadMovesCtime->new( paths => $paths );
    my $page1 = $disp->_load_skill_page(%args);
    my ( $b, $a ) = (
        $Local::I623ReadMovesCtime::CTIME_BEFORE,
        $Local::I623ReadMovesCtime::CTIME_AFTER
    );
    skip 'ctime does not move on an atime update on this filesystem', 3
      if !defined $b || !defined $a || "$a" eq "$b";
    ok( "$a" ne "$b", 'premise: the priming read moved ctime past stringification' );
    my $page2 = $disp->_load_skill_page(%args);
    ok( $page2 == $page1,
        'first hit: an unchanged fragment is served from cache right after a ctime-moving prime' );
    is( $page2->{meta}{raw_instruction}, "I623 literal nav fragment\n",
        'first hit: the cached page carries the disk content' );
}

# Staleness kept: a changed file is never served from cache.
{
    my $disp  = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $page1 = $disp->_load_skill_page(%args);
    _write("I623 changed nav fragment, longer\n");
    my $page2 = $disp->_load_skill_page(%args);
    ok( $page2 != $page1, 'staleness: a changed fragment drops the cache' );
    is( $page2->{meta}{raw_instruction}, "I623 changed nav fragment, longer\n",
        'staleness: the new content is served' );
}

# Unsettled byte compare kept, and its premise does not depend
# on the section clock (AC3): the fixture mtime stands a day
# ahead, the stale page is primed, and only then does a delay
# past the two second window fall between the prime and the
# judged load. Touching to now reds here - the pause settles
# the stat and the stale page is returned unchecked.
{
    my $now = time() + 86400;
    utime( $now, $now, $file ) or die "utime $file: $!";
    my $disp = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my ( $resolved, undef, $stat ) = $disp->_page_location(
        'i623skill', 'nav/file.tt',
        layers                   => [$root],
        validated_route_segments => [ 'nav', 'file.tt' ],
    );
    my $key = join "\0", 'i623skill', 'nav/file.tt', $resolved, $root;
    my $fp  = Developer::Dashboard::SkillDispatcher::_skill_nav_fingerprint($stat);
    my $stale = Developer::Dashboard::PageDocument->new(
        id     => 'i623skill/nav/file.tt',
        title  => 'nav/file.tt',
        layout => { body => 'I623 stale same shape' },
        meta   => { source_format => 'raw-nav-tt', raw_instruction => 'I623 stale same shape' },
    );
    $disp->_cache_literal_skill_nav_page( $key, $fp, $stale, length('I623 stale same shape') );
    Time::HiRes::sleep(2.2);
    my $page;
    {
        no warnings qw(redefine prototype once);
        local *Time::HiRes::d_hires_stat = sub { 0 };
        $page = $disp->_load_skill_page(%args);
    }
    ok( $page != $stale, 'unsettled: a differing disk drops even after a delay past two seconds' );
    is( $page->{meta}{raw_instruction}, "I623 changed nav fragment, longer\n",
        'unsettled: disk content wins, never the stale page' );
}

# Every read moves ctime: strictatime always, and relatime
# again while atime is at or before ctime. A fix that reads to
# confirm and caches under the stat taken before that read
# misses on the next load exactly as the original did.
{
    package Local::I623EveryReadMoves;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub _read_skill_page_instruction {
        my ( $self, $path ) = @_;
        my $text = $self->SUPER::_read_skill_page_instruction($path);
        Time::HiRes::sleep(0.05);
        my @st = Time::HiRes::stat($path);
        utime( $st[9] + 60 + ++our $N, $st[9], $path );
        return $text;
    }
}
SKIP: {
    _write("I623 every read moves\n");
    my @b = Time::HiRes::stat($file);
    my $disp  = Local::I623EveryReadMoves->new( paths => $paths );
    my $page1 = $disp->_load_skill_page(%args);
    my @a = Time::HiRes::stat($file);
    skip 'ctime does not move on an atime update on this filesystem', 2
      if "$a[10]" eq "$b[10]";
    my $page2 = $disp->_load_skill_page(%args);
    ok( $page2 == $page1,
        'every read moves ctime: the unchanged fragment still hits on the next load' );
    is( $page2->{meta}{raw_instruction}, "I623 every read moves\n",
        'every read moves ctime: content is the disk content' );
}

# Changed inside the priming window: never cached stale under
# the new identity; the next load serves the new bytes.
{
    package Local::I623ChangesDuring;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    our $DONE = 0;
    sub _read_skill_page_instruction {
        my ( $self, $path ) = @_;
        my $text = $self->SUPER::_read_skill_page_instruction($path);
        if ( !$DONE++ ) {
            Time::HiRes::sleep(0.05);
            open my $fh, '>', $path or die $!;
            print {$fh} "I623 changed during prime, longer\n";
            close $fh;
        }
        return $text;
    }
}
{
    _write("I623 before prime\n");
    my $disp = Local::I623ChangesDuring->new( paths => $paths );
    $disp->_load_skill_page(%args);
    my $page2 = $disp->_load_skill_page(%args);
    is( $page2->{meta}{raw_instruction}, "I623 changed during prime, longer\n",
        'changed during prime: next load serves new bytes, never stale under new identity' );
}

# Ownership is not a read: dropping ctime must not lose the
# chown guard. A settled 0600 fragment chowned away leaves
# device, inode, mode, size and mtime standing, so uid and
# gid themselves must name the change. Staged on stat arrays
# because a test cannot chown to another user portably.
{
    my @stat = Time::HiRes::stat($file);
    my $fp   = Developer::Dashboard::SkillDispatcher::_skill_nav_fingerprint( \@stat );
    my @ctime_only = @stat;
    $ctime_only[10] += 60;
    is( Developer::Dashboard::SkillDispatcher::_skill_nav_fingerprint( \@ctime_only ),
        $fp, 'ownership control: ctime alone still does not move the fingerprint' );
    my @uid = @stat;
    $uid[4] += 1;
    isnt( Developer::Dashboard::SkillDispatcher::_skill_nav_fingerprint( \@uid ),
        $fp, 'ownership: a uid change drops the cached fragment' );
    my @gid = @stat;
    $gid[5] += 1;
    isnt( Developer::Dashboard::SkillDispatcher::_skill_nav_fingerprint( \@gid ),
        $fp, 'ownership: a gid change drops the cached fragment' );
}

# Child type is not a child name. Dropping ctime from the
# directory fingerprint left it holding the parent stat fields
# and the sorted child names only, so foo.tt the file becoming
# foo.tt the directory, with the parent mtime restored exactly,
# moved nothing the fingerprint holds (nlink is not in it, and
# ctime was the field just dropped). The cached inventory kept
# serving the obsolete foo.tt path, _page_location refused a
# directory, and the load raised not found instead of
# discovering foo.tt/nested.tt, for as long as nothing else
# changed. CodeRabbit found it on PR 645 and it was verified
# true. Judged here through the real road a request takes,
# _skill_nav_pages_for_layers: inventory, route ids, then the
# load of every route. No symlink cell: a fresh scan follows
# symlinks and containment is another seat, so these pins do
# not entrench that behaviour either way.
#
# The parent mtime is staged at a whole second two hours back
# before priming and restored to that same second after the
# swap, so exact restoration does not depend on high-resolution
# utime. Where a directory mtime cannot be set or restored
# exactly, or the retained stat fields move for a filesystem
# reason of their own (a directory size that grows and does
# not shrink), the cell skips by name: the regression cannot be
# staged there, and a skip is never a pass.
{
    package Local::I623CountScans;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub _relative_files {
        my ($self) = @_;
        $self->{_i623_scans}++;
        return $self->SUPER::_relative_files(@_[ 1 .. $#_ ]);
    }
}

my $ct_when = time() - 7200;
my $ct_seq  = 0;

sub _ct_fixture {
    my $skill = 'i623ct' . ++$ct_seq;
    my $root  = File::Spec->catdir( $home, $skill );
    my $nav   = File::Spec->catdir( $root, 'dashboards', 'nav' );
    mkdir $root or die $!;
    mkdir File::Spec->catdir( $root, 'dashboards' ) or die $!;
    mkdir $nav or die $!;
    return ( $skill, $root, $nav );
}

sub _ct_write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} $text or die "$path: $!";
    close $fh or die "$path: $!";
}

# Exactly the parent fields the directory fingerprint retains:
# device, inode, mode, uid, gid, size and mtime.
sub _ct_retained {
    my ($dir) = @_;
    my @stat = Time::HiRes::stat($dir);
    return @stat ? join( q{,}, @stat[ 0, 1, 2, 4, 5, 7, 9 ] ) : undef;
}

sub _ct_names {
    my ($dir) = @_;
    opendir my $dh, $dir or die "$dir: $!";
    my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    return join q{,}, @names;
}

sub _ct_set_mtime {
    my ($dir) = @_;
    return 0 if !utime( $ct_when, $ct_when, $dir );
    my @stat = Time::HiRes::stat($dir);
    return @stat && $stat[9] == $ct_when ? 1 : 0;
}

sub _ct_load {
    my ( $disp, $skill, $root ) = @_;
    my $pages = eval { $disp->_skill_nav_pages_for_layers( $skill, [$root], 1 ) };
    my $error = $@;
    return ( $pages || [], defined $error ? "$error" : q{} );
}

sub _ct_routes {
    my ($pages) = @_;
    return join q{,}, map { $_->{meta}{skill_route_id} } @{$pages};
}

# File becomes directory, parent mtime restored exactly: the
# refreshed inventory discovers the nested fragment and the
# load succeeds. The unchanged control first fences the other
# direction: a fix that invalidates the inventory every time
# rescans there and reds, however it names the child type.
SKIP: {
    my ( $skill, $root, $nav ) = _ct_fixture();
    my $foo = File::Spec->catfile( $nav, 'foo.tt' );
    _ct_write( $foo, "I623 foo the file\n" );
    my $staged = _ct_set_mtime($nav);
    my $disp = Local::I623CountScans->new( paths => $paths );
    my ( $primed, $prime_error ) = _ct_load( $disp, $skill, $root );
    my $scans_after_prime = $disp->{_i623_scans} || 0;
    my ( $again, undef ) = _ct_load( $disp, $skill, $root );
    my $scans_unchanged = $disp->{_i623_scans} || 0;
    my $before_fields = _ct_retained($nav);
    my $before_names  = _ct_names($nav);
    unlink $foo or die "$foo: $!";
    mkdir $foo or die "$foo: $!";
    _ct_write( File::Spec->catfile( $foo, 'nested.tt' ), "I623 nested fragment\n" );
    my $restored     = _ct_set_mtime($nav);
    my $after_fields = _ct_retained($nav);
    my $after_names  = _ct_names($nav);
    skip 'a directory mtime cannot be set and restored exactly on this filesystem', 12
      if !$staged || !$restored;
    skip 'the retained parent stat fields move on this filesystem whatever the mtime', 12
      if !defined $before_fields || $after_fields ne $before_fields;
    my ( $pages, $error )  = _ct_load( $disp, $skill, $root );
    my ( $second, undef )  = _ct_load( $disp, $skill, $root );
    is( _ct_routes($primed), 'nav/foo.tt',
        'child type premise: the inventory is primed with foo.tt the file' );
    is( $primed->[0] ? $primed->[0]{meta}{raw_instruction} : undef,
        "I623 foo the file\n", 'child type premise: the primed page is the file content' );
    is( _ct_routes($again), 'nav/foo.tt',
        'child type control: an unchanged directory still serves its routes' );
    is( $scans_unchanged, $scans_after_prime,
        'child type control: an unchanged directory hits the inventory, no rescan' );
    ok( $scans_after_prime > 0,
        'child type control premise: priming really scanned, so no rescan is a hit' );
    is( $after_fields, $before_fields,
        'child type premise: every retained parent stat field stands after the swap' );
    is( $after_names, $before_names,
        'child type premise: the child names stand too, only the type moved' );
    ok( -d $foo && -f File::Spec->catfile( $foo, 'nested.tt' ),
        'child type premise: foo.tt is now a directory holding nested.tt' );
    is( $error, q{},
        'child type: the load after the swap does not raise the obsolete not found' );
    is( _ct_routes($pages), 'nav/foo.tt/nested.tt',
        'child type: the refreshed inventory discovers foo.tt/nested.tt' );
    is( $pages->[0] ? $pages->[0]{meta}{raw_instruction} : undef,
        "I623 nested fragment\n", 'child type: the nested fragment is the page served' );
    is( _ct_routes($second), 'nav/foo.tt/nested.tt',
        'child type: the next load still serves the nested fragment' );
}

# The same swap into an empty directory: the obsolete route
# goes, quietly. A fix that only retries a failed load and a
# fix that names the type both owe this.
SKIP: {
    my ( $skill, $root, $nav ) = _ct_fixture();
    my $foo = File::Spec->catfile( $nav, 'foo.tt' );
    _ct_write( $foo, "I623 foo the file\n" );
    my $staged = _ct_set_mtime($nav);
    my $disp = Local::I623CountScans->new( paths => $paths );
    my ( $primed, undef ) = _ct_load( $disp, $skill, $root );
    my $before_fields = _ct_retained($nav);
    unlink $foo or die "$foo: $!";
    mkdir $foo or die "$foo: $!";
    my $restored     = _ct_set_mtime($nav);
    my $after_fields = _ct_retained($nav);
    skip 'a directory mtime cannot be set and restored exactly on this filesystem', 4
      if !$staged || !$restored;
    skip 'the retained parent stat fields move on this filesystem whatever the mtime', 4
      if !defined $before_fields || $after_fields ne $before_fields;
    my ( $pages, $error ) = _ct_load( $disp, $skill, $root );
    is( _ct_routes($primed), 'nav/foo.tt',
        'child type empty premise: primed with foo.tt the file' );
    is( $after_fields, $before_fields,
        'child type empty premise: the retained parent fields stand' );
    is( $error, q{}, 'child type empty: an empty directory raises nothing' );
    ok( $error eq q{} && _ct_routes($pages) eq q{},
        'child type empty: the obsolete route is gone, not served' );
}

# Ordinary swap, mtime left where the swap put it: the road
# itself works today, so the reds above are the restored
# mtime and nothing else.
SKIP: {
    my ( $skill, $root, $nav ) = _ct_fixture();
    my $foo = File::Spec->catfile( $nav, 'foo.tt' );
    _ct_write( $foo, "I623 foo the file\n" );
    my $staged = _ct_set_mtime($nav);
    my $disp = Local::I623CountScans->new( paths => $paths );
    my ( $primed, undef ) = _ct_load( $disp, $skill, $root );
    unlink $foo or die "$foo: $!";
    mkdir $foo or die "$foo: $!";
    _ct_write( File::Spec->catfile( $foo, 'nested.tt' ), "I623 nested fragment\n" );
    my @stat = Time::HiRes::stat($nav);
    skip 'a directory mtime cannot be set exactly on this filesystem', 4 if !$staged;
    my ( $pages, $error ) = _ct_load( $disp, $skill, $root );
    is( _ct_routes($primed), 'nav/foo.tt',
        'child type ordinary premise: primed with foo.tt the file' );
    ok( @stat && $stat[9] != $ct_when,
        'child type ordinary premise: the swap really moved the parent mtime' );
    is( $error, q{}, 'child type ordinary: the load raises nothing' );
    is( _ct_routes($pages), 'nav/foo.tt/nested.tt',
        'child type ordinary: a swap that moves the mtime is discovered' );
}

# Directory becomes file, parent mtime restored: the twin.
# The cached tree names foo.tt as a directory of its own, so
# this direction has a second witness and must stay green
# whatever the fix does to the parent fingerprint.
SKIP: {
    my ( $skill, $root, $nav ) = _ct_fixture();
    my $foo = File::Spec->catdir( $nav, 'foo.tt' );
    mkdir $foo or die "$foo: $!";
    _ct_write( File::Spec->catfile( $foo, 'nested.tt' ), "I623 nested fragment\n" );
    my $staged = _ct_set_mtime($nav);
    my $disp = Local::I623CountScans->new( paths => $paths );
    my ( $primed, undef ) = _ct_load( $disp, $skill, $root );
    my $before_fields = _ct_retained($nav);
    unlink File::Spec->catfile( $foo, 'nested.tt' ) or die $!;
    rmdir $foo or die "$foo: $!";
    _ct_write( $foo, "I623 foo the file again\n" );
    my $restored     = _ct_set_mtime($nav);
    my $after_fields = _ct_retained($nav);
    skip 'a directory mtime cannot be set and restored exactly on this filesystem', 5
      if !$staged || !$restored;
    skip 'the retained parent stat fields move on this filesystem whatever the mtime', 5
      if !defined $before_fields || $after_fields ne $before_fields;
    my ( $pages, $error ) = _ct_load( $disp, $skill, $root );
    is( _ct_routes($primed), 'nav/foo.tt/nested.tt',
        'child type twin premise: primed with foo.tt the directory' );
    is( $after_fields, $before_fields,
        'child type twin premise: the retained parent fields stand' );
    is( $error, q{}, 'child type twin: the load raises nothing' );
    is( _ct_routes($pages), 'nav/foo.tt',
        'child type twin: the file that replaced the directory is discovered' );
    is( $pages->[0] ? $pages->[0]{meta}{raw_instruction} : undef,
        "I623 foo the file again\n", 'child type twin: its content is the page served' );
}


done_testing();

__END__

=head1 NAME

t/1205-issue623-nav-cache-first-hit.t - literal nav cache first hit

=head1 PURPOSE

Pin issue 623: the load right after a ctime-moving prime hits, and a
child that changes type under a restored parent mtime is rediscovered.

=head1 WHY IT EXISTS

Proof 1217 reded t/1011 test 428 on the VM overlay; the page was
cached under a pre-read fingerprint.

=head1 WHEN TO USE

Every suite run touching SkillDispatcher nav caching.

=head1 HOW TO USE

prove -Ilib t/1205-issue623-nav-cache-first-hit.t

=head1 WHAT USES IT

The D2 test suite and coverage gate.

=head1 EXAMPLES

A priming read that moves atime and ctime, then an unchanged load.

=cut
