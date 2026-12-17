use strict;
use warnings;

# t/1171-issue550-click-runs-tooltip.t
#
# Issue 550 (Mac system menu): the entry click never fires,
# because the hint submenu stands on the same item as the
# action and AppKit does not fire a submenu item's own
# action. Issue 536 cases 41 (left click runs nothing), 43
# (double click likewise), 55 (no keyboard road: Return
# opens the submenu) and 58 (the menu stays open on the hint
# instead of running and closing) are one root.
#
# Michael's ruling, 17 Dec 2026, via Ryan: shape B. The click
# runs; the hint is a tooltip. The contracted construction,
# in the issue 521 manner - a fix in another shape is a
# contract change through Ryan first, never a silent pass or
# a silent red here:
#
# - A leaf entry keeps its standard target, action and name,
#   and carries NO submenu. The one submenu assignment left
#   in buildMenu is the real-children branch.
# - The hint rides item.toolTip, at build and again in the
#   payloads update path, so a refreshed hint is the tooltip
#   the user sees, not a title on a surface that no longer
#   exists.
# - The detail is still recorded by name at build and on
#   update, and the detail command still presents it.
#
# What B does not state, and this file does not invent: the
# user's road to the detail window. Before B the hint item's
# click opened it; a tooltip takes no click, so under B as
# ruled only the programmatic detail command reaches it.
# That is an open product question for Ryan, named here so
# the fix cannot close it by accident.
#
# Keyboard, double click and menu closing follow from the
# construction - a standard item with an action and no
# submenu fires on Return and on click, and AppKit closes
# the menu - but that is AppKit behaviour, and this file
# does not claim it. The rig acceptance (click runs exactly
# once, Return runs, menu closes, tooltip shows) is still
# owed on the real Mac; no rig route stood when these pins
# were written, and a Linux green is not that evidence.
#
# Beyond honest source pinning, named not chased: a dead
# branch carrying the contracted lines, or the construction
# moved to a helper method this file does not read. The
# hostile read catches those; a move is a contract change
# through Ryan.

use File::Spec;
use FindBin qw($Bin);
use Test::More;

use Developer::Dashboard::System::Menu ();
use JSON::XS                            ();

# --- the wire premise, load-bearing ---------------------------
#
# One production-shaped entry reaches the helper carrying
# click, hint and detail together, with no children of its
# own. If this stops being true the source cells below judge
# a construction nothing exercises, so it is asserted, not
# assumed.

my @ops;
my $menu = Developer::Dashboard::System::Menu->menu();
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub { q{} };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 1 ? 1 : 0;
    };
    $menu->run(
        [
            {
                name => 'D2',
                icon => 'x',
                menu => [
                    {
                        name   => 'pay.status',
                        icon   => 'P',
                        click  => sub { 1 },
                        hint   => 'PAYLOAD_HINT',
                        detail => 'PAYLOAD_DETAIL',
                    },
                ],
            },
        ]
    );
}
my ($run_op) = grep { ( $_->{op} // '' ) eq 'run' } @ops;
ok( $run_op, 'premise: the run command reached the helper seam' );
my ($child) = @{ $run_op->{items}[0]{menu} // [] };
is( $child->{click} // '', 'callback',
    'premise: the entry carries its click as a callback' );
is( $child->{hint} // '', 'PAYLOAD_HINT',
    'premise: the same entry carries its hint' );
is( $child->{detail} // '', 'PAYLOAD_DETAIL',
    'premise: the same entry carries its detail' );
ok( !exists $child->{menu},
    'premise: the entry has no children of its own - any '
      . 'submenu on it is the helper\'s own making' );

# --- the contracted construction ------------------------------

my $helper_path = File::Spec->catfile(
    $Bin, '..', 'native', 'system_menu_helper_mac.m' );
open my $fh, '<', $helper_path or die "Unable to read $helper_path: $!";
my $source = do { local $/; <$fh> };
close $fh;

# JUDGE BEGIN
sub _strip_comments {
    my ($text) = @_;
    $text =~ s{/\*.*?\*/}{}gs;
    $text =~ s{//[^\n]*}{}g;
    return $text;
}

sub _braced {
    my ( $text, $open ) = @_;
    my $depth = 0;
    for my $i ( $open .. length($text) - 1 ) {
        my $ch = substr( $text, $i, 1 );
        $depth++ if $ch eq '{';
        $depth-- if $ch eq '}';
        return substr( $text, $open, $i - $open + 1 )
          if $depth == 0;
    }
    return undef;
}

sub _method {
    my ( $text, $signature ) = @_;
    my $at = index( $text, $signature );
    return undef if $at < 0;
    my $open = index( $text, '{', $at );
    return undef if $open < 0;
    return _braced( $text, $open );
}

sub _judge {
    my ($raw) = @_;
    my $code  = _strip_comments($raw);
    my $build = _method( $code, '- (NSMenu *)buildMenu:' ) // '';
    my $update =
      _method( $code, '- (void)setPayloadsHint:' ) // '';
    my @submenu_writes =
      $build =~ /(\.\s*submenu\s*=[^;]*;|setSubmenu\s*:[^\]]*\])/g;
    return {
        build_read   => length $build,
        update_read  => length $update,
        real_submenu => (
            $build =~ /\.\s*submenu\s*=\s*\[self\s+buildMenu\s*:\s*children\s*\]/
            ? 1 : 0
        ),
        submenu_writes => \@submenu_writes,
        action => (
            $build =~ /item\.target\s*=\s*self\s*;/s
              && $build =~ /item\.action\s*=\s*\@selector\(\s*menuItemClicked:\s*\)/
              && $build =~ /item\.representedObject\s*=\s*name\s*;/
            ? 1 : 0
        ),
        build_tooltip =>
          ( $build =~ /item\.toolTip\s*=[^;]*\bhint\b[^;]*;/s ? 1 : 0 ),
        hint_item => ( $build =~ /hintItemClicked/ ? 1 : 0 ),
        detail_recorded =>
          ( $build =~ /self\.detailsByName\[name\]\s*=/ ? 1 : 0 ),
        update_tooltip =>
          ( $update =~ /item\.toolTip\s*=[^;]*\bhint\b[^;]*;/s ? 1 : 0 ),
        update_submenu => ( $update =~ /submenu/ ? 1 : 0 ),
        update_detail =>
          ( $update =~ /self\.detailsByName\[name\]\s*=/ ? 1 : 0 ),
        detail_command =>
          ( $code =~ /presentDetailForName/ ? 1 : 0 ),
    };
}
# JUDGE END

my $v = _judge($source);
ok( $v->{build_read} > 0,
    'premise: buildMenu is read whole, braced' );
ok( $v->{update_read} > 0,
    'premise: the payloads update path is read whole, braced' );
ok( $v->{real_submenu},
    'guard: a real children menu still gets its submenu' );
ok( $v->{action},
    'guard: the entry keeps target, menuItemClicked action '
      . 'and its name' );
is( scalar @{ $v->{submenu_writes} }, 1,
    'issue 550: the only submenu assignment in buildMenu is '
      . 'the real-children one - no submenu stands on a click '
      . 'entry to swallow its action' )
  or diag 'submenu writes: ', join ' | ', @{ $v->{submenu_writes} };
ok( $v->{build_tooltip},
    'issue 550: the hint rides item.toolTip at build' );
ok( !$v->{hint_item},
    'issue 550: no hint item is built in buildMenu' );
ok( $v->{detail_recorded},
    'guard: the detail is still recorded by name at build' );
ok( $v->{update_tooltip},
    'issue 550: a refreshed hint becomes the tooltip in the '
      . 'payloads update path' );
ok( !$v->{update_submenu},
    'issue 550: the update path touches no submenu' );
ok( $v->{update_detail},
    'guard: the update path still records the detail by name' );
ok( $v->{detail_command},
    'guard: the detail presentation path still stands' );

done_testing();

__END__

=head1 NAME

t/1171-issue550-click-runs-tooltip.t - pins for the Mac menu click the hint submenu swallowed, under the ruled shape B: click runs, hint as tooltip

=head1 PURPOSE

Pin the contracted helper construction for issue 550: a leaf
menu entry keeps its standard target, action and name and
carries no submenu, the one submenu assignment in buildMenu
is the real-children branch, the hint rides item.toolTip at
build and in the payloads update path, and the detail is
still recorded by name with its presentation path standing.

=head1 WHY IT EXISTS

Issue 536 cases 41, 43, 55 and 58, one root: every
production entry carries click, hint and detail, the helper
set the action and then assigned the hint submenu to the
same item, and AppKit does not fire a submenu item's own
action. Clicking opened the submenu, Return opened the
submenu, the collector never ran. Michael ruled shape B on
17 Dec 2026: the click runs, the hint is a tooltip.

=head1 WHEN TO USE

On any change to native/system_menu_helper_mac.m menu
construction or payloads handling, and as the TDD pins for
issue 550. A construction in another shape is a contract
change through Ryan first.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch \
      t/1171-issue550-click-runs-tooltip.t

The wire premise runs in process; the construction cells
read the helper source comment-stripped and braced by
method. No Mac is needed, and no AppKit behaviour is
claimed: the rig acceptance is owed separately.

=head1 WHAT USES IT

The issue 550 branch, its second-tester pin check, hostile
read and proofs. The open product question it names - the
user's road to the detail window under B, a tooltip taking
no click - is Ryan's, not this file's to settle.

=head1 EXAMPLES

Red on master b303ffa2 for exactly the submenu, tooltip and
update-path cells; the premise and guard cells green. A
comment carrying the contracted lines does not pass, and
re-adding a submenu assignment in buildMenu reds the count.

=cut
