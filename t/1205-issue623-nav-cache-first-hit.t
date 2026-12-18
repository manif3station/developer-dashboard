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
# on the section clock: after a delay past the two second
# window, the fixture is touched and re-primed, so a differing
# disk still drops.
{
    Time::HiRes::sleep(2.2);
    my $now = time();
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

done_testing();

__END__

=head1 NAME

t/1205-issue623-nav-cache-first-hit.t - literal nav cache first hit

=head1 PURPOSE

Pin issue 623: the load right after a ctime-moving prime hits.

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
