use strict;
use warnings;

use Encode qw(encode FB_CROAK LEAVE_SRC);
use File::Temp qw(tempdir);
use File::Spec;
use Test::More;

BEGIN {
    package Win32::API;

    our ( $ACP, $ATTRIBUTES, $LAST_WIDE_PATH, $GETACP_CALLS );
    our ( $REAL_NEW, $REAL_CALL );
    $ACP           = 1252;
    $ATTRIBUTES    = 0x10;
    $GETACP_CALLS  = 0;
    if ( $^O eq 'MSWin32' ) {
        require Win32::API;
        $REAL_NEW  = \&Win32::API::new;
        $REAL_CALL = \&Win32::API::Call;
    }
    else {
        $INC{'Win32/API.pm'} = __FILE__;
    }

    # Supplies deterministic GetACP and GetFileAttributesW responses while
    # retaining the exact UTF-16 path passed by the Windows reparse check.
    # Input: Win32::API constructor arguments and a wide path for Call().
    # Output: mock API object, ACP integer, or ordinary directory attributes.
    no warnings 'redefine';
    *new = sub {
        my ( $class, undef, $function ) = @_;
        return bless { function => $function }, $class;
    };

    *Call = sub {
        my ( $self, $wide_path ) = @_;
        if ( $self->{function} eq 'GetACP' ) {
            $GETACP_CALLS++;
            return $ACP;
        }
        if ( $self->{function} eq 'GetFileAttributesW' ) {
            $LAST_WIDE_PATH = $wide_path;
            return $ATTRIBUTES;
        }
        die "Unexpected Win32 API call: $self->{function}\n";
    };
}

use lib 'lib';
use Developer::Dashboard::PageStore;
use Developer::Dashboard::IndicatorStore::Watch;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PathRegistry;

# _assert_acp_path($label, $codepage, $path_bytes, $expected_text)
# Checks that a byte path is converted using the selected Windows ACP.
# Input: description, ACP number, native path bytes, and expected characters.
# Output: none; reports conversion assertions through Test::More.
sub _assert_acp_path {
    my ( $label, $codepage, $path_bytes, $expected_text ) = @_;
    local $Win32::API::ACP = $codepage;
    local $Win32::API::LAST_WIDE_PATH;
    local $Win32::API::GETACP_CALLS = 0;

    my $is_reparse = Developer::Dashboard::PageStore::_windows_reparse($path_bytes);

    is( $is_reparse, 0, "$label: ordinary directory is not a reparse point" );
    is(
        $Win32::API::LAST_WIDE_PATH,
        encode( 'UTF-16LE', $expected_text ) . "\0\0",
        "$label: wide API receives the exact ACP-decoded path"
    );
    is( $Win32::API::GETACP_CALLS, 1, "$label: conversion reads the active codepage" );
}

my $root = "C:\\pages\\";

_assert_acp_path(
    'CP1252 euro byte',
    1252,
    $root . pack( 'C', 0x80 ) . "\\child",
    "C:\\pages\\\x{20ac}\\child",
);

_assert_acp_path(
    'CP1252 bytes that also form valid UTF-8',
    1252,
    $root . pack( 'C*', 0xc3, 0xa9 ) . "\\child",
    "C:\\pages\\\x{00c3}\x{00a9}\\child",
);

my $cp932_bytes = encode( 'cp932', "\x{3042}" );
_assert_acp_path(
    'CP932 multibyte character',
    932,
    $root . $cp932_bytes . "\\child",
    "C:\\pages\\\x{3042}\\child",
);

_assert_acp_path(
    'CP65001 UTF-8 code page',
    65001,
    $root . encode( 'UTF-8', "\x{00e9}" ) . "\\child",
    "C:\\pages\\\x{00e9}\\child",
);

{
    local $Win32::API::ACP = 1252;
    local $Win32::API::LAST_WIDE_PATH;
    local $Win32::API::ATTRIBUTES = 0x410;
    is(
        Developer::Dashboard::PageStore::_windows_reparse( "C:\\pages\\" . pack( 'C', 0x80 ) ),
        1,
        'a real reparse attribute still refuses the ACP-decoded path'
    );
}

my $native_xs_path = 'xlib/Native.xs';
open my $native_xs_fh, '<:raw', $native_xs_path
  or die "Unable to read $native_xs_path: $!";
local $/;
my $native_xs = <$native_xs_fh>;
close $native_xs_fh or die "Unable to close $native_xs_path: $!";
$native_xs =~ s/\r\n/\n/g;
my ($watch_xs) = $native_xs =~ /(\nSV \*\n_xs_win32_find_first_change\(path\).*?\n# _xs_win32_wait\(handle\))/s;
ok( defined $watch_xs, 'the Windows watcher XS body is present for the source contract checks' );
like( $watch_xs, qr/SvPVbyte\(path,\s*path_length\)/,
    'the Windows watcher consumes the product path as ACP bytes' );
like( $watch_xs, qr/MultiByteToWideChar\(CP_ACP,\s*MB_ERR_INVALID_CHARS/,
    'the Windows watcher converts ACP bytes to its wide API path' );
unlike( $watch_xs, qr/SvPVutf8\(path,\s*path_length\)/,
    'the Windows watcher does not reinterpret disk bytes as UTF-8' );

my $page_store_path = 'lib/Developer/Dashboard/PageStore.pm';
open my $page_store_fh, '<:raw', $page_store_path
  or die "Unable to read $page_store_path: $!";
my $page_store_source = do { local $/; <$page_store_fh> };
close $page_store_fh or die "Unable to close $page_store_path: $!";
like(
    $page_store_source,
    qr/my \$encoding = \$acp == 65001 \? 'UTF-8' : "cp\$acp";/,
    'the UTF-8 Windows code page uses Encode UTF-8 rather than a cp65001 alias'
);

SKIP: {
    skip 'real Windows API proof runs on the Windows workflow leg', 7 if $^O ne 'MSWin32';

    no warnings 'redefine';
    local *Win32::API::new  = $Win32::API::REAL_NEW;
    local *Win32::API::Call = $Win32::API::REAL_CALL;

    require Win32::API;
    my $get_acp = Win32::API->new( 'kernel32', 'GetACP', '', 'N' )
      or die "Unable to construct GetACP API: $^E";
    my $acp = $get_acp->Call();
    die "Windows ANSI code page is unreadable\n" if !defined $acp || $acp !~ /\A\d+\z/ || $acp < 1;
    my $component;
    my $encoding = $acp == 65001 ? 'UTF-8' : "cp$acp";
    for my $candidate ( "\x{00e9}", "\x{20ac}", "\x{3042}", "\x{4e2d}", "\x{ac00}" ) {
        my $acp_encoded = eval { encode( $encoding, $candidate, FB_CROAK | LEAVE_SRC ) };
        next if !defined $acp_encoded || !length $acp_encoded || $acp_encoded !~ /[^\x00-\x7f]/;
        $component = encode( 'UTF-8', $candidate );
        last;
    }
    die "Windows ACP $acp has no representable non-ASCII test character\n" if !defined $component;

    my $root = tempdir( CLEANUP => 1 );
    utf8::downgrade( $root, 1 ) or die "Windows temporary path is not representable as bytes\n";
    my $path = File::Spec->catdir( $root, 'issue754-' . $component );
    mkdir $path or die "Unable to create ACP-byte watch directory: $!";
    my $reparse = Developer::Dashboard::PageStore::_windows_reparse($path);
    is( $reparse, 0, 'real Windows reparse check accepts an existing ACP-byte directory' );

    my $junction_target = File::Spec->catdir( $root, 'issue754-junction-target' );
    mkdir $junction_target or die "Unable to create Windows junction target: $!";
    my $junction = File::Spec->catdir( $root, 'issue754-junction' );
    my $junction_status = system( 'cmd', '/d', '/c', 'mklink', '/J', $junction, $junction_target );
    die "Unable to create Windows junction fixture (status=$junction_status): $!\n"
      if $junction_status != 0;
    is(
        Developer::Dashboard::PageStore::_windows_reparse($junction),
        1,
        'real Windows reparse check refuses a junction'
    );
    rmdir $junction or die "Unable to remove Windows junction fixture: $!";

    my $handle = Developer::Dashboard::IndicatorStore::Watch::_xs_win32_find_first_change($path);
    ok( defined $handle && $handle, 'real Windows watcher arms on the ACP-byte non-ASCII directory' );
    ok( Developer::Dashboard::IndicatorStore::Watch::_xs_win32_close_change($handle),
        'real Windows watcher closes the notification handle' );

    my $dashboard_home = File::Spec->catdir( $root, 'issue754-dashboard-home' );
    mkdir $dashboard_home or die "Unable to create dashboard home fixture: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $dashboard_home );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $page_id = 'issue754-' . $component . '/child';
    my $page = Developer::Dashboard::PageDocument->new(
        id     => $page_id,
        title  => 'Issue 754 ACP path',
        layout => { body => 'ACP byte path proof' },
    );
    my $first_save = eval { $store->save_page($page); 1 };
    ok( $first_save, 'the first saved page write creates a non-ASCII ACP ancestor' )
      or diag $@;
    my $repeat_save = eval { $store->save_page($page); 1 };
    ok( $repeat_save, 'a repeated page write accepts the existing non-ASCII ACP ancestor' )
      or diag $@;
    ok( -f $store->page_file($page_id), 'the repeated page write leaves the nested page on disk' );
}

SKIP: {
    skip 'flagged-string conversion uses the deterministic CP1252 mock', 2 if $^O eq 'MSWin32';

    local $Win32::API::ACP = 1252;
    local $Win32::API::LAST_WIDE_PATH;
    local $Win32::API::GETACP_CALLS = 0;
    is(
        Developer::Dashboard::PageStore::_windows_reparse("C:\\pages\\\x{20ac}"),
        0,
        'a Perl Unicode path inside the ACP is converted to its ordinary directory'
    );
    is(
        $Win32::API::LAST_WIDE_PATH,
        encode( 'UTF-16LE', "C:\\pages\\\x{20ac}" ) . "\0\0",
        'a Perl Unicode path is encoded to ACP bytes before the wide API conversion'
    );
}

done_testing();

__END__

=head1 NAME

t/1276-issue754-windows-acp-byte-road.t - pin Windows ACP path conversion for wide reparse checks

=head1 PURPOSE

This ticket test pins how Developer::Dashboard::PageStore converts a Windows
path from its active ANSI code page before calling the wide reparse API. A
mock Win32::API boundary records the exact UTF-16 path and supplies an ordinary
directory attribute result. The CP1252 and CP932 cases cover inside-ACP bytes,
including CP1252 bytes that can also be read as valid UTF-8; ACP 65001 uses
Encode's UTF-8 name. The test prevents UTF-8 guessing and Latin-1 fallback from
changing the directory being judged.

=head1 WHY IT EXISTS

Windows stores these paths as ACP bytes, while GetFileAttributesW accepts
UTF-16. A conversion that guesses UTF-8 or treats every byte as Latin-1 can
inspect a different directory and falsely refuse a safe nested page or miss a
real reparse point.

=head1 WHEN TO USE

Run this test when the Windows reparse path conversion, watcher conversion, or
the ACP byte-path contract changes. The real watcher integration is judged on
the Windows workflow leg; this test's mock keeps the PageStore conversion
regressions runnable on Linux.

=head1 HOW TO USE

    prove -lv t/1276-issue754-windows-acp-byte-road.t

The assertions select CP1252, CP932, and ACP 65001 explicitly at the mocked
Win32 API boundary. They verify the requested codepage is read and compare the
wide API argument byte-for-byte with the expected UTF-16 path. They do not
claim a Windows filesystem or watcher integration result.

=head1 WHAT USES IT

The Issue 754 test set and the Developer::Dashboard::PageStore reparse guard.

=head1 EXAMPLES

The CP1252 euro case passes byte 80 to the guard and expects U+20AC in its
UTF-16 argument. A separate CP1252 case uses bytes C3 A9, which are also valid
UTF-8 but mean U+00C3 followed by U+00A9 in CP1252. The CP932 case converts the
two-byte representation of U+3042 to that same character in the wide call. A
separate flagged Perl Unicode string checks that text is first encoded to the
active ACP before the same wide conversion. The Windows integration builds its
ancestor from UTF-8 page-id bytes and verifies that the ACP interpretation
matches the name actually placed on disk by the Perl byte filesystem road.

=head1 LIMITS

The Linux assertions validate conversion at the Perl and XS source boundaries.
On Windows, the same test creates non-ASCII directories through ACP bytes and
checks repeated nested page saves, the real reparse and watcher APIs, and
refusal of a real junction.

=cut
