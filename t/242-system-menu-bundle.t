use strict;
use warnings;

use File::Spec;
use Test::More;
use Developer::Dashboard::Version ();

my $loaded = eval { require Developer::Dashboard::System::Menu; 1 };
plan skip_all => 'system-menu XS bundle is unavailable or out of date'
  if !$loaded;
pass('system-menu API loads through the Dashboard XS bundle');

SKIP: {
    skip 'system-menu API is not loadable yet', 6 if !$loaded;

    is(
        $Developer::Dashboard::System::Menu::VERSION,
        $Developer::Dashboard::Version::VERSION,
        'system-menu module shares the distribution version',
    );

    for my $xs_method (qw(_start _command_json _read_events _stop _running)) {
        ok(
            Developer::Dashboard::System::Menu->can($xs_method),
            "$xs_method is registered in the shared Dashboard XS bundle",
        );
    }

}

SKIP: {
    my $helper_name = $^O eq 'MSWin32' ? 'system_menu_helper.exe' : 'system_menu_helper';
    # The helper is built beside the loaded Dashboard XS bundle, not
    # necessarily beside the current directory: prove may run from a
    # checkout whose blib lives elsewhere (Jenkins runs prove from a
    # fresh checkout with -I pointing at an existing blib, so the old
    # cwd-relative path found nothing). Resolve it from the loaded
    # shared object instead; fall back to the old path if the bundle
    # cannot be found.
    my ($bundle) = grep {
        ( File::Spec->splitpath($_) )[2] =~ /\ADashboard[^\/\\]*\.(?:so|dll|bundle)\z/i
    } @DynaLoader::dl_shared_objects;
    my $helper = defined $bundle
        ? File::Spec->catfile( ( File::Spec->splitpath($bundle) )[1], $helper_name )
        : File::Spec->catfile(
            'blib', 'arch', 'auto', 'Developer', 'Dashboard', $helper_name,
        );
    if ( $^O eq 'linux' || $^O eq 'MSWin32' ) {
        # Issue 871: the supported system menu is macOS only, so
        # configure builds no helper on Linux or Windows, whatever
        # toolchain the leg carries.
        ok( !-f $helper,
            "no native helper is built beside the Dashboard XS bundle on $^O (issue 871)" );
    }
    elsif ( $^O ne 'darwin' ) {
        skip "System Menu native helper is unsupported on $^O; configure proceeds without it", 1;
    }
    else {
        ok( -f $helper, 'native platform helper is built beside the Dashboard XS bundle' );
    }
}

done_testing;

__END__

=head1 NAME

t/242-system-menu-bundle.t - shared XS bundle registration tests

=head1 PURPOSE

Verifies that the native System Menu API loads through the existing
Developer::Dashboard XS extension rather than requiring a second extension
object with a separately versioned ABI. It also checks the platform helper
beside the bundle: on macOS the helper is built there; on Linux and Windows
no helper is built, because the supported system menu is macOS only
(issue 871); and on an operating system where the helper is unsupported the
assertion skips with that reason named, because configure there proceeds
without the helper (issue 312).

=head1 WHY IT EXISTS

System Menu owns native helper-process startup, command transport, event reads,
shutdown, and running-state checks. These XSUBs must be installed under the
System::Menu package by the Dashboard shared extension so normal Perl callers
can use the existing Developer::Dashboard::* module namespace. The native API
and XSUB checks run on every leg; the helper beside the bundle is a macOS
artefact only since issue 871.

=head1 WHEN TO USE

Run this test after changing the System Menu XS source, the main XS include
list, or the Perl module's XS loading path. It is intended to catch accidental
creation of a second XS bundle or missing XSUB registration before any native
helper is started. On Linux and Windows the helper-file assertion expects
no helper beside the bundle (issue 871); setting
C<DD_REQUIRE_SYSTEM_MENU_HELPER=1> there makes configure fail, because the
helper is unsupported on those platforms.

=head1 HOW TO USE

Run inside the project dev container after generating the Makefile and building
the XS extension:

  prove -Iblib/lib -Iblib/arch -Ilib -lv t/242-system-menu-bundle.t

=head1 WHAT USES IT

The distribution test suite runs this contract alongside configuration and
runner lifecycle tests. The installed System::Menu module relies on the same
Dashboard XS object as HtmlEscape and GoRoutine. No Linux or Windows helper
binary is built (issue 871); the macOS helper is built beside the bundle on
darwin.

=head1 EXAMPLES

Check the test through the Docker dev service:

  d2 docker compose exec dev prove -Iblib/lib -Iblib/arch -Ilib -lv t/242-system-menu-bundle.t

Load the module after building the distribution:

  perl -Iblib/lib -Iblib/arch -Ilib -MDeveloper::Dashboard::System::Menu -e 'print "$Developer::Dashboard::System::Menu::VERSION\n"'

=cut
