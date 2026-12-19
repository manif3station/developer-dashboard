package Developer::Dashboard::CLI::SeededPages;

use strict;
use warnings;

our $VERSION = '6.59';

use File::Spec;
use Developer::Dashboard::JSON qw(json_decode json_encode);
use Developer::Dashboard::SeedSync ();
use Developer::Dashboard::PageDocument;

# page_for_id($id)
# Loads one seeded bookmark page by its saved bookmark id.
# Input: seeded bookmark id string.
# Output: Developer::Dashboard::PageDocument object.
sub page_for_id {
    my ($id) = @_;
    die "Unknown seeded page id '$id'\n";
}

# seed_manifest_path(%args)
# Resolves the runtime manifest file that records the last shipped md5 written
# for each dashboard-managed seeded page.
# Input: hash containing a required path registry under the "paths" key.
# Output: absolute manifest file path string.
sub seed_manifest_path {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    return File::Spec->catfile( $paths->config_root, 'seeded-pages.json' );
}

# known_managed_page_md5s($id)
# Returns the list of md5 digests that identify shipped dashboard-managed
# copies of one seeded page across current and bridged older releases.
# Input: seeded bookmark id string.
# Output: ordered list of lowercase md5 hex strings.
sub known_managed_page_md5s {
    return;
}

# is_known_managed_page_md5(%args)
# Decides whether one md5 digest belongs to a shipped dashboard-managed seeded
# page copy that may be refreshed automatically.
# Input: seeded bookmark id string under "id" and md5 hex string under "md5".
# Output: boolean true when the digest belongs to a known dashboard-managed copy.
sub is_known_managed_page_md5 {
    my (%args) = @_;
    my $md5 = $args{md5} || '';
    return 0 if $md5 eq '';
    return 0;
}

# ensure_seeded_page(%args)
# Writes or refreshes one shipped seeded page only when the target is missing,
# unchanged from a known dashboard-managed copy, or matches the recorded seed
# manifest md5. Diverged user-edited pages are preserved.
# Input: hash containing required page store, path registry, and page document
# under "pages", "paths", and "page".
# Output: status string: created, updated, current, or preserved.
sub ensure_seeded_page {
    my (%args) = @_;
    my $pages = $args{pages} || die 'Missing page store';
    my $paths = $args{paths} || die 'Missing paths registry';
    my $page  = $args{page}  || die 'Missing seeded page';
    if ( ref($page) ne 'Developer::Dashboard::PageDocument' ) {
        $page = Developer::Dashboard::PageDocument->from_hash($page);
    }

    my $id = $page->as_hash->{id} || die 'Missing seeded page id';
    my $wanted = $page->canonical_instruction;
    my $wanted_md5 = Developer::Dashboard::SeedSync::content_md5($wanted);

    my $current;
    my $loaded = eval {
        $current = $pages->read_saved_entry($id);
        1;
    };
    if ( !$loaded ) {
        die $@ if $@ !~ /Page '\Q$id\E' not found/;
        $pages->save_page($page);
        _record_manifest_md5(
            paths => $paths,
            id    => $id,
            md5   => $wanted_md5,
        );
        return 'created';
    }

    my $current_md5 = Developer::Dashboard::SeedSync::content_md5($current);
    if ( $current_md5 eq $wanted_md5 ) {
        _record_manifest_md5(
            paths => $paths,
            id    => $id,
            md5   => $wanted_md5,
        );
        return 'current';
    }

    if ( _manifest_md5_matches( paths => $paths, id => $id, md5 => $current_md5 )
        || is_known_managed_page_md5( id => $id, md5 => $current_md5 ) )
    {
        $pages->save_page($page);
        _record_manifest_md5(
            paths => $paths,
            id    => $id,
            md5   => $wanted_md5,
        );
        return 'updated';
    }

    return 'preserved';
}

# _read_manifest(%args)
# Loads the runtime seeded-page manifest when present.
# Input: hash containing a required path registry under the "paths" key.
# Output: hash reference of seeded-page manifest entries.
sub _read_manifest {
    my (%args) = @_;
    my $manifest_path = seed_manifest_path(%args);
    return {} if !-f $manifest_path;
    open my $fh, '<:raw', $manifest_path or die "Unable to read $manifest_path: $!";
    my $json = do { local $/; <$fh> };
    close $fh or die "Unable to close $manifest_path: $!";
    $json = '{}' if $json =~ /\A\s*\z/;
    my $manifest = json_decode($json);
    die "Seed manifest at $manifest_path must decode to a hash\n" if ref($manifest) ne 'HASH';
    return $manifest;
}

# _write_manifest(%args)
# Persists one seeded-page manifest hash to the runtime config tree.
# Input: hash containing a required path registry under "paths" and a manifest
# hash reference under "manifest".
# Output: manifest file path string.
sub _write_manifest {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $manifest = $args{manifest};
    die 'Missing seeded page manifest hash' if ref($manifest) ne 'HASH';
    my $manifest_path = seed_manifest_path( paths => $paths );
    open my $fh, '>:raw', $manifest_path or die "Unable to write $manifest_path: $!";
    print {$fh} json_encode($manifest);
    print {$fh} "\n";
    close $fh or die "Unable to close $manifest_path: $!";
    $paths->secure_file_permissions($manifest_path) if $paths->can('secure_file_permissions');
    return $manifest_path;
}

# _record_manifest_md5(%args)
# Records the latest shipped md5 for one seeded page in the runtime manifest.
# Input: hash containing required path registry, seeded page id, and md5 string
# under "paths", "id", and "md5".
# Output: recorded md5 string.
sub _record_manifest_md5 {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $id    = $args{id}    || die 'Missing seeded page id';
    my $md5   = $args{md5}   || die 'Missing seeded page md5';
    my $manifest = _read_manifest( paths => $paths );
    $manifest->{$id} = {
        asset => $id,
        md5   => $md5,
    };
    _write_manifest(
        paths    => $paths,
        manifest => $manifest,
    );
    return $md5;
}

# _manifest_md5_matches(%args)
# Checks whether the runtime manifest recorded one seeded page at the supplied
# md5 digest, proving the current file is still the last dashboard-managed copy.
# Input: hash containing required path registry, seeded page id, and md5 string.
# Output: boolean true when the manifest matches the supplied md5.
sub _manifest_md5_matches {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $id    = $args{id}    || '';
    my $md5   = $args{md5}   || '';
    return 0 if $id eq '' || $md5 eq '';
    my $manifest = _read_manifest( paths => $paths );
    my $recorded = $manifest->{$id}{md5} || '';
    return $recorded eq $md5 ? 1 : 0;
}

1;

__END__

=head1 NAME

Developer::Dashboard::CLI::SeededPages - manifest-based tracking for dashboard-managed starter pages

=head1 SYNOPSIS

  use Developer::Dashboard::CLI::SeededPages;
  my $status = Developer::Dashboard::CLI::SeededPages::ensure_seeded_page(
      page  => $page,
      pages => $page_store,
      paths => $paths,
  );

=head1 DESCRIPTION

Tracks the manifest used for dashboard-managed starter pages and owns the
non-destructive refresh contract for already-materialized saved pages. Core no
longer ships the extracted optional browser workspaces, so this module now
focuses on deciding whether an existing managed page may be refreshed safely
or must be preserved.

=for comment FULL-POD-DOC START

=head1 FUNCTIONS

=head2 page_for_id

Takes a seeded bookmark id string. No pages are seeded by the current release,
so there is no id it can resolve: every call dies with C<Unknown seeded page
id> and the id it was given. It stands so the seeding call sites keep one
shape if shipped pages return.

  my $page = eval {
      Developer::Dashboard::CLI::SeededPages::page_for_id('welcome') };
  # $page is undef and $@ names the unknown id: nothing is seeded now

=head2 seed_manifest_path

Takes named arguments with a required C<paths> registry, and dies without one.
Returns the F<seeded-pages.json> file path inside that registry's config root:
the manifest recording the last shipped md5 written for each
dashboard-managed seeded page. The manifest file is not created, but this is
not a read-only lookup: resolving the config root ensures that directory, so
an absent overlay, configured or runtime config directory (and any missing
parents) is created on the way through. The permission guarantee stops at the
supported roots, though, and on Windows it is best effort even there: an
overlay is hardened owner-only and a directory inside a runtime layer is
secured, but a Windows ACL update that fails on either is a loud warning, not
a death, and the path is still returned with whatever ACL it already had, so
a Windows caller must not read the returned path as proof of owner-only
permissions. A POSIX chmod failure still dies. A
C<DEVELOPER_DASHBOARD_CONFIGS> root
outside every runtime layer is created with a plain C<make_path> and the
securing step returns without hardening it, so it keeps whatever permissions
the umask gave it and a caller must not rely on more.

  my $manifest = Developer::Dashboard::CLI::SeededPages::seed_manifest_path(
      paths => $paths );   # a path, whether or not the file stands

=head2 known_managed_page_md5s

Takes a seeded bookmark id and returns the md5 digests that identify shipped
dashboard-managed copies of that page. The current release seeds no pages, so
the list is always empty.

  my @md5s = Developer::Dashboard::CLI::SeededPages::known_managed_page_md5s(
      'welcome' );   # empty in the current release

=head2 is_known_managed_page_md5

Takes named arguments C<id> and C<md5> and answers whether that digest belongs
to a shipped dashboard-managed copy that may be refreshed automatically. With
no seeded pages in the current release it always returns C<0>, an empty digest
included, so no saved page is ever treated as a managed copy on this evidence.

  my $managed = Developer::Dashboard::CLI::SeededPages::is_known_managed_page_md5(
      id => 'welcome', md5 => $digest );   # 0 in the current release

=head2 ensure_seeded_page

Takes named arguments C<pages> (the page store), C<paths> (the path
registry) and C<page>, and dies naming whichever of the three is missing.
Unless C<page> is exactly a C<Developer::Dashboard::PageDocument>, it is
passed to that class's C<from_hash> first, so a plain page hash works; a
page with no id then dies. It returns one of four status strings, decided
by comparing the md5 of the wanted page's canonical instruction against
the saved copy, if any:

=over 4

=item C<created>

No saved page under that id: the store's not-found death, and only that
death, is caught, the page is saved and its md5 recorded in the seed
manifest. Any other read failure is rethrown.

=item C<current>

The saved copy already has the wanted md5. Nothing is saved, but the
manifest entry is recorded again, so a copy that matches by luck becomes
a managed copy from here on.

=item C<updated>

The saved copy differs, but it is still the copy the manifest last
recorded, or a known managed copy. The wanted page is saved over it and
the new md5 recorded. In the current release C<is_known_managed_page_md5>
always answers C<0>, so in practice only the manifest match can open this
door.

=item C<preserved>

The saved copy differs and neither evidence claims it, so it reads as a
user edit: nothing is saved and nothing is recorded.

=back

A status is only ever one of those four. A detected save failure, or a
manifest that cannot be read, decoded as a hash, or written, dies instead
of returning one. One limit stands: the page store does not check the
result of writing the page content or of closing its file handle, so a
write or close failure there may go undetected, the manifest may still be
recorded, and C<created> or C<updated> is not proof the page bytes reached
disk.

  my $status = Developer::Dashboard::CLI::SeededPages::ensure_seeded_page(
      page  => $page,
      pages => $page_store,
      paths => $paths,
  );
  # 'preserved' means the saved page was left exactly as found.

=head1 PURPOSE

This module manages the manifest and refresh policy for dashboard-managed starter pages that already exist in a runtime.

=head1 WHY IT EXISTS

It exists because refreshing dashboard-managed starter pages is not just a copy operation. The runtime must preserve real user edits while still refreshing managed pages when shipped content changed.

=head1 WHEN TO USE

Use this file when changing starter-page refresh behavior or the safe-update policy for managed page copies in runtime dashboards.

=head1 HOW TO USE

Call the refresh routines from init or runtime update flows with the active runtime paths and page store. Keep managed-page detection here so the command layer does not guess about whether a page is user-owned or dashboard-managed.

=head1 WHAT USES IT

It is used by C<d2 init>, runtime bootstrap/update scripts, and seed-refresh regressions for stale managed copies.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::CLI::SeededPages -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/04-update-manager.t t/05-cli-smoke.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
