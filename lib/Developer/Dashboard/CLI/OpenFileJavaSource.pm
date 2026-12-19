package Developer::Dashboard::CLI::OpenFileJavaSource;

use strict;
use warnings;

our $VERSION = '6.59';

use Archive::Zip qw(:ERROR_CODES :CONSTANTS);
use Digest::MD5 qw(md5_hex);
use Exporter 'import';
use File::Find ();
use File::Path qw(make_path);
use File::Spec;
use JSON::XS qw(decode_json);
use LWP::UserAgent;
use URI::Escape qw(uri_escape_utf8);

use Developer::Dashboard::CLI::OpenFileUtil qw(_unique_matches _unique_existing_dirs);

our @EXPORT_OK = qw(
    _java_archive_source_matches
    _candidate_java_source_archives
    _java_source_archive_roots
    _extract_java_sources_from_archive
    _matching_java_archive_entries
    _contained_cache_path
    _cached_archive_source_path
    _download_java_source_matches
    _maven_search_documents
    _download_maven_source_jar
);

# _java_archive_source_matches(%args)
# Resolves Java source files from local or downloaded source archives when no live .java file exists.
# The network fallback (Maven Central) only runs when the caller explicitly
# opts in via online => 1 (DD-914) - d2 of otherwise looks like a
# local file-search command, and reaching the internet as an automatic side
# effect of a miss is a surprising thing for it to do silently. When offline
# and no local archive satisfies the lookup, a notice naming --online is
# printed to STDERR instead of either failing silently or making the call.
# Input: path registry object, root array reference, class name string, relative Java source path string, and online boolean.
# Output: ordered list of extracted Java source file paths.
sub _java_archive_source_matches {
    my (%args) = @_;
    my $paths    = $args{paths}    || die 'Missing path registry';
    my $roots    = $args{roots}    || [];
    my $name     = $args{name}     || return;
    my $relative = $args{relative} || return;
    my $online   = $args{online}   || 0;

    my @matches;
    for my $archive ( _candidate_java_source_archives( paths => $paths, roots => $roots ) ) {
        push @matches,
          _extract_java_sources_from_archive(
            paths    => $paths,
            archive  => $archive,
            relative => $relative,
          );
    }
    if ( !@matches && $online ) {
        push @matches,
          _download_java_source_matches(
            paths    => $paths,
            name     => $name,
            relative => $relative,
          );
    }
    elsif ( !@matches ) {
        print {*STDERR} "'$name' was not found locally; pass --online to search Maven Central.\n";
    }
    return _unique_matches(@matches);
}

# _candidate_java_source_archives(%args)
# Builds the ordered archive list used for Java source lookup outside direct filesystem source trees.
# Input: path registry object plus the root array reference already searched for plain files.
# Output: ordered list of candidate archive file paths.
sub _candidate_java_source_archives {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing path registry';
    my $roots = $args{roots} || [];
    my @archives;
    my %seen;

    for my $root ( _java_source_archive_roots( paths => $paths, roots => $roots ) ) {
        File::Find::find(
            {
                no_chdir => 1,
                wanted   => sub {
                    return if !-f $_;
                    my $path = $File::Find::name;
                    return if $path !~ /(?:-sources\.jar|-src\.jar|src\.zip|source\.zip|\.war|\.jar)\z/i;
                    return if $seen{$path}++;
                    push @archives, $path;
                },
            },
            $root,
        );
    }

    return @archives;
}

# _java_source_archive_roots(%args)
# Returns the filesystem roots that can contain Java source archives for open-file lookup.
# The incoming roots list (built by OpenFile.pm's _open_file_roots for
# Perl-module/general lookup) includes @INC, which structurally cannot
# contain Java source archives - kept in, it made every Java-class lookup
# miss walk the system Perl library tree via File::Find for no possible
# benefit (DD-916). @INC entries are excluded by identity here rather than
# re-deriving the general-purpose roots from scratch, so this stays correct
# if that list ever changes shape.
# Input: path registry object plus the current open-file roots array reference.
# Output: ordered list of existing directory path strings.
sub _java_source_archive_roots {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing path registry';
    my $roots = $args{roots} || [];
    my %is_inc = map { $_ => 1 } @INC;
    my @candidates = (
        ( grep { defined($_) && !$is_inc{$_} } @$roots ),
        File::Spec->catdir( $paths->home, '.m2', 'repository' ),
        File::Spec->catdir( $paths->home, '.gradle', 'caches' ),
        grep { defined && $_ ne '' } ( $ENV{JAVA_HOME}, $ENV{JDK_HOME} ),
    );

    return _unique_existing_dirs(@candidates);
}

# _extract_java_sources_from_archive(%args)
# Extracts matching Java source members from one zip-like archive into the dashboard cache tree.
# Input: path registry object, archive file path string, and relative Java source path string.
# Output: ordered list of extracted source file path strings.
sub _extract_java_sources_from_archive {
    my (%args) = @_;
    my $paths    = $args{paths}    || die 'Missing path registry';
    my $archive  = $args{archive}  || return;
    my $relative = $args{relative} || return;
    my $zip      = Archive::Zip->new();
    return if $zip->read($archive) != AZ_OK;

    my @matches;
    for my $entry ( _matching_java_archive_entries( zip => $zip, relative => $relative ) ) {
        my $member = $zip->memberNamed($entry) || next;

        # An archive member names its own destination, and archives reaching
        # here are third-party artifacts, so a member whose name climbs out of
        # the cache tree is dropped rather than written. Skipping keeps a
        # poisoned member from also denying the archive's legitimate members.
        my $target = _cached_archive_source_path(
            paths   => $paths,
            archive => $archive,
            entry   => $entry,
        ) or next;
        my ( $volume, $directories ) = File::Spec->splitpath($target);
        make_path( File::Spec->catpath( $volume, $directories, '' ) );
        open my $fh, '>', $target or die "Unable to write $target: $!";

        # contents() returns ($contents, $status) in list context, which print
        # imposes, so the member body must be taken in scalar context or the
        # status code is appended to every extracted source file.
        my ($contents) = $member->contents;
        print {$fh} $contents;
        close $fh;
        push @matches, $target;
    }

    return @matches;
}

# _matching_java_archive_entries(%args)
# Finds archive member names whose trailing path matches one requested Java source path.
# Input: Archive::Zip object and relative Java source path string.
# Output: ordered list of matching archive member path strings.
sub _matching_java_archive_entries {
    my (%args) = @_;
    my $zip      = $args{zip}      || return;
    my $relative = $args{relative} || return;
    my $suffix   = $relative;
    $suffix =~ s{\\}{/}g;

    my @entries;
    for my $member ( $zip->members ) {
        my $name = $member->fileName || next;
        next if $name !~ /(?:\A|\/)\Q$suffix\E\z/;
        push @entries, $name;
    }

    return @entries;
}

# _contained_cache_path($root, @segments)
# Resolves untrusted path segments below one cache root and refuses any result
# that escapes it. Segments arrive from archive member names and from remote
# Maven search documents, so a parent-directory run in them would otherwise
# steer a write to any location the user can reach. Resolution is lexical and
# never consults the filesystem, so the decision cannot change between the
# check and the write that follows it.
# Input: intended root directory path string plus untrusted path segments.
# Output: contained path string, or undef when the segments escape the root.
sub _contained_cache_path {
    my ( $root, @segments ) = @_;
    my @resolved;

    for my $part ( grep { $_ !~ m{\A\.?\z} } map { split m{[\\/]+}, $_ } @segments ) {
        if ( $part eq '..' ) {
            return if !@resolved;
            pop @resolved;
            next;
        }
        push @resolved, $part;
    }

    return if !@resolved;
    return File::Spec->catfile( $root, @resolved );
}

# _cached_archive_source_path(%args)
# Builds the stable cache location used for one extracted Java source member.
# Input: path registry object, archive file path string, and archive member path string.
# Output: extracted source file path string, or undef when the member escapes the cache.
sub _cached_archive_source_path {
    my (%args) = @_;
    my $paths   = $args{paths}   || die 'Missing path registry';
    my $archive = $args{archive} || die 'Missing archive path';
    my $entry   = $args{entry}   || die 'Missing archive entry';
    my $digest  = md5_hex( join "\0", $archive, $entry );

    return _contained_cache_path(
        File::Spec->catdir( $paths->cache_root, 'open-file', 'java-sources', $digest ),
        $entry,
    );
}

# _download_java_source_matches(%args)
# Downloads Maven source jars when local archive lookup cannot satisfy the requested Java class.
# Input: path registry object, fully qualified class name string, and relative Java source path string.
# Output: ordered list of extracted Java source file path strings.
sub _download_java_source_matches {
    my (%args) = @_;
    my $paths    = $args{paths}    || die 'Missing path registry';
    my $name     = $args{name}     || return;
    my $relative = $args{relative} || return;

    my @matches;
    for my $doc ( _maven_search_documents($name) ) {
        next if ref($doc) ne 'HASH';
        next if !grep { defined && $_ eq '-sources.jar' } @{ $doc->{ec} || [] };
        my $archive = _download_maven_source_jar( paths => $paths, doc => $doc ) or next;
        push @matches,
          _extract_java_sources_from_archive(
            paths    => $paths,
            archive  => $archive,
            relative => $relative,
          );
        last if @matches;
    }

    return @matches;
}

# _maven_search_documents($name)
# Queries Maven Central for one fully qualified Java class name.
# Input: fully qualified Java class name string.
# Output: ordered list of Maven search document hash references.
sub _maven_search_documents {
    my ($name) = @_;
    return if !defined $name || $name eq '';

    my $query = uri_escape_utf8(qq{fc:"$name"});
    my $url   = "https://search.maven.org/solrsearch/select?q=$query&rows=20&wt=json";
    my $ua    = LWP::UserAgent->new( timeout => 10 );
    my $res   = $ua->get($url);
    return if !$res->is_success;

    my $payload = eval { decode_json( $res->decoded_content ) };
    return if !$payload || ref($payload) ne 'HASH';
    return @{ $payload->{response}{docs} || [] };
}

# _download_maven_source_jar(%args)
# Downloads one Maven Central source jar into the dashboard cache tree when it is missing.
# Input: path registry object and one Maven search document hash reference.
# Output: local source-jar path string or undef on failure.
sub _download_maven_source_jar {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing path registry';
    my $doc   = $args{doc}   || return;
    return if ref($doc) ne 'HASH';
    return if !defined $doc->{g} || !defined $doc->{a} || !defined $doc->{v};

    my $group_path = join '/', split /\./, $doc->{g};
    my $file       = "$doc->{a}-$doc->{v}-sources.jar";

    # The coordinates come from a remote search response, so the mirror target
    # is contained the same way an archive member name is: refuse before any
    # directory is created or any transfer is started.
    my $target = _contained_cache_path(
        File::Spec->catdir( $paths->cache_root, 'open-file', 'maven-sources' ),
        $group_path,
        $doc->{a},
        $doc->{v},
        $file,
    ) or return;
    return $target if -f $target;

    my ( $volume, $directories ) = File::Spec->splitpath($target);
    make_path( File::Spec->catpath( $volume, $directories, '' ) );

    my $url = join '/',
      'https://repo1.maven.org/maven2',
      $group_path,
      $doc->{a},
      $doc->{v},
      $file;
    my $ua  = LWP::UserAgent->new( timeout => 20 );
    my $res = $ua->mirror( $url, $target );
    return if !$res->is_success && $res->code != 304;
    return -f $target ? $target : undef;
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::CLI::OpenFileJavaSource - Java source-lookup support for d2 of

=head1 SYNOPSIS

  use Developer::Dashboard::CLI::OpenFileJavaSource qw(_java_archive_source_matches);
  my @matches = _java_archive_source_matches(
      paths => $paths, roots => \@roots, name => $class_name,
      relative => $relative_path, online => 0,
  );

=head1 DESCRIPTION

Extracted from C<Developer::Dashboard::CLI::OpenFile> (DD-918) to keep that
module under this project's 500-line-per-module guideline. Holds the entire
Java-class-to-source-file resolution subsystem: local source-archive
scanning, zip/jar extraction with path-containment protection, and the
opt-in Maven Central download fallback (DD-914).

=for comment FULL-POD-DOC START

=head1 FUNCTIONS

All ten names are exported only on request. They are internal and unstable:
callable from Perl, but their arguments, cache layout and behaviour may
change with the open-file command and carry no compatibility promise. Where
a C<paths> path registry is named it is required, and its absence dies with
C<Missing path registry>. The download helpers make real network requests
when called directly; only C<_java_archive_source_matches> holds them behind
its C<online> option.

=head2 _java_archive_source_matches

Takes C<paths>, C<roots>, C<name>, C<relative> and C<online>. It extracts
matches for the relative source path from every candidate local archive and
returns them deduplicated. Only when nothing local matches and C<online> is
true does it try Maven Central; with no match and no C<online> it prints a
notice naming C<--online> to standard error. A missing C<name> or
C<relative> returns an empty list.

=head2 _candidate_java_source_archives

Takes C<paths> and C<roots> and walks each archive root in full, returning
files whose names end in C<.jar>, C<.war>, C<src.zip> or C<source.zip>,
case-insensitively, each exact path once. The filter also names
C<-sources.jar> and C<-src.jar> explicitly, but C<.jar> already covers both:
they widen nothing and carry no priority, because the single name test only
admits or rejects a file and archives stay in the order the walk reaches
them. There is no pruning or depth limit, so a large cache tree is walked
whole on every call.

=head2 _java_source_archive_roots

Takes C<paths> and C<roots> and returns the existing directories among the
given roots with exact C<@INC> entries removed, the home F<.m2/repository>
and F<.gradle/caches> directories, and C<$ENV{JAVA_HOME}> and
C<$ENV{JDK_HOME}> when set, deduplicated in that order. An C<@INC> directory
spelled differently from its C<@INC> entry is not recognised and stays in.

=head2 _extract_java_sources_from_archive

Takes C<paths>, C<archive> and C<relative>. An archive L<Archive::Zip> cannot
read returns an empty list. Each matching member is written to its cache
path, creating directories and overwriting any file already there; a member
whose name escapes the cache is skipped, and a target that cannot be opened
for writing dies. Returns the extracted paths.

=head2 _matching_java_archive_entries

Takes an L<Archive::Zip> object as C<zip> and a C<relative> path, and returns
member names equal to that path or ending in it at a slash boundary.
Backslashes in the relative path become slashes first; the comparison is
case-sensitive. A missing zip or relative path returns an empty list.

=head2 _contained_cache_path

C<_contained_cache_path($root, @segments)> splits the segments on slashes and
backslashes, drops empty and dot parts, lets C<..> cancel a part already
kept, and returns the path under C<$root>, or undef when the segments climb
above the root or leave nothing. The check is lexical only: it never consults
the filesystem, so a symlink already inside the root can still lead outside
it, and the root itself is trusted as given.

=head2 _cached_archive_source_path

Takes C<paths>, C<archive> and C<entry>, the last two required, and returns
the entry placed under a digest directory in the cache's
F<open-file/java-sources> tree, or undef when the entry escapes it. The digest
is of the archive path and entry name, not of any content, so a changed
archive at the same path reuses the same location. Nothing is created.

=head2 _download_java_source_matches

Takes C<paths>, C<name> and C<relative>, searches Maven Central for the class,
considers only documents offering a C<-sources.jar>, and returns the first
downloaded archive's extracted matches, stopping there. No document, no
sources jar or no matching member returns an empty list.

=head2 _maven_search_documents

C<_maven_search_documents($name)> queries the Maven Central search service for
the fully qualified class name, at most twenty rows, with a ten second
timeout and no retry or credentials. An empty name, a failed request, invalid
JSON or a top level that is not a JSON object returns an empty list. A missing
or null C<response>, and a missing or false C<docs> within a C<response>
object, also return an empty list. Those are the only shape checks: the nested
fields are not type checked, so a C<response> that is present but is neither
an object nor null, or a true C<docs> that is not an array, raises an exception
that propagates to the caller rather than returning an empty list.

=head2 _download_maven_source_jar

Takes C<paths> and one search document as C<doc>, and returns the local
sources jar under the cache's F<open-file/maven-sources> tree, downloading it
from Maven Central with a twenty second timeout when absent. A document
without group, artefact or version, coordinates that escape the cache, or a
failed transfer returns undef. A file already present is returned as it
stands, with no freshness or integrity check, and the coordinates go into
the download address as given.

=head1 PURPOSE

Resolves a fully qualified Java class name (e.g. C<javax.jws.WebService>) to
its source file, searching local C<.jar>/C<.war>/source-archive files first
and, only when explicitly permitted via C<online =E<gt> 1>, falling back to
downloading a matching source jar from Maven Central.

=head1 WHY IT EXISTS

C<Developer::Dashboard::CLI::OpenFile> mixed CLI dispatch, the interactive
chooser, scope-search ranking, and this entire archive/network subsystem in
one 961-line file. The Java-source-lookup machinery has no dependency on the
rest of that file's search logic beyond two small shared helpers
(C<_unique_matches>, C<_unique_existing_dirs>, both provided by
C<Developer::Dashboard::CLI::OpenFileUtil>), making it a natural, low-risk seam.

=head1 WHEN TO USE

Use this file when changing how Java source archives are located, how
zip/jar members are extracted and cache-contained, or how the Maven Central
download fallback behaves.

=head1 HOW TO USE

  use Developer::Dashboard::CLI::OpenFileJavaSource qw(_java_archive_source_matches);

Called by C<Developer::Dashboard::CLI::OpenFile>'s C<_named_source_matches>
once it has determined the requested name is a dotted Java class name (not
a Perl C<::>-separated module name) and no live C<.java> file already
satisfies it.

=head1 WHAT USES IT

C<Developer::Dashboard::CLI::OpenFile>'s C<_named_source_matches>, and this
module's own coverage tests.

=head1 EXAMPLES

  _java_archive_source_matches(
      paths    => $paths,
      roots    => \@roots,
      name     => 'javax.jws.WebService',
      relative => 'javax/jws/WebService.java',
      online   => 1,
  );

=for comment FULL-POD-DOC END

=cut
