package Developer::Dashboard::PageRuntime::StreamHandle;

use strict;
use warnings;

our $VERSION = '6.59';

use Encode ();

# One flag-aware shape for text versus bytes, because no single
# text handle and no single byte handle answers both: flagged
# characters leave as UTF-8 bytes exactly once, an unflagged
# string is bytes its caller already holds - j() JSON, raw
# UTF-8, a binary spelling - and stands untouched. A text
# handle double-encoded the bytes and killed syswrite outright;
# a byte handle warned Wide character and spelled cafe a lone
# Latin-1 byte. Each printed part is judged alone, or joining
# first would upgrade the bytes beside the text.
sub _bytes {
    my ($value) = @_;
    return '' if !defined $value;
    # An overloaded object is its stringification, judged with
    # the flag that string carries: judged as a reference it
    # stood unflagged, and its Chinese died Wide character at
    # the byte handle, leaking this file's path.
    $value = "$value" if ref $value;
    return utf8::is_utf8($value) ? Encode::encode( 'UTF-8', $value ) : $value;
}

# TIEHANDLE(%args)
# Creates a tied handle over a real duped descriptor where one
# stands (fh, with fileno the standard descriptor it stands
# for), or forwarding to a callback where none does.
# Input: fh and fileno, or writer code reference.
# Output: tied handle object hash reference.
sub TIEHANDLE {
    my ( $class, %args ) = @_;
    return bless {
        writer => $args{writer},
        fh     => $args{fh},
        fileno => $args{fileno},
        closed => 0,
    }, $class;
}

# _emit($bytes)
# One write of already-spelled bytes: a single syswrite on the
# real descriptor, answering exactly what it took, or the
# callback whole. Output: bytes written, or undef.
sub _emit {
    my ( $self, $bytes ) = @_;
    return undef if $self->{closed};
    return 0 if !length $bytes;
    return syswrite( $self->{fh}, $bytes ) if $self->{fh};
    $self->{writer}->($bytes) if $self->{writer};
    return length $bytes;
}

# PRINT(@parts)
# The whole print contract: $, between the parts and $\ after
# them (say stands $\ at a newline for its call), each part
# flag-judged alone, written whole past a partial syswrite.
# Input: string parts from print. Output: true, or undef.
sub PRINT {
    my ( $self, @parts ) = @_;
    my $bytes = join( _bytes($,), map { _bytes($_) } @parts ) . _bytes($\);
    while ( length $bytes ) {
        my $written = $self->_emit($bytes);
        return undef if !defined $written;
        return 1 if !$written;
        substr( $bytes, 0, $written ) = '';
    }
    return 1;
}

# PRINTF($format, @parts)
# Formats output and forwards it, $\ after it as a real handle
# does. The sprintf stands under no warnings of its own: a
# warning from this file would leak its path into the page and
# answer a caller who asked for quiet with noise anyway.
# Input: sprintf format plus values. Output: true, or undef.
sub PRINTF {
    my ( $self, $format, @parts ) = @_;
    my $text = do { no warnings; sprintf( defined $format ? $format : '', @parts ) };
    return $self->PRINT($text);
}

# WRITE($buffer, $length, $offset)
# A plain syswrite caller, honest: one syswrite, claiming
# exactly the bytes the descriptor took - a nonblocking pipe
# past its buffer takes part, and claiming the whole buffer
# lost the rest in silence. Flagged text encoded once.
# Input: buffer, length, offset. Output: bytes written.
sub WRITE {
    my ( $self, $buffer, $length, $offset ) = @_;
    $buffer = '' if !defined $buffer;
    $buffer = "$buffer" if ref $buffer;
    my $chunk = substr( $buffer, $offset || 0,
        defined $length ? $length : length $buffer );
    $chunk = '' if !defined $chunk;
    return $self->_emit( _bytes($chunk) );
}

# OPEN(@args)
# Redirection whole, as Capture::Tiny inside CODE asks it: the
# new destination is opened, duped onto the standard descriptor
# this handle stands for (so subprocesses and the tie agree),
# and the tie writes there until the next open restores it.
# Input: open arguments. Output: true, or undef.
sub OPEN {
    my ( $self, @args ) = @_;
    my $new;
    my $ok = @args == 1 ? open( $new, $args[0] ) : open( $new, @args );
    return undef if !$ok;
    binmode $new, ':raw';
    if ( defined $self->{fileno} && defined fileno($new)
        && fileno($new) != $self->{fileno} && $^O ne 'MSWin32' )
    {
        require POSIX;
        POSIX::dup2( fileno($new), $self->{fileno} );
    }
    $self->{fh}     = $new;
    $self->{closed} = 0;
    return 1;
}

# BINMODE($layer)
# Bytes at the far side already, so raw, utf8 and the layer
# bookkeeping a capture does decide nothing and stand. A layer
# that would re-spell the bytes - :crlf, another encoding - is
# refused visibly, never swallowed while the wire stands
# spelled some other way than the caller asked.
sub BINMODE {
    my ( $self, $layer ) = @_;
    return 1 if !defined $layer || $layer eq '';
    return 1
      if $layer =~ /\A(?::?(?:raw|bytes|utf8|unix|perlio|pop|encoding\(UTF-8\)))+\z/i;
    return undef;
}

# FILENO(), TELL(), SEEK($pos,$whence), EOF()
# The standard descriptor itself, inheritable as it always was
# (a close-on-exec dup named here was closed at the exec), and
# probes that answer instead of dying for being asked.
sub FILENO { return $_[0]->{closed} ? undef : $_[0]->{fileno} }
sub TELL   { return $_[0]->{fh} ? tell( $_[0]->{fh} ) : -1 }
sub SEEK {
    my ( $self, $pos, $whence ) = @_;
    return $self->{fh} ? seek( $self->{fh}, $pos || 0, $whence || 0 ) : 0;
}
sub EOF { return 1 }

# CLOSE()
# A real close: the dup and the standard descriptor both go, so
# a daemon that closed its handles holds no stream open past
# the worker. Output: true value.
sub CLOSE {
    my ($self) = @_;
    $self->{closed} = 1;
    if ( $self->{fh} ) { close $self->{fh}; $self->{fh} = undef }
    if ( defined $self->{fileno} && $^O ne 'MSWin32' ) {
        require POSIX;
        POSIX::close( $self->{fileno} );
    }
    return 1;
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
browser incrementally.

=head1 METHODS

=head2 TIEHANDLE, PRINT, PRINTF, WRITE, OPEN, BINMODE, FILENO, TELL, SEEK, EOF, CLOSE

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
