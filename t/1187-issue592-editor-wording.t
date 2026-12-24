use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::More;
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die $!;
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $app = Developer::Dashboard::Web::App->new(
    auth => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages => Developer::Dashboard::PageStore->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ) );
my $r = $app->handle( path => '/', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
my $html = $r->[2];
if ( ref $html eq 'HASH' && ref $html->{stream} eq 'CODE' ) {
    my $out = ''; $html->{stream}->( sub { $out .= $_[0] if defined $_[0] } ); $html = $out;
}
is( $r->[0], 200, 'fresh editor serves' );
ok( index( $html, 'Most pages can leave it empty.' ) >= 0, 'HEAD sentence true in both views' );
ok( index( $html, 'as explained under How Tab works.' ) >= 0, 'CODE1 names the heading, not a direction' );
ok( index( $html, 'ICON, HEAD, BOOKMARK, NOTE, HTML and CODE1 are not created yet.' ) >= 0,
    'fresh summary names the computed missing sections' );
ok( index( $html, 'ICON, BOOKMARK and NOTE are in the section list.' ) >= 0, 'intro without direction' );
ok( index( $html, 'add HEAD from the section list.' ) >= 0, 'HEAD alert without direction' );
ok( index( $html, 'Every section named in the section list that is not on this page yet carries a purpose line there.' ) >= 0,
    'fresh view limits the purpose-line claim to named sections' );
for my $old ( 'on the left', 'on the right', 'first pages', 'the rest are not created' ) {
    ok( index( $html, $old ) < 0, "fresh view carries no '$old'" );
}

my %existing = map { $_ => 'present' } qw(TITLE BOOKMARK NOTE STASH HTML CODE1);
$existing{ICON} = 'missing'; $existing{HEAD} = 'missing';
my $intro = Developer::Dashboard::Web::App::_editor_intro_html( \%existing );
my $guide = Developer::Dashboard::Web::App::_editor_guide_html( \%existing );
ok( index( $intro, 'the section list carries the state of every section up to CODE9999, on the page or not.' ) >= 0,
    'existing intro true with missing chips' );
for my $old ( 'on the left', 'on the right' ) {
    ok( index( $intro . $guide, $old ) < 0, "existing view carries no '$old'" );
}
ok( index( $guide, 'ICON and HEAD are not created yet.' ) >= 0, 'existing plural names unchanged' );
ok( index( $guide, 'Every section named in the section list that is not on this page yet carries a purpose line there.' ) >= 0,
    'existing view limits the purpose-line claim to named sections' );

my %one = map { $_ => 'present' } qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML);
$one{CODE1} = 'missing';
ok( index( Developer::Dashboard::Web::App::_editor_guide_html( \%one ),
    'CODE1 is not created yet.' ) >= 0, 'singular missing' );
my %none = map { $_ => 'present' } qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);
ok( index( Developer::Dashboard::Web::App::_editor_guide_html( \%none ),
    'every section is on this page.' ) >= 0, 'none missing' );
done_testing();

__END__

=head1 NAME

t/1187-issue592-editor-wording.t - five editor sentences true in every view

=head1 SYNOPSIS

prove -Ilib -Iblib/lib -Iblib/arch t/1187-issue592-editor-wording.t

=head1 DESCRIPTION

Ada passes 17 to 21: no first pages, no left or right directions,
the rail carries missing sections too, and the fresh summary names
the computed missing sections.

=head1 PURPOSE

Pin Ada's five corrected editor sentences in both views.

=head1 WHY IT EXISTS

The old sentences were false on a phone or a returning page, and
the fresh summary hid names the code already computed.

=head1 WHEN TO USE

When changing editor wording.

=head1 HOW TO USE

Run with prove as above.

=head1 WHAT USES IT

The issue 592 TDD cycle.

=head1 EXAMPLES

A phone render carries no on-the-left direction.

=head1 EXPECTED STATE

Red at master on the five sentences; singular, none and existing
plural controls green.

=cut
