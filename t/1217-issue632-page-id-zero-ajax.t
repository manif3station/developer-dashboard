# Issue 632 pins: page id 0 through the Ajax PageRuntime path.
#
# Mapped on master 0596095b6, with issue 612 merged (PR 613,
# f312f20f4) and issue 390 closed into the 479 composition.
# Issue 612 settled the identity question already: PageDocument
# judges BOOKMARK by length, never truth, with the comment
# "BOOKMARK 0 is an id, not no id", and the store saves, lists,
# reads, edits and sources page 0 as its own page, distinct from
# 00 and 1. So refusal at creation is no longer an honest outcome
# to pin here - a standing page 0 exists, and these pins demand
# the round trip whole. What 612 left unowned, named in the
# residuals of t/1191-issue612-play-after-typing.t, is Ajax:
# PageRuntime builds the Ajax context with the page id behind a
# truth test in both code roads, and Zipper gates the saved road
# behind another, so a saved page 0 is silently forked onto the
# transient token road. Proven on master before pinning: the
# handler file is never stored, no singleton cleanup is emitted,
# the emitted token URL answers 403 where transient URLs stand
# disabled, and an Ajax with no file, which a named saved page is
# refused in words, silently mints a token instead. The saved
# handler environment drops a page parameter of 0 the same way.
#
# The second half of the ticket needs no pin: the skill
# dispatcher direct coverage file claimed dead stands revived by
# issue 390 on this master, 351 tests, no skip, in the ordinary
# t/*.t test list and no exclusion list. That evidence stands in
# PURPOSE below; a nested run of another suite inside this one
# would prove nothing the proof legs do not already run.
#
# Outcome only throughout: the real app over a real home, the
# emitted URL followed as a browser would follow it, the handler
# child answering for itself. The mechanism is the developer's;
# defined-and-length checks at every site, or one honest carrier,
# all pass if page 0 behaves exactly as a named saved page does.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);

sub _drain {
    my ($body) = @_;
    return $body // '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

my $request = sub {
    my (%args) = @_;
    my $response = eval {
        my $r = $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
        [ $r->[0], _drain( $r->[2] ) ];
    };
    return $response || [ 0, "died: $@" ];
};

# Follow an emitted URL exactly as the page spells it.
my $follow = sub {
    my ($url) = @_;
    return [ 0, 'no url emitted' ] if !defined $url || $url eq '';
    $url =~ s/&amp;/&/g;
    my ( $path, $query ) = split /\?/, $url, 2;
    return $request->(
        path => $path,
        ( defined $query ? ( query => $query ) : () ),
    );
};

my $emitted_url = sub {
    my ($body) = @_;
    my ($url) = $body =~ /set_chain_value\(window,'x632','([^']*)'\)/;
    return $url // '';
};

my $sep = ':' . ( '-' x 80 ) . ':';
my $save = sub {
    my ( $id, $code, $marker ) = @_;
    return eval {
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: T632\n$sep\nBOOKMARK: $id\n$sep\n"
                  . "CODE0: $code\n$sep\nHTML: <p>$marker</p>\n" ) );
        1;
    };
};

# One handler shape for every page: its own output marker, and
# the page id its environment was handed, so the child itself
# testifies to both.
my $handler_code = sub {
    my ($out) = @_;
    return "print '$out PAGE=[' . ( \$ENV{DEVELOPER_DASHBOARD_AJAX_PAGE} // 'undef' ) . ']'"
      ;
};
my $ajax_with_file = sub {
    my ( $file, $out, $singleton ) = @_;
    return "Ajax(jvar => 'window.x632', code => q{"
      . $handler_code->($out)
      . "}, file => '$file', singleton => '$singleton');";
};

# Premise, load-bearing: 0, 00, 1 and a named page are four
# distinct saved pages on this master, each listed and read back
# with its own marker alone. Every Ajax cell below depends on it.
my @pages = (
    [ '0',        'h632zero.pl',   'OUT632-zero',   's632zero',   'MARKER632-zero' ],
    [ '00',       'h632zz.pl',     'OUT632-zz',     's632zz',     'MARKER632-zz' ],
    [ '1',        'h632one.pl',    'OUT632-one',    's632one',    'MARKER632-one' ],
    [ 'named632', 'h632named.pl',  'OUT632-named',  's632named',  'MARKER632-named' ],
);
{
    my $all_saved = 1;
    for my $page (@pages) {
        my ( $id, $file, $out, $singleton, $marker ) = @$page;
        $all_saved = 0 if !$save->( $id, $ajax_with_file->( $file, $out, $singleton ), $marker );
    }
    my %listed = map { $_ => 1 } $store->list_saved_pages;
    my $distinct = $all_saved;
    for my $page (@pages) {
        my ( $id, undef, undef, undef, $marker ) = @$page;
        my $read = eval { $store->read_saved_entry($id) } // '';
        $distinct = 0 if !$listed{$id} || index( $read, $marker ) < 0;
        for my $other (@pages) {
            $distinct = 0
              if $other->[0] ne $id && index( $read, $other->[4] ) >= 0;
        }
    }
    ok( $distinct,
        '632 premise: pages 0, 00, 1 and a named page save, list and read back as four distinct pages, each carrying its own marker alone, so page 0 stands and owes the whole Ajax round trip' )
      or diag 'listed [' . join( ',', sort keys %listed ) . "] saved $all_saved";

    my $edit   = $request->( path => '/app/0/edit' );
    my $source = $request->( path => '/app/0/source' );
    ok( $edit->[0] == 200 && index( $edit->[1], 'MARKER632-zero' ) >= 0
          && $source->[0] == 200 && index( $source->[1], 'MARKER632-zero' ) >= 0,
        '632 premise: the editor and the source route both answer page 0 itself, never a neighbour or a refusal' )
      or diag "edit $edit->[0]; source $source->[0]";
}

# The controls first, then the same cell for page 0: a saved Ajax
# with a file stores its handler whole, emits the stable saved
# URL and the singleton cleanup, and the emitted URL answers the
# handler's own output. A token anywhere is the fork.
for my $page (@pages) {
    my ( $id, $file, $out, $singleton, $marker ) = @$page;
    my $render = $request->( path => "/app/$id" );
    my $url    = $emitted_url->( $render->[1] );
    my $disk_path =
      File::Spec->catfile( $paths->runtime_root, 'dashboards', 'ajax', $file );
    my $disk = '';
    if ( open my $fh, '<', $disk_path ) {
        local $/;
        $disk = <$fh> // '';
        close $fh;
    }
    my $answer = $follow->($url);
    ok( $render->[0] == 200
          && index( $render->[1], $marker ) >= 0
          && $render->[1] !~ /class="runtime-error"/
          && $url =~ m{\A/ajax/\Q$file\E\?}
          && $url !~ /token=/
          && index( $render->[1], "dashboard_ajax_singleton_cleanup('$singleton')" ) >= 0
          && $disk eq $handler_code->($out)
          && $answer->[0] == 200
          && index( $answer->[1], $out ) >= 0,
        "632 ajax: saved page $id with a file Ajax stores its handler whole, emits the stable saved URL with its singleton cleanup and no token, and the emitted URL answers the handler output itself" )
      or diag "render $render->[0]; url [$url]; disk bytes "
      . length($disk)
      . "; followed $answer->[0] ["
      . substr( $answer->[1], 0, 160 ) . ']';
}

# No aliasing between the falsy page and its near names: page 0's
# handler is not 00's, in the file or on the wire.
{
    my $zero = $request->( path => '/ajax/h632zero.pl', query => 'type=text' );
    my $zz   = $request->( path => '/ajax/h632zz.pl',   query => 'type=text' );
    ok( $zero->[0] == 200 && index( $zero->[1], 'OUT632-zero' ) >= 0
          && index( $zero->[1], 'OUT632-zz' ) < 0
          && $zz->[0] == 200 && index( $zz->[1], 'OUT632-zz' ) >= 0
          && index( $zz->[1], 'OUT632-zero' ) < 0,
        '632 ajax: the handlers of page 0 and page 00 answer their own output alone, never one page forked onto or aliased with the other' )
      or diag "zero $zero->[0] [" . substr( $zero->[1], 0, 120 )
      . "]; zz $zz->[0] [" . substr( $zz->[1], 0, 120 ) . ']';
}

# The handler environment: a page parameter naming the page is
# handed to the child whole. The named control proves the carrier
# stands before 0 is judged on it.
{
    my $named = $request->(
        path  => '/ajax/h632named.pl',
        query => 'type=text&page=named632',
    );
    ok( $named->[0] == 200 && index( $named->[1], 'PAGE=[named632]' ) >= 0,
        '632 env premise: a saved handler asked for a named page sees that page id in its environment whole' )
      or diag "answered $named->[0] [" . substr( $named->[1], 0, 160 ) . ']';
    my $zero = $request->(
        path  => '/ajax/h632named.pl',
        query => 'type=text&page=0',
    );
    ok( $zero->[0] == 200 && index( $zero->[1], 'PAGE=[0]' ) >= 0,
        '632 env: a saved handler asked for page 0 sees 0 in its environment, never an empty page id dropped for falsiness' )
      or diag "answered $zero->[0] [" . substr( $zero->[1], 0, 160 ) . ']';
}

# Ajax naming a standing handler file with no code of its own:
# the saved URL road with nothing to store. Page 0 owes the same
# stable URL, and the standing handler must not be rewritten.
{
    $save->( '0',
        "Ajax(jvar => 'window.x632', file => 'h632zero.pl', singleton => 's632zero');",
        'MARKER632-zero' );
    my $render = $request->( path => '/app/0' );
    my $url    = $emitted_url->( $render->[1] );
    my $answer = $follow->($url);
    ok( $render->[0] == 200
          && $render->[1] !~ /class="runtime-error"/
          && $url =~ m{\A/ajax/h632zero\.pl\?}
          && $url !~ /token=/
          && index( $render->[1], "dashboard_ajax_singleton_cleanup('s632zero')" ) >= 0
          && $answer->[0] == 200
          && index( $answer->[1], 'OUT632-zero' ) >= 0,
        '632 ajax: page 0 naming a standing handler file with no code emits the stable saved URL and cleanup, and the standing handler still answers its own output' )
      or diag "render $render->[0]; url [$url]; followed $answer->[0] ["
      . substr( $answer->[1], 0, 160 ) . ']';
}

# The streamed code road builds its own Ajax context, so it is
# judged itself: a named control, then page 0, both saved, both
# owing a stored handler and the stable URL.
{
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths );
    for my $case (
        [ 'named632', 'h632streamnamed.pl', 'OUT632-streamnamed' ],
        [ '0',        'h632streamzero.pl',  'OUT632-streamzero' ],
      )
    {
        my ( $id, $file, $out ) = @$case;
        my $streamed = '';
        my $result   = $runtime->stream_code_block(
            code => $ajax_with_file->( $file, $out, 's632stream' ),
            page => Developer::Dashboard::PageDocument->new( id => $id ),
            source          => 'saved',
            state           => {},
            runtime_context => {},
            stdout_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
            stderr_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
        );
        my $url    = $emitted_url->($streamed);
        my $answer = $follow->($url);
        ok( ( $result->{error} // '' ) eq ''
              && $url =~ m{\A/ajax/\Q$file\E\?}
              && $url !~ /token=/
              && $answer->[0] == 200
              && index( $answer->[1], $out ) >= 0,
            "632 stream: a streamed saved code block for page $id stores its Ajax handler and emits the stable saved URL, and that URL answers the handler output" )
          or diag "error [" . ( $result->{error} // '' )
          . "]; url [$url]; followed $answer->[0] ["
          . substr( $answer->[1], 0, 160 ) . ']';
    }
}

# The skill source stands in the same Zipper gate as saved, so it
# is judged itself, never left a named residual: a named control,
# then page 0, both owing a stored handler and the stable URL,
# never a token. Real skill pages are namespaced by skill name
# in the dispatcher, so this pins the shared gate and context
# carrier for a falsy id, which is where the fork lived.
{
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths );
    for my $case (
        [ 'skill632/page', 'h632skillnamed.pl', 'OUT632-skillnamed' ],
        [ '0',             'h632skillzero.pl',  'OUT632-skillzero' ],
      )
    {
        my ( $id, $file, $out ) = @$case;
        my $streamed = '';
        my $result   = $runtime->stream_code_block(
            code => $ajax_with_file->( $file, $out, 's632skill' ),
            page => Developer::Dashboard::PageDocument->new( id => $id ),
            source          => 'skill',
            state           => {},
            runtime_context => {},
            stdout_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
            stderr_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
        );
        my $url    = $emitted_url->($streamed);
        my $answer = $follow->($url);
        my $disk   = File::Spec->catfile( $paths->runtime_root, 'dashboards', 'ajax', $file );
        ok( ( $result->{error} // '' ) eq ''
              && $url =~ m{\A/ajax/\Q$file\E\?}
              && $url !~ /token=/
              && -e $disk
              && $answer->[0] == 200
              && index( $answer->[1], $out ) >= 0,
            "632 skill: a skill-source code block for page $id stores its Ajax handler and emits the stable URL with no token, and that URL answers the handler output" )
          or diag "error [" . ( $result->{error} // '' )
          . "]; url [$url]; followed $answer->[0] ["
          . substr( $answer->[1], 0, 160 ) . ']';
    }
}

# The opposite control (pin attack): an id-less page is not a
# saved page. A fix that only asks whether the id is defined, or
# drops the length test whole, would put '' on the saved road,
# store its handler and emit a stable URL. Judged in both
# transient modes: never stored, never the stable URL; where
# transient URLs stand allowed the token is its honest road.
# Token execution itself is not demanded here - that policy is
# another ticket's - only which road the empty id takes.
{
    my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths );
    my $empty_id = sub {
        my ( $file, $out ) = @_;
        my $streamed = '';
        my $result   = $runtime->stream_code_block(
            code => $ajax_with_file->( $file, $out, 's632empty' ),
            page => Developer::Dashboard::PageDocument->new( id => '' ),
            source          => 'saved',
            state           => {},
            runtime_context => {},
            stdout_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
            stderr_writer   => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
        );
        my $disk_path =
          File::Spec->catfile( $paths->runtime_root, 'dashboards', 'ajax', $file );
        return ( $result, $emitted_url->($streamed), -e $disk_path ? 1 : 0 );
    };

    my ( $result, $url, $stored ) = $empty_id->( 'h632empty.pl', 'OUT632-empty' );
    my $answer = $follow->($url);
    ok( !$stored
          && $url !~ m{\A/ajax/h632empty\.pl}
          && ( $url eq ''
            || ( $url =~ m{\A/ajax\?token=} && index( $answer->[1], 'OUT632-empty' ) < 0 ) ),
        '632 empty: an id-less page, transient URLs disabled, stores no handler and emits no stable saved URL, never put on the saved road by a defined-only fix' )
      or diag "error [" . ( $result->{error} // '' )
      . "]; url [$url]; stored $stored; followed $answer->[0] ["
      . substr( $answer->[1], 0, 160 ) . ']';

    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    ( $result, $url, $stored ) = $empty_id->( 'h632emptyallowed.pl', 'OUT632-emptyallowed' );
    ok( ( $result->{error} // '' ) eq ''
          && !$stored
          && $url =~ m{\A/ajax\?token=},
        '632 empty: the same id-less page where transient URLs stand allowed still takes the token road alone, its handler never stored under the file it named' )
      or diag "error [" . ( $result->{error} // '' ) . "]; url [$url]; stored $stored";
}

# No file, transient URLs disabled: a named saved page is refused
# in words on the page. Page 0 owes the same refusal, never a
# silently minted token the server then answers 403.
{
    $save->( 'nofile632',
        "Ajax(jvar => 'window.x632', code => q{print 'NOFILE632-named'});",
        'MARKER632-nofile' );
    my $named = $request->( path => '/app/nofile632' );
    ok( $named->[0] == 200
          && $named->[1] =~ /file is required for saved bookmark Ajax/
          && $emitted_url->( $named->[1] ) eq '',
        '632 nofile premise: a named saved page whose Ajax names no file, transient URLs disabled, is refused in words and emits no Ajax URL at all' )
      or diag "answered $named->[0]; url [" . $emitted_url->( $named->[1] ) . ']';

    $save->( '0',
        "Ajax(jvar => 'window.x632', code => q{print 'NOFILE632-zero'});",
        'MARKER632-zero' );
    my $zero = $request->( path => '/app/0' );
    ok( $zero->[0] == 200
          && index( $zero->[1], 'MARKER632-zero' ) >= 0
          && $zero->[1] =~ /file is required for saved bookmark Ajax/
          && $emitted_url->( $zero->[1] ) eq '',
        '632 nofile: page 0 whose Ajax names no file, transient URLs disabled, is refused in the same words, never forked onto a token URL the server answers 403' )
      or diag "answered $zero->[0]; url [" . $emitted_url->( $zero->[1] ) . ']';

    # The same page where transient URLs stand allowed: the token
    # road is the honest one there, for 0 as for any saved page,
    # and the emitted URL must answer the code output. A fix that
    # refuses page 0 outright reds here.
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $allowed = $request->( path => '/app/0' );
    my $url     = $emitted_url->( $allowed->[1] );
    my $answer  = $follow->($url);
    ok( $allowed->[0] == 200
          && $url =~ m{\A/ajax\?token=}
          && $answer->[0] == 200
          && index( $answer->[1], 'NOFILE632-zero' ) >= 0,
        '632 nofile: the same page 0 where transient URLs stand allowed emits the token URL and that URL answers the code output whole, never refused for its id' )
      or diag "render $allowed->[0]; url [$url]; followed $answer->[0] ["
      . substr( $answer->[1], 0, 160 ) . ']';
}

done_testing();

__END__

=head1 NAME

t/1217-issue632-page-id-zero-ajax.t - page id 0 keeps the saved Ajax road

=head1 PURPOSE

Pins issue 632 on master with issue 612 merged: a saved page
whose id is 0, distinct from 00, 1 and any named page, stores
its Ajax handler file whole, emits the stable saved URL with
its singleton cleanup, answers that URL with the handler output,
sees its own id in the handler environment, names a standing
handler with no code, streams a saved code block onto the same
road, and is refused in words where its Ajax names no file and
transient URLs stand disabled, while the token road still serves
it where transient URLs stand allowed. The opposite control
stands beside it: an id-less page stores no handler and emits
no stable saved URL in either transient mode, so a defined-only
fix cannot pass by putting the empty id on the saved road. On master 0596095b6 the
page id stood behind truth tests in both PageRuntime code roads
and in the Zipper saved gate, so page 0 was silently forked onto
a token URL the server answered 403, its handler never stored.

The ticket's second item is already done and deliberately not
pinned again here: t/41-skill-dispatcher-direct-coverage.t,
claimed dead while issue 390 stood unmerged, runs 351 tests with
no skip on this master, revived by the issue 390 fix in the 479
composition, and stands in the ordinary test list with no
exclusion. The proof legs run it themselves; a nested copy in
this file would be slower and prove less.

=head1 WHY IT EXISTS

Issue 612 settled that BOOKMARK 0 is an id, not no id, and left
the Ajax path unowned in the residuals of
t/1191-issue612-play-after-typing.t. A page a user can save,
list, edit and render, whose Ajax silently dies behind a 403,
is a silent loss of exactly the kind the length checks in the
document and the store were written to end.

=head1 WHEN TO USE

Run it when changing the Ajax context in PageRuntime, the saved
gate in Zipper, the saved handler environment, page id
validation, or the transient URL policy.

=head1 HOW TO USE

Run it with prove from the checkout root, built first, as in the
examples. It stands its own temporary home, saves pages 0, 00, 1
and named controls through the real store, renders them through
the real app, follows each emitted Ajax URL exactly as spelled,
and judges the handler child by its own output, so no server,
browser or network is needed and nothing outside the temporary
home is touched.

=head1 WHAT USES IT

The issue 632 pair, the pin attack and hostile read on the fix,
and every later proof leg that runs the ordinary test list.

=head1 EXAMPLES

  prove -Iblib/lib -Iblib/arch -Ilib t/1217-issue632-page-id-zero-ajax.t
  prove -v -Iblib/lib -Iblib/arch -Ilib t/1217-issue632-page-id-zero-ajax.t

=cut
