package Developer::Dashboard::PageRuntime::StreamHandle;

use strict;
use warnings;

our $VERSION = '6.59';

use Encode qw(encode);
use Errno qw(EBADF EAGAIN EINTR EPIPE);

# Issue 626, middle shape: a streamed wire carries bytes, and
# only the print itself still knows which parts are characters.
# A flagged part is UTF-8 bytes exactly once - flagged cafe
# included, which a plain byte handle silently downgrades to one
# Latin-1 byte - and an unflagged part stands whole, raw UTF-8,
# an invalid byte and syswrite included. A blanket encoding
# layer cannot say that: it double-encodes the raw half and
# refuses syswrite. Each print part is judged alone, so flagged
# text beside raw bytes in one list spells both exact.
sub _wire_bytes {
    my ($part) = @_;
    return '' if !defined $part;
    my $text = "$part";
    return utf8::is_utf8($text) ? encode( 'UTF-8', $text ) : $text;
}

# TIEHANDLE(%args)
# Creates a tied handle that forwards printed chunks to a callback,
# or, given real and fd, one standing over a real descriptor: the
# saved Ajax child's own STDOUT or STDERR, duplicated. Print and
# printf are flag-aware; every other face - syswrite with its
# offset and refusals, binmode, open, close, seek, the read faces -
# is the real handle's own answer, never an invented one. A
# redirection or a close ends the original descriptor too, so a
# stream is never held open by a descriptor the code let go, and
# the duplicate is close-on-exec, so a daemon the code spawns
# holds no stream pipe through it.
# Input: writer code reference, or real handle plus its fd.
# Output: tied handle object hash reference.
sub TIEHANDLE {
    my ( $class, %args ) = @_;
    return bless {
        writer => $args{writer} ? $args{writer} : sub { },
        real   => $args{real},
        fd     => $args{fd},
        own    => $args{real} ? 1 : 0,
        closed => 0,
    }, $class;
}

# _ebadf($answer)
# The one closed-state seat (issue 626): every operation a real
# closed handle refuses with EBADF is refused here, writer-only
# and real alike, with that operation's own answer - undef for
# most, -1 for tell. The faces a real closed handle answers
# without touching $! - eof true, fileno undef, readline undef
# or an empty list - keep those answers at their own seats.
sub _ebadf {
    my ( $self, $answer ) = @_;
    $! = EBADF;
    return $answer;
}

# _deliver($bytes)
# The one writer seam (issue 626): the stream writer answers
# defined false when the client has gone, and every tied road -
# print, printf through _emit, and syswrite - must answer as a
# real broken pipe does, false with $! EPIPE, nothing claimed
# delivered. Undef and true stay success, so collectors and the
# noop writer are never turned into disconnects. An empty write
# succeeds as on a real pipe, whatever the writer answers: a
# collector appending nothing answers the empty string, which
# is defined false and no disconnect.
# Output: true when taken; undef with $! EPIPE on disconnect.
sub _deliver {
    my ( $self, $bytes ) = @_;
    my $answer = $self->{writer}->($bytes);
    return 1 if $bytes eq '' || !defined $answer || $answer;
    $! = EPIPE;
    return undef;
}

# _character_layer()
# True when the code put its own encoding layer on the real handle:
# that layer spells its own bytes, so parts go to it as they stand.
sub _character_layer {
    my ($self) = @_;
    return grep { /encoding|utf8/ } PerlIO::get_layers( $self->{real} );
}

# _emit(@parts)
# Writes print parts flag-aware to the wire or the callback.
# A closed handle delivers nothing and answers as a real one:
# false, with $! EBADF, writer-only and real alike.
# Output: true when the bytes were taken; undef with $! EBADF
# when already closed, undef with $! EPIPE when the writer
# reports the client gone.
# _warn_undef(@parts)
# An undef print part warns uninitialized once per part, as a
# real handle does (issue 626): assembling the bytes ourselves
# must not swallow that warning. Only the parts warn - an undef
# $, or $\ is silent on a real handle too - and only where the
# printing code has the category on. The character-layer road
# never comes here; its real print warns for itself.
sub _warn_undef {
    my (@parts) = @_;
    return if !warnings::enabled('uninitialized');
    for my $part (@parts) {
        warnings::warn( 'uninitialized',
            'Use of uninitialized value in print' )
          if !defined $part;
    }
    return;
}

sub _emit {
    my ( $self, @parts ) = @_;
    return $self->_ebadf(undef) if $self->{closed};
    if ( $self->{real} && $self->_character_layer ) {
        return print { $self->{real} } @parts;
    }
    _warn_undef(@parts);
    my $bytes = join( defined $, ? _wire_bytes($,) : '',
        map { _wire_bytes($_) } @parts );
    $bytes .= _wire_bytes($\) if defined $\;
    return $self->_deliver($bytes) if !$self->{real};
    # A layer the code asked for - :crlf above all - spells its
    # own bytes, and syswrite would walk straight past it. The
    # separators stand in the assembled bytes already (say's
    # newline rides $\, so it is there too), so they are put
    # away for this one real print: with the caller's $, and $\
    # still in force Perl appended $\ a second time, which is
    # build 1433's doubled -R612 on the Windows child, whose
    # bottom layer stands outside the syswrite whitelist. The
    # character road above keeps them, because there Perl is
    # the one applying them, exactly once.
    if ( grep { !/\A(?:unix|perlio|pending)\z/ } PerlIO::get_layers( $self->{real} ) ) {
        local $,;
        local $\;
        my $printed = print { $self->{real} } $bytes;
        return $printed;
    }
    # print is whole or false, never a partial success (issue
    # 626): one syswrite answered 1 for any defined count, so a
    # nonblocking pipe took 65536 of 4000000 bytes and the rest
    # vanished in silence. Loop until the bytes stand whole,
    # retry a signal interruption, and on EAGAIN or any other
    # error answer undef with $! as the write left it. syswrite
    # itself (WRITE) keeps the real partial count; the layered
    # and character roads above delegate to the real print.
    my $offset = 0;
    while ( $offset < length $bytes ) {
        my $written = syswrite( $self->{real}, $bytes,
            length($bytes) - $offset, $offset );
        if ( !defined $written ) {
            next if $! == EINTR;
            return undef;
        }
        if ( !$written ) {
            $! = EAGAIN;
            return undef;
        }
        $offset += $written;
    }
    return 1;
}

# PRINT(@parts)
# Forwards printed output chunks to the configured callback or wire.
# Input: string parts from print.
# Output: true value.
sub PRINT {
    my ( $self, @parts ) = @_;
    return $self->_emit(@parts);
}

# PRINTF($format, @parts)
# Formats output and forwards it to the configured callback or wire.
# sprintf has already judged its arguments together, so the one
# result is encoded by its own flag.
# Input: sprintf format plus values.
# Output: true value.
sub PRINTF {
    my ( $self, $format, @parts ) = @_;
    _warn_undef($format);
    # printf on a real handle ignores the separators (issue
    # 626): _emit is print's road and appends $\, so both are
    # put away here and no road - raw, crlf, encoding or
    # writer - can carry one printf never asked for.
    local $,;
    local $\;
    return $self->_emit( sprintf( defined $format ? $format : '', @parts ) );
}

# WRITE($buffer, $length, $offset)
# syswrite is the real handle's: its offset, a negative one
# included, its partial count on a nonblocking pipe, and its
# refusals for a negative length, an offset past the string or a
# wide character, all exactly as a real descriptor answers. A
# closed handle, writer-only or real, delivers nothing and
# answers undef with $! EBADF before any of that is judged.
sub WRITE {
    my ( $self, $buffer, $length, $offset ) = @_;
    return $self->_ebadf(undef) if $self->{closed};
    if ( !$self->{real} ) {
        die "Wide character in syswrite\n"
          if utf8::is_utf8($buffer) && $buffer =~ /[^\x00-\xff]/;
        my $bytes = utf8::is_utf8($buffer) ? encode( 'ISO-8859-1', $buffer ) : $buffer;
        die "Negative length\n" if $length < 0;
        $offset ||= 0;
        $offset += length $bytes if $offset < 0;
        my $chunk = substr( $bytes, $offset, $length );
        return undef if !defined $self->_deliver($chunk);
        return length $chunk;
    }
    return defined $offset
      ? syswrite( $self->{real}, $buffer, $length, $offset )
      : syswrite( $self->{real}, $buffer, $length );
}

# FILENO()
# The descriptor the code's handle names: the original standard
# descriptor while it stands, the new handle's after a redirection.
sub FILENO {
    my ($self) = @_;
    return undef if !$self->{real} || $self->{closed};
    return $self->{own} ? $self->{fd} : fileno( $self->{real} );
}

# BINMODE($layer)
# The real handle's own binmode, layer and all; a closed handle
# refuses with EBADF, writer-only included.
sub BINMODE {
    my ( $self, $layer ) = @_;
    return $self->_ebadf(undef) if $self->{closed};
    return 1 if !$self->{real};
    return defined $layer ? binmode( $self->{real}, $layer ) : binmode( $self->{real} );
}

# _let_go_original()
# Ends the original standard descriptor once the code redirects or
# closes it, so nothing holds the stream pipe in its name.
sub _let_go_original {
    my ($self) = @_;
    return if !$self->{own};
    $self->{own} = 0;
    require POSIX;
    POSIX::close( $self->{fd} ) if defined $self->{fd};
    return;
}

# OPEN(@args)
# A real open - file, append, dup, pipe list, scalar, encoding
# layer - answering what open answers, a pipe pid included. The
# handle stands over the new destination from there.
sub OPEN {
    my ( $self, @args ) = @_;
    return undef if !$self->{real};
    my $new;
    # open's own prototype eats a bare array as one scalar, the
    # count fault 612 pinned; the arguments go in by count.
    my $result =
        @args == 1 ? open $new, $args[0]
      : @args == 2 ? open $new, $args[0], $args[1]
      :              open $new, $args[0], @args[ 1 .. $#args ];
    return $result if !$result;
    $self->_let_go_original;
    close $self->{real} if !$self->{closed};
    $self->{real}   = $new;
    $self->{closed} = 0;
    return $result;
}

# CLOSE()
# Closes the real destination, a pipe child seeing end of file; a
# second close kills nothing, a reused descriptor included, and
# answers as the real handle would: false, with $! set to EBADF
# rather than whatever error stood before it. A writer-only handle
# has no descriptor, but its closed state is still tracked, so a
# repeat close answers the same way, never invented success.
# Input: none.
# Output: the real close result, or true for a writer-only first
# close; undef with $! EBADF when already closed.
sub CLOSE {
    my ($self) = @_;
    return $self->_ebadf(undef) if $self->{closed};
    $self->{closed} = 1;
    return 1 if !$self->{real};
    my $result = close $self->{real};
    $self->_let_go_original;
    return $result;
}

# SEEK, TELL, EOF, READ, READLINE, GETC
# The real handle's own answers, the read faces of a write handle
# included, never a death naming these internals. Closed, the
# whole surface answers as a real closed handle does, probed
# whole: seek, read, sysread and getc undef with EBADF and the
# caller's buffer untouched, tell -1 with EBADF, eof true, and
# readline undef or an empty list with $! left alone.
#
# A write-only real handle is never read through PerlIO itself
# (issue 626, t/1191 cell 328): probed on plain Perl, one
# buffered read, getc, readline or eof on a write-only handle
# poisons it - every later close answers EBADF, and standing
# tied into global destruction that became a death naming
# PRINT on an undefined value, the printed body lost with it.
# The answers are the real handle's own, probed: readline
# undef or an empty list, getc and read undef, all with $!
# EBADF and the buffer untouched, eof true. A handle the code
# redirected onto something readable delegates as before, and
# where the mode cannot be asked (no fcntl) so does everything.
sub _write_only {
    my ($self) = @_;
    return 0 if !$self->{real};
    require Fcntl;
    my $flags = eval { fcntl( $self->{real}, Fcntl::F_GETFL(), 0 ) };
    return defined $flags
      && ( $flags & Fcntl::O_ACCMODE() ) == Fcntl::O_WRONLY();
}
sub SEEK {
    no warnings;
    my ( $self, $pos, $whence ) = @_;
    return $self->_ebadf(undef) if $self->{closed};
    return $self->{real} ? seek( $self->{real}, $pos, $whence ) : undef;
}
sub TELL {
    no warnings;
    my ($self) = @_;
    return $self->_ebadf(-1) if $self->{closed};
    return $self->{real} ? tell( $self->{real} ) : -1;
}
sub EOF {
    no warnings;
    my ($self) = @_;
    return 1 if $self->{closed} || $self->_write_only;
    return $self->{real} ? eof( $self->{real} ) : 1;
}
sub READ {
    no warnings;
    my $self = shift;
    return $self->_ebadf(undef) if $self->{closed} || $self->_write_only;
    return 0 if !$self->{real};
    return read( $self->{real}, $_[0], $_[1], $_[2] || 0 );
}
sub READLINE {
    no warnings;
    my ($self) = @_;
    return wantarray ? () : undef if $self->{closed} || !$self->{real};
    if ( $self->_write_only ) {
        $! = EBADF;
        return wantarray ? () : undef;
    }
    return wantarray ? readline( $self->{real} ) : scalar readline( $self->{real} );
}
sub GETC {
    no warnings;
    my ($self) = @_;
    return $self->_ebadf(undef) if $self->{closed} || $self->_write_only;
    return $self->{real} ? getc( $self->{real} ) : undef;
}

1;

__END__

=head1 NAME

Developer::Dashboard::PageRuntime::StreamHandle - tied output handle for streamed bookmark runtime output

=head1 SYNOPSIS

  tie *STDOUT, 'Developer::Dashboard::PageRuntime::StreamHandle',
    writer => sub { my ($chunk) = @_; ... };

=head1 DESCRIPTION

This helper turns C<print> and C<printf> calls inside streamed bookmark CODE
execution into callback writes so the web server can forward output to the
browser incrementally. Given a real handle instead, it stands over the saved
Ajax child's own standard descriptor. Either way printing is flag-aware
(issue 626): a character part is UTF-8 bytes exactly once, a byte part stands
whole, each part judged alone; syswrite, binmode, open, close and the read
faces are the real handle's own answers.

=head1 METHODS

=head2 TIEHANDLE, PRINT, PRINTF, WRITE, FILENO, BINMODE, OPEN, CLOSE, SEEK, TELL, EOF, READ, READLINE, GETC

Implement the tied-handle contract used by streamed bookmark Ajax execution.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module is the small stream object used by page runtime and web streaming code. It presents one consistent write interface for incremental output so bookmark runtime code and server-side streaming can push chunks without depending on a specific PSGI responder implementation.

=head1 WHY IT EXISTS

It exists because streaming output is easier to test when the stream sink is a small object instead of a raw callback buried in transport code. That separation also keeps disconnect handling and chunk capture explicit.

=head1 WHEN TO USE

Use this file when changing streaming write semantics, buffering behavior, or tests around incremental page output and broken-pipe handling.

=head1 HOW TO USE

Construct it with the callback or sink expected by the caller, then pass it into the part of the runtime that wants to emit streaming content. Keep transport-neutral streaming behavior here rather than tying it to one web-server code path.

=head1 WHAT USES IT

It is used by page-runtime streaming helpers, by web response code that needs incremental output, and by coverage tests around streamed bookmark and Ajax behavior.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::PageRuntime::StreamHandle -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/07-core-units.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
