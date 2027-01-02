package Developer::Dashboard::PageRuntime;

use strict;
use warnings;

our $VERSION = '6.59';

use Capture::Tiny qw(capture);
use Encode qw(decode encode FB_CROAK FB_QUIET LEAVE_SRC);
use Developer::Dashboard::Codec qw(strip_transient_params);
use Developer::Dashboard::DataHelper qw(j je);
use Fcntl qw(:flock);
use File::Spec;
use File::Temp qw(tempfile);
use bytes ();
use IO::Select;
use IPC::Open3 qw(open3);
use POSIX qw(:sys_wait_h);
use Symbol qw(gensym);
use Time::HiRes ();
use Developer::Dashboard::PageRuntime::StreamHandle;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PerlEnv ();
use Developer::Dashboard::EnvLoader ();
use Developer::Dashboard::Platform qw(command_argv_for_path command_in_path is_windows);
use Developer::Dashboard::RuntimeManager ();
use Developer::Dashboard::Folder ();
use Template;
use Template::Config;
use Template::Document;
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);

# _captured_text($bytes)
# Decodes one captured CODE stream back to the text the page is.
# The capture itself stands exactly as master ran it - real
# handles, no tie (Ryan, 18 Dec 2026); the one change is this
# decode, or UTF-8 bytes joined to a character page stood
# mojibake. Bytes that are no
# UTF-8 beside valid text - a subprocess printing Chinese and
# one invalid byte - cost the valid half its spelling when the
# whole capture stood undecoded: mojibake on the join to a
# character page. Valid sequences decode exact and an invalid
# byte stands as the replacement character a UTF-8 page can
# honestly show, never the valid text dropped with it.
# Input: captured byte string. Output: text.
sub _captured_text {
    my ($bytes) = @_;
    return $bytes if !defined $bytes || utf8::is_utf8($bytes);
    # Issue 626: a flagged cafe printed to the real capture handle
    # is one lone byte, e9, and a replacement character loses the
    # letter the code printed. Valid UTF-8 decodes exact and a byte
    # that is no UTF-8 stands as its Latin-1 character, so cafe
    # alone is cafe and an invalid byte beside Chinese loses
    # neither half. The wire faces never come here: their raw bytes
    # stand whole.
    my $text = '';
    while ( length $bytes ) {
        $text .= decode( 'UTF-8', $bytes, FB_QUIET );
        last if !length $bytes;
        $text .= chr( ord( substr( $bytes, 0, 1, '' ) ) );
    }
    return $text;
}

# _warning_discipline()
# Issue 626: product-run code printing characters is not a fault,
# so Perl's own Wide character line - with the module path it
# leaked into pages - never rides the output. Only that line:
# a genuine user warning, and user text spelling the same words,
# stand exact. A handler the code installs itself is its own.
# The line is told from a user warning spelling its shape by the
# warning's own location, never by its opening words alone:
# Perl's line is exactly "Wide character in OP at FILE line N."
# (with the input-handle note Perl adds while a handle stands
# read), where FILE and N are the place the warning was raised,
# which is this handler's caller, and OP is one Perl operation
# name carrying no " at " of its own. A user warn naming its own
# function, or spelling "print at line 5", either ends without
# that exact location or puts its own words between the operation
# and the location Perl appends, so it stands. Named limit: a
# user warn forging Perl's exact format at its own actual
# location is indistinguishable from Perl's own line in a text
# handler, and is disciplined with it.
# Output: a $SIG{__WARN__} handler.
sub _warning_discipline {
    my $previous = $SIG{__WARN__};
    return sub {
        my ($message) = @_;
        if ( defined $message && $message =~ /\AWide character in / ) {
            my ( undef, $file, $line ) = caller(0);
            if (   defined $file
                && defined $line
                && $message =~ /\AWide character in ([A-Za-z][A-Za-z0-9_ ]*?) at \Q$file\E line $line(?:, <[^>\n]*> line [0-9]+)?\.\r?\n\z/
                && $1 !~ / at / )
            {
                return;
            }
        }
        return $previous->(@_) if $previous;
        print STDERR @_;
    };
}

# _decoded_source($code)
# Issue 626: valid UTF-8 handler source is characters, so a
# Chinese literal beside a Chinese parameter is one text, never
# the literal's bytes upgraded to mojibake in the concatenation.
# Source that is no valid UTF-8 stands as its bytes, unguessed.
# Input: code string. Output: code string.
sub _decoded_source {
    my ($code) = @_;
    return $code if !defined $code || utf8::is_utf8($code);
    my $decoded = eval { decode( 'UTF-8', $code, FB_CROAK | LEAVE_SRC ) };
    return defined $decoded ? $decoded : $code;
}

# _tie_saved_ajax_handles()
# Issue 626: the saved Ajax child prints flag-aware over its own
# real descriptors (StreamHandle, real mode). Duplicates are
# close-on-exec, so children the code spawns inherit the standard
# descriptors alone, exactly as before.
sub _tie_saved_ajax_handles {
    for my $pair ( [ \*STDOUT, 1 ], [ \*STDERR, 2 ] ) {
        open my $real, '>&', $pair->[0] or next;
        binmode $real;
        my $old = select $real;
        $| = 1;
        select $old;
        tie *{ $pair->[0] }, 'Developer::Dashboard::PageRuntime::StreamHandle',
          real => $real, fd => $pair->[1];
    }
    return 1;
}

my $SANDPIT_SEQ = 0;

# Injectable POSIX process-group primitive (same pattern as the Platform
# launcher subs) so tests can drive the setpgid failure path without needing a
# session-leader process on the test host.
our $SETPGID = sub { return POSIX::setpgid( 0, 0 ) };

# Saved-Ajax disconnect cleanup timings, in seconds. The grace window is the
# real elapsed time a signalled worker and its owned process group get to run
# their own SIGTERM handlers before the SIGKILL escalation; the poll interval is
# how often that wait re-checks. Both are package variables so tests can drive
# the escalation deterministically without sleeping for a whole window.
our $SAVED_AJAX_TERM_GRACE_SECONDS = 1;
our $SAVED_AJAX_TERM_POLL_SECONDS  = 0.02;

# new(%args)
# Constructs the older-style page runtime used by browser-rendered bookmarks.
# Input: optional path registry and folder alias data.
# Output: Developer::Dashboard::PageRuntime object.
sub new {
    my ( $class, %args ) = @_;
    return bless {
        files   => $args{files},
        paths   => $args{paths},
        aliases => $args{aliases} || {},
    }, $class;
}

# prepare_page(%args)
# Executes older CODE blocks, then applies Template Toolkit rendering.
# A true skip_code_blocks input renders without executing any CODE,
# for safe-method answers such as HEAD.
# Input: page document, source kind, and runtime context hash.
# Output: updated page document object.
sub prepare_page {
    my ( $self, %args ) = @_;
    $self = __PACKAGE__->new if !ref($self);
    my $page   = $args{page} || die 'Missing page';
    my $source = $args{source} || 'saved';
    my $runtime_context = $args{runtime_context} || {};
    # Issue 657: one transient strip list on every face. CODE
    # params() is the ordinary request exact, never a token,
    # mode, instruction or editor marker; the mode judgement
    # and routing have already read the whole request by here.
    if ( ref( $runtime_context->{params} ) eq 'HASH' ) {
        # Nav params are host STATE, not request: request
        # transient keys were deleted before the state merge,
        # so a stash mode/token stands; markers alone go.
        my %params = $args{params_are_state}
          ? do { my %p = %{ $runtime_context->{params} };
                 delete @p{qw(dd_render dd_play dd_autosave dd_autosave_token dd_ack_nonces dd_ordering)}; %p }
          : %{ strip_transient_params( $runtime_context->{params} ) };
        $runtime_context = { %{$runtime_context}, params => \%params };
    }

    # Issue 864, D1: with transient URLs off, CODE on a provider
    # or skill page does not execute at all - no output and no
    # side effects. Saved pages are the owner's own and always
    # execute; with the flag on, provider and skill CODE
    # executes again. The flag is the switch. Issue 863: a
    # safe-method render (a HEAD on a saved page) likewise
    # prepares the page with no CODE executed at all.
    my $runtime =
      ( $args{skip_code_blocks}
        || ( ( $source eq 'provider' || $source eq 'skill' ) && !$self->_transient_urls_allowed ) )
      ? { outputs => [], errors => [] }
      : $self->run_code_blocks(
        page            => $page,
        source          => $source,
        runtime_context => $runtime_context,
      );

    $page->{meta}{runtime_outputs} = $runtime->{outputs};
    $page->{meta}{runtime_errors}  = $runtime->{errors};
    $self->_render_templates(
        page            => $page,
        source          => $source,
        runtime_context => $runtime_context,
    );
    return $page;
}

# _transient_urls_allowed()
# Whether DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS stands on in
# this process, in the same spelling the Zipper context flag
# already accepts.
# Input: none.
# Output: boolean.
sub _transient_urls_allowed {
    my ($self) = @_;
    return defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
      && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i ? 1 : 0;
}

# run_code_blocks(%args)
# Executes CODE sections and returns captured stdout/stderr display chunks.
# Input: page document, source kind, and runtime context hash.
# Output: hash reference with outputs and errors arrays.
sub run_code_blocks {
    my ( $self, %args ) = @_;
    $self = __PACKAGE__->new if !ref($self);
    my $page   = $args{page} || die 'Missing page';
    my $codes  = $page->as_hash->{meta}{codes} || [];
    my $state  = $page->{state} || {};

    return { outputs => [], errors => [] } if ref($codes) ne 'ARRAY' || !@$codes;

    my @outputs;
    my @errors;
    my $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $args{runtime_context} || {},
    );

    eval {
        CODE:
        for my $block (@$codes) {
            next if ref($block) ne 'HASH';
            my $code = $block->{body} // '';
            next if $code eq '';

            my $result = eval {
                $self->_run_single_block(
                    code            => $code,
                    page            => $page,
                    sandpit         => $sandpit,
                    source          => $args{source} || '',
                    state           => $state,
                    runtime_context => $args{runtime_context} || {},
                );
            };

            if ($@) {
                my $error = "$@";
                if ( $error =~ /^__DD_HIDE__/ ) {
                    next CODE;
                }
                if ( $error =~ /^__DD_STOP__(?:\n(.*))?/s ) {
                    push @errors, $1 if defined $1 && $1 ne '';
                    last CODE;
                }
                push @errors, $error;
                last CODE;
            }

            if ( ref( $result->{merge} ) eq 'HASH' ) {
                $page->merge_state( $result->{merge} );
                $state = $page->{state};
            }

            for my $value ( @{ $result->{returns} } ) {
                if ( ref($value) eq 'HASH' ) {
                    $page->merge_state($value);
                    $state = $page->{state};
                }
                next if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
                push @outputs, $self->_runtime_value_text($value);
            }

            my $stdout = $result->{stdout};
            my $stderr = $result->{stderr};

            push @outputs, $stdout if $stdout ne '';
            push @errors, $stderr if $stderr ne '';
        }
        1;
    };

    $self->_destroy_sandpit($sandpit);

    return {
        outputs => \@outputs,
        errors  => \@errors,
    };
}

# _runtime_value_text($value)
# Serializes a returned runtime value for in-page output after CODE execution.
# Input: returned Perl scalar reference from a CODE block.
# Output: Perl-ish text string.
sub _runtime_value_text {
    my ( $self, $value ) = @_;
    return '' if !defined $value;
    return '' if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
    return _runtime_legacy_value($value);
}

# _render_templates(%args)
# Processes bookmark HTML sections through Template Toolkit.
# Input: page document and runtime context hash.
# Output: none; mutates page layout in place.

# Issue 864, D2 and PR 879 item (h), Gitar round 2 item
# (b): on an EVAL_PERL-off render, PERL and RAWPERL blocks
# are stripped from the body before the service sees it -
# a block the strip missed reaches the service and blanks
# the whole render. The strip is a scanner, not two
# regexes, because the bodies that blanked were structural:
# a PERL block whose code carries an END directive (the
# block closes early and the spilled code residue plus the
# real END would render as text or break the parse), a
# named TAGS preset declaring the delimiters in one word,
# and a repeated TAGS written in the delimiters the first
# TAGS made active.

my %_TT_TAG_PRESETS = (
    default   => [ '[%',  '%]' ],
    template  => [ '[%',  '%]' ],
    template1 => [ '[%',  '%]' ],
    template2 => [ '<!',  '!>' ],
    metatext  => [ '%%',  '%%' ],
    star      => [ '[*',  '*]' ],
    html      => [ '<!--', '-->' ],
    xml       => [ '<?',  '?>' ],
    asp       => [ '<%',  '%>' ],
    php       => [ '<?php', '?>' ],
);

sub _tt_directive_segments {
    my ( $template, $start, $end ) = @_;
    my ( $qs, $qe ) = ( quotemeta($start), quotemeta($end) );
    my @segments;
    my $pos = 0;
    while ( $template =~ /$qs\s*[-+~=]?\s*(.*?)\s*[-+~=]?\s*$qe/gs ) {
        my ( $whole, $inner ) = ( $&, $1 );
        my $begin = $-[0];
        push @segments, [ 'text', substr( $template, $pos, $begin - $pos ) ]
          if $begin > $pos;
        # The directive word is the whole first token
        # (HeyDeer round 2): a variable that merely shares
        # a directive prefix, perl_version beside PERL, is
        # not the directive.
        my ($word) = $inner =~ /\A\s*([A-Za-z_][A-Za-z0-9_]*)/;
        push @segments, [ 'dir', $whole, uc( $word || '' ), $inner ];
        $pos = $begin + length($whole);
    }
    push @segments, [ 'text', substr( $template, $pos ) ]
      if $pos < length($template);
    return @segments;
}

sub _tt_tags_declared_pair {
    my ($inner) = @_;
    return if !defined $inner;
    my $args = $inner;
    $args =~ s/\A\s*TAGS\s+//i;
    if ( $args =~ /\A(\S+)\s+(\S+)\s*\z/ ) {
        return ( $1, $2 );
    }
    if ( $args =~ /\A(\S+)\s*\z/ && $_TT_TAG_PRESETS{ lc $1 } ) {
        return @{ $_TT_TAG_PRESETS{ lc $1 } };
    }
    return;
}

# _strip_perl_blocks_no_eval($template)
#
# The walk is delimiter-state-aware (PR 879, CodeRabbit
# round item (c), folding into the Gitar round 2 item (b)
# strip): Template Toolkit lexes a body positionally, so a
# block written under delimiters that are not yet active
# at its position is literal text and is preserved whole;
# only blocks under the delimiters active at their
# position are stripped. A TAGS directive switches the
# active pair for the rest of the body, in its two
# argument form and its named preset form alike. After a
# block is stripped, a text run followed by an END that
# no open block directive is waiting for is the block's
# own spilled residue and its real close, so both go with
# it; an END a standing block directive (FOREACH, IF and
# their kin) is waiting for is never touched.
sub _strip_perl_blocks_no_eval {
    my ($template) = @_;
    return $template if !defined $template;

    # The opener set is the whole END-closed directive
    # family (Gitar on the machinery PR, via Ryan): a
    # family member missing from the set lets the spill
    # rule eat that block's own text and its END - TRY
    # and VIEW were the staged members.
    my %block_openers = map { $_ => 1 }
      qw(IF UNLESS FOREACH FOR WHILE BLOCK FILTER WRAPPER MACRO SWITCH TRY VIEW);
    my @pair  = ( '[%', '%]' );
    my @stack;
    my $out  = '';
    my $rest = $template;
    while ( length $rest ) {
        my @segments = _tt_directive_segments( $rest, @pair );
        my $switched = 0;
        my $consumed = scalar @segments;
        for ( my $idx = 0; $idx < @segments; $idx++ ) {
            my $segment = $segments[$idx];
            if ( $segment->[0] eq 'dir' && $segment->[2] eq 'TAGS' ) {
                $out .= $segment->[1];
                my @declared = _tt_tags_declared_pair( $segment->[3] );
                @pair = @declared if @declared;
                $consumed = $idx + 1;
                $switched = 1;
                last;
            }
            if ( $segment->[0] eq 'dir'
                && ( $segment->[2] eq 'PERL' || $segment->[2] eq 'RAWPERL' ) )
            {
                my $j = $idx + 1;
                $j++
                  while $j < @segments
                  && !( $segments[$j][0] eq 'dir' && $segments[$j][2] eq 'END' );
                $j++;    # the END that closes the block
                while ( !@stack
                    && $j + 1 < @segments
                    && $segments[$j][0] eq 'text'
                    && $segments[ $j + 1 ][0] eq 'dir'
                    && $segments[ $j + 1 ][2] eq 'END' )
                {
                    $j += 2;
                }
                $idx      = $j - 1;
                $consumed = $j;
                next;
            }
            if ( $segment->[0] eq 'dir' ) {
                if ( $block_openers{ $segment->[2] } ) {
                    push @stack, $segment->[2];
                }
                elsif ( $segment->[2] eq 'END' && @stack ) {
                    pop @stack;
                }
            }
            $out .= $segment->[1];
            $consumed = $idx + 1;
        }
        last if !$switched;
        $rest = join( '', map { $_->[1] } @segments[ $consumed .. $#segments ] );
    }
    return $out;
}

sub _render_templates {
    my ( $self, %args ) = @_;
    my $page = $args{page} || die 'Missing page';
    my $layout = $page->{layout} || {};
    my $state  = $page->{state}  || {};
    my $template = $layout->{body};
    # The default Template Toolkit opener is "[%". Scalar static HTML cannot
    # execute TT directives or resolve includes, so avoid building request
    # context and a template service when that opener is absent. References
    # remain on the old path so rendering errors stay visible.
    return if !defined $template;
    return if !ref($template) && ( $template eq '' || index( $template, '[%' ) < 0 );

    my $request_context = $page->{meta}{request_context} || {};
    my $current_page = $args{runtime_context}{current_page} || $request_context->{path} || '';
    my %template_runtime = (
        %{ $args{runtime_context} },
        current_page => $current_page,
    );
    my %template_env = (
        %ENV,
        current_page    => $current_page,
        runtime_context => \%template_runtime,
    );

    # Issue 864, D2: a provider page body is rendered with
    # EVAL_PERL off, and its PERL/RAWPERL blocks are removed
    # before rendering, so they never execute while ordinary
    # template rendering still works. Every other source keeps
    # EVAL_PERL exactly as before.
    # Gitar loop-back on PR 879, upheld by Ryan: the disable
    # extends to skill source under flag-off as well - with
    # transient URLs off, a skill page PERL or RAWPERL block
    # must not execute either. With the flag on, skill keeps
    # EVAL_PERL, matching the D1 switch for CODE.
    my $page_source = $args{source} || '';
    my $eval_perl = $page_source eq 'provider' ? 0
      : $page_source eq 'skill' && !$self->_transient_urls_allowed ? 0
      : 1;

    # Issue 864, PR 879 item (g): the template stash callbacks
    # (eval, func, method) are a second execution channel
    # beside PERL blocks. Gitar round 2 item (e): the gate is
    # the render's own EVAL_PERL boundary - callbacks live
    # exactly when EVAL_PERL is on for this render (saved
    # always, skill only with transient URLs on, provider
    # never, in either transient mode), because a provider
    # page's body Perl never executes in any mode and the
    # eval callback is body Perl through the template. Inert
    # callbacks return '', so a calling template renders
    # empty instead of executing or failing.
    my $callbacks_live = $eval_perl ? 1 : 0;

    my $system = $self->_system_context(%args);
    my @tt_roots = $self->_template_include_roots($page);
    my $tt = $self->_template_processor_for_roots( \@tt_roots, $eval_perl );
    return if !$tt;

    for my $field (qw(body)) {
        $template = $layout->{$field};
        if ( !$eval_perl && !ref($template) ) {
            $template = _strip_perl_blocks_no_eval($template);
        }
        my $rendered = '';
        my $page_data = $page->as_hash;
        my $template_document = !ref($template)
          ? $self->_template_document_for_source( $tt, \@tt_roots, $template, $eval_perl )
          : undef;
        my $template_input = $template_document || \$template;
        my $ok = $tt->process(
            $template_input,
            {
                app    => $page,
                parts  => $page,
                page   => $page_data,
                stash  => $state,
                id     => $page_data->{id},
                title  => $page_data->{title},
                description => $page_data->{description},
                mode   => $page_data->{mode},
                # Issue 687: meta.icon is the one disk truth;
                # as_hash carries no top-level icon, so the
                # consumer seam reads meta, shape unchanged.
                icon   => ( $page_data->{meta} || {} )->{icon},
                ENV    => \%template_env,
                SYSTEM => $system,
                env    => \%template_env,
                # DD-858: calls a sub as a plain FUNCTION - no implicit
                # invocant is prepended, unlike method() below. Use this for
                # a sub written to take its real arguments starting at
                # position 0; use method() for one written as an instance/
                # class method expecting the invocant first.
                func => $callbacks_live ? sub {
                    my ( $class, $method, @rest ) = @_;
                    return '' if !$class || !$method || !$class->can($method);
                    return UNIVERSAL::can( $class, $method )->(@rest);
                } : sub { return ''; },
                method => $callbacks_live ? sub {
                    my ( $class, $method, @rest ) = @_;
                    return '' if !$class || !$method || !$class->can($method);
                    return $class->$method(@rest);
                } : sub { return ''; },
                eval => $callbacks_live ? sub {
                    my ($code) = @_;
                    my $result = $self->_run_single_block(
                        code            => $code,
                        page            => $page,
                        source          => $args{source} || '',
                        state           => $state,
                        runtime_context => $args{runtime_context},
                    );
                    die $result->{stderr} if $result->{stderr} ne '';
                    return $result->{stdout};
                } : sub { return ''; },
                %$state,
            },
            \$rendered,
        );

        if ($ok) {
            $page->{layout}{$field} = $rendered;
            next;
        }

        $page->{layout}{$field} = '';
        push @{ $page->{meta}{runtime_errors} ||= [] }, '' . $tt->error;
    }
}

# _template_document_for_source($tt, $roots, $source)
# Reuses parsed and compiled TT scalar templates in a bounded worker-local LRU
# while requiring an active request scope, then creates a fresh
# Template::Document per render using cached code references. Exact source and
# ordered include-root keys keep edits and root changes distinct; request-local
# Template services still resolve INCLUDE files afresh.
# Input: configured Template service, ordered include roots, and scalar source.
# Output: fresh Template::Document, or undef to use normal Template processing.
sub _template_document_for_source {
    my ( $self, $tt, $roots, $source, $eval_perl ) = @_;
    return if ref($source);
    $eval_perl = 1 if !defined $eval_perl;
    my $scope = $self->{_template_processor_scope};
    return if ref($scope) ne 'HASH';
    my $source_bytes = bytes::length($source);

    my @roots = ref($roots) eq 'ARRAY' ? @$roots : ('.');
    my $root_key = join "\0", map {
        defined $_ && !ref($_) ? length($_) . ':' . $_ : '0:';
    } @roots;
    # Issue 864, D2: a tree compiled with EVAL_PERL on must never
    # be reused for a render that runs with it off, or the other
    # way round, so the flag is part of the cache key.
    $root_key .= "\0eval_perl=" . ( $eval_perl ? 1 : 0 );
    my $cache_entry_bytes = $source_bytes + bytes::length($root_key);
    my $cache = $self->{_template_parsed_tree_cache} ||= {
        sources => {},
        entries => 0,
        bytes   => 0,
        clock   => 0,
    };
    my $root_sources = $cache->{sources}{$root_key};
    my $entry = ref($root_sources) eq 'HASH' ? $root_sources->{$source} : undef;
    my $compiled;

    if ($entry) {
        $entry->{used} = ++$cache->{clock};
        $compiled = $entry->{compiled};
    }
    else {
        # Parse and compile before evicting so invalid user templates cannot
        # displace a successful worker-cache entry. One bounded source may be
        # transiently compiled before admission, but retained cache memory stays
        # bounded by source size and entry count.
        return if $source_bytes > 262_144 || $cache_entry_bytes > 262_144;
        my $parser = Template::Config->parser( { EVAL_PERL => $eval_perl ? 1 : 0, INCLUDE_PATH => \@roots } );
        return if !$parser;

        my $tree = $parser->parse(
            $source,
            { name => 'input text', time => time() },
        );
        return if ref($tree) ne 'HASH';
        my %compile_document = %{$tree};
        $compile_document{DEFBLOCKS} = { %{ $tree->{DEFBLOCKS} || {} } };
        $compile_document{METADATA} = {
            name    => 'input text',
            modtime => time(),
            %{ $tree->{METADATA} || {} },
        };
        my $compiled_document = Template::Document->new(\%compile_document);
        return if !$compiled_document;
        $compiled = {
            block    => $compiled_document->block,
            blocks   => $compiled_document->blocks,
            variables => $compiled_document->variables,
            metadata => $tree->{METADATA} || {},
        };

        my $cacheable = 1;
        while ( $cache->{entries} >= 16 || $cache->{bytes} + $cache_entry_bytes > 1_048_576 ) {
            my ( $oldest_root, $oldest_source, $oldest_used );
            for my $candidate_root ( keys %{ $cache->{sources} } ) {
                my $candidate_root_sources = $cache->{sources}{$candidate_root};
                for my $candidate_source ( keys %{$candidate_root_sources} ) {
                    my $candidate = $candidate_root_sources->{$candidate_source};
                    if ( !defined $oldest_used || $candidate->{used} < $oldest_used ) {
                        ( $oldest_root, $oldest_source, $oldest_used ) =
                          ( $candidate_root, $candidate_source, $candidate->{used} );
                    }
                }
            }
            if ( !defined $oldest_used ) {
                $cacheable = 0;
                last;
            }
            my $removed = delete $cache->{sources}{$oldest_root}{$oldest_source};
            delete $cache->{sources}{$oldest_root} if !keys %{ $cache->{sources}{$oldest_root} };
            $cache->{entries}--;
            $cache->{bytes} -= $removed->{bytes};
        }
        if ($cacheable) {
            $cache->{sources}{$root_key}{$source} = {
                compiled => $compiled,
                bytes    => $cache_entry_bytes,
                used     => ++$cache->{clock},
            };
            $cache->{entries}++;
            $cache->{bytes} += $cache_entry_bytes;
        }
    }

    return if ref($compiled) ne 'HASH' || ref($compiled->{block}) ne 'CODE';
    my %document = (
        BLOCK     => $compiled->{block},
        DEFBLOCKS => { %{ $compiled->{blocks} || {} } },
        VARIABLES => $compiled->{variables},
    );
    $document{METADATA} = {
        name    => 'input text',
        modtime => time(),
        %{ $compiled->{metadata} || {} },
    };
    my $compiled_document = Template::Document->new(\%document);
    return if !$compiled_document;
    return $compiled_document;
}

# _template_processor_for_roots($roots)
# Reuses a Template Toolkit service only within an explicit request scope while
# its ordered include roots and root-existence state remain unchanged; outside
# that scope each render receives a fresh service so file edits are visible.
# Input: array reference of allowed include directory paths.
# Output: Template Toolkit service object, or undef when initialization fails.
sub _template_processor_for_roots {
    my ( $self, $roots, $eval_perl ) = @_;
    $eval_perl = 1 if !defined $eval_perl;
    my @roots = ref($roots) eq 'ARRAY'
      ? grep { defined $_ && !ref($_) && length $_ } @$roots
      : ();
    @roots = ('.') if !@roots;
    my $cache_key = join "\0", map {
        length($_) . ':' . $_ . ':' . ( -d $_ ? 1 : 0 );
    } @roots;
    # Issue 864, D2: services are cached per EVAL_PERL setting as
    # well as per roots, so a provider render (off) never reuses
    # a saved render's service (on), or the reverse.
    $cache_key .= "\0eval_perl=" . ( $eval_perl ? 1 : 0 );
    my $scope = $self->{_template_processor_scope};
    my $cache = ref($scope) eq 'HASH' ? ( $scope->{processors} ||= {} ) : {};
    return $cache->{$cache_key} if $cache->{$cache_key};

    my $tt = Template->new(
        {
            EVAL_PERL    => $eval_perl ? 1 : 0,
            INCLUDE_PATH => \@roots,
        }
    );
    # TT3 returns undef when NONE of the INCLUDE_PATH directories exist at
    # construction time (unlike TT2 which deferred the check to process()).
    # Preserve that compatibility path and its fallback to the project root or '.'.
    if (!$tt) {
        @roots = grep { -d } @roots;
        $tt = Template->new(
            { EVAL_PERL => $eval_perl ? 1 : 0, INCLUDE_PATH => \@roots }
        ) if @roots;
        $tt ||= Template->new(
            { EVAL_PERL => $eval_perl ? 1 : 0, INCLUDE_PATH => ['.'] }
        );
        return if !$tt;
    }

    $cache->{$cache_key} = $tt if ref($scope) eq 'HASH';
    return $tt;
}

# _template_include_roots($page)
# Builds the allow-listed Template Toolkit include roots for one bookmark.
# Input: page document, optionally carrying the skill_path metadata stamped by
# SkillDispatcher.
# Output: ordered, de-duplicated directory paths for INCLUDE resolution.
sub _template_include_roots {
    my ( $self, $page ) = @_;
    my @roots;
    my %seen;
    my $add = sub {
        my ($root) = @_;
        return if !defined $root || $root eq '' || $seen{$root}++;
        push @roots, $root;
    };
    if ( $self->{paths} ) {
        my $skill_path = ref($page) && ref( $page->{meta} ) eq 'HASH' ? $page->{meta}{skill_path} : undef;
        $add->( File::Spec->catdir( $skill_path, 'dashboards' ) ) if defined $skill_path && $skill_path ne '';
        $add->($_) for $self->{paths}->dashboards_roots;
        # Runtime roots make the documented skills/<name>/dashboards/... form
        # resolvable without permitting arbitrary filesystem paths.
        if ( $self->{paths}->can('runtime_roots') ) {
            $add->($_) for $self->{paths}->runtime_roots;
        }
    }
    $add->('.') if !@roots;
    return @roots;
}

# _code_inc_roots($page)
# Builds the skill-local Perl library roots exposed to older CODE sections for
# one skill page.
# Input: optional page document carrying skill_layers or skill_path metadata.
# Output: ordered list of existing lib directory paths, page-owning skill first
# followed by inherited skill layers from leaf to home.
sub _code_inc_roots {
    my ( $self, $page ) = @_;
    return () if !ref($page) || ref( $page->{meta} ) ne 'HASH';
    my @layers = ref( $page->{meta}{skill_layers} ) eq 'ARRAY'
      ? @{ $page->{meta}{skill_layers} }
      : ();
    my @roots;
    my %seen;
    my $page_skill_path = $page->{meta}{skill_path};
    if ( defined $page_skill_path && $page_skill_path ne '' ) {
        my $page_lib = File::Spec->catdir( $page_skill_path, 'lib' );
        if ( -d $page_lib ) {
            $seen{$page_lib}++;
            push @roots, $page_lib;
        }
    }
    for my $layer ( reverse @layers ) {
        my $lib = File::Spec->catdir( $layer, 'lib' );
        next if !-d $lib || $seen{$lib}++;
        push @roots, $lib;
    }
    return @roots;
}

# _skill_env_overlay($skill_layers)
# Loads ordered skill env files without changing the web worker's environment.
# Input: array reference of skill roots in environment inheritance order.
# Output: hash reference of environment keys added or overridden by skill files.
sub _skill_env_overlay {
    my ( $self, $skill_layers ) = @_;
    return {} if ref($skill_layers) ne 'ARRAY' || !@$skill_layers;
    my $loaded = Developer::Dashboard::EnvLoader->load_skill_layers_into_hash(
        skill_layers => $skill_layers,
        base_env     => \%ENV,
    );
    return $loaded->{env} || {};
}

# _code_env_overlay($page)
# Loads the ordered skill environment for a d2 page without changing the
# web worker's process environment.
# Input: page document carrying skill_layers or skill_path metadata.
# Output: hash reference of environment keys added or overridden by skill env files.
sub _code_env_overlay {
    my ( $self, $page ) = @_;
    return {} if !ref($page) || ref( $page->{meta} ) ne 'HASH';

    my @layers = ref( $page->{meta}{skill_layers} ) eq 'ARRAY'
      ? @{ $page->{meta}{skill_layers} }
      : ();
    if ( !@layers && defined $page->{meta}{skill_path} && $page->{meta}{skill_path} ne '' ) {
        push @layers, $page->{meta}{skill_path};
    }
    return $self->_skill_env_overlay( \@layers );
}

# _system_context(%args)
# Builds the generic SYSTEM hash exposed to bookmark Template Toolkit rendering.
# Input: runtime context hash.
# Output: hash reference of generic runtime/system values.
sub _system_context {
    my ( $self, %args ) = @_;
    return {
        cwd    => $args{runtime_context}{cwd} || '.',
        source => $args{source} || '',
        params => $args{runtime_context}{params} || {},
    };
}

# _run_single_block(%args)
# Executes one CODE block inside the active older sandpit package.
# Input: Perl code string, mutable stash hash, runtime context hash, and optional sandpit hash.
# Output: hash reference with stdout, stderr, returns, and merged stash.
sub _run_single_block {
    my ( $self, %args ) = @_;

    # DD-597: the executed sandpit code may itself run system()/backticks,
    # which mutates the caller's global $? as a side effect; without this
    # guard that stays set in the caller's process after this sub returns.
    local $?;
    my $code            = $args{code} // '';
    my $state           = $args{state} || {};
    my $runtime         = $args{runtime_context} || {};
    my $sandpit         = $args{sandpit};
    my $destroy_sandpit = !$sandpit ? 1 : 0;

    Developer::Dashboard::Folder->configure(
        paths   => $self->{paths},
        aliases => $self->{aliases},
    );
    $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $runtime,
    ) if !$sandpit;

    my $package = $sandpit->{package} || die 'Missing sandpit package';
    my $wrapped_code = $self->_code_header($state) . _decoded_source($code);
    my @returns;
    my $skill_env = $self->_code_env_overlay( $args{page} );
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        allow_transient_urls => (
            defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
              && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i
        ) ? 1 : 0,
        page_id      => $args{page} && ref( $args{page} ) ? ( $args{page}->as_hash->{id} // '' ) : '',
        runtime_root => (
              $args{source}
           && $args{source} eq 'skill'
           && $args{page}
           && ref( $args{page} ) eq 'Developer::Dashboard::PageDocument'
           && ref( $args{page}->as_hash->{meta} ) eq 'HASH'
           && ( $args{page}->as_hash->{meta}{skill_path} || '' ) ne ''
        )
        ? ( $args{page}->as_hash->{meta}{skill_path} )
        : ( $self->{paths} ? $self->{paths}->runtime_root : '' ),
        skill_name => (
              $args{source}
           && $args{source} eq 'skill'
           && $args{page}
           && ref( $args{page} ) eq 'Developer::Dashboard::PageDocument'
           && ref( $args{page}->as_hash->{meta} ) eq 'HASH'
        ) ? ( $args{page}->as_hash->{meta}{skill_name} // '' ) : '',
        paths         => $self->{paths},
        source       => $args{source} || '',
    };
    my ( $stdout, $stderr, $exit_code ) = capture {
        local $SIG{__WARN__} = _warning_discipline();
        local %ENV = ( %ENV, %{$skill_env} );
        local @INC = ( $self->_code_inc_roots( $args{page} ), @INC );
        @returns = $package->__run_code($wrapped_code);
        return $?;
    };
    my @errors = $package->__errors();
    if (@errors) {
        my $error = join '', @errors;
        $self->_destroy_sandpit($sandpit) if $destroy_sandpit;
        die $error;
    }

    $self->_destroy_sandpit($sandpit) if $destroy_sandpit;

    return {
        stdout  => _captured_text($stdout),
        stderr  => _captured_text($stderr),
        returns => \@returns,
        merge   => $state,
    };
}

# stream_code_block(%args)
# Executes one CODE block and streams stdout/stderr chunks through callbacks.
# Input: Perl code string, mutable stash hash, runtime context hash, page/source metadata, and writer callbacks.
# Output: hash reference with streamed return values, merged stash, and trailing error text.
sub stream_code_block {
    my ( $self, %args ) = @_;
    my $code            = $args{code} // '';
    my $state           = $args{state} || {};
    my $runtime         = $args{runtime_context} || {};
    # Issue 657: streamed code bypasses prepare_page, so the
    # same strip stands at this boundary too.
    $runtime = { %{$runtime}, params => strip_transient_params( $runtime->{params} ) }
      if ref( $runtime->{params} ) eq 'HASH';
    my $sandpit         = $args{sandpit};
    my $destroy_sandpit = !$sandpit ? 1 : 0;
    my $stdout_writer   = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer   = $args{stderr_writer} || \&_noop_writer;

    Developer::Dashboard::Folder->configure(
        paths   => $self->{paths},
        aliases => $self->{aliases},
    );
    $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $runtime,
    ) if !$sandpit;

    my $package = $sandpit->{package} || die 'Missing sandpit package';
    my $wrapped_code = $self->_code_header($state) . _decoded_source($code);
    my @returns;
    my $skill_env = $self->_code_env_overlay( $args{page} );
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        allow_transient_urls => (
            defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
              && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i
        ) ? 1 : 0,
        page_id      => $args{page} && ref( $args{page} ) ? ( $args{page}->as_hash->{id} // '' ) : '',
        runtime_root => $self->{paths} ? $self->{paths}->runtime_root : '',
        paths        => $self->{paths},
        source       => $args{source} || '',
    };

    # Issue 656: an optional deadline, passed as an argument
    # and never a global, because this sub also runs page CODE,
    # which no ticket times. Idle is re-armed on any stdout or
    # stderr output and capped by the total ceiling. Windows
    # Perl has no usable alarm for this, so the limit stands
    # only where alarm exists; issue 546 refuses the token
    # transport in every mode besides.
    my $idle_ms  = $args{idle_timeout_ms};
    my $total_ms = $args{total_timeout_ms};
    my $timed    = !is_windows()
      && ( ( $idle_ms  || 0 ) > 0 || ( $total_ms || 0 ) > 0 );
    my $timed_out = 0;
    my $started   = Time::HiRes::time();
    my $arm       = sub {
        return if !$timed || $timed_out;
        my @limits;
        push @limits, $idle_ms / 1000 if ( $idle_ms || 0 ) > 0;
        push @limits, $total_ms / 1000 - ( Time::HiRes::time() - $started )
          if ( $total_ms || 0 ) > 0;
        my ($next) = sort { $a <=> $b } @limits;
        Time::HiRes::alarm( $next > 0.001 ? $next : 0.001 );
        return;
    };
    if ($timed) {
        my $note = sub {
            my ($writer) = @_;
            return sub {
                $arm->() if defined $_[0] && $_[0] ne '';
                return $writer->(@_);
            };
        };
        $stdout_writer = $note->($stdout_writer);
        $stderr_writer = $note->($stderr_writer);
    }
    tie *STDOUT, 'Developer::Dashboard::PageRuntime::StreamHandle', writer => $stdout_writer;
    tie *STDERR, 'Developer::Dashboard::PageRuntime::StreamHandle', writer => $stderr_writer;
    local $| = 1;
    my $old_stderr = select STDERR;
    $| = 1;
    select $old_stderr;
    my $run_death;
    {
        local $SIG{__WARN__} = _warning_discipline();
        local %ENV = ( %ENV, %{$skill_env} );
        local @INC = ( $self->_code_inc_roots( $args{page} ), @INC );
        local $SIG{ALRM} = $SIG{ALRM};
        if ($timed) {
            $SIG{ALRM} = sub {
                $timed_out = 1;

                # Re-arm short before dying: code that catches
                # the sentinel in its own eval and hangs again
                # meets it again, never a freed limit.
                Time::HiRes::alarm(0.1);
                die "__DD_AJAX_DEADLINE__\n";
            };
            $arm->();
        }
        # Issue 656: the re-armed alarm above can fire after
        # __run_code's own eval has caught the sentinel, when a
        # heavy unwind or a scheduler stall takes over 0.1
        # seconds, and then the raw sentinel would propagate
        # outside any eval and skip the unties below. This outer
        # eval catches that second firing; timed_out is already
        # set by the handler, and the alarm is cancelled
        # unconditionally before the handles are untied. Any
        # other death still propagates, after the unties.
        my $ran = eval {
            @returns = $package->__run_code($wrapped_code);
            1;
        };
        $run_death = $@ if !$ran;
        Time::HiRes::alarm(0) if $timed;
    }
    untie *STDOUT;
    untie *STDERR;
    die $run_death
      if defined $run_death
      && !( $timed_out && $run_death eq "__DD_AJAX_DEADLINE__\n" );

    my @errors = $package->__errors();
    my $error = $timed_out ? '' : join '', @errors;

    if ( !$timed_out && ref( $args{return_writer} ) eq 'CODE' ) {
        for my $value (@returns) {
            next if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
            my $text = $self->_runtime_value_text($value);
            $args{return_writer}->(
                utf8::is_utf8($text) ? encode( 'UTF-8', $text ) : $text );
        }
    }

    $self->_destroy_sandpit($sandpit) if $destroy_sandpit;

    return {
        returns   => \@returns,
        merge     => $state,
        error     => $error,
        timed_out => $timed_out ? 1 : 0,
    };
}

# stream_saved_ajax_file(%args)
# Executes one saved Ajax file as a real process and streams stdout/stderr chunks through callbacks.
# Input: saved file path, request params hash, optional singleton name, skill
#       layer roots, page/source metadata, and writer callbacks.
# Output: hash reference with exit_code and process status word.
sub stream_saved_ajax_file {
    my ( $self, %args ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-593, same shape as
    # DD-585/589/590/591/592). The direct waitpid($pid,0) fallback below reads
    # $? into $status when the worker exits cleanly, but without this guard
    # the raw $? from that reap stays set in the caller's process after this
    # sub returns. `local` restores the caller's $? on return regardless of
    # what runs inside.
    local $?;
    my $path          = $args{path} || die 'Missing saved ajax file path';
    # Issue 657: stripped before the environment is built, so
    # params(), QUERY_STRING, the params JSON and the spilled
    # file carriers are clean alike; routing keys stand.
    my $params        = strip_transient_params( $args{params} );
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;
    my $singleton     = $self->_normalize_saved_ajax_singleton( $params->{singleton} );
    warn "d2 saved ajax: singleton $singleton replacement starts "
      . "over a survivor the stop could not prove down\n"
      if $singleton ne '' && !$self->_kill_saved_ajax_singleton($singleton);
    my @command       = $self->_saved_ajax_command( path => $path );
    my %env           = $self->_saved_ajax_env(
        path      => $path,
        page      => $args{page} // '',
        type      => $args{type} || '',
        params    => $params,
        singleton => $singleton,
        skill_layers => $args{skill_layers},
    );
    my @temp_files = grep { defined $_ && $_ ne '' }
      @env{qw(DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE)};

    my $stdout = gensym;
    my $stderr = gensym;
    my $stdin  = gensym;
    my $pid = eval {
        local %ENV = ( %ENV, %env );
        open3( $stdin, $stdout, $stderr, $self->_saved_ajax_launch_command(@command) );
    };
    if ($@) {
        $self->_cleanup_saved_ajax_temp_files(@temp_files);
        die $@;
    }
    close $stdin;
    my $process_group = $self->_own_saved_ajax_process_group($pid);
    $self->_record_saved_ajax_spawn(
        pid           => $pid,
        process_group => $process_group,
        singleton     => $singleton,
    );

    # Issue 656, Ryan ruling 19 Dec 2026: the caller names an
    # idle limit and, for an ordinary handler, a total ceiling.
    # Any stdout or stderr chunk is liveness and resets the
    # idle; the total bounds a slow drip and a gone client.
    # Either limit stops the child through the existing
    # terminate road below, on both loops. No limits passed
    # keeps the standing behaviour for a direct caller.
    my $idle_ms  = $args{idle_timeout_ms};
    my $total_ms = $args{total_timeout_ms};
    my $started  = Time::HiRes::time();
    my $last_chunk = $started;
    if ( ( $idle_ms || 0 ) > 0 || ( $total_ms || 0 ) > 0 ) {
        my $note = sub {
            my ($writer) = @_;
            return sub {
                $last_chunk = Time::HiRes::time()
                  if defined $_[0] && $_[0] ne '';
                return $writer->(@_);
            };
        };
        $stdout_writer = $note->($stdout_writer);

        # Ryan ruling (option a): held stderr alone never resets
        # a singleton idle, only delivered stdout or the start.
        # Ordinary stderr is still liveness (its total bounds it).
        $stderr_writer = $note->($stderr_writer) if $singleton eq '';
    }
    my $deadline_expired = sub {
        my $now = Time::HiRes::time();
        return 1
          if ( $total_ms || 0 ) > 0 && $now - $started >= $total_ms / 1000;
        return 1
          if ( $idle_ms || 0 ) > 0 && $now - $last_chunk >= $idle_ms / 1000;
        return 0;
    };
    my $has_deadline = ( $idle_ms || 0 ) > 0 || ( $total_ms || 0 ) > 0;
    my $timed_out    = 0;
    my $select = is_windows() ? undef : IO::Select->new( $stdout, $stderr );
    my $stream_error = '';
    my $disconnected = 0;
    my $saved_status;
    my $terminated_status;
    my $terminated_by_streamer = 0;
    eval {
        if (is_windows()) {
            my $result = $self->_stream_saved_ajax_windows(
                pid           => $pid,
                path          => $path,
                stdout        => $stdout,
                stderr        => $stderr,
                stdout_writer    => $stdout_writer,
                stderr_writer    => $stderr_writer,
                deadline_expired => $has_deadline ? $deadline_expired : undef,
            );
            $stream_error = $result->{error} // '';
            $disconnected = $result->{disconnected} ? 1 : 0;
            $timed_out    = $result->{timed_out}    ? 1 : 0;
            $saved_status = $result->{saved_status};
            $terminated_status = $result->{terminated_status};
            $terminated_by_streamer = $result->{terminated} ? 1 : 0;
            1;
        }
        else {
            while (1) {
                if ( $has_deadline && $deadline_expired->() ) {
                    $timed_out = 1;
                    last;
                }
                my @ready = $select->can_read(0.25);
                if ( !@ready ) {

                    # A child that closed both pipes and hangs
                    # is still bounded: with a deadline the
                    # loop polls its exit instead of falling
                    # into the blocking waitpid below.
                    last if !$select->count && !$has_deadline;
                    my ( $child_exited, $status ) = $self->_saved_ajax_child_exited($pid);
                    if ($child_exited) {
                        $saved_status = $status;
                        my $continued = $self->_drain_saved_ajax_post_exit_handles(
                            path          => $path,
                            select        => $select,
                            stdout        => $stdout,
                            stdout_writer => $stdout_writer,
                            stderr_writer => $stderr_writer,
                            deadline_expired => $has_deadline ? $deadline_expired : undef,
                        );
                        if ( !$continued ) {
                            $disconnected = 1;
                            die "__DD_AJAX_STREAM_DISCONNECTED__\n";
                        }
                        last;
                    }
                    Time::HiRes::sleep(0.05) if !$select->count;
                    next;
                }
                for my $fh (@ready) {
                    my $continued = $self->_drain_saved_ajax_ready_handle(
                        fh            => $fh,
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                    );
                    if ( !$continued ) {
                        $disconnected = 1;
                        die "__DD_AJAX_STREAM_DISCONNECTED__\n";
                    }
                }
            }
            1;
        }
    } or do {
        $stream_error = $@;
    };

    $self->_close_saved_ajax_streams( $select, $stdout, $stderr );
    my $fatal_error = '';
    my $stop_failed = 0;
    if ( $disconnected || $timed_out ) {
        $stop_failed = 1
          if !$terminated_by_streamer
          && !$self->_terminate_saved_ajax_process( $pid, $process_group,
            \$terminated_status );
    }
    elsif ( $stream_error ne '' ) {
        $stop_failed = 1
          if !$terminated_by_streamer
          && !$self->_terminate_saved_ajax_process( $pid, $process_group,
            \$terminated_status );
        $fatal_error = $stream_error if !$self->_looks_like_stream_disconnect_error($stream_error);
    }
    my $status;
    if ( defined $saved_status ) {
        $status = $saved_status;
    }
    elsif ( defined $terminated_status ) {
        $status = $terminated_status;
    }
    elsif ($stop_failed) {

        # Issue 479: the stop verdict was false and no status
        # was collected, so a blocking waitpid would hang on
        # the survivor and a clean code would invent one.
        # The documented 255 unknown, the survivor already
        # named by the terminate itself.
        $status = 255 << 8;
    }
    else {
        waitpid( $pid, 0 );
        $status = $?;
    }
    $self->_cleanup_saved_ajax_temp_files(@temp_files);
    die $fatal_error if $fatal_error ne '';
    return {
        disconnected => $disconnected ? 1 : 0,
        timed_out    => $timed_out    ? 1 : 0,
        exit_code    => $status >> 8,
        status       => $status,
    };
}

# _saved_ajax_windows_pipe_available($peek, $fh)
# Reports how many bytes are waiting to be read on one Windows saved-Ajax
# pipe, without blocking. On Windows this uses PeekNamedPipe on the pipe's
# real Win32 HANDLE, which comes from Win32API::File::GetOsFHandle: that
# function takes the filehandle GLOB, never the fileno number — passing
# fileno returns undef even for STDOUT itself. On any other platform
# ($peek undef) it uses the builtin select, which works on pipes there; this
# path exists only so tests that mock is_windows can exercise the Windows
# drain on Linux, and it never touches IO::Select.
# Input: imported PeekNamedPipe function object (undef off Windows) and one
#        pipe handle.
# Output: bytes available (0 when none are waiting), or undef when the pipe
#         cannot be peeked at all — including after the child closed it, so
#         EOF is then found by sysread returning 0, exactly as on POSIX.
sub _saved_ajax_windows_pipe_available {
    my ( $self, $peek, $fh ) = @_;
    return undef if !defined $fh || !defined fileno($fh);
    if ( defined $peek ) {
        my $handle = Win32API::File::GetOsFHandle($fh);
        return undef if !defined $handle;
        $^E = 0;
        my $bytes_read  = pack 'L', 0;
        my $total_avail = pack 'L', 0;
        my $bytes_left  = pack 'L', 0;
        my $ok = $peek->Call( $handle, '', 0, $bytes_read, $total_avail, $bytes_left );
        return undef if !$ok;
        return unpack 'L', $total_avail;
    }
    my $fd = fileno($fh);
    return undef if !defined $fd;
    my $rin = '';
    vec( $rin, $fd, 1 ) = 1;
    my $n = select( $rin, undef, undef, 0 );
    return undef if !defined $n;
    return $n ? 1 : 0;
}

# _stream_saved_ajax_windows(%args)
# Streams Windows saved-Ajax pipes in the main thread with a PeekNamedPipe
# readiness loop, mirroring the POSIX IO::Select loop in
# stream_saved_ajax_file. No reader threads: on Windows Perl, creating and
# destroying a pair of reader threads per stream call races at teardown —
# join panics ("PANIC: underlying join failed"), COND_DESTROY (6), hangs,
# and a dying reader's interpreter cleanup closes process-wide handles it
# inherited (STDOUT/STDERR, and any other open handle). PeekNamedPipe on the
# open3 pipes' real Win32 HANDLEs gives the same readiness check select
# gives on POSIX, so the drain needs no threads at all and none of those
# failure modes can occur. The caller handles final file closure and
# preserves the shared result and cleanup contract.
# Input: worker pid, path, stdout/stderr handles, and corresponding writer callbacks.
# Output: hash with disconnected, error, saved status, terminated status, and whether
#         this helper terminated the worker after a disconnect or fatal stream event.
sub _stream_saved_ajax_windows {
    my ( $self, %args ) = @_;
    my $pid           = $args{pid} || die 'Missing saved ajax worker pid';
    my $path          = $args{path} || '';
    my $stdout        = $args{stdout} || die 'Missing saved ajax stdout handle';
    my $stderr        = $args{stderr} || die 'Missing saved ajax stderr handle';
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;

    # PeekNamedPipe lives in kernel32; GetOsFHandle in Win32API::File. Both
    # are Windows-only core modules, loaded lazily here and only on a real
    # Windows perl, so this file still compiles and runs on POSIX perls,
    # where this function never runs except under a mocked is_windows in
    # tests — there $peek stays undef and the readiness check falls back to
    # the builtin select (see _saved_ajax_windows_pipe_available).
    my $peek;
    if ( $^O eq 'MSWin32' ) {
        require Win32API::File;
        require Win32::API;
        $peek = Win32::API->new( 'kernel32', 'PeekNamedPipe', 'QPIPPP', 'I' );
        die 'Could not import PeekNamedPipe from kernel32'
          if !defined $peek;
    }

    # IO::Select is used here only as the handle set the shared drain
    # helpers expect, never for can_read: _drain_saved_ajax_ready_handle
    # and _drain_saved_ajax_post_exit_handles retire a handle from it at
    # EOF. can_read is never called, so the Windows select-on-pipes
    # limitation does not apply. Liveness is tracked separately in @live
    # (below), from fileno, so the loop never depends on remove() sticking.
    my $select = IO::Select->new( $stdout, $stderr );

    # Live pipe handles, retired by fileno after the drain closes one.
    # A closed handle can never become ready again; tracking it here means
    # a select object whose remove() does not stick can never leave a
    # closed handle in the loop to spin on.
    my @live = ( $stdout, $stderr );

    my ( $saved_status, $terminated_status, $disconnected, $terminated, $timed_out );
    my $deadline_expired =
      ref( $args{deadline_expired} ) eq 'CODE' ? $args{deadline_expired} : undef;
    my $stream_error = '';
    my $fatal_error;
    eval {
        STREAM: while (1) {
            if ( $deadline_expired && $deadline_expired->() ) {
                $timed_out = 1;
                last STREAM;
            }
            my ( @ready, @broken );
            for my $fh (@live) {
                my $avail = $self->_saved_ajax_windows_pipe_available( $peek, $fh );
                if ( !defined $avail ) {
                    push @broken, $fh;
                }
                elsif ( $avail > 0 ) {
                    push @ready, $fh;
                }
            }
            # Drain broken handles first: a sysread on one surfaces EOF as
            # a clean retire and a read failure as a reported error, exactly
            # as the POSIX loop does for a ready handle.
            for my $fh ( @broken, @ready ) {
                my $continued = eval {
                    $self->_drain_saved_ajax_ready_handle(
                        fh            => $fh,
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                    );
                };
                if ($@) {
                    # A writer exception is a stream error, not a fatal
                    # failure of this helper: report it, terminate the
                    # worker below, and return it in the result hash, as
                    # the threaded reader did before it.
                    $stream_error = $@;
                    last STREAM;
                }
                if ( !$continued ) {
                    $disconnected = 1;
                    last STREAM;
                }
            }
            # Retire handles the drain closed (EOF or read error): a closed
            # handle can never become ready again, and its fileno is undef
            # after close. Tracking liveness from fileno, instead of from
            # $select->count, means a select object whose remove() does
            # not stick can never leave a closed handle in the loop to spin
            # on without ever checking child exit or sleeping.
            @live = grep { defined fileno($_) } @live;
            if ( !@live ) {

                # Both pipes closed and the child hanging is
                # bounded too, as on POSIX: poll the exit
                # under the deadline, never a blocking wait.
                last STREAM if !$deadline_expired;
                my ( $child_exited, $status ) = $self->_saved_ajax_child_exited($pid);
                if ($child_exited) {
                    $saved_status = $status if !defined $saved_status;
                    last STREAM;
                }
                Time::HiRes::sleep(0.05);
                next STREAM;
            }
            next STREAM if @broken || @ready;
            my ( $child_exited, $status ) = $self->_saved_ajax_child_exited($pid);
            if ($child_exited) {
                $saved_status = $status if !defined $saved_status;
                my $continued = eval {
                    $self->_drain_saved_ajax_post_exit_handles(
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                        deadline_expired => $deadline_expired,
                        ready_handles => sub {
                            my (@handles) = @_;
                            return grep {
                                my $avail = $self->_saved_ajax_windows_pipe_available( $peek, $_ );
                                !defined $avail || $avail > 0;
                            } @handles;
                        },
                    );
                };
                if ($@) {
                    $stream_error = $@;
                    last STREAM;
                }
                $disconnected = 1 if !$continued;
                last STREAM;
            }
            Time::HiRes::sleep(0.05);
        }
        1;
    } or do {
        $fatal_error = $@;
    };
    if ( $disconnected || $timed_out || $stream_error ne '' ) {
        # Issue 479: terminated is the stop's own verdict,
        # never a constant - a false one leaves the caller
        # free to stop the survivor itself.
        $terminated =
          $self->_terminate_saved_ajax_process( $pid, undef,
            \$terminated_status ) ? 1 : 0;
    }
    if ( defined $fatal_error && !$terminated ) {
        # The stream died mid-flight: terminate the worker so its pipes
        # close instead of leaving a live child behind.
        my $stopped = eval {
            $self->_terminate_saved_ajax_process( $pid, undef,
                \$terminated_status ) ? 1 : 0;
        };
        $terminated = $stopped ? 1 : 0;
    }
    die $fatal_error if defined $fatal_error;

    return {
        disconnected      => $disconnected ? 1 : 0,
        timed_out         => $timed_out    ? 1 : 0,
        error             => $stream_error,
        saved_status      => $saved_status,
        terminated_status => $terminated_status,
        terminated        => $terminated ? 1 : 0,
    };
}

# _saved_ajax_launch_command(@command)
# Builds the argv used to launch one saved-Ajax worker, wrapping POSIX runs in
# the in-module process-group launcher so disconnect cleanup can signal every
# descendant, while Windows keeps its direct argv unchanged.
# Input: non-empty saved-Ajax command argv list.
# Output: launch-ready argv list for open3().
sub _saved_ajax_launch_command {
    my ( $self, @command ) = @_;
    die "Missing saved ajax command\n" if !@command;
    return @command if is_windows();
    return (
        $^X,
        '-MDeveloper::Dashboard::PageRuntime',
        '-e',
        'Developer::Dashboard::PageRuntime->_exec_saved_ajax_command(@ARGV)',
        @command,
    );
}

# _own_saved_ajax_process_group($pid)
# Records the POSIX process-group id established by the saved-Ajax launcher so
# cancellation can address descendants that the worker forks before exit.
# Input: direct saved-Ajax child process id integer.
# Output: positive POSIX process-group id, or zero on Windows.
sub _own_saved_ajax_process_group {
    my ( $self, $pid ) = @_;
    return 0 if is_windows();
    die "Missing saved ajax process id\n" if !$pid;
    return $pid;
}

# _saved_ajax_start_token($pid)
# Reads one process's start token: its creation epoch in
# whole seconds from the collector's portable source
# (Developer::Dashboard::CollectorRunner's
# _process_creation_epoch_posix - the process table read
# through its configurable root where the table exists,
# the start time ps reports where it does not), the token
# the stop paths validate a spawn record against, so a
# recycled pid never validates as the worker the record
# names, on every platform the product serves.
# Input: process id integer.
# Output: start token string, or undef when it cannot be read.
sub _saved_ajax_start_token {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /^\d+$/;
    require Developer::Dashboard::CollectorRunner;
    my $epoch =
      Developer::Dashboard::CollectorRunner->_process_creation_epoch_posix($pid);
    return defined $epoch ? int($epoch) : undef;
}

# _saved_ajax_start_ticks($pid)
# Reads one process's raw start ticks from the collector's
# portable source (Developer::Dashboard::CollectorRunner's
# _process_start_ticks_posix): the boot-time-independent
# half of the identity the spawn record carries beside the
# start token, so a stop whose boot time has shifted since
# the spawn still validates the record on the ticks both
# sides hold. Undef where the table read cannot supply
# them - the record then carries the token alone and
# validates on it, exactly as before.
# Input: process id integer.
# Output: start ticks integer, or undef when they cannot be read.
sub _saved_ajax_start_ticks {
    my ($pid) = @_;
    return undef if !defined $pid || $pid !~ /^\d+$/;
    require Developer::Dashboard::CollectorRunner;
    return Developer::Dashboard::CollectorRunner->_process_start_ticks_posix($pid);
}

# _record_saved_ajax_spawn(%args)
# Writes the spawn record for one saved-Ajax worker (issue
# 343): the record the stop paths read to terminate everything
# the serve spawned. One file per spawn in the runtime's
# ajax-spawns directory, named for the worker pid and holding
# the worker's pid, its process group, its start token, the
# raw start ticks beside the token where the table read
# supplied them, and the subreaper root - the worker itself,
# which the launcher
# made a subreaper for its subtree before the exec, so the
# record names the root the validated census walks from. The
# record is a POSIX shape: the launcher establishes the
# process group there, while the Windows spawn carries no
# group and its stop paths keep their existing reaches.
# Writing is best-effort beside the request itself - a record
# that cannot be written leaves the stop paths with their
# title and marker finders, exactly the coverage the product
# had before the record existed - and never fails the Ajax
# call the worker was spawned for. The start-token lookups
# run inside the same protection: a lookup can itself throw
# (the portable source's ps fallback captures a subprocess,
# which fails hard under descriptor exhaustion), and a throw
# escaping from here would kill the request after the spawn
# and before the streaming, leaving the worker to no one's
# cleanup (issue 343, CodeRabbit finding 4903789164). Each
# write also sweeps
# the directory for records whose worker is fully gone (no
# process under its pid and nothing standing in its group),
# so the store holds only spawns a stop could still reach.
# Input: hash with pid, process_group and singleton keys.
# Output: true value.
sub _record_saved_ajax_spawn {
    my ( $self, %args ) = @_;
    my $pid = $args{pid};
    return 1 if !defined $pid || $pid !~ /^\d+$/;
    my $paths = $self->{paths} or return 1;
    eval {
        # Issue 479: Windows records too - CreationDate UTC
        # ticks for the one pid, no process group, and the
        # stop rechecks the ticks before TERM and KILL with
        # no unchecked tree kill. No readable token is no
        # record, never a guessed one.
        my ( $token, $ticks );
        if ( is_windows() ) {
            require Developer::Dashboard::RuntimeManager;
            my $identity =
              Developer::Dashboard::RuntimeManager->_identity_token($pid);
            $ticks = $identity ? $identity->{ticks} : undef;
            $token = $ticks;
        }
        else {
            $token = _saved_ajax_start_token($pid);
            $ticks = _saved_ajax_start_ticks($pid);
        }
        return 1 if !defined $token || $token !~ /^\d+$/;
        require Developer::Dashboard::FileRegistry;
        my $files = $self->{files}
          || Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $dir = $files->ajax_spawn_records_dir;
        if ( !-d $dir ) {
            require File::Path;
            File::Path::make_path($dir);
        }
        $self->_sweep_saved_ajax_spawn_records($dir) if !is_windows();
        my $singleton = defined $args{singleton} ? $args{singleton} : '';
        $singleton =~ s/[\r\n]//g;
        my $record = join( "\n",
            "pid=$pid",
            ( is_windows() ? () : ( 'pgid=' . ( $args{process_group} || $pid ) ) ),
            "starttime=$token",
            ( defined $ticks ? ("startticks=$ticks") : () ),
            "root=$pid",
            "singleton=$singleton",
            'runtime=' . $paths->state_root,
            'home=' . $paths->home,
            'kind=ajax',
            '' );
        my $final = File::Spec->catfile( $dir, "$pid.record" );
        # Issue 384, third CodeRabbit round, finding
        # 4911214087, as ruled: records are keyed by pid plus
        # the worker's start ticks. A pid-only file whose
        # start token is not this worker's belongs to an
        # earlier generation of the pid - it can carry that
        # generation's retained pairs, and writing this
        # generation's record over it would discard them -
        # so this generation writes under its own key, and
        # the readers accept both key shapes.
        if ( defined $ticks && -f $final ) {
            my $owner_token;
            if ( open my $existing, '<', $final ) {
                while ( my $line = <$existing> ) {
                    chomp $line;
                    if ( $line =~ /\Astarttime=(\d+)\z/ ) {
                        $owner_token = $1 + 0;
                        last;
                    }
                }
                close $existing;
            }
            if ( defined $owner_token && "$owner_token" ne "$token" ) {
                $final = File::Spec->catfile( $dir, "$pid-$ticks.record" );
            }
        }
        my $tmp   = File::Spec->catfile( $dir, ".$pid.$$.tmp" );
        open my $fh, '>', $tmp or die "cannot write $tmp: $!";
        print {$fh} $record;
        close $fh or die "cannot close $tmp: $!";
        rename $tmp, $final or die "cannot rename $tmp to $final: $!";
        1;
    };
    return 1;
}

# _sweep_saved_ajax_spawn_records($dir)
# Drops the spawn records in one directory whose worker is
# fully gone: no process stands under the recorded pid (a
# pid recycled onto a new process fails the start-token
# check and is left for the stop paths' own validation to
# refuse) and nothing stands in the recorded process group.
# A record whose set could still be reached is never swept:
# a record carrying retained pairs (pair= lines an earlier
# stop's cash-out wrote into it) is the only link to a
# child that left the worker's group, so a record with a
# retained pair still standing under its own start token
# is left for the runtime manager's record cleanup, pairs
# and all (issue 384, CodeRabbit finding 4909683972).
# Input: records directory path.
# Output: true value.
sub _sweep_saved_ajax_spawn_records {
    my ( $self, $dir ) = @_;
    opendir my $dh, $dir or return 1;
    my @names = grep { /\A\d+(?:-\d+)?\.record\z/ } readdir $dh;
    closedir $dh;
    for my $name (@names) {
        my $path = File::Spec->catfile( $dir, $name );
        my $lock_path = "$path.lock";
        open my $lock_fh, '>>', $lock_path or do {
            warn "Dashboard ajax spawn record $path could not be opened for sweep locking: $!; record retained\n";
            next;
        };
        if ( !flock( $lock_fh, LOCK_EX | LOCK_NB ) ) {
            warn "Dashboard ajax spawn record $path could not be locked for sweep: $!; record retained\n";
            next;
        }
        open my $fh, '<', $path or next;
        my $content = do { local $/; <$fh> };
        close $fh;
        next if !defined $content;
        my %rec;
        my @pairs;
        for my $line ( split /\n/, $content ) {
            $rec{$1} = $2 if $line =~ /\A(pid|pgid|starttime|census_unjudged)=(.*)\z/;
            if ( $line =~ /\Apair=(\d+):(\d+)(?::(\d+))?\z/ ) {
                push @pairs,
                  [ $1 + 0, $2 + 0, defined $3 ? $3 + 0 : undef ];
            }
        }
        next if !defined $rec{pid} || $rec{pid} !~ /^\d+$/;
        next if defined $rec{census_unjudged} && $rec{census_unjudged} eq '1';
        next if defined _saved_ajax_start_token( $rec{pid} );
        my $pgid = defined $rec{pgid} && $rec{pgid} =~ /^\d+$/ ? $rec{pgid} : $rec{pid};
        next if kill 0, -$pgid;
        my $pair_standing = 0;
        for my $pair (@pairs) {
            # The pair's dual identity (finding 4911214097):
            # its raw start ticks where the pair carries
            # them - they never ride on the boot time, so a
            # boot time that shifted since the pair was
            # retained cannot read the descendant as gone -
            # and its boot-carried epoch otherwise.
            if ( defined $pair->[2] ) {
                my $ticks = _saved_ajax_start_ticks( $pair->[0] );
                if ( defined $ticks ) {
                    if ( $ticks == $pair->[2] ) {
                        $pair_standing = 1;
                        last;
                    }
                    next;
                }
            }
            my $token = _saved_ajax_start_token( $pair->[0] );
            if ( defined $token && $token == $pair->[1] ) {
                $pair_standing = 1;
                last;
            }
        }
        next if $pair_standing;
        # Issue 384, third CodeRabbit round, finding
        # 4911214110, as ruled: the sweep unlinks only the
        # record version it read. A census can publish new
        # retained pairs into the record by rename between
        # this read and the unlink; a version that no longer
        # matches what was read is left for the next sweep.
        open my $check, '<', $path or next;
        my $current = do { local $/; <$check> };
        close $check;
        next if !defined $current || $current ne $content;
        unlink $path;
    }
    return 1;
}

# _drain_saved_ajax_post_exit_handles(%args)
# Drains any remaining saved-Ajax stdout/stderr chunks after the child has
# already exited so Windows does not lose the final response body when
# IO::Select stops reporting the pipe handles as readable.
# Input: saved file path, select set, stdout fh, and writer callbacks.
# Output: true when all remaining handles were drained, otherwise false when a
# caller-visible writer disconnect stops the stream.
sub _drain_saved_ajax_post_exit_handles {
    my ( $self, %args ) = @_;
    my $select = $args{select} || die 'Missing select set';
    my @handles = grep { defined $_ && defined fileno($_) }
      ( $select->can('handles') ? $select->handles : () );

    # Issue 656, Hugo road 1: the leader is reaped, so only
    # bytes already in the pipes are its answer. A descendant
    # that inherited a pipe is unproven, takes no signal, and
    # must not pin the worker: drain ready handles only, give
    # up after a short quiet poll, and never past the caller's
    # deadline or a five second post-exit ceiling (a flooding
    # descendant resetting idle cannot extend it).
    my $deadline_expired =
      ref( $args{deadline_expired} ) eq 'CODE' ? $args{deadline_expired} : undef;
    my $ceiling = Time::HiRes::time() + 5;
    while (@handles) {
        last if Time::HiRes::time() >= $ceiling;
        last if $deadline_expired && $deadline_expired->();
        my @ready;
        if ( ref( $args{ready_handles} ) eq 'CODE' ) {
            @ready = $args{ready_handles}->(@handles);
            if ( !@ready ) {
                Time::HiRes::sleep(0.25);
                @ready = $args{ready_handles}->(@handles);
            }
        }
        else {
            my $rin = '';
            vec( $rin, fileno($_), 1 ) = 1 for @handles;
            my $found = select( my $rout = $rin, undef, undef, 0.25 );
            @ready = $found && $found > 0
              ? grep { vec( $rout, fileno($_), 1 ) } @handles
              : ();
        }
        last if !@ready;
        for my $fh (@ready) {
            next if !defined fileno($fh);
            my $continued = $self->_drain_saved_ajax_ready_handle(%args, fh => $fh);
            return 0 if !$continued;
        }
        @handles = grep { defined fileno($_) } @handles;
    }
    return 1;
}

# _saved_ajax_child_exited($pid)
# Detects whether one saved-Ajax worker process has already exited during an
# idle stream poll so Windows pipe EOF quirks do not stall the parent stream
# loop forever after the child is gone.
# Input: child process id integer.
# Output: list of boolean child-exited flag and optional wait status word.
sub _saved_ajax_child_exited {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-593, same shape as
    # DD-585/589/590/591/592). waitpid(WNOHANG) below reads $? into the
    # returned status word, but without this guard the raw $? from that reap
    # stays set in the caller's process after this sub returns. `local`
    # restores the caller's $? on return regardless of what runs inside.
    local $?;
    return ( 1, 0 ) if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    if ( is_windows() ) {
        # process_exited is the non-reaping completion check, and it stays
        # the gate: nothing is collected for a worker whose exit it has not
        # confirmed. The saved ajax worker is an open3 child, so it sits in
        # Perl's own child table, and a waitpid is the collection that
        # releases that table's handle and yields the worker's real wait
        # status - the same collection the POSIX branch below performs.
        # The reap runs only after the confirmation, and non-blocking, so
        # the poll loops around this sub keep their shape. Issue 479,
        # hostile eight: collection then follows the table that holds
        # the child, never the bare number. The child table reaps its
        # own and yields the real status; a child table answer of zero
        # means our child still stands there whatever the native check
        # read, so the poll simply goes round again; wait_process is
        # asked only about a spawn-registry entry, whose kept handle
        # holds that process object until the wait - asked about any
        # other number it would wait on, and close the job of, a
        # process nobody proved ours. A number in neither table whose
        # exit was confirmed is a worker reaped by another waiter or a
        # stranger: either way no own child stands, the poll must not
        # hang on it, and its status is the documented 255 unknown,
        # never a fabricated clean exit. What this cannot close: a
        # live number is still read not-exited on the native check
        # alone, because the only child table query Perl offers is a
        # waitpid, and a waitpid before the exit confirmation is the
        # collection t/1030 forbids; no signal rides on that answer,
        # the gated seam re-proves the child in its table first.
        require Developer::Dashboard::GoRoutine;
        return ( 0, undef )
          if !Developer::Dashboard::GoRoutine::process_exited($pid);
        my $waited = waitpid( $pid, WNOHANG );
        return ( 1, $? ) if $waited == $pid;
        return ( 0, undef ) if $waited == 0;
        return ( 1, 255 << 8 )
          if !Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        my $code = Developer::Dashboard::GoRoutine::wait_process($pid);
        return ( 1, $code << 8 );
    }
    my $waited = waitpid( $pid, WNOHANG );
    return $waited == $pid ? ( 1, $? ) : ( 0, undef );
}

# _noop_writer(@parts)
# Accepts streamed output chunks when the caller does not need them.
# A stream writer's return value is its "keep streaming" answer: a defined
# false value tells the saved-Ajax streamer the client has gone, and the
# streamer then terminates the worker. The default writer therefore answers
# true. It used to return an empty string, so a caller that left the writers
# defaulted had its worker terminated at the first chunk of output.
# Input: zero or more ignored chunk parts.
# Output: true value.
sub _noop_writer { return 1 }

# _drain_saved_ajax_ready_handle(%args)
# Reads one ready saved-Ajax process pipe handle and forwards the chunk or error to the right writer.
# Input: ready fh, active select set, stdout fh, saved file path, and writer callbacks.
# Output: true value when streaming should continue, otherwise false when the client disconnected.
sub _drain_saved_ajax_ready_handle {
    my ( $self, %args ) = @_;
    my $fh            = $args{fh}            || die 'Missing ready handle';
    my $path          = $args{path}          || '';
    my $select        = $args{select}        || die 'Missing select set';
    my $stdout        = $args{stdout}        || die 'Missing stdout handle';
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;
    my $chunk = '';
    my $bytes = $self->_stream_sysread( $fh, \$chunk );
    if ( !defined $bytes ) {
        return 1 if $!{EINTR};
        $stderr_writer->("Unable to read ajax stream for $path: $!\n");
        $select->remove($fh);
        close $fh;
        return 1;
    }
    if ( $bytes == 0 ) {
        $select->remove($fh);
        close $fh;
        return 1;
    }
    my $ready_fileno  = fileno($fh);
    my $stdout_fileno = fileno($stdout);
    if ( defined $stdout_fileno && $ready_fileno == $stdout_fileno ) {
        my $continued = $stdout_writer->($chunk);
        return defined $continued ? $continued : 1;
    }
    my $continued = $stderr_writer->($chunk);
    return defined $continued ? $continued : 1;
}

# _close_saved_ajax_streams($select, @handles)
# Closes the saved-Ajax select set and any remaining pipe handles after streaming stops.
# Input: IO::Select object plus zero or more pipe handles.
# Output: true value.
sub _close_saved_ajax_streams {
    my ( $self, $select, @handles ) = @_;
    if ( $select && eval { $select->can('handles') } ) {
        for my $fh ( $select->handles ) {
            next if !defined fileno($fh);
            $select->remove($fh);
            close $fh;
        }
    }
    for my $fh (@handles) {
        next if !defined $fh;
        next if !defined fileno($fh);
        close $fh;
    }
    return 1;
}

# _saved_ajax_own_child_state($pid, $status_ref)
# Issue 479, hostile reads seven and eight: the only proof
# a bare pid is this process's worker is that it is still
# this process's unreaped child, and there are exactly two
# places such a child can be held - the same two proofs
# CommandRunner's _own_unreaped_child judges, kept in this
# tri-state shape here because this caller also needs the
# reaped child's real status and must tell gone from
# not-own, which that boolean cannot hand back. One: a
# GoRoutine spawn-registry entry on Windows, whose kept
# handle pins the number, judged standing or gone by the
# native completion check. Two: Perl's own child table,
# where the saved-Ajax worker actually sits - it is an
# open3 child, never a registry entry - and where a
# non-blocking waitpid answers zero for exactly that
# unreaped standing child and nothing else, on Windows as
# on POSIX. Hostile eight found the Windows branch asking
# process_exited alone, which answers completion for any
# number at all, so a live stranger read as this process's
# running worker and took the terminate. Completion is
# now only ever asked about a child one of the two tables
# already proved own. A child table child that has exited
# is reaped by the check itself and its real status handed
# back; a reaped, recycled or foreign number is in neither
# table and can never pass, and this process is never its
# own worker. Named limit, shared with the registry
# itself: the native spawn closes its handle and the
# registry reopens the bare pid, so a number reissued
# inside that window, or an open that failed and left the
# entry unpinned, pins nobody - a native change to close,
# and no saved-Ajax worker travels that road.
# Input: worker pid and an optional status scalar reference.
# Output: 'running', 'gone' or 'not-own'.
sub _saved_ajax_own_child_state {
    my ( $self, $pid, $status_ref ) = @_;
    local $?;
    return 'not-own'
      if !defined $pid || $pid !~ /^\d+$/ || $pid < 1 || $pid == $$;
    if ( is_windows() ) {
        require Developer::Dashboard::GoRoutine;
        return Developer::Dashboard::GoRoutine::process_exited($pid)
          ? 'gone' : 'running'
          if Developer::Dashboard::GoRoutine::is_spawn_child($pid);
    }
    my $waited = waitpid( $pid, WNOHANG );
    return 'running' if $waited == 0;
    if ( $waited == $pid ) {
        ${$status_ref} = $? if ref($status_ref) eq 'SCALAR';
        return 'gone';
    }
    return 'not-own';
}

# _saved_ajax_census_rows()
# Issue 479: the process table the group census walks,
# with parent, group, state and start identity per row:
# the runtime manager's procfs listing where procfs reads
# (raw ticks beside the epoch), else the ps table (macOS),
# its start time read and parsed exactly as the
# collector's portable start token reads one pid's, so a
# census row and a later token compare like for like.
# Input: none.
# Output: array reference of rows, or undef where no table
# could be listed - never an empty listing passed off as
# nobody standing.
sub _saved_ajax_census_rows {
    my ($self) = @_;
    local $?;
    my $rows =
      eval { Developer::Dashboard::RuntimeManager->_proc_tree_rows };
    return $rows if $rows && @{$rows};
    my ( $table, undef, $exit_code ) = capture {
        local $ENV{TZ} = 'UTC';
        system 'ps', '-eo', 'pid=,ppid=,pgid=,stat=,lstart=';
        return $? >> 8;
    };
    return undef if ( defined $exit_code && $exit_code != 0 ) || !$table;
    my @rows;
    for my $line ( split /\n/, $table ) {
        next
          if $line !~
          /\A\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(.*\S)\s*\z/;
        my ( $pid, $ppid, $pgid, $state, $lstart ) =
          ( $1, $2, $3, $4, $5 );
        $lstart =~ s/\s+/ /g;
        my $piece = eval {
            require Time::Piece;
            Time::Piece->strptime( $lstart, '%a %b %d %H:%M:%S %Y' );
        };
        push @rows, {
            pid     => $pid + 0,
            ppid    => $ppid + 0,
            pgid    => $pgid + 0,
            state   => substr( $state, 0, 1 ),
            started => $piece ? $piece->epoch : undef,
            ticks   => undef,
        };
    }
    return @rows ? \@rows : undef;
}

# _saved_ajax_census_family($pid, $group, $rows)
# Issue 479: proves which processes a group cleanup may
# signal, from one census taken while the leader is still
# this process's unreaped child. Descent is the proof,
# never the group number and never age: the leader row
# must stand in the group the caller named, and the proven
# set is its transitive descendants carrying a start
# identity (a descendant that left the group is still the
# worker's own; a stranger standing in the group is not,
# however young). Zombies are already dead and stand in
# neither set.
# Input: leader pid, named process group and census rows.
# Output: proven and unproven-standing proof array
# references, or an empty list where the leader row is
# missing or leads no such group.
sub _saved_ajax_census_family {
    my ( $self, $pid, $group, $rows ) = @_;
    my %by_pid = map { $_->{pid} => $_ } @{$rows};
    my $leader = $by_pid{$pid};
    return () if !$leader || $leader->{pgid} != $group;
    my %children;
    push @{ $children{ $_->{ppid} } }, $_ for @{$rows};
    my %descendant;
    my @queue = @{ $children{$pid} || [] };
    while ( my $row = shift @queue ) {
        next if $descendant{ $row->{pid} }++;
        push @queue, @{ $children{ $row->{pid} } || [] };
    }
    my ( @proven, @unproven );
    for my $row ( @{$rows} ) {
        next if $row->{pid} == $pid || $row->{state} eq 'Z';
        my $proof = {
            pid     => $row->{pid},
            ticks   => $row->{ticks},
            started => $row->{started},
        };
        if ( $descendant{ $row->{pid} } ) {
            push @{ defined $row->{ticks} || defined $row->{started}
                  ? \@proven : \@unproven }, $proof;
        }
        elsif ( $row->{pgid} == $group ) {
            push @unproven, $proof;
        }
    }
    return ( \@proven, \@unproven );
}

# _saved_ajax_process_state($pid)
# Reads one process's state letter, so a zombie - dead,
# awaiting its parent's reap - never reads as standing
# through a signal it cannot take.
# Input: process id integer.
# Output: state letter, or undef where it cannot be read.
sub _saved_ajax_process_state {
    my ( $self, $pid ) = @_;
    local $?;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = do { local $/; <$fh> };
        close $fh;
        my $rp = defined $stat ? rindex( $stat, ')' ) : -1;
        return substr( $stat, $rp + 2, 1 ) if $rp >= 0;
    }
    my ( $state, undef, $exit_code ) = capture {
        system 'ps', '-o', 'stat=', '-p', $pid;
        return $? >> 8;
    };
    return undef if ( defined $exit_code && $exit_code != 0 ) || !$state;
    $state =~ s/\A\s+//;
    return $state eq '' ? undef : substr( $state, 0, 1 );
}

# _saved_ajax_member_state($proof)
# Issue 479: whether one census-proven member still stands
# under the identity the census captured. The raw ticks
# decide where both sides carry them, the start epoch
# otherwise; a number now held by another generation is
# the member gone, and a standing number whose identity
# stops reading is unproven - never signalled, and never
# counted as success either.
# Input: proof hash with pid, ticks and started keys.
# Output: 'standing', 'gone' or 'unproven'.
sub _saved_ajax_member_state {
    my ( $self, $proof ) = @_;
    my $pid = $proof->{pid};
    if ( !kill 0, $pid ) {
        return 'gone' if !$!{EPERM};
    }
    my $matched = 0;
    if ( defined $proof->{ticks} ) {
        my $ticks = _saved_ajax_start_ticks($pid);
        if ( defined $ticks ) {
            return 'gone' if $ticks != $proof->{ticks};
            $matched = 1;
        }
    }
    if ( !$matched && defined $proof->{started} ) {
        my $token = _saved_ajax_start_token($pid);
        if ( defined $token ) {
            return 'gone' if $token != $proof->{started};
            $matched = 1;
        }
    }
    return 'unproven' if !$matched;
    my $state = $self->_saved_ajax_process_state($pid);
    return defined $state && $state eq 'Z' ? 'gone' : 'standing';
}

# _signal_saved_ajax_proven($signal, $proof)
# Issue 479: the one gated seam every signal in this
# module goes through. There is no bare group signal and
# no bare pid signal anywhere else: a target is either
# this process's own unreaped child, re-proved in the
# table that holds it in the moment before the signal
# (the Windows spawn registry, or Perl's own child table
# by a non-blocking waitpid), or a census descendant
# whose captured identity still matches in that same
# moment. Anything else - dead, reaped, recycled,
# unreadable, foreign - takes no signal at all.
# Input: 'TERM' or 'KILL', and a proof hash (own_child
# with optional status and gone references, or a census
# member proof).
# Output: true only where the leaf itself reported the
# send, false where the proof did not hold or the leaf
# failed - a failed terminate, or a kill delivered to
# nobody, is never a signal sent.
sub _signal_saved_ajax_proven {
    my ( $self, $signal, $proof ) = @_;
    return 0 if $signal ne 'TERM' && $signal ne 'KILL';
    my $pid = $proof->{pid};
    return 0
      if !defined $pid || $pid !~ /^\d+$/ || $pid < 1 || $pid == $$;
    if ( $proof->{own_child} ) {
        my $state =
          $self->_saved_ajax_own_child_state( $pid, $proof->{status_ref} );
        if ( $state ne 'running' ) {
            ${ $proof->{gone_ref} } = 1
              if $state eq 'gone' && ref( $proof->{gone_ref} ) eq 'SCALAR';
            return 0;
        }
        if ( is_windows() ) {

            # Perl kill TERM never reaches a CreateProcess
            # child (it has no console to deliver the event
            # to), so terminate through the native process
            # API, which maps both signals onto native
            # termination.
            require Developer::Dashboard::GoRoutine;
            return Developer::Dashboard::GoRoutine::terminate_process(
                $pid, $signal ) ? 1 : 0;
        }
    }
    else {
        return 0 if is_windows();
        return 0 if $self->_saved_ajax_member_state($proof) ne 'standing';
    }
    return kill( $signal eq 'TERM' ? 15 : 9, $pid ) ? 1 : 0;
}

# _saved_ajax_pid_standing($pid)
# Whether a bare number (or, negative, a group) is live:
# kill 0 delivered, or refused for permission - EPERM is a
# process standing, never one gone, so !kill 0 alone read
# another user's survivor as stopped. Existence only,
# never identity; it gates no signal.
# Input: pid, or negative group id. Output: boolean.
sub _saved_ajax_pid_standing {
    my ( $self, $pid ) = @_;
    return 1 if kill 0, $pid;
    return $!{EPERM} ? 1 : 0;
}

# _saved_ajax_leader_dead($pid, $gone, $status_ref)
# Whether the worker itself is dead. On POSIX without
# reaping it: a reap the caller still owes must keep the
# worker's real status, so a zombie counts dead here and
# stays collectable there. Issue 479, hostile eight, on
# Windows the verdict follows the table that holds the
# child instead of the native completion check alone,
# which answers for any number: a registry entry is judged
# by that check, a live number is never dead success
# whoever holds it, and a confirmed exit is proven own
# only by the child table reaping it, its real status
# handed back so the collection loses nothing. A number
# in neither table, exit confirmed, is the worker this
# cleanup proved own at its start reaped by another
# waiter: gone, with no status invented for it.
# Input: worker pid, the already-reaped flag, and an
# optional status scalar reference.
# Output: boolean.
sub _saved_ajax_leader_dead {
    my ( $self, $pid, $gone, $status_ref ) = @_;
    local $?;
    return 1 if $gone || !$self->_saved_ajax_pid_standing($pid);
    if ( is_windows() ) {
        require Developer::Dashboard::GoRoutine;
        my $exited =
          Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
        return $exited
          if Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        return 0 if !$exited;
        my $waited = waitpid( $pid, WNOHANG );
        return 0 if $waited == 0;
        ${$status_ref} = $?
          if $waited == $pid && ref($status_ref) eq 'SCALAR';
        return 1;
    }
    my $state = $self->_saved_ajax_process_state($pid);
    return defined $state && $state eq 'Z' ? 1 : 0;
}

# _await_saved_ajax_killed($pid, $gone_ref, $proven, $status_ref)
# Waits a bounded moment for a KILL escalation to land, so
# the verdict that follows reads the processes as they
# stand after it, never the signal's own sending.
# Input: worker pid, reaped-flag reference, proven member
# proofs and an optional status scalar reference.
# Output: true where the worker and every proven member
# are gone inside the bound, false otherwise.
sub _await_saved_ajax_killed {
    my ( $self, $pid, $gone_ref, $proven, $status_ref ) = @_;
    my $deadline = Time::HiRes::time() + 1;
    while (1) {
        return 1
          if $self->_saved_ajax_leader_dead( $pid, ${$gone_ref},
            $status_ref )
          && !grep { $self->_saved_ajax_member_state($_) ne 'gone' }
          @{$proven};
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep($SAVED_AJAX_TERM_POLL_SECONDS);
    }
}

# _terminate_saved_ajax_process($pid, $process_group, $status_ref)
# Stops one saved-Ajax worker and, on POSIX, the descendants
# a census proves are its own, after stream cancellation or
# writer failure, retaining direct-pid behavior on Windows.
# Issue 479, hostile read seven: no group signal is ever
# sent, on the number alone or at all. The census runs
# while the leader is still this process's unreaped child
# and descent names the members; once the leader is dead
# or reaped that proof can no longer be made here - a
# standing group under its number may be a group it never
# led - so nothing is signalled, the standing group is
# named, and the spawn record's cash-out in the runtime
# manager owns whatever its records can still prove. The
# verdict is the processes as they stand at the end: an
# unproven member left standing, a proven member standing
# through its KILL, or a group no census could prove is
# false, never success.
# Input: child process id integer, optional positive POSIX process-group id, and
# an optional scalar reference that receives the worker wait status when the
# worker exited inside the grace window.
# Output: true only where the worker and everything the
# cleanup owned are gone, false where something stands or
# could not be proven. Named residual: with no group - the
# Windows road, and a POSIX caller naming none - this owns
# the worker alone and censuses no descendant, so true
# there is the worker down, never a subtree proven clean;
# the recorded cash-out owns what its records can prove.
# Named out of scope likewise: a session member
# reparented to a subreaper, whose parent is neither the
# leader nor init, and the spawn-registry handle race (see
# _saved_ajax_own_child_state).
sub _terminate_saved_ajax_process {
    my ( $self, $pid, $process_group, $status_ref ) = @_;
    return 1 if !$pid;
    my $group =
        !is_windows()
      && defined $process_group
      && $process_group =~ /^\d+$/
      && $process_group > 0 ? $process_group : undef;
    return 1 if !$group && !$self->_saved_ajax_pid_standing($pid);

    my $state = $self->_saved_ajax_own_child_state( $pid, $status_ref );
    if ( $state ne 'running' ) {
        if ($group) {
            return 1
              if !$self->_saved_ajax_pid_standing($pid)
              && !$self->_saved_ajax_pid_standing( -$group );
            warn "d2 saved ajax: leader pid $pid is dead, reaped or not "
              . "this process's unreaped child, so process group $group "
              . "is unproven; no group signal sent, and standing members "
              . "are left for the recorded ajax cash-out\n";
            return 0;
        }
        return 1 if $state eq 'gone' || !$self->_saved_ajax_pid_standing($pid);
        warn "d2 saved ajax: pid $pid is not this process's unreaped "
          . "child; left standing, no signal sent\n";
        return 0;
    }

    my ( @proven, @unproven, $group_unproven );
    if ($group) {
        my $rows = $self->_saved_ajax_census_rows;
        my ( $family, $refused ) =
          $rows ? $self->_saved_ajax_census_family( $pid, $group, $rows )
          : ();
        if ($family) {
            @proven   = @{$family};
            @unproven = @{$refused};
        }
        else {
            $group_unproven = 1;
            warn "d2 saved ajax: no census could prove process group "
              . "$group as the own group of leader pid $pid; the worker alone is "
              . "stopped and the group is left for the recorded ajax "
              . "cash-out\n";
        }
    }
    my $pid_gone = 0;
    my $child    = {
        pid        => $pid,
        own_child  => 1,
        status_ref => $status_ref,
        gone_ref   => \$pid_gone,
    };
    $self->_signal_saved_ajax_proven( 'TERM', $_ ) for @proven;
    $self->_signal_saved_ajax_proven( 'TERM', $child );
    my $drained = $self->_await_saved_ajax_exit(
        $pid,
        ( $group && !$group_unproven ? $group : undef ),
        $status_ref, \$pid_gone,
        ( $group && !$group_unproven ? \@proven : undef ),
    );
    if ( !$drained ) {

        # A descendant spawned inside the grace is in no
        # captured set; while the leader still stands as
        # this process's unreaped child a fresh census can
        # still prove it, so the KILL step censuses again
        # before it signals anyone.
        if ( $group && !$group_unproven && !$pid_gone ) {
            my $rows = $self->_saved_ajax_census_rows;
            my ( $family, $refused ) =
              $rows
              ? $self->_saved_ajax_census_family( $pid, $group, $rows )
              : ();
            if ($family) {
                my %known = map { $_->{pid} => 1 } @proven, @unproven;
                push @proven, grep { !$known{ $_->{pid} } } @{$family};
                push @unproven,
                  grep { !$known{ $_->{pid} } } @{$refused};
            }
        }
        $self->_signal_saved_ajax_proven( 'KILL', $_ ) for @proven;
        $self->_signal_saved_ajax_proven( 'KILL', $child ) if !$pid_gone;
        $self->_await_saved_ajax_killed( $pid, \$pid_gone, \@proven,
            $status_ref );
    }

    return 0 if $group_unproven;
    if ($group) {
        my $rows = $self->_saved_ajax_census_rows;
        if ( !$rows ) {
            warn "d2 saved ajax: no fresh census could judge process "
              . "group $group after cleanup; uncensused is unknown, "
              . "never stopped\n";
            return 0;
        }
        my @standing = grep {
            $_->{pgid} == $group && $_->{state} ne 'Z'
        } @{$rows};
        if (@standing) {
            warn "d2 saved ajax: process group $group still holds "
              . "standing pid(s) "
              . join( ', ', map { $_->{pid} } @standing )
              . " after cleanup; unproven members take no signal "
              . "and standing is not success\n";
            return 0;
        }
    }
    # Unproven too: a descendant with no start identity, or
    # one that left the group, is in no group census at the
    # end, and standing unproven is not success either.
    my @standing =
      grep { $self->_saved_ajax_member_state($_) ne 'gone' }
      @proven, @unproven;
    if ( @standing
        || !$self->_saved_ajax_leader_dead( $pid, $pid_gone, $status_ref ) )
    {
        warn "d2 saved ajax: worker pid $pid cleanup left proven "
          . "process(es) standing after TERM and KILL\n";
        return 0;
    }
    return 1;
}

# _await_saved_ajax_exit($pid, $process_group, $status_ref, $gone_ref, $proven)
# Waits out the SIGTERM grace window after a saved-Ajax worker was signalled,
# reaping the worker the moment it exits so its own TERM handler is never cut
# short and the caller does not block on a second wait. Elapsed wall-clock time
# bounds the wait, so the escalation is deterministic instead of depending on a
# fixed number of poll iterations.
# Input: worker pid, owned POSIX process-group id or undef for direct-pid
# cleanup, an optional scalar reference that receives the reaped wait status,
# an optional scalar reference set true the moment the worker is reaped
# or seen gone (issue 479: from then on its number may be reissued, so the
# caller never signals it bare again; a true value on entry stands), and
# the census-proven member proofs where a census ran - the wait then
# holds for those members under their captured identities, never for
# whatever a bare group number happens to hold.
# Output: true when the worker and any proven members went away inside the
# window, false when the window expired with something still alive.
sub _await_saved_ajax_exit {
    my ( $self, $pid, $process_group, $status_ref, $gone_ref, $proven ) = @_;
    my $deadline = Time::HiRes::time() + $SAVED_AJAX_TERM_GRACE_SECONDS;
    my $reaped   = ref($gone_ref) eq 'SCALAR' && ${$gone_ref} ? 1 : 0;
    while (1) {
        if ( !$reaped ) {
            my ( $exited, $status ) = $self->_saved_ajax_child_exited($pid);
            if ($exited) {
                $reaped = 1;
                ${$status_ref} = $status if ref($status_ref) eq 'SCALAR';
            }
        }

        # A reaped worker can still have live descendants, and those
        # descendants are exactly what the grace window exists for.
        my $worker_gone = $reaped || !$self->_saved_ajax_pid_standing($pid);
        ${$gone_ref} = 1 if $worker_gone && ref($gone_ref) eq 'SCALAR';
        my $members_alive =
            $proven
          ? ( grep { $self->_saved_ajax_member_state($_) ne 'gone' }
              @{$proven} )
          : ( defined $process_group && $self->_saved_ajax_pid_standing( -$process_group ) );
        return 1 if $worker_gone && !$members_alive;
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep($SAVED_AJAX_TERM_POLL_SECONDS);
    }
}

# _looks_like_stream_disconnect_error($error)
# Detects writer failures that mean the browser stream was closed and the worker should just be stopped.
# Input: raw exception text from one writer callback.
# Output: boolean true when the error matches a disconnect or closed-stream condition.
sub _looks_like_stream_disconnect_error {
    my ( $self, $error ) = @_;
    return 1 if !defined $error || $error eq '';
    return 1 if $error =~ /^__DD_AJAX_STREAM_DISCONNECTED__/;
    return $error =~ /(broken pipe|client disconnected|connection reset|stream closed|connection aborted|write failed|closed handle)/i ? 1 : 0;
}

# _stream_sysread($fh, $chunk_ref)
# Reads one chunk from a saved-Ajax process pipe.
# Input: fh and scalar reference that receives the read chunk.
# Output: byte count or undef on read error.
sub _stream_sysread {
    my ( $self, $fh, $chunk_ref ) = @_;
    return sysread( $fh, ${$chunk_ref}, 8192 );
}

# _saved_ajax_command(%args)
# Resolves the process command used to execute one saved Ajax file.
# Input: saved file path.
# Output: command list suitable for open3.
sub _saved_ajax_command {
    my ( $self, %args ) = @_;
    my $path = $args{path} || die 'Missing saved ajax file path';
    return ( $^X, '-MDeveloper::Dashboard::PageRuntime', '-e', 'Developer::Dashboard::PageRuntime->_run_saved_ajax_perl_file(shift @ARGV)', $path ) if $path =~ /\.pl\z/i;
    return command_argv_for_path($path) if $path =~ /\.(?:ps1|cmd|bat|sh|bash)\z/i;
    return ( command_in_path('python3') || command_in_path('python') || 'python3', $path ) if $path =~ /\.py\z/i;
    open my $fh, '<', $path or die "Unable to read saved ajax file $path: $!";
    my $first_line = <$fh>;
    close $fh;
    return command_argv_for_path($path) if defined $first_line && $first_line =~ /^#!/;
    return ( $^X, '-MDeveloper::Dashboard::PageRuntime', '-e', 'Developer::Dashboard::PageRuntime->_run_saved_ajax_perl_file(shift @ARGV)', $path );
}

# _saved_ajax_env(%args)
# Builds the environment variables exposed to one saved Ajax process run.
# Input: saved file path, page id, type, optional singleton name, request params
#       hash, and skill layer roots whose env files apply to this worker.
# Output: hash of environment key/value pairs.
sub _saved_ajax_env {
    my ( $self, %args ) = @_;
    my $params       = ref( $args{params} ) eq 'HASH' ? $args{params} : {};
    my $params_json  = json_encode($params);
    my $query_string = _query_string_from_params($params);
    my %env = (
        DEVELOPER_DASHBOARD_AJAX_FILE      => $args{path} || '',
        DEVELOPER_DASHBOARD_AJAX_PAGE      => $args{page} // '',
        DEVELOPER_DASHBOARD_AJAX_SINGLETON => $self->_normalize_saved_ajax_singleton( $args{singleton} ),
        DEVELOPER_DASHBOARD_AJAX_TYPE      => $args{type} || '',
        DEVELOPER_DASHBOARD_AJAX_PARAMS    => $params_json,
        DEVELOPER_DASHBOARD_RUNTIME_ROOT   => $self->{paths} ? $self->{paths}->state_root : '',
        DEVELOPER_DASHBOARD_RUNTIME_LAYERS => $self->{paths} ? join( "\n", $self->{paths}->runtime_layers ) : '',
        QUERY_STRING                       => $query_string,
        REQUEST_METHOD                     => 'GET',
    );
    if ( length($params_json) > _saved_ajax_inline_env_limit() ) {
        $env{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} = _saved_ajax_temp_file(
            prefix  => 'developer-dashboard-ajax-params-',
            suffix  => '.json',
            content => $params_json,
        );
        $env{DEVELOPER_DASHBOARD_AJAX_PARAMS} = '{}';
    }
    if ( length($query_string) > _saved_ajax_inline_env_limit() ) {
        $env{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} = _saved_ajax_temp_file(
            prefix  => 'developer-dashboard-ajax-query-',
            suffix  => '.txt',
            content => $query_string,
        );
        $env{QUERY_STRING} = '';
    }
    if ( $self->{paths} ) {
        my %runtime_env = $self->_runtime_local_perl_env;
        @env{ keys %runtime_env } = values %runtime_env;
    }
    my $skill_env = $self->_skill_env_overlay( $args{skill_layers} );
    @env{ keys %{$skill_env} } = values %{$skill_env};
    # Issue 656: the environment is bytes. A Chinese handler path
    # standing in text warned wide character in setenv on every
    # run and reached the child in whatever spelling that warning
    # left; flagged text is UTF-8 exactly once, bytes untouched.
    # Windows too (build 1331: eight Wide character in setenv
    # warnings there): its environment takes bytes like any
    # other, and UTF-8 bytes are a spelling the child can read
    # back, where the warned wide text was mangled in passing.
    for my $value ( values %env ) {
        $value = encode( 'UTF-8', $value )
          if defined $value && utf8::is_utf8($value);
    }
    return %env;
}

# _runtime_local_perl_env()
# Builds the PERL5LIB environment override that exposes runtime-local optional modules to saved Ajax subprocesses.
# Input: none.
# Output: hash containing the merged PERL5LIB value.
sub _runtime_local_perl_env {
    my ($self) = @_;
    my $paths = $self->{paths} || return ();
    return %{ Developer::Dashboard::PerlEnv->dashboard_child_env(
            extra => [ grep { -d $_ } $paths->runtime_local_lib_roots ],
        ) };
}

# _saved_ajax_inline_env_limit()
# Returns the maximum inline saved-Ajax env payload size before the runtime spills data to temp files.
# Input: none.
# Output: integer byte limit.
sub _saved_ajax_inline_env_limit {
    return 131_072;
}

# _saved_ajax_temp_file(%args)
# Writes one saved-Ajax payload into a temp file so large request data does not exceed exec environment limits.
# Input: hash with optional prefix, optional suffix, and raw text content.
# Output: absolute temp file path string.
sub _saved_ajax_temp_file {
    my (%args) = @_;
    my ( $fh, $path ) = tempfile(
        ( $args{prefix} || 'developer-dashboard-ajax-' ) . 'XXXXXX',
        TMPDIR => 1,
        UNLINK => 0,
        SUFFIX => $args{suffix} || '',
    );
    print {$fh} defined $args{content} ? $args{content} : '';
    close $fh or die "Unable to close saved ajax temp file $path: $!";
    return $path;
}

# _cleanup_saved_ajax_temp_files(@paths)
# Removes any saved-Ajax temp files created to carry oversized request payloads between parent and child processes.
# Input: zero or more temp file path strings.
# Output: true value.
sub _cleanup_saved_ajax_temp_files {
    my ( $self, @paths ) = @_;
    for my $path (@paths) {
        next if !defined $path || $path eq '';
        next if !-e $path;
        unlink $path or die "Unable to remove saved ajax temp file $path: $!";
    }
    return 1;
}

# _normalize_saved_ajax_singleton($singleton)
# Validates one saved-Ajax singleton identifier before it is exposed to the process layer.
# Input: optional singleton string.
# Output: normalized singleton string or an empty string.
sub _normalize_saved_ajax_singleton {
    my ( $self, $singleton ) = @_;
    return '' if !defined $singleton || $singleton eq '';
    die "Invalid ajax singleton name\n" if $singleton =~ /[[:cntrl:]]/;
    return $singleton;
}

# _kill_saved_ajax_singleton($singleton)
# Terminates older saved-Ajax Perl workers that share one singleton identifier.
# Input: validated singleton string.
# Output: the burst's own verdict - false while a survivor
# stands, never a constant 1 (issue 479 F3).
sub _kill_saved_ajax_singleton {
    my ( $self, $singleton ) = @_;
    return 1 if !defined $singleton || $singleton eq '';
    my $pattern = '^d2 ajax: ' . $self->_quote_process_pattern_literal($singleton) . '$';
    # Issue 479: explicit scope. A readable marker for
    # another runtime is never signalled; see _pkill_perl for
    # the unmarked and Windows residuals the standing pins
    # still carry. F1: the product wiring builds this
    # runtime with paths only (Web::App), so the file
    # registry the recorded road reads is derived from
    # those paths here, exactly as the spawn record writer
    # above derives it - a files-undef manager read no
    # records however green a hand-wired one was.
    my $files = $self->{files};
    if ( !$files && $self->{paths} ) {
        require Developer::Dashboard::FileRegistry;
        $files = $self->{files} =
          Developer::Dashboard::FileRegistry->new( paths => $self->{paths} );
    }
    my $manager = bless { paths => $self->{paths}, files => $files },
      'Developer::Dashboard::RuntimeManager';
    return $manager->_pkill_perl(
        $pattern, undef,
        {   runtime_root => $self->{paths} ? $self->{paths}->state_root : '',
            singleton    => $singleton,
        },
    ) ? 1 : 0;
}

# _quote_process_pattern_literal($text)
# Escapes one literal string so it is safe for both pkill regex matching and Perl fallback matching.
# Input: untrusted literal string.
# Output: regex-safe literal string.
sub _quote_process_pattern_literal {
    my ( $self, $text ) = @_;
    $text =~ s/([\\.^$|(){}\[\]*+?])/\\$1/g;
    return $text;
}

# _query_string_from_params($params)
# Serializes flat Ajax params back into a URL query string for child process environment use.
# Input: flat hash reference of request params.
# Output: URL-encoded query string.
sub _query_string_from_params {
    my ($params) = @_;
    return '' if ref($params) ne 'HASH' || !%{$params};
    require URI::Escape;
    # Percent-escaping takes bytes: params the request boundary
    # decoded are characters, which died escaping a Chinese
    # query and spelled cafe with a lone Latin-1 byte. Flagged
    # text is UTF-8 bytes exactly once; bytes stand untouched.
    my $bytes = sub { utf8::is_utf8( $_[0] ) ? encode( 'UTF-8', $_[0] ) : $_[0] };
    return join '&',
      map {
          URI::Escape::uri_escape( $bytes->($_) ) . '='
            . URI::Escape::uri_escape( $bytes->( defined $params->{$_} ? $params->{$_} : '' ) )
      } sort keys %{$params};
}

# _saved_ajax_perl_wrapper()
# Builds the Perl bootstrap source used for saved Ajax files without a shebang.
# The eval filename keeps generated statements separate from this static module.
# Input: none.
# Output: Perl source string beginning with a stable eval source identity.
sub _saved_ajax_perl_wrapper {
    return <<'PERL';
#line 1 "(eval 1)"
use strict;
use warnings;
use Developer::Dashboard::DataHelper qw(j je);
use Developer::Dashboard::JSON qw(json_decode);
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);
my $old_stdout = select STDOUT;
$| = 1;
select STDERR;
$| = 1;
select $old_stdout;

# On Windows, STDOUT and STDERR start in text (:crlf) mode, so every "\n"
# a skill script prints becomes "\r\n" in the streamed response body. The
# response must carry the script's bytes unchanged on every platform, so
# switch both handles to binary mode here, before the script runs.
binmode STDOUT if $^O eq 'MSWin32';
binmode STDERR if $^O eq 'MSWin32';

my $ajax_params_json = $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS} || '{}';
if ( ( $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} || '' ) ne '' ) {
    open my $params_fh, '<:raw', $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}
      or die "Unable to read $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}: $!";
    local $/;
    $ajax_params_json = <$params_fh>;
    close $params_fh or die "Unable to close $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}: $!";
}
if ( ( $ENV{QUERY_STRING} || '' ) eq '' && ( $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} || '' ) ne '' ) {
    open my $query_fh, '<:raw', $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}
      or die "Unable to read $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}: $!";
    local $/;
    $ENV{QUERY_STRING} = <$query_fh>;
    close $query_fh or die "Unable to close $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}: $!";
}

our $AJAX_STASH = {};
our $AJAX_PARAMS = eval { json_decode($ajax_params_json) };
$AJAX_PARAMS = {} if ref($AJAX_PARAMS) ne 'HASH';
my $singleton = $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON} || '';
$0 = "d2 ajax: $singleton" if $singleton ne '';

sub stash {
    my ($input) = @_;
    die "no input" if !defined $input;
    if ( ref($input) eq 'HASH' ) {
        @{$AJAX_STASH}{ keys %{$input} } = values %{$input};
        return $input;
    }
    return $AJAX_STASH->{$input};
}

sub hide {
    my ($input) = @_;
    stash($input) if ref($input) eq 'HASH';
    return "__DD_HIDE__";
}

sub void {
    my ($input) = @_;
    stash($input) if defined $input;
    return;
}

sub stop {
    my ($message) = @_;
    die defined $message ? $message : '';
}

sub params {
    return $AJAX_PARAMS;
}

my $file = shift @ARGV;
open my $fh, '<', $file or die "Unable to read $file: $!";
local $/;
my $code = Developer::Dashboard::PageRuntime::_decoded_source( <$fh> );
close $fh;
$SIG{__WARN__} = Developer::Dashboard::PageRuntime::_warning_discipline();
Developer::Dashboard::PageRuntime::_tie_saved_ajax_handles();
eval "{ $code }";
die $@ if $@;
PERL
}

# _exec_saved_ajax_command(@command)
# Runs inside the launcher child: establishes POSIX process-group ownership and
# replaces the launcher with the saved-Ajax worker command, preserving its argv
# without shell parsing.
# Input: non-empty command argv list.
# Output: never returns on success; dies when grouping or exec fails.
sub _exec_saved_ajax_command {
    my ( $class, @command ) = @_;
    die "Missing saved ajax command\n" if !@command;
    defined $SETPGID->()
      or die "Unable to isolate saved ajax process $$: $!\n";
    $class->_become_saved_ajax_subreaper;
    die "Unable to exec saved ajax command $command[0]: $!\n" if !$class->_exec_command(@command);
}

# _become_saved_ajax_subreaper()
# Runs inside the launcher child, after the process group is
# established and before the exec: sets the child-subreaper
# flag on this process (issue 343), the same treatment the
# websocket producers' wrapper applies (see
# WebSocket::_subreaper_prefix), so this worker is the
# subreaper root for its own subtree and a descendant orphaned
# mid-run is adopted by the worker instead of escaping to
# init, where neither the group reach nor the census at stop
# could see it in time. The flag is preserved across the exec
# into the worker. The flag can only be set by the process
# that is to hold it, and the spawn offers no pre-exec hook,
# so the call is made here, in the code that runs in the
# spawned process before the command. The numbers come from
# the native layer (GoRoutine::subreaper_syscall); where it
# returns nothing this step is a no-op. A failed call is not
# fatal: the worker still runs, and the stop path's group and
# census reaches stand as they were.
# Input: none.
# Output: true value.
sub _become_saved_ajax_subreaper {
    my ($class) = @_;
    my ( $number, $constant ) = eval {
        require Developer::Dashboard::GoRoutine;
        Developer::Dashboard::GoRoutine::subreaper_syscall();
    };
    if ( defined $number && defined $constant ) {
        eval { syscall( $number, $constant, 1 ); 1 };
    }
    return 1;
}

# _exec_command(@command)
# Replaces this process with the command. Kept as its own sub because Devel::Cover
# records nothing after a failed exec in the same sub, so the failure path in
# _exec_saved_ajax_command can only be reached by stubbing this helper.
# Input: the command and its arguments.
# Output: false when the exec fails; never returns on success.
sub _exec_command {
    my ( $class, @command ) = @_;
    return exec { $command[0] } @command;
}

# _run_saved_ajax_perl_file($path)
# Executes one saved Perl Ajax file through the in-module bootstrap wrapper so
# Windows does not have to carry a multi-line `perl -e` payload through the
# native process command line.
# Input: saved Ajax Perl file path string.
# Output: true value after the wrapped file has been evaluated.
sub _run_saved_ajax_perl_file {
    my ( $class, $path ) = @_;
    die "Missing saved ajax Perl file path\n" if !defined $path || $path eq '';
    my $wrapper = $class->_saved_ajax_perl_wrapper;
    local @ARGV = ($path);
    eval $wrapper;
    die $@ if $@;
    return 1;
}

# _code_header($state)
# Builds the older lexical stash header injected before each CODE block.
# Input: mutable stash hash reference.
# Output: Perl source string.
sub _code_header {
    my ( $self, $state ) = @_;
    $state ||= {};

    my @keys = grep { /^[A-Za-z_][A-Za-z0-9_]*$/ } sort keys %$state;
    my $header = "use Developer::Dashboard::DataHelper qw(j je);\n";
    return $header if !@keys;

    $header .= sprintf 'my (%s) = @{ $stash }{qw(%s)};' . "\n",
      join( ', ', map { '$' . $_ } @keys ),
      join( ' ', @keys );
    $header .= sprintf 'my (%s) = map { \\$stash->{$_} } qw(%s);' . "\n",
      join( ', ', map { '$' . $_ . '_r' } @keys ),
      join( ' ', @keys );
    return $header;
}

# _sandpit_package_source($package)
# Builds the Perl source of one throwaway sandpit package: the CODE-block
# accessors (stash/hide/void/stop/params) plus the internal error/context
# machinery __run_code and __initial_context call. Its eval filename prevents
# generated package statements from being counted as static module statements.
# Input: fully-qualified package name to declare.
# Output: Perl source text ready for eval, with a stable eval source identity.
sub _sandpit_package_source {
    my ($package) = @_;
    return <<"PERL";
#line 1 "(eval 1)"
package $package;
use strict;
use warnings;
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);

our \$stash = {};
our \$runtime = {};
our \@errors = ();

# __add_error(\@messages)
# Records one or more non-empty CODE-block error messages into this sandpit
# package's error list, for __errors to drain afterward.
# Input: candidate error message strings, empty/undef ones are dropped.
# Output: none.
sub __add_error {
    push \@errors, grep { defined \$_ && \$_ ne '' } \@_;
}

# __errors()
# Drains and returns every error recorded since the last drain.
# Input: none.
# Output: list of recorded error message strings; clears the internal list.
sub __errors {
    my \@copy = \@errors;
    \@errors = ();
    return \@copy;
}

# stash(\$input)
# CODE-block-visible accessor: merges a hash into this sandpit's page stash,
# or reads back one key's stashed value.
# Input: a hash reference to merge in, or a scalar key to look up.
# Output: the input hash reference on a merge; the stashed value on a lookup.
sub stash {
    my (\$input) = \@_;
    die "no input" if !defined \$input;
    if (ref(\$input) eq 'HASH') {
        \@{\$stash}{keys %\$input} = values %\$input;
        return \$input;
    }
    return \$stash->{\$input};
}

# hide(\$input)
# CODE-block-visible: stashes a hash like stash() does, then returns the
# sentinel token that tells the page renderer to omit this value from output.
# Input: a hash reference to stash, or undef.
# Output: the "__DD_HIDE__" sentinel string.
sub hide {
    my (\$input) = \@_;
    stash(\$input) if ref(\$input) eq 'HASH';
    return "__DD_HIDE__";
}

# void(\$input)
# CODE-block-visible: stashes a value like stash() does, but returns nothing
# (unlike hide(), which returns a sentinel) - for updates with no display need.
# Input: a value to stash, or undef.
# Output: none.
sub void {
    my (\$input) = \@_;
    stash(\$input) if defined \$input;
    return;
}

# stop(\$message)
# CODE-block-visible: aborts the current CODE block's evaluation early via the
# internal "__DD_STOP__" die sentinel, carrying an optional message.
# Input: optional message string.
# Output: never returns; always dies.
sub stop {
    my (\$message) = \@_;
    die "__DD_STOP__\\n" . (defined \$message ? \$message : '');
}

# params()
# CODE-block-visible accessor for the current request's params hash.
# Input: none.
# Output: hash reference of request params (empty hash if none set).
sub params {
    return \$runtime->{params} || {};
}

# __initial_context(\$class, \$next_stash, \$next_runtime)
# Resets this sandpit package's stash/runtime/errors state to the values
# supplied for the CODE block about to run.
# Input: class name (unused), stash hash reference, runtime context hash
# reference - both default to an empty hash when undef.
# Output: 1.
sub __initial_context {
    my (\$class, \$next_stash, \$next_runtime) = \@_;
    \$stash = \$next_stash || {};
    \$runtime = \$next_runtime || {};
    \@errors = ();
    return 1;
}

# __run_code(\$class, \$code)
# Evaluates one CODE block's source inside this sandpit package, recording
# any thrown error rather than letting it propagate.
# Input: class name (unused), Perl source string to evaluate.
# Output: the block's own return list; empty on an evaluation error, which is
# instead recorded via __add_error.
sub __run_code {
    my (\$class, \$code) = \@_;
    my \@result = eval "{\$code}";
    __add_error(\$@) if \$@;
    return \@result;
}

1;
PERL
}

# _new_sandpit(%args)
# Creates one throwaway package used across CODE blocks for a single page run.
# Input: mutable stash hash reference and runtime context hash.
# Output: hash reference containing the generated package name.
sub _new_sandpit {
    my ( $self, %args ) = @_;
    my $package = sprintf 'Developer::Dashboard::Sandpit::%d::%d::%d', $$, time, ++$SANDPIT_SEQ;
    $package =~ s/[^A-Za-z0-9:]/_/g;

    my $ok = eval _sandpit_package_source($package);
    die "Unable to setup sandpit $@\n" if !$ok;

    $package->__initial_context(
        $args{state} || {},
        $args{runtime_context} || {},
    );

    return { package => $package };
}

# _destroy_sandpit($sandpit)
# Clears the generated sandpit package to avoid runtime symbol leakage across page runs.
# Input: sandpit hash reference created by _new_sandpit.
# Output: none.
sub _destroy_sandpit {
    my ( $self, $sandpit ) = @_;
    return if ref($sandpit) ne 'HASH' || !$sandpit->{package};
    my $stash = $sandpit->{package};
    no strict 'refs';
    %{"${stash}::"} = ();
    return;
}

# _runtime_legacy_value($value)
# Serializes a Perl scalar, array, or hash into a Perl-ish runtime text form.
# Input: scalar, array reference, or hash reference.
# Output: Perl-ish text string.
sub _runtime_legacy_value {
    my ($value) = @_;
    return 'undef' if !defined $value;
    if ( ref($value) eq 'ARRAY' ) {
        return "[\n  " . join( ",\n  ", map { _runtime_legacy_value($_) } @$value ) . "\n]";
    }
    if ( ref($value) eq 'HASH' ) {
        return "{\n  " . join( ",\n  ", map { sprintf "%s => %s", $_, _runtime_legacy_value( $value->{$_} ) } sort keys %$value ) . "\n}";
    }
    return $value =~ /\A-?\d+(?:\.\d+)?\z/ ? $value : "'" . _runtime_legacy_quote($value) . "'";
}

# _runtime_legacy_quote($text)
# Escapes a scalar string for runtime Perl-ish single-quoted output.
# Input: text string.
# Output: escaped string.
sub _runtime_legacy_quote {
    my ($text) = @_;
    $text =~ s/\\/\\\\/g;
    $text =~ s/'/\\'/g;
    return $text;
}

1;

__END__

=head1 NAME

Developer::Dashboard::PageRuntime - older bookmark renderer and CODE executor

=head1 SYNOPSIS

  my $runtime = Developer::Dashboard::PageRuntime->new(paths => $paths);
  $runtime->prepare_page(page => $page, source => 'saved');

=head1 DESCRIPTION

This module applies Template Toolkit rendering to bookmark HTML and executes
older C<CODE*> blocks while capturing STDOUT and STDERR for in-page display.
For skill pages, it loads the ordered skill C<.env> and C<.env.pl> files into
a request-local environment overlay while CODE executes, without changing the
web worker environment. Saved skill Ajax processes receive the same layered
values through their child environment. Skill C<lib/> directories are also
scoped into C<@INC>, with the page-providing skill first.
Each CODE block imports C<j> and C<je> from
C<Developer::Dashboard::DataHelper> automatically, so saved code does not need
to repeat that import. Skill CODE can also read request-local Dancer2 app
variables established by skill hooks by importing the existing app, for
example C<use Dancer2 appname =E<gt> 'DeveloperDashboard'; print var('foo');>.
The matching skill extension must register its hook with the Dancer2 form
C<hook before =E<gt> sub { var foo =E<gt> 'bar' }>; a bare C<before =E<gt>
sub { ... }> expression does not register a hook.
Web requests may share one Template Toolkit service for an identical ordered
include-root list so page and navigation rendering avoid rebuilding service,
context, and plugin objects. Web::App discards the cache when the request ends;
standalone PageRuntime calls without a request scope construct a fresh service,
so later requests observe include-file edits.

=head1 METHODS

=head2 new, prepare_page, run_code_blocks, stream_code_block, stream_saved_ajax_file

Construct the runtime, render bookmark templates, execute in-process CODE
blocks, and stream saved Ajax files as real child processes. Skill page CODE
receives the skill's layered env values and skill libraries for the duration
of its execution only; saved skill Ajax workers receive the layered env values
in their child process. Page and Ajax CODE runs execute within the active
Dancer2 request context, so imported C<var()> can read values set by a skill's
before hook. On POSIX systems
each saved Ajax worker runs inside its own process group, and disconnect or
stream-error cleanup censuses that group while the worker is still the runtime's
unreaped child and signals the descendants descent proves are its own, so
descendant processes forked by the worker terminate with it and no bare
group number is ever signalled; Windows keeps direct child-process
termination.
Cleanup sends SIGTERM first and then waits a bounded, elapsed-time grace window
for the worker and its proven descendants to exit on their own, so a worker
that installs a
SIGTERM handler can reap its children, remove scratch files, and flush partial
output before the SIGKILL escalation clears whatever is left.
On the next POSIX saved-Ajax spawn, the record sweep takes the same stable
sibling lock as publishers before reading or removing each record. It retains
any record with a persisted C<census_unjudged> latch, and removes only an
unlatched record whose worker, process group, and retained pairs are proved
gone.

On Windows, a saved Ajax worker's exit is confirmed before it is collected:
the native process check reports whether the worker has exited, and nothing
is collected while it has not. A worker launched as a direct child of the
runtime, the saved Ajax shape, is then collected with a non-blocking waitpid,
which releases the child-table handle and returns the worker's real wait
status, so the exit code the caller sees is the worker's own rather than a
stand-in. A spawned child that does not sit in the child table is collected
through the spawn registry's wait instead.

=head2 _template_include_roots

Builds the safe Template Toolkit C<INCLUDE_PATH> for a bookmark. It includes
the ordinary layered dashboard roots, the active skill's dashboards root, and
the runtime roots so a skill template can explicitly include
C<skills/foo/dashboards/fragment.tt>. Relative includes such as
C<fragment.tt> continue to resolve from the current skill dashboard first.

Input: page document, optionally carrying C<meta.skill_path>.
Output: ordered list of include-root directory paths.

=head2 _saved_ajax_windows_pipe_available, _stream_saved_ajax_windows

C<_saved_ajax_windows_pipe_available> reports how many bytes are waiting on
one Windows saved-Ajax pipe, without blocking: on Windows it uses
C<PeekNamedPipe> on the pipe's real Win32 HANDLE (from
C<Win32API::File::GetOsFHandle>, which takes the filehandle glob, never the
fileno number), and on any other platform it uses the builtin C<select>,
which works on pipes there. C<_stream_saved_ajax_windows> drains the two
pipes in the main thread with that readiness loop, mirroring the POSIX
C<IO::Select> loop, and terminates the worker after a disconnect or fatal
stream event. It creates no threads: reader threads on Windows Perl race at
teardown (join panics, C<COND_DESTROY>, hangs, and a dying reader's cleanup
closing process-wide handles it inherited). A transient C<EINTR> read is
retried; other read errors are reported through the stderr writer.

Use these private methods through C<stream_saved_ajax_file>; direct calls are
appropriate only for the focused platform and error-path tests. The streaming
helper is used by the saved-Ajax runtime on Windows, where C<IO::Select> cannot
reliably signal anonymous pipe readiness.

  my $result = $runtime->stream_saved_ajax_file(
      path => $saved_ajax_path,
      page => $page_id,
      type => 'text',
      params => { page => $page_id, file => $saved_ajax_name, type => 'text' },
  );

The returned result contains the child exit status and a disconnect flag; read
errors are included in the streamed stderr output.

=head2 _template_processor_for_roots

Builds a Template Toolkit service for an ordered include-root list. Undefined,
reference-valued, and empty roots are discarded; an empty resulting list uses
the current directory. The service is reused only when Web::App establishes a
request-local processor scope and the roots plus their existence state are
unchanged. Without that scope, each render creates a fresh service. This
request boundary prevents a long-lived provider cache from hiding include-file
edits on a later request.

Scalar bookmark bodies that are undefined, empty, or contain no default
C<[%> opener return before environment/context assembly, include-root
discovery, or Template Toolkit setup. Since no TT directive or include can
occur without that opener, static HTML is preserved exactly; bodies containing
TT syntax or reference-valued bodies continue through the normal renderer so
existing Template Toolkit behavior and visible failures remain unchanged.

Input: array reference of allowed include-root directory paths.
Output: Template Toolkit service object, or C<undef> if all compatible
initialization attempts fail.

=head2 _template_document_for_source

For scalar template bodies inside an explicit Web::App request scope, reuses
the successful parsed and compiled TT block for the exact body and ordered
include-root set. The retained worker-local LRU admits at most 16 entries, no
source/root key over 256 KiB, and at most 1 MiB of aggregate source/root-key
bytes. It creates a fresh Template::Document for each render, preserving
per-render metadata and avoiding reuse of mutable document state; TT services
remain request-local so changed INCLUDE files are visible on the next request.
Reference-valued bodies, oversized entries, and parser/compiler failures keep
the existing Template Toolkit processing/error path.

Input: Template service, ordered include-root array reference, scalar source.
Output: fresh Template::Document, or C<undef> when normal TT processing should
handle the input.

=for comment FULL-POD-DOC START

=head2 The functions page code is given

C<stash>, C<hide>, C<void>, C<stop> and C<params> are not methods of this module
and cannot be called on it. They are generated into the two places page code
runs - the throwaway sandpit package a CODE block is evaluated in, and the
bootstrap a saved ajax file without a shebang is run under - so they are
documented here, where they are made, rather than left to be found by reading a
heredoc.

C<stash> takes a hash reference and merges it into the page stash, returning that
hash, or takes a key and returns the stashed value; no input at all dies.
C<hide> stashes a hash the same way and returns the sentinel that tells the
renderer to omit the value from the output. C<void> stashes what it is given and
returns nothing, for an update with no display need. C<stop> never returns: in a
CODE block it aborts that block's evaluation early through the internal stop
sentinel, carrying an optional message, and in a saved ajax file it dies with
that message plainly. C<params> returns the current request's parameters as a
hash reference, empty when none were set.

=head1 PURPOSE

This module executes and renders dashboard bookmark pages. It evaluates bookmark directives, runs code blocks, exposes browser-side helper functions such as C<fetch_value>, C<stream_value>, and C<stream_data>, and returns the HTML fragments or runtime errors that the web layer displays.

=head1 WHY IT EXISTS

It exists because bookmark execution is the heart of the product. Rendering, code execution, helper injection, and runtime state all need one owner so saved pages, transient pages, and seeded workspaces behave consistently.

=head1 WHEN TO USE

Use this file when changing bookmark rendering, Template Toolkit exposure, code-block execution, automatic DataHelper imports, or Ajax helper generation.

=head1 HOW TO USE

Construct it with the file and path registries plus any path aliases, then feed it a normalized page document. Every CODE block receives the standard C<Developer::Dashboard::DataHelper qw(j je)> import. For skill pages, the exact skill layer that supplied the page is the first scoped C<@INC> entry, followed by the other active skill layers, so module lookup respects the page provider before inherited skill libraries. Let the runtime return render fragments or errors rather than building bookmark execution logic in routes or helper scripts.

=head1 WHAT USES IT

It is used by the web app render/source/edit flows, by skill bookmark rendering, by seeded dashboard pages, and by a large body of page/web regression tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::PageRuntime -e 1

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
