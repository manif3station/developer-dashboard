package Developer::Dashboard::IsoTimestamp;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';
use Time::Local qw(timegm);

our @EXPORT_OK = qw(_iso8601_to_epoch);

# _iso8601_to_epoch($text, on_error => 'die'|'zero')
# Converts an ISO-8601 timestamp (bare 'Z' suffix or a numeric timezone
# offset) into UTC epoch seconds.
# Input: timestamp string (or undef); on_error => 'die' or 'zero'
#        (required, no default) naming what to do on unparseable input.
# Output: UTC epoch integer, or dies (on_error=>'die') / returns 0
#         (on_error=>'zero') when $text does not match the expected shape
#         or names no real moment: a shape-valid but out-of-range
#         field - a month of thirteen, a day the month has not got,
#         an absurd offset, a year Time::Local would read as another
#         century - is unparseable input under the same contract
#         (issue 573), never a croak out of a fail-closed caller and
#         never a moment the words did not name.
sub _iso8601_to_epoch {
    my ( $text, %args ) = @_;
    my $on_error = $args{on_error};
    die "_iso8601_to_epoch requires an explicit on_error => 'die'|'zero' parameter\n"
        if !defined $on_error;
    die "_iso8601_to_epoch: unrecognized on_error value '$on_error' - expected 'die' or 'zero'\n"
        if $on_error ne 'die' && $on_error ne 'zero';

    my ( $year, $month, $day, $hour, $minute, $second, $zone ) =
        defined $text
        ? $text =~ /\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(Z|[+-]\d{4}|[+-]\d{2}:\d{2})\z/
        : ();

    my $unsupported = sub {
        return 0 if $on_error eq 'zero';
        my $shown = defined $text ? $text : '(undef)';
        die "Unsupported ISO-8601 timestamp $shown\n";
    };
    return $unsupported->() if !defined $zone;
    # A year under a thousand is not the year it names to
    # Time::Local, which reads it from 1900 or 2000 (issue 573):
    # an expiry in the year 999 stood live into the twenty-ninth
    # century. No timestamp this product writes stands there.
    return $unsupported->() if $year < 1000;

    my $offset_seconds = 0;
    if ( $zone ne 'Z' ) {
        my ( $sign, $offset_hour, $offset_minute ) = $zone =~ /\A([+-])(\d{2}):?(\d{2})\z/;
        return $unsupported->() if $offset_hour > 23 || $offset_minute > 59;
        $offset_seconds = ( $offset_hour * 3600 ) + ( $offset_minute * 60 );
        $offset_seconds *= -1 if $sign eq '-';
    }

    # timegm croaks over every out-of-range field, the day a month
    # has not got included; that croak is unparseable input here,
    # judged by the caller's stated contract and no other.
    my $epoch = eval { timegm( $second, $minute, $hour, $day, $month - 1, $year ) };
    return $unsupported->() if !defined $epoch;
    return $epoch - $offset_seconds;
}

1;

__END__

=head1 NAME

Developer::Dashboard::IsoTimestamp - shared ISO-8601-to-epoch parser

=head1 SYNOPSIS

  use Developer::Dashboard::IsoTimestamp qw(_iso8601_to_epoch);
  my $epoch = _iso8601_to_epoch( '2026-09-16T00:00:00Z', on_error => 'die' );
  my $epoch = _iso8601_to_epoch( $maybe_bad, on_error => 'zero' );

=head1 DESCRIPTION

Provides C<_iso8601_to_epoch>, the single home for a timestamp-parsing
helper that used to be written out twice across
C<Developer::Dashboard::Collector> and C<Developer::Dashboard::SessionStore>
(DD-904) - the same "small helper reimplemented per file instead of
shared" pattern this project already fixed in
C<Developer::Dashboard::DirEntries> (DD-762),
C<Developer::Dashboard::TextUtils> (DD-891),
C<Developer::Dashboard::TimeUtils> (DD-894), and others.

It is internal and unstable. The accepted shape is exactly
C<YYYY-MM-DDTHH:MM:SS> followed by C<Z> or a numeric offset: a date alone,
fractional seconds, a missing zone or a space in place of the C<T> is
unparseable and takes the C<on_error> path.

=head1 PURPOSE

Give every module that needs to convert an ISO-8601 timestamp string into
UTC epoch seconds one canonical implementation to call, supporting the
union of both format surfaces this project's timestamps actually use
(bare C<Z> suffix and a numeric timezone offset), rather than each
maintaining its own private copy that can silently drift.

=head1 WHY IT EXISTS

C<Collector.pm> needed the full timezone grammar (C<Z>, compact and
colon-separated offsets) and dies on anything else, because a malformed
timestamp in its own self-generated collector log format indicates real
corruption that should be loud. C<SessionStore.pm> needed only the C<Z>
form and silently returned C<0> on anything else - not a bug, but DD-764's
deliberate, documented fail-closed session-expiry behavior: a missing, malformed or
out-of-range C<expires_at> - a month of thirteen, a day the month has
not got, an absurd offset, a year Time::Local would read as another
century (issue 573) - must be treated as already-expired, never as
"never expires". Every seat relying on that C<0> - C<SessionStore> has
four: the cookie-based expiry check, the session listing, the logout
fallback and the housekeeper's stale-session cleanup sweep - depends on
it exactly as written.

This is the same "explicit parameter, not a collapsed default" shape as
C<TimeUtils.pm>'s C<tz> parameter, applied to an error-handling contract
rather than an output format: C<on_error> is required with no default, so
every caller states which behavior it needs rather than inheriting
whichever caller's convention got extracted first.

=head1 WHEN TO USE

Any module in this codebase that needs to convert an ISO-8601 timestamp
string to epoch seconds should C<use> this module rather than writing a
private C<_iso8601_to_epoch>, choosing C<< on_error => 'die' >> when an
unparseable timestamp indicates a real defect worth failing loudly on, or
C<< on_error => 'zero' >> when the caller specifically wants a fail-closed
"treat as already expired / always in the past" default.

=head1 HOW TO USE

  use Developer::Dashboard::IsoTimestamp qw(_iso8601_to_epoch);
  my $epoch = _iso8601_to_epoch( $text, on_error => 'die' );   # dies on bad input
  my $epoch = _iso8601_to_epoch( $text, on_error => 'zero' );  # returns 0 on bad input

Calling without C<on_error>, or with any value other than
C<'die'>/C<'zero'>, dies naming C<on_error> rather than silently
defaulting - a caller must state which contract it needs.

=head1 WHAT USES IT

C<Developer::Dashboard::Collector> (C<< on_error => 'die' >>, via its
C<_entry_timestamp_epoch> instance-method wrapper);
C<Developer::Dashboard::SessionStore> (C<< on_error => 'zero' >>, at four
seats: its C<from_cookie> expiry check, its session listing, its logout
fallback and its housekeeping cleanup sweep), of which the DD-904
extraction migrated the C<from_cookie> check and the sweep.

=head1 EXAMPLES

  _iso8601_to_epoch( '2026-09-16T00:00:00Z', on_error => 'die' )        # 1789516800
  _iso8601_to_epoch( '2026-09-16T00:00:00+0100', on_error => 'die' )    # 1789513200
  _iso8601_to_epoch( 'garbage', on_error => 'zero' )                    # 0
  _iso8601_to_epoch( 'garbage', on_error => 'die' )                     # dies

=cut
