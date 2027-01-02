package Developer::Dashboard::SystemMenu;

use strict;
use warnings;
use JSON::XS ();
use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::CronSchedule    ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();

our $VERSION = '6.59';

my %BUCKET_FOR_STATUS = (
    ok      => 'good',
    error   => 'done',
    running => 'collecting',
    paused  => 'paused',
);

# _is_boolean($value)
# Reports whether a configuration value is an accepted boolean: a JSON
# boolean or the plain scalars 0 and 1, mirroring the platform selector
# validation the shipped projection has always applied.
# Input: the value to test.
# Output: true when the value is an accepted boolean.
sub _is_boolean {
    my ($value) = @_;
    return 0 if !defined $value;
    return JSON::XS::is_bool($value) if ref($value);
    return $value =~ /\A(?:0|1)\z/ ? 1 : 0;
}

# _bucket_counts(@entries)
# Counts menu entries into the summary buckets by their status word:
# ok is good, error is done, running is collecting, paused is
# paused (issue 871: a timer-paused entry files under its own
# state, never as not started), and anything else - including
# missing, the store's word for a collector that has never run -
# is not started. The buckets partition the entries, so the counts
# always sum to the number of entries. The four standing buckets
# always stand in the result; the paused bucket stands only when
# at least one entry is paused, so a summary with no paused entry
# carries exactly the standing four counts it always carried.
# Input: menu entry hashes carrying a status.
# Output: hash reference with good, done, collecting and not_started
# counts, plus a paused count when any entry is paused.
sub _bucket_counts {
    my (@entries) = @_;
    my %counts = ( good => 0, done => 0, collecting => 0, not_started => 0 );
    for my $entry (@entries) {
        my $status = defined $entry->{status} ? $entry->{status} : '';
        my $bucket = $BUCKET_FOR_STATUS{$status} || 'not_started';
        $counts{$bucket} = ( $counts{$bucket} || 0 ) + 1;
    }
    return \%counts;
}

# _summary_title($counts)
# Renders the summary item's title (item 90, Michael's title
# amendments): a face chosen by the bucket state leads, and the
# bucket symbols follow it in bucket order (good, done, collecting,
# not started, paused), each with its count beside it - but only for the
# buckets whose count is non-zero: a zero-count bucket does not
# show at all. The paused bucket's symbol is the pause glyph, the
# same glyph the not-started bucket has always carried (issue
# 871: paused entries once filed as not started, so the glyph
# stood over their count); a summary holding both buckets shows
# the glyph once per bucket, in bucket order, each with its own
# count. The face, in Michael's own order: done at least 1
# is see-no-evil; else collecting at least 1 is the monkey, green
# counting for nothing; else not started at least 1 is
# hear-no-evil, green counting for nothing there too; else good at
# least 1 is the plain monkey face; else - all four zero -
# speak-no-evil, alone.
# Input: bucket counts hash reference.
# Output: the title string.
sub _summary_title {
    my ($counts) = @_;
    my $face =
        $counts->{done}        ? "\N{U+1F648}"
      : $counts->{collecting}  ? "\N{U+1F412}"
      : $counts->{not_started} ? "\N{U+1F649}"
      : $counts->{good}        ? "\N{U+1F435}"
      :                          "\N{U+1F64A}";
    my @parts = ($face);
    push @parts, "\N{U+1F7E2}$counts->{good}"        if $counts->{good};
    push @parts, "\N{U+1F534}$counts->{done}"        if $counts->{done};
    push @parts, "\N{U+1F7E0}$counts->{collecting}"  if $counts->{collecting};
    push @parts, "\N{U+23F8}\N{U+FE0F}$counts->{not_started}" if $counts->{not_started};
    push @parts, "\N{U+23F8}\N{U+FE0F}$counts->{paused}" if $counts->{paused};
    return join ' ', @parts;
}

# _wire_entry_text($entry)
# Composes one summary entry's helper text the way d2 ps1 renders
# the same collector: the store's prompt status icon for the
# entry's state, then the entry's icon, then its label, with empty
# parts skipped. The entry carries the record's own fields (status,
# icon, label), and the prompt status icon reads only the record it
# is handed, so the composition needs no store. The icon is the
# record's icon - the rendered text for a templated collector -
# never the icon_template.
# Input: one summary menu entry.
# Output: the entry's helper text.
sub _wire_entry_text {
    my ($entry) = @_;
    my $label = defined $entry->{label} && !ref( $entry->{label} )
      && $entry->{label} ne '' && $entry->{label} ne $entry->{name}
      ? $entry->{label}
      : '';
    return join q{},
      grep { defined && $_ ne q{} }
      Developer::Dashboard::IndicatorStore->prompt_status_icon($entry),
      $entry->{icon}, $label;
}

# _capture_collector()
# Builds the collector store the wire payloads and click handlers
# read through, over the ambient dashboard home (the menu worker
# runs inside the dashboard's own home, so the registry resolves
# the same roots the service writes to).
# Input: none.
# Output: a Developer::Dashboard::Collector object.
sub _capture_collector {
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::Collector->new(
        files => $files,
        paths => $paths,
    );
}

# _filing_name_for($collector, $record_name)
# The bridge for the record-name / filing-name split (issue 443):
# a collector whose indicator carries its own name stands in the
# menu under that record name, while its job and its captures are
# filed under the collector's own name. Records are read under the
# record name; jobs and captures are read under the filing name,
# resolved at each read point - never by renaming the entry. The
# resolution reads the persisted job store the read point already
# works through: a job filed under the record name itself settles
# the ordinary shape at once; otherwise the collector the
# configuration actually carries for that record - named by the
# record's own collector_name - settles the resolution, so a
# renamed collector's stale predecessor file never takes its
# place, and when the named collector's job was never persisted
# the read points find nothing rather than a substitute; and
# only for a record that names no configured owner are the
# filed jobs scanned in order for the one whose own record name
# (see _record_name_for) is the name handed in. A name nothing
# filed resolves to itself, so an unknown entry keeps its
# standing no-job, no-capture shape.
# Input: the collector store and a record name string.
# Output: the filing name string.
# _record_for($collector, $record_name)
# The indicator record standing under a record name, read by
# name: the store's by-name load reads the one candidate file
# per root, and the record counts only when its own name field
# matches the name handed in - the load alone trusts the
# directory name, so the match is kept on the field. This is
# the cheap lookup the bridge and the payload read share, in
# place of a full store listing on the menu rebuild path; a
# caller that already holds the record threads it in instead.
# Input: the collector store and a record name string.
# Output: the record hash reference, or undef when none stands.
sub _record_for {
    my ( $collector, $record_name ) = @_;
    return undef
      if !defined $record_name || ref($record_name) || $record_name eq '';
    my $paths = eval { $collector->{paths} };
    return undef if !$paths;
    my $record = eval {
        require Developer::Dashboard::FileRegistry;
        require Developer::Dashboard::IndicatorStore;
        my $files =
          Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $indicators = Developer::Dashboard::IndicatorStore->new(
            files => $files,
            paths => $paths,
        );
        $indicators->get_indicator($record_name);
    };
    return undef if ref($record) ne 'HASH';
    return undef
      if !defined $record->{name} || ref( $record->{name} )
      || $record->{name} ne $record_name;
    return $record;
}

# _record_file_mtime($collector, $record_name)
# The last-write time of the indicator record file standing
# under a record name, across the indicator roots in lookup
# order, at sub-second precision. A run under a record name
# rewrites that record after writing its capture, so the file
# time is the standing evidence of when the record last stood
# for a run.
# Input: the collector store and a record name string.
# Output: epoch seconds, or undef when no record file stands.
sub _record_file_mtime {
    my ( $collector, $record_name ) = @_;
    return undef
      if !defined $record_name || ref($record_name) || $record_name eq '';
    my $paths = eval { $collector->{paths} };
    return undef if !$paths || !$paths->can('indicators_roots');
    require Time::HiRes;
    for my $root ( $paths->indicators_roots ) {
        my $file = File::Spec->catfile( $root, $record_name, 'status.json' );
        my @stat = Time::HiRes::stat($file);
        return $stat[9] if @stat;
    }
    return undef;
}

# _capture_file_sequence($collector, $filing_name)
# Reads the write-sequence number kept in the sidecar beside
# the filed capture (issue 472, limb 2), from the first
# collectors root holding the capture itself. The sidecar
# carries the number with its counter domain; this reader
# returns the number alone. The ownership tie does not judge
# by this reader - it reads the number the capture's status
# publishes, validated against the marker standing on disk
# (_capture_status_sequence), so a torn pair (a new marker
# beside a previous capture's sidecar) can never hand the tie
# a number that is not the capture's own.
# Input: the collector store and the filing (job) name.
# Output: the capture's sequence number, or undef when the
# capture or its sidecar is absent or unreadable - an
# unnumbered capture, predating the numbering.
sub _capture_file_sequence {
    my ( $collector, $filing_name ) = @_;
    return undef
      if !defined $filing_name || ref($filing_name) || $filing_name eq '';
    my $paths = eval { $collector->{paths} };
    return undef if !$paths || !$paths->can('collectors_roots');
    my ( $seq, undef ) = _capture_sidecar( $collector, $filing_name );
    return $seq;
}

# _capture_sidecar($collector, $filing_name)
# Reads the write-sequence number and counter domain kept in
# the sidecar beside the filed capture (issue 472, limb 2),
# from the first collectors root holding the capture itself.
# The sidecar carries the domain and number together
# ("domain:number"), or a bare number from before domains
# were carried.
# Input: the collector store and the filing (job) name.
# Output: a list of (sequence number, domain), either of
# which is undef when the capture or its sidecar is absent or
# unreadable.
sub _capture_sidecar {
    my ( $collector, $filing_name ) = @_;
    return ( undef, undef )
      if !defined $filing_name || ref($filing_name) || $filing_name eq '';
    my $paths = eval { $collector->{paths} };
    return ( undef, undef ) if !$paths || !$paths->can('collectors_roots');
    for my $root ( $paths->collectors_roots ) {
        my $capture = File::Spec->catfile( $root, $filing_name, 'last_run' );
        next if !-f $capture;
        my $file = File::Spec->catfile( $root, $filing_name, 'last_run.seq' );
        return ( undef, undef ) if !-f $file;
        open my $fh, '<:raw', $file or return ( undef, undef );
        my $text = do { local $/; <$fh> };
        close $fh;
        return ( undef, undef ) if !defined $text;
        return ( $2 + 0, $1 )
          if $text =~ /\A([0-9A-Za-z-]+):(\d+)\s*\z/;
        return ( $1 + 0, undef )
          if $text =~ /\A(\d+)\s*\z/;
        return ( undef, undef );
    }
    return ( undef, undef );
}

# _capture_generation($collector, $filing_name)
# Judges the filed capture's write-sequence standing (issue
# 472, limb 2) by three-way consistency: the number is
# carried by the capture's status (published beside the
# marker's own value) and by the sidecar beside the marker,
# and the binding between them rests on all three agreeing -
# the status's number and domain matching the sidecar's, and
# the status's marker value matching the marker the layered
# read hands over - never on the timestamp string alone,
# which is second-precision and lets a torn status whose
# string happens to match validate a number that is not the
# capture's own. A carrier that does not stand at all does
# not vote. The outcomes: 'numbered', with the agreed number
# and domain; 'unnumbered', when no numbered generation
# stands at all (the legacy reading, reserved for exactly
# that); and 'unjudgeable', when a numbered generation stands
# but the carriers disagree - the tie withholds, because an
# unnumbered reading there would hand the capture to the
# earliest numbered record, the same wrong owner by another
# door.
# Input: the collector store and the filing (job) name.
# Output: a list of (state, sequence number, domain,
# validated marker); the number and domain are undef unless
# the state is 'numbered', and the marker is the marker
# value the judgement validated, returned so the settle-time
# re-read can validate against the generation judged here.
sub _capture_generation {
    my ( $collector, $filing_name ) = @_;
    return ( 'unnumbered', undef, undef, undef )
      if !defined $filing_name || ref($filing_name) || $filing_name eq '';
    my $status = eval { $collector->read_status($filing_name) };
    $status = undef if ref($status) ne 'HASH';
    my $status_seq;
    my $status_domain;
    if ($status) {
        my $seq = $status->{capture_seq};
        $status_seq = $seq + 0
          if defined $seq && !ref($seq) && $seq =~ /\A\d+\z/;
        my $domain = $status->{capture_domain};
        $status_domain = $domain
          if defined $domain && !ref($domain);
    }
    my ( $sidecar_seq, $sidecar_domain ) =
      _capture_sidecar( $collector, $filing_name );
    return ( 'unnumbered', undef, undef, undef )
      if !defined $status_seq && !defined $sidecar_seq;
    if ( defined $status_seq ) {
        my $output = eval { $collector->read_output($filing_name) } // {};
        my $marker = $output->{last_run};
        my $marker_agrees =
             defined $marker
          && defined $status->{last_run}
          && $marker eq $status->{last_run};
        return ( 'unjudgeable', undef, undef, undef ) if !$marker_agrees;
        if ( defined $sidecar_seq ) {
            return ( 'unjudgeable', undef, undef, undef )
              if $status_seq != $sidecar_seq
              || !_same_domain( $status_domain, $sidecar_domain );
            return ( 'numbered', $status_seq,
                defined $status_domain ? $status_domain
                : $sidecar_domain,
                $marker );
        }
        return ( 'numbered', $status_seq, $status_domain, $marker );
    }
    my $output = eval { $collector->read_output($filing_name) } // {};
    return ( 'numbered', $sidecar_seq, $sidecar_domain,
        $output->{last_run} );
}

# _same_domain($a, $b)
# Whether two counter domains are the same domain (issue 472,
# limb 2): two absent domains are the one legacy domain; an
# absent domain and a present one are different domains.
# Input: two domain strings, either possibly undef.
# Output: boolean.
sub _same_domain {
    my ( $a, $b ) = @_;
    return 1 if !defined $a && !defined $b;
    return 0 if !defined $a || !defined $b;
    return $a eq $b;
}

# _write_follows($seq, $domain, $mtime, $capture_seq,
#   $capture_domain, $capture_mtime)
# Whether one write follows the capture (or is the capture's
# own write) under the sequence ordering (issue 472, limb 2):
# two numbered writes in one counter domain compare by
# number; a cross-domain pair falls back to the timestamp
# ordering, the numbers saying nothing across domains; a
# numbered write follows an unnumbered capture and an
# unnumbered write precedes a numbered capture - the
# unnumbered write happened before the numbering began; two
# unnumbered writes compare by their files' stamps, the
# present rule.
# Input: the write's sequence number, domain and stamp, and
# the capture's sequence number, domain and stamp (numbers
# and domains may be undef).
# Output: boolean.
sub _write_follows {
    my ( $seq, $domain, $mtime, $capture_seq, $capture_domain,
        $capture_mtime ) = @_;
    if ( defined $seq && defined $capture_seq ) {
        return $seq >= $capture_seq
          if _same_domain( $domain, $capture_domain );
        return defined $mtime && defined $capture_mtime
          && $mtime >= $capture_mtime;
    }
    return 1 if defined $seq;
    return 0 if defined $capture_seq;
    return $mtime >= $capture_mtime;
}

# _write_order($a, $b)
# Orders two writes ascending under the sequence ordering
# (issue 472, limb 2): two numbered writes in one domain by
# number; any other pair that carries stamps by stamp (the
# cross-domain fallback and the unnumbered rule); unnumbered
# writes before numbered ones when no common measure exists;
# and equal keys by the candidate order the sibling listing
# supplied, preserving the listing-order behaviour stamp ties
# have today. Each write is a hash reference with seq,
# domain, mtime and pos keys.
# Input: two write hash references.
# Output: -1, 0 or 1.
sub _write_order {
    my ( $a, $b ) = @_;
    if (   defined $a->{seq}
        && defined $b->{seq}
        && _same_domain( $a->{domain}, $b->{domain} ) )
    {
        return ( $a->{seq} <=> $b->{seq} )
          || ( $a->{pos} <=> $b->{pos} );
    }
    if ( defined $a->{mtime} && defined $b->{mtime} ) {
        return ( $a->{mtime} <=> $b->{mtime} )
          || ( $a->{pos} <=> $b->{pos} );
    }
    my $class_a = defined $a->{seq} ? 1 : 0;
    my $class_b = defined $b->{seq} ? 1 : 0;
    return ( $class_a <=> $class_b )
      || ( $a->{pos} <=> $b->{pos} );
}

# _indicator_records($collector)
# The indicator store's records, read once through the store
# construction the sibling path uses. A wire rebuild builds
# this list once and threads it through every entry's payload
# read (issue 472), so the store is scanned once per rebuild
# however many entries reach the ownership tie.
# Input: the collector store.
# Output: list of record hash references; empty when the
# store cannot be read.
sub _indicator_records {
    my ($collector) = @_;
    my $paths = eval { $collector->{paths} };
    return () if !$paths;
    my @records = eval {
        require Developer::Dashboard::FileRegistry;
        require Developer::Dashboard::IndicatorStore;
        my $files =
          Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $indicators = Developer::Dashboard::IndicatorStore->new(
            files => $files,
            paths => $paths,
        );
        $indicators->list_indicators;
    };
    return () if $@;
    return @records;
}

# _sibling_index($collector)
# The sibling-record index a wire rebuild threads through its
# entries (issue 472). The index is built lazily, at the first
# entry that bridges to a filing name - the first entry that
# can reach the ownership tie - so a rebuild whose entries
# never bridge never lists the store for the index at all.
# It records its build time alongside the record list: an
# entry whose filed capture is newer than the index it would
# be judged against is never judged on evidence that predates
# its capture - the rebuild refreshes the index once for it,
# or, the refresh already spent, the entry falls back to the
# live per-entry scan. When an entry's tie evidence against
# the index comes back empty - a run landing inside the
# rebuild wrote its record after the index was built - the
# entry likewise spends the one refresh and is judged again
# against the refreshed list, and later entries judge against
# that list; a settled rebuild lists the store once, a
# refreshed one twice, never per entry.
# Input: the collector store.
# Output: a hash reference with built, records, build_time
# and refreshed keys.
sub _sibling_index {
    my ($collector) = @_;
    return { built => 0, records => undef, build_time => undef,
        refreshed => 0 };
}

# _index_build($collector, $index)
# Builds (or rebuilds, for the one refresh) the index's record
# list from the live store, stamping the build time the scan
# begins at, so a capture written after that stamp is always
# newer than the index that would judge it.
# Input: the collector store and the index hash reference.
# Output: the index, updated in place.
sub _index_build {
    my ( $collector, $index ) = @_;
    require Time::HiRes;
    $index->{build_time} = Time::HiRes::time();
    $index->{records}    = [ _indicator_records($collector) ];
    $index->{built}      = 1;
    return $index;
}

# _sibling_records($collector, $filing_name, $records?)
# Every indicator record naming a filing collector - the
# records one collector's captures could belong to, across its
# renames. Read on the bridged capture path only, where the
# capture's ownership is the question. The optional third
# argument is a record list built once by _indicator_records;
# without it the store is scanned here, as before.
# Input: the collector store, a filing name string and an
# optional array reference of indicator records.
# Output: list of record hash references.
sub _sibling_records {
    my ( $collector, $filing_name, $records ) = @_;
    return ()
      if !defined $filing_name || ref($filing_name) || $filing_name eq '';
    my @records =
      ref($records) eq 'ARRAY'
      ? @{$records}
      : _indicator_records($collector);
    return grep {
        ref($_) eq 'HASH'
          && defined $_->{name}
          && !ref( $_->{name} )
          && $_->{name} ne ''
          && defined $_->{collector_name}
          && !ref( $_->{collector_name} )
          && $_->{collector_name} eq $filing_name
    } @records;
}

# _capture_file_mtime($collector, $filing_name)
# The last-write time of a filing collector's capture stamp,
# across the collector roots in lookup order, at sub-second
# precision - the moment the standing capture was taken.
# Input: the collector store and a filing name string.
# Output: epoch seconds, or undef when no capture stamp stands.
sub _capture_file_mtime {
    my ( $collector, $filing_name ) = @_;
    return undef
      if !defined $filing_name || ref($filing_name) || $filing_name eq '';
    my $paths = eval { $collector->{paths} };
    return undef if !$paths || !$paths->can('collectors_roots');
    require Time::HiRes;
    for my $root ( $paths->collectors_roots ) {
        my $file = File::Spec->catfile( $root, $filing_name, 'last_run' );
        my @stat = Time::HiRes::stat($file);
        return $stat[9] if @stat;
    }
    return undef;
}

sub _filing_name_for {
    my ( $collector, $record_name, $record ) = @_;
    return $record_name if !defined $record_name || ref($record_name) || $record_name eq '';
    my $direct = eval { $collector->read_job($record_name) };
    return $record_name
      if ref($direct) eq 'HASH' && _record_name_for($direct) eq $record_name;
    my $paths = eval { $collector->{paths} };
    return $record_name if !$paths || !$paths->can('collectors_roots');
    # The configured collector comes before the scan: the
    # indicator record standing under the record name carries
    # the name of the collector the configuration actually
    # holds for that record, and a renamed collector leaves
    # its predecessor's job file standing beside the current
    # one, both recording under the same record name. The
    # record's own collector settles the resolution (see
    # below); the scan order stands only for a record that
    # names no configured owner.
    $record = _record_for( $collector, $record_name )
      if ref($record) ne 'HASH'
      || !defined $record->{name}
      || $record->{name} ne $record_name;
    my $configured =
      ( ref($record) eq 'HASH'
          && defined $record->{collector_name}
          && !ref( $record->{collector_name} )
          && $record->{collector_name} ne '' )
      ? $record->{collector_name}
      : undef;
    if ( defined $configured ) {
        # The record names its configured owner, and that
        # naming settles the resolution on its own: while the
        # owner's job stands and records under the record name
        # it is the filing name, and when it does not - never
        # persisted, or renamed again - the resolution still
        # returns the owner's name, so the read points find
        # that collector's job and capture or nothing at all.
        # The scan may not substitute a different collector
        # for a record that names an owner; it stands only
        # for records that name none.
        return $configured;
    }
    for my $root ( $paths->collectors_roots ) {
        next if !defined $root || !-d $root;
        opendir my $dh, $root or next;
        my @candidates = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        for my $candidate (@candidates) {
            next if $candidate eq $record_name;
            my $job = eval { $collector->read_job($candidate) };
            next if ref($job) ne 'HASH';
            return $candidate if _record_name_for($job) eq $record_name;
        }
    }
    return $record_name;
}

# _cap_payload($text, $cap)
# Caps one menu payload at its bound (issue 551): text at or
# under the cap stands byte exact; text over it keeps a
# substantial head and tail behind a named marker carrying
# the true byte count, marker included in the bound, so the
# elision is never silent and the tail, where the error
# usually is, always stands. The menu caps its own read on
# purpose: a capture can predate any runner cap or arrive
# by another writer, and an unbounded payload was recomposed
# every poll.
# Input: payload text and its cap in bytes.
# Output: the payload, capped where it stood over.
# _utf8_sequence_length($bytes, $offset)
# Finds a UTF-8 lead byte's expected sequence length.
# Input is an unflagged byte string and byte offset. Output is
# 2, 3 or 4 for a valid lead range, otherwise zero.
sub _utf8_sequence_length {
    my ( $bytes, $offset ) = @_;
    my $lead = unpack 'C', substr( $bytes, $offset, 1 );
    return 2 if $lead >= 0xC2 && $lead <= 0xDF;
    return 3 if $lead >= 0xE0 && $lead <= 0xEF;
    return 4 if $lead >= 0xF0 && $lead <= 0xF4;
    return 0;
}

# _valid_utf8_sequence_at($bytes, $offset)
# Validates one complete UTF-8 sequence at a byte offset,
# independently of invalid bytes elsewhere in the payload.
# Input is an unflagged byte string and offset. Output is the
# sequence length, or zero when no valid sequence starts there.
sub _valid_utf8_sequence_at {
    my ( $bytes, $offset ) = @_;
    my $length = _utf8_sequence_length( $bytes, $offset );
    return 0 if !$length || $offset + $length > length $bytes;
    my @octets = unpack 'C*', substr( $bytes, $offset, $length );
    return 0 if grep { $_ < 0x80 || $_ > 0xBF } @octets[ 1 .. $#octets ];
    return 0 if $octets[0] == 0xE0 && $octets[1] < 0xA0;
    return 0 if $octets[0] == 0xED && $octets[1] > 0x9F;
    return 0 if $octets[0] == 0xF0 && $octets[1] < 0x90;
    return 0 if $octets[0] == 0xF4 && $octets[1] > 0x8F;
    return $length;
}

sub _cap_payload {
    my ( $text, $cap ) = @_;
    return '' if !defined $text;
    # The ruling is bytes, marker included (issue 551
    # reviewer round): a decoded status can make the hint a
    # character string standing under 500 characters and
    # well over 500 bytes, so the judgement and the cut run
    # on the UTF-8 bytes, and a character payload is handed
    # back as characters.
    my $was_utf8 = utf8::is_utf8($text);
    my $bytes    = $text;
    if ($was_utf8) {
        require Encode;
        $bytes = Encode::encode( 'UTF-8', $text );
    }
    my $total = length $bytes;
    return $text if $total <= $cap;
    my $marker = "\n... elided: $total bytes captured, showing head and tail ...\n";
    if ( length($marker) > $cap ) {
        my $compact = "...$total...";
        $compact = substr( $compact, 0, $cap );
        return $was_utf8 ? Encode::decode( 'UTF-8', $compact ) : $compact;
    }
    my $keep = $cap - length $marker;
    my $head = int( $keep / 2 );
    my $tail_start = $total - ( $keep - $head );
    my $safe_head = $head;
    if ($head) {
        my $scan_start = $head > 3 ? $head - 3 : 0;
        for my $start ( $scan_start .. $head - 1 ) {
            my $length = _valid_utf8_sequence_at( $bytes, $start );
            if ( $length && $start + $length > $head ) {
                $safe_head = $start;
                last;
            }
        }
    }
    my $safe_tail = $tail_start;
    if ($tail_start) {
        my $scan_start = $tail_start > 3 ? $tail_start - 3 : 0;
        for my $start ( $scan_start .. $tail_start - 1 ) {
            my $length = _valid_utf8_sequence_at( $bytes, $start );
            if ( $length && $start + $length > $tail_start ) {
                $safe_tail = $start + $length;
                last;
            }
        }
    }
    my $head_text = substr( $bytes, 0, $safe_head );
    my $tail_text = $keep ? substr( $bytes, $safe_tail ) : '';
    my $capped = $head_text . $marker . $tail_text;
    return $was_utf8 ? Encode::decode( 'UTF-8', $capped ) : $capped;
}

# _root_identity(@entries)
# The summary root's menu name (issue 551): D2, unless a
# collector entry already takes that name, where the root
# carries a reserved internal identity instead - and that
# identity is itself checked against the entry set, so no
# collector name, reserved spelling included, can collide
# with the root and die the whole menu on the duplicate-name
# validation. The collector keeps its own name either way.
# Projection, wire and refresh all derive the name here from
# the entry set, so every lookup finds the same root.
# Input: the summary menu entries.
# Output: the root name, unique against the entries.
sub _root_identity {
    my %taken = map { $_->{name} => 1 } @_;
    return 'D2' if !$taken{'D2'};
    my $reserved = '__d2_dashboard_root__';
    $reserved .= '_' while $taken{$reserved};
    return $reserved;
}

# _summary_root_identity($summary, @entries)
# Preserves the projected root name while it remains unique
# among refreshed collector entries, otherwise chooses a new
# reserved identity. Input is the prior summary and its
# refreshed entries. Output is a collision-free root name.
sub _summary_root_identity {
    my ( $summary, @entries ) = @_;
    my %used = map { defined $_->{name} ? ( $_->{name} => 1 ) : () } @entries;
    my $name = $summary->{name};
    return $name
      if defined $name && !ref($name) && $name ne '' && !$used{$name};
    return _root_identity(@entries);
}

# _entry_payloads($entry, $collector)
# Builds one macOS entry's hover hint and detail payloads from the
# collector's last captured state only - building them never runs
# anything. The detail is the captured output (stdout with
# stderr appended, the collector store's own combined shape),
# capped at 64 KB under issue 551; the hint is a summary
# naming the entry's status and capture time with the first
# captured line, capped at 500 - each keeping head and tail
# behind the named true-size marker where it stood over. A collector with no capture yet
# gets one plain statement for both payloads. The capture is read
# under the collector's filing name (see _filing_name_for): the
# entry stands under its record name, and a separately-named
# indicator's capture does not stand under that name at all.
# A run that captured nothing says so in words (issue 444): the
# composed detail, stdout with stderr appended, is judged after
# composition, and a detail that is empty or whitespace-only is
# handed to the window as the statement "The last run captured
# no output.", so the window always opens on text. A stderr-only
# capture stands verbatim, because the judgement is on the
# composed detail, never on stdout alone; the hint's composition
# does not change.
# Input: one summary menu entry and the collector store, an
# optional held record (the live-entry path's third argument)
# and an optional sibling index threaded from the wire
# rebuild (issue 472), built lazily at the first tie it
# serves and recording its build time, so the rebuild scans
# the store once for the tie instead of once per entry;
# without it the tie scans per entry, as before.
# Output: (hint, detail) strings.
sub _entry_payloads {
    my ( $entry, $collector, $record, $index ) = @_;
    # A direct read under the entry's name settles only when
    # the job filed under that name records under that same
    # name - the test _filing_name_for applies to its own
    # direct hit. A job standing under the record name whose
    # indicator renames it elsewhere is truthy but wrong: its
    # capture is not this entry's, and the read bridges to
    # the filing name instead.
    my $standing = eval { $collector->read_job( $entry->{name} ) };
    my $direct_settles =
      ref($standing) ne 'HASH' || _record_name_for($standing) eq $entry->{name};
    my $output =
      $direct_settles
      ? ( eval { $collector->read_output( $entry->{name} ) } // {} )
      : {};
    if ( !defined $output->{last_run} || $output->{last_run} eq '' ) {
        $record = _record_for( $collector, $entry->{name} )
          if ref($record) ne 'HASH'
          || !defined $record->{name}
          || $record->{name} ne $entry->{name};
        my $filing = _filing_name_for( $collector, $entry->{name}, $record );
        my $bridge_record_lost = 0;
        if ( $filing ne $entry->{name} ) {
            if ($index) {
                # The index builds lazily, at the first entry
                # that bridges to a filing name - the first
                # entry that can reach the ownership tie - and
                # the entry's record is read again with the
                # build done, so a record landing inside the
                # rebuild, while the index was being built,
                # stands for the tie as it does for a live call.
                # The filing name is then recomputed from the
                # reloaded record, before the re-test below: a
                # successor collector's record write landing
                # during the build leaves the pre-build filing
                # stale, and the tie - which runs only when the
                # standing record names the filing collector -
                # would be skipped on the mismatch, the filed
                # capture settling unjudged on its default. The
                # recompute keeps the threaded path resolving
                # exactly as the live per-entry call resolves.
                my $record_stood = ref($record) eq 'HASH';
                _index_build( $collector, $index )
                  if !$index->{built};
                $record = _record_for( $collector, $entry->{name} );
                $bridge_record_lost = 1
                  if $record_stood && ref($record) ne 'HASH';
                $filing =
                  _filing_name_for( $collector, $entry->{name}, $record );
            }
            # The bridged capture settles only while the filing
            # job still records under the entry's name - the
            # same re-test the click path applies to the bridged
            # job. An owner renamed again leaves its latest
            # capture under the filing name belonging to the
            # moved record; that capture is not this entry's,
            # and the payload reads as no capture instead.
            my $fjob = eval { $collector->read_job($filing) };
            if ( ref($fjob) eq 'HASH' && _record_name_for($fjob) eq $entry->{name} ) {
                # And the capture itself must be the output of
                # the run the entry's own record stands for,
                # judged by the run stamps themselves. When the
                # record standing under the entry's name names
                # this filing collector, two shapes fail that
                # tie: the record still shows no run (a renamed
                # collector whose standing capture predates the
                # rename - the capture is the old name's), and
                # the capture's run wrote a different record:
                # one run writes both its capture and, right
                # after it, the record it records under, so the
                # record a capture belongs to is the one among
                # the records naming this collector whose write
                # first follows the capture's stamp - a later
                # content-preserving rewrite of the entry's own
                # record also follows the stamp, but it is not
                # the first write after it, and it does not
                # move the capture's ownership. Either failing
                # shape reads as no capture until a run under
                # the entry's name completes. The click side
                # needs no such test: it runs the current job,
                # which is already correct.
                my $filed = eval { $collector->read_output($filing) } // {};
                # The bridge record vanishing during the scan
                # leaves ownership unproven: withhold rather
                # than skipping the tie and displaying a
                # sibling capture.
                my $capture_is_own =
                  ( $bridge_record_lost
                    || ref($record) ne 'HASH'
                    || !defined $record->{collector_name}
                    || $record->{collector_name} ne $filing ) ? 0 : 1;
                my ( $judged_state, $judged_seq, $judged_domain,
                    $judged_marker );
                if ( ref($record) eq 'HASH'
                    && defined $record->{collector_name}
                    && $record->{collector_name} eq $filing )
                {
                    $capture_is_own = 0
                      if !defined $record->{status}
                      || ref( $record->{status} )
                      || $record->{status} eq ''
                      || $record->{status} eq 'missing';
                    if ( $capture_is_own
                        && defined $filed->{last_run}
                        && $filed->{last_run} ne '' )
                    {
                        my $capture_mtime =
                          _capture_file_mtime( $collector, $filing );
                        if ( defined $capture_mtime ) {
                            # The tie's evidence: the sibling
                            # records standing against the filing
                            # name, and among them the writes
                            # following the capture. Membership
                            # drawn from a threaded list is
                            # revalidated by name (issue 472,
                            # limb 1): a candidate whose current
                            # record no longer names the filing
                            # collector is dropped, exactly as
                            # the live call drops it; the filing
                            # recompute at the reload point runs
                            # first, so candidates are filtered
                            # against the recomputed name. The
                            # ordering is by the store's write
                            # sequence (limb 2), not by clock:
                            # numbered writes order by their
                            # numbers; unnumbered writes,
                            # predating the numbering, sort
                            # before every numbered write and
                            # order among themselves by their
                            # files' stamps, as before.
                            my ( $capture_state, $capture_seq,
                                $capture_domain, $capture_marker ) =
                              _capture_generation( $collector,
                                $filing );
                            ( $judged_state, $judged_seq,
                                $judged_domain ) =
                              ( $capture_state, $capture_seq,
                                $capture_domain );

                            # The marker the settle-time
                            # re-read validates against: for
                            # a numbered generation, the
                            # marker the check itself
                            # validated; for an unnumbered
                            # one, the marker of the filed
                            # read the evidence judged.
                            $judged_marker =
                              $capture_state eq 'numbered'
                              ? $capture_marker
                              : ( $filed ? $filed->{last_run} : undef );

                            # A capture whose numbered
                            # generation stands torn is
                            # unjudgeable: it settles nowhere,
                            # and no evidence is taken for it.
                            $capture_is_own = 0
                              if $capture_state eq 'unjudgeable';

                            # The evidence judges against the
                            # judged generation's own stamp:
                            # the stamp read before the check
                            # can be a predecessor capture's,
                            # when a run landed between the
                            # filed read and the check, and
                            # the cross-domain comparisons
                            # would qualify records against
                            # the wrong capture.
                            if ( $capture_state ne 'unjudgeable' ) {
                                my $judged_mtime =
                                  _capture_file_mtime( $collector,
                                    $filing );
                                $capture_mtime = $judged_mtime
                                  if defined $judged_mtime;
                            }
                            my $evidence_once = sub {
                                my ($list) = @_;
                                my @writes;
                                my $position = 0;
                                my $membership_moved = 0;
                                for my $candidate (
                                    _sibling_records(
                                        $collector, $filing, $list
                                    )
                                  )
                                {
                                    my $record = $candidate;
                                    if ( defined $list ) {
                                        $record = _record_for(
                                            $collector,
                                            $candidate->{name} );
                                        next
                                          if ref($record) ne 'HASH'
                                          || !defined
                                          $record->{collector_name}
                                          || $record->{collector_name}
                                          ne $filing;
                                        # Membership that moved
                                        # after the build: the
                                        # candidate's live record
                                        # carries a different
                                        # write than the snapshot
                                        # holds, so writes the
                                        # list cannot see may
                                        # precede it - the
                                        # judgement restarts on
                                        # the live membership and
                                        # resolves as the live
                                        # call resolves.
                                        my $held_seq =
                                          $candidate->{write_seq};
                                        $held_seq = undef
                                          if defined $held_seq
                                          && $held_seq !~ /\A\d+\z/;
                                        my $live_seq =
                                          $record->{write_seq};
                                        $live_seq = undef
                                          if defined $live_seq
                                          && $live_seq !~ /\A\d+\z/;
                                        $membership_moved = 1
                                          if ( defined $held_seq xor
                                            defined $live_seq )
                                          || ( defined $held_seq
                                            && defined $live_seq
                                            && $held_seq != $live_seq )
                                          || !_same_domain(
                                            $candidate->{write_domain},
                                            $record->{write_domain} );
                                    }
                                    my $seq = $record->{write_seq};
                                    $seq = undef
                                      if defined $seq
                                      && $seq !~ /\A\d+\z/;
                                    my $domain =
                                      $record->{write_domain};
                                    $domain = undef
                                      if defined $domain
                                      && ref($domain);
                                    my $mtime =
                                      _record_file_mtime( $collector,
                                        $candidate->{name} );
                                    next
                                      if !defined $seq
                                      && !defined $mtime;
                                    push @writes,
                                      { name   => $candidate->{name},
                                        seq    => $seq,
                                        domain => $domain,
                                        mtime  => $mtime,
                                        terminal_seq =>
                                          $record->{terminal_capture_seq},
                                        terminal_domain => $record
                                          ->{terminal_capture_domain},
                                        terminal_marker => $record
                                          ->{terminal_capture_marker},
                                        pos => $position++ };
                                }
                                return (1)
                                  if $membership_moved && defined $list;
                                return ( 0, 0, () ) if !@writes;
                                # A terminal record carrying
                                # the judged capture's exact
                                # identity confirms that
                                # generation even where its
                                # standing write number, kept
                                # through a failed allocation,
                                # lies below the capture. All
                                # three parts must agree.
                                if ( $capture_state eq 'numbered'
                                    && defined $capture_seq
                                    && defined $capture_marker )
                                {
                                    my @identified = grep {
                                        defined $_->{terminal_seq}
                                          && $_->{terminal_seq}
                                          =~ /\A\d+\z/
                                          && $_->{terminal_seq}
                                          == $capture_seq
                                          && _same_domain(
                                            $_->{terminal_domain},
                                            $capture_domain )
                                          && defined
                                          $_->{terminal_marker}
                                          && $_->{terminal_marker}
                                          eq $capture_marker
                                    } @writes;
                                    return ( 0, 1,
                                        map { $_->{name} }
                                          sort {
                                            $a->{pos} <=> $b->{pos}
                                          } @identified )
                                      if @identified;
                                }
                                my @after =
                                  grep {
                                    _write_follows(
                                        $_->{seq}, $_->{domain},
                                        $_->{mtime}, $capture_seq,
                                        $capture_domain,
                                        $capture_mtime
                                    )
                                  } @writes;
                                # The ordering takes a winner
                                # per counter domain first -
                                # the first eligible write
                                # within the domain, by the
                                # within-domain order - then
                                # orders those winners by
                                # their stamps with the
                                # position as the stable
                                # break. A single pairwise
                                # comparator over both rules
                                # composes into a cycle (a
                                # same-domain pair by
                                # sequence, a cross-domain
                                # pair by stamps), and a sort
                                # over a cycle hands back an
                                # order the comparator itself
                                # contradicts.
                                my %winner_for;
                                for my $write (@after) {
                                    my $key =
                                      defined $write->{domain}
                                      ? 'domain:' . $write->{domain}
                                      : 'legacy';
                                    my $held = $winner_for{$key};
                                    $winner_for{$key} = $write
                                      if !$held
                                      || _write_order( $write, $held )
                                      < 0;
                                }
                                return ( 0, 1,
                                    map { $_->{name} }
                                      sort {
                                        $a->{mtime} <=> $b->{mtime}
                                          || $a->{pos} <=> $b->{pos}
                                      }
                                      values %winner_for );
                            };
                            # The membership restart runs as
                            # a loop over the one-pass evidence
                            # above, not as the closure calling
                            # itself: a self-holding closure is
                            # never reclaimed while the process
                            # lives, and everything it captured
                            # - the collector included - would
                            # be held with it past the call.
                            my $evidence = sub {
                                my ($list) = @_;
                                while (1) {
                                    my ( $moved, @result ) =
                                      $evidence_once->($list);
                                    return @result
                                      if !$moved || !defined $list;
                                    $list = undef;
                                }
                            };
                            my ( $judged, @after );
                            if ( !$index ) {
                                ( $judged, @after ) = $evidence->(undef);
                            }
                            else {
                                if ( $capture_mtime > $index->{build_time} ) {
                                    # The filed capture is newer
                                    # than the index: its evidence
                                    # must not predate the capture
                                    # it judges. The rebuild
                                    # refreshes the index once
                                    # and the entry is judged
                                    # against the refreshed list;
                                    # the refresh already spent,
                                    # the entry falls back to the
                                    # live per-entry scan.
                                    if ( !$index->{refreshed} ) {
                                        _index_build( $collector, $index );
                                        $index->{refreshed} = 1;
                                        ( $judged, @after ) =
                                          $evidence->( $index->{records} );
                                    }
                                    else {
                                        ( $judged, @after ) =
                                          $evidence->(undef);
                                    }
                                }
                                else {
                                    ( $judged, @after ) =
                                      $evidence->( $index->{records} );
                                    if ( !( $judged && @after ) ) {
                                        # The index's tie evidence
                                        # came back empty: a run
                                        # landing inside the
                                        # rebuild writes its record
                                        # after the index was
                                        # built, so the rebuild
                                        # refreshes the index once
                                        # from the live store and
                                        # this entry is judged
                                        # again against it; later
                                        # entries judge against
                                        # the refreshed list. A
                                        # genuinely removed owner
                                        # refreshes to the same
                                        # emptiness and withholds
                                        # identically.
                                        if ( !$index->{refreshed} ) {
                                            _index_build( $collector,
                                                $index );
                                            $index->{refreshed} = 1;
                                            ( $judged, @after ) =
                                              $evidence->(
                                                $index->{records} );
                                        }
                                        # Freshness is judged
                                        # in one stamp space:
                                        # the build stamp is a
                                        # high-resolution float
                                        # while the capture's
                                        # stamp is a whole
                                        # second, so where the
                                        # refreshed list still
                                        # holds no evidence for
                                        # the entry, a capture
                                        # from the refreshed
                                        # build's own second is
                                        # not read as older than
                                        # the index - compared
                                        # in whole seconds, it
                                        # takes the live
                                        # fallback, since a
                                        # sibling written new
                                        # inside the rebuild is
                                        # absent from the
                                        # refreshed list exactly
                                        # as it is from the
                                        # snapshot.
                                        if ( !( $judged && @after )
                                            && $capture_mtime
                                            >= int(
                                                $index->{build_time} )
                                          )
                                        {
                                            ( $judged, @after ) =
                                              $evidence->(undef);
                                        }
                                    }
                                }
                            }
                            if ( !$judged ) {
                                # Empty cached evidence - no
                                # writes at all after the
                                # snapshot, refresh and
                                # freshness doors - must consult
                                # live membership. A candidate
                                # can vanish before
                                # revalidation or an owner land
                                # after the spent refresh; live
                                # evidence may reject or confirm
                                # the entry, and no live
                                # evidence withholds instead of
                                # settling unjudged. The direct
                                # per-entry call has already
                                # consulted live membership, so
                                # its emptiness withholds the
                                # same way.
                                ( $judged, @after ) =
                                  $evidence->(undef)
                                  if $index;
                                if ( !$judged ) {
                                    $judged = 1;
                                    @after  = ();
                                }
                            }
                            if ($judged) {
                                # The tie requires the following
                                # write it names as its evidence:
                                # where no sibling write follows
                                # the capture's stamp - the owner
                                # record removed, say - ownership
                                # is unproven, no sibling may be
                                # guessed into the owner's place,
                                # and the capture settles nowhere.
                                $capture_is_own = 0
                                  if !@after
                                  || $after[0] ne $entry->{name};
                            }
                        }
                    }
                }
                if ($capture_is_own) {
                    # The displayed capture is the
                    # validated one: the filed output was
                    # read before the generation check, and
                    # a run completing between the read and
                    # the check leaves the check validating
                    # the new generation while the entry
                    # would display the previous capture's
                    # bytes under it. The settling entry
                    # re-reads the filed capture - and the
                    # re-read itself validates against the
                    # generation the check judged, the
                    # same state and sequence and the
                    # marker the check validated, because
                    # a run completing between the check
                    # and the re-read would otherwise
                    # display the newer run's bytes under
                    # the judged generation. A mismatch
                    # withholds, as a torn generation
                    # withholds.
                    if ( defined $filing ) {
                        my $fresh =
                          eval { $collector->read_output($filing) }
                          // {};
                        if ( defined $judged_state
                            && !( ref($fresh) eq 'HASH'
                                && defined $fresh->{last_run}
                                && $fresh->{last_run} ne '' ) )
                        {
                            # A generation was judged, so
                            # a failed settle-time re-read
                            # withholds, as a mismatched
                            # one does: the earlier read's
                            # bytes, taken before the
                            # check, do not stand in for
                            # the re-read that failed.
                            $capture_is_own = 0;
                        }
                        elsif ( ref($fresh) eq 'HASH'
                            && defined $fresh->{last_run}
                            && $fresh->{last_run} ne '' )
                        {
                            my $validates = 1;
                            if ( defined $judged_state ) {
                                my ( $state2, $seq2, $domain2,
                                    $marker2 ) =
                                  _capture_generation( $collector,
                                    $filing );
                                $validates = 0
                                  if $state2 ne $judged_state
                                  || ( $judged_state eq 'numbered'
                                    && ( !defined $seq2
                                        || !defined $judged_seq
                                        || $seq2 != $judged_seq
                                        || !_same_domain( $domain2,
                                            $judged_domain )
                                        || !defined $marker2
                                        || !defined $judged_marker
                                        || $marker2 ne $judged_marker
                                        || $fresh->{last_run}
                                        ne $marker2 ) )
                                  || ( $judged_state eq 'unnumbered'
                                    && ( !defined $judged_marker
                                        || $fresh->{last_run}
                                        ne $judged_marker ) );
                            }
                            if ($validates) {
                                $filed = $fresh;
                            }
                            else {
                                $capture_is_own = 0;
                            }
                        }
                    }
                    $output = $filed if $capture_is_own && defined $filed->{last_run} && $filed->{last_run} ne '';
                }
            }
        }
    }
    my $last_run = $output->{last_run};
    if ( !defined $last_run || $last_run eq '' ) {
        my $statement = 'No captured result yet.';
        return ( $statement, $statement );
    }
    my $stdout = defined $output->{stdout} ? $output->{stdout} : '';
    my $stderr = defined $output->{stderr} ? $output->{stderr} : '';
    my $detail = $stdout . $stderr;
    $detail = 'The last run captured no output.' if $detail !~ /\S/;
    my $first = '';
    for my $line ( split /\n/, $stdout ne '' ? $stdout : $stderr ) {
        next if $line !~ /\S/;
        $first = $line;
        $first =~ s/\A\s+//;
        $first =~ s/\s+\z//;
        last;
    }
    my $status = defined $entry->{status} && !ref( $entry->{status} ) && $entry->{status} ne ''
      ? $entry->{status}
      : 'missing';
    my $hint = "$status - captured $last_run";
    $hint .= ": $first" if $first ne '';
    # Issue 551 caps, judged on the composed payloads: the
    # hint at 500, the detail at 64 KB, each keeping head
    # and tail behind the named true-size marker where it
    # stood over. The no-output statement stands under
    # either cap and is untouched.
    return ( _cap_payload( $hint, 500 ), _cap_payload( $detail, 65_536 ) );
}

# _entry_click($name)
# Builds one macOS entry's click handler: a click runs that
# entry's collector once, on demand, through the real runner -
# the persisted job is re-read and run exactly as a scheduled run
# runs it, so the run lands in the same capture and indicator
# records every surface reads. After the run, success or failure
# alike, the handler sets the live item's icon to the entry's
# wire text recomposed from the fresh capture: the entry is
# built from the collector's indicator record - the fields the
# summary build itself prefers for a run collector - and passed
# through the wire build's own text composition, so the entry
# the user is looking at presents exactly what a wire rebuild
# presents, at once - the same in-place update System::Menu
# applies to a scalar click and the menu worker's poll applies
# when a rebuilt icon differs. The entry's hint and detail
# payloads are set through the item's payloads setter in the
# same pass, recomposed from the fresh capture by the same
# _entry_payloads the wire build uses, so the live entry's
# hover and detail are as fresh as its text.
# The job is read under the collector's filing name, resolved
# from the entry's record name at this read point (see
# _filing_name_for); the indicator state the handler recomposes
# from is a record, and stays read under the record name.
# The run changes nothing about the collector's schedule or
# configuration, and a collector with no persisted job has
# nothing to run. System::Menu's dispatch already guards the
# loop against a dying click, and a failed run records its own
# error state, so a click can never take the menu down.
# Input: collector record name.
# Output: click code reference.
sub _entry_click {
    my ($name) = @_;
    return sub {
        my ($item) = @_;
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $collectors = Developer::Dashboard::Collector->new(
            files => $files,
            paths => $paths,
        );
        my $job = $collectors->read_job($name);
        if ( !$job
            || ( ref($job) eq 'HASH' && _record_name_for($job) ne $name ) )
        {
            # The entry stands under its record name; the job is
            # filed under the collector's filing name (see
            # _filing_name_for). A separately-named indicator's
            # entry resolves across that bridge, or its click
            # would read an empty store and return silently. A
            # job standing under the record name whose indicator
            # renames it elsewhere is truthy but wrong - it is
            # another collector's job, and the bridge is
            # consulted just the same, so the click runs this
            # entry's collector and never the wrong one.
            my $filing = _filing_name_for( $collectors, $name );
            my $filed =
              $filing ne $name ? $collectors->read_job($filing) : undef;
            $job = $filed if $filed;
        }
        return if !$job;
        return
          if ref($job) eq 'HASH' && _record_name_for($job) ne $name;
        my $indicators = Developer::Dashboard::IndicatorStore->new(
            files => $files,
            paths => $paths,
        );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $collectors,
            files      => $files,
            indicators => $indicators,
            paths      => $paths,
        );
        $runner->run_once($job);
        return if !$item;
        my ($state) = grep {
            ref($_) eq 'HASH' && defined $_->{name} && $_->{name} eq $name
        } $indicators->list_indicators;
        return if !$state;
        my $entry = {
            name => $name,
            icon => defined $state->{icon} && !ref( $state->{icon} )
              ? $state->{icon}
              : '',
            label => defined $state->{label} && !ref( $state->{label} )
              ? $state->{label}
              : '',
            status => defined $state->{status} && !ref( $state->{status} )
              && $state->{status} ne '' ? $state->{status} : 'missing',
        };
        $item->icon( _wire_entry_text($entry) );
        my ( $hint, $detail ) = _entry_payloads( $entry, $collectors, $state );
        $item->payloads( $hint, $detail );
        return;
    };
}

# wire_items($items)
# Translates projected items into the helper's wire form. A macOS
# summary item becomes the root D2 item carrying the symbol title
# and one live entry per listed collector - each entry's icon is
# its ps1-shaped text and each carries a click, so the helper
# renders it as a live menu item rather than greyed text. The
# summary item exists only for collectors that opted in through
# the macmenu gate, so the interactive behaviour is selected here,
# at wire time, from that same gate: each entry's click runs its
# own collector once (see _entry_click) and carries click_stay
# (issue 871), so the click runs the collector without the menu
# closing behind it, and each entry carries
# the hint and detail payloads built from its collector's last
# captured state (see _entry_payloads) for the helper's hover
# hint and detail window. The click stays a code reference:
# System::Menu's event loop calls a code click with the item and
# writes nothing itself, so a click never replaces the entry's
# text - the text stands at whatever the last icon update set,
# and no stored click value exists to freeze at build time and
# go stale behind a later correction. (A scalar click value
# would be written back as the item's replacement icon under
# Menu's documented contract, which stays untouched for its
# other callers.) The helper takes the click event's target
# from the name field and enables the item on the callback
# marker the code click produces, exactly as it did on the
# text marker. Any other item passes through unchanged, so the
# one translation serves every platform's payload.
# Input: array reference of projected items.
# Output: array reference of wire items.
sub wire_items {
    my ( $class, $items ) = @_;
    die "items must be an array reference\n" if ref($items) ne 'ARRAY';
    my @wire;
    my $collector;
    my $index;
    for my $item ( @{$items} ) {
        if ( ref($item) eq 'HASH'
            && ref( $item->{counts} ) eq 'HASH'
            && ref( $item->{menu} ) eq 'ARRAY' )
        {
            $collector ||= _capture_collector();
            $index     ||= _sibling_index($collector);
            push @wire,
              {
                name => $item->{name},
                icon => $item->{title},
                menu => [
                    map {
                        my ( $hint, $detail ) =
                          _entry_payloads( $_, $collector, undef, $index );
                        +{
                            name       => $_->{name},
                            icon       => _wire_entry_text($_),
                            click      => _entry_click( $_->{name} ),
                            click_stay => 1,
                            hint       => $hint,
                            detail     => $detail,
                        }
                    } @{ $item->{menu} }
                ],
              };
        }
        else {
            push @wire, $item;
        }
    }
    return \@wire;
}

# _macos_summary_items($config, $states)
# Builds the macOS menu from the collectors themselves (item 86): the
# collectors that opted in through a true macmenu key inside their own
# indicator hash, joined with their current indicator states. The
# top-level indicators array plays no part on this platform in either
# direction. Returns an empty array when no collector opted in, so no
# D2 item exists at all, and otherwise exactly one summary item whose
# menu lists the opted-in collectors in configuration order.
# Input: merged config hash and indicator-state array.
# Output: ordered array reference holding zero or one summary item.
# _record_name_for($collector)
# The name a collector's records are filed under: its indicator's own
# name when the indicator carries a non-empty one, otherwise the
# collector's configuration name. The projection and the membership
# refresh resolve it identically, so an entry and its job never drift.
# Input: collector configuration hash reference.
# Output: the record name string.
sub _record_name_for {
    my ($collector) = @_;
    my $indicator = $collector->{indicator};
    return $indicator->{name}
      if ref($indicator) eq 'HASH'
      && defined $indicator->{name} && !ref( $indicator->{name} ) && $indicator->{name} ne '';
    return $collector->{name};
}

# _is_template_text($text)
# Reports whether a configured icon is Template Toolkit source rather
# than a display value, by the store's own test (the text carries a
# "[%" marker). A template is never a display value: the record holds
# it as icon_template, and its icon field carries the rendered text,
# or nothing before the first run materializes it.
# Input: text or undef.
# Output: 1 when the text is template source, otherwise 0.
sub _is_template_text {
    my ($text) = @_;
    return 0 if !defined $text || $text eq '';
    return index( $text, '[%' ) >= 0 ? 1 : 0;
}

# _menu_collectors($config)
# The collector set the menu projects from: the unified collector set
# the indicator sync uses (item 102) - the file-layer collectors from
# the merged configuration's top-level collectors key, followed by the
# skill-layer collectors carried in the merged view under their
# underscored skill namespaces (load_global namespaces every skill's
# config under _<skill_name>), each qualified with its skill name
# exactly as Config::_skill_collectors qualifies the fleet. A skill
# collector naming a collector already in the file layer replaces it
# in place, the same identity merge the fleet applies, so the menu
# can never list a collector the sync does not know, and the prompt,
# the browser top nav and the menu agree about which collectors
# exist. Built-ins carry no indicator and can never opt into the
# menu, so they are not part of this set.
# The set carries the configuration's own job hashes, the skill
# qualification written onto the job itself rather than onto a copy:
# membership reads the job's own fields, so a state settled on the
# job - a disable above all - must be visible through the set.
# Membership settles disable (item 108): a job whose configuration
# disables it is not a member of this set at all, on either layer,
# so it can join no projection and no refresh built from the set,
# and contributes nothing to any title the surface produces.
# Input: merged config hash reference.
# Output: ordered array reference of collector job hash references.
sub _menu_collectors {
    my ($config) = @_;
    my $collectors = $config->{collectors};
    die "collectors configuration must be an array reference\n"
      if defined $collectors && ref($collectors) ne 'ARRAY';
    my @jobs = @{ $collectors // [] };
    my %position;
    for my $i ( 0 .. $#jobs ) {
        next if ref( $jobs[$i] ) ne 'HASH';
        next if !defined $jobs[$i]{name} || ref( $jobs[$i]{name} ) || $jobs[$i]{name} eq '';
        $position{ $jobs[$i]{name} } = $i;
    }

    # Skill namespaces arrive in the merged view as _<skill_name>
    # keys; sort them so the projection order is stable, since a
    # merged hash carries no installation order.
    for my $key ( sort grep { /\A_(.+)\z/ } keys %{$config} ) {
        my ($skill_name) = $key =~ /\A_(.+)\z/;
        my $fragment = $config->{$key};
        next if ref($fragment) ne 'HASH';
        my $skill_collectors = $fragment->{collectors};
        next if !defined $skill_collectors;
        next if ref($skill_collectors) ne 'ARRAY';
        for my $job ( @{$skill_collectors} ) {
            next if ref($job) ne 'HASH';
            next if !defined $job->{name} || ref( $job->{name} ) || $job->{name} eq '';
            $job->{name} = "$skill_name.$job->{name}"
              if $job->{name} !~ /^\Q$skill_name\E\./;
            my $qualified = $job->{name};
            if ( defined $position{$qualified} ) {
                $jobs[ $position{$qualified} ] = $job;
            }
            else {
                $position{$qualified} = scalar @jobs;
                push @jobs, $job;
            }
        }
    }
    return [ grep { ref($_) ne 'HASH' || !$_->{disable} } @jobs ];
}

sub _macos_summary_items {
    my ( $config, $states ) = @_;

    my $collectors = _menu_collectors($config);
    return [] if !@{$collectors};

    my %state_by_name;
    for my $state ( @{$states} ) {
        next if ref($state) ne 'HASH';
        next if !defined $state->{name} || ref( $state->{name} ) || $state->{name} eq '';
        $state_by_name{ $state->{name} } = $state;
    }

    my @entries;
    my %included;
    for my $collector ( @{$collectors} ) {
        die "collector configuration entries must be hash references\n"
          if ref($collector) ne 'HASH';
        my $name = $collector->{name};
        die "collector configuration name must be a non-empty string\n"
          if !defined $name || ref($name) || $name eq '';
        my $indicator = $collector->{indicator};
        next if !defined $indicator;
        die "collector '$name' indicator settings must be a hash reference\n"
          if ref($indicator) ne 'HASH';
        next if !exists $indicator->{macmenu} || !defined $indicator->{macmenu};
        die "collector '$name' macmenu selector must be boolean\n"
          if !_is_boolean( $indicator->{macmenu} );
        next if !$indicator->{macmenu};

        my $record_name = _record_name_for($collector);
        next if $included{$record_name}++;
        my $state = $state_by_name{$record_name};
        push @entries,
          {
            name => $record_name,
            icon => $state && defined $state->{icon} && !ref( $state->{icon} )
              ? $state->{icon}
              : defined $indicator->{icon} && !ref( $indicator->{icon} )
              && !_is_template_text( $indicator->{icon} ) ? $indicator->{icon} : '',
            label => $state && defined $state->{label} && !ref( $state->{label} ) && $state->{label} ne '' && $state->{label} ne $record_name
              ? $state->{label}
              : defined $indicator->{label} && !ref( $indicator->{label} ) && $indicator->{label} ne '' && $indicator->{label} ne $record_name
              ? $indicator->{label}
              : '',
            status => $state && defined $state->{status} && !ref( $state->{status} ) && $state->{status} ne ''
              ? $state->{status}
              : 'missing',
          };
    }
    return [] if !@entries;

    my $counts = _bucket_counts(@entries);
    return [
        {
            name   => _root_identity(@entries),
            counts => $counts,
            title  => _summary_title($counts),
            menu   => \@entries,
        }
    ];
}

# _derived_status($source)
# Derives one collector's summary status word from its live source
# record - the collector's own status record, in its own shape
# (running, last_exit_code). The record's running flag says a run
# is in flight, and that alone means collecting, whatever the last
# completed run did; otherwise the last completed exit code
# decides, zero for ok and non-zero for error; with no completed
# run the collector has not started. (The loop state is not a
# source: on a cycling collector it reads running permanently,
# whatever its runs do.)
# Input: source record hash reference, or undef when none exists.
# Output: one of running, ok, error, missing.
sub _derived_status {
    my ($source) = @_;
    return 'missing' if ref($source) ne 'HASH';
    if ( defined $source->{running} && $source->{running} ) {
        return 'running' if !ref( $source->{running} ) ? $source->{running} ne '0' : 1;
    }
    return 'missing'
      if !defined $source->{last_exit_code} || ref( $source->{last_exit_code} )
      || $source->{last_exit_code} !~ /\A\d+\z/;
    return $source->{last_exit_code} == 0 ? 'ok' : 'error';
}

# refresh_summary($summary, $sources, $records?, $config?)
# Recomputes a macOS summary item against the listed collectors' live
# state. Each listed collector's derived status comes from its source
# record (the collector's own status record), and through it the
# counts and the title move. When the caller also hands the indicator
# records as the third argument, each listed entry's icon and label
# are re-derived from its current indicator record on the same cycle,
# exactly as ps1 reads them, so a run that materializes a new icon or
# moves a label shows in the menu without a restart; a two-argument
# call keeps its standing meaning and leaves icon and label as they
# are. When the caller also hands the current configuration as the
# fourth argument, membership itself is rebuilt on the cycle in the
# lifecycle order described in the body: config membership first, a
# user stop removes, a timer window pauses, and the run state derives
# for what remains. The menu worker uses this to follow state changes
# while the service runs.
# Input: a summary item from items_for_platform, a source-record
# array, and optionally the indicator-record array and the current
# configuration hash.
# Output: a new summary item hash reference.
sub refresh_summary {
    my ( $class, $summary, $sources, $records, $config ) = @_;
    die "summary must be a hash reference\n" if ref($summary) ne 'HASH';
    die "source records must be an array reference\n" if ref($sources) ne 'ARRAY';
    die "summary menu must be an array reference\n" if ref( $summary->{menu} ) ne 'ARRAY';
    die "indicator records must be an array reference\n"
      if defined $records && ref($records) ne 'ARRAY';
    die "configuration must be a hash reference\n"
      if defined $config && ref($config) ne 'HASH';

    my %source_by_name;
    for my $source ( @{$sources} ) {
        next if ref($source) ne 'HASH';
        next if !defined $source->{name} || ref( $source->{name} ) || $source->{name} eq '';
        $source_by_name{ $source->{name} } = $source;
    }

    my %record_by_name;
    if ($records) {
        for my $record ( @{$records} ) {
            next if ref($record) ne 'HASH';
            next if !defined $record->{name} || ref( $record->{name} ) || $record->{name} eq '';
            $record_by_name{ $record->{name} } = $record;
        }
    }

    # With the current configuration handed as the fourth feed,
    # membership itself is rebuilt on the cycle: the summary is
    # re-projected from the config and the indicator records, so a
    # collector added, removed or toggled in the config lands on this
    # cycle, and each surviving member's status is settled in the
    # lifecycle order - a user stop removes it, a timer window pauses
    # it, and only then does its run state derive.
    if ($config) {
        my %job_by_name;
        for my $collector ( @{ _menu_collectors($config) } ) {
            next if ref($collector) ne 'HASH';
            next if !defined $collector->{name} || ref( $collector->{name} ) || $collector->{name} eq '';
            $job_by_name{ _record_name_for($collector) } = $collector;
        }
        my $projected = _macos_summary_items( $config, $records // [] );
        my $projected_menu = @{$projected} ? $projected->[0]{menu} : [];
        my @entries;
        for my $entry ( @{$projected_menu} ) {
            my $source = $source_by_name{ $entry->{name} };
            next if _source_is_stopped($source);
            my $status = _job_paused_by_window( $job_by_name{ $entry->{name} }, $source )
              ? 'paused'
              : _derived_status($source);
            push @entries, { %{$entry}, status => $status };
        }
        my $counts = _bucket_counts(@entries);
        return {
            name   => _summary_root_identity( $summary, @entries ),
            counts => $counts,
            title  => _summary_title($counts),
            menu   => \@entries,
        };
    }

    my @entries;
    for my $entry ( @{ $summary->{menu} } ) {
        my %next = (
            %{$entry},
            status => _derived_status( $source_by_name{ $entry->{name} } ),
        );
        if ( $records && ( my $record = $record_by_name{ $entry->{name} } ) ) {
            $next{icon} = defined $record->{icon} && !ref( $record->{icon} )
              ? $record->{icon}
              : '';
            $next{label} = defined $record->{label} && !ref( $record->{label} )
              && $record->{label} ne '' && $record->{label} ne $entry->{name}
              ? $record->{label}
              : '';
        }
        push @entries, \%next;
    }

    my $counts = _bucket_counts(@entries);
    return {
        name   => _summary_root_identity( $summary, @entries ),
        counts => $counts,
        title  => _summary_title($counts),
        menu   => \@entries,
    };
}

# _source_is_stopped($source)
# Reports whether a collector stands user-stopped on its status
# record: stopped_at is written by exactly one writer (the stop
# path's mark_stopped) and is never cleared, and the stop stands
# under the settled tie rule (issue 294, one rule on every surface):
# a stop stands unless a start or completion is stamped strictly
# later than it - which is how a restarted collector is a member
# again - and a stop stamped in the same second as the last
# completion stands, because the stop is the later write. The
# timestamps are one writer's ISO strings, so they compare as text.
# Input: source record hash reference, or undef when none exists.
# Output: 1 when the collector stands stopped, otherwise 0.
sub _source_is_stopped {
    my ($source) = @_;
    return 0 if ref($source) ne 'HASH';
    my $stopped = $source->{stopped_at};
    return 0 if !defined $stopped || ref($stopped) || $stopped eq '';
    for my $field (qw(last_started_at last_completed_at)) {
        my $later = $source->{$field};
        return 0 if defined $later && !ref($later) && $later gt $stopped;
    }
    return 1;
}

# _job_paused_by_window($job, $source)
# Reports whether a collector is timer-paused at this moment: it is
# cron-scheduled and outside its window now, by the schedule's
# window question, computed at refresh time rather than trusted
# from any record. The window question is membership, not due-ness:
# inside the window the entry's status is its run state at every
# minute, not only at firing minutes - and for every record,
# including one that carries no run stamps yet: a collector that
# has not had its first run shows its own not-started state inside
# the window, the derived status, never the pause (issue 446
# clause 2, Michael's ruling of 16 Dec 2026). The pause treatment
# stands for a collector outside its window, unchanged. No other
# schedule mode pauses.
# Input: collector configuration hash reference and its source record.
# Output: 1 when the collector is timer-paused, otherwise 0.
sub _job_paused_by_window {
    my ( $job, $source ) = @_;
    return 0 if ref($job) ne 'HASH' || $job->{disable};
    my $mode = $job->{schedule}
      || ( $job->{cron} ? 'cron' : $job->{interval} ? 'interval' : 'manual' );
    return 0 if $mode ne 'cron' || !$job->{cron};
    return 1
      if !Developer::Dashboard::CronSchedule::cron_expression_within_window_now( $job->{cron} );
    return 0;
}

# items_for_platform(%args)
# Projects configured indicator declarations and current indicator states into
# the platform menu entries, without loading any native UI dependency.
# Input: config hash, indicator-state array, and platform name string.
# Output: ordered array reference of { name, icon } menu entries.
sub items_for_platform {
    my ( $class, %args ) = @_;
    die "config must be a hash reference\n" if ref( $args{config} ) ne 'HASH';
    die "indicators must be an array reference\n" if ref( $args{indicators} ) ne 'ARRAY';
    die "platform must be a non-empty string\n"
      if !defined $args{platform} || ref( $args{platform} ) || $args{platform} eq '';

    # On macOS the menu is the collectors' own summary (item 86): the
    # per-collector macmenu opt-in is the sole route in, and the
    # top-level indicators array governs the other platforms only.
    return _macos_summary_items( $args{config}, $args{indicators} )
      if $args{platform} eq 'macos';

    my $configured = $args{config}{indicators};
    die "indicators configuration must be an array reference\n"
      if defined $configured && ref($configured) ne 'ARRAY';
    return [] if !defined $configured;

    my @validated;
    my %seen;
    for my $entry ( @{$configured} ) {
        die "indicator configuration entries must be hash references\n" if ref($entry) ne 'HASH';
        my $name = $entry->{name};
        die "indicator configuration name must be a non-empty string\n"
          if !defined $name || ref($name) || $name eq '';
        die "duplicate indicator configuration name '$name'\n" if $seen{$name}++;
        my $platforms = $entry->{indicator};
        die "indicator '$name' settings must be a hash reference\n" if ref($platforms) ne 'HASH';
        my $selected;
        for my $platform (qw(macos windows ubuntu)) {
            my $enabled = $platforms->{$platform};
            next if !defined $enabled;
            my $valid_boolean = ref($enabled)
              ? JSON::XS::is_bool($enabled)
              : $enabled =~ /\A(?:0|1)\z/;
            die "indicator '$name' $platform selector must be boolean\n"
              if !$valid_boolean;
            $selected = $enabled ? 1 : 0 if $platform eq $args{platform};
        }
        push @validated, [ $name, $selected ];
    }
    my $platform = $args{platform};
    return [] if $platform ne 'macos' && $platform ne 'windows' && $platform ne 'ubuntu';

    my %states;
    for my $state ( @{ $args{indicators} } ) {
        die "indicator state entries must be hash references\n" if ref($state) ne 'HASH';
        die "indicator state name must be a non-empty string\n"
          if !defined $state->{name} || ref( $state->{name} ) || $state->{name} eq '';
        die "indicator state icon must be a defined scalar\n"
          if !defined $state->{icon} || ref( $state->{icon} );
        $states{ $state->{name} } = $state;
    }

    my @items;
    for my $validated (@validated) {
        my ( $name, $enabled ) = @{$validated};
        next if !$enabled;
        next if !exists $states{$name};
        push @items, { name => $name, icon => $states{$name}{icon} };
    }

    return \@items;
}

1;

__END__

=head1 NAME

Developer::Dashboard::SystemMenu - project indicators into an operating-system menu

=head1 SYNOPSIS

  my $items = Developer::Dashboard::SystemMenu->items_for_platform(
      config     => $config,
      indicators => \@indicator_states,
      platform   => 'macos',
  );
  my $wire = Developer::Dashboard::SystemMenu->wire_items($items);

=head1 DESCRIPTION

Pure projection, no native framework loaded and no process started: configuration
and indicator state in, menu data out, so the selection rules are testable on any
machine. C<items_for_platform> takes a config hash, an indicator-state array and a
platform name and returns the ordered entries; for C<macos>, the supported
platform, that is either an empty array or exactly one summary item listing the
collectors that opted in through their own indicator hash. Its root name is
C<D2> unless an opted-in collector already uses that name; then it receives a
reserved unique name. Consumers must use the returned summary item's C<name>
for root lookups. C<wire_items>
translates projected items into the helper's wire form, each listed collector a
live entry carrying its text and a click rather than greyed text.
C<refresh_summary> recomputes a summary item against the listed collectors' live
records, so the counts and the title move without rebuilding the menu. The runner
that puts any of this on a screen is L<Developer::Dashboard::SystemMenu::Runner>.

=head1 METHODS

=head2 wire_items

  my $wire = Developer::Dashboard::SystemMenu->wire_items( \@items );

Class method taking an array reference of menu items, dying when given
anything else, and returning in-process menu definitions, callbacks and all:
a summary entry's C<click> is a code reference, so this is not plain data
and not what crosses to the worker. The runner serialises
C<items_for_platform> output as JSON for the worker instead; callbacks
never cross that boundary.
A summary item - one carrying counts and a menu - becomes its name, its title
as the icon, and one entry per menu member with name, icon text, click, hint
and detail payloads captured from the collector records. Any other item
travels untouched.

=head2 refresh_summary

  my $summary = Developer::Dashboard::SystemMenu->refresh_summary(
      $summary, \@sources, \@records, \%config );

Rebuilds the summary item for one refresh cycle and returns it fresh: name,
bucket counts, the title those counts make, and the menu entries. Its existing
root name is preserved while it remains unique among refreshed collectors; a
collision receives a reserved unique name. Consumers must use the returned
summary item's C<name> for root lookups. The summary hash reference with its
menu array, and the source records array, are required in shape and die when
mistyped; indicator records and config are optional and likewise checked when
given. With the current config,
membership itself is re-projected, so a collector added, removed, toggled or
user-stopped lands on this cycle, a timer window pausing a member before its
run state derives. Without it, the standing entries keep their membership
and take their derived status, and their icon and label from the records
where a record names them. Records with no usable name are ignored.

=head2 items_for_platform

  my $items = Developer::Dashboard::SystemMenu->items_for_platform(
      config => \%config, indicators => \@states, platform => $platform );

Class method returning the menu items one platform should stand, as an array
reference. Config must be a hash reference, indicators an array reference of
states and platform a non-empty string. On macos the answer is the
collectors' own summary, the per-collector macmenu opt-in being the sole
route in, and an empty array when none opted in. On windows and ubuntu the
top-level indicators configuration governs: entries enabled for that
platform and present in the states become name and icon items, in
configuration order. No indicators configuration returns an empty array, and
so does any other platform - but only after the configuration has been
validated: on every non-macos platform, an unsupported one included, each
configured entry is checked first, its name, duplicates and every known
selector (C<macos>, C<windows> and C<ubuntu>, not only the platform asked
for), so a malformed selector dies even where the answer would have been
empty, and a windows or ubuntu call can die over another platform's selector.
The indicator states are checked only once the platform is known to be
windows or ubuntu. The validation is otherwise the platform's own.
On windows and ubuntu a malformed configuration or state dies naming it
rather than standing half a menu, but the two duplicates differ. A duplicate
configuration name is rejected outright. A duplicate state name is not
rejected at all: each state is still checked as it is read - entry shape, a
non-empty name, an icon that is a defined scalar - then the later state
replaces the earlier one under that name, so the last icon given is the one
shown. Macos is narrower: a mistyped collector, name, indicator hash or
C<macmenu> selector still dies, but a duplicate record name is skipped after
its first entry, and an opted-in collector with no configured or recorded
icon stands with an empty one.

=head1 PURPOSE

This module is the configuration and presentation boundary between the
Developer Dashboard indicator store and an operating-system menu adapter. It
keeps menu selection deterministic and testable without loading a native
framework during ordinary command startup.

=head1 WHY IT EXISTS

The Dashboard already records named indicators and their current display
icons. On macOS, the one supported system menu, the foreground web service
can show the collectors that opted in in the native menu bar item. That
opt-in is a move, not a copy, so the terminal prompt indicator path does not
stay unchanged: a collector with C<macmenu> true leaves the C<d2 ps1> line
and leaves the page status strip too, except a
user-stopped collector, which stays in the strip as it does without the
opt-in. Neither surface checks that a menu is actually running, so with no
menu standing the collector is still suppressed on both, apart from that
strip exception; on any other platform the opt-in changes nothing. Separating this configuration
projection from the native adapter keeps Linux tests able to validate
selection without pretending to display a desktop menu.

=head1 WHEN TO USE

Use C<items_for_platform> from C<Developer::Dashboard::SystemMenu::Runner>
after loading merged Dashboard configuration and current indicator records.
The supported system menu is macOS only at this time. The C<windows> and
C<ubuntu> selectors and their native helpers still ship in the code and the
runner still accepts those platform keys, so this module describes their
code shape below, but neither is a supported menu and no user guide should
tell a Windows or Ubuntu reader to configure one. The runner owns the native
menu's blocking event loop in a plain separate process, explicitly out of
the GoRoutine engine. The foreground
service must terminate that process and wait for it during shutdown. Ordinary commands
must not start a blocking menu loop.

=head1 HOW TO USE

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@indicator_states,
        platform   => 'macos',
    );

For C<macos>, the supported platform, the projection is the collectors' own
summary: the collectors that opted in through a true C<macmenu> key inside
their own
indicator hash, joined with their current states. The top-level indicators
array plays no part on macOS in either direction. The result is an empty
array when no collector opted in or every collector that opted in is
disabled, and otherwise exactly one summary item,
C<{ name =E<gt> $root_name, counts =E<gt> {...}, title =E<gt> $title, menu =E<gt>
[...] }>. The root name is C<D2> unless an opted-in collector already uses
C<D2>; in that case the root receives a reserved, unique name. Consumers
must use the returned summary item's C<name> for root lookups rather than
assuming a fixed spelling. The menu lists the opted-in collectors that are not disabled in
configuration order
with their name, icon, label and status. The counts bucket the listed
collectors
by the store's status words: C<ok> is good, C<error> is done, C<running> is
collecting, C<paused> is paused, and anything else, C<missing> included, is
not started. The
summary's title is not the four bucket symbols and carries no C<D2> text:
a face chosen by the bucket state leads it, and only the buckets whose
count is non-zero follow, in good, done, collecting, not started, paused
order,
each as its symbol with its count beside it, so a zero-count bucket does
not show at all. The face is the see-no-evil monkey where at least one
collector is done, otherwise the monkey where at least one is collecting,
otherwise the hear-no-evil monkey where at least one is not started,
otherwise the plain monkey face where at least one is good, and the
speak-no-evil monkey alone where all four counts are zero.
C<refresh_summary> recomputes such
a summary against the listed collectors' live source records - their own
status records' running flags and last completed exit codes. Handed no
configuration it keeps the summary's membership; handed the current
configuration, as the running menu worker hands it, membership itself is
rebuilt on the cycle, which is how the worker follows state and membership
changes between service starts. C<wire_items> translates projected items
into the native helper's wire form: a summary item becomes the root D2 item
carrying the face and non-zero bucket title above, with one live entry per
listed collector whose text is the status glyph, the icon and the real
label in full - the extended prompt's composition, not the default compact
C<d2 ps1> line's - beside that entry's click, hint and detail. On the
live menu the click runs that collector once where a persisted job
stands for it: the handler re-reads the job store and returns
before any run where no job stands (or the job under that name is
another collector's), so a listed collector that has never run and
that no loop has persisted a job for - a manual collector before
its first run is the plain case - does nothing when clicked, rather
than running from configuration. A scheduled loop persists its job
when it starts, and a run persists its own, so in ordinary
use the gap is the never-run collector, not the scheduled one. The hint rides the
entry as its tooltip, and Option-clicking opens the full detail
window while running nothing; no submenu stands on a collector
entry, because a submenu would swallow the click. That tooltip
and Option-click behaviour belongs to the collector entries
inside the root item's menu, which is where the helper shows a
tooltip and checks Option: the D2 menu-bar item itself carries
neither payload, and clicking it only lists the collectors.

The unsupported C<windows> and C<ubuntu> selectors still stand in the code,
and their shape is this: the method returns an ordered array reference
containing C<name> and C<icon> for each top-level configured indicator whose
selector for the requested platform is enabled and has a current state. A
missing or false selector disables that item. On those calls, invalid
configuration types and non-boolean values for any of the C<macos>,
C<windows> or C<ubuntu> selectors are errors, even when the requested
platform is another one; other platform names return an empty array
reference after that configuration validation. None of this makes a Windows
or Ubuntu menu supported.

Pass the already merged configuration, current indicator records from
C<Developer::Dashboard::IndicatorStore>, and the platform key. The
projection preserves configuration order: on macOS an opted-in collector is
listed even before it has a current state, reading as not started, while the
unsupported selectors list only enabled indicators that have one. To run the
native menu, pass the merged configuration and
indicator store to C<Developer::Dashboard::SystemMenu::Runner> and use
C<run_with> around the foreground service callback.

=head1 EXAMPLES

    {
        collectors => [
            { name => 'build', indicator => { macmenu => 1, icon => 'B' } },
        ],
        indicators => [
            { name => 'build', indicator => { macos => 1, windows => 1 } },
            { name => 'tests', indicator => { ubuntu => 1 } },
        ],
    }

Given current states C<{ name =E<gt> 'build', icon =E<gt> 'OK' }> and
C<{ name =E<gt> 'tests', icon =E<gt> 'FAIL' }>, a C<macos> call contains
exactly one item, the C<D2> summary, whose menu lists the C<build> collector
because that collector opted in through C<macmenu>. The top-level indicators
array plays no part in it: the C<macos> selector on the C<build> indicator
adds nothing, and without the collector opt-in the same call returns an empty
array, top-level entries and all. For the code shape only, the unsupported
C<windows> call contains the top-level C<build> entry and the unsupported
C<ubuntu> call contains C<tests>. This is configuration projection only; it
does not assert that any native menu is started or visible. The supported
native integration is macOS only; the Linux helper source that still ships
needs the Ayatana AppIndicator3 and GTK3 development packages to build, which
does not make an Ubuntu menu supported.

=head1 WHAT USES IT

Configuration tests use this module on Linux to verify platform selection and
validation without launching a graphical process. The foreground service's
SystemMenu runner uses the projection before starting the bundled native
adapter. The projection module itself has no native dependencies and can be
loaded by commands on every platform.

=cut
